---
type: paper
track: [sde, distinguished, low-latency, quant-dev]
level:
status: solid
last_reviewed:
sources:
  - "Natalie Weizenbaum, PubGrub: Next-Generation Version Solving, Medium, 2018-04-02 (read from the Wayback Machine capture, because the live page returns HTTP 403 to scripted fetches), https://medium.com/@nex3/pubgrub-2fb6470504f"
  - "Natalie Weizenbaum and Dart pub contributors, Version Solving (doc/solver.md), dart-lang/pub master branch, 2018-2026, https://github.com/dart-lang/pub/blob/master/doc/solver.md"
  - "Natalie Weizenbaum, Upgrade the version solver's algorithm (PR #1758, opened 2017-12-08, merged 2018-01-10), dart-lang/pub, https://github.com/dart-lang/pub/pull/1758"
  - "Russ Cox, Minimal Version Selection (Go and Versioning, Part 4), research!rsc, 2018-02-21, https://research.swtch.com/vgo-mvs"
  - "Russ Cox, Go += Package Versioning (Go and Versioning, Part 1), research!rsc, 2018-02-20, https://research.swtch.com/vgo-intro"
  - "Russ Cox, Semantic Import Versioning (Go and Versioning, Part 3), research!rsc, 2018-02-21, https://research.swtch.com/vgo-import"
  - "Russ Cox, Version SAT, research!rsc, 2016-12-13, https://research.swtch.com/version-sat"
  - "The Go Authors, Go Modules Reference (Minimal version selection, exclude directive, Module graph pruning, Lazy module loading, go directive, go.sum files), go.dev, 2026, https://go.dev/ref/mod"
  - "The Go Authors, Go 1.11, 1.16, 1.17, and 1.21 Release Notes, and Release History, go.dev, https://go.dev/doc/devel/release"
  - "Russ Cox et al., cmd/go: add package version support to Go toolchain (proposal issue #24301, label Proposal-Accepted, closed 2018-07-17), golang/go, https://github.com/golang/go/issues/24301"
  - "The Cargo Team, The Cargo Book: Dependency Resolution and Unstable Features (minimal-versions, direct-minimal-versions), Rust Project, 2026, https://doc.rust-lang.org/cargo/reference/resolver.html"
  - "Astral Software, uv documentation: Resolver internals and Resolution concepts (resolution strategy), Astral, 2026, https://docs.astral.sh/uv/reference/internals/resolver/"
  - "pubgrub-rs contributors, pubgrub README, pubgrub-rs/pubgrub dev branch, 2026, https://github.com/pubgrub-rs/pubgrub"
  - "RubyGems team, Bundler v2.4: new resolver, gems with Rust extensions, and more, RubyGems Blog, 2023-01-31, https://blog.rubygems.org/2023/01/31/bundler-v2-4.html"
  - "Microsoft, vcpkg Versioning concepts (Minimum versioning), Microsoft Learn, 2026, https://learn.microsoft.com/en-us/vcpkg/users/versioning.concepts"
  - "Poetry contributors, src/poetry/mixology (version_solver.py, incompatibility.py, partial_solution.py), python-poetry/poetry main branch, 2026, https://github.com/python-poetry/poetry/tree/main/src/poetry/mixology"
  - "Swift Package Manager contributors, Sources/PackageGraph/Resolution/PubGrub, swiftlang/swift-package-manager main branch, 2026, https://github.com/swiftlang/swift-package-manager/tree/main/Sources/PackageGraph/Resolution/PubGrub"
  - "Pietro Abate, Roberto Di Cosmo, Georgios Gousios, Stefano Zacchiroli, Dependency Solving Is Still Hard, but We Are Getting Better at It, IEEE SANER 2020, pp. 547-551, https://arxiv.org/abs/2011.07851"
  - "Natalie Weizenbaum, PubGrub essay, Wayback Machine capture used for verification, https://web.archive.org/web/2021/https://medium.com/@nex3/pubgrub-2fb6470504f"
  - "dart-lang/pub doc/solver.md raw text used for verification, https://raw.githubusercontent.com/dart-lang/pub/master/doc/solver.md"
  - "The Go Authors, Go 1.16 Release Notes (module-aware mode on by default), https://go.dev/doc/go1.16"
  - "The Go Authors, Go 1.21 Release Notes (go line as a strict minimum), https://go.dev/doc/go1.21"
  - "The Cargo Team, The Cargo Book, Unstable Features, https://doc.rust-lang.org/nightly/cargo/reference/unstable.html"
  - "Astral Software, uv documentation: Resolution, https://docs.astral.sh/uv/concepts/resolution/"
  - "Dart team, pub glossary (lockfile, pubspec.lock), dart.dev, https://dart.dev/tools/pub/glossary"
  - "Dart team, dart pub get, dart.dev, https://dart.dev/tools/pub/cmd/pub-get"
  - "Poetry contributors, Basic usage (Installing without poetry.lock), python-poetry.org, https://python-poetry.org/docs/basic-usage/"
  - "RubyGems team, Dependency resolution and bundle install reference, RubyGems Guides, https://guides.rubygems.org/dependency-resolution/ and https://guides.rubygems.org/command-reference/bundle-install/"
  - "Swift Package Manager contributors, PubGrub resolver directory listing (GitHub contents API), https://api.github.com/repos/swiftlang/swift-package-manager/contents/Sources/PackageGraph/Resolution/PubGrub"
  - "dart-lang/pub PR #1758 and golang/go issue #24301 metadata (GitHub REST API), https://api.github.com/repos/dart-lang/pub/pulls/1758 and https://api.github.com/repos/golang/go/issues/24301"
---

# Paper: PubGrub and Minimal Version Selection (Weizenbaum 2018, Cox 2018)

> [!summary] Scope
> Owns the comparative analysis of modern software dependency resolution algorithms, contrasting Natalie Weizenbaum's PubGrub specification with Russ Cox's Minimal Version Selection.
> Dissects Conflict-Driven Clause Learning version solving with human-readable error derivation trees in PubGrub versus deterministic polynomial-time high-water-mark resolution in MVS.
> Grounds dependency resolution concepts and package management in the packaging pillar.

> [!summary] Claim:
> Both 2018 works start from the same fact, that choosing one version per package is NP-complete in general, and answer it in opposite ways.
> PubGrub keeps the hard problem and attacks it with Conflict-Driven Clause Learning (CDCL) lifted from single Boolean variables to version ranges, so each conflict is learned once as an incompatibility, and the chain of learned incompatibilities doubles as a proof that can be printed as an error message.
> Minimal Version Selection (MVS) changes the problem: if a dependency may only say "at least version V" and newer releases must stay backward compatible, every build constraint is a Horn, dual-Horn, and 2-CNF clause, so the answer is a graph reachability followed by "keep the highest version per module", with no search and no lock file.
> PubGrub buys expressiveness (upper bounds, conflicts) and good failure reports and pays with worst-case exponential time; MVS buys predictability and speed and pays by being unable to say "incompatible with D 1.6" at all.

```mermaid
flowchart TD
    P["Version selection:<br/>one version per package,<br/>dependencies hold"] --> Q{"What may a dependency say?"}
    Q -->|"any range, including<br/>upper bounds and conflicts"| NP["NP-complete (Cox, Version SAT)<br/>search is unavoidable"]
    Q -->|"only: at least version V<br/>(import compatibility rule)"| H["Horn + dual-Horn + 2-CNF<br/>no search needed"]
    NP --> PG["PubGrub<br/>unit propagation, decisions,<br/>conflict resolution on version ranges"]
    PG --> LRN["learn incompatibility,<br/>backjump, never repeat the dead end"]
    PG --> ERR["failure: walk the derivation DAG<br/>and print a proof in English"]
    H --> MVS["MVS<br/>reachability over go.mod graph,<br/>highest required version wins"]
    MVS --> BL["build list = unique minimal answer<br/>no lock file, no newest-first drift"]
```

## Bibliographic Metadata

Neither work is a peer-reviewed paper.
Both are engineering essays that shipped with an implementation, which is why the vault treats them as one note: they are the two reference designs every later package manager is compared with.

| Field | PubGrub | Minimal Version Selection |
| :--- | :--- | :--- |
| Title | PubGrub: Next-Generation Version Solving | Minimal Version Selection (Go and Versioning, Part 4) |
| Author | Natalie Weizenbaum (Google, Dart team; the essay's author bio also lists lead design of Sass) | Russ Cox (Google, Go team) |
| Venue and date | Medium essay, 2018-04-02, about a 10 minute read | research!rsc blog, 2018-02-21 (Part 1, "Go += Package Versioning", is dated 2018-02-20) |
| Primary URL | `https://medium.com/@nex3/pubgrub-2fb6470504f` (HTTP 403 to scripted clients as of 2026-11; read through the Wayback Machine capture `https://web.archive.org/web/2021/https://medium.com/@nex3/pubgrub-2fb6470504f`) | `https://research.swtch.com/vgo-mvs` |
| Normative text | `doc/solver.md` in dart-lang/pub, `https://github.com/dart-lang/pub/blob/master/doc/solver.md` | The Go Modules Reference, section "Minimal version selection (MVS)", `https://go.dev/ref/mod` |
| First implementation | dart-lang/pub PR #1758 "Upgrade the version solver's algorithm", opened 2017-12-08, merged 2018-01-10; shipped in the Dart 2.0.0-dev.44.0 pub, per the essay | The `vgo` prototype, then `cmd/go` after proposal golang/go#24301 (opened 2018-03-07, labeled Proposal-Accepted, closed 2018-07-17); preliminary module support in Go 1.11 (released 2018-08-24) |
| Intellectual base | Gebser, Kaminski, Kaufmann, Schaub, *Answer Set Solving in Practice* (the clasp solver's CDCL variant), per the essay's acknowledgements and `solver.md` | Cox, "Version SAT" (2016-12-13), Schaefer's Dichotomy Theorem, the import compatibility rule and semantic import versioning (Part 3, 2018-02-21) |
| Reviewed by | Bob Nystrom reviewed the algorithm and code, per the essay | Public discussion on the Go proposal issue, which had 242 comments when fetched on 2026-11-26; not a formal review |

The essay is short; the depth is in `solver.md`, which the essay itself points to ("the full documentation ... dives much deeper").
This note therefore cites the specification for mechanism and the essay for motivation and framing.

## The Core Problem

Three separate problems motivate the two works, and each design answers a different subset.

**1. The search explodes.**
Weizenbaum's essay gives the minimal case.
The root depends on a `menu` package and on `icons <2.0.0`; `menu 1.5.0` depends on `dropdown >=2.0.0`, and every `dropdown` from 2.0.0 to 2.3.0 depends on `icons >=2.0.0`.
A chronological backtracker tries `dropdown 2.3.0`, `2.2.0`, `2.1.0`, `2.0.0`, fails each, steps back to `menu 1.4.0`, and repeats all four `dropdown` versions, and so on down to `menu 1.0.0`.
The essay counts the cost as "one for each version of menu x each version of dropdown"; with the five `menu` versions 1.5.0 to 1.1.0 and four `dropdown` versions it names, that is 5 x 4 = 20 failed attempts before `menu 1.0.0` succeeds (arithmetic here, not stated in the essay).
The tempting fix, "we already figured out that we can't use dropdown >=2.0.0, so just don't check again", fails in general because any version of any package can depend on any other, so a fact learned in one context may not hold in another.
Hence the essay's "recipe for an exponential explosion of search time".

**2. Failure reports blame the wrong thing.**
When a solver gives up, a chronological backtracker usually reports the last conflict it hit.
In the essay's second scenario the user adds `intl >=5.0.0` while every `dropdown <2.0.0` needs `intl <4.0.0`; the essay says contemporary solvers "would only be able to report this as a problem with intl, when the real issue is that your app needs to update its dependency on icons".
`solver.md` states the design goal directly: solvers "often end up taking exponential time for real-world use cases or producing difficult-to-understand output when no solution is found".

**3. Builds are low-fidelity, and policy is split across two files.**
Cox's problem is different in kind.
He wants a version selection algorithm that is "understandable. Predictable. Boring."
He names two failure modes of the pre-modules `go get`: the default mode keeps an old local copy ("too old"), and `go get -u` upgrades everything ("too new"), both of which he calls low-fidelity builds because they differ from the author's build "for no good reason".
Most other managers (his examples are Cargo and Dep) take the newest version that satisfies the manifest and then add a lock file to pin the result.
Cox's diagnosis is that the manifest and the lock file "exist for the same purpose: to work around the 'upgrade everything to latest' default behavior".
The manifest says which newer versions are unneeded, and the lock says which are unwanted.

The two problem statements are not the same problem.
PubGrub asks: given arbitrary range constraints, find a solution or explain why none exists.
MVS asks: given a language ecosystem where we are free to restrict what constraints may say, what is the simplest selection rule that is still correct?

## Key Innovation

**PubGrub** makes three moves, all in `solver.md`.

1. It runs CDCL on version ranges rather than on per-version Boolean variables.
   The atom is a term (`foo ^1.0.0` or `not foo ^1.0.0`), terms denote sets of versions, and satisfaction is a set relation (`intersection of S` is a subset of `t`).
   This removes the translation of ranges into long disjunctions of single versions and the O(n^2) pairwise at-most-one clauses per package, because mutual exclusivity is built into the term algebra.
2. It stores every learned fact as an incompatibility that remembers its two parents.
   The parents form a directed acyclic graph, and the graph rooted at the final incompatibility `{root any}` is, in the spec's words, a graph that "represents a proof that the terms in its root incompatibility are in fact incompatible".
   Error reporting is a depth-first walk of that proof, not a separate diagnosis pass.
3. It is lazy: a package version's dependencies enter the formula only when that version is a candidate for selection, and identical dependencies of adjacent versions are collapsed into one incompatibility over a version range.

**MVS** makes the opposite move: it deletes expressiveness until the problem is trivial, then shows the deletion is cheap.

1. Requirements are minimum versions only.
   This is sound only because of the import compatibility rule (Cox, Part 3): "If an old package and a new package have the same import path, the new package must be backwards compatible with the old package."
   Incompatible releases get a new path (`my/thing/v2`), which Cox calls semantic import versioning, so within one import path a newer version can stand in for an older one.
2. The selection rule is "maximum of the minimums".
   The build list contains, for each module, the highest version any module in the graph requires.
   Cox calls the result high-fidelity: it deviates from the author's own build only when another part of the build forces it.
3. Control is split by trust.
   Minimum requirements "combine without conflict", so they come from every dependency; exclusions and replacements can conflict, so only the main module may declare them.

The shared insight is about information.
Both works observe that the dependency graph already contains the proof of what the authors tested, and differ in how much of it they let the solver contradict.

## Mechanism Details

### 1. Vocabulary shared by both works

| Term | PubGrub meaning | MVS meaning |
| :--- | :--- | :--- |
| Package version | A version of a package, selected by a decision | A module version, a vertex in the requirement graph |
| Dependency | An incompatibility `{foo ^1.0.0, not bar ^2.0.0}` | An edge: a minimum required version of another module |
| Root | A virtual package with one version that depends on the user's constraints | The main module, a vertex with no version |
| Result | The decisions in the partial solution | The build list: one version per module in the graph |
| Why no answer | The derivation graph for `{root any}` | There is always an answer; a requirement can only be unreachable at fetch time |

The full encoding of dependency solving as SAT, Cox's NP-completeness reduction, and the comparison of every package manager's solver are owned by [[Dependency-Resolution-SAT-PubGrub-and-MVS]].
This note owns the two source documents: what each says, why, where each is silent, and how the implementations drifted from them.

### 2. PubGrub: the specification in one pass

**Terms.**
A term is true when the selected version of its package matches; the negative form `not foo ^1.0.0` is also true when no version of `foo` is selected.
A set of terms S satisfies `t` when the intersection of S is contained in `t`, contradicts `t` when the intersection is disjoint from `t`, and is inconclusive otherwise.
`solver.md` gives the examples `{foo >=1.0.0, foo <2.0.0}` satisfies `foo ^1.0.0`, `foo ^1.5.0` contradicts `not foo ^1.0.0`, and `foo ^1.0.0` is inconclusive for `foo ^1.5.0`.

**Incompatibilities.**
An incompatibility is a set of terms that may not all be true.
"`foo ^1.0.0` depends on `bar ^2.0.0`" is `{foo ^1.0.0, not bar ^2.0.0}`, and "`foo <1.3.0` has an incompatible SDK constraint" is `{not foo <1.3.0}`.
These are external incompatibilities.
Derived incompatibilities come from conflict resolution and keep pointers to their two causes.
They are context-independent: they hold regardless of what is currently selected, which is why they can be kept across backtracking.

**Partial solution.**
An ordered list of assignments.
A decision picks one version; a derivation records a term forced by an incompatibility and remembers that cause.
Each assignment carries a decision level.
The state that survives a conflict is the set of incompatibilities; the partial solution is rewound.

**The loop.**
`solver.md` states it as: add `{not root 1.0.0}`, let `next` be the root package, then repeat unit propagation on `next`, and when no more derivations exist make a decision and set `next` to that package.
Decision making returns when "every positive derivation" has a matching decision, at which point the partial solution is the answer.

```mermaid
flowchart TD
    A["add {not root 1.0.0}<br/>next = root"] --> UP["unit propagation on next<br/>incompatibilities that mention a changed package,<br/>newest first"]
    UP -->|"all terms but one satisfied"| DER["derive the negation of the rest<br/>cause = that incompatibility"]
    DER --> UP
    UP -->|"all terms satisfied"| CR["conflict resolution<br/>generalized resolution against the satisfier's cause"]
    CR -->|"root cause found"| BJ["store incompatibility<br/>backjump to previous satisfier level"]
    BJ --> UP
    CR -->|"{} or {root}"| FAIL["failure: print the derivation DAG"]
    UP -->|"fixpoint"| DM["decision making<br/>pick package, pick a version,<br/>load its dependencies lazily"]
    DM --> UP
    DM -->|"nothing left to decide"| OK["solution = decisions"]
```

**Unit propagation.**
For a changed package, visit the incompatibilities that mention it, newest first "since conflict resolution tends to produce more general incompatibilities later on".
If the partial solution satisfies all terms, there is a conflict.
If it satisfies all but one term and is inconclusive for that one, derive the negation of that term with the incompatibility as cause.
Indexing incompatibilities by package name, and touching only those that mention a recently changed package, is the substitute for SAT's watched-literal scheme (comparison drawn here; `solver.md` only says it avoids iterating over irrelevant incompatibilities).

**Conflict resolution.**
The rule is classical resolution: from `{t, q}` and `{not t, r}` derive `{q, r}`.
The spec generalizes it to ranges: from `{t1, q}` and `{t2, r}` derive `{q, r, t1 u t2}`, which collapses to `{q, r}` when `not t2` is contained in `t1`.
Given a conflicting incompatibility, the solver finds the satisfier (the earliest assignment that makes the partial solution satisfy it) and the previous satisfier (the earliest assignment before it that, with the satisfier, still satisfies it).
If the satisfier is a decision, or the previous satisfier sits at a lower decision level, the incompatibility is the root cause: store it (if it differs from the input), remove every assignment above the previous satisfier's level, and return it so propagation can derive from it.
Otherwise replace it by the union of its terms and the satisfier's cause's terms, minus the satisfier's package; if the satisfier does not satisfy the term on its own, also add `not (satisfier \ term)`, which is the `t1 u t2` term of the generalized rule; then loop.
If the loop reaches an incompatibility with no terms, or a single positive root term, solving has failed and that incompatibility is the root of the error report.
One detail from the spec that explains error text: the backjump never goes below decision level 1, because "stopping at 1 tends to produce better error messages, because references to the root package end up closer to the final conclusion that no solution exists".

**Decision making.**
Any version qualifies if it matches every assignment for that package and the package has a positive derivation but no decision yet.
Pub "chooses the latest matching version of the package with the fewest versions that match the outstanding constraint", on the reasoning that such a package "will run out of versions to try more quickly".
The essay's wording differs slightly: it says pub "prioritizes packages with the fewest total versions".
The specification, which is maintained, is the one to trust, and the discrepancy is a reminder that the essay is a 2018 summary, not the contract.
The version's dependency incompatibilities are added first, and the version is not added as a decision if that decision "would produce a conflict in any of the new incompatibilities", which is how many conflicts are avoided before any resolution happens.
When no version matches the derived term, the solver adds `{term}` itself so the whole range is never tried again.

**What differs from textbook CDCL and answer set solving** (the spec's section "Differences From CDCL and Answer Set Solving"):

| Aspect | Textbook | PubGrub |
| :--- | :--- | :--- |
| Variables | Atomic Booleans, one per package version | Terms over version ranges, so `foo ^1.0.0 -> bar ^1.0.0` stays one formula |
| Mutual exclusivity of versions | Explicit O(n^2) formulas per package | Built in: `foo ^1.0.0` and `foo ^2.0.0` contradict without a formula |
| Formula availability | All formulas known up front | Lazy: a version's formulas are added when it becomes a candidate |
| Unfounded sets (answer set solving) | Extra formulas to force cyclic, unsupported variables false | Not needed, because only packages with outstanding dependencies are chosen |

### 3. PubGrub: a worked conflict, from the essay

The essay's example uses these facts (read from its text; the range `menu >=1.0.0` for the root is from the error message in its second scenario):

| External incompatibility | Meaning |
| :--- | :--- |
| `{root any, not menu >=1.0.0}` | root depends on `menu >=1.0.0` |
| `{root any, not icons <2.0.0}` | root depends on `icons <2.0.0` |
| `{menu >=1.1.0, not dropdown >=2.0.0}` | `menu >=1.1.0` depends on `dropdown >=2.0.0` |
| `{dropdown >=2.0.0, not icons >=2.0.0}` | `dropdown >=2.0.0` depends on `icons >=2.0.0` |

1. After the root decision, propagation derives `menu >=1.0.0` and `icons <2.0.0`.
2. Decision making picks a `menu` version (the essay's walk names `menu 1.4.0`, although its setup calls 1.5.0 the latest; the essay does not explain the gap), and propagation derives `dropdown >=2.0.0` and then `icons >=2.0.0`.
3. `icons >=2.0.0` together with the root's `icons <2.0.0` satisfies `{root any, not icons <2.0.0}`: a conflict.
4. Resolution combines it with the cause of `icons >=2.0.0` to get `{root any, dropdown >=2.0.0}`, then with the cause of `dropdown >=2.0.0` to get `{root any, menu >=1.1.0}`.
5. That incompatibility is satisfied by a decision (`menu 1.4.0`), so it is the root cause.
   The solver stores it, jumps back to before that decision, and propagation derives `not menu >=1.1.0`.
6. Decision making selects `menu 1.0.0`, never touching an incompatible `dropdown` again.

One conflict replaces the 20 failed attempts of the chronological search.
The essay is candid that this is staged: footnote 2 says "In practice, PubGrub is clever enough to handle this situation entirely using unit propagation and backtracking, without actually resorting to conflict resolution", and the cases where conflict resolution is needed "are too complex to make for a nice example, so I'm fudging a bit here".
Read the walk as an explanation of the mechanism, not a trace of the real solver.

### 4. PubGrub: error reporting

If the user adds `intl >=5.0.0` (and `dropdown <2.0.0` needs `intl <4.0.0`), the solver derives `{root any}`, and the essay shows the explanation the derivation graph produces:

```text
Because dropdown >=2.0.0 depends on icons >=2.0.0 and root depends
  on icons <2.0.0, dropdown >=2.0.0 is forbidden.

And because menu >=1.1.0 depends on dropdown >=2.0.0, menu >=1.1.0
  is forbidden.

And because menu <1.1.0 depends on dropdown >=1.0.0 <2.0.0 which
  depends on intl <4.0.0, every version of menu requires intl
  <4.0.0.

So, because root depends on both menu >=1.0.0 and intl >=5.0.0,
  version solving failed.
```

The message is reproduced from the essay (text as printed in the essay and in the pubgrub-rs README).
Reading it as a proof: the first two paragraphs say `menu >=1.1.0` is dead because the root pins `icons <2.0.0`; the third says the remaining `menu` versions need `intl <4.0.0`; the last says that contradicts the root's own `intl >=5.0.0`.
The user can fix it two ways, by supporting a newer `icons` or an older `intl`, and the message makes both visible; the essay says exactly this.

How the text is produced (`solver.md`, "Error Reporting"):

- Pre-pass: walk the derivation DAG and record how many incompatibilities each derived incompatibility causes.
- Only derived incompatibilities that cause two or more others get a line number, because only those will be referenced later; a purely linear proof has no numbers.
- The common shape is a chain where each derived step has one external cause and one derived cause; the spec notes you can skip every other derived step "without losing clarity", which is why the message above has "And because" joins rather than one line per derived fact.
- A branching proof prints each sub-proof and numbers the lines that are reused.
  When both causes of a step are derived and neither has a number, the spec first checks whether one of them is itself caused by two external facts (a "simple" cause that fits on one line): then it prints the complex cause, then the simple one, then "Thus, ...".
  Otherwise it prints the first cause's proof and numbers its last line, writes a blank line, prints the second cause's proof and numbers its last line, then writes "And because (first line number), ...".
- The spec says the quoted phrases are "meant as a suggestion rather than a prescription", and the essay calls the conversion full of "fuzzy heuristics", which is why implementations (Dart, Bundler, Poetry, uv, Swift) word the same proof differently.

Here is the spec's own 7-node derivation graph, which shows the structure (all seven facts are from `solver.md`):

```mermaid
flowchart TD
    I1["1: {foo ^1.0.0, not bar ^2.0.0}"] --> I3["3: {foo ^1.0.0, not baz ^3.0.0}"]
    I2["2: {bar ^2.0.0, not baz ^3.0.0}"] --> I3
    I3 --> I5["5: {root any, not baz ^3.0.0}"]
    I4["4: {root 1.0.0, not foo ^1.0.0}"] --> I5
    I5 --> I7["7: {root 1.0.0}"]
    I6["6: {root 1.0.0, not baz ^1.0.0}"] --> I7
```

The spec's English reading is: because `foo ^1.0.0` depends on `bar ^2.0.0` and `bar ^2.0.0` depends on `baz ^3.0.0`, `foo ^1.0.0` requires `baz ^3.0.0`; because `root` depends on `foo ^1.0.0` it requires `baz ^3.0.0`; and because `root` depends on `baz ^1.0.0`, `root` is not valid and version solving has failed.

### 5. MVS: the four operations

Cox defines the build list and the three operations a developer needs, in terms of one graph operation.

| Operation | Definition (Cox) | Algorithm in the post |
| :--- | :--- | :--- |
| Construct the build list | Start with the target, append each requirement's build list, keep only the newest version of any module | Algorithm 1: graph reachability, then keep the maximum per module |
| Upgrade all | Construct the list, reading each requirement as if it asked for the latest version | Algorithm 2 (upgrade the graph), then Algorithm R to pick the requirements to record |
| Upgrade one | Construct the non-upgraded list, then append the new module's build list, keeping the newest | Algorithm 3: add one edge, never replace or remove an edge |
| Downgrade one | Rewind each top-level requirement until its build list no longer mentions newer versions of the downgraded module | Algorithm 4: cross out unavailable versions, follow edges backward, keep the latest surviving requirements |

Details that carry the design:

- **Reachability, not recursion.**
  The recursive definition "would be too inefficient, potentially requiring time exponential in the size of an acyclic module requirement graph and running forever on a cyclic graph".
  The equivalent traversal visits each module version in the rough build list once.
  Time is proportional to the rough build list size |B| plus the arrows traversed (at most |B|^2, per the post).
  Cycles are legal in the graph (the post's example has F 1.1 requiring G 1.1 and G 1.1 requiring F 1.1) and the traversal handles them by not revisiting.
- **Lazy metadata.**
  The traversal "loads information about D 1.3, D 1.4, and E 1.2, but it does not load information about D 1.2, E 1.1 or E 1.3", and Cox points out that "where loading information about each module version may mean a separate network round trip", skipping versions is a real optimization.
  This is MVS's version of PubGrub's laziness, obtained for free because the minimum requirement names exactly which version to read.
- **Algorithm R (minimal requirement list).**
  After an upgrade, the go.mod requirements must be rewritten so that the plain build-list construction reproduces the new list.
  Writing every module is always sufficient but not minimal.
  Cox's procedure visits modules in reverse postorder (a module only after all modules pointing into it) and keeps a module only if it is not already implied by those visited.
  For an acyclic graph the result is "a unique, minimal set of additions"; for a cyclic graph the traversal must break cycles and uniqueness holds only off the cycles.
  This is why `go get` can write `// indirect` requirements into go.mod that look redundant but are not (see the Go reference quoted below).
- **Upgrade is additive.**
  If the new edge replaced the old one, upgrading C from 1.2 to 1.3 in Cox's example would silently downgrade D, "an unexpected, unwanted, and non-minimal change".
  The same logic is in the Go reference: "the go command changes the module graph before running MVS by adding edges from visited versions to upgraded versions".
- **Downgrade is subtractive.**
  It must work by removing requirements, never adding.
  The Go reference describes the downgrade as "removing versions above the downgraded versions".
  It also removes versions of other modules that depend on removed versions, and `go get pkg@none` removes all versions of a module the same way.
  A consequence Cox states: if you upgraded C to a version that no longer uses D, a later downgrade of D does not undo that upgrade; "if an upgrade before downgrade is needed, the user must ask for it explicitly".

### 6. MVS: why the problem becomes easy (Schaefer, Horn, dual-Horn)

This is the theoretical core of Cox's post, and it is easy to misread, so the argument is laid out in order.

1. Encode the build as a Boolean formula with one variable per module version ("this version is in the build").
   MVS only ever produces three kinds of clause: a single positive literal (install this version, as in an upgrade), a single negative literal (this version is unavailable, as in a downgrade), and an implication `not X or Y` (if X is installed, Y must be).
2. Every clause has at most two literals, so the formula is 2-CNF.
   Every clause has at most one positive literal, so it is Horn.
   Every clause has at most one negative literal, so it is dual-Horn.
3. Schaefer's Dichotomy Theorem says there are exactly six restricted classes of Boolean formulas with polynomial satisfiability, and everything outside them is NP-complete (Cox's statement).
   MVS lies in the intersection of three of them: 2-SAT, Horn-SAT, and dual-Horn-SAT.
4. Horn formulas have a unique satisfying assignment with the fewest variables set to true.
   That is why there is a unique minimal build list and a unique minimal upgrade.
   Dual-Horn formulas have a unique assignment with the fewest variables set to false, which gives a unique minimal downgrade.
   In reachability terms (derived here, consistent with the post): the Horn least model of "installed implies requirement installed" is exactly the set reachable from the root, which is Algorithm 1.
5. Cox's digression: the problem MVS solves is NL-complete (in NL because it is a subset of 2-SAT, NL-hard because st-connectivity reduces to build list construction), which he calls "delightful" but of "little practical value" since a linear-time algorithm already exists.

The same argument tells you what you may not add.

| Candidate feature | Clause shape | Horn | Dual-Horn | Verdict in the post |
| :--- | :--- | :--- | :--- | :--- |
| "X requires at least Y" | `not X or Y` | yes | yes | The only dependency form |
| Unconditional exclusion "not Y" | `not Y` | yes | yes | Allowed, but only in the main module |
| Conflict "X excludes Y" | `not X or not Y` | yes | no (two negative literals) | Cannot be added "without breaking the form" |
| Conditional exclusion via "next version" | `not B1.2 or D1.3 or D1.4` | no (two positive) | yes | Still linear but loses the unique minimal answer |
| Mutual exclusivity of versions (my addition) | `not Dx or not Dy` | yes | no | Not a constraint in MVS: both versions enter the rough list and the newest wins |

The last row is derived here and not in the post: an explicit "at most one version of a package" clause would break dual-Horn-ness.
That is the assumption 4 of Cox's "Version SAT" reduction.
There, Cox notes that dropping it (letting two versions coexist) lets "almost any search algorithm" find some solution, though it "might not be the smallest possible combination (that's still NP-complete)".
So the row says why MVS cannot simply add exclusivity as a constraint, not that exclusivity is the only source of hardness.

**Exclusions are unconditional by necessity.**
Cox's example: if A's build consulted D 1.3's own exclusion list, the exclusions in force would depend on whether D 1.3 or D 1.4 got selected, "making the exclusions conditional and leading to an NP-complete search problem".
So only the top-level module's exclusion list is read.
He distinguishes this from the implicit exclusion of D 1.3 by C 1.2's requirement of D 1.4, which is not treated as an exclusion.
In his words, declaring an incompatibility "only describes how to fail", while declaring that C 1.2 must be built with D 1.4 "describes how to succeed".
Replacements follow the same rule: modifying the graph in a preprocessing step, and only from the main module, which also avoids "conflicting replacements: what if B 1.2 and C 1.2 specify different replacements for E 1.2?"

### 7. MVS: who controls your build

Cox's governance argument is what separates MVS from a mere algorithm choice.
Dependencies must have enough control to avoid the "stale dependency" failure (B 1.2 must be able to insist on D 1.3 or later).
They must not have fine-grained control, or conflicts appear.
His thought experiment: B demands an even version of D, C demands a prime version of D, D is at 1.99, and A using both silently gets D 1.2.
His real example is an open bug report at the time: the Kubernetes Go client declared a requirement on a two-year-old `gopkg.in/yaml.v2`, so a program using a newer YAML feature could not compile even after upgrading, because "latest" was capped by the client's requirement.
In MVS terms the only lever every module in a build has is "at least this version", which can only move the build forward.
That is also his answer to the fear that minimum selection yields stale builds: "the minimum allowed version is the maximum of all the constraints", so one conscientious dependency forces many others forward.
He expected the opposite problem, a ratchet that moves things forward too fast, and predicted dependencies would move at "just the right amount slower than Cargo and friends" (a prediction in the post, not a measurement).

### 8. MVS as implemented in Go (as of 2026-11, Both)

The Go Modules Reference restates the algorithm in the same terms: a directed graph of module versions with `go.mod` files, each edge a minimum required version from a `require` directive; start at the main modules, traverse, "tracking the highest required version of each module"; the highest versions are the build list.
Several things changed between the 2018 post and the current reference, and a reader of the post alone would miss them.

| Topic | Cox 2018 | Go as documented (as of 2026-11) |
| :--- | :--- | :--- |
| Lock file | None; build list recomputed | Still none: "the build list is not saved in a 'lock' file. MVS is deterministic" so it is recomputed at the start of every module-aware command; `go.sum` holds cryptographic hashes, not versions |
| Excluded versions | Requirements on an excluded version are redirected to the next higher version | Since Go 1.16, a requirement on an excluded version "is ignored"; before 1.16 the go command loaded the next higher non-excluded version, which "could result in non-deterministic version selection" because the next higher version could change over time |
| Exclusions scope | Main module only | `exclude` "only apply in the main module's go.mod file and are ignored in other modules" |
| Graph size | Full transitive closure | At go 1.17 or higher, a go 1.17 dependency contributes only its immediate requirements (module graph pruning), and the go command avoids loading the full graph until needed (lazy loading) |
| go.mod content | Direct requirements | At go 1.17 and above the go.mod lists an `// indirect` requirement for every module providing any package imported even indirectly by the main module, so the pruned graph is complete |
| Go version | Not discussed | Since Go 1.21 the `go` line is a mandatory minimum; "must be greater than or equal to the go line of all dependencies"; a `toolchain` directive suggests a minimum toolchain |
| Bad releases | Fix by a newer release or main-module exclude | `retract` in the module's own go.mod: retracted versions are not picked by `go get` or `go mod tidy` but existing builds keep working |
| Default mode | n/a | `GO111MODULE` defaults to on and build commands behave as `-mod=readonly` since Go 1.16 (released 2021-02-16) |

Two notes on this table.
The Go reference is internally inconsistent: its MVS section still illustrates exclusion as "MVS will act as if A 1.2 required C 1.4 (the next higher version)", while its `exclude` section describes the Go 1.16 behavior of ignoring the requirement; the `exclude` section is the later and more specific text (recorded in the report as a documentation inconsistency).
The go line rule is the same "max of the minimums" shape applied to the language version (my inference; the reference does not call it MVS).

Cox's design reached users on this timeline: the post on 2018-02-21; proposal golang/go#24301 closed 2018-07-17 with the Proposal-Accepted label; "preliminary support" for modules and "considered experimental" in Go 1.11 (2018-08-24); default-on module mode in Go 1.16 (2021-02-16); pruning and lazy loading in Go 1.17 (2021-08-16); the mandatory `go` line in Go 1.21 (2023-08-08).

### 9. Rebuild: MVS in 24 lines, cross-checked against the go command

The following toy runs Algorithm 1 and the additive upgrade on a registry small enough to hold in your head.
Registry (modules `a` main, `b`, `c`, `d`, `e`; every version exists in the proxy): `a` requires `b v1.2.0` and `c v1.2.0`; `b v1.1.0` requires `d v1.1.0`; `b v1.2.0` requires `d v1.3.0` and `e v1.2.0`; `c v1.2.0` requires `d v1.4.0` and `e v1.2.0`.
`d` also has v1.2.0 and v1.5.0 and `e` has v1.1.0 and v1.3.0, which no one requires.

```python
V = lambda s: tuple(int(x) for x in s.lstrip("v").split("."))
REQS = {  # (module, version) -> minimum requirements
    ("b", V("1.1.0")): [("d", V("1.1.0"))],
    ("b", V("1.2.0")): [("d", V("1.3.0")), ("e", V("1.2.0"))],
    ("c", V("1.2.0")): [("d", V("1.4.0")), ("e", V("1.2.0"))],
}

def build_list(roots):
    """Rough build list by reachability, then the highest version per module."""
    seen, stack, best = set(), list(roots), {}
    while stack:
        mv = stack.pop()
        if mv in seen:
            continue
        seen.add(mv)
        best[mv[0]] = max(best.get(mv[0], mv[1]), mv[1])
        stack.extend(REQS.get(mv, []))
    return dict(sorted(best.items())), len(seen)

roots = [("b", V("1.2.0")), ("c", V("1.2.0"))]
bl, visited = build_list(roots)
print("build list:", bl)
print("module versions visited:", visited)
print("upgrade d to 1.5.0:", build_list(roots + [("d", V("1.5.0"))])[0])
```

Output from a one-off run on 2026-11-26 (macOS darwin-arm64, Python 3.15.2), versions printed as tuples in the original; shown here as `module@version`:

```text
build list: b@1.2.0 c@1.2.0 d@1.4.0 e@1.2.0
module versions visited: 5
upgrade d to 1.5.0: b@1.2.0 c@1.2.0 d@1.5.0 e@1.2.0
```

The 5 visited module versions are `b 1.2.0`, `c 1.2.0`, `d 1.3.0`, `d 1.4.0`, and `e 1.2.0`: five of the eleven versions in the registry, and the metadata of `b 1.1.0`, `d 1.1.0`, `d 1.2.0`, `d 1.5.0`, `e 1.1.0`, `e 1.3.0` is never read, which is Cox's lazy-loading point.
Note `d 1.3.0` is read although it loses to `d 1.4.0`: the rough build list contains it, and the simplification happens afterwards.

The real go command on the same registry, served from a `file://` module proxy (`GOPROXY=file://...`, `GOSUMDB=off`, `GOFLAGS=-mod=mod`, `GOTOOLCHAIN=local`, `go 1.16` lines so that no pruning applies), one-off run on 2026-11-26, go1.27.4 darwin/arm64:

```text
$ go list -m all
example.com/a
example.com/b v1.2.0
example.com/c v1.2.0
example.com/d v1.4.0
example.com/e v1.2.0
$ go mod graph
example.com/a example.com/b@v1.2.0
example.com/a example.com/c@v1.2.0
example.com/a go@1.16
example.com/b@v1.2.0 example.com/d@v1.3.0
example.com/b@v1.2.0 example.com/e@v1.2.0
example.com/c@v1.2.0 example.com/d@v1.4.0
example.com/c@v1.2.0 example.com/e@v1.2.0
```

`d v1.5.0` and `e v1.3.0` exist in the proxy and are not selected, because nothing requires them.
Both runs agree on the build list.
An independent re-run of both on 2026-11-29 (go1.27.4 darwin/arm64, Python 3.15.2) printed the same lines.
Neither is a harness-recorded lab (this note has no lab); the scripts used are kept in the job's `scripts/` directory and the report lists them.
`go mod graph` shows the full requirement graph including the superseded edge `b v1.2.0 -> d v1.3.0`, which is the "rough build list" before simplification.
The extra line `example.com/a go@1.16` is the `go` directive appearing as a graph edge in this Go version, which is consistent with the language version taking part in selection (my reading, not claimed by the reference).

### 10. Side by side

| Dimension | PubGrub | MVS |
| :--- | :--- | :--- |
| What a dependency may say | Any range, including upper bounds and incompatibilities | A minimum version only |
| Compatibility assumption | None built in (works with SemVer ranges or anything else expressible as version sets) | Import compatibility rule: same import path means backward compatible; breaking changes get a new path |
| Complexity | NP-hard in the worst case (`solver.md`); CDCL heuristics make real cases tractable | Linear in the traversed graph; the problem is NL-complete |
| Result uniqueness | Many valid solutions; policy picks one (newest first in pub) | Unique minimal build list |
| Default version choice | Newest matching version | Oldest version that satisfies all requirements |
| Reproducibility mechanism | A lock file records the chosen versions | The go.mod requirements recompute the same list; `go.sum` verifies content |
| Conflict knowledge | Learned incompatibilities, kept for the whole run | None needed: a requirement cannot conflict with another requirement |
| Failure | Possible, with a derivation proof printed as an explanation | Not a solver outcome; the build list always exists, and breakage shows up at compile or test time |
| Who has leverage on the build | Any dependency can forbid a range, so a pessimistic bound can block upgrades | Any dependency can only raise a floor; only the main module can exclude or replace |
| Metadata cost | Lazy, but a solver may fetch many candidate versions | Reads only the required versions' metadata |

## Evaluation and Limitations

### What the sources actually measure

Neither source reports a benchmark.
This is the most important calibration for a reader who has only seen the claims repeated.

| Claim | Where | Evidence offered |
| :--- | :--- | :--- |
| PubGrub runs "faster and explain[s] errors more clearly than any other version solver" | Essay | None in the essay; it is an assertion |
| It "should substantially reduce the number of cases where the version solver goes exponential" | PR #1758 description | Stated as an expectation; the same PR says the test suite was not yet expected to pass |
| It "makes the solver substantially more efficient than a naive search algorithm when there are consistent causes for each conflict" | `solver.md` Overview | A conditional claim with no numbers |
| Error messages are "clear" | Essay | The worked example only |
| A complete MVS implementation "is only a few hundred lines of code" | Cox | Statement about the `vgo` prototype |
| MVS "will scale to much larger, more distributed code bases than existing systems" | Cox | "I believe": a belief |
| Dependencies will move forward "almost as up-to-date as" Cargo users | Cox | Prediction; Cox says they would "find out more by experimenting with the vgo prototype" |

Anything that quotes a speedup for either algorithm in 2018 is citing something other than these sources.
The later empirical literature (for example the SANER 2020 survey by Abate, Di Cosmo, Gousios, and Zacchiroli, whose abstract describes dependency solving as NP-complete in all non-trivial component models) is about the problem class, not about PubGrub or MVS specifically; this note does not use it to rank the two.

### Limitations of PubGrub

- **Worst case is still exponential.**
  `solver.md` calls the problem NP-hard and the algorithm efficient "in enough cases to be useful in practice", not in all.
  CDCL's behavior depends on decision order; the spec says of pub's heuristic "there's likely room for improvement in these heuristics".
  uv documents that "the most important heuristic for performance and user experience is determining the order in which decisions are made" and adds its own backtrack-and-swap heuristic for packages that conflict too much (uv docs, as of 2026-11).
- **Error text is heuristic.**
  The proof is exact; the prose is not.
  The essay calls the conversion "a lot of fuzzy heuristics", and the spec's English is "a suggestion rather than a prescription".
  A long derivation can still be hard to read, and branching proofs need line-number references.
- **One version per package name.**
  Mutual exclusivity is built into the algebra, which is what removes the O(n^2) clauses, and it also means the algorithm cannot let two majors of a package coexist.
  Ecosystems that need that (Cargo allows SemVer-incompatible versions to coexist; see [[Rust-Cargo-Model-Packages-Targets-Features-and-Workspaces]]) must encode it by treating each major as a different package.
- **Environment-dependent dependencies need extra machinery.**
  uv's internals say that, like Poetry, it uses a forking resolver when a requirement differs by platform marker, and it writes the fork markers into the lockfile so resolutions are stable.
  That is an extension on top of PubGrub, not part of the 2018 design.
- **A solver does not fix bad metadata.**
  Overly pessimistic upper bounds are accepted as facts and can make a solvable-in-practice project unsatisfiable; the algorithm will faithfully explain the impossibility.
- **Reproducibility needs a lock file.**
  The default policy (newest matching) means a new release changes the answer, so pub, Bundler, Poetry, uv, and Cargo all record the result in a lock file.

### Limitations of MVS

- **It cannot say "incompatible".**
  By design.
  A bad release must be bypassed by a newer release, by the main module's `exclude`, by an explicit downgrade, or, in modern Go, by the module author's `retract`.
  The Go reference describes `retract` as signaling "should not be depended upon" while "builds that depend on retracted versions should continue to work".
- **It depends on the import compatibility rule being true.**
  If a minor release breaks callers, MVS has no way to express the conflict and will happily select it, because the newer version "should work as well as older ones".
  That is a social contract enforced by semantic import versioning, not by the algorithm.
- **Declared minimums can be fictional.**
  Cox's own warning about newest-first systems is that minimums drift when developers test with the latest version, and that the lock file then hides the problem.
  MVS closes that gap by recording what the author used, but a minimum is only as true as what was tested; the Cargo and uv documentation both describe CI jobs that deliberately resolve to the lowest versions to catch it (Cargo `-Z minimal-versions` and `-Z direct-minimal-versions`, which are unstable and nightly-only; uv `--resolution lowest` and `--resolution lowest-direct`; both as of 2026-11).
  The Cargo book warns the transitive form is "not recommended" because "not all external dependencies declare proper lower version bounds".
- **A floor ratchets.**
  The same max-of-minimums rule that makes upgrades flow also means one dependency's higher floor moves your whole build, with no way to refuse it short of replacing the dependency.
- **Security updates are opt-in.**
  Because "you will never get a version of C that some module in the program did not explicitly request", a fixed release reaches you only when you or a dependency raises a floor.
  That is a feature for stability and a cost for patching; tooling that raises floors automatically (not part of the algorithm) fills the gap.
- **Plan for algorithm drift.**
  The 2018 post defined exclusion as redirect-to-next-version, which the Go reference says was nondeterministic before Go 1.16 and is now "ignored requirement".
  Treat the post as the design rationale and the reference as the behavior.

## Industry Impact

Dates and claims here are each tied to a source read for this note; where a claim is carried by another project's own documentation, it says so.

| System | Resolution approach | Evidence (as of 2026-11, Both) |
| :--- | :--- | :--- |
| Dart pub | PubGrub (original) | Essay (2018-04-02): "part of the pub package manager bundled with the Dart 2.0.0-dev.44.0 release"; `doc/solver.md` is still on the master branch |
| Go modules | MVS | Go reference "Minimal version selection (MVS)"; preliminary in Go 1.11, default module mode in Go 1.16 |
| Bundler | PubGrub, replacing Molinillo | Bundler 2.4 post (2023-01-31): "Bundler now uses the most advanced algorithm to resolve versions, PubGrub"; also promises human-readable failure explanations |
| Poetry | PubGrub-derived solver in `poetry/mixology` | Source tree has `incompatibility.py`, `partial_solution.py`, `term.py`, `version_solver.py`, `failure.py`; the pubgrub-rs README also lists Poetry as a PubGrub implementation |
| Swift Package Manager | PubGrub | The source directory `Sources/PackageGraph/Resolution/PubGrub` on the main branch holds `PubGrubDependencyResolver.swift`, `Incompatibility.swift`, `PartialSolution.swift`, `Term.swift`, and `DiagnosticReportBuilder.swift` (as of 2026-11, source read on main): `PubGrubDependencyResolver.swift` has `propagate`, `resolve(state:conflict:)`, and `makeDecision`, and its comment above `resolve` cites dart-lang/pub `doc/solver.md#conflict-resolution` as the basis, so the solver follows the Dart spec's unit-propagation, conflict-resolution, and decision loop; I did not audit its details against the spec |
| uv | PubGrub via the Rust crate pubgrub-rs | uv resolver internals: "uv uses pubgrub-rs, the Rust implementation of PubGrub" |
| Cargo | Own backtracking resolver today | Cargo book: backtracks and "generally ... prefers the highest version"; the pubgrub-rs README says that crate is "designated replacement for cargo's solver" (a statement of intent by pubgrub-rs). Evidence that no migration has shipped (as of 2026-11, Both platforms): the cargo repository's `Cargo.lock` on master has no `pubgrub` package, and the Cargo book's resolver chapter describes its own backtracking resolver |
| vcpkg | A minimum-version scheme explicitly inspired by Go's | Microsoft Learn: "inspired by the one used by Go, but modified in some ways"; "Avoids using a SAT solver" |

Two patterns stand out.
First, PubGrub spread through ecosystems that already had range-based manifests and lock files: the algorithm slots into an existing model and improves failure reports and speed.
Second, MVS spread by influence rather than adoption: vcpkg took the minimal-selection principle and changed the mechanics (always a fresh install with no upgrade or downgrade operations, and baselines that allow unconstrained dependencies), and Cargo and uv added opt-in "resolve to the lowest" modes for CI, which is Cox's high-fidelity argument applied as a test rather than as the default.
Neither design is a drop-in replacement for the other, because they assume different ecosystem contracts.

## Commands and Numbers to Know

| Item | Value | Platform and date | Source |
| :--- | :--- | :--- | :--- |
| Print the MVS build list | `go list -m all` | Both (as of 2026-11) | Go reference, MVS section |
| Print the requirement graph (edges, `path@version`) | `go mod graph` | Both (as of 2026-11) | Go reference, `go mod graph` |
| Remove a module via downgrade logic | `go get example.com/m@none` | Both (as of 2026-11) | Go reference, Downgrade |
| Go modules preliminary and experimental | Go 1.11, released 2018-08-24 | Both | Go 1.11 release notes and release history |
| Module mode on by default; `-mod=readonly` behavior | Go 1.16, released 2021-02-16 | Both | Go 1.16 release notes |
| Module graph pruning and lazy loading | go 1.17 modules, Go 1.17 released 2021-08-16 | Both | Go 1.17 release notes |
| `go` line is a mandatory minimum | go 1.21 and above, Go 1.21.0 released 2023-08-08 | Both | Go reference, go directive; release history |
| `exclude` ignores the requirement | Since Go 1.16; only in the main module | Both (as of 2026-11) | Go reference, exclude directive |
| Missing `go` directive assumed | go 1.16 | Both (as of 2026-11) | Go reference |
| Cargo lowest-version checks | `-Z minimal-versions`, `-Z direct-minimal-versions` (unstable, nightly) | Both (as of 2026-11) | Cargo book, Unstable Features |
| uv lowest-version modes | `--resolution lowest`, `--resolution lowest-direct`; latest used for build dependencies | Both (as of 2026-11) | uv resolution concepts |
| PubGrub decision heuristic in pub | Latest matching version of the package with the fewest matching versions | Both (spec, as of 2026-11) | `solver.md`, Decision Making |
| PubGrub propagation order | Incompatibilities newest first | Both (spec, as of 2026-11) | `solver.md`, Unit Propagation |
| Backjump floor | Decision level 1, which the spec says is "the level where the root package was selected" | Both (spec, as of 2026-11) | `solver.md`, Conflict Resolution |
| Pairwise exclusivity cost avoided | O(n^2) clauses per package in textbook encodings | Both (algorithmic) | `solver.md`, Implicit Mutual Exclusivity |
| MVS traversal cost | Proportional to |B| plus arrows, at most |B|^2 | Both (algorithmic) | Cox, Algorithm 1 |

## Multi-Language Comparison

| Ecosystem | Tool | Newest or oldest | Lock file | Notes |
| :--- | :--- | :--- | :--- | :--- |
| Go | `go` command (MVS) | Oldest satisfying all minimums | None for versions; `go.sum` for hashes | Needs semantic import versioning; `exclude` and `replace` main-module only |
| Rust | Cargo resolver | Highest by default | `Cargo.lock` | Lowest only via nightly `-Z minimal-versions`; SemVer-incompatible versions may coexist |
| Rust (library) | pubgrub-rs | Set by the embedding tool | Set by the embedding tool | The README says the crate is generic over version type and "the user controls package and version prioritization (including highest and lowest version solving)" |
| Python | uv | Highest by default; `--resolution lowest` available | `uv.lock` | PubGrub plus forking for markers; pip and others use different solvers, see [[Python-Dependency-Resolution-pip-uv-and-PEP-751-Lockfiles]] |
| Python | Poetry | Latest: with no lock file it "downloads the latest version" (Poetry docs, Basic usage, as of 2026-11) | `poetry.lock` | PubGrub-derived `mixology` package |
| Dart | pub | Latest: `dart pub get` takes "the latest version of that dependency that satisfies all the version constraints" when it is not locked; the solver orders packages by fewest matching versions (spec) | `pubspec.lock` (dart.dev pub glossary, as of 2026-11) | The reference implementation of PubGrub |
| Ruby | Bundler 2.4+ | Newest allowed: `bundle update` moves gems "to the newest allowed versions" (RubyGems guides, Dependency resolution, as of 2026-11) | `Gemfile.lock` | PubGrub replaced Molinillo |
| C and C++ | vcpkg | Oldest satisfying constraints, plus baseline | Manifest and baseline | Go-inspired minimum selection, fresh install each time; see [[Cpp-vcpkg-Manifests-Registries-and-Binary-Caching]] |

## Pitfalls

> [!warning] Pitfall: reading the essay's walkthrough as a real trace
> The essay's footnote 2 admits the example is simplified: the real solver handles that graph with propagation and decisions alone.
> Do not use it to predict how many conflicts a real resolution performs; read `doc/solver.md` and the implementation's logs.

> [!warning] Pitfall: concluding MVS means "stale" builds
> MVS picks the maximum of the declared minimums, not the oldest published version.
> If any module in the graph requires D 1.4, the build uses D 1.4 even though D 1.5 exists; the build list is old only relative to the registry, not relative to what the graph asks for.
> Equally, do not conclude it is secure: a vulnerable minimum stays selected until some module raises it.

> [!warning] Pitfall: expecting `exclude` in a library to protect consumers
> `exclude` is honored only in the main module's go.mod.
> A library that excludes a bad version of its dependency does not stop an application that uses the library from selecting it; the library should raise its own requirement, or publish a fixed release, or `retract` the bad version of itself.

> [!warning] Pitfall: treating a lock file and MVS as the same thing
> A lock file records one resolution of range constraints made at one time.
> MVS recomputes the same answer from requirement floors and needs no record, but it has no equivalent of "pin this transitive dependency below its newest compatible version"; if you need that you are outside the model.

> [!warning] Pitfall: trusting declared minimums without testing them
> In both models a lower bound is a claim that something compiles and passes with that version.
> Without a CI job that resolves to the lowest versions (`-Z minimal-versions` in Cargo nightly, `--resolution lowest` in uv, or an MVS build that has not been touched by upgrades), the claim is untested.

> [!warning] Pitfall: assuming PubGrub implementations agree
> Implementations vary in decision heuristics, how they handle pre-releases, markers, and platform forks, and how they word the proof.
> The same input can yield different valid solutions or different error text between pub, Bundler, Poetry, uv, and Swift Package Manager.

> [!warning] Pitfall: confusing the 2018 post with current Go behavior
> Exclusion, pruning, lazy loading, the mandatory `go` line, `retract`, and `toolchain` are all post-2018 additions.
> The post remains correct as the rationale for why those additions had to stay inside the Horn and dual-Horn boundary.

## At Scale

From one developer to thousands, what changes is who pays for a wrong answer and who can fix it.

- **One repository, a few dependencies.**
  Either design is fine; the choice is dictated by the language's package manager.
  The difference you feel is error quality (PubGrub) versus predictability (MVS).
- **Hundreds of internal modules, one team per module.**
  MVS's property that a build list depends only on committed requirement files, not on registry state, makes CI deterministic without a lock file.
  The cost is that a module author cannot forbid a combination; enforce it with a compatibility policy and tests instead.
- **Thousands of engineers.**
  The practical issue is rarely the solver.
  It is metadata fetch volume, proxy and mirror availability, and policy on who may raise floors.
  The Go reference's pruned graph and lazy loading exist because fetching the full transitive graph does not scale; the same problem affects PubGrub-based resolvers, which is why uv prefetches metadata in the background (uv docs).
- **A monorepo.**
  A single-version policy removes the solving problem altogether, which is the trade the sibling note [[Paper-Google-Monorepo-Piper-and-CitC]] describes; the price is that every upgrade is global.
- **Supply chain.**
  Neither algorithm authenticates content.
  Go pairs MVS with `go.sum` hashes and a checksum database; for ranges and lock files see [[Lockfiles-Vendoring-and-Offline-Mirrors]], and for what to do when a transitive dependency is compromised see [[Respond-to-a-Compromised-Transitive-Dependency]].

Decision rules (recommendations from this note, not from the sources):

1. If the ecosystem can enforce "newer is backward compatible within a path" (semantic import versioning or an equivalent), prefer a minimum-version scheme: it removes search, the lock file, and the drift between them.
2. If constraints are ranges authored by many maintainers, with upper bounds and conflicts, you need a real solver; choose CDCL with range terms and invest in the error renderer, because users meet failures more often than successes.
3. In either case, run a lowest-version job in CI for libraries, and a newest-version job on a schedule, so both ends of the declared range are exercised.
4. Treat floor raising (MVS) or lock refresh (range systems) as an explicit, reviewed, automated operation with security scanning, not a side effect.

## Practice Drill

> [!tip] Practice Drill:
> Predict, then verify, three behaviors of the go command on your own scratch registry.
> 1. Build a `file://` module proxy with the registry in the Rebuild section and run `go list -m all`; confirm `d v1.4.0` and `e v1.2.0`, then publish `d v1.5.0` and `e v1.3.0` and confirm the list does not change.
> 2. Add `exclude example.com/d v1.4.0` to the main module and predict the new `d` version before running `go mod tidy`; then put the same line in a dependency's go.mod and confirm it has no effect.
> 3. Run `go get example.com/d@v1.3.0` and predict which of `b` and `c` must be rewound and what `go.mod` ends up recording; compare with Cox's Algorithm 4.
> Then write the minimum failing registry for PubGrub: three packages where a dependency forces a conflict, and write out the derivation by hand using the generalized resolution rule, before comparing with [[Drill-Packaging-PubGrub-Conflict-Diagnosis]].

## Interview Questions

> [!question] L5: Predict the output of `go list -m all` for `d` and `e`, and say what changes if `d v1.6.0` is published tomorrow.
>
> A main module requires `b v1.2.0` and `c v1.2.0`.
> `b v1.2.0` requires `d v1.3.0` and `e v1.2.0`, and `c v1.2.0` requires `d v1.4.0` and `e v1.2.0`.
> `d v1.5.0` and `e v1.3.0` are also published.
>
> > [!success]- Answer
> > It selects `d v1.4.0` and `e v1.2.0`; this is the output of the one-off run recorded in this note.
> > MVS takes the highest version required anywhere in the graph, and nothing requires `d v1.5.0` or `e v1.3.0`.
> > Publishing `d v1.6.0` changes nothing: the build list is a function of the requirement files, not of the registry's latest versions, which is why Go needs no lock file for versions.
> > `d v1.3.0` is still loaded because it is reachable; it simply loses to `d v1.4.0` in the simplification step.

> [!question] L5: What is a term and what is an incompatibility in PubGrub, and how do you write "menu >=1.1.0 depends on dropdown >=2.0.0"?
>
> > [!success]- Answer
> > A term is a statement about one package's selected version: positive (`menu >=1.1.0`) or negative (`not dropdown >=2.0.0`, which is also true when no version of `dropdown` is selected).
> > An incompatibility is a set of terms that cannot all be true.
> > The dependency is `{menu >=1.1.0, not dropdown >=2.0.0}`: it is invalid to select such a `menu` without selecting a matching `dropdown`.
> > Incompatibilities are context-independent facts, so the solver keeps them across backtracking and only rewinds the partial solution.

> [!question] L5: Why does Go not need a lock file to get reproducible builds, and what does go.sum do instead?
>
> > [!success]- Answer
> > MVS is deterministic and its inputs are the committed `go.mod` files, so the build list is recomputed identically at the start of every module-aware command; the reference states the list "is not saved in a 'lock' file" for this reason.
> > `go.sum` is not a version pin: it holds cryptographic hashes of module `.mod` and `.zip` files, which the go command checks when it downloads them.
> > Reproducibility of selection and integrity of content are separate mechanisms.

> [!question] L6: Debug this: why does an application still build with `d v1.4.0` after the library it imports adds `exclude example.com/d v1.4.0` to its go.mod, and what are the correct fixes?
>
> > [!success]- Answer
> > `exclude` applies only in the main module's go.mod and is ignored in dependencies, so the library's exclude does nothing for consumers; the reference says so explicitly.
> > This is deliberate: Cox keeps exclusions and replacements main-module-only so that dependencies cannot impose conflicting, conditional constraints, which would reintroduce NP-completeness.
> > Fixes, in order of reach: the library raises its own requirement to a fixed `d` (consumers' floors move forward), the application excludes the version or raises its own floor, or the `d` author publishes a fix and `retract`s the bad version.

> [!question] L6: Why can MVS not express "C 1.2 is incompatible with D 1.3", and what is the formal reason?
>
> > [!success]- Answer
> > Such a conflict is the clause `not C1.2 or not D1.3`, which has two negative literals.
> > MVS's constraints are 2-CNF, Horn (at most one positive literal) and dual-Horn (at most one negative literal); a conflict clause is Horn but not dual-Horn, so the uniqueness of the minimal downgrade is lost.
> > Cox's practical framing: declaring that C 1.2 must not be built with D 1.3 "only describes how to fail", while a minimum requirement describes how to succeed.
> > Rewriting the conflict as "C 1.2 needs D 1.4 or later" is a minimum requirement and is allowed.

> [!question] L6: In the essay's failure message, what do the three "because" sentences prove and what can the user change?
>
> The root depends on both `menu >=1.0.0` and `intl >=5.0.0`, and the message ends with "version solving failed".
>
> > [!success]- Answer
> > The first sentence shows `dropdown >=2.0.0` is unusable because it needs `icons >=2.0.0` while the root pins `icons <2.0.0`, and the second extends that to `menu >=1.1.0`.
> > The third shows the remaining `menu` versions need `dropdown <2.0.0`, which needs `intl <4.0.0`, so every `menu` requires `intl <4.0.0`.
> > That contradicts the root's `intl >=5.0.0`.
> > The proof names the two real levers: allow a newer `icons` (which re-enables `dropdown >=2.0.0`) or accept an older `intl`.
> > A solver reporting only the last conflict would say "intl", which is the symptom.

> [!question] L7: Why does PubGrub reason over version ranges instead of per-version Booleans, and what does it give up?
>
> > [!success]- Answer
> > Per-version Booleans force every range dependency to be expanded into a disjunction of concrete versions and need O(n^2) pairwise clauses to say at most one version per package.
> > Ranges keep `foo ^1.0.0 -> bar ^1.0.0` as one formula, make mutual exclusivity implicit (`foo ^1.0.0` and `foo ^2.0.0` contradict by set algebra), and make learned clauses and error messages readable.
> > Collapsing adjacent versions with identical dependencies into one range also shrinks the formula.
> > What it gives up is generality: the algebra assumes one selected version per name, so ecosystems that allow several majors to coexist must model each as a separate package, and extra machinery (forking in uv) is needed for platform-dependent dependencies.

> [!question] L7: What do you add to CI under each of Go, Cargo, and uv to prove a library's declared lower bounds, and what does each prove?
>
> > [!success]- Answer
> > Under Go, a module's build already uses the declared minimums unless another requirement raises them; test the module as the main module, and make sure `go get -u` has not silently moved the recorded requirements without tests.
> > Under Cargo, run a job with nightly `-Z minimal-versions` (all dependencies lowest) or `-Z direct-minimal-versions` (direct only), both unstable; the Cargo book warns the full form is of limited use because transitive crates often have wrong lower bounds.
> > Under uv, run tests with `--resolution lowest` or `--resolution lowest-direct`; uv recommends it for libraries.
> > Each proves that the declared floor builds and passes, which is exactly Cox's "high-fidelity" property turned into a test; none proves the upper end, so also run a newest-resolution job.

> [!question] L7: You are designing a package manager for a language with no import compatibility rule where authors routinely write upper bounds, so do you choose MVS or PubGrub?
>
> > [!success]- Answer
> > PubGrub (or another CDCL over ranges), because MVS's tractability depends on authors being unable to express conflicts and on newer versions being backward compatible, and neither holds.
> > Budget for what the algorithm does not give you: a lock file, a decision heuristic tuned to the ecosystem, a renderer for derivation proofs, and tests for adversarial graphs, since the worst case remains exponential.
> > If you can add semantic import versioning from the start, the calculus changes: you get a simpler, faster, lockless system, at the cost of encoding major versions in identifiers.

> [!question] L8+: Cox argues the manifest and lock file exist to work around "latest by default", so evaluate that claim and name the cases where a lock file is still the right tool.
>
> > [!success]- Answer
> > The claim is correct for the cases it addresses: if the default selection is the minimum that the graph requires, the lock file's job (pin what the author tested) is done by the requirements themselves, and the two-file redundancy disappears.
> > It does not remove every use: ranges that include upper bounds or conflicts, where the answer is a choice among many valid solutions, need a record of the choice; and reproducing a build against a registry whose contents may change (yanked versions, retractions, mutable tags) still needs content hashes, which Go keeps as `go.sum`.
> > A lock file is also the right tool when you must pin a transitive dependency below what the graph would otherwise select, which MVS cannot express.
> > Cox also concedes Cargo is "a very well-designed system" and frames MVS as a different default, not a universal replacement.

> [!question] L8+: How do MVS and PubGrub-based tools differ when security wants a fixed dependency rolled out across 3,000 mixed Go and Python services within 48 hours, and what policy do you set?
>
> > [!success]- Answer
> > In a range-plus-lock system the fix is a lock refresh: raise the allowed range if necessary, re-resolve, commit the lock; the solver proves the fix is satisfiable or explains the blocker (usually an upper bound in some other package, which the derivation names).
> > In Go the fix is a floor raise: each service, or a shared module, requires the fixed version, and MVS propagates it to everything that depends on that module; services that never touch it are unaffected, and a library cannot force it unless the service itself or a dependency requires it.
> > Policy: scan the resolved set, not the manifests (`go list -m all`, lock files); make floor raising and lock refresh automated, reviewed, and tested with the lowest-version job; keep the proxy or mirror as the choke point so a retracted or compromised version can be blocked centrally; and track exceptions (pinned transitive dependencies) as explicit debt.
> > Neither algorithm replaces the rollout machinery; they only determine what the rollout has to change.

## Further Reading

- Weizenbaum, "PubGrub: Next-Generation Version Solving" (Medium, 2018-04-02): the motivating example and the mental model; read it first and read the footnotes.
- `doc/solver.md` in dart-lang/pub: the normative algorithm, the error-reporting procedure, and the six worked examples; the document to implement from.
- Cox, "Minimal Version Selection" (research!rsc, 2018-02-21): the full argument including the theory section, exclusions, and fidelity; read the Theory and Who Controls Your Build sections twice.
- Cox, "Version SAT" (2016-12-13): the NP-completeness reduction that motivates everything.
- Cox, "Semantic Import Versioning" (2018-02-21): the import compatibility rule that MVS depends on.
- Go Modules Reference, "Minimal version selection (MVS)", "exclude directive", "Module graph pruning", and "Lazy module loading": what the 2018 design became.
- pubgrub-rs README and guide: a generic implementation where the user controls version ordering, including lowest-version solving.
- uv documentation, "Resolver internals" and "Resolution": a production PubGrub resolver with forking and resolution strategies, and the lowest-versions CI recommendation.
- Abate, Di Cosmo, Gousios, Zacchiroli, "Dependency Solving Is Still Hard, but We Are Getting Better at It" (SANER 2020): the field survey that frames both works.
- Microsoft Learn, vcpkg "Versioning concepts": a worked adaptation of minimal selection with baselines.

## Concept Grounding

| Concept note | What it relies on from this paper |
| :--- | :--- |
| [[Dependency-Resolution-SAT-PubGrub-and-MVS]] | Owns the SAT encoding, CDCL background, and the full solver-by-solver comparison; this note supplies the primary-source reading of PubGrub and MVS |
| [[Drill-Packaging-PubGrub-Conflict-Diagnosis]] | Reading a derivation proof and choosing which constraint to change, the practical use of the error reporting described here |
| [[Lockfiles-Vendoring-and-Offline-Mirrors]] | Why range-based systems need a lock file and how MVS replaces it with requirement floors plus `go.sum` |
| [[Versioning-SemVer-CalVer-and-ABI]] | What version numbers and ranges promise, the assumption MVS makes explicit as the import compatibility rule |
| [[Diamond-Dependency-and-Incompatible-ABI-Mitigation]] | What to do when a diamond has no satisfying version, the situation PubGrub explains and MVS cannot express |
| [[Python-Dependency-Resolution-pip-uv-and-PEP-751-Lockfiles]] | The Python resolvers that descend from PubGrub (uv, Poetry) and those that do not |
| [[Rust-Cargo-Model-Packages-Targets-Features-and-Workspaces]] | Cargo's highest-version default, SemVer-incompatible coexistence, and the Cargo side of the minimal-versions debate |
| [[Cpp-vcpkg-Manifests-Registries-and-Binary-Caching]] | vcpkg's minimum-version scheme with baselines, inspired by Go |
| [[Respond-to-a-Compromised-Transitive-Dependency]] | What the selection algorithm cannot do: authenticate content or revoke a compromised release |

## See Also

- [[Paper-Build-Systems-a-la-Carte]]: the previous paper in the canon; build systems and package managers both solve "recompute only what changed", and its constructive-trace idea is a cousin of recomputing the build list from requirement files.
- [[Hermetic-and-Reproducible-Builds]]: lock files, MVS, and content hashes are the dependency-side inputs to a reproducible build.
- [[Reproducible-Builds-as-a-Security-Control]]: why pinning what was tested matters beyond convenience.
- [[Case-Study-Left-Pad-and-Registry-Immutability]]: a failure of the registry layer that neither algorithm solves.
- [[Paper-Google-Monorepo-Piper-and-CitC]]: the single-version alternative to solving at all.

## Related

- Prerequisites: none
- Next: [[Paper-BOLT-Binary-Optimizer]]
