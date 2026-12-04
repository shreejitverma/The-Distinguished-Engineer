---
type: playbook
track: [sde, distinguished, low-latency]
level:
status: solid
last_reviewed:
sources:
  - "https://man7.org/linux/man-pages/man2/perf_event_open.2.html"
  - "https://man7.org/linux/man-pages/man1/perf.1.html"
  - "https://man7.org/linux/man-pages/man1/perf-stat.1.html"
  - "https://man7.org/linux/man-pages/man1/perf-record.1.html"
  - "https://man7.org/linux/man-pages/man1/perf-report.1.html"
  - "https://man7.org/linux/man-pages/man1/perf-script.1.html"
  - "https://man7.org/linux/man-pages/man1/perf-list.1.html"
  - "https://man7.org/linux/man-pages/man1/perf-top.1.html"
  - "https://man7.org/linux/man-pages/man1/perf-trace.1.html"
  - "https://man7.org/linux/man-pages/man1/perf-sched.1.html"
  - "https://man7.org/linux/man-pages/man1/perf-diff.1.html"
  - "https://man7.org/linux/man-pages/man1/perf-c2c.1.html"
  - "https://man7.org/linux/man-pages/man1/perf-mem.1.html"
  - "https://man7.org/linux/man-pages/man1/perf-probe.1.html"
  - "https://man7.org/linux/man-pages/man1/perf-lock.1.html"
  - "https://man7.org/linux/man-pages/man1/perf-bench.1.html"
  - "https://man7.org/linux/man-pages/man1/perf-annotate.1.html"
  - "https://man7.org/linux/man-pages/man1/perf-buildid-cache.1.html"
  - "https://docs.kernel.org/admin-guide/sysctl/kernel.html"
  - "https://docs.kernel.org/admin-guide/perf-security.html"
  - "https://raw.githubusercontent.com/torvalds/linux/master/kernel/events/core.c"
  - "https://raw.githubusercontent.com/torvalds/linux/master/kernel/events/callchain.c"
  - "https://raw.githubusercontent.com/torvalds/linux/master/include/uapi/linux/perf_event.h"
  - "https://raw.githubusercontent.com/torvalds/linux/master/tools/perf/builtin-record.c"
  - "https://raw.githubusercontent.com/torvalds/linux/master/tools/perf/util/record.c"
  - "https://raw.githubusercontent.com/torvalds/linux/master/tools/perf/util/stat-display.c"
  - "https://raw.githubusercontent.com/brendangregg/FlameGraph/master/stackcollapse-perf.pl"
  - "https://www.brendangregg.com/perf.html"
  - "https://www.brendangregg.com/offcpuanalysis.html"
  - "https://fedoraproject.org/wiki/Changes/fno-omit-frame-pointer"
  - "https://raw.githubusercontent.com/moby/profiles/main/seccomp/default.json"
  - "https://pubs.opengroup.org/onlinepubs/9799919799/utilities/getopts.html"
  - "https://pubs.opengroup.org/onlinepubs/9799919799/utilities/V3_chap02.html"
  - "https://pubs.opengroup.org/onlinepubs/9799919799/utilities/awk.html"
  - "https://pubs.opengroup.org/onlinepubs/9799919799/utilities/sort.html"
  - "https://github.com/torvalds/linux/commit/a4573a3838ae"
  - "https://raw.githubusercontent.com/torvalds/linux/master/tools/perf/util/evsel.c"
  - "https://raw.githubusercontent.com/torvalds/linux/master/tools/perf/builtin-stat.c"
  - "https://man7.org/linux/man-pages/man1/perf-archive.1.html"
  - "https://ubuntu.com/blog/ubuntu-performance-engineering-with-frame-pointers-by-default"
  - "https://gitlab.archlinux.org/archlinux/packaging/packages/pacman/-/raw/main/makepkg.conf"
---

# perf from the Shell

> [!summary] Claim
> `perf` is a thin shell-facing front end over one system call, `perf_event_open(2)`, so using it safely in an incident means knowing which kernel gate each command trips, which numbers the kernel clamps, and how to turn its text output into a ranked, comparable profile with ordinary pipelines.

Part of [Observability and Incident Response](README.md) in [Shell and Unix Engineering](../README.md).

## TL;DR

- Mechanism: `perf` opens counters and sampling events through `perf_event_open(2)`, the kernel writes samples into an `mmap(2)` ring buffer, and `perf record` drains that buffer into `perf.data` for offline `perf report` and `perf script`.
- Rule: start with cheap counting (`perf stat`), then sample at `-F 99` with `--call-graph fp` for a bounded time (`-- sleep 30`), and only then pay for `dwarf`, tracepoints, or system-wide kernel profiling.
- Trap: three different sysctl thresholds (`kernel.perf_event_paranoid` greater than 1, greater than 0, greater than -1) silently decide whether kernel samples, CPU-wide events, and raw tracepoints are allowed, and a count with a running percentage under 100 is an extrapolation, not a measurement.
- Portability fact: `perf` is Linux only (it exists because Linux has `perf_event_open(2)`); macOS has no equivalent syscall, so the shell glue around `perf` output (folding, ranking, diffing) is written in POSIX `sh` and `awk` so it also runs on a laptop that only holds a copied `perf script` file.
- When not to use it: when the question is "which syscall or lock is the process waiting in" (use [[strace-for-Incidents]] or off-CPU analysis), when the box is a VM or container without PMU access, or when the target has no frame pointers and no debug info and you cannot rebuild it.

## Mental model

```mermaid
flowchart LR
  sh["shell<br/>perf stat / record / top"] --> tool["perf tool<br/>parses -e, -F, -p, -a"]
  tool --> sys["perf_event_open(2)<br/>one fd per event and target"]
  sys --> gate{"permission gate<br/>paranoid + CAP_PERFMON"}
  gate -->|"EACCES / EPERM"| tool
  gate -->|"allowed"| pmu["PMU counters and<br/>software events"]
  pmu -->|"counting: read(2)"| tool
  pmu -->|"sampling: overflow"| ring["mmap ring buffer<br/>1 + 2^n pages"]
  ring --> rec["perf record<br/>writes perf.data"]
  rec --> rep["perf report / script<br/>symbolize offline"]
  rep --> fold["fold-stacks.sh<br/>folded stacks"]
  fold --> rank["leaf-share.sh /<br/>diff-folded.sh"]
```

The shell starts the `perf` tool, which translates `-e`, `-F`, `-p`, `-a` and the trailing command into `perf_event_open(2)` calls, one file descriptor per event and target.
The kernel first applies the permission gate and answers `EACCES` or `EPERM` if the caller lacks `CAP_PERFMON` and the paranoid level forbids the request, otherwise it programs the PMU or a software event.
A counting event is read back with `read(2)`, which is what `perf stat` prints; a sampling event instead overflows every N events or at a requested frequency and writes a record into an `mmap(2)` ring buffer that `perf record` drains into `perf.data`.
Symbol names are not decided at sampling time: `perf report` and `perf script` resolve addresses later, and the lab scripts take that text and fold it into stacks that can be ranked and diffed with `sort` and `awk`.

## How it works

### One syscall, many tools

Every `perf` subcommand sits on `perf_event_open(2)`.
The man page documents that glibc has no wrapper, so callers use `syscall(SYS_perf_event_open, attr, pid, cpu, group_fd, flags)` (perf_event_open(2), SYNOPSIS).
Each call returns a file descriptor for one event, and the `pid` and `cpu` arguments choose the target (perf_event_open(2), Arguments):

- `pid == 0, cpu == -1`: the calling thread on any CPU.
- `pid > 0, cpu == -1`: the given process or thread on any CPU, which is what `perf record -p PID` and `perf stat -- cmd` use.
- `pid == -1, cpu >= 0`: every process on one CPU, which is what `-a` uses (one event per CPU); it needs `CAP_PERFMON` (since Linux 5.8), `CAP_SYS_ADMIN`, or a paranoid value below 1.
- `pid == -1, cpu == -1`: invalid.

Events are either counting or sampling (perf_event_open(2), DESCRIPTION).
A counting event is read with `read(2)`.
A sampling event writes into a ring buffer mapped with `mmap(2)`; the buffer is `1 + 2^n` pages, where the first page is a metadata page (`struct perf_event_mmap_page`) holding `data_head` and `data_tail` (perf_event_open(2), `mmap` section).
When the reader is too slow the kernel drops records and emits `PERF_RECORD_LOST`, which `perf record` reports as lost chunks; the ring is sized with `-m` (a power of two of pages) and its pages count against `perf_event_mlock_kb` (perf_event_open(2); perf-record(1) `-m`).

An event group is scheduled onto the PMU as a unit, so the members of one group count the same set of executed instructions and can be divided to get a ratio (perf_event_open(2), `group_fd`).
Events that are not grouped can run in different time slices, which is why multiplexing matters below.

### The permission gate (Linux master, 2026-11)

`sys_perf_event_open` calls `security_perf_event_open(PERF_SECURITY_OPEN)` first, then calls `perf_allow_kernel()` when the event does not set `exclude_kernel`, sets `text_poke`, requests kernel call chains, or requests physical addresses (Linux master kernel/events/core.c, `SYSCALL_DEFINE5(perf_event_open)`).
The kernel-call-chain clause is new: commit a4573a3838ae ("perf/core: Check kernel access when kernel callchains are requested", 2026-06-30) added it, and it first shipped in Linux 7.3, so from 7.3 an event with `exclude_kernel` set but `exclude_callchain_kernel` clear is refused at paranoid 2 (github.com/torvalds/linux commit a4573a3838ae; tag comparison against v7.2 and v7.3-rc1).
On earlier kernels such an event was allowed and the kernel call chain simply came back empty.
A request with `attr.freq` set and `sample_freq` above `sysctl_perf_event_sample_rate` fails with `EINVAL` in the same function.
CPU-wide events call `perf_allow_cpu()` from `find_get_context()` when no task is attached.
The three checks differ only in their threshold and errno (Linux master kernel/events/core.c, `perf_allow_kernel`, `perf_allow_cpu`, `perf_allow_tracepoint`):

| Capability requested | Kernel function | Denied when `perf_event_paranoid` is | errno |
|---|---|---|---|
| kernel samples or kernel call chains | `perf_allow_kernel` | greater than 1 | `EACCES` |
| events on a CPU without a task (`-a`, `-C`) | `perf_allow_cpu` | greater than 0 | `EACCES` |
| raw tracepoint samples | `perf_allow_tracepoint` | greater than -1 | `EPERM` |

Each is waived for a caller with `CAP_PERFMON` (`perfmon_capable()`), and an LSM can add a further denial through `security_perf_event_open`.
The `perf` tool softens the first row for you: when an event fails with `EACCES`, does not exclude the kernel, and paranoid is above 1, `evsel__fallback()` sets `exclude_kernel` and `exclude_hv`, appends `:u` to the event name, and retries with the message "trying to fall back to excluding kernel and hypervisor samples" (tools/perf/util/evsel.c, Linux master 2026-11).
That fallback does not set `exclude_callchain_kernel`, so on Linux 7.3 and later an unprivileged `perf record -g` still fails unless you add `--user-callchains`, which perf-record(1) documents as setting `perf_event_attr.exclude_callchain_kernel` to 1.
The default is 2: `int sysctl_perf_event_paranoid __read_mostly = 2;` in core.c, documented as the default "since Linux 4.6" with 1 before that (perf_event_open(2), `/proc/sys/kernel/perf_event_paranoid`).
The kernel sysctl document describes -1 as "allow use of (almost) all events by all users", and says CAP_SYS_ADMIN still works for backward compatibility but `CAP_PERFMON` is the least-privilege grant (kernel.html, `perf_event_paranoid`).
The man page names the file's existence as "the official method for determining if a kernel supports perf_event_open()", which the lab's `perf-gate.sh` uses to report `verdict=unsupported`.
The perf-security document shows the least-privilege setup: give the `perf` binary `cap_perfmon,cap_sys_ptrace,cap_syslog=ep` with `setcap`.
Before Linux 5.9 an unprivileged `perf_event_open` was also subject to a `PTRACE_MODE_READ_REALCREDS` check, so `CAP_SYS_PTRACE` was needed; from 5.9 `CAP_PERFMON` alone is enough, and `CAP_SYSLOG` is what permits reading kernel addresses from `/proc/kallsyms` (perf-security.html).

### Sampling: period, frequency, clamping, throttling

`perf record` samples by frequency unless told otherwise: the default is `.freq = 4000` in the static `struct record` of tools/perf/builtin-record.c (Linux master, 2026-11), and `-F N` or `-c PERIOD` override it.
With a frequency the kernel "will adjust the sampling period to try and achieve the desired rate", at timer-tick granularity (perf_event_open(2), `sample_freq`).
Three limits then apply:

1. The attribute check above rejects a frequency over `kernel.perf_event_max_sample_rate`, whose compile-time default is `DEFAULT_MAX_SAMPLE_RATE 100000` (core.c; perf_event_open(2)).
2. The tool reads that sysctl (`get_max_rate` in tools/perf/util/record.c) and, if your `-F` is larger, prints "warning: Maximum frequency rate (...) exceeded, throttling" and lowers it, unless you pass `--strict-freq`, which turns the warning into an error (`perf-record(1)`, `--strict-freq`; util/record.c).
3. The kernel lowers the sysctl itself when sampling is too expensive: `perf_sample_event_took()` keeps a decaying sum over `NR_ACCUMULATED_SAMPLES 128` samples, and when the average exceeds the allowed time (`DEFAULT_CPU_TIME_MAX_PERCENT 25` percent of the sample period) it recomputes the rate with 25 percent headroom and logs `perf: interrupt took too long (%lld > %lld), lowering kernel.perf_event_max_sample_rate to %d` (core.c).

The consequence for a shell script is that a rate you asked for may not be the rate you got, so a script must either read `kernel.perf_event_max_sample_rate` before it records or pass `--strict-freq` and handle the failure; the lab's `perf-wrap.sh` does both.
The classic choice of `-F 99` rather than 100 is Brendan Gregg's: it "avoid[s] accidentally sampling in lockstep with some periodic activity, which would produce skewed results", and he suggests going as high as 997 Hz when sampling short bursts, noting that "higher frequencies means higher overhead" (brendangregg.com/perf.html).

Sampling an event other than `cpu-clock` also has skid: the recorded instruction pointer can be a few instructions after the one that overflowed the counter.
The `p` event modifier sets the precision (0 arbitrary skid, 1 constant skid, 2 requested zero skid, 3 must be zero skid or randomized), and on Intel it is implemented with PEBS up to level 2 (perf-list(1), EVENT MODIFIERS).
Time-based sampling at 99 Hz does not care about this; event-based sampling of `cache-misses` does.

### Call chains and why stacks are broken

`perf record -g` (or `--call-graph fp`, the default for user space) asks the kernel for `PERF_SAMPLE_CALLCHAIN`, which the kernel builds by walking frame pointers; the kernel-side unwinder is frame-pointer or ORC depending on `CONFIG_UNWINDER_*` (perf-record(1), `--call-graph`).
The walk is bounded by `kernel.perf_event_max_stack`, default 127 (`PERF_MAX_STACK_DEPTH` in include/uapi/linux/perf_event.h; kernel.html), and the sysctl cannot be changed while callchain events are open (it returns `EBUSY`).
A request for more depth than the sysctl allows fails with `EOVERFLOW` since Linux 4.8 (perf_event_open(2), ERRORS).

The man page warns about the consequence for user code: where binaries are built with `gcc --fomit-frame-pointer`, "using the 'fp' method will produce bogus call graphs", and the alternative is `--call-graph dwarf` (the tool must be linked against libunwind or libdw) or `lbr` (Intel Last Branch Record hardware, user chains only) (perf-record(1), `--call-graph`).
With `dwarf`, perf also copies a slice of the user stack into every sample, 8192 bytes by default (`--call-graph dwarf,4096` to change it), so `perf.data` grows by far more than the sample count suggests and the unwinding cost moves to report time.
Gregg's page is blunt about the fix: "Always compile with frame pointers", and for the JVM `-XX:+PreserveFramePointer` (JDK 8u60 and later) (brendangregg.com/perf.html).
Distribution policy has moved in that direction.
Fedora's Change proposal "Add -fno-omit-frame-pointer and -mno-omit-leaf-frame-pointer to default compilation flags" targeted Fedora Linux 38, with the Change owners and FESCo to evaluate whether to retain it by Fedora Linux 40 (fedoraproject.org/wiki/Changes/fno-omit-frame-pointer).
Canonical committed that from Ubuntu 24.04 LTS its GCC package enables frame pointers by default for 64-bit platforms and that almost all packages are rebuilt with them (ubuntu.com/blog/ubuntu-performance-engineering-with-frame-pointers-by-default).
Arch Linux's default `makepkg.conf` carries `-fno-omit-frame-pointer -mno-omit-leaf-frame-pointer` in `CFLAGS` (gitlab.archlinux.org, archlinux/packaging/packages/pacman, `makepkg.conf`, as of 2026-11).
Other distributions, and individual packages that opt out, are not covered by these sources, so confirm a target binary with a test sample before trusting `-g`.
JIT runtimes need a symbol file: perf reads `/tmp/perf-PID.map`, which Java gets from perf-map-agent and Node.js from `--perf_basic_prof` (brendangregg.com/perf.html).

### perf stat: counting, multiplexing, and the CSV contract

`perf stat -- cmd` counts events for the command and its children (inheritance is on unless `-i`), and with no target, `-a` system-wide is the default (perf-stat(1), `-a`).
The number of hardware counters is small, so when you ask for more events than counters the kernel time-slices them: each event then has a `time_enabled` and a smaller `time_running`, and the man page says these "can be used to scale an estimated value for the count" (perf_event_open(2), `read_format`).
`perf stat` scales by default; `--no-scale` prints the raw values (perf-stat(1)).

In CSV mode the tool prints the ratio itself.
`print_running_csv` in tools/perf/util/stat-display.c writes `run_time_ns` and `100 * run / ena` (and 100.00 when `run == ena`, which includes the case of no time at all), so the fifth CSV column of a multiplexed event is below 100.
The same file defines the two strings a script must expect in the value column, `<not counted>` and `<not supported>` (`CNTR_NOT_COUNTED`, `CNTR_NOT_SUPPORTED`).
Reading `print_counter_value_csv`, `print_running_csv`, and `print_metric_csv` together, a non-interval line is:

```
value,unit,event,run_time_ns,percent_running,metric_value,metric_unit
```

with the `unit` column holding an empty string for most events and an interval run (`-I MSEC`) prefixing the timestamp.
`-x SEP` takes any string (the literal two characters `\t` are translated to a tab in tools/perf/builtin-stat.c, Linux master 2026-11); `print_counter_value_csv` writes the event name with a plain `%s` and applies no quoting or escaping, so any event name that contains the separator splits into extra fields, and the `pmu/term,term/` syntax (for example `cpu/event=0xa8,umask=0x1/` in perf-list(1)) uses commas between its terms; choose a separator that cannot occur in the event names you request.
The lab's `stat-csv.sh` implements this contract and refuses to compute an IPC from two scaled values without labelling it `from-scaled`, because a ratio of two independently extrapolated counts is only meaningful when both events were in the same group and ran together (perf-stat(1), `--metric-no-group`).

Other `perf stat` switches worth knowing, all from perf-stat(1): `-r N` repeats and prints mean and stddev (maximum 100); `-I MS` prints deltas (minimum 1 ms, and "the overhead percentage could be high" under 100 ms); `--timeout MS` stops after N ms (minimum 10 ms, not allowed with `-I`); `-D MS` delays measurement and `-D -1` starts disabled; `-A` stops aggregating across CPUs; `--per-core`, `--per-socket`, `--per-die`, `--per-node` aggregate system-wide counts; `-M` selects named metrics; `--topdown` prints top-down pipeline metrics (it needs system-wide access on older Intel parts and works best with the NMI watchdog off); `--control` takes a FIFO or descriptor pair to enable and disable counting from the shell; `--log-fd` and `-o/--append` route output; `--null` times a command without opening counters, which isolates `perf stat`'s own overhead.

### perf record to perf report, and the offline pipeline

`perf record` writes `perf.data` (`-o FILE` to choose, `-z` to compress at level 1 to 22), records mmap and comm events for existing tasks (`--synth`, with a 500 ms default `--proc-map-timeout`), and caches build-ids so that `perf report` can find the right binaries later (perf-record(1); perf-buildid-cache(1)).
Because symbolization is offline, copying only `perf.data` to another machine loses the symbols unless the binaries are in the build-id cache; `perf archive` is the packaging tool: it will "Create archive with object files with build-ids found in perf.data file" (perf-archive(1)).

`perf report --stdio` is the scriptable view; on a terminal without `--stdio` it opens the TUI, which needs a tty and falls back to stdio when output is piped (perf-report(1), `--tui`).
`--children`, which is on by default, adds a "Children" column that accumulates each callee into its callers, and `--no-children` gives self time only, which is what a ranked "where is the CPU going" list needs (perf-report(1)).
Two options turn a profile into a smaller question: `--percent-limit` hides entries under a percentage and `--max-stack` bounds how many frames of each chain are parsed.

Two default behaviours are shell traps.
`perf report`, `perf script`, and `perf lock` read `perf.data` by default "unless stdin is a fifo", so a script that starts `perf report` inside a pipeline, or with stdin connected to a pipe, makes it read standard input instead (perf-report(1) and perf-script(1), `-i`).
And perf validates the file owner: `-f/--force` is "Don't do ownership validation", which is why a `sudo perf record` followed by an unprivileged `perf report` refuses until you chown the file or force it (perf-report(1) and perf-script(1), `-f`).

`perf script` prints the raw samples as text, selected with `-F comm,pid,tid,cpu,time,event,ip,sym,dso,...` (perf-script(1), `-F`).
Each sample is one header line at column 0 followed by one line per stack frame, leaf first, then a blank line.
That shape is exactly what Gregg's `stackcollapse-perf.pl` consumes: it finds the `comm pid/tid [cpu] time:` header, strips symbol offsets (`+0x...`), replaces `[unknown]` with the module basename in brackets, and prints `comm;root;...;leaf COUNT` with the period as the count (FlameGraph stackcollapse-perf.pl, header comment and main loop).
By default it keeps only the first event type it sees, because "merging together different types, such as instructions and cycles, produces misleading results" (same file).
The lab's `fold-stacks.sh` is a POSIX awk rewrite of that core so the fold can run anywhere a `perf script` file can be copied.

Diffing two profiles has a native form and a folded form.
`perf diff` compares `perf.data.old` and `perf.data` by symbol name and offers `-c delta|ratio|wdiff|cycles|delta-abs` (default `delta-abs`) (perf-diff(1)).
The folded form joins two `stack count` files, which is `diff-folded.sh`; it offers `-n` because runs of different length must be scaled to the same total before their counts mean anything.

### Other subcommands, one paragraph each

- `perf top` is the live version: it "generates and displays a performance counter profile in real time", refreshing every `-d` seconds (perf-top(1)).
- `perf list` lists symbolic events and modifiers: `u` user, `k` kernel, `h` hypervisor, `p`/`P` precise, `D` pinned, `W` weak group, `e` exclusive (perf-list(1)).
  A raw event is `rN` with a hex register encoding, so `perf stat -e r1a8` counts the Intel event whose raw encoding is 0x1A8, which in the IA32_PERFEVTSELx layout (event select in bits 0-7, unit mask in bits 8-15) is event 0xa8 with umask 0x01, the same event the perf-list(1) example spells `cpu/event=0xa8,umask=0x1/` (perf-list(1), RAW HARDWARE EVENT DESCRIPTOR).
- `perf trace` is "strace inspired": it shows syscalls and other system events (page faults, task lifetime, scheduling) live or from a `perf.data` recorded with the `raw_syscalls` events; `-s` prints only a per-thread summary, `-S` adds that summary after the log, `--duration` and `--failure` filter (perf-trace(1)).
  The ptrace-based comparison belongs to [[strace-for-Incidents]].
- `perf sched record|latency|map|replay|script|timehist|stats`: `latency` reports per-task runtime and "delay (time that a task was ready to run but was kept waiting)", and `timehist` prints per-event `wait time`, `sch delay`, and `run time` columns (perf-sched(1)).
  This is the on-CPU-versus-runnable view that [[top-and-Load-Average]] cannot give.
- `perf lock record|report|script|info|contention` analyses lock events (perf-lock(1)).
- `perf probe` defines dynamic tracepoints "by symbol and registers without debuginfo, or by C expressions ... with debuginfo", which overlaps [[bpftrace-One-Liners]] (perf-probe(1)).
- `perf c2c` finds cacheline contention by counting HITM accesses, using Intel load-latency and precise-store events, AMD IBS (not Zen3), or Arm SPE; `perf mem` records load and store samples and warns that on Intel the latency shown is "use-latency, not the pure load (or store latency)" (perf-c2c(1), perf-mem(1)).
- `perf bench` is a benchmark harness whose default repeat is 10 (`-r`) and which has `sched`, `syscall`, `mem`, `numa`, and `futex` subsystems (perf-bench(1)).
- `perf record --off-cpu` uses BPF to collect scheduling data into a software event named `offcpu-time` whose period is nanoseconds slept; it supports frame-pointer stacks only and emits a direct sample once a task has been off-CPU for the `--off-cpu-thresh` default of 500 ms (perf-record(1)).
  Gregg's off-CPU page explains why this matters: a timed on-CPU sampler (`-F 99`) never sees a thread that is blocked (brendangregg.com/offcpuanalysis.html).

### Driving perf from the shell

`perf record -- sleep N` is the portable way to bound a profile: the command after `--` decides the duration and `perf` stops when it exits.
`perf record -p PID -- sleep 10` attaches to a running process for ten seconds (Gregg lists exactly these forms).
For finer control, `--control=fifo:ctl[,ack]` or `--control=fd:N[,M]` lets a script send `enable`, `disable`, `snapshot`, `stop`, and `ping` commands to a running `perf record` or `perf stat`, with `-D -1` to start disabled and an `ack` descriptor to synchronize (perf-record(1), `--control`).
The man page's example is a bash script that uses `exec {fd}<>fifo` (a bash-only descriptor allocation) and puts the FIFOs in `/tmp`; a portable script should use a private directory from `mktemp -d` and fixed descriptor numbers.
`--switch-output` rotates `perf.data` on `SIGUSR2`, a size, or a time, and `--overwrite` turns the ring buffer into a flight recorder that only keeps the newest records until a signal, which fits "profile around the moment something odd happens" (perf-record(1)).
`-o -` and `-i -` connect `perf record` to `perf script` through a pipe (perf-script(1), live mode description).

## Numbers and limits

| Quantity | Value | Source and date |
|---|---|---|
| default `kernel.perf_event_paranoid` | 2 (1 before Linux 4.6) | core.c and perf_event_open(2), as of 2026-11 |
| `perf_event_max_sample_rate` default | 100000 per second | core.c `DEFAULT_MAX_SAMPLE_RATE`, as of 2026-11 |
| `perf_cpu_time_max_percent` default | 25 | core.c `DEFAULT_CPU_TIME_MAX_PERCENT`, as of 2026-11 |
| throttle averaging window | 128 samples | core.c `NR_ACCUMULATED_SAMPLES`, as of 2026-11 |
| `perf_event_mlock_kb` default | 512 + PAGE_SIZE/1024 KiB (516 with 4 KiB pages) | core.c and perf_event_open(2), as of 2026-11 |
| `perf record` default frequency | 4000 Hz | tools/perf/builtin-record.c `.freq = 4000`, as of 2026-11 |
| `perf_event_max_stack` default | 127 frames | kernel.html and uapi `PERF_MAX_STACK_DEPTH`, as of 2026-11 |
| `PERF_MAX_CONTEXTS_PER_STACK` | 8 | uapi perf_event.h, as of 2026-11 |
| DWARF user-stack copy per sample | 8192 bytes default | perf-record(1) `--call-graph`, as of 2026-11 |
| mmap data buffer | 1 + 2^n pages | perf_event_open(2), as of 2026-11 |
| `perf stat -r` maximum | 100 repeats | perf-stat(1), as of 2026-11 |
| `perf stat -I` minimum | 1 ms | perf-stat(1), as of 2026-11 |
| `perf stat --timeout` minimum | 10 ms | perf-stat(1), as of 2026-11 |
| `--off-cpu-thresh` default | 500 ms | perf-record(1), as of 2026-11 |
| `--proc-map-timeout` default | 500 ms | perf-record(1), as of 2026-11 |
| `perf bench -r` default | 10 | perf-bench(1), as of 2026-11 |
| 99 Hz versus 100 Hz | 99 avoids lockstep with periodic activity | brendangregg.com/perf.html |
| fold of the lab fixture | 33000000 total cycles across 5 stacks, 3000000 of them in a stack with a frame repeated three times | produced by `fold-stacks.sh` on `fixtures/script-fp.txt` (lab test) |

The kernel values are from the Linux master sources fetched on 2026-11-28; a distribution kernel can differ in the defaults it ships (for example a distribution may set a different paranoid default through a patch, which I did not verify).
I give no overhead percentage for any sampling rate, because I did not measure one and the primary sources quote none.

## Portability

`perf` itself exists only on Linux.
The lab scripts are POSIX `sh` plus `awk`, `sort`, `sed`, `head`, `cat`, and `id`, and `perf.bats` runs them under the shell named by `LAB_SHELL`.
Cells marked "asserted" are checked by `perf.bats`, which passed all 31 tests on the macOS host with `sh` (bash 3.2 in POSIX mode), the host one-true-awk 20200816, and Homebrew gawk.
The shell matrix has not run this lab yet (lab checks paused, as of 2026-11), so a cell marked "expected" rests on the scripts using only POSIX constructs and on the shell behavior the matrix has measured for other labs, not on a run of these tests.

| Environment | `perf` commands | Lab scripts (`fold-stacks.sh` and friends) | Source or proof |
|---|---|---|---|
| Linux, bare metal or VM with a PMU | work within the permission gate | work | perf_event_open(2) |
| Linux container | `perf_event_open` is allowed by Docker's default seccomp profile only when the container holds `CAP_PERFMON` or `CAP_SYS_ADMIN` | work | moby `default.json` |
| Linux VM without a virtual PMU | hardware events can print `<not supported>`; the `cpu-clock` software event is the fallback Gregg gives | work | stat-display.c strings; brendangregg.com/perf.html |
| macOS | no `perf_event_open` exists to call; `sample`, `xctrace`, and `spindump` are present on the build host (see [[macOS-Diagnostics]]) | work on a copied `perf script` file; asserted on the macOS host | `which` on the build host; `perf.bats` |
| POSIX `sh` | not applicable | the scripts use `getopts` (POSIX.1-2024 XCU `getopts`), `${v:+word}` (XCU 2.6.2), `case` with a `*)` arm (XCU 2.9.4.3), and `awk -F` and `-v` (XCU `awk`) | POSIX.1-2024 |
| macOS `bash` 3.2 (`sh`), current `bash` | the man-page `--control` example uses the bash-only `exec {fd}<>fifo` form | run unchanged; asserted for bash 3.2 here | perf-record(1) example; `perf.bats` |
| `zsh` native | not applicable | expected (not yet run in the matrix); native `zsh` does not field split unquoted parameters, which is harmless because ShellCheck finds no unquoted expansion in the lab scripts and `perf-wrap.sh` spells its optional flags out in a separate `exec` branch | shell matrix measurement; ShellCheck |
| `zsh --emulate sh`, `dash`, `ksh93`, `mksh`, `yash`, BusyBox `ash` | not applicable | expected (not yet run in the matrix); the scripts use no bashism and ShellCheck in `sh` mode is clean | ShellCheck `-s sh` |
| `posh` | not applicable | expected (not yet run in the matrix); `posh` inherits `IFS` from the environment, which would matter only for an unquoted expansion, and the scripts have none | shell matrix measurement; ShellCheck |
| exit status of a signal-killed child | `128 + N` in most shells, `256 + N` in `ksh93`, `384 + N` in `yash` | the scripts never compare a signal status | shell matrix measurement |
| `awk`: gawk, mawk, one-true-awk, BusyBox | not applicable | `fold-stacks.sh` and `stat-csv.sh` give the same output under every awk the harness finds: asserted for one-true-awk 20200816 and gawk on the macOS host, expected for mawk and BusyBox awk (not yet run in the matrix); a single-character `-F` is a literal separator, so `;` and `\|` work | POSIX XCU `awk` field splitting; `perf.bats` |
| `sort`, `head`: GNU, BSD and macOS, BusyBox, uutils | not applicable | `leaf-share.sh` uses only `sort -t CHAR -k` and `head -n`, which POSIX specifies; asserted with macOS `sort`, expected elsewhere | POSIX.1-2024 XCU `sort`; `perf.bats` |

## Worked example

The lab is [lab](../labs/20-perf-from-the-shell/).
It contains a `perf script` fixture written in the format `stackcollapse-perf.pl` documents (hand-written, not captured from a machine, because the build host is macOS and has no `perf`), `perf stat -x,` fixtures written to the layout in `stat-display.c`, and six scripts: `fold-stacks.sh`, `leaf-share.sh`, `diff-folded.sh`, `stat-csv.sh`, `perf-gate.sh`, and `perf-wrap.sh`.

The incident procedure it supports is: gate, wrap, fold, rank, diff.

```sh
# 1. Can this caller do what the plan needs? (reads kernel.perf_event_paranoid)
perf-gate.sh profile-kernel

# 2. Record 30 s at 99 Hz with frame-pointer stacks, refusing silent throttling
perf-wrap.sh -o perf.data -- sleep 30          # add -F, -g dwarf, and the target command as needed

# 3. Fold the text view into stacks, rank by self time, then diff against yesterday
perf script -i perf.data | fold-stacks.sh > today.folded
leaf-share.sh -n 10 today.folded
diff-folded.sh -n yesterday.folded today.folded
```

This is the heart of `fold-stacks.sh`, a simplified excerpt (option parsing, the awk prologue, and the final `sort` are omitted):

```awk
/^[^ \t]/ {                                   # sample header: comm pid/tid [cpu] time: period event:
  flush()
  for (i = 2; i <= NF; i++) if ($i ~ /^[0-9]+\.[0-9]+:$/) { t = i; break }
  p = t - 1; if ($p ~ /^\[[0-9]+\]$/) p--     # skip the optional [cpu]
  ev = $NF; sub(/:$/, "", ev)
  if (want == "") want = ev                   # first event seen wins, as in stackcollapse-perf.pl
  if (ev != want) { skip = 1; insample = 1; next }
  period = (NF - t >= 2 && $(NF - 1) ~ /^[0-9]+$/) ? $(NF - 1) + 0 : 1
  ...
}
{                                             # frame line, leaf first: pc symbol+0xoff (dso)
  ...
  sub(/\+0x[0-9a-f]+$/, "", sym)              # strip the offset
  if (sym == "[unknown]" && mod != "[unknown]") { b = mod; sub(/.*\//, "", b); sym = "[" b "]" }
  stack = (stack == "") ? sym : sym ";" stack # prepend: output is root-first
}
```

Output the lab asserts for `fold-stacks.sh fixtures/script-fp.txt` (captured on the macOS host with its one-true-awk, and asserted for every awk the harness finds):

```
V8_WorkerThread;net/http.(*Client).Do;[unknown];[libfoo.so];parse 4000000
app;main;fib;fib;fib 3000000
app;main;hash_block 5000000
app;main;write_all;__libc_write;_raw_spin_lock;native_queued_spin_lock_slowpath 20000000
swapper 1000000
```

The fixture also holds an `instructions` sample with period 3 on `hash_block`; the first-event rule drops it, so `hash_block` stays at 5000000, and `-e instructions` selects it instead.
The `V8 WorkerThread` comm becomes `V8_WorkerThread`, the Go method name keeps its parentheses, and `parse(int, int)+0x10` becomes `parse`.

Ranking by self time on `fixtures/folded-before.txt`, and then diffing it against `fixtures/folded-after.txt` with normalization, as asserted by `perf.bats`:

```
$ leaf-share.sh fixtures/folded-before.txt        # COUNT, PERCENT, FRAME (tab separated)
20000000	80.0	native_queued_spin_lock_slowpath
5000000	20.0	hash_block

$ diff-folded.sh -n fixtures/folded-before.txt fixtures/folded-after.txt
app;main;compress 0 5000000
app;main;hash_block 4000000 5000000
app;main;write_all;__libc_write;_raw_spin_lock;native_queued_spin_lock_slowpath 16000000 10000000
```

`leaf-share.sh -i` ranks inclusively and credits a frame once per stack, so the three-deep recursive `fib` stack counts 3000000 of 33000000 samples (9.1 percent), not 27.3 percent; the test `leaf-share -i counts a recursive frame once per stack` fails if recursion were double counted.

`stat-csv.sh` on the multiplexed fixture, with exit status 1 because two events were not usable:

```
$ stat-csv.sh fixtures/stat-mux.csv
-	cycles	8800000	40.00	scaled
-	instructions	9680000	40.00	scaled
-	cache-misses	<not counted>	0.00	not-counted
-	branch-misses	<not supported>	100.00	not-supported
-	ipc	1.10	-	from-scaled
```

`perf-gate.sh` and `perf-wrap.sh -n` for an unprivileged caller at paranoid 2:

```
$ perf-gate.sh -f paranoid_file profile-kernel; echo $?
scope=profile-kernel paranoid=2 cap=no verdict=deny errno=EACCES max_paranoid=1
1

$ PERF_WRAP_EUID=1000 perf-wrap.sh -n -- ./app --port 8080
perf record -F 99 --call-graph fp --strict-freq -o perf.data --all-user --user-callchains -- ./app --port 8080
```

`--all-user` is the documented option that "configure[s] all used events to run in user space" and `--user-callchains` the one that sets `perf_event_attr.exclude_callchain_kernel` to 1 (perf-record(1)), so an unprivileged recording at paranoid 2 requests neither the kernel samples nor, on Linux 7.3 and later, the kernel call chains that `perf_allow_kernel()` would refuse.
`perf-wrap.sh` was tested with a stub `perf` that records its argv, which proves that command words with spaces or empty arguments survive the `--` and that perf's exit status passes through `exec`.

## Pitfalls

> [!warning] EACCES from a plain `perf record`
> Trigger: an unprivileged user runs `perf record -a` on any kernel, or `perf record -g` on Linux 7.3 or later, while `kernel.perf_event_paranoid` is 2.
> Symptom: `perf_event_open` fails with `EACCES` (CPU-wide events need `perf_allow_cpu`, kernel call chains need `perf_allow_kernel`, and perf_event_open(2) lists "monitoring all processes on a given CPU" and "not setting exclude_kernel" among the usual causes); a plain `perf record` without `-g` does not fail, because the tool retries it as a `:u` event, so the trap there is a silently user-only profile.
> Fix: record the target's user space only with `--all-user --user-callchains`, or grant `CAP_PERFMON` to the binary (`setcap cap_perfmon,cap_sys_ptrace,cap_syslog=ep`, per perf-security), or lower the sysctl for the incident and restore it; do not default to `sudo` for the whole session.

> [!warning] Bogus or one-frame stacks
> Trigger: profiling a binary built with `-fomit-frame-pointer` using `-g` (the frame-pointer method).
> Symptom: call graphs end after one or two frames, or show unrelated parents; perf-record(1) says the `fp` method "will produce bogus call graphs" for such binaries.
> Fix: rebuild with `-fno-omit-frame-pointer`, use `--call-graph dwarf,N` (watch the 8192-byte default per sample and the report-time cost), or `lbr` on Intel when stacks are short.
> Check one sample with `perf script` before trusting a flame graph.

> [!warning] Sampling in lockstep at 100 Hz
> Trigger: `-F 100` against a service with a 10 ms timer, a cron tick, or a periodic GC.
> Symptom: the profile attributes time to whatever runs at the sampling instants every period.
> Fix: use `-F 99` (or 997 for short bursts) as Gregg recommends; the lab's wrapper defaults to 99 and refuses a rate above the sysctl limit rather than letting `perf` quietly lower it.

> [!warning] A multiplexed count taken as a measurement
> Trigger: `perf stat -e` with more events than the PMU has counters, on a long run.
> Symptom: the percentage-running field (fifth CSV column; the bracketed percentage in text mode) is below 100 and the value is an extrapolation of a slice of the run; an IPC computed from two such values can be wrong in either direction.
> Fix: ask for fewer events per run, run the events in one group so they run together, use `--metric-no-group` consciously (perf-stat(1) explains the trade), and let `stat-csv.sh` mark `scaled` and `from-scaled` rows.

> [!warning] The rate you asked for is not the rate you got
> Trigger: `-F 20000` on a busy host, or a high rate that makes sampling interrupts expensive.
> Symptom: the tool prints "Maximum frequency rate (...) exceeded, throttling", or the kernel log shows `perf: interrupt took too long (...), lowering kernel.perf_event_max_sample_rate to ...` and the sysctl stays lowered for later runs.
> Fix: pass `--strict-freq` so a limit is an error, read `kernel.perf_event_max_sample_rate` first, and check `dmesg` after a heavy session; restore the sysctl deliberately if it was lowered (the source of the message is `perf_sample_event_took()` in core.c).

> [!warning] stdin is a FIFO, so perf reads the wrong file
> Trigger: a cron job, CI step, or `ssh host 'perf report ...'` where standard input is a pipe or FIFO.
> Symptom: `perf report` or `perf script` parses standard input instead of `perf.data` and fails with a format error, or reads nothing (perf-report(1) and perf-script(1): default input is `perf.data` "unless stdin is a fifo").
> Fix: always pass `-i perf.data` explicitly in scripts, or `-i -` when you really mean a pipe from `perf record -o -`.

> [!warning] Profile recorded as root, report refused as a user
> Trigger: `sudo perf record`, then `perf report` or `perf script` as the logged-in user.
> Symptom: perf refuses a file it does not own (the `-f, --force` option exists to skip "ownership validation").
> Fix: `chown` the file to the analyst, or record with the least-privilege capability grant so the file is created by the right user in the first place; use `--force` only on a file you trust, because `perf.data` is parsed by a large C program.

> [!warning] A container that cannot perf
> Trigger: running `perf` inside a container started with the default seccomp profile.
> Symptom: `perf_event_open` returns `EPERM`; the default profile in moby/profiles allows `perf_event_open` only when the container holds `CAP_PERFMON` or `CAP_SYS_ADMIN`.
> Fix: profile from the host and select the container's cgroup with `-a -G` (perf-stat(1) documents that `-G` "is available only in per-cpu mode"; perf-record(1) shares the option), or grant `CAP_PERFMON` to the container deliberately; do not grant `CAP_SYS_ADMIN` for a profiling convenience.

> [!warning] Unrunnable counters in a VM
> Trigger: `perf stat -e cycles,instructions` on a cloud VM without a virtual PMU.
> Symptom: `<not supported>` for hardware events, and a Gregg warning that many hardware events "may not be available from within a virtualized environment".
> Fix: fall back to the software `cpu-clock` event (`perf record -F 99 -e cpu-clock -ag -- sleep 10`, from Gregg's one-liners) and say in the report that no hardware counter evidence exists.

> [!warning] Killing a wrapped job and reading its status
> Trigger: a runbook does `[ $? -eq 130 ]` after interrupting a profiling step.
> Symptom: the check passes in `bash` and fails in `ksh93` and `yash`, whose statuses for a signal-killed child are `256 + N` and `384 + N` (shell matrix measurement).
> Fix: test the outcome (the profile file exists and is non-empty) instead of a signal number, and see [[Runbooks-as-Tested-Scripts]].

## Security and robustness

- `perf_event_paranoid` is a security control, not a performance tunable: the kernel document calls -1 "allow use of (almost) all events by all users", and lower values expose kernel addresses, other users' activity, and raw tracepoint payloads.
  Treat lowering it as a temporary, logged change with a restore step.
- Prefer capabilities to root: `CAP_PERFMON` is the least-privilege grant, and perf_event_open(2) contrasts it with "the much more powerful `CAP_SYS_ADMIN`"; `CAP_SYS_PTRACE` was additionally needed before Linux 5.9, and `CAP_SYSLOG` is what permits reading kernel addresses (perf-security).
- `perf.data` is sensitive.
  It holds command lines, file paths of loaded objects, per-sample register and (for `dwarf`) stack contents that can include secrets; keep it mode 0600 in a private directory, delete it after analysis, and do not attach it to a ticket.
- `perf trace` output includes syscall arguments such as file names and buffers; scrub before sharing.
- A profile is untrusted input to `perf report`, `perf script`, and `perf diff`.
  Do not open a `perf.data` from another machine as root, and prefer the text from `perf script` (then `fold-stacks.sh`) as the portable exchange format.
- The lab scripts never `eval` or pass a captured string to a shell: `perf-wrap.sh` `exec`s `perf` with `--` and `"$@"`, so a command word beginning with `-` or containing spaces or glob characters stays one argument.
  Its optional `--all-user --user-callchains` flags are literal words in a separate `exec` branch, not built from input.
- A script that writes FIFOs for `--control` must create them in a directory from `mktemp -d` (mode 0700), not a fixed name under `/tmp` as the man-page example does, to avoid a pre-created FIFO or symlink owned by someone else.
- Bound every unattended session: a time limit (`-- sleep N`), a size limit (`--max-size`), and a file count when rotating (`--switch-max-files`); an unbounded `perf record -a` fills a disk.
- Sampling is an interrupt on every CPU; a high rate on a production host can itself cause the latency you are chasing, and the kernel will clamp it (see the throttling pitfall).

## The principal's view

The decision is not "perf or not", it is which question the evidence can answer at what risk.
For "why is the CPU busy" the order is: `perf stat` for IPC and cache behavior at near-zero cost, then 99 Hz stack sampling for a bounded window, then a differential against a known-good profile, and only then heavier machinery (DWARF unwinding, tracepoints, `perf trace`, `perf probe`) with an explicit exit criterion.
For "why is it slow while the CPU is idle" `perf` on-CPU sampling is the wrong instrument, and the answer lies in blocking: use `perf sched timehist`, `perf record --off-cpu`, or the eBPF tools in [[bpftrace-One-Liners]], and see [[strace-for-Incidents]] for the syscall-level view.

The organizational trade-off is that stack quality is a build-time property.
Teams that compile with frame pointers and keep symbols reachable get cheap, always-available profiles; teams that do not pay in DWARF overhead, bogus graphs, and slower incidents.
Making frame pointers the default (Fedora's proposed change is the public precedent) is a platform decision that costs a small amount of code quality in every binary and buys every future incident; I give no overhead figure because the cited sources do not measure one.
The second trade-off is privilege: a fleet that has `CAP_PERFMON` provisioned through a signed `perf` binary or an on-call role is safer and faster than one that tells responders to `sudo` or set the sysctl to -1.

Use a different tool when:

- the target is a managed runtime and the question is at the language level (use its own profiler with `perf` for the native side);
- you need continuous, always-on profiling (adopt a continuous profiler, built on the same syscall, rather than ad hoc shell sessions);
- you need event-level logic or filtering in the kernel (use eBPF, see [[bpftrace-One-Liners]]);
- the host is macOS, where the instruments are `sample`, `xctrace`, and `spindump`, covered in [[macOS-Diagnostics]];
- a latency-critical thread is pinned and isolated, where profiling perturbs it: coordinate with [[CPU-Affinity-and-chrt]] and [[isolcpus-and-IRQ-Affinity]] and profile a replica or use hardware counters only.

The broader theory of what to measure first and what a flame graph can and cannot show is in [[12-Performance-Engineering/02-Profiling/profiling_guide|Profiling guide]].

## Interview questions

> [!question] L5: What is the difference between `perf stat` and `perf record`?
>
> > [!success]- Answer
> > `perf stat` opens counting events and reads one aggregate value per event with `read(2)`, so its cost is almost independent of how busy the code is.
> > `perf record` opens sampling events that overflow at a frequency or period and write records into an `mmap` ring buffer that it saves to `perf.data`.
> > Use `stat` to ask "how much" (instructions, cache misses, IPC) and `record` to ask "where".
> >
> > Follow-up: Why is `perf stat` safe to run in production in a way a high-rate `perf record -a` is not?

> [!question] L5: Why is the usual sampling rate 99 Hz and not 100 Hz?
>
> > [!success]- Answer
> > A sampling clock that matches a periodic activity (a 10 ms timer, a scheduler tick) samples the same phase every time and skews the profile.
> > 99 is close enough to 100 to be cheap and far enough that it drifts against such periods.
> > Gregg suggests 997 Hz when you need finer resolution of short bursts, at higher overhead.
> >
> > Follow-up: What does the kernel do if you ask for a frequency above `kernel.perf_event_max_sample_rate`, and what flag makes the tool fail instead?

> [!question] L6: An unprivileged engineer runs `perf record -a -g -- sleep 10` and gets a permission error; which checks fired, and what are two ways forward?
>
> > [!success]- Answer
> > With `kernel.perf_event_paranoid` at its default of 2, kernel samples trip `perf_allow_kernel()` (denied above 1); the tool then retries the event as `:u`, but on Linux 7.3 and later the kernel call chains `-g` still requests trip the same check, and on every kernel the CPU-wide target trips `perf_allow_cpu()` (denied above 0) from `find_get_context()`; all return `EACCES` unless the caller has `CAP_PERFMON`.
> > One way forward is to profile only the target's user space: `perf record -g --all-user --user-callchains -p PID -- sleep 10`, which asks for no kernel samples or kernel call chains and attaches to a process rather than a CPU.
> > The other is to give the `perf` binary `cap_perfmon,cap_sys_ptrace,cap_syslog=ep`, which keeps the sysctl at 2 for everyone else.
> > Lowering the sysctl for the whole host is the weakest option.
> >
> > Follow-up: Which kernel function guards raw tracepoint access, and what errno does it return?

> [!question] L6: Predict the output and exit status.
>
> ```sh
> printf '2\n' > p
> perf-gate.sh -f p system-wide; echo "status=$?"
> perf-gate.sh -f p -c system-wide; echo "status=$?"
> printf '0\n' > p
> perf-gate.sh -f p system-wide; echo "status=$?"
> ```
>
> > [!success]- Answer
> > The first call prints `scope=system-wide paranoid=2 cap=no verdict=deny errno=EACCES max_paranoid=0` and `status=1`, because CPU-wide events are denied above paranoid 0.
> > The second, with `-c` modelling `CAP_PERFMON`, prints `scope=system-wide paranoid=2 cap=yes verdict=allow` and `status=0`.
> > The third prints `scope=system-wide paranoid=0 cap=no verdict=allow` and `status=0`.
> > Note that `system-wide` is allowed at 0 but `tracepoint` is not, which needs -1.
> >
> > Follow-up: Which scope is still denied at paranoid 0 and what errno does it give?

> [!question] L6: `perf stat -x, -e cycles,instructions,cache-misses -- ./job` prints `8800000,,cycles,5000000,40.00,,`; what does the 40.00 mean and how should the number be used?
>
> > [!success]- Answer
> > The fifth field is `100 * time_running / time_enabled`, so the event was on a hardware counter for 40 percent of the time it was enabled and the printed value is the tool's extrapolation of that slice.
> > It is an estimate, and a ratio such as IPC from two events that were scaled independently is weaker than one from a group that ran together.
> > Reduce the number of events, group the ones you will divide, or accept the estimate and label it, as `stat-csv.sh` does with `scaled` and `from-scaled`.
> >
> > Follow-up: What strings appear instead of a number when an event could not be counted, and how do they differ?

> [!question] L6: Debug this script, which should give a ranked CPU profile of a running service but prints stale data or errors.
>
> ```sh
> perf record -F 100 -g -p "$pid" | perf script | stackcollapse-perf.pl | sort -nr
> ```
>
> > [!success]- Answer
> > `perf record` writes `perf.data` rather than standard output, so the pipe carries nothing useful, and `perf script` then reads `perf.data` from an earlier run, or reads standard input because stdin is a FIFO, depending on context.
> > It has no bound (`-p` without a trailing command records until interrupted) and uses 100 Hz, which can alias with periodic work.
> > `sort -nr` on folded lines compares the leading stack text, which is not a number, so it does not rank by the trailing count.
> > A fixed version is `perf record -F 99 -g -o perf.data -p "$pid" -- sleep 30` followed by `perf script -i perf.data | fold-stacks.sh > out.folded` and `leaf-share.sh out.folded`, each step with its own explicit input.
> >
> > Follow-up: How would you stream the data without an intermediate file?

> [!question] L7+: Design the capture step of an incident runbook that profiles a latency spike on production hosts without making things worse.
>
> > [!success]- Answer
> > Gate first: read `kernel.perf_event_paranoid` and the sample-rate sysctl, fail fast with a clear message if `perf_event_open` is unsupported, and choose `--all-user --user-callchains` when the caller is not privileged.
> > Record for a fixed window (`-- sleep N`), at 99 Hz with `--strict-freq`, into a private 0700 directory, with `--max-size` as a backstop, and keep the file mode private.
> > For a spike that is rare, use `--overwrite` with `--switch-output` so a flight recorder is saved when a signal arrives, instead of recording continuously.
> > Convert to text on the analyst's machine (`perf script`, then fold), diff against a baseline folded profile with `-n`, and record the sysctls, kernel version, and perf version next to the data.
> > Check `dmesg` for the "interrupt took too long" throttle message afterwards and restore any sysctl you changed.
> >
> > Follow-up: What evidence would tell you the service was off-CPU and this on-CPU profile is the wrong instrument?

> [!question] L7+: A flame graph of a Go and C++ service shows 40 percent of samples in `[unknown]`; what are the causes, and in what order do you investigate?
>
> > [!success]- Answer
> > Missing symbols (stripped binaries or no build-id match on the analysis host), a JIT or interpreter without a `/tmp/perf-PID.map` file, unwinding that failed because of omitted frame pointers, or samples taken in libraries the host cannot see.
> > Check a raw `perf script` sample first to see whether the leaf address resolves and whether the chain is truncated, then compare the binary build-id with the cache, then test `--call-graph dwarf` on a short window to see if the shape changes.
> > Fix at the build: frame pointers on, symbols retained or shipped separately, and a JIT map enabled.
> > The fold step already renders an unresolved frame as `[module]` when the module is known and `[unknown]` otherwise, which makes the two cases separable.
> >
> > Follow-up: Why does `fold-stacks.sh` strip `+0x` offsets, and what does that do to inlined or large functions?

> [!question] L7+: Why is a differential profile better evidence than a single flame graph for a regression, and what must you normalize?
>
> > [!success]- Answer
> > A single profile shows where time goes, not what changed; the regression is the difference.
> > Runs of different length have different totals, so counts must be scaled to the same total before they are compared (the `-n` option of `diff-folded.sh`), or percentages compared instead.
> > The same event, frequency, and call-graph method must be used on both sides, and symbol names rather than addresses must be the join key because the two binaries differ, which is how `perf diff` works.
> > The result is still sampling-noisy, so repeat each side and compare only large shifts.
> >
> > Follow-up: What does `perf diff -c ratio` print compared with the default `delta-abs`?

## Related

Prerequisites: [[strace-for-Incidents]]

Next: [[bpftrace-One-Liners]]

See also: [[12-Performance-Engineering/02-Profiling/profiling_guide|Profiling guide]], [[Sixty-Second-Linux-Analysis]], [[top-and-Load-Average]], [[vmstat-iostat-and-mpstat]], [[macOS-Diagnostics]], [[CPU-Affinity-and-chrt]], [[isolcpus-and-IRQ-Affinity]], [[Runbooks-as-Tested-Scripts]]

Across the vault: [[Linux-perf-in-Depth-and-perf-c2c]], [[Flame-Graphs-Differential-Flame-Graphs-and-Visualizations]].

## Further reading

- perf_event_open(2) (https://man7.org/linux/man-pages/man2/perf_event_open.2.html): the authoritative description of targets, groups, read formats, the ring buffer, sysctls, and error codes.
- perf-record(1), perf-stat(1), perf-report(1), perf-script(1) on man7.org: the option reference, including `--control`, `--strict-freq`, `--all-user`, `--call-graph`, and the `-i` default rule.
- perf-security in the kernel documentation (https://docs.kernel.org/admin-guide/perf-security.html): the `CAP_PERFMON` model and the `setcap` recipe.
- kernel/events/core.c in the Linux tree: `perf_allow_kernel`, `perf_allow_cpu`, `perf_allow_tracepoint`, and `perf_sample_event_took` are short and explain every `EACCES` and every lowered rate.
- tools/perf/util/stat-display.c in the Linux tree: the real CSV column layout and the `<not counted>` strings.
- Brendan Gregg, Linux perf Examples (https://www.brendangregg.com/perf.html): one-liners, the 99 Hz rationale, frame pointer and JIT guidance.
- Brendan Gregg, Off-CPU Analysis (https://www.brendangregg.com/offcpuanalysis.html): why on-CPU sampling misses blocked time.
- FlameGraph `stackcollapse-perf.pl`: the fold algorithm the lab reimplements.
- Fedora Changes/fno-omit-frame-pointer (https://fedoraproject.org/wiki/Changes/fno-omit-frame-pointer): the public rationale for platform-wide frame pointers.
- POSIX.1-2024 XCU `getopts`, `awk`, `sort`, and 2.6.2 Parameter Expansion: the shell and utility behavior the lab scripts depend on.
