---
type: playbook
track: [sde, distinguished, low-latency]
level:
status: solid
last_reviewed:
sources:
  - "https://raw.githubusercontent.com/bpftrace/bpftrace/v0.27.1/docs/tutorial_one_liners.md"
  - "https://raw.githubusercontent.com/bpftrace/bpftrace/v0.27.1/docs/language.md"
  - "https://raw.githubusercontent.com/bpftrace/bpftrace/v0.27.1/docs/stdlib.md"
  - "https://raw.githubusercontent.com/bpftrace/bpftrace/v0.27.1/man/adoc/bpftrace.adoc"
  - "https://raw.githubusercontent.com/bpftrace/bpftrace/v0.27.1/CHANGELOG.md"
  - "https://raw.githubusercontent.com/bpftrace/bpftrace/v0.27.1/README.md"
  - "https://raw.githubusercontent.com/bpftrace/bpftrace/v0.27.1/tools/opensnoop.bt"
  - "https://raw.githubusercontent.com/bpftrace/bpftrace/master/docs/migration_guide.md"
  - "https://api.github.com/repos/bpftrace/bpftrace/releases/latest"
  - "https://pubs.opengroup.org/onlinepubs/9799919799/utilities/V3_chap02.html"
  - "https://pubs.opengroup.org/onlinepubs/9799919799/utilities/echo.html"
  - "https://raw.githubusercontent.com/torvalds/linux/v7.3/include/linux/filter.h"
  - "https://raw.githubusercontent.com/torvalds/linux/v7.3/include/linux/bpf.h"
  - "https://raw.githubusercontent.com/torvalds/linux/v7.3/include/uapi/linux/bpf_common.h"
  - "https://raw.githubusercontent.com/torvalds/linux/v7.3/kernel/bpf/syscall.c"
  - "https://raw.githubusercontent.com/torvalds/linux/v7.3/Documentation/admin-guide/sysctl/kernel.rst"
  - "https://raw.githubusercontent.com/torvalds/linux/v7.3/Documentation/trace/kprobes.rst"
  - "https://raw.githubusercontent.com/torvalds/linux/v7.3/include/linux/sched.h"
  - "https://raw.githubusercontent.com/torvalds/linux/v7.3/include/linux/threads.h"
  - "https://raw.githubusercontent.com/torvalds/linux/v7.3/tools/bpf/bpftool/Documentation/bpftool-prog.rst"
  - "https://raw.githubusercontent.com/torvalds/linux/master/kernel/trace/bpf_trace.c"
  - "https://man7.org/linux/man-pages/man2/bpf.2.html"
  - "https://man7.org/linux/man-pages/man2/perf_event_open.2.html"
  - "https://man7.org/linux/man-pages/man7/capabilities.7.html"
  - "https://services.nvd.nist.gov/rest/json/cves/2.0?cveId=CVE-2021-3490"
  - "https://services.nvd.nist.gov/rest/json/cves/2.0?cveId=CVE-2022-23222"
  - "https://raw.githubusercontent.com/bpftrace/bpftrace/v0.27.1/src/parser.cpp"
  - "https://raw.githubusercontent.com/bpftrace/bpftrace/v0.27.1/src/async_action.cpp"
  - "https://raw.githubusercontent.com/bpftrace/bpftrace/v0.27.1/src/util/system.cpp"
---

# bpftrace One-Liners

> [!summary] Claim
> A bpftrace one-liner is a single shell word that the shell must deliver byte for byte, that the kernel verifier must accept, and that costs the event rate times the per-event work, so the craft is quoting it exactly, bounding its runtime and its keys, and reading its aggregate output with plain Unix tools.

Part of [Observability and Incident Response](README.md) in [Shell and Unix Engineering](../README.md).

Version facts are pinned to bpftrace v0.27.1 (released 2026-10-24, the latest release as of 2026-11) and Linux v7.3 unless a line says otherwise.
The lab in this note could not run bpftrace: the build machine is macOS and bpftrace is Linux-only.
Everything the lab proves is the shell side (quoting, argument vectors, validation, output parsing) against a stub that records what it receives.
Nothing here was measured against a live kernel, and every program that is not copied from the tutorial is marked as adapted.

## TL;DR

- Mechanism: `bpftrace -e 'probe /filter/ { action }'` compiles the text with LLVM to eBPF, the kernel verifier proves it safe, it attaches to the probe, and aggregates live in kernel maps that bpftrace prints when it exits.
- Rule: put the program in single quotes (or a here-document with a quoted delimiter), pass variable parts as `-p PID` or positional parameters (`$1`), and always bound the run with `interval:s:N { exit(); }`.
- Trap: a double-quoted program lets the shell expand `$1`, and an unquoted `tracepoint:sched:sched*` is a glob that expands, or errors in native zsh, before bpftrace sees it.
- Portability: bpftrace runs on Linux only and needs CAP_BPF with CAP_PERFMON (Linux 5.8 and later) or root; the syntax moved between 0.19 and 0.27 (`args->x` to `args.x`, `BEGIN` to case-insensitive providers, banners to stderr), so pin `bpftrace --version` before trusting any snippet.
- When not to use it: for sampling use perf, for a long-lived always-on probe write a reviewed `.bt` file or a libbpf tool, and on macOS use the native tools in [[macOS-Diagnostics]].

## Mental model

```mermaid
flowchart LR
    SH["Shell word<br/>quoting decides the bytes"] --> ARGV["argv of bpftrace<br/>-e program, -p pid, positional args"]
    ARGV --> COMP["bpftrace<br/>parse, check types, LLVM, BPF bytecode"]
    COMP --> VER["Kernel verifier<br/>bounded, memory safe, 512 byte stack"]
    VER --> ATT["Attach to probes<br/>tracepoint, kprobe, profile, interval"]
    ATT --> RUN["Event fires<br/>filter, then action runs in kernel"]
    RUN --> MAPS["Maps and ring buffer<br/>count, hist, per-key state"]
    MAPS --> OUT["bpftrace prints<br/>stdout data, stderr banners"]
    OUT --> PIPE["Unix pipeline<br/>awk, sort, head, bthist"]
    SIG["exit, SIGINT, SIGTERM,<br/>-p target gone, -c child exit"] --> OUT
    SIG -.->|"detaches probes first"| ATT
```

The shell turns what you typed into an argument vector, and from that point on only the bytes matter, so a quoting mistake is a different program rather than a syntax error.
bpftrace compiles those bytes, the verifier admits or rejects the bytecode, and the attached program runs inside the kernel every time the probe fires, filtering with the predicate and updating maps with the action.
Nothing is printed per event unless the action calls `printf`; aggregates stay in maps, which is why one-liners are cheap relative to logging every event.
An exit trigger (an `exit()` call, Ctrl-C, SIGTERM, the traced `-p` process ending, or the `-c` child ending) detaches the probes and then prints the maps, and the printed text is the part your pipeline consumes.

## How it works

### 1. Anatomy of a one-liner

A bpftrace program is one or more action blocks, each `probe[,probe...] /predicate/ { statements }`.
The predicate is optional and the action runs only when it is true, but the probe still fires and the BPF program still starts (`language.md`, Filters/Predicates: "The probe still fires, but it will skip the action unless the filter is true").
This matters for cost: a filter saves the action's work, not the probe's entry cost.

The tutorial's twelve lessons cover most of the vocabulary a one-liner uses (`tutorial_one_liners.md`):

| Piece | Example | What it does |
| :--- | :--- | :--- |
| Probe | `tracepoint:syscalls:sys_enter_openat` | Provider, then colon-separated options; wildcards and comma lists are allowed |
| Builtins | `comm`, `pid`, `tid`, `nsecs`, `args`, `arg0`, `kstack`, `probe` | Context of the event that fired |
| Map | `@[comm] = count()` | Associative array in the kernel; `@name[key]`, or `@` for an anonymous scalar |
| Map function | `count()`, `sum()`, `avg()`, `min()`, `max()`, `hist()`, `lhist()` | How a map entry is updated and later printed |
| Special probes | `BEGIN`, `END`, `interval:s:5`, `profile:hz:99` | Start, stop, and timers; `interval` fires on one CPU, `profile` on all CPUs |
| Control | `exit()`, `delete(@m, key)`, `clear(@m)`, `print(@m)` | End the run, free map entries, print on demand |

`hist(n)` is a power-of-two histogram printed as `[lo, hi)` rows, and `lhist(n, min, max, step)` has `(max - min) / step` buckets plus one underflow and one overflow bucket (`stdlib.md`, hist and lhist).
`count()` is a per-CPU map type: writes are cheap and thread-safe, a synchronous read must visit every CPU, and a raw `@x++` has no atomic instruction, so concurrent increments can be lost (`stdlib.md`, count).

The one-liners worth knowing by heart, all from the tutorial unless marked adapted:

```text
# What is the system calling, by process (lesson 4)
bpftrace -e 'tracepoint:raw_syscalls:sys_enter { @[comm] = count(); }'
# Which files are being opened, and by whom (lesson 3)
bpftrace -e 'tracepoint:syscalls:sys_enter_openat { printf("%s %s\n", comm, str(args.filename)); }'
# Size distribution of read() results for one process (lesson 5, pid given as -p instead of a predicate)
bpftrace -p 1234 -e 'tracepoint:syscalls:sys_exit_read { @bytes = hist(args.ret); }'
# Time spent in vfs_read by process name, in nanoseconds (lesson 7)
bpftrace -e 'kprobe:vfs_read { @start[tid] = nsecs; } kretprobe:vfs_read /@start[tid]/ { @ns[comm] = hist(nsecs - @start[tid]); delete(@start, tid); }'
# Where is the kernel spending on-CPU time, 99 Hz (lesson 9)
bpftrace -e 'profile:hz:99 { @[kstack] = count(); }'
# Block I/O size distribution (lesson 11)
bpftrace -e 'tracepoint:block:block_rq_issue { @ = hist(args.bytes); }'
# Adapted from lesson 3, not run: new programs, the argument name comes from the tracepoint format
bpftrace -e 'tracepoint:syscalls:sys_enter_execve { printf("%s -> %s\n", comm, str(args.filename)); }'
```

Look the argument names up on the machine you are on with `bpftrace -lv 'tracepoint:syscalls:sys_enter_openat'`, which prints the fields (`man/adoc/bpftrace.adoc`, Listing Probes).
That is the cure for the adapted line above: never trust a field name copied from a blog.

The `-l` search term takes the same wildcards as probes, and `bpftrace -l 'tracepoint:syscalls:sys_enter_*'` pipes to `grep` for full regular expressions (`tutorial_one_liners.md`, lesson 1).

Tracepoints are the default choice because they have a stable API; kprobes can trace any kernel function but "there is no guarantee that your kprobe/kretprobe will work between kernel versions" (`tutorial_one_liners.md`, lesson 6).
The mechanism behind each probe type (breakpoints, ftrace patch sites, trampolines, USDT notes) is the job of [[eBPF-bpftrace-ftrace-uprobes-and-USDT]], and sampling with `perf` is the job of [[perf-from-the-Shell]]; this note owns the shell craft of running them.

### 2. From a shell word to argv

`bpftrace -e PROGRAM` takes the whole program as one argument, so everything depends on what the shell hands over.
Three rules from POSIX.1-2024 Shell Command Language decide it.

- Single quotes: "Enclosing characters in single-quotes ('') shall preserve the literal value of each character within the single-quotes" (POSIX.1-2024 XCU 2.2.2).
  `$1`, `@`, `*`, `\n` and double quotes inside are all literal, which is why a bpftrace program with printf strings belongs here.
- Double quotes: the dollar sign "shall retain its special meaning introducing parameter expansion" (POSIX.1-2024 XCU 2.2.3).
  A bpftrace `$1` or `$#` inside double quotes is the shell's `$1` or `$#`, expanded before bpftrace starts.
- Pathname expansion: "If the pattern does not match any existing filenames or pathnames, the pattern string shall be left unchanged" (POSIX.1-2024 XCU 2.14.3), so an unquoted `tracepoint:sched:sched*` is usually passed through but becomes filenames when a matching file exists.
  Native zsh deviates by default: the glob is an error (`no matches found`) and the command never runs, as the lab asserts.

A single quote cannot occur inside single quotes (XCU 2.2.2), and a one-liner that needs one (rare: bpftrace uses double quotes for strings) closes the quote, adds `\'` or `"'"`, and reopens.
Long programs go in a file (`bpftrace prog.bt`, conventionally `.bt`, optionally with a `#!/usr/bin/env bpftrace` line) or on stdin: "When FILENAME is '-', bpftrace will read program code from stdin" (`bpftrace.adoc`, Synopsis).
A here-document delimiter that is quoted (`<<'EOF'`) suppresses all expansion; an unquoted one expands `$1` and command substitutions (POSIX.1-2024 XCU 2.7.4).

Building program text with `echo` is a trap for a different reason: POSIX leaves `echo` with a backslash operand implementation-defined (POSIX.1-2024 XCU echo, OPERANDS), so `echo 'printf("a\n")'` hands bpftrace a newline inside a string in dash and native zsh and a literal backslash-n in bash 3.2, as measured by the lab's probe.
Use `printf '%s\n' 'program'`, which is exact in every shell.

Parameters have three clean routes into a program, in order of preference:

1. `-p PID` filters or attaches by process: "For all other probes, except begin/end, the pid will act like a predicate to filter out events not from that pid" (`bpftrace.adoc`, `-p`).
2. Positional parameters: `bpftrace -e '... /args.bytes > $1/ ...' 4096`.
   The first argument after the program is `$1`, and `$#` is the count (`language.md`, Positional Parameters).
   Numbers are numbers and strings are strings; an unset one is zero or the empty string, and since 0.24.0 the compiler warns about unset or empty positional parameters (CHANGELOG 0.24.0, #4095).
   They may appear "in any part of a probe string" since 0.24.0 (#3956), which older versions reject.
3. Named parameters with `getopt("name", default)` after a `--` (0.24.0, #4258), "recommended because they are less ambiguous" (`language.md`).

A comparison such as `comm == "nginx"` needs a string literal in the predicate, and the documented examples write it that way (`language.md`, Filters/Predicates).
If you must splice a shell value into the text, validate it against an allowlist first: a task name is at most 15 bytes (`TASK_COMM_LEN` is 16 in `include/linux/sched.h`, v7.3, including the NUL), so `[A-Za-z0-9_.-]` up to 15 characters, not starting with `-`, is a safe superset of real names.

### 3. From program text to a running probe

bpftrace parses the program, type-checks it, lowers it to LLVM IR, and emits BPF bytecode that libbpf loads with the `BPF_PROG_LOAD` command of `bpf(2)`, which the kernel handles in `bpf_prog_load()` (`kernel/bpf/syscall.c`); "bpftrace uses LLVM as a backend to compile scripts to eBPF-bytecode" (`bpftrace.adoc`, Description).
Four failure classes look different and need different fixes.

| Stage | Symptom | Typical cause | First move |
| :--- | :--- | :--- | :--- |
| Shell | The program is not what you typed | Quoting, glob, `echo` | `printf '%s\n' "$prog"` to see it |
| Compile | `ERROR` with the source location and a tilde underline | Syntax, unknown field, version drift | `bpftrace --version`, then the docs for that version |
| Load | A verifier or libbpf error, and `-v` never reaches its `load ...: Success` line | Stack over 512 bytes, too many strings or keys, privilege | `bpftrace -d verifier` or `-v` |
| Attach | Probe not found, or too many probes | Wildcard, renamed kernel function, blacklisted function, `max_probes` | `bpftrace -l 'pattern'` first |

Since 0.24.0 any attach failure ends the run with an error unless `missing_probes` is set to `warn` or `ignore` (migration guide, 0.23 to 0.24), which is the right default for a script and a surprise for a wildcard such as `kprobe:tcp_*` on a kernel that lacks one of the functions.
`bpftrace --dry-run -e 'PROGRAM'` stops "right after attaching all the probes", the cheapest way to prove a program parses, loads and attaches without running it (`bpftrace.adoc`, `--dry-run`; the option was added in 0.22.0, CHANGELOG 0.22.0).
`bpftrace --info` prints "detailed information about features supported by the kernel and the bpftrace build".

The kernel side is bounded and the bounds are the reason some one-liners do not load:

- The verifier simulates the program and rejects it past `BPF_COMPLEXITY_LIMIT_INSNS`, 1,000,000 (`include/linux/bpf.h`, v7.3).
- A program may use 512 bytes of stack (`MAX_BPF_STACK`, `include/linux/filter.h`, v7.3); bpftrace keeps larger objects off the stack with `on_stack_limit` (default 32 bytes) and says "avoid strings if they are unnecessary: use pid instead of comm" when the limit bites (`language.md`, Errors).
- Without CAP_BPF the instruction cap drops to `BPF_MAXINSNS`, 4096 (`bpf_prog_load()` in `kernel/bpf/syscall.c`: `attr->insn_cnt > (bpf_cap ? BPF_COMPLEXITY_LIMIT_INSNS : BPF_MAXINSNS)`).

Privilege is the other gate.
CAP_BPF and CAP_PERFMON exist since Linux 5.8 "to separate out" functionality from CAP_SYS_ADMIN (capabilities(7)); `profile:` probes use perf events (`language.md`, profile), and a perf event that monitors all processes on a CPU needs CAP_PERFMON, CAP_SYS_ADMIN, or `perf_event_paranoid` below 1 (perf_event_open(2), `pid == -1 and cpu >= 0`); and `kernel.unprivileged_bpf_disabled` set to 1 or 2 makes `bpf()` return `-EPERM` without CAP_SYS_ADMIN or CAP_BPF (`sysctl/kernel.rst`).
Writing 1 cannot be undone until reboot, and writing 2 can be reverted by an administrator.
In practice a one-liner is run as root or through a service with exactly CAP_BPF and CAP_PERFMON.

### 4. What runs in the kernel and where the data lives

Each probe has a BPF program that evaluates the predicate and then the action.
Aggregations write to maps, which are kernel hash tables sized by `max_map_keys` (default 4096).
When a map is full, new keys are dropped: `language.md` warns that the default "can lead to lost map update events (if the map is full)".
The tutorial's own latency one-liner shows the discipline: `@start[tid]` keeps one key per in-flight thread, `/@start[tid]/` skips an exit whose entry was missed (otherwise "a time calculation of now - zero"), and `delete(@start, tid)` frees the key (lesson 7).

Strings are fixed-size: `str()` is limited by `max_strlen`, default 1024 since 0.23.0 and 64 before (CHANGELOG 0.23.0, #3713), so a path longer than the limit is cut, with a `..` trailer by default (`str_trunc_trailer`).
Events that must reach user space (`printf`, `print`) go through a ring buffer whose size is `perf_rb_pages`, from 64 pages (256 KB) to 4096 pages (16 MB) at a 4 KB page size, and "if you're getting a lot of dropped events" the cure is a larger buffer or fewer events (`language.md`, perf_rb_pages).
bpftrace 0.24.0 made ring buffer support a hard requirement (CHANGELOG 0.24.0, #3974).

The cost model is simple and decisive: total overhead is events per second times the per-event cost, and the per-event cost is the probe entry plus the program body.
The kernel's own kprobe documentation gives the entry cost as 0.5 to 1.0 microseconds on "a typical CPU in use in 2005" and 0.07 to 0.1 microseconds for an optimized probe (`kprobes.rst`, Probe Overhead).
Those are old constants, so use them only for the shape of the argument: one million events per second at 0.5 microseconds is half of one CPU before the program body runs.
`tracepoint:raw_syscalls:sys_enter` fires once per system call on a busy server, and a return probe "typically takes 50-75% longer than a kprobe hit" (`kprobes.rst`), but "adding a kprobe at the entry to that function adds essentially no overhead" when a return probe is already set (`kprobes.rst`, x86_64 sample: return probe 0.80 microseconds, kprobe plus return probe 0.82), so the latency one-liner on `vfs_read` pays roughly one return-probe hit plus a map write on each side.
[[eBPF-bpftrace-ftrace-uprobes-and-USDT]] has the current per-source figures; the rule here is to estimate the event rate first (count it with a bounded `@ = count()` one-liner) before attaching anything heavier.

To measure what your own one-liner costs, ask the kernel: `sysctl kernel.bpf_stats_enabled=1` makes it "collect statistics on BPF programs (total time spent running, number of times run...)" at "a slight reduction in performance on each program run", and `bpftool prog show` then prints `run_time_ns` and `run_cnt` per program (`sysctl/kernel.rst`; `bpftool-prog.rst` shows `run_time_ns 81632 run_cnt 10`).
Divide the two for nanoseconds per event, multiply by the event rate, and set the statistic back to 0 afterwards.

### 5. Output, exit and signals

Maps print when bpftrace exits: "When a program exits, all populated maps are printed" (`bpftrace.adoc`, Synopsis), which is why a one-liner such as lesson 4 prints nothing until Ctrl-C.
`print_maps_on_exit=false`, or an `END` probe that calls `clear(@m)`, suppresses it (`language.md`, Map Printing).
For live output, print and clear on a timer, as the stdlib shows: `interval:s:10 { print(@); clear(@); }`.

A run ends on any of these: an `exit()` call, Ctrl-C, SIGTERM, the `-p` process terminating, or the `-c` command exiting.
`exit()` terminates bpftrace "as if a SIGTERM was received", and "The END probe will still trigger (if specified) and maps will be printed" (`stdlib.md`, exit).
The source agrees: `src/run_bpftrace.cpp` (v0.27.1) installs one handler that sets `exitsig_recv` for both SIGINT and SIGTERM, after which `BPFtrace::run()` in `src/bpftrace.cpp` detaches the probes, runs the `END` probes, and prints the maps when `print_maps_on_exit` is true.
So `timeout 30 bpftrace ...` (SIGTERM by default) ends with its maps printed, whereas SIGKILL cannot be caught and prints nothing (read from source, no live run).
`END` fires "after all other probes are detached" (`language.md`, begin/end), and bpf(2) says programs are "automatically unloaded when the process exits" unless a subsystem holds a reference, so a dead bpftrace leaves no probe behind.
`-c COMMAND` runs a child and ends the trace with it, sends the child SIGTERM if bpftrace ends first, and runs it "with the same privileges as bpftrace itself (usually root)" (`bpftrace.adoc`, `-c`).
Because "bpftrace does not perform any implicit filtering", add `/pid == cpid/` to see only the child.

Streams matter to a pipeline.
Since 0.24.0 text mode writes "all non-script generated output (e.g., errors, attached notifications) to `stderr` instead of `stdout`" (CHANGELOG 0.24.0, #4504), so `Attached 1 probe` is on stderr in 0.24 and later and on stdout before.
A parser should therefore ignore lines it does not recognize, which `bthist` in the lab does, and a script should not `2>&1` unless it intends to see banners.
`-f json` emits NDJSON, `-o FILE` writes tracing output to a file, `-q` quiets messages, and `-B none|line|full` sets buffering; the man page says `-B` applies "to terminal and file output".
In v0.27.1 `main()` in `src/main.cpp` calls `setvbuf(stdout, ...)` with line buffering when `-B` is unset or `line`, full buffering for `full`, and none for `none`, whatever stdout is, so a pipe is line buffered by default and not block buffered as plain libc would make it (read from source, no live run).

### 6. The wrapper: a catalog with validated parameters

The lab's `btl` is what a team's runbook becomes once it is a script: a reviewed catalog of one-liners, parameters validated and passed as arguments, a runtime bound appended, and a preflight that fails early with a precise reason.
It is the practical answer to "how do we let people run these in production" (see [[Runbooks-as-Tested-Scripts]]), and its job is to remove the shell-quoting risks above, not to add features.

## Numbers and limits

| Quantity | Value | Source and date |
| :--- | :--- | :--- |
| Latest bpftrace release | v0.27.1, 2026-10-24 | GitHub releases API, as of 2026-11 |
| Verifier instruction limit, privileged | 1,000,000 | `include/linux/bpf.h`, Linux v7.3, as of 2026-11 |
| Program size, without CAP_BPF | 4096 instructions | `include/uapi/linux/bpf_common.h` and `bpf_prog_load()` in `kernel/bpf/syscall.c`, Linux v7.3 |
| BPF stack per function | 512 bytes | `include/linux/filter.h`, Linux v7.3 |
| `on_stack_limit` | 32 bytes | `language.md`, bpftrace v0.27.1 |
| `max_map_keys` | 4096 | `language.md`, bpftrace v0.27.1 |
| `max_probes`, `max_bpf_progs` | 1024 each | `language.md`, bpftrace v0.27.1 (raised in 0.23.0, #3808) |
| `max_strlen` | 1024 (64 before 0.23.0) | `language.md`; CHANGELOG 0.23.0, 2025-03-25 |
| `perf_rb_pages` | 64 to 4096 pages, 256 KB to 16 MB at 4 KB pages | `language.md`, bpftrace v0.27.1 |
| `log_size` | 1,000,000 bytes | `language.md`, bpftrace v0.27.1 |
| Task name length | 15 bytes plus NUL (`TASK_COMM_LEN` 16) | `include/linux/sched.h`, Linux v7.3 |
| Largest PID on 64-bit | 4194303 (`PID_MAX_LIMIT` is 4 * 1024 * 1024) | `include/linux/threads.h`, Linux v7.3; PIDs of `pid_max` or larger are not allocated (`sysctl/kernel.rst`) |
| kprobe hit, unoptimized | 0.5 to 1.0 microseconds | `kprobes.rst`, "a typical CPU in use in 2005"; historical |
| kprobe hit, optimized | 0.07 to 0.1 microseconds | `kprobes.rst`, x86, historical |
| `profile` sampling rate in the tutorial | 99 Hz | `tutorial_one_liners.md`, lesson 9: 99 and not 100 to avoid lockstep with other timers |
| `lhist` bucket count | `(max - min) / step` plus 2 | `stdlib.md`, lhist |
| Tutorial size | 12 lessons | `tutorial_one_liners.md` |
| Lab fixture, read latency | 374 samples, p99 bucket `[512k, 1M)`, lower bound 524288 | produced by the lab (`bthist hist`), from the tutorial's lesson 7 output |
| Lab test count | 39, all passing under `/bin/sh`, bash 3.2, dash, zsh, `zsh --emulate sh`, ksh93u+ | produced by the lab on 2026-11-29 |
| Lab exit statuses | 64 usage or invalid argument, 69 Linux or bpftrace missing | chosen by `btl`; the values stay clear of 126, 127 and 128+N (POSIX.1-2024 XCU 2.8.2) |

## Portability

Legend: lab means the lab asserts it and it ran on this machine on 2026-11-29; spec means the cited POSIX section requires it and no run covers that shell yet; measured means run by hand here and not asserted; either means the lab asserts that one of the two POSIX-permitted outputs appears, and has not run on that shell yet.
A cell for a shell that has not run is a requirement, not a result, and the integrator's matrix decides it.

| Implementation | Single quotes keep `$1` literal | Quoted here-document keeps `$1` literal | `echo 'a\nb'` | Unmatched `*` pattern argument |
| :--- | :--- | :--- | :--- | :--- |
| POSIX sh | required (XCU 2.2.2) | required (XCU 2.7.4) | implementation-defined (XCU echo) | left unchanged (XCU 2.14.3) |
| macOS `/bin/sh` (bash 3.2.57, POSIX mode) | lab | lab | measured: newline form | lab: literal |
| macOS bash 3.2 | lab | lab | measured: literal | lab: literal |
| bash 5.x | spec | spec | either | spec |
| zsh 5.9 native | lab | lab | lab: newline form | lab: error `no matches found`, command not run |
| zsh 5.9 `--emulate sh` | lab | lab | lab: literal | lab: literal |
| dash (Homebrew build) | lab | lab | lab: newline form | lab: literal |
| ksh93u+ 2012 (macOS `/bin/ksh`) | lab | lab | measured: literal | lab: literal |
| ksh93u+m 1.0.10 | spec | spec | either | spec |
| mksh | spec | spec | either | spec |
| yash | spec | spec | either | spec |
| posh | spec | spec | either | spec |
| BusyBox ash | spec | spec | either | spec |

| Utility | `bthist hist` and `bthist top` |
| :--- | :--- |
| awk, macOS (one true awk 20200816) | lab |
| gawk 5.4.2 | lab |
| mawk, original-awk, BusyBox awk | not run here; the program uses only POSIX awk constructs (`substr`, `index`, `sub`, `sprintf`, user functions), which the matrix will confirm |
| `sort -t TAB -k1,1nr` and `head -n` | lab on macOS (BSD) only; GNU and BusyBox runs pending; ties between equal counts are unspecified, so the lab uses distinct counts |
| uutils | not tested, no claim |

The bpftrace row is outside this table because there is no portability to describe: it is Linux only, and "bpftrace is a high-level tracing language for Linux" (`bpftrace.adoc`).
Distribution packages lag the docs, and the README says to "verify `bpftrace --version` when referencing documentation" (README, Quick Start).

## Worked example

The [lab](../labs/20-bpftrace-one-liners/) has three scripts and a bats file.
`btl` is the catalog launcher, `bthist` summarizes bpftrace's text output with awk, `sort` and `head`, and `quote-probe` hands one program to a bpftrace stub in six different ways.
The tests use a stub `bpftrace` that records its argv and stdin, kept in a directory whose name contains a space, so they prove what the shell delivers and not that a kernel accepts the text.

Simplified excerpt of `btl run`, the part that turns validated options into an argument vector and executes it:

```sh
set -- "$BPFTRACE"
if [ -n "$pid" ]; then set -- "$@" -p "$pid"; fi
set -- "$@" -e "$text interval:s:$secs { exit(); }"
if [ -n "$bytes" ]; then set -- "$@" "$bytes"; fi
if [ "$dry" = 1 ]; then
  i=0
  for arg in "$@"; do
    printf 'argv[%d]=%s\n' "$i" "$arg"
    i=$((i + 1))
  done
  exit 0
fi
preflight
exec "$@"
```

Every option is checked before this point: `-p`, `-t` and `-m` must be positive decimals without leading zeros and under a bound, and `-k` must match `[A-Za-z0-9_.-]`, not start with `-`, and be at most 15 characters, so `-k 'x" || 1 == 1 || comm == "y'` exits 64 and prints nothing.

Simplified excerpt of `quote-probe`, the two modes that differ only in the quoting:

```sh
# single: the shell delivers $1 untouched, and bpftrace reads it as the positional parameter 1234
"${BPFTRACE}" -e 'tracepoint:syscalls:sys_enter_openat /pid == $1/ { printf("%s\n", str(args.filename)); }' 1234
# double: the shell expands $1 itself, to the script's own first argument
"${BPFTRACE}" -e "tracepoint:syscalls:sys_enter_openat /pid == $1/ { printf(\"%s\n\", str(args.filename)); }" 1234
```

Simplified excerpt of `bthist`, the percentile rule (the first bucket whose cumulative count reaches the percentage of the total, in integer arithmetic):

```awk
function pick(pct,   j, cum) {
  cum = 0
  for (j = 1; j <= nb; j++) {
    cum += cnt[j]
    if (cum * 100 >= pct * total) return j
  }
  return nb
}
```

What the lab asserts, with the output it captured on 2026-11-29 (the lab's fixtures are the tutorial's printed output, not a live run):

```text
$ btl run -n -p 1234 -t 5 readsize
argv[0]=bpftrace
argv[1]=-p
argv[2]=1234
argv[3]=-e
argv[4]=tracepoint:syscalls:sys_exit_read { @bytes = hist(args.ret); } interval:s:5 { exit(); }

$ btl run -n -m 4096 blocksize
argv[0]=bpftrace
argv[1]=-e
argv[2]=tracepoint:block:block_rq_issue /args.bytes > $1/ { @ = hist(args.bytes); } interval:s:10 { exit(); }
argv[3]=4096

$ BTL_OS=Darwin btl run syscalls
btl: bpftrace needs Linux; this is Darwin          (exit status 69)

$ bthist hist fixtures/readlat.txt
name            total  p50         p90          p99         max       p99_lo
@ns[snmp-pass]  374    [16k, 32k)  [64k, 128k)  [512k, 1M)  [1M, 2M)  524288

$ bthist top 2 fixtures/syscount.txt
125  @  sshd
96   @  snmp-pass
```

The real output separates columns with single tabs, shown here as aligned spaces.
Reading the read-latency result: of 374 reads, 186 (just under half) completed below 16k ns and half had completed by the top of the `[16k, 32k)` bucket, 90 percent by the top of `[64k, 128k)`, and the p99 sits in `[512k, 1M)`.
The distribution is bimodal, with peaks at `[512, 1k)` (125 reads) and `[32k, 64k)` (144 reads), so the median lands in a bucket between the modes that holds only 3 reads and describes almost none of them, and the p99 bucket starts 32 times above the median bucket's lower bound.
A power-of-two bucket is a factor of two wide, so quote the bucket, not a point value.

## Pitfalls

> [!warning] A double-quoted program
> Trigger: `bpftrace -e "tracepoint:syscalls:sys_enter_read /pid == $1/ { @ = count(); }"`.
> Symptom: the shell expands `$1` (empty, or the script's own argument), so bpftrace sees `/pid == /` or `/pid == double/` and reports a parse error, or worse a valid but different program such as an injected `1 || 1`.
> Fix: single quotes for the program, `-p PID` or a positional parameter after it, and a quoted here-document for long text (POSIX.1-2024 XCU 2.2.2, 2.2.3, 2.7.4; lab modes `single`, `double`, `stdin-quoted`, `stdin-unquoted`).

> [!warning] An unquoted probe glob
> Trigger: `bpftrace -l tracepoint:syscalls:sys_enter_*` typed or scripted without quotes.
> Symptom: in native zsh `zsh: no matches found` and the command never runs; in bash and other POSIX shells the pattern passes through, until a file in the current directory matches and the shell substitutes its name for the pattern, which makes the command work in one directory and fail in another.
> Fix: quote every probe pattern, as the tutorial does (POSIX.1-2024 XCU 2.14.3; lab tests on both outcomes).

> [!warning] echo as a program builder
> Trigger: `echo 'BEGIN { printf("hello\n"); }' > prog.bt` or piped to `bpftrace -`.
> Symptom: in dash and native zsh the `\n` inside the string becomes a real newline, and bpftrace reports an unterminated string (its v0.27.1 parser raises `unterminated string` on a newline inside a string literal, `src/parser.cpp`), while the same line works in bash 3.2 (measured).
> Fix: `printf '%s\n' 'program'` or a quoted here-document (POSIX.1-2024 XCU echo leaves backslashes implementation-defined; lab mode `echo` against mode `printf`).

> [!warning] An unbounded run
> Trigger: a one-liner started in a terminal that is then closed, or in a session nobody remembers.
> Symptom: tracing continues until the process dies, the maps keep growing toward `max_map_keys`, and the overhead is paid for hours.
> Fix: end every run with `interval:s:N { exit(); }` (tutorial lesson 8), wrap with `timeout`, or run under `systemd-run` and stop the unit (`language.md`, Systemd support, available when bpftrace was built with `-DENABLE_SYSTEMD=1`); bpf(2) says programs are unloaded when the loading process exits.

> [!warning] Attaching to everything
> Trigger: `kprobe:*`, `kprobe:tcp_*` on a busy host, or a wildcard that expands to thousands of functions.
> Symptom: slow start, high overhead, and in the docs' words "can incur high performance overhead or even freeze/crash the system" when `max_probes` is raised (`language.md`, max_probes); also some functions cannot be probed at all, because Kprobes keeps a blacklist (`kprobes.rst`, Blacklist).
> Fix: count what the pattern matches with `bpftrace -l 'pattern' | wc -l` first, prefer tracepoints, and narrow the pattern.

> [!warning] A map that fills silently
> Trigger: `@[args.filename] = count()` on a server that opens millions of distinct paths, or `@start[tid]` without the matching `delete`.
> Symptom: counts that stop growing at 4096 keys, possibly with no error on your version, because "using the default can lead to lost map update events (if the map is full)".
> Fix: key by something bounded (`comm`, `pid`, a status), delete per-event state as lesson 7 does, declare the map with an explicit size (`let @a = lruhash(100);` evicts approximately least recently used keys), and raise `max_map_keys` knowingly.

> [!warning] Version drift in a snippet
> Trigger: pasting a snippet written for another bpftrace.
> Symptom: `args->filename` fails on a current release because the syntax moved to `args.filename` in 0.19 (CHANGELOG 0.19.0: "Make `args` a structure (instead of a pointer)"); `args` for tracepoints needs BTF since 0.25.0, so a kernel without BTF needs `BPFTRACE_BTF` pointing at a BTF file; a probe that is missing now stops the run instead of warning (0.24.0); `max_strlen` was 64 and is now 1024; the default SIGUSR1 map dump is gone since 0.22.
> Fix: record `bpftrace --version` in the runbook, and test the snippet with `--dry-run` on the target before the incident (migration guide; CHANGELOG 0.22.0 through 0.27.1).

> [!warning] Reading the banner as data
> Trigger: a script that greps or parses bpftrace output and runs `2>&1`.
> Symptom: `Attached 2 probes` and warnings land in the data stream, and the parse miscounts, but only on 0.24 and later, where those messages moved to stderr.
> Fix: parse only lines you recognize (as `bthist` does), keep stderr separate, and use `-q` or `-f json` when a machine reads the output.

> [!warning] system() fed by event data
> Trigger: `system("cat %s", str(args.filename))` or any `system()` whose format arguments come from the traced system.
> Symptom: the command runs "with the same privileges as bpftrace" (`stdlib.md`, system), which is "usually root" (`bpftrace.adoc`, `-c`), and it "blocks execution of the processing threads which can lead to missed events"; the formatted string reaches a shell, because bpftrace v0.27.1 runs it as `sh -c STRING` through `exec_system()` (`src/async_action.cpp`, `src/util/system.cpp`), so a file named by an attacker with `;` or `$(...)` in it becomes shell code in a root command.
> Fix: do not use `--unsafe` for one-liners, never format untrusted data into a command, and collect with `printf` and act in a separate reviewed step (`stdlib.md`, system).

## Security and robustness

- Privilege: run with the narrowest grant that works, CAP_BPF plus CAP_PERFMON on Linux 5.8 and later (capabilities(7)), and leave `kernel.unprivileged_bpf_disabled` at 1 or 2 so that other users cannot load BPF at all (`sysctl/kernel.rst`).
  `perf_event_paranoid` defaults to 2 and CAP_PERFMON is the intended way around it (`sysctl/kernel.rst`).
- Attack surface: the verifier is the boundary between a loaded program and the kernel, and its bugs are local privilege escalations: NVD records CVE-2021-3490 ("The eBPF ALU32 bounds tracking for bitwise ops (AND, OR and XOR) ... did not properly update 32-bit bounds, which could be turned into out of bounds reads and writes ... and therefore, arbitrary code execution", fixed in v5.13-rc4) and CVE-2022-23222 (pointer arithmetic on `*_OR_NULL` pointer types, "through 5.15.14").
  The mitigation that matters operationally is not exposing unprivileged BPF, and patching the kernel.
- Unsafe operations: `--unsafe` enables `system()`, `signal()` and similar calls and loosens kprobe checks (`bpftrace.adoc`, `--unsafe`); `override()` needs a kernel built with `CONFIG_BPF_KPROBE_OVERRIDE` (`kernel/trace/bpf_trace.c`).
  A catalog wrapper should never pass `--unsafe`, and the lab asserts that none of its seven programs does.
- Data exposure: one-liners read other processes' file names, command lines and kernel memory.
  `str(args.filename)` and an `execve` trace print paths and arguments that can contain credentials, and the output goes wherever you redirect it.
  Treat the output as sensitive, keep it out of tickets and public repositories, and prefer aggregates (`count()`, `hist()`) to raw events.
  Kernel lockdown can refuse the underlying reads: `bpf_tracing_func_proto()` in `kernel/trace/bpf_trace.c` (master, as of 2026-11) returns no prototype for the legacy `probe_read` and `probe_read_str` helpers when `security_locked_down(LOCKDOWN_BPF_READ_KERNEL)` fails, on kernels built with `CONFIG_ARCH_HAS_NON_OVERLAPPING_ADDRESS_SPACE`.
- Robustness of the wrapper: validate before you build (digits only, no leading zeros, upper bounds, an allowlist for names), pass values as separate arguments, quote every expansion including the bpftrace path, never `eval`, and keep exit statuses distinct (64 bad input, 69 environment) from bpftrace's own.
  `exec` the launcher's last command so that signals reach bpftrace directly.
- Observer effect: a tracing one-liner is load on the system you are diagnosing.
  Bound the duration, start with the cheapest probe that answers the question, and measure its cost with `bpf_stats_enabled` before leaving it on.
- Test fixtures never contain a real secret; any credential-shaped string in a test must be an obviously invalid placeholder.

## The principal's view

The decision is not "how do I write the cleverest one-liner" but "what is the cheapest probe that can falsify my hypothesis, and who is allowed to attach it".
A one-liner is the right tool for an incident: it answers a specific question in minutes without a deploy, aggregates in the kernel so that it does not drown the host, and leaves nothing behind when it exits.
The cost is that it runs as root-equivalent code on a production kernel, with an overhead that scales with an event rate you may not know, and with syntax that changed between 0.19 and 0.27.

Policy follows from that.
Give on-call engineers a reviewed catalog like `btl` rather than a root shell: fixed programs, validated parameters, a mandatory time bound, no `--unsafe`, and a log of who ran what.
Promote a one-liner that you run twice into a versioned `.bt` file with a header like the tools in the repository (`tools/opensnoop.bt` states its usage, probes and origin), and a one-liner you need always-on into a reviewed libbpf or bcc tool with its own overhead budget.

Use something else when the question is different.
Use [[perf-from-the-Shell]] for statistical CPU profiles, which cost a fixed sampling rate instead of an event rate.
Use [[strace-for-Incidents]] when you need every syscall argument of one process and can afford stopping it.
Use [[Sixty-Second-Linux-Analysis]] and [[vmstat-iostat-and-mpstat]] first, because the cheapest tracer is the one you do not attach.
Use [[macOS-Diagnostics]] on a Mac.
Use [[Playbook-Diagnose-a-Production-Tail-Latency-Spike-with-eBPF-and-perf]] when the goal is a tail-latency diagnosis rather than a probe.
And do not use bpftrace on a kernel you cannot patch against the verifier CVEs above while untrusted users share it.

## Interview questions

> [!question] L5: Why does the tutorial put every bpftrace program in single quotes?
>
> > [!success]- Answer
> > Single quotes preserve the literal value of every character (POSIX.1-2024 XCU 2.2.2).
> > The program contains `$1`, `@`, `*`, `\n` and double-quoted strings, and each of those means something to bpftrace and something else to the shell.
> > In double quotes the shell would expand `$1` and `$#` before bpftrace starts, so the kernel program would silently be a different one.
> >
> > Follow-up: How do you get a single quote into the program, and when do you switch to a here-document instead?

> [!question] L5: What does `@start[tid] = nsecs` plus `/@start[tid]/` and `delete(@start, tid)` accomplish in the vfs_read latency one-liner?
>
> > [!success]- Answer
> > The map holds one start timestamp per in-flight thread, because a thread can run only one syscall at a time.
> > The predicate skips an exit whose entry was missed, since otherwise the program computes now minus zero.
> > The delete frees the key so the map stays under `max_map_keys` (4096 by default).
> >
> > Follow-up: What happens to the results if the map fills, and how would you notice?

> [!question] L5: Predict the output of `sh -c 'printf "%s\n" tracepoint:syscalls:sys_enter_*'` run in an empty directory, under bash, under native zsh, and when the directory holds a file named `tracepoint:syscalls:sys_enter_openat`
>
> > [!success]- Answer
> > Bash, dash and other POSIX shells print `tracepoint:syscalls:sys_enter_*`, because an unmatched pattern is left unchanged (POSIX.1-2024 XCU 2.14.3).
> > Native zsh prints `zsh:1: no matches found: tracepoint:syscalls:sys_enter_*` and runs nothing, while `zsh --emulate sh` prints the pattern.
> > With the file present, every shell prints `tracepoint:syscalls:sys_enter_openat`, including zsh, because the pattern now matches.
> >
> > Follow-up: What is the one change that makes the result identical in every shell and directory?

> [!question] L6: Debug this script: what is wrong, and how would you fix it?
> ```sh
> #!/bin/sh
> pid=$1
> bpftrace -e "tracepoint:syscalls:sys_enter_read /pid == $pid/ { @ = count(); }"
> ```
>
> > [!success]- Answer
> > An empty `$1` yields `/pid == /` and a compile error, and `1 || 1` yields a valid program that traces every process.
> > The text is spliced from unvalidated input into a program that runs as root, and the run has no end.
> > Validate that `$1` is a positive integer under 4194304, then pass it as `-p "$pid"` or as a positional parameter after a single-quoted program, and add `interval:s:10 { exit(); }`.
> >
> > Follow-up: Why does the lab wrapper reject a leading-zero value such as 007 instead of passing it through?

> [!question] L6: Why does `bpftrace -e '... @[comm] = count(); ...' | grep sshd` print nothing for minutes?
>
> > [!success]- Answer
> > A map is printed only when bpftrace exits (`bpftrace.adoc`, Synopsis), so there is nothing to grep until the run ends.
> > Print on a timer instead: `interval:s:10 { print(@); clear(@); }`, or bound the run and read the final output.
> > Banner lines on 0.24 and later go to stderr, so they do not reach the grep, but on older versions they would.
> >
> > Follow-up: Why `clear(@)` after `print(@)` in that timer probe?

> [!question] L6: When would you choose `kprobe:vfs_read` over `tracepoint:syscalls:sys_enter_read`, and what do you give up?
>
> > [!success]- Answer
> > A kprobe can attach to any kernel function, including paths no tracepoint covers, and sees the in-kernel call after other layers such as the page cache are involved.
> > You give up stability: function names and arguments change between kernels and there is no guarantee a kprobe survives an upgrade (tutorial lesson 6).
> > You also usually pay more per event, and an inlined or blacklisted function cannot be probed at all (`kprobes.rst`, Blacklist).
> >
> > Follow-up: How would you check that the function exists on the target kernel before the incident?

> [!question] L7+: How do you let on-call engineers run one-liners in production safely?
>
> > [!success]- Answer
> > Give them a reviewed catalog launcher rather than root: fixed programs, parameters validated and passed as arguments, a mandatory runtime bound, no `--unsafe`, and an audit record.
> > Grant CAP_BPF and CAP_PERFMON to the launcher's identity instead of full root where the kernel is 5.8 or later, and keep `unprivileged_bpf_disabled` at 1 or 2.
> > Require a measured overhead budget (`bpf_stats_enabled`, `run_time_ns` over `run_cnt`) for anything that attaches to a hot probe, and a kill switch that is just `kill` on the process.
> >
> > Follow-up: What would you refuse to put in the catalog, and why?

> [!question] L7+: A latency histogram shows the p99 in the `[512k, 1M)` bucket; what can and can you not conclude?
>
> > [!success]- Answer
> > You can conclude that at least 99 percent of the sampled events finished below one million nanoseconds and that the tail bucket starts 32 times (about one and a half orders of magnitude) above the lower bound of a median bucket `[16k, 32k)`.
> > You cannot quote a point value: each bucket is a factor of two wide, so the true p99 is anywhere in a 2x range, and `hist(n, k)` with more buckets per power of two is the way to tighten it (`stdlib.md`, hist).
> > You also cannot conclude anything about events that the probe missed, such as entries lost to a full map or exits seen without an entry.
> >
> > Follow-up: How would you separate a slow tail caused by queueing from one caused by the work itself?

> [!question] L7+: Estimate the overhead of `tracepoint:raw_syscalls:sys_enter { @[comm] = count(); }` on a host doing 2 million syscalls per second, and how you would verify it.
>
> > [!success]- Answer
> > The model is events per second times per-event cost: 2 million events at, say, 100 nanoseconds each is 0.2 CPU seconds per second, or 20 percent of one core, and the 100 is an assumption to be replaced by a measurement.
> > Measure with `sysctl kernel.bpf_stats_enabled=1`, run the one-liner for a bounded interval, read `run_time_ns` and `run_cnt` from `bpftool prog show`, divide, and reset the sysctl.
> > Compare an application-level latency or throughput metric with and without the probe, because the kernel's per-program statistic omits cache and scheduling side effects.
> >
> > Follow-up: What do you change if the number is too high but you still need the data?

## Related

Prerequisites: [[perf-from-the-Shell]]

Next: [[Log-Triage-Pipelines]]

See also: [[eBPF-bpftrace-ftrace-uprobes-and-USDT]], [[Playbook-Diagnose-a-Production-Tail-Latency-Spike-with-eBPF-and-perf]]

## Further reading

- bpftrace, The One-Liner Tutorial (https://github.com/bpftrace/bpftrace/blob/v0.27.1/docs/tutorial_one_liners.md): twelve lessons by Brendan Gregg that are the canonical one-liner set and the source of every program above.
- bpftrace, The Language (https://github.com/bpftrace/bpftrace/blob/v0.27.1/docs/language.md): probes, predicates, positional parameters, config variables with their defaults, and map semantics.
- bpftrace, Standard Library (https://github.com/bpftrace/bpftrace/blob/v0.27.1/docs/stdlib.md): exact semantics of `count`, `hist`, `lhist`, `exit`, `system`, `signal` and the unsafe marks.
- bpftrace(8) (https://github.com/bpftrace/bpftrace/blob/v0.27.1/man/adoc/bpftrace.adoc): every flag, including `-p`, `-c`, `--dry-run`, `--info`, `--unsafe`, `-f` and `-B`.
- bpftrace CHANGELOG and migration guide (https://github.com/bpftrace/bpftrace/blob/master/docs/migration_guide.md): the dated record of the syntax and behavior changes that break pasted snippets.
- POSIX.1-2024 Shell Command Language, quoting and expansions (https://pubs.opengroup.org/onlinepubs/9799919799/utilities/V3_chap02.html): sections 2.2.2, 2.2.3, 2.7.4 and 2.14.3, the rules that decide what bpftrace receives.
- POSIX.1-2024 echo (https://pubs.opengroup.org/onlinepubs/9799919799/utilities/echo.html): why backslashes make `echo` unsafe for program text.
- Linux Documentation/trace/kprobes.rst (https://github.com/torvalds/linux/blob/v7.3/Documentation/trace/kprobes.rst): the kprobe blacklist and the probe overhead figures.
- Linux Documentation/admin-guide/sysctl/kernel.rst (https://github.com/torvalds/linux/blob/v7.3/Documentation/admin-guide/sysctl/kernel.rst): `unprivileged_bpf_disabled`, `perf_event_paranoid`, `bpf_stats_enabled`.
- bpf(2) (https://man7.org/linux/man-pages/man2/bpf.2.html) and capabilities(7) (https://man7.org/linux/man-pages/man7/capabilities.7.html): program lifetime and the CAP_BPF and CAP_PERFMON split.
- NVD CVE-2021-3490 and CVE-2022-23222 (https://nvd.nist.gov/vuln/detail/CVE-2021-3490): the verifier bugs that define the threat model for allowing BPF at all.
