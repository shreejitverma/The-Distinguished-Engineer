---
type: problem
track: [sde, distinguished]
level:
status: solid
last_reviewed:
sources:
  - "https://pubs.opengroup.org/onlinepubs/9799919799/utilities/V3_chap02.html"
  - "https://pubs.opengroup.org/onlinepubs/9799919799/utilities/getopts.html"
  - "https://pubs.opengroup.org/onlinepubs/9799919799/basedefs/V1_chap12.html"
  - "https://pubs.opengroup.org/onlinepubs/9799919799/utilities/kill.html"
  - "https://pubs.opengroup.org/onlinepubs/9799919799/utilities/mkdir.html"
  - "https://pubs.opengroup.org/onlinepubs/9799919799/utilities/cp.html"
  - "https://pubs.opengroup.org/onlinepubs/9799919799/utilities/ln.html"
  - "https://pubs.opengroup.org/onlinepubs/9799919799/utilities/mv.html"
  - "https://pubs.opengroup.org/onlinepubs/9799919799/utilities/wait.html"
  - "https://pubs.opengroup.org/onlinepubs/9799919799/idx/utilities.html"
  - "https://pubs.opengroup.org/onlinepubs/9799919799/functions/mkdtemp.html"
  - "https://pubs.opengroup.org/onlinepubs/9799919799/functions/rename.html"
  - "https://cgit.freebsd.org/src/plain/include/sysexits.h"
  - "https://man.freebsd.org/cgi/man.cgi?query=sysexits&sektion=3&format=ascii"
  - "https://man.freebsd.org/cgi/man.cgi?query=mktemp&sektion=1&format=ascii"
  - "https://man7.org/linux/man-pages/man1/mktemp.1.html"
  - "https://man7.org/linux/man-pages/man1/flock.1.html"
  - "https://man7.org/linux/man-pages/man1/timeout.1.html"
  - "https://raw.githubusercontent.com/mirror/busybox/master/procps/kill.c"
  - "https://raw.githubusercontent.com/mirror/busybox/master/coreutils/mktemp.c"
  - "https://busybox.net/downloads/BusyBox.html"
  - "https://uutils.github.io/coreutils/docs/utils/mktemp.html"
  - "https://uutils.github.io/coreutils/docs/utils/mv.html"
  - "https://uutils.github.io/coreutils/docs/utils/cp.html"
  - "https://uutils.github.io/coreutils/docs/utils/kill.html"
  - "https://github.com/uutils/coreutils/tree/main/src/uu"
  - "https://man7.org/linux/man-pages/man2/rename.2.html"
  - "https://man7.org/linux/man-pages/man5/crontab.5.html"
  - "https://ftpmirror.gnu.org/gnu/bash/bash-5.3.tar.gz"
  - "https://git.kernel.org/pub/scm/utils/dash/dash.git/plain/src/trap.c"
  - "https://mywiki.wooledge.org/BashFAQ/105"
  - "https://mywiki.wooledge.org/BashFAQ/045"
  - "https://about.gitlab.com/blog/2017/02/10/postmortem-of-database-outage-of-january-31/"
  - "https://github.com/ValveSoftware/steam-for-linux/issues/3671"
---

# Script Design Drills

> [!summary] Claim
> A script-design interview rewards the candidate who fixes the contract (caller, inputs, outputs, exit statuses, concurrency, and the state left by a crash at every line) before writing code, and then answers with one skeleton in which each step is either invisible until complete (stage and rename), exclusive (lock), or safe to rerun (converge), and who says when to stop using shell.

Part of [Interview Drills](README.md) in [Shell and Unix Engineering](../README.md).

## TL;DR

- Mechanism: the reference answer in this note is a 287-line `sh` script, `snapshot.sh`, that publishes a directory as `releases/ID` through a `mkdir` lock, a `mktemp -d` staging directory on the same file system, a `rename(2)` of the finished directory, and a `mv -T` or `mv -h` flip of a `current` link, with a dry run that prints the same actions it would take.
- Rule: write the contract first (who calls it, what stdout means, which exit status means what, what happens on a second concurrent run, which state a `SIGKILL` at each line leaves), then pick primitives whose specification already gives the property you need, and test the failure paths, not the happy path.
- Trap: the happy path is what candidates demonstrate, and every serious bug lives off it; this lab's own first draft shipped a `chmod 755 -- DIR` that fails because `--` came after an operand, and a dry run that planned different actions from the real run.
- Portability fact: POSIX standardizes `getopts`, `trap`, `kill -s`, `mkdir`, `cp -R`, `ln`, and `rename()`, but has no `mktemp` or `flock` utility and no `mv` option to replace a link to a directory, so the staging name, the lock, and the link flip each need a stated fallback (`mktemp` is on GNU, BSD, macOS, and BusyBox; `mv -T` is GNU and BusyBox; `mv -h` is BSD and macOS).
- When not to use it: when the script needs structured data, many concurrent writers, retries with state, or a test suite larger than the script, say so and propose a real language; the design questions below still apply, but shell stops being the cheapest place to answer them.

## Mental model

```mermaid
flowchart TD
    P["Prompt:<br/>'write a script that ...'"] --> C["Fix the contract first<br/>caller, stdout, exit statuses,<br/>overlap, crash states"]
    C --> V["Parse and validate<br/>getopts, -- , status 64"]
    V --> D{"dry run?"}
    D -- yes --> PL["print the plan<br/>touch nothing, exit 0"]
    D -- no --> L{"mkdir lock"}
    L -- "held" --> E75["exit 75<br/>name the holder, change nothing"]
    L -- "mine" --> SW["sweep leftovers of a killed run"]
    SW --> ST["stage: mktemp -d next to the target"]
    ST --> CP["copy, chmod"]
    CP --> RN["rename stage -> releases/ID<br/>existence now means complete"]
    RN --> FL["flip current:<br/>new link, mv -T or mv -h"]
    FL --> PR["prune old releases<br/>never ID, never current"]
    PR --> OK["release lock, exit 0"]
    CP -. "error" .-> DIE["die STATUS<br/>EXIT trap cleans up"]
    CP -. "SIGTERM, SIGHUP" .-> FA["clean up, restore default,<br/>kill self with that signal"]
    CP -. "SIGKILL" .-> LEFT["lock and stage left behind<br/>current untouched"]
    LEFT --> NEXT["next run: refuse (75),<br/>operator clears lock, sweep, converge"]
```

The prompt is not a request to type; it is a request to find the contract, so the first boxes are questions and the code starts only after the exit statuses and the overlap policy are fixed.
Validation runs before any side effect, so a bad invocation exits 64 with nothing created, and the dry run takes the same path up to the first mutation and prints what would happen.
The lock admits one writer, and the only thing that can make the second run fail with 75 is another run's lock, which the second run never touches.
Everything visible to readers changes at exactly two renames: the finished staging directory becomes `releases/ID`, and a fresh link replaces `current`.
The dotted edges are the failure model: an error exits through the `EXIT` trap, `SIGTERM` and `SIGHUP` clean up and die by the same signal, and `SIGKILL` leaves debris that the design tolerates because `current` still names a complete release and the next run sweeps what a killed run left.

## How it works

### What the round measures

A design round is a rubric, not a quiz.
The interviewer is checking whether you ask the questions that decide the design before you commit to one.
This note's rubric, which the questions at the end follow:

| Level | What a passing answer shows |
| --- | --- |
| L5 | Names the caller and the exit-status contract, quotes everything, checks every status that matters, uses a temp file or directory safely, and cleans up on error. |
| L6 | Adds overlap prevention, atomic publish, crash convergence, a trustworthy dry run, signal handling that preserves the cause of death, and a way to test each failure path. |
| L7+ | Chooses what not to build in shell, sets the operating model (who is paged, what a silent success costs, how a restore is tested), and standardizes the answer across teams. |

### The ten-minute protocol

Ask before you write, in this order, and say the answer back as a one-paragraph contract.

1. Who runs it: a human at a terminal, `cron`, `systemd`, a CI job, or another script, because that decides stdin, signals, `PATH`, and whether anyone reads stderr.
2. What it produces: a stream another program parses (stdout is the data and nothing else), a side effect (exit status is the answer), or both.
3. What can fail and what each failure means to the caller: usage, missing input, cannot create output, copy failed, lock held, killed.
4. Whether two runs can overlap, and whether the loser waits, skips, or fails.
5. What a run killed at any line leaves behind, and what the next run does about it.
6. How an operator learns it did not run, which is a different question from how they learn it failed (the [GitLab postmortem](#pitfalls) is the case study).
7. Size, privilege, and trust: how big the data is, whether it runs as root, which inputs an attacker influences.

Then say what you are deliberately not solving, and name the fallback if the answer to question 7 is "a lot".
That sentence is most of the L7 signal.

### The skeleton, section by section

The lab script `snapshot.sh` is the worked reference; each subsection names the decision, the mechanism, and the lab test that proves it.

#### Interpreter and startup

`#!/bin/sh` promises POSIX and nothing else; use `#!/usr/bin/env bash` only when you can name the bash feature you need, and then say so in the header.
A script that may be started as `zsh script` (a CI step, a `SHELL` override) must not depend on zsh's native rules, so the lab script starts with `if [ -n "${ZSH_VERSION-}" ]; then emulate -R sh; fi`, because native zsh does not field split unquoted expansions (measured in the shell matrix: native zsh does not split, `zsh --emulate sh` does) and, by default, reports an error for a glob that matches nothing (zsh 5.9.2 on macOS, 2026-11-29: `zsh -c 'echo /nonexist*'` prints `no matches found: /nonexist*` and exits 1, while after `emulate -R sh` the same glob stays literal and `x="a b"; set -- $x` gives 2 fields), and the sweep step depends on an unmatched glob staying literal.
One run of `zsh snapshot.sh` on the same host published, flipped, and pruned exactly as under dash, so the guard does its job.
The lab's `die` helper stores its status in `rc`, not `status`, because `status` is a read-only special parameter in native zsh (zsh 5.9.2: `zsh -c 'status=1'` reports `read-only variable: status` and exits 1, measured 2026-11-29).
`set -u` is on, `set -e` is off, and every call whose failure matters ends in `|| die STATUS "message"`; the reasons are in [[Unofficial-Strict-Mode-Critique]] and [[Error-Handling-Patterns]].
The POSIX rules show why `-e` is not a contract: it is ignored in the condition of `if`, `while`, `until`, `elif`, for every command of an AND-OR list but the last, and for a negated pipeline, and the failure of a subshell in which command substitution was performed during word expansion does not stop the shell (POSIX.1-2024 XCU 2.15, `set -e`, whose own example is `set -e; echo $(false; echo one) two`, which prints `two`; Wooledge BashFAQ/105 collects the surprises).
Pin `LC_ALL=C` when output order or character classes matter: pathname expansion results are sorted by the collation of the locale, and the lab's prune order depends on it.

#### The argument contract

Parse options with `getopts`, which POSIX specifies and which implements the Utility Syntax Guidelines for you: single-character options, grouping, options before operands, and `--` ending options (POSIX.1-2024 XBD 12.2 Guidelines 3, 5, 9, 10).
Start the optstring with a colon (`':hnk:i:'`) so you, not `getopts`, write the diagnostics: an unknown option sets the variable to `?` and `OPTARG` to the option character, and a missing option-argument sets the variable to `:` with `OPTARG` set to the option character (POSIX.1-2024 XCU `getopts`).
At the end of options `getopts` returns 1, and `OPTIND` is the index of the first operand (POSIX.1-2024 XCU `getopts`); the end is the first `--`, the first argument that does not begin with `-`, or an error.
Then do the work `getopts` cannot: check the operand count, reject empty operands, validate numbers with `case $keep in ''|*[!0-9]*)`, and validate names against an allowlist (the lab's release id may not start with a dot or contain a slash, which blocks `../x`).
Every failure here exits 64 and prints the diagnostic and the usage text to stderr with nothing on stdout (lab test 9), while `-h` is a request, not an error, so it prints the usage to stdout and exits 0 (lab test 10).
Parse at the top level, not inside a function: POSIX notes that functions share `OPTIND` with the caller, so a second `getopts` loop in a function called from a parsing loop gives unspecified results (POSIX.1-2024 XCU `getopts`, APPLICATION USAGE).
`getopts` has no long options; if the contract needs `--dry-run`, either map it by hand in a `case` before the loop or accept that this is the point where bash, or a different language, starts to be cheaper (see [[Argument-Parsing-and-CLI-Design]]).

Operands that begin with `-` are the reason for `--`: the lab passes `--` to every utility that takes a path (`cp -R -- "$src/." "$stage/"`, `rm -rf -- "$d"`), and a test publishes from a directory named `-src` (lab test 12).
The placement rule is the one the lab's own first draft broke: options end at the first operand, so `--` goes before the operands, and `chmod 755 -- DIR` is wrong because `755` is the first operand and `--` is then read as a file name; the macOS error was `chmod: --: No such file or directory`, and the correct form is `chmod -- 755 DIR`.
The bug hides on Linux because GNU `chmod` permutes its arguments and treats a `--` anywhere as the end of options: GNU coreutils `chmod 755 -- d` succeeds where macOS `chmod 755 -- d` fails with that error (both run on the macOS host, 2026-11-29), so a script tested only on GNU ships the bug.

#### The exit-status contract

An exit status is a byte, and POSIX fixes only part of it: 127 for "not found", 126 for "found but not executable", a value above 128 for death by signal (shells may exceed 255), and otherwise the `WEXITSTATUS` of the child, which for a C program is the value modulo 256 (POSIX.1-2024 XCU 2.8.2).
Everything else is yours to define, so define it in the header comment and test it.
The lab uses a small vocabulary borrowed from `sysexits.h`: 64 usage, 66 missing input, 73 cannot create output, 74 I/O error, 75 temporary failure "user is invited to retry" (FreeBSD `sysexits.h`).
FreeBSD now marks that header's interface deprecated and lists "This interface is not portable" and "The choice of an appropriate exit value is often ambiguous" as known problems (FreeBSD `sysexits(3)`, as of 2026-11), so the design rule is the part that matters: one status per failure class a caller would treat differently, 0 only for "the end state is correct", and a retryable class distinct from a permanent one.
The lab's 75 is exactly that: a held lock is retryable, a missing source is not.
Details and the alternatives (LSB codes, `timeout`'s 124) are in [[Exit-Code-Contracts]].

Stdout carries results and stderr carries diagnostics, so `snapshot.sh | tee log` and `$(snapshot.sh)` both work; the lab's `run_split` helper checks both streams separately on every failure path.

#### The lock: one writer

The portable primitive is `mkdir`: it either creates the directory or fails, and never use `-p` for it, because `-p` reports success when the directory already exists (POSIX.1-2024 XCU `mkdir`: "directories either already existed or were created successfully").
BashFAQ/045 states the reason and the limit: the check-then-create form has a race window, `mkdir` makes the check and the creation one operation ("ensured at the operating system kernel level"), and the lock is still stale after an uncatchable signal such as `SIGKILL`.
Two design points are easy to miss:

- `mkdir` fails for two different reasons, and the lab separates them: if the lock path is a directory, someone holds it (exit 75, with the pid read from `lockdir/pid`); otherwise the lock cannot be created at all (exit 73).
  Lab test 14 puts a regular file at the lock path and requires 73.
- The `EXIT` trap must release only a lock this process created.
  The lab keeps a `have_lock` flag set after a successful `mkdir`, and lab test 13 proves a held lock and its pid file are untouched after the loser exits.
  A trap installed before `mkdir` that removes the lock unconditionally deletes the winner's lock the first time two runs collide.

`flock(1)` (util-linux) is the stronger tool where it exists: the kernel drops the lock when the file descriptor closes, so there is no stale lock, `-n` fails instead of waiting, `-w SECONDS` bounds the wait, and `-E` sets the exit status for a conflict (default 1) (flock(1), as of 2026-11).
It is not a POSIX utility (it is absent from the POSIX.1-2024 utility index), so a script that must run on macOS or a minimal image keeps the `mkdir` form and documents the stale-lock procedure.
The lab refuses to break a lock on its own: deciding that a pid is dead and removing its lock is a second race, and [[Locking-and-Stale-Locks]] covers the safe protocols.
Lab test 17 shows the operational result: after `SIGKILL` the rerun exits 75, an operator clears the lock, and the next run converges.

#### Stage, commit, flip

Writers must never be observable half-done, and the filesystem gives exactly one tool for that: `rename()`.
Linux `rename(2)`: "If newpath already exists, it will be atomically replaced", and if the operation fails an instance of `newpath` is left in place (rename(2), as of 2026-11); POSIX adds that a directory entry for `newpath` remains visible throughout (POSIX.1-2024 XSH `rename`).
Two consequences shape the design:

1. Copy into a staging directory created next to the destination, because `rename()` is atomic only inside one file system; a `mktemp -d` in `/tmp` followed by `mv` to another mount is a copy and a delete.
2. A directory can only be renamed over an empty directory (rename(2): "newpath must either not exist, or it must specify an empty directory"), so you cannot atomically replace a live `current` directory; you replace a symbolic link that names it.

The staging name comes from `mktemp -d "$dest/.stage.XXXXXX"`.
POSIX has the C function `mkdtemp()`, which creates the directory "as if by a call to `mkdir(pathname, S_IRWXU)`" and was added in POSIX.1-2008 (POSIX.1-2024 XSH `mkdtemp`), but no `mktemp` utility (`utilities/mktemp.html` returned 404 and the utility index has no entry, both checked 2026-11-29); GNU, FreeBSD and macOS, and BusyBox provide one.
GNU documents "directories u+rwx, minus umask restrictions" and a template of at least three `X` (mktemp(1)); FreeBSD documents six `X` as one of 56800235584 (62 to the sixth) names and warns that the pid-suffix scheme many scripts use "is predictable and the race condition it creates is easy for an attacker to win" (FreeBSD `mktemp(1)`, as of 2026-11).
The mode matters after the rename: the staged directory is private (`0700` less umask), and the published release inherits that, so a web server running as another user cannot read it; the lab sets `chmod -- 755` before the rename and lab test 2 requires `drwxr-xr-x`.

The copy is `cp -R -- "$src/." "$stage/"`: the trailing `/.` copies the directory's contents, dotfiles included, into an existing directory (lab test 1 checks `.hidden`, `-n`, and a name with a space).
Only after the copy and the `chmod` succeed does `mv -- "$stage" "$rel"` publish; a release directory therefore exists only if it is complete, which is what lets a rerun with the same id skip the copy (lab test 18: a run killed between the rename and the flip converges to the byte-identical tree of a clean run).

The flip is the part most answers get wrong.
`ln -s releases/ID current` fails the second time or nests, and `mv new current` moves `new` into the directory `current` resolves to, because POSIX `mv` assumes its first (rename) form only when the final operand "does not name an existing directory and is not a symbolic link referring to an existing directory" (POSIX.1-2024 XCU `mv`; XCU `ln` likewise takes its second form when the final operand "names an existing directory"; lab test 21 shows the nesting for `mv`).
The fix is an implementation option that renames onto the link itself: `mv -T` on GNU and BusyBox, `mv -h` on BSD and macOS; macOS rejects `-T` (measured here: `mv: illegal option -- T`, usage `mv [-f | -i | -n] [-hv] source target`, macOS 27.3.0, 2026-11-28).
The lab tries `-T`, then `-h`, and otherwise dies with 74 rather than quietly falling back to `rm` then `mv`, because that fallback reopens the window in which `current` does not exist; lab test 20 uses a shim `rm` to prove the script never runs `rm` on `current` (a shim cannot see an `unlink()` made inside another utility, such as `ln -sfn`, so the test guards against the `rm` then `mv` fallback specifically).
The full treatment of link replacement is in [[Idempotent-Scripts]] and [[install-and-Atomic-Deployment]].

#### Traps: what runs, when, and with which status

`trap cleanup EXIT` runs the action "as if by eval" when the shell exits normally, and POSIX leaves a signal death open: the `EXIT` condition "may occur when the shell terminates abnormally as a result of delivery of a signal (other than SIGKILL) whose trap action is the default" (POSIX.1-2024 XCU 2.15, `trap`).
"May" is the whole story: do not rely on `EXIT` for signals; trap `HUP`, `INT`, and `TERM` (and `QUIT` if you care) explicitly.
Three more rules from the same section decide how the cleanup is written:

- The value of `$?` after a trap action completes is the value it had before, so a cleanup that fails does not change the script's exit status.
- Traps are reset to default in a subshell, so a cleanup defined in the parent does not run for a `( ... )` or a pipeline stage that is killed.
- A signal received while the shell waits for a foreground utility is not acted on until that utility completes (POSIX.1-2024 XCU 2.12), so a script blocked in a ten-minute foreground `cp` ignores `SIGTERM` for ten minutes.
  If the shell is waiting in `wait` instead, the trap runs at once and `wait` returns a status above 128 (same section).
  The fix for a long child is `child & wait "$!"`, then kill the child in the handler; zsh 5.9 does not always return early from `wait` for a trapped signal, and an interrupted `wait` in ksh93 returns 1, not a status above 128 (both measured in the shell matrix), so test that path in every shell you ship to.

The lab's `fatal` function is the pattern: run `cleanup`, reset the `EXIT` and signal traps, then `kill -s "$1" "$$"` so the parent sees a death by signal and not an exit status that only looks like one ([[Cleanup-Traps-and-Re-Raising-Signals]] has the measurements).
The `exit "$2"` after the `kill` (129 for `HUP`, 143 for `TERM`) is the fallback when the self-kill does not terminate immediately (such as PID 1, or zsh at top level while the signal stays blocked during its trap); when `HUP` arrives inside a shell function (`point`), `trap - HUP` in zsh reinstalls zsh's own `zhandler` rather than `SIG_DFL`, and as the trap unwinds the function `SIGHUP` is unblocked and `zhandler` calls `zexit(SIGHUP, ZEXIT_SIGNAL)`, exiting with status 1 in both native zsh and `zsh --emulate sh` (zsh 5.9 in both matrix images and zsh 5.9.2 on the macOS host, 2026-12).
Implementation notes, because interviewers ask "what does the shell actually do": bash saves the exit value in `trap_saved_exit_value`, runs the `EXIT` trap only if it is set, not ignored, and not already in progress, and marks it in progress before executing it (bash-5.3 trap.c, `run_exit_trap`); dash sets `trap[0]` to null before it evaluates the string, so the action is not run a second time by a nested exit (dash src/trap.c, `exitshell`).
`cleanup` is idempotent (it clears each variable after use) because the signal path and the `EXIT` path can both reach it.
There is a window between `mktemp` creating the directory and the assignment to `stage`, and between `mkdir` and `have_lock=1`, in which a signal leaks the object; the sweep under the next lock is what makes that harmless.

#### A dry run that is the real run minus the writes

The lab's dry run does not use a separate code path for the plan: the same functions run with a `dry` flag, the verbs change (`would copy`, `would link`, `would prune`), and the mutating calls are skipped.
It takes no lock and creates no directory, so lab test 7 can compare the destination before and after and require equality.
The measure of a dry run is whether it plans what the real run does, and the first draft of this lab failed that test: with `-k 1`, the real run pruned `releases/r1` after the flip, but the dry run still saw `current` pointing at `r1`, protected it, and printed no `would prune` line.
The fix names the post-flip state (`cur=$id` in a dry run) and the regression test now turns the dry-run output into the real run's lines with `sed` and requires equality (lab test 23).
The cost: a dry run without a lock can be stale by the time you run for real, so print the plan, do not store it, and let the real run recompute ([[Dry-Run-and-Apply]]).

#### Destructive steps

Prune is the only deleting step, and it is built to be hard to misuse: it walks `"$dest"/releases/*` (direct children only), skips symbolic links and non-directories, never removes `ID` or the release `current` names, uses `rm -rf -- "${d:?}"` so an empty variable aborts instead of expanding to `/`, and counts the new release even in a dry run.
Lab tests 5 and 6 cover the count and the "name sorts first" case, where an unprotected prune would delete the release just published and leave `current` dangling.
[[Safe-rm-and-Destructive-Operations]] has the guard catalogue.

#### Crash table

| Point (`SNAPSHOT_AT`) | State if killed with `SIGKILL` | What the next run does |
| --- | --- | --- |
| `locked` | lock directory with a pid file; nothing else | exits 75 until the operator clears the lock |
| `staged` | lock, empty `.stage.XXXXXX` | after the lock is cleared, sweep removes the stage, copies, publishes |
| `copied` | lock, full `.stage.XXXXXX`, `current` unchanged (lab test 17) | same as above; the old release stays live throughout |
| `released` | lock, complete `releases/ID`, `current` still old (lab test 18) | exits 75 until the lock is cleared, then prints `have releases/ID`, flips, ends in the clean-run tree |
| `flipped` | lock, `current` new, prune not run | exits 75 until the lock is cleared, then the "is current" branch exits 0; prune is retried by the next publish |

`SIGTERM` and `SIGHUP` at `copied` leave nothing at all (lab test 16), and a leaked `.current.PID` link from a kill in the flip is removed by the sweep (lab test 19).

## Numbers and limits

| Quantity | Value | Source |
| --- | --- | --- |
| Exit status range | 0 to 255 from `WEXITSTATUS`; a C `exit(n)` is `n` modulo 256; a shell may report more than 255 for a death by signal | POSIX.1-2024 XCU 2.8.2 |
| Reserved statuses | 126 not executable, 127 not found, above 128 death by signal | POSIX.1-2024 XCU 2.8.2 |
| `sysexits.h` range | 64 `EX_USAGE` to 78 `EX_CONFIG`, 15 names | FreeBSD `sysexits.h` (fetched 2026-11-29) |
| Lab exit statuses | 0, 64, 66, 73, 74, 75, and 128+N by signal | `snapshot.sh` header; lab tests 9 to 20 |
| `timeout(1)` statuses | 124 timed out, 125 `timeout` failed, 126 and 127 as the shell, 137 killed | timeout(1), as of 2026-11 |
| `flock(1)` conflict status | 1 by default, set with `-E`, range 0 to 255 | flock(1), as of 2026-11 |
| `getopts` return | 0 option found, 1 end of options, greater than 1 error | POSIX.1-2024 XCU `getopts` |
| `mktemp` name space, six `X` | 56800235584 (62 to the sixth) | FreeBSD `mktemp(1)`, as of 2026-11 |
| `mktemp` minimum template | 3 consecutive `X`; default `tmp.XXXXXXXXXX` | GNU `mktemp(1)`, as of 2026-11 |
| Statuses seen by the test harness | 129 after `SIGHUP` (1 in zsh when unwinding a function), 143 after `SIGTERM`, 137 after `SIGKILL` | lab tests 16 and 17, dash and zsh on macOS 27.3.0 and in the matrix images, 2026-12 |
| Lab size | `snapshot.sh` 287 lines, 23 bats tests, 5 injection points | `wc -l` and `bats --tap` on the lab, 2026-11-28 |
| GitLab restore after the 2017 incident | "over 18 hours"; about 300 GB removed from the primary | GitLab postmortem, 2017-02-10 |

## Portability

The lab asserts one behavior for every family except for zsh's `SIGHUP` exit status when unwinding a function in test 16; the rows below record what the matrix shows and the divergences that were measured in the shell matrix for the constructs this design uses.
The suite has run only under dash on macOS 27.3.0 (23 of 23 passing on 2026-11-28), and the script alone has run once under zsh 5.9.2 on the same host (2026-11-29); every other cell is a specification, a cited source, or the matrix result still to be read.

| Shell | Constructs this design relies on | Evidence |
| --- | --- | --- |
| POSIX sh | `getopts`, `trap` on `EXIT`, `HUP`, `TERM`, `kill -s NAME pid`, `mkdir`, `cp -R`, `rename()` through `mv` | POSIX.1-2024 XCU `getopts`, 2.15 `trap`, `kill`, `mkdir`, `cp` |
| macOS bash 3.2 | runs the script as `sh` in POSIX mode; can print a `Terminated` job notice when a script kills its own background job, so wrap such cleanup in `{ ...; } 2>/dev/null` | shell matrix; lab suite pending |
| bash 5.x | `EXIT` trap handling in `run_exit_trap`; `sh -c 'a; b'` execs the last command from 5.1 on | bash-5.3 trap.c; shell matrix |
| zsh native | no field splitting of unquoted expansions; the script switches to `emulate -R sh` first | shell matrix (splitting); the guard: one run of `zsh snapshot.sh`, zsh 5.9.2 on macOS, 2026-11-29 (lab suite pending) |
| zsh `--emulate sh` | splits like sh; `wait` may not return early for a trapped signal | shell matrix |
| dash | the lab ran all 23 tests here; no `$'...'` (the script avoids it); `exitshell` clears `trap[0]` before running it | lab run 2026-11-28; dash src/trap.c |
| ksh93 | death by signal is status 256+N to a parent shell, so test through the harness, which sees 128+N from the kernel; an interrupted `wait` returns 1, not a status above 128 | shell matrix; lab tests 16 and 17 assert the harness view |
| mksh | no `disown`; a kill between `fork` and `exec` is swallowed, so a lab that kills a child must wait until it has exec'd; Alpine's `cat` is a builtin, so name `/bin/cat` | shell matrix |
| yash | `<(cmd)` is process redirection, not substitution (the script does not use it); death by signal is status 384+N to a parent shell | shell matrix |
| posh | no `alias`; aborts on an empty `"$@"` under `set -u`; inherits `IFS` from the environment; `getopts` with a leading `:` still sets `opt` to `?` on a missing option-argument (the script checks `OPTARG` for `k` and `i`, avoids `"$@"` under `set -u`, and never splits unquoted) | shell matrix |
| BusyBox ash | needs `mktemp`, `mv -T`, and `readlink` in the same BusyBox build; `mv -T` renames onto a link to a directory | measured in the shell matrix (Alpine), as recorded in [[Idempotent-Scripts]]; lab suite pending |

| Utility | POSIX.1-2024 | GNU | BSD and macOS | BusyBox | uutils |
| --- | --- | --- | --- | --- | --- |
| `mktemp -d TEMPLATE` | no utility; C `mkdtemp()` only | yes, 3 or more `X` | yes, six `X` give 62 to the sixth names | yes, `-d`; TEMPLATE must end with `XXXXXX` (BusyBox `mktemp.c` usage) | yes, `-d`; TEMPLATE with `X` documented (uutils docs 0.13.0, as of 2026-11) |
| `mv` onto a link to a directory | moves into it (XCU `mv`) | `-T` (GNU coreutils `mv -T` on the macOS host, 2026-11-29) | `-h`; `-T` rejected on macOS 27.3.0 | `-T` | `-T` documented (uutils docs 0.13.0, as of 2026-11) |
| `cp -R -- SRC/. DST/` | `-R` into an existing directory copies the source directory's files (XCU `cp`) | yes | lab test 1 on macOS | `-R` documented; the `SRC/.` form not asserted | `-R` documented; the `SRC/.` form not asserted (uutils docs 0.13.0, as of 2026-11) |
| `flock` | not a utility | util-linux | not asserted | not asserted | none: `src/uu` has no `flock` directory (uutils/coreutils on GitHub, as of 2026-11) |
| `kill -s NAME PID` | yes | yes | yes (lab on macOS) | yes (BusyBox `kill.c` parses `-s SIG`) | yes (`-s <signal>` in uutils docs 0.13.0, as of 2026-11) |

The test harness also uses `find -maxdepth`, which is not in POSIX; it is test code, not part of the script's contract.

## Worked example

[lab](../labs/25-script-design-drills/) holds `snapshot.sh` and `script-design-drills.bats`.
The excerpts below are copied from the lab with unrelated lines removed; the output is from a real run of `dash snapshot.sh` on 2026-11-28.

The contract is the header comment (excerpt, other header lines omitted):

```sh
# Exit status: 0 published, already current, or dry run; 64 usage error; 66 SRC or DEST missing;
# 73 cannot create something under DEST (lock, staging directory, link); 74 copy or rename failed;
# 75 another run holds the lock; 128+N when killed by signal N.
# Usage: snapshot.sh [-n] [-k KEEP] [-i ID] SRC DEST
```

The cleanup and the re-raise (excerpt, comments omitted):

```sh
cleanup() {
  if [ -n "$stage" ] && [ -d "$stage" ]; then
    rm -rf -- "$stage"
  fi
  stage=
  if [ -n "$newlink" ]; then
    rm -f -- "$newlink"
  fi
  newlink=
  if [ "$have_lock" -eq 1 ]; then
    rm -rf -- "$lockdir"
  fi
  have_lock=0
}

fatal() {
  cleanup
  trap - EXIT
  trap - "$1"
  kill -s "$1" "$$"
  exit "$2"
}

trap cleanup EXIT
trap 'fatal HUP 129' HUP
trap 'fatal TERM 143' TERM
```

The commit sequence (excerpt of the staging branch, unrelated lines omitted):

```sh
  stage=$(mktemp -d "$dest/.stage.XXXXXX") || die 73 "cannot create a staging directory in $dest"
  point staged
  cp -R -- "$src/." "$stage/" || die 74 "copy failed: $src"
  chmod -- 755 "$stage" || die 74 "cannot set the mode of $stage"
  point copied
  mv -- "$stage" "$rel" || die 74 "cannot publish $rel"
  stage=
```

A session (dash, macOS, `W` stands for the scratch directory):

```text
$ snapshot.sh -i r1 W/src W/dest
copied releases/r1
current -> releases/r1
[exit 0]
$ snapshot.sh -i r1 W/src W/dest
ok releases/r1 is current
[exit 0]
$ snapshot.sh -n -i r2 -k 1 W/src W/dest
would copy releases/r2
would link current -> releases/r2
would prune releases/r1
[exit 0]
$ snapshot.sh -i r2 -k 1 W/src W/dest
copied releases/r2
current -> releases/r2
pruned releases/r1
[exit 0]
$ snapshot.sh -k 0 W/src W/dest
snapshot: KEEP must be at least 1: 0
$ snapshot.sh -i r3 W/src W/dest
snapshot: locked by pid 4242: W/dest/.lock (remove it only after checking that pid)
[exit 75]
```

The `-k 0` line is followed by the usage text on stderr and status 64 (lab test 9; the session piped that command through `head`).
After a run killed with `SIGKILL` at `copied`, `ls -A W/dest` showed `.lock`, `.stage.XXXXXX`, `current`, `releases`, and `current` still named `releases/r2`, the last published release, which is the crash invariant lab test 17 asserts.

What the lab proves, test by test: 1 and 2 (copy fidelity and release mode), 3 and 4 (idempotent and incremental publish), 5 and 6 (prune), 7, 8 and 23 (dry run), 9 to 11 (argument and input contract), 12 (hyphen operand), 13 and 14 (lock), 15 (failed copy), 16 (signals), 17 to 19 (`SIGKILL` and convergence), 20 and 21 (the flip), 22 (every shell family runs it).

## Pitfalls

> [!warning] The cleanup trap that deletes the winner's lock
> Trigger: `trap 'rm -rf "$LOCK"' EXIT` is installed before `mkdir "$LOCK"`, or runs even when `mkdir` failed.
> Symptom: the second run exits "locked" and, on its way out, removes the first run's lock, so a third run starts while the first is still working.
> Fix: record ownership only after a successful `mkdir` (`have_lock=1`) and have cleanup test it; lab test 13 asserts the held lock and its pid file survive the loser.
> BashFAQ/045 gives the `mkdir` pattern and its stale-lock limit.

> [!warning] `rm -rf "$VAR/"*` with an empty or wrong `VAR`
> Trigger: a variable computed from `$0`, `readlink`, or a config file is empty or points somewhere unintended, and the script does not stop.
> Symptom: in Valve's Steam for Linux bug 3671 (opened 2015-01-14), the reporter wrote that moving the Steam folder and starting Steam deleted "everything owned by my user recursively from the root directory", and a commenter quoted line 468 of `steam.sh` as `rm -rf "$STEAMROOT/"*`.
> Fix: `rm -rf -- "${d:?}"` aborts on an empty value, restrict deletion to direct children of a directory you created and named, never follow links, and refuse to run when the base path fails a check.
> Source: the GitHub issue and its comments; the line number is the commenter's reading, not Valve's statement.

> [!warning] The backup that fails in a place nobody reads
> Trigger: a scheduled job reports failure by `cron` mail, the mail path breaks, and nobody tests a restore.
> Symptom: GitLab's 2017-02-10 postmortem of the 2017-01-31 outage: the `pg_dump` backup ran on an application server and used PostgreSQL 9.2 binaries against a 9.6 database, so it terminated with an error, the S3 bucket was empty, and the failure notices were rejected by the receiver because DMARC was not enabled for the cron mail.
> Fix: make success loud and failure unmissable (a positive heartbeat checked by something that alerts on absence), exit non-zero with a distinct status, and test restores on a schedule; a design answer that stops at "log an error" misses this.

> [!warning] `mv new current` onto a link to a directory
> Trigger: `current` is a symbolic link to a directory and the script runs `mv -f new current` or `ln -sf releases/r2 current`.
> Symptom: exit status 0 and the old release still live; the new link was created inside the old release (lab test 21 asserts `releases/r1/new` exists and `current` still reads `releases/r1`).
> Fix: `mv -T` (GNU, BusyBox) or `mv -h` (BSD, macOS) after creating the new link next to `current`; die if neither works instead of unlinking first.

> [!warning] `--` after the first operand
> Trigger: `chmod 755 -- DIR`, `cp SRC -- DST`, or any utility invoked with `--` after an operand.
> Symptom: the `--` is treated as a file name; this lab's first run failed every publish with `chmod: --: No such file or directory` and status 74.
> Fix: `--` goes before the first operand: `chmod -- 755 DIR`.
> POSIX Guideline 10 says the first `--` that is not an option-argument ends the options (POSIX.1-2024 XBD 12.2).

> [!warning] A dry run that plans a different action
> Trigger: the plan computes a decision from the current state where the real run computes it from the state after an earlier step.
> Symptom: this lab's first dry run omitted `would prune releases/r1` because `current` still named `r1`; the real run pruned it.
> Fix: share one code path, name the post-step state explicitly, and keep a test that transforms the dry-run output into the real run's output and compares them (lab test 23).

> [!warning] A trap that cannot run while a foreground child runs
> Trigger: a long-running foreground command (`rsync`, `cp -R`, `make`) with traps for `TERM` set in the script.
> Symptom: `SIGTERM` from `systemd` or CI arrives, nothing happens until the child exits, and then the supervisor sends `SIGKILL`, which skips cleanup (POSIX.1-2024 XCU 2.12 states the deferral).
> Fix: run the child in the background and `wait` for it, kill it from the handler, and propagate to its process group where the child itself spawns children ([[Signal-Propagation-to-Children]], [[Graceful-Shutdown]]).

> [!warning] `%` in a crontab line
> Trigger: `0 * * * * backup.sh --stamp $(date +%F)` in a crontab.
> Symptom: the command is cut at the first unescaped `%`, and everything after it becomes standard input; the man7.org `crontab(5)` page states that "A "%" character in the command, unless escaped with a backslash (\), will be changed into newline characters, and all data after the first % will be sent to the command as standard input" (as of 2026-11; check the cron your hosts run).
> Fix: put the command in a script file and call that, or escape every `%`; see [[cron]] and [[Overlap-Prevention-and-Missed-Runs]].

> [!warning] `mkdir` failed, therefore the lock is held
> Trigger: treating every `mkdir` failure as contention.
> Symptom: a read-only or full file system, a missing parent, or a permission error is reported as "another run is active", and an operator waits for a process that does not exist.
> Fix: test `[ -d "$lockdir" ]` after the failure, and exit with different statuses (75 and 73 in the lab; lab test 14).

## Security and robustness

- Treat every operand and option-argument as hostile text: validate ids against an allowlist (`case $id in ''|.*|*[!A-Za-z0-9._-]*)`), put `--` before operands, and never build a path from an unchecked value.
- Create temporary objects with `mktemp`, not `$$` names: FreeBSD's `mktemp(1)` says pid-based names are "predictable and the race condition it creates is easy for an attacker to win", and recommends `mktemp` over a temporary directory made with a predictable name, which "still allows a simple denial of service attack".
- Do not trust `TMPDIR` blindly: FreeBSD's page says "Care should be taken to ensure that it is appropriate to use an environment variable potentially supplied by the user".
  The lab creates its staging directory under the destination you named, not under `TMPDIR`.
- Keep the lock and the staging directory inside a directory only the deploying user can write; BashFAQ/045 notes a stale lock "could be created by a user (either accidentally or maliciously)", and in a world-writable directory any local user can do it ([[Temporary-File-Attacks]]).
- Set permissions deliberately: `mktemp -d` is private, so publishing needs an explicit `chmod` (lab test 2), and the script should not rely on an inherited `umask`.
- Run as the least privileged user that owns `DEST`; a script that deletes directories should never need root, because that bounds an expansion bug to what one user owns (the Steam report: everything owned by the user, which already included a 3 TB backup drive mounted under `/media`).
- Pin the environment the script depends on: `LC_ALL=C` for ordering, an explicit `PATH` for privileged runs, and no use of `eval` on anything derived from input.
- Print untrusted values through `printf '%s'`, never as the format; the lab's `log` does.
  It still echoes a bad id or path verbatim, so a hostile name can carry terminal escapes ([[Terminal-Escape-Injection]], [[Hostile-Filenames]]).
- Fail loudly on the paths you did not test: every `case` has a default arm that either dies or is documented as a deliberate no-op (`*) ;;`), and `set -u` turns a typo in a variable name into an error.

## The principal's view

The decision is not which flags to use; it is whether this belongs in shell, and what has to be true for the answer to stay "yes".
Shell is the right tool when the task is gluing processes and files on one host, the data is lines and paths, and the failure model fits in a table like the crash table above.
It stops being the right tool when the data is structured (JSON, YAML, a protocol), when concurrency needs shared state beyond a lock, when retries need memory, or when the test suite needed to trust it is larger than the script; at that point a typed language with a real test harness is cheaper, and the contract you wrote (statuses, overlap policy, crash states) carries over unchanged, which is why the contract comes first ([[Migrating-Shell-to-Real-Languages]]).
The trade-off to name aloud: every property in this note costs lines (the lab script is 287 lines to publish a directory), so the principal's question is which properties the caller actually needs, and the honest answer for a throwaway script is "none of them, and I will say that in the header".
At organizational scale the answer becomes a template, a lint configuration, a test harness, and an ownership rule, not a lecture: see [[Golden-Paths-for-Automation]], [[Org-Shell-Standards-and-Lint-Rollout]], and [[Ownership-and-On-Call-for-Scripts]].
When a prompt says "backup" or "deploy", the staff-level move is to spend the first minutes on the part GitLab missed: how anyone would learn that it silently stopped working, and who restores from it on a schedule.

## Interview questions

> [!question] L5: Design a script that deploys a directory of files so that readers never see a half-copied release, and explain what a rerun does.
>
> > [!success]- Answer
> > Fix the contract first: `snapshot.sh [-n] [-k KEEP] [-i ID] SRC DEST`, results on stdout, diagnostics on stderr, status 0 for "the end state is correct", 64 for usage, 66 for missing input, 73 and 74 for failures to create or copy, 75 for a held lock.
> > Take a `mkdir` lock, copy into a `mktemp -d` directory on the same file system, `chmod` it, rename it to `releases/ID`, then replace the `current` link with `mv -T` or `mv -h` on a freshly created link.
> > A release directory exists only if it is complete, so a rerun with the same id skips the copy and finishes the flip, and a rerun after the flip prints "ok" and exits 0.
> > Readers resolve `current` per path lookup, so each lookup sees the old release or the new one, never a half-copied one; a reader that opens several files through `current` across the flip can still get one file from each release unless it resolves `current` once (`cd` into it or `readlink` it) and reads relative to that.
> >
> > Follow-up: A process started before the flip has `current/app` open and another has `current` as its working directory; what do they see?

> [!question] L5: Predict the output.
>
> ```sh
> mkdir -p d/r1 d/r2
> ln -s r1 d/cur
> ln -s r2 d/new
> mv -f d/new d/cur
> ls d/r1
> readlink d/cur
> ```
>
> > [!success]- Answer
> > It prints `new` and then `r1`.
> > `d/cur` is a link that resolves to a directory, so `mv` takes its second form (move into the directory; POSIX.1-2024 XCU `mv` counts "a symbolic link referring to an existing directory") and the link `new` lands inside `d/r1`; `cur` still names `r1`.
> > Lab test 21 asserts exactly this with the lab's `mv`, and the cure is `mv -T` (GNU, BusyBox) or `mv -h` (BSD, macOS) (see Pitfalls).
> >
> > Follow-up: How do you tell, inside a portable script, which of the two flags the local `mv` accepts, and what do you do when neither works?

> [!question] L5: A backup script runs from `cron` every hour and sometimes takes 90 minutes; what happens, and what do you change?
>
> > [!success]- Answer
> > `cron` starts a new instance on schedule whether or not the last one finished, so two runs write the same files and the second can read a half-written snapshot.
> > Take a non-blocking lock at the top: `flock -n` where util-linux is available, `mkdir` where it is not; on contention log which pid holds it and exit 75 so monitoring can tell "skipped" from "failed".
> > Decide the policy (skip, queue, or kill the old run) and write it down, and alert when N consecutive runs are skipped, because a job that never completes looks identical to a job that is healthy and busy.
> >
> > Follow-up: The holder was killed with `SIGKILL` and the lock is a directory; what does your script do, and why does it not break the lock itself?

> [!question] L6: Debug this script.
>
> ```sh
> #!/bin/bash
> BUILD=$(readlink -f "$1")
> cd "$BUILD"
> make
> rm -rf "$BUILD/"*
> cp -r out/* "$DEPLOY/"
> ```
>
> > [!success]- Answer
> > If `$1` is missing or `readlink` fails, `BUILD` is empty and `rm -rf "$BUILD/"*` becomes `rm -rf /*`, the shape of the Steam bug (GitHub issue 3671).
> > There is no `|| exit` after `cd`, so `make` and the relative `cp -r out/*` can run in the wrong directory, and nothing checks `make`, so a failed build still runs the delete and the copy.
> > The order is wrong even on success: `rm -rf "$BUILD/"*` deletes `out` itself before `cp` reads it, so a good build publishes nothing.
> > `cp -r out/*` skips dotfiles and, when `out` is empty or gone, passes the literal `out/*` and fails (a leading `-` is not a risk here, because every expansion starts with `out/`), and `$DEPLOY` is never checked, so an unset value copies into `/`.
> > Fix: `: "${1:?usage: build DIR}"`, `cd -- "$BUILD" || exit 66`, clean with `rm -rf -- "${BUILD:?}/out"` before `make` if a clean build is required, `make || exit 74`, check `: "${DEPLOY:?}"`, and publish `out/.` with the stage-and-rename sequence instead of `cp` into a live directory.
> >
> > Follow-up: Would `set -euo pipefail` have fixed it, and what would it still miss?

> [!question] L6: Your script gets `SIGTERM` from `systemd` while it is blocked in a ten-minute foreground child; when does your `trap` run, and what do you change?
>
> > [!success]- Answer
> > Not until the child exits: POSIX says a trap for a signal received while the shell waits for a foreground utility is not executed until the utility completes (POSIX.1-2024 XCU 2.12), and a supervisor's stop timeout then escalates to `SIGKILL`.
> > Run the child with `&` and block in `wait "$!"`, which POSIX says returns immediately with a status above 128 when a trapped signal arrives, then kill the child (and its process group if it forks) in the handler, clean up, and re-raise.
> > Test the path in every shell you ship to, because zsh 5.9 does not always return early from `wait` for a trapped signal and ksh93's interrupted `wait` returns 1 rather than a status above 128 (both measured in the shell matrix).
> >
> > Follow-up: Why does `fatal` reset the traps and call `kill -s "$1" "$$"` instead of `exit 143`?

> [!question] L6: Why trap `HUP` and `TERM` explicitly when you already trap `EXIT`?
>
> > [!success]- Answer
> > POSIX says `EXIT` occurs when the shell exits normally and only "may" occur when the shell is terminated by a signal with default action, so a design that depends on it is depending on an implementation choice (POSIX.1-2024 XCU 2.15, `trap`).
> > An explicit handler runs `cleanup` and then restores the default action and sends the same signal to itself, so the parent's `waitpid()` reports death by signal, and a supervisor or loop above the script can tell "interrupted" from "failed".
> > `cleanup` is idempotent because both the signal path and the `EXIT` path can reach it, and `SIGKILL` cannot be caught at all, which is why the next run sweeps leftovers.
> >
> > Follow-up: What does a `( ... )` subshell inherit of your traps, and why does that matter for a pipeline stage?

> [!question] L6: How do you make a dry run trustworthy?
>
> > [!success]- Answer
> > Make it the same code path as the real run with the writes skipped, take no lock and create nothing, and test it by comparing the destination before and after (lab test 7).
> > Then test the other direction: turn the plan's lines into the real run's lines and require equality (lab test 23), because the lab's first dry run omitted a `would prune` line when it computed protection from the pre-flip state.
> > State plainly that a plan without a lock can be stale by the time you apply it, and recompute on apply rather than replaying a stored plan.
> >
> > Follow-up: What would you change if the plan had to be reviewed by a human and applied hours later?

> [!question] L6: What exit statuses does this script return, and who is the contract for?
>
> > [!success]- Answer
> > The contract is for the caller that branches on the status: `cron` wrappers, CI steps, and supervisors; 0 means the end state is correct, whether or not anything changed.
> > The lab uses 64 usage, 66 missing input, 73 cannot create output, 74 copy or rename failed, 75 held lock, and 128+N for death by signal, borrowed from `sysexits.h` but chosen by failure class: retryable (75) versus permanent (the rest).
> > Keep statuses inside 1 to 125 away from the shell's own 126 and 127 (POSIX.1-2024 XCU 2.8.2) and document every one in the header and in a test.
> >
> > Follow-up: FreeBSD marks `sysexits(3)` deprecated; why still borrow from it, and when would you not?

> [!question] L7+: A teammate sends a 400-line backup script that starts with `set -euo pipefail`; what do you ask for before you read the code?
>
> > [!success]- Answer
> > Ask for the contract and the operating model, not the style: who is paged when it does not run, how a run is proven to have happened, when the last restore was tested, and what a second concurrent run does.
> > The strict-mode line answers none of those, and its blind spots are well documented (BashFAQ/105: `-e` is ignored in conditions, in all but the last command of an AND-OR list, and inside command substitutions in word expansion).
> > Then read for the properties in the crash table: which line leaves a partial artifact, what the next run does about it, and whether the dump's own exit status is checked through the pipeline.
> > GitLab's 2017 postmortem is the case for starting with monitoring and restore tests: the dump failed for a version mismatch, the notice never arrived, and the bucket was empty when needed.
> >
> > Follow-up: What would make you rewrite it in another language rather than fix it?

> [!question] L7+: When do you refuse to write this in shell, and what do you hand the next person?
>
> > [!success]- Answer
> > Refuse when the data is structured, when many writers need coordination beyond one lock, when retries need state, when the test harness would outweigh the script, or when the script must run where the primitives differ (no `flock`, no `mv -T` or `-h`, no `mktemp`).
> > Hand over the contract regardless: the statuses, the overlap policy, the crash table, and the tests that prove each row, because those carry over to any language and are what a rewrite must preserve.
> > Keep shell where it is the cheapest correct glue, and standardize it with a template, lint, and a test harness rather than with a style guide alone ([[Golden-Paths-for-Automation]]).
> >
> > Follow-up: How do you decide, with data, which of 300 existing scripts to migrate first?

> [!question] L7+: Compare `mkdir`, a pid file, and `flock` for the lock, including what happens after a reboot.
>
> > [!success]- Answer
> > `mkdir` is atomic and portable but leaves a name behind after `SIGKILL` or a crash, so it needs a stale-lock policy, and whether it survives a reboot depends on where the directory lives.
> > A pid file alone has the check-then-create race and pid reuse; it is a diagnostic, not a lock, which is why the lab writes the pid into the `mkdir` lock only to name the holder.
> > `flock(1)` ties the lock to an open file description, so the kernel releases it when the holder dies and there is no stale lock to reason about, but it is util-linux, absent from POSIX, and a lock on a network file system has the semantics of that file system ([[Locking-and-Stale-Locks]]).
> > Choose `flock` where you control the platform and `mkdir` where you must run on anything, and write the stale-lock procedure either way.
> >
> > Follow-up: A child you started inherits the lock's file descriptor and outlives you; what happens to the lock?

## Related

Prerequisites: [[LeetCode-Shell-Problems]]

Next: [[Unix-Systems-Questions]]

See also: [[Debug-This-Script-Drills]], [[Predict-the-Output-Drills]], [[Staff-Bar-for-Shell-and-Unix]], [[Exit-Code-Contracts]], [[Locking-and-Stale-Locks]], [[Atomic-Writes]], [[Idempotent-Scripts]], [[Dry-Run-and-Apply]], [[Cleanup-Traps-and-Re-Raising-Signals]], [[Argument-Parsing-and-CLI-Design]], [[Error-Handling-Patterns]], [[Unofficial-Strict-Mode-Critique]], [[Safe-rm-and-Destructive-Operations]], [[The-getopts-Builtin]], [[Traps-and-EXIT]], [[install-and-Atomic-Deployment]], [[Overlap-Prevention-and-Missed-Runs]], [[Graceful-Shutdown]], [[Migrating-Shell-to-Real-Languages]]

## Further reading

- [POSIX.1-2024 XCU 2 Shell Command Language](https://pubs.opengroup.org/onlinepubs/9799919799/utilities/V3_chap02.html): sections 2.8 (errors and exit status), 2.12 (signals), and 2.15 (`set`, `trap`) define the contract this note builds on.
- [POSIX.1-2024 `getopts`](https://pubs.opengroup.org/onlinepubs/9799919799/utilities/getopts.html): the exact `OPTIND` and `OPTARG` rules, including the leading-colon mode.
- [POSIX.1-2024 XBD 12 Utility Conventions](https://pubs.opengroup.org/onlinepubs/9799919799/basedefs/V1_chap12.html): the 14 Utility Syntax Guidelines, including `--` handling.
- [POSIX.1-2024 `mkdtemp`](https://pubs.opengroup.org/onlinepubs/9799919799/functions/mkdtemp.html): the standard form of the staging directory and its `S_IRWXU` mode.
- [Linux `rename(2)`](https://man7.org/linux/man-pages/man2/rename.2.html): the atomic replace guarantee and the empty-directory rule behind the symlink flip.
- [`flock(1)`](https://man7.org/linux/man-pages/man1/flock.1.html): `-n`, `-w`, and `-E` for a kernel-released lock.
- [FreeBSD `sysexits.h`](https://cgit.freebsd.org/src/plain/include/sysexits.h) and [`sysexits(3)`](https://man.freebsd.org/cgi/man.cgi?query=sysexits&sektion=3&format=ascii): the 64 to 78 vocabulary and why its own maintainers discourage it.
- [FreeBSD `mktemp(1)`](https://man.freebsd.org/cgi/man.cgi?query=mktemp&sektion=1&format=ascii) and [GNU `mktemp(1)`](https://man7.org/linux/man-pages/man1/mktemp.1.html): the template rules and the reason predictable names lose.
- [BashFAQ/105](https://mywiki.wooledge.org/BashFAQ/105) and [BashFAQ/045](https://mywiki.wooledge.org/BashFAQ/045): the maintainers' catalogue of `set -e` surprises and the `mkdir` lock pattern.
- [GitLab: Postmortem of database outage of January 31](https://about.gitlab.com/blog/2017/02/10/postmortem-of-database-outage-of-january-31/): a backup that failed silently, with the root-cause chain.
- [Steam for Linux issue 3671](https://github.com/ValveSoftware/steam-for-linux/issues/3671): the report and discussion of the script that deleted user files.
- [`crontab(5)`](https://man7.org/linux/man-pages/man5/crontab.5.html): the `%` rule and what `cron` hands to the shell.
