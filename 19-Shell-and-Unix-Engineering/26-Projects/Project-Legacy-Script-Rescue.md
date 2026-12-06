---
type: playbook
track: [sde, distinguished]
level:
status: solid
last_reviewed:
sources:
  - "https://pubs.opengroup.org/onlinepubs/9799919799/utilities/V3_chap02.html"
  - "https://pubs.opengroup.org/onlinepubs/9799919799/utilities/cd.html"
  - "https://pubs.opengroup.org/onlinepubs/9799919799/utilities/cp.html"
  - "https://pubs.opengroup.org/onlinepubs/9799919799/utilities/read.html"
  - "https://pubs.opengroup.org/onlinepubs/9799919799/utilities/wc.html"
  - "https://pubs.opengroup.org/onlinepubs/9799919799/utilities/echo.html"
  - "https://pubs.opengroup.org/onlinepubs/9799919799/utilities/test.html"
  - "https://raw.githubusercontent.com/zsh-users/zsh/master/Src/exec.c"
  - "https://git.kernel.org/pub/scm/utils/dash/dash.git/plain/src/eval.c"
  - "https://raw.githubusercontent.com/mirror/busybox/master/shell/ash.c"
  - "https://raw.githubusercontent.com/mirror/busybox/master/coreutils/mktemp.c"
  - "https://raw.githubusercontent.com/ksh93/ksh/dev/src/cmd/ksh93/sh.1"
  - "https://tiswww.case.edu/php/chet/bash/bashref.html"
  - "https://man7.org/linux/man-pages/man1/mktemp.1.html"
  - "https://man.freebsd.org/cgi/man.cgi?query=mktemp&sektion=1&format=html"
  - "https://mywiki.wooledge.org/BashFAQ/024"
  - "https://mywiki.wooledge.org/ParsingLs"
  - "https://mywiki.wooledge.org/BashPitfalls"
  - "https://raw.githubusercontent.com/wiki/koalaman/shellcheck/SC2086.md"
  - "https://raw.githubusercontent.com/wiki/koalaman/shellcheck/SC2045.md"
  - "https://raw.githubusercontent.com/wiki/koalaman/shellcheck/SC2035.md"
  - "https://raw.githubusercontent.com/wiki/koalaman/shellcheck/SC2164.md"
  - "https://raw.githubusercontent.com/wiki/koalaman/shellcheck/SC2115.md"
  - "https://raw.githubusercontent.com/wiki/koalaman/shellcheck/SC2162.md"
  - "https://raw.githubusercontent.com/wiki/koalaman/shellcheck/SC2003.md"
  - "https://raw.githubusercontent.com/wiki/koalaman/shellcheck/SC2006.md"
  - "https://michaelfeathers.silvrback.com/characterization-testing"
  - "https://api.github.com/repos/ValveSoftware/steam-for-linux/issues/3671"
  - "https://github.com/MrMEEE/bumblebee-Old-and-abbandoned/commit/a047be85247755cdbe0acce6f1dafc8beb84f2ac"
  - "https://services.nvd.nist.gov/rest/json/cves/2.0?cveId=CVE-2014-6271"
  - "https://support.apple.com/en-us/102360"
  - "https://api.github.com/repos/MrMEEE/bumblebee-Old-and-abbandoned/commits/a047be85247755cdbe0acce6f1dafc8beb84f2ac"
---

# Project: A Legacy Script Rescue

> [!summary] Claim
> Rescuing a legacy shell script is a test-first migration: freeze its observable behavior in a deterministic characterization record, make only the safety fixes that leave that record unchanged, and change behavior afterwards only through a reviewed ledger in which every intended difference is a failing test that the rescued script passes.

Part of [Projects](README.md) in [Shell and Unix Engineering](../README.md).

## TL;DR

- Mechanism: run the legacy script in a sandboxed copy of a fixture, normalize what is nondeterministic (pids, random names, the sandbox path, locale collation), print one record of exit status, stdout, "stderr empty or not", the file tree, and published file contents, and diff that record between versions; the diff is the review artifact.
- Rule: separate "same behavior, safer code" (quoting, `$(...)`, `read -r`, functions, `mktemp`) from "different behavior" (exit statuses, refused inputs, no more deletion after a failed `cd`), and land each as its own change with its own test; a mechanical step whose record diff is not empty was not mechanical.
- Trap: ShellCheck finds the syntax-shaped defects and misses the semantic ones; in this project it flags 7 of 13 behavioral defects and nothing at all for a predictable `stage.PID` temp name, an `OUTDIR` that goes stale after `cd`, `cd` with an empty argument, a failed publish reported as success, `wc -c` padding, and `CDPATH`.
- Portability fact: the legacy script gives different results in different shells with no change to the file: unquoted `$var` is not split in native zsh (so `wc -c` padding on macOS breaks its arithmetic there), the last stage of a pipeline runs in the current shell in ksh93 and native zsh only (so a counter set in `cmd | while read` survives there), and `echo` turns `\b` in a name into a backspace in dash and zsh.
- When not to use it: when the script has no stable observable contract worth freezing (rewrite it from the specification), when its logic is mostly data structures or JSON (a different language is cheaper than a safe shell port), or when nobody runs it any more (delete it and watch for the complaint).

## Mental model

```mermaid
flowchart LR
  A["Legacy script<br/>unknown contract"] --> B["Freeze<br/>pin shell, env, locale,<br/>sandbox, inputs"]
  B --> C["Characterize<br/>status, stdout, stderr empty or not,<br/>tree, published files"]
  C --> D["Seams<br/>env vars, PATH shims,<br/>planted pid"]
  D --> E["Lint triage<br/>ShellCheck 0.11.0:<br/>31 findings, 8 codes"]
  E --> F["Mechanical refactor<br/>record diff must be empty"]
  F --> G["Behavior ledger<br/>one test per intended change"]
  G --> H["Cross-shell matrix<br/>one arm per shell family"]
  H --> I["Shadow run<br/>old and new on real inputs"]
  I --> J["Cutover, then retire"]
  F -. "diff not empty" .-> E
  G -. "hostile record shows a defect" .-> C
```

The script enters on the left as an unknown, and each box turns one unknown into an artifact: a pinned environment, a record, a list of seams, a triage of lint findings, a series of record-neutral commits, and a ledger of intended differences.
The solid arrows are the forward path; the two dotted arrows are the loops that make the process safe.
If a supposedly mechanical step changes the record, you go back to triage and learn what the script was relying on (the unquoted `$size` that quietly trimmed `wc` padding is the example in this project).
If a hostile input makes the record show something the characterization never covered, you go back and extend the record before touching the code.
Read the diagram as an order of evidence: nothing downstream of "Characterize" is allowed to start until the record exists, because every later claim of "I did not break it" is a claim about that record.

## How it works

### The project: specification, test suite, and review checklist

The rescue target is a deliberately defective 38-line script, `legacy-stage.sh`, written in the style of a nightly job nobody has touched since 2009.
It takes `SRCDIR OUTDIR`, stages every non-empty `*.txt` report from `SRCDIR` in a scratch directory, prints a listing and a summary, publishes the staged files plus a `MANIFEST` into `OUTDIR`, and cleans up.

The specification the rescue must honor, as characterized from the legacy script on well-formed input:

| Item | Contract |
| --- | --- |
| Arguments | `SRCDIR OUTDIR`, both existing directories |
| Environment | `STAGE_ROOT` (default `TMPDIR`, else `/tmp`) holds the scratch directory; `LIMIT` (default 1000) is the byte size above which a file counts as large |
| stdout, in order | `staging in <dir>`; one `skipping NAME` per empty file; one `  NAME SIZE` line per staged file; `N large files`; `staged N files, M bytes` |
| Published | each staged file plus `MANIFEST` (lines `NAME SIZE`), in `OUTDIR` |
| Not published | zero-byte files and anything not matching `*.txt` |
| Exit status | legacy: always 0; rescued: 0 success, 1 runtime failure, 2 usage error |

"Done" is defined by the lab's tests, in three groups.
The characterization group proves the harness records faithfully and that legacy and rescued produce the same record on well-formed input.
The defect group has one test per legacy defect, each of which fails if the claimed bad behavior is absent.
The rescue group has one test per fix, each of which fails if the fix is absent.
The lab runs all of them through `run_lab` and `run_lab_c`, so the shell under test is a parameter, and it asserts per shell family wherever shells legitimately differ.

The review checklist a reviewer applies to the rescued script, in the order a staff engineer reads a diff:

1. Is there a characterization record committed before the first code change, and does every later commit state whether it changed the record?
2. Is the shell that runs the script in production named, and is the script pinned to that dialect (shebang, `emulate -R sh` for zsh, no `[[` in a `#!/bin/sh` file)?
3. Does every expansion have quotes, every glob have a `./` prefix, and every operand that could start with a dash follow `--` or a path prefix?
4. Does every `cd`, `mkdir`, `cp`, `mv`, and `rm` have its failure handled, and is no destructive command reachable after a failed precondition?
5. Is every temporary path created by `mktemp`, mode 0700, removed by a trap that also runs on `HUP`, `INT`, and `TERM`?
6. Is every relative path resolved before any `cd`, and is `CDPATH` unset?
7. Does a loop that must update the parent's variables read by redirection, not by a pipe?
8. Does the exit status say what happened, and does anything that reports success run only after the work succeeded?
9. Is every input the script cannot represent (a newline in a name, a non-numeric limit) refused loudly instead of mangled?
10. Does the matrix run the tests under every shell the script may meet, with per-family arms and no catch-all that passes?
11. Is each intended behavior change a ledger row with a test, a reason, and a note to the callers?
12. Is there a rollback, a shadow-run plan, and an owner after cutover?

### Step 0: inventory and freeze

Before reading the code for bugs, read it for dependencies, because everything you will later pin comes from this list.

- The interpreter.
  The `#!` line names one shell, but the script may run under another: `sh script` ignores the shebang entirely (the lab does exactly this, through `LAB_SHELL`), cron and `ssh host cmd` use the account's shell or `/bin/sh`, and `/bin/sh` is a different program on each platform.
  In the shell matrix on 2026-10, Debian's `sh` is dash 0.5.12, Alpine's is BusyBox ash 1.37.0, and macOS `/bin/sh` is bash 3.2.57 in POSIX mode (shell matrix, 2026-10).
  Apple's support page says that starting with macOS 10.15 the Mac uses zsh as the default login and interactive shell, which changes what an interactive user tests with, not what `#!/bin/sh` runs.
- The environment.
  `PATH` (which `wc`, `ls`, `cp`), `TMPDIR`, `HOME` (what `cd` with no operand does), `CDPATH` (what a relative `cd` does), `LC_ALL` and `LC_COLLATE` (the order of glob results and `sort`), `IFS` (inherited by posh from the environment according to the shell matrix), and the umask.
- The callers and their expectations.
  What parses the output, which exit statuses a supervisor treats as failure, and which files other jobs read afterwards.
  Here, `MANIFEST` in `OUTDIR` is such a file, so it stays in the contract even though nothing in the script's own logic needs it published.
- Side effects outside stdout: files created, files deleted, directories left behind, and anything written under `TMPDIR`.
- Time and identity: anything that varies by run (a pid in a path, a timestamp, a random name) must be normalized or injected, or the record will never be stable.

Freezing means making those inputs explicit and constant for the record.
The harness sets `LC_ALL=C` because POSIX sorts glob results "according to the collating sequence in effect in the current locale" (POSIX.1-2024 XCU 2.14.3), so an unpinned locale changes the order of the output.
It points `TMPDIR` into the sandbox, copies the fixture so the run cannot touch the original, and runs from the sandbox as the working directory.

### Step 1: characterize

Michael Feathers' write-up of characterization testing says that writing such tests builds up "our knowledge of what the code actually does", which is "particularly useful when we want to refactor or rewrite", and describes the loop as supplying "a dummy expectation value", running the test, and reading off what the code actually produced.
He also warns that "The context determines whether this is or isn't correct behavior": a characterization test records what happens, not what should happen.
That is why the process here has two records per fixture: an equivalence record on well-formed input, which the rescue must reproduce, and a defect record on hostile input, which the rescue must change on purpose.

The harness, `characterize.sh`, copies a fixture directory (holding `src/` and `out/`) into `mktemp -d` under a scratch directory, runs `SHELL SCRIPT SANDBOX/src SANDBOX/out` with `TMPDIR` set to `SANDBOX/tmp`, and prints:

| Record section | What it captures | Why it is shaped that way |
| --- | --- | --- |
| `status:` | the exit status of the script | callers and supervisors branch on it |
| `stderr:` | only `empty` or `non-empty` | diagnostics are shell-specific text: the same legacy run produced 9 lines of diagnostics under macOS bash 3.2 and 11 under native zsh (measured here, 2026-11), so the text cannot be golden, the presence of an error can |
| `stdout:` | stdout with the sandbox path and `stage.<random>` replaced | the pid in `stage.$$` and the random name from `mktemp` differ every run |
| `tree:` | `find src out tmp` sorted | catches deletions in `src/`, leftovers in `tmp/`, and files published or not |
| `files:` | every file under `out/` with its content, and a marker for a missing final newline | the content is the contract for a published file |

What the record deliberately omits is as important: no timestamps, no inode numbers, no ownership, no diagnostics text, no timing.
Add a section only when a caller depends on it; each section is a promise that every future version must keep or change through the ledger.

The fixture domain matters as much as the record format.
The benign fixture has `a.txt` (6 bytes), `b.txt` (12), an empty `empty.txt`, and an ignored `ignore.dat`.
The hostile inputs are one file each, because a legacy script that fails on one hostile name usually fails in a way that hides the others: a name with a space, a name starting with a dash, brackets, a backslash, a newline, a missing `OUTDIR`, a missing `SRCDIR`, no arguments at all, and an environment that lets `mkdir` fail.

### Step 2: seams, or how to run destructive code safely

You cannot characterize `rm -rf *` by running it against real data, and you cannot test "what if the stage directory cannot be created" if the path is hard-coded.
A seam is a place where behavior can be varied without editing the code at that place, and shell scripts have a small, reliable set.

- Environment variables the script already reads.
  `STAGE_ROOT` pointing at a missing directory is the seam for "`mkdir` fails"; `TMPDIR` pointing into the sandbox is the seam for every temporary file; `HOME` pointing at a sandbox directory is the seam for "`cd` with no operand".
  Never test `cd $EMPTY; rm -rf *` with a real `HOME`: the lab overrides `HOME`, `TMPDIR`, and the working directory, and every destructive test runs inside the bats test directory.
- `PATH` shims.
  A directory of fake `cp`, `rm`, or `date` placed first on `PATH` records calls instead of performing them (see [[Mocking-Commands-via-PATH]]); this works only because command search finds a utility by `PATH` (POSIX.1-2024 XCU 2.9.1.4), and it fails for builtins and for scripts that call `/bin/rm` by absolute path.
- The `exec` pid plant.
  A script that names a path after `$$` is predictable, and `exec` keeps the pid: `mkdir "$STAGE_ROOT/stage.$$" && ln -s "$VICTIM" "$STAGE_ROOT/stage.$$/MANIFEST" && exec "$@"` plants the exact directory the exec'd script will compute.
  This turns "a local attacker could pre-create the directory" into a test that runs in milliseconds.
- Sourcing with a guard, for functions you want to call alone; the rescued script instead keeps one `main` and tests it end to end, because the contract is the process's behavior.

### Step 3: the defects, with the mechanism of each

The legacy script has 13 behavioral defects, listed here with what the shell and the kernel actually do, what ShellCheck 0.11.0 says (measured by running it on the script with its disable line removed), and which lab test proves it.

| # | Defect | Mechanism | ShellCheck 0.11.0 | Lab test (prefix `legacy:`) |
| --- | --- | --- | --- | --- |
| 1 | `for f in $(ls *.txt)` splits `my report.txt` into `my` and `report.txt` | `$(...)` output is split on `IFS` and globbed again (POSIX.1-2024 XCU 2.6.5, 2.6.6) | SC2045 error, SC2086 info | a name with a space is split |
| 2 | `ls *.txt` with a file `-n.txt` stages nothing | the glob expands to `-n.txt a.txt`, and `ls` parses `-n.txt` as options; macOS `ls` prints `invalid option -- .` and lists nothing | SC2035 info | a name that starts with a dash |
| 3 | `cd $SRC` then `cp ... $OUT` with a relative `OUT` | `cd` changes the working directory the relative path is resolved against | nothing | a relative OUTDIR goes stale |
| 4 | `mkdir $STAGE`, `cd $STAGE`, `rm -rf *` with no checks | `cd` is a regular built-in, so a failed `cd` does not abort the shell (POSIX.1-2024 XCU 2.15); `rm -rf *` then runs in the previous directory, which is `SRCDIR` | SC2164 warning, for the `cd` only | the staging directory cannot be created |
| 5 | `STAGE=$STAGE_ROOT/stage.$$` | the name is a function of the pid; `mkdir` fails with `EEXIST` unchecked; `>>` opens through a planted symlink | nothing | the predictable name |
| 6 | `cd $SRC` with `SRC` empty | an unquoted empty expansion disappears, `cd` has no operand, and POSIX says it then behaves as if `HOME` had been given | SC2086 info for the quoting, not for the meaning | no arguments |
| 7 | `cd $SRC` with a missing `SRC` | the failed `cd` leaves the working directory unchanged, so the script processes whatever is there | SC2164 warning | a missing SRCDIR |
| 8 | `cp $STAGE/* $OUT` then `exit 0` | `cp` with more than two operands and a missing target is an error (POSIX.1-2024 XCU `cp`), but the script never looks at the status and prints `staged N files` anyway | nothing | a failed publish |
| 9 | `read name size` and `echo "$f $size"` | `read` without `-r` treats a backslash as an escape (POSIX.1-2024 XCU `read`); `echo` handles backslashes in an implementation-defined way (POSIX.1-2024 XCU `echo`); dash and native zsh turn `\b` into a backspace | SC2162 info, for `read` only | read without -r and echo mangle a backslash |
| 10 | `cat MANIFEST \| while read ...; do big=$(expr $big + 1)` | each pipeline command is in a subshell environment, though "any or all commands in a pipeline may be executed in the current environment" (POSIX.1-2024 XCU 2.13) | SC2030 and SC2031 info | a counter changed inside the pipeline loop |
| 11 | `size=$(wc -c <$f)` then `expr $total + $size` | BSD and macOS `wc` pads the count to width 8 on this Mac; unquoted `$size` is split, which trims the padding in every shell except native zsh, where it is not split | SC2086 info, for the quoting only | the record test (native zsh arm) and the MANIFEST padding test |
| 12 | `cd src` with `CDPATH` set | a relative operand that does not start with `.` or `..` is looked up in `CDPATH` before the working directory (POSIX.1-2024 XCU `cd`, step 5) | nothing | CDPATH sends the legacy cd elsewhere |
| 13 | `expr $count + 1` | forks a process per increment; `expr` and `$((...))` disagree on leading zeros | SC2003 style x3 | covered by the equivalence record |

ShellCheck names the cause of seven of the thirteen (1, 2, 4, 7, 9, 10, 13).
For the other six (3, 5, 6, 8, 11, 12) it names nothing, or only a generic quoting note (SC2086 on defects 6 and 11) that does not say what goes wrong.
Of the 31 findings in total, 20 are SC2086, which tells you how much of a linter's output is the same quoting reminder and how little of it ranks the destructive defects above the harmless ones: the one `error` is SC2045, the two `warning` findings are SC2164, and the other 28 are 25 `info` and 3 `style` findings (ShellCheck's JSON levels; its gcc format prints both as `note`).

### What the shell and the kernel do for the worst defects

- Defect 1, the `ls` loop.
  The shell runs the command substitution (POSIX.1-2024 XCU 2.6.3) by creating a pipe and forking a child that execs `ls` with the argument list the shell already built: the shell itself read the directory and sorted the names (XCU 2.14.3), so `ls` adds nothing but a lossy encoding.
  The parent reads the pipe to EOF and strips trailing newlines, and then field splitting and a second round of pathname expansion run over the text (XCU 2.6.5, 2.6.6).
  The data path is directory, shell glob, argv, `ls`, pipe, text, split, glob, and every step after the first discards the information about where one name ends.
- Defects 4, 7, and 6, the failed `cd`.
  `mkdir` fails with an errno such as `EEXIST` or `ENOENT`, the shell prints a diagnostic and sets `$?`, and nothing else happens; `cd` calls `chdir`, which fails and leaves the working directory unchanged; `rm -rf *` then expands `*` in whatever directory that is and removes every entry recursively.
  With no operand `cd` goes to `HOME` instead of failing (POSIX.1-2024 XCU `cd`), which is why an empty `SRC` is worse than a missing one.
- Defect 5, the predictable name.
  `>>` is an `open` with `O_APPEND` and `O_CREAT` (XCU 2.7.3), and `open` follows a symlink in the last path component unless `O_NOFOLLOW` is requested, so `MANIFEST` pointing at a victim file appends to the victim.
  `$$` is the shell's own pid, and `exec` keeps the pid, which is the whole basis of the lab's plant.
- Defect 10, the lost counter.
  Each pipeline stage is its own `fork`ed process with its own copy of the variables, and the parent learns only the exit status through `wait`, so an assignment in a forked stage cannot reach the parent.

### Step 4: ShellCheck triage

Run ShellCheck on the legacy script first and do not fix anything yet; classify.
ShellCheck 0.11.0 reports 31 findings on this script, in 8 codes, identically with the default configuration and with the lab's optional checks enabled:

| Code | Count | Severity | What it means here | Behavior-preserving to fix? |
| --- | --- | --- | --- | --- |
| SC2086 | 20 | info | unquoted expansion splits and globs (SC2086 page) | only where the value is provably one word, so no |
| SC2003 | 3 | style | `expr` is antiquated (SC2003 page) | yes for decimal values; the page's own example shows `08` is an error in bash `$((...))` but not in `expr` |
| SC2035 | 2 | info | glob can start with a dash (SC2035 page) | no: it changes which files are staged |
| SC2164 | 2 | warning | `cd` failure is ignored (SC2164 page) | no: it changes the exit status and what runs after |
| SC2045 | 1 | error | iterating over `ls` output (SC2045 page) | no: it fixes defect 1 |
| SC2162 | 1 | info | `read` without `-r` (SC2162 page) | no: it fixes defect 9 for names with backslashes |
| SC2030 | 1 | info | variable modified in a pipeline's subshell | no: it fixes defect 10 in shells that fork |
| SC2031 | 1 | info | the modification is lost | same finding, other end |

Triage has three buckets.
Bucket A is "same behavior on the characterized domain": quoting a variable that is always one word, `$(...)`, `read -r` on names without backslashes, extracting functions.
Bucket B is "behavior change by design": everything that touches an exit status, a refused input, or what runs after a failure.
Bucket C is "false positive or deliberate": here, none, which is the signal that this script is not a hard case; in a real rescue C is where `# shellcheck disable=SCnnnn # reason` lines come from, and each needs a reason.

The legacy file keeps its defects behind one `# shellcheck disable=SC2003,SC2030,SC2031,SC2035,SC2045,SC2086,SC2162,SC2164 # deliberately defective legacy fixture` line so that the lab's own lint gate passes; that is a fixture decision, not a pattern for production scripts.
`shfmt` also rewrites backticks as `$(...)` in the lab gate (SC2006 recommends it too, for undefined quoting behavior inside backticks per the SC2006 page), so the lab fixture is already written in the post-`shfmt` style.

### Step 5: mechanical refactor, with the record as the oracle

The order that works, each step a separate commit and each followed by a record diff that must be empty:

1. Pin the dialect: the shebang, and for zsh `emulate -R sh` at the top (native zsh does not split unquoted parameters, so a `#!/bin/sh` script run as `zsh script` is a different language).
2. Extract `main`, `die`, `usage`, and `cleanup`; move the traps to the top level, not into `main`, because native zsh runs an `EXIT` trap that is set inside a function when that function returns (observed here with zsh 5.9.2), while the other shells run it at shell exit.
3. Quote every expansion that holds one value, and put `./` in front of globs.
4. Replace backticks and `expr` with `$(...)` and `$((...))`.
5. Replace `read` with `IFS= read -r`, `echo` of data with `printf '%s\n'`.
6. Move the scratch directory to `mktemp -d`.

Step 3 is where the unquoted `$size` trap lives.
Unquoted `$size` in `expr $total + $size` was doing real work: on macOS, `wc -c <file` prints seven blanks and a digit, and word splitting removed the blanks.
Quoting the variable without normalizing it would make `expr` fail on a padded operand, which is precisely what native zsh already does to the legacy script on macOS (it prints `staged 2 files,  bytes` and a non-empty stderr in the record).
The rescued script normalizes explicitly with `size=$((size + 0))`, because arithmetic expansion ignores the blanks, and the record on the six shells run here is identical.

### Step 6: the behavior ledger

Every intended difference is a row with the old behavior, the new behavior, the reason, and the test that pins it.

| Legacy behavior | Rescued behavior | Reason | Rescued test (prefix `rescued:`) |
| --- | --- | --- | --- |
| splits names at blanks | stages each name as one word | defect 1 | names with a space, a leading dash, brackets, and a backslash |
| `ls` fails on `-n.txt`, stages nothing | globs `./*.txt` | defect 2 | same test |
| relative `OUT` breaks after `cd` | resolves `OUT` before the `cd` | defect 3 | a relative OUTDIR keeps its meaning |
| continues after failed `mkdir` and `cd`, then `rm -rf *` | exits 1 before touching anything | defect 4 | the staging directory cannot be created |
| `stage.$$` | `mktemp -d`, mode 0700 | defect 5 | a planted stage.PID directory; the `-k` test |
| no arguments: stages `HOME` | exits 2 with a usage line | defect 6 | bad usage exits 2 |
| missing `SRC`: processes the working directory | exits 1 | defect 7 | a missing SRCDIR or OUTDIR |
| failed publish prints `staged N files`, exits 0 | publishes first, then prints; exits 1 on failure | defect 8 | same test |
| backslash mangled | preserved | defect 9 | names with a space, a leading dash, brackets, and a backslash |
| counter lost in a pipeline loop | counter read by redirection | defect 10 | the large-file counter survives |
| `MANIFEST` padded where `wc` pads | never padded | defect 11 | the MANIFEST padding test |
| `CDPATH` redirects `cd` | `CDPATH` unset | defect 12 | CDPATH sends the legacy cd elsewhere, and rescued ignores it |
| newline in a name corrupts the line-oriented manifest | refused with exit 1 | the manifest cannot represent it | a file name containing a newline is refused |
| non-numeric `LIMIT` makes `[ ... -gt ... ]` fail at the first comparison | refused with exit 1 | input validation | a non-numeric LIMIT is rejected |

Three decisions in that table are judgment calls, and the right posture is to write them down.
Publishing `MANIFEST` into `OUTDIR` is kept, because a downstream job may read it, even though a clean design would not publish an internal file.
The two-phase output (all `skipping` lines, then the listing) is kept, so the rescued script reads its own manifest back; that costs a second pass and is what keeps the benign record identical.
Zero files staged still exits 0 with `staged 0 files, 0 bytes`, because "nothing to do" was success before.

### The rescued script, mechanism by mechanism

Each construct in `rescued-stage.sh` exists because of a specific legacy failure.

- `emulate -R sh` under `if [ -n "${ZSH_VERSION-}" ]`: zsh's `emulate` command resets options to the named shell's defaults, so native zsh then splits and does not abort on an unmatched glob.
  Without it, native zsh stops with `no matches found` on `./*.txt` when no file matches, where `bash`, `dash`, `ksh93` and `zsh --emulate sh` leave the pattern as is (POSIX.1-2024 XCU 2.14.3: the pattern string "shall be left unchanged"), measured here.
- `set -u` and no `set -e`: an unset variable is a bug in this script, while `-e` has too many exemptions to be a safety net (see [[Unofficial-Strict-Mode-Critique]]).
  Every failure the script cares about is checked explicitly with `|| die`.
  `main ${1+"$@"}` rather than `main "$@"` keeps posh from aborting on an empty `"$@"` under `-u` (shell matrix, 2026-10).
- `unset CDPATH` and `cd --`: POSIX `cd` searches `CDPATH` for a relative operand before the working directory.
  The `cd` page's APPLICATION USAGE goes further: because `cd` treats the operand `-` as a special case even after `--`, it says that instead of `CDPATH= cd -P -- "$dir"` applications should use a `case` that runs `cd -P "$dir"` for an absolute path, refuses an empty string, and otherwise runs `CDPATH= cd -P "./$dir"` (POSIX.1-2024 XCU `cd`).
  The rescued script's `cd -- "$src"` and `cd -- "$2"` do not take that last step, so an operand of exactly `-` goes to the previous directory instead of a directory named `-` (measured with bash 5.3, dash, zsh, and macOS ksh93, 2026-11); a `./` prefix for relative operands closes the gap.
- `out=$(cd -- "$2" 2>/dev/null && pwd -P)`: resolve `OUTDIR` to an absolute path before the script changes directory.
- `mktemp -d "$root/stage.XXXXXX"`: BusyBox `mktemp.c` calls `mkdtemp()` for `-d`, GNU requires at least 3 consecutive `X` characters in the last component (man7 `mktemp(1)`), FreeBSD takes "some number of `Xs` appended" to a file name and says six select 1 of 62**6 names (FreeBSD `mktemp(1)`), and BusyBox's usage text says the template "must end with XXXXXX", so six trailing `X` characters is the common denominator.
  The POSIX.1-2024 utilities volume has no `mktemp` page (the URL returns HTTP 404, checked 2026-11), so the portability claim rests on those three implementations.
- `trap cleanup EXIT` plus `trap 'exit 129' HUP`, `exit 130` for `INT`, `exit 143` for `TERM`: POSIX gives a command killed by a signal "an exit status greater than 128" that identifies the signal "in an implementation-defined manner" (XCU 2.8.2), and ksh93 reports 256 + N and yash 384 + N for a child killed by signal N (shell matrix, 2026-10), so the script asserts the conventional statuses itself.
  The lab sends no signals, because killing a background job is racy in mksh and zsh (shell matrix, 2026-10), so the signal path is reasoned from the specification and untested here.
  The handler exits, the `EXIT` trap runs `rm -rf "${stage:?}"`, and the `:?` makes an empty `stage` fatal instead of expanding to `rm -rf ""`; the `${var:?}` guard is exactly what ShellCheck's SC2115 recommends for `rm -rf "$STEAMROOT/"*`.
- `for f in ./*.txt; do [ -f "$f" ] || continue`: the `./` prefix makes `-n.txt` a path, and the `-f` test both skips directories and rejects the literal pattern when nothing matched, which is the portable no-match idiom.
- The `case $name in *"$nl"*)` newline guard, with `nl` built by `$(printf '\nx')` and `${nl%x}`, because a command substitution strips trailing newlines and a literal newline in a `case` pattern is fragile under reformatting.
- `size=$(wc -c <"$f") || die ...` then `size=$((size + 0))`: check the substitution's status in the assignment, then normalize.
- `while IFS= read -r line; do ...; done <"$stage/MANIFEST"`: input by redirection keeps the loop in the current shell, so `big` survives in every shell; `IFS=` and `-r` keep the line verbatim.
  Parsing back `${line##* }` for the size works because the size is the last field and a name may contain blanks.
- `cp "$stage"/* "$out"/`: the glob expands to absolute paths (so no dash risk), the result is not re-split, and the status is checked; the argument count is bounded by `ARG_MAX` (see [[Program-Startup-argv-envp-and-ARG_MAX]]), which is the first thing that breaks at the scale of the next project.

### Step 7: cross-shell verification

The matrix is not an afterthought here; the legacy script's behavior is shell-dependent, and the rescue's claim is that it is not.
Divergences this project actually hit, each with its arm in the lab:

- The last stage of a pipeline.
  POSIX says each command of a multi-command pipeline is in a subshell environment, and "as an extension, however, any or all commands in a pipeline may be executed in the current environment" (POSIX.1-2024 XCU 2.13).
  dash's `evalpipe()` calls `forkshell()` for every stage and evaluates it with `evaltreenr()` (dash `src/eval.c`), BusyBox ash's `evalpipe()` does the same (BusyBox `shell/ash.c`), the ksh93 manual lists "all elements of a pipeline except the last" among the things run in a subshell (`sh.1`), and bash runs the last element in the current shell only when `lastpipe` is set and job control is not active (Bash Reference Manual 5.3).
  zsh's `execcmd_exec()` forks immediately for "the last command in a multi-stage pipeline in sh mode" (zsh `Src/exec.c`), which makes `zsh` and `zsh --emulate sh` differ; the lab asserts exactly that split, and BashFAQ/024 says that bash, yash, and the pdksh-derived shells create a new process for a loop that is part of a pipeline, while ksh88, ksh93, and zsh do not when the loop is the last element ("but not MKsh or other PDKsh-derived shells"); posh is covered by the shell-matrix probe, not by that page.
- Unmatched globs, `CDPATH`, and field splitting in native zsh versus `zsh --emulate sh`: three more places where one binary is two languages (see [[Zsh-Emulation-Modes]]).
- `echo` and `\b`: dash and native zsh turn the two characters into a backspace (as do mksh, yash, and posh in the shell-matrix images), bash, `zsh --emulate sh`, ksh93, and BusyBox ash keep them, so a manifest written with `echo` is shell-dependent data.
- `wc -c <file` padding: a utility difference, not a shell difference, so the lab branches on feature detection (`wc_pads`), never on the shell family.

### Step 8: shadow run, cutover, retirement

A record that matches on the fixtures is evidence, not proof, because the production inputs are the real distribution.
Before cutover, run old and new side by side on copies of real inputs and diff the records for a defined window (a few full cycles of the job, including month-end), treating any non-empty diff as either a ledger row you forgot or a bug.
Keep the legacy script on disk and the cutover a one-line switch (a symlink or a deploy variable), so rollback is a switch and not a revert.
After the window, delete the legacy script and its fixtures in the same change that removes the switch; a retained fallback becomes the version that is next rescued.

### Where this note stops

The shape of a good production CLI (option parsing, configuration precedence, logging, exit-code design) is the prerequisite project, [[Project-Production-CLI-in-Bash]].
The cost of running the same logic over billions of lines, bounded memory, and parallelism is the next one, [[Project-Multi-Gigabyte-Pipeline]].
Patching the shell or a utility itself is [[Project-Upstream-Contribution]], and writing the shell that runs this script is [[Project-POSIX-Subset-Shell-in-C]].

## Numbers and limits

| Quantity | Value | Source |
| --- | --- | --- |
| Legacy script size | 38 lines | `wc -l`, measured 2026-11 |
| Rescued script size | 111 lines, about 2.9 times the legacy script | `wc -l`, measured 2026-11 |
| ShellCheck findings on the legacy script (disable line removed) | 31 in 8 codes: SC2086 x20, SC2003 x3, SC2035 x2, SC2164 x2, SC2045 x1, SC2162 x1, SC2030 x1, SC2031 x1 | ShellCheck 0.11.0, measured 2026-11; identical with the default and the lab configuration |
| Severity split | 1 error, 2 warnings, 25 info, 3 style | same run |
| ShellCheck findings on the rescued script | 0, under the default and the lab configuration | same version |
| Behavioral defects in the legacy script | 13; ShellCheck names 7 and misses 6 | counted from the defect table above |
| Lab tests | 29, all green in one full run on bash 5.3.15 | `bats --count` and `bats --tap`, macOS arm64, bats 1.14.0, 2026-11 |
| `wc -c <file` output for a 6-byte file | 7 blanks then `6`, width 8 | `od -c` of the output on this Mac (macOS 27.3, arm64), 2026-11 |
| Diagnostic lines from one legacy failure run | 9 under macOS `/bin/bash` 3.2.57, 11 under native zsh 5.9.2 | measured with an ad hoc run of the legacy script and a missing `STAGE_ROOT`, 2026-11 |
| Mode of the `mktemp -d` staging directory | `drwx------` under umask 022 | lab test, macOS `mktemp`, 2026-11 |
| `mktemp` template rules | GNU: at least 3 `X` in the last component; BusyBox: must end with `XXXXXX`; FreeBSD: `X` characters appended to the name | man7 `mktemp(1)`, BusyBox `coreutils/mktemp.c` usage text, FreeBSD `mktemp(1)` (as of 2026-11) |
| Signal exit statuses the rescued script asserts | 129 (`HUP`), 130 (`INT`), 143 (`TERM`) | the script; POSIX leaves the value implementation-defined |
| Incident dates | Bumblebee commit 2011-05-24; Steam issue 3671 opened 2015-01-14; CVE-2014-6271 published 2014-09-24 | GitHub commit page, GitHub API, NVD |
| Argument-count limit of `cp "$stage"/*` | `ARG_MAX`, not measured here | see [[Program-Startup-argv-envp-and-ARG_MAX]] |

## Portability

How to read the cells: a value followed by `P` was measured by an ad hoc probe on the Mac that wrote this note (bash 3.2.57 as `/bin/bash`, bash 5.3.15, zsh 5.9.2, `/bin/ksh` which is ksh93u+ 2012-08-01, and a Homebrew dash 0.5.13.5; 2026-11); `S` is a cited source; `L` means the lab asserts that cell for that shell family (the lab was run here only under bash 5.3.15); `D` was measured by a verifier probe in the shell-matrix images (Debian: dash 0.5.12, zsh 5.9, ksh93u+m 1.0.10, mksh, posh 0.14.1, BusyBox ash 1.37.0; Alpine: BusyBox ash 1.37.0 as `sh`, mksh, yash; 2026-11); `-` means not run here and no source read.
The matrix run of the lab itself was paused in 2026-11, so an `L` cell for a family other than bash 5.3 rests on its `D` probe, not on a lab run.
Where the bats run happened, `sh` was bash 5.3.15.

| Behavior | POSIX sh | bash 3.2 | bash 5.3 | zsh | zsh as sh | dash | ksh93 | mksh | yash | posh | BusyBox ash |
| --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- |
| Unquoted `$var` is field split | yes (2.6.5) | yes P | yes P | no P, D | yes P, D | yes P, D | yes P, D | yes D | yes D | yes D | yes D |
| Unquoted `$(...)` is split | yes | yes P | yes P | yes P, D | yes P, D | yes P, D | yes P, D | yes D | yes D | yes D | yes D |
| Last pipeline stage runs in the current shell | either (2.13) | no P | no P, L | yes P, S, L | no P, S, L | no P, S, L | yes P, S, D, L | no D, S, L | no D, S, L | no D, L | no D, S, L |
| `echo 'a\b'` keeps the backslash | implementation-defined | yes P | yes P | no (backspace) P, D | yes D | no (backspace) P, D | yes P, D | no (backspace) D | no (backspace) D | no (backspace) D | yes D |
| Unmatched `*.x` stays literal | yes (2.14.3) | yes P | yes P | no, error P, D | yes P, D | yes P, D | yes P, D | yes D | yes D | yes D | yes D |
| Relative `cd` tries `CDPATH` first | yes (`cd`, step 5) | yes P | yes P, L | no, cwd first P, D, L | yes P, D, L | yes P, D, L | yes P, D, L | yes D, L | yes D, L | yes D, L | yes D, L |
| `EXIT` trap set in a function runs | at shell exit | at exit P | at exit P | at function return P, D | at exit P, D | at exit D | at exit D (ksh93u+m) | at exit D | at exit D | at exit D | at exit D |
| `$((size + 0))` accepts a blank-padded value | not guaranteed: only a value that forms a valid integer constant is required to work (2.6.4) | yes P | yes P | yes P, D | yes P, D | yes P, D | yes P, D | yes D | yes D | yes D | yes D |
| `main ${1+"$@"}` with no arguments reaches `usage` (exit 2) | `@` is exempt from `-u` (`set`) | yes P | yes P | yes P, D | yes P, D | yes P, D | yes P, D | yes D | yes D | plain `"$@"` aborts S; with the guard, yes D | yes D |

The `S` for the posh row is the shell matrix's recorded divergence (posh 0.14.1 aborts with "@: parameter not set"), which is why the rescued script passes `${1+"$@"}`.
The `S` entries for the pipeline row are: dash `src/eval.c` `evalpipe`, BusyBox `shell/ash.c` `evalpipe`, zsh `Src/exec.c` `execcmd_exec`, ksh93 `sh.1`, the Bash Reference Manual 5.3 for `lastpipe`, and BashFAQ/024 for mksh and yash (posh rests on its `D` probe).
The CDPATH row's POSIX-order arms for mksh, yash, posh, and BusyBox follow the specification and match the `D` probes (a relative `cd src` with `CDPATH` set reached the `CDPATH` entry in each); the lab arm for them has not run.

| Utility behavior | GNU | BSD and macOS | BusyBox | uutils |
| --- | --- | --- | --- | --- |
| `wc -c <file` pads the count | no D (coreutils 9.7; the lab detects it at run time) | yes, width 8 P | no D (1.37.0) | - |
| `ls` treats a leading-dash name as an option | yes, `invalid option -- '.'` D (SC2035 page) | yes, `invalid option -- .` P | yes, `unrecognized option: .` D | - |
| `mktemp -d TEMPLATE` | at least 3 `X` in the last component (man7) | `X` characters appended to the name (FreeBSD man page) | template must end with `XXXXXX`; `mkdtemp()` for `-d` (source); `stage.XXX` fails with `Invalid argument` D | - |
| `cp A B C MISSING` | error when the target does not exist and there are more than two operands (POSIX) | same, observed P | error, status 1, one `can't create` message per source operand D | - |

## Worked example

The lab is [lab](../labs/26-project-legacy-script-rescue/): the legacy fixture, the rescued script, the characterization harness, and `legacy-rescue.bats`.

The legacy script, verbatim from `legacy-stage.sh`:

```sh
#!/bin/sh
# shellcheck disable=SC2003,SC2030,SC2031,SC2035,SC2045,SC2086,SC2162,SC2164 # deliberately defective legacy fixture: each finding is a defect the rescue fixes
# stage.sh - stage the nightly *.txt reports and publish them (written 2009, never touched since)
SRC=$1
OUT=$2
STAGE_ROOT=${STAGE_ROOT:-${TMPDIR:-/tmp}}
LIMIT=${LIMIT:-1000}
STAGE=$STAGE_ROOT/stage.$$
mkdir $STAGE
cd $SRC
count=0
total=0
big=0
echo "staging in $STAGE"
for f in $(ls *.txt); do
  size=$(wc -c <$f)
  if [ $size -eq 0 ]; then
    echo skipping $f
    continue
  fi
  cp $f $STAGE/$f
  echo "$f $size" >>$STAGE/MANIFEST
  count=$(expr $count + 1)
  total=$(expr $total + $size)
done
cat $STAGE/MANIFEST | while read name size; do
  echo "  $name $size"
  if [ $size -gt $LIMIT ]; then
    big=$(expr $big + 1)
  fi
done
echo "$big large files"
echo "staged $count files, $total bytes"
cp $STAGE/* $OUT
cd $STAGE
rm -rf *
rmdir $STAGE
exit 0
```

Run through the harness on the benign fixture (bash 5.3.15 as the shell under test, macOS arm64, where `wc -c` pads), the legacy record and the rescued record are the same except for the two `MANIFEST` lines; this is the real output of `diff` between them (as of 2026-11):

```text
23,24c23,24
< a.txt        6
< b.txt       12
---
> a.txt 6
> b.txt 12
```

The shared record, which is also what the first lab test asserts for the rescued script, is:

```text
status: 0
stderr: empty
stdout:
staging in <SANDBOX>/tmp/stage.<ID>
skipping empty.txt
  a.txt 6
  b.txt 12
0 large files
staged 2 files, 18 bytes
tree:
out
out/MANIFEST
out/a.txt
out/b.txt
src
src/a.txt
src/b.txt
src/empty.txt
src/ignore.dat
tmp
files:
== out/MANIFEST
a.txt 6
b.txt 12
== out/a.txt
alpha
== out/b.txt
bravo-bravo
```

On the hostile fixture (`ok.txt` with 2 bytes and `my report.txt` with 4, neither with a final newline) the same two records differ in exactly the way the ledger predicts; this is the real `diff legacy rescued` (bash 5.3.15, macOS, as of 2026-11):

```text
2c2
< stderr: non-empty
---
> stderr: empty
5,6c5
<   my 
<   report.txt 
---
>   my report.txt 4
9c8
< staged 3 files,  bytes
---
> staged 2 files, 6 bytes
12a12
> out/my report.txt
20,22c20,24
< my 
< report.txt 
< ok.txt        2
---
> my report.txt 4
> ok.txt 2
> == out/my report.txt
> xxxx
> \ No newline at end of file
```

Read it as a defect report: the legacy script counted three files from two, wrote a manifest with broken lines and an empty total, printed diagnostics, never published `my report.txt`, and exited 0.
BusyBox `diff` prints only the unified format, so the same two records there show `+out/my report.txt` and `+staged 2 files, 6 bytes` instead of the `>` lines above (measured, BusyBox 1.37.0).
The lab accepts either spelling of an added line.
The rescued script is `rescued-stage.sh`, verbatim:

```sh
#!/bin/sh
# stage.sh - stage the nightly *.txt reports and publish them (rescued)
#
# usage: stage.sh [-k] SRCDIR OUTDIR
#   -k  keep the staging directory (debugging); it is removed otherwise
# environment: STAGE_ROOT (default $TMPDIR, else /tmp) holds the staging directory,
#              LIMIT (default 1000) is the size above which a file counts as large.
# exit status: 0 success, 1 runtime failure, 2 usage error.
#
# Behavior contract with the legacy script: the same stdout lines in the same order on
# well-formed input, and the same published files (the staged copies plus MANIFEST).

# This file is a POSIX sh script; pin native zsh to the dialect it was written for.
if [ -n "${ZSH_VERSION-}" ]; then
  emulate -R sh
fi
set -u
# POSIX cd searches CDPATH before the working directory for a relative operand (POSIX.1-2024 cd, step 5), so drop it.
unset CDPATH
LC_ALL=C
export LC_ALL

stage=
keep=

die() {
  printf 'stage.sh: %s\n' "$*" >&2
  exit 1
}

usage() {
  printf 'usage: stage.sh [-k] SRCDIR OUTDIR\n' >&2
  exit 2
}

cleanup() {
  if [ -n "$stage" ] && [ -z "$keep" ]; then
    rm -rf "${stage:?}"
  fi
}

# Top level, not inside main: native zsh runs an EXIT trap set in a function when that function returns.
trap cleanup EXIT
trap 'exit 129' HUP
trap 'exit 130' INT
trap 'exit 143' TERM

main() {
  while getopts k opt; do
    case $opt in
      k) keep=1 ;;
      *) usage ;;
    esac
  done
  shift $((OPTIND - 1))
  [ $# -eq 2 ] || usage

  limit=${LIMIT:-1000}
  case $limit in
    '' | *[!0-9]*) die "LIMIT must be a non-negative integer: $limit" ;;
    *) ;;
  esac
  [ -d "$1" ] || die "not a directory: $1"
  src=$1
  # Resolve OUTDIR before the cd below, so a relative path keeps its meaning.
  out=$(cd -- "$2" 2>/dev/null && pwd -P) || die "not a directory: $2"
  [ -w "$out" ] || die "not writable: $out"
  nl=$(printf '\nx')
  nl=${nl%x}

  root=${STAGE_ROOT:-${TMPDIR:-/tmp}}
  stage=$(mktemp -d "$root/stage.XXXXXX") || die "cannot create a staging directory under $root"

  cd -- "$src" || die "cannot cd to: $src"
  printf 'staging in %s\n' "$stage"
  count=0
  total=0
  for f in ./*.txt; do
    [ -f "$f" ] || continue
    name=${f#./}
    case $name in
      *"$nl"*) die "refusing a file name that contains a newline: $name" ;;
      *) ;;
    esac
    size=$(wc -c <"$f") || die "cannot read: $name"
    size=$((size + 0))
    if [ "$size" -eq 0 ]; then
      printf 'skipping %s\n' "$name"
      continue
    fi
    cp "$f" "$stage/$name" || die "cannot copy: $name"
    printf '%s %s\n' "$name" "$size" >>"$stage/MANIFEST" || die "cannot write the manifest"
    count=$((count + 1))
    total=$((total + size))
  done

  big=0
  if [ -f "$stage/MANIFEST" ]; then
    while IFS= read -r line; do
      printf '  %s\n' "$line"
      if [ "${line##* }" -gt "$limit" ]; then
        big=$((big + 1))
      fi
    done <"$stage/MANIFEST"
    cp "$stage"/* "$out"/ || die "cannot publish to: $out"
  fi
  printf '%s large files\n' "$big"
  printf 'staged %s files, %s bytes\n' "$count" "$total"
}

main ${1+"$@"}
```

The harness is `characterize.sh`, verbatim:

```sh
#!/bin/sh
# characterize.sh FIXTURE SCRIPT
# Characterization harness: copy FIXTURE (a directory holding src/ and out/) into a fresh
# sandbox, run SCRIPT there as "$CHAR_SHELL SCRIPT SANDBOX/src SANDBOX/out" with TMPDIR set
# to SANDBOX/tmp, and print a record of what happened: exit status, whether stderr was empty,
# normalized stdout, the file tree, and the content of every published file.
# The record never contains a pid, a random name, or an absolute path, so two runs of
# behaviorally equal scripts print identical records.
# environment: CHAR_TMP (required) names an existing scratch directory outside FIXTURE;
#              CHAR_SHELL (default sh) is a command plus arguments split on spaces.
set -u
LC_ALL=C
export LC_ALL

[ $# -eq 2 ] || {
  echo 'usage: characterize.sh FIXTURE SCRIPT' >&2
  exit 64
}
fixture=$1
script=$2
base=${CHAR_TMP:?CHAR_TMP must name a scratch directory}

sandbox=$(mktemp -d "$base/char.XXXXXX") || exit 70
cp -R "$fixture"/. "$sandbox"/ || exit 70
mkdir "$sandbox/tmp" || exit 70
TMPDIR=$sandbox/tmp
export TMPDIR

# status is read-only in native zsh (an alias of ?), so the exit code lives in rc.
rc=0
# shellcheck disable=SC2086 # CHAR_SHELL is a command plus arguments, split on spaces like LAB_SHELL
(cd "$sandbox" && ${CHAR_SHELL:-sh} "$script" "$sandbox/src" "$sandbox/out") >"$base/stdout.$$" 2>"$base/stderr.$$" || rc=$?

normalize() {
  sed -e "s|$sandbox|<SANDBOX>|g" -e 's|stage\.[A-Za-z0-9]*|stage.<ID>|g'
}

printf 'status: %s\n' "$rc"
if [ -s "$base/stderr.$$" ]; then
  printf 'stderr: non-empty\n'
else
  printf 'stderr: empty\n'
fi
printf 'stdout:\n'
normalize <"$base/stdout.$$"
printf 'tree:\n'
(cd "$sandbox" && find src out tmp | sort) | normalize
printf 'files:\n'
# path is the array tied to PATH in native zsh, so the relative name lives in rel.
# The last stage of a pipeline runs in the current shell there, and assigning path would hide cat and rm.
(cd "$sandbox" && find out -type f | sort) | while IFS= read -r rel; do
  printf '== %s\n' "$rel"
  cat "$sandbox/$rel"
  # Command substitution strips one trailing newline, so a non-empty result means the file does not end in one.
  last=$(tail -c 1 "$sandbox/$rel")
  if [ -n "$last" ]; then
    printf '\n\\ No newline at end of file\n'
  fi
done

rm -rf "$sandbox" "$base/stdout.$$" "$base/stderr.$$"
```

The record line is still `status:`, and the variable is `rc`, because native zsh rejects `status=$?` (Alpine zsh 5.9).
The file loop reads `rel`, not `path`, because native zsh ties `path` to `PATH` and runs the last stage of a pipeline in the current shell, so an assignment to `path` hides `cat` and `rm`.

Two tests from `legacy-rescue.bats`, verbatim lines, show the pair that matters most: the same plant (the `exec` pid trick) against the legacy and the rescued script, with opposite expected outcomes.

```bash
@test "legacy: the predictable stage.PID name lets a planted symlink redirect the manifest append" {
  fixture "$T/w"
  printf 'precious\n' >"$T/victim"
  STAGE_ROOT="$T/tmp"
  VICTIM="$T/victim"
  export STAGE_ROOT VICTIM
  # exec keeps the pid, so the code below plants stage.$$ for the very pid the script will use.
  # shellcheck disable=SC2016,SC2086 # the expansions belong to the shell under test; LAB_SHELL is split on spaces
  run_lab_c 'mkdir "$STAGE_ROOT/stage.$$" && ln -s "$VICTIM" "$STAGE_ROOT/stage.$$/MANIFEST" && exec "$@" 2>"$ERRFILE"' sh ${LAB_SHELL:-sh} "$LEGACY" "$T/w/src" "$T/w/out"
  [ "$status" -eq 0 ]
  read -r first <"$T/victim"
  [ "$first" = precious ]
  appended=$(grep -c '^a.txt ' "$T/victim")
  [ "$appended" -eq 1 ]
  appended=$(grep -c '^b.txt ' "$T/victim")
  [ "$appended" -eq 1 ]
}

@test "rescued: a planted stage.PID directory and symlink do not redirect anything" {
  fixture "$T/w"
  printf 'precious\n' >"$T/victim"
  STAGE_ROOT="$T/tmp"
  VICTIM="$T/victim"
  export STAGE_ROOT VICTIM
  # shellcheck disable=SC2016,SC2086 # the expansions belong to the shell under test; LAB_SHELL is split on spaces
  run_lab_c 'mkdir "$STAGE_ROOT/stage.$$" && ln -s "$VICTIM" "$STAGE_ROOT/stage.$$/MANIFEST" && exec "$@" 2>"$ERRFILE"' sh ${LAB_SHELL:-sh} "$RESCUED" "$T/w/src" "$T/w/out"
  [ "$status" -eq 0 ]
  contents=$(cat "$T/victim")
  [ "$contents" = precious ]
  [ -f "$T/w/out/a.txt" ]
}
```

The output of the lab, from the one full run (`bats --tap`, bats 1.14.0, `sh` = bash 5.3.15, macOS arm64, as of 2026-11; all 29 tests, the final file):

```text
1..29
ok 1 characterize.sh prints one normalized record of status, stderr, stdout, tree, and published files
ok 2 characterize.sh records a failing script's exit status and a non-empty stderr
ok 3 legacy and rescued print the same record on well-formed input, except where unquoted $size matters
ok 4 legacy MANIFEST carries wc's padding where wc pads, and rescued never does
ok 5 legacy splits a file name with a space into two words and still exits 0
ok 6 legacy: one file name that starts with a dash makes ls fail and silently stages nothing
ok 7 legacy: a relative OUTDIR stops meaning what it said after the script cd's into SRCDIR
ok 8 legacy: when the staging directory cannot be created, rm -rf * deletes the source reports
ok 9 legacy: the predictable stage.PID name lets a planted symlink redirect the manifest append
ok 10 legacy: with no arguments, cd goes to HOME and the script stages whatever is there
ok 11 legacy: a missing SRCDIR makes the script process the current directory and exit 0
ok 12 legacy: a failed publish is reported as staged and the exit status is still 0
ok 13 legacy: read without -r and echo mangle a backslash in a file name
ok 14 legacy: a counter changed inside the pipeline loop is lost unless the last stage runs in the shell
ok 15 the last pipeline stage runs in the current shell in ksh93 and native zsh and in a subshell in the sources checked
ok 16 characterization diff on hostile input is the list of behavior changes
ok 17 rescued: well-formed input gives the legacy stdout, published files, and a clean TMPDIR
ok 18 rescued: names with a space, a leading dash, brackets, and a backslash are staged byte for byte
ok 19 rescued: the large-file counter survives because the loop reads the manifest by redirection
ok 20 rescued: bad usage exits 2 with a usage line, and a bad option does too
ok 21 rescued: a missing SRCDIR or OUTDIR exits 1 before any staging and leaves nothing behind
ok 22 rescued: when the staging directory cannot be created it exits 1 and the source reports survive
ok 23 rescued: a planted stage.PID directory and symlink do not redirect anything
ok 24 rescued: -k keeps a staging directory that only the owner can enter, and the default removes it
ok 25 rescued: a file name containing a newline is refused, nothing is published, and the stage is cleaned up
ok 26 rescued: a source with no matching files stages nothing, publishes nothing, and exits 0
ok 27 rescued: a non-numeric LIMIT is rejected with exit 1
ok 28 rescued: a relative OUTDIR keeps its meaning after the cd into SRCDIR
ok 29 CDPATH sends the legacy cd to another directory, and rescued ignores it
```

That run was the only one, on bash 5.3.15; the matrix run of the lab under the other shell families is paused (2026-11), so the `D` probes back the `L` cells of the portability table for those families.
No test sends a signal, so the `HUP`, `INT`, and `TERM` paths of the traps are reasoned from the specification and untested.

## Pitfalls

> [!warning] A golden record that contains anything nondeterministic
> Trigger: the record includes a pid (`stage.$$`), a random `mktemp` suffix, the sandbox path, a timestamp, or glob order under an unpinned locale.
> Symptom: the characterization test fails on the second run of the same code, the team learns to re-record "just to make it green", and the record stops being evidence.
> Fix: normalize every volatile token to a placeholder (`<SANDBOX>`, `stage.<ID>`), pin `LC_ALL=C` because POSIX orders glob results by the locale's collating sequence (POSIX.1-2024 XCU 2.14.3), run inside a copied fixture, and review any change to a recorded line as a behavior change.

> [!warning] Golden stderr text
> Trigger: the record stores the diagnostics a shell or utility prints.
> Symptom: the same legacy run printed 9 diagnostic lines under macOS bash 3.2 and 11 under native zsh (measured here, 2026-11), so the record passes on one shell and fails on the next with no behavior change.
> Fix: record only whether stderr was empty, and assert specific messages only for messages your own script writes (the rescued script's `usage:` and `not a directory` lines).

> [!warning] "ShellCheck is clean" is not "rescued"
> Trigger: treating a zero-finding lint run as the finish line.
> Symptom: ShellCheck 0.11.0 names the cause of 7 of this script's 13 behavioral defects, and nothing for six: a predictable `stage.$$` temp name, an `OUTDIR` that goes stale after `cd`, `cd` with no operand going to `HOME`, a failed publish reported as success, `wc -c` padding, and `CDPATH`.
> Fix: lint is a triage input and a regression net after the rescue; the tests are the definition of done, and every defect the linter misses gets a test of its own.

> [!warning] The mechanical quoting pass that changes behavior
> Trigger: quoting every `$var` in a script that relied on word splitting to trim a value.
> Symptom: on macOS, `wc -c <file` prints seven blanks and a digit, and the unquoted `$size` in `expr $total + $size` was trimmed by field splitting; native zsh does not split, so the legacy script prints `staged 2 files,  bytes` and a non-empty stderr there, and a naive quoting pass would break every shell the same way.
> Fix: normalize at the source, here `size=$((size + 0))`, and let the record diff after each pass catch the next such dependency.

> [!warning] Fixing a quirk a caller depends on
> Trigger: "cleaning up" an output the script never promised, such as publishing `MANIFEST` into `OUTDIR`, or turning an always-0 exit into a failure that a supervisor treats as an outage.
> Symptom: the rescued script is correct and a downstream job breaks, or a cron wrapper starts paging.
> Fix: keep every observable behavior until a ledger row says otherwise, announce status-code changes to the callers before cutover, and let the shadow run surface the callers you did not know about.

> [!warning] `cd` fails, then `rm -rf *` runs somewhere else
> Trigger: `mkdir $STAGE; cd $STAGE; ...; rm -rf *` with no status checks, or the variant `rm -rf "$DIR/"*` with an empty `DIR`.
> Symptom: `cd` is a regular built-in, so its failure does not abort a script (POSIX.1-2024 XCU 2.15), and `rm -rf *` deletes the previous directory; the lab's legacy script empties `SRCDIR` when `STAGE_ROOT` points at a missing directory.
> Real incidents of the same family:
> the Steam for Linux issue 3671 (opened 2015-01-14) is titled "Moved ~/.local/share/steam. Ran steam. It deleted everything on system owned by user", and ShellCheck's SC2115 page ties the pattern `rm -rf "$STEAMROOT/"*` to it.
> The Bumblebee commit a047be8 (2011-05-24) is titled "GIANT BUG... causing /usr to be deleted... so sorry", and its diff of `install.sh` removes `rm -rf /usr /lib/nvidia-current/xorg/xorg` (a stray space makes `/usr` a separate operand) and adds `rm -rf /usr/lib/nvidia-current/xorg/xorg` in its place (GitHub commits API for a047be8, checked 2026-11).
> Fix: `cd -- "$dir" || exit` (SC2164), `rm -rf "${dir:?}"/...` (SC2115), and never reach a destructive command after an unchecked precondition; see [[Safe-rm-and-Destructive-Operations]].

> [!warning] Testing destructive legacy code against the real environment
> Trigger: running `cd $EMPTY; rm -rf *` to "see what it does" with the real `HOME` or working directory.
> Symptom: the experiment performs the incident above on your machine.
> Fix: set `HOME`, `TMPDIR`, and the working directory to a sandbox before every destructive case, as the lab's `setup` does, and prefer a seam that makes the failure happen (a missing `STAGE_ROOT`) over a variable you hope is empty.

> [!warning] Running the rescue under the wrong shell
> Trigger: a `#!/bin/sh` script tested under the developer's zsh or bash, or invoked as `sh script` (which ignores the shebang) or as `zsh script`.
> Symptom: native zsh does not split unquoted parameters, stops with `no matches found` on an unmatched glob, searches the working directory before `cdpath`, and runs an `EXIT` trap set in a function when the function returns, so the same file behaves as a different language; dash and bash differ again on `echo` and the last pipeline stage.
> Fix: name the production shell, pin the dialect (`emulate -R sh` for zsh), and run the suite under every shell the script may meet, with per-family arms where behavior legitimately differs (see [[Cross-Shell-CI-Matrices]] and [[Zsh-Emulation-Modes]]).

> [!warning] `expr` to `$(( ))` is not always mechanical
> Trigger: replacing `expr $a + $b` with `$((a + b))` when a value can have a leading zero.
> Symptom: `expr` treats `08` as decimal, while the SC2003 page shows `$((1 + 08))` failing in bash with "value too great for base"; in the shell matrix `08` also aborts dash, and `m=010; $((m + 1))` is 9 in bash and dash and 11 in zsh and ksh93 (shell matrix, 2026-10).
> Fix: strip leading zeros explicitly with a `${m#0}` loop after checking that the value is all digits (or `10#$m` where bash is guaranteed) before arithmetic, and add a fixture value with a leading zero.

> [!warning] Counters changed inside `cmd | while read`
> Trigger: a variable updated in a loop whose input is a pipe.
> Symptom: the legacy script prints `0 large files` under bash, dash, and `zsh --emulate sh` and `2 large files` under ksh93 and native zsh for the same input, because "each command of a multi-command pipeline is in a subshell environment" is the rule and running the last stage in the current shell is the permitted extension (POSIX.1-2024 XCU 2.13); ShellCheck reports it as SC2030 and SC2031.
> Fix: feed the loop by redirection (`done <"$file"`) or a here-document; `shopt -s lastpipe` is bash-only and takes effect only when job control is not active (Bash Reference Manual 5.3, The Shopt Builtin), so it is not a portable fix for a `#!/bin/sh` script.

> [!warning] "Fixing" the rescue with `set -e`
> Trigger: adding `set -euo pipefail` as the rescue.
> Symptom: `-e` is ignored inside any function called as an `if`, `elif`, `while`, or `until` condition, after `!`, or as any command of an `&&` or `||` list other than the last (POSIX.1-2024 XCU `set`), `grep` returning 1 aborts the script, and `pipefail` is not POSIX before 2024.
> Fix: explicit `|| die` at the places that matter, as in the rescued script; see [[Unofficial-Strict-Mode-Critique]] and [[errexit-Semantics-and-Exceptions]].

> [!warning] Cleanup that is claimed and never exercised on the failure path
> Trigger: a `trap ... EXIT` and signal handlers that the suite never triggers.
> Symptom: the happy path leaves no `stage.*` directory (a lab test checks it) while the `HUP`, `INT`, and `TERM` paths are untested here, and a handler that returns instead of exiting would leave the directory behind.
> Fix: test the failure paths you can make deterministic (a `die` after the staging directory exists is covered by the newline test, which asserts no `stage.*` is left), and for signals write a test that sends one to a child that has already exec'd, since killing a child between `fork` and `exec` is a race in mksh (shell matrix, 2026-10).

## Security and robustness

- Temporary files: a predictable path in a shared directory is an attack, not a style problem.
  `stage.$$` lets any local user pre-create the directory (the lab plants it and a symlink named `MANIFEST`, and the legacy script's `>>` appends the manifest to the symlink target); `mktemp -d` creates a new directory with a random name and mode 0700 (the lab asserts `drwx------` under umask 022), and it fails instead of reusing a name that exists, where the legacy `mkdir` failed silently.
  See [[Temporary-File-Attacks]], [[mktemp]], and [[Path-Resolution-and-Symlink-Races]].
- Hostile file names: every name is data, and a name can begin with a dash, contain blanks, glob characters, a backslash, or a newline.
  The rescue handles the first four byte for byte and refuses the last, because its manifest is line-oriented; a format that cannot represent a name must reject it, not mangle it.
  The Wooledge "Parsing ls" page shows why `ls` output cannot be the data source: with files `a`, `a space`, and one whose name is `a`, a newline, and `newline`, `ls | cat` prints four lines that read as two files called `a`, one called `newline`, and one called `a space`.
  See [[Hostile-Filenames]] and [[Argument-Injection-and-Double-Dash]].
- Environment hardening: the rescued script unsets `CDPATH`, pins `LC_ALL=C`, and resolves paths before `cd`; it does not pin `PATH` or `IFS`, because every unquoted expansion was removed, and a root-run job should also set an explicit `PATH` (see [[PATH-Hijacking]] and [[IFS-Attacks]]).
- Destructive commands: one `rm -rf`, applied only to a directory this process created, guarded with `${stage:?}`, and never reachable after a failed `mktemp` or `cd`.
- Shellshock: legacy scripts are often reached from CGI handlers, `ForceCommand`, and DHCP hooks.
  NVD describes CVE-2014-6271 (published 2014-09-24) as GNU Bash through 4.3 processing "trailing strings after function definitions in the values of environment variables", with exactly those vectors named; the rescue includes checking which bash executes the script and what environment reaches it (see [[Shellshock]]).
- Atomicity and concurrency: the publish is a sequence of `cp` calls, not an atomic rename, so a reader can see a partial `OUTDIR`; two concurrent runs do not collide on scratch space (random names) but do overwrite each other's published files.
  Use a lock ([[Locking-and-Stale-Locks]]) or an atomic publish ([[Atomic-Writes]]) when readers exist.
- Scale: `cp "$stage"/*` is bounded by `ARG_MAX`, and the manifest loop forks nothing but is line-at-a-time; both are the subject of the next project.
- Privilege: never run a rescued script as root over a directory other users can write to, and never make an interpreted script setuid (see [[setuid-and-Interpreted-Scripts]]).

## The principal's view

The first decision is whether to rescue, rewrite, or retire, and it is made on three questions: does the script have a contract callers depend on, how often does it change, and what is the blast radius when it is wrong.
A script with a real contract and a large blast radius (it deletes, it deploys, it feeds money) is rescued, because a rewrite throws away years of undocumented behavior that the characterization record would have preserved.
A script with no callers is deleted, and the cost of finding out is one release cycle of watching for complaints.
A script whose logic is mostly structured data, retries, concurrency, or HTTP is where shell stops paying: when you find yourself writing a manifest format that cannot represent a file name, as here, or a loop that needs state across a pipeline in a portable way, the next defect is already in the design.

The second decision is how much behavior to preserve.
Preserve whatever a caller can observe and cannot cheaply change (output lines, published files, the existence of `MANIFEST`), fix whatever is unsafe regardless of callers (deletion after a failed `cd`, predictable temp names), and make every other change an explicit, announced ledger row.
The trade-off is real: each preserved quirk is a line of rescued code that exists only to match the past (the two-phase output costs a second pass over the manifest), and each fixed quirk is a coordination cost with every caller.
Here the rescue grew the script from 38 to 111 lines, about 2.9 times, to fix 13 defects, and much of the growth is error handling that the legacy script did not have; that ratio is typical, and it is the number to show a sponsor who expected the rescue to shrink the script.

The third decision is how much matrix to pay for.
Every shell in the matrix is a column of arms that someone must keep green; the right set is the shells that will actually run the script (the account shell, `/bin/sh` on each platform, and the shell on the developer's laptop), not every shell in existence.
The most valuable single investment is the characterization harness, because it is reusable: the same 58 lines record the next legacy script, and the record format is the contract between the person doing the rescue and the person reviewing it.

Choose a different tool when the script's remaining risk is not in the shell: a Python or Go replacement is the right end state when the logic needs real data structures, when a type checker would catch the next class of bug, or when the script has outgrown a few hundred lines of control flow.
Even then the characterization record is the migration oracle, so the work done here is not wasted: the replacement is tested against the same fixtures, with the same normalization, before the shell version is retired.

What to measure to know the rescue worked: record diffs on the shadow run (target zero unexplained), defect tests (all green), ShellCheck findings on the rescued script (0 here, down from 31), mean time to diagnose a failed run (the rescued script writes `stage.sh: <reason>` to stderr and exits non-zero where the legacy script said nothing), and the number of callers that needed a change.

## Interview questions

> [!question] L5: Why not just rewrite the script from scratch?
>
> > [!success]- Answer
> > A rewrite starts from the author's idea of what the script does, and the callers depend on what it actually does.
> > The characterization record captures the actual behavior, including quirks like publishing `MANIFEST`, before any code changes.
> > A rewrite is right only when there is no stable contract to preserve or the language is the problem, and even then the record is the oracle for the replacement.
> >
> > Follow-up: What would make you choose the rewrite anyway?

> [!question] L5: What does a characterization test assert, and how is it different from a unit test?
>
> > [!success]- Answer
> > It asserts what the code does now, not what it should do, so it starts with a dummy expectation and is corrected to the observed value.
> > A unit test encodes intent; a characterization test encodes history.
> > Feathers' point is that the observed behavior is not necessarily correct, so you separate "keep" (the equivalence record) from "change" (the ledger).
> >
> > Follow-up: Which parts of a run did this harness refuse to record, and why?

> [!question] L5: Predict the output of this script in bash, dash, and native zsh.
>
> ```sh
> mkdir t && cd t && : >'my report.txt' && : >ok.txt
> for f in $(ls *.txt); do printf '[%s]\n' "$f"; done
> ```
>
> > [!success]- Answer
> > All three print `[my]`, `[report.txt]`, and `[ok.txt]`.
> > The `ls` output is a command substitution, which every shell splits on `IFS` (native zsh splits command substitutions even though it does not split parameters), and the names come out in `LC_COLLATE` order.
> > The correct loop is `for f in ./*.txt; do [ -f "$f" ] || continue; ...`.
> >
> > Follow-up: What changes if a file is named `*.txt` and the substitution output is split and then globbed again?

> [!question] L6: Debug this script: it deleted the source directory when `/var/stage` did not exist.
>
> ```sh
> STAGE=/var/stage/run.$$
> mkdir $STAGE
> cd $STAGE
> cp "$SRC"/*.txt .
> rm -rf *
> ```
>
> > [!success]- Answer
> > `mkdir` failed, so `cd` failed, and a failed `cd` (a regular built-in) does not stop the script, so `cp` and `rm -rf *` ran in the original working directory.
> > Fix with `mkdir` and `cd` checked (`cd -- "$STAGE" || exit 1`), a `mktemp -d` directory, and `rm -rf "${STAGE:?}"` applied only to a directory this script created.
> > The lab reproduces it by pointing `STAGE_ROOT` at a missing directory and asserting `SRCDIR` is empty afterwards.
> >
> > Follow-up: Why is `set -e` an unreliable fix here?

> [!question] L6: How do you decide which legacy quirks to keep?
>
> > [!success]- Answer
> > Keep anything a caller can observe and cannot cheaply change; fix anything unsafe regardless of callers; ledger everything else.
> > Evidence for "a caller depends on it" comes from the callers, the shadow run, and logs, not from reading the script.
> > In this project `MANIFEST` in `OUTDIR`, the two-phase output order, and "zero files is success" are kept, while exit statuses and refusals change.
> >
> > Follow-up: How do you find callers you do not know about?

> [!question] L6: Why does the legacy counter print `0 large files` in bash and `2 large files` in zsh?
>
> > [!success]- Answer
> > The loop is the last stage of `cat file | while read ...`; POSIX says each command of a pipeline is in a subshell environment but allows any of them to run in the current environment (XCU 2.13).
> > Native zsh and ksh93 run the last stage in the current shell, so the counter survives; bash (without `lastpipe`), dash, BusyBox ash, and `zsh --emulate sh` fork it, so the update is lost.
> > Feed the loop with a redirection so the answer is the same everywhere.
> >
> > Follow-up: Why is `shopt -s lastpipe` not a fix for a `#!/bin/sh` script?

> [!question] L6: ShellCheck is clean on the rescued script, so what can still be wrong and how would you find it?
>
> > [!success]- Answer
> > ShellCheck found 7 of 13 behavioral defects in the legacy script and none of the semantic ones: the predictable temp name, the stale relative `OUTDIR`, `cd` with no operand, a failed publish reported as success, `wc` padding, and `CDPATH`.
> > Each needs a test that makes the failure happen: a planted symlink for the temp name, a relative path for `OUTDIR`, a missing `cp` target for the publish.
> > A clean linter is a regression net; the tests define done.
> >
> > Follow-up: Which of the six could a linter plausibly learn to find, and which cannot be found statically?

> [!question] L7: Prove in a test, in milliseconds, that `stage.$$` is exploitable.
>
> > [!success]- Answer
> > `exec` replaces the process image and keeps the pid, so one shell can compute the future pid, create `stage.$$` with a symlink named `MANIFEST` pointing at a victim file, and then `exec` the script.
> > The legacy script's `mkdir` fails unchecked, and `>> $STAGE/MANIFEST` follows the symlink and appends to the victim; the rescued script uses `mktemp -d`, a different random name, and leaves the victim unchanged.
> > The lab asserts both outcomes with the same plant, so the test fails if the rescue does not fix it.
> >
> > Follow-up: What would the attack need that the same-user test does not model?

> [!question] L7: Plan the cutover of a rescued script that runs from cron on 400 hosts.
>
> > [!success]- Answer
> > Ship the rescued script beside the legacy one, run both on copies of real inputs on a canary subset for several full cycles (including month-end), and diff the characterization records; every non-empty diff is a ledger row or a bug.
> > Announce each changed exit status to the callers first, because a supervisor that treated 0 as success will now see 1 and 2.
> > Cut over with a one-line switch (symlink or deploy variable), keep rollback to that switch, and remove the legacy script and the switch in one change after the window.
> >
> > Follow-up: What would make you abort the rollout after the canary?

> [!question] L7+: When do you stop rescuing shell and move to another language, and what do you carry over?
>
> > [!success]- Answer
> > Stop when the remaining defects are design limits of the medium: a line-oriented manifest that cannot hold a newline in a name, state that needs structured data across stages, concurrency beyond `wait`, or logic that a type checker would protect.
> > Carry over the fixtures, the normalization, and the ledger: the replacement is tested against the same records, so the migration is evidence-driven instead of a leap.
> > Keep shell for what it is good at, orchestrating processes and files, and keep the shell wrapper thin.
> >
> > Follow-up: What would you record that this harness does not (timing, resource use, concurrency behavior)?

## Related

Prerequisites: [[Project-Production-CLI-in-Bash]]

Next: [[Project-Multi-Gigabyte-Pipeline]]

See also: [[Characterization-Tests-for-Legacy-Scripts]], [[Golden-Output-Tests]], [[Mocking-Commands-via-PATH]], [[Cross-Shell-CI-Matrices]], [[Reviewing-Shell-at-Staff-Level]], [[ShellCheck-Warning-Families]], [[ShellCheck-Internals]], [[Unofficial-Strict-Mode-Critique]], [[errexit-Semantics-and-Exceptions]], [[Safe-rm-and-Destructive-Operations]], [[Cleanup-Traps-and-Re-Raising-Signals]], [[Exit-Code-Contracts]], [[Error-Handling-Patterns]], [[Temporary-File-Attacks]], [[mktemp]], [[Hostile-Filenames]], [[Field-Splitting-and-IFS]], [[Pathname-Expansion]], [[Pipelines-and-And-Or-Lists]], [[Subshells-and-the-Execution-Environment]], [[Zsh-Emulation-Modes]], [[Dash-and-Bashisms]], [[Bash-3-2-on-macOS]], [[Four-Userlands-GNU-BSD-BusyBox-uutils]], [[Userland-Portability-Traps]], [[Program-Startup-argv-envp-and-ARG_MAX]], [[Shellshock]], [[Project-POSIX-Subset-Shell-in-C]], [[Project-Upstream-Contribution]]

## Further reading

- POSIX.1-2024 XCU chapter 2, Shell Command Language (https://pubs.opengroup.org/onlinepubs/9799919799/utilities/V3_chap02.html): the normative text for field splitting (2.6.5), pathname expansion (2.6.6), exit status (2.8.2), pipelines (2.9.2), the execution environment (2.13), pattern matching and glob ordering (2.14), and special built-ins (2.15).
- POSIX.1-2024 `cd` (https://pubs.opengroup.org/onlinepubs/9799919799/utilities/cd.html): the `HOME` default for no operand and the `CDPATH` search order the lab tests.
- POSIX.1-2024 `cp`, `read`, `wc`, `echo`, `test` (https://pubs.opengroup.org/onlinepubs/9799919799/utilities/cp.html and the sibling pages): the target-must-exist rule, `-r`, the output format of `wc`, the implementation-defined `echo`, and the removal of `-a` and `-o`.
- Michael Feathers, "Characterization Testing" (https://michaelfeathers.silvrback.com/characterization-testing): the definition and the reason the recorded behavior is not automatically the correct behavior.
- ShellCheck wiki pages SC2086, SC2045, SC2035, SC2164, SC2115, SC2162, SC2003, and SC2006 (https://github.com/koalaman/shellcheck/wiki): the rationale and fix for each finding class the legacy script triggers.
- Wooledge BashFAQ/024, "Parsing ls", and BashPitfalls (https://mywiki.wooledge.org/BashFAQ/024, https://mywiki.wooledge.org/ParsingLs, https://mywiki.wooledge.org/BashPitfalls): the maintainers' account of pipeline subshells, why `ls` is not a data source, and the unquoted-expansion pitfalls.
- dash `src/eval.c`, BusyBox `shell/ash.c`, zsh `Src/exec.c`, and the ksh93 `sh.1` (URLs in the frontmatter): the pipeline-stage forking each shell does.
- Bash Reference Manual 5.3 (https://tiswww.case.edu/php/chet/bash/bashref.html): `lastpipe`, and the subshell rules for pipelines and builtins.
- `mktemp(1)` in the Linux man-pages (https://man7.org/linux/man-pages/man1/mktemp.1.html), the FreeBSD manual page, and BusyBox `coreutils/mktemp.c`: the template rules that the six-`X` convention satisfies.
- Steam for Linux issue 3671 (https://github.com/ValveSoftware/steam-for-linux/issues/3671), the Bumblebee commit a047be8 (https://github.com/MrMEEE/bumblebee-Old-and-abbandoned/commit/a047be85247755cdbe0acce6f1dafc8beb84f2ac), and NVD CVE-2014-6271 (https://nvd.nist.gov/vuln/detail/CVE-2014-6271): the primary records for the deletion and environment-injection incidents cited above.
- Apple Support, "Use zsh as the default shell on Mac" (https://support.apple.com/en-us/102360): the date and scope of the macOS default-shell change.
