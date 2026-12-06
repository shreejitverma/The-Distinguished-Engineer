---
type: concept
track: [sde, distinguished]
level:
status: solid
last_reviewed:
sources:
  - "https://pubs.opengroup.org/onlinepubs/9799919799/utilities/tsort.html"
  - "https://pubs.opengroup.org/onlinepubs/9799919799/utilities/V3_chap02.html"
  - "https://pubs.opengroup.org/onlinepubs/9799919799/utilities/sh.html"
  - "https://raw.githubusercontent.com/coreutils/coreutils/master/src/tsort.c"
  - "https://raw.githubusercontent.com/mirror/busybox/master/coreutils/tsort.c"
  - "https://raw.githubusercontent.com/freebsd/freebsd-src/main/usr.bin/tsort/tsort.c"
  - "https://man.freebsd.org/cgi/man.cgi?query=tsort&sektion=1&format=ascii"
  - "https://raw.githubusercontent.com/uutils/coreutils/main/src/uu/tsort/src/tsort.rs"
  - "https://git.kernel.org/pub/scm/utils/dash/dash.git/plain/src/jobs.c"
  - "https://man7.org/linux/man-pages/man2/wait.2.html"
  - "https://eutils.ncbi.nlm.nih.gov/entrez/eutils/efetch.fcgi?db=pubmed&id=16507066&retmode=xml"
  - "https://raw.githubusercontent.com/uutils/coreutils/main/src/uu/tsort/src/error.rs"
  - "https://raw.githubusercontent.com/uutils/coreutils/main/src/uucore/src/lib/macros.rs"
  - "https://raw.githubusercontent.com/uutils/coreutils/main/src/uucore/src/lib/mods/error.rs"
  - "https://git.kernel.org/pub/scm/utils/dash/dash.git/log/src/jobs.c"
---

# Shell Mastery Study Plan

> [!summary] Claim
> Shell mastery is a walk through a prerequisite graph of 27 folders in a topological order, leaving each stage only when you can predict, before running it, the output of a small executable gate, so the plan is a sorted dependency graph with runnable exit criteria and not a calendar.

Part of [Reference](README.md) in [Shell and Unix Engineering](../README.md).

## TL;DR

- Mechanism: the 27 folders (376 notes, as of 2026-11-29) form a directed acyclic graph of 51 prerequisite pairs, 14 measured from the notes' own `Prerequisites:` lines and 37 recommended by the author; `tsort` orders it, and longest-path layering shows the chain cannot be shorter than six waves.
- Rule: leave a wave only after you can predict the output of its gate before running it, because testing yourself beats rereading after a delay of days (Roediger and Karpicke 2006), then reread the note that explained the surprise.
- Trap: folder numbers are not a reading order (`cp-mv-and-Rename-Semantics` in folder 08 lists `Inodes-and-Links` from folder 10), and `tsort`'s exit status is not a cycle detector (macOS and FreeBSD `tsort` print "cycle in data" and exit 0, which POSIX permits without `-w`), so verify the order itself.
- Portability fact: the gates are POSIX behavior but three answers differ by shell (a child killed by `SIGTERM` is `143` in most shells, `271` in ksh93, `399` in yash; unquoted `$@` splits everywhere except native zsh; `pipefail` must be feature-detected), so predict for the shell you will run.
- When not to use it: during an incident, or when you need one skill this week; use [[Incident-One-Liner-Cookbook]] and the cheat sheets, and take the plan when you want durable skill.

## Mental model

```mermaid
flowchart LR
  subgraph W0["Wave 0"]
    F01["01 Process model<br/>18 notes"]
  end
  subgraph W1["Wave 1"]
    F02["02 Terminals<br/>13"]
    F03["03 POSIX shell<br/>36"]
  end
  subgraph W2["Wave 2"]
    F04["04 Bash 24"]
    F07["07 Text 19"]
    F10["10 Files 11"]
    F11["11 Network 13"]
    F13["13 Robust 15"]
    F14["14 Testing 13"]
  end
  subgraph W3["Wave 3"]
    F08["08 Userland 25"]
    F17["17 Security 18"]
    F15["15 Concurrency 13"]
    REST3["05 06 09 12 18 25"]
  end
  subgraph W4["Wave 4"]
    F16["16 Performance 9"]
    REST4["19 21 22 23 24 26"]
  end
  subgraph W5["Wave 5"]
    F20["20 Incidents 15"]
    F27["27 Reference 10"]
  end
  F01 --> F03
  F01 --> F02
  F03 --> GB{"Gate B"}
  F01 --> GA{"Gate A"}
  GA --> F03
  F03 --> F04
  F03 --> F13
  F04 --> GC{"Gate C"}
  F13 --> GC
  F03 --> F10
  F10 --> F08
  F03 --> F17
  F13 --> F15
  F15 --> F16
  F16 --> F20
  GC --> REST4
  F20 --> F27
```

The arrows are prerequisites: an edge `A --> B` means read A before B.
Everything starts at folder 01 (wave 0), and the two diamonds on its path are the exit gates, A after the process model and B after the POSIX shell language, with C waiting for both `F04` (bash) and `F13` (robust scripting).
Folders in one wave have no prerequisite among themselves, so you may interleave them, for example a bash chapter and a text-processing chapter on alternate days.
The longest chain, `01 -> 03 -> 13 -> 15 -> 16 -> 20`, has six folders, which is why six waves is the floor no ordering can beat.
Folder 10 sits in wave 2 even though it is numbered after 08, because a measured edge `10 -> 08` puts files before the userland that renames them.

## How it works

### The graph

The plan is a directed graph whose nodes are the 27 folders of `19-Shell-and-Unix-Engineering` and whose edge `A B` means "a note in B needs a note in A".
Two kinds of edge exist, and the lab keeps them apart so a reader can tell evidence from opinion.

- Hard edges (14, measured 2026-11-29): for each note, take the wikilinks on its `Prerequisites:` line, map each target to its folder, and keep the pairs whose two folders differ.
  The pairs are `01 02`, `01 04`, `03 04`, `03 07`, `01 08`, `03 08`, `10 08`, `01 10`, `03 10`, `03 13`, `03 14`, `01 17`, `03 17`, and `04 17`.
  A concrete one: `cp-mv-and-Rename-Semantics` (folder 08) lists `Inodes-and-Links` (folder 10).
- Soft edges (37): the author's recommended order from the folder README concept map and the "Paths by track" list, for example `04 05` (bash before bash internals) and `13 15` (robust scripting before concurrency).
  They are judgment, not measurement; change them and re-run the lab.

The vault's own concept map puts 10 and 12 in the "substrate" before the language (03), while the notes' `Prerequisites:` lines put 10 after 03 (`03 10`).
The plan follows the notes, because the note-level edges are what a reader trips over.

### Ordering with `tsort`

POSIX specifies `tsort` as a utility that writes "a totally ordered list of items consistent with a partial ordering of items contained in the input" (POSIX.1-2024 XCU tsort).
The input is pairs of non-empty strings separated by blanks or newlines, pairs of different items state an ordering, and "pairs of identical items shall indicate presence, but not ordering".
The lab uses the second rule to keep isolated folders: it appends `01 01`, `02 02`, and so on, so a folder with no edge still appears in the output.
The output is one item per line, and the specification notes that "the output ordering is not lexicographic, but depends on the pairs of items given as input" (POSIX.1-2024 XCU tsort, APPLICATION USAGE).
Among items that the pairs leave unordered the implementation chooses, so two correct `tsort` implementations may print different orders for the same input; the lab therefore never asserts a literal order, only that no pair is violated.

GNU coreutils states its algorithm in the header of `src/tsort.c`: "Algorithm T (Topological sort) in Donald E. Knuth, The Art of Computer Programming, Volume 1/Fundamental Algorithms, page 262" (coreutils master `src/tsort.c`, fetched 2026-11-29).
The function `tsort()` in that file is annotated with Knuth's step labels: it reads tokens in pairs and records each relation (T2 and T3), initializes the per-item counts in `new_item` and the item total with `walk_tree (root, count_items)` (both labelled T1), repeatedly scans for items with no predecessor (T4), prints the front of the queue (T5), decrements the predecessor count of each successor (T6), and removes the item (T7).
When items remain but none has a zero count, step T8 reports "input contains a loop:", walks the tree with `detect_loop` until it has printed one loop and deleted exactly one relation of it (the `do ... while (loop)` repeats only while the loop is still being assembled), sets `ok = false`, and returns to step T4, so every node is still printed and the process ends with `exit (ok ? EXIT_SUCCESS : EXIT_FAILURE)`.
An odd number of tokens is a hard error: `input contains an odd number of tokens` with `EXIT_FAILURE`.
The cost is linear in nodes plus relations apart from the lookup tree; for 27 folders and 51 pairs it is not a concern, and the point of using `tsort` is correctness by a standard tool, not speed.

### Why the lab checks the order and not the exit status

POSIX.1-2024 says that if a cycle is found, "diagnostic or warning messages shall be written to standard error reporting that there is a cycle and indicating which nodes are in the cycle(s)"; only "if the -w option is specified, these messages shall be diagnostic messages", and "if a diagnostic message is written, the final exit status shall be non-zero" (POSIX.1-2024 XCU tsort, DESCRIPTION).
So without `-w` an implementation may report a cycle as a warning and exit 0, implementations do not agree, and a script that tests `$?` to detect a cycle is wrong on some of them.

- BSD and macOS: `main` in `usr.bin/tsort/tsort.c` calls `tsort()` and then falls through to `exit(0)`, so a cycle produces `warnx("cycle in data")` and node names on standard error and a zero status, a conforming warning since no `-w` exists there (FreeBSD `usr.bin/tsort/tsort.c`, fetched 2026-11-29).
  The macOS `tsort` here behaves the same: input `a b`, `b c`, `c a` printed `tsort: cycle in data`, three node names, and `rc=0` (measured 2026-11-29, Darwin 27.3.0).
- GNU: exit 1, as above.
- BusyBox: the applet counts `cycles`, prints `cycle at NAME` through `bb_error_msg` for each, and ends with `fflush_stdout_and_exit(cycles ? 1 : 0)` (BusyBox `coreutils/tsort.c`, fetched 2026-11-29).
  The Alpine matrix image's BusyBox is built without that applet (`command -v tsort` fails, and `busybox --list` has no `tsort`; measured 2026-12-06).
  `plan_graph.sh` then uses Kahn's algorithm in `awk`, which also prints every node of a cycle, and `check` is still what decides.

All of them still print every node, so the check that works everywhere is the definition of the thing: after `tsort`, find each node's position and test that for every pair `A B` with `A != B`, `pos[A] < pos[B]`.
A cycle makes some pair fail, whichever way the implementation broke it.
That is the `check` function of the lab, a single `awk` pass, linear in the number of pairs.

### Layering into waves

`levels` assigns each folder the length of the longest prerequisite chain ending at it.
It relaxes `lvl[to] >= lvl[from] + 1` over all pairs until nothing changes, and gives up after `nodes + 2` passes, because in an acyclic graph the longest chain has at most `nodes - 1` edges, so a graph that still changes after that has a cycle.
The result is the wave table in the next section.
Folders in a wave have no hard or soft edge between them, which is the license to interleave.

### Gates: executable exit criteria

A gate is a short script that prints what the shell running it observed; you write the expected line first, run it, and treat any difference as the next thing to study.
The lab has nine probes in three gates, each tied to a specification section.

| Gate | Probe | What it proves you know | Specification |
|---|---|---|---|
| A, after folder 01 | `pid-identity` | `$$` is the invoking shell's pid even in a subshell, and a child shell has its own | POSIX.1-2024 XCU 2.5.2 (`$`: "In a subshell ... '$' shall expand to the same value as that of the current shell") |
| A | `signal-status` | a child killed by a signal has a status above 128, and the encoding is the shell's | XCU 2.8.2, which also says an implementation may assign a status above 255 |
| B, after folder 03 | `unquoted-at` | an unquoted `$@` is split into fields | XCU 2.6.5 |
| B | `redirect-order` | redirections are evaluated "from beginning to end" | XCU 2.7 |
| B | `cmdsub-newlines` | a command substitution drops every trailing newline | XCU 2.6.3 |
| B | `assign-status` | an assignment whose value is a command substitution takes that command's status | XCU 2.5.2 (`?` note) and 2.9.1 |
| C, after folders 04 and 13 | `errexit-exceptions` | where `set -e` does not fire | XCU 2.15, `set -e` |
| C | `pipeline-status` | a pipeline's status is the last command's, unless `pipefail` is on | XCU 2.9.2 |
| C | `exit-trap` | an `EXIT` trap runs and the exit status survives it | XCU 2.15, `trap` |

Two implementation facts anchor Gate A.
The kernel reports a signal death through the wait status: `WIFSIGNALED(wstatus)` is true and `WTERMSIG(wstatus)` gives the signal (wait(2), Linux man-pages).
dash converts it in `getstatus()` in `src/jobs.c`: after `retval = WTERMSIG(status)` it does `retval += 128` (dash master, fetched 2026-11-29), so `SIGTERM` (15) becomes 143.
The same function has a `pipefail` branch that walks the stages while `status == 0`, which is the implementation of the rule in XCU 2.9.2.
ksh93 and yash use different offsets (256 and 384), which the lab asserts per family and which [[Exit-Status-and-Wait-Status]] explains.

### The method: predict, run, explain, write one rule

For each gate: write the predicted line, run `gates.sh NAME` under the shell you will use at work, and if the line differs, read the linked note until you can state why in one sentence.
The evidence for predicting first is a controlled study: students who took a free-recall test after reading did worse than students who restudied when the final test came 5 minutes later, and substantially better when it came 2 days or 1 week later, even though restudying "increased students' confidence" (Roediger and Karpicke 2006, Psychological Science 17(3), abstract).
The study used prose passages, not shell, so treat the intervals as a prompt to re-run each gate after 2 days and after 1 week, not as a proven schedule for this material.

### The plan

Read each folder in the Learning order its README gives, wave by wave.
Within a wave, order folders by your track.
The counts and `solid` numbers below are volatile (as of 2026-11-29): a `seed` note is a stub, so check the `status:` line before investing a session in a note.

| Wave | Folders (notes) | Solid now | Exit evidence |
|---|---|---|---|
| 0 | 01 Process model (18) | 18 of 18 | Gate A; [[Processes-fork-exec-and-wait]], [[Exit-Status-and-Wait-Status]] |
| 1 | 02 Terminals (13), 03 POSIX shell (36) | 13 of 13, 36 of 36 | Gate B; [[Expansion-Order]], [[Field-Splitting-and-IFS]], [[Redirection-Order-and-Semantics]] |
| 2 | 04 Bash (24), 07 Text (19), 10 Files (11), 11 Network (13), 13 Robust scripting (15), 14 Testing (13) | 20 of 24, 18 of 19, 11 of 11, 0 of 13, 13 of 15, 7 of 13 | Gate C; [[errexit-Semantics-and-Exceptions]], [[pipefail-and-PIPESTATUS]], [[Traps-and-EXIT]] |
| 3 | 05 Bash internals (12), 06 Other shells (20), 08 Userland (25), 09 Structured data (13), 12 Linux interfaces (11), 15 Concurrency (13), 17 Security (18), 18 Build (9), 25 Interview drills (8) | 0 of 12, 0 of 20, 24 of 25, 1 of 13, 0 of 11, 1 of 13, 14 of 18, 0 of 9, 0 of 8 | [[Predict-the-Output-Drills]], [[Debug-This-Script-Drills]] |
| 4 | 16 Performance (9), 19 Containers and CI (12), 21 Interactive environment (12), 22 AI agents (6), 23 Organizational scale (7), 24 History (9), 26 Projects (5) | 0 of 9, 0 of 12, 0 of 12, 0 of 6, 0 of 7, 0 of 9, 0 of 5 | a project from folder 26 |
| 5 | 20 Observability and incidents (15), 27 Reference (10) | 0 of 15, 0 of 10 | [[Staff-Bar-for-Shell-and-Unix]] |

Totals as of 2026-11-29: 176 of 376 notes are `solid`, counted from each note's `status:` line.

Tracks are subsets of the same graph, so any order that is valid for the whole plan is valid for a track.

| Track | Folders | Notes | Budget at 1.5 h per note |
|---|---|---|---|
| SDE (L4-L6) | 01 03 04 07 08 13 14 17 25 | 176 | 264.0 h |
| Low-latency and quant developer | the SDE folders plus 02 12 15 16 20 | 237 | 355.5 h |
| Cloud and platform | 01 03 10 11 12 13 15 17 18 19 20 | 171 | 256.5 h |
| AI engineering | 03 13 17 22 | 75 | 112.5 h |
| Distinguished and principal | all 27 | 376 | 564.0 h |

The 1.5 hours per note is a planning assumption of the author, not a measurement.
Time your first two notes with their labs, replace the figure, and let `weeks` recompute.

## Numbers and limits

| Quantity | Value | Source |
|---|---|---|
| Folders and notes | 27 folders, 376 notes | folder README tables and `ls` of each folder, 2026-11-29 |
| Notes with `status: solid` | 176 of 376 | `status:` frontmatter of every note, 2026-11-29 |
| Prerequisite pairs | 14 hard, 37 soft, 51 total | lab: `plan_graph.sh edges` |
| Waves (longest chain) | 6; wave 0 holds only folder 01 | lab: `plan_graph.sh levels` |
| Hours at 1.5 h per note | 264.0 (SDE), 355.5 (low-latency), 256.5 (cloud), 112.5 (AI), 564.0 (all) | lab: `plan_graph.sh hours`; the 1.5 is an assumption |
| Calendar weeks | SDE 27 at 10 h per week, 24 at 11 h; all 57 at 10 h, 29 at 20 h | lab: `plan_graph.sh weeks` |
| `tsort -w` exit status | number of cycles, or an implementation maximum | POSIX.1-2024 XCU tsort; its rationale urges a maximum of at most 124 |
| Status of a child killed by `SIGTERM` | 143 (most shells), 271 (ksh93), 399 (yash) | lab: `signal-status` for the shells run here; the rest measured in the shell matrix images (Debian 13, Alpine 3.22) on 2026-11-29 |
| A process exit status | 8 bits: the value modulo 256 | POSIX.1-2024 XCU 2.8.2 (WEXITSTATUS, "modulo 256 operation") |
| Testing effect | restudy better at 5 min; testing better at 2 days and 1 week | Roediger and Karpicke 2006 |
| Lab size | 24 bats tests, 9 gates | `study_plan.bats`, `gates.sh` |

## Portability

The gates run under every shell; this table lists the answers that differ.
Evidence column: "run here" means the author executed the lab or the gate under that shell on 2026-11-29 (macOS, Darwin 27.3.0); "asserted" means `study_plan.bats` asserts the value for that family; "measured" means the same three probes (`kill -TERM` status, unquoted `$@` field count, `(set -o pipefail)`) were run once under that shell in the shell matrix images (Debian 13, Alpine 3.22) on 2026-11-29; "matrix" means the shell matrix confirmed the fact on 2026-10-25 or 2026-10-26.

| Shell | `signal-status` killed | `unquoted-at` unquoted | `set -o pipefail` | Evidence |
|---|---|---|---|---|
| POSIX sh (specification) | greater than 128, encoding implementation-defined | splits (XCU 2.6.5) | required by POSIX.1-2024 (XCU 2.9.2, `set`) | spec |
| macOS bash 3.2.57 (`/bin/bash`, `/bin/sh`) | 143 | 3 | supported | run here |
| bash 5.3.15 | 143 | 3 | supported | run here |
| zsh native | 143 | 2 (no splitting) | supported | run here |
| `zsh --emulate sh` | 143 | 3 | supported | run here |
| dash 0.5.13.5 (Homebrew) | 143 | 3 | supported | run here |
| ksh93u+ 2012-08-01 (`/bin/ksh`) | 271 | 3 | supported | run here |
| dash 0.5.12 (Debian 13 `sh`, package 0.5.12-12) | 143 | 3 | supported | asserted; measured |
| dash 0.5.12 (Alpine, package 0.5.12-r3) | 143 | 3 | rejected: `set: Illegal option -o pipefail` | asserted; measured |
| ksh93u+m 1.0.10 (Debian) | 271 | 3 | supported | asserted; measured; matrix for 256 + N |
| mksh R59c (Debian and Alpine) | 143 | 3 | supported | asserted; measured |
| yash 2.58.1 (Alpine) | 399 | 3 | supported | asserted; measured; matrix for 384 + N |
| posh 0.14.1 (Debian) | 143 | 3 | rejected: `set: pipefail: bad option` | asserted; measured |
| BusyBox 1.37.0 ash (Alpine `sh`) | 143 | 3 | supported | asserted; measured |

Native zsh not splitting unquoted expansions, and `zsh --emulate sh` splitting them, are matrix findings of 2026-10 that the "run here" rows reproduce.
Whether `pipefail` exists in a given dash release is not assumed: upstream dash added it in the commit "jobs: Implement pipefail option" of 2024-04-05 and implements it in `getstatus()`, the Homebrew 0.5.13.5 build here accepts it, Debian's 0.5.12-12 package accepts it while Alpine's 0.5.12-r3 rejects it (measured 2026-11-29), so the version number alone does not decide, and the lab decides by running `(set -o pipefail)` in a subshell.
The unguarded form is dangerous where the option is missing, because an option error in a special built-in makes a non-interactive shell exit (POSIX.1-2024 XCU 2.8.1, "Special built-in utility error: shall exit").

The utility the plan depends on is `tsort`:

| Implementation | Cycle diagnostic | Exit on cycle | `-w` | Odd token count | Source |
|---|---|---|---|---|---|
| POSIX.1-2024 | a diagnostic or a warning, required on standard error | non-zero only if a diagnostic is written, which `-w` forces; a warning may exit 0 | sets status to the number of cycles | not specified: "the application shall ensure that the input consists of pairs" | XCU tsort |
| GNU coreutils (master) | `input contains a loop:` then the nodes | 1 | accepted and ignored (`case 'w': break`) | error, exit 1 | `src/tsort.c` |
| macOS (measured) and FreeBSD (source) | `cycle in data` then the nodes | 0 | rejected: `illegal option -- w`, usage `[-dlq]` | `odd data count`, exit 1 | measured here; `usr.bin/tsort/tsort.c` |
| BusyBox | `cycle at NAME` per cycle | 1 | no options (usage `[FILE]`) | `odd input`, exit 1 | `coreutils/tsort.c` |
| uutils (main) | loop diagnostic through `show!(Error::Loop(...))`, then it breaks the cycle and continues | 1 (from source, not run: `show!` calls `set_exit_code(e.code())` and `impl UError for Error {}` keeps the default code 1) | accepted as a hidden no-op ("no-op flag, needed for POSIX compatibility") | `NumTokensOdd` error | `src/uu/tsort/src/tsort.rs`, `uucore` `macros.rs` and `mods/error.rs` |

The lab uses only POSIX `awk`, `sort`, `mktemp`, `sed`, and `tsort`, with no GNU option, so the utility differences above do not change its results; see [[Four-Userlands-GNU-BSD-BusyBox-uutils]] and [[Userland-Differences-Map]] for the general picture.

## Worked example

The [lab](../labs/27-shell-mastery-study-plan/) has `plan_graph.sh` (the graph), `gates.sh` (the nine probes), and `study_plan.bats` (24 tests).

Simplified excerpt of `plan_graph.sh`: the order check, which does not trust `tsort`'s exit status.

```sh
check() {
  [ -f "${1:-}" ] || usage
  edges "${2:-all}" | awk -v ofile="$1" '
    BEGIN { while ((getline line < ofile) > 0) pos[line] = ++n }
    {
      if (!($1 in pos) || !($2 in pos)) { print "missing " $1 " " $2; bad++ }
      else if ($1 != $2 && pos[$1] > pos[$2]) { print "violation " $1 " " $2; bad++ }
    }
    END {
      if (bad) exit 1
      print "ok " NR " pairs"
    }'
}
```

Simplified excerpt of `gates.sh`: Gate A, `signal-status`.

```sh
signal-status)
  { /bin/sh -c 'kill -TERM $$'; } 2>/dev/null
  killed=$?
  /bin/sh -c 'exit 143'
  plain=$?
  printf 'killed=%s exit=%s\n' "$killed" "$plain"
  ;;
```

Commands and the output captured on the author's machine on 2026-11-29 (bash 5.3.15 for the graph commands; the shell named for each gate):

```text
$ plan_graph.sh hours sde 1.5
9 folders, 176 notes, 264.0 hours
$ plan_graph.sh hours all 1.5
27 folders, 376 notes, 564.0 hours
$ plan_graph.sh edges hard | wc -l      # 14
$ plan_graph.sh edges all  | wc -l      # 51
$ plan_graph.sh verify
ok 51 pairs
$ plan_graph.sh verify hard
ok 14 pairs
$ plan_graph.sh levels | tr '\n' ';'
01 0;02 1;03 1;04 2;05 3;06 3;07 2;08 3;09 3;10 2;11 2;12 3;13 2;14 2;15 3;16 4;17 3;18 3;19 4;20 5;21 4;22 4;23 4;24 4;25 3;26 4;27 5;

$ bash gates.sh signal-status          $ /bin/ksh gates.sh signal-status
killed=143 exit=143                    killed=271 exit=143
$ bash gates.sh unquoted-at            $ zsh gates.sh unquoted-at
quoted=2 unquoted=3                    quoted=2 unquoted=2
$ bash gates.sh redirect-order
dup-then-null=[err] null-then-dup=[]
$ bash gates.sh errexit-exceptions
in-function
after-and-list
two
$ bash gates.sh exit-trap; echo $?
cleanup
3
```

`LAB_SHELL=bash bats --tap study_plan.bats` printed `1..24` and 24 `ok` lines (bash 5.3.15, 2026-11-29).
The other families' per-shell lines come from the `case $(lab_shell_family)` arms in the test file and await the matrix run.

The graph is deliberately re-checkable: edit `soft_edges` in the lab, add a pair that closes a loop, and `verify` exits 1 with a `violation` line while `tsort` itself may exit 0.

## Pitfalls

> [!warning] Reading in folder-number order
> Trigger: you read 01 through 27 because the numbers look like a sequence.
> Symptom: `cp-mv-and-Rename-Semantics` in folder 08 assumes `Inodes-and-Links` from folder 10, so renames and hard links arrive without the inode model they depend on.
> Fix: follow the waves (10 is in wave 2, 08 in wave 3), and re-derive the hard edges with the `Prerequisites:` scan whenever notes are added.

> [!warning] Trusting the exit status of `tsort`
> Trigger: `tsort edges >order || echo cycle`.
> Symptom: on macOS and FreeBSD a cyclic input prints `tsort: cycle in data` and exits 0, so the guard never fires and a broken plan is accepted (measured 2026-11-29; FreeBSD `main` ends in `exit(0)`).
> Fix: verify the output order against the pairs, as `check` does, or read standard error.

> [!warning] Predicting for the wrong shell
> Trigger: you answer Gate B from habit and run it on macOS, where the login shell is zsh.
> Symptom: `unquoted-at` prints `unquoted=2`, not the `3` that POSIX field splitting (XCU 2.6.5) predicts, because native zsh does not split unquoted expansions.
> Fix: run gates as `sh gates.sh NAME` for the portable answer and `zsh --emulate sh` to see the switch; the divergence is the lesson in [[Zsh-versus-POSIX]].

> [!warning] Treating a status above 255 as a value you can pass on
> Trigger: a script runs `status=$?` after a ksh93 child died of `SIGTERM` and ends with `exit "$status"`.
> Symptom: `$?` was 271, and what `exit 271` does depends on the shell that runs it.
> POSIX.1-2024 XCU 2.15 `exit` says a value greater than 256 that matches the shell's own status for a signal death makes the shell die of that signal, and leaves any other value above 255 unspecified.
> So ksh93 93u+ 2012 re-raises `SIGTERM` and a bash caller sees 143, while bash, zsh, and dash, for which 271 is not a signal status, exit 15 (all measured 2026-11-29); once the number crosses into another shell, the signal information is gone.
> Fix: handle signal deaths where you observe them; see [[Signals-Exit-Codes-and-Limits]].

> [!warning] Unguarded `set -o pipefail`
> Trigger: a script begins with `set -o pipefail` and runs under a dash release that lacks the option.
> Symptom: an option error in a special built-in makes a non-interactive shell exit (XCU 2.8.1), so the script stops before doing any work; Alpine's dash 0.5.12 printed `set: Illegal option -o pipefail` and exited 2, posh 0.14.1 printed `set: pipefail: bad option` and exited 1 (measured 2026-11-29).
> Fix: detect first with `(set -o pipefail) 2>/dev/null`, as `pipeline-status` does, and branch.

> [!warning] Studying a seed
> Trigger: you open the next note in a wave without looking at its frontmatter.
> Symptom: 200 of the 376 notes are still `seed` stubs (as of 2026-11-29), so a session reads a placeholder and teaches nothing.
> Fix: read `status:` first; work through the `solid` notes of the wave, and use the primary sources in [[Shell-Reading-List]] for the rest.

> [!warning] Rereading as a substitute for retrieval
> Trigger: a week-long review done by reading the notes again.
> Symptom: confidence rises while delayed recall does not; in the study above restudying raised confidence yet testing gave "substantially greater retention" at 2 days and 1 week.
> Fix: re-run the gates and the drills in [[Predict-the-Output-Drills]] without notes at 2 days and 1 week.

## Security and robustness

- Every lab script that creates anything uses `mktemp -d` and removes only that directory; no argument names a directory the lab later deletes.
- `PLAN_EDGES` and the order-file argument of `check` are read, never written, and a path containing a backslash or newline is outside what `check` supports because it reaches `awk` through `-v`.
- The gates execute fixed commands only; none passes data to `eval` or `sh -c` as code except the two literal strings in `signal-status`.
- Run the labs of any vault, including this one, in a throwaway container or a scratch directory: a lab is code from a document.
- Treat downloaded specifications and source trees as untrusted data: fetch each into its own empty directory, read it, and never run a build script from it.
- `gates.sh` and `plan_graph.sh` use `set -u`; posh 0.14.1 aborts on an empty `"$@"` under `-u` (shell matrix, 2026-10), which the scripts avoid by never expanding an empty `"$@"`.
- The vault is public: a personal progress log (dates, companies, pipeline notes) belongs in the private tree, not in a copy of this plan.

## The principal's view

A staff-plus engineer decides how deep a team needs to go, not how deep one person can go.
The decision is a track: most engineers need the SDE track plus one project, a handful who own platform tooling need cloud and security, and only the owners of shell standards need the full graph including folders 23 and 24.
The trade-off is breadth against retention: the 564-hour full path at the 1.5-hour assumption is about 57 weeks at 10 hours per week, and an engineer who finishes it has seen everything and may remember the early waves least, which is why the gates are re-run at intervals.
Name the downside of this plan explicitly: the soft edges are opinions, 200 notes are stubs, and the hour budget is a guess, so the plan can mislead until its numbers are replaced with measured ones.
Use the gates as an onboarding or review bar only if they are run by the learner against their own shell, because a gate copied from a neighbor tests nothing.
Use a different tool when the goal is not shell: if the work is a data pipeline over many gigabytes or a service, learn a compiled or scripting language properly and read [[When-to-Stop-Writing-Shell]]; the plan's last waves are about knowing where shell ends.
Use a different resource when the need is an answer tonight: the cookbook and cheat sheets in this folder are indexed by symptom, not by prerequisite.

## Interview questions

> [!question] L5: What does `tsort` do with the input pair `a a`, and why does a plan builder care?
>
> > [!success]- Answer
> > Identical items indicate presence but not ordering (POSIX.1-2024 XCU tsort).
> > A node with no edges would otherwise never appear in the output.
> > The lab appends `X X` for every folder so isolated folders are still printed.
> >
> > Follow-up: What happens if the input has an odd number of tokens?

> [!question] L5: Why should you write down the output of a gate before running it?
>
> > [!success]- Answer
> > Self-testing gave better recall than restudying at delays of 2 days and 1 week, although restudying felt more certain (Roediger and Karpicke 2006).
> > A prediction that fails also points at the exact note to reread.
> > The study used prose, so the intervals are a prompt and not a proven schedule for shell.
> >
> > Follow-up: At what delay did restudying win in that study, and what does that imply for a same-day quiz?

> [!question] L5: Predict the output.
> ```sh
> sh -c 'set -e; f() { false; echo in; }; if f; then :; fi; false && true; echo after'
> ```
>
> > [!success]- Answer
> > It prints `in` and then `after`.
> > `set -e` is ignored while `f` runs as the condition of `if` (XCU 2.15, `set -e`), so `echo in` runs after `false`.
> > `false && true` is an AND-OR list whose failing command is not the last, so `-e` is ignored there too.
> >
> > Follow-up: What does `set -e; (false; echo one) | cat; echo two` print, and why?

> [!question] L6: Debug this script. It claims to stop on a dependency cycle but accepts one on a Mac.
> ```sh
> if ! tsort deps.txt >order.txt; then
>   echo "cycle in deps" >&2
>   exit 1
> fi
> ```
>
> > [!success]- Answer
> > The guard tests `tsort`'s exit status, and macOS and FreeBSD `tsort` exit 0 on a cycle after printing "cycle in data" (measured; FreeBSD `main` ends in `exit(0)`).
> > POSIX lets an implementation report a cycle as a warning and exit 0 unless `-w` is given, so the BSD behavior conforms, and GNU, BusyBox, and uutils exiting 1 is their choice, so the script works there only by luck.
> > Fix it by checking the result: for every pair `A B`, the position of `A` in `order.txt` must be lower than that of `B`.
> > `tsort -w` is not the fix, because macOS `tsort` rejects it and GNU and uutils ignore it.
> >
> > Follow-up: What is the complexity of that check?

> [!question] L6: Why is the plan not simply folders 01 to 27 in order?
>
> > [!success]- Answer
> > Numbers reflect the book's part order, not prerequisites.
> > A measured edge `10 -> 08` exists: `cp-mv-and-Rename-Semantics` in 08 lists `Inodes-and-Links` in 10.
> > Layering the pairs puts 10 in wave 2 and 08 in wave 3.
> >
> > Follow-up: How would you regenerate the hard edges after adding twenty notes?

> [!question] L6: `sh -c 'kill -TERM $$'; echo $?` prints 143 in dash and 271 in ksh93. Explain.
>
> > [!success]- Answer
> > POSIX requires a status above 128 for a command killed by a signal and leaves the encoding to the implementation, noting it may exceed 255 (XCU 2.8.2).
> > dash computes `WTERMSIG(status) + 128` in `getstatus()`, which gives 143 for signal 15.
> > ksh93 reports 256 + 15 = 271, and yash 384 + 15 = 399 (shell matrix, 2026-10; measured again in ksh93u+m 1.0.10 and yash 2.58.1 on 2026-11-29).
> >
> > Follow-up: What does the caller see if that 271 is passed to `exit`?

> [!question] L6: A learner on macOS predicts `3` for the `unquoted-at` gate and gets `2`. What happened?
>
> > [!success]- Answer
> > Native zsh does not field-split the result of an unquoted parameter expansion, so `'a b'` stays one field.
> > POSIX shells split it (XCU 2.6.5), giving `a`, `b`, `c`.
> > `zsh --emulate sh` restores splitting, which the lab reproduces: `unquoted=3`.
> >
> > Follow-up: Which of the two behaviors is safer for filenames with spaces, and why do portable scripts still quote?

> [!question] L7: Design the gates as a team onboarding bar. What stops people from gaming them?
>
> > [!success]- Answer
> > Each learner predicts in writing, then runs the gate under their own shell, so the output is generated, not recalled.
> > Gates assert per shell family, so a copied answer for bash fails under zsh.
> > Re-run at 2 days and 1 week, and add a drill from [[Debug-This-Script-Drills]] that asks for a fix, not just a result.
> > The cost is maintenance: the matrix must be re-run when a shell changes, and new gates need a spec section behind them.
> >
> > Follow-up: What would make a gate non-discriminating, and how would you detect it?

> [!question] L7: How would you compute the minimum number of sequential stages in a curriculum, and what does the number tell you?
>
> > [!success]- Answer
> > Take the longest path in the DAG: relax `lvl[to] >= lvl[from] + 1` until nothing changes, then add one.
> > Here that is 6, set by `01 -> 03 -> 13 -> 15 -> 16 -> 20`.
> > It bounds how far calendar time can compress with extra learners, and it shows which edges are worth questioning: removing a soft edge on the longest chain shortens the plan, removing one off it does not.
> > A graph that still changes after `nodes + 1` passes has a cycle.
> >
> > Follow-up: Which single edge removal would shorten this plan the most?

## Related

Prerequisites: [[Shell-Reading-List]]

Next: [[Processes-fork-exec-and-wait]], [[Reading-the-POSIX-Standard]]

See also: [[Shell-and-Unix-Glossary]], [[Shell-Feature-Portability-Map]], [[Userland-Differences-Map]], [[Signals-Exit-Codes-and-Limits]], [[ShellCheck-Warning-Index]], [[Expansion-and-Redirection-Cheat-Sheet]], [[sed-awk-and-jq-Quick-Reference]], [[Incident-One-Liner-Cookbook]], [[Exit-Status-and-Wait-Status]], [[Field-Splitting-and-IFS]], [[Redirection-Order-and-Semantics]], [[errexit-Semantics-and-Exceptions]], [[pipefail-and-PIPESTATUS]], [[Traps-and-EXIT]], [[Predict-the-Output-Drills]], [[Debug-This-Script-Drills]], [[Staff-Bar-for-Shell-and-Unix]], [[Zsh-versus-POSIX]], [[Four-Userlands-GNU-BSD-BusyBox-uutils]], [[Cross-Shell-CI-Matrices]], [[bats-core]], [[When-to-Stop-Writing-Shell]]

## Further reading

- POSIX.1-2024 `tsort`: https://pubs.opengroup.org/onlinepubs/9799919799/utilities/tsort.html - the specified input format, the self-pair rule, and the cycle and `-w` requirements.
- POSIX.1-2024 Shell Command Language: https://pubs.opengroup.org/onlinepubs/9799919799/utilities/V3_chap02.html - sections 2.5.2, 2.6.5, 2.7, 2.8, 2.9.2, and 2.15 define every gate.
- GNU coreutils `src/tsort.c`: https://raw.githubusercontent.com/coreutils/coreutils/master/src/tsort.c - Knuth's Algorithm T as implemented, with loop breaking and exit status.
- BusyBox `coreutils/tsort.c`: https://raw.githubusercontent.com/mirror/busybox/master/coreutils/tsort.c - the small-footprint variant and its cycle handling.
- FreeBSD `usr.bin/tsort/tsort.c`: https://raw.githubusercontent.com/freebsd/freebsd-src/main/usr.bin/tsort/tsort.c - why the exit status is 0 after a cycle.
- FreeBSD `tsort(1)`: https://man.freebsd.org/cgi/man.cgi?query=tsort&sektion=1&format=ascii - options `-dlq` and the even-count rule.
- dash `src/jobs.c`: https://git.kernel.org/pub/scm/utils/dash/dash.git/plain/src/jobs.c - `getstatus()`, where a signal death becomes 128 plus the signal and `pipefail` is applied.
- wait(2): https://man7.org/linux/man-pages/man2/wait.2.html - the `WIFSIGNALED` and `WTERMSIG` macros the shells translate.
- Roediger and Karpicke 2006, "Test-enhanced learning": https://pubmed.ncbi.nlm.nih.gov/16507066/ - the evidence for predicting before you run.
