---
type: concept
track: [sde, distinguished]
level:
status: solid
last_reviewed:
sources:
  - "https://man7.org/linux/man-pages/man5/systemd.timer.5.html"
  - "https://man7.org/linux/man-pages/man7/systemd.time.7.html"
  - "https://man7.org/linux/man-pages/man2/timerfd_create.2.html"
  - "https://github.com/systemd/systemd/blob/main/src/core/timer.c"
  - "https://github.com/systemd/systemd/blob/main/src/shared/calendarspec.c"
  - "https://github.com/systemd/systemd/blob/main/src/libsystemd/sd-event/sd-event.c"
  - "https://github.com/systemd/systemd/blob/main/src/basic/time-util.c"
  - "https://bugzilla.redhat.com/show_bug.cgi?id=1941335"
  - "https://github.com/systemd/systemd/issues/6036"
  - "https://pubs.opengroup.org/onlinepubs/9799919799/utilities/crontab.html"
  - "https://pubs.opengroup.org/onlinepubs/9799919799/utilities/contents.html"
  - "https://github.com/systemd/systemd/blob/main/src/libsystemd/sd-event/event-source.h"
  - "https://github.com/systemd/systemd/blob/main/src/core/manager.c"
  - "https://github.com/systemd/systemd/blob/main/src/basic/time-util.h"
  - "https://github.com/systemd/systemd/blob/main/man/systemd.timer.xml"
  - "https://github.com/systemd/systemd/blob/main/meson_options.txt"
  - "https://man7.org/linux/man-pages/man5/systemd.exec.5.html"
  - "https://man7.org/linux/man-pages/man5/systemd-system.conf.5.html"
  - "https://github.com/systemd/systemd/pull/19075"
  - "https://github.com/systemd/systemd/pull/24131"
  - "https://salsa.debian.org/apt-team/apt/-/blob/main/debian/apt-daily.timer"
  - "https://github.com/util-linux/util-linux/blob/master/sys-utils/fstrim.timer"
  - "https://man.openbsd.org/crontab.5"
  - "https://github.com/systemd/systemd/blob/main/NEWS"
  - "https://github.com/systemd/systemd/blob/main/man/systemctl.xml"
  - "https://github.com/systemd/systemd/blob/main/man/systemd-analyze.xml"
---

# systemd Timers

> [!summary] Claim
> systemd timers replace the blind, uncoordinated polling of cron with Linux kernel timerfd file descriptors multiplexed in an epoll event loop, enforcing concurrency control across cgroup boundaries and coalescing wake-ups to reduce CPU idle-state exits.

Part of [Concurrency and Scheduling](README.md) in [Shell and Unix Engineering](../README.md).

## TL;DR

- Mechanism: systemd dispatches scheduled units through Linux `timerfd_create(2)` timers registered in the `sd-event` epoll loop, triggering matching `.service` units via transactional job queues rather than child forks.
- Rule: Always pair an `OnCalendar=` or monotonic timer with a `Type=oneshot` service without `RemainAfterExit=yes`, and configure jitter with `RandomizedDelaySec=` to prevent fleet-wide thundering herds.
- Trap: Setting `RemainAfterExit=yes` on the triggered service leaves the unit in `active (exited)`, so the timer never sees it deactivate, stays in its running state, and never schedules another elapse (`systemd.timer(5)`: such services "will only be activated once").
- Portability fact: systemd timers are exclusive to Linux systems running systemd; macOS relies on `launchd` CalendarInterval dictionaries, and BSD or minimal Linux systems rely on `cron`.
- When not to use it: Do not use systemd timers for sub-millisecond precision loops, cluster-wide consensus scheduling across nodes, or environments lacking systemd PID 1 such as lightweight Docker containers.

## Mental model

```mermaid
graph TD
    subgraph Sched["Kernel & Hardware Clocks"]
        RT["CLOCK_REALTIME / CLOCK_REALTIME_ALARM<br/>(Wall-clock calendar time)"]
        MONO["CLOCK_MONOTONIC / CLOCK_BOOTTIME_ALARM<br/>(Boot & monotonic time)"]
    end

    subgraph Loop["systemd PID 1 sd-event Engine"]
        TFD["timerfd_create(2) / timerfd_settime(2)<br/>(Multiplexed timer file descriptors)"]
        COAL["sleep_between() Coalescing Engine<br/>(Aligns wake-ups by boot ID & accuracy window)"]
        EPOLL["epoll_wait(2)<br/>(Event loop dispatch)"]
    end

    subgraph Unit["Unit State Machine & Control"]
        TUNIT["Timer Unit (foo.timer)<br/>State: TIMER_WAITING -> TIMER_RUNNING"]
        STAMP["Stamp File (/var/lib/systemd/timers/stamp-foo.timer)<br/>(Persistent=yes catch-up tracking)"]
        JOB["Manager Job Queue<br/>JOB_START (JOB_REPLACE)"]
        SUNIT["Service Unit (foo.service)<br/>cgroup v2 Execution Boundary"]
    end

    RT --> TFD
    MONO --> TFD
    TFD --> COAL
    COAL --> EPOLL
    EPOLL -->|timer_dispatch()| TUNIT
    TUNIT -->|touch_file()| STAMP
    TUNIT -->|manager_add_job()| JOB
    JOB -->|ExecStart / cgroup fork| SUNIT
    SUNIT -.->|timer_trigger_notify() on inactive| TUNIT
```

The service manager programs Linux kernel timers via `timerfd_create(2)` and `timerfd_settime(2)` using either monotonic or realtime clock sources.
The internal `sleep_between()` engine computes the next wake-up timestamp inside an accuracy window defined by `AccuracySec=` and offsets it with a perturbation value derived from the boot ID (machine ID as fallback) to coalesce wake-ups across services.
When `epoll_wait(2)` unblocks, the event loop dispatches `timer_dispatch()`, transitioning the `.timer` unit from `TIMER_WAITING` to `TIMER_RUNNING`.
If `Persistent=yes` is configured, the manager touches a disk stamp file in `/var/lib/systemd/timers/` to record the dispatch timestamp.
The manager then inserts a `JOB_START` transaction into its dependency job queue for the corresponding `.service` unit.
The service runs within its own cgroup v2 boundary, and executions cannot overlap: the timer does not elapse again while it waits in `TIMER_RUNNING`, and a start job against an already active unit leaves it running rather than spawning a second instance (`systemd.timer(5)`).
Finally, when the service unit deactivates, `timer_trigger_notify()` signals the timer unit to calculate its next elapse time and rearm the event loop.

## How it works

At the system call boundary, systemd timers abandon the legacy daemon architecture seen in `cron(8)`.
In POSIX systems, `crontab(1)` `(POSIX.1-2024 XCU 3 Utilities, crontab)` schedules jobs that run under `sh`, and any output not redirected "shall be mailed, via an implementation-defined method, to the user"; the standard leaves the daemon itself unspecified, and common implementations (Vixie cron and its descendants) wake once a minute, check spool directories, and fork each job under `/bin/sh -c`.
Because cron executes outside the system supervisor, jobs escape cgroup resource limits, leak orphaned background processes upon parent termination, and fail silently when disk space or mail queues exhaust.

Linux systemd implements timers directly inside PID 1 using the Linux `timerfd` subsystem.
When a `.timer` unit loads, the manager does not allocate a dedicated file descriptor for that unit.
Instead, the `sd-event` event library (`src/libsystemd/sd-event/sd-event.c`) lazily creates one kernel timer file descriptor per clock domain in use via `timerfd_create(clock, TFD_NONBLOCK | TFD_CLOEXEC)` (`event_setup_timer_fd()`, `sd-event.c:1473`).
Line numbers in this note refer to systemd `main` at commit `a8ae4937` (2026-11-28) and drift with every commit; the function names are the stable anchors.
Five clock domains are supported (`sd-event.c:127`): `CLOCK_REALTIME`, `CLOCK_MONOTONIC`, `CLOCK_BOOTTIME`, `CLOCK_REALTIME_ALARM`, and `CLOCK_BOOTTIME_ALARM`.
The alarm clocks require the `CAP_WAKE_ALARM` Linux capability and instruct the kernel and RTC hardware to wake the machine from suspend-to-RAM states when configured with `WakeSystem=yes` (`timer.c:576`).

For each clock domain, PID 1 maintains two priority queues sorted as binary heaps (`struct clock_data`, `src/libsystemd/sd-event/event-source.h:155`): `d->earliest`, sorted by the earliest permissible elapse timestamp, and `d->latest`, sorted by the latest permissible timestamp (`next + accuracy_usec`).
When the manager recomputes schedule deadlines in `event_arm_timer()` (`sd-event.c:3728`), it extracts the heap roots:
`a = prioq_peek(d->earliest)` and `b = prioq_peek(d->latest)`.
It then passes the window `[a, b]` into the wake-up coalescing function `sleep_between(e, a, b)` (`sd-event.c:3648`).

```c
/* Simplified excerpt from src/libsystemd/sd-event/sd-event.c */
static usec_t sleep_between(sd_event *e, usec_t a, usec_t b) {
        usec_t c;
        if (a <= 0) return 0;
        if (b <= a + 1) return a;
        initialize_perturb(e);

        c = (b / USEC_PER_MINUTE) * USEC_PER_MINUTE + e->perturb;
        if (c >= b) {
                if (c < USEC_PER_MINUTE) return b;
                c -= USEC_PER_MINUTE;
        }
        if (c >= a) return c;

        c = (b / (USEC_PER_SEC * 10)) * (USEC_PER_SEC * 10) + (e->perturb % (USEC_PER_SEC * 10));
        if (c >= b) {
                if (c < USEC_PER_SEC * 10) return b;
                c -= USEC_PER_SEC * 10;
        }
        if (c >= a) return c;

        c = (b / USEC_PER_SEC) * USEC_PER_SEC + (e->perturb % USEC_PER_SEC);
        if (c >= b) {
                if (c < USEC_PER_SEC) return b;
                c -= USEC_PER_SEC;
        }
        if (c >= a) return c;

        c = (b / (USEC_PER_MSEC * 250)) * (USEC_PER_MSEC * 250) + (e->perturb % (USEC_PER_MSEC * 250));
        if (c >= b) {
                if (c < USEC_PER_MSEC * 250) return b;
                c -= USEC_PER_MSEC * 250;
        }
        if (c >= a) return c;

        return b;
}
```

The excerpt drops the source's `assert()` calls, its `_unlikely_()` hints, and its early `if (a >= USEC_INFINITY) return USEC_INFINITY;` guard; the four alignment tiers (minute, 10 s, 1 s, 250 ms) are verbatim in structure.

The `sleep_between()` algorithm synchronizes CPU wake-ups across independent services to prevent processors from frequently leaving low-power C-states.
The perturbation value `e->perturb` is computed once during initialization (`sd-event.c:1440`):
`e->perturb = (id.qwords[0] ^ id.qwords[1]) % USEC_PER_MINUTE` (`sd-event.c:1453`), using the 128-bit boot ID, or the machine ID if the boot ID cannot be read (for example before `/proc` is mounted), or 0 if neither is available.
This ensures all timers on a given system coalesce toward the same microsecond boundary within a minute, while different physical servers across a network wake up at varied offsets to prevent synchronized network bursts.
The coalesced deadline `t` is then committed to the kernel via `timerfd_settime(d->fd, TFD_TIMER_ABSTIME, &its, NULL)` (`sd-event.c:3779`).

Timer specifications are split into monotonic expressions and calendar expressions (`systemd.timer(5)`).
Monotonic timers evaluate elapsed time relative to fixed state transitions in the system lifecycle:
- `OnActiveSec=`: relative to the activation time of the `.timer` unit itself (`UNIT(t)->inactive_exit_timestamp`).
- `OnBootSec=`: relative to machine boot, implemented as base 0 on the timer's monotonic clock (`CLOCK_MONOTONIC`, or `CLOCK_BOOTTIME` with `WakeSystem=yes`); inside a container it is mapped to `OnStartupSec=` (`timer_enter_waiting()`, `timer.c:486`).
- `OnStartupSec=`: relative to PID 1 initialization time (critical for per-user `systemd --user` instances where user login occurs long after machine boot).
- `OnUnitActiveSec=`: relative to the timestamp when the triggered `.service` left the inactive state, or the last trigger if later (`MAX(trigger->inactive_exit_timestamp, t->last_trigger)`, `timer.c:502`).
- `OnUnitInactiveSec=`: relative to the timestamp when the triggered `.service` last entered the inactive state, or the last trigger if later (`MAX(trigger->inactive_enter_timestamp, t->last_trigger)`, `timer.c:509`).

Calendar timers evaluate repetitive wall-clock specifications (`systemd.time(7)`) configured with `OnCalendar=`.
The string grammar parses through `calendar_spec_from_string_full()` (`src/shared/calendarspec.c:870`), supporting components:
`Weekday Year-Month-Day Hour:Minute:Second [Timezone]`.
Calendar calculations run through `calendar_spec_next_usec()` (`calendarspec.c:1505`), which converts current time to broken-down calendar components, advances fields iteratively, and detects schedule convergence.
To prevent infinite loops in edge cases where field advancement fails to converge (the triggering case was a time zone with a negative DST save value, Europe/Dublin; month-end `~` offsets such as `*-02~03` and DST transitions are the other classic non-monotonic inputs), `find_next()` enforces a hard safety limit:
`#define MAX_CALENDAR_ITERATIONS 1000` (`calendarspec.c:1335`).
Exceeding this boundary aborts evaluation with synthetic errno `EDEADLK` and the log line `Infinite loop in calendar calculation` (`calendarspec.c:1470`), added by systemd PR #19075 (merged 2021-03-23) in response to Red Hat Bugzilla 1941335.

When `Persistent=true` is set on an `OnCalendar=` timer, systemd tracks historical execution across system shutdowns.
During unit configuration (`timer_setup_persistent()`, `src/core/timer.c:131`), PID 1 creates a stamp path:
`/var/lib/systemd/timers/stamp-foo.timer` for system services, or
`$XDG_DATA_HOME/systemd/timers/stamp-foo.timer` (`~/.local/share/systemd/timers/stamp-foo.timer`) for user services.
When `timer_start()` executes (`timer.c:689`), systemd issues `stat(2)` against this stamp file.
If the file exists, it loads `st_mtim` as `t->last_trigger.realtime`.
If the timestamp is in the future relative to the current clock, PID 1 logs `Not using persistent file timestamp ... as it is in the future.` and ignores it (`timer.c:717`), a guard against a clock that was set backwards.
If no stamp file exists, `timer_start()` creates one, so the first run is never treated as missed.
If the timestamp is in the past, `timer_enter_waiting()` computes the next calendar elapse after `last_trigger`.
If that next elapse timestamp is less than or equal to `now()`, the scheduled event was missed while the timer was inactive (typically while the system was powered down), and the timer elapses immediately, still subject to `RandomizedDelaySec=` (`systemd.timer(5)`, `Persistent=`).
Whenever the service starts, `timer_enter_running()` updates the file timestamp using `touch_file(t->stamp_path, ...)` (`timer.c:680`).
Running `systemctl clean --what=state foo.timer` invokes `timer_clean()` (`timer.c:902`), which unlinks the stamp file.

Jitter is controlled via two primary directives in the `[Timer]` section:
- `RandomizedDelaySec=`: adds a pseudorandom delay `random_u64() % RandomizedDelaySec`, drawn afresh before each iteration, to the computed trigger time (`add_random_delay()`, `timer.c:362`).
- `FixedRandomDelay=yes` (systemd 247): derives a deterministic delay from a 64-bit SipHash-2-4 digest keyed with a fixed 128-bit key (`timer_get_fixed_delay_hash()`, `timer.c:171`).
The hash digests the 128-bit machine ID (all zeros if it cannot be read), manager mode boolean, the manager's UID, and the unit ID string.
Because the hash output is constant on a single machine, a given timer unit elapses at the exact same deterministic offset day after day, while neighboring machines in a cluster execute at varied offsets, preventing fleet-wide thundering herds without day-to-day schedule instability.
The `RandomizedOffsetSec=` directive (added in systemd 258, `systemd.timer(5)`) adds a stable, deterministic offset (derived the same way as `FixedRandomDelay=`) to every `OnCalendar=` elapse with no regard to manager startup time, so it preserves the calendar cadence across reboots where `RandomizedDelaySec=` would restart its delay.

When a timer elapses, `timer_dispatch()` (`timer.c:804`) advances unit state from `TIMER_WAITING` to `TIMER_RUNNING`.
It invokes `manager_add_job(m, JOB_START, trigger, JOB_REPLACE, &error, &job)` (`timer.c:668`).
This design establishes built-in concurrency control.
If the target service is already active (`UNIT_ACTIVE` or `UNIT_ACTIVATING`), systemd's transaction engine recognizes that the unit is already in the desired state.
No secondary service instance is spawned ("it is not restarted, but simply left running", `systemd.timer(5)`), eliminating process overlap without external lock files like `flock(1)`.
The timer unit remains in `TIMER_RUNNING` throughout the duration of the service's execution.
When the service process terminates, PID 1 reaps the cgroup and triggers `timer_trigger_notify()` (`timer.c:815`).
Upon receiving notification that the triggered unit transitioned to `UNIT_INACTIVE` or `UNIT_FAILED`, the timer transitions back to `TIMER_WAITING` and rearms the kernel timerfd.
A triggered unit that never deactivates (a `RemainAfterExit=yes` service, a target) therefore pins the timer in `TIMER_RUNNING`, and `timer_dispatch()` ignores elapses outside `TIMER_WAITING`.
If `DeferReactivation=yes` is set (systemd 257, `timer.c:406`), the next calendar interval is calculated from the later of the service's deactivation timestamp (`inactive_enter_timestamp`) and the last trigger time, rather than from the last trigger alone, so an overrunning job does not retrigger immediately on completion.

PID 1 monitors system wall-clock adjustments through a dedicated realtime timerfd configured with the `TFD_TIMER_CANCEL_ON_SET` flag (`manager_setup_time_change()`, `manager.c:397`, which uses `time_change_fd()` in `src/basic/time-util.c`).
When the system clock steps forward or backward (via NTP or `clock_settime(2)`), the kernel cancels this timerfd and returns `ECANCELED`.
PID 1 dispatches `manager_dispatch_time_change_fd()` (`manager.c:3554`), iterating through all active units and calling `timer_time_change()` (`timer.c:863`).
If the clock stepped backward so that the last trigger now lies in the future, systemd clamps `t->last_trigger.realtime = now(CLOCK_REALTIME)` (`timer.c:875`) and recalculates upcoming schedules; this, together with the calendar rebase in `timer_enter_waiting()` from systemd PR #24131 (2022), is the fix for the stale-schedule bug reported as systemd issue #6036.
Simultaneously, PID 1 places an inotify watch on `/etc/localtime` (`manager_setup_timezone_change()`, `manager.c:445`; events land in `manager_dispatch_timezone_change()`, `manager.c:3572`).
When symlinks change, `manager_dispatch_timezone_change()` invokes `tzset(3)` and recalculates all `OnCalendar=` deadlines against the updated timezone rules.

## Numbers and limits

All values verified against systemd source code (`main` at commit `a8ae4937`, 2026-11-28) and its man pages `(as of 2026-11)`.

| Metric / Parameter | Value / Limit | Scope / Location | Source |
| :--- | :--- | :--- | :--- |
| Default `AccuracySec=` | `1min` (60,000,000 usec) | Global default for timer slack | `systemd-system.conf(5)` (`DefaultTimerAccuracySec=`); `manager.c:5584` |
| Supported Timerfd Clocks | 5 clock domains | `CLOCK_REALTIME`, `MONOTONIC`, `BOOTTIME`, `REALTIME_ALARM`, `BOOTTIME_ALARM` | `sd-event.c:127` |
| Timerfd Descriptors in PID 1 | 1 per active clock domain | Kernel file descriptors multiplexed across all units | `sd-event.c:130-134` |
| Coalescing Step Tiers | 4 tiers | 60 s, 10 s, 1 s, 250 ms | `sd-event.c:3681-3720` |
| Perturbation Offset Range | `[0, 59999999]` usec | Modulo `USEC_PER_MINUTE` over Boot ID hash | `sd-event.c:1453` |
| Calendar Iteration Limit | 1000 iterations | Aborts with synthetic `EDEADLK` | `calendarspec.c:1335` |
| Calendar Subsecond Precision | 6 decimal places (`1us`) | Microsecond parsing resolution | `systemd.time(7)` "Calendar Events" ("All fractions are rounded to 6 decimal places") |
| Maximum 64-bit Calendar Timestamp | `253402214399000000` usec | Thu 9999-12-30 23:59:59 UTC | `time-util.h:259` (`USEC_TIMESTAMP_FORMATTABLE_MAX_64BIT`) |
| Maximum 32-bit Calendar Timestamp | `INT32_MAX * 10^6 - 86400 * 10^6` usec | Year 2038 boundary minus one day | `time-util.h:263` (`USEC_TIMESTAMP_FORMATTABLE_MAX_32BIT`) |
| Fixed Delay Hash Key | 16 bytes (128 bits) | SipHash-2-4 initialization key | `timer.c:172` (`hash_key`) |
| Default `RandomizedDelaySec=` | `0` (disabled) | Jitter disabled unless configured | `timer.5` (`RandomizedDelaySec=`) |
| Default Service Stop Timeout | 90 seconds | Grace period before `SIGKILL` | `systemd-system.conf(5)` (`DefaultTimeoutStopSec=`); build default `default-timeout-sec` in `meson_options.txt`, which distributions may change |
| Persistent Stamp Path (System) | `/var/lib/systemd/timers/stamp-*` | Root filesystem persistence | `timer.c:146` |
| Persistent Stamp Path (User) | `~/.local/share/systemd/timers/stamp-*` | XDG data directory persistence | `timer.c:161` |

## Portability

The table below contrasts how timer execution, scheduling capabilities, and process containment behave across shells, operating systems, and init systems `(as of 2026-11)`.

| Environment / Shell | Native Scheduler | Timer Primitive | Process Containment | Jitter / Coalescing | Missed Run Recovery |
| :--- | :--- | :--- | :--- | :--- | :--- |
| Linux systemd (bash, dash, zsh) | systemd PID 1 | `.timer` units via `timerfd_create(2)` | Strict cgroup v2 (`cgroup.procs`); cgroup v1 support was removed in systemd 258 | Native (`RandomizedDelaySec=`, `sleep_between()`) | State file (`Persistent=true`) |
| Linux OpenRC / sysvinit | cron / OpenRC loop | `crontab(1)`, daemon wakes once a minute | None (orphans reparented to PID 1) | Manual `sleep $((RANDOM \% N))` (`RANDOM` is not in POSIX sh or dash; `%` must be escaped because POSIX crontab turns an unescaped `%` into a newline) | Requires anacron |
| Alpine Linux (BusyBox) | BusyBox `crond` | `crontab` minute polling | None (process group only) | Manual shell wrappers | None in default BusyBox crond |
| FreeBSD / OpenBSD | Cron (`cron(8)`) | Vixie-cron-derived crontab | None (process group only) | None on FreeBSD; OpenBSD `crontab(5)` accepts `~` for a random field value chosen when the table loads | None |
| macOS (bash 3.2, zsh) | `launchd` | `launchd.plist` (`StartCalendarInterval`) | Mach launchd jobs / posix_spawn | None for `StartCalendarInterval` | Built in: a job missed while the Mac slept runs on wake, multiple missed intervals coalesced into one run (`launchd.plist(5)`) |
| POSIX.1-2024 Shell Standard | `crontab(1)` | Minute-resolution calendar fields | Unspecified (detached subshells) | Unspecified | Unspecified |
| `timer-model.sh` (Shell Model) | Any POSIX shell | awk civil calendar arithmetic | Subshell execution | Line-for-line port of `sleep_between()` (all four tiers) | Models `Persistent=true` catchup |

Only the last row is proven by the lab; the other rows rest on the cited man pages and source files.

Shell-specific divergences during service execution:
When systemd terminates an unresponsive script on timeout (`TimeoutStopSec=`), it delivers `SIGTERM`, waits, and then delivers `SIGKILL` across the entire cgroup (the default `KillMode=control-group`).
systemd itself records the result as `status=15/TERM`; the shell-visible exit status appears when a shell inside `ExecStart=` waits on a child that was killed.
That status is `128 + 15 = 143` in dash, bash 3.2, modern bash, zsh, mksh, and BusyBox ash, as measured in the shell matrix.
In ksh93, the status is `256 + 15 = 271`.
In yash, the status is `384 + 15 = 399`.
Furthermore, unit configuration files reject tilde paths in `ExecStart=`: passing `ExecStart=~/bin/backup.sh` fails unit validation because systemd does not execute a shell parser over unit directives; scripts must specify absolute binary paths such as `/usr/local/bin/backup.sh` or `/bin/sh -c '~/bin/backup.sh'`.

## Worked example

The test suite in [lab](../labs/15-systemd-timers/) models systemd's calendar parsing, timerfd wake-up coalescing, and persistent catch-up arithmetic in portable shell and awk.
The script `labs/15-systemd-timers/timer-model.sh` mirrors `calendar_spec_next_usec()` (`calendarspec.c`), `timer_start()` (`timer.c`), and `sleep_between()` (`sd-event.c`).

```bash
# Simplified excerpt from labs/15-systemd-timers/timer-model.sh
# Usage:
#   timer-model.sh shorthand NAME
#   timer-model.sh next 'SPEC' EPOCH
#   timer-model.sh span 'SPAN'
#   timer-model.sh sleep-between A B PERTURB
#   timer-model.sh catchup 'SPEC' STAMP NOW

mode=${1-}
shift
exec "${AWK:-awk}" -v mode="${mode}" -v a1="${1-}" -v a2="${2-}" -v a3="${3-}" '
# sleep_between: a line-for-line port of sleep_between() in sd-event.c (values in microseconds)
function sleep_between(a, b, perturb,   c, MIN, TEN, SEC, Q) {
  MIN = 60000000; TEN = 10000000; SEC = 1000000; Q = 250000
  if (a <= 0) return 0
  if (b <= a + 1) return a
  c = floor(b / MIN) * MIN + perturb
  if (c >= b) { if (c < MIN) return b; c -= MIN }
  if (c >= a) return c
  c = floor(b / TEN) * TEN + (perturb % TEN)
  if (c >= b) { if (c < TEN) return b; c -= TEN }
  if (c >= a) return c
  c = floor(b / SEC) * SEC + (perturb % SEC)
  if (c >= b) { if (c < SEC) return b; c -= SEC }
  if (c >= a) return c
  c = floor(b / Q) * Q + (perturb % Q)
  if (c >= b) { if (c < Q) return b; c -= Q }
  if (c >= a) return c
  return b
}
'
```

The excerpt omits the lab's `floor()` helper, its calendar and span parsers, and the mode dispatch.
The lab's bats tests pin all four coalescing tiers (minute, 10 s, 1 s, 250 ms), the fallback to `b`, and the guard clauses of `sleep_between()` with exact expected values.
Running the model once on the macOS host (`/bin/sh`, system `awk`) printed the following; it reproduces systemd's arithmetic for these UTC, whole-second inputs, not a live systemd:

```console
$ ./labs/15-systemd-timers/timer-model.sh shorthand daily
*-*-* 00:00:00

$ ./labs/15-systemd-timers/timer-model.sh epoch '2026-11-21 00:00:00'
1795219200

$ ./labs/15-systemd-timers/timer-model.sh next daily 1795219200
1795305600 Sun 2026-11-22 00:00:00

$ ./labs/15-systemd-timers/timer-model.sh span '1h 30min'
5400000000

$ ./labs/15-systemd-timers/timer-model.sh sleep-between 1000000 60000000 12345678
12345678

$ ./labs/15-systemd-timers/timer-model.sh catchup daily 1795132800 1795220000
fire next=Sun 2026-11-22 00:00:00
```

Deploying a production systemd timer requires two files: a service unit describing execution parameters and a timer unit describing scheduling conditions.

```ini
# /etc/systemd/system/backup.service
[Unit]
Description=Database Backup Service
Documentation=man:backup(8)

[Service]
Type=oneshot
ExecStart=/usr/local/bin/backup-database.sh
TimeoutStopSec=1800
ProtectSystem=strict
ProtectHome=yes
PrivateTmp=yes
```

```ini
# /etc/systemd/system/backup.timer
[Unit]
Description=Nightly Database Backup Timer
Documentation=man:backup(8)

[Timer]
OnCalendar=*-*-* 02:00:00
AccuracySec=5min
RandomizedDelaySec=30min
FixedRandomDelay=yes
Persistent=true

[Install]
WantedBy=timers.target
```

To activate the timer, reload systemd configurations and enable the timer unit:

The `list-timers` row below is illustrative, not captured output: the column layout follows the `systemctl list-timers` example in `systemctl(1)`, and the times are constructed to be consistent with a 02:00 schedule plus up to 30 min of jitter (as of 2026-11).

```console
# systemctl daemon-reload
# systemctl enable --now backup.timer
# systemctl list-timers backup.timer
NEXT                         LEFT          LAST                         PASSED  UNIT          ACTIVATES
Sun 2026-11-22 02:18:42 UTC  15h left      Sat 2026-11-21 02:18:42 UTC  9h ago  backup.timer  backup.service
```

## Pitfalls

> [!warning] The RemainAfterExit Trap on Oneshot Services
> Trigger: Configuring `RemainAfterExit=yes` inside a `Type=oneshot` service triggered by a `.timer` unit.
> Symptom: The timer fires successfully on its first scheduled interval and never again; `journalctl -u foo.service` shows no new runs because the unit remains permanently in `active (exited)` state, and the timer, which only rearms when its trigger deactivates (`timer_trigger_notify()`), stays `active (running)` with no next elapse in `systemctl list-timers`.
> Fix: Remove `RemainAfterExit=yes` or explicitly configure `RemainAfterExit=no` in the triggered service so the unit transitions back to `inactive` immediately upon process completion, letting the timer return to `TIMER_WAITING` and schedule the next elapse.

> [!warning] Fleet-Wide Thundering Herd on Shared Infrastructure
> Trigger: Configuring identical calendar schedules (such as `OnCalendar=daily` or `*-*-* 00:00:00`) across hundreds or thousands of instances without configuring jitter.
> Symptom: Massive spikes in CPU utilization, database connection pools, network egress, and package mirror congestion precisely at 00:00:00 UTC, causing cascaded network timeouts.
> Real Incident: Distributions ship their fleet-wide timers with wide jitter: Debian's `apt-daily.timer` pairs `OnCalendar=*-*-* 6,18:00` with `RandomizedDelaySec=12h`, and util-linux's `fstrim.timer` pairs `OnCalendar=weekly` with `RandomizedDelaySec=100min` (both unit files as of 2026-11).
> Fix: Specify `RandomizedDelaySec=` with a broad window (e.g. `RandomizedDelaySec=30m` or `12h`) and enable `FixedRandomDelay=yes` so each machine computes a stable, distinct execution slot via SipHash.

> [!warning] Calendar Iteration Safety Valve Lockup (Bugzilla 1941335)
> Trigger: A calendar expression whose next-elapse search fails to converge; the real case was an ordinary schedule evaluated in a time zone with a negative DST save value (Europe/Dublin), and month-end `~` offsets and DST boundaries are the other inputs that break monotonic field advancement.
> Symptom: Before the fix, PID 1 spun in the calculation and stopped responding (hung `systemctl`, zombie processes, failed boots); since the fix, PID 1 logs `Infinite loop in calendar calculation` with synthetic errno `EDEADLK` and the timer fails instead.
> Real Incident: On 2021-03-21, Fedora 33 machines (systemd 246.10) set to Europe/Dublin became unusable or failed to boot when `raid-check.timer` started, and the reported recovery was booting with `systemd.mask=raid-check.timer` on the kernel command line (Red Hat Bugzilla 1941335; fixed upstream by systemd PR #19075, merged 2021-03-23).
> Fix: Validate calendar expressions before deployment using `systemd-analyze calendar --iterations=10 'EXPRESSION'` (the `--iterations=` option exists since systemd 242) to confirm convergence, and ensure systems run systemd releases containing the `MAX_CALENDAR_ITERATIONS 1000` limit.

> [!warning] Backwards Wall-Clock Skew Stalling Calendar Timers (GitHub Issue #6036)
> Trigger: An abrupt backward step of the system realtime clock (caused by manual administrative clock adjustment, virtualization clock synchronization, or unslewable NTP steps).
> Symptom: The timer's internal `last_trigger` timestamp remains in the newly created future; `calendar_spec_next_usec()` computes subsequent intervals relative to that future anchor, causing `systemctl list-timers` to display stale dates and halting executions until real time catches up to the old timestamp (systemd GitHub issue #6036).
> Fix: Deploy systemd versions where `timer_time_change()` clamps future timestamps to `now(CLOCK_REALTIME)` and `timer_enter_waiting()` rebases calendar timers on a time change (systemd PR #24131, merged 2022-08-08; a further clamp of a future calendar base landed on `main` in 2026-07), enforce NTP slew adjustments rather than clock steps via `adjtime(2)`, or restart the timer unit via `systemctl restart foo.timer` to reset runtime state.

> [!warning] Timer Activation Without Unit File Installation
> Trigger: Running `systemctl enable foo.service` instead of `systemctl enable foo.timer`, or placing `[Install]` directives inside the `.service` rather than the `.timer`.
> Symptom: The service runs once at system boot during `multi-user.target` startup and never executes again according to the scheduled calendar interval.
> Fix: Keep the `.service` file free of `[Install]` sections, place `[Install]\nWantedBy=timers.target` exclusively in the `.timer` file, and activate via `systemctl enable --now foo.timer`.

## Security and robustness

Systemd timers provide security and sandboxing boundaries impossible to achieve with traditional cron daemons.
In standard cron configurations, `/etc/crontab` and `/etc/cron.d/*` execute scripts as root in an ambient environment with full machine privileges.
Cron daemons provide no isolation primitives, meaning a compromised or misbehaving script can saturate disk bandwidth, allocate memory without bound, or modify host filesystems.

Under systemd, all scheduled workloads run within dedicated `.service` units governed by Linux cgroups v2.
This architecture enables deep defense-in-depth isolation directly in the service definition:
- Filesystem sandboxing: `ProtectSystem=strict` mounts the entire file system hierarchy read-only except the API file systems `/dev`, `/proc`, and `/sys` (`ProtectSystem=full` covers only `/usr`, the boot loader directories, and `/etc`), so writable paths must be granted with `ReadWritePaths=` or `StateDirectory=`; `ProtectHome=yes` renders `/home`, `/root`, and `/run/user` inaccessible; `PrivateTmp=yes` creates an isolated mount namespace for `/tmp` and `/var/tmp`.
- Privilege reduction: `NoNewPrivileges=yes` ensures the service and its children can never gain privileges through `execve()` (setuid and setgid bits and file capabilities stop taking effect); `CapabilityBoundingSet=` drops unnecessary Linux capabilities (e.g., dropping `CAP_NET_RAW` and `CAP_SYS_ADMIN`); `DynamicUser=yes` allocates a temporary UID/GID from the range 61184-65519 that is released when the service stops (`systemd.exec(5)`).
- Resource containment: `MemoryMax=512M` enforces strict out-of-memory ceilings; `CPUQuota=50%` bounds processor consumption; `TasksMax=100` prevents fork bomb exploits from destabilizing the host.
- Environmental determinism: Systemd assembles each service's environment from the manager's own block plus `Environment=` and `EnvironmentFile=` (`systemd.exec(5)`, "Environment Variables in Spawned Processes") instead of inheriting the environment of whoever ran `systemctl`, which removes accidental dependence on an administrator's login shell; cron also uses a minimal environment, so the gain is that every variable is declared in the unit and visible with `systemctl show -p Environment`.

Persistent state security is enforced by restricting stamp file writes to root-controlled state paths (`/var/lib/systemd/timers/`).
Because unprivileged users cannot write to this directory, local attackers cannot spoof timestamps to bypass scheduled security audits or induce denial of service through repeated catch-up executions.
For user services (`systemctl --user`), timestamps reside inside the user's private data hierarchy (`$XDG_DATA_HOME/systemd/timers/`), bounded by standard Unix file permissions.

## The principal's view

Staff-plus engineers evaluate scheduling through the lens of failure domains, telemetry observability, and lifecycle containment.
The decision to adopt systemd timers versus alternative scheduling architectures depends on whether the workload boundary is single-node host maintenance or multi-node distributed consensus.

For single-node Linux systems, systemd timers strictly obsolete cron.
Cron is an architectural relic: it lacks cgroup isolation, spawns unmonitored processes that survive parent death, offers zero native jitter control, and routes failure alerts exclusively to unread local mail spools.
Systemd timers solve these problems at the kernel interface:
PID 1 multiplexes kernel timerfds to reduce CPU wake-ups, bounds scripts within cgroup slices, enforces execution serialization without lockfiles, and surfaces structured failure metrics through `journald` and D-Bus APIs queryable by monitoring agents like Prometheus `node_exporter`.

However, systemd timers must not be misused as a cluster scheduler.
Systemd has zero awareness of cluster topology, distributed transactions, leader election, or high availability.
If a scheduled task requires cross-node deduplication, dependency graphs across services, dynamic parameters, or retry state machines across hardware failures, node-local timers are the wrong abstraction.
Such requirements mandate distributed workflow orchestrators such as Temporal, Apache Airflow, or Kubernetes CronJobs.

The principal's rule for production scheduling:
- Use systemd timers for host-level maintenance (log compaction, certificate renewal, local cache pruning, telemetry aggregation, disk trim).
- Always pair timers with `Type=oneshot`, never set `RemainAfterExit=yes`, configure `RandomizedDelaySec=` for any job touching remote endpoints, and sandbox the service with `ProtectSystem=strict`.
- Escalate to distributed orchestrators (Temporal, Kubernetes) the moment a job requires multi-node coordination, parameter passing, or durability beyond the lifespan of an individual compute instance.

## Interview questions

> [!question] L5: Predict the output: Given a `.timer` unit with `OnCalendar=*-*-* 00:00:00`, `AccuracySec=1h`, and `RandomizedDelaySec=30m`, predict the range of possible execution timestamps on a host after midnight UTC.
>
> > [!success]- Answer
> > The execution timestamp will occur within the range 00:00:00 UTC to 01:30:00 UTC.
> > Systemd first adds a pseudorandom delay drawn uniformly from `[0, RandomizedDelaySec)`, shifting the scheduled target to `[00:00:00, 00:30:00)`.
> > Next, `AccuracySec=1h` establishes a slack window `[target, target + 1h]`, within which `sleep_between()` coalesces the kernel timerfd wake-up with other system events.
> > The earliest possible wake-up is 00:00:00 UTC (zero random delay, immediate dispatch), and the latest possible wake-up is 01:30:00 UTC (maximum random delay of 30 minutes plus 1 hour accuracy slack).
> >
> > Follow-up: How does configuring `FixedRandomDelay=yes` alter this execution range across subsequent days on the same machine?

> [!question] L5: Distinguish the behavior of `OnUnitActiveSec=` versus `OnUnitInactiveSec=` and explain when a systems engineer should choose one over the other.
>
> > [!success]- Answer
> > `OnUnitActiveSec=` measures elapsed time relative to when the target service was last activated, whereas `OnUnitInactiveSec=` measures elapsed time relative to when the service last finished and deactivated.
> > If a recurring service takes 45 minutes to run and is configured with `OnUnitActiveSec=1h`, the next execution will start 15 minutes after completion.
> > If the service takes 75 minutes to run, the timer is already overdue upon completion, triggering immediate re-execution and starving the system of idle quiet time.
> > Engineers should choose `OnUnitInactiveSec=` for batch jobs with variable execution runtimes to guarantee a minimum quiet interval between runs regardless of how long the previous invocation took.
> >
> > Follow-up: What happens if both `OnBootSec=` and `OnUnitInactiveSec=` are configured in the same `[Timer]` section?

> [!question] L6: Debug this script: identify why a daily database backup service with `Type=oneshot` and `RemainAfterExit=yes` fails to run on subsequent days even though `systemctl status backup.timer` still reports the timer as active.
>
> > [!success]- Answer
> > The root cause is `RemainAfterExit=yes` on the `Type=oneshot` service.
> > When the backup script finishes, `RemainAfterExit=yes` instructs systemd to keep the service in the `active (exited)` state rather than transitioning it to `inactive`.
> > The timer entered `TIMER_RUNNING` when it queued the first `JOB_START`, and `timer_trigger_notify()` returns it to `TIMER_WAITING` only when the triggered unit becomes inactive or failed, so the timer never computes a next elapse and `systemctl list-timers` shows none.
> > Even if the timer did elapse again, a start job against an already active unit leaves it running rather than re-executing `ExecStart=` (`systemd.timer(5)`).
> > The fix is to remove `RemainAfterExit=yes` or explicitly set `RemainAfterExit=no` in the `.service` unit file so the service enters `inactive` upon process exit.
> >
> > Follow-up: How would you verify the current active state and invocation ID of the service using `systemctl`?

> [!question] L6: Explain the kernel mechanism behind `AccuracySec=`, including how systemd coalesces timer events across units to reduce CPU power consumption.
>
> > [!success]- Answer
> > Systemd does not allocate an independent file descriptor for each timer unit; instead, PID 1 maintains a single kernel timer file descriptor per clock domain via `timerfd_create(2)`.
> > Each timer unit defines an earliest trigger deadline and a latest deadline expanded by `AccuracySec=`.
> > In `sd-event.c`, `event_arm_timer()` takes the root of each heap, the earliest earliest-deadline `a` and the earliest latest-deadline `b`, and `sleep_between(a, b)` picks the latest point in `[a, b]` that aligns, plus the host perturbation, to a minute, 10-second, 1-second, or 250-millisecond boundary, falling back to `b`.
> > The coalesced deadline is armed in the kernel using `timerfd_settime(2)` with `TFD_TIMER_ABSTIME`, multiplexed into the main loop via `epoll_wait(2)`.
> > This reduces CPU power consumption by batching multiple expired timers into a single CPU interrupt, preventing the processor cores from constantly exiting deep low-power sleep states (C-states).
> >
> > Follow-up: Where does systemd obtain the perturbation offset used in `sleep_between()`, and why is it based on the machine boot ID?

> [!question] L6: Contrast the execution lifecycle and failure isolation of a job scheduled under systemd timers versus a classic Vixie cron job, specifically regarding process grouping, resource limits, environment variables, and logging.
>
> > [!success]- Answer
> > Vixie cron executes jobs by directly calling `fork(2)` and `execve(2)` under `/bin/sh -c`, running processes in the daemon's ambient cgroup without resource constraints.
> > Any background children spawned by a cron job get reparented to PID 1 upon script exit and survive indefinitely, leaking system resources.
> > In contrast, systemd timers queue a `JOB_START` transaction that spawns the service inside an isolated cgroup v2 slice (`system.slice/foo.service`).
> > When the service completes or reaches `TimeoutStopSec=`, systemd delivers signals to all processes in the cgroup, guaranteeing clean teardown of child processes.
> > Furthermore, cron passes an unmanaged minimal environment and routes output to local mail queues, whereas systemd sanitizes the environment, applies directives like `MemoryMax=` and `ProtectSystem=`, and captures all standard output into structured, searchable `journald` logs.
> >
> > Follow-up: What directive in a systemd service allows child processes to escape the service cgroup if background persistence is explicitly intended?

> [!question] L7+: Explain how `Persistent=true` operates internally across system reboots, including stamp file tracking, missed-run catch-up detection, and backwards clock skew handling.
>
> > [!success]- Answer
> > When `Persistent=true` is enabled, systemd manages a timestamp file at `/var/lib/systemd/timers/stamp-foo.timer` (for system services) or `$XDG_DATA_HOME/systemd/timers/stamp-foo.timer` (for user services).
> > Whenever the timer triggers the service, `timer_enter_running()` touches this file, setting its modification time `st_mtim` to the realtime timestamp of the trigger.
> > During boot or unit startup (`timer_start()`), systemd reads the file's modification time.
> > If the file exists and its modification time is in the past, systemd calculates the next scheduled calendar event occurring strictly after that stored timestamp using `calendar_spec_next_usec()`.
> > If that computed event timestamp is less than or equal to the current time (`now(CLOCK_REALTIME)`), systemd recognizes that a scheduled execution was missed during system downtime and triggers the service immediately.
> > If the file's timestamp is in the future (caused by an administrative backward clock step), systemd logs a warning and discards the stamp, clamping evaluation to current time to prevent scheduling stalls.
> >
> > Follow-up: How does `systemctl clean --what=state foo.timer` interact with this persistence mechanism?

> [!question] L7+: Explain how combining `FixedRandomDelay=yes` with `RandomizedDelaySec=` eliminates fleet-wide thundering herds across 10,000 Linux instances while preserving deterministic daily schedules per host.
>
> > [!success]- Answer
> > Standard `RandomizedDelaySec=` selects a pseudorandom number on each activation cycle, which spreads the load across the fleet but introduces unpredictable day-to-day variance for operators on individual machines.
> > When `FixedRandomDelay=yes` is enabled, systemd bypasses the random number generator and invokes `timer_get_fixed_delay_hash()` in `src/core/timer.c`.
> > This function computes a 64-bit SipHash-2-4 digest, keyed with a static 128-bit key, over the host's 128-bit `/etc/machine-id`, the manager execution mode, the manager's UID, and the unit's ID string.
> > The hash modulo `RandomizedDelaySec` yields a deterministic offset that remains identical across reboots and consecutive days on that specific host.
> > Across the 10,000 instances, differences in `/etc/machine-id` produce a uniform distribution of offsets throughout the configured delay window, eliminating the 00:00 UTC thundering herd while preserving predictable execution times per instance.
> >
> > Follow-up: If a host's `/etc/machine-id` is regenerated or uninitialized, what fallback does systemd utilize when calculating this hash?

> [!question] L7+: Explain how systemd timers wake an embedded or edge Linux system from suspend-to-RAM, including the required clocks, kernel capabilities, and RTC interfaces.
>
> > [!success]- Answer
> > To wake hardware from suspend-to-RAM, the timer unit must configure `WakeSystem=yes` in its `[Timer]` section.
> > Internally, PID 1 switches its timerfd clock domain from `CLOCK_MONOTONIC` to `CLOCK_BOOTTIME_ALARM` (for monotonic timers) or from `CLOCK_REALTIME` to `CLOCK_REALTIME_ALARM` (for calendar timers).
> > The alarm clock IDs program the kernel alarmtimer subsystem, which configures the hardware Real-Time Clock (RTC) wake-up alarm via the RTC device driver (`/dev/rtc0`).
> > The service manager must possess the `CAP_WAKE_ALARM` Linux capability to create timerfds with alarm clocks; otherwise, `timerfd_create(2)` fails with `EPERM`.
> > When the hardware RTC alarm fires, the power management subsystem resumes kernel execution, `epoll_wait(2)` unblocks in PID 1, and the target service is started.
> >
> > Follow-up: Why is standard `CLOCK_MONOTONIC` inadequate for tracking timeouts on systems that enter suspend states?

## Related

Prerequisites: [[cron]]

Next: [[launchd]]

See also: [[Overlap-Prevention-and-Missed-Runs]], [[Graceful-Shutdown]], [[Background-Jobs-and-wait]], [[Bounded-Job-Pools]]

## Further reading

- [systemd.timer(5) Linux manual page](https://man7.org/linux/man-pages/man5/systemd.timer.5.html) - Authoritative reference for all timer unit configuration directives, monotonic bases, and dependency definitions.
- [systemd.time(7) Linux manual page](https://man7.org/linux/man-pages/man7/systemd.time.7.html) - Formal specification of systemd calendar event expressions, time spans, and normalized timestamp syntax.
- [timerfd_create(2) Linux manual page](https://man7.org/linux/man-pages/man2/timerfd_create.2.html) - Interface documentation for Linux timer file descriptors, supported clock domains, and cancellation flags.
- [systemd source repository: src/core/timer.c](https://github.com/systemd/systemd/blob/main/src/core/timer.c) - Core implementation of the timer state machine, persistent timestamp handling, and job dispatch.
- [systemd source repository: src/libsystemd/sd-event/sd-event.c](https://github.com/systemd/systemd/blob/main/src/libsystemd/sd-event/sd-event.c) - Implementation of the `sleep_between()` wake-up coalescing logic and multiplexed timerfd event loop.
- [systemd source repository: src/shared/calendarspec.c](https://github.com/systemd/systemd/blob/main/src/shared/calendarspec.c) - Implementation of calendar event parsing and next-occurrence calculation algorithms.
- [Red Hat Bugzilla 1941335](https://bugzilla.redhat.com/show_bug.cgi?id=1941335) - Detailed incident record and patch discussion regarding calendar calculation loop lockups in systemd timers.
- [systemd GitHub issue #6036](https://github.com/systemd/systemd/issues/6036) - Root cause analysis and resolution for calendar timer stalls following backwards system time steps.
- [POSIX.1-2024 Base Specifications XCU crontab](https://pubs.opengroup.org/onlinepubs/9799919799/utilities/crontab.html) - Standard specification for traditional Unix scheduled task execution.
