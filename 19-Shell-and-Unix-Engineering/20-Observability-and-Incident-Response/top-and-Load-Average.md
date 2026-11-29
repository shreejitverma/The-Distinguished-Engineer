---
type: playbook
track: [sde, distinguished, low-latency]
level:
status: solid
last_reviewed:
sources:
  - "https://pubs.opengroup.org/onlinepubs/9799919799/utilities/contents.html"
  - "https://raw.githubusercontent.com/torvalds/linux/master/kernel/sched/loadavg.c"
  - "https://raw.githubusercontent.com/torvalds/linux/master/include/linux/sched/loadavg.h"
  - "https://raw.githubusercontent.com/torvalds/linux/master/fs/proc/loadavg.c"
  - "https://raw.githubusercontent.com/torvalds/linux/master/kernel/sched/core.c"
  - "https://raw.githubusercontent.com/torvalds/linux/master/kernel/sched/sched.h"
  - "https://raw.githubusercontent.com/torvalds/linux/master/include/linux/sched.h"
  - "https://raw.githubusercontent.com/torvalds/linux/master/kernel/sys.c"
  - "https://raw.githubusercontent.com/torvalds/linux/master/Documentation/accounting/psi.rst"
  - "https://man7.org/linux/man-pages/man5/proc_loadavg.5.html"
  - "https://man7.org/linux/man-pages/man3/getloadavg.3.html"
  - "https://man7.org/linux/man-pages/man1/uptime.1.html"
  - "https://man7.org/linux/man-pages/man1/top.1.html"
  - "https://man7.org/linux/man-pages/man5/proc_stat.5.html"
  - "https://gitlab.com/procps-ng/procps/-/raw/master/src/top/top.c"
  - "https://gitlab.com/procps-ng/procps/-/raw/master/library/pids.c"
  - "https://gitlab.com/procps-ng/procps/-/raw/master/library/stat.c"
  - "https://gitlab.com/procps-ng/procps/-/raw/master/library/sysinfo.c"
  - "https://gitlab.com/procps-ng/procps/-/raw/master/library/uptime.c"
  - "https://gitlab.com/procps-ng/procps/-/raw/master/src/uptime.c"
  - "https://raw.githubusercontent.com/mirror/busybox/master/procps/top.c"
  - "https://raw.githubusercontent.com/mirror/busybox/master/procps/uptime.c"
  - "https://raw.githubusercontent.com/apple-oss-distributions/xnu/main/osfmk/kern/sched_average.c"
  - "https://raw.githubusercontent.com/apple-oss-distributions/xnu/main/osfmk/kern/sched.h"
  - "https://raw.githubusercontent.com/apple-oss-distributions/xnu/main/bsd/kern/kern_synch.c"
  - "https://raw.githubusercontent.com/apple-oss-distributions/xnu/main/bsd/kern/kern_sysctl.c"
  - "https://raw.githubusercontent.com/freebsd/freebsd-src/main/sys/kern/kern_synch.c"
  - "https://raw.githubusercontent.com/freebsd/freebsd-src/main/sys/kern/sched_ule.c"
  - "https://man.freebsd.org/cgi/man.cgi?query=top&sektion=1"
  - "https://man.freebsd.org/cgi/man.cgi?query=getloadavg&sektion=3"
  - "https://www.rfc-editor.org/rfc/rfc546.txt"
  - "https://www.brendangregg.com/blog/2017-08-08/linux-load-averages.html"
  - "https://gitlab.com/procps-ng/procps/-/raw/master/src/top/top.h"
  - "https://raw.githubusercontent.com/freebsd/freebsd-src/main/sys/vm/vm_meter.c"
  - "https://man.freebsd.org/cgi/man.cgi?query=uptime&sektion=1"
  - "https://man7.org/linux/man-pages/man5/proc.5.html"
  - "https://kernelnewbies.org/Linux_4.20"
  - "https://raw.githubusercontent.com/lxc/lxcfs/main/README.md"
  - "https://raw.githubusercontent.com/lxc/lxcfs/main/src/lxcfs.c"
  - "https://raw.githubusercontent.com/lxc/lxcfs/main/src/proc_loadavg.c"
---

# top and Load Average

> [!summary] Claim
> The three load averages are exponentially damped moving averages, sampled every five seconds, of the number of tasks that are runnable (and, on Linux only, in uninterruptible sleep), so they measure demand with a long memory and no unit; `top` is the sampler that tells you who is behind the number, provided you read its second frame, not its first.

Part of [Observability and Incident Response](README.md) in [Shell and Unix Engineering](../README.md).

## TL;DR

- Mechanism: every 5 seconds the kernel adds `nr_running + nr_uninterruptible` (Linux) or the runnable thread count (macOS, FreeBSD) into three fixed-point EWMAs with time constants of 1, 5 and 15 minutes (`kernel/sched/loadavg.c`, `include/linux/sched/loadavg.h`).
- Rule: read the three numbers as a trend (is the 1-minute value above or below the 15-minute one), divide by the CPU count only for a CPU-bound hypothesis, and then go to a utilization or saturation metric to find the cause.
- Trap: on Linux a hung NFS mount or a lock convoy raises the load average with every CPU idle, and the first frame of `top -b -n 1` reports rates over a short startup priming interval (about 200 ms in procps-ng), not over the `-d` delay you asked for.
- Portability: POSIX specifies neither `top` nor `uptime` (neither is in the POSIX.1-2024 utilities index); `getloadavg(3)` is BSD in origin; Linux counts D-state tasks, macOS and FreeBSD do not.
- When not to use it: as an alert threshold, as a saturation metric, inside a container (it is the host's number), or as parsed text; read `/proc/loadavg` or `getloadavg(3)`, and use pressure stall information or run-queue latency for saturation.

## Mental model

```mermaid
flowchart LR
  A["Per-CPU runqueue<br/>nr_running<br/>nr_uninterruptible"] -->|"every LOAD_FREQ ticks<br/>fold the delta"| B["calc_load_tasks<br/>global atomic"]
  B -->|"10 ticks later<br/>calc_global_load"| C["avenrun[3]<br/>11-bit fixed point"]
  C -->|"get_avenrun with<br/>FIXED_1/200 rounding"| D["/proc/loadavg"]
  C -->|"get_avenrun unrounded<br/>sysinfo(2)"| E["BusyBox uptime"]
  D --> F["procps uptime<br/>procps top header"]
  D --> G["BusyBox top header"]
  H["/proc/stat and<br/>/proc/PID/stat"] -->|"two samples, divide by<br/>elapsed time"| I["top: %Cpu(s) and %CPU"]
```

The per-CPU run queues count tasks locally and each CPU folds only the change since its last fold into one global counter, so no code path ever loops over all CPUs.
One tick-window later a single global routine multiplies the old averages by a decay constant and adds the new count scaled by the remainder, and that result sits in `avenrun`.
`/proc/loadavg` and `sysinfo(2)` read the same array with different rounding, and `uptime` and the `top` header are only formatters of one or the other.
The CPU percentages and the per-process `%CPU` in `top` come from a different path: cumulative tick counters read twice and divided by the elapsed time between the reads.

## How it works

### Definition and history

The load average comes from TENEX: RFC 546 (10 August 1973) describes the TENEX load average as "a measure of CPU demand", "an average of the number of runable processes over a given time period" (RFC 546, note [1], spelling as in the original).
The TENEX `SCHED.MAC` excerpt quoted in Gregg's article keeps three exponential averages and a table of `exp(-t/c)` for t = 5 s and c = 1, 5, 15 minutes: 0.920043902, 0.983471344, 0.994459811 (as quoted in Gregg, 2017-08-08).
BSD kept the same three constants, written `exp(-1/12)`, `exp(-1/60)` and `exp(-1/180)` in the sampling-every-5-seconds form (`apple-oss-distributions/xnu bsd/kern/kern_synch.c` `cexp[]`; `freebsd-src sys/kern/kern_synch.c` `cexp[]`).

Linux changed the meaning in 1993.
Matthias Urlichs posted a patch on 1993-10-29 that counted `TASK_UNINTERRUPTIBLE` and `TASK_SWAPPING` tasks, arguing that a system waiting on a slow swap disk should not show a lower load than on a fast one; Gregg located it in an archived mailbox (`alan-old-funet-lists/kernel.1993.gz` on oldlinux.org) and quotes it in full, and found the change present in Linux 0.99 patchlevel 14, November 1993 (Gregg, 2017-08-08).
Since then "load average" on Linux means demand on the system (CPU plus uninterruptible waits), and on the BSDs and macOS it still means CPU demand.

### Linux: what is counted

The sampling comment says it directly: "The global load average is an exponentially decaying average of nr_running + nr_uninterruptible" (`kernel/sched/loadavg.c`, header comment).
A task counts toward `nr_uninterruptible` when it blocks if all three of these hold, evaluated in `dequeue_block_task()`:

```c
p->sched_contributes_to_load =
    (task_state & TASK_UNINTERRUPTIBLE) &&
    !(task_state & TASK_NOLOAD) &&
    !(task_state & TASK_FROZEN);
```

(`kernel/sched/core.c`, `dequeue_block_task`; master as fetched 2026-11).
`TASK_IDLE` is defined as `TASK_UNINTERRUPTIBLE | TASK_NOLOAD` (`include/linux/sched.h`), so an idle kernel thread blocked as `TASK_IDLE` does not count, and the `I` state that `top` and `ps` show for such threads is excluded from the load average even though it is a flavor of uninterruptible sleep (the `top(1)` field table lists `I = idle` next to `D = uninterruptible sleep`).
The increment happens in `__block_task()` on the CPU the task last ran on, and the decrement in `ttwu_do_activate()` on whatever CPU performs the wakeup (`kernel/sched/sched.h` `__block_task`; `kernel/sched/core.c` `ttwu_do_activate`).
For that reason the per-CPU `nr_uninterruptible` can be negative or meaningless alone: "only the sum of nr_uninterruptible over all CPUs yields the correct result" (`kernel/sched/loadavg.c`, header comment).

`rq->nr_running` counts tasks queued on that runqueue including the one on the CPU, so "running" in the load average is "running plus waiting for a CPU"; `nr_running()` in `core.c` sums it over `for_each_online_cpu`.

### Linux: the sampling pipeline

1. `calc_global_load_tick()` runs from the scheduler tick on each CPU; once per `LOAD_FREQ` it calls `calc_load_fold_active()`, which returns the change in that CPU's `nr_running - adjust + nr_uninterruptible` since the last fold, and adds it to the global `calc_load_tasks` with `atomic_long_add` (`kernel/sched/loadavg.c`).
2. `calc_global_load()` waits until `jiffies >= calc_load_update + 10`, "10 ticks after the CPUs have updated calc_load_tasks", reads `calc_load_tasks`, clamps a negative total to zero, scales it by `FIXED_1`, and updates the three averages (`kernel/sched/loadavg.c`, `calc_global_load`).
3. The update is `calc_load(load, exp, active)`:

```c
newload = load * exp + active * (FIXED_1 - exp);
if (active >= load)
    newload += FIXED_1 - 1;
return newload / FIXED_1;
```

(`include/linux/sched/loadavg.h`).
The constants are `FSHIFT 11`, `FIXED_1 = 1 << 11 = 2048`, `LOAD_FREQ = 5*HZ+1`, `EXP_1 = 1884`, `EXP_5 = 2014`, `EXP_15 = 2037`, each the 11-bit fixed-point form of `1/exp(5 s / T)` (same header).
The rising-edge `+ FIXED_1 - 1` rounds up so the value converges to `active` exactly instead of stalling a fraction short; the price is a small upward bias while rising, which the lab shows as 0.65 against an exact 0.63 for the 15-minute average after 15 minutes of one runnable task.
On the falling edge the integer division floors, so the average decays slightly faster than the exact curve (lab: 3.65 against 3.68 five minutes after a drop from 10 to 0) and reaches exactly zero.

4. With `CONFIG_NO_HZ_COMMON` a CPU in tickless idle misses its folds, so it folds its delta into `calc_load_nohz[]` on entering idle, two counters flip at the window boundary, and `calc_global_nohz()` applies `calc_load_n()` (which uses `fixed_power_int()` to raise the decay constant to the number of missed periods in O(log n)) when a whole sample window was skipped (`kernel/sched/loadavg.c`).
The file's own comment calls it "a silly number but people think its important" and says the code goes "through great pains to make it work on big machines and tickless kernels".

The `+1` in `5*HZ+1` is in the header, whose only comment is "5 sec intervals"; neither `loadavg.h`, `loadavg.c` nor Gregg's article gives a reason for the extra tick.

### Linux: how the numbers reach userspace

`fs/proc/loadavg.c` (`loadavg_proc_show`) prints `"%lu.%02lu %lu.%02lu %lu.%02lu %u/%d %d\n"` after `get_avenrun(avnrun, FIXED_1/200, 0)`.
The offset `FIXED_1/200` is half of one hundredth, so `/proc/loadavg` rounds to the nearest hundredth.
The fourth field is `nr_running()` over `nr_threads`: the instantaneous count of runnable scheduling entities over all scheduling entities; the fifth is the most recently allocated PID in the reader's PID namespace (`idr_get_cursor(&task_active_pid_ns(current)->idr) - 1`).
`proc_loadavg(5)` says the same: the first three fields are "the number of jobs in the run queue (state R) or waiting for disk I/O (state D) averaged over 1, 5, and 15 minutes" (man-pages 6.19).
`sysinfo(2)` calls `get_avenrun(info->loads, 0, SI_LOAD_SHIFT - FSHIFT)` with no rounding offset (`kernel/sys.c`), and BusyBox `uptime` formats those with `FSHIFT 16`, so BusyBox truncates where procps rounds: the lab finds a fixed-point value, 1328 of 2048, that prints 0.65 from `/proc/loadavg` and 0.64 from `sysinfo(2)`.

Every number comes from global state: `avenrun[]` and `nr_running()` have no namespace or cgroup argument, and only the last-PID field uses `task_active_pid_ns(current)`.
A process in a container reading `/proc/loadavg` therefore sees the host's load unless something interposes; measured on the shell matrix images (2026-11-29), two separate containers, Debian then Alpine, started seconds apart reported the same triple, `load average: 0.21, 0.24, 0.19` from procps `top` and `Load average: 0.21 0.24 0.19 2/354 7` from BusyBox `top`, which is the shared VM kernel's value, not either container's.
LXCFS, the common FUSE layer for container-aware `/proc` files, does not list `/proc/loadavg` among the files in its README, but it can virtualize the file: `lxcfs -l` (`--enable-loadavg`) is documented in its usage text as "Enable loadavg virtualization", and `src/proc_loadavg.c` keeps a `loadavg` switch that is 0 unless that option is given (`src/lxcfs.c`, `src/proc_loadavg.c`; as of 2026-11).
A container whose `/proc/loadavg` is served by LXCFS started with `-l` therefore sees a per-container figure computed by an LXCFS daemon, not the kernel's `avenrun[]`; without it, or with no such layer, the file is the host's.

### macOS and FreeBSD

macOS (XNU) computes `averunnable` in `compute_averunnable()` with the same `cexp[]` constants and `nrun * FSCALE * (FSCALE - cexp[i])`, called from the `sched_average[]` table with `period = 5` seconds and `param = &sched_nrun` (`osfmk/kern/sched_average.c`, `bsd/kern/kern_synch.c`).
`sched_nrun` is set in `compute_averages()` to `sched_run_buckets[TH_BUCKET_RUN] - 1`, the scheduler's count of runnable threads minus one; `compute_averages()` carries no comment on the subtraction, and this note does not claim a reason for it.
The `sysctl vm.loadavg` handler `sysctl_loadavg` fills its answer from `averunnable` (`bsd/kern/kern_sysctl.c`).
A thread blocked in an uninterruptible wait is not in the run buckets, so macOS reports CPU demand only, while `top` still labels such processes `stuck` (macOS `top(1)`, `-o state`).
XNU keeps a second, older family of "Mach" averages in `avenrun[]` with 5, 30 and 60 second constants (`sched_average.c` `fract[]`); the 1/5/15 minute numbers you see in `uptime` are the BSD ones.

FreeBSD runs `loadav()` from a callout that reschedules itself after `SBT_1US * (4000000 + random() % 2000001)`, that is 4 to 6 seconds, "to avoid synchronisation with processes that run at regular intervals", and feeds it `sched_load()`, the sum of each CPU's `tdq_sysload` (`sys/kern/kern_synch.c`, `sys/kern/sched_ule.c`).
So on Linux the interval is fixed at 5 s plus one tick, on macOS five seconds from a timer table, and on FreeBSD jittered.

### `top`: where the other numbers come from (procps-ng)

On Linux the `top` that matters is procps-ng.
Its header line is `procps_uptime_sprint()`, which calls `procps_loadavg()`, which opens `LOADAVG_FILE` (`/proc/loadavg`) and `fscanf`s three `%lf` under a C locale (`library/sysinfo.c`, `library/uptime.c`); the header is a second reading of the same three numbers, not an independent measure.

Everything else is a two-sample difference.
The CPU summary line is "CPU state percentages based on the interval since the last refresh" (`top(1)`, 2b) built from `/proc/stat` (`proc_stat(5)`), and the per-task `%CPU` is the change in `utime + stime` since the previous frame times `Frame_etscale = 100 / (Hertz * et * (Irix ? 1 : Cpu_cnt))`, where `et` is the elapsed `CLOCK_BOOTTIME` since the last frame (`src/top/top.c`, `tasks_refresh`; `library/pids.c`, `pids_make_hist`).
Two consequences follow from that code, and the first was measured:

- Without a prior sample `uptime_sav` would be zero and `et` the whole uptime, but `main()` calls `usleep_refresh()` before the first frame: a priming `tasks_refresh()` followed by `usleep(LIB_USLEEP)`, with `LIB_USLEEP` 200000 microseconds (`src/top/top.c` `main`, `usleep_refresh`; `src/top/top.h`); the first frame's `%CPU` is therefore a rate over roughly 200 ms, not a lifetime average, and not over the `-d` delay.
  Measured in the Debian matrix image (procps-ng 4.0.4, 2026-11-29): a busy `sh` loop showed `100.0` in both frames of `top -b -n 2 -d 1 -p PID`.
- The `stat` library does a "priming read" at creation ("make delta results potentially useful, even if 1st time", `library/stat.c`), and `before()` creates that context before the 200 ms sleep, so the first frame's CPU summary covers only startup plus that sleep rather than since boot; in the same run the two frames' `%Cpu(s)` lines were `90.7 id` and `91.6 id`.

FreeBSD's manual says the same in its own words: with `-d 1` "no information is available about the percentage of time spent by the CPU in every state" (FreeBSD `top(1)`), and macOS's says that with `-l` "the first sample displayed will have an invalid %CPU displayed for each process" (macOS `top(1)`).
The portable rule is: take at least two samples and read the last.
The lab's `top_last_frame.sh` does that for the three header shapes.

The task counts on line 2 come from the `S` column: `running` is `R`, `d-sleep` is `D`, `stopped` is `T` plus `t`, `zombie` is `Z`, and "sleep" is `S` "+ any remaining" (`top(1)`, 2b), so `I` kernel threads land in "sleep" and cannot be counted against the load average.
The man page adds that `R` tasks "should be more properly thought of as ready to run": their `task_struct` is on the run queue.
In the default process view `%CPU` can exceed 100 for a multithreaded process unless threads mode (`H`) is on, and with Irix mode off (`I`) it is divided by the CPU count (`top(1)`, `%CPU`).

### `top` in other implementations

| Implementation | Load line | Batch form | Notes |
|---|---|---|---|
| procps-ng `top` | `top - HH:MM:SS up ..., N users, load average: a, b, c` | `top -b -n 2 -d 1` | `-w` sets batch width, max 512; `-p` accepts up to 20 PIDs; `-H` threads; `-o` sort override |
| BusyBox `top` | `Load average: ` followed by the raw first line of `/proc/loadavg`, so it includes the `R/total` and last-PID fields | `top -b -n 2 -d 1` | prints `Mem:` first in each frame, then `CPU:`, then `Load average:` (measured on the Alpine matrix image); when the per-CPU display is first enabled it sleeps `usleep(50000)` so that display does not start at all-idle |
| macOS `top` | `Load Avg: a, b, c` | `top -l 2 -s 1` | `-n NPROCS` limits rows; `-o cpu` sort; `-stats keys`; `-c a/d/e/n` counting mode |
| FreeBSD `top` | its own header | `top -b -d 2` | `-d` is a display count, `-s` is the delay (default 2 s), `-q` renices top to -20 (root only) |

(Sources: `top(1)` procps-ng; BusyBox `procps/top.c` `display_header` and `get_jiffy_counts`; macOS `top(1)` dated Darwin 2020-02-10, plus the capture in the lab; FreeBSD 15.1 `top(1)`.)
BusyBox and procps accept the same batch flags but print different headers, which is why the lab parser keys on the label text and not on the line position.

### Why load is not "CPU busy" and what to read instead

`uptime(1)` states the property that surprises people: "Load averages are not normalized for the number of CPUs in a system, so a load average of 1 means a single CPU system is loaded all the time while on a 4 CPU system it means it was idle 75% of the time" (procps-ng `uptime(1)`).
Gregg's decomposition on an 8-CPU idle machine running one `tar` found a 1-minute load of 1.19 made of 0.33 from `tar`'s CPU time, about 0.67 from `tar`'s uninterruptible disk reads, 0.04 from other CPU users and 0.11 from kernel-worker disk writes; and in a second capture `systemd-journal` blocked in `proc_pid_cmdline_read()` added 0.07 and a page-fault path ending in `rwsem_down_read_failed()` added 0.23 through uninterruptible lock waits (Gregg, 2017-08-08, measured on his systems).
The kernel therefore reports demand for CPUs, disks and some locks as one number, and no division by the CPU count recovers which.

For saturation, Linux offers pressure stall information: `/proc/pressure/cpu`, `memory` and `io` with `some` and `full` lines and `avg10`, `avg60`, `avg300` windows plus a cumulative `total` in microseconds, "also tracked for tasks grouped into cgroups" through `cpu.pressure` and friends under cgroup2; `cpu` `full` is "undefined at the system level" and reads zero since 5.13 (`Documentation/accounting/psi.rst`, as fetched 2026-11).
Run-queue latency (time runnable but not running) is the better saturation signal and is available from `/proc/PID/schedstat`, `perf sched` and BPF tools (Gregg, 2017); see [[perf-from-the-Shell]] and [[bpftrace-One-Liners]].
The instantaneous run-queue length and blocked count are the `r` and `b` columns of [[vmstat-iostat-and-mpstat]].

## Numbers and limits

| Quantity | Value | Source or measurement |
|---|---|---|
| Averages reported | 3: 1, 5 and 15 minutes (the constants, not true windows) | `getloadavg(3)`: "The system imposes a maximum of 3 samples" |
| Sample interval, Linux | `LOAD_FREQ = 5*HZ+1` ticks, about 5 s | `include/linux/sched/loadavg.h` |
| Sample interval, macOS | 5 s | `sched_average.c` `sched_average[]`, `period = 5` |
| Sample interval, FreeBSD | 4 to 6 s (random) | `kern_synch.c` `loadav()` |
| Linux fixed point | 11 fractional bits, `FIXED_1 = 2048` | `loadavg.h` comment: 10 integer bits plus 11 fractional |
| Linux decay constants | `EXP_1 = 1884`, `EXP_5 = 2014`, `EXP_15 = 2037` | `loadavg.h`; lab `loadavg_sim.sh constants` reproduces them as the nearest integers to `2048*exp(-5/T)` |
| 1-minute value 60 s after load of 1 starts, from 0 | 0.63 | lab `loadavg_sim.sh sim 1 0 1 60` (ideal 12 samples; Gregg's graph of a real kernel shows "about 0.62") |
| 15-minute value after 900 s of load 1, from 0 | 0.65 (`/proc/loadavg`), 0.64 (`sysinfo`), exact 0.63 | lab `loadavg_sim.sh sim 15 0 1 900` |
| Fraction of a step reached after 1, 3, 5 time constants | 63.2%, 95.0%, 99.3% | arithmetic: `1 - exp(-k)` |
| Time to 95% of a step | 3, 15, 45 minutes for the three averages | arithmetic: `3 * T` |
| `/proc/loadavg` rounding | to nearest 0.01 (adds `FIXED_1/200`) | `fs/proc/loadavg.c` |
| BusyBox `uptime` rounding | truncates, `FSHIFT 16` | BusyBox `procps/uptime.c` |
| `top` width limit (procps-ng) | 512 columns | `top(1)`, OVERVIEW and `-w` |
| `top -p` PID limit (procps-ng) | 20 | `top(1)`, `-p` |
| Default delay, macOS `top -s` / FreeBSD `top -s` | 1 s / 2 s | macOS and FreeBSD `top(1)` |
| macOS `top` framework (`-f`) info refresh | every 10 samples by default (`-i`) | macOS `top(1)`, `-i` and PERFORMANCE/ACCURACY TRADEOFF |
| procps-ng `top` priming sleep before frame 1 | 200 ms (`LIB_USLEEP 200000`) | `src/top/top.h`; `src/top/top.c` `main` |
| PSI windows | 10 s, 60 s, 300 s; trigger windows 500 ms to 10 s | `psi.rst` |
| Observed on the author's Mac, 2026-11-28 (macOS 27.3, arm64) | `Load Avg: 33.23, 27.07, 24.94` with 1002 processes, then `8.34 15.72 20.36` about six minutes later | `top -l 2 -n 0 -s 1`, `uptime`, `sysctl vm.loadavg` on that machine |

## Portability

POSIX.1-2024 has no `top`, no `uptime` and no `w` in its utilities index (checked in the XCU utilities contents list, which does list `ps`); the pieces here are de facto standards.

| Item | Linux (procps-ng) | Linux (BusyBox) | macOS | FreeBSD |
|---|---|---|---|---|
| `getloadavg(3)` | glibc 2.2, MT-Safe, up to 3 (man7 `getloadavg(3)`) | from the C library, not BusyBox: musl declares it in Alpine's `stdlib.h` (measured on the Alpine matrix image) | present: declared in the SDK's `_stdlib.h`, a call returned 3 samples (measured on macOS 27.3) | appeared in 4.3BSD-Reno (FreeBSD `getloadavg(3)`) |
| What the load counts | R plus D tasks (`dequeue_block_task`) | same kernel | runnable threads only (`sched_run_buckets[TH_BUCKET_RUN]`) | runnable threads only (`sched_load()`) |
| Raw source | `/proc/loadavg` (4th field `R/total`, 5th last PID) | `/proc/loadavg` and `sysinfo(2)` | `sysctl -n vm.loadavg` prints `{ a b c }` (measured) | `sysctl vm.loadavg` (`sysctl_vm_loadavg` in `sys/vm/vm_meter.c`) |
| `uptime` output | `load average: a, b, c`; locale-formatted (`src/uptime.c` `setlocale`, `library/uptime.c` `%.2f`) | `load average: a, b, c`, truncated (`procps/uptime.c`) | `load averages: a b c` (measured) | `load averages: a, b, c` (FreeBSD `uptime(1)` example) |
| Batch `top` | `top -b -n N -d S` | `top -b -n N -d S` | `top -l N -s S` | `top -b -d N -s S` |
| `top -b` accepted | yes (measured, Debian matrix image, procps-ng 4.0.4) | yes (measured, Alpine matrix image) | no: `/usr/bin/top -b -n 2 -d 1` exits 1 (measured on macOS 27.3, 2026-11-28 and 2026-11-29) | yes (FreeBSD `top(1)`, `-b`) |

Shell portability of the lab scripts is deliberately narrow: they are `#!/bin/sh` and use `awk`, `read -r`, `case`, `command -v`, `${1:-default}` and `kill -9`.
Those choices follow facts already measured in the shell matrix: posh aborts on an empty `"$@"` under `set -u` (the scripts never use `"$@"`), mksh can swallow a `SIGTERM` that lands before `exec` (the probe uses `SIGKILL`), and Alpine's mksh has a `cat` builtin (the scripts name no `cat`).

| Shell | Status of the lab for this note |
|---|---|
| macOS `/bin/sh` (bash 3.2.57, POSIX mode) | run here: all 14 tests pass (once; macOS 27.3, arm64) |
| current bash, zsh native and `--emulate sh`, dash, ksh93, mksh, yash, posh, BusyBox ash | not run; the lab matrix is paused (as of 2026-11) |

| awk | Used for | Status |
|---|---|---|
| macOS awk (one true awk 20200816, measured in the shell matrix) | all parsers and the simulator | run here; the simulator's five worked-example cases re-run once by the verifier (2026-11-29) with identical output |
| mawk, gawk, BusyBox awk | same | not run, lab matrix paused; the scripts use only POSIX awk functions (`int`, `exp`, `match`, `split`, `substr`, `sub`, `gsub`, `tolower`) |

## Worked example

[lab](../labs/20-top-and-load-average/)

Three scripts carry the argument.
`loadavg_sim.sh` replays `calc_load()` in awk (simplified excerpt of its `sim` mode):

```sh
awk -v w="$window" -v start="$start" -v active="$active" -v secs="$seconds" '
BEGIN {
  FIXED_1 = 2048
  if (w == 1) e = 1884
  else if (w == 5) e = 2014
  else if (w == 15) e = 2037
  load = int(start * FIXED_1 + 0.5)
  act = int(active * FIXED_1 + 0.5)
  for (t = 5; t <= secs; t += 5) {
    newload = load * e + act * (FIXED_1 - e)
    if (act >= load) newload += FIXED_1 - 1
    load = int(newload / FIXED_1)
  }
  p = load + int(FIXED_1 / 200)   # what /proc/loadavg adds before printing
  ...
}'
```

Captured output on the author's Mac (awk only, so identical on Linux apart from awk differences):

```text
$ loadavg_sim.sh constants
1min 1884 1884 0.920044
5min 2014 2014 0.983471
15min 2037 2037 0.994460
$ loadavg_sim.sh sim 1 0 1 60
proc=0.63 sysinfo=0.63 fixed=1299 exact=0.63
$ loadavg_sim.sh sim 15 0 1 900
proc=0.65 sysinfo=0.64 fixed=1328 exact=0.63
$ loadavg_sim.sh sim 5 10 0 300
proc=3.65 sysinfo=3.65 fixed=7482 exact=3.68
$ loadavg_sim.sh sim 15 10 0 36000
proc=0.00 sysinfo=0.00 fixed=0 exact=0.00
```

`loadavg_parse.sh` and `top_snapshot.sh` turn a header into a triple regardless of which tool printed it, and `top_last_frame.sh` drops all frames but the last:

```text
$ loadavg_read.sh source
sysctl
$ loadavg_read.sh
8.34 15.72 20.36
$ top_snapshot.sh frames
2
$ top_snapshot.sh
8.34 15.72 20.36
$ runq_probe.sh 2
unavailable
```

The `runq_probe.sh 2` line is the macOS answer because there is no `/proc/loadavg`.
On Linux the same script starts N CPU-bound `awk` loops and prints `max_runnable=` followed by a number of at least N+1 (the reader is itself runnable); that branch is written but was not run by the author, because no Linux host was used for the lab.

An incident-time sequence that uses these pieces:

```sh
uptime                                 # 1-min vs 15-min: rising or falling
top -b -n 2 -d 1 -w 512 | top_last_frame.sh | head -20   # last frame only
ps -eo state,pid,wchan:32,args | awk '$1 == "D"'         # who is in D, if Linux load is high and CPU idle
cat /proc/pressure/cpu                 # saturation, if the kernel has PSI
```

## Pitfalls

> [!warning] Dividing load by the CPU count and calling it saturation
> Trigger: an alert "load > number of cores" on a Linux host.
> Symptom: pages fire during a disk or NFS stall with every CPU idle, and stay silent for a CPU-bound service whose runnable queue is short but whose latency is high.
> Fix: Linux counts D tasks, so the ratio is a mix of CPU and I/O demand (Gregg, 2017: "you can't just divide by the CPU count"); alert on PSI `some avg10` or run-queue latency, and keep load as a context line.

> [!warning] The first frame of `top -b -n 1`
> Trigger: `top -b -n 1 | grep Cpu` in a script.
> Symptom: per-process `%CPU` and a CPU summary measured over procps-ng's 200 ms startup priming interval instead of the `-d` delay (`src/top/top.c` `main` and `usleep_refresh`; measured in the Debian matrix image), so short bursts dominate, and on macOS "an invalid %CPU" in the first sample (macOS `top(1)`, `-l`).
> Fix: `top -b -n 2 -d 1` and read the last frame (`top_last_frame.sh`); on macOS `top -l 2 -s 1`; on FreeBSD `-d 1` gives no CPU state percentages at all.

> [!warning] A load average that is high while the CPUs are idle
> Trigger: a hung NFS server or a failing disk, or a lock convoy.
> Symptom: load climbs to dozens, `%Cpu(s)` shows `id` near 100, and `top` shows many `D` tasks.
> Fix: list the D tasks and their wait channel (see [[ps-and-Process-States]]), then an off-CPU view; Gregg shows even a healthy `systemd-journal` adding 0.07 and a page-fault lock wait 0.23 to the load on a quiet server, so a small D contribution is normal.

> [!warning] "The 1-minute average" is not a one-minute window
> Trigger: reading the 1-minute number 60 seconds after load began and expecting 1.0.
> Symptom: 0.63 (lab) or about 0.62 (Gregg's measurement), and the old load still contributes 37% a minute later; the 15-minute value needs 45 minutes to reach 95%.
> Fix: treat the three numbers as one curve; a 1-minute value below the 15-minute one means load is falling, and you may have missed the event.

> [!warning] Parsing `uptime` or `top` under a decimal-comma locale
> Trigger: a monitoring script run by cron or systemd with `LANG=de_DE.UTF-8`.
> Symptom: `load average: 0,10, 0,05, 0,01` has commas as both decimals and separators, and a split on commas yields six fields.
> Fix: run the tool with `LC_ALL=C` (procps `uptime` calls `setlocale(LC_ALL, "")` and prints with `%.2f`; that is how a comma arises, not observed here); better, read `/proc/loadavg` or call `getloadavg(3)`, which is how the lab's `loadavg_read.sh` works; the lab parser exits 2 on a decimal comma instead of guessing.

> [!warning] Reading a container's load average as the container's
> Trigger: a pod that reports `uptime` load in its dashboard.
> Symptom: the number follows every other tenant on the node.
> Fix: the kernel computes one global `avenrun[]` (`kernel/sched/loadavg.c`, `fs/proc/loadavg.c`), and only a userspace layer such as `lxcfs -l` can change what a container reads; use the cgroup's `cpu.pressure` (`psi.rst`, Cgroup2 interface) and its CPU accounting.

> [!warning] `top` as the cause of the slowness
> Trigger: `top -d 0` or a very small delay on a machine with tens of thousands of tasks, or PSS columns turned on.
> Symptom: `top` itself leads the CPU column; `top(1)` says a zero delay gives "(nearly) continuous updates, with an unsatisfactory display", and that smaps-based fields (`PSS`, `PSan`, ...) cost "10x more" than other memory statistics.
> Fix: one-second delay or more, limit with `-p` or `-n`, avoid PSS fields during an incident.

> [!warning] `top -b` without a count, in a pipeline
> Trigger: `top -b | head -5`.
> Symptom: `top` keeps running until its next write after `head` exits, then dies with `SIGPIPE`; a script that expected exit status 0 sees 141 under `pipefail` (see [[SIGPIPE-and-EPIPE]]).
> Fix: always bound with `-n` and `-d`.

> [!warning] macOS `top` default order
> Trigger: `top -l 1 | head` on macOS to find the hot process.
> Symptom: the rows are in the wrong order for the task; macOS `top(1)` says in one place that the default sorting key is `pid` and lists `cpu` as `(default)` under `-o`, so the man page contradicts itself.
> Fix: pass `-o cpu` explicitly.

## Security and robustness

- `top` shows command lines of every process by default, and secrets passed as arguments are visible to every local user unless `/proc` hides other users' processes (mount option `hidepid=n`, since Linux 3.3, with a `gid=` group exempt from it; `proc(5)`).
- Interactive `k` (signal) and `r` (renice) act with the invoking user's rights; the procps-ng secure mode, set by `-s` or by a two-line `/etc/toprc` whose first line is `s`, removes `k`, `r` and the delay commands for ordinary users (`top(1)`, 6d).
- The procps-ng configuration file can hold "inspect" entries of the form `pipe\tName\tcommand %d`, which run a shell command when the user presses `Y`; the example entries in `top(1)` run `lsof` and `tail`, so a `~/.toprc` or `$XDG_CONFIG_HOME` file writable by someone else is a command-execution path for the user who runs `top` (follows from `top(1)`, 6b, not exploited here).
- `top -b` output goes to a file or pipe: bound it (`-n`), size it (`-w 512`), and write it with a private umask, since it holds command lines and, with the `ENVIRON` field, environments of readable processes.
- Monitoring code should not scrape `top`.
  Read `/proc/loadavg`, `/proc/stat` and `/proc/pressure/*` directly, or call `getloadavg(3)`, and treat a missing file as "unknown" and not as zero.
- A run that leaves background `top` processes behind in a cron job is a slow resource leak; wrap with `timeout` where GNU `timeout` exists, or bound with `-n`.

## The principal's view

The decision is whether the load average is a signal, a context line or an alert.
My position: it is a context line.
It is cheap, historical (the 15-minute value still tells you whether you arrived after the event; Gregg: "their greatest value may be for relative comparisons with themselves"), stable across kernels in its meaning on one OS, and wrong for any specific question: it mixes CPU, disk and lock demand on Linux, only CPU demand on macOS and FreeBSD, is host-wide inside a container, and is not normalized for CPU count.
The trade-off of replacing it is operational: pressure stall information is cgroup-aware but Linux-only and absent before Linux 4.20 (kernelnewbies, Linux 4.20), and run-queue latency needs `schedstats`, delay accounting or BPF, which cost something to enable.
Cloud autoscaling on load is defensible when the failure you most fear is under-provisioning, because including several demand sources errs toward scaling up (Gregg makes the same point).

Use `top` for the first thirty seconds: who is on CPU, who is in D, whether `wa` or `st` is high, whether a single thread pins one core (`1` and `H`).
Then leave it: `pidstat`, `mpstat -P ALL`, `perf` and `bpftrace` answer questions `top` cannot, and a recorded `top -b -n 2` is only an artifact of two samples one second apart.
For a script, a fleet agent or an alert, never use `top` at all: read the kernel's file.

## Interview questions

> [!question] L5: A server shows `load average: 8.00, 8.00, 8.00` and it has 8 CPUs. Is it saturated?
>
> > [!success]- Answer
> > Not necessarily, and not enough information.
> > On Linux the number is runnable plus uninterruptible tasks, so eight D-state tasks waiting on a disk produce 8.00 with every CPU idle.
> > Equal values in all three windows mean the demand has been steady for tens of minutes.
> > Check `%Cpu(s)` idle and the `R` versus `D` counts in `top`, then run-queue length (`r` in `vmstat`) and PSI.
> >
> > Follow-up: How would the answer differ on macOS?

> [!question] L5: What are the three numbers in `uptime` and what do they average?
>
> > [!success]- Answer
> > They are exponentially damped averages over 1, 5 and 15 minutes of the number of runnable tasks, plus uninterruptible tasks on Linux.
> > They are sampled every five seconds and are not plain windowed averages: the 1-minute value reaches 63 percent of a step after one minute.
> > They are not divided by the CPU count.
> >
> > Follow-up: What does it mean when the 1-minute value is below the 15-minute value?

> [!question] L5: Why does `top -b -n 1` report strange CPU numbers?
>
> > [!success]- Answer
> > A rate needs two samples, and the first frame has only a priming sample taken moments before it.
> > In procps-ng `main()` does a priming task read and sleeps 200 ms (`LIB_USLEEP`) before frame one, so the first frame's `%CPU` and CPU summary cover that short startup interval, not the `-d` delay, and are noisy.
> > macOS documents that the first sample has an invalid `%CPU`.
> > Use `-n 2` and parse the last frame.
> >
> > Follow-up: Which flag on macOS gives two samples?

> [!question] L6: Predict the output: `loadavg_sim.sh sim 1 0 1 60`, and say why it is not `1.00`.
>
> > [!success]- Answer
> > It prints `proc=0.63 sysinfo=0.63 fixed=1299 exact=0.63`.
> > After twelve 5-second samples with `active = 1.0` and `EXP_1 = 1884` the fixed-point value is 1299 of 2048.
> > That is `1 - exp(-1)`, the fraction of a step an EWMA reaches after one time constant.
> > Gregg's measured graph reached about 0.62.
> >
> > Follow-up: What value would `sim 1 0 1 3600` print, and why exactly that?

> [!question] L6: Debug this script. It is meant to print CPU busy percent.
> ```sh
> top -b -n 1 | awk '/^%Cpu/ { print 100 - $8 }'
> ```
>
> > [!success]- Answer
> > Four defects.
> > It reads the first frame, so the percentages cover only a priming interval of a fraction of a second (200 ms in procps-ng), not a settled one-second rate.
> > It hard-codes `$8`, which breaks when the line layout changes (BusyBox prints `CPU:` and macOS prints `CPU usage:`, with different field order).
> > It reads a locale-formatted number, so a decimal-comma locale yields garbage.
> > It also ignores `st`, `hi` and `si`, which the idle subtraction mixes in.
> > Fix: `LC_ALL=C top -b -n 2 -d 1 | top_last_frame.sh`, then match the `id` label by name, or skip `top` and difference two readings of `/proc/stat`.
> >
> > Follow-up: Why is `/proc/stat` better for a script?

> [!question] L6: Load is 40 on a 16-CPU Linux host and `top` shows 95 percent idle. What do you do?
>
> > [!success]- Answer
> > The demand is not CPU.
> > List `D` tasks and their wait channel, look at `iostat` for a stalled device, mounts for a hung NFS server, and an off-CPU view for lock waits.
> > Remember that `TASK_IDLE` kernel threads are excluded, so the D tasks you see in `top` are the contributors.
> > Confirm with `/proc/pressure/io` and `memory`.
> >
> > Follow-up: What would make this number look the same on macOS?

> [!question] L6: Why do `uptime` and `top` sometimes show a load that differs from `/proc/loadavg` by 0.01?
>
> > [!success]- Answer
> > `/proc/loadavg` adds half a hundredth before printing and rounds to nearest, while `sysinfo(2)` returns the raw value and BusyBox `uptime` truncates.
> > Both read the same `avenrun[]`.
> > The lab shows fixed value 1328 printing 0.65 and 0.64.
> >
> > Follow-up: What else can make two readings differ?

> [!question] L7+: Design a host-health signal for a fleet that includes Linux hosts and macOS build machines. Would you use load average?
>
> > [!success]- Answer
> > Load average as one of several context fields, never as the alert.
> > On Linux alert on PSI `cpu some avg10` and run-queue latency, and on I/O pressure for storage, per cgroup for containers.
> > On macOS there is no PSI, so use CPU utilization from the last frame of `top -l 2`, memory pressure and thread counts.
> > The load average is runnable-only on macOS and runnable plus D on Linux, so the same threshold means two different things.
> > Collect by reading `/proc` and `getloadavg(3)`, never by parsing `top`.
> >
> > Follow-up: What would you record so you can explain an incident after the fact?

> [!question] L7+: Explain the Linux code path that makes a blocked NFS read raise the load average, and what keeps it from being exact.
>
> > [!success]- Answer
> > A task blocking in `TASK_UNINTERRUPTIBLE` without `TASK_NOLOAD` or `TASK_FROZEN` gets `sched_contributes_to_load` set in `dequeue_block_task()`.
> > `__block_task()` increments `rq->nr_uninterruptible` on the blocking CPU and `ttwu_do_activate()` decrements it on the waking CPU, so only the global sum is meaningful.
> > Each CPU folds the change of `nr_running + nr_uninterruptible` into `calc_load_tasks` once per `LOAD_FREQ`, and `calc_global_load()` runs 10 ticks later.
> > Inexactness comes from the sampling instant, from the tickless catch-up in `calc_global_nohz()`, and from fixed-point rounding.
> >
> > Follow-up: Which of those is the largest source of error for a burst that lasts one second?

> [!question] L7+: A teammate wants to alert on `load5 / nproc > 1`. Argue against it with evidence, and propose an experiment to settle it.
>
> > [!success]- Answer
> > Evidence: it conflates CPU and uninterruptible demand on Linux, ignores bursts shorter than the time constant, and is host-wide in a container (the kernel has one global `avenrun`).
> > Experiment: on a staging host generate (a) pure CPU demand and (b) pure D-state demand (a stalled mount) and compare the alert, PSI `cpu` and `io`, and run-queue latency, against a latency SLO measured by a client.
> > Keep the signal that predicts the SLO breach with the fewest false pages.
> >
> > Follow-up: Which of the two experiments is hard to run on macOS, and why?

## Related

Prerequisites: [[ps-and-Process-States]]

Next: [[vmstat-iostat-and-mpstat]]

See also: [[Sixty-Second-Linux-Analysis]], [[perf-from-the-Shell]], [[bpftrace-One-Liners]], [[macOS-Diagnostics]], [[Runbooks-as-Tested-Scripts]], [[The-proc-Filesystem]], [[SIGPIPE-and-EPIPE]], [[Zombies-and-Orphans]]

## Further reading

- RFC 546, "TENEX Load Averages for July 1973": the original definition of the load average as runnable demand.
- Linux `kernel/sched/loadavg.c` and `include/linux/sched/loadavg.h`: the whole algorithm, with the distributed-fold and NO_HZ comments.
- Linux `fs/proc/loadavg.c`: the exact `/proc/loadavg` format and rounding.
- Linux `kernel/sched/core.c` (`dequeue_block_task`, `ttwu_do_activate`): which sleeping tasks count.
- `proc_loadavg(5)`, `getloadavg(3)` and procps-ng `uptime(1)` and `top(1)` (man7.org): the documented behavior, including the `top` field and key reference.
- procps-ng `src/top/top.c`, `library/pids.c`, `library/stat.c`: how `top` forms its percentages and why the first frame is special.
- Apple `xnu` `osfmk/kern/sched_average.c` and `bsd/kern/kern_synch.c`; FreeBSD `sys/kern/kern_synch.c`: the BSD load average that counts runnable threads only.
- Brendan Gregg, "Linux Load Averages: Solving the Mystery" (2017-08-08): the 1993 patch, decomposition of a real load, and the "better metrics" list.
- Linux `Documentation/accounting/psi.rst`: pressure stall information, the saturation signal that replaces load average.
