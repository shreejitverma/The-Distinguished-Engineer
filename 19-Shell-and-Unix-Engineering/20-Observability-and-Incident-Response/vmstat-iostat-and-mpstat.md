---
type: playbook
track: [sde, distinguished, low-latency]
level:
status: solid
last_reviewed:
sources:
  - "https://pubs.opengroup.org/onlinepubs/9799919799/idx/utilities.html"
  - "https://gitlab.com/procps-ng/procps/-/raw/master/src/vmstat.c"
  - "https://gitlab.com/procps-ng/procps/-/raw/master/man/vmstat.8"
  - "https://gitlab.com/procps-ng/procps/-/raw/master/library/stat.c"
  - "https://gitlab.com/procps-ng/procps/-/raw/master/library/meminfo.c"
  - "https://raw.githubusercontent.com/sysstat/sysstat/master/iostat.c"
  - "https://raw.githubusercontent.com/sysstat/sysstat/master/mpstat.c"
  - "https://raw.githubusercontent.com/sysstat/sysstat/master/rd_stats.c"
  - "https://raw.githubusercontent.com/sysstat/sysstat/master/common.c"
  - "https://raw.githubusercontent.com/sysstat/sysstat/master/common.h"
  - "https://raw.githubusercontent.com/sysstat/sysstat/master/man/iostat.in"
  - "https://raw.githubusercontent.com/sysstat/sysstat/master/man/mpstat.1"
  - "https://raw.githubusercontent.com/sysstat/sysstat/master/CHANGES"
  - "https://raw.githubusercontent.com/torvalds/linux/master/Documentation/admin-guide/iostats.rst"
  - "https://raw.githubusercontent.com/torvalds/linux/master/fs/proc/stat.c"
  - "https://raw.githubusercontent.com/torvalds/linux/master/kernel/sched/cputime.c"
  - "https://raw.githubusercontent.com/torvalds/linux/master/kernel/sched/core.c"
  - "https://raw.githubusercontent.com/torvalds/linux/master/block/blk-core.c"
  - "https://raw.githubusercontent.com/torvalds/linux/master/block/blk-mq.c"
  - "https://raw.githubusercontent.com/torvalds/linux/master/block/genhd.c"
  - "https://raw.githubusercontent.com/torvalds/linux/master/mm/vmstat.c"
  - "https://man7.org/linux/man-pages/man5/proc_stat.5.html"
  - "https://man7.org/linux/man-pages/man5/proc_diskstats.5.html"
  - "https://man.freebsd.org/cgi/man.cgi?query=vmstat&sektion=8"
  - "https://man.freebsd.org/cgi/man.cgi?query=iostat&sektion=8"
  - "https://keith.github.io/xcode-man-pages/iostat.8.html"
  - "https://keith.github.io/xcode-man-pages/vm_stat.1.html"
  - "https://services.nvd.nist.gov/rest/json/cves/2.0?cveId=CVE-2018-19416"
  - "https://services.nvd.nist.gov/rest/json/cves/2.0?cveId=CVE-2018-19517"
  - "https://raw.githubusercontent.com/torvalds/linux/v5.6/block/genhd.c"
  - "https://raw.githubusercontent.com/torvalds/linux/v5.7/block/genhd.c"
  - "https://raw.githubusercontent.com/torvalds/linux/master/Documentation/accounting/psi.rst"
  - "https://raw.githubusercontent.com/mirror/busybox/master/procps/iostat.c"
  - "https://raw.githubusercontent.com/mirror/busybox/master/procps/mpstat.c"
  - "https://raw.githubusercontent.com/uutils/procps/main/README.md"
  - "https://raw.githubusercontent.com/uutils/procps/main/src/uu/vmstat/src/vmstat.rs"
  - "https://raw.githubusercontent.com/uutils/procps/main/src/uu/vmstat/src/picker.rs"
  - "https://raw.githubusercontent.com/uutils/procps/main/src/uu/vmstat/src/parser.rs"
  - "https://man.freebsd.org/cgi/man.cgi?query=mpstat&sektion=8"
---

# vmstat, iostat, and mpstat

> [!summary] Claim
> `vmstat`, `iostat`, and `mpstat` are three small programs that read cumulative kernel counters twice, subtract, and divide by the interval, so every column is a delta over one window whose meaning is fixed by that tool's own formula and not by the column's name.

Part of [Observability and Incident Response](README.md) in [Shell and Unix Engineering](../README.md).

## TL;DR

- Mechanism: each tool reads monotonic counters from `/proc/stat`, `/proc/vmstat`, `/proc/meminfo`, and `/proc/diskstats`, sleeps one interval, reads again, and prints the difference divided by the interval; the very first report is instead the average since boot.
- Rule: drop the since-boot report (`vmstat -y`, `iostat -y`, or skip the first line), sample for at least 3 to 5 intervals, and read `r`, `b`, `si`, `so` (vmstat), `await` and `aqu-sz` (iostat), and the per-CPU rows (mpstat) before anything else.
- Trap: `%util` is the fraction of the window in which at least one request was in flight, so it reads 100 on an NVMe drive that is far from saturated, and `iowait` is idle time with a sleeping I/O waiter, not a measure of disk load.
- Portability fact: none of the three is in POSIX.1-2024; `vmstat` is procps-ng, `iostat` and `mpstat` are sysstat, macOS ships only a BSD `iostat` (interval by `-w`, count by `-c`) and no `vmstat` or `mpstat`, and the three tools disagree on what "user" means.
- When not to use it: for per-process, per-file, per-request, or per-stack attribution use [[ps-and-Process-States]], [[lsof]], [[strace-for-Incidents]], [[perf-from-the-Shell]], or [[bpftrace-One-Liners]]; these tools only say which resource to look at next.

## Mental model

```mermaid
flowchart LR
  TICK["Scheduler tick accounting<br/>user nice system idle iowait irq softirq steal guest"] --> PSTAT["/proc/stat<br/>USER_HZ jiffies, intr, ctxt,<br/>procs_running, procs_blocked"]
  BLK["Block layer accounting<br/>start and completion of each request"] --> PDISK["/proc/diskstats<br/>17 counters per device"]
  MM["Memory manager events<br/>submit_bio, swap in and out"] --> PVM["/proc/vmstat<br/>pgpgin pgpgout pswpin pswpout"]
  MMS["Memory manager state"] --> PMEM["/proc/meminfo<br/>MemFree Buffers Cached SwapFree"]
  PSTAT --> S0["Snapshot 0"]
  PDISK --> S0
  PVM --> S0
  PMEM --> S0
  S0 --> WAIT["Wait one interval<br/>vmstat sleep, sysstat alarm and pause"]
  WAIT --> S1["Snapshot 1"]
  S1 --> DIFF["Delta of every counter<br/>divided by the interval<br/>vmstat: nominal delay<br/>iostat, mpstat: measured jiffies or uptime"]
  DIFF --> VMS["vmstat<br/>r b swpd free buff cache si so bi bo in cs us sy id wa st gu"]
  DIFF --> IOS["iostat<br/>avg-cpu and r/s w/s await aqu-sz %util"]
  DIFF --> MPS["mpstat<br/>%usr %sys %iowait %irq %soft %steal per CPU"]
```

The kernel keeps four families of cumulative counters that only ever increase (except for one in-flight gauge and a few documented resets): per-CPU time in each state, per-device request counts and times, paging events, and a few memory gauges.
Each tool opens the files, copies the numbers into a first snapshot, waits one interval, copies a second snapshot, and subtracts.
The division is where the tools differ: `vmstat` divides by the nominal delay you typed, while `iostat` and `mpstat` divide by elapsed time they measured themselves from `/proc/uptime` or from the sum of CPU jiffies.
The first printed report is the exception, because there the "previous snapshot" is all zeros and the window is the whole uptime.

## How it works

### The counters, and what the kernel actually counts

`/proc/stat` is generated on every read by `show_stat` (Linux fs/proc/stat.c, `show_stat`).
The aggregate `cpu` line sums over every possible CPU, while each `cpuN` line is printed only for online CPUs (Linux fs/proc/stat.c, `show_stat`, as of 2026-11).
The unit is USER_HZ, "1/100ths of a second on most architectures" (proc_stat(5), man-pages 6.19).
The ten columns are user, nice, system, idle, iowait, irq, softirq, steal, guest, guest_nice, and guest time is already included in user (guest_nice in nice), which is why every tool subtracts or avoids double counting it (sysstat mpstat.c, `get_global_cpu_mpstats`: "Don't add cpu_guest/cpu_guest_nice because cpu_user/cpu_nice already include them").

`iowait` is not a CPU state in the sense of "the CPU is stalled on the disk".
When a CPU goes idle, the kernel charges the idle time to `iowait` if that CPU's run queue has at least one task blocked in I/O, and to `idle` otherwise (Linux kernel/sched/cputime.c, `account_idle_time`; kernel/sched/core.c, `cpu_has_iowait`, which tests `nr_iowait != 0`).
proc_stat(5) lists why the number is "not reliable": the CPU does not wait, the waiting task is not running on any CPU so per-CPU attribution is hard, and the value can decrease.
sysstat repairs the decreasing case explicitly: if iowait went backwards while idle did not, it resets the previous iowait to the new reading (sysstat rd_stats.c, `get_per_cpu_interval`).
procps handles idle running backwards by carrying a "debt" into the next sample (procps vmstat.c, `new_format`: "idle can run backwards for a moment -- kernel feature").

`/proc/vmstat` supplies `pgpgin`, `pgpgout`, `pswpin`, and `pswpout`.
`pgpgin` and `pgpgout` are incremented in `submit_bio` by `bio_sectors(bio)` for `REQ_OP_READ` and `REQ_OP_WRITE` bios only, at submission time and not at completion (Linux block/blk-core.c, `submit_bio`).
They are converted from 512-byte sectors to KiB when the file is read, `v[PGPGIN] /= 2` (Linux mm/vmstat.c, `vmstat_start`).
So vmstat `bi` and `bo` are submitted read and write KiB per second; discards, flushes, and completions never enter them, and they will not match iostat's completed sectors during a burst.

`/proc/diskstats` has 17 statistics per device since the discard and flush fields were added (Linux Documentation/admin-guide/iostats.rst, as of 2026-11).
The fields that matter here are reads completed (1), reads merged (2), sectors read (3), milliseconds reading (4), the same four for writes (5 to 8), I/Os in progress (9, the only gauge), milliseconds doing I/O (10), and weighted milliseconds (11), followed by discard (12 to 15) and flush (16, 17) fields.
Sectors are always 512 bytes, whatever the device's logical block size (sysstat iostat man page: "Blocks are equivalent to sectors and therefore have a size of 512 bytes").

Three implementation details decide how to read those numbers:

1. Field 10, `io_ticks`, is advanced by `update_io_ticks`, which adds the jiffies since the last stamp when a request completes, when the stats file is read with requests in flight, or when a request starts while others are already in flight (Linux block/blk-core.c, `update_io_ticks`; block/genhd.c, `diskstats_show`).
   Its resolution is therefore one jiffy, and iostats.rst warns that "if request runs more than 2 jiffies then some I/O time might be not accounted in case of concurrent requests".
   It says nothing about how many requests were in flight, which is the whole reason `%util` cannot show saturation on a parallel device.
2. Field 11 in the current tree is computed in `diskstats_show` as the sum of the nanoseconds of completed read, write, discard, and flush requests divided by 1,000,000 (Linux block/genhd.c, `diskstats_show`, as of 2026-11).
   The in-tree text still describes it as incremented at each start, completion, merge, or stats read by in-flight count times elapsed milliseconds.
   Both give the same integral for requests that have completed, but the current code adds a request's time only when it completes, so a request that has been stuck for ten seconds contributes nothing yet; the switch landed in Linux 5.7, since `diskstats_show` still prints `time_in_queue` at tag v5.6 and prints the `nsecs` sum at tag v5.7 (Linux block/genhd.c at both tags).
3. Counters are per-CPU and summed without locks when read, so partition sums can differ slightly from the disk total (iostats.rst), and the millisecond fields are `unsigned int`, which wrap at 2^32 ms, about 49.7 days (iostats.rst types; arithmetic in the table below).

Request times are measured from request allocation or start to completion; since Linux 4.19 they have nanosecond precision and are truncated to milliseconds in the file (iostats.rst).

### vmstat (procps-ng)

`vmstat` reads `/proc/stat` and `/proc/vmstat` through `libproc2` and `/proc/meminfo` for the memory columns, then prints 18 columns (procps vmstat.c, `new_format`).
The loop is `sleep(sleep_time)`, read, subtract, print, for `count` iterations, and `setlinebuf(stdout)` makes it safe to pipe (procps vmstat.c, `new_format` and `main`).

The column arithmetic, read from `new_format`, is:

| Column | Source and formula |
|---|---|
| `r` | `procs_running` minus 1, so vmstat does not count itself (procps library/stat.c: `llnum--; //exclude itself`) |
| `b` | `procs_blocked`, "processes blocked waiting for I/O to complete" (vmstat(8)) |
| `swpd` | `SwapTotal - SwapFree` when `SwapFree < SwapTotal`, else 0 (procps library/meminfo.c) |
| `free`, `buff` | `MemFree`, `Buffers` |
| `cache` | `Cached + SReclaimable` (procps library/meminfo.c, `derived_mem_cached`) |
| `si`, `so` | `pswpin`, `pswpout` deltas times the page size in KiB |
| `bi`, `bo` | `pgpgin`, `pgpgout` deltas in KiB (see above) |
| `in`, `cs` | delta of the first number on the `intr` line (all interrupts including the timer), delta of `ctxt` |
| `us` | (user + nice) minus (guest + guest_nice) |
| `sy` | system + irq + softirq |
| `id`, `wa`, `st` | idle, iowait, steal |
| `gu` | guest + guest_nice |

Two rounding rules produce the artifacts people mistake for bugs.
Percentages are `(100 * x + Div / 2) / Div` in integer arithmetic, where `Div` is the sum of the deltas of us, sy, id, wa, and st, so each column rounds half up on its own and the six columns can sum to 99 or 101 (procps vmstat.c, `new_format`).
Rates in a sample line are `(delta + sleep_half) / sleep_time` in integers, which rounds half up and divides by the nominal delay, never by measured elapsed time; the first line instead divides by `/proc/uptime` and truncates, `(unsigned)(x / uptime)`.

`vmstat 5` with no count loops forever, `vmstat 5 3` prints three lines of which the first is since boot, `vmstat -y 5 3` prints three interval lines, and `vmstat` alone prints one since-boot line (vmstat(8); procps vmstat.c, `new_format`, where with `-y` the skipped first line increments `num_updates`, which `main` set from the count).
The delay must be a positive integer no larger than `UINT_MAX` (procps vmstat.c, `main`: "delay must be positive integer"), so sub-second sampling is not possible; a fractional delay fails even earlier, in `strtol_or_err`, and procps-ng 4.0.4 on Debian printed `vmstat: failed to parse argument: '0.5'` with status 1 (measured in the shell matrix image, 2026-11-28).
The header repeats every `winhi() - 3` lines, where `winhi` reads the terminal rows with `TIOCGWINSZ` and falls back to 24 rows (so 21) when stdout is not a terminal; `-n` prints the header once (procps vmstat.c, `winhi`, `main`).

Other modes use the same files:
- `-d` and `-D` print per-disk and summary counters from `/proc/diskstats` (reads, merges, sectors, milliseconds, in progress, seconds of I/O).
- `-p DEVICE` prints the four partition counters.
- `-s` prints event counters and memory totals once.
- `-f` prints forks since boot.
- `-m` prints slab statistics from `/proc/slabinfo`, which "may not be available to standard users" (vmstat(8)).
- `-a` swaps `buff` and `cache` for `inact` and `active`.
- `-S k|K|m|M` switches memory units between 1000 and 1024 powers but "does not change the block (bi/bo) fields".
- `-t` appends a timestamp and `-w` widens the columns for large memory.

### iostat (sysstat)

`iostat` prints a CPU report and a device report, both since boot on the first pass unless `-y` is given (iostat(1)).
It arms `alarm(interval)`, re-arms it from the `SIGALRM` handler, and sleeps in `pause()`, so reports are paced by the kernel timer (sysstat iostat.c, `alarm_handler`, `rw_io_stat_loop`).
The window for device rates is not the interval you typed but the difference of two readings of `/proc/uptime`, converted to hundredths of a second (sysstat rd_stats.c, `read_uptime`; common.c, `get_interval`; iostat.c, `write_stats`).
The window for CPU percentages is the sum of the CPU jiffy deltas (sysstat iostat.c, `write_cpu_stat`).
Because of that, a stalled machine that sleeps 3 s instead of 1 s still gives correct `iostat` rates, while `vmstat` would divide 3 s of events by 1 and overstate `bi`, `bo`, `in`, and `cs` threefold (derived from the two source files; not measured here).

`iostat -x` uses `compute_ext_disk_stats` and the per-direction code in `write_ext_stat` (sysstat rd_stats.c, `compute_ext_disk_stats`; iostat.c, `write_ext_stat`).
With `d` the delta of a counter and `itv` the window in hundredths of a second, the formulas are:

| Column | Formula |
|---|---|
| `r/s`, `w/s` | `d(reads completed) / itv * 100` |
| `rkB/s`, `wkB/s` | `d(sectors) / itv * 100 / 2` |
| `rrqm/s`, `wrqm/s` | `d(merges) / itv * 100` |
| `%rrqm`, `%wrqm` | `d(merges) / (d(merges) + d(completed)) * 100` |
| `r_await`, `w_await` | `d(ms reading) / d(reads completed)`, 0 when no read completed |
| `await` | `(d(read ms) + d(write ms) + d(discard ms)) / d(reads + writes + discards completed)`, 0 when none |
| `rareq-sz`, `wareq-sz`, `areq-sz` | `d(sectors) / d(requests) / 2`, in KiB |
| `aqu-sz` | `d(weighted ms) / itv * 100 / 1000`, which is `d(weighted ms)` divided by the window in ms |
| `%util` | `d(io_ticks ms) / itv * 100 / 10`, 0 if the counter went down |

`await` includes queue time plus service time (iostat(1)), and `aqu-sz` is Little's law applied to the device: the average number of requests in the system is the sum of their residence times divided by the window.
The lab proves the identity `aqu-sz = r/s * r_await / 1000 + w/s * w_await / 1000` on both fixture devices.
The old `svctm` column was removed in sysstat 12.1.2 ("iostat/sar: Remove service time (svctm) metric", sysstat CHANGES, 2018/12/14), after earlier manual pages said it "should no longer be trusted", and `avgrq-sz` and `avgqu-sz` were renamed `areq-sz` (now in KiB, was sectors) and `aqu-sz` (iostat(1)).

The avg-cpu line has its own definitions.
`%user` is the raw user delta including guest time, `%system` is system plus softirq plus hard irq, and the denominator is the sum of the CPU deltas of all CPUs excluding guest, so the percentages are of total capacity across all CPUs (sysstat iostat.c, `write_plain_cpu_stat`, and `rw_io_stat_loop` where the total is built: "Don't add cpu_guest/cpu_guest_nice because cpu_user/cpu_nice already include them").

Options worth knowing:
- `-x` extended device columns, `-z` omit devices with no activity, `-y` omit the since-boot report, `-d` device report only, `-c` CPU report only.
- `-k`, `-m`, `-G` units; without them the basic report prints kB unless `POSIXLY_CORRECT` is set, in which case it prints 512-byte blocks (sysstat iostat.c, `set_disk_output_unit`).
- `-p [DEV|ALL]` adds partitions; `-N` shows device-mapper names; `-j ID|LABEL|PATH|UUID` shows persistent names; `-g NAME DEV...` sums a group; `-H` shows only the group; `-t` and `-U` timestamps; `-o JSON|NDJSON` for machine output; `--dec=0|1|2`; `--human`; `-s` narrow; `+f` or `-f DIR` for statistics of userspace-managed devices.
- A diskstats line with 14 or more fields is accepted, 18 or more adds discard, 20 or more adds flush, and a 7-field partition line from old kernels is skipped under `-x` (sysstat iostat.c, `read_diskstats_stat_work`).
- `iostat 1 5` prints five reports, and with `-y` the skipped first report is not counted, so `iostat -y 1 5` prints five interval reports (sysstat iostat.c, `rw_io_stat_loop`: `if (!skip) count--`).
- sysstat 12.8.1 (2026/11/15) fixed `%util` for groups of disks and added NDJSON output (sysstat CHANGES, as of 2026-11).

### mpstat (sysstat)

`mpstat` prints one row per online CPU plus an `all` row.
With an interval it reads a baseline, pauses one interval, and then prints interval reports only, ending with an `Average:` block; with no arguments or interval 0 it prints the since-boot report (mpstat(1); sysstat mpstat.c, `rw_mpstat_loop`).
There is no `-y` and no since-boot first line to drop when an interval is given.

The `all` row is computed as the sum of the per-CPU counters, not read from the `cpu` line, and its denominator is the sum of the per-CPU intervals (sysstat mpstat.c, `get_global_cpu_mpstats`).
Each CPU's own interval is the sum of its positive jiffy deltas, so skewed per-CPU tick counts do not distort the row (sysstat rd_stats.c, `get_per_cpu_interval`).
A CPU whose counters did not change is tickless and is printed as 100.00 idle (sysstat mpstat.c, `write_plain_cpu_stats`); a CPU missing from `/proc/stat` is offline and is not printed at all, as is one that came back with no previous reference.
`%usr` is user minus guest, `%nice` is nice minus guest_nice, and `%sys` excludes irq and softirq, which have their own columns `%irq` and `%soft` (mpstat(1)).
The ten columns therefore add to 100 per row, which the lab asserts.

Options: `-P 0,2,4-7|ALL` selects CPUs, `-u` is the default CPU report, `-I SUM|CPU|SCPU|ALL` reports interrupts per second from `/proc/interrupts` and `/proc/softirqs`, `-n` and `-N` summarize by NUMA node, `-T` adds core, socket, and node, `-A` is `-n -u -I ALL` with all CPUs and nodes, `-H` follows vCPU hotplug, and `-o JSON|NDJSON` gives machine output (mpstat(1)).
Offline processors are not displayed with `-P ALL` (mpstat(1)).

### The three "user" columns

For one 10 second window on a 2-CPU machine the same counters give three different "user" numbers, each correct by its own definition:

| Tool | Column | Definition | Lab value |
|---|---|---|---|
| iostat | `%user` | user delta, guest included | 25.00 |
| mpstat | `%usr` | user delta minus guest | 20.00 |
| mpstat | `%nice` | nice delta minus guest_nice | 2.50 |
| vmstat | `us` | user plus nice minus guest and guest_nice, rounded to an integer | 23 (22.5 rounded half up) |

### A triage ladder

| Observation | Hypothesis | Next step |
|---|---|---|
| `r` above the CPU count, `us` + `sy` high | CPU saturation, runnable queue | `mpstat -P ALL 1`, then [[perf-from-the-Shell]] |
| One CPU near 100 in `%usr` or `%sys`, `all` low | Single-thread bottleneck | `mpstat -P ALL`, then [[ps-and-Process-States]] for the thread |
| One CPU high in `%soft` or `%irq` | Interrupt or softirq imbalance | `mpstat -I SCPU`, then [[isolcpus-and-IRQ-Affinity]] and [[CPU-Affinity-and-chrt]] |
| `b` above 0 and `wa` high | Tasks sleeping on I/O | `iostat -x -z -y 1`, then [[lsof]] and [[strace-for-Incidents]] |
| `st` above 0 | The hypervisor is taking CPU | Compare with the provider's metrics; nothing local fixes it |
| `si` and `so` above 0 steadily | Memory pressure and swapping | `vmstat -s`, [[The-proc-Filesystem]] for `/proc/meminfo` |
| `cs` or `in` jump with `sy` | Lock or syscall storm, or interrupt storm | [[strace-for-Incidents]], `mpstat -I SUM` |
| `await` rising with `aqu-sz` rising | Queueing at the device or below | `iostat -x`, [[bpftrace-One-Liners]] for a latency histogram |
| `%util` 100, `r/s` and `w/s` zero | Possible hung device or stuck requests | Read `/proc/diskstats` field 9 (I/Os in progress) directly |

### BSD and macOS

FreeBSD's `vmstat` takes `wait` and `count` either as `-w` and `-c` or as trailing positional arguments, and its first display is "for the time since a reboot" (vmstat(8), FreeBSD).
Its columns are `r b w`, `avm fre`, `flt re pi po fr sr`, disks, `in sy cs`, and `us sy id`, with `-P` for per-CPU percentages and `-i` for per-device interrupts.
FreeBSD `iostat` has `-w` and `-c`, `-x` extended columns (`r/s w/s kr/s kw/s qlen ms/r ms/w ms/o ms/t %b`), `-I` for totals, and accepts fractional `-w` values to millisecond granularity (iostat(8), FreeBSD).
macOS `iostat` has `-w wait` and `-c count`, the first set is "averaged over the system uptime", and the columns are `KB/t tps MB/s` per disk, then `us sy id` and load averages (iostat(8), macOS).
On the macOS host used for the lab (macOS 27.3, 2026-11-28), `iostat -c 2 -w 1` printed a header, a since-boot row (`18.55 835 15.13 17 10 73` for `KB/t tps MB/s us sy id`) and one interval row, and `command -v vmstat mpstat sar` found none of them.
The synopsis lists only `[drives]` as operands, yet on the same host `iostat 1 2` also printed the since-boot row and one interval row and exited 0, so trailing numbers are taken as wait and count, not as drive names (measured, 2026-11-28).
macOS provides `vm_stat` for Mach page counts (page size 16384 bytes here) whose "first line of output following each banner displays the system-wide totals" (vm_stat(1)); see [[macOS-Diagnostics]].

## Numbers and limits

| Quantity | Value | Source |
|---|---|---|
| CPU counter unit (USER_HZ) | 1/100 s, so one tick is 10 ms | proc_stat(5), man-pages 6.19 (2026-02-08) |
| CPU ticks in the lab window | 1000 per CPU, 2000 for 2 CPUs in 10 s | lab fixture (`fixture.sh`) |
| `/proc/diskstats` statistics per device | 17; a line with 14 columns carries the original 11 | Linux iostats.rst, as of 2026-11; sysstat iostat.c, `read_diskstats_stat_work` |
| `iostat` accepted line lengths | 14 or more fields, 18 or more (discard), 20 or more (flush) | sysstat iostat.c, `read_diskstats_stat_work` |
| Sector unit in `/proc/diskstats` | 512 bytes | sysstat iostat(1) |
| Millisecond counter wrap | 2^32 ms = 4294967296 / 86400000 = 49.71 days | iostats.rst types (`unsigned int`) plus arithmetic |
| `io_ticks` resolution | one jiffy | Linux block/blk-core.c, `update_io_ticks`; iostats.rst |
| Request time precision | nanoseconds measured, truncated to ms in the file, since 4.19 | iostats.rst |
| `bi` and `bo` unit | KiB (sectors divided by 2) | Linux mm/vmstat.c, `vmstat_start` |
| `vmstat` delay range | positive integer up to `UINT_MAX` | procps vmstat.c, `main` |
| `vmstat` header period | terminal rows minus 3, 21 when not a terminal | procps vmstat.c, `winhi`, `main` |
| `vmstat` percent error | each column within 0.5, so the six sum between 97 and 103 | rounding rule in `new_format`; lab shows 101 and 99 |
| `iostat` and `mpstat` decimals | 0, 1, or 2, default 2 | iostat(1), mpstat(1) `--dec` |
| sysstat release read | 12.8.1, 2026/11/15 | sysstat CHANGES, as of 2026-11 |
| `svctm` removal | sysstat 12.1.2, 2018/12/14 | sysstat CHANGES |
| Lab sample: sda over 10 s | util 40.00, await 15.00, aqu-sz 0.90 | lab output, hand-built fixture |
| Lab sample: nvme0n1 over 10 s | util 100.00 with aqu-sz 8.00 and await 0.80 | lab output, hand-built fixture |
| Lab sample: sda since boot | util 0.20, aqu-sz 0.01 | lab output, hand-built fixture |
| macOS page size | 16384 bytes | `vm_stat` run on the lab host, 2026-11-28 |

## Portability

None of the three commands is in POSIX.1-2024: the utilities index lists no `vmstat`, `iostat`, or `mpstat` (POSIX.1-2024 XCU, utility index, https://pubs.opengroup.org/onlinepubs/9799919799/idx/utilities.html).

| Question | Linux procps-ng and sysstat | FreeBSD | macOS | BusyBox | uutils |
|---|---|---|---|---|---|
| `vmstat` exists | Yes, procps-ng (vmstat(8)) | Yes (vmstat(8)) | No: not found on 27.3 | No: no applet in 1.37.0 (`busybox --list` in the Alpine and Debian builds) | Not in coreutils; listed as ongoing in uutils/procps (README, as of 2026-11) |
| `iostat` exists | Yes, sysstat (iostat(1)) | Yes (iostat(8)) | Yes, BSD (iostat(8)) | Optional applet: in Alpine's 1.37.0 build, absent from Debian's | No: no uutils implementation (uutils/procps README; no uutils sysstat repository, as of 2026-11) |
| `mpstat` exists | Yes, sysstat (mpstat(1)) | No: man.freebsd.org has no mpstat page (as of 2026-11); `vmstat -P` reports per-CPU system, user, and idle | No: not found on 27.3 | Optional applet: in Alpine's 1.37.0 build, absent from Debian's | No, as for `iostat` |
| Interval and count | `iostat 1 5`, `vmstat 1 5` positional | `-w`, `-c` or trailing positional for `vmstat`; `-w`, `-c` for `iostat` | `iostat -w 1 -c 2`; trailing `1 2` also accepted (measured on 27.3) | Positional `[INTERVAL [COUNT]]` (applet usage text) | Positional `delay` (integer seconds, at least 1) and `count`; with no `delay`, `count` is forced to 1 and one report is printed (uutils/procps `vmstat.rs`, read not run, as of 2026-11) |
| First report | Since boot for `vmstat` and `iostat`; none for `mpstat` with an interval | Since reboot; `-I` changes that for `iostat` | Averaged over uptime | Since boot for `iostat`; none for `mpstat 1 2` (measured, Alpine) | Since boot: the first report passes no previous sample, so the rate columns divide totals by uptime (uutils/procps `picker.rs`, read not run, as of 2026-11) |
| Drop the first report | `vmstat -y`, `iostat -y`; `mpstat` has no first report | Skip it yourself | Skip it yourself | `iostat` has no `-y` (usage text), so skip it yourself; `mpstat` has no first report | `vmstat -y` (`--no-first`) omits it (uutils/procps `vmstat.rs`, read not run, as of 2026-11) |
| Device columns | `r/s w/s rkB/s wkB/s await aqu-sz %util` | `r/s w/s kr/s kw/s qlen ms/r ms/w %b` | `KB/t tps MB/s` | `tps Blk_read/s Blk_wrtn/s Blk_read Blk_wrtn`; `-x` is rejected as "unrecognized option" (measured, Alpine) | Not applicable: no `iostat` |
| CPU "user" | Tool-specific, table above | `iostat`: `us ni sy in id`; `vmstat`: `us sy id`, with `us` including niced time (iostat(8), vmstat(8)) | `us sy id` | `iostat` `%user` includes guest; `mpstat` `%usr` is user minus guest and there is no `%gnice` (BusyBox procps/iostat.c, procps/mpstat.c) | `us` is the `/proc/stat` user field alone, with niced time in its own field and not folded in; the CPU columns are cumulative percentages since boot in every report, because `get_cpu_info` ignores the previous sample (uutils/procps `picker.rs` and `parser.rs`, read not run, as of 2026-11) |

Shells do not change any of this, because the tools are external programs.
What the shell touches is only the glue, and the lab's `kstat.sh` and `fixture.sh` use POSIX `sh` constructs only: `case`, functions, `printf`, `[`, redirections, and `awk` for arithmetic.

| Shell or awk | Status for the lab |
|---|---|
| bash 5.3.15 invoked as `sh` on macOS, with the one true awk 20200816 | All 21 tests passed here (lab run, 2026-11-28) |
| macOS `/bin/sh` (bash 3.2.57 in POSIX mode), current bash, zsh native and `--emulate sh`, dash, ksh93, mksh, yash, posh, BusyBox ash | Not run here; the integrator's matrix decides |
| gawk, mawk, BusyBox awk | Not run here; the awk code uses only POSIX awk features (`getline < file`, `split`, `substr`, `printf`, user functions) |

Utilities named in the lab behave per implementation: the real `vmstat`, `iostat`, and `mpstat` were not run, so the lab proves the arithmetic of the formulas as read from source, not the byte-for-byte output of any release.

## Worked example

The [lab](../labs/20-vmstat-iostat-and-mpstat/) recomputes the columns of all three tools from two hand-built snapshots of the counter files, ten seconds apart, so every expected number can be checked with a pencil.
`fixture.sh` writes the snapshots (simplified excerpt):

```sh
# 2 CPUs, USER_HZ = 100: 10 seconds is 1000 jiffies per CPU.
# cpu0 delta: user 400 (100 of it guest) system 100 idle 400 iowait 50 irq 10 softirq 40
# cpu1 delta: user 100 nice 50 system 50 idle 700 steal 100
cat >"$dir/prev/stat" <<'STAT'
cpu  5000 500 1500 11000 500 100 400 0 0 0
cpu0 4000 0 1000 4000 500 100 400 0 0 0
cpu1 1000 500 500 7000 0 0 0 0 0 0
STAT
# sda: 200 reads and 400 writes complete; some request is in flight for 4000 ms of the 10 s
#   major minor name rio rmerge rsect ruse wio wmerge wsect wuse running use aveq ...
#   8 0 sda 1000 100 80000 5000 2000 400 160000 20000 0 6000 25000 0 0 0 0 0 0   (prev)
#   8 0 sda 1200 150 96000 6000 2400 500 168000 28000 3 10000 34000 0 0 0 0 0 0  (curr)
```

`kstat.sh` applies the formulas above (simplified excerpt of the `iostat` mode; counters that went backwards are clamped to 0 in the lab, which sysstat does only in some columns):

```sh
# itv is the window in hundredths of a second, from the two /proc/uptime readings
itv = uptime_cs(curr) - uptime_cs(prev)
util  = (c[10] < p[10]) ? 0 : (c[10] - p[10]) / itv * 100 / 10
await = (nr_c > nr_p) ? (d(read ms) + d(write ms) + d(discard ms)) / (nr_c - nr_p) : 0
aqu   = ll(p[11], c[11], itv) / 1000
```

Run it (the lab's `.bats` file drives the same commands):

```sh
fx=$(mktemp -d)/fx
labs/20-vmstat-iostat-and-mpstat/fixture.sh "$fx"
labs/20-vmstat-iostat-and-mpstat/kstat.sh vmstat    "$fx/prev" "$fx/curr" 10
labs/20-vmstat-iostat-and-mpstat/kstat.sh vmstat    -          "$fx/curr" 1
labs/20-vmstat-iostat-and-mpstat/kstat.sh mpstat    "$fx/prev" "$fx/curr"
labs/20-vmstat-iostat-and-mpstat/kstat.sh iostat-cpu "$fx/prev" "$fx/curr"
labs/20-vmstat-iostat-and-mpstat/kstat.sh iostat    "$fx/prev" "$fx/curr" sda
labs/20-vmstat-iostat-and-mpstat/kstat.sh iostat    "$fx/prev" "$fx/curr" nvme0n1
labs/20-vmstat-iostat-and-mpstat/kstat.sh iostat    -          "$fx/curr" sda
```

The output the suite asserts (columns shown with padding collapsed; layout is the lab's own, the values follow the cited formulas):

```
# vmstat, 10 s window: r is 5-1, cache is 5000000+400000, cs is (12345+5)/10, us rounds 22.5 up
r b swpd free buff cache si so bi bo in cs us sy id wa st gu
4 2 500000 2000000 100000 5400000 8 1 3 30 450 1235 23 10 55 3 5 5

# vmstat since boot (previous snapshot "-", uptime 5010 s): truncation, 998 and not 999
4 2 500000 2000000 100000 5400000 0 0 0 1 998 1998 28 10 58 3 0 0

# mpstat: all is the sum of the CPUs, usr excludes guest, rows sum to 100
CPU %usr %nice %sys %iowait %irq %soft %steal %guest %gnice %idle
all 20.00 2.50 7.50 2.50 0.50 2.00 5.00 5.00 0.00 55.00
0 30.00 0.00 10.00 5.00 1.00 4.00 0.00 10.00 0.00 40.00
1 10.00 5.00 5.00 0.00 0.00 0.00 10.00 0.00 0.00 70.00

# iostat avg-cpu: user includes guest, system includes irq and softirq
%user %nice %system %iowait %steal %idle
25.00 2.50 10.00 2.50 5.00 55.00

# iostat -x style device rows
Device r/s rkB/s rrqm/s %rrqm r_await rareq-sz w/s wkB/s wrqm/s %wrqm w_await wareq-sz await areq-sz aqu-sz %util
sda 20.00 800.00 5.00 20.00 5.00 40.00 40.00 400.00 10.00 20.00 20.00 10.00 15.00 20.00 0.90 40.00
nvme0n1 10000.00 40000.00 0.00 0.00 0.80 4.00 0.00 0.00 0.00 0.00 0.00 0.00 0.80 4.00 8.00 100.00

# iostat since boot for sda: the burst is averaged away, util 0.20 where the window said 40.00
sda 0.24 9.58 0.03 11.11 5.00 40.00 0.48 16.77 0.10 17.24 11.67 35.00 9.44 36.67 0.01 0.20
```

What the numbers show:
- The three CPU "user" values (25.00, 20.00, and 23) come from one window, as the section above explains.
- The vmstat percentage columns sum to 101 in the window and 99 since boot.
- `sda` has 40% busy time, 0.90 requests in the system on average, and 15 ms mean latency; the NVMe drive is "100% utilized" while holding 8 requests at 0.80 ms each, which is healthy.
- `aqu-sz` equals `r/s * r_await + w/s * w_await` divided by 1000 for both devices, which the suite checks.
- Counters that went backwards (a device that re-attached) yield zeros and no negative number, and a `diskstats` line with only the first 11 statistics gives the same row as the 17-statistic line.
- On Linux the suite also takes two live snapshots a second apart and checks that `vmstat` gives 18 numbers whose CPU columns sum to between 97 and 103, and that `mpstat` prints one row per CPU in `/proc/stat` plus `all`.

## Pitfalls

> [!warning] The first report is the average since boot
> Trigger: `vmstat 1` or `iostat -x 1` during an incident that started two minutes ago on a host up for 90 days.
> Symptom: the first row looks healthy, for example `util 0.20` where the live window said `40.00` (lab), and people conclude the system is fine.
> Fix: `vmstat -y 1 5` and `iostat -y -x 1 5`; with `mpstat` there is no such row when an interval is given (mpstat.c, `rw_mpstat_loop`).

> [!warning] `%util` is busy time, not saturation
> Trigger: reading `%util` 100 on an NVMe drive, a RAID array, or a cloud volume.
> Symptom: panic over a device that serves 10000 reads per second at 0.8 ms with 8 in flight (lab), because the counter only asks whether at least one request was in flight (iostat(1), "for devices serving requests in parallel ... this number does not reflect their performance limits").
> Fix: judge saturation by `aqu-sz` against the device's queue depth, `await` against its normal latency, and throughput against its rated limit.
> A hung device is the opposite case: with the current kernel code the stuck request adds nothing to `await` or `aqu-sz` until it completes, while `%util` can read 100 with `r/s` and `w/s` at zero (derived from block/genhd.c and block/blk-core.c as of 2026-11; not reproduced here), so check `/proc/diskstats` field 9 (I/Os in progress).

> [!warning] `iowait` is idle time, not I/O load
> Trigger: alerting on `wa` or `%iowait`.
> Symptom: high `wa` with a quiet disk because one task waits on an NFS server, or `wa` near 0 on a saturated disk because the CPUs are busy with other work, since the kernel only charges `iowait` to a CPU that is idle and has a blocked I/O waiter (cputime.c, `account_idle_time`; proc_stat(5) calls the value "not reliable").
> Fix: use `b` in `vmstat`, `aqu-sz` and `await` in `iostat`, and per-task state in [[ps-and-Process-States]].

> [!warning] Three tools, three meanings of "user"
> Trigger: comparing `vmstat us`, `mpstat %usr`, and `iostat %user` from the same minute.
> Symptom: 23, 20.00, and 25.00 for the same ten seconds (lab), and a hypervisor host with guests that looks inconsistent.
> Fix: compare columns of one tool, or convert: iostat `%user` is mpstat `%usr` plus `%guest`, and vmstat `us` is mpstat `%usr` plus `%nice`, rounded.

> [!warning] vmstat rates use the nominal delay and integer rounding
> Trigger: a stall that stretches `sleep(1)` to 3 s, or a count of 1 or 2 events per second.
> Symptom: `in`, `cs`, `bi`, `bo`, `si`, `so` overstated by the stretch factor, small rates rounding to 0 or 1, and percentage columns summing to 99 or 101 (procps vmstat.c, `new_format`; lab).
> Fix: treat vmstat as a shape detector; for exact rates read the counters yourself with timestamps, as `iostat` does.

> [!warning] Piped output may be block buffered
> Trigger: `iostat -x 1 | grep sda` or `mpstat -P ALL 1 | awk ...`.
> Symptom: nothing appears for a long time, then a burst, because neither `iostat.c` nor `mpstat.c` sets line buffering (the only `fflush` in the fetched files is mpstat's JSON terminator), whereas `vmstat` calls `setlinebuf(stdout)`; this is derived from the source and was not measured here.
> Fix: write to a file with a count and read the file afterwards, or run the producer under `stdbuf -oL` (GNU coreutils; not tested here), and give every pipeline a count so it terminates.

> [!warning] Parsing by column position
> Trigger: `awk '{print $NF}'` for `%util` in a script written against one sysstat version.
> Symptom: wrong or empty values after an upgrade, because `svctm` was removed in 12.1.2, `avgrq-sz` became `areq-sz` in KiB, discard and flush columns were added, and `--pretty` and `--compact` change the layout (sysstat CHANGES; iostat(1)).
> Fix: find the column index from the header line by name on every run, or read the kernel counters directly.

> [!warning] Sub-second intervals and tiny windows
> Trigger: `vmstat 0.5` or `iostat 0.5`.
> Symptom: vmstat rejects it, because the delay must be a positive integer (procps vmstat.c, `main`; procps-ng 4.0.4 printed `failed to parse argument: '0.5'`, measured in the shell matrix), and sysstat arms `alarm(interval)` in whole seconds; FreeBSD `iostat -w` does accept fractions (iostat(8), FreeBSD).
> Also, `io_ticks` has one-jiffy resolution, so a 1-second window can only report utilization in coarse steps on low `HZ`.
> Fix: use at least one second, preferably 5, and average over several windows.

> [!warning] Counter wrap and reset
> Trigger: a host up more than 49.7 days, a device re-attached by a hypervisor, a CPU taken offline and back online.
> Symptom: the millisecond counters are `unsigned int` and wrap, so `await` and `%util` can drop to 0 or spike for one sample; sysstat clamps the negative cases to 0 (`ll_sp_value`, `compute_ext_disk_stats`) and has special code for CPUs that return from offline with idle and iowait restarting from zero (rd_stats.c, `get_per_cpu_interval`); the lab clamps in the same spirit.
> Fix: discard any window in which a counter decreased instead of trusting the printed zero, and use a longer window across the event.

> [!warning] Reading `bi` and `bo` as disk throughput
> Trigger: comparing `vmstat bo` with `iostat wkB/s`.
> Symptom: `bo` counts bios at submission through `submit_bio` for read and write operations only (block/blk-core.c), in KiB, while `wkB/s` counts completed sectors, so they disagree during bursts, for discards, and for I/O that completes after the window.
> Fix: use `iostat -x` for device throughput and treat `bi` and `bo` as paging pressure indicators.

> [!warning] Assuming macOS has the Linux tools
> Trigger: pasting a Linux runbook into a macOS terminal.
> Symptom: `vmstat: command not found` and `mpstat: command not found`; `iostat 1 5` does run, because macOS 27.3 takes trailing numbers as wait and count even though iostat(8) documents only `-w`, `-c`, and drive operands (measured, 2026-11-28), but every flag after it differs: there is no `-x`, `-y`, or `-z`, and the columns are `KB/t tps MB/s`.
> Fix: use the documented `iostat -w 1 -c 5`, `vm_stat 1`, and the tools in [[macOS-Diagnostics]].

## Security and robustness

- Reading the four files needs no privilege, which is why the tools work for any user; hardened mounts can hide them (vmstat(8): mount options such as `subset=pid` "may also impact what is visible"), and `vmstat -m` needs `/proc/slabinfo`, which may be root-only.
- In a container the numbers describe the kernel's view, which may be the host's; procps itself guards against nonsensical memory values "within a lxc container where such values will be dramatically distorted over those of the host" (procps library/meminfo.c); plain Docker does not virtualize the CPU and disk files: a container started with `--cpus=1` still saw 12 `cpuN` lines in `/proc/stat`, `nproc` of 12, and every block device of the VM in `/proc/diskstats` (measured in the shell matrix's Alpine image on Linux 7.2, 2026-11-28); a runtime that mounts a FUSE overlay such as LXCFS over those files may differ (not tested), so confirm before trusting a container's `mpstat`.
- The binary file parsers of the sysstat family have a security history: CVE-2018-19416 and CVE-2018-19517 are out-of-bounds reads in `remap_struct` triggered through `sadf` on sysstat 12.1.1 (NVD, published 2018-11-21 and 2018-11-24), and sysstat 12.8.1 again fixed "security issue with crafted sa datafiles" (sysstat CHANGES, 2026/11/15).
  Never run `sar -f` or `sadf` on a data file from an untrusted host, and keep sysstat patched; `iostat` and `mpstat` read only `/proc` and `/sys` unless `-f` or `+f` points them at a directory.
- Scripts that consume these tools should set `LC_ALL=C` for stable decimal and date formats (procps `vmstat` calls `setlocale(LC_ALL, "")`, and sysstat `iostat` and `mpstat` reset `LC_NUMERIC` to `C` only for JSON output, "to make JSON code compliant with RFC7159", so their plain output follows the caller's locale; procps vmstat.c, `main`; sysstat iostat.c and mpstat.c, `main`), bound every run with a count or `timeout`, write to files under a private directory, and never `eval` parsed output.
- A sampler that must be exact should read the counters itself with a monotonic clock, compute deltas in integers, reject windows where a counter decreased, and record the raw counters so the arithmetic can be redone later, which is the approach `kstat.sh` demonstrates.
- Each run costs a handful of `read(2)` calls per file; the tools are cheap enough to run during an incident, but `iostat -x ALL` on a host with thousands of devices and `mpstat -I ALL` on hundreds of CPUs produce large outputs, so filter with `-z` and `-P`.

## The principal's view

The decision is how much to trust a one-line number and when to stop using these tools.
They are the right first instruments because they are installed or installable everywhere, they cost almost nothing, and four columns (`r`, `b`, `await`, per-CPU `%usr`) separate CPU saturation, I/O wait, memory pressure, and a single hot thread within a minute; [[Sixty-Second-Linux-Analysis]] strings them together with [[top-and-Load-Average]].

The trade-off is resolution against attribution.
Every number here is an average over at least one second and is aggregated over all processes or all requests, so a 50 ms stall that ruins a p99 is invisible, and nothing names the guilty process, file, or query.
When a single counter points at a resource, switch tools: per-process I/O and CPU through [[ps-and-Process-States]] and [[lsof]], syscall latency through [[strace-for-Incidents]], on-CPU and off-CPU stacks through [[perf-from-the-Shell]], and per-request latency histograms through [[bpftrace-One-Liners]].
Linux pressure-stall information is a more direct "is work being delayed" signal than `iowait`: `/proc/pressure/cpu`, `memory`, and `io` report `some` and `full` lines with `avg10`, `avg60`, `avg300`, and a cumulative `total`, and quantify the time workloads lose to contention for that resource (Linux Documentation/accounting/psi.rst).

For history, do not scrape these tools in a loop: `sar` and `sadc` from the same sysstat package record the same counters with the same arithmetic (`compute_ext_disk_stats` is marked "USED BY: sar, sadf, iostat"), and a fleet collector should export raw counters and compute rates server side, because only raw counters survive resets and let you redefine "user" later.
Shell is the right language for the incident and for a thin glue script; the moment a script needs decoded state, counter-reset handling, or fleet scale, write the collector in a language with real integers and tests, and keep the shell version as the runbook in [[Runbooks-as-Tested-Scripts]].

## Interview questions

> [!question] L5: Why is the first line of `vmstat 1` misleading during an incident, and how do you avoid it?
>
> > [!success]- Answer
> > The first line is the average since boot, because the previous snapshot is all zeros and the rates divide by uptime.
> > A burst that began a minute ago is diluted by weeks of quiet.
> > Use `vmstat -y 1 5`, or discard the first row; `iostat` has the same first report and also takes `-y`, while `mpstat` with an interval prints no since-boot row.
> >
> > Follow-up: Why does the since-boot `in` column use truncation while later lines round half up?

> [!question] L5: What do `r` and `b` mean in `vmstat`, and what do you compare `r` against?
>
> > [!success]- Answer
> > `r` is the number of runnable tasks, running or waiting for a CPU, and procps subtracts one so vmstat does not count itself.
> > `b` is the number of tasks blocked waiting for I/O.
> > Compare `r` with the number of CPUs from `mpstat -P ALL`; a sustained `r` well above it means CPU saturation.
> >
> > Follow-up: Why can `r` be high while every `%idle` is above 30 percent?

> [!question] L6: Predict the output of `vmstat`, `mpstat`, and `iostat` for one window.
>
> A 2-CPU host over 10 s has deltas user 500, nice 50, system 150, idle 1100, iowait 50, irq 10, softirq 40, steal 100, guest 100 (jiffies at USER_HZ 100).
> What do `vmstat` `us`, `mpstat` `%usr` for `all`, and `iostat` `%user` print?
>
> > [!success]- Answer
> > The total capacity is 2000 jiffies, since guest is already inside user and is left out of the denominator.
> > `iostat` `%user` is 500 / 2000 = 25.00.
> > `mpstat` `%usr` is (500 - 100) / 2000 = 20.00.
> > `vmstat` `us` is (500 + 50 - 100) = 450 of a `Div` of 2000, and `(100 * 450 + 1000) / 2000 = 23` in integer arithmetic.
> >
> > Follow-up: What do `sy` and `gu` print, and why do the vmstat percentages sum to 101?

> [!question] L6: Is an NVMe drive saturated if `iostat -x` shows `%util` 100 and `await` 0.8 ms?
>
> > [!success]- Answer
> > Not necessarily.
> > `%util` is the fraction of the window with at least one request in flight, so a device with 8 parallel requests of 0.8 ms each reads 100 while serving 10000 requests per second.
> > Judge by `aqu-sz`, `await` versus the drive's normal latency, and throughput versus its rating; saturation shows as `await` climbing and `aqu-sz` growing at constant throughput.
> >
> > Follow-up: What would `aqu-sz` equal here, and how do you derive it from `r/s` and `r_await`?

> [!question] L6: Debug this script, which is meant to page when `sda` is saturated.
>
> ```sh
> #!/bin/sh
> iostat -x 1 | awk '$1 == "sda" && $NF > 90 { print "sda saturated"; exit 1 }'
> ```
>
> > [!success]- Answer
> > Four defects.
> > The first report is the average since boot, which dilutes or masks the live window, so add `-y`.
> > Output piped to `awk` may be block buffered because `iostat` does not set line buffering, so the alert can lag by minutes; write to a file with a count, or run `iostat` under `stdbuf -oL`.
> > `%util` does not mean saturation on parallel devices, so 90 is the wrong threshold; alert on `aqu-sz` and `await` against a baseline.
> > `$NF` assumes `%util` is the last column and the device name never changes; find the column by header name each run, and use `-z` to skip idle devices.
> >
> > Follow-up: How would you make the check testable without a real disk?

> [!question] L6: Why does a host show `wa` at 40 percent while `iostat` shows every local disk below 5 percent `%util`?
>
> > [!success]- Answer
> > `iowait` is idle time on a CPU whose run queue has a task blocked in I/O, and that I/O need not be a local disk.
> > An NFS or FUSE mount, a network block device, or a task waiting in direct reclaim or on a slow cloud volume produces the same accounting.
> > Look at `b` in `vmstat`, find the sleepers with [[ps-and-Process-States]], and check which files they hold with [[lsof]].
> >
> > Follow-up: Why can `iowait` be 0 on a host that is I/O bound?

> [!question] L7+: Why can `aqu-sz` be computed without ever sampling the queue depth, and what does the current kernel implementation lose?
>
> > [!success]- Answer
> > Little's law: the average number of requests in the system equals the integral of the in-flight count over time divided by the window, and that integral equals the sum of the residence times of the requests.
> > The kernel exposes that sum as field 11, so `aqu-sz` is the delta of field 11 divided by the window.
> > The current code adds a request's nanoseconds to that sum at completion, so a request stuck for ten seconds has contributed nothing yet, while `%util` already counts the time as busy.
> >
> > Follow-up: Which `/proc/diskstats` field exposes the instantaneous in-flight count, and how would you use it to detect a hung device?

> [!question] L7+: Design the sampler that replaces a fleet of `iostat -x 1` processes.
>
> > [!success]- Answer
> > Read `/proc/diskstats` and `/proc/stat` directly, with a monotonic timestamp taken around each read, and export the raw counters.
> > Compute deltas and rates downstream in integers, and drop any window in which a counter decreased or a device appeared or disappeared.
> > Keep the raw counters so definitions such as "user" can be changed later, and treat the millisecond fields as 32-bit values that wrap in about 49.7 days.
> > Sample at a fixed interval of at least a second, and alert on windows, not single samples.
> >
> > Follow-up: What does `iostat` do about a counter that went backwards, and why is it not enough?

> [!question] L7+: Name three reasons `vmstat 1` can show `bo` of 200 MiB/s while `iostat -x` shows `wkB/s` of 40 MiB/s for the same minute.
>
> > [!success]- Answer
> > `bo` counts bios at submission in `submit_bio`, and `wkB/s` counts sectors of requests completed in the window, so queued or delayed writes land in different windows.
> > `bo` is system-wide paging and block traffic while `iostat` shows a device, so a different device or a stacked device (md, dm) can account the same bytes at another layer.
> > `bo` is computed with an integer rate over the nominal delay and `wkB/s` over the measured one, so a stalled sampler overstates `bo`.
> >
> > Follow-up: Which of the two do you trust for "how fast is the device writing", and why?

## Related

Prerequisites: [[top-and-Load-Average]]

Next: [[lsof]]

See also: [[Sixty-Second-Linux-Analysis]], [[ps-and-Process-States]], [[The-proc-Filesystem]], [[macOS-Diagnostics]], [[perf-from-the-Shell]], [[bpftrace-One-Liners]], [[strace-for-Incidents]], [[CPU-Affinity-and-chrt]], [[isolcpus-and-IRQ-Affinity]], [[Runbooks-as-Tested-Scripts]]

## Further reading

- procps-ng `src/vmstat.c` and `man/vmstat.8` (gitlab.com/procps-ng/procps): the exact column arithmetic, rounding, and option set for `vmstat`.
- procps-ng `library/stat.c` and `library/meminfo.c`: how `r`, `cache`, and `swpd` are derived.
- sysstat `iostat.c`, `mpstat.c`, `rd_stats.c`, and `common.c` (github.com/sysstat/sysstat): the formulas for `await`, `aqu-sz`, `%util`, and the per-CPU interval logic.
- sysstat `man/iostat.in`, `man/mpstat.1`, and `CHANGES`: column definitions, the `%util` caveat for parallel devices, and the `svctm` removal.
- Linux `Documentation/admin-guide/iostats.rst`: the 17 `/proc/diskstats` fields, wrap-around types, and measurement caveats.
- Linux `fs/proc/stat.c`, `kernel/sched/cputime.c`, `kernel/sched/core.c`: how CPU time and `iowait` are accounted.
- Linux `block/blk-core.c`, `block/blk-mq.c`, `block/genhd.c`, `mm/vmstat.c`: where `io_ticks`, request times, `pgpgin`, and `/proc/diskstats` are produced.
- man-pages `proc_stat(5)` and `proc_diskstats(5)`: the specification of the files these tools read and the `iowait` reliability warning.
- FreeBSD `vmstat(8)` and `iostat(8)`, and macOS `iostat(8)` and `vm_stat(1)`: the BSD flag and column conventions.
- NVD records for CVE-2018-19416 and CVE-2018-19517: why sysstat's binary data-file parsers deserve patching.
