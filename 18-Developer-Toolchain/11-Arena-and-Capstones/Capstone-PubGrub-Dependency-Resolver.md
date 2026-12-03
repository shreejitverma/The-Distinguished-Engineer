---
type: playbook
track: [sde, distinguished]
level:
status: solid
last_reviewed:
sources:
  - "Natalie Weizenbaum, PubGrub: Next-Generation Version Solving, Medium, 2018, https://nex3.medium.com/pubgrub-2fb6470504f"
  - "Dart pub contributors, Pub Version Solver Specification (doc/solver.md), dart-lang/pub, GitHub, 2018 onward, https://github.com/dart-lang/pub/blob/master/doc/solver.md"
  - "The pubgrub-rs contributors, pubgrub-rs: PubGrub Version Solving Algorithm in Rust (README), GitHub, 2026, https://github.com/pubgrub-rs/pubgrub"
  - "The pubgrub-rs contributors, PubGrub guide: internals (overview, terms, conflict resolution), 2026, https://pubgrub-rs-guide.pages.dev/internals/overview.html"
  - "The pubgrub-rs contributors, pubgrub crate 0.4.0, trait DependencyProvider, docs.rs, 2026, https://docs.rs/pubgrub/latest/pubgrub/trait.DependencyProvider.html"
  - "crates.io, pubgrub crate metadata (max stable version 0.4.0, updated 2026-04-28), crates.io API, 2026, https://crates.io/api/v1/crates/pubgrub"
  - "Astral Software, uv: Resolver internals, uv documentation, 2026, https://docs.astral.sh/uv/reference/internals/resolver/"
  - "Astral Software, uv: Resolution concepts, uv documentation, 2026, https://docs.astral.sh/uv/concepts/resolution/"
  - "Astral Software, uv: Package indexes, uv documentation, 2026, https://docs.astral.sh/uv/concepts/indexes/"
  - "Astral Software, uv: Command reference (uv lock, uv sync), uv documentation, 2026, https://docs.astral.sh/uv/reference/cli/"
  - "Tom Preston-Werner, Semantic Versioning 2.0.0, semver.org, 2013, https://semver.org/"
  - "The Rust Project Developers, Dependency Resolution, The Cargo Book, 2026, https://doc.rust-lang.org/cargo/reference/resolver.html"
  - "The Rust Project Developers, Specifying Dependencies, The Cargo Book, 2026, https://doc.rust-lang.org/cargo/reference/specifying-dependencies.html"
  - "The Rust Project Developers, Overriding Dependencies, The Cargo Book, 2026, https://doc.rust-lang.org/cargo/reference/overriding-dependencies.html"
  - "The Rust Project Developers, cargo build and cargo update command reference, The Cargo Book, 2026, https://doc.rust-lang.org/cargo/commands/cargo-build.html"
  - "Joao Marques-Silva and Karem A. Sakallah, GRASP: A Search Algorithm for Propositional Satisfiability, IEEE Transactions on Computers 48(5), 1999, https://doi.org/10.1109/12.769433"
  - "Matthew W. Moskewicz, Conor F. Madigan, Ying Zhao, Lintao Zhang, and Sharad Malik, Chaff: Engineering an Efficient SAT Solver, 38th Design Automation Conference (DAC), 2001, https://doi.org/10.1145/378239.379017"
  - "Russ Cox, Minimal Version Selection, research.swtch.com, 2018, https://research.swtch.com/vgo-mvs"
  - "The pubgrub-rs contributors, PubGrub guide (single-page print view, incompatibilities never backtracked), 2026, https://pubgrub-rs-guide.pages.dev/print.html"
  - "The Rust Project Developers, cargo update command reference, The Cargo Book, 2026, https://doc.rust-lang.org/cargo/commands/cargo-update.html"
  - "Astral Software, uv: Settings reference (override-dependencies, prerelease), uv documentation, 2026, https://docs.astral.sh/uv/reference/settings/"
  - "Roberto J. Bayardo Jr. and Robert C. Schrag, Using CSP Look-Back Techniques to Solve Real-World SAT Instances, Proceedings of the 14th National Conference on Artificial Intelligence (AAAI), 1997, pp. 203-208"
  - "Wikipedia contributors, Conflict-driven clause learning, Wikipedia, 2026, https://en.wikipedia.org/wiki/Conflict-driven_clause_learning"
  - "Crossref, metadata for doi 10.1109/12.769433 (GRASP) and 10.1145/378239.379017 (Chaff), 2026, https://api.crossref.org/works/10.1109/12.769433"
---

# Capstone: PubGrub Version Dependency Resolver

> [!summary] Scope
> This capstone playbook implements a modular PubGrub dependency resolution engine with Conflict-Driven Clause Learning (CDCL) over simulated package registries.
> It details version constraint term algebra, unit propagation, conflict graph construction, and backjumping with human-readable error explanations.
> It compares its resolution outputs against cargo and uv on dependency diamonds, runs the worked examples of the published specification through the teaching solver, and reports operation counts rather than wall-clock time.

> [!summary] Claim:
> Choosing one version per package so that every dependency range holds is NP-hard in general (the Dart pub solver specification says so in its overview), and a naive backtracking solver can revisit the same dead end exponentially often and then report only "no solution".
> PubGrub keeps every learned fact as an incompatibility: a set of terms that cannot all be true.
> Unit propagation derives forced facts, a conflict is resolved against the cause of its latest satisfier until the learned incompatibility would be unit at an earlier decision level, and the solver backjumps to that level.
> Because each learned incompatibility records the two it was resolved from, an unsatisfiable run leaves a derivation graph that can be printed as a causal explanation.
> The reference solver in this lab is a deliberately small teaching implementation, and it is not faithful in four ways that Step 7 measures: it enumerates registry versions inside its term relation, it counts the root as a decision, it uses a SAT-style stop rule instead of the previous satisfier, and one of the specification's own examples makes it loop forever (Step 8).

The foundational theory of Boolean satisfiability and version resolution is owned by [[Dependency-Resolution-SAT-PubGrub-and-MVS]].
The academic contrast with Go Minimal Version Selection is owned by [[Paper-PubGrub-and-Minimal-Version-Selection]].
Mitigation strategies for diamond dependencies and binary ABI collisions are owned by [[Diamond-Dependency-and-Incompatible-ABI-Mitigation]].
Lockfile mechanics (vendoring, offline mirrors) are owned by [[Lockfiles-Vendoring-and-Offline-Mirrors]], and the SemVer, CalVer, and ABI conventions that feed range syntax are owned by [[Versioning-SemVer-CalVer-and-ABI]].
Downstream consumption of lockfiles for hermetic caching is owned by [[Capstone-Hermetic-Cached-Monorepo-Build]].
Signing, provenance, and release gating are owned by [[Capstone-Polyglot-Packaging-and-Release-Pipeline]].
Cargo resolves with its own backtracking resolver, and uv resolves with `pubgrub-rs` (as of 2026-12, per their documentation).
This playbook owns the rebuild: the term algebra, the trail, propagation, conflict analysis, and error explanation, end to end, with a runnable lab.

## Trigger and Symptoms

Activate this playbook when you build, debug, or review a dependency constraint solver, a release engine, or a package manager.

- A resolver spends a long time on a diamond graph, and the work is repeated: the same dead sub-trees are explored under different earlier choices.
- A package manager fails with an uninformative message such as "failed to select a version", and nobody can tell which transitive requirement made the graph unsatisfiable.
- Two intermediate packages demand mutually exclusive ranges of a shared dependency, and you need a proof of unsatisfiability rather than a shrug.
- You must produce deterministic lockfiles, and you need to know how candidate order, pre-release rules, and `0.x` caret rules shape them.
- A homemade solver terminates on your tests and then never returns on a real graph (Step 8 reproduces one such livelock).
- You are deciding whether to adopt `pubgrub-rs`, copy Cargo's behavior, or write a solver, and you want to see the mechanism in a 743-line pure-Python `resolver.py` first.

## Decision Tree

The tree describes the lab's `PubGrubSolver.solve` loop.
Where the published algorithm differs, Step 7 says how.

```mermaid
flowchart TD
    Start["Initialize Resolution Request<br/>Target Root Package and SemVer"] --> Init["Add Root Incompatibility:<br/>not root == target_version"]
    Init --> UnitProp["Run Unit Propagation<br/>Scan Incompatibility Database"]

    UnitProp --> CheckRel{"Incompatibility<br/>Relation Status?"}
    CheckRel -->|"Unit Clause Found"| Deduce["Derive not term<br/>Intersect Allowed Range into Trail"] --> UnitProp
    CheckRel -->|"No Conflict and No Units"| Decided{"All Packages<br/>Assigned Concrete Version?"}
    CheckRel -->|"Conflict Detected"| ConflictLevel{"Conflict at<br/>Decision Level 0?"}

    Decided -->|"Yes"| Success["Resolution Succeeded<br/>Emit Complete Lockfile Mapping"]
    Decided -->|"No"| PickPkg["Heuristic Package Selection:<br/>Fewest Candidate Versions First"]
    PickPkg --> PickVer["Select Highest Compatible SemVer<br/>from Package Registry"]
    PickVer --> Branch{"Compatible Version<br/>Available?"}
    Branch -->|"Yes"| AddDecision["Advance Decision Level L = L + 1<br/>Append Decision to Partial Solution"]
    AddDecision --> AddDeps["Register Package Dependencies<br/>as Incompatibilities"] --> UnitProp
    Branch -->|"No"| AddNoVer["Register No-Versions Incompatibility:<br/>Package in Target Range has no versions"] --> UnitProp

    ConflictLevel -->|"Yes"| Fail["Resolution Unsatisfiable<br/>Traverse Derivation Graph"] --> Explain["Synthesize Human-Readable<br/>Error Explanation"]
    ConflictLevel -->|"No"| CDCL["CDCL Conflict Resolution:<br/>Resolve Conflict with Assignment Causes"]
    CDCL --> UIP{"Stop Rule Reached?<br/>One Term at Max Level"}
    UIP -->|"No"| StepResolve["Resolve Pivot Package<br/>Combine Parent Incompatibilities"] --> CDCL
    UIP -->|"Yes"| Learn["Add Derived Incompatibility<br/>to Clause Database"]
    Learn --> Backjump["Compute Backjump Level:<br/>Max Level of Remaining Terms"]
    Backjump --> PopTrail["Pop Trail Assignments<br/>Down to Backjump Level"] --> UnitProp
```

The "No-Versions" branch is where the lab livelocks on one specification example: the clause it registers can be inert, so the loop returns to the same package forever (Step 8).

## Prerequisites

The reference implementation is Python 3.10+ with only the standard library, so nothing is installed.
Step 6 of the lab's test suite (a cross-tool lockfile check) shells out to `cargo` and `uv` when they are on `PATH` and prints `cargo=False` or `uv=False` when they are not.
The recorded output below was produced with both present, so on a host without them the lab output differs on that block and the harness reports a diff.

```bash
python3 --version
cargo --version   # optional, used only by the lab's cross-tool step
uv --version      # optional, used only by the lab's cross-tool step
```

The lab does not pin Cargo or uv versions; the recorded run is `darwin-arm64` (as of 2026-12, macOS).
Every resolution in the lab is offline: the Python solver reads an in-memory registry, and `cargo generate-lockfile --offline` and `uv lock --offline` resolve path dependencies only.
There is no `Linux` recording, so the note makes no claim about Linux output.

## Commands and Numbers to Know

All rows are stamped `(as of 2026-12)` and name the platform they apply to.
Operation counts in this table come from the lab's recorded output (`darwin-arm64`); the note makes no timing claim.

| Item | Value | Platform | Why it matters |
| :--- | :--- | :--- | :--- |
| Problem class | NP-hard in general, per the Dart pub solver spec overview | Both | No polynomial algorithm is expected; PubGrub is efficient "in enough cases to be useful", not in all. See [[Dependency-Resolution-SAT-PubGrub-and-MVS\|SAT Dependency Resolution]]. |
| Cargo resolver field | `"1"` default, `"2"` default for edition 2021, `"3"` default for edition 2024 (needs Rust 1.84+) | Both | Cargo Book, Resolver versions. v3 changes `resolver.incompatible-rust-versions` from `allow` to `fallback`. |
| Cargo algorithm | Own backtracking resolver, highest version preferred, `Cargo.lock` versions first | Both | The resolver page gives pseudo-code with `pick_next_dep`, `try_unify_version`, and `pick_next_version`, and says Cargo "prefers the highest version currently available". |
| uv algorithm | `pubgrub-rs`, forking on markers, universal `uv.lock` | Both | uv docs: "uv uses pubgrub-rs"; "whenever there are multiple requirements for a package with different markers, the resolution is split". |
| uv resolution strategy | `--resolution highest` (default), `lowest`, `lowest-direct` | Both | Lowest-version resolution is how you test your declared lower bounds. |
| uv pre-release default | `if-necessary` | Both | Prefers stable, falls back to a pre-release only when every stable candidate is rejected. |
| `pubgrub-rs` crate | 0.4.0, the max stable version on crates.io, updated 2026-04-28 | Both | The `DependencyProvider` trait has `prioritize`, `choose_version`, `get_dependencies`, and a provided `should_cancel`. |
| Decision level of the root | Spec: 0 (root excluded from the count). Lab: 1 | Both | Compare traces from two implementations with this offset in mind (Step 3). |
| Incompatibility shape | $\neg (t_1 \land t_2 \land \dots \land t_k)$ | Both | Equivalent to the CNF clause $(\neg t_1 \lor \dots \lor \neg t_k)$. |
| Lab scenario A | decisions=4, derivations=5, conflicts=0, backjumps=0 | macOS arm64 | Compatible diamond, one pass, no learning. |
| Lab scenario B | decisions=6, derivations=5, conflicts=1, learned_clauses=0, backjumps=1 | macOS arm64 | One conflict, one backjump, no resolution step needed. |
| Lab scenario C | decisions=9, derivations=11, conflicts=2, learned_clauses=3, backjumps=2 | macOS arm64 | Multi-tier conflict that needs resolution steps. |
| Spec example "Branching Error Reporting" | spec trace has 28 steps; lab: decisions=7, conflicts=4, learned_clauses=2, backjumps=3, unsatisfiable | macOS arm64 | Same verdict as the spec, different path (Step 8). |
| Spec example "Conflict Resolution With a Partial Satisfier" | spec trace has 31 steps; lab does not terminate | macOS arm64 | The lab adds the same no-versions clause more than 50 times and the walkthrough stops it (Step 8). |
| Lab per-pass cost | one full scan of all incompatibilities per derivation, and each term check enumerates the package's released versions | Both | Production solvers index incompatibilities by package and use range algebra; the Dart spec says so in Unit Propagation. |

## Step-by-Step Execution: Rebuilding a PubGrub Resolver from Scratch

The build has eight steps.
Steps 1 to 6 follow the lab; Step 7 compares the lab with the published specification so that you know exactly where the teaching code stops being PubGrub; Step 8 runs five of the specification's six worked examples through the lab and reports what happens.
Every output block below is copied from `expected/darwin-arm64.txt`, which `bash run.sh` produces.
Steps 1 to 4 and 8 print through `walkthrough.py`, which `run.sh` runs after the scenario suite.

### Step 1: Formalize SemVer and Continuous Version Interval Algebra

A version is a triple `(major, minor, patch)` with an optional pre-release string.
A range cannot be a list of version strings, because registries accept open-ended requirements such as `>=1.0.0` and new releases appear after the requirement is written.
The lab stores a range as a tuple of disjoint intervals; each endpoint carries an inclusive flag, and `^` and `~` produce the half-open interval $[v_{min}, v_{max})$.
Intersection, containment, and complement are then pure endpoint comparisons.

The `pubgrub-rs` guide states the representation rule that makes this safe: terms are compared by checking whether an intersection equals the second term, "It is thus very important that terms have unique representations, and by consequence also that ranges have a unique representation."
Its `Range` is an ordered vector of non-intersecting semi-open intervals, and the guide's example is that `2 <= v < 2` is empty and must be stored as the empty vector, not as `vec![(2, Some(2))]`.
The lab enforces the same rule in `VersionInterval.is_empty` and in `VersionInterval.intersect`, which returns `None` for an empty result.

```python
# Abridged from VersionInterval in resolver.py.
@dataclass(frozen=True)
class VersionInterval:
    min_ver: Optional[SemVer]; min_inclusive: bool
    max_ver: Optional[SemVer]; max_inclusive: bool

    def complement(self) -> Tuple[VersionInterval, ...]:
        # [a, b) -> (-inf, a) U [b, +inf); the unbounded interval has an empty complement
        res = []
        if self.min_ver is not None:
            res.append(VersionInterval(None, True, self.min_ver, not self.min_inclusive))
        if self.max_ver is not None:
            res.append(VersionInterval(self.max_ver, not self.max_inclusive, None, True))
        return tuple(res)
```

Complement is what makes a negative term usable.
The negation of `=1.5.0` is the union of two open rays, and the complement of a multi-interval range is the intersection of the complements of its intervals.

Caret rules decide the upper bound from the leftmost non-zero component.
The Cargo Book lists the full table (`0.2.3` is `>=0.2.3, <0.3.0`, `0.0.3` is `>=0.0.3, <0.0.4`, `0.0` is `>=0.0.0, <0.1.0`, `0` is `>=0.0.0, <1.0.0`) and says "Versions are considered compatible if their left-most non-zero major/minor/patch component is the same", which it contrasts with SemVer treating every pre-1.0.0 release as incompatible.
The Cargo Book also defines tilde (`~1.2.3` is `>=1.2.3, <1.3.0`, `~1` is `>=1.0.0, <2.0.0`), wildcard (`1.*` is `>=1.0.0, <2.0.0`), and comma-separated multiple requirements, which "must be satisfied", so `<1.2, ^1.2.2` matches nothing.
The lab's parser handles the full-triple forms only and rejects partial versions such as `^0.2`.
The SemVer 2.0.0 specification defines no range syntax at all, so caret and tilde are ecosystem conventions; what it does define is precedence, below.

SemVer precedence (item 11) is a chain of rules.
Major, minor, and patch compare numerically.
A pre-release has lower precedence than the normal version.
Two pre-releases compare dot-separated identifier by identifier: digits-only identifiers compare numerically, identifiers with letters or hyphens compare lexically in ASCII order, numeric identifiers rank below non-numeric, and "A larger set of pre-release fields has a higher precedence than a smaller set, if all of the preceding identifiers are equal".
The SemVer page's example chain is `1.0.0-alpha < 1.0.0-alpha.1 < 1.0.0-alpha.beta < 1.0.0-beta < 1.0.0-beta.2 < 1.0.0-beta.11 < 1.0.0-rc.1 < 1.0.0`.
Build metadata after `+` "does not figure into precedence", and the lab's regex does not accept it at all.

The same walkthrough exposes two deliberate gaps, which the Failure Modes table returns to: pre-release identifiers are compared as plain strings, so `alpha.10` sorts below `alpha.2`, and no pre-release gate exists.

**Verification:**

```bash
bash code/11-Arena-and-Capstones/capstone_pubgrub_resolver/run.sh
```

The `=== Walkthrough 1` block of the output (`darwin-arm64`, as of 2026-12):

```text
=== Walkthrough 1: Interval Algebra and Caret Rules ===
Caret: >=1.2.0, <2.0.0
Contains 1.2.5: True
Contains 2.0.0: False
Complement of =1.5.0: <1.5.0 || >1.5.0
^1.2.3 parses to: >=1.2.3, <2.0.0
^0.2.3 parses to: >=0.2.3, <0.3.0
^0.0.3 parses to: >=0.0.3, <0.0.4
Partial version ^0.2 raises ValueError: Invalid SemVer string: 0.2
1.0.0-alpha.10 < 1.0.0-alpha.2 (lexical in this lab): True
^1.0.0 contains 1.0.1-alpha (no pre-release gate): True
^1.0.0 contains 1.0.0-alpha: False
```

### Step 2: Define Terms and the Three-Valued Relation

A `Term` is a statement about one package.
A positive term `foo ^1.0.0` says a version of `foo` is selected and lies in the range.
A negative term `not foo ^1.0.0` says no version is selected, or the selected version lies outside the range.
The Dart spec makes the same point: `not foo ^1.0.0` "is true if `foo 2.3.4` is selected or if no version of `foo` is selected at all", so a negative term is not the same as a positive term over the complement range.
The `pubgrub-rs` guide documents it the same way: its `Term` is `Positive(Range)` or `Negative(Range)`, and "A negative term is different than the positive one with its complement range" because it also holds when no version is selected.
Two special terms follow from the definitions: a positive term over the empty range is always false, and its negation is always true.

The solver asks how the current knowledge about a package relates to a term.
The spec defines it with set algebra: a set of terms S satisfies a term t if t must be true whenever every term in S is true (S satisfies t if and only if the intersection of S is a subset of t), contradicts it if t must then be false (the intersection is disjoint with t), and is inconclusive otherwise.
The spec's own examples: `{foo >=1.0.0, foo <2.0.0}` satisfies `foo ^1.0.0`, `foo ^1.5.0` contradicts `not foo ^1.0.0`, and `foo ^1.0.0` is inconclusive for `foo ^1.5.0`.
The guide gives the intersection rules that make this computable: `[r1] AND [r2] = [r1 intersect r2]`, `[r1] AND NOT[r2] = [r1 intersect complement(r2)]`, and `NOT[r1] AND NOT[r2] = NOT[r1 union r2]`.

1. `SATISFIED`: the trail guarantees the term.
2. `CONTRADICTED`: the trail guarantees the negation.
3. `INCONCLUSIVE`: the trail allows both.

Production solvers compute this by range algebra alone.
This lab instead enumerates the registry's released versions, so a relation can change when a release is published, and a range with no released version behaves as if it were empty.
That is a conscious simplification for readability, and Steps 7 and 8 list its cost.

```python
# Abridged from Term.relation in resolver.py.
def relation(self, assigned_range, available_versions):
    if assigned_range is None:
        return Relation.INCONCLUSIVE
    assigned = [v for v in available_versions if assigned_range.contains(v)]
    if not assigned:                       # nothing selectable under the assignment
        return Relation.CONTRADICTED if self.is_positive else Relation.SATISFIED
    matching = [v for v in assigned if self.version_range.contains(v)]
    if self.is_positive:
        if len(matching) == len(assigned): return Relation.SATISFIED
        return Relation.CONTRADICTED if not matching else Relation.INCONCLUSIVE
    if not matching: return Relation.SATISFIED
    return Relation.CONTRADICTED if len(matching) == len(assigned) else Relation.INCONCLUSIVE
```

**Verification:** the `=== Walkthrough 2` block of the same run (`darwin-arm64`, as of 2026-12).
The last line shows the registry dependence: with `2.0.0` unpublished, the range `>=1.0.0` is already enough to satisfy `^1.0.0`.

```text
=== Walkthrough 2: Three-Valued Term Relation ===
No assignment: INCONCLUSIVE
Assigned ^1.0.0: SATISFIED
Assigned =2.0.0: CONTRADICTED
Assigned >=1.0.0: INCONCLUSIVE
Assigned >=1.0.0 with 2.0.0 unpublished: SATISFIED
```

The `if not assigned` branch is the line that Step 8 shows to be dangerous: a positive term over a range with no released version is `CONTRADICTED` here, whereas range algebra would call a term satisfied by an assignment to the very same range.

### Step 3: Implement Incompatibilities and the Partial Solution Trail

An incompatibility is a set of terms that must not all be true.
As a CNF clause, $\{t_1, \dots, t_k\}$ is $\neg(t_1 \land \dots \land t_k)$.
The Dart spec distinguishes external incompatibilities, which come from package facts such as "foo ^1.0.0 depends on bar ^2.0.0" (written `{foo ^1.0.0, not bar ^2.0.0}`) or "foo <1.3.0 has an incompatible SDK constraint" (written `{not foo <1.3.0}`), from derived ones, which come from conflict resolution and record their two causes.
Incompatibilities are context-independent: their terms are mutually incompatible whatever is selected at a given time.
They are normalized so that at most one term refers to any package name (`{foo >=1.0.0, foo <2.0.0}` becomes `{foo ^1.0.0}`), and derived incompatibilities with more than one term drop positive terms that refer to the root package, "since these terms will always be satisfied".
The lab uses four kinds:

- `ROOT`: the root package must be selected at the requested version.
- `DEPENDENCY`: version `v` of `A` requires `B` in `R`, stored as `{A = v, not B in R}`.
- `NO_VERSIONS`: no released version of `P` matches range `R`, stored as `{P in R}`.
- `DERIVED`: produced by resolving two incompatibilities, with both kept as `cause`.

The partial solution is an ordered, append-only trail.
A decision selects one version and starts a new decision level.
A derivation narrows a package's range, records the incompatibility that forced it, and stays at the current level.
The spec adds the termination condition: "If a partial solution has, for every positive derivation, a corresponding decision that satisfies that assignment, it's a total solution".
Backjumping drops every assignment above a level and recomputes the per-package ranges.

```python
# Abridged from PartialSolution in resolver.py.
def decide(self, package, version):
    self.decision_level += 1
    self.assignments.append(Assignment(package, VersionRange.exact(version), True,
                                       self.decision_level, None, version))
def derive(self, package, allowed_range, cause):
    self.assignments.append(Assignment(package, allowed_range, False,
                                       self.decision_level, cause))
def backjump(self, target_level):
    self.assignments = [a for a in self.assignments if a.decision_level <= target_level]
    self.decision_level = target_level
```

One difference from the spec matters when you compare traces.
The spec counts a decision level as the number of decisions at or before an assignment, "other than the root package", and its worked tables show `root 1.0.0` as a decision at level 0 and the first real package at level 1.
The lab's `solve` derives the root range at level 0 and then decides the root like any other package, so the root decision sits at level 1 and the first real package is decided at level 2.
The trail printed below shows this.

**Verification:** the `=== Walkthrough 3` block (`darwin-arm64`, as of 2026-12).

```text
=== Walkthrough 3: Decisions, Derivations, and Backjump ===
Level after decide root: 1
Dep range: >=1.0.0, <2.0.0
Trail length: 2
Trail length after backjump(0): 0
Final trail of a two-package solve:
  L0: root Derivation(=1.0.0) via [1]
  L1: root Decision=1.0.0
  L1: dep Derivation(>=1.0.0, <2.0.0) via [2]
  L2: dep Decision=1.1.0
Decision level of root: 1 | of dep: 2
```

### Step 4: Construct the Unit Propagation Engine

For each incompatibility `I`, compare its terms with the trail.

- If any term is `CONTRADICTED`, `I` can never fire under this trail and is skipped.
- If every term is `SATISFIED`, the trail makes all of `I` true: a conflict.
- If every term but one is `SATISFIED` and the last is `INCONCLUSIVE`, `I` is unit (the spec says the trail "almost satisfies" it, and calls the open term the "unsatisfied term").
  The solver must make the last term false.
  For a positive unit term `P in R`, it derives `P in complement(R)`; for a negative unit term `P not in R`, it derives `P in R`.

The spec's version of the loop keeps a set of changed packages and rescans only the incompatibilities that mention a changed package, newest first, "since conflict resolution tends to produce more general incompatibilities later on".
When a conflict is found inside propagation, the spec runs conflict resolution on it, adds the negation of the returned incompatibility's unsatisfied term, and replaces the changed set with that one package.
The lab restarts a scan of the whole list after every derivation, which costs one pass over all incompatibilities per derivation, and each term check enumerates the package's released versions.
It also refuses to derive unless the new range strictly narrows the set of released versions still allowed, and that guard is what lets a dependency cycle reach a fixpoint (Walkthrough 6).
When such a derivation leaves no released version of the package, `unit_propagation` counts a conflict and returns the unit incompatibility itself as the conflict (lines 545 to 547 of `resolver.py`).

```python
# Abridged from PubGrubSolver.unit_propagation in resolver.py.
def unit_propagation(self):
    changed = True
    while changed:
        changed = False
        for inc in list(self.incompatibilities):
            res = self._check_incompatibility(inc)   # SATISFIED, CONTRADICTED, INCONCLUSIVE, or a unit Term
            if res == Relation.SATISFIED:
                self.num_conflicts += 1
                return inc
            if isinstance(res, Term):
                forced = res.version_range.complement() if res.is_positive else res.version_range
                curr = self.partial_solution.current_range(res.package)
                # narrows(): inlined in resolver.py as "fewer released versions match curr & forced than curr"
                if curr is None or narrows(curr, forced, res.package):
                    self.partial_solution.derive(res.package, forced, inc)
                    self.num_derivations += 1
                    changed = True
                    if curr is not None and no_release_left(curr, forced, res.package):
                        self.num_conflicts += 1
                        return inc                     # the unit clause itself is the conflict
                    break                              # restart the scan
    return None
```

**Verification:** the `=== Walkthrough 4` block (`darwin-arm64`, as of 2026-12).
Only the root incompatibility exists at that point, so exactly one derivation fires and nothing conflicts.

```text
=== Walkthrough 4: Unit Propagation on the Root Incompatibility ===
Conflict: None
Root range deduced: =1.0.0
Derivations count: 1
```

### Step 5: Implement Conflict Analysis, Learning, and Backjumping

At decision level 0 a conflict means failure (Step 6).
At a higher level, plain chronological backtracking would undo only the latest decision and could rediscover the same contradiction later.
The lab's loop works on the conflicting incompatibility `I`:

1. For each term of `I`, find the decision level at which the trail first satisfied it, and take the maximum `L`.
2. If at most one term sits at level `L`, stop.
3. Otherwise take the latest trail assignment on one of those packages.
   If it is a decision (it has no cause), stop, because a decision cannot be resolved further.
4. Resolve `I` with that assignment's cause on its package: drop the package from both sides and merge the remaining terms.
   Store the result as a new `DERIVED` incompatibility with both parents as its cause.
5. Backjump to the highest level among the remaining terms (0 when there are none), and keep the learned incompatibility.

The `learned_clauses` counter counts the resolution steps of step 4, not the number of conflicts, so a conflict whose incompatibility already has a single term at the top level reports 0.
That is the case in Scenario B.

The rule of resolution behind step 4 is the one the spec states: given `{t, q}` and `{not t, r}` you may derive `{q, r}`, and in general `{t1, q}` and `{t2, r}` give `{q, r, t1 union t2}`, which reduces to `{q, r}` when `not t2` satisfies `t1`.
The lab implements only the reduced form, which Step 7 lists as a precision loss.

```python
# Abridged from PubGrubSolver.resolve_conflict in resolver.py.
def resolve_conflict(self, conflict):
    current_inc = conflict
    while True:
        term_levels = {t: self.partial_solution.decision_level_for(t, self.registry.versions(t.package))
                       for t in current_inc.terms}
        max_level = max(term_levels.values()) if term_levels else 0
        if max_level == 0:
            return 0
        terms_at_max = [t for t, lvl in term_levels.items() if lvl == max_level]
        if len(terms_at_max) <= 1:
            break                                  # stop rule reached
        latest = latest_trail_assignment_on(terms_at_max)
        if latest is None or latest.cause is None:
            break                                  # a decision cannot be resolved further
        new_terms = merge_terms_without_pivot(current_inc, latest.cause, latest.package)
        self.num_learned_clauses += 1
        current_inc = self.add_incompatibility(new_terms, IncompatibilityKind.DERIVED,
                                               cause=(current_inc, latest.cause))
    remaining = [lvl for lvl in term_levels.values() if lvl < max_level]
    backjump_level = max(remaining) if remaining else 0
    self.num_backjumps += 1
    self.partial_solution.backjump(backjump_level)
    return backjump_level
```

The loop stops when one term remains at the conflict level.
That is the SAT notion of a first unique implication point, in the CDCL line that Marques-Silva and Sakallah proposed in GRASP (and Bayardo and Schrag, independently, in 1997) and that Chaff engineered for speed.
The Dart spec states the stop rule differently, in terms of a satisfier and a previous satisfier, and Step 7 spells out both.

**Verification:** run the scenario suite.

```bash
bash code/11-Arena-and-Capstones/capstone_pubgrub_resolver/run.sh
```

Scenario B (`darwin-arm64`, as of 2026-12): `pkg-a 1.1.0` is tried before `pkg-a 1.0.0` (the heuristic decides `pkg-b` and `pkg-c`, which have fewer candidates, before `pkg-a`) and forces `pkg-c = 2.0.0`, which collides with `pkg-b 1.0.0`.
One conflict, one backjump, no resolution step.

```text
=== Step 3: Scenario B - Conflicting Diamond with CDCL Backjumping ===
Resolved solution mapping:
  pkg-a: 1.0.0
  pkg-b: 1.0.0
  pkg-c: 1.0.0
  root: 1.0.0
Resolution metrics: decisions=6, derivations=5, conflicts=1, learned_clauses=0, backjumps=1
PASS: Scenario B successfully recovered via CDCL backjump.
```

Scenario C is the multi-tier case that does need resolution steps (`darwin-arm64`, as of 2026-12).
`layer1 1.2.0` needs `layer2 ^2.0.0` and `helper = 1.0.0`, `layer2 2.0.0` needs `target = 3.0.0` while `helper 1.0.0` needs `target = 2.0.0`, and the older `layer1 1.0.0` flips both choices.

```text
=== Step 4: Scenario C - Multi-Tier Deep Conflict Graph ===
Resolved solution mapping:
  helper: 2.0.0
  layer1: 1.0.0
  layer2: 1.0.0
  root: 1.0.0
  target: 1.0.0
Resolution metrics: decisions=9, derivations=11, conflicts=2, learned_clauses=3, backjumps=2
PASS: Scenario C resolved multi-tier conflict through 1-UIP clause learning.
```

### Step 6: Explain an Unsatisfiable Resolution

A conflict at decision level 0 means the root requirement and the registry contradict each other under every choice.
A SAT solver would answer `UNSAT`.
PubGrub keeps the derivation graph and turns it into a proof a human can read.

The spec's termination test for failure is exact: conflict resolution reports failure when the incompatibility "contains no terms, or if it contains a single positive term that refers to the root package version".
The derivation graph is a directed acyclic binary graph whose leaves are external incompatibilities and whose internal vertices are derived ones, and it "represents a proof that the terms in its root incompatibility are in fact incompatible".

The spec's Error Reporting section works like this.
It first counts, for each derived incompatibility, how many incompatibilities it helped cause.
Only incompatibilities that will be referred to again get a line number, so a plain linear chain has no numbers, and a line is numbered when the incompatibility has two or more dependents.
The procedure has three cases: both causes derived (with three sub-cases depending on which causes already have line numbers), exactly one derived (with three sub-cases), and both external.
For example, with both causes external it writes "Because cause1 and cause2, incompatibility", and with one numbered derived cause it writes "Because external and derived (line), incompatibility".
The spec says its "Write" lines are suggestions, not a required format.
Its linear example reads "Because every version of foo depends on bar ^2.0.0 which depends on baz ^3.0.0, every version of foo requires baz ^3.0.0.", then "So, because root depends on both baz ^1.0.0 and foo ^1.0.0, version solving failed."
Pub adds special cases for readability: "every version of foo" instead of "foo any", "depends on both", no version for the entrypoint `root`, and "So," for the concluding line.

The lab implements a smaller version.
When the final conflict is a `DERIVED` incompatibility, `explain_failure` prints numbered `Because` lines.
When it is a leaf (a dependency incompatibility), it first walks the trail causes of every package the leaf mentions, so the facts that made the leaf's terms true are listed before it.
Scenario D ends on a leaf, because backjumping to level 0 leaves a single dependency incompatibility as the conflict, so its output is a flat list of root facts and not a numbered narrative.
An earlier version of the lab printed only the last leaf (`payment-gateway (2.0.0) requires crypto-lib ...`) and omitted `auth-service`, which made the message true but useless; Scenario D now asserts that the message names `auth-service`, `payment-gateway`, and `crypto-lib`.

```python
# Abridged from PubGrubSolver.explain_failure in resolver.py.
def explain_failure(self, root_conflict):
    lines = ["Dependency resolution failed:"]
    visited, step_num = set(), 1
    def traverse(inc):
        nonlocal step_num
        if inc.id in visited:
            return
        visited.add(inc.id)
        if inc.cause is not None:                  # derived: numbered "Because c1 and c2, inc"
            c1, c2 = inc.cause
            traverse(c1); traverse(c2)
            lines.append(f"  ({step_num}) Because {c1.description} and {c2.description}, {inc.description}.")
            step_num += 1
        else:                                      # leaf: list the facts that made its terms true first
            for t in inc.terms:
                for a in self.partial_solution.assignments:
                    if a.package == t.package and a.cause is not None:
                        traverse(a.cause)
            if inc.description:
                lines.append(f"  * {inc.description}")
    traverse(root_conflict)
    lines.append("  These facts cannot all hold, so no version set satisfies the root requirement.")
    return "\n".join(lines)
```

**Verification** (`darwin-arm64`, as of 2026-12):

```bash
bash code/11-Arena-and-Capstones/capstone_pubgrub_resolver/run.sh | sed -n '/^=== Step 5/,/^PASS: Scenario D/p'
```

```text
=== Step 5: Scenario D - Unsolvable Version Incompatibility (Error Explanation) ===
Captured expected PubGrubResolutionError:
  Dependency resolution failed:
    * Root requirement root == 1.0.0
    * root (1.0.0) requires payment-gateway (>=2.0.0, <3.0.0)
    * root (1.0.0) requires auth-service (>=1.0.0, <2.0.0)
    * auth-service (1.0.0) requires crypto-lib (>=2.0.0, <3.0.0)
    * payment-gateway (2.0.0) requires crypto-lib (>=1.0.0, <2.0.0)
    These facts cannot all hold, so no version set satisfies the root requirement.
PASS: Scenario D successfully proved unsatisfiability with human-readable explanation.
```

For comparison, production output from the `pubgrub-rs` README (a uv message, quoted there) is a numbered causal narrative: "Because dummy[extra2] depends on proxy1[extra2] and only proxy1[extra2]==0.1.0 is available, we can conclude that dummy[extra2] depends on proxy1[extra2]==0.1.0. (1)", with later lines referring back to "(1)".
The `(1)` label matches the spec's rule of numbering a line only when it will be referred to again (the spec's own branching example numbers its first conclusion `(1)` for the same reason).

### Step 7: Compare the Lab with the Published Algorithm

This step is the checklist for turning the teaching solver into a faithful one.
Each row is something read from `resolver.py` or from the Dart spec and the `pubgrub-rs` guide.

| Aspect | Specification (Dart spec, `pubgrub-rs` guide) | This lab |
| :--- | :--- | :--- |
| Root decision level | The root counts as a decision at level 0 in every worked table, and the level count excludes it. | Decides the root at level 1 (Walkthrough 3). |
| Satisfier | The earliest assignment such that the partial solution up to and including it satisfies the incompatibility. | `decision_level_for` returns the level at which the cumulative range first satisfies a term, term by term. |
| Previous satisfier | The earliest assignment before the satisfier such that the partial solution up to it, plus the satisfier, satisfies the incompatibility. It may refer to the same package as the satisfier when several assignments jointly satisfy a term. | Not computed. The lab counts terms at the maximum level instead. |
| Conflict loop stop | Stop and backtrack when the satisfier is a decision, or when the previous satisfier's level differs from the satisfier's level. Backtrack to the previous satisfier's level. | Stop when at most one term is at the maximum level, or when the latest assignment is a decision. Backjump to the highest level among the other terms. |
| No previous satisfier | The algorithm text defaults the level to 1 because it "tends to produce better error messages"; the worked "Performing Conflict Resolution" example says it backtracks to level 0. The spec is inconsistent here. | Backjumps to level 0. |
| Resolution step | Union the terms, minus the satisfier's package, and add `not (satisfier \ term)` when the satisfier does not satisfy the term alone. | Merges terms by package, keeping the current incompatibility's term when both sides mention a package, and never adds a difference term. It can be less precise than the specification. |
| Terms per package | At most one term per package in an incompatibility, so `{foo >=1.0.0, foo <2.0.0}` becomes `{foo ^1.0.0}`. | The merge keeps one term per package, but it does not intersect the ranges of two terms on the same package. |
| Dependency incompatibilities | Adjacent versions with identical dependencies collapse into one incompatibility over a version range, with an inclusive lower bound at the first version that has the dependency and an exclusive upper bound at the first that does not. | One incompatibility per exact version, so a fact learned about `1.1.0` does not cover an adjacent version with the same dependencies. |
| Decision versus conflict | Decision making adds the version as a decision "unless this would produce a conflict in any of the new incompatibilities", and otherwise lets propagation derive the exclusion. | Always decides, then lets propagation find the conflict. This is why the lab counts one conflict and one backjump on "Avoiding Conflict During Decision Making", where the spec's trace has none (Step 8). |
| Relation computation | Pure set algebra over ranges. | Enumerates the registry's released versions. |
| No matching version | Add the incompatibility `{term}` and return the package name, which "tells Pubgrub to avoid this range of versions in the future". | Adds a `NO_VERSIONS` incompatibility, which the enumerating relation can leave inert (Step 8). |
| Propagation | Indexed by package, newest incompatibility first. | Full rescan after every derivation. |
| Package choice | A package with a positive derivation and no decision, with the fewest versions matching the outstanding constraint (a heuristic the spec says has "likely room for improvement"), latest matching version first. | Fewest candidate versions first, ties by name, highest version first. |
| Learned clauses | Added to the set when they differ from the input and are never backtracked: the `pubgrub-rs` guide says "Incompatibilities express facts, and as such are always valid." | Added to the list and kept across backjumps. |
| Failure test | The incompatibility has no terms, or a single positive term for the root. | A conflict at decision level 0. |
| Error output | Numbered `Because ... and ..., ...` lines with the three-case procedure. | Numbered lines for derived conflicts, a flat fact list for leaf conflicts. |

### Why PubGrub differs from textbook CDCL

The spec's last section lists four deliberate departures from CDCL and answer set solving.
They explain why a version solver cannot simply call a general SAT solver.

1. **Version ranges as terms.** Textbook CDCL uses atomic Boolean variables, so a dependency would become `(foo 1.0.0 or foo 1.0.1 or ...) -> (bar 1.0.0 or bar 1.0.1 or ...)`.
   PubGrub uses terms over ranges, so the same fact is `foo ^1.0.0 -> bar ^1.0.0`, and messages read in the same vocabulary the user wrote.
2. **Implicit mutual exclusivity.** "At most one version of a package" would need a clause for every pair of versions, "an up-front cost of O(n^2) in the number of versions per package".
   PubGrub builds it in: it treats `foo ^1.0.0` and `foo ^2.0.0` as contradictory with no explicit formula.
3. **Lazy formulas.** Dependencies are turned into incompatibilities only when a version becomes a candidate, because the relevant packages cannot be known in advance, and because every such formula involves its package being selected, it cannot contradict the packages already selected.
4. **No unfounded set detection.** Answer set solving adds formulas that force cyclic, unsupported variables false.
   The spec says that is unnecessary here because PubGrub only chooses versions for packages "known to have outstanding dependencies".
   This is also why a dependency cycle is harmless to PubGrub (Walkthrough 6).

### Production prioritization

The decision heuristic is where production solvers spend their tuning effort, and each publishes a different rule.

- The Dart spec: the latest matching version of the package with the fewest matching versions, because such packages "will run out of versions to try more quickly".
- `pubgrub-rs` 0.4.0 (as of 2026-12): the `prioritize` method of `DependencyProvider` takes the package, its range, and a `PackageResolutionStatistics` argument that carries conflict counts.
  Its documentation says to decide "more certain packages (e.g. those with a single version constraint) and packages with more conflicts first", notes that `Reverse` is useful to pick the package with the fewest matching versions, and says ties bias "toward a breadth first search".
  The version choice is a separate method, `choose_version`, whose most common pattern is the largest version in the range.
- uv: the root package and URL requirements first, then singleton `==` requirements, then packages marked as highly conflicting, then all others, and inside each category the order in which they were first encountered, which gives a breadth-first search that favors direct dependencies (uv resolver internals, Prioritization section, as of 2026-12).
  uv adds a heuristic outside base PubGrub that "backtracks and switches the order of two packages if they have been conflicting too much": once a conflict between `A` and `B` has happened five times, it moves both to the highly conflicting levels, decides `B` before `A`, and backtracks to before the decision on `A`.
  Versions come from a lockfile or the installed environment first, then highest to lowest.

The lab's rule is the Dart one.
The point for a capstone is that none of these changes correctness: any order yields a valid solution or a valid proof, and the order only changes which solution and how many conflicts it costs.

### Step 8: Run the Specification's Own Examples Through the Lab

The Dart spec ships six worked examples with full step tables: "No Conflicts" and the five below.
`walkthrough.py` transcribes the registries of the five that involve a conflict or a failure (it omits "No Conflicts") and runs each through the lab, printing whether the spec's outcome is reproduced.
The solver is wrapped in a budget that stops it when it adds the same `NO_VERSIONS` incompatibility more than 50 times, because without the wrapper one example never returns.

**Verification:** the `=== Walkthrough 7` block (`darwin-arm64`, as of 2026-12).

```text
=== Walkthrough 7: The Dart Specification Examples Through This Solver ===
Avoiding Conflict During Decision Making: solved bar 1.1.0, foo 1.0.0, root 1.0.0
  spec outcome reproduced: True
  decisions=5, conflicts=1, learned_clauses=0, backjumps=1
Performing Conflict Resolution: solved foo 1.0.0, root 1.0.0
  spec outcome reproduced: True
  decisions=7, conflicts=2, learned_clauses=1, backjumps=2
Conflict Resolution With a Partial Satisfier: no termination: added 'right has no versions matching <1.0.0 || >1.0.0' more than 50 times
  spec outcome reproduced: False
  decisions=6, conflicts=1, learned_clauses=0, backjumps=1
Linear Error Reporting: unsatisfiable
  spec outcome reproduced: True
  decisions=4, conflicts=3, learned_clauses=2, backjumps=2
Branching Error Reporting: unsatisfiable
  spec outcome reproduced: True
  decisions=7, conflicts=4, learned_clauses=2, backjumps=3
```

Four of five reproduce the spec's verdict, with different paths.

**Avoiding Conflict During Decision Making.**
The spec's trace (9 steps) never decides `foo 1.1.0`: adding its dependency `{foo >=1.1.0, not bar ^2.0.0}` while `bar ^1.0.0` is already derived shows the decision would conflict, so propagation derives `not foo >=1.1.0` and the next decision is `foo 1.0.0` and then `bar 1.1.0`.
The lab reaches the same mapping but decides `foo 1.1.0` first, hits the conflict, and backjumps once, as the table row "Decision versus conflict" predicts.

**Performing Conflict Resolution** (spec: `root` requires `foo >=1.0.0`, `foo 2.0.0` requires `bar ^1.0.0`, `bar 1.0.0` requires `foo ^1.0.0`).
The spec's conflict table has two rows: the conflict `{bar any, not foo ^1.0.0}` has satisfier `bar ^1.0.0` (caused by `{foo >=2.0.0, not bar ^1.0.0}`) with previous satisfier `foo 2.0.0`; resolving them gives `{not foo ^1.0.0, foo >=2.0.0, bar any union not bar ^1.0.0}`, which simplifies to `{foo >=2.0.0}`.
There is no previous satisfier for that, so the spec backtracks to level 0, learns "`foo 2.0.0` is never going to be a valid choice because of its dependency on `bar`", and decides `foo 1.0.0`.
The lab ends in the same place with 2 conflicts and 1 resolution step where the spec's trace has one conflict.
I did not trace the lab's extra conflict; the likely cause is the decide-then-conflict ordering above, but that is an inference.

**Linear and Branching Error Reporting.**
Both are unsatisfiable in the spec and in the lab.
The spec's linear trace has 14 steps, its derivation graph has 7 incompatibilities, and its report prints two lines; the branching trace has 28 steps and its report needs a line number `(1)` to refer back to the proof that `foo <1.1.0` is forbidden.
The lab prints the flat or numbered `Because` list of Step 6 for them, not the spec's narrative.

**Conflict Resolution With a Partial Satisfier** is the example that breaks the lab.
The spec's registry: `root` requires `foo ^1.0.0` and `target ^2.0.0`; `foo 1.1.0` requires `left ^1.0.0` and `right ^1.0.0`; `left 1.0.0` requires `shared >=1.0.0`; `right 1.0.0` requires `shared <2.0.0`; `shared 1.0.0` requires `target ^1.0.0`; `shared 2.0.0` has no dependencies.
The conflict at spec step 18, `{shared ^1.0.0, not target ^1.0.0}`, is satisfied by `shared <2.0.0` (level 3) and `shared >=1.0.0` (level 4) jointly, which is the "partial satisfier" case: no single assignment satisfies the `shared` term.
Because the satisfier and previous satisfier sit at different levels, the spec backtracks to level 3 and learns nothing new there.
A second conflict resolves to `{left any, not target ^1.0.0, not shared >=2.0.0}` and backtracks to level 2, and a third resolves down to `{foo >=1.1.0, not target ^1.0.0}` and backjumps to level 0.
The correct solution is `root 1.0.0`, `foo 1.0.0`, `target 2.0.0` in 31 steps.

The lab never gets that far.
Reading `solve`, `_choose_package`, and `Term.relation` together gives the mechanism:

1. A derivation leaves `right` with the range `<1.0.0 || >1.0.0`, and the registry has only `right 1.0.0`.
2. `_choose_package` still returns `right`, because its range is not empty as an interval set.
3. `solve` finds no candidate, adds the incompatibility `{right in <1.0.0 || >1.0.0}` with kind `NO_VERSIONS`, and `continue`s to propagation.
4. In `Term.relation`, the positive term's assigned range contains no released version, so the `if not assigned` branch returns `CONTRADICTED`.
   A contradicted incompatibility can never fire, so propagation changes nothing.
5. The loop returns to step 2 with the same trail, and it adds an identical clause every time.

The walkthrough output above is the evidence: the same description is added more than 50 times and the budget stops it.
In the specification's range algebra the same clause is satisfied at once (the assignment's range is a subset of the term), which would start conflict resolution instead of looping.
The likely fix is to make `NO_VERSIONS` clauses fire on range containment instead of version enumeration; I did not implement or run it, and the practice drill asks you to.
This is the strongest argument in the note for the "Relation computation" row of Step 7: enumerating versions inside the term relation is not just slow, it changes termination.

## Worked Lab Example: The Capstone Verification Suite

The reference implementation and test harness live in `code/11-Arena-and-Capstones/capstone_pubgrub_resolver/`.

```bash
bash code/11-Arena-and-Capstones/capstone_pubgrub_resolver/run.sh
```

`run.sh` runs `test_resolver.py` (Steps 1 to 6 of the output) and then `walkthrough.py` (the seven walkthrough blocks used in Steps 1 to 8 above and in the interview answers).
The output on macOS arm64 (`darwin-arm64`), copied from `expected/darwin-arm64.txt` (as of 2026-12), is below for the scenario suite.
The metrics are operation counts, not timings.

```text
=================================================================
PubGrub Dependency Resolver: Verification & Benchmark Suite
=================================================================

=== Step 1: Version Constraint and Term Algebra ===
SemVer parsed: 1.2.0, next minor: 1.3.0
Caret ^1.2.0 expanded: >=1.2.0, <2.0.0
Tilde ~1.2.0 expanded: >=1.2.0, <1.3.0
Exact =1.5.0 complement: <1.5.0 || >1.5.0
Intersection (^1.2.0 & [1.5.0, 3.0.0)): >=1.5.0, <2.0.0
PASS: Term algebra and interval operations validated.

=== Step 2: Scenario A - Standard Compatible Diamond ===
Resolved solution mapping:
  pkg-a: 1.0.0
  pkg-b: 1.0.0
  pkg-c: 1.3.0
  root: 1.0.0
Resolution metrics: decisions=4, derivations=5, conflicts=0, backjumps=0
PASS: Scenario A selected highest mutually compatible version pkg-c 1.3.0.

=== Step 3: Scenario B - Conflicting Diamond with CDCL Backjumping ===
Resolved solution mapping:
  pkg-a: 1.0.0
  pkg-b: 1.0.0
  pkg-c: 1.0.0
  root: 1.0.0
Resolution metrics: decisions=6, derivations=5, conflicts=1, learned_clauses=0, backjumps=1
PASS: Scenario B successfully recovered via CDCL backjump.

=== Step 4: Scenario C - Multi-Tier Deep Conflict Graph ===
Resolved solution mapping:
  helper: 2.0.0
  layer1: 1.0.0
  layer2: 1.0.0
  root: 1.0.0
  target: 1.0.0
Resolution metrics: decisions=9, derivations=11, conflicts=2, learned_clauses=3, backjumps=2
PASS: Scenario C resolved multi-tier conflict through 1-UIP clause learning.

=== Step 5: Scenario D - Unsolvable Version Incompatibility (Error Explanation) ===
Captured expected PubGrubResolutionError:
  Dependency resolution failed:
    * Root requirement root == 1.0.0
    * root (1.0.0) requires payment-gateway (>=2.0.0, <3.0.0)
    * root (1.0.0) requires auth-service (>=1.0.0, <2.0.0)
    * auth-service (1.0.0) requires crypto-lib (>=2.0.0, <3.0.0)
    * payment-gateway (2.0.0) requires crypto-lib (>=1.0.0, <2.0.0)
    These facts cannot all hold, so no version set satisfies the root requirement.
PASS: Scenario D successfully proved unsatisfiability with human-readable explanation.

=== Step 6: Cross-Tool Agreement on a Path-Dependency Diamond (Cargo & uv) ===
Tool availability: cargo=True, uv=True
Cargo offline lockfile generation: exit_code=0, lockfile_exists=True
Cargo.lock pins lib_c 1.3.0: True
uv offline lockfile generation: exit_code=0, lockfile_exists=True
uv.lock pins lib-c 1.3.0: True
Custom PubGrub selects lib_c 1.3.0
PASS: Cargo, uv, and the custom solver agree on lib_c 1.3.0 for a single-candidate path-dependency diamond.

=================================================================
ALL SCENARIOS PASSED DETERMINISTICALLY.
=================================================================
```

### Analysis of the Verified Scenarios

1. **Step 1 (term algebra):** caret, tilde, exact, complement, and intersection work on symbolic intervals, with no list of versions.
2. **Scenario A (compatible diamond):** `pkg-a` requires `pkg-c ^1.0.0` and `pkg-b` requires `pkg-c ^1.2.0`.
   The solver picks `pkg-c 1.3.0`, the highest release inside both ranges, with zero conflicts.
3. **Scenario B (conflicting diamond):** the highest `pkg-a 1.1.0` is tried first and forces `pkg-c = 2.0.0`; `pkg-b 1.0.0` forces `pkg-c = 1.0.0`.
   The counters read `conflicts=1`, `backjumps=1`, `learned_clauses=0`: the conflicting incompatibility already had one term at the top level, so no resolution step ran and the conflict clause itself was the asserting clause.
4. **Scenario C (multi-tier):** two backjumps and three resolution steps converge on the `1.0.0` stack with `helper 2.0.0`.
5. **Scenario D (unsatisfiable):** `auth-service` needs `crypto-lib` in `[2.0.0, 3.0.0)` and `payment-gateway` needs it in `[1.0.0, 2.0.0)`.
   The solver raises `PubGrubResolutionError` whose message lists all five root facts.
6. **Step 6 (cross-tool):** the lab builds a path-dependency diamond, runs `cargo generate-lockfile --offline` and `uv lock --offline`, and asserts exit code 0, an existing lockfile, `lib_c` or `lib-c` pinned at `1.3.0`, and the same pick from the custom solver.
   Each graph has exactly one candidate for the shared dependency, so this proves lockfile plumbing and agreement on a trivial diamond, not agreement on hard conflicts.

Two more walkthrough blocks support the interview answers and the Failure Modes table (`darwin-arm64`, as of 2026-12).

```text
=== Walkthrough 5: Predict-the-Output Registry (app, alpha, beta, shared) ===
  alpha: 1.0.0
  app: 1.0.0
  beta: 1.0.0
  shared: 1.0.0
decisions=6, derivations=5, conflicts=1, learned_clauses=0, backjumps=1

=== Walkthrough 6: A Dependency Cycle Resolves ===
  app: 1.0.0
  lib-x: 1.0.0
  lib-y: 1.0.0
decisions=3, conflicts=0
```

## Comparing Against Cargo and uv

The lab's cross-tool step is only a plumbing check.
The real differences are in what each tool documents.

| Behavior | Cargo | uv | This lab |
| :--- | :--- | :--- | :--- |
| Solver | Own backtracking resolver; pseudo-code on the resolver page. | `pubgrub-rs`; the `pubgrub-rs` README also calls itself the "designated replacement for cargo's solver", which is intent, not Cargo's current state. | Teaching PubGrub. |
| Candidate order | "Generally, Cargo prefers the highest version currently available", and `Cargo.lock` versions get the highest priority when present. | "By default, uv tries to use the latest version of each package"; `--resolution lowest` and `lowest-direct` change it; lockfile and installed versions are preferred first. | Highest first. |
| Package order | `pick_next_dep` in the pseudo-code; the page says the walk order affects both unification and how much the resolver backtracks. | Root and URLs, then `==` singletons, then highly conflicting packages, then the rest, each in first-seen order; two packages that conflict five times swap order. | Fewest candidate versions first. |
| Two incompatible majors of one crate | Allowed: "two different versions (e.g. 0.6.5 and 0.7.3) will be resolved and built". | One version per package per environment: "Python only allows one version of each package". | One version per package. |
| Unifiable but conflicting ranges | Error: "If two compatible versions cannot be unified because of conflicting version requirements, Cargo will error." | A resolution failure with a PubGrub explanation. | `PubGrubResolutionError`. |
| `links` key | The resolver tries to find a graph with one instance of each `links` name and errors if it cannot. | Not applicable. | Not modeled. |
| Pre-releases | Requirements "exclude pre-release versions, such as `1.0.0-alpha`, unless specifically asked for". | Default `if-necessary`: stable first, pre-release only when every stable candidate is rejected. | No gate (see Failure Modes). |
| Yanked releases | Ignored unless already in `Cargo.lock` or requested with `cargo update --precise`. | Not covered by this note. | Not modeled. |
| Environment variation | Platform-specific dependencies are resolved "as-if all platforms are enabled"; the resolver ignores the `cfg` expression. | Forking resolver: "whenever there are multiple requirements for a package with different markers, the resolution is split", stored in one universal `uv.lock`. | Not modeled. |
| Features | The lockfile graph is built as if all features of all workspace members were enabled; a second run computes the features actually used. | Extras are separate packages in the error messages (for example `project[extra1]`). | Not modeled. |
| Language-version awareness | Resolver `"3"` makes `resolver.incompatible-rust-versions` default to `fallback`, which prefers versions whose Rust version is not above yours but never errors on that alone. | Dependency versions whose `requires-python` minimum is higher than the project's are rejected, upper bounds are ignored, and a rejection can fork the resolution on the Python version. | Not modeled. |

Three uv details are worth the rebuild effort because they change what a lockfile promises.

- **Forks and lockfile stability.** Where a fork splits depends on the order packages are seen, which depends on preferences such as the existing `uv.lock`.
  uv writes the `resolution-markers` of each fork into the lockfile and reuses them on the next run, so that "the resolution is stable".
  Forks with identical packages are merged to keep their number low, and `uv lock -v` logs `Splitting resolution on ...`.
- **Metadata consistency.** uv requires every wheel of one package version on an index to have the same `Requires-Dist`, and says that for `numpy 2.3.2`, which has 73 wheels, it would otherwise need 73 requests for metadata instead of one.
  It also requires a source distribution to build into the same metadata each time, because otherwise a lock made from one build could fail to install from another, and re-resolving at install time "would both be a reproducibility problem ... and a security concern".
- **Cost center.** "The slowest part of resolution in uv is loading package and version metadata, even if it's cached", and "For most resolutions, the resolver doesn't need to backtrack".
  The uv pages read for this note do not document how metadata is fetched when an index lacks standalone metadata, so this note makes no claim about wheel range requests or a PEP 658 fallback.

## Rollback Procedure

When an updated dependency breaks resolution in CI or production, undo in this order.

1. **Restore the previous lockfile** from version control:
   ```bash
   git checkout HEAD~1 -- Cargo.lock uv.lock   # fails if a file did not exist in HEAD~1; name only the lockfiles you have
   ```
2. **Pin the offending upper bound** in the root manifest so the solver stops picking the broken release:
   ```toml
   [dependencies]
   crypto-lib = ">=1.0.0, <2.0.0"
   ```
3. **Use the tool's targeted mechanism** rather than hand-editing a lockfile.
   - Cargo: `cargo update <spec> --precise <version>` sets one package to one version (the spec is positional; `--precise` is documented on the `cargo update` page).
     `[patch.crates-io]` in the workspace root manifest replaces a source with a path or git copy; the Cargo Book says Cargo only reads patch settings from the manifest at the root of the workspace.
   - uv: set `override-dependencies` under `[tool.uv]` in `pyproject.toml` (for example `override-dependencies = ["crypto-lib<2"]`), then run `uv lock`.
     The `--override` option exists in `uv pip compile`, `uv pip install`, `uv tool install`, and `uv tool run`, and `uv lock` has no such option (checked against the `uv lock` section of the CLI reference, as of 2026-12).
4. **Verify the lockfile did not drift**: `cargo build --locked` errors if "Cargo attempted to change the lock file", and `uv sync --locked` exits with an error if the lockfile is missing or needs an update.
5. **Verify clean resolution offline** where the index is mirrored, with `cargo generate-lockfile --offline` or `uv lock --offline`, before merging.

If you maintain your own solver, the rollback unit is the registry snapshot, not the learned clauses: discard the solver state and rebuild it from the restored snapshot (see the stale-clause row below).

## Failure Modes of the Procedure

| Failure Mode | Trigger Mechanism | Diagnostic Indicator | Remediation Runbook |
| :--- | :--- | :--- | :--- |
| Unbounded wildcard explosion | A manifest uses `*` or open ranges across many releases. | Many speculative decisions per package before the first conflict; `decisions` and `backjumps` climb. | Lint against unbounded ranges and require lower bounds. |
| Inert no-versions clause (livelock) | The term relation enumerates released versions, so a positive term over a range with no release is `CONTRADICTED` and a `NO_VERSIONS` clause never fires. | The same `NO_VERSIONS` description is added again and again and the process spins at 100 percent CPU; Walkthrough 7 shows `right has no versions matching <1.0.0 \|\| >1.0.0` added more than 50 times. | Evaluate terms by range algebra (assignment subset of term means satisfied); this fix is untested in the lab. Add a budget or `should_cancel` hook so a bug becomes an error. |
| Non-idempotent derivation (cycle hang) | `lib-x` requires `lib-y` and `lib-y` requires `lib-x`, and the solver appends a derivation on every rescan. | Propagation never reaches a fixpoint and the trail grows. | Derive only when the forced range strictly narrows what is allowed. The lab resolves this cycle in 3 decisions with 0 conflicts (Walkthrough 6). |
| Caret on `0.x` | A requirement `^0.2.1` and an upstream `0.3.0`. | The range is `>=0.2.1, <0.3.0`, so no solver can pick `0.3.0`. | Update the dependent's manifest after checking the API change. |
| Wrong backjump level | Jumping to a level other than the highest among the other terms. | Too low: valid work is discarded and a solvable graph can look unsatisfiable. Too high: the learned clause is not unit and the conflict recurs. | Use the maximum level across the learned clause's remaining terms. |
| Lexical pre-release ordering | Pre-release identifiers compared as strings, as in the lab's `SemVer.__lt__`. | `1.0.0-alpha.10 < 1.0.0-alpha.2` is `True` in Walkthrough 1; SemVer 2.0.0 item 11 requires digits-only identifiers to be compared numerically. | Split on `.`, compare numeric identifiers as integers, rank numeric below alphanumeric, and rank a longer set above a shorter one when the prefix is equal. |
| Pre-release leak | A range check with no pre-release gate. | `^1.0.0` contains `1.0.1-alpha` in Walkthrough 1. | Gate pre-releases as your ecosystem does (Cargo excludes them unless requested; uv defaults to `if-necessary`) before candidate selection. |
| Incomplete stop rule | Resolution ends before one term remains at the conflict level, or the satisfier test is skipped. | Non-asserting learned clauses; propagation after the backjump derives nothing new and the solver repeats the same decision. | Continue resolving while more than one term sits at the top level and the latest assignment has a cause. |
| Non-canonical ranges | Two representations of one set, such as `2 <= v < 2` stored as an interval instead of as empty. | Equality tests on terms fail, so satisfaction checks give wrong answers (the `pubgrub-rs` guide's warning). | Normalize on every construction and intersection; return the empty range for an empty result. |
| Stale learned clause | A learned incompatibility is reused against a different registry snapshot. | A solvable graph is reported unsatisfiable, or a removed release stays excluded. | Treat incompatibilities as valid only for the registry they were derived from; rebuild per resolution. |

> [!warning] Pitfalls
> - **Registry-dependent relations:** range intersection and complement are symbolic, but `Term.relation` enumerates released versions.
>   A relation can change when a release is published (Walkthrough 2 shows it), every check is linear in the number of versions, and Step 8 shows it can prevent termination.
> - **Pre-release matching:** SemVer defines precedence but no range syntax, and ecosystems gate pre-releases differently.
>   This lab gates none, so do not copy its parser into a real resolver.
> - **Flat explanations:** the lab's leaf-conflict message lists facts and does not number causal steps.
>   Do not present it as equal to the `Because X and Y, Z` output of Dart pub.
> - **Decisions versus derivations:** a decision is a guess that opens level `L+1`.
>   A derivation is forced by a unit incompatibility and stays at level `L`.
>   Mixing them up corrupts backjump levels.
> - **Root level off by one:** the lab decides the root at level 1, the spec excludes the root from level counting.
>   Compare traces from two implementations with that offset in mind.
> - **A passing suite is not a faithful solver:** all four scenarios and the cycle test passed while one of five specification examples looped forever.
>   Run the published examples of any algorithm you reimplement.
> - **Greedy per package, not globally best:** highest-first candidate order picks the newest version of each package it decides, which is not a global optimum, and it differs from Go's Minimal Version Selection (see [[Paper-PubGrub-and-Minimal-Version-Selection]]).

## At Scale

Between a single developer and a fleet of 1,000 to 50,000 engineers, the cost of resolution moves from solver CPU to metadata access, cache coherence, and policy.

1. **Metadata dominates.** The uv resolver page says the slowest part of resolution is loading package and version metadata, even when cached.
   That is why uv separates the solver from I/O (it prefetches metadata of newly added requirements in the background) and why `pubgrub-rs` gives the solver only a few questions to ask a provider (`prioritize`, `choose_version`, `get_dependencies`).
   Decision rule: put index latency and cache hit rate on the dashboard before you tune the solver, and add a solver profile only when the metadata layer is already warm.
2. **Environment forks.** Python markers such as `sys_platform == "linux"` make one answer per environment.
   uv documents a forking resolver that splits resolution when requirements for a package carry different markers and keeps the result in one universal `uv.lock`, with `resolution-markers` recorded so a later run does not move the fork points.
   Decision rule: if you support several platforms, prefer a universal lockfile to one lockfile per platform, because separate files drift.
3. **The lockfile is the persistent state.**
   What production tools persist is the lockfile and cached index metadata, not learned incompatibilities, and a learned incompatibility is valid only for the registry snapshot it came from.
   Decision rule: commit the lockfile, fail CI on drift (`cargo build --locked`, `uv sync --locked`), and refresh it on a schedule.
   Consumers of the lockfile such as remote caches are covered in [[Capstone-Hermetic-Cached-Monorepo-Build]], and lockfile storage and offline mirrors in [[Lockfiles-Vendoring-and-Offline-Mirrors]].
4. **Index policy is a security control.**
   uv's default `first-index` strategy stops at the first index that has the package, which its docs describe as meant to prevent dependency confusion, and `unsafe-best-match` exposes that risk.
   The Cargo Book's Specifying Dependencies page documents only per-dependency registry selection, `registry = "name"` naming a registry configured in `.cargo/config.toml`, and no name-prefix routing.
   The attack class is covered in [[Dependency-Confusion-Typosquatting-and-Registry-Attacks]], and provenance and signing sit downstream, in [[Capstone-Polyglot-Packaging-and-Release-Pipeline]].
5. **Lowest-version resolution is a test.**
   Running `uv lock --resolution lowest-direct` (the option is documented for `uv lock`) in CI checks that your declared lower bounds are true, which Go's MVS gets by construction.
6. **Make a solver bug an error.**
   `pubgrub-rs` provides `should_cancel`, called "fairly regularly during the resolution", whose `Err` terminates resolution, for "a timeout, or ... user feedback if things are taking a while".
   A fleet-wide resolver needs the equivalent, because Step 8's failure is silent: no exception, no output, only a pinned CPU.
   Decision rule: every solver entry point gets a wall-clock deadline and a conflict budget, and a timeout is reported with the package the solver was working on.

> [!tip] Practice Drill
> Copy `code/11-Arena-and-Capstones/capstone_pubgrub_resolver/` into a scratch directory.
> Part 1: add a package `feature-flag` with versions `1.0.0` and `2.0.0`.
> Make `pkg-a 1.0.0` require `feature-flag = 1.0.0` and `pkg-b 1.0.0` require `feature-flag = 2.0.0`.
> Add a scenario to `test_resolver.py` that calls `solver.solve` and expects `PubGrubResolutionError`, and assert the message names `pkg-a`, `pkg-b`, and `feature-flag`.
> Then make it failing on purpose: delete the `pkg-b` requirement and confirm the scenario fails.
> Part 2: make the specification's "Conflict Resolution With a Partial Satisfier" example terminate.
> Change `Term.relation` (or the `NO_VERSIONS` handling in `solve`) so the clause is satisfied by range containment, rerun `walkthrough.py`, and aim for the spec's mapping `target 2.0.0`, `foo 1.0.0`, and `root 1.0.0`.
> The fix may expose further gaps, such as the missing previous-satisfier rule; treat each one as part of the drill, and find which row of Step 7 explains it.
> Then check that Scenarios A to D and Walkthroughs 1 to 6 still print what the note shows.
> Extension: implement the previous-satisfier stop rule from Step 7 and compare its `learned_clauses` counts with the lab's on Scenario C.
> For the surrounding practice plan, see [[Toolchain-24-Week-Mastery-Plan]], and for incident-style drills see [[Production-Incident-Simulation-Drills]].

## Interview Questions

> [!question] L5
> How does PubGrub represent a package dependency as a logical clause?
>
> > [!success]- Answer
> > As an incompatibility: a set of terms that cannot all be true.
> > If `A 1.0.0` depends on `B >= 2.0.0`, the incompatibility is `{A = 1.0.0, not B >= 2.0.0}`.
> > In CNF that is $(A \neq 1.0.0) \lor (B \geq 2.0.0)$.
> > Once `A = 1.0.0` is on the trail, the first term is satisfied and the second is the only open one, so the clause is unit and the solver must derive `B >= 2.0.0`.

> [!question] L5
> What does unit propagation do, and why run it before every decision?
>
> > [!success]- Answer
> > It derives forced assignments.
> > When every term of an incompatibility but one is satisfied by the trail, the remaining term cannot be allowed to become true, so the solver adds its negation as a derivation with that incompatibility as the cause.
> > Running it to a fixpoint before each decision removes branches that are already impossible, and any conflict it finds is found at the cheapest possible point.

> [!question] L5
> Why is a negative term `not foo ^1.0.0` not the same as a positive term over the complement range?
>
> > [!success]- Answer
> > A negative term is also true when no version of `foo` is selected at all.
> > A positive term over the complement says a version of `foo` outside `^1.0.0` is selected.
> > The distinction is what makes a dependency mean "`bar` must be selected": if `foo ^1.0.0` is selected and `bar` is absent, `not bar ^2.0.0` is true, both terms of `{foo ^1.0.0, not bar ^2.0.0}` are true, and the incompatibility is violated.
> > Both the Dart spec and the `pubgrub-rs` guide make this point.

> [!question] L6: Predict the Output
> A root package `app 1.0.0` depends on `alpha ^1.0.0` and `beta ^1.0.0`.
> The registry has `alpha 1.1.0` (requires `shared = 2.0.0`), `alpha 1.0.0` (requires `shared = 1.0.0`), `beta 1.0.0` (requires `shared = 1.0.0`), and `shared 1.0.0` and `2.0.0`.
> Does the lab's solver resolve, how many conflicts does it hit, and what is the mapping?
>
> > [!success]- Answer
> > It resolves, after exactly one conflict.
> > The highest candidate, `alpha 1.1.0`, forces `shared = 2.0.0`, while `beta 1.0.0` forces `shared = 1.0.0`.
> > Those cannot both hold, so the solver backjumps past the `alpha 1.1.0` decision and takes `alpha 1.0.0`.
> > Final mapping: `alpha 1.0.0`, `app 1.0.0`, `beta 1.0.0`, `shared 1.0.0`.
> > Walkthrough 5 printed `decisions=6, derivations=5, conflicts=1, learned_clauses=0, backjumps=1` (`darwin-arm64`, as of 2026-12).
> > The order in which `alpha`, `beta`, and `shared` are decided depends on the package-selection heuristic (fewest candidate versions first in the lab), so do not rely on a fixed trail order.

> [!question] L6: Predict the Output
> In the Dart spec's "Avoiding Conflict During Decision Making" example, `root` requires `foo ^1.0.0` and `bar ^1.0.0`, and `foo 1.1.0` requires `bar ^2.0.0`.
> What does the spec's algorithm do with `foo 1.1.0`, and how does the lab's conflict count compare?
>
> > [!success]- Answer
> > The spec never decides `foo 1.1.0`.
> > When it considers the version, it adds `{foo >=1.1.0, not bar ^2.0.0}`, sees that deciding `foo 1.1.0` would satisfy it (because `bar ^1.0.0` already satisfies `not bar ^2.0.0`), and ends decision making without a decision.
> > Propagation then derives `not foo >=1.1.0`, and the decisions are `foo 1.0.0` then `bar 1.1.0`, with no conflict.
> > The lab always decides first, so it hits the conflict and backjumps: Walkthrough 7 printed `decisions=5, conflicts=1, learned_clauses=0, backjumps=1` with the same final mapping (`darwin-arm64`, as of 2026-12).

> [!question] L6: Debug This
> A homemade resolver loops forever on `lib-x 1.0.0` (requires `lib-y >= 1.0.0`) and `lib-y 1.0.0` (requires `lib-x >= 1.0.0`).
> What is the bug?
>
> > [!success]- Answer
> > Derivation is not idempotent.
> > When `lib-x` is selected, propagation derives `lib-y >= 1.0.0`; `lib-y`'s clause then derives `lib-x >= 1.0.0`, which the trail already implies, and the engine appends it again on the next rescan.
> > The fix is to append a derivation only when it strictly narrows what is still allowed, for example when the intersection leaves fewer released versions than the current range.
> > A cycle is not an error: with that guard the lab resolves `app -> lib-x -> lib-y -> lib-x` to `lib-x 1.0.0` and `lib-y 1.0.0` in 3 decisions with no conflicts (Walkthrough 6, `darwin-arm64`, as of 2026-12).

> [!question] L6
> Why resolve a conflict back to a single term at the conflict level, instead of learning the first conflicting incompatibility and jumping?
>
> > [!success]- Answer
> > The goal is a learned clause that becomes unit after the backjump, so that the next propagation immediately forces a new assignment and the search cannot repeat the same decision.
> > In SAT terms, resolving until one literal of the conflict level remains gives an asserting clause (the first unique implication point), and the backjump goes to the highest level among its other literals.
> > The `pubgrub-rs` guide states the same two guarantees: the root cause incompatibility is almost satisfied after backtracking, and the following derivations differ from before.
> > The Dart spec phrases the stop rule differently: it stops when the satisfier is a decision or when the previous satisfier sits at a different level than the satisfier, then backtracks to the previous satisfier's level.
> > The lab uses the SAT form, which is simpler and can be less precise (Step 7).

> [!question] L7: Debug This
> A solver passes every test in its suite, including diamonds, cycles, and an unsatisfiable case, then never returns on the specification's partial-satisfier example, using 100 percent of one core.
> A profiler shows the time in unit propagation.
> What do you check first, and what is the fix?
>
> > [!success]- Answer
> > Check whether the propagation loop is being re-entered with an unchanged trail and a growing incompatibility list, because that is a livelock and not slow search.
> > In the lab the cause is that `solve` adds an identical `NO_VERSIONS` incompatibility on every iteration: the term relation enumerates released versions, so a positive term over a range that holds no release is `CONTRADICTED`, the clause never fires, and `_choose_package` returns the same package again.
> > Walkthrough 7 shows the same description added more than 50 times before the budget stops it (`darwin-arm64`, as of 2026-12).
> > The fix to try is to make the clause fire: evaluate terms by range algebra, so the assignment's range is a subset of the term and the incompatibility is satisfied, which starts conflict resolution (this fix is untested in the lab).
> > Also add a deadline or conflict budget (`should_cancel` in `pubgrub-rs`), so the next such bug fails fast.

> [!question] L7
> Explain how a caret requirement behaves on `0.x` versions, and why this matters for the solver.
>
> > [!success]- Answer
> > SemVer item 4 says major version zero is for initial development where anything may change, and SemVer defines no range syntax, so caret is an ecosystem convention.
> > Cargo defines compatibility by the leftmost non-zero component: `^1.2.3` is `>=1.2.3, <2.0.0`, `^0.2.3` is `>=0.2.3, <0.3.0`, `^0.0.3` is `>=0.0.3, <0.0.4`, and the partial forms `^0.0` and `^0` are `<0.1.0` and `<1.0.0`.
> > The lab prints the first three (Walkthrough 1) and rejects partial versions.
> > For the solver, the upper bound is the only thing that changes, so a `0.x` crate with many breaking minors produces many narrow, mutually exclusive ranges and more conflicts than a stable `1.x` crate.

> [!question] L7
> Design a dependency-resolution policy for 20,000 developers that limits dependency confusion and drift.
>
> > [!success]- Answer
> > Three layers.
> > 1. **Index routing:** in Cargo, name the registry per dependency with `registry = "corp"`, since there is no prefix routing.
> >    In uv, mark the private index `explicit = true`, pin internal packages to it with `[tool.uv.sources]`, keep the default `first-index` strategy, and avoid `unsafe-best-match`.
> > 2. **Lockfile enforcement:** fail CI on drift with `cargo build --locked` and `uv sync --locked`.
> >    Both exit with an error when the lockfile would change.
> > 3. **Supply-chain gating:** a merge-queue check that rejects new unpinned transitive dependencies, with provenance verified at publish time (see [[Capstone-Polyglot-Packaging-and-Release-Pipeline]]).
> > Downside: every one of these adds friction to a developer adding a dependency, so measure the time-to-first-dependency and keep an exception path.

> [!question] L7
> Why does the Dart spec define a "previous satisfier", and what is lost if you skip it?
>
> > [!success]- Answer
> > The satisfier is the earliest assignment that makes the conflict incompatibility satisfied.
> > The previous satisfier is the earliest assignment before it that would satisfy the incompatibility together with the satisfier.
> > If they sit at different decision levels, the incompatibility will be unit after backtracking to the previous satisfier's level, so conflict resolution can stop and return it as the learned fact.
> > If they sit at the same level, resolving further with the satisfier's cause produces a tighter incompatibility.
> > Skipping the test and using "one term at the top level" works for plain SAT literals, but PubGrub terms are ranges, so one package can have several assignments that together satisfy a term (the spec's example is `shared <2.0.0` and `shared >=1.0.0` jointly satisfying `shared ^1.0.0`), and the lab's term-by-term level lookup can stop earlier or later than the spec would.

> [!question] L8+
> A uv lockfile resolved on one machine fails to reproduce on another with a different set of forks.
> Explain how that can happen and what uv does about it.
>
> > [!success]- Answer
> > In a forking resolver the split points depend on the order in which packages are seen, which depends on preferences such as the existing `uv.lock`.
> > So the same requirements can be solved with different forks when the preferences differ, and a second resolution can find a different solution than the one written to the lockfile.
> > uv writes the `resolution-markers` of each fork, and of each package that diverges between forks, into the lockfile and reuses those forks on the next resolution, adding new ones only when requirements change.
> > A second, separate source of drift is inconsistent metadata: if a source distribution builds into different dependencies on different machines, the lock cannot be installed soundly, which is why uv requires consistent metadata and says it is not aware of a major package that violates it.

> [!question] L8+
> Compare PubGrub with Go's Minimal Version Selection across correctness, stability, and organizational scaling.
>
> > [!success]- Answer
> > PubGrub treats requirements as ranges, can express upper bounds and exclusions, searches with backtracking and learning, and by usual candidate order picks the newest compatible version of each package it decides.
> > That absorbs patch releases automatically, and it needs a lockfile for reproducibility and can take exponential time on adversarial graphs.
> > MVS, as Cox describes it, treats a requirement as a minimum version, "never a maximum version or a list of incompatible later versions", and selects the oldest version that satisfies all of them.
> > It is deterministic and linear-time, and the build is reproducible from the module requirements without a separate lockfile, because the answer is exactly the versions the requirements name.
> > Cox shows it stays tractable because its formulas sit in the intersection of three of Schaefer's six tractable classes (2-SAT, Horn-SAT, and dual-Horn-SAT), and that an extension such as excluding a version keeps the uniqueness and minimality properties only if its constraints stay expressible as both Horn and dual-Horn formulas.
> > Its limits: security updates arrive only when someone raises a minimum, and there is no search whose conflict analysis could produce a PubGrub-style explanation.
> > At scale, MVS removes the resolver as a performance problem and a source of drift, and PubGrub gives flexibility and better diagnostics when constraints collide (see [[Paper-PubGrub-and-Minimal-Version-Selection]]).

> [!question] L8+
> uv uses PubGrub and Cargo does not.
> What would you have to change in Cargo's world to switch, and what would you keep?
>
> > [!success]- Answer
> > Cargo allows two semver-incompatible versions of the same crate in one graph, enforces a single `links` instance per name, treats pre-releases and yanked releases specially, and has resolver versions that change feature unification and MSRV behavior.
> > Inference, not documented: a PubGrub core models one version per package, so Cargo would need a package identity that includes the compatible-range bucket (so `0.6.5` and `0.7.3` are different packages) and a provider that encodes `links`, yanked, and pre-release rules in `choose_version` and `get_dependencies`.
> > The `pubgrub-rs` provider also has a custom incompatibility type (`M`) for reasons outside versions, such as a disabled build or no cache, which is the hook for the rules above.
> > The `pubgrub-rs` README calls itself the designated replacement for Cargo's solver, which is an intention and not Cargo's present state, and this note did not check Cargo's source for a migration status.
> > What you keep is the lockfile contract and `--locked`, since users depend on them and not on the algorithm.

## Further Reading

- Natalie Weizenbaum, PubGrub: Next-Generation Version Solving, https://nex3.medium.com/pubgrub-2fb6470504f.
  The original description of the algorithm and of derivation-tree error reporting (this page returned HTTP 403 to an automated fetch, so the note relies on the spec and the `pubgrub-rs` README for what it says).
- Dart pub solver specification, https://github.com/dart-lang/pub/blob/master/doc/solver.md.
  The normative text: terms, incompatibilities, satisfier and previous satisfier, conflict resolution, the error-reporting procedure, six worked examples (five of them used in Step 8), and the differences from CDCL.
- `pubgrub-rs` guide, https://pubgrub-rs-guide.pages.dev/internals/overview.html.
  The same algorithm in Rust terms, including the canonical-range requirement and why incompatibilities are never backtracked.
- `pubgrub-rs` `DependencyProvider`, https://docs.rs/pubgrub/latest/pubgrub/trait.DependencyProvider.html.
  The current provider contract: `prioritize`, `choose_version`, `get_dependencies`, `should_cancel`.
- uv resolver internals, https://docs.astral.sh/uv/reference/internals/resolver/.
  How uv uses `pubgrub-rs`, prioritizes packages, forks on markers, requires consistent metadata, and why metadata loading dominates.
- The Cargo Book, Dependency Resolution, https://doc.rust-lang.org/cargo/reference/resolver.html.
  Cargo's backtracking pseudo-code, version preference, `links`, yanked releases, features, and resolver versions.
- Tom Preston-Werner, Semantic Versioning 2.0.0, https://semver.org/.
  Item 11 defines precedence, including numeric comparison of pre-release identifiers; it defines no range syntax.
- Joao Marques-Silva and Karem A. Sakallah, GRASP, IEEE Transactions on Computers, 1999.
  One of the two independent origins of conflict-driven learning and non-chronological backjumping (the other is Bayardo and Schrag's relsat, AAAI 1997), with Chaff (DAC 2001) as the engineering milestone.
- Russ Cox, Minimal Version Selection, https://research.swtch.com/vgo-mvs.
  The alternative design that avoids search by selecting minimums, with the SAT-tractability argument.

## Related

- Prerequisites: [[Dependency-Resolution-SAT-PubGrub-and-MVS]], [[Paper-PubGrub-and-Minimal-Version-Selection]], [[Diamond-Dependency-and-Incompatible-ABI-Mitigation]]
- Next: [[Capstone-Unix-Shell-with-Job-Control]]
- See also: [[02-Programming-Languages/Python/Python-Backend-Interview-Prep/02-Python-Core|02 Python Core]]
- Lab: `code/11-Arena-and-Capstones/capstone_pubgrub_resolver/`
