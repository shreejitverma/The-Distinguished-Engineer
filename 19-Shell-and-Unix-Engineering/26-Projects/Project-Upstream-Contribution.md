---
type: playbook
track: [sde, distinguished]
level:
status: solid
last_reviewed:
sources:
  - "https://pubs.opengroup.org/onlinepubs/9799919799/utilities/diff.html"
  - "https://pubs.opengroup.org/onlinepubs/9799919799/utilities/patch.html"
  - "https://pubs.opengroup.org/onlinepubs/9799919799/utilities/V3_chap02.html"
  - "https://pubs.opengroup.org/onlinepubs/9799919799/utilities/read.html"
  - "https://pubs.opengroup.org/onlinepubs/9799919799/basedefs/V1_chap12.html"
  - "https://raw.githubusercontent.com/coreutils/coreutils/master/HACKING"
  - "https://raw.githubusercontent.com/coreutils/coreutils/master/README-hacking"
  - "https://raw.githubusercontent.com/coreutils/coreutils/master/tests/sample-test"
  - "https://ftpmirror.gnu.org/gnu/bash/bash-5.3.tar.gz"
  - "https://raw.githubusercontent.com/mirror/busybox/master/docs/contributing.txt"
  - "https://raw.githubusercontent.com/mirror/busybox/master/testsuite/testing.sh"
  - "https://git.kernel.org/pub/scm/utils/dash/dash.git/about/"
  - "https://git.kernel.org/pub/scm/utils/dash/dash.git/plain/COPYING"
  - "https://raw.githubusercontent.com/koalaman/shellcheck/master/README.md"
  - "https://docs.kernel.org/process/submitting-patches.html"
  - "https://developercertificate.org/"
  - "https://git-scm.com/docs/git-bisect"
  - "https://git-scm.com/docs/git-format-patch"
  - "https://git-scm.com/docs/git-send-email"
  - "https://git-scm.com/docs/git-range-diff"
  - "https://raw.githubusercontent.com/git/git/master/Documentation/SubmittingPatches"
  - "https://www.st.cs.uni-saarland.de/papers/tse2002/"
  - "https://www.cs.purdue.edu/homes/xyzhang/fall07/Papers/delta-debugging.pdf"
  - "https://services.nvd.nist.gov/rest/json/cves/2.0?cveId=CVE-2014-6271"
  - "https://services.nvd.nist.gov/rest/json/cves/2.0?cveId=CVE-2014-7169"
  - "https://services.nvd.nist.gov/rest/json/cves/2.0?cveId=CVE-2024-3094"
  - "https://www.openwall.com/lists/oss-security/2024/03/29/4"
  - "https://pubs.opengroup.org/onlinepubs/9799919799/utilities/awk.html"
  - "https://pubs.opengroup.org/onlinepubs/9799919799/utilities/cmp.html"
  - "https://git.kernel.org/pub/scm/utils/dash/dash.git/log/"
  - "https://git.kernel.org/pub/scm/utils/dash/dash.git/tree/"
  - "https://raw.githubusercontent.com/git/git/master/t/README"
  - "https://raw.githubusercontent.com/bats-core/bats-core/master/docs/CONTRIBUTING.md"
---

# Project: An Upstream Contribution

> [!summary] Claim
> A contribution is done when a stranger can reproduce the bug from your report, watch your test fail without your patch and pass with it, and merge one small change whose message explains itself, and each of those proofs can be a shell script with an exit status.

Part of [Projects](README.md) in [Shell and Unix Engineering](../README.md).

## TL;DR

- Mechanism: reproduce on the latest upstream, bisect to the first bad version, minimize the input with ddmin, fix it with a regression test in the project's own framework, and send one self-contained patch through the project's own channel.
- Rule: the test must fail without the patch and pass with it (coreutils HACKING, "Add tests"), and every convention (subject form, line width, sign-off, test layout) comes from the project's `git log` and contribution file, never from habit.
- Trap: `git bisect run` classifies exit statuses 1 to 127 except 125 as bad, so a mistyped test command (127) or a non-executable one (126) quietly blames the oldest commit unless both endpoints are tested first.
- Portability: POSIX.1-2024 standardizes `diff -u` and `patch`, but a signal-death status is only "greater than 128" and may exceed 255 (ksh93 and yash do), and every project words its commit messages differently.
- When not to: a vulnerability goes to the project's private channel before any public reproducer, a new feature goes to the list as a question before it goes as code, and a fix you cannot wait for ships downstream while the upstream patch is in review.

## Mental model

```mermaid
flowchart LR
  A["Itch or report<br/>observed failure"] --> B["Reproduce on<br/>latest upstream"]
  B -->|"already fixed"| Z["Stop: report or<br/>ask for a backport"]
  B --> C["Bisect<br/>first bad version"]
  C --> D["Minimize<br/>ddmin to 1-minimal"]
  D --> E["Fix plus test<br/>fails before, passes after"]
  E --> F["Hygiene gates<br/>diff check, message lint"]
  F --> G["Submit v1<br/>list or pull request"]
  G --> H{"Review"}
  H -->|"changes asked"| E
  H -->|"accepted"| I["Merged<br/>NEWS, release, backport"]
```

The arrows from A to E are the engineering: each step narrows the unknown, from "something is wrong" to a version, then to a few input lines, then to a patch plus a test that separates the old behavior from the new.
The arrow from B to Z is the cheapest exit and the one most newcomers skip, because a bug that the latest upstream already fixed costs the maintainers a duplicate report.
Arrows E to F to G are mechanical gates that a script can check before a human spends time on the change.
The loop from H back to E is the normal case, not a failure: review comments produce a v2 whose message carries a changelog, and the loop ends when a maintainer applies the patch.

## How it works

### The specification

You pick one real defect (or one small, requested improvement) in a Unix tool you use, and carry it through every deliverable below.
The vault's lab builds a toy tool with a realistic bug so that each gate is executable; the project itself is done on a real upstream.

| Deliverable | Content | Gate |
|---|---|---|
| D1 Report | version, platform, a shell transcript that shows the failure, and a counter-example from another implementation | G1 |
| D2 Bisect | the first bad release or commit, found with a test command that follows the `git bisect run` protocol | G2, G3 |
| D3 Minimal input | a reproducer that is 1-minimal: removing any one more line makes the failure vanish | G4 |
| D4 Fix | one logical change, based on the latest upstream, with no unrelated edits | G6, G7 |
| D5 Regression test | added to the project's own test suite, failing before the fix and passing after | G5 |
| D6 Message | subject, body, trailers (sign-off, `Fixes:`) in the project's convention | G8 |
| D7 Submission | the project's channel, threaded, one patch per logical change | G9 |
| D8 Review | every comment answered, a v2 with a changelog if code changed | G10 |
| D9 Follow-up | NEWS or docs updated, a backport question asked if users on old releases are affected | G11 |

### Definition of done

The "test suite that defines done" is this gate list.
Gates G2 to G8 are executable and the lab implements them; the rest need a person.

| Gate | Check | Lab script |
|---|---|---|
| G1 | reproduced on the latest upstream, not only on a release | none (human) |
| G2 | the bisect test command is itself proven: oldest good, newest bad | `bisect-run.sh` endpoint check |
| G3 | bisect converges in ceil(log2(n-1)) tests, tolerates skips | `bisect-run.sh` |
| G4 | the reproducer is 1-minimal and the predicate checks the original symptom | `ddmin.sh`, `repro-tsvcol.sh` |
| G5 | the test fails on the old tool and passes on the fixed one | `regress-check.sh` |
| G6 | the patch adds no trailing whitespace, no space-before-tab, no missing final newline | `diffcheck.sh` |
| G7 | the patch applies to the latest upstream and builds with the project's own checks | none (human, `make syntax-check` for coreutils) |
| G8 | the message follows the rules in the table of Step 6 | `msglint.sh` |
| G9 | sent through the channel the project documents | none (human) |
| G10 | each review comment answered, v2 carries a changelog | none (human) |
| G11 | NEWS and docs updated where the project keeps them | none (human) |

### Review checklist

A reviewer reads your submission in this order, and so should you before sending it.

- [ ] The report names the version, the platform, and the exact command, and a reader can paste the reproducer into a clean shell.
- [ ] The base is the latest upstream, and the failure still occurs there.
- [ ] The introducing commit or release is named, or the bisect states why it could not be found.
- [ ] The test fails without the fix, for the stated reason, and passes with it.
- [ ] The test would also have caught the neighboring variants of the bug, not only the reported instance.
- [ ] The patch contains one logical change and no unrelated reformatting.
- [ ] Every added line passes the whitespace gate, and the code follows the surrounding style.
- [ ] The message says what was wrong, why the change is right, and what was considered and rejected.
- [ ] Trailers are present in the project's form: sign-off, `Fixes:`, report links.
- [ ] Any binary or generated fixture has a generator or a provenance note.
- [ ] Documentation and NEWS are updated if a user can observe the change.
- [ ] Legal status is clear: a sign-off under the DCO, or a copyright assignment on file where the project requires one.

### Step 1: choose a project and a channel

The channel decides the format, so settle it before writing code.

| Project | Where bugs and patches go | Test layout | Legal | Source |
|---|---|---|---|---|
| GNU coreutils | the bug address printed by each program's `--help`; the patch is `git format-patch --stdout -1`, emailed | `tests/`, run one with `make check TESTS=tests/misc/new-test SUBDIRS=. VERBOSE=yes` | FSF copyright assignment when the change adds more than about 10 lines | coreutils HACKING, README-hacking |
| GNU bash | `bug-bash@gnu.org`, composed with the `bashbug` program | `tests/NAME.tests` plus `NAME.right` plus `run-NAME`, driven by `tests/run-all` | not stated in the README | bash-5.3 README, tests/run-all |
| dash | repository `git.kernel.org/pub/scm/utils/dash/dash.git`; the page shows Herbert Xu as author of the release commits; no submission address is stated on the about, log, or tree page | no test suite in the repository: the top level holds only `src/`, `autogen.sh`, `configure.ac`, `Makefile.am`, `ChangeLog`, `ChangeLog.O`, and `COPYING` (dash.git tree, as of 2026-11) | BSD-style three-clause licence in `COPYING`; no sign-off or assignment rule stated there | dash.git about, log, tree, and `COPYING` |
| BusyBox | `busybox@busybox.net`; ask on the list before adding an applet | `testsuite/` using the `testing` helper with five arguments | none stated | docs/contributing.txt, testsuite/testing.sh |
| Linux kernel | the maintainers and lists found with `scripts/get_maintainer.pl` | project specific | Signed-off-by under the Developer Certificate of Origin | submitting-patches |
| Git | the mailing list, with `git send-email`, GitGitGadget, or `b4` | `t/` with numbered scripts such as `t0000-basic.sh`, each runnable alone as `sh ./t3010-ls-files-killed-modified.sh` (git t/README) | Signed-off-by | SubmittingPatches, t/README |
| ShellCheck, bats-core | GitHub issues and pull requests (bats-core docs/CONTRIBUTING.md); ShellCheck: bugs on the GitHub issue tracker, patches as GitHub pull requests, with a DevGuide on its wiki (README, as of 2026-11) | bats-core: `test/*.bats`, run all with `bin/bats test` or one with `bin/bats test/file.bats`; ShellCheck: `cabal test` (README) | bats-core: no sign-off or assignment stated, only a link to its LICENSE; ShellCheck: contributions licensed under the GNU GPLv3 and the contributor retains the copyright | bats-core docs/CONTRIBUTING.md, ShellCheck README |

Pick a tool where the failure reproduces in five shell lines, where the test suite runs in under a minute on your machine, and where the list archive shows maintainers answering newcomers within weeks.
That last criterion is advice, not a sourced fact; read the archive to check it.

### Step 2: reproduce on the latest upstream

Both fetched guides open with the same rule.
Coreutils: "Base any changes you make on the latest upstream sources" (HACKING, "Use the latest upstream sources").
BusyBox: do not work with the last release, "as there is a good chance that somebody has already fixed the bug you found" (docs/contributing.txt, "Checkout the Latest Code").

Build from the repository, not from a tarball.
Coreutils needs a bootstrap because "we've opted to keep only the highest-level sources in the Git repository"; the documented sequence is `make -f cfg.mk`, which runs `./bootstrap`, `./configure --quiet`, and `make`, after which `git diff` must show no difference (README-hacking, "First Git checkout").
Building from git also removes a trust gap that the xz incident exposed: the backdoor's build hook was present "solely in the distributed tarballs" and not in the repository (see Pitfalls).

A report that gets fixed carries the facts a maintainer needs, and the two upstreams state them in their own words.
The bash README lists the version and release status, the machine and OS, the compilation flags, "a description of the bug", "a recipe for recreating the bug reliably", and "a fix for the bug if you have one" (bash-5.3 README, "Reporting Bugs").
BusyBox asks for "a transcript of a shell session that demonstrates the bad behavior" plus "a counter example showing what an equivalent GNU app does", and warns that reports without such detail "may never be fixed" (docs/contributing.txt, "Bug Reporting").

For a shell-level reproducer, fix the environment: run it as `env -i PATH=... LC_ALL=C sh -c '...'` so that a stray `IFS`, locale, or alias cannot be the cause, and state the exact shell and version.

### Step 3: bisect

`git bisect` is binary search over history.
Given a known-good and a known-bad commit, git picks a commit between those two endpoints, asks whether it is "good" or "bad", and keeps narrowing the range until it finds the exact commit that introduced the change (git-bisect, DESCRIPTION).
`git bisect run CMD` automates the question, and the exit status of CMD is the answer.

| Exit status of CMD | git bisect run meaning | Why |
|---|---|---|
| 0 | good (old) | the failure is absent |
| 1 to 124, 126, 127 | bad (new) | "between 1 and 127 (inclusive), except 125" |
| 125 | skip: this revision cannot be tested | "the highest sensible value", chosen because 126 and 127 belong to POSIX shells |
| 128 to 255 | abort the whole bisect | "Any other exit code will abort the bisect process" |

All rows are from git-bisect, "Bisect run".
The same page notes that `exit(-1)` leaves status 255 because the value is "chopped with & 0377", so a crash-signal status above 127 aborts instead of blaming a commit.

The protocol overlaps with POSIX on purpose.
POSIX assigns 127 to "command not found" and 126 to "found but not executable", and a signal death "greater than 128" with the signal identified "in an implementation-defined manner"; it also says shells "are permitted to assign an exit status greater than 255" for a signal (POSIX.1-2024 XCU 2.8.2).
Git's own page says 126 and 127 "do not matter, as they are normal errors in the script, as far as bisect run is concerned", which is exactly the trap: a script error is a verdict.

The lab's `bisect-run.sh` reproduces the protocol over a directory of versions `v01.sh` to `vNN.sh` and adds the safeguard git leaves to you: it tests the oldest version (must be good) and the newest (must be bad) before searching.
With that check a mistyped command stops the run with `error: oldest version v01.sh is not good (exit 127)` instead of printing a confident wrong answer (lab test "a mistyped test command exits 127, counts as bad, and is caught by the endpoint check").
It also keeps git's skip behavior: a skipped version is retried next to its neighbors, and when only skipped versions remain it reports the candidate range instead of guessing (git-bisect, "Bisect skip": if you skip a commit adjacent to the one you are looking for, Git "will be unable to tell exactly which of those commits was the first bad one").

The cost is logarithmic: 64 versions need 2 endpoint tests plus 6 search tests (lab transcript below), where a linear scan from v01 to v41 needs 41.
Real histories are a DAG with merges (`--first-parent` follows only the first parent of a merge, git-bisect, Options); the lab's linear list demonstrates the protocol, not git's commit selection.

A bisect test command must do three jobs that are easy to confuse.
It must build the revision (a build failure is a skip, exit 125, not a bad).
It must run the reproducer.
It must translate the result into 0 or 1 and nothing else.
The shell makes that translation fragile, so write the test as a short `sh` script that ends with an explicit `[ ... ]` or `exit`, and see the debug-this-script question below.

### Step 4: minimize with delta debugging

A maintainer cannot debug a 200-line input.
Delta debugging (Zeller and Hildebrandt, "Simplifying and Isolating Failure-Inducing Input", IEEE TSE 28(2), February 2002) shrinks a failing input to a 1-minimal one: removing any single further element makes the failure disappear.
The paper's headline case study reduced a Mozilla crash that took 95 user actions to 3, and "896 lines of HTML to the single line that caused the failure", in 139 automated test runs, "or 35 minutes on a 500 MHz PC" (paper abstract).

The ddmin algorithm works on n subsets of the input, starting at n = 2:

1. Try each subset alone: if one still fails, keep it and restart with n = 2.
2. Otherwise try each complement (the input minus one subset): if one still fails, keep it and continue with n - 1 (at least 2).
3. Otherwise, if n is smaller than the input size, double n (capped at the size) and repeat.
4. Stop when n equals the size and no removal of one element still fails.

The worst case is `n^2 + 3n` tests for an input of `n` elements (paper, Proposition 12), and the typical case is far cheaper.
For n = 2 the complements equal the subsets, so the lab does not retest them.

The lab's `ddmin.sh` is this algorithm at line granularity, with the predicate supplied as a command that exits 0 when "the failure still reproduces".
Measured by the lab: a 200-line TSV input in which two lines trigger the bug shrinks to one line in 12 tests, and a failure that needs two specific lines at once (a `BEGIN` line and an `END` line among 100) shrinks to exactly those two lines in 75 tests.
The result is 1-minimal, not minimum: there are two single-line answers in the first case, and which one you get depends on the order of the search.

The predicate is the part you must get right.
`repro-tsvcol.sh` does not ask "did the tool fail?"; it asks "does the tool's output differ from the awk reference for this input?".
A looser predicate, such as "exit status non-zero", lets the minimizer wander to a different failure (a truncated line that makes the tool crash), and you then report a bug nobody asked about.

### Step 5: fix it and prove it in the project's framework

Each project has its own test idiom, and learning it is part of the contribution.

Coreutils' template `tests/sample-test` (excerpt, comments and license omitted):

```sh
. "${srcdir=.}/tests/init.sh"; path_prepend_ ./src
print_ver_ FIXME
FIXME > out || fail=1
cat <<\EOF > exp || framework_failure_
FIXME
EOF
compare exp out || fail=1
Exit $fail
```

BusyBox' `testsuite/testing.sh` defines `testing`, which "takes five arguments": description, commands, expected stdout, data written to a file named `input`, and data written to stdin; it prints `PASS:` or `FAIL:`, counts failures in `FAILCOUNT`, and with `VERBOSE` set shows the `diff -u` of a failed case.

Bash drives a transcript comparison.
`tests/run-alias` in bash-5.3 is two lines:

```sh
${THIS_SH} ./alias.tests > ${BASH_TSTOUT} 2>&1
diff ${BASH_TSTOUT} alias.right && rm -f ${BASH_TSTOUT}
```

and `tests/run-all` prints "Any output from any test, unless otherwise noted, indicates a possible anomaly", then runs every `run-*` script except itself, `run-minimal`, and `run-gprof` (the bash-5.3 tarball has 88 files named `run-*`, among them `run-all` and `run-minimal`).
A bash regression test is therefore a few lines appended to a `.tests` file plus the expected lines added to the matching `.right` file.

The rule is the same everywhere, and coreutils states it best: "If you fix a bug, add at least one test that fails without the patch, but that succeeds once your patch is applied" (HACKING, "Add tests").
It adds a note for contributors who cannot write the test: "provide scenarios, input/output pairs, or whatever" and someone else will massage them into a test.
Coreutils tests run under `SHELL=/bin/sh` by default (HACKING lists it among the significant test variables), so a test written for bash alone fails in review.

`regress-check.sh TEST OLD NEW` is the rule as a script.
It runs the test against the old tool and the fixed tool and accepts only fail-then-pass.
It rejects a vacuous test (`rejected: the test passes without the fix, so it proves nothing`), a test that fails on the fix, and a test that cannot run (status 126 or 127 on either side).

The test must cover the class of the bug, not the instance.
The toy's `test-tsvcol.sh` checks three variants of one mechanism (two adjacent tabs, the same input read at the other column, a leading tab), because a fix that handles only the reported line is the usual way a regression comes back.

### Step 6: the patch and the message

The code change is one logical change.
BusyBox: "Please do not try to 'bundle' two patches together into one."
Kernel: "Solve only one problem per patch", and when a change is a series, "take special care to ensure that the kernel builds and runs properly after each patch", because "developers using git bisect to track down a problem can end up splitting your patch series at any point" (submitting-patches, "Separate your changes").
That second sentence is the bisect rule of Step 3 seen from the author's side: an intermediate commit that does not build costs the next person a skip.

The message conventions differ, so read the project's `git log` first (git's guide says to run `git log --no-merges` on the files you change if in doubt).

| Project | Subject | Width | Trailers and extras | Source |
|---|---|---|---|---|
| coreutils | `program_name: change-description`, or `doc:`, `tests:`, `build:`, `maint:` | lines at most 72, so the generated ChangeLog stays within 80 with its leading TAB | ChangeLog-style entries in the body; "Introduced by commit v8.12-103-g54cbe6e." style note from `git describe`; NEWS blurb with `[bug introduced in coreutils-8.13]`; no edits to ChangeLog files | HACKING, "Commit log requirements" |
| git | `area: summary`, no full stop, first word after the prefix lower case | 50 characters is the soft limit | imperative mood; problem statement in the present tense; `Signed-off-by:` last | SubmittingPatches |
| Linux kernel | `subsystem: summary phrase`, "no more than 70-75 characters" | body wrapped at 75 columns | `Fixes:` with at least 12 SHA-1 characters and the one-line summary, exempt from wrapping; `Closes:` for the report; `Link:`; `Reported-by:`; `Signed-off-by:` | submitting-patches |
| dash | `area: Capitalized summary`, for example `expand: Fix out-of-bounds syntax table access` | not stated | the commit list on the log page (as of 2026-11, that example is dated 2026-11-11) shows the form, nothing more | dash.git log page |
| BusyBox | list mail with subject `[PATCH] - Adds "transmogrify" feature to "foo"` and a pseudo-header (`Package`, `Version`, `Severity`) | not stated | says to send patches as attachments (preferred, not required) | docs/contributing.txt |

Note the conflict in the table: git lower-cases the word after the prefix and dash capitalizes it.
There is no universal rule, which is why `msglint.sh` takes its rules from the guides rather than from a taste.

`msglint.sh` checks the rules that are mechanical and sourced:

| Rule | Source |
|---|---|
| subject is `area: summary`, at most 72 columns, no trailing full stop | coreutils HACKING (form and width), git SubmittingPatches (full stop) |
| second line blank, a body present | coreutils HACKING ("a one-line summary, a blank line, and ChangeLog-style entries") |
| every body line at most 72 columns, `Fixes:` lines exempt | coreutils HACKING, kernel submitting-patches (tags exempt) |
| no trailing whitespace | coreutils HACKING, "Avoid trailing white space" |
| `Fixes: <12 or more hex digits> ("subject")` | kernel submitting-patches |
| with `-s`, the last line is `Signed-off-by: Name <address>` | Developer Certificate of Origin, kernel submitting-patches |

It cannot check "describe your changes in imperative mood" (kernel and git both require it) because that needs a parser of English, so that rule stays in the human checklist.

`diffcheck.sh` is the lab's version of `git diff --check`, which coreutils HACKING recommends: it reads a unified diff, follows the `@@ -a,b +c,d @@` counts, and reports only lines the patch adds.
It checks trailing whitespace, a space before a tab in the indent, and an added last line with no newline (the diff's `\ No newline at end of file` marker).
POSIX specifies the diff format it consumes: `-u` and `-U n` produce unified context, "designed by Wayne Davison", with line numbers rendered `%1d` (POSIX.1-2024 XCU diff, rationale).

### Step 7: submit and iterate

Mechanics, as the fetched guides state them:

- `git format-patch` produces one mail-ready file per commit: the commit message, the `Signed-off-by:` trailers, a line of three dashes, the diffstat, and the diff (SubmittingPatches).
- `-v <n>` labels a revision (`[PATCH v2]`), `--cover-letter` adds a cover message, `--rfc` marks a request for comments, and `--base` records the base tree so reviewers know what the series applies to (git-format-patch).
- `--range-diff=<previous>` inserts a comparison of the old and new series into the cover letter, so a reviewer sees what changed between v1 and v2 without rereading everything (git-format-patch, git-range-diff: "shows the differences between two versions of a patch series").
- `git send-email --dry-run` will "Do everything except actually send the emails", `--annotate` lets you edit each patch before it goes, and `--thread` adds `In-Reply-To` and `References` so a series stays in one thread (git-send-email).
- Send patches inline, not as attachments: the kernel guide says "Do not attach the patch as a MIME attachment" because attachments cannot be quoted in review; the BusyBox guide says attachments are preferred but not required, so the two projects disagree and you follow the one you are writing to.
- Answer every review comment: "You must respond to those comments; ignoring reviewers is a good way to get ignored in return", and when a comment does not change the code, still leave "a comment or changelog entry" (submitting-patches, "Respond to review comments").
- When you send v2, "add a patch changelog to the cover letter or to individual patches", placed after the `---` marker so it does not enter the commit message.
- Use trimmed, interleaved replies and do not top-post (submitting-patches).
- A resend after "a couple of weeks" of silence is acceptable and is marked `RESEND`; a changed patch is a new version, not a `RESEND`.
- If you have a long series, "only post say 15 or so at a time and wait for review and integration" (submitting-patches).

Review changes the patch; the gates of Step 5 and 6 run again on every version.

### Step 8: legal status and provenance

Most projects require a statement that you may submit the code.
The Developer Certificate of Origin 1.1 has four clauses: (a) you created it and may submit it under the file's license, (b) it builds on existing work under a compatible license, (c) someone who certified (a) or (b) gave it to you unmodified, and (d) you understand the contribution and your sign-off are public and kept indefinitely.
A `Signed-off-by:` trailer asserts all four, and the kernel guide adds "using a known identity (sorry, no anonymous contributions.)"; `git commit -s` adds the trailer.

GNU packages use a different instrument.
Coreutils requires a copyright assignment on file with the FSF when "your change is significant (i.e., if it adds more than ~10 lines)", and warns the process "can take a few weeks", so start it before you write the patch (HACKING, "Copyright assignment").

### The lab toolkit

The lab ([lab](../labs/26-project-upstream-contribution/)) implements gates G2 to G8 on a toy tool.
`tsvcol COL` prints one column of tab-separated input.
Versions before v41 use `awk -F '\t'`; from v41 a "speedup" reads fields with `IFS` set to a tab, and because a tab is IFS white space, consecutive tabs merge and an empty column vanishes (POSIX.1-2024 XCU 2.6.5, Field Splitting; `read` applies "a modified version of the field splitting algorithm specified in 2.6.5", which keeps the white-space merging, XCU read).

| Script | Role | Rule it encodes |
|---|---|---|
| `mkhistory.sh` | generates N versions, the bug landing at a chosen one | a fixture with known ground truth |
| `probe-tsvcol.sh` | the bisect test command (0 good, 1 bad, 125 skip) | git bisect run protocol |
| `bisect-run.sh` | binary search with endpoint checks and skip handling | G2, G3 |
| `repro-tsvcol.sh`, `needs-begin-end.sh` | ddmin predicates | G4 |
| `ddmin.sh` | line-level delta debugging | G4 |
| `test-tsvcol.sh` | the regression test | G5 |
| `regress-check.sh` | fail-before, pass-after | G5 |
| `diffcheck.sh` | whitespace and newline check of the added lines | G6 |
| `msglint.sh` | commit message rules | G8 |
| `contribution-loop.sh` | runs the whole loop, prints a transcript | all |

## Numbers and limits

Sourced figures are as of 2026-11 unless a date is given; lab figures were produced by running the lab on the host named in the Portability section.

| Quantity | Value | Source or producer |
|---|---|---|
| coreutils commit-log line width | at most 72 columns, so generated ChangeLog lines with a TAB stay within 80 | coreutils HACKING |
| git subject soft limit | 50 characters | git SubmittingPatches |
| kernel subject and body width | summary "no more than 70-75 characters"; body wrapped at 75 columns | submitting-patches |
| `Fixes:` abbreviation | at least the first 12 characters of the SHA-1 | submitting-patches |
| copyright assignment threshold (coreutils) | a change adding more than about 10 lines; "a few weeks" to complete | coreutils HACKING |
| coreutils repository size | "about 50MB", history back to 1991 (stated in the file, not measured here) | coreutils HACKING |
| `git bisect run` verdicts | 0 good; 1-127 except 125 bad; 125 skip; others abort | git-bisect |
| `diff` exit status | 0 no differences; 1 differences; greater than 1 error | POSIX.1-2024 XCU diff |
| `patch` exit status | 0 success; 1 lines written to a reject file; greater than 1 error | POSIX.1-2024 XCU patch |
| `patch` search window | at least 1000 bytes forward and backward from the hunk's line number | POSIX.1-2024 XCU patch |
| ddmin worst case | `n^2 + 3n` tests for `n` elements | Zeller and Hildebrandt 2002, Proposition 12 |
| delta debugging case study | 95 actions to 3; 896 lines to 1; 139 runs, 35 minutes on a 500 MHz PC | same paper, abstract |
| series size | "15 or so at a time" | submitting-patches |
| bash-5.3 test scripts | 88 files named `run-*`, 87 `.right` files, 83 `.tests` files in `tests/` | counted in the bash-5.3 tarball |
| dash release | 0.5.13.6, commit dated 2026-11-11 | dash.git about page, fetched 2026-11-29 |
| Shellshock CVE records | CVE-2014-6271 published 2014-09-24; CVE-2014-7169 published 2014-09-25, "because of an incomplete fix for CVE-2014-6271" | NVD |
| xz backdoor record | CVE-2024-3094 published 2024-03-29, CVSS base score 10.0 | NVD |
| lab: bisect over 64 versions, bug in v41 | 6 search tests plus 2 endpoint tests | `contribution.bats`, run 2026-11-29 |
| lab: ddmin, 200 lines, 2 trigger lines | 1 line left, 12 tests (including the initial check) | `contribution.bats`, run 2026-11-29 |
| lab: ddmin, `BEGIN` and `END` among 100 lines | 2 lines left, 75 tests | `contribution.bats`, run 2026-11-29 |
| lab suite | 26 tests, all passing on bash 5.3.15 on macOS (Darwin 27.3.0, arm64) | run 2026-11-29 |

## Portability

The toolkit is plain `sh`, `awk`, `diff`, `cmp`, `sed`, `mktemp`, and `printf`.
Cells marked (host) were run here on 2026-11-29 on macOS with `sh` resolving to bash 5.3.15, awk 20200816 (the one true awk), and gawk 5.4.2.
Cells marked (matrix) were measured on 2026-11-29 with the interview question's `read` snippet and `sh -c 'kill -9 $$'; echo $?` in the shell matrix images (Debian 13 and Alpine 3.22) and, for macOS `/bin/sh` and `/bin/ksh`, on the host; the lab's per-family `case` arms assert the same SIGKILL numbers.
Cells marked (spec) cite POSIX.1-2024.

| Shell | Adjacent tabs merge in `read` with `IFS` a tab (the toy bug) | `$?` after a child dies of SIGKILL (signal 9) | Note for the toolkit |
|---|---|---|---|
| POSIX sh | yes (spec: tab is IFS white space, XCU 2.6.5, applied by `read`) | greater than 128, which signal is implementation-defined, may exceed 255 (spec: XCU 2.8.2) | `exit n` with n above 256 that maps to a signal status ends the shell as if killed by that signal (spec: XCU 2.15, exit, added by Austin Group Defect 51) |
| macOS bash 3.2 | yes (matrix, host `/bin/sh`) | 137 (matrix, host `/bin/sh`) | `/bin/sh` on macOS is this bash in POSIX mode |
| bash, current | yes (host, bash 5.3.15; matrix) | 137 (host; matrix) | all 26 lab tests pass |
| zsh, native | yes (matrix) | 137 (matrix) | `status` is a read-only special parameter: `zsh -c 'status=1'` prints "read-only variable: status" (host), so the scripts never assign a variable named `status` |
| zsh, `--emulate sh` | yes (matrix) | 137 (lab arm `zsh-sh`) | native zsh does not split unquoted expansions, which is why the toy reads with `read`, not `set --` |
| dash | yes (matrix) | 137 (matrix) | none |
| ksh93 | yes (matrix, ksh93u+m 1.0.10 and macOS ksh93u+ 2012) | 265, that is 256 + 9 (matrix, both versions) | statuses above 255 are allowed by XCU 2.8.2; `exit 265` in ksh93u+m 1.0.10 exits with status 9, not by a signal (matrix) |
| mksh | yes (matrix) | 137 (matrix) | none |
| yash | yes (matrix, yash 2.58.1) | 393, that is 384 + 9 (matrix) | statuses above 255 are allowed by XCU 2.8.2; `exit 393` exits with status 137, not by a signal (matrix) |
| posh | yes (matrix) | 137 (matrix) | posh aborts on an empty `"$@"` under `set -u` (measured in the shell matrix), so `diffcheck.sh` passes `${1+"$@"}` |
| BusyBox ash | yes (matrix) | 137 (matrix) | none |

Utilities, where the toolkit depends on them:

| Utility | POSIX.1-2024 | Apple and BSD | GNU | BusyBox | uutils |
|---|---|---|---|---|---|
| `diff -u`, `-U n` | yes, unified output specified (spec: XCU diff) | Apple diff (based on FreeBSD diff) produced the diffs `diffcheck.sh` parsed (host) | `-u` and `-U` were taken from GNU diff into the standard (spec: XCU diff, rationale) | not run here | not covered |
| `patch` | yes, with `-p num`, `.orig` and `.rej` (spec: XCU patch) | patch 2.0-12u11-Apple present on the host; the lab does not call it | not run here | the BusyBox guide documents `patch -p1 < mychanges.patch` | not covered |
| `awk` | yes (spec: XCU awk) | the one true awk 20200816 gave identical `msglint.sh` and `diffcheck.sh` output to gawk 5.4.2 (host) | gawk 5.4.2 (host) | not run here | not covered |
| `mktemp -d` | no page for it at the standard's site (HTTP 404 when fetched), so not shown to be a POSIX.1-2024 utility | present on the host | not run here | not run here | not covered |
| `cmp -s` | yes, `cmp [-l\|-s] file1 file2` (spec: XCU cmp) | used by `repro-tsvcol.sh` (host) | not run here | not run here | not covered |

mawk, the original awk 2025, and BusyBox awk are exercised by the integrator's matrix through the lab's PATH shim test; the scripts use only portable awk constructs (no regex intervals, no `\t` inside bracket literals, dynamic regex strings).

## Worked example

The lab is at [lab](../labs/26-project-upstream-contribution/).
`contribution-loop.sh` runs the whole contribution on the toy tool, and its transcript is asserted byte for byte by the last test of `contribution.bats`.

The bug as a contributor sees it (excerpt, simplified: the `case` arms for columns 1 and 2 are the same as for 3):

```sh
# v41 and later: the "speedup"
tab=$(printf '\t')
while IFS=$tab read -r f1 f2 f3 _; do
  case $1 in
    3) printf '%s\n' "$f3" ;;
  esac
done
# v40 and earlier
exec awk -F '\t' -v c="$1" '{ print $c }'
```

The bisect test command (verbatim, `probe-tsvcol.sh`):

```sh
#!/bin/sh
# probe-tsvcol.sh VERSION_FILE: the test command for bisect-run.sh.
# Exit 0: column 3 of "a<TAB><TAB>c" is "c" (good). Exit 1: the bug is present (bad).
# Exit 125: the version cannot be tested (missing, or it fails to run at all).
set -u

[ -r "${1-}" ] || exit 125
tab=$(printf '\t')
# shellcheck disable=SC2086,SC2248 # LAB_SHELL may be a command plus options such as "zsh --emulate sh"
got=$(printf 'a%s%sc\n' "$tab" "$tab" | ${LAB_SHELL:-sh} "$1" 3) || exit 125
[ "$got" = c ]
```

The regression test that accompanies the fix (verbatim, `test-tsvcol.sh`):

```sh
#!/bin/sh
# test-tsvcol.sh TOOL: the regression test that goes with the fix.
# Exit 0 when TOOL keeps empty tab-separated fields, 1 when it does not.
set -u

tool=$1
tab=$(printf '\t')
fail=0

# check INPUT COL EXPECTED
check() {
  # shellcheck disable=SC2086,SC2248 # LAB_SHELL may be a command plus options such as "zsh --emulate sh"
  got=$(printf '%s\n' "$1" | ${LAB_SHELL:-sh} "$tool" "$2") || fail=1
  [ "$got" = "$3" ] || fail=1
}

check "a${tab}${tab}c" 3 c
check "a${tab}${tab}c" 2 ""
check "${tab}b" 2 b
exit "$fail"
```

The search loop of `bisect-run.sh` (simplified excerpt; the real script also keeps a skip marker per version and prints each verdict):

```sh
lo=1; hi=$n                                  # v01 is good, vNN is bad (checked first)
while [ $((hi - lo)) -gt 1 ]; do
  mid=$((lo + (hi - lo) / 2))
  # nearest untested version to mid: mid, mid+1, mid-1, mid+2, ...
  run_one "$idx"                             # sets rc and verdict
  case $verdict in
    good) lo=$idx ;;
    bad) hi=$idx ;;
    *) : >"$work/skip.$idx" ;;               # exit 125
  esac
done
```

The ddmin loop of `ddmin.sh` (simplified excerpt):

```sh
n=2
while :; do
  len=$(lines "$work/cur"); [ "$len" -gt 1 ] || break
  [ "$n" -le "$len" ] || n=$len
  # 1. any single chunk (of n) still fails?   keep it, n=2, restart
  # 2. (only if n > 2) any complement fails?  keep it, n=n-1, restart
  [ "$n" -lt "$len" ] || break                # 3. no removal worked and n == len: 1-minimal
  n=$((n * 2))
done
```

The expected transcript (from the lab; identical to what the final test asserts):

```text
== 1. history: 64 versions, the bug lands in v41
== 2. bisect
endpoints
  v01.sh good (exit 0)
  v64.sh bad (exit 1)
search
  v32.sh good (exit 0)
  v48.sh bad (exit 1)
  v40.sh good (exit 0)
  v44.sh bad (exit 1)
  v42.sh bad (exit 1)
  v41.sh bad (exit 1)
first bad: v41.sh
tests: 6 bisect + 2 endpoint
== 3. minimize
lines: 200 -> 1
tests: 12
minimal input: k77<TAB><TAB>z
== 4. regression test
old: FAIL (exit 1)
new: pass (exit 0)
accepted: the test fails without the fix and passes with it
== 5. patch
diffcheck: ok
== 6. commit message
msglint: ok
```

The message that the last step lints (text of the heredoc in `contribution-loop.sh`):

```text
tsvcol: split columns with awk, not read

The read-based version splits on IFS. A tab is IFS white space, so
consecutive tabs merge into one separator and an empty column vanishes:
column 3 of "a<TAB><TAB>c" printed an empty line instead of "c".
Split with awk and a literal tab, which keeps empty fields.

Fixes: 3f9a1c0b7d2e ("tsvcol: parse columns with read")
Signed-off-by: A. Contributor <contributor@example.com>
```

The hash in the `Fixes:` line is a placeholder for the toy, not a real commit.

`bats contribution.bats` on the host passed all 26 tests (the plan line `1..26` and no `not ok`), including the exact-path test of the bisect (which makes 2 endpoint tests and 6 search tests for 64 versions) and the PATH-shim test that runs the lint and diff checks under every awk installed (the one true awk 20200816 and gawk 5.4.2 on this host).

What the transcript teaches that prose does not: the bisect visits v32, v48, v40, v44, v42, v41, never v30 or v50, and the minimizer ends in 12 tests rather than 200, so the cost of a precise report is a few seconds of machine time.

## Pitfalls

> [!warning] A bisect test command that cannot run counts as bad
> Trigger: `git bisect run ./test.sh` where `test.sh` has a typo, lost its execute bit, or calls a tool absent on old revisions.
> Symptom: status 127 or 126 falls inside "1 to 127 except 125", so every revision is "bad" and git names the oldest candidate with full confidence (git-bisect, "Bisect run"; POSIX.1-2024 XCU 2.8.2 for the statuses).
> Fix: run the test by hand on a known-good and a known-bad revision first, and make the script exit 125 for anything it cannot judge; the lab's `bisect-run.sh` refuses to start unless the oldest version passes and the newest fails.

> [!warning] Reporting against a release the upstream has already fixed
> Trigger: reproducing only on the distribution's packaged version.
> Symptom: a duplicate report, or a patch against code that has changed; both guides warn about it (coreutils HACKING, "Use the latest upstream sources"; BusyBox contributing.txt, "Checkout the Latest Code").
> Fix: build the repository head, reproduce there, and check the project's NEWS or `git log` for the fix before writing a line.

> [!warning] A regression test that passes without the fix
> Trigger: writing the test after the fix and never running it against the old code, or asserting something the old code also satisfied.
> Symptom: the suite is green before and after, so it guards nothing, and the bug returns unnoticed; coreutils requires a test "that fails without the patch" (HACKING, "Add tests").
> Fix: run the test on the unpatched tree first and keep that failing output for the cover letter; `regress-check.sh` automates the check and rejects a vacuous test.

> [!warning] A minimizer that finds a different bug
> Trigger: a predicate that tests only "non-zero exit" or "any output".
> Symptom: ddmin shrinks the input to something that fails for another reason, for example a truncated line that makes the tool exit 2, and the 1-minimal result is a red herring.
> Fix: make the predicate assert the original symptom exactly; the lab's `repro-tsvcol.sh` compares the output to an independent reference, and the paper's separate "unresolved" test outcome exists for this reason (Zeller and Hildebrandt).

> [!warning] Fixing the instance instead of the class
> Trigger: patching the reported input and adding a test for only that input.
> Symptom: a variant triggers the same defect after the release.
> Real case: NVD records CVE-2014-6271 (Shellshock) as published 2014-09-24 and CVE-2014-7169 the next day, 2014-09-25, "because of an incomplete fix for CVE-2014-6271", for the bash43-025 patch level (NVD records).
> Fix: write the test around the mechanism, with several inputs, as `test-tsvcol.sh` does with adjacent tabs read at two columns and a leading tab.

> [!warning] Opaque fixtures and trust in the artifact you did not build
> Trigger: a patch that adds a binary "test file", or a build from a release tarball that differs from the repository.
> Symptom: in March 2024 Andres Freund reported that "the upstream xz repository and the xz tarballs have been backdoored": part of the exploit existed "solely in the distributed tarballs" (a line in `m4/build-to-host.m4` that is not in the upstream source), and the payload was hidden in files under `tests/files/` such as `bad-3-corrupt_lzma2.xz` (oss-security, 2024-03-29; NVD CVE-2024-3094, base score 10.0).
> Fix as a contributor: commit test inputs that a script generates (the lab builds every input with `awk` and `printf`) or document how a binary was produced.
> Fix as a reviewer: diff the tarball against the tag, and ask where each binary fixture came from.

> [!warning] Unrelated changes and whitespace noise
> Trigger: an editor that reformats on save, or `git diff -b -w` used to make a patch.
> Symptom: reviewers cannot see the real change; coreutils bans new trailing blanks and checks them in `make syntax-check`, and BusyBox says "please do not include extraneous or irrelevant changes" (HACKING, "Avoid trailing white space"; contributing.txt, "Making A Patch").
> Fix: run `diffcheck.sh` (or `git diff --check`) before sending, and read the diff once as a reviewer would.
> Note: BusyBox's guide tells contributors to make the patch with `git diff -b -w`, which hides whitespace changes from the patch; the guide on master still says so (docs/contributing.txt, "Making A Patch", as of 2026-11), but whether maintainers still expect it is not documented elsewhere, so confirm on the list.

> [!warning] Using your project's message style on another project
> Trigger: pasting a habitual `Fix: ...` subject into a project that wants `prog: change`.
> Symptom: the maintainer rewrites the message or asks for a v2; the conventions really do conflict (git lower-cases the word after the prefix; the dash log capitalizes it).
> Fix: read `git log` for the files you touch and the contribution file before writing the message.

> [!warning] A patch mangled by the mail client
> Trigger: pasting a diff into a graphical mail composer, or attaching it where inline is expected.
> Symptom: wrapped lines and converted tabs make the patch unappliable, and the kernel guide says a MIME attachment cannot be quoted in review (submitting-patches); git's guide warns "Be wary of your MUAs word-wrap" (SubmittingPatches).
> Fix: send with `git send-email`, test it first with `--dry-run`, and mail the patch to yourself and apply it.

> [!warning] A series whose middle commits do not build
> Trigger: splitting a large change by file, leaving an intermediate commit that breaks the build.
> Symptom: the next bisect lands on your broken middle commit and must skip it (Step 3), so the culprit range widens.
> Fix: split by logical change, build and run the tests at every commit, and keep the series short enough to review (the kernel guide's "15 or so at a time").

> [!warning] Starting the legal process last
> Trigger: finishing a 40-line patch for a GNU project with no copyright assignment on file.
> Symptom: the patch waits "a few weeks" for paperwork (coreutils HACKING, "Copyright assignment").
> Fix: ask for the assignment form as soon as you decide to contribute more than about 10 lines.

> [!warning] Tab-separated fields read with an `IFS` of one tab
> Trigger: `IFS=$tab read -r a b c` on a line with an empty middle column.
> Symptom: the empty field disappears and later columns shift left, because a tab in `IFS` is IFS white space and adjacent white-space delimiters merge (POSIX.1-2024 XCU 2.6.5).
> Fix: use `awk -F '\t'` (the lab's fix) or a utility that treats each tab as a delimiter; see [[Field-Splitting-and-IFS]].

## Security and robustness

- Vulnerabilities are not public bugs.
  Follow the project's security policy and keep the reproducer private until the maintainer agrees on disclosure; this is advice, and each project's address and embargo rules must be read from that project.
- A patch is code you ask a stranger to run.
  Reviewers should build in a throwaway container or VM; contributors should expect that and keep the patch free of build-time downloads, opaque blobs, and network access in tests.
- The xz case shows the failure mode: a committer active over several weeks, a release tarball unlike the repository, and test fixtures carrying a payload (oss-security 2024-03-29).
  Controls that follow from it are comparing the tarball with the tag, requiring a generator for each binary fixture, and treating build-system changes (`configure`, `m4`, makefiles) as security-relevant.
- Sign-off is a legal statement, not a formality: clause (d) of the DCO says the record, including your personal information, "is maintained indefinitely and may be redistributed" (developercertificate.org).
- Scrub reproducers: no tokens, internal hostnames, customer data, or home-directory paths; the lab's inputs are synthetic.
- Make test scripts hermetic.
  The lab creates scratch space with `mktemp -d`, removes it with a `trap` on exit (`trap 'rm -rf "$work"' 0`), never lets an argument choose a directory it later deletes, and bounds every loop.
- Cleanup traps must not hide the real status: the scripts run `trap 'exit 2' 1 2 15` so an interrupt still runs the exit trap and returns a defined status.
- A bisect or minimizer runs the code under test many times, possibly hundreds; run it with `ulimit` limits and a timeout, because an infinite loop in a bad revision hangs the whole search (the lab's tests are bounded by the harness timeout, and its test commands never block).
- Exit-status plumbing is part of correctness: treat statuses of 128 and above as "the test died", not "the test said bad", and do not forward a status through `exit` carelessly, because POSIX.1-2024 gives `exit` with a status above 256 that maps to a signal the meaning "terminate as if killed by that signal" (XCU 2.15, exit), which a wrapper may not intend.

## The principal's view

The decision a staff-plus engineer makes is where a fix lives: upstream, carried locally, or avoided by a wrapper.

| Option | When it wins | Downside |
|---|---|---|
| Upstream the fix | the defect is general, spec-backed, small, and testable, and you will depend on the tool for years | review latency of weeks; legal paperwork (a copyright assignment for GNU projects); you give up control of the final shape |
| Carry a local patch | a security or outage fix you cannot wait for | every upstream release needs a rebase, and the patch drifts and rots; carry it with a tracking link to the upstream submission |
| Wrap or avoid the tool | the project does not want the feature (BusyBox lists applets it will not accept), or the behavior is intentionally different | you now own a compatibility layer; use [[Shell-Feature-Portability-Map]] and [[Userland-Differences-Map]] to bound it |
| Fork | the project is unmaintained or hostile | you own the project; this is rarely the right answer for a shell tool |

The default for a defect you will meet again is to upstream it and ship a local patch concurrently if the pain is urgent.
The cost of a local patch is proportional to the number of releases you carry it across, and the cost of upstreaming is paid once, so upstreaming wins whenever the patch is generic.

The skill being tested is judgment about evidence.
Your report should make the maintainer's decision easy: a minimal reproducer, a named introducing commit, a test that separates old from new, and a message that records the alternatives you rejected (git's guide asks for "alternate solutions considered but discarded").
A maintainer with two hours chooses the patch with a failing-then-passing test over the patch with a better idea and no proof.

Use a different tool or language when the "fix" is really a design disagreement.
If the project's behavior is documented and specified (POSIX or its own manual), a patch that changes it needs a spec argument, not a bug report; start with the list.
If you need the behavior now and the project will not take it, a wrapper script with tests is the honest answer.

## Interview questions

> [!question] L5: What do the exit statuses of a `git bisect run` test command mean?
>
> > [!success]- Answer
> > Exit 0 means the revision is good.
> > Exit 1 to 127 except 125 means bad, which includes 126 and 127.
> > Exit 125 means the revision cannot be tested and is skipped.
> > Any other status, 128 to 255, aborts the bisect.
> > Git chose 125 because 126 and 127 are taken by POSIX shells for not executable and not found (git-bisect, "Bisect run"; POSIX.1-2024 XCU 2.8.2).
> >
> > Follow-up: Why does a mistyped test command look like a successful bisect?

> [!question] L5: Predict the output.
>
> ```sh
> tab=$(printf '\t')
> printf 'a\t\tc\n' | {
>   IFS=$tab read -r x y z
>   printf '[%s][%s][%s]\n' "$x" "$y" "$z"
> }
> ```
>
> > [!success]- Answer
> > It prints `[a][c][]`.
> > A tab in `IFS` is IFS white space, so the two adjacent tabs form one delimiter (POSIX.1-2024 XCU 2.6.5, which `read` applies).
> > `x` is `a`, `y` is `c`, and `z` is empty.
> > The lab proves it for the shell under test in its first test, on bash 5.3.15 here.
> >
> > Follow-up: Which command keeps the empty field?

> [!question] L5: Why must a regression test fail before the fix?
>
> > [!success]- Answer
> > A test that also passes on the old code proves nothing about the fix.
> > Coreutils states the rule as a test that fails without the patch but succeeds once the patch is applied (HACKING, "Add tests").
> > Running the test on the old tree also confirms that you reproduced the reported failure and not another one.
> >
> > Follow-up: How would you automate that check in CI?

> [!question] L6: Debug this script: why does `git bisect run ./test.sh` blame a commit that only broke the build?
>
> ```sh
> #!/bin/sh
> make -j8 >/dev/null
> ./prog --flag | grep -q expected
> ```
>
> > [!success]- Answer
> > The script ignores the build status, so a revision that fails to build leaves a stale or missing `./prog`.
> > A missing binary makes the pipeline's first command fail with 127, `grep` sees no input and exits 1, and the script reports bad.
> > A stale binary from the previous revision can report good for the wrong reason.
> > The fix is `make -j8 >/dev/null || exit 125`, which skips unbuildable revisions, followed by an explicit verdict from the pipeline.
> > Also run the script by hand on the known-good and known-bad endpoints first.
> >
> > Follow-up: Why is 125 better than 1 for an unbuildable revision?

> [!question] L6: How do you design the ddmin predicate so the minimizer keeps the original bug?
>
> > [!success]- Answer
> > The predicate must test the specific symptom: compare the output with an independent reference, or match the exact error text, not "exit non-zero".
> > A loose predicate lets the minimizer drift to a different failure, such as a truncated line that crashes the tool.
> > The result of ddmin is 1-minimal, so verify afterwards that the survivor reproduces alone and that the fixed version does not reproduce on the original input.
> > The lab asserts both properties.
> >
> > Follow-up: Why is the result minimal but not minimum?

> [!question] L6: A maintainer asks for a test but the tool has no framework for this case, so what do you do?
>
> > [!success]- Answer
> > Look at the project's idiom first: coreutils `tests/sample-test`, BusyBox `testing`, or bash `.tests` and `.right` files.
> > If nothing fits, send the smallest scenario with input and expected output and ask where it belongs.
> > Coreutils explicitly accepts "scenarios, input/output pairs, or whatever" when the contributor cannot write the test.
> > Keep the test hermetic, POSIX `sh` where the suite runs under `SHELL=/bin/sh`, and prove it fails before the fix.
> >
> > Follow-up: What belongs in a golden-output test and what does not?

> [!question] L6: The reviewer wants your three-hunk patch split, so how do you split it?
>
> > [!success]- Answer
> > Split by logical change, not by file, so each commit builds and passes the tests on its own.
> > A commit that breaks the build forces the next bisect to skip it and widens the culprit range (submitting-patches, "Separate your changes").
> > Order the series so refactoring comes before behavior change, and attach the test to the commit it covers.
> > Check each commit by running the build and the tests at every step before sending.
> >
> > Follow-up: What goes in the cover letter of the v2?

> [!question] L7+: A downstream team has carried a local patch for 18 months, so argue for or against upstreaming it.
>
> > [!success]- Answer
> > For: the carrying cost grows with every release rebase, and the patch gets no review, no upstream tests, and no backports.
> > Against: the patch may encode a local policy the project would reject, and review latency is weeks.
> > The decision rests on whether the change is generic, spec-backed, and testable; if so, send it with a failing-then-passing test and keep the local patch only until it merges.
> > State the downside plainly: you lose control of the final form, and a GNU project may need a copyright assignment that takes weeks.
> >
> > Follow-up: What do you do when upstream rejects the design?

> [!question] L7+: What does the xz backdoor change about how you review a contribution and a release?
>
> > [!success]- Answer
> > The part of the exploit in the release tarball was not in the repository, and the payload sat in "test" files, so diff the tarball against the tag and treat build-system files as security-relevant (oss-security 2024-03-29, NVD CVE-2024-3094).
> > Require a generator or provenance for every binary fixture.
> > Advice: do not treat a contributor's track record as a substitute for reading the change.
> > Then name what stays unsolved: a reviewer cannot audit every maintainer, so the control is reproducible builds and the diff between artifact and source.
> >
> > Follow-up: Which of these controls can a script enforce?

> [!question] L7+: The first Shellshock fix needed a second CVE the next day, so what test-design lesson follows?
>
> > [!success]- Answer
> > NVD lists CVE-2014-7169 as existing because of an incomplete fix for CVE-2014-6271, published one day later.
> > A fix is a hypothesis about a mechanism, so the test should exercise the mechanism with several inputs, not only the reported string.
> > Add negative cases, neighbors of the original input, and, when possible, a fuzz or property test of the parser.
> > Do not claim more about the specific patch than the NVD text supports.
> >
> > Follow-up: How would the lab's `test-tsvcol.sh` generalize that?

> [!question] L7+: How should a bisect wrapper written in `sh` treat a test that was killed by a signal, and why can `exit $?` change the meaning across shells?
>
> > [!success]- Answer
> > A signal death must abort the search, not blame a revision, so statuses of 128 and above are an abort and the wrapper must not turn them into 1.
> > POSIX allows a shell to report a signal death as greater than 255, and ksh93 and yash do (256 + N and 384 + N, measured in the shell matrix), while most shells use 128 + N (POSIX.1-2024 XCU 2.8.2).
> > POSIX.1-2024 also says `exit` with a status above 256 that maps to a signal makes the shell terminate as if killed by it (XCU 2.15, exit, from Austin Group Defect 51), so in a conforming shell forwarding `$?` can re-raise the signal instead of returning a number.
> > The two shells that need the rule do not implement it yet: in the shell matrix (2026-11-29), ksh93u+m 1.0.10 turns `exit 265` and `exit $?` after a SIGKILL death into a plain exit status 9, and yash 2.58.1 turns `exit 393` into a plain 137.
> > The ksh93 case is the dangerous one: 9 is inside "1 to 127 except 125", so a ksh93 wrapper that forwards `$?` makes git blame a revision for a test that was killed.
> > The lab asserts the per-family status number in its signal test and aborts with exit 3 in every family.
> >
> > Follow-up: How would you test your wrapper on yash and ksh93?

## Related

Prerequisites: [[Project-Multi-Gigabyte-Pipeline]]
Next: [[Reviewing-Shell-at-Staff-Level]], [[Shell-Feature-Portability-Map]]
See also: [[Field-Splitting-and-IFS]], [[Exit-Status-and-Wait-Status]], [[Signals-Exit-Codes-and-Limits]], [[Exit-Code-Contracts]], [[awk-Implementations]], [[bats-core]], [[Golden-Output-Tests]], [[Characterization-Tests-for-Legacy-Scripts]], [[POSIX-2024-Changes]], [[Reading-the-POSIX-Standard]], [[Strict-POSIX-Shells-posh-and-yash]], [[Temporary-File-Attacks]], [[mktemp]], [[Userland-Differences-Map]], [[Project-Legacy-Script-Rescue]], [[Project-POSIX-Subset-Shell-in-C]], [[Project-Production-CLI-in-Bash]]

## Further reading

- POSIX.1-2024 XCU `diff` (https://pubs.opengroup.org/onlinepubs/9799919799/utilities/diff.html): the unified format, `-u`, `-U n`, and the exit statuses the lab's diff checks rely on.
- POSIX.1-2024 XCU `patch` (https://pubs.opengroup.org/onlinepubs/9799919799/utilities/patch.html): hunk placement, the 1000-byte search window, `.orig` and `.rej`, exit 0, 1, and above 1.
- POSIX.1-2024 XCU 2.6.5 Field Splitting, 2.8.2 Exit Status for Commands, and 2.15 `exit` (https://pubs.opengroup.org/onlinepubs/9799919799/utilities/V3_chap02.html): the IFS white-space rule behind the toy bug, 126 and 127, and statuses above 255.
- coreutils HACKING (https://raw.githubusercontent.com/coreutils/coreutils/master/HACKING): commit log form, "Add tests", syntax-check, and copyright assignment in one readable file.
- coreutils README-hacking (https://raw.githubusercontent.com/coreutils/coreutils/master/README-hacking): building from git and sending patches.
- BusyBox docs/contributing.txt (https://raw.githubusercontent.com/mirror/busybox/master/docs/contributing.txt): bug-report shape, what BusyBox will not accept, and patch etiquette.
- BusyBox testsuite/testing.sh (https://raw.githubusercontent.com/mirror/busybox/master/testsuite/testing.sh): the five-argument `testing` helper in about 180 lines (as of 2026-11).
- Linux kernel, Submitting patches (https://docs.kernel.org/process/submitting-patches.html): the source of sign-off, `Fixes:`, series, and reply etiquette.
- Developer Certificate of Origin 1.1 (https://developercertificate.org/): the four-clause statement behind `Signed-off-by:`.
- git-bisect (https://git-scm.com/docs/git-bisect): the `run` protocol, `skip`, and `--first-parent`.
- git-format-patch (https://git-scm.com/docs/git-format-patch), git-send-email (https://git-scm.com/docs/git-send-email), and git-range-diff (https://git-scm.com/docs/git-range-diff): the submission mechanics.
- git SubmittingPatches (https://raw.githubusercontent.com/git/git/master/Documentation/SubmittingPatches): subject and body conventions and the mail workflow.
- Zeller and Hildebrandt, Simplifying and Isolating Failure-Inducing Input (https://www.st.cs.uni-saarland.de/papers/tse2002/): ddmin, 1-minimality, and the complexity bounds.
- bash-5.3 tarball (https://ftpmirror.gnu.org/gnu/bash/bash-5.3.tar.gz): `README` (reporting bugs) and `tests/` (`run-all`, `run-alias`, `.tests` and `.right`).
- NVD CVE-2014-6271 and CVE-2014-7169 (https://services.nvd.nist.gov/rest/json/cves/2.0?cveId=CVE-2014-6271): the Shellshock record and its incomplete-fix follow-up.
- oss-security, backdoor in upstream xz/liblzma (https://www.openwall.com/lists/oss-security/2024/03/29/4) and NVD CVE-2024-3094 (https://services.nvd.nist.gov/rest/json/cves/2.0?cveId=CVE-2024-3094): the primary report and the record for the tarball-versus-repository incident.
