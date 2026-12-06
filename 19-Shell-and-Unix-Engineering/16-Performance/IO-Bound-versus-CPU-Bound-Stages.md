---
type: concept
track: [sde, distinguished, low-latency]
level:
status: solid
last_reviewed:
sources:
  - "https://pubs.opengroup.org/onlinepubs/9799919799/utilities/V3_chap02.html"
  - "https://pubs.opengroup.org/onlinepubs/9799919799/utilities/time.html"
  - "https://pubs.opengroup.org/onlinepubs/9799919799/utilities/xargs.html"
  - "https://pubs.opengroup.org/onlinepubs/9799919799/functions/write.html"
  - "https://pubs.opengroup.org/onlinepubs/9799919799/functions/getrusage.html"
  - "https://man7.org/linux/man-pages/man7/pipe.7.html"
  - "https://man7.org/linux/man-pages/man2/getrusage.2.html"
  - "https://man7.org/linux/man-pages/man1/time.1.html"
  - "https://man7.org/linux/man-pages/man5/proc_pid_stat.5.html"
  - "https://man7.org/linux/man-pages/man1/pidstat.1.html"
  - "https://man7.org/linux/man-pages/man1/xargs.1.html"
  - "https://raw.githubusercontent.com/torvalds/linux/master/fs/pipe.c"
  - "https://raw.githubusercontent.com/torvalds/linux/master/include/linux/pipe_fs_i.h"
  - "https://ftp.gnu.org/gnu/bash/bash-5.3.tar.gz"
  - "https://git.kernel.org/pub/scm/utils/dash/dash.git/plain/src/eval.c"
  - "https://raw.githubusercontent.com/coreutils/coreutils/master/src/sort.c"
  - "https://raw.githubusercontent.com/coreutils/coreutils/master/src/nproc.c"
  - "https://raw.githubusercontent.com/mirror/busybox/master/coreutils/nproc.c"
  - "https://raw.githubusercontent.com/mirror/busybox/master/shell/ash.c"
  - "https://raw.githubusercontent.com/MirBSD/mksh/master/exec.c"
  - "https://raw.githubusercontent.com/magicant/yash/trunk/exec.c"
  - "https://sources.debian.org/data/main/p/posh/0.14.1/exec.c"
  - "https://raw.githubusercontent.com/mirror/busybox/master/findutils/xargs.c"
  - "https://raw.githubusercontent.com/ksh93/ksh/dev/src/cmd/ksh93/sh/parse.c"
  - "https://zsh.sourceforge.io/Doc/Release/Shell-Grammar.html"
  - "https://manpages.debian.org/bookworm/posh/posh.1.en.html"
  - "https://man.freebsd.org/cgi/man.cgi?query=time&sektion=1"
  - "https://developer.apple.com/library/archive/documentation/System/Conceptual/ManPages_iPhoneOS/man2/getrusage.2.html"
  - "https://www.brendangregg.com/usemethod.html"
  - "https://raw.githubusercontent.com/coreutils/gnulib/master/lib/nproc.c"
  - "https://raw.githubusercontent.com/coreutils/coreutils/master/NEWS"
  - "https://raw.githubusercontent.com/mirror/busybox/master/miscutils/time.c"
  - "https://man.freebsd.org/cgi/man.cgi?query=sort&sektion=1"
  - "https://mirrors.kernel.org/gnu/bash/bash-5.3.tar.gz"
---

# I/O-Bound versus CPU-Bound Stages

> [!summary] Claim
> A pipeline runs at the speed of its slowest stage, so you must first classify that stage as CPU-bound (it uses nearly one core's worth of CPU time per second of wall time) or waiting (it uses almost no CPU while wall time passes), because the two fixes are opposite: fewer cycles or more cores, versus fewer bytes or more concurrency.

Part of [Performance of Shell Programs](README.md) in [Shell and Unix Engineering](../README.md).

## TL;DR

- Mechanism: the shell starts every stage at once and joins them with pipes of finite capacity, so a full pipe blocks its writer in `write(2)`, an empty pipe blocks its reader in `read(2)`, and steady-state throughput equals the rate of the slowest stage.
- Rule: compute `busy = (user + sys CPU) / wall` per stage; a stage near 1.0 is CPU-bound (cut work or add cores), and a pipeline in which no stage is busy is waiting on a disk, a network, a lock, or a timer (cut bytes and round trips, or add concurrency).
- Trap: a stage with low CPU is usually blocked on a slow neighbour, not the problem itself, and `time` on a pipeline is unspecified by POSIX, so `time cmd1 | cmd2` times only `cmd1` in dash on macOS (measured here) but the whole pipeline in bash.
- Portability: `&`, `wait`, pipelines, and `time -p` with its `real/user/sys` format are POSIX; `xargs -P`, `nproc`, GNU `time -v`, BSD `time -l`, `sort --parallel`, and the `time` reserved word are not, zsh and mksh reject `time -p`, and ksh93 hands `time -p` to an external `time` (measured in the shell matrix).
- When not to use it: do not parallelise a stage that is waiting on the same disk or server as its siblings, and do not tune pipes when the whole job takes less than a few process-creation times (see [[Shell-Cost-Model]]) or when one unparallelisable stage dominates (see [[When-to-Stop-Writing-Shell]]).

## Mental model

```mermaid
flowchart LR
  SRC[("Source<br/>disk or network")] -->|"read(2)"| A["Stage A<br/>cheap<br/>state: sleeping in write(2)"]
  A -->|"pipe, 64 KiB on Linux<br/>FULL"| B["Stage B<br/>CPU-bound<br/>state: running, 100% of a core"]
  B -->|"pipe<br/>EMPTY"| C["Stage C<br/>cheap<br/>state: sleeping in read(2)"]
  C -->|"write(2)"| SNK[("Sink<br/>file or terminal")]
  B -. "backpressure: A cannot write until B reads" .-> A
  B -. "starvation: C cannot read until B writes" .-> C
```

Data flows left to right through pipes that hold a bounded amount.
Stage B is the bottleneck, so the pipe in front of it stays full and the pipe behind it stays empty.
The dotted arrows show what that does to the neighbours: A is held back by backpressure and spends its time asleep in `write(2)`, and C is starved and sleeps in `read(2)`.
Measured on CPU time, A and C look "idle" and B looks "busy", yet all three have the same wall time, which is why the per-stage busy fraction, not the wall time, identifies the bottleneck.
If B were waiting on a disk instead of computing, every stage would look idle, and the evidence would point outside the pipeline.

## How it works

### The shell creates the pipeline (POSIX.1-2024 XCU 2.9.2)

POSIX requires the shell to connect the standard output of each command to the standard input of the next "as if by creating a pipe" (POSIX.1-2024 XCU 2.9.2).
It says nothing about starting the stages one after another, and no shell does: each stage is a separate process created before any of them finishes.
In dash, `evalpipe()` loops over the command list, calls `pipe(pip)` for every stage but the last, calls `forkshell()` for every stage including the last, and the parent closes the descriptors it no longer needs and then calls `waitforjob()` (dash src/eval.c, `evalpipe`, fetched 2026-11-28).
Bash builds pipelines in `execute_pipeline()` and forks one child per stage there too (bash-5.3 execute_cmd.c, `execute_pipeline`, where the `lastpipe` exception also lives).

Two clauses of the standard matter for performance accounting.
First, the shell "shall wait for the last command specified in the pipeline to complete, and may also wait for all commands to complete" (POSIX.1-2024 XCU 2.9.2).
A shell that does not wait for the earlier stages never collects their resource usage, and `getrusage(RUSAGE_CHILDREN)` counts only children that "have terminated and been waited-for" (POSIX.1-2024 `getrusage`), so CPU time of an unwaited stage can vanish from a `time` report.
Second, "each command of a multi-command pipeline is in a subshell environment; as an extension, however, any or all commands in a pipeline may be executed in the current environment" (POSIX.1-2024 XCU 2.13).
Bash runs the last stage in the current shell only under `shopt -s lastpipe` with job control off (bash-5.3 execute_cmd.c, `execute_pipeline`: the `lastpipe_opt && job_control == 0` branch), native zsh and ksh93 do it by default, and dash never does.
Measured here once: `echo x | read v` leaves `v` unset in bash 3.2.57, bash 5.3.15, and dash, and set to `x` in zsh and ksh93u+ (2012-08-01).
Measured in the shell matrix: ksh93u+m 1.0.10 and zsh 5.9 on Linux also set `v`; bash 5.2, mksh, yash 2.58.1, posh 0.14.1, and BusyBox 1.37.0 ash leave it unset; and zsh 5.9 under `--emulate sh` (or `emulate sh`) leaves it unset too, so sh emulation does not keep native zsh's current-shell last stage.
This decides whether a CPU-heavy last stage runs inside the shell process (and so is visible as the shell's own CPU) or in a child.

### The pipe is a bounded queue with sleeping ends (pipe(7), fs/pipe.c)

A pipe is a kernel buffer.
"If a process attempts to read from an empty pipe, then read(2) will block until data is available.
If a process attempts to write to a full pipe (see below), then write(2) blocks until sufficient data has been read from the pipe to allow the write to complete" (Linux man-pages `pipe(7)`).
POSIX says the same for `write()` with `O_NONBLOCK` clear: it "shall block the calling thread until the data can be accepted" (POSIX.1-2024 `write`).
Blocking is not polling: the process leaves the run queue and consumes no CPU until the peer wakes it.

In the current Linux source, `anon_pipe_read()` sleeps with `wait_event_interruptible_exclusive(pipe->rd_wait, pipe_readable(pipe))` when the pipe is empty, and `anon_pipe_write()` sleeps with `wait_event_interruptible_exclusive(pipe->wr_wait, pipe_writable(pipe))` when it is full (torvalds/linux fs/pipe.c, fetched 2026-11-28; older kernels name these `pipe_read` and `pipe_write`).
The writer wakes a sleeping reader with `wake_up_interruptible_sync_poll(&pipe->rd_wait, ...)`, and a code comment states the intent: "we do a 'sync' wakeup, because we want the reader to start processing things asap" (fs/pipe.c, `anon_pipe_write`).
If no reader remains, `anon_pipe_write()` calls `send_sig(SIGPIPE, current, 0)` and returns `-EPIPE`.
That is the mechanism behind early exit: when `head` or `dd` quits, the producer's next write kills it, and a CPU-bound producer stops burning cycles on output nobody wants.

Capacity bounds how far a fast stage can run ahead.
Linux pipes hold 16 pages, 65,536 bytes with 4 KiB pages, since Linux 2.6.11, resizable with `F_SETPIPE_SZ` up to `/proc/sys/fs/pipe-max-size` (default 1 MiB for unprivileged users); once a user's pipes exceed `pipe-user-pages-soft` (default 16384 pages), new pipes shrink to 2 pages (one page before Linux 5.14) (Linux man-pages `pipe(7)`; `PIPE_DEF_BUFFERS` is 16 in include/linux/pipe_fs_i.h).
macOS pipes start at 16 KiB and grow to 64 KiB (65536 bytes measured in the shell matrix).
A buffer of this size absorbs rate jitter between stages and nothing more: it cannot raise steady-state throughput above the slowest stage, because in the long run every byte must pass through that stage.

### What the scheduler sees: running, runnable, sleeping

At any instant a stage process is running on a CPU, runnable but waiting for a CPU, or sleeping (in `read`, `write`, `nanosleep`, a page fault on a file, a lock).
CPU time (`ru_utime` plus `ru_stime`) accumulates only in the first state, so over an interval `cpu / wall` is the fraction of the interval the stage was running, and it is at most 1 for a single-threaded process.
`getrusage(2)` also reports `ru_nvcsw`, context switches resulting from "a process voluntarily giving up the processor before its time slice was completed (usually to await availability of a resource)", and `ru_nivcsw`, those caused by "a higher priority process becoming runnable or because the current process exceeded its time slice" (Linux man-pages `getrusage(2)`).
A blocked pipeline stage accumulates voluntary switches, a CPU-bound one accumulates involuntary switches.
The same counters appear per second in `pidstat -w` as `cswch/s` and `nvcswch/s` (Linux man-pages `pidstat(1)`).
Caveat measured here: on macOS 27.3 a one-second `sleep` reported `ru_nvcsw = 0` (a `cat` blocked one second on an empty pipe reported 1), although Apple's `getrusage(2)` page documents the field, so the lab logs the counters but does not assert on them.

Where the numbers come from matters for what they cover.
`times()` and `getrusage()` charge a process, and a parent sees its children's totals only after it has waited for them (POSIX.1-2024 `time`: user CPU is "the sum of the tms_utime and tms_cutime fields").
On Linux the same four counters sit in `/proc/PID/stat` as fields 14 to 17, `utime`, `stime`, `cutime`, `cstime` (Linux man-pages `proc_pid_stat(5)`), so a live process can be sampled without waiting for it to exit.
The user versus system split says little about the kind of work: in this lab a 300 ms spin on macOS 27.3 (M3 Pro) reported `user_us=85551` and `sys_us=216693` (about 72 percent system time; other runs differ by a few percent), because `clock_gettime(CLOCK_PROCESS_CPUTIME_ID)` is a system call there.
Classify on the sum.

### Measuring a stage and a pipeline

`time` is the standard tool and the least safe one for pipelines.
POSIX specifies `time [-p] utility [argument...]` as a utility that times "a simple command", writes `real`, `user`, and `sys` lines in the format `"real %f\nuser %f\nsys %f\n"` with `-p`, and declares the results unspecified when `time` is "(directly) part of a pipeline" or has redirections (POSIX.1-2024 XCU `time`).
The standard's own workarounds are `{ time a arg1 arg2; } | b` and `command time a >/dev/null`.
Shells that provide a `time` reserved word time a whole pipeline: bash's `time_command()` reads `gettimeofday()` and `getrusage(RUSAGE_SELF)` plus `getrusage(RUSAGE_CHILDREN)` before and after and prints user as the sum of the self and children deltas (bash-5.3 execute_cmd.c, `time_command`), zsh documents `time [ pipeline ]` reporting via `TIMEFMT` (zsh Shell-Grammar), and ksh93 parses it as a flagged pipeline (`TIMESYM` to `TTIME` in sh/parse.c).
Measured here once: `time -p /bin/sleep 1 | /bin/sleep 2` printed `real 2.00` in bash and `real 1.01` in dash, whose `time` resolved to `/usr/bin/time` and timed only the first stage.
The keyword does not always accept `-p`: ksh93u+ 2012 printed `real 1.00` for the same line because `time -p` is not the keyword there and runs the external `time` (with an empty `PATH` it fails with `time: not found`), while a bare `time /bin/sleep 1 | /bin/sleep 2` printed `real 0m2.00s`; ksh93u+m 1.0.10 behaves the same way, and mksh keeps the keyword but runs `-p` as the command name (measured in the shell matrix).

The reliable method is to wrap each stage and record its own wall and CPU time, which is what the lab's `iotool timed` does: `fork`, `execvp`, `wait4()` into a `struct rusage`, and one `write(2)` of a `key=value` line to an `O_APPEND` log so concurrent stages cannot interleave.
Then:

- `busy >= 0.80`: CPU-bound.
- `busy < 0.20`: blocked or waiting.
- In between: mixed.
- `sum(cpu) / pipeline wall` is the overlap; above 1 it proves the stages ran in parallel on several cores, and it can never exceed the number of cores the process may use.

The 0.80 and 0.20 cut-offs are the lab's choice, not a standard.
Brendan Gregg's USE method gives the vocabulary: for every resource check utilization ("the average time that the resource was busy servicing work"), saturation ("the degree to which the resource has extra work which it can't service, often queued"), and errors.
Here `busy` is CPU utilization per stage, a full pipe in front of a stage is saturation of that stage, and a `SIGPIPE` exit is an error (Gregg, "The USE Method").

### Throughput, latency, and the barrier stages

For a linear pipeline, steady-state throughput is the minimum over stages of each stage's rate, the same bound as the slowest-server rule in any tandem queue.
Wall time for a fixed input is roughly `max(stage CPU) + fill and drain`, not `sum(stage CPU)`, which is the whole benefit of a pipeline on a multi-core machine.
The lab shows both ends: two 800 ms CPU stages in series finished in 912 ms wall with 1609 ms of CPU, an overlap of 1.76, where running them one after the other would take about 1600 ms.

Some stages are barriers and break this.
`sort` cannot write its first line until it has read its last, so everything downstream sleeps until upstream reaches EOF, and the pipeline degrades to `sum` of the phases around the barrier.
`awk '...END{...}'` and `tac` behave the same way.
A barrier is an I/O-bound-looking stall that is really a CPU or disk phase upstream.

### Choosing the fix

If one stage is CPU-bound:

1. Remove work: a cheaper tool (a fixed-string `grep -F` instead of a regex, `mawk` or a compiled filter instead of an interpreted loop), the byte-wise locale (see [[LC_ALL-C-for-Speed]]), or one pass instead of a `while read` loop (see [[while-read-Loops-versus-Single-Pass-Tools]]).
2. Split the data across cores: independent inputs with `xargs -P`, GNU `parallel`, or `&` plus `wait`.
   POSIX `xargs` waits for each command before starting the next, and implementations "are encouraged to add an option enabling parallel invocation" (POSIX.1-2024 `xargs` rationale), so `-P` is an extension: GNU runs "up to max-procs processes at a time", and "chances are that only one exec will be done" without `-n` or `-L` (Linux man-pages `xargs(1)`); BusyBox builds `-P` only with `FEATURE_XARGS_SUPPORT_PARALLEL` and treats `-P0` as 100 (busybox findutils/xargs.c).
3. Use a tool that already parallelises one stage: GNU `sort` starts `min(number of processors, 8)` threads by default (coreutils src/sort.c, `DEFAULT_MAX_THREADS = 8` and `nthreads = MIN (np, DEFAULT_MAX_THREADS)`), and its own comment says a 64K-line input sorted about 10 percent faster with one thread than two on the author's hardware, so tiny inputs do not benefit.
4. Leave shell for the hot stage (see [[Shell-versus-Python-versus-Compiled-Benchmarks]]).

If no stage is busy:

1. Fewer bytes: filter and project as early as possible (`grep` before `sort`, `cut` before `sort`), and compare compression cost against transfer cost, because compressing turns an I/O-bound stage into a CPU-bound one.
2. Fewer round trips: batch requests, replace one process per item with one process per many items (see [[Fork-Avoidance]]).
3. More concurrency: sleeping stages cost no cores, so fan out beyond the core count when the wait is on a remote service that scales.
   The lab's eight one-second sleeps started with `&` finished in 1014 ms wall with 13 ms of CPU in total on a 12-core host, and would take the same wall time on one core.
4. Do not fan out when the wait is on one shared device: parallel readers of one spinning disk or one saturated link make the queue longer, not shorter.

Amdahl's law sets the ceiling for splitting.
If a fraction `p` of the CPU time can be spread over `n` cores, speedup is `1 / ((1 - p) + p / n)`.
With `p = 0.8` and `n = 8` that is `1 / (0.2 + 0.1) = 3.33`, and no core count exceeds `1 / 0.2 = 5`.

## Numbers and limits

Rows marked "lab" were produced by the lab on one host: Apple M3 Pro, 12 cores, macOS 27.3, `sh` is bash 3.2.57 in POSIX mode, one run (2026-11-28).
They show the shape of each effect, not a benchmark; absolute values change with hardware and load.

| Quantity | Value | Source |
|---|---|---|
| Linux pipe capacity (default) | 65,536 bytes (16 pages of 4096) | Linux man-pages `pipe(7)`, `PIPE_DEF_BUFFERS` 16 in include/linux/pipe_fs_i.h (as of 2026-11) |
| Linux pipe resize ceiling, unprivileged | `/proc/sys/fs/pipe-max-size`, default 1,048,576 | `pipe(7)` (as of 2026-11) |
| Linux per-user pipe memory before pipes shrink | `pipe-user-pages-soft`, default 16384 pages; new pipes then get 2 pages (1 page before Linux 5.14) | `pipe(7)` (as of 2026-11) |
| macOS pipe capacity | starts at 16 KiB, grows to 64 KiB (65536 bytes measured) | measured in the shell matrix (as of 2026-11) |
| `PIPE_BUF` | 4096 on Linux; POSIX minimum 512 | `pipe(7)`; POSIX.1-2024 `write` |
| GNU `sort` default threads | `min(processors, 8)` | coreutils src/sort.c, `DEFAULT_MAX_THREADS` (as of 2026-11) |
| GNU `sort` thread-worthwhile heuristic | 128 Ki lines (`SUBTHREAD_LINES_HEURISTIC`) | coreutils src/sort.c (as of 2026-11) |
| BusyBox `xargs -P0` | capped at 100 processes | busybox findutils/xargs.c (as of 2026-11) |
| Lab: CPU stage, 8 blocks x 100 ms spin | filter cpu 801 ms, wall 819 ms, busy 0.98; gen cpu 1 ms; sink cpu 2 ms | lab, `profile.sh cpu` |
| Lab: I/O stage, 8 blocks x 125 ms sleep | pipeline wall 1048 ms, total CPU 5 ms, no stage busy | lab, `profile.sh io` |
| Lab: backpressure on the producer | gen finished at 788 ms wall with 1 ms CPU, 260 ms before the consumer (512 KiB cannot fit in the pipe) | lab, `profile.sh io` |
| Lab: two 800 ms CPU stages in series | wall 912 ms, CPU 1609 ms, overlap 1.76 | lab, `profile.sh balanced` |
| Lab: 4 independent 500 ms CPU jobs | wall 516 ms, CPU 2008 ms, overlap 3.89 | lab, `profile.sh fanout-cpu 4` |
| Lab: 8 independent 1 s sleeps | wall 1014 ms, CPU 13 ms | lab, `profile.sh fanout-io 8` |
| Lab: endless producer, consumer reads one byte | producer exits 141 (`SIGPIPE`) after 2 ms | lab, `profile.sh early-exit` |
| Amdahl ceiling | speedup `1 / ((1 - p) + p / n)`; p = 0.8, n = 8 gives 3.33; limit 5 | arithmetic |

## Portability

Per-shell cells come from the cited source, from one run on the author's host (marked "here"), or from one run in the shell matrix's Debian 13 and Alpine 3.22 images (marked "matrix").
The lab's own assertions are shell-independent on purpose: the stage tool is C, so only `&`, `wait`, pipelines, and `case` run under the shell under test.

| Shell or tool | Pipeline stages | Last stage runs in current shell | `time` on a pipeline | Source |
|---|---|---|---|---|
| POSIX | each command in a subshell environment; extension allowed | unspecified | `time` utility times a simple command only; unspecified inside a pipeline | POSIX.1-2024 XCU 2.9.2, 2.13, `time` |
| dash 0.5.12 | `evalpipe` forks every stage | no (here: `v` unset) | no reserved word; resolves to `/usr/bin/time` and times the first stage only (here) | dash src/eval.c; man page lists only `times` |
| bash 3.2.57 | not source-checked (3.2 source not read) | no, no `lastpipe` (here) | reserved word, times the whole pipeline (here: `real 2.00` for `sleep 1 \| sleep 2`) | bash-5.3 execute_cmd.c `time_command` |
| bash 5.3 | one child per stage (source) | no by default; yes with `shopt -s lastpipe` and job control off | same as above | bash-5.3 execute_cmd.c `execute_pipeline` |
| zsh (native) | not source-checked | yes (here: `v` is `x`) | reserved word `time pipeline` using `TIMEFMT`; `time -p` fails: `command not found: -p` (here) | zsh Shell-Grammar; here |
| zsh `--emulate sh` | not source-checked | no (here, zsh 5.9: `v` unset under `--emulate sh` and `emulate sh`) | reserved word, one `TIMEFMT` line per pipeline process; `time -p` fails as in native zsh (here) | here |
| ksh93u+ 2012 (macOS `/bin/ksh`) | not source-checked | yes (here) | reserved word times the whole pipeline (`real 0m2.00s` for `sleep 1 \| sleep 2` here); `time -p` is not the keyword and runs the external `time`, which timed only the first stage (`real 1.00` here) | ksh93 sh/parse.c `TIMESYM`; here |
| ksh93u+m 1.0.10 | stages joined by sockets, not pipes | yes (matrix: `v` is `x`) | reserved word (`command -v time` prints `time`); `time -p` is not the keyword: `ksh93: time: not found` in the Debian image, which has no `/usr/bin/time` (matrix) | matrix; a writer whose reader left can fail with `ECONNRESET` instead of `EPIPE` (measured in the shell matrix) |
| mksh R59 | one child per stage, the last included (`exchild` for every stage in the `TPIPE` case) | no (matrix: `v` unset) | reserved word times the whole pipeline (`0m02.00s real`); `-p` is run as the command name (`-p: inaccessible or not found`) (matrix) | mksh exec.c; matrix |
| yash 2.58.1 | forks a child per command; the last command skips the fork only when the pipeline already runs in a subshell that exits afterwards (`short_circuit`) | no (matrix: `v` unset) | no reserved word; resolves to `/usr/bin/time` (the BusyBox applet on Alpine) and times the first stage only (`real 1.00`, matrix) | yash exec.c `exec_pipelines`; yash manual; matrix |
| posh 0.14.1 | one child per stage, the last included (`exchild` for every stage in the `TPIPE` case) | no (matrix: `v` unset) | no reserved word, although posh(1) documents `time [ -p ] [ pipeline ]`: `posh: time: not found` in the Debian image (matrix) | posh exec.c; posh(1) man page; matrix |
| BusyBox 1.37.0 ash | `evalpipe` calls `forkshell` for every stage, the last included | no (matrix: `v` unset) | no reserved word (`command -v time` is empty on Debian, `/usr/bin/time` on Alpine); Alpine's `/usr/bin/time` is the BusyBox applet and timed the first stage only (`real 1.00`, matrix) | busybox shell/ash.c, miscutils/time.c; matrix |

Utilities that this topic depends on:

| Facility | GNU | BSD and macOS | BusyBox | Source |
|---|---|---|---|---|
| `time -p` format `real/user/sys` | `/usr/bin/time -p`: `real %e`, `user %U`, `sys %S` | `time -p` POSIX layout; `-l` adds rusage including voluntary and involuntary context switches (macOS `/usr/bin/time -l` here); `-h` human-readable (macOS `/usr/bin/time -h` ran here) | `time` applet, `time [-vpa] [-o FILE]`; `-p` uses `real %e`, `user %U`, `sys %S` (`busybox time -p` ran in both matrix images) | POSIX `time`; `time(1)` man pages; busybox miscutils/time.c |
| Verbose resource report | `/usr/bin/time -v` (GNU) | `/usr/bin/time -l` | `time -v` | `time(1)` man pages; busybox miscutils/time.c |
| `xargs -P` | yes; `-P 0` means as many as possible | yes (FreeBSD `-P maxprocs`; macOS `/usr/bin/xargs -P 2 -n 1` ran here) | optional build feature; `-P0` is 100 | man pages; busybox xargs.c |
| `nproc` | coreutils; honours `OMP_NUM_THREADS` and `OMP_THREAD_LIMIT`, and since coreutils 9.8 (2025-09-22) a cgroup v2 CPU quota | not in the macOS base system (here `nproc` is Homebrew coreutils; `getconf _NPROCESSORS_ONLN` printed 12) | applet with `--all` and `--ignore=N` (Alpine image, matrix) | coreutils nproc.c and NEWS; gnulib lib/nproc.c `cpu_quota`; here |
| `sort --parallel` | yes | yes: FreeBSD `sort(1)` documents `--parallel` (default the number of CPUs), and macOS `/usr/bin/sort --parallel=2` ran here | no (`unrecognized option` in both matrix images) | coreutils sort.c; FreeBSD `sort(1)`; matrix |
| `getrusage` `ru_nvcsw` | maintained | documented; `0` for a sleeping process here | n/a | `getrusage(2)` pages; here |

## Worked example

The [lab](../labs/16-io-bound-versus-cpu-bound-stages/) builds one small C tool, `iotool`, whose sub-commands are deterministic pipeline stages: `gen` writes zero bytes, `filter CPU_MS DELAY_MS BLOCK` reads a block, spins for `CPU_MS` of CPU time, sleeps `DELAY_MS`, and writes it on, and `timed LABEL CMD...` wraps any command and logs its wall time, CPU time, and status.
A C tool is used because the stage cost must be exact and identical under every shell in the matrix; only the pipeline plumbing runs in the shell under test.

Simplified excerpt of `iotool.c`, the CPU stage and the I/O stage in one loop (the real file adds error handling and a `timed` mode):

```c
/* spin until this process has consumed ms of CPU time, not wall time */
static void burn_cpu(long ms) {
  long long end = now_us(CLOCK_PROCESS_CPUTIME_ID) + ms * 1000LL;
  volatile unsigned long sink = 0;
  while (now_us(CLOCK_PROCESS_CPUTIME_ID) < end) sink += 1;
}

for (;;) {                                  /* the filter stage */
  ssize_t n = read_full(0, buf, block);     /* blocks while the pipe is empty */
  if (n <= 0) return 0;
  if (cpu_ms > 0) burn_cpu(cpu_ms);         /* CPU-bound stage */
  if (delay_ms > 0) sleep_ms(delay_ms);     /* I/O-bound stage: waits, no CPU */
  if (write_full(1, buf, n) != 0) return 1; /* blocks while the pipe is full */
}
```

`profile.sh` (verbatim) wires the stages and the meter together:

```sh
#!/bin/sh
# profile.sh MODE DIR [N]: run a synthetic pipeline with every stage wrapped in `iotool timed`,
# write DIR/stages.log, and print classify.sh's table.  IOTOOL must name the built binary.
#   cpu        gen | filter (100 ms CPU per 64 KiB block, 8 blocks) | cat   -> the filter is the bottleneck
#   io         gen | filter (125 ms sleep per block, no CPU)        | cat   -> nothing is busy
#   balanced   gen | filter (100 ms CPU) | filter (100 ms CPU) | cat          -> two CPU stages overlap
#   fanout-cpu N independent 500 ms CPU jobs started with & and joined with wait
#   fanout-io  N independent 1 s sleeps started with & and joined with wait
#   early-exit endless gen | dd bs=1 count=1: the reader leaves, the producer must stop
# DIR must exist; the log is truncated, nothing is removed.
set -eu
mode=${1:?usage: profile.sh MODE DIR [N]}
dir=${2:?usage: profile.sh MODE DIR [N]}
n=${3:-4}
t=${IOTOOL:?profile.sh: set IOTOOL to the iotool binary}
here=$(cd "$(dirname "$0")" && pwd)
test -d "$dir" || {
  echo "profile.sh: $dir is not a directory" >&2
  exit 2
}
STAGETIME_LOG=$dir/stages.log
export STAGETIME_LOG
: >"$STAGETIME_LOG"
block=65536
total=$((8 * block))

case $mode in
  cpu)
    # shellcheck disable=SC2312 # iotool timed records each stage's exit status in STAGETIME_LOG
    "$t" timed gen "$t" gen "$total" "$block" | "$t" timed filter "$t" filter 100 0 "$block" | "$t" timed sink cat >/dev/null
    ;;
  io)
    # shellcheck disable=SC2312 # iotool timed records each stage's exit status in STAGETIME_LOG
    "$t" timed gen "$t" gen "$total" "$block" | "$t" timed filter "$t" filter 0 125 "$block" | "$t" timed sink cat >/dev/null
    ;;
  balanced)
    # shellcheck disable=SC2312 # iotool timed records each stage's exit status in STAGETIME_LOG
    "$t" timed gen "$t" gen "$total" "$block" | "$t" timed filter1 "$t" filter 100 0 "$block" \
      | "$t" timed filter2 "$t" filter 100 0 "$block" | "$t" timed sink cat >/dev/null
    ;;
  fanout-cpu)
    i=0
    while [ "$i" -lt "$n" ]; do
      i=$((i + 1))
      "$t" timed "job$i" "$t" burn 500 &
    done
    wait
    ;;
  fanout-io)
    i=0
    while [ "$i" -lt "$n" ]; do
      i=$((i + 1))
      "$t" timed "job$i" /bin/sleep 1 &
    done
    wait
    ;;
  early-exit)
    # shellcheck disable=SC2312 # the producer is meant to die of SIGPIPE when dd leaves; iotool timed records its status
    "$t" timed gen "$t" gen 0 "$block" | dd bs=1 count=1 of=/dev/null 2>/dev/null
    ;;
  *)
    echo "profile.sh: unknown mode '$mode'" >&2
    exit 2
    ;;
esac
# ksh93 (u+ 2012 and u+m 1.0.10) moves on as soon as a pipeline's last stage exits and reaps the
# earlier stages later, so early-exit's producer may not have logged yet; wait for every stage.
wait
"$here/classify.sh" "$STAGETIME_LOG"
```

`classify.sh` (verbatim) turns the log into the table:

```sh
#!/bin/sh
# classify.sh LOG: turn the per-stage lines written by `iotool timed` into a table and a verdict.
#   busy = (user+sys CPU) / wall for the stage
#   busy >= 0.80 -> cpu-bound; busy < 0.20 -> blocked; otherwise mixed
#   overlap = sum of stage CPU / pipeline wall (wall = last end - first start); > 1 means stages ran in parallel
# Usage errors exit 2.
set -eu
log=${1:?usage: classify.sh LOG}
test -s "$log" || {
  echo "classify.sh: $log is missing or empty" >&2
  exit 2
}
awk '
  {
    for (i = 1; i <= NF; i++) {
      split($i, kv, "=")
      v[kv[1]] = kv[2]
    }
    n++
    label[n] = v["label"]
    wall[n] = (v["end_us"] - v["start_us"]) / 1000
    cpu[n] = v["cpu_us"] / 1000
    st[n] = v["status"]
    sg[n] = v["signal"]
    if (n == 1 || v["start_us"] + 0 < first + 0) first = v["start_us"]
    if (n == 1 || v["end_us"] + 0 > last + 0) last = v["end_us"]
    total += v["cpu_us"] / 1000
  }
  END {
    printf "%-10s %8s %8s %5s  %-9s %s\n", "stage", "wall_ms", "cpu_ms", "busy", "verdict", "exit"
    best = 0
    for (i = 1; i <= n; i++) {
      busy = (wall[i] > 0) ? cpu[i] / wall[i] : 0
      verdict = (busy >= 0.80) ? "cpu-bound" : ((busy < 0.20) ? "blocked" : "mixed")
      printf "%-10s %8d %8d %5.2f  %-9s %s\n", label[i], wall[i], cpu[i], busy, verdict, st[i]
      if (busy > bestbusy || i == 1) {
        bestbusy = busy
        best = i
        bestverdict = verdict
      }
    }
    pw = (last - first) / 1000
    printf "pipeline wall_ms=%d cpu_ms=%d overlap=%.2f\n", pw, total, (pw > 0) ? total / pw : 0
    if (bestverdict == "cpu-bound")
      printf "bottleneck: %s (cpu-bound)\n", label[best]
    else if (bestverdict == "mixed")
      printf "bottleneck: %s (mixed)\n", label[best]
    else
      print "bottleneck: none is busy (every stage waits on I/O, a timer, or a peer)"
  }
' "$log"
```

Expected output, captured from the lab on the host described under Numbers and limits (the stage order within a table is the order in which stages finished, and absolute numbers vary per run):

```text
$ profile.sh cpu DIR
stage       wall_ms   cpu_ms  busy  verdict   exit
gen             619        1  0.00  blocked   0
filter          819      801  0.98  cpu-bound 0
sink            819        2  0.00  blocked   0
pipeline wall_ms=819 cpu_ms=805 overlap=0.98
bottleneck: filter (cpu-bound)

$ profile.sh io DIR
stage       wall_ms   cpu_ms  busy  verdict   exit
gen             788        1  0.00  blocked   0
filter         1047        1  0.00  blocked   0
sink           1047        2  0.00  blocked   0
pipeline wall_ms=1048 cpu_ms=5 overlap=0.01
bottleneck: none is busy (every stage waits on I/O, a timer, or a peer)

$ profile.sh balanced DIR
stage       wall_ms   cpu_ms  busy  verdict   exit
gen             607        1  0.00  blocked   0
filter1         807      801  0.99  cpu-bound 0
filter2         909      802  0.88  cpu-bound 0
sink            910        2  0.00  blocked   0
pipeline wall_ms=912 cpu_ms=1609 overlap=1.76
bottleneck: filter1 (cpu-bound)

$ profile.sh fanout-cpu DIR 4
stage       wall_ms   cpu_ms  busy  verdict   exit
job1            510      501  0.98  cpu-bound 0
job2            510      501  0.98  cpu-bound 0
job4            511      501  0.98  cpu-bound 0
job3            515      503  0.98  cpu-bound 0
pipeline wall_ms=516 cpu_ms=2008 overlap=3.89
bottleneck: job1 (cpu-bound)

$ profile.sh early-exit DIR
stage       wall_ms   cpu_ms  busy  verdict   exit
gen               2        1  0.57  mixed     141
pipeline wall_ms=2 cpu_ms=1 overlap=0.57
bottleneck: gen (mixed)
```

Reading the output: in `cpu`, the producer finishes 200 ms before the filter because it only runs ahead by the pipe capacity, and its 1 ms of CPU shows it spent that time asleep.
In `io`, no stage is busy and the 1048 ms wall time equals the eight 125 ms sleeps plus start-up, so the only way to go faster is to overlap the waits or remove them.
In `balanced`, the slowest stage sets the wall time (about 800 ms plus fill and drain), not the 1609 ms sum, and `filter2` is slightly less busy because it waits for the first block to arrive.
In `early-exit`, `gen` exits with 141 (128 + `SIGPIPE`) two milliseconds after `dd` reads one byte; on ksh93u+m the same producer may instead fail its write and exit 1, and the lab accepts either.
ksh93 also does not wait for that producer: it runs the next command as soon as the pipeline's last stage (`dd`) exits, so without the `wait` after the `case` the classifier read an empty log in 33 of 200 runs under ksh93u+m 1.0.10 in the Debian image (2026-12-06).
`ksh93 -c '(sleep 1; echo first-done >&2) | true; echo after >&2'` prints `after` first under ksh93u+m 1.0.10 and macOS ksh93u+ 2012, and `first-done` first under bash, dash, mksh, posh, and zsh; a bare `wait`, or `set -o pipefail`, makes ksh93 collect the earlier stage first (measured in the Debian image and on this macOS host, 2026-12-06).

The tests (`stages.bats`) check that each stage accounts for its requested CPU work or sleep duration.
For the balanced pipeline and both fan-out workloads, each worker reports readiness through a FIFO and waits at a gate until every worker arrives.
The gate verifies concurrent launch even when the scheduler gives the lab only one CPU at a time.
The synthetic logs verify the utilization calculation and classification thresholds with fixed inputs.

## Pitfalls

> [!warning] Timing a pipeline with a bare `time`
> Trigger: a `#!/bin/sh` script runs `time grep -c x big.log | sort`.
> Symptom: under dash `time` resolves to `/usr/bin/time` and times only `grep` (measured here: `real 1.01` for `sleep 1 | sleep 2`), while under bash the keyword times everything, so the same script gives different numbers per shell; POSIX makes `time` inside a pipeline unspecified (POSIX.1-2024 XCU `time`).
> Fix: time a whole-pipeline wrapper, `command time -p sh -c 'grep -c x big.log | sort'`, or wrap each stage as the lab does; `{ time a; } | b` is the standard's portable way to time `a` alone (POSIX.1-2024 XCU `time` lists it among the forms with specified results), and it times the whole of `a` whether `time` is a keyword or a utility.

> [!warning] Reading low CPU as proof that a stage is the I/O problem
> Trigger: `top` shows a stage at 2 percent CPU while the job is slow.
> Symptom: you tune that stage's I/O, but it was asleep in `read(2)` waiting for a CPU-bound upstream stage, or asleep in `write(2)` behind a CPU-bound downstream one; the lab's `gen` and `sink` show 0.00 busy while `filter` is at 0.98.
> Fix: find the busiest stage first; only when no stage is busy look at the source and sink, and at what they wait on (disk, network, lock, DNS, a `sleep` left in a retry loop).

> [!warning] Parallelising work that waits on one shared resource
> Trigger: `xargs -P 32` over files on one disk, one NFS mount, or one rate-limited API.
> Symptom: wall time stays flat or grows, because the queue at the device lengthened; CPU stays near zero.
> Fix: measure how much parallel work the resource sustains.
> Fan-out helps sleeping stages when the waits are independent, as in the lab's eight sleeps, and CPU-bound fan-out stops helping at the available core count.

> [!warning] `xargs -P` without `-n` or `-L`, and interleaved output
> Trigger: `printf '%s\n' *.log | xargs -P 8 gzip` style commands.
> Symptom: GNU `xargs` packs as many arguments as fit into one exec, so "only one exec will be done" and one process does everything; and when parallel children share stdout, writes longer than `PIPE_BUF` "may have data interleaved, on arbitrary boundaries" (POSIX.1-2024 `write`).
> Fix: use `-n 1` or `-L 1` with `-P`, and have each job write its own file or emit complete lines of at most `PIPE_BUF` bytes (4096 on Linux).

> [!warning] Fixing a CPU-bound stage by enlarging the pipe
> Trigger: reaching for `F_SETPIPE_SZ`, `mbuffer`, or `pv` because "the pipeline stalls".
> Symptom: no change in total wall time; the buffer only moves the point at which the producer blocks (a 1 MiB pipe lets the producer finish earlier and still wait for the slow stage).
> Fix: raise the slowest stage's rate; buffers help only when stage rates are bursty and the average is balanced.

> [!warning] Unwaited stages and lost CPU time
> Trigger: measuring a pipeline through a shell that waits only for the last stage (allowed by POSIX.1-2024 XCU 2.9.2) or a script that backgrounds stages without `wait`.
> Symptom: `getrusage(RUSAGE_CHILDREN)` counts only waited-for children, so the report omits those stages and the CPU looks lower than it was.
> Fix: `wait` for every background job, or log each stage's own `wait4()` result as `iotool timed` does.

> [!warning] A barrier stage hides pipeline parallelism
> Trigger: `producer | sort | consumer`.
> Symptom: the consumer is idle until the producer finishes, so wall time is the sum of the phases, and per-stage busy ratios look low even though the job is one big serial computation.
> Fix: treat `sort` as the end of one pipeline and the start of another; sort with `LC_ALL=C`, a large `-S`, and `-T` on a fast disk, or avoid the sort.

> [!warning] Trusting `nproc` as the available parallelism
> Trigger: sizing `-P` from `nproc` inside a container with a CPU quota.
> Symptom: more workers than the quota allows, so the four-job overlap is far below the worker count; coreutils `nproc` documents `OMP_NUM_THREADS` and `OMP_THREAD_LIMIT` as overrides, and only coreutils 9.8 (2025-09-22) and later also cap the count at a cgroup v2 CPU quota (coreutils NEWS; gnulib lib/nproc.c `cpu_quota`), so Debian 13's coreutils 9.7 (matrix) and cgroup v1 hosts still report every core the affinity mask allows; BusyBox `nproc` reads only the CPU affinity mask (`get_malloc_cpu_affinity`) and has no quota handling, so it always reports every CPU the mask allows (busybox coreutils/nproc.c, as of 2026-11).
> Fix: measure available parallelism the way the lab does, by running N CPU-bound jobs together and computing `sum(cpu) / wall`.

## Security and robustness

- Unbounded fan-out is a fork bomb with a friendly name: bound `N` in `&`/`wait` loops and `xargs -P`, and keep the per-user process limit in mind (see [[Resource-Limits-and-ulimit]]).
- Input-derived work is attacker-controlled cost: a CPU-bound stage fed untrusted data (a backtracking regex, a huge line, a decompression bomb) turns a slow request into a denial of service; bound it with `timeout` and a CPU limit rather than trusting the data.
- Filenames passed through `xargs` must use `-0` (or `-d '\n'` in GNU) and a `--` end-of-options marker, or they become options or split arguments (see [[Argument-Injection-and-Double-Dash]]).
- `sort` spills to `$TMPDIR` (`/tmp` by default in coreutils, `DEFAULT_TMPDIR`), so a large sort on a small tmpfs fails with out-of-space; set `-T` explicitly.
- Writers to a closed pipe die by `SIGPIPE` with status 141; under `set -o pipefail` that becomes the pipeline's status, so `producer | head -1` can fail a script that is working correctly (see [[Pipelines-and-And-Or-Lists]] and [[pipefail-and-PIPESTATUS]]).
- Never let a timing probe delete or overwrite paths from its arguments; the lab truncates one log file in a caller-supplied existing directory and removes nothing.

## The principal's view

The decision is not "how do I make this pipeline faster" but "what resource is the binding constraint, and is it cheaper to relax it or to stop using a pipeline".
Measure per stage first, because intuition about which stage is slow is wrong often enough to waste a week, and a per-stage meter costs a few lines of shell.
If a stage is CPU-bound and the data splits cleanly, shard it: the cost model is core-seconds, not wall seconds, so you pay the same CPU for less wall time, and Amdahl's law tells you in advance when to stop.
If nothing is busy, the pipeline is a bystander: the fix lives in the source or sink (batching, indexes, caching, a closer region), and adding stages or cores only adds cost.
Trade-offs to name: parallel CPU fan-out raises peak resource use and complicates failure handling and output ordering; I/O fan-out raises load on a shared dependency; compression trades CPU for bytes and flips which class the stage belongs to.
Use a different tool when one stage dominates and cannot be sharded (a single sequential parse, a stateful aggregation), when you need per-record error handling that a pipe cannot carry, or when the fixed cost of starting stages exceeds the work (see [[Shell-Cost-Model]]); at that point the answer is a compiled or Python stage inside the shell, or leaving shell entirely (see [[When-to-Stop-Writing-Shell]]).

## Interview questions

> [!question] L5: What does a timing of `real 10s, user 9.8s, sys 0.1s` say about a script?
>
> > [!success]- Answer
> > The process was on a CPU for almost the whole interval, so it is CPU-bound.
> > `user + sys` close to `real` means the process was running, not waiting.
> > Faster storage or more concurrency will not help; fewer cycles per byte or more cores will.
> >
> > Follow-up: What would `real 10s, user 0.2s, sys 0.1s` mean, and what would `user + sys` greater than `real` mean?

> [!question] L5: What happens when the left side of a pipe produces faster than the right side consumes?
>
> > [!success]- Answer
> > The pipe fills, and the writer blocks in `write(2)` until the reader drains space.
> > The writer then uses no CPU, so overall throughput equals the slow stage's rate.
> > The pipe capacity (64 KiB on Linux) only decides how far ahead the writer can run.
> >
> > Follow-up: Why does making the pipe bigger not fix this?

> [!question] L5: Predict the output: `time -p sh -c '/bin/sleep 1 | /bin/sleep 2'`.
>
> > [!success]- Answer
> > `real` is about 2.00, with `user` and `sys` near 0.00.
> > Both `sleep` processes start at once and the shell waits for both, so the wall time is the longer one, not 3.
> > A sequential `sleep 1; sleep 2` would print about 3.00.
> >
> > Follow-up: What does `real` become if the pipeline is `/bin/sleep 1 | cat | /bin/sleep 2` and why?

> [!question] L6: Debug this: `time grep -c x big | sort` prints 0.3 s under `#!/bin/sh` on one machine and 8 s on another.
>
> > [!success]- Answer
> > One machine's `sh` is dash and the other's is bash.
> > Dash has no `time` reserved word, so `time` runs `/usr/bin/time` on `grep` only, and the pipeline is outside its scope; POSIX calls `time` inside a pipeline unspecified.
> > Bash's keyword times the whole pipeline, including the sort.
> > Time `sh -c '...'` with `command time -p`, or wrap each stage.
> >
> > Follow-up: What else makes the two numbers differ even when both time the whole pipeline?

> [!question] L6: What do you expect when a stage at 100 percent CPU is run under `xargs -P 16` on an 8-core host?
>
> > [!success]- Answer
> > Speedup stops near 8, because CPU time cannot be created: `sum(cpu) / wall` is bounded by the core count.
> > Sixteen workers add scheduling overhead and memory pressure and may lower throughput.
> > Pick `-P` near the core count, and use `-n` or `-L` so more than one exec happens.
> >
> > Follow-up: If the stage were waiting on an HTTP API instead of computing, how would your answer change?

> [!question] L6: If `sort` is 80 percent of a job's CPU time and you have 8 cores, how much faster can parallel sort make the job?
>
> > [!success]- Answer
> > By Amdahl's law the speedup is `1 / (0.2 + 0.8 / 8)`, which is 3.33, and never more than 5.
> > GNU `sort` already uses `min(processors, 8)` threads by default, so the first check is whether the job is already getting that.
> > Small inputs gain little; the source comment reports a single thread beating two at 64K lines.
> >
> > Follow-up: What else stays serial in a sort-based job that limits the 0.2?

> [!question] L7: Every stage of a nightly pipeline shows under 5 percent CPU yet the job takes 3 hours, so what do you do?
>
> > [!success]- Answer
> > No stage is busy, so the time is spent waiting outside the pipeline's CPU: the source, the sink, or a lock, DNS, or retry sleep.
> > Identify which end the first and last stages are blocked on with per-stage wall timestamps, `strace -T` or its equivalent, or `/proc/PID/stack` samples.
> > Then reduce bytes or round trips, or overlap the waits, and re-measure; adding cores changes nothing.
> >
> > Follow-up: How would you tell a slow source from a slow sink using only the per-stage timings?

> [!question] L7: Design the measurement you would add to a 20-stage shell pipeline in production so that "is it CPU or I/O" is answered by data, not by argument.
>
> > [!success]- Answer
> > Wrap each stage in a small meter that records start and end timestamps, user and system CPU from `wait4()`, exit status, and signal, appended to one `O_APPEND` log with a single `write(2)` per line.
> > Emit `busy`, overlap, and the bottleneck stage as metrics, with a flag for a stage exiting by `SIGPIPE`.
> > Keep the meter out of the hot path by wrapping processes, not records, and calibrate the thresholds against a synthetic pipeline with known CPU and sleep costs.
> >
> > Follow-up: What does this meter not see, and what do you add for it (children that were never waited for, kernel time in a page-fault storm, a stage that is itself a multi-threaded program)?

> [!question] L7: Why can a fan-out of 100 `sleep`-like jobs on one core finish in the time of one, while 100 CPU-bound jobs cannot?
>
> > [!success]- Answer
> > A sleeping process is off the run queue and consumes no CPU, so any number of them overlap; a running process needs a CPU for its whole run time.
> > Wall time for CPU-bound jobs is at least `sum(cpu) / cores`; for independent waits it is the longest wait.
> > The real limit for waits is the resource being waited on, not the local machine.
> >
> > Follow-up: What breaks first as you raise the count of waiting jobs: processes, file descriptors, or the remote service?

## Related

Prerequisites: [[LC_ALL-C-for-Speed]]

Next: [[Shell-versus-Python-versus-Compiled-Benchmarks]]

See also: [[Pipes-and-FIFOs]], [[PIPE_BUF-and-Write-Atomicity]], [[SIGPIPE-and-EPIPE]], [[Resource-Limits-and-ulimit]], [[Pipelines-and-And-Or-Lists]], [[Shell-Cost-Model]], [[Measuring-with-hyperfine]], [[Fork-Avoidance]], [[while-read-Loops-versus-Single-Pass-Tools]], [[Big-Data-Pipelines]], [[When-to-Stop-Writing-Shell]]

## Further reading

- POSIX.1-2024 XCU 2.9.2 Pipelines and 2.13 Shell Execution Environment, https://pubs.opengroup.org/onlinepubs/9799919799/utilities/V3_chap02.html - what the standard requires of stage start-up, waiting, and subshells.
- POSIX.1-2024 `time`, https://pubs.opengroup.org/onlinepubs/9799919799/utilities/time.html - the `-p` format and why a pipeline needs a wrapper.
- POSIX.1-2024 `write`, https://pubs.opengroup.org/onlinepubs/9799919799/functions/write.html - blocking, `PIPE_BUF`, and interleaving rules.
- Linux man-pages `pipe(7)`, https://man7.org/linux/man-pages/man7/pipe.7.html - blocking semantics, capacity, and limits.
- Linux `fs/pipe.c`, https://raw.githubusercontent.com/torvalds/linux/master/fs/pipe.c - the actual sleep and wake-up code.
- Linux man-pages `getrusage(2)`, https://man7.org/linux/man-pages/man2/getrusage.2.html - CPU time and context-switch counters.
- Brendan Gregg, The USE Method, https://www.brendangregg.com/usemethod.html - utilization, saturation, errors as a bottleneck checklist.
- bash-5.3 `execute_cmd.c`, https://ftp.gnu.org/gnu/bash/bash-5.3.tar.gz - `time_command` and `execute_pipeline` (`lastpipe`).
- dash `src/eval.c`, https://git.kernel.org/pub/scm/utils/dash/dash.git/plain/src/eval.c - `evalpipe`, one `forkshell` per stage.
- GNU coreutils `sort.c`, https://raw.githubusercontent.com/coreutils/coreutils/master/src/sort.c - thread defaults and the sub-thread heuristic.
- Linux man-pages `xargs(1)`, https://man7.org/linux/man-pages/man1/xargs.1.html - `-P` semantics and the `-n` requirement.
