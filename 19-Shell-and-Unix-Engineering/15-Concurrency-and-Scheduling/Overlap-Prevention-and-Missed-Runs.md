---
type: concept
track: [sde, distinguished]
level:
status: solid
last_reviewed:
sources:
  - "https://pubs.opengroup.org/onlinepubs/9799919799/utilities/V3_chap02.html"
  - "https://pubs.opengroup.org/onlinepubs/9799919799/functions/fcntl.html"
  - "https://pubs.opengroup.org/onlinepubs/9799919799/utilities/crontab.html"
  - "https://man7.org/linux/man-pages/man2/flock.2.html"
  - "https://man7.org/linux/man-pages/man2/F_OFD_SETLK.2const.html"
  - "https://man7.org/linux/man-pages/man5/proc_sys_kernel.5.html"
  - "https://raw.githubusercontent.com/torvalds/linux/master/fs/locks.c"
  - "https://raw.githubusercontent.com/util-linux/util-linux/master/sys-utils/flock.c"
  - "https://raw.githubusercontent.com/util-linux/util-linux/master/sys-utils/flock.1.adoc"
  - "https://raw.githubusercontent.com/util-linux/util-linux/master/lib/timer.c"
  - "https://raw.githubusercontent.com/mirror/busybox/master/util-linux/flock.c"
  - "https://raw.githubusercontent.com/freebsd/freebsd-src/main/usr.bin/lockf/lockf.c"
  - "https://raw.githubusercontent.com/freebsd/freebsd-src/main/usr.bin/lockf/lockf.1"
  - "https://raw.githubusercontent.com/cronie-crond/cronie/master/src/cron.c"
  - "https://raw.githubusercontent.com/cronie-crond/cronie/master/src/macros.h"
  - "https://raw.githubusercontent.com/cronie-crond/cronie/master/src/job.c"
  - "https://raw.githubusercontent.com/cronie-crond/cronie/master/src/do_command.c"
  - "https://raw.githubusercontent.com/cronie-crond/cronie/master/anacron/lock.c"
  - "https://raw.githubusercontent.com/systemd/systemd/main/src/core/timer.c"
  - "https://www.freedesktop.org/software/systemd/man/latest/systemd.timer.html"
  - "https://kubernetes.io/docs/concepts/workloads/controllers/cron-jobs/"
  - "https://services.nvd.nist.gov/rest/json/cves/2.0?cveId=CVE-2025-68146"
  - "https://services.nvd.nist.gov/rest/json/cves/2.0?cveId=CVE-2026-22701"
---

# Overlap Prevention and Missed Runs

> [!summary] Claim
> A schedule fires on the clock and knows nothing about whether the previous run finished, so overlap prevention and missed-run handling are two separate decisions that the job must make itself: hold a lock the kernel releases when the holder dies, and choose explicitly between dropping, queueing, or coalescing the triggers that arrive while it is held or while the machine is down.

Part of [Concurrency and Scheduling](README.md) in [Shell and Unix Engineering](../README.md).

## TL;DR

- Mechanism: an advisory lock on an open file description (`flock(2)`, or `fcntl(2)` with `F_OFD_SETLK`) is owned by the kernel's open file, so it disappears when the last descriptor to that file closes, including when the holder dies by `SIGKILL`.
- Rule: fail fast on contention with a status that cannot be confused with the job's own failure (`flock -n -E 75`), never unlink the lock file, and when no trigger may be lost, publish a pending flag before trying the lock and re-check it after releasing the lock.
- Trap: a background child started inside the critical section inherits the lock descriptor and keeps the lock after the wrapper exits, unless the descriptor is closed for that child (`9>&-`, or `flock -o` on util-linux).
- Portability fact: util-linux `flock(1)` is absent on macOS, which ships BSD `lockf(1)` (also built on `flock(2)`); BusyBox `flock` has no `-o`, `-E`, or `-w`; plain POSIX sh has only `mkdir` and `set -C`, which a `SIGKILL` leaves behind.
- When not to use it: across hosts or on a filesystem whose lock semantics you have not verified; use the scheduler's own concurrency policy, a lease in a consensus store, or a database advisory lock.

## Mental model

```mermaid
flowchart TD
  Clock["Clock trigger<br/>(cron, timer, launchd)"] --> Pending["Coalesce policy only:<br/>publish the pending flag"]
  Clock --> Try
  Pending --> Try{"Try the lock<br/>(kernel flock or mkdir)"}
  Try -->|"free"| Run["Run one pass"]
  Try -->|"held, Drop"| Skip["Count, log, exit 75<br/>(this run is lost)"]
  Try -->|"held, Queue"| Wait["Block until free<br/>(one waiting process per trigger)"]
  Try -->|"held, Coalesce"| Handoff["Exit 0<br/>(the flag is already published)"]
  Wait --> Run
  Run --> Flag{"Coalesce only:<br/>pending flag set?"}
  Flag -->|"yes"| Consume["Consume the flag"]
  Consume --> Run
  Flag -->|"no"| Release["Release the lock"]
  Release --> Again{"Coalesce only:<br/>flag set again?"}
  Again -->|"yes"| Try
  Again -->|"no"| Done["Idle until the next trigger"]
```

The diagram follows one trigger that meets a job which may still be running.
Under Drop and Queue the trigger goes straight to the lock attempt; under Coalesce it first records itself in the pending flag.
If the lock is free the job runs one pass.
If the lock is held, Drop discards the trigger, Queue blocks until the holder releases, and Coalesce exits 0 because the flag it already published will be seen by the holder.
Before each pass the holder consumes the flag, so a trigger that arrives mid-pass sets it again and causes exactly one more pass.
After the last pass the holder releases the lock and then looks at the flag once more, because a trigger may have published itself and found the lock held between the holder's final check and its release.

## How it works

### Why schedules overlap

Vixie-style cron derives due jobs from the wall clock and never asks whether the previous run of the same entry is alive.
In cronie the main loop in `main()` (`src/cron.c`) sleeps with `cron_sleep()`, then `find_jobs()` queues every entry whose fields match the current minute, and `job_runqueue()` (`src/job.c`) calls `do_command()` for each queued entry and empties the queue.
`job_add()` deduplicates only an entry queued twice in the same pass (`if (j->e == e && j->u == u) return;`), so nothing carries over from one minute to the next.
`do_command()` (`src/do_command.c`) forks and the parent returns to the loop at once; the child runs `child_process()`, which forks again to exec the shell and then waits for the command to collect its output for mail.
Cron therefore has a process per running job, but nothing consults it before the next launch (cronie master, as of 2026-11).
POSIX specifies only the `crontab` interface; its rationale says all references to a cron daemon were omitted, so overlap behavior is not specified at all (POSIX.1-2024 XCU `crontab`, Rationale).

The arithmetic is simple.
If a job runs every `T` seconds and each run takes `D` seconds with `D > T`, a scheduler that never checks keeps about `ceil(D/T)` instances alive at once in steady state (derived, not measured).
Instances compete for the same database connections and disk, which lengthens `D`, which raises the instance count: the feedback loop is why one slow dependency can turn a cron entry into a pile of processes.

The other schedulers differ, and the differences matter:

- systemd: a timer activates a service unit; if the unit is already active it is "not restarted, but simply left running", with "no concept of spawning new service instances" (`systemd.timer(5)`).
- launchd: `StartInterval` firings that land while the job runs are missed (`launchd.plist(5)`), and a label runs one process at a time ([[launchd]]).
- Kubernetes: `.spec.concurrencyPolicy` is `Allow`, `Forbid`, or `Replace` (CronJob documentation).
- cron: nothing, which is the case this note's lock exists for.

### The three policies

A trigger that arrives while the previous run is still going has three honest outcomes, and a fourth that is destructive:

| Policy | What happens to the new trigger | Native support | Fits |
| :--- | :--- | :--- | :--- |
| Drop | Discarded; the next tick tries again | `flock -n`, `lockf -t 0`, launchd `StartInterval`, Kubernetes `Forbid` | Telemetry, cache warming, polling |
| Queue | Waits for the holder, then runs | `flock` without `-n`, `lockf` (waits forever by default) | Ordered work where every run matters |
| Coalesce | Folded into at most one more pass | systemd `OnCalendar=` after an overrun, launchd `StartCalendarInterval` after sleep | Sync, index rebuild, anything idempotent that reads "the latest" |
| Replace | The running job is killed and restarted | Kubernetes `Replace` | Only when the old run is worthless |

A "missed run" is the same decision made for the other cause of lost triggers: the scheduler itself was not running (power off, sleep, a stopped daemon, a paused controller).
Drop is what plain cron does; coalesce is what anacron, `Persistent=true`, and `StartCalendarInterval` do; Kubernetes counts and then starts only the latest.
No scheduler in this note replays every missed run, and a job that needs that must derive the missing work from its own data (see [[Idempotent-Scripts]]).

### Locks that die with the holder

The kernel records an `flock(2)` lock against the open file, not against the process or the path.
In `fs/locks.c` (Linux master, as of 2026-11), `flock_make_lock()` builds the request with `flc_owner = filp` and `FL_FLOCK`, so the owner is the `struct file`, which is the open file description that `dup(2)` and `fork(2)` share.
The `flock` system call (`SYSCALL_DEFINE2(flock, ...)`) turns `LOCK_NB` into "do not sleep", and `flock_lock_inode()` does the conflict check under the inode's lock context.
When the last descriptor to the open file description closes, `locks_remove_file()` removes the OFD-owned record locks (`locks_remove_posix(filp, filp)`) and the `flock` locks (`locks_remove_flock()`); process exit closes every descriptor, so a holder killed by `SIGKILL` leaves no lock behind.
`flock(2)` states the same from the outside: duplicates "refer to the same lock", and the lock "is released either by an explicit `LOCK_UN` ... or when all such file descriptors have been closed", and it is "preserved across an `execve(2)`".
Two separate `open(2)` calls on one path make independent descriptions, so a process can block itself.

`F_OFD_SETLK` keeps that lifetime for byte ranges: `fcntl_setlk()` marks the request `FL_OFDLCK` with the `struct file` as owner and rejects a nonzero `l_pid` with `EINVAL`.
POSIX.1-2024 `fcntl` specifies both models: "All process-owned locks associated with a file for a given process shall be removed when any file descriptor for that file is closed by that process (even if via a different open file description)", "Process-owned locks shall not be inherited by a child process", and OFD-owned locks are removed "when all file descriptors associated with that open file description have been closed" (POSIX.1-2024 XSH `fcntl`).
Linux added OFD locks in 3.15 (`F_OFD_SETLK(2const)`).
The detailed comparison, byte ranges, deadlock detection, and network filesystems belong to [[File-Locking-Semantics]]; this note only needs the ownership rule.

### The lock wrappers

Four wrappers matter in practice, and they differ in ways that change the script.

**util-linux `flock(1)`** (`sys-utils/flock.c`, as of 2026-11).
- It opens the file `O_RDONLY | O_NOCTTY | O_CREAT` with mode 0666 (and falls back to read-only without `O_CREAT` on a directory, so a directory is lockable); the open mode does not matter to `flock(2)`.
- `-n` sets `LOCK_NB`; `-w SECONDS` arms an interval timer and a `SIGALRM` handler (`lib/timer.c`), and `-w 0` is special-cased to `-n` because a zero timer means disabled.
- On `EWOULDBLOCK` or `EACCES` it exits with the conflict status, which is 1 unless `-E` sets it (`flock.1.adoc`); on `EINTR` it retries unless its own timer expired.
- In the command form it forks, waits, and returns the child's status (or 128 plus the signal number); the child closes the lock descriptor only with `-o`, and `-F` skips the fork so `flock` becomes the command.
- Consequence: because the parent `flock` process also holds the descriptor, killing the wrapper with `SIGKILL` does not free the lock while the child still runs, which is the safe direction.
- `--fcntl` switches to `F_OFD_SETLK` and is independent of `flock(2)` locks.

**BusyBox `flock`** (`util-linux/flock.c`, as of 2026-11).
- Options are `-s -x -u -n` and a `-c` form; there is no `-o`, `-E`, or `-w`.
- It opens `O_RDONLY | O_NOCTTY | O_CREAT`, calls `flock()`, and on `EWOULDBLOCK` returns `EXIT_FAILURE` (1) silently; a source comment `//TODO? close_on_exec_on(fd)` indicates the descriptor is not marked close-on-exec, so the command inherits it.
- The portable close-for-one-command remedy is therefore the shell redirection `9>&-`.

**BSD `lockf(1)`** (FreeBSD `usr.bin/lockf`, macOS `lockf(1)` on this host, as of 2026-11).
- It acquires the lock by opening with `O_EXLOCK` (or `flock()` on a descriptor), waits forever unless `-t SECONDS` is given, and returns `EX_TEMPFAIL` (75) only when that wait expires; `-t 0` means fail unless the lock is free now.
- `-n` does not mean non-blocking: it means "fail if the lock file does not exist" and exits `EX_UNAVAILABLE` (69).
- By default it removes the lock file on exit, and the source explains why that is hazardous: without `-k` it must not block while acquiring, because "the lock holder would unlink the file upon releasing the lock, and we would acquire a lock on a file with no directory entry", so the non-`-k` path separates waiting for the lock from acquiring it, which is "unfair" ("A waiter may be starved out indefinitely") and causes a "thundering herd" on release; `-k` avoids both (FreeBSD `lockf.c`, comment in `main()` above the first `acquire_lock()` call).
- The macOS manual page lists `-k -n -s -w -t` and no `-p` or `-T`; FreeBSD's current page adds both.

**The shell idiom** works with any `flock(1)` that accepts a descriptor: `exec 9>lock` opens the file on descriptor 9 for the rest of the script and `flock -n 9 || exit 75` takes the lock on it.
Descriptor 9 is inherited by every child, which is the trap below.

### Locks without kernel help

When no locking utility exists, POSIX sh has two atomic primitives.

1. `mkdir`: creating a directory that exists fails, so `mkdir "$lockdir"` succeeds for one caller.
The guarantee is the single filesystem operation, not a promise in the utility page; Linux takes the parent directory's lock around lookup and create, as [[Locking-and-Stale-Locks]] shows from `fs/namei.c`, and this note makes no claim about network filesystems.

2. `set -C` (noclobber): POSIX.1-2024 XCU 2.7.2 requires `>` with noclobber to fail when the target is a regular file or a symbolic link resolving to one, and says the existence check, creation, and open "shall be performed atomically as is done by the `open()` function ... when the `O_CREAT` and `O_EXCL` flags are set".
The same text allows a shell not to fail on a dangling symbolic link, so a lock file in a shared directory can be redirected by a planted link.

Both leave an artifact that `SIGKILL`, an out-of-memory kill, or a power loss never cleans up, so the holder must not rely on cleanup it cannot run.
For ordinary termination the cleanup belongs on `EXIT` and each catchable signal must be turned into an `exit`, because a trap action that returns lets the script continue.
POSIX.1-2024 XCU 2.12 says a trap on a signal "shall not be executed until after the foreground command has completed", and the `exit` utility (XCU 2.15) says a trap action on `EXIT` "shall be executed before the shell terminates, except when the exit utility is invoked in that trap action itself", so an `exit` inside a signal trap still runs the `EXIT` trap.
The consequence for a wrapper: a `TERM` sent to it waits for the wrapped command, then the trap runs `exit 143`, then the `EXIT` trap removes the lock, so the lock is held for the whole lifetime of the command.
That is why the wrapper must be the process you signal, and why a `SIGKILL`ed wrapper leaves both the artifact and a still-running command behind.
Details of cleanup traps and re-raising are in [[Cleanup-Traps-and-Re-Raising-Signals]]; stale-lock takeover is in [[Locking-and-Stale-Locks]].

### Coalescing without losing a trigger

The naive worker is `mkdir lock || { touch pending; exit 0; }`, then `run; if pending, run again; rmdir lock`.
It has a lost wakeup: a trigger that finds the lock held after the worker's last look at `pending` but before its `rmdir` sets the flag and exits, and nobody consumes it.
The lab's worker fixes it with three rules.
Every trigger sets `pending` first and tries the lock second, so a trigger that loses the lock race has already published itself.
The worker consumes the flag with `rm` without `-f`, which fails when the flag is absent, so each pass consumes a batch of triggers and a trigger that arrives mid-pass causes exactly one more pass.
After the last pass the worker releases the lock and then re-checks the flag; if it is set, it tries the lock again.
Because a loser sets the flag before it tests the lock, a loser that saw the lock held did so before the release, so the post-release check sees its flag.
This is a happens-before argument, not a tested property: the window is too narrow to hit from a test, and the lab asserts only the batching (three triggers, two passes).
The loop needs a bound in production: a steady stream of triggers keeps `pending` set and holds the lock forever, so cap consecutive passes or enforce a minimum interval.

### Missed runs, scheduler by scheduler

**cronie.**
The loop keeps `virtualTime` in a `static int` initialized from the clock at startup, and `cron.c` reads no stamp file, so a daemon that was not running replays nothing.
While running, `main()` compares the current minute with `virtualTime` and classifies the difference `timeDiff` (`src/cron.c`, `src/macros.h`: `MINUTE_COUNT` is `LAST_MINUTE - FIRST_MINUTE + 1` with 0 and 59, so 60):

| `timeDiff` (minutes) | Class | What cronie runs |
| :--- | :--- | :--- |
| 1 | normal | the current minute |
| 2 to 5 | small | each missed minute in turn, wildcard and fixed-time entries both, sleeping 10 seconds after any batch that ran jobs |
| 6 to 180 | medium | wildcard entries once for the current minute, then fixed-time entries for each missed minute |
| 0 or negative, down to -180 | negative | wildcard entries only, because fixed-time ones "probably have already run" |
| beyond +-180 (3 * `MINUTE_COUNT`) | large | virtual time jumps and the current minute runs |

The source comments tie the medium and negative cases to daylight saving changes, so this is clock-jump handling, not downtime recovery; `find_jobs()` also warns that job-specific time zones can miss or double-run jobs around a change.
See [[cron]] for the DST cases in depth.

**anacron.**
It is built for machines that are not always on and works in days.
Per job it keeps a timestamp file named by the job identifier.
`consider_job()` (`anacron/lock.c`) reads 8 bytes (`YYYYMMDD`), computes `day_delta = day_now - dn`, and skips the job when `day_delta >= 0 && day_delta < jr->period`; a negative delta is treated as clock skew and the job runs.
A stamp that is not 8 bytes or not a valid date counts as never run.
Named periods (monthly, yearly, daily, weekly) add a second check against the length of the previous month or year, and optional hour windows can skip a job that falls outside them.
`lock_file()` takes a non-blocking `F_SETLK` write lock on the whole timestamp file, so two anacron instances cannot run one job; `open_tsfile()` sets close-on-exec, takes ownership, and sets mode 0600 "in order to prevent other users from putting locks on it".
`update_timestamp()` writes 9 bytes (`YYYYMMDD` and a newline) and truncates to 9; per its comment the date written is "the time when anacron started", not the time the job finished.
Any number of missed days produce one run, never a series: lab test 15 models the delta rule.

**systemd timers** (`src/core/timer.c`, as of 2026-11).
`timer_dispatch()` acts only in `TIMER_WAITING`; `timer_enter_running()` queues `manager_add_job(..., JOB_START, trigger, JOB_REPLACE, ...)`, stamps `last_trigger`, writes the stamp file when `Persistent=` is on, and moves to `TIMER_RUNNING`.
A start job on an already active unit leaves it running, and the timer cannot elapse again until `timer_trigger_notify()` sees the service become inactive or failed and calls `timer_enter_waiting()`.
That function computes the next elapse from a base, and the base decides what an overrun does:

- For `OnCalendar=` the base is `last_trigger` (or, with `DeferReactivation=yes`, the later of that and the unit's last deactivation).
Without `DeferReactivation=` a run longer than the interval leaves the next elapse in the past, and the timer "immediately trigger[s] again once the service finishes running" (`systemd.timer(5)`): overlapping ticks coalesce into one immediate re-run, not into a queue and not into a drop.
- For `OnUnitActiveSec=` the base is the later of the unit's last activation and `last_trigger`, so an overrun leaves the next elapse in the past and it fires at once, as with `OnCalendar=` (derived from `timer_enter_waiting()`); for `OnUnitInactiveSec=` the base is the later of the unit's last deactivation and `last_trigger`, so the full interval always elapses after a run ends and there is no immediate re-run.
- `Persistent=true` stores the last trigger time as the modification time of a stamp file (`timer_setup_persistent()`: `/var/lib/systemd/timers/stamp-<unit>` for the system manager, `$XDG_DATA_HOME/systemd/timers` or the home directory's `.local/share/systemd/timers` for a user manager); a timer that has never run gets a fresh stamp, so its first activation is never treated as missed; the timer triggers the service at activation "if it would have been triggered at least once during the time when the timer was inactive"; it has an effect only on `OnCalendar=` timers and is still subject to `RandomizedDelaySec=`.
- A stamp newer than the current clock is ignored with the warning "Not using persistent file timestamp ... as it is in the future" (`timer_start()`), and a calendar base in the future is clamped to now.
- While the machine sleeps, a calendar timer that elapsed more than once yields a single activation on resume; monotonic timers pause with the monotonic clock (`systemd.timer(5)`).

**launchd.**
For `StartInterval`, an interval that elapses during sleep is missed "due to shortcomings in kqueue(3)", and one that elapses while the job runs is missed too (`launchd.plist(5)`, read on macOS 27.3): drop.
For `StartCalendarInterval`, "launchd will start the job the next time the computer wakes up", and several intervals that passed are "coalesced into one event upon wake from sleep".
The manual adds that the two keys "are evaluated completely independently", so a job with both gets both behaviors.
See [[launchd]] for the plist and the restart throttle.

**Kubernetes `CronJob`** (documentation page modified 2026-10-31).
The controller counts the schedules missed between the last schedule time and now, or within the last `startingDeadlineSeconds` if that is set; more than 100 missed schedules records a `TooManyMissedTimes` warning and still starts a Job for the most recent one, and earlier ones "are never started".
A schedule skipped by `concurrencyPolicy: Forbid` counts as missed, and a new Job can start once the previous completes, subject to the deadline.
A deadline below the controller's 10-second check interval may mean the CronJob is not scheduled.
The page also says two Jobs may be created or none, so the Job must be idempotent.

### Bounding the hold

A lock with no bound on how long it is held turns one hung run into a silent, permanent drop: every later trigger exits with "locked" and the job never runs again until someone looks.
The lock owner should bound its own runtime (`timeout(1)` or the wrapped tool's own deadline, see [[Timeouts-in-Scripts]]) and the loser should say how long the holder has been running, which needs the holder to record a start time somewhere the loser can read it.
A blocking waiter bounds itself with `flock -w SECONDS` or `lockf -t SECONDS`.
With the queue policy and `D > T` every tick adds a waiting process, so queueing needs a bound too.

## Numbers and limits

| Property | Value | Scope | Source |
| :--- | :--- | :--- | :--- |
| cronie normal tick | 1 minute | `main()` in `src/cron.c` | cronie master (as of 2026-11) |
| cronie small jump | `timeDiff` 2 to 5, replayed minute by minute, `sleep(10)` after a batch that ran jobs | `main()` in `src/cron.c` | cronie master (as of 2026-11) |
| cronie medium jump | `timeDiff` 6 to 180 | `main()` in `src/cron.c` | cronie master (as of 2026-11) |
| cronie large jump threshold | 3 * `MINUTE_COUNT` = 180 minutes | `src/macros.h`: 0 to 59 gives 60 | cronie master (as of 2026-11) |
| anacron timestamp | 8 bytes read, 9 bytes written, day resolution | per-job spool file | `anacron/lock.c` (as of 2026-11) |
| systemd `AccuracySec=` default | 1 minute | timer unit | `systemd.timer(5)` (as of 2026-11) |
| systemd stamp file | `/var/lib/systemd/timers/stamp-<unit>` | system manager, `Persistent=true` | `timer.c`, `timer_setup_persistent()` (as of 2026-11) |
| Kubernetes missed-schedule limit | more than 100 | `CronJob` controller | CronJob documentation (as of 2026-11) |
| Kubernetes check interval | 10 seconds | `CronJob` controller | CronJob documentation (as of 2026-11) |
| util-linux `flock` conflict status | 1, or `-E 0..255` | `-n` and `-w` | `flock.1.adoc` (as of 2026-11) |
| BusyBox `flock` conflict status | 1; no `-E`, `-o`, `-w` | applet | BusyBox `flock.c` (as of 2026-11) |
| BSD `lockf` conflict status | 75 only after `-t`; 69 for `-n` on a missing file | FreeBSD, macOS | `lockf(1)`, `lockf.c` (as of 2026-11) |
| OFD locks | Linux 3.15 and later; POSIX.1-2024 | `F_OFD_SETLK` | `F_OFD_SETLK(2const)`, POSIX.1-2024 `fcntl` |
| `pid_max` | 32768 default; at most 2^22 on 64-bit | Linux | `proc_sys_kernel(5)` |
| Lab: contention | status 75 and the text `LOCKED` or `BUSY` | helpers | [lab](../labs/15-overlap-prevention-and-missed-runs/), tests 1 to 6 (2026-11-29) |
| Lab: coalescing | 3 triggers, exactly 2 passes | `coalesce` mode | lab test 4 (2026-11-29) |
| Lab: `F_OFD_SETLK` on macOS | defined and working on macOS 27.3 arm64 (helper returned 0) | host probe | measured 2026-11-29 |
| Lab: pass count | 18 of 18 under `/bin/sh` (bash 3.2.57), macOS 27.3 arm64, bats-core 1.14.0 | host | lab run 2026-11-29 |

## Portability

Shell-level behavior first.
Every row names the lab test that exercises it under `LAB_SHELL`; the full matrix had not run against this lab when this was written, so the "Measured here" column says what was actually executed.

| Behavior | Specification | Differences | Measured here | Lab test |
| :--- | :--- | :--- | :--- | :--- |
| `set -C` plus `>` creates a file with an atomic existence check | Required, with the dangling-link exception (POSIX.1-2024 XCU 2.7.2) | none known | bash 3.2.57 as `/bin/sh` | 2 |
| `mkdir` lock admits one caller | One directory operation; no utility-level promise | none known | bash 3.2.57 as `/bin/sh` | 1 |
| A signal trap that calls `exit N` gives status N and runs the `EXIT` trap | XCU 2.12 and the `exit` utility (2.15) | mksh R59 instead exits with the last status of the `EXIT` trap, so the lab's release functions return the status they were entered with | bash 3.2.57 as `/bin/sh`; mksh R59 in both matrix images | 3 (16 shows the `EXIT` trap on a `set -e` exit, with no signal trap) |
| Status a shell reports for a foreground child killed by `TERM` | Unspecified above 255 | the shell matrix reports 128 + N in most shells, 256 + N in ksh93, 384 + N in yash, so 143, 271, and 399 for `TERM` | 143 in bash 3.2.57, bash 5.3.15, dash, zsh 5.9.2; 271 in ksh93u+ 2012 | 17 |
| Day arithmetic with `08` and `09` in `$((...))` | Leading zero means octal (POSIX arithmetic) | `08` aborts bash and dash, so the model strips one zero first | same output from bash 3.2.57, bash 5.3.15, dash, zsh 5.9.2, ksh93u+ 2012 (ad hoc probe) | 15 |
| Killing a background wrapper | n/a | non-interactive mksh catches `SIGTERM`, so a kill between `fork` and `exec` can be swallowed: kill only after the wrapper's trap is installed | not run | 3 waits for the lock, then 1 second |
| Job-killed notice | n/a | bash 3.2 can print "Terminated" on stderr when a script kills its own background job (shell matrix) | not triggered here; test 17 redirects stderr of the killed foreground child as a precaution | 17 |

Utilities:

| System | Lock tool | Notes |
| :--- | :--- | :--- |
| Linux, util-linux | `flock(1)`: `-n -w -E -o -F --fcntl` | `flock.1.adoc`; `-o` and `-F` are mutually exclusive; test 18 asserts `-E` and `-o` where it is installed |
| Linux, BusyBox | `flock` applet: `-s -x -u -n` and `-c` | conflict is exit 1; no `-E` or `-o` (BusyBox `flock.c` accepts only `sxnu`); test 18 asserts status 1 and that `-E` is refused, and the missing `-o` rests on the source |
| macOS | `/usr/bin/lockf`; no `flock` | `command -v flock` finds nothing on macOS 27.3; test 18 asserts 75 with `-t 0`, 69 for `-n`, and file removal without `-k` |
| FreeBSD | `lockf(1)` over `flock(2)` and `O_EXLOCK` | removes the lock file unless `-k`; `-T` forwards `SIGTERM`; same exit statuses |
| Any POSIX sh | `mkdir`, `set -C` | no kernel cleanup after `SIGKILL` |
| coreutils and uutils | none | `flock` is not part of either; it comes from util-linux |

## Worked example

The lab is [lab](../labs/15-overlap-prevention-and-missed-runs/).
`overlap_guard.sh` holds the portable pieces: directory and noclobber locks that turn signals into exits, the lost-wakeup-safe coalescing worker, a stale-PID demonstration, and a model of anacron's day-delta rule.
`fd_lock.c` takes a `flock`, `fcntl`, or `ofd` lock on descriptor 9 and execs a command, with `-b` to queue instead of failing and `-r` to open and close a second descriptor.
The block below is a simplified excerpt of `overlap_guard.sh`; the real file adds argument checks, the `noclobber` and `stale` modes, and the date helpers.

```sh
# release_dir and exit_on_signals are shared by the mkdir and coalesce modes.
# Each release returns the status it was entered with: when exit runs inside a signal trap, mksh R59
# makes the EXIT trap's last status the script's status, so a cleanup ending in success would turn
# exit 143 into 0 (measured in both matrix images); the other shells ignore the EXIT trap's status.
release_dir() {
  rc=$?
  rmdir "$lockdir" 2>/dev/null || true
  return "$rc"
}

exit_on_signals() {
  trap 'exit 129' HUP
  trap 'exit 130' INT
  trap 'exit 143' TERM
}

# mkdir mode: one caller wins, the loser prints LOCKED and exits 75.
if mkdir "$lockdir" 2>/dev/null; then
  trap release_dir EXIT
  exit_on_signals
  "$@"
else
  printf 'LOCKED\n' >&2
  exit 75
fi

# coalesce mode: publish the trigger first, then try the lock.
: >"$pending_file"
acquired=0
while mkdir "$lockdir" 2>/dev/null; do
  acquired=1
  trap release_dir EXIT
  exit_on_signals
  while rm "$pending_file" 2>/dev/null; do # fails when the flag is gone: one pass per batch
    count=$((count + 1))
    printf '%d\n' "$count" >"$counter_file"
    "$@"
  done
  release_dir # release first, then re-check the flag
  trap - EXIT
  [ -f "$pending_file" ] || break
done
[ "$acquired" -eq 1 ] || { printf 'COALESCED_TRIGGER\n'; exit 0; }
```

The kernel half is a simplified excerpt of `fd_lock.c`:

```c
int fd = open(path, O_RDWR | O_CREAT, 0666);
dup2(fd, 9);                                       /* the `exec 9>file` idiom */
close(fd);
while (flock(9, block ? LOCK_EX : LOCK_EX | LOCK_NB) != 0) {
  if (errno == EINTR) continue;                    /* only the blocking form sleeps */
  return (errno == EWOULDBLOCK) ? 75 : 1;          /* BUSY: another holder */
}
execvp(argv[3], &argv[3]);                         /* descriptor 9 is inherited */
```

How a cron entry and a systemd unit use the same idea (illustrative, not part of the lab):

```sh
# crontab: drop on contention, with a status the job cannot return by itself on success
* * * * * flock -n -E 75 /run/lock/sync.lock /usr/local/bin/sync.sh || [ $? -eq 75 ] || exit 1
```

The `||` tail turns the documented "locked" status into a clean exit and keeps every other failure visible to cron's mail.

What the 18 lab tests assert, in order:

1. a `mkdir` lock excludes a second caller and is removed on exit;
2. a `set -C` lock does the same;
3. `TERM` to a locked wrapper gives exit 143 and removes the lock;
4. three triggers produce two passes with no flag or lock left;
5. `flock` is released on `SIGKILL`;
6. an `fcntl` record lock excludes a second holder and is released at exit;
7. a background child keeps the `flock` after its parent exits;
8. `9>&-` releases it;
9. unlinking the lock file admits a second holder while the first still runs;
10. a POSIX record lock is lost when another descriptor closes and an `flock` is not;
11. an OFD lock survives the same close where `F_OFD_SETLK` exists;
12. stale-PID reclaim;
13. refusal of a live PID;
14. a blocking waiter runs after the holder, in order, where the non-blocking attempt gets `BUSY`;
15. the anacron day-delta rule, including the leap day and the months 08 and 09;
16. a wrapped command killed by a signal still releases the lock;
17. the per-family status for a killed child;
18. the platform's lock utility refuses a second holder with its own documented status.

Captured on the macOS host (macOS 27.3, arm64, bats-core 1.14.0, `LAB_SHELL=/bin/sh`, which is bash 3.2.57, 2026-11-29), the one lab run for this revision.
The run printed this TAP summary; the `Killed: 9` lines that bats also printed come from its teardown killing the sleeping holders and are omitted here:

```
1..18
ok 1 mkdir lock prevents concurrent overlap and releases on normal exit
ok 2 noclobber lock prevents concurrent overlap and releases on normal exit
ok 3 a TERM sent to a locked wrapper exits 143 and removes the lock
ok 4 coalescing loop collapses triggers that arrive during a run into one catch-up run
ok 5 kernel flock prevents overlap and releases automatically on process kill
ok 6 kernel fcntl record lock excludes a second holder and is released when the holder exits
ok 7 a background child inherits descriptor 9 and keeps the flock after its parent exits
ok 8 closing descriptor 9 for the background child releases the flock with its parent
ok 9 unlinking a flock lock file lets a second holder in while the first still runs
ok 10 a POSIX record lock is lost when another descriptor of the file closes; flock is not
ok 11 an open file description lock survives closing another descriptor where F_OFD_SETLK exists
ok 12 stale PID lockfile detection detects dead process and reclaims lock
ok 13 stale PID lockfile detection refuses a live holder
ok 14 queue policy: a blocking waiter runs after the holder, in order, where the drop policy is refused
ok 15 anacron day-delta rule: skip while delta is in [0, period), run on a negative delta or an unreadable stamp
ok 16 a command killed by a signal inside the wrapper still releases the lock
ok 17 the status a shell reports for a foreground command killed by TERM differs between families
ok 18 the platform lock utility refuses a second holder with its own documented conflict status
```

After that run two cosmetic edits were made and not re-run: three `=~` assertions became `==` glob matches, and three command substitutions in test conditions were assigned to variables first (ShellCheck SC2076 and SC2312).
The test count after the edits is still 18 (`bats --count`).
On this host test 18 exercised the `lockf` branch only, because `flock` is not installed.

## Pitfalls

> [!warning] The unlinked lock file
> Trigger: a script removes its lock file (`rm -f "$lock"`) in an exit trap while locking it with `flock(2)`, or a tmp reaper deletes it.
> Symptom: two instances run at once and corrupt shared data, although each "took the lock".
> Fix: never unlink a file locked with `flock(2)`, and keep the lock file in a directory no cleaner touches; with `lockf` pass `-k`.
> Mechanism: the lock belongs to the inode, not the path; while A holds inode X and the path is removed, B's `open(path, O_CREAT)` creates inode Y and locks it without conflict.
> The subtler variant: B opened X and is blocked behind A; A unlinks and releases; B gets the lock on the now-unlinked X; a third process C creates Y and also runs.
> The FreeBSD `lockf` source comment is the primary account of this race and of why its non-`-k` path polls instead of blocking.
> The lab's test 9 reproduces the first variant.

> [!warning] The inherited descriptor
> Trigger: a script holds the lock on descriptor 9 (`exec 9>lock; flock -n 9`, or `flock lock script`) and starts a background or daemonizing command: `nohup cmd &`, `ssh -f`, a service started from the job.
> Symptom: the script exits, yet every later scheduled run reports the lock held until the leaked process ends, possibly days later.
> Fix: close the descriptor for that command (`cmd 9>&- &`), or use `flock -o` on util-linux; BusyBox has no `-o`, so use `9>&-` where portability matters.
> In yash 2.58.1, `cmd 9>&- &` is not enough: the background child runs it in a child shell that keeps a saved copy of descriptor 9 (at 100 or above) while the command runs, so the lock stays held; close it first and exec the command, `(exec 9>&-; exec cmd) &`, and test 8 asserts both forms there.
> Mechanism: descriptors without `FD_CLOEXEC` survive `fork(2)` and `execve(2)`, and the kernel releases the lock only when every descriptor to the open file description is closed.
> The lab's tests 7 and 8 are the pair, and test 18 repeats the pair with the real `flock -o` where util-linux is installed.

> [!warning] A conflict status that looks like the job's failure
> Trigger: `flock -n lock cmd || exit 0` or a cron entry that treats any nonzero status as "locked".
> Symptom: a real failure of `cmd` (exit 1) is swallowed as contention and the job silently stops working; or contention (exit 1) is reported as a job failure and pages someone every minute.
> Fix: give contention its own status (`flock -n -E 75`, `lockf -t 0` which returns 75) and handle exactly that status; where `-E` does not exist (BusyBox), take the lock on a descriptor in the script and `exit 75` yourself.
> Mechanism: in the command form `flock` returns the child's status and uses 1 for a conflict by default (`flock.1.adoc`), so the two collide; `lockf` returns 75 only after `-t`, and the command may still return 75 itself.
> The lab's test 18 asserts that `-E` replaces the default conflict status 1; that is its util-linux branch, which has not run yet because the macOS host has no `flock`.

> [!warning] Silent drop of POSIX record locks
> Trigger: a program holds an `F_SETLK` lock and any code in the same process opens and closes that file, for example a logger, a stat helper, or a library that reads the lock file.
> Symptom: the critical section stops being exclusive and nothing reports an error.
> Fix: lock with `flock(2)` or `F_OFD_SETLK`, or never touch the lock path except through the locking descriptor.
> Mechanism: POSIX.1-2024 removes all process-owned locks on a file when any descriptor for it is closed by that process; `F_OFD_SETLK(2const)` describes the same hazard with `/etc/passwd` as the example.
> util-linux `flock(1)` and BSD `lockf(1)` are not affected: both use `flock(2)` (or OFD locks with `--fcntl`).
> The lab's test 10 shows the loss and shows `flock` surviving the same sequence.

> [!warning] PID recycling and stale-lock takeover
> Trigger: deciding that a PID file is stale because `kill -0 "$pid"` fails, or live because it succeeds.
> Symptom: a live holder is declared dead (it belongs to another user and `kill -0` returns `EPERM`, which also looks like failure), a dead holder is declared alive (its PID was reused), or two reclaimers both succeed.
> Fix: prefer a kernel lock that dies with its holder; if a PID file is unavoidable, compare the process start time or command name as well, and reclaim with an atomic rename or a lock, not `rm` followed by `set -C`.
> Mechanism: Linux PIDs wrap at `pid_max`, 32768 by default and up to 2^22 on 64-bit (`proc_sys_kernel(5)`), and `rm` then create is two operations.
> The lab's `stale` mode demonstrates detection, not a safe protocol; [[Locking-and-Stale-Locks]] covers the safe one.

> [!warning] A trap that does not exit
> Trigger: `trap 'rmdir "$lock"' EXIT INT TERM HUP`, the form many guides show.
> Symptom: `TERM` runs the cleanup and the script then continues past the wrapped command and may finish with status 0, so the supervisor sees success; the cleanup may also run twice.
> Fix: put cleanup on `EXIT` only and map signals to `exit`: `trap 'exit 143' TERM`, `trap 'exit 130' INT`, `trap 'exit 129' HUP`.
> Mechanism: a trap action is ordinary shell code, so when it returns the script continues after the interrupted command, while `exit` inside it ends the shell and the `EXIT` trap still runs (POSIX.1-2024 XCU 2.12 and the `exit` utility in 2.15).
> The lab's test 3 would fail with the old form because the status would not be 143.

> [!warning] The lost wakeup in a coalescing loop
> Trigger: a loser that marks `pending` only after its lock attempt fails, with a worker that checks `pending` and then releases the lock.
> Symptom: a trigger that lands between the worker's last check and its release is acknowledged (the loser exits 0) and never run, so the system stays stale until the next trigger.
> Fix: every trigger sets `pending` first and then tries the lock; the worker clears the flag at the start of each pass, releases after the last pass, and re-checks the flag.
> Mechanism: set-then-try is a happens-before edge from the loser's set to the worker's release and re-check.
> This is argued from the code, not covered by a deterministic test.

> [!warning] The stuck holder
> Trigger: a run hangs (a dead network connection, a blocked read) while holding the lock.
> Symptom: every later trigger exits "locked", the dashboards show no failures because every run is a deliberate skip, and the data goes stale until someone notices.
> Fix: bound the run (`timeout`), record a start time in or beside the lock, and alert when the skip count or the holder's age passes a threshold.
> Mechanism: a kernel lock is released only when the holder dies, not when it stops making progress.

> [!warning] The unbounded cron pile-up
> Trigger: a high-frequency entry such as `* * * * *` with no lock around a job whose duration depends on a shared resource.
> Symptom: process count, load, and connection use climb, slowing every instance further, until the host or the database falls over.
> Fix: wrap the command in a non-blocking lock (`flock -n -E 75 /run/lock/job.lock cmd` on Linux, `lockf -k -t 0 /var/run/job.lock cmd` on BSD and macOS) and emit a metric when it declines to run.
> Mechanism: cronie's queue holds only the current minute's due entries and nothing remembers a running job (`job_add()`, `job_runqueue()`).
> This note cites no incident for the spiral; the claim rests on that source and on the arithmetic above.

> [!warning] A systemd overrun that re-fires at once
> Trigger: an `OnCalendar=` timer whose service sometimes runs longer than the interval.
> Symptom: the service finishes and starts again immediately, so a slow period becomes a back-to-back run with no gap.
> Fix: for polling use `OnUnitInactiveSec=` (the interval counts from the end of the run) or set `DeferReactivation=yes` (systemd 257 and later) so the next elapse is computed from the end of the run.
> Mechanism: the base for the next elapse is the last trigger, which lies in the past after an overrun (`systemd.timer(5)`, `timer_enter_waiting()`).

> [!warning] A Kubernetes deadline that disables the job
> Trigger: `.spec.startingDeadlineSeconds` set below the controller's 10-second check interval.
> Symptom: the CronJob may not be scheduled at all (CronJob documentation).
> Fix: leave it unset, or set a value well above 10 seconds that covers the longest outage you want to recover from; the documentation's example uses 200 seconds.
> Mechanism: with a deadline set, the controller counts missed schedules only inside that window and looks only every 10 seconds.
> With `Forbid`, a long-running Job makes later schedules count as missed, and a new Job can start once the previous one completes, subject to the deadline.

## Security and robustness

### Insecure lock locations

A lock file at a predictable path in a world-writable directory such as `/tmp` is a symlink target.
The Python `filelock` package shows the class inside lock code itself: CVE-2025-68146 is a check-then-open race in lock file creation that follows a planted symlink and truncates the target (fixed in 3.20.1), and CVE-2026-22701 is a similar race in `SoftFileLock` (fixed in 3.20.3), both classified under CWE-59, the first also under CWE-367 (NVD records, fetched 2026-11-29).
A shell `>` truncates what it opens, and the noclobber rule does not require failure on a dangling symbolic link, so both `>` and `set -C` need a directory the attacker cannot write.
- Use a root-owned, non-world-writable runtime directory such as `/run/lock` or `/run` for system jobs.
- For user jobs, use a directory under the user's home or `$XDG_RUNTIME_DIR`, created with mode 0700.
- If `/tmp` is unavoidable, make a private directory with `mktemp -d` and put the lock inside it.

### Who can take the lock

`flock(2)` places "a shared or exclusive lock ... regardless of the mode in which the file was opened", so anyone who can open the lock file for reading can take the exclusive lock and starve the job.
anacron's source states the defense: it takes ownership of the timestamp file and sets mode 0600 "in order to prevent other users from putting locks on it" (`open_tsfile()`).
Create lock files 0600 in a directory only the job's user can enter.

### Privilege dropping

A root job that creates the lock file with mode 0600 and then drops privileges cannot let the child reopen it.
Either create the file after the drop, or open and lock the descriptor as root and pass the descriptor to the child.
On NFS an exclusive lock needs the file opened for writing, because Linux emulates `flock(2)` with `fcntl` byte-range locks since 2.6.12 (`flock(2)`); util-linux reopens read-write on `EIO` or `EBADF` for that reason.

### Signals and `SIGKILL`

Scripts using `mkdir` or `set -C` locks need cleanup on `EXIT` with signals mapped to `exit`, and the traps must be installed immediately after the lock is taken; between `mkdir` and `trap` a `TERM` leaves a stale lock.
The trap must remove only a lock this process owns: after an explicit release, clear the `EXIT` trap (`trap - EXIT`) so it cannot remove a lock another worker has since taken, as the lab's coalesce mode does.
`SIGKILL` cannot be caught, so a filesystem lock is never crash-safe and can leave the wrapped command running with the lock still present.
Critical jobs should use a kernel lock.
Signal delivery to the wrapped command is a separate topic: see [[Signal-Propagation-to-Children]] and [[Graceful-Shutdown]].

## The principal's view

Scheduling and concurrency control are architecture contracts: they decide what happens to data when a job is slow, a host reboots, or a deploy overlaps a run.
The first decision is not which lock but which policy, and it is a business decision with a data answer: is losing a run acceptable, must every run happen, or does only the latest state matter?

### Choosing the boundary

1. Single host.
Use an open-file-description lock: `flock(1)` on Linux, `lockf(1)` on BSD and macOS, or `flock(2)` from your own code.
It needs no PID parsing and no polling, and the kernel cleans up after a crash.
Prefer the supervisor's own guarantee where it exists: a systemd timer will not start a second copy of its service, but note that it coalesces an overrun into an immediate re-run for `OnCalendar=`, and two differently named units doing the same work are not covered.
Downside: a lock excludes only cooperating processes on that host and says nothing about a lost run.

2. Distributed.
A local lock does not cross hosts, and moving a crontab script into a replicated Deployment silently removes the exclusion.
Use a lease in a store designed for it: a Kubernetes `CronJob` with `concurrencyPolicy: Forbid`, an etcd lock session, a database advisory lock, or a workflow engine, and pass a fencing token to the protected resource.
Downside: each adds a dependency whose failure is now a failure of your job.
[[File-Locking-Semantics]] explains why NFS locks do not substitute.

### The trade-off

| Strategy | Failure mode under stress | Cost | Fits |
| :--- | :--- | :--- | :--- |
| Drop | Lost runs go unnoticed | Zero; exit at once | Telemetry, cache warming, polling |
| Queue | Latency grows without bound; bursts when the job catches up; one waiting process per tick | A blocked process per queued tick | Ordered work such as ledger settlement |
| Coalesce | Bursty catch-up; starvation if triggers never stop | A flag, a loop, and the ordering above | Sync jobs, index builds |
| Replace | Work is killed and repeated; a job that never finishes never completes | Wasted work | Only when the old run is worthless |

Every dropped or coalesced run must be observable: a counter, a log line, or an alert.
A silent `flock -n lock cmd || exit 0` hides a degrading dependency until the incident.
Track the ratio of run duration to period as an SLO: when it passes 0.5 the schedule, not the lock, is the bug.
Make the job idempotent first ([[Idempotent-Scripts]]), because every scheduler here can run a job twice or zero times, and add jitter or a randomized delay so a fleet does not fire together ([[Retries-Backoff-and-Jitter]]).
When the job needs retries, dependencies, or a history of runs, stop using cron plus shell and use a workflow engine or a queue.

## Interview questions

> [!question] L5: Why does unlinking a lock file in an exit trap break mutual exclusion when you use `flock(2)`?
>
> > [!success]- Answer
> > A `flock(2)` lock belongs to an inode through an open file description, not to a path.
> > If A holds inode X and the path is removed, B's `open(path, O_CREAT)` creates a new inode Y and locks it without conflict, so both run.
> > The waiter variant is worse: B is blocked on X, A unlinks and releases, B acquires the unlinked X, and a third process creates and locks Y.
> >
> > Follow-up: How does BSD `lockf` avoid it, and what does that cost?

> [!question] L5: What happens to a `* * * * *` cron job that takes 75 seconds?
>
> > [!success]- Answer
> > Cron launches by clock time and does not consult running jobs; cronie's queue holds only the entries due in the current minute.
> > At the 60-second mark a second instance starts while the first is still running, so the two overlap.
> > If the slowness comes from a shared resource, every extra instance makes the others slower and the pile grows.
> >
> > Follow-up: How do you change the crontab entry so a second instance cannot start, and what status do you use for "locked"?

> [!question] L5: Why is `flock -n lock cmd || exit 0` a bad guard?
>
> > [!success]- Answer
> > In the command form `flock` returns the command's own status, and util-linux uses 1 for a conflict by default.
> > A real failure of `cmd` with status 1 is therefore indistinguishable from contention, and the `|| exit 0` hides both.
> > Give contention its own status with `-E` (not available in BusyBox), handle only that status, and count it.
> >
> > Follow-up: How do you do this on BusyBox, which has no `-E`?

> [!question] L6: How does a systemd timer behave when the service overruns the interval, and how would you change it?
>
> > [!success]- Answer
> > The timer activates the service and moves from `TIMER_WAITING` to `TIMER_RUNNING`; it cannot elapse again until the service is inactive, so no second copy starts.
> > For `OnCalendar=` the next elapse is computed from the last trigger, which is in the past after an overrun, so the timer fires again immediately when the service finishes: ticks coalesce into one immediate re-run.
> > `DeferReactivation=yes` (257 and later) or `OnUnitInactiveSec=` count the interval from the end of the run instead.
> >
> > Follow-up: What does `Persistent=true` change after the machine was off for three scheduled triggers, and which timers does it apply to?

> [!question] L6: Predict the output: script 1 runs `exec 9>lock; flock -n 9; /bin/sleep 60 & exit 0`, and right after it exits script 2 runs `exec 9>lock; flock -n 9 || echo LOCKED`.
>
> > [!success]- Answer
> > Script 2 prints `LOCKED`.
> > The backgrounded `sleep` inherited descriptor 9, which refers to the locked open file description, and the lock is released only when all descriptors to it are closed.
> > The lock stays held for up to 60 seconds after script 1 has exited.
> > Script 2's `exec 9>lock` opens a separate description, which conflicts with the first.
> >
> > Follow-up: How would you stop the sleep from inheriting it, and which spelling works in BusyBox?

> [!question] L6: Debug this script: identify the races and failure modes.
> ```sh
> LOCKFILE=/tmp/job.pid
> if [ -f "$LOCKFILE" ]; then
>   PID=$(cat "$LOCKFILE")
>   if kill -0 "$PID" 2>/dev/null; then
>     echo "Job running" && exit 1
>   fi
> fi
> echo "$$" > "$LOCKFILE"
> ```
>
> > [!success]- Answer
> > The check and the write are separate steps, so two starters can both see no live holder and both write; `echo >` truncates and is not exclusive.
> > `kill -0` fails with `EPERM` for a live process owned by another user, so a live holder can be treated as dead, and a reused PID makes a dead holder look alive.
> > `/tmp` with a predictable name allows a planted symlink, and `>` follows it.
> > The script never removes the file, so after one run everything rests on the PID check, and exit 1 for "running" collides with real failures.
> >
> > Follow-up: How would you rewrite this so the acquisition is atomic, and which kernel primitive makes the PID file unnecessary?

> [!question] L6: A laptop was asleep from 22:00 to 08:00. Which of a cron job, an anacron job, a systemd `OnCalendar=` timer with `Persistent=true`, and a launchd `StartCalendarInterval` job that fire hourly runs when it wakes, and how many times?
>
> > [!success]- Answer
> > Cron on a laptop that sleeps simply misses them; cronie replays only small clock jumps (2 to 5 minutes) and a medium jump (6 to 180 minutes) as fixed-time catch-up, and ten hours is a large jump, so only the current minute runs.
> > anacron is day-granular: one run if the stamp is older than the period, however many days passed.
> > systemd triggers the service once at resume for a calendar timer even if several elapses were missed (`systemd.timer(5)`), and `Persistent=true` covers the case where the timer was inactive.
> > launchd starts the job once at wake, because several elapsed intervals are "coalesced into one event".
> >
> > Follow-up: What must be true of the job for one run to be as good as ten?

> [!question] L7+: Explain the differences between `flock(2)`, POSIX process-owned record locks, and OFD locks.
>
> > [!success]- Answer
> > `flock(2)` locks the whole file and is owned by the open file description: shared by `fork` and `dup`, preserved across `execve`, released when the last descriptor to the description closes.
> > POSIX `F_SETLK` locks are owned by the process: not inherited by a child, preserved across `execve`, and removed when the process closes any descriptor for that file.
> > `F_OFD_SETLK` locks have byte ranges like `F_SETLK` but the ownership and lifetime of `flock(2)`; they conflict with process-owned locks, and `flock(1) --fcntl` applies them independently of `flock(2)` locks.
> > OFD locks need Linux 3.15 or a system implementing POSIX.1-2024; the lab helper detects `F_OFD_SETLK` at compile time and reports `UNSUPPORTED` with status 76 where it is missing.
> >
> > Follow-up: Why do threads in one process make process-owned locks a poor fit for a multi-threaded server?

> [!question] L7+: In a Kubernetes CronJob, what happens when more than 100 schedules were missed, and how does `startingDeadlineSeconds` change it?
>
> > [!success]- Answer
> > The controller records a `TooManyMissedTimes` warning and starts a Job only for the most recent missed schedule; earlier ones are never started.
> > If `startingDeadlineSeconds` is set, the controller counts missed schedules only within that window, so for a once-a-minute schedule a 200-second deadline turns a two-hour outage into three counted misses and still starts the latest (the documentation's own example).
> > A value below the 10-second check interval can mean the CronJob is not scheduled.
> > With `Forbid`, a run skipped for concurrency counts as missed.
> >
> > Follow-up: How do `Forbid` and a long-running Job interact with the deadline?

> [!question] L7+: Design a shell worker that must never overlap, must not lose a trigger, and must coalesce 100 triggers into the fewest runs.
>
> > [!success]- Answer
> > Every trigger first creates a pending flag, then tries a non-blocking lock; if the lock is held it exits 0, because the flag is published.
> > The worker holds the lock and loops: consume the flag with a failing-if-absent `rm`, run one pass, and repeat while the flag can be consumed.
> > After the last pass it releases the lock and re-checks the flag; if it is set, it tries the lock again, which closes the window between its last check and the release.
> > With `flock`, take the lock on a descriptor, close it for every child, and bound the number of consecutive passes so a constant stream cannot starve other work.
> >
> > Follow-up: How would you prevent starvation if triggers arrive continuously?

## Related

Prerequisites: [[launchd]]
Next: [[Idempotent-Scripts]]
See also: [[cron]], [[systemd-Timers]], [[File-Locking-Semantics]], [[Locking-and-Stale-Locks]], [[Graceful-Shutdown]], [[Descriptor-Semaphores]], [[Timeouts-in-Scripts]], [[Retries-Backoff-and-Jitter]], [[Cleanup-Traps-and-Re-Raising-Signals]]

## Further reading

- [POSIX.1-2024 Shell Command Language](https://pubs.opengroup.org/onlinepubs/9799919799/utilities/V3_chap02.html): 2.7.2 noclobber atomicity, 2.12 trap timing, 2.15 `exit` and the `EXIT` trap, which every shell lock depends on.
- [POSIX.1-2024 fcntl](https://pubs.opengroup.org/onlinepubs/9799919799/functions/fcntl.html): the normative text for process-owned versus OFD-owned locks.
- [POSIX.1-2024 crontab](https://pubs.opengroup.org/onlinepubs/9799919799/utilities/crontab.html): the rationale that omits the cron daemon, so overlap is unspecified.
- [Linux flock(2)](https://man7.org/linux/man-pages/man2/flock.2.html): ownership by open file description, inheritance, and the NFS emulation.
- [Linux F_OFD_SETLK(2const)](https://man7.org/linux/man-pages/man2/F_OFD_SETLK.2const.html): why process-owned record locks are lost on close and when OFD locks arrived.
- [Linux fs/locks.c](https://raw.githubusercontent.com/torvalds/linux/master/fs/locks.c): `flock_make_lock()`, `locks_remove_file()`, and the `F_OFD_SETLK` path in `fcntl_setlk()`.
- [util-linux flock.1.adoc](https://raw.githubusercontent.com/util-linux/util-linux/master/sys-utils/flock.1.adoc) and [flock.c](https://raw.githubusercontent.com/util-linux/util-linux/master/sys-utils/flock.c): `-n`, `-w`, `-E`, `-o`, `-F`, `--fcntl`, and the fork-and-wait structure.
- [FreeBSD lockf.c](https://raw.githubusercontent.com/freebsd/freebsd-src/main/usr.bin/lockf/lockf.c): the comment that explains the unlink race and why `-k` is recommended.
- [cronie cron.c](https://raw.githubusercontent.com/cronie-crond/cronie/master/src/cron.c), [job.c](https://raw.githubusercontent.com/cronie-crond/cronie/master/src/job.c), and [do_command.c](https://raw.githubusercontent.com/cronie-crond/cronie/master/src/do_command.c): the dispatch loop, the per-minute queue, and the time-jump classes.
- [anacron lock.c](https://raw.githubusercontent.com/cronie-crond/cronie/master/anacron/lock.c): timestamp locking and day-delta logic.
- [systemd timer.c](https://raw.githubusercontent.com/systemd/systemd/main/src/core/timer.c) and [systemd.timer(5)](https://www.freedesktop.org/software/systemd/man/latest/systemd.timer.html): the timer state machine, `Persistent=`, and `DeferReactivation=`.
- [Kubernetes CronJob documentation](https://kubernetes.io/docs/concepts/workloads/controllers/cron-jobs/): concurrency policy, missed schedules, and the 100-miss rule.
