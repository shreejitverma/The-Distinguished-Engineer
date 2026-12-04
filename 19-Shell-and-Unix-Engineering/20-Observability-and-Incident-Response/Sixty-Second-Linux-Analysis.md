---
type: playbook
track: [sde, distinguished, low-latency]
level:
status: solid
last_reviewed:
sources:
  - "https://www.brendangregg.com/Articles/Netflix_Linux_Perf_Analysis_60s.pdf"
  - "https://www.brendangregg.com/blog/2017-08-08/linux-load-averages.html"
  - "https://www.brendangregg.com/linuxperf.html"
  - "https://pubs.opengroup.org/onlinepubs/9799919799/idx/utilities.html"
  - "https://pubs.opengroup.org/onlinepubs/9799919799/utilities/V3_chap02.html"
  - "https://pubs.opengroup.org/onlinepubs/9799919799/utilities/set.html"
  - "https://raw.githubusercontent.com/torvalds/linux/master/kernel/sched/loadavg.c"
  - "https://raw.githubusercontent.com/torvalds/linux/master/include/linux/sched/loadavg.h"
  - "https://raw.githubusercontent.com/torvalds/linux/master/fs/proc/loadavg.c"
  - "https://raw.githubusercontent.com/torvalds/linux/master/mm/show_mem.c"
  - "https://raw.githubusercontent.com/torvalds/linux/master/mm/oom_kill.c"
  - "https://raw.githubusercontent.com/torvalds/linux/master/net/ipv4/tcp_input.c"
  - "https://raw.githubusercontent.com/torvalds/linux/master/net/ipv4/proc.c"
  - "https://raw.githubusercontent.com/torvalds/linux/master/kernel/hung_task.c"
  - "https://raw.githubusercontent.com/torvalds/linux/master/net/netfilter/nf_conntrack_core.c"
  - "https://raw.githubusercontent.com/torvalds/linux/master/Documentation/accounting/psi.rst"
  - "https://raw.githubusercontent.com/torvalds/linux/master/Documentation/admin-guide/iostats.rst"
  - "https://raw.githubusercontent.com/torvalds/linux/master/Documentation/admin-guide/sysctl/kernel.rst"
  - "https://raw.githubusercontent.com/torvalds/linux/master/Documentation/admin-guide/cgroup-v2.rst"
  - "https://man7.org/linux/man-pages/man1/uptime.1.html"
  - "https://man7.org/linux/man-pages/man8/vmstat.8.html"
  - "https://man7.org/linux/man-pages/man1/free.1.html"
  - "https://man7.org/linux/man-pages/man1/top.1.html"
  - "https://man7.org/linux/man-pages/man1/dmesg.1.html"
  - "https://man7.org/linux/man-pages/man5/proc_loadavg.5.html"
  - "https://man7.org/linux/man-pages/man5/proc_stat.5.html"
  - "https://man7.org/linux/man-pages/man5/proc_meminfo.5.html"
  - "https://man.archlinux.org/man/mpstat.1"
  - "https://man.archlinux.org/man/pidstat.1"
  - "https://man.archlinux.org/man/sar.1"
  - "https://raw.githubusercontent.com/sysstat/sysstat/master/man/iostat.in"
  - "https://gitlab.com/procps-ng/procps/-/raw/master/src/uptime.c"
  - "https://gitlab.com/procps-ng/procps/-/raw/master/src/vmstat.c"
  - "https://gitlab.com/procps-ng/procps/-/raw/master/library/stat.c"
  - "https://gitlab.com/procps-ng/procps/-/raw/master/library/meminfo.c"
  - "https://gitlab.com/procps-ng/procps/-/raw/master/library/uptime.c"
  - "https://raw.githubusercontent.com/mirror/busybox/master/procps/uptime.c"
  - "https://raw.githubusercontent.com/mirror/busybox/master/procps/free.c"
  - "https://api.github.com/repos/mirror/busybox/contents/procps"
  - "https://kernelnewbies.org/Linux_4.20"
  - "https://pubs.opengroup.org/onlinepubs/9799919799/functions/fprintf.html"
  - "https://raw.githubusercontent.com/torvalds/linux/master/security/Kconfig"
  - "https://raw.githubusercontent.com/sysstat/sysstat/master/rd_stats.h"
  - "https://raw.githubusercontent.com/sysstat/sysstat/master/pidstat.h"
  - "https://raw.githubusercontent.com/sysstat/sysstat/master/man/sar.in"
  - "https://raw.githubusercontent.com/uutils/coreutils/main/src/uu/uptime/src/uptime.rs"
  - "https://raw.githubusercontent.com/uutils/coreutils/main/src/uucore/src/lib/features/uptime/mod.rs"
---

# The Sixty-Second Linux Analysis

> [!summary] Claim
> Ten stock commands, run in a fixed order for about a minute, answer "which resource is erroring, saturated, or busy" well enough to pick the next tool, because each one reads a kernel counter that already exists and the order puts errors and queues ahead of utilization.

Part of [Observability and Incident Response](README.md) in [Shell and Unix Engineering](../README.md).

Kernel source was read from Linux master as fetched on 2026-11-28, and man pages are the pages current on that date; release kernels and older distributions differ, so a function or column name is a pointer and not a stable interface.
Lab status: the lab ran once, on macOS 27.3 under `/bin/sh` (bash 3.2.57 in POSIX mode), where 36 of 36 tests passed.
No Linux host was available, so no diagnostic tool ran for real: every report the lab parses is a fixture, and the fixtures say whether they come from Gregg's post or were written to the man-page format.

## TL;DR

- Mechanism: `uptime`, `dmesg | tail`, `vmstat 1`, `mpstat -P ALL 1`, `pidstat 1`, `iostat -xz 1`, `free -m`, `sar -n DEV 1`, `sar -n TCP,ETCP 1`, `top` each print a different view of counters the kernel already keeps in `/proc` and `/dev/kmsg`, so the cost of looking is a few reads per second.
- Rule: look for errors and saturation (queues, waiting, drops, retransmits) before utilization, skip the first since-boot line of `vmstat` and `iostat`, and write down which resources you exonerated.
- Trap: the numbers are not what their names suggest: Linux load average counts uninterruptible tasks, `%util` of 100 on a parallel device is not saturation, and `free` is not "available".
- Portability: none of the ten is a POSIX utility, four commands (`mpstat`, `pidstat`, `iostat`, `sar`) come from the `sysstat` package, which Gregg's post says must be installed, and macOS has `uptime`, `top`, `iostat` and `dmesg` with different options and no `vmstat`, `mpstat`, `pidstat`, `free` or `sar` (measured on this host, 2026-11-28).
- Not for: finding why a specific request is slow (use [[strace-for-Incidents]], [[perf-from-the-Shell]], [[bpftrace-One-Liners]]), or for fleet-wide trends, which need always-on metrics.

## Mental model

```mermaid
flowchart LR
  A["1 uptime<br/>load trend"] --> B["2 dmesg tail<br/>kernel errors"]
  B --> C["3 vmstat 1<br/>run queue, swap"]
  C --> D["4 mpstat -P ALL 1<br/>one hot CPU?"]
  D --> E["5 pidstat 1<br/>which process"]
  E --> F["6 iostat -xz 1<br/>disk queue, await"]
  F --> G["7 free -m<br/>available memory"]
  G --> H["8 sar -n DEV 1<br/>NIC throughput"]
  H --> I["9 sar -n TCP,ETCP 1<br/>retransmits"]
  I --> J["10 top<br/>cross-check"]
  J --> K{"A resource is erroring<br/>or saturated?"}
  K -->|yes| L["drill down with a sibling tool"]
  K -->|no| M["exonerate it, widen the search"]
```

The arrows are an order, not a pipeline: each step narrows the question the next one asks.
Steps 1 and 2 are cheap and global (is anything on fire, did the kernel already say so), steps 3 to 6 walk the CPU and disk resources from the whole machine down to one process or one device, steps 7 to 9 do the same for memory and network, and step 10 re-checks the first answer against a different tool to catch a load that changed while you were reading.
The diamond is the point of the exercise: the output is a short list of resources that are erroring or saturated, plus the list you ruled out, and only then do you reach for a heavier tool.
This is Gregg's own framing: "Look for errors and saturation metrics, as they are both easy to interpret, and then resource utilization", with the USE Method behind it (Netflix Performance Engineering, 2015-11-30).

## How it works

### Why these ten, in this order

The checklist comes from the Netflix Performance Engineering team's post "Linux Performance Analysis in 60,000 Milliseconds" (2015-11-30), which lists exactly the ten commands above and calls them the first 60 seconds of an optimized investigation.
The post says Netflix has fleet tools (Atlas for cloud-wide monitoring, Vector for on-demand instance analysis) that "help us solve most issues", and that the checklist is for the times an engineer must log in to an instance, so it is a break-glass procedure for one host and not a monitoring system.
The post's own example hosts are 32-CPU EC2 instances (`_x86_64_ (32 CPU)` in the `mpstat`, `pidstat` and `iostat` headers), which matters when you read thresholds such as "`r` greater than the CPU count".

| Step | Command | Reads (where verified) | Question it answers |
|------|---------|------------------------|---------------------|
| 1 | `uptime` | load averages from the scheduler (`kernel/sched/loadavg.c`), uptime and utmp (man `uptime(1)`: `/proc`, `/var/run/utmp`) | Is demand rising or falling, and was I late? |
| 2 | `dmesg \| tail` | the kernel ring buffer, via `/dev/kmsg` since kernel 3.5.0 (man `dmesg(1)`) | Did the kernel already report OOM, hung tasks, drops, I/O errors? |
| 3 | `vmstat 1` | `/proc/stat` and `/proc/meminfo` handles in `procps-ng` `vmstat.c`, plus its vmstat counters | Is the CPU run queue longer than the CPU count; is it swapping? |
| 4 | `mpstat -P ALL 1` | per-CPU time counters (sysstat, man `mpstat(1)`) | Is one CPU hot while the average looks fine? |
| 5 | `pidstat 1` | per-task counters, `/proc/PID/stat` and `/proc/PID/status` (sysstat `pidstat.h`, man `pidstat(1)`) | Which process burns the CPU? |
| 6 | `iostat -xz 1` | `/proc/diskstats` (kernel `iostats.rst`) | Is a block device queueing, and how long do requests take? |
| 7 | `free -m` | `/proc/meminfo` (man `free(1)`) | Is there memory available without swapping? |
| 8 | `sar -n DEV 1` | per-interface counters in `/proc/net/dev` (sysstat `rd_stats.h`, man `sar(1)`) | Is a NIC near its limit? |
| 9 | `sar -n TCP,ETCP 1` | the TCP MIB counters in `/proc/net/snmp` (sysstat `rd_stats.h`; man `sar(1)` names the SNMP objects) | Are connections failing or segments being retransmitted? |
| 10 | `top` | per-task and global counters (man `top(1)`) | Does anything look different from the earlier steps? |

The kernel files behind steps 3 to 9 were read through the man pages, the `procps-ng` sources named above, and the sysstat headers that name the files the tools open: `rd_stats.h` defines `NET_DEV` as `/proc/net/dev` and `NET_SNMP` as `/proc/net/snmp`, and `pidstat.h` defines `PID_STAT` as `/proc/%u/stat`, `PID_STATUS` as `/proc/%u/status`, and per-thread `TASK_STAT` under `/proc/%u/task/%u/` (sysstat master, as of 2026-11).

### Step 1: `uptime` and the load average

`uptime` prints the time, the uptime, the number of users, and three load averages (man `uptime(1)`).
Its man page defines them as "the average number of processes that are either in a runnable or uninterruptible state", not normalized by CPU count: "a load average of 1 means a single CPU system is loaded all the time while on a 4 CPU system it means it was idle 75% of the time".

The kernel side is `kernel/sched/loadavg.c`.
Its header comment says the global load average "is an exponentially decaying average of nr_running + nr_uninterruptible", sampled once per `LOAD_FREQ`, and that per-CPU deltas are folded into a global accumulator so that machines with many CPUs do not pay for `for_each_possible_cpu()` on every sample.
`include/linux/sched/loadavg.h` fixes the arithmetic: `FSHIFT` is 11 (so 1.0 is 2048), `LOAD_FREQ` is `5*HZ+1` (about 5 seconds), and the decay constants are `EXP_1 = 1884`, `EXP_5 = 2014`, `EXP_15 = 2037`.
One step is `calc_load()`: `newload = load * exp + active * (FIXED_1 - exp)`, plus `FIXED_1 - 1` when `active >= load`, then divided by `FIXED_1`.
So the average rounds up while demand rises and truncates down while it falls.
`fs/proc/loadavg.c` formats the three values with an offset of `FIXED_1/200` (half of 0.01) before truncating, and prints a fourth field `nr_running()/nr_threads` and a fifth field, the last PID allocated in the reader's PID namespace.

Three consequences follow from the code, and the lab's `ewma` mode replays the same integer arithmetic so they are checkable:

1. The constants are `round(2048 * exp(-5/T))` for `T` of 60, 300 and 900 seconds (the lab derives 1884, 2014, 2037 and its test compares them with the kernel's values), but rounding to an integer shifts the effective time constants: `-5 / ln(EXP/2048)` is 59.9 s, 298.7 s and 928.4 s (computed by `awk` while researching this note).
   The "15 minute" average is closer to a 15.5 minute one.
2. After a step change the 1-minute average reaches about 63 percent of the new level in one time constant and about 95 percent in three (1 - e^-1 = 0.632, 1 - e^-3 = 0.950).
   The lab replays 12 ticks (60 seconds) of constant demand 10 from idle and prints `load1=6.33 load5=1.82 load15=0.63`; the analytic 1-minute value is 6.32, and the 0.01 excess is consistent with the round-up branch and the display offset above.
   Replaying 60 ticks gives `load15=2.77`, not the analytic 2.83, because the 15-minute constant is slower than 900 seconds.
3. The number is a sampled estimate: `get_avenrun()` carries the comment "These values are estimates at best, so no need for locking", and `nr_uninterruptible` is not tracked accurately per CPU ("only the sum of nr_uninterruptible over all CPUs yields the correct result").

Why uninterruptible tasks count is history, not design: Gregg traced it to a patch by Matthias Urlichs dated 1993-10-29, in Linux 0.99 patchlevel 14, whose message says processes "waiting on 'fast', i.e. noninterruptible, I/O, also consume resources" and that it seemed "nonintuitive that the load average goes down when you replace your fast swap disk with a slow swap disk" (Gregg, "Linux Load Averages: Solving the Mystery", 2017-08-08).
So a Linux load of 30 can mean 30 tasks wanting CPU or 30 tasks stuck in disk or NFS waits, and the load average alone cannot tell which; `vmstat`'s `r` and `b` columns (step 3) split them.

Reading for scripts: prefer `/proc/loadavg` to parsing `uptime`.
The kernel writes `%lu.%02lu`, so `/proc/loadavg` always uses a dot, while `procps-ng` `uptime` calls `setlocale(LC_ALL, "")` in `src/uptime.c` and formats with `snprintf("... %.2f ...")` in `library/uptime.c`, and POSIX specifies that every `fprintf` `%f` conversion takes its radix character from `LC_NUMERIC` of the current locale, so under a comma locale such as `de_DE` that call prints a decimal comma (POSIX.1-2024 `fprintf`; the behavior itself was not run, because the Debian matrix image has only the `C`, `C.utf8` and `POSIX` locales).
Also, `/proc/loadavg` is not namespaced for the averages: `get_avenrun()` and `nr_running()` and `nr_threads` are global, and only the fifth field comes from `task_active_pid_ns(current)`, so inside a container `uptime` reports the host's load.

### Step 2: `dmesg | tail`

`dmesg` reads the kernel ring buffer; since kernel 3.5.0 its default is `/dev/kmsg` instead of `syslog(2)`, and `-S` forces the old interface (man `dmesg(1)`).
Whether an unprivileged user may read it is `kernel.dmesg_restrict`: with 1, "users must have CAP_SYSLOG" (`Documentation/admin-guide/sysctl/kernel.rst`), and `CONFIG_SECURITY_DMESG_RESTRICT` sets the default (its upstream Kconfig default is `n`, in `security/Kconfig`; distributions may enable it).
The messages that matter for a performance incident have fixed formats in the kernel source:

| Message | Source | What it tells you |
|---------|--------|-------------------|
| `NAME invoked oom-killer: gfp_mask=..., order=..., oom_score_adj=...` | `mm/oom_kill.c`, `dump_header()` | the allocation that triggered reclaim failure |
| `Out of memory: Killed process PID (NAME) total-vm:..kB, anon-rss:..kB, file-rss:..kB, shmem-rss:..kB, UID:.. pgtables:..kB oom_score_adj:..` | `mm/oom_kill.c`, `__oom_kill_process()`; the prefix is `Memory cgroup out of memory` for a cgroup limit | who died and how big it was |
| `INFO: task NAME:PID blocked for more than N seconds.` and `blocked in I/O wait for more than N seconds.` | `kernel/hung_task.c` | a task in uninterruptible sleep too long |
| `PROTO: Possible SYN flooding on port ADDR:PORT. Sending cookies.` or `Dropping request.` | `net/ipv4/tcp_input.c`, `tcp_syn_flood_action()` | the accept queue or SYN queue overflowed |
| `nf_conntrack: table full, dropping packet`, or `nf_conntrack: table full in netns N, dropping packet` outside the initial namespace | `net/netfilter/nf_conntrack_core.c` | the connection-tracking table is exhausted |

Four traps hide in those formats:

- The hung-task line has two spellings (`blocked for` and `blocked in I/O wait for`, from `blocked%s for more than %ld seconds`), so a `grep 'blocked for more than'` misses the I/O-wait case; the lab's `dmesg` mode matches both.
- The SYN-flood warning prints once per listening socket: `tcp_syn_flood_action()` sets `synflood_warned` as it prints the first message, and nothing prints at all when `tcp_syncookies` is 2 (`syncookies != 2` in the source).
  The absence of the message does not prove there were no drops; the counters `TCPReqQFullDoCookies` and `TCPReqQFullDrop` (named in `net/ipv4/proc.c`) keep counting.
- The warning macros are `net_info_ratelimited` (the SYN-flood line) and `net_warn_ratelimited` (the conntrack lines), so a storm is rate-limited and the ring buffer holds a sample, not a census.
- Hung-task reports are budgeted: the source decrements `hung_task_warnings_budget` (initialized from `sysctl_hung_task_warnings`, 10 in `kernel/hung_task.c`) and then logs "further per-task details suppressed until warning budget is reset (see sysctl kernel.hung_task_warnings)".

`dmesg | tail` shows only the last ten lines, so an event older than a burst of unrelated chatter is invisible; the lab's fixture has six events followed by ten ordinary lines, and `tail -n 10` finds none of them.
Use a filter instead: `dmesg -l err+` selects `err` and everything more severe (man `dmesg(1)`: "Appending a plus + to a level name also includes all higher levels"), and `--since` takes absolute or relative times.
`-T` converts the seconds-since-boot stamps to wall-clock time but, per the man page, "the timestamp could be inaccurate": the time source "is not updated after system SUSPEND/RESUME", so only messages after the last resume are right.
Also, the pipeline `dmesg | tail` reports `tail`'s exit status (POSIX.1-2024 XCU 2.9.2), so a `dmesg` that failed with "Operation not permitted" looks like success unless `pipefail` is set; the lab's `capture` mode runs `dmesg` into a file and records its status instead.

### Step 3: `vmstat 1`

`vmstat` prints one line per interval.
The man page states the contract in three sentences.
The first report "gives averages since the last reboot".
Additional reports "give information on a sampling period of length delay".
And "the process and memory reports are instantaneous in either case".
In `procps-ng` `src/vmstat.c` the first line divides the cumulative `si`, `so`, `bi`, `bo`, `in` and `cs` counters by the uptime from `procps_uptime()`, and computes the CPU percentages from the cumulative tick counters; later lines use deltas.
So the first line of `vmstat 1` is a since-boot average for the rate and CPU columns and an instant for `r`, `b`, `swpd`, `free`, `buff` and `cache`; `-y` (`--no-first`) omits it.
The delay must be a positive integer: the source rejects anything below 1 with "delay must be positive integer".

Reading the columns, as Gregg gives them and as the source confirms:

- `r` is runnable tasks, running or waiting for a CPU.
  `library/stat.c` reads `procs_running` from `/proc/stat` and subtracts one ("exclude itself"), so `vmstat` does not count its own task.
  An `r` above the CPU count is run-queue saturation, and unlike the load average it excludes uninterruptible sleepers.
- `b` is tasks blocked for I/O (`procs_blocked`), the other half of what the load average adds.
- `si` and `so` are swap in and out; non-zero values mean memory pressure serious enough to page.
- `us sy id wa st` are percentages of total CPU time.
  In `vmstat.c`, `sy` is the sum of the system, IRQ and soft-IRQ tick counters (named `stat_SYS`, `stat_IRQ`, `stat_SRQ` in the source), so it includes interrupt time, and `us` includes nice time.
  `mpstat` reports `%sys` without interrupt time ("Note that this does not include time spent servicing hardware and software interrupts") and breaks out `%irq` and `%soft`.
  The two tools therefore disagree on `sy` versus `%sys` when interrupt load is high.
- `wa` is iowait.
  The `proc_stat(5)` page calls the underlying value "not reliable", for three reasons.
  The CPU does not wait for I/O, the task does.
  On multi-core machines the waiting task is on no CPU, so per-CPU iowait is hard to define.
  And the field "may decrease in certain conditions".
  Treat a persistent `wa` as a pointer to the disk (step 6), never as a measurement.
- `st` is time stolen by a hypervisor; `gu` (guest time) appears in newer `procps-ng` as an eighteenth column, which is why the lab finds columns by name, not by position.

The lab's `vmstat` mode skips the since-boot row, finds columns by header name across repeated headers and the extra `gu` column, and flags `r > ncpu`.
A CPU count equal to `r` is not saturation: the lab asserts that 32 on a 32-CPU host is `runq_saturated=no` and 32 on a 31-CPU host is `yes`, matching Gregg's "greater than the CPU count".

### Step 4: `mpstat -P ALL 1`

`mpstat` prints CPU utilization per processor and an `all` row that is the average over processors (sysstat man page).
Its purpose in the checklist is imbalance: the average can look idle while one CPU is pinned by a single-threaded process, which Gregg lists as the example for a single hot CPU.
Per the man page, an interval of 0 reports since boot, offline CPUs are not shown, and `%iowait` is "the percentage of time that the CPU or CPUs were idle during which the system had an outstanding disk I/O request", with the same caveats as above.
The deep treatment of the CPU-time columns and the other `mpstat` modes (`-I`, `-n`) belongs to [[vmstat-iostat-and-mpstat]].

### Step 5: `pidstat 1`

With no flags `pidstat` reports CPU for "active tasks (tasks with non-zero statistics values)", and `%CPU` is the total across CPUs unless `-I` divides by the CPU count.
That is why Gregg's sample shows a Java process at 1591 percent: it is using almost 16 CPUs of a 32-CPU host.
Two details from the man page matter for incident use.
Statistics of a child process "are collected only when it finishes or it is killed", so a still-running forked worker does not appear in the child figures.
An interval of 0, or no interval, reports "for the time since system startup (boot)", so always pass a positive interval.
Unlike `top`, it prints a rolling log, so you can paste it into the incident record.

### Step 6: `iostat -xz 1`

`iostat -x` prints extended per-device statistics; `-z` omits devices with no activity in the interval; and the first report is "the time since the system was booted, unless the -y option is used" (sysstat man page).
Fields change across sysstat releases, which is the main reason to parse by name:

| 2015 sample (Gregg) | Current sysstat man page | Note |
|---------------------|--------------------------|------|
| `avgrq-sz` (sectors) | `areq-sz` (KiB) | "In previous versions, this field was known as avgrq-sz and was expressed in sectors" |
| `avgqu-sz` | `aqu-sz` | renamed |
| `svctm` | not documented | the current man page has no `svctm` |
| `await` | `await`, `r_await`, `w_await` (plus `d_await`, `f_await`) | includes "the time spent by the requests in queue and the time spent servicing them" |

`%util` is "percentage of elapsed time during which I/O requests were issued to the device".
The same man page says saturation occurs when it is "close to 100% for devices serving requests serially".
For "devices serving requests in parallel, such as RAID arrays and modern SSDs, this number does not reflect their performance limits".
The kernel side explains why (`Documentation/admin-guide/iostats.rst`): field 10 (`io_ticks`) "increases so long as field 9 is nonzero", where field 9 is I/Os in flight, so one request in flight for a whole second and 100 requests in flight for that second both yield 100 percent; and since Linux 5.0 it "counts jiffies when at least one request was started or completed", with some time unaccounted when a request runs more than 2 jiffies under concurrency.
Field 11, the weighted milliseconds, is incremented by "the number of I/Os in progress (field 9) times the number of milliseconds spent doing I/O since the last update", which is what makes an average queue length (`aqu-sz`) computable.
Gregg's heuristics are `avgqu-sz` above 1 as possible saturation ("although devices can typically operate on requests in parallel") and `%util` above 60 as likely poor performance, and he adds that a logical disk fronting many back-end disks can show 100 percent while the back ends are far from saturated.
The lab's `iostat` mode applies both thresholds as parameters (default 60 and 1), skips report 1, and reads both generations of column names.

### Step 7: `free -m`

`free` reads `/proc/meminfo`; its `used` column is "Used or unavailable memory (calculated as total - available)", `buff/cache` is `Buffers` plus `Cached` plus `SReclaimable`, and `available` is the kernel's estimate of memory "available for starting new applications, without swapping" (man `free(1)`, `proc_meminfo(5)`: `MemAvailable` since Linux 3.14).
The estimate is `si_mem_available()` in `mm/show_mem.c`: free pages minus `totalreserve_pages`, plus the file page cache (active and inactive file LRU pages) minus the smaller of half that cache and the summed low watermarks (`pagecache -= min(pagecache / 2, wmark_low)`), plus reclaimable slab and other reclaimable kernel memory minus the same kind of bound, clamped at zero; the source comment is "Assume at least half of the page cache, or the low watermark worth of cache, needs to stay".
`procps-ng` `library/meminfo.c` adds defensive fallbacks, and the lab mirrors them: if `MemAvailable` reads as zero (as it does when the field is absent, before Linux 3.14) it uses `MemFree`, and if it exceeds `MemTotal` it uses `MemFree` too, with the source comment that such values appear "when running within a lxc container where such values will be dramatically distorted over those of the host".
Gregg's 2015 sample shows an older layout with a `-/+ buffers/cache` row; the current man page documents no such row, which is why advice that says "read the `-/+` line" is stale.
Gregg also notes that ZFS on Linux keeps its own cache that `free` does not account for, so a ZFS host can look short of memory while the ARC would give it back.
BusyBox's `free` prints `total used free shared buff/cache available`, and with `CONFIG_DESKTOP` enabled it accepts a single leading flag (`-b -k -m -g -h`) in `procps/free.c`; it is not `procps-ng`.

### Steps 8 and 9: `sar -n DEV 1` and `sar -n TCP,ETCP 1`

`sar -n DEV` prints per-interface packets and kibibytes per second; `%ifutil` is "the greater of rxkB/s or txkB/s" for full-duplex and the sum for half-duplex, as a share of link speed (man `sar(1)`).
Gregg's own sample shows `%ifutil` at 0.00 on a busy interface and says it "seems to not be working in this example", so compare `rxkB/s` with the link speed yourself (22 MB/s is about 176 Mbit/s on a 1 Gbit/s link).
`-n TCP` gives `active/s` (CLOSED to SYN-SENT transitions), `passive/s` (LISTEN to SYN-RCVD), `iseg/s` and `oseg/s`; `-n ETCP` gives `atmptf/s`, `estres/s`, `retrseg/s`, `isegerr/s` and `orsts/s`.
The retransmit column was `retrans/s` in the 2015 post and is `retrseg/s` in the current man page; and `retrans/s` also exists in `sar -n NFS` as RPC retransmits.
So any script keyed on the name `retrans/s` alone can read NFS data as TCP data, which the lab demonstrates: `table 'retrans/s'` on a mixed fixture returns the NFS row, while `table 'retrseg/s|retrans/s,isegerr/s'` requires both names and returns only the TCP rows.
The man page also says TCPv4 statistics "depend on sadc's option -S SNMP" when read from collected archives.
The socket-level view that explains these counters is [[ss-and-Socket-States]].

### Step 10: `top`

`top` is the cross-check: the load average line, the task counts (running, sleeping, stopped, zombie), the `%Cpu(s)` breakdown, memory, and a per-task table, all from one screen.
Gregg's guidance is that it "can be handy to run it to see if anything looks wildly different from the earlier commands", and that its weakness is time: evidence of an intermittent issue is lost when the screen clears, so he suggests pausing with Ctrl-S and resuming with Ctrl-Q.
For a recorded run use batch mode, `top -b -n 1` (man `top(1)`: `-b` is batch mode "which could be useful for sending output from top to other programs or to a file", `-n` is the number of iterations).
Interactive keys and the load-average column details are in [[top-and-Load-Average]]; process states are in [[ps-and-Process-States]].

### Pressure stall information: the modern complement

Since Linux 4.20 the kernel also exports pressure stall information (PSI) in `/proc/pressure/cpu`, `memory` and `io` (and per cgroup, for example `cpu.pressure` in `cgroup-v2.rst`).
Each file has a `some` line (share of time at least some tasks were stalled) and a `full` line (all non-idle tasks stalled at once), with `avg10`, `avg60`, `avg300` percentages and a cumulative `total` in microseconds (`Documentation/accounting/psi.rst`).
For CPU, `full` is undefined at the system level and "has been reported since 5.13, so it is set to zero for backward compatibility".
PSI answers "how much of the time did work wait" directly, which the load average and `r` only approximate; a poll-based trigger interface takes `some 150000 1000000` (150 ms of stall in a 1 s window), with windows from 500 ms to 10 s and a multiple-of-2-seconds rule for unprivileged users.
The introduction version is confirmed by the Linux 4.20 release notes at kernelnewbies.org, which list "psi: pressure stall information for CPU, memory, and IO" as a featured change; the file formats above are from `psi.rst` as fetched.
The lab's `psi` mode parses one pressure file and flags `avg10` above a threshold.

### Running the checklist as a bounded, recorded session

The post's commands are written for a person at a terminal: `vmstat 1` runs until Ctrl-C.
In a script every one needs a count.
The lab's `capture` mode runs the ten steps in order with `vmstat 1 N`, `mpstat -P ALL 1 N`, `pidstat 1 N`, `iostat -xz 1 N`, `sar -n DEV 1 N`, `sar -n TCP,ETCP 1 N`, `top -b -n 1`, writes each output to `NN-name.out`, records each exit status, reports an absent tool as `MISSING`, and exits non-zero if any tool was missing or failed.
`SIXTY_PATH` selects where the tools are looked up, which is how the tests substitute stubs for the real tools.
Six interval tools run one after another at `N=10` take about 60 seconds of sampling (6 x 10 x 1 s).
Running them in parallel is shorter but makes the samplers compete with each other and with the workload you are measuring, so the lab runs them one at a time.

## Numbers and limits

| Quantity | Value | Source (as of 2026-11) |
|----------|-------|------------------------|
| Load-average sampling period | `LOAD_FREQ = 5*HZ+1`, about 5 s | `include/linux/sched/loadavg.h`, Linux master |
| Fixed-point scale | `FSHIFT = 11`, 1.0 = 2048 | same |
| Decay constants | `EXP_1 = 1884`, `EXP_5 = 2014`, `EXP_15 = 2037` | same; the lab derives them and the test compares |
| Effective time constants of those integers | 59.9 s, 298.7 s, 928.4 s | computed by `awk` from the constants, 2026-11-28 |
| 1-minute average after 60 s of demand 10 from idle | 6.33 (analytic 6.32) | produced by the lab, `ewma 12 10` |
| 15-minute average after 300 s of demand 10 from idle | 2.77 (analytic with exact 900 s: 2.83) | produced by the lab, `ewma 60 10` |
| 1-minute average after 60 s of no demand from 10 | 3.67 (analytic 3.68) | produced by the lab, `ewma 12 0 10` |
| `/proc/loadavg` fields | five: three averages, `running/threads`, last PID | `fs/proc/loadavg.c`; `proc_loadavg(5)` |
| `dmesg` default buffer query size | 16392 bytes (`-s`) | `dmesg(1)` man page |
| `vmstat` minimum delay | 1 second, positive integer | `procps-ng` `src/vmstat.c` |
| PSI averaging windows | 10 s, 60 s, 300 s | `Documentation/accounting/psi.rst` |
| PSI trigger window | 500 ms to 10 s; unprivileged: multiple of 2 s | same |
| Gregg heuristic: run queue | `r` greater than the CPU count is saturation | Netflix post, 2015-11-30 |
| Gregg heuristic: system time | over 20 percent "can be interesting" | same |
| Gregg heuristic: disk | `avgqu-sz` above 1 and `%util` above 60 percent | same |
| Gregg example: one process | 1591 `%CPU` is almost 16 CPUs | same; 32-CPU host |
| Tools present on this macOS 27.3 host | `uptime`, `dmesg`, `iostat`, `top`, `vm_stat`, `netstat`; absent: `vmstat`, `mpstat`, `pidstat`, `free`, `sar`, `ss`, `nstat` | measured with `command -v`, 2026-11-28 |
| macOS `dmesg` as a normal user | "Unable to obtain kernel buffer: Operation not permitted", usage `sudo dmesg` | measured, 2026-11-28 |
| macOS load average | `uptime` prints `load averages:` with no commas; `sysctl vm.loadavg` prints `{ a b c }` | measured, 2026-11-28 |
| macOS page size (`vm_stat`) | 16384 bytes | measured, 2026-11-28 |
| Lab tests | 36 | `sixty_test.bats`; all passed once under macOS `/bin/sh` |

Anything not in this table that looks like a number in the text is either quoted from the cited man page or stated as not run or not fetched.
No overhead figure is given for the checklist: reading `/proc` at one-second intervals is small, but cost grows with the number of tasks for `pidstat` and `top`, and this note did not measure it.

## Portability

| Environment | What matters for this topic | Evidence |
|-------------|-----------------------------|----------|
| POSIX sh | none of the ten is a POSIX utility: `uptime`, `dmesg`, `vmstat`, `mpstat`, `pidstat`, `iostat`, `free`, `sar`, `top` are absent from the POSIX.1-2024 utility index; the pipeline status rule and `pipefail` are specified | `idx/utilities.html` (searched for each name; only `tail` is listed); XCU 2.9.2 Pipelines; the `set` change history in XCU chapter 2 reads "Austin Group Defect 789 is applied, adding -o pipefail" (Issue 8) |
| macOS bash 3.2 (`/bin/sh`) | the lab passed 36 of 36; `set -o pipefail` works, `sh -c 'exit 3' \| cat` gives 3 with it; `yes \| head -n 1` gives 141 with it | author's run, 2026-11-28; the pipefail results (3 and 141) re-measured on the same host by the verify pass, 2026-11-28 |
| Shells other than macOS bash 3.2 | the lab was run once, under macOS `/bin/sh` only; the script uses `case`, `$((...))`, `${#n}`, `command -v` and `$(...)`, and the pipefail test feature-detects `set -o pipefail` and asserts 3 where it exists | lab test `pipeline: with pipefail ...`; no other shell was run for this note (2026-11) |
| Signalled pipeline stages under `pipefail` | exit status is 128+N in most shells, 256+N in ksh93, 384+N in yash, so `vmstat 1 \| head` reports 141, 269 or 397 for SIGPIPE | measured in the shell matrix (2026-10); bash 3.2 gave 141 here |
| procps-ng (`uptime`, `vmstat`, `free`, `top`) | the GNU/Linux implementations the post assumes; `uptime` has `-s`, `-p`, `-r`, `-c`; `vmstat` has `-y`, `-w`, `-S`, `-t` | man pages `uptime(1)`, `vmstat(8)`, `free(1)`, `top(1)` |
| util-linux `dmesg` | `-T`, `-l`, `--since`, `-H`, `-J`, `-S`, `-s`; escapes unprintable characters unless `--noescape` | man page `dmesg(1)` |
| sysstat (`mpstat`, `pidstat`, `iostat`, `sar`) | not installed by default on many images; column names changed between releases | man pages; `iostat.in` field notes |
| macOS and BSD utilities | `uptime`, `dmesg` (needs root), `iostat -d -w 1 -c 2` (columns `KB/t tps MB/s`), `top -l`, `vm_stat`, `sysctl vm.loadavg`; no `vmstat`, `mpstat`, `pidstat`, `free`, `sar` on this host | measured on macOS 27.3, 2026-11-28; the FreeBSD pages were not fetched, so this row makes no claim about other BSDs |
| BusyBox | `procps/` in `mirror/busybox` master has `uptime.c`, `free.c`, `top.c`, `iostat.c`, `mpstat.c`; it has no `vmstat.c`, `pidstat.c` or `sar`; `util-linux/dmesg.c` exists; `uptime` prints `load average: a, b, c`; output formats of `iostat` and `mpstat` were not compared | GitHub contents API listing and source, 2026-11-28; BusyBox 1.37.0 in the Alpine matrix image lists `mpstat`, `iostat`, `free`, `uptime`, `top` and `dmesg` applets and no `vmstat`, `pidstat` or `sar`, and `busybox uptime` printed `load average: 0.40, 0.29, 0.20` (measured, 2026-11-28) |
| awk implementations | the lab replays the load average through every installed awk; Debian's `busybox awk` (1:1.37.0-6) is built without math support and refuses `exp()` with `Math support is not compiled in`, so the `ewma` mode fails there while Alpine's `busybox awk`, gawk, mawk and original-awk print the same constants | lab test `awk: every installed implementation ...`, run in both matrix images, 2026-12-02 |
| uutils coreutils | ships `uptime` (`src/uu/uptime`); `get_formatted_loadavg()` formats each average with Rust's `{:.2}`, which ignores the locale, so the numbers always use a dot, in the form `load average: 0.00, 0.00, 0.00` (the label text goes through uutils' translation layer) | `uucore` `src/lib/features/uptime/mod.rs`, main branch as of 2026-11 |

## Worked example

The [lab](../labs/20-sixty-second-linux-analysis/) holds `sixty.sh` (a POSIX `sh` script, with `awk`) and `sixty_test.bats` (36 tests).
It does not run the diagnostic tools on a host; it parses their documented output from fixtures and runs `capture` against stub tools, because the author's host is macOS and the tools are Linux tools.
Fixtures from Gregg's post are `vmstat.gregg` and `sar-etcp.2015`; the others (`iostat.new`, `iostat.old`, `vmstat.gu`, `meminfo.*`, `psi.cpu`, `dmesg.sample`, `sar-etcp.new`) were written by the author to the formats in the man pages and sources named above, and are synthetic.

The core is one header-driven table reader (simplified excerpt of `table()`; the script is the authority):

```sh
# a header is any line with a field equal to every wanted name; "a|b" accepts either name
awk -v want="$1" '
  BEGIN { n = split(want, slot, ",") }
  {
    ok = 1
    for (i = 1; i <= n; i++) {
      na = split(slot[i], alt, "|"); found = 0
      for (a = 1; a <= na && !found; a++)
        for (j = 1; j <= NF; j++) if ($j == alt[a]) { found = j; break }
      if (!found) { ok = 0; break }
      tmp[i] = found
    }
    if (ok) { report++; hn = NF; for (i = 1; i <= n; i++) col[i] = tmp[i]; next }
    if (!report || NF != hn) next
    # ... print the wanted columns of this row, or "skipped ... reason=non-numeric"
  }' "$2"
```

And the bounded capture step (simplified excerpt of `step()` and `capture()`):

```sh
path=$(PATH=${SIXTY_PATH:-$PATH}; command -v "$tool") || path=''
case $path in /*) ;; *) printf '%s %s MISSING\n' "$num" "$name"; return 0 ;; esac
"$path" "$@" >"$outdir/$num-$name.out" 2>&1
rc=$?
printf '%s %s status=%s file=%s\n' "$num" "$name" "$rc" "$outdir/$num-$name.out"
# capture: vmstat 1 "$n"; mpstat -P ALL 1 "$n"; iostat -xz 1 "$n"; top -b -n 1; ...
```

Output captured from the lab on macOS 27.3 (`sh sixty.sh MODE ...`, one run, 2026-11-28; an independent re-run of the same modes on the same host gave identical output):

```text
$ sixty.sh ewma 12 10
exp=1884,2014,2037 load1=6.33 load5=1.82 load15=0.63
$ sixty.sh ewma 60 10
exp=1884,2014,2037 load1=9.94 load5=6.35 load15=2.77
$ sixty.sh ewma 12 0 10
exp=1884,2014,2037 load1=3.67 load5=8.18 load15=9.37
$ sixty.sh loadavg fixtures/loadavg.sample 32
load1=30.02 load5=26.43 load15=19.02 running=34 threads=871 lastpid=66128 trend=rising per_cpu1=0.94
$ sixty.sh vmstat fixtures/vmstat.gregg 32
sample=1 r=32 cpus=32 runq_saturated=no swapping=no blocked=0 iowait=0
sample=2 r=32 cpus=32 runq_saturated=no swapping=no blocked=0 iowait=0
sample=3 r=32 cpus=32 runq_saturated=no swapping=no blocked=0 iowait=0
sample=4 r=32 cpus=32 runq_saturated=no swapping=no blocked=0 iowait=0
$ sixty.sh vmstat fixtures/vmstat.gu 4
sample=1 r=2 cpus=4 runq_saturated=no swapping=no blocked=0 iowait=0
sample=2 r=9 cpus=4 runq_saturated=yes swapping=yes blocked=2 iowait=30
sample=3 r=1 cpus=4 runq_saturated=no swapping=no blocked=0 iowait=0
$ sixty.sh iostat fixtures/iostat.new
report=2 dev=nvme0n1 aqu_sz=7.40 util=91.00 queue_gt_1=yes util_ge_60=yes
report=2 dev=sdb aqu_sz=0.02 util=0.30 queue_gt_1=no util_ge_60=no
$ sixty.sh meminfo fixtures/meminfo.sample
total_kb=16384000 free_kb=200000 available_kb=9000000 used_kb=7384000 avail_pct=54.9 source=MemAvailable swap_total_kb=2097148 swap_used_kb=597148
$ sixty.sh dmesg fixtures/dmesg.sample        # tab-separated tag, then the line; last line:
scanned=16 matched=6
```

The `capture` run against stubs is asserted, not shown from a live run: with `SIXTY_PATH` pointing at nine stub tools and `capture OUT 3`, the test requires the status lines `01 uptime status=0 file=OUT/01-uptime.out` through `10 top status=0 ...`, the final line `done ok=10 missing=0 failed=0`, and the stubs to have been called with `vmstat 1 3`, `mpstat -P ALL 1 3`, `pidstat 1 3`, `iostat -xz 1 3`, `free -m`, `sar -n DEV 1 3`, `sar -n TCP,ETCP 1 3` and `top -b -n 1`.

How to read the vmstat result: with 32 CPUs and `r=32` the CPUs are exactly full and not yet queueing, while the same samples on a 16-CPU machine are saturated; the first Gregg row, `r=34`, is skipped because it is a since-boot row mixed with instantaneous columns.

## Pitfalls

> [!warning] Reading load average as CPU load
> Trigger: a load of 30 on a 32-CPU host, or a load average that rises while the CPUs are idle.
> Symptom: you chase CPU saturation, but the tasks are in uninterruptible sleep on disk or NFS, which Linux has counted since the 1993 patch described in Gregg's load-average article.
> Fix: compare with `vmstat`'s `r` (runnable) and `b` (blocked) and `mpstat` idle; use PSI where available.

> [!warning] Trusting the first line
> Trigger: reading the first row of `vmstat 1` or the first report of `iostat -xz 1`.
> Symptom: rates and CPU percentages are averages since boot (the man pages say so), so a host that was saturated an hour ago and is calm now shows a calm first row, and the reverse.
> Fix: skip the first row, or pass `-y` (`vmstat --no-first`, `iostat -y`); the lab's `SKIP` argument models both cases.

> [!warning] An unbounded sampler in a script
> Trigger: `vmstat 1` or `iostat -xz 1` in a cron job, a CI step, or a runbook.
> Symptom: the step never ends, or ends only when a downstream `head` closes the pipe; under `pipefail` the killed `vmstat` makes the pipeline status nonzero (141 in bash 3.2, measured on `yes | head -n 1`; 256+13 in ksh93, 384+13 in yash per the shell matrix).
> Fix: pass a count (`vmstat 1 10`), or capture to a file and parse the file, as `capture` does; see [[SIGPIPE-and-EPIPE]].

> [!warning] `dmesg | tail` as the only kernel check
> Trigger: an incident on a host with chatty hardware, containers, or audit logging.
> Symptom: the OOM kill happened 200 lines ago and is invisible; or `dmesg` failed with "Operation not permitted" under `kernel.dmesg_restrict=1` and the pipeline still exits 0; or `-T` timestamps are wrong after a suspend.
> Fix: `dmesg -l err+` or `--since`, run it as a user with `CAP_SYSLOG`, record `dmesg`'s own exit status, and treat `-T` as approximate (man `dmesg(1)`).
> On macOS the command needs `sudo` (measured here).

> [!warning] `%util` 100 means saturated
> Trigger: an NVMe device or RAID volume at 100 percent util with normal latency.
> Symptom: you declare the disk the bottleneck and add I/O capacity that is not needed.
> Fix: judge by `await` and `aqu-sz` together with throughput; the sysstat man page says `%util` "does not reflect their performance limits" for parallel devices, and the kernel's `io_ticks` counts any time with a request in flight.

> [!warning] Reading `free` as available
> Trigger: `free -m` shows 200 MB in the `free` column of a 16 GB host.
> Symptom: a false memory alarm, or the opposite: a ZFS ARC that the page-cache columns do not show (Gregg), or a container whose `MemAvailable` is distorted (the `procps-ng` source comment).
> Fix: read `available`, and check swap activity (`si`, `so`) and OOM messages before concluding anything.

> [!warning] Parsing by position or by one name
> Trigger: a parser that takes column 8 of `iostat`, or finds `retrans/s` in `sar` output.
> Symptom: after a sysstat upgrade the column holds a different quantity (`avgrq-sz` in sectors became `areq-sz` in KiB), or an NFS block's `retrans/s` is read as TCP retransmits.
> Fix: find columns by header name, require a joined set of names that is unique to the block, and reject non-numeric cells loudly; the lab's `table` mode prints `skipped ... reason=non-numeric` and its tests cover both collisions.

> [!warning] Missing the SYN-flood signal
> Trigger: expecting "Possible SYN flooding" in `dmesg` for every overflow event.
> Symptom: no message although connections are being dropped.
> Fix: the message prints once per listener (`synflood_warned`), is rate-limited, and is suppressed when `tcp_syncookies` is 2, so check the `TCPReqQFullDrop` and `TCPReqQFullDoCookies` counters in the netstat MIB as well.

> [!warning] Scripts that parse `uptime` text
> Trigger: `uptime | awk -F'load average:' '{print $2}'` in a monitor.
> Symptom: macOS prints `load averages:` without commas; BusyBox and procps print commas; a comma locale can print a decimal comma by code reading; inside a container the value is the host's.
> Fix: read `/proc/loadavg` on Linux and `sysctl -n vm.loadavg` on macOS, or parse with validation and reject what does not look like `N.NN`; the lab's `parse-uptime` does the latter and exits 1 on a decimal comma.

## Security and robustness

- Reading is not free of privilege: `dmesg` is gated by `kernel.dmesg_restrict` and `CAP_SYSLOG`, `vmstat -m` needs read access to `/proc/slabinfo`, and `/proc` mount options such as `subset=pid` can change what is visible (man `vmstat(8)`, NOTES).
  Do not "fix" a permission error by running the whole checklist as root; run only `dmesg` with the capability.
- Kernel messages can contain text that an attacker influences, such as process or device names (my inference, not a cited incident).
  `dmesg` escapes "the unprintable and potentially unsafe characters (e.g., broken multi-byte sequences, terminal controlling chars, etc.)" by default and `--noescape` disables that, so never use `--noescape` on a terminal; a raw read of `/dev/kmsg` is not filtered by `dmesg`.
- `top` and `pidstat` show process names and, with their full-command options, command lines; those can carry secrets passed as arguments.
  Create the capture directory with `umask 077` before running `capture`, because the lab's script does not set one, and treat the files as sensitive when attaching them to a ticket.
- Every sampler needs a count, and every step needs a status.
  A checklist that silently skips a missing tool or hides a failing `dmesg` produces an "all clear" that is really "not measured"; `capture` prints `MISSING` and exits 1 for exactly that reason.
- Treat the output as a snapshot of one machine at one time: a container reports the host's load average and the host's kernel log, and the first report of several tools is a since-boot average.
- Do not write the output into a world-readable `/tmp`; the lab writes only under the directory you pass.

## The principal's view

The decision is not whether to know the ten commands; every engineer on call should.
It is what the organization does so that the first minute of an incident is not spent installing `sysstat` or arguing about which column means what.

- Make the checklist a tested script (see [[Runbooks-as-Tested-Scripts]]): bounded counts, one output file per step, explicit `MISSING` and status lines, parsers that find columns by name, and fixtures for the output formats you actually run in production.
  The trade-off is maintenance: sysstat renamed columns between the 2015 post and today, and a parser that was never tested against both generations breaks at the worst time.
- Bake `procps-ng` and `sysstat` into base images, or accept that the checklist degrades to what is present.
  The downside is image size and one more package to patch; the upside is that the same ten commands work on every host, and `sar` archives can answer "what happened an hour ago" when it was enabled.
- Treat the checklist as a triage, not a diagnosis.
  It rules resources in or out in about a minute; the answer to "why" comes from [[strace-for-Incidents]], [[perf-from-the-Shell]], [[bpftrace-One-Liners]], [[lsof]] or [[ss-and-Socket-States]].
  Netflix's own post says fleet tools solve most issues and the checklist covers the rest.
- Prefer a signal that measures waiting over one that infers it.
  PSI (`/proc/pressure/*`, and per cgroup) reports the share of time work was stalled, so it is a better alert input than the load average on hosts that have it; the load average remains the one number every Unix prints, so you still need to read it correctly.
- Use a different tool when the question is not about one host's resources: request-level latency needs tracing, fleet capacity needs always-on metrics, and a macOS developer machine needs [[macOS-Diagnostics]]; use a typed language with a real parser (not shell and `awk`) when the diagnostics become a product that other teams depend on.

## Interview questions

> [!question] L5: What are the ten commands of the 60-second analysis, and what do you look at first?
>
> > [!success]- Answer
> > The ten are `uptime`, `dmesg | tail`, `vmstat 1`, `mpstat -P ALL 1`, `pidstat 1`, `iostat -xz 1`, `free -m`, `sar -n DEV 1`, `sar -n TCP,ETCP 1` and `top`.
> > Look for errors and saturation before utilization, because they are easier to interpret.
> > Errors are things like OOM kills and hung-task messages in `dmesg`; saturation is a queue, such as `r` above the CPU count or a disk's `aqu-sz`.
> > Also record which resources you cleared, since elimination narrows the next step.
> >
> > Follow-up: Which of the ten need the sysstat package, and what does the checklist do when one is missing?

> [!question] L5: Why do you skip the first line of `vmstat 1` and the first report of `iostat -xz 1`?
>
> > [!success]- Answer
> > Both man pages say the first report is averaged since boot.
> > In `vmstat` the memory and run-queue columns are instantaneous, but the swap, I/O, interrupt, context-switch and CPU columns are since-boot averages.
> > A host that was saturated earlier but is calm now shows a misleading first row.
> > Use `-y` or discard the row.
> >
> > Follow-up: Does `mpstat 1` or `pidstat 1` have the same first-report behavior?

> [!question] L5: Predict the output: after demand jumps from idle to a constant 10 runnable tasks, what do the 1-, 5- and 15-minute load averages read 60 seconds later?
>
> > [!success]- Answer
> > About 6.3, 1.8 and 0.6.
> > The kernel's decay constants are `EXP_1 = 1884`, `EXP_5 = 2014` and `EXP_15 = 2037` per 5-second step, so after 12 steps the 1-minute average has covered `1 - e^-1`, about 63 percent, of the gap.
> > The lab replays the same integer arithmetic and prints `load1=6.33 load5=1.82 load15=0.63`.
> >
> > Follow-up: How long until the 1-minute average is within 5 percent of 10, and why is the 15-minute figure slower than 900 seconds?

> [!question] L6: Debug this script, which should alert when the run queue exceeds the CPU count but never exits and alerts on the wrong lines.
>
> ```sh
> vmstat 1 | awk '$1 > 8 { print "busy" }'
> ```
>
> > [!success]- Answer
> > There are five bugs.
> > `vmstat 1` has no count, so it never ends.
> > The first row is a since-boot row.
> > The header lines are not numbers, and awk compares the string `r` with 8 as a string and may print "busy" for header text.
> > The threshold 8 is hard-coded instead of the CPU count (`nproc` on Linux).
> > And the pipeline exit status hides a failing or missing `vmstat`.
> > Fix: capture `vmstat 1 10` to a file, check its status, find the `r` column by name, skip the first row, and compare with the CPU count, as the lab's `vmstat` mode does.
> >
> > Follow-up: Why is `r` greater than the CPU count the saturation test, and why is equal not?

> [!question] L6: The load average is 30 on a 32-CPU Linux host with 60 percent idle CPUs, so what do you check?
>
> > [!success]- Answer
> > Linux counts uninterruptible tasks, so this is likely tasks blocked on disk or NFS.
> > Check `vmstat`'s `b` column and `wa`, then `iostat -xz` for `await` and `aqu-sz`, and `dmesg` for hung-task messages (`blocked for more than` or `blocked in I/O wait for more than`).
> > The cause of this behavior is the 1993 change that added uninterruptible tasks to the count.
> >
> > Follow-up: Which per-cgroup file would tell you whether a specific service is the one stalling?

> [!question] L6: Is an NVMe device saturated when `iostat -x` shows `%util` at 100 and `await` at 0.2 ms?
>
> > [!success]- Answer
> > Not necessarily.
> > `%util` is the share of elapsed time with at least one request in flight (the kernel's `io_ticks`), so a device that serves requests in parallel can be at 100 percent and still have headroom, which the sysstat man page states for RAID arrays and modern SSDs.
> > Judge by `aqu-sz`, `await`, and throughput against the device's rated limits.
> >
> > Follow-up: What changed in how the kernel accounts `io_ticks` in Linux 5.0, and what error does that leave?

> [!question] L6: Why does `free -m` report 300 MB free on a 16 GB host that is behaving normally?
>
> > [!success]- Answer
> > Linux uses idle memory for the page cache and slabs and reclaims it on demand, so `free` is not the headroom.
> > Read `available`, which the kernel estimates from free pages, a share of the page cache and reclaimable slab (`si_mem_available()`), and `free` defines `used` as `total - available`.
> > Check `si` and `so` in `vmstat` to see whether the system is actually paging.
> >
> > Follow-up: In a container, why might `MemAvailable` be wrong, and what does `procps-ng` do about it?

> [!question] L7+: How would you design the checklist as a tested fleet artifact, including its scope and how it avoids rotting?
>
> > [!success]- Answer
> > In: the ten steps with counts, one file per step, explicit status and `MISSING`, parsers that match columns by name, and fixtures from each sysstat and `procps-ng` generation you run.
> > Out: anything that needs a tracer or a profiler, and fleet trends.
> > Keep it alive by running the parser tests in CI against the fixtures, by running `capture` in a canary job on each image, and by diffing tool versions when images change.
> > Accept that it covers one host and one minute, and route longer questions to always-on metrics.
> >
> > Follow-up: What would make you replace the load-average step with PSI in the script?

> [!question] L7+: Why is the Linux load average a poor alert signal, and what would you use instead?
>
> > [!success]- Answer
> > It mixes CPU demand with uninterruptible waits; it is not normalized by CPU count; it is a sampled, fixed-point estimate with effective time constants that differ from the nominal ones; and in a container it is the host's value.
> > Prefer PSI (`some` and `full` stall shares per resource, per cgroup) for "work is waiting", `vmstat`'s `r` for CPU queue length, and utilization plus saturation per resource from the checklist.
> > Keep the load average for trend and for the one value everyone prints.
> >
> > Follow-up: What does `full` mean for CPU PSI at the system level, and why is it zero?

> [!question] L7+: Predict the output of `sh -c 'exit 3' | cat; echo $?` with and without `set -o pipefail`, and say why it matters for `dmesg | tail`?
>
> > [!success]- Answer
> > The first prints 0 and the second prints 3 in shells that support `pipefail`.
> > POSIX.1-2024 XCU 2.9.2 makes the pipeline status that of the last command unless `pipefail` is enabled, so a `dmesg` that fails is hidden by `tail`.
> > With `pipefail`, a long-running sampler killed by SIGPIPE also fails the pipeline (141 in most shells, 256+13 in ksh93, 384+13 in yash).
> >
> > Follow-up: How does the lab's `capture` avoid both problems without `pipefail`?

## Related

Prerequisites: [[The-proc-Filesystem]], [[SIGPIPE-and-EPIPE]]

Next: [[ps-and-Process-States]]

See also: [[Analyze-Gigabyte-Terminal-Logs]], [[top-and-Load-Average]], [[vmstat-iostat-and-mpstat]], [[ss-and-Socket-States]], [[strace-for-Incidents]], [[perf-from-the-Shell]], [[bpftrace-One-Liners]], [[lsof]], [[journalctl-Queries]], [[macOS-Diagnostics]], [[Runbooks-as-Tested-Scripts]]

Across the vault: [[USE-RED-and-Systems-Performance-Methodologies]].

## Further reading

- Netflix Performance Engineering (Gregg), "Linux Performance Analysis in 60,000 Milliseconds", 2015-11-30, https://www.brendangregg.com/Articles/Netflix_Linux_Perf_Analysis_60s.pdf - the origin of the ten commands and their reading rules.
- Brendan Gregg, "Linux Load Averages: Solving the Mystery", 2017-08-08, https://www.brendangregg.com/blog/2017-08-08/linux-load-averages.html - the 1993 patch and what the number means.
- Linux `kernel/sched/loadavg.c` and `include/linux/sched/loadavg.h` - the load-average algorithm and constants.
- Linux `Documentation/accounting/psi.rst` - pressure stall information formats and triggers.
- Linux `Documentation/admin-guide/iostats.rst` - what `/proc/diskstats` fields and `io_ticks` really count.
- Linux `mm/show_mem.c` (`si_mem_available`) - how `MemAvailable` is estimated.
- man pages `vmstat(8)`, `free(1)`, `uptime(1)`, `top(1)`, `dmesg(1)`, `proc_stat(5)`, `proc_loadavg(5)`, `proc_meminfo(5)` at man7.org, and `mpstat(1)`, `pidstat(1)`, `sar(1)`, `iostat` (sysstat) - the field definitions.
- POSIX.1-2024 XCU 2.9.2 Pipelines and the `set` utility - the pipeline status rule and `pipefail`.
