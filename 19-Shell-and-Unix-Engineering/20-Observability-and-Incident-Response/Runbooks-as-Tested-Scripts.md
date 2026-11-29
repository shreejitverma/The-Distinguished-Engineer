---
type: playbook
track: [sde, distinguished, low-latency]
level:
status: solid
last_reviewed:
sources:
  - "https://pubs.opengroup.org/onlinepubs/9799919799/utilities/V3_chap02.html"
  - "https://pubs.opengroup.org/onlinepubs/9799919799/utilities/mkdir.html"
  - "https://man7.org/linux/man-pages/man2/kill.2.html"
  - "https://man7.org/linux/man-pages/man2/mkdir.2.html"
  - "https://man7.org/linux/man-pages/man1/flock.1.html"
  - "https://man7.org/linux/man-pages/man1/timeout.1.html"
  - "https://raw.githubusercontent.com/torvalds/linux/master/Documentation/core-api/irq/irq-affinity.rst"
  - "https://raw.githubusercontent.com/torvalds/linux/master/Documentation/ABI/testing/sysfs-devices-system-cpu"
  - "https://raw.githubusercontent.com/torvalds/linux/master/Documentation/admin-guide/kernel-parameters.txt"
  - "https://bats-core.readthedocs.io/en/stable/writing-tests.html"
  - "https://bats-core.readthedocs.io/en/stable/gotchas.html"
  - "https://sre.google/sre-book/effective-troubleshooting/"
  - "https://blog.danslimmon.com/2019/07/15/do-nothing-scripting-the-key-to-gradual-automation/"
  - "https://aws.amazon.com/message/41926/"
  - "https://about.gitlab.com/blog/postmortem-of-database-outage-of-january-31/"
  - "https://www.sec.gov/files/litigation/admin/2013/34-70694.pdf"
  - "https://github.com/ValveSoftware/steam-for-linux/issues/3671"
  - "https://man7.org/linux/man-pages/man2/flock.2.html"
  - "https://pubs.opengroup.org/onlinepubs/9799919799/utilities/awk.html"
  - "https://raw.githubusercontent.com/mirror/busybox/master/shell/Config.src"
---

# Runbooks as Tested Scripts

> [!summary] Claim
> A runbook that is a script with a read-only `check` mode, a `plan` that shares its code path with `apply`, a blast-radius cap, a write-ahead undo journal and a read-back verification can be driven by a test suite through two seams (directory roots and `PATH`), which turns "the wiki page is probably still right" into a claim that fails a build when it stops being true.

Part of [Observability and Incident Response](README.md) in [Shell and Unix Engineering](../README.md).

Primary sources were fetched on 2026-11-28 and 2026-11-29; kernel documentation is Linux master as fetched, so a path or flag name is a pointer and not a stable interface (as of 2026-11).
Lab status: the lab ran once, on macOS 27.3 under `/bin/sh` (bash 3.2.57 in POSIX mode), where 46 of 46 tests passed (the same 46 of 46 on an independent re-run the same day); the Linux, BusyBox, mksh, yash, posh and ksh93u+m columns below rest on cited sources and on the shell matrix, not on a run here.
No Linux host was available: every `/sys` and `/proc` file the lab reads is a fixture the tests build in a temporary directory, so the lab proves the runbook's logic and not the kernel's behavior.

## TL;DR
- Mechanism: the runbook is an executable with named modes (`check`, `plan`, `apply`, `rollback`), every external dependency is reached through an overridable directory root or a name resolved by `PATH`, and a bats suite replaces those with fixtures and stubs.
- Rule: the read-only observation code is shared by `check`, `plan` and `apply`, `apply` is the only mode that writes, and it writes an undo record before each change and reads each result back.
- Trap: a fixture is not the system; the same suite that proves your logic cannot tell you whether the real kernel accepts the write, so the runbook must verify by reading back and you must run `check` on real hosts.
- Portability fact: the POSIX shell gives you `trap`, `mkdir` as an atomic lock, and `set -u`, but not `flock` (absent from the macOS base system, measured) or a portable way to turn a date into a day count, so the lab does its own calendar arithmetic in awk.
- When not to use it: when the procedure needs structured data, HTTP APIs, concurrency or more than a few hundred lines of glue, write it in a language with real types and tests; and never script a step whose only safe form is a human decision.

## Mental model

```mermaid
flowchart LR
  A["operator or alert<br/>starts the runbook"] --> B["check<br/>read only, exit 0 or 1"]
  B -->|drift| C["plan<br/>same observe code, no writes"]
  C --> D["apply --yes<br/>lock, cap, journal first"]
  D --> E["verify<br/>read the value back"]
  E -->|match| F["RESULT line<br/>and exit code"]
  E -->|mismatch| G["exit 4<br/>journal kept, lock released"]
  D --> H["undo journal"]
  H --> I["rollback<br/>first value per target wins"]
  T["bats test<br/>fixture roots and PATH stubs"] -.-> B
  T -.-> D
  T -.-> I
```

The operator or an alert starts with `check`, which reads the world through the shared observe code and answers with an exit status only; a drift verdict leads to `plan`, which runs the same code and prints the writes it would make, so what you review is what `apply` will do.
`apply` takes a lock, refuses a plan larger than the cap, appends each target's old value to the journal before it writes, then reads the value back; a mismatch ends in exit 4 with the journal intact, and the journal is what `rollback` replays.
The dotted arrows are the test harness: it points the runbook's roots at temporary fixture directories and puts stub programs ahead of the real ones on `PATH`, so every box in the diagram can be driven to every exit code without touching a real machine.

## How it works

### Why a script, and what "tested" can and cannot mean
A wiki runbook is a procedure that a tired human executes against a system that changes under it; it fails silently, because nothing runs it until the incident.
The Google SRE book's troubleshooting chapter describes the target state: the bug that the alerting system files for the on-call already links "to the playbook entry for this alert" (`sre.google/sre-book/effective-troubleshooting`, the Shakespeare example).
Dan Slimmon's "do-nothing scripting" is the adoption path that works when nobody has time: encode the procedure as a script in which each step is a function and the function only prints the instruction and waits for Enter; then replace one step at a time with real code (blog.danslimmon.com, 2019-07-15).
The destination is the lab's shape: the same steps, now executable, with a read-only mode so that the procedure can be exercised in peacetime.

"Tested" here has four layers, from cheap to expensive.
- Static: the file parses (`sh -n`, which POSIX defines as `set -n`, "read commands but does not execute them" (POSIX.1-2024 XCU 2.15, `set`)), passes ShellCheck, is executable, and carries an owner and a last-tested date; the lab's `rbaudit.sh` checks all of that without executing anything.
- Unit: the logic runs against fixture directories and stub programs; this is where the lab's 46 tests live.
- Canary: `check` runs on real hosts on a schedule, read only, and reports drift; this is the only layer that sees the real kernel.
- Rehearsal: a game day runs `apply` in a staging cell with a human watching; nothing in a repository replaces it.

A passing unit suite proves that the script does what its author believed; it does not prove the author's belief about the system.
The runbook below is built so that its beliefs are checked at run time (`check`, read-back verification) and so that its unit suite cannot be fooled into silence.

### The worked domain: keeping IRQs off isolated CPUs
The prerequisite note, [[isolcpus-and-IRQ-Affinity]], owns the mechanism; this note needs only three facts from the kernel sources.
- `/sys/devices/system/cpu/isolated` is "(RO) the list of CPUs that are isolated and don't participate in load balancing", set by the `isolcpus=` boot parameter (kernel ABI file `sysfs-devices-system-cpu`, entry dated Apr 2015).
- `/proc/irq/N/smp_affinity_list` is a CPU list of the CPUs permitted for IRQ `N`; "It's not allowed to turn off all CPUs, and if an IRQ controller does not support IRQ affinity then the value will not change from the default of all CPUs" (`irq-affinity.rst`).
- The default `isolcpus` flag is `domain`, which isolates from scheduler balancing and says nothing about interrupts; the `managed_irq` flag exists for managed interrupts, whose affinity "is handled by the kernel and cannot be changed via the /proc/irq/* interfaces" (`kernel-parameters.txt`, `isolcpus=`).

So a host can boot with `isolcpus=2-3` and still take device interrupts on CPUs 2 and 3; moving them is a runtime procedure, which is exactly the kind that lives in a wiki.
The procedure is: read the isolated list, read each IRQ's affinity list, and for each IRQ that intersects the isolated set write back the affinity minus the isolated CPUs, or the housekeeping CPUs (online minus isolated) when nothing is left.
Two limits are visible already: the write can be accepted and still not stick (the second sentence above), and managed interrupts cannot be moved this way at all, so the runbook must read back and a real host will show IRQs it cannot fix.
The lab's `irqpin.sh` implements the procedure; `cpulist.sh` does the CPU-list set algebra it needs in awk.

### The CPU-list algebra
`cpulist.sh` expands a list such as `0-3,8` into a set, applies `and` or `sub`, and renders the result with ranges merged and sorted; `norm` and `count` complete the set.
The parser accepts only a number or a `lo-hi` range per comma-separated item, ignores blanks and empty items, and rejects a reversed range or anything else with exit 2, so the runbook can treat a non-zero status as "the kernel file was not a CPU list" and stop at a precondition instead of computing on garbage.
The result of an empty set is an empty line with status 0, which the runbook tests with `-z`; the empty set is how it detects an IRQ with no CPU left once the isolated ones are removed.
The same awk program runs unchanged under every awk the lab can find; the awk-loop test runs it under the one true awk 20200816 and gawk here, and the matrix adds mawk and BusyBox awk.
CPU lists on a large machine run to thousands of CPUs; the set is an associative array keyed by CPU number, and a test runs `count 0-1023` to show a range of that size expands correctly (1024).

### Seam 1: directory roots
The script never hard-codes `/sys` or `/proc`; it reads `RB_SYS`, `RB_PROC` and `RB_STATE` and defaults them to the real paths.
A test sets them to directories under `$BATS_TEST_TMPDIR`, builds the exact file shapes the script reads, and compares the files afterwards.
The cost is one line of defaults per root; the benefit is that every mode can be run as an unprivileged user in a few milliseconds, with no risk to the machine.
The limit is the one stated above: a regular file accepts any write, the real `/proc` file does not.

### Seam 2: command lookup through `PATH`
The runbook calls `logger` to leave an audit line.
POSIX resolves a command name without a slash in a fixed order: special built-ins, then functions, then intrinsic utilities, then a `PATH` search (POSIX.1-2024 XCU 2.9.1.4, Command Search and Execution).
`logger` is none of the first three, so the script finds whatever `logger` comes first on `PATH`, and a test that prepends a directory containing a stub named `logger` replaces it for the script and for nothing else.
Functions would be searched before `PATH`, but a function defined in a test is not inherited by a script started as a separate process, so the `PATH` stub is the seam that works across the process boundary.
A stub can record its arguments, which proves that `check` and `plan` never reach the audit step (the lab asserts an empty log), and it can misbehave on purpose: one stub signals its parent and exits, another rewrites a file, and both are used below to reach error paths that no real run reproduces on demand.

### The mode contract
`check` is a verdict: exit 0 when no IRQ may run on an isolated CPU, 1 when some may, and the drift lines on stdout.
`plan` prints the identical lines and exits 0 whenever the preconditions hold, so a human or a pipeline can read the plan without a non-zero status looking like a failure.
`apply` is the only writer; it needs `--yes` unless there is nothing to do, so a pasted command cannot change anything by accident, and a plan with no drift succeeds without it.
`rollback` restores the journal.
Every run that reaches the `end` function finishes with one machine-readable line, `RESULT mode=M drift=N changed=N status=S`, printed by the same function that sets the exit status, so the line and the status cannot disagree; a run cut short by a signal prints the interruption line and no `RESULT` line, and a test asserts that.
Exit codes are small and documented in the script header: 0 ok, 1 drift, 2 usage, 3 precondition, 4 write or verify failure, 5 blast radius, 6 lock, with 129, 130 and 143 for HUP, INT and TERM.
They stay clear of 124 to 127 and 137, which `timeout(1)` and the shell use (`timeout` documents 124 for a timeout, 125, 126, 127 and 137; POSIX gives 126 and 127 for "found but not executable" and "not found", POSIX.1-2024 XCU 2.8.2).

### One observation, three modes
The observe section reads the two CPU lists, refuses to continue on a bad or empty precondition (exit 3), then walks `RB_PROC/irq/[0-9]*` and builds the plan as a newline-separated variable; all three modes run this section, and only `apply` goes on to consume the variable.
The plan is held in a variable and consumed through a here-document, not a pipe, because each command of a multi-command pipeline is in a subshell environment unless the implementation extends that, so a loop fed by a pipe can lose its counters (POSIX.1-2024 XCU 2.13, Shell Execution Environment).
Excerpt of the lab (`irqpin.sh` lines 165 to 181, byte-identical):

```sh
plan=
total=0
for d in "$RB_PROC"/irq/[0-9]*; do
  [ -f "$d/smp_affinity_list" ] || continue
  irq=${d##*/}
  aff=$(cat "$d/smp_affinity_list") || continue
  total=$((total + 1))
  hit=$("$CPULIST" and "$aff" "$iso") || continue
  [ -n "$hit" ] || continue
  new=$("$CPULIST" sub "$aff" "$iso") || continue
  [ -n "$new" ] || new=$house
  plan="$plan$irq $aff $new
"
  drift=$((drift + 1))
  echo "irq $irq: $aff -> $new"
done
echo "irqs=$total"
```

A test captures the `irq N:` lines from `plan` and from `apply --yes` and asserts they are equal; the property holds by construction, and the test keeps it that way when someone later "optimizes" `apply`.
It compares the printed lines, so it pins what `apply` announces and not what it acts on; the file-state assertions in the apply test cover the action.
Listing order is the glob's: `irq/[0-9]*` expands in collation order, so IRQ 100 sorts before IRQ 24 under a lexical order; the fixture uses same-width numbers and the plan order is a presentation detail, not a contract.

### The lock: `mkdir` and a pid file
`mkdir(2)` fails with `EEXIST` when the path exists (Linux man-pages, `mkdir(2)`), so a second `mkdir lock` fails while the first directory exists, and the check and the creation are the same operation (POSIX.1-2024 XSH 2.9.7 lists the functions it makes atomic with respect to each other for threads and does not list `mkdir()`, so no cited text promises that exactly one of several simultaneous callers wins; in a probe on macOS 27.3, 300 rounds of 8 concurrent `mkdir` calls on one path each had exactly one winner, which is evidence and not a guarantee); the `if [ ! -d lock ]; then mkdir lock` form is a race (interview question 4).
The winner writes its pid into `lock/pid`; a loser reads it and asks `kill -0 PID`, which per `kill(2)` sends no signal but performs "existence and permission checks".
A live holder gives exit 6 with `lock-held`; a dead holder gives exit 6 with `lock-stale` and an instruction to a human, because a runbook that steals a lock automatically converts a crashed run's half-finished state into a second concurrent run.
`flock(1)` is the better lock where it exists, because its lock belongs to an open file description and "is released either by an explicit LOCK_UN operation on any of these duplicate file descriptors, or when all such file descriptors have been closed" (`flock(2)`, man7.org), so it does not outlive a crashed holder unless a surviving child still holds a duplicate of the descriptor; it is not in the macOS base system (`command -v flock` found nothing under `PATH=/usr/bin:/bin:/usr/sbin:/sbin`, measured on macOS 27.3), and its man page warns that some filesystems, NFS and CIFS among them, have limited `flock` support.
The lab's runbook is shared between Linux and macOS laptops, so it takes the directory lock; the sibling [[Locking-and-Stale-Locks]] covers the trade-off in depth.
Excerpt (`irqpin.sh` lines 85 to 102, byte-identical):

```sh
acquire() {
  mkdir -p "$RB_STATE" || {
    err "cannot create $RB_STATE"
    end 4 state-dir
  }
  if mkdir "$RB_STATE/lock" 2>/dev/null; then
    locked=1
    printf '%s\n' "$$" >"$RB_STATE/lock/pid"
    return 0
  fi
  holder=$(cat "$RB_STATE/lock/pid" 2>/dev/null) || holder=
  if [ -n "$holder" ] && kill -0 "$holder" 2>/dev/null; then
    err "lock held by pid $holder"
    end 6 lock-held
  fi
  err "stale lock (holder ${holder:-unknown} is gone); inspect it, then rmdir $RB_STATE/lock"
  end 6 lock-stale
}
```

### Cleanup: `EXIT` is not enough
The lock is released by `cleanup`, which is registered on `EXIT` and, through the traps for `TERM`, `INT` and `HUP`, reached on signals.
POSIX says the `EXIT` condition "shall occur when the shell terminates normally (exits), and may occur when the shell terminates abnormally as a result of delivery of a signal (other than SIGKILL) whose trap action is the default" (XCU 2.15, `trap`).
"May" is the operative word: a shell is allowed to die on `SIGTERM` without running its `EXIT` trap, so the script traps each signal and turns it into an `exit`, which runs the `EXIT` trap normally.
`SIGKILL` cannot be trapped, which is why the stale-lock path exists at all.
Excerpt (`irqpin.sh` lines 33 to 44, byte-identical):

```sh
# shellcheck disable=SC2329 # invoked by the EXIT trap
cleanup() {
  if [ "$locked" -eq 1 ]; then
    rm -f "$RB_STATE/lock/pid"
    rmdir "$RB_STATE/lock"
    locked=0
  fi
}
trap cleanup EXIT
trap 'echo "irqpin: interrupted by TERM"; exit 143' TERM
trap 'echo "irqpin: interrupted by INT"; exit 130' INT
trap 'echo "irqpin: interrupted by HUP"; exit 129' HUP
```

A trap does not run the instant the signal arrives.
POSIX 2.12: "When a signal for which a trap has been set is received while the shell is waiting for the completion of a utility executing a foreground command, the trap associated with that signal shall not be executed until after the foreground command has completed."
A runbook step that runs `rsync` or `tar` in the foreground therefore ignores `TERM` until the child exits; the fix, also from 2.12, is to run the long command in the background and `wait` for it, because a trapped signal makes `wait` "return immediately with an exit status >128, immediately after which the trap associated with that signal shall be taken".
`wait` has its own cross-shell hazards (pitfall below), so the lab tests the deferral without any timing.
The `TERM` test replaces `logger` with a stub that appends to a log, runs `kill -TERM "$PPID"` (the parent is the runbook shell) and exits; the runbook finishes the foreground stub, runs the trap, prints the interruption line and exits 143, with no `sleep` and nothing to race.
A one-line probe of the same rule (`trap "echo trap-ran; exit 143" TERM; sh -c "kill -TERM \$PPID; echo child-done"; echo after-child`) ran on seven shell invocations on this macOS host: `/bin/sh` (bash 3.2.57 in POSIX mode), `/bin/bash` (3.2.57), bash 5.3 (5.3.15 in the first run, 5.3.20 in a re-run), dash, zsh 5.9.2 native, zsh `--emulate sh`, and ksh93u+ 2012-08-01.
Every one printed `child-done` and then `trap-ran`, never `after-child`, and in a re-run that read every status all seven exited 143.
The exit status 143 is an `exit` value; the parent does not see a process killed by a signal.
Re-raising the signal after cleanup so that the parent sees the true cause is the better form for a library, and [[Cleanup-Traps-and-Re-Raising-Signals]] owns it; a runbook driven by a human or a scheduler that only reads the `RESULT` line and the status does not need it.

### Why `set -u` and no `set -e`
`set -u` is on: an expansion of an unset parameter other than `@` and `*` writes a diagnostic and fails the expansion (POSIX.1-2024 XCU 2.15, `set`, option `-u`); POSIX deliberately exempts `$@` and `$*` because treating them as errors "reduces the value of -u for its intended purpose of finding spelling mistakes in variable names", and the shell matrix found posh 0.14.1 aborting on an empty `"$@"` anyway, so the lab passes `"$@"` nowhere under `set -u` without a `${1+"$@"}` guard.
`set -e` is off, on purpose.
POSIX lists what `-e` ignores: the compound list after `while`, `until`, `if` or `elif`, a pipeline beginning with `!`, and "any command of an AND-OR list other than the last"; it also says that if the status of a compound command other than a subshell command came from a failure that `-e` was ignoring, `-e` does not apply to the compound command; and the failure of a command inside command substitution or a non-last pipeline stage "shall not cause the shell to exit".
A runbook is full of `if`, `||` and `$(...)`, so under `-e` the script's safety would depend on which syntactic position each failing command happens to be in, and a later edit that wraps a call in an `if` silently turns the check off.
The lab spells every failure out as `|| end CODE STATUS`, so each error path has a status name that a test can assert; [[errexit-Semantics-and-Exceptions]] and [[Unofficial-Strict-Mode-Critique]] go through the exceptions.

### Journal first, then write, then read back
Excerpt of the act section (`irqpin.sh` lines 207 to 226, byte-identical):

```sh
while read -r irq old new; do
  [ -n "$irq" ] || continue
  # Write-ahead journal: the undo record exists before the change does.
  printf '%s %s %s\n' "$irq" "$old" "$new" >>"$RB_STATE/undo" || end 4 journal-write
  write_irq "$irq" "$new" || {
    err "cannot write irq $irq"
    end 4 write-failed
  }
  logger -t irqpin "irq $irq $old -> $new" 2>/dev/null || :
  got=$(cat "$RB_PROC/irq/$irq/smp_affinity_list") || got=
  if [ "$got" != "$new" ]; then
    err "irq $irq reads '$got' after the write, wanted '$new'"
    end 4 verify-failed
  fi
  echo "applied irq $irq"
  changed=$((changed + 1))
done <<EOF
$plan
EOF
end 0 applied
```

Four decisions are in those lines.
- The journal line is appended before the write, so a crash between the two leaves an undo record for a change that did not happen, which is harmless, and never the reverse.
- The audit call is `logger ... || :`, because losing an audit line must not abort the change; the cost is that a broken `logger` is silent.
- The value is read back after the audit call, from the file, and compared with what was written; the same read-back is what exposes a competing writer or a kernel that accepted the write without applying it.
- `apply` returns 4 at the first mismatch and leaves the remaining targets alone: failing closed after one unexplained result is cheaper than a second one.

`rollback` reads the journal and restores the first line per IRQ (`awk '!seen[$1]++'`), so two applies with a drift in between roll back to the value from before the first change and not to the value the second apply found; it archives the journal as `undo.done`, which makes a second rollback a reported no-op.
A no-op `apply` does not touch the journal, and a test pins the byte content to catch the common bug in which an idempotent re-run clobbers the undo record with already-changed values.

### The cap: a count is not a floor
`--max-changes N` (default 8) refuses a plan with more than `N` targets before any write, exit 5.
AWS's account of the 2017-02-28 S3 outage is the reason to have one: an authorized team member "using an established playbook executed a command which was intended to remove a small number of servers", one input "was entered incorrectly and a larger set of servers was removed than intended", and the removal took the index and placement subsystems into full restarts; the stated repairs were that the tool "remove capacity more slowly" and gained "safeguards to prevent capacity from being removed when it will take any subsystem below its minimum required capacity level" (aws.amazon.com/message/41926).
A count cap is the cheap form of the first repair; the second, a floor computed from the system's state, is stronger and needs knowledge the script has to read from the system, so for a real fleet the cap should be a fraction of the fleet or of a cell, not a constant.
The lab's default of 8 is an arbitrary constant chosen for a four-IRQ fixture; do not copy it.

### The audit: freshness as a build failure
`rbaudit.sh DIR` reads every `DIR/*.sh` and never runs one (a test plants a script that would create a file and asserts the file does not appear).
Each runbook must have a header line in its first five lines, `# runbook: owner=NAME tested=YYYY-MM-DD modes=check,...`, and the audit reports `NOTEXEC`, `SYNTAX`, `NOHEADER`, `NOOWNER`, `NOCHECK`, `BADDATE`, `FUTURE` or `STALE` (older than `--max-age`, default 90 days, a lab choice and not a standard).
The `NOCHECK` rule is the one with teeth: a runbook with no read-only mode cannot be canaried.
Date arithmetic is done in awk with the Julian day number formula and a days-in-month function, because `date(1)` is not portable for this: GNU `date -d 2026-11-01` is rejected by macOS (`date: illegal option -- d`, measured), and macOS `date -j -f %Y-%m-%d 2026-11-01 +%s` printed 1793591330, which is not a multiple of 86400 (remainder 13730), because the fields the format does not mention are filled from the current clock (measured on macOS 27.3; a re-run 774 seconds later printed 1793592104, remainder 14504; the macOS `date(1)` manual states that "any date or time components unspecified by the -f format string take their values from the current time").
The tests cover the 90 and 91 day boundary and four leap-year cases (2024, 2023, 2100, 2000).
The `tested=` field is a claim the audit cannot verify; set it from CI after a green canary or game-day run, never by hand, or the audit proves only that someone typed a recent date.

### How the tests are written to be able to fail
- Every comparison uses `[ ... ]` or a helper that ends in one, not `[[ ... ]]`: bats' gotchas page notes that on bash older than 4.1, such as the 3.2 on macOS, a failing `[[ ]]` or `(( ))` does not abort the test unless it is the last command (`bats-core.readthedocs.io`, gotchas).
- `run` merges standard output and standard error into `$output`, so the tests check stderr messages and the `RESULT` line together; `run --separate-stderr` exists when they must be kept apart (bats `writing-tests`).
- A refused `apply` is checked for what it did not do: files unchanged, no journal, no lock, empty audit log; a refusal test that only checks the exit code would pass a script that refuses and then writes anyway.
- The "loser leaves the lock alone" test asserts the lock's pid file still holds the winner's pid, which catches a cleanup that removes a lock it never took (the `locked` flag exists for this).
- Signals are tested without timing, through a stub that signals its parent; the verification path is tested with a stub that rewrites the file, because no real run reproduces it on demand.

## Numbers and limits

| Quantity | Value | Source |
|---|---|---|
| Lab suite | 46 tests, 3 scripts under test, one run on macOS 27.3 under `/bin/sh` (bash 3.2.57 POSIX mode): 46 ok | produced by the lab, 2026-11-29 |
| Lab size | `cpulist.sh` 87 lines, `irqpin.sh` 226, `rbaudit.sh` 113; tests 115, 390 and 170 lines | `wc -l`, 2026-11-29 |
| Tool versions of that run | bats 1.14.0, ShellCheck 0.11.0, shfmt 3.14.1; `awk` is the one true awk, `gawk` also ran the awk loop tests | measured 2026-11-29 |
| `timeout` exit status | 124 on timeout, 125 `timeout` failed, 126 not invokable, 127 not found, 137 if sent KILL | `timeout(1)` man page; macOS `/usr/bin/timeout 1 /bin/sleep 3` printed status 124 (measured) |
| POSIX shell exit codes | 127 not found, 126 found but not executable, above 128 for a signal death, and "an exit status greater than 255" is allowed | POSIX.1-2024 XCU 2.8.2 |
| Deferred trap, ad hoc probe | `child-done` before `trap-ran` on 7 of 7 shell invocations; status 143 on 7 of 7 in the re-run | one-line probe, 2026-11-29, macOS host |
| Runbook exit codes in the lab | 0, 1, 2, 3, 4, 5, 6, and 129, 130, 143 for signals | `irqpin.sh` header, asserted by tests |
| Default `--max-changes` | 8, an arbitrary lab constant | `irqpin.sh` |
| Default max age | 90 days, inclusive; 91 is `STALE` | `rbaudit.sh`, asserted by the boundary test |
| Kernel default IRQ mask | `default_smp_affinity` default mask 0xffffffff | `irq-affinity.rst` |
| Knight Capital, 2012-08-01 | 8 servers, 1 missed; about 45 minutes; more than 460 million dollars lost | SEC Release 70694, 2013-10-16 |
| AWS S3 US-EAST-1, 2017-02-28 | command at 9:37AM PST; index subsystem serving GET, LIST and DELETE by 12:26PM; fully normal at 1:54PM PST (about 4 h 17 min after the command) | AWS message 41926 |
| GitLab, 2017-01-31 | about 300 GB removed from the wrong host before the command was stopped | GitLab postmortem |

## Portability

The lab script is POSIX sh (no arrays, no `local`, no `[[ ]]`, no process substitution); the table says what is proven and by what.
"Matrix" means the shell matrix measurement recorded for this vault, "not run here" means this note has no measurement and the integrator's matrix will decide.

| Environment | What matters for this runbook | Status |
|---|---|---|
| POSIX sh | `trap` conditions, `set -u`, `wait` and the deferral rule are specified (XCU 2.12, 2.15); `pipefail` is new in Issue 8 (Austin Group defect 789, change history of `set`), so the lab does not use it | cited |
| macOS `/bin/sh` (bash 3.2.57 POSIX mode) | the full suite: 46 of 46 passed; deferred trap printed `child-done` then `trap-ran`, exit 143 | measured by the lab |
| macOS `bash` 3.2 (`/bin/bash`) | trap probe identical to the line above; bats gotcha: `[[ ]]` does not abort a test (hence `[ ]` everywhere) | measured probe; cited |
| current bash (5.3 here) | trap probe identical | measured probe |
| zsh 5.9.2 native | trap probe identical; native zsh does not split unquoted parameters, which is why `rbaudit.sh` reads header fields with `sed` instead of `for word in $header` | measured probe; matrix |
| zsh `--emulate sh` | trap probe identical; splits like sh | measured probe; matrix |
| dash | trap probe identical; Debian `sh` is dash 0.5.12 | measured probe (macOS Homebrew dash); matrix |
| ksh93 | trap probe identical on ksh93u+ 2012-08-01; a signal death is `256 + N`, so a script cannot compare a child's status with 143 | measured probe; matrix |
| mksh | not run here; non-interactive mksh catches `SIGTERM`, so a `kill` between `fork` and the child's `execve` can be swallowed, which is why the lab's signal test signals from the stub after it has started | matrix |
| yash | not run here; a signal death is `384 + N`; `<(cmd)` is process redirection, not substitution; the lab does not use it | matrix |
| posh | not run here; inherits `IFS` from the environment (the lab runs `unset IFS`), aborts on an empty `"$@"` under `set -u`, has no `alias`, does not treat `export` as a declaration utility | matrix |
| BusyBox ash 1.37.0 | suite not run here; Alpine `sh`; in the Alpine matrix image (where `/usr/bin/logger` is a link to `busybox`) a `logger` stub placed first on `PATH` ran instead of the applet; a build with `CONFIG_FEATURE_SH_STANDALONE` (default `n`) would "use busybox applets in preference to executables in the PATH whenever possible" and bypass the stub (BusyBox `shell/Config.src`) | measured in the Alpine image; cited |
| GNU vs macOS `date` | `-d` exists on GNU and fails on macOS; `-j -f` is BSD and fills unspecified fields from the clock (remainder 13730 seconds measured) | measured |
| `flock` | util-linux, absent from the macOS base system (measured); NFS and CIFS caveat in its man page | measured; cited |
| `timeout` | present at `/usr/bin/timeout` on macOS 27.3 with `-f -k -p -s -v` options and status 124; GNU `timeout(1)` documents 124, 125, 126, 127, 137 | measured; cited |
| awk | the one true awk 20200816 and gawk produced identical results in both awk-loop tests; mawk and BusyBox awk not run here | measured; matrix |
| `logger` | exists at `/usr/bin/logger` on macOS; the lab calls only `logger -t TAG MESSAGE` and stubs it in every test; flag differences between util-linux and BSD `logger` are not compared here | measured presence only |

## Worked example

The lab is [lab](../labs/20-runbooks-as-tested-scripts/).
`irqpin.sh` is the runbook, `cpulist.sh` its CPU-list algebra, `rbaudit.sh` the freshness audit; `irqpin.bats`, `cpulist.bats` and `rbaudit.bats` are the suites.
The excerpts above are byte-identical to the lab files; the two test excerpts below are as well.

The `TERM` test (`irqpin.bats` lines 334 to 360):

```sh
@test "TERM between steps runs the trap: status 143, lock released, a rerun resumes and rollback is whole" {
  original=$(snapshot)
  # the stub signals the runbook shell, its parent, and exits; the trap runs after the stub returns
  # shellcheck disable=SC2016 # the stub's expansions belong to the stub
  stub_logger 'printf "%s\n" "$*" >>"$LOGGER_LOG"
kill -TERM "$PPID"'
  run_lab "$IRQPIN" apply --yes
  [ "$status" -eq 143 ]
  has "irqpin: interrupted by TERM"
  case $output in
    *RESULT*) false ;;
    *) ;;
  esac
  [ ! -e "$RB_STATE/lock" ]
  aff_is 24 0-1
  aff_is 25 2-3
  n=$(grep -c '' "$RB_STATE/undo")
  [ "$n" -eq 1 ]
  # shellcheck disable=SC2016 # the stub's expansions belong to the stub
  stub_logger 'printf "%s\n" "$*" >>"$LOGGER_LOG"'
  run_lab "$IRQPIN" apply --yes
  [ "$status" -eq 0 ]
  has "RESULT mode=apply drift=2 changed=2 status=applied"
  run_lab "$IRQPIN" rollback
  [ "$status" -eq 0 ]
  snap_is "$original"
}
```

The verification test (`irqpin.bats` lines 362 to 374):

```sh
@test "a change that does not stick fails verification: status 4, journal kept, lock released" {
  # the stub plays a competing writer: it puts the old value back right after the runbook's write
  # shellcheck disable=SC2016 # the stub's expansions belong to the stub
  stub_logger 'printf "%s\n" "$*" >>"$LOGGER_LOG"
printf "0-3\n" >"$RB_PROC/irq/24/smp_affinity_list"'
  run_lab "$IRQPIN" apply --yes
  [ "$status" -eq 4 ]
  has "irq 24 reads '0-3' after the write, wanted '0-1'"
  has "RESULT mode=apply drift=3 changed=0 status=verify-failed"
  file_is "$RB_STATE/undo" "24 0-3 0-1"
  aff_is 25 2-3
  [ ! -e "$RB_STATE/lock" ]
}
```

Output captured from the fixture used by `irqpin.bats` (four IRQs, CPUs 2-3 isolated, run once by hand under `/bin/sh` on macOS 27.3 with a stub `logger`; the `check` block is asserted exactly by the suite, the `apply` and `rollback` blocks are asserted through their `RESULT` lines and file contents):

```
$ irqpin.sh check
isolated=2-3 housekeeping=0-1
irq 24: 0-3 -> 0-1
irq 25: 2-3 -> 0-1
irq 30: 3 -> 0-1
irqs=4
RESULT mode=check drift=3 changed=0 status=drift
exit=1
$ irqpin.sh apply
...
irqpin: apply changes 3 IRQ(s); rerun with --yes after reading the plan
RESULT mode=apply drift=3 changed=0 status=needs-yes
exit=2
$ irqpin.sh apply --yes
...
applied irq 24
applied irq 25
applied irq 30
RESULT mode=apply drift=3 changed=3 status=applied
exit=0
$ irqpin.sh apply --yes
isolated=2-3 housekeeping=0-1
irqs=4
nothing to do
RESULT mode=apply drift=0 changed=0 status=nothing-to-do
exit=0
$ irqpin.sh rollback
rollback: irq 24 0-1 -> 0-3
rollback: irq 25 0-1 -> 2-3
rollback: irq 30 0-1 -> 3
RESULT mode=rollback drift=0 changed=3 status=rolled-back
exit=0
$ irqpin.sh apply --yes --max-changes 2
...
irqpin: plan changes 3 IRQ(s), more than --max-changes 2; nothing was written
RESULT mode=apply drift=3 changed=0 status=too-many-changes
exit=5
```

(Lines marked `...` repeat the `isolated=` and `irq N:` lines of the first block.)
The suite's own summary, from the single run (`LAB_SHELL=sh bats --tap`): `1..46` followed by 46 lines beginning `ok`, none `not ok`.

## Pitfalls

> [!warning] The recovery path nobody ran
> Trigger: the runbook's last step is "restore from backup" and nothing ever exercises it.
> Symptom: GitLab, 2017-01-31: an engineer removed a PostgreSQL data directory on the primary while believing it was the secondary, and about 300 GB was gone before the command was stopped; the recovery then failed because the `pg_dump` backups "were not there" (the S3 bucket was empty), the `pg_dump` run failed because it was 9.2 against a 9.6 database, and the failure emails from the cron job were rejected by the receiver because DMARC was not enabled for them, so nobody knew the backups were failing (GitLab postmortem).
> Fix: treat rollback and restore as first-class modes with their own tests, as `rollback` is here (two tests: whole restore, and first-value-wins), and run the restore in a rehearsal on a schedule.

> [!warning] The right command with the wrong scope
> Trigger: a runbook command takes a target list typed by a human, with no ceiling on how much one invocation may remove.
> Symptom: the S3 outage above; one wrong input removed far more capacity than the playbook intended and forced full restarts of two subsystems (AWS message 41926).
> Fix: a cap before the first write (`--max-changes`), a floor read from the system, a slower rate, and a `plan` the human reads first; note that the lab's cap counts targets, not capacity.

> [!warning] The target you did not touch
> Trigger: a multi-host procedure applied by hand with no per-target check and no second reader.
> Symptom: Knight Capital, 2012-08-01: during a staged deployment "one of Knight's technicians did not copy the new code to one of the eight SMARS computer servers", there was no second technician review and no written procedure requiring one, and about 45 minutes later the firm had lost more than 460 million dollars; during the incident Knight "uninstalled the new RLP code from the seven servers where it had been deployed correctly", which "worsened the problem" (SEC Release 70694, paragraphs 15, 26 and 27).
> Fix: a `check` that lists every target and its state before anything changes, an idempotent `apply` that can be re-run until `check` is clean, and a rollback that was tested before the day it was needed rather than improvised during it.

> [!warning] An empty variable in front of `rm -rf`
> Trigger: `rm -rf "$VAR/"*` where `VAR` can be empty or unset.
> Symptom: GitHub issue 3671 on the Steam client for Linux (January 2015) reports that after the user moved `~/.local/share/steam` and started Steam, it deleted everything owned by the user, and commenters trace it to `rm -rf "$STEAMROOT/"*` evaluating as `rm -rf "/"*` when `STEAMROOT` is empty (the script line and the diagnosis are quoted from the issue thread; the vendor's own fix was not read).
> Fix: `set -u` plus `${VAR:?}` where an empty value is also wrong, no recursive delete in a runbook where `rmdir` and `rm -f` of fixed names will do (the lab removes only `lock/pid` and `lock`), and the sibling [[Safe-rm-and-Destructive-Operations]].

> [!warning] `set -e` that is quietly off
> Trigger: a runbook relies on `set -e` and a later edit moves a failing command into an `if`, a `&&` list or a `$(...)`.
> Symptom: POSIX lists those positions as exempt, so the failure is ignored and the script goes on to the next step against a half-changed system; separately, on bash 3.2 a failing `[[ ]]` in a test does not stop the test.
> Fix: explicit `|| end CODE STATUS` on every step that can fail, one status name each, and `[ ]` in tests.

> [!warning] A trap that waits for a foreground command
> Trigger: `kill -TERM` of a runbook that is inside a long foreground child.
> Symptom: nothing happens for as long as the child runs (POSIX XCU 2.12); the on-call sends `kill -KILL`, the `EXIT` trap never runs, and the lock stays.
> Fix: run long steps in the background and `wait`, bound them with `timeout`, and test the shell you ship: the matrix found that zsh 5.9 does not reliably make `wait` return early for a trapped signal when the signal sender's exit lands in the same wake-up, and that non-interactive mksh can swallow a `TERM` delivered between `fork` and `execve`.

> [!warning] `kill -0` is a hint, not an answer
> Trigger: stale-lock detection by `kill -0 PID`.
> Symptom: `kill(2)` reports `EPERM` for a process the caller may not signal, so a live holder owned by another user looks dead; and a recycled pid makes a dead holder look alive.
> Fix: refuse and tell a human (the lab's behavior), record a start time or a boot id next to the pid, or use `flock` where it exists; never delete the lock automatically.

> [!warning] A fixture that is kinder than the kernel
> Trigger: the suite writes to a regular file where production writes to `/proc/irq/N/smp_affinity_list`.
> Symptom: every test is green and the first real run fails or silently does nothing, because a regular file accepts any value while the kernel refuses to "turn off all CPUs", leaves an IRQ whose controller has no affinity support at the default, and does not let `/proc/irq/*` change a managed interrupt.
> Fix: read-back verification in the script, a scheduled read-only `check` on real hosts, one real canary `apply` under the cap before a fleet rollout, and a comment in the suite that names what the fixture cannot show.

> [!warning] A `PATH` stub that hides the real tool
> Trigger: tests stub `logger` (or `systemctl`, `ip`, `ethtool`) and nothing ever runs the real flags.
> Symptom: the suite passes on a flag the production OS's tool does not accept; and if a shell runs an applet or builtin of the same name in preference to `PATH`, the stub is bypassed and the real tool runs in the test.
> Fix: a contract test on the target OS that runs the real tool with the exact flags in a harmless mode, an assertion in each stub test that the stub was called (the lab asserts the log content), and shells with built-in applets checked in the matrix.

> [!warning] Dates that do not port
> Trigger: `date -d` in a script that must also run on macOS, or `date -j -f` used as a pure parser.
> Symptom: `date: illegal option -- d` on macOS; and `date -j -f %Y-%m-%d 2026-11-01 +%s` returns a value that depends on the time of day it ran.
> Fix: do calendar arithmetic yourself in awk, validate month and day ranges and leap years, and test the boundaries (the lab's 90 and 91 day cases and four leap-year pairs).

## Security and robustness
- A runbook runs with the privileges of whoever pages in, often root; read it as a privileged program, review it like one, and keep it in a repository with code review and a CODEOWNERS entry for the team that is paged.
- The test seams are an attack surface in production: `RB_SYS`, `RB_PROC` and `RB_STATE` are honored unconditionally, so a caller who controls the environment of a privileged run can redirect its writes (for example through `sudo -E` or a permissive `env_keep`); production wrappers should clear the environment, and a stricter design honors the overrides only under an explicit test flag.
- The lab's default state directory is `/var/tmp/irqpin`, a world-writable parent; a local user could pre-create `lock` or `undo` there, so a production runbook keeps state in a root-owned directory and sets `umask 077`; the lab does not do either and says so here.
- The plan is data, not code: every list passes through `cpulist.sh`, whose parser accepts only digits, commas, hyphens and blanks and exits 2 on anything else, and the plan is consumed with `read` and a here-document, never `eval`.
- `cpulist.sh` passes its lists to awk with `-v`, and awk processes backslash escapes in such values, because POSIX says the value is interpreted "as if" it appeared in the program between double quotes "as a STRING token" (POSIX.1-2024 `awk`, operand `assignment`; the macOS one true awk turned `-v x='a\tb'` into a real tab, measured); the digit-only parser rejects whatever such an escape would produce, but no test feeds it a backslash, so that claim is untested.
- Audit lines go through `logger`, which writes to the system log; a runbook must not log secrets, and `set -x` in a runbook that handles credentials leaks them into the log.
- `plan`, `check` and `rbaudit` take no lock and write nothing, so they are safe to run during an incident by anyone, and a test asserts that the state directory does not even appear.
- A `--yes` flag in shell history is a loaded gun; the pattern that protects better is a plan digest (a hash of the plan lines passed back to `apply`), which the lab does not implement.

## The principal's view
The decision is which procedures become scripts, how far to automate each, and what to demand before a script is allowed to be the source of truth.

Convert in this order: procedures that run often enough to rot (a quarter or more apart is already too rarely), whose steps are mostly other command-line tools, and whose mistakes are expensive in blast radius.
Start with a do-nothing script when the team is not yet willing to trust automation; it costs an afternoon, it makes the order of steps explicit, and it gives a place to hang each automated step later.
Require a `check` mode before anything else, because a read-only mode is what lets you run the procedure every day on real systems and is the only layer of testing that sees reality.
Require `plan` and `apply` to share a code path, a cap, a lock, an undo record and a read-back, and require the rollback to have its own test; these are five lines of structure each and they are what the Knight, S3 and GitLab accounts above were missing.
Keep a human gate on anything irreversible, and make the gate the `--yes` on `apply` after a `plan` that a person read, not a prompt, so that the script stays drivable from a scheduler and a test.

Trade-offs, named plainly: the seams cost indirection in every script (roots, stubs, an `end` function), the suite is larger than the scripts it tests (675 lines of tests against 426 lines of scripts, about 1.6 times), and a green suite buys confidence in the logic and none in the environment.
A `tested=` header and an audit make staleness visible, but they are as honest as the process that sets the date.

Use another tool when the procedure needs structured parsing (JSON, YAML, Protobuf), network calls with retries and auth, concurrency across hundreds of hosts, or state that outlives one run; write that in Python or Go and test it with a real framework, and let the shell runbook shrink to the thin command-line glue it is good at.
Use a workflow or orchestration system when you need approvals, schedules, and an audit trail you cannot build on one machine; the runbook script then becomes a step inside it, with the same `check`, `plan` and `apply` contract.
Keep the incident-time reading tools, [[Sixty-Second-Linux-Analysis]] among them, separate from the changing tools: reading is cheap and unrestricted, changing goes through the contract above.

## Interview questions

> [!question] L5: What does the `plan` mode give you that a `--dry-run` flag on `apply` does not, and when are they the same thing?
>
> > [!success]- Answer
> > A `plan` mode is a separate verb that exits 0 once the preconditions hold and prints the exact writes, so reading a plan is never confused with a failure.
> > A `--dry-run` flag on `apply` is the same idea only if the observe code is shared and the flag stops at the first write; the property that matters is that the printed plan and the executed plan come from one code path.
> > The lab proves it with a test that compares the `irq N:` lines of `plan` and `apply --yes`.
> >
> > Follow-up: how would you detect that someone has since made `apply` compute its own targets?

> [!question] L5: A child is killed by `SIGTERM`: what status does the shell report, and can a portable script compare it with 143?
>
> > [!success]- Answer
> > POSIX only says the status is greater than 128 and identifies the signal in an implementation-defined way, and allows more than 255 (POSIX.1-2024 XCU 2.8.2).
> > Most shells give 128 plus the signal number, which is 143 for `TERM`; the shell matrix measured 256 plus N in ksh93 and 384 plus N in yash.
> > A portable script checks `[ "$status" -gt 128 ]`, or uses the exit value it chose itself in its own trap, as `irqpin.sh` does.
> >
> > Follow-up: what does the parent of a script that does `exit 143` in a `TERM` trap actually observe, compared with a script that re-raises the signal?

> [!question] L5: Predict the output.
>
> ```sh
> set -e
> f() { false; echo in-f; }
> if f; then echo yes; fi
> echo done
> ```
>
> > [!success]- Answer
> > It prints `in-f`, `yes`, `done`, each on its own line.
> > `set -e` is ignored while executing the compound list after `if`, and that includes the whole body of the function called from the condition, so `false` does not exit and `f` returns the status of `echo`.
> > The run above on macOS `/bin/sh`, dash, zsh and ksh93u+ printed exactly that.
> >
> > Follow-up: what changes if the call is `f` on its own line, outside the `if`?

> [!question] L6: Debug this lock.
>
> ```sh
> if [ ! -d /var/lock/job ]; then
>   mkdir /var/lock/job
>   run_job
>   rmdir /var/lock/job
> fi
> ```
>
> > [!success]- Answer
> > Two bugs: the check and the creation are separate operations, so two runs can both pass the test before either creates the directory (a time-of-check to time-of-use race), and nothing removes the directory if `run_job` fails or the script is killed.
> > `mkdir` itself is the atomic test: `if mkdir /var/lock/job 2>/dev/null; then ...`, because `mkdir(2)` fails with `EEXIST` for the loser.
> > Add `trap` handlers for `EXIT`, `TERM`, `INT` and `HUP` that release the lock only when this process took it, and a stale-holder path that refuses and tells a human.
> >
> > Follow-up: why does the lab record a pid in `lock/pid`, and what does `kill -0` get wrong?

> [!question] L6: Why does the lab test `TERM` with a stub that signals its parent instead of a `sleep` and a `kill` from the test?
>
> > [!success]- Answer
> > Because with `sleep` the test races the script: the signal may arrive before the runbook has taken its lock or after it has finished, and the assertion is a coin flip.
> > A stub that sends `TERM` to its parent and exits makes the signal land while the shell is waiting for a foreground command, which is the case POSIX 2.12 defers, so the result is the same every run and needs no waiting.
> > It also asserts the useful state: the first target changed, the second did not, the lock is gone, and a re-run finishes the job.
> >
> > Follow-up: which known shell behavior makes a test that kills a background job from outside flaky in mksh?

> [!question] L6: A teammate changes `rollback` to restore the value on the last journal line per IRQ instead of the first: what breaks, and which test catches it?
>
> > [!success]- Answer
> > After two applies with a drift in between, the last line holds the value that the second apply found, which is a value an earlier run (or a competing writer) had already put there, so rollback ends in neither the original nor a safe state.
> > In the lab IRQ 24 starts at `0-3`, is changed to `0-1`, is moved to `2` by something else and changed again; the first-line rule returns it to `0-3`.
> > The test "rollback after two applies restores the value from before the first change" fails on that change.
> >
> > Follow-up: what additional check would make rollback refuse to overwrite a value that someone changed after the runbook's last write?

> [!question] L6: Why can a runbook's own test suite pass while the runbook fails on the first real host, and what in this design narrows that gap?
>
> > [!success]- Answer
> > The fixture is a regular file; the real `/proc/irq/N/smp_affinity_list` can reject a write, accept it without effect, or be unchangeable for a managed interrupt.
> > The design narrows the gap with a read-back after every write (`verify-failed`, exit 4), a read-only `check` that can run on every real host, a cap on the first real `apply`, and a test with a stub that reverts the write so the failure path is exercised at all.
> > It cannot close the gap; only a canary on a real kernel does.
> >
> > Follow-up: what would you put in the canary stage, and what result stops the rollout?

> [!question] L7+: You inherit forty wiki runbooks: how do you choose, sequence and govern the conversion?
>
> > [!success]- Answer
> > Rank by frequency of use, by blast radius of a wrong step, and by how much of each is already command-line steps; convert the high-frequency, high-blast-radius ones first.
> > Convert each as a do-nothing script first so the order is explicit and executable, add a `check` mode before any automation of writes, then automate step by step behind `plan` and `apply --yes`.
> > Govern with a header (owner, last tested, modes) audited in CI like `rbaudit.sh`, a scheduled `check` on real systems, a game day per quarter, and a rule that `tested=` is written by CI.
> > Retire runbooks that nobody has run in a year rather than keeping them as comfort.
> >
> > Follow-up: what metric tells you the program is working rather than producing scripts nobody runs?

> [!question] L7+: Which properties of this design would have changed the Knight Capital and AWS S3 outcomes, and which would not have?
>
> > [!success]- Answer
> > For Knight, a `check` that lists every server and its code state would have shown the eighth server before the flag was turned on, an idempotent `apply` would have been re-run until `check` was clean, and a tested rollback would have been available when the team instead uninstalled the new code from the seven good servers (SEC Release 70694); a second reviewer and a written procedure were the SEC's own findings.
> > For S3, a cap and a floor on removed capacity are exactly the repairs AWS named, and a `plan` read by a second person could have shown the larger set; the lab's count cap would not have been enough alone because the dangerous quantity was capacity per subsystem.
> > Neither design removes the need to rehearse restarts of large subsystems, which AWS said it had not done in the larger regions for many years.
> >
> > Follow-up: what cell structure would you want so that a wrong input can only reach part of the system?

> [!question] L7+: Design the stale-lock policy for a runbook used by an on-call rotation across Linux and macOS laptops.
>
> > [!success]- Answer
> > Prefer the kernel's lock where it exists (`flock` on Linux, whose lock is tied to an open file description and released when the last descriptor for it is closed, per `flock(2)`) and fall back to the atomic `mkdir` directory plus a pid and a start time where it does not, since macOS has no base `flock`.
> > Never steal a lock automatically: a crash can leave a half-applied change, and the next run must be started by a human who has read the journal.
> > Make the refusal message actionable (holder, age, the exact command to remove it after inspection), exit with a distinct status so a scheduler can alert on it, and test the live-holder, dead-holder and loser-leaves-the-lock cases.
> > Document that `kill -0` cannot tell a foreign-owned live process from a dead one and that pids are reused.
> >
> > Follow-up: what changes if the state directory is on NFS?

## Related

Prerequisites: [[isolcpus-and-IRQ-Affinity]]
Next: [[Dry-Run-and-Apply]], [[Idempotent-Scripts]], [[Locking-and-Stale-Locks]]
See also: [[Sixty-Second-Linux-Analysis]], [[CPU-Affinity-and-chrt]], [[Cleanup-Traps-and-Re-Raising-Signals]], [[Exit-Code-Contracts]], [[Timeouts-in-Scripts]], [[errexit-Semantics-and-Exceptions]], [[Unofficial-Strict-Mode-Critique]], [[bats-core]], [[Safe-rm-and-Destructive-Operations]], [[Log-Triage-Pipelines]]

## Further reading
- POSIX.1-2024 XCU 2, Shell Command Language (`pubs.opengroup.org/onlinepubs/9799919799/utilities/V3_chap02.html`): 2.8.2 exit status, 2.9.1.4 command search, 2.12 signals and error handling, 2.15 `set` and `trap`; the normative text for everything the script relies on.
- Linux `irq-affinity.rst` (`Documentation/core-api/irq/`): what `smp_affinity` and `smp_affinity_list` accept and the default mask; the fact the fixture cannot show.
- Linux `kernel-parameters.txt`, entry `isolcpus=`: the `domain`, `nohz` and `managed_irq` flags and why moving IRQs is a separate runtime step.
- Linux ABI file `sysfs-devices-system-cpu`: the `isolated` file the runbook reads.
- `kill(2)`, `mkdir(2)`, `flock(1)`, `timeout(1)` on man7.org: `EPERM` and `EEXIST`, the lock's filesystem caveat, and the `timeout` exit statuses.
- bats-core documentation, `writing-tests` and `gotchas`: `run`, `$BATS_TEST_TMPDIR`, `--separate-stderr`, and the `[[ ]]` trap on bash 3.2.
- AWS, "Summary of the Amazon S3 Service Disruption in the Northern Virginia (US-EAST-1) Region" (`aws.amazon.com/message/41926/`): a playbook command, one wrong input, and the safeguards added.
- GitLab, "Postmortem of database outage of January 31" (`about.gitlab.com/blog/postmortem-of-database-outage-of-january-31/`): an untested recovery path.
- SEC, Release No. 70694, Knight Capital Americas LLC (`sec.gov/files/litigation/admin/2013/34-70694.pdf`): one server missed in a manual deployment and an incident-time rollback that made it worse.
- Google SRE book, "Effective Troubleshooting" (`sre.google/sre-book/effective-troubleshooting/`): the alert that links its playbook entry.
- Dan Slimmon, "Do-nothing scripting: the key to gradual automation" (`blog.danslimmon.com`): the adoption path from a wiki page to a script.
- ValveSoftware/steam-for-linux issue 3671: the empty-variable `rm -rf` as reported and diagnosed at the time.
