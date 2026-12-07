---
type: playbook
track: [sde, distinguished, low-latency]
level:
status: solid
last_reviewed:
sources:
  - "https://raw.githubusercontent.com/strace/strace/master/doc/strace.1.in"
  - "https://raw.githubusercontent.com/strace/strace/master/NEWS"
  - "https://raw.githubusercontent.com/strace/strace/master/src/strace.c"
  - "https://raw.githubusercontent.com/strace/strace/master/src/filter_seccomp.c"
  - "https://raw.githubusercontent.com/strace/strace/master/src/syscall.c"
  - "https://man7.org/linux/man-pages/man2/ptrace.2.html"
  - "https://man7.org/linux/man-pages/man2/seccomp.2.html"
  - "https://man7.org/linux/man-pages/man5/proc_pid_syscall.5.html"
  - "https://man7.org/linux/man-pages/man7/vdso.7.html"
  - "https://raw.githubusercontent.com/torvalds/linux/master/kernel/ptrace.c"
  - "https://raw.githubusercontent.com/torvalds/linux/master/include/linux/ptrace.h"
  - "https://raw.githubusercontent.com/torvalds/linux/master/include/linux/entry-common.h"
  - "https://raw.githubusercontent.com/torvalds/linux/master/Documentation/admin-guide/LSM/Yama.rst"
  - "https://raw.githubusercontent.com/torvalds/linux/master/tools/perf/Documentation/perf-trace.txt"
  - "https://raw.githubusercontent.com/moby/profiles/main/seccomp/default.json"
  - "https://www.brendangregg.com/blog/2014-05-11/strace-wow-much-syscall.html"
  - "https://pubs.opengroup.org/onlinepubs/9799919799/utilities/V3_chap02.html"
---

# strace for Incidents

> [!summary] Claim
> `strace` turns a hung or misbehaving Linux process into a readable list of the questions it asked the kernel and the answers it got, but it works by stopping the process twice per system call, so during an incident it is a bounded, preflighted, filtered probe and never an always-on monitor.

Part of [Observability and Incident Response](README.md) in [Shell and Unix Engineering](../README.md).

## TL;DR

- Mechanism: `strace` is a `ptrace(2)` tracer; the kernel stops the tracee at every system call entry and exit, wakes the tracer through `waitpid(2)`, and the tracer reads registers and memory before it restarts the tracee (ptrace(2), "Syscall-stops").
- Rule: look before you attach (`/proc/PID/syscall`, the process state, the preflight), then attach with `-f`, a time bound, a filter, and `-o FILE`, and read the log with a summary first and the raw lines second.
- Trap: the cost is per system call, not per second, so a process that makes millions of calls per second can slow by orders of magnitude (Gregg measured 442x on a worst-case `dd` in 2014), and `-T` times are inflated by the tracing itself.
- Portability: `strace` is Linux-centric `ptrace` tooling; macOS has no `strace` (the nearest is the DTrace script `dtruss`, which needs root), BusyBox ships none, and inside a container it needs `CAP_SYS_PTRACE` plus a seccomp profile that allows `ptrace`.
- When not to use it: on a latency-critical process in production, or for anything the process does without a system call (vDSO time reads, CPU spin, lock contention in user space); reach for [[perf-from-the-Shell]] or [[bpftrace-One-Liners]] instead.

## Mental model

```mermaid
flowchart LR
  T["Tracee thread<br/>runs user code"] -->|"syscall instruction"| K["Kernel entry work<br/>SYSCALL_WORK_SYSCALL_TRACE"]
  K -->|"ptrace_notify SIGTRAP"| S1["Enter stop<br/>tracee in TASK_TRACED"]
  S1 -->|"waitpid returns"| R["strace<br/>reads regs and memory<br/>decodes and prints"]
  R -->|"PTRACE_SYSCALL"| X["Kernel runs the call<br/>may block for seconds"]
  X --> S2["Exit stop<br/>return value and errno"]
  S2 -->|"waitpid returns"| R2["strace<br/>prints result and time"]
  R2 -->|"PTRACE_SYSCALL"| T
  F["--seccomp-bpf<br/>filter returns RET_TRACE<br/>only for traced calls"] -.->|"skips both stops<br/>for other calls"| K
```

The tracee runs until it executes a system call, and on a traced task the kernel entry path sees the trace work flag and calls `ptrace_report_syscall`, which raises a `SIGTRAP` stop for the tracer.
The tracee sleeps in a ptrace-stop while `strace` wakes from `waitpid`, copies the arguments out of the tracee's registers and memory, formats the line, and restarts the tracee with `PTRACE_SYSCALL`.
The kernel then executes the real call, which can block for as long as it likes, and the tracee stops a second time at exit so `strace` can read the return value and compute the `-T` duration.
With `--seccomp-bpf` a seccomp filter returns `SECCOMP_RET_TRACE` only for the calls you asked to see, so the dashed edge skips both stops for every other call, which is the single biggest lever on overhead.

## How it works

### The ptrace contract

A tracer attaches in one of three ways: the child calls `PTRACE_TRACEME` and execs, or the tracer uses `PTRACE_ATTACH` or `PTRACE_SEIZE` on an existing process (ptrace(2), DESCRIPTION).
`PTRACE_ATTACH` sends the tracee a `SIGSTOP` that "will not necessarily have stopped by the completion of this call"; `PTRACE_SEIZE` (Linux 3.4) does not stop the process, reports group-stops as `PTRACE_EVENT_STOP`, and is the only mode that accepts `PTRACE_INTERRUPT` (ptrace(2), `PTRACE_ATTACH`, `PTRACE_SEIZE`).
`strace` prefers seize: its `ptrace_attach_or_seize` issues `PTRACE_SEIZE` followed by `PTRACE_INTERRUPT`, and falls back to `PTRACE_ATTACH` when a self-seize probe at startup shows seize is unsupported (strace.c, `ptrace_attach_or_seize`, `test_ptrace_seize`).
The options `strace` sets by default are `PTRACE_O_TRACESYSGOOD | PTRACE_O_TRACEEXEC | PTRACE_O_TRACEEXIT` (strace.c, `ptrace_setoptions`), and `-f` adds the fork, vfork, and clone options so children are traced from their first instruction.
`PTRACE_O_TRACESYSGOOD` makes syscall stops report `SIGTRAP | 0x80`, which is how the tracer tells them from a real `SIGTRAP`; ptrace(2) calls it "the recommended method" because it is reliable and costs nothing.

A tracee has at most one tracer.
The kernel refuses a second attach with `-EPERM` when `task->ptrace` is already set, and `ptrace_attach` also refuses kernel threads, a task in the caller's own thread group, and an exiting task (kernel `kernel/ptrace.c`, `ptrace_attach`).
The tracer's pid is visible as `TracerPid:` in `/proc/PID/status`, and recent `strace` reads it to explain a failed attach: "Process N is already being traced by pid M" (strace.c, `diagnose_attach_eperm`).
That is why `strace -p` fails under a debugger, under another `strace`, and under some security agents.

### Syscall-stops: why the cost is per call

If the tracee was restarted with `PTRACE_SYSCALL`, it stops "just prior to entering any system call" (syscall-enter-stop) and again "when the system call is finished" (syscall-exit-stop), and the tracer cannot tell the two apart except by keeping count (ptrace(2), "Syscall-stops").
In the kernel the entry stop comes from `syscall_enter_from_user_mode_work`, whose helper `syscall_trace_enter` checks `SYSCALL_WORK_SYSCALL_TRACE` and calls `arch_ptrace_report_syscall_permit_entry`, and a comment there notes seccomp runs "after ptrace, to catch any tracer changes" (`include/linux/entry-common.h`).
The report itself is `ptrace_report_syscall`, which calls `ptrace_notify(SIGTRAP | ((ptrace & PT_TRACESYSGOOD) ? 0x80 : 0), message)` (`include/linux/ptrace.h`).
`ptrace_notify` parks the tracee until the tracer restarts it.
So one traced call costs two stops, each needing a context switch to `strace`, register reads, memory reads for string and structure arguments, formatting, a `write`, and a restart: every call pays this, whether or not the line is printed, unless seccomp filtering excludes it.
Newer `strace` fetches syscall data with the single request `PTRACE_GET_SYSCALL_INFO` when the kernel has it, which is Linux 5.3 and later (ptrace(2)); `strace` gained that path in 4.26 (2018-12-26) (strace NEWS).

### Seccomp-bpf mode

`--seccomp-bpf` installs a filter in the tracee whose program returns `SECCOMP_RET_TRACE` for the syscalls in the trace set and `SECCOMP_RET_ALLOW` for everything else (strace `filter_seccomp.c`).
`SECCOMP_RET_TRACE` notifies a ptrace tracer that requested `PTRACE_O_TRACESECCOMP`; with no tracer the call fails with `ENOSYS` (seccomp(2), `SECCOMP_RET_TRACE`).
`strace` restarts with `PTRACE_CONT`, not `PTRACE_SYSCALL`, except at the exit of a traced call (strace `filter_seccomp.c`, `seccomp_filter_restart_operator`), so untraced calls cost nothing and traced calls cost an event stop plus an exit stop.
The constraints are documented: it needs `-f` to take effect, is incompatible with `--syscall-limit` and `-b`, does not apply to `-p` attached processes, implies `--kill-on-exit` when not attaching, and cannot see calls that another filter kills or disables first, because those carry a higher precedence than `SECCOMP_RET_TRACE` (strace(1), `--seccomp-bpf`).
It was added in strace 5.3 (NEWS, 2019-09-25).
The practical rule: when you can start the process under `strace` (a reproduction, a canary, a test), use `-f --seccomp-bpf -e trace=...`; when you must attach to a live process, `--seccomp-bpf` is unavailable and the filter must be narrow in time instead.

### What gets decoded and what is invisible

`strace` prints the call name, decoded arguments, and the return value, with `errno` symbol and text appended on failure; the man page's example is `open("/foo/bar", O_RDONLY) = -1 ENOENT (No such file or directory)`, and a modern libc shows the same failure as `openat(AT_FDCWD, ...)` (strace(1), DESCRIPTION).
Output arguments are not dereferenced when the call fails, so you see the raw pointer instead (strace(1), `lstat` example).
Strings are cut at `-s` bytes, default 32, but "filenames are not considered strings and are always printed in full" (strace(1), `-s`).
A call that is in flight when another thread or process logs is printed as `name(args <unfinished ...>` and completed later as `<... name resumed>) = ret`, so reading a multithreaded log means joining halves by pid (strace(1), DESCRIPTION; the lab's `strace-triage.sh` does this).
A restartable call interrupted by a signal shows `= ? ERESTARTSYS (To be restarted)` followed by the signal line and the re-executed call (strace(1), DESCRIPTION).

Things `strace` cannot show are as important as the things it can:

- vDSO calls: "symbols (system calls) that are exported by the vDSO will not appear in the trace output", so a hot `clock_gettime` or `gettimeofday` is silent (vdso(7), "strace(1), seccomp(2), and the vDSO").
- User-space work: a spin loop, a mutex fast path, a page fault, and all computation make no system call and so produce no stops.
- Anything under another seccomp filter's higher-precedence action when `--seccomp-bpf` is used (see above).

### Timing and summaries

`-T` appends the time between the beginning and end of each call, `-tt` the wall clock with microseconds, `-ttt` epoch seconds, and `-r` the gap from the previous call's start, all in microseconds by default (strace(1)).
`-c` counts calls, errors, and time per syscall and prints a table at exit; the time it reports is system time, not wall time, unless you add `-w` (strace(1), `-c`, `-w`), and `-C` prints both the stream and the table.
The `-O` option and a default heuristic subtract the tracer's own overhead from `-c` figures, but the heuristic is only as accurate as a comparison with `time(1)` of the untraced command, which is the check the man page itself suggests (strace(1), `-O`).
Brendan Gregg's summary of the limit stands: strace "is not so good at determining performance issues involving latency", because it distorts time so severely (blog, 2014-05-11).

### Filtering is how you stay alive

The filters, oldest to newest in the sense that matters for portability:

- `-e trace=SET` selects syscalls by name or class; classes got a `%` prefix in 4.17 (2017-05-24), and the unprefixed form is deprecated but still works (NEWS 4.17).
- `-e status=successful|failed` and its short forms `-z` and `-Z` arrived in 5.2 (2019-07-12) (NEWS 5.2); they hold a line back until the call returns, so "the chronological order of events may not be preserved" (strace(1), `status`).
- `-P PATH` traces only calls that touch a path and `-y` prints the path behind each file descriptor, both from 4.7 (2012-05-02) (NEWS 4.7); `-yy` adds protocol and address information for sockets (4.10, 2015-03-06) (NEWS).
- `-e signal=SET`, `-e read=FDS`, and `-e write=FDS` control signal lines and full data dumps of descriptors.
- `--syscall-limit=N` detaches after `N` captured calls (6.3, 2023-05-08) and `--kill-on-exit` sets `PTRACE_O_EXITKILL` so tracees die with the tracer (6.6, 2023-10-31) (NEWS).
- `-Y` prints process names beside pids (5.15, 2021-12-01) (NEWS).

Which release your host has decides what you can type; check `strace -V` first, and prefer the old spellings in runbooks that must run on an old distribution.
The reference used for option text here is the `strace` development tree as of 2026-11, whose newest release is 7.3 (2026-10-22) (NEWS).

### Attach permission

`strace -p` needs a `PTRACE_MODE_ATTACH_REALCREDS` access check to pass (ptrace(2)).
Before that check `ptrace_attach` refuses kernel threads and any task in the caller's own thread group (`kernel/ptrace.c`, `ptrace_attach`).
The access check itself, in order: allow the caller's own thread group; deny unless the target's real, effective, and saved-set user and group ids all match the caller's real ids or the caller has `CAP_SYS_PTRACE` in the target's user namespace; deny a non-dumpable target unless the caller has that capability; then ask the security modules, where commoncap also wants the caller's permitted capabilities to cover the target's (ptrace(2), "Ptrace access mode checking", steps 1 to 5).
The Yama module adds `/proc/sys/kernel/yama/ptrace_scope`, available since Linux 3.4: `0` classic, `1` restricted (the default value per the man page) where the target must be a descendant of the caller or the caller needs `CAP_SYS_PTRACE`, `2` admin-only, where every attach and even tracing a child that calls `PTRACE_TRACEME` needs `CAP_SYS_PTRACE`, and `3` no attach, which "cannot be changed" once written (ptrace(2); `Yama.rst`).
A target can opt in a debugger with `prctl(PR_SET_PTRACER, pid)` (`Yama.rst`).
Creating a user namespace "effectively removes the protection offered by Yama" (ptrace(2)), which is why rootless containers behave differently from the host.

`strace` runs the same logic in reverse when an attach fails with `EPERM`: it checks for an existing tracer, then whether the target is owned by another user, then hints at the Yama scope (strace.c, `diagnose_attach_eperm`, `hint_yama`).
It tests `CAP_SYS_PTRACE` by reading `CapEff` from `/proc/self/status` and shifting bit 19 (strace.c, `has_cap_sys_ptrace`).
The lab's `strace-preflight.sh` is that logic run before you spend an incident minute on it.

In a container the call must also pass the runtime's seccomp profile.
Docker's default profile (moby `default.json`) allows `ptrace` unconditionally only on kernels 4.8 and later and otherwise only when the container has `CAP_SYS_PTRACE` (as of the file fetched 2026-11).
Inside a PID namespace the pid you pass to `-p` is the one visible there; `--decode-pids=pidns` prints pids in `strace`'s own namespace when the tracee lives in another (strace(1)).

### Side effects on the tracee

- Attach can interrupt a non-restartable call with a spurious `EINTR` that the program may not handle (strace(1), NOTES).
- Setuid programs run without their effective privileges while traced, unless `strace` itself is installed setuid (strace(1), BUGS and SETUID INSTALLATION).
- Without `-D`, the parent-child relationship is not preserved, so `getppid` and signal-stop notifications to the real parent change (strace(1), DIAGNOSTICS).
- When `-o FILE` is combined with running a command, `strace` ignores `SIGHUP`, `SIGINT`, `SIGQUIT`, `SIGPIPE`, and `SIGTERM`, because the default interrupt mode is "never" there; with `-p`, or without `-o`, it installs handlers that detach cleanly (strace.c, option setup near `INTR_NEVER`; strace(1), `-I`).
- Descendants "may be left running after strace is terminated by an interrupt signal"; `--kill-on-exit` prevents that (strace(1), BUGS).
- For a target in uninterruptible sleep (`D` state), `PTRACE_SEIZE` itself returns at once, because `ptrace_attach` waits on `JOBCTL_TRAPPING` only for a target that was already group-stopped (`kernel/ptrace.c`, `ptrace_set_stopped`), so any wait happens afterwards in `strace`'s `waitpid` for the `PTRACE_INTERRUPT` stop.

### Tampering

`--inject=SET:error=ERRNO:when=EXPR` replaces the syscall number with -1 and returns the chosen `errno`, `retval=` injects a success value, `delay_enter=` and `delay_exit=` add latency, and `poke_enter=` and `poke_exit=` rewrite memory or, in the development tree, argument values (strace(1), Tampering; the argument-value form is in the unreleased NEWS section).
The `when` expression takes `first..last+step`, with ranges 1..65535 for `first` and `step` and 1..65534 for `last`, and `errno` may be a name or a number from 1 to 4095 (strace(1)).
This is a fault-injection tool: it is how you rehearse "what does this service do when `connect` returns `ECONNREFUSED` the third time" on a staging copy, and it is never something to run on a live production process.
Tampering arrived in 2016 per the man page's history, first as `-e fault=` in 4.15 (2016-12-14), and the qualifiers came one by one (`retval` and `signal` in 4.16, `delay_enter` and `delay_exit` in 4.22, `poke_enter` and `poke_exit` in 5.11) (NEWS).

### The incident procedure

1. Do not attach yet: read what the process says about itself.
   `/proc/PID/syscall` shows the call number, six argument registers, stack pointer, and program counter of the call it is in, `-1` plus two registers if blocked outside a call, or the word `running` (proc_pid_syscall(5)).
   Pair it with the state from [[ps-and-Process-States]] and the descriptors from [[lsof]].
2. Preflight with `strace-preflight.sh PID`, which answers "can I attach, and if not, why" from `/proc` alone.
3. Take a bounded census: `timeout -s INT 10 strace -f -c -p PID`.
   This costs the most per second but yields the shape: which calls dominate, which fail.
4. Narrow to one question with a filter and a log file: `strace -f -tt -T -yy -s 256 -e trace=%network -o FILE -p PID` or `-P /path` or `-Z` for failures only.
5. Triage the log with a summary before reading lines (`strace-triage.sh FILE`).
6. Detach, delete or lock down the log (it holds secrets), and write down the finding with the log excerpt that proves it.

Everything in steps 3 and 4 is "not run here": the sandbox for this note has no Linux kernel to trace.

## Numbers and limits

| Quantity | Value | Source and date |
| --- | --- | --- |
| Stops per traced syscall | 2 (enter and exit) | ptrace(2), "Syscall-stops" (man-pages, fetched 2026-11) |
| Worst-case slowdown, `dd bs=1 count=500k` | 0.103851 s untraced, 45.9599 s under `strace -eaccept` (so no line printed, yet every call stopped), "442x slower" | Gregg, 2014-05-11; `strace` 4.8 era per the same page, not measured here |
| Traced throughput implied by that run | about 22,000 syscalls/s, about 45 us per call | derived: 512000 reads plus 512000 writes = 1,024,000 calls in 45.9599 s; arithmetic on Gregg's figures, not a measurement here |
| Gregg's blanket warning | "slowing the target application by over 100x" in the worst case | Gregg, 2014-05-11, same page |
| Default string limit `-s` | 32 bytes; file names never truncated | strace(1), `-s` (development tree, 2026-11) |
| Default return-value column `-a` | 40 | strace(1), `-a` |
| `-T`, `-r` default precision | microseconds | strace(1) |
| `--inject` ranges | `first` and `step` 1..65535, `last` 1..65534, `errno` 1..4095 | strace(1), Tampering |
| `--stack-trace-frame-limit` default | 256 frames | strace(1) |
| `PTRACE_SEIZE` | Linux 3.4 | ptrace(2) |
| `PTRACE_O_EXITKILL` | Linux 3.8 | ptrace(2) |
| `PTRACE_GET_SYSCALL_INFO` | Linux 5.3 | ptrace(2) |
| Yama `ptrace_scope` | since Linux 3.4; values 0 to 3; 1 is the default; 2 needs `CAP_SYS_PTRACE` even for `PTRACE_TRACEME` children; 3 is irreversible until reboot | ptrace(2); `Yama.rst` |
| Docker default seccomp and `ptrace` | allowed from kernel 4.8, else needs `CAP_SYS_PTRACE` | moby `profiles/seccomp/default.json`, fetched 2026-11 |
| `strace` releases of note | `-yy` 4.10, `%class` 4.17, `-z`/`-Z` 5.2, `--seccomp-bpf` 5.3, `-Y` 5.15, `--syscall-limit` 6.3, `--kill-on-exit` 6.6, latest 7.3 (2026-10-22) | strace NEWS, fetched 2026-11 |
| Fixture incident report | 19 calls, 6 errors, 2 pids, 1 signal | produced by the lab, `strace-triage.sh` on a hand-written log |

No overhead figure in this note was measured by the author; the lab runs no tracer on a kernel it can measure.

## Portability

The facts that matter to a shell user are which process you are really tracing and what the shell does around the tracer.

| Shell | Runs the last command of `-c` in place of the shell (`true; cmd`) | Runs a script with no shebang (ENOEXEC fallback) | Async list inherits `SIGINT` and `SIGQUIT` ignored |
| --- | --- | --- | --- |
| POSIX sh (spec) | not specified | required: shell runs it as if via a new shell (POSIX.1-2024 XCU 2.9.1.4) | required when job control is off (POSIX.1-2024 XCU 2.12) |
| macOS `/bin/sh` and `/bin/bash` 3.2.57 | forks (lab, run here) | runs (lab, run here) | ignored (shell matrix) |
| bash 5.3 | execs in place (lab, run here); bash 5.1 and later per the shell matrix, 4.4 and older fork | runs (lab, run here) | ignored (shell matrix) |
| zsh native | execs in place (lab, run here) | runs (lab, run here) | ignored (shell matrix) |
| `zsh --emulate sh` | execs in place (lab, run here) | runs (lab, run here) | ignored (shell matrix) |
| dash | release-dependent: 0.5.12 forks (shell matrix); 0.5.13.5 execs (lab, run here) | runs (lab, run here) | ignored (shell matrix) |
| ksh93 (macOS 93u+ 2012) | execs in place (lab, run here); ksh93 in general per the shell matrix | runs (lab, run here) | ignored (shell matrix) |
| mksh | forks (shell matrix) | runs (lab, shell matrix) | ignored for R59 2025/04/26, default for R59 2020/10/31 (shell matrix) |
| yash | execs in place (shell matrix) | runs (lab, shell matrix) | ignored (shell matrix) |
| posh | forks (shell matrix) | runs (lab, shell matrix) | default, not ignored (shell matrix) |
| BusyBox ash | execs in place (shell matrix) | runs (lab, shell matrix) | ignored (shell matrix) |

How to read it.
"Execs in place" means `$$` and `$!` name the final command's process, so `strace -p $$` from outside traces that command, not a shell; "forks" means the shell stays the parent and a plain `strace` on the shell without `-f` would see `clone` and `wait4` but never the command.
The ENOEXEC column matters because `strace` runs its command "directly without a shell", so a script with no shebang fails with `ENOEXEC` under `strace` even though the shell ran it fine; the lab proves both halves with a C probe that calls `execv` (strace(1), NOTES).
The signal column matters less than it looks: `strace` installs its own handlers for `SIGHUP`, `SIGINT`, `SIGQUIT`, `SIGPIPE`, and `SIGTERM` in interactive mode, overriding an inherited ignore (strace.c, `set_sighandler` calls), so a background `strace -p` started from a script can still be interrupted.

| Tool or platform | Linux (GNU userland) | macOS | BusyBox | Notes |
| --- | --- | --- | --- | --- |
| `strace` | the reference implementation (strace 7.3 current, as of 2026-11) | absent (checked on the build host: not installed, `strace-preflight.sh` reports `no-strace`) | no `strace` applet in BusyBox 1.37.0 (`busybox --list` in the Alpine 3.22 matrix image, checked 2026-11) | Linux `ptrace` based |
| `dtruss` | not applicable | `/usr/bin/dtruss`, a DTrace script by Gregg, "only users with root privileges can run" it (macOS `dtruss(1)`, version 0.80) | not applicable | no claim made about tracing under SIP |
| `perf trace` | "strace inspired" (kernel `perf-trace.txt`); "buffered" per Gregg, 2014-05-11 | not applicable | not applicable | see [[perf-from-the-Shell]] |
| `timeout` for bounding | GNU coreutils `timeout` | `/usr/bin/timeout` ships with macOS 27.3 (checked on the build host, as of 2026-11); older Macs may lack it | BusyBox 1.37.0 has a `timeout` applet (`busybox --list` in the Alpine matrix image) | the lab avoids it |
| `awk` for log triage | gawk, mawk, one-true-awk agree on the lab fixture where the build host has them | one-true-awk 20200816 agreed with gawk on the fixture (run here) | BusyBox awk agreed in both matrix images (lab, 2026-12-03) | the lab loops over every awk it finds |
| uutils coreutils | not checked | not checked | not applicable | no claim made |

BSD `truss` and `ktrace`/`kdump` are the native tools on the BSDs; this note did not fetch their pages and makes no claim about them.

## Worked example

The [lab](../labs/20-strace-for-incidents/) holds two scripts and a test file.
`strace-preflight.sh` decides whether an attach can succeed by reading `/proc`, and the tests run it against a fabricated `/proc` tree so every branch is exercised without ptrace.
`strace-triage.sh` summarizes an `strace -f -T` log.
Both run under every shell of both matrix images (2026-12-03), which forced two portability fixes: the preflight strips leading blanks with a loop instead of `${v%%[![:space:]]*}`, because posh 0.14.1 has no character classes in patterns and the class version left every `/proc` field empty, and the triage runs `$AWK` through `eval`, because native zsh does not split an unquoted `$AWK` such as `busybox awk` into a command and its argument.
`fixtures/incident.strace` is a hand-written log in strace's documented text format (it is not captured from a real run), shaped like a service that cannot find its config, retries a missing cache socket, and stalls on `fsync`.

Simplified excerpt of the preflight's capability test (the real function is in `strace-preflight.sh`); bit 19 is the top bit of the fifth hex digit from the right, so no arithmetic is needed:

```sh
has_cap_sys_ptrace() {
  _h=$(field "$proc/self/status" CapEff) || return 1
  _h=0000$_h
  _pre=${_h%????}
  _d=${_pre#"${_pre%?}"}
  case $_d in
    [89abcdefABCDEF]) return 0 ;;
    *) return 1 ;;
  esac
}
```

Preflight output captured on the build host (macOS, so there is no `strace`), and on a fabricated `/proc` tree with `CapEff` zero and `ptrace_scope` 1:

```text
$ ./strace-preflight.sh 2231
strace=missing
verdict=no-strace
$ echo $?
127

$ PROC_ROOT=$FAKE STRACE_BIN=/usr/bin/true ./strace-preflight.sh 2231
strace=/usr/bin/true
yama=1
cap_sys_ptrace=no
state=S
tracer=0
target_uid=501
verdict=blocked-yama
reason=ptrace_scope 1 needs CAP_SYS_PTRACE for a process that is not a descendant (or a target that called prctl PR_SET_PTRACER)
```

Triage of the fixture, captured by running the lab (`./strace-triage.sh fixtures/incident.strace`, the default `-n 10` and `-t 0.1`):

```text
summary: calls=19 errors=6 pids=2 signals=1 unparsed=0
== syscalls by total time (s)
  futex              calls=1     errors=0    total=2.600500 max=2.600500
  fsync              calls=1     errors=0    total=2.500123 max=2.500123
  nanosleep          calls=2     errors=0    total=2.000290 max=1.000150
  execve             calls=1     errors=0    total=0.000412 max=0.000412
  clone              calls=1     errors=0    total=0.000090 max=0.000090
  connect            calls=3     errors=3    total=0.000089 max=0.000031
  openat             calls=4     errors=3    total=0.000057 max=0.000020
  socket             calls=1     errors=0    total=0.000022 max=0.000022
  write              calls=1     errors=0    total=0.000015 max=0.000015
  read               calls=2     errors=0    total=0.000009 max=0.000009
  +2 more
== errors by errno
  ENOENT       6
== failed path calls (errno syscall count path)
  ENOENT   connect    3 /run/cache/cache.sock
  ENOENT   openat     2 /etc/orders/orders.toml
  ENOENT   openat     1 /etc/ld.so.preload
== slow calls (>= 0.1 s: time pid syscall)
  2.600500 pid=4102 futex
  2.500123 pid=4101 fsync
  1.000150 pid=4101 nanosleep
  1.000140 pid=4101 nanosleep
== signals received
  SIGALRM    1
== process exits
  pid=4101 +++ exited with 1 +++
  pid=4102 +++ exited with 1 +++
```

How to read it as an incident responder.
The `failed path calls` section is the answer: the service looked for `/etc/orders/orders.toml` twice and for the unix socket `/run/cache/cache.sock` three times, and every one failed with `ENOENT`, with a one-second `nanosleep` retry between the connects.
The `slow calls` section is mostly noise by design: `futex` and `nanosleep` are waits, so a long time there is the program sleeping, while the two-and-a-half-second `fsync` is a real storage stall worth a second look with [[vmstat-iostat-and-mpstat]].
Two numbers are kept honest by the tool: `unparsed=0` says every line was understood, and `(none)` appears for an empty section rather than blank space.

Real-strace commands for the same investigation (not run here, because this host has no `strace`; on a Linux host the lab's `live` test runs a one-line version of them and feeds the result to the triage):

```sh
# census: 10 s, all threads, summary only; -p mode handles SIGINT by detaching
timeout -s INT 10 strace -f -c -p "$pid"

# one question: which files and sockets, with fd paths, to a private log
umask 077
strace -f -tt -T -yy -s 256 -e trace=%file,%network -o "$log" -p "$pid"

# a reproduction you can start yourself: filtered stops only
strace -f --seccomp-bpf -e trace=%file -o "$log" ./orders --serve

./strace-triage.sh "$log"
```

## Pitfalls

> [!warning] Attaching to a hot process in production
> Trigger: `strace -p` on a service that makes tens of thousands of system calls per second, with no filter and no `--seccomp-bpf` (which cannot be used with `-p` anyway).
> Symptom: latency and throughput collapse for as long as the tracer is attached; Gregg's worst case was 442x slower and he warns of "over 100x" in the worst case (blog, 2014-05-11), and the strace man page states plainly that "a traced process runs more slowly" (strace(1), BUGS).
> Fix: take the `/proc/PID/syscall` look first, bound the attach to seconds, filter with `-e trace=`, prefer a canary or a reproduction started under `--seccomp-bpf`, and move to [[perf-from-the-Shell]] or [[bpftrace-One-Liners]] for anything that must run on a live critical process.

> [!warning] Reading `-T` as latency and blocking calls as the problem
> Trigger: sorting a `-T` log by time and blaming the top line.
> Symptom: `futex`, `poll`, `epoll_wait`, `nanosleep`, and `read` on a quiet socket lead the list, because the call is the program waiting, and the figures themselves are inflated by the stops (Gregg, 2014).
> Fix: look for calls that should be fast and are not (`fsync`, `openat`, `connect`), compare with `strace -c -w`, and confirm with an untraced `time(1)` as the man page suggests for `-O`.

> [!warning] Attach refused with `Operation not permitted`
> Trigger: another tracer owns the process, the target belongs to another user, `kernel.yama.ptrace_scope` is 1 or 2 without `CAP_SYS_PTRACE` (or 3 for anyone), or the container's seccomp profile drops `ptrace`.
> Symptom: `attach: ptrace(PTRACE_SEIZE, PID): Operation not permitted`, sometimes followed by the helpful lines `strace` prints from `TracerPid` or the scope (strace.c, `diagnose_attach_eperm`).
> Fix: run `strace-preflight.sh PID` first; become root or add `CAP_SYS_PTRACE` to the debug container; never "fix" it by lowering `ptrace_scope` fleet-wide, because scope 3 is irreversible until reboot and scope 0 re-opens the attack Yama was written to close (`Yama.rst`).

> [!warning] Forgetting `-f`
> Trigger: tracing a shell script, a forking server, or a thread pool with `strace` alone.
> Symptom: you see the parent's `clone` and `wait4` and none of the work, because "child processes" are only traced "as they are created" under `-f` (strace(1), `-f`); with `-p` on a multithreaded process, `-f` is also what attaches to all threads, not just one.
> Fix: use `-f` by default, `-ff -o FILE` to get a file per process and `strace-log-merge` to recombine, and remember that a shell that execs its last command in place changes which pid is the real worker (see Portability).

> [!warning] A conclusion from a call that is not there
> Trigger: "the process never calls `clock_gettime`" or "it does no I/O" from a clean-looking trace.
> Symptom: vDSO-exported calls never appear (vdso(7)), and a process that is spinning in user space shows no calls at all.
> Fix: state what the trace cannot see before concluding, cross-check with [[top-and-Load-Average]] CPU figures, and use a sampling profiler for CPU-bound behavior.

> [!warning] Default string truncation hides the payload
> Trigger: reading `read(3, "GET /api/orders HTTP/1.1\r\nHost: "..., 8192)` and assuming that is the whole request, or searching the log for a token that sits past byte 32.
> Symptom: the evidence is truncated at `-s`, default 32, while paths are always whole (strace(1), `-s`).
> Fix: raise `-s` to 256 or more for the question at hand, or dump specific descriptors with `-e write=FD`, and treat the resulting log as sensitive (see Security).

> [!warning] Signals ignored by a tracer in command mode
> Trigger: `timeout 10 strace -o FILE ./prog` or Ctrl-C on `strace -o FILE ./prog`.
> Symptom: `strace` does not stop, because `-o FILE` with a command defaults to interruptibility "never" and ignores `SIGINT` and `SIGTERM` (strace.c, signal setup near `INTR_NEVER`; strace(1), `-I`); the tracee may keep running after a forced kill (strace(1), BUGS).
> Fix: use `--kill-on-exit` so tracees die with the tracer, or `-I 2` if you want signals to interrupt, and bound `-p` attaches with `timeout -s INT`, which `strace` handles by detaching.

> [!warning] Scripts without a shebang under `strace`
> Trigger: `strace ./deploy` where `deploy` is an executable text file with no `#!` line.
> Symptom: the shell runs it fine, `strace` fails with `ENOEXEC`, because it executes the command "directly without a shell" (strace(1), NOTES; POSIX.1-2024 XCU 2.9.1.4 is the shell's fallback that `strace` does not share).
> Fix: write `strace -f sh ./deploy`, or add the shebang.

> [!warning] Attach artifacts blamed on the application
> Trigger: attaching to a process and then seeing it log `EINTR` errors or restart reads.
> Symptom: some non-restartable calls return a spurious `EINTR` on attach (strace(1), NOTES), and `PTRACE_ATTACH` sends the tracee a `SIGSTOP` (ptrace(2)), although recent `strace` prefers `PTRACE_SEIZE`, which does not stop the process.
> Fix: note the attach time in the incident log, and discount errors that begin exactly at attach.

> [!warning] Unfiltered log fills the disk that is already struggling
> Trigger: `-o /var/log/x.trace` on a busy process during a storage incident.
> Symptom: the log competes with the application for the same slow device, and the log grows at calls per second times bytes per line.
> Fix: write to tmpfs with a size limit, always bound by time or `--syscall-limit`, and filter at the source; `-o '|command'` (or `-o '!command'`) pipes the trace through a command such as a size-limiting `head -c` (strace(1), `-o`); once `head` exits and the pipe closes, `strace` run with a command ignores `SIGPIPE` (non-interactive mode), so the failed `fflush` or `fprintf` is reported by `outf_perror` as a `strace:` error message on stderr and tracing continues, while `strace -p` handles `SIGPIPE` as an interrupt and detaches (strace.c, `set_sighandler(SIGPIPE, ...)` and `outf_perror`; read from source, not run here).

## Security and robustness

- A trace is a copy of the process's secrets: `read` and `write` buffers carry passwords, tokens, cookies, and keys, `execve` carries command lines and environment, and `-s 4096` or `-e write=FD` makes it complete.
  Create logs under `umask 077` in a private directory made with `mktemp -d`, never a predictable name in `/tmp`, and redact before pasting into a ticket.
- ptrace is a privilege boundary, which is the whole reason for Yama: a compromised process that can attach to a sibling can steal credentials from it, such as an agent's keys (`Yama.rst`, ptrace(2)).
  Do not weaken `ptrace_scope` for convenience, and never install `strace` setuid except to a trusted group as the man page describes (strace(1), SETUID INSTALLATION).
- `/proc/PID/syscall` is guarded by a `PTRACE_MODE_ATTACH_FSCREDS` check (proc_pid_syscall(5)), the filesystem-credential twin of the `PTRACE_MODE_ATTACH_REALCREDS` check an attach uses, and Yama applies to both (ptrace(2)), so a preflight that can read it proves most of what a trace would need.
- Fault injection and `poke_enter` change the program's behavior and memory; they belong on copies of services, with the same care you would give a hot patch.
- An attach is a short outage: it can induce `EINTR`, delays, and, for a `D`-state target, a stuck tracer.
  Put a hard time bound on every attach (`timeout -s INT`, `--syscall-limit`) and a person on the clock.
- Robust scripts around `strace`: quote the pid list (`-p "$(pidof PROG)"` is a documented form, strace(1), `-p`), check the exit status (`strace` exits with the command's status or the killing signal, strace(1), DIAGNOSTICS), validate the pid is numeric before use (the lab's preflight rejects `12;id`), and treat `unparsed` lines in the triage output as a signal the format changed.

## The principal's view

The decision is not "can I strace this" but "what is the cheapest tool that answers the question, and what does it cost the system that is already unhealthy".
Use `strace` when the question is about the boundary between the program and the kernel and the process is slow enough, or disposable enough, to tolerate it: a missing file, a wrong path, a refused connect, a blocked `read` on descriptor 0, a retry loop, an `EMFILE`, a configuration read that never happens.
It is unmatched for turning an opaque binary into a precise, falsifiable statement ("it calls `connect` on `/run/cache/cache.sock` three times and gets `ENOENT`") that an engineer without the source can act on.

Use a different tool when:

- The process is latency-critical or high-rate: `perf trace` is described as "strace inspired" (kernel `perf-trace.txt`) and Gregg calls it "a buffered strace-like subcommand" (blog, 2014-05-11), and Gregg names perf_events and the other dynamic tracers as the lower-overhead route (blog, 2014-05-11), so a `bpftrace` one-liner on one syscall tracepoint is the usual first reach (not measured here); see [[perf-from-the-Shell]] and [[bpftrace-One-Liners]].
- The question is about time: use `perf`, off-CPU analysis, or `bpftrace` histograms, because `strace -T` is distorted by its own stops.
- The question is about sockets and queues rather than calls: [[ss-and-Socket-States]] and [[lsof]] show the state without touching the process.
- The process is in `D` state or a zombie: attach will not help and may hang ([[ps-and-Process-States]]).
- You need to do this repeatedly: turn the procedure into a tested runbook ([[Runbooks-as-Tested-Scripts]]) with the preflight, the bound, the filter, and the triage built in.

Trade-offs to name in the postmortem.
The cost of `strace` is paid by the customer in the moment of the incident, so the right posture is a policy: who may attach, to what, for how long, with what filter, and where the log goes; teams that have no policy discover it by outage.
The benefit of `--seccomp-bpf` is large but only on a process you can start, so invest in making the service reproducible under a tracer in staging, and keep the production attach as the last, shortest, narrowest step.
For a low-latency system, assume the trace itself is an incident: if a trading engine's thread is stopped twice per call, it misses ticks, so only attach to a replica or replay the traffic.

## Interview questions

> [!question] L5: What does `strace` actually do to a process, and why is it slow?
>
> > [!success]- Answer
> > It uses `ptrace`: the kernel stops the traced thread at every system call entry and exit and notifies the tracer through `waitpid`.
> > The tracer reads registers and memory, prints a line, and restarts the thread with `PTRACE_SYSCALL`.
> > That is two stops and several context switches per call, so cost scales with the call rate, not with elapsed time.
> >
> > Follow-up: Which option reduces the cost, and what is its limit?
> > `--seccomp-bpf` stops the tracee only for the traced calls, but it needs `-f` and does not work with `-p`.

> [!question] L5: A service logs "config not found" and you cannot read its source, so what is your first `strace` command and what do you look for?
>
> > [!success]- Answer
> > Start it under `strace -f -e trace=%file -o FILE` or attach with `-p` and the same filter.
> > Look for `openat`, `stat`, or `access` returning `ENOENT` or `EACCES` and read the path in the call.
> > The path in the failing call is the answer, including search-path order and the working directory.
> >
> > Follow-up: What if the log is 40,000 lines?
> > Summarize first: count errors by errno and failed paths (the lab's triage does this), then read the lines around the first failure.

> [!question] L6: `strace -p 1234` prints `Operation not permitted`, so list the causes in the order you would check them.
>
> > [!success]- Answer
> > First an existing tracer: `TracerPid` in `/proc/1234/status` is nonzero, and a process has one tracer.
> > Then ownership: the target runs as another user and you lack `CAP_SYS_PTRACE`.
> > Then Yama: `kernel.yama.ptrace_scope` is 1 and the target is not your descendant, or 2 and you lack `CAP_SYS_PTRACE`, or it is 3.
> > Then a container's seccomp profile or missing capability, or a non-dumpable target.
> > `strace` itself checks tracer, owner, then Yama when it diagnoses the failure.
> >
> > Follow-up: Why not set `ptrace_scope` to 0 on the fleet?
> > It re-opens credential theft between same-user processes, and value 3 cannot be undone until reboot.

> [!question] L6: Predict the output of `sh -c 'true; cat /proc/$$/comm'` on Debian once with `sh` as dash 0.5.12 and once with bash 5.3, and say why the difference matters to someone running `strace -p` on `$!`.
>
> > [!success]- Answer
> > Under dash 0.5.12 the shell forks the last command, so the printed name is the shell's (`sh` or `dash`).
> > Under bash 5.3 the shell execs the last command in place, so the pid `$$` now names `cat` and the file prints `cat`.
> > The matrix measured dash 0.5.12 forking and bash 5.1 and later exec-ing in place; dash 0.5.13.5 was measured exec-ing in place on a host.
> > So the pid you get from `$!` or `$$` can be a shell or the worker depending on the shell and release, and tracing the shell without `-f` misses the command.
> >
> > Follow-up: How do you make a runbook independent of this?
> > Trace with `-f` from the outermost process and filter by name or `execve`, instead of trusting a single pid.

> [!question] L6: Debug this script, which is meant to capture ten seconds of failed opens from the `orders` service.
>
> ```sh
> #!/bin/sh
> pid=$(pgrep orders)
> timeout 10 strace -f -o /tmp/orders.trace -p $pid
> grep ENOENT /tmp/orders.trace | sort | uniq -c
> ```
>
> > [!success]- Answer
> > `pgrep` may print several pids, and the unquoted `$pid` breaks the argument list; quote it (`-p "$pid"` is documented to accept a list).
> > `/tmp/orders.trace` is predictable and world-readable by default, so use `mktemp -d` and `umask 077`; the trace contains secrets.
> > `timeout` sends `SIGTERM`, which `strace` handles in `-p` mode, but the script never checks status 124 or the preflight, and attaches blind.
> > `uniq -c` cannot aggregate because each line starts with a pid and, with `-tt`, a timestamp, so every line is unique; strip them or use a summarizer.
> > There is no filter, so the ten seconds cost the service its full call rate; add `-e trace=%file -Z`.
> >
> > Follow-up: What would you test for it?
> > The preflight verdicts against a fabricated `/proc`, and the summarizer against a fixed log, which is how the lab tests them.

> [!question] L6: Why can `strace` show nothing for a process that is burning 100% CPU, and what do you do next?
>
> > [!success]- Answer
> > A tracer only sees stops at system calls and signals, so a user-space spin loop or a vDSO-only loop makes none.
> > The vDSO calls are explicitly invisible to `strace` (vdso(7)).
> > Use a sampling profiler or `perf top` for the CPU, and `/proc/PID/syscall`, which says `running` for a process that is not blocked.
> >
> > Follow-up: What does `-1` in `/proc/PID/syscall` mean?
> > The process is blocked but not in a system call, and only the stack pointer and program counter follow.

> [!question] L7+: Design the policy for who may use `strace` on production hosts and in containers, and what telemetry and guardrails you require.
>
> > [!success]- Answer
> > Separate the capability: `CAP_SYS_PTRACE` on a dedicated debug container or session, not in application containers, with `ptrace_scope` left at 1 or 2 on hosts.
> > Require a wrapper that runs the preflight, enforces `timeout -s INT` and a filter, writes to a private directory, and logs who attached to what and when.
> > Prefer reproduction under `--seccomp-bpf` in staging, and canary or replica attaches in production; for low-latency services forbid attach and use buffered tracers.
> > Treat logs as sensitive data with a retention limit, and forbid fault injection outside staging.
> > Review the policy after each incident where a trace changed production behavior.
> >
> > Follow-up: What do you measure to know the policy works?
> > Time to a falsifiable finding, the number of production attaches, and the added latency during attaches.

> [!question] L7+: A colleague proposes always-on `strace` sampling in production for "free" observability, so argue against it with mechanism and propose an alternative.
>
> > [!success]- Answer
> > Cost is two stops per call of every traced thread, with context switches, so overhead scales with call rate and has been measured at 442x in the worst case (Gregg, 2014).
> > The stops also change timing and expose races and `EINTR` behavior, so the observer alters the system.
> > Output carries secrets and has no built-in size bound.
> > Use kernel-side, buffered tracing (`perf trace`, `bpftrace` on `raw_syscalls`, or an eBPF agent) with in-kernel filters and histograms, which do not stop the task per call.
> >
> > Follow-up: When is `strace` still the right answer?
> > When the question is about one process's boundary behavior, the process can tolerate or be restarted under it, and a filtered, bounded trace is enough.

> [!question] L7+: `strace --seccomp-bpf -f` shows fewer calls than expected for a sandboxed service, so why might a call be missing even though it is in your trace set?
>
> > [!success]- Answer
> > The tracee may have its own seccomp filter that returns an action with higher precedence than `SECCOMP_RET_TRACE`, such as kill or errno, so the tracer is never notified for that call.
> > The call may also be a vDSO call that never enters the kernel.
> > A child created with `CLONE_UNTRACED` historically escaped the guarantee, which a fix in the development tree addresses.
> >
> > Follow-up: How would you detect the missing calls?
> > Run without `--seccomp-bpf` for a short window and compare the call counts, or inspect the process's filters.

## Related

Prerequisites: [[ss-and-Socket-States]]

Next: [[perf-from-the-Shell]]

See also: [[System-Inspection-and-Syscall-Tracing-From-the-Shell]], [[System-Calls-and-strace]], [[seccomp]], [[bpftrace-One-Liners]], [[ps-and-Process-States]], [[lsof]], [[Runbooks-as-Tested-Scripts]]

Across the vault: [[How-Debuggers-Work-ptrace-Mach-and-Breakpoints]].

## Further reading

- strace(1), the `strace` development tree manual, https://github.com/strace/strace/blob/master/doc/strace.1.in - the authoritative option list, including `--seccomp-bpf`, tampering, and BUGS.
- strace NEWS, https://github.com/strace/strace/blob/master/NEWS - the only reliable way to know which release has which option.
- ptrace(2), https://man7.org/linux/man-pages/man2/ptrace.2.html - the stops, attach modes, access-mode checks, and the Yama section.
- seccomp(2), https://man7.org/linux/man-pages/man2/seccomp.2.html - `SECCOMP_RET_TRACE` semantics and the precedence of actions.
- `Documentation/admin-guide/LSM/Yama.rst` in the Linux tree - why attach restrictions exist and what each scope means.
- proc_pid_syscall(5), https://man7.org/linux/man-pages/man5/proc_pid_syscall.5.html - what a process is doing right now, without attaching.
- vdso(7), https://man7.org/linux/man-pages/man7/vdso.7.html - why some calls are invisible.
- Brendan Gregg, "strace Wow Much Syscall", https://www.brendangregg.com/blog/2014-05-11/strace-wow-much-syscall.html - the overhead warning and the `dd` worst case.
- `tools/perf/Documentation/perf-trace.txt` in the Linux tree - the buffered alternative.
- POSIX.1-2024 XCU 2.9.1.4 and 2.12, https://pubs.opengroup.org/onlinepubs/9799919799/utilities/V3_chap02.html - the shell's `ENOEXEC` fallback and signal inheritance for asynchronous lists.
