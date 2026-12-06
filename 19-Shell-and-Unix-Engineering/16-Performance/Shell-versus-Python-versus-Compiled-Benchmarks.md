---
type: concept
track: [sde, distinguished, low-latency]
level:
status: solid
last_reviewed:
sources:
  - "https://pubs.opengroup.org/onlinepubs/9799919799/utilities/V3_chap02.html"
  - "https://pubs.opengroup.org/onlinepubs/9799919799/utilities/awk.html"
  - "https://pubs.opengroup.org/onlinepubs/9799919799/utilities/time.html"
  - "https://pubs.opengroup.org/onlinepubs/9799919799/functions/posix_spawn.html"
  - "https://man7.org/linux/man-pages/man2/fork.2.html"
  - "https://man7.org/linux/man-pages/man2/vfork.2.html"
  - "https://man7.org/linux/man-pages/man2/execve.2.html"
  - "https://man7.org/linux/man-pages/man3/posix_spawn.3.html"
  - "https://man7.org/linux/man-pages/man7/pipe.7.html"
  - "https://man7.org/linux/man-pages/man2/clock_gettime.2.html"
  - "https://man7.org/linux/man-pages/man2/getrusage.2.html"
  - "https://ftp.gnu.org/gnu/bash/bash-5.3.tar.gz"
  - "https://ftp.gnu.org/gnu/bash/bash-3.2.tar.gz"
  - "https://busybox.net/downloads/busybox-1.37.0.tar.bz2"
  - "https://raw.githubusercontent.com/att/ast/93u/src/cmd/ksh93/sh/xec.c"
  - "https://sources.debian.org/data/main/p/posh/0.14.1/jobs.c"
  - "https://git.kernel.org/pub/scm/utils/dash/dash.git/plain/src/eval.c"
  - "https://git.kernel.org/pub/scm/utils/dash/dash.git/plain/src/jobs.c"
  - "https://git.kernel.org/pub/scm/utils/dash/dash.git/plain/src/jobs.c?h=v0.5.12"
  - "https://git.kernel.org/pub/scm/utils/dash/dash.git/plain/src/expand.c"
  - "https://git.kernel.org/pub/scm/utils/dash/dash.git/plain/src/arith_yylex.c"
  - "https://raw.githubusercontent.com/zsh-users/zsh/zsh-5.9/Src/exec.c"
  - "https://raw.githubusercontent.com/MirBSD/mksh/mksh-R59/jobs.c"
  - "https://raw.githubusercontent.com/magicant/yash/2.58.1/exec.c"
  - "https://raw.githubusercontent.com/ksh93/ksh/v1.0.10/src/cmd/ksh93/sh/xec.c"
  - "https://raw.githubusercontent.com/mirror/busybox/master/shell/ash.c"
  - "https://docs.python.org/3/using/cmdline.html"
  - "https://docs.python.org/3/library/subprocess.html"
  - "https://docs.python.org/3/whatsnew/3.11.html"
  - "https://docs.python.org/3/whatsnew/3.14.html"
  - "https://peps.python.org/pep-0659/"
  - "https://raw.githubusercontent.com/sharkdp/hyperfine/master/README.md"
  - "https://adamdrake.com/command-line-tools-can-be-235x-faster-than-your-hadoop-cluster.html"
---

# Shell versus Python versus Compiled Benchmarks

> [!summary] Claim
> A shell program pays a tenth of a millisecond to a few milliseconds for every external command it starts and several microseconds for every statement it interprets, so it matches Python or C only when a few compiled tools do all the per-item work and the shell merely connects them with pipes.

Part of [Performance of Shell Programs](README.md) in [Shell and Unix Engineering](../README.md).

## TL;DR

- Mechanism: total time is `T(N) = S + N * c + I/O`, where `S` is the one-time startup of the engine (exec, dynamic linking, runtime init), `c` is the cost per item, and the engine decides both: a shell loop re-expands and re-evaluates source text on every iteration, an external command per item adds a fork or vfork plus `execve(2)` each time, and a single `awk`, Python, or C process pays startup once and then runs its loop in-process.
- Rule: measure the marginal cost `(T(N) - T(0)) / N` so startup cancels, take the minimum of several runs, check that every implementation prints the same answer before you time it, and compute the break-even `N* = (S_tool - S_shell) / (c_shell - c_tool)` instead of arguing about languages.
- Trap: benchmarking the wrong thing, usually process startup instead of work, a different algorithm in each language, or a cold cache against a warm one; the loudest published speedups (a 2014 shell pipeline "235x faster than Hadoop") compare unlike data sizes and hardware.
- Portability fact: POSIX fixes behavior, not cost (`(POSIX.1-2024 XCU 2.9.2)` only requires pipe connection and `(POSIX.1-2024 XCU 2.6.4)` only signed long arithmetic), so bash and zsh use `fork`, dash uses `vfork` for a foreground external command, and ksh93u+m spawns without forking the shell, and the same `lcg.sh` loop ranged from 1.2 to 4.3 microseconds per iteration across five shells on one machine.
- When not to use it: stop writing the loop in shell once the per-item work happens in the shell language at more than a few thousand items, or once you need an exact big-number, structured-data, or concurrent algorithm; keep the shell as the orchestrator of compiled tools (see [[When-to-Stop-Writing-Shell]]).

## Mental model

```mermaid
flowchart TD
  job["Job: N items to process"] --> where{"Where does the<br/>per-item work run?"}
  where -->|"shell loop body"| loop["Shell interpreter<br/>re-expands and re-evaluates<br/>source text every iteration"]
  where -->|"external command per item"| spawn["fork or vfork, execve, wait<br/>once per item"]
  where -->|"one process over all items"| single["awk, Python, or C<br/>exec once, loop in-process"]
  loop --> c1["c = microseconds"]
  spawn --> c2["c = 0.15 ms (Linux) to 2 ms (macOS)"]
  single --> c3["c = tens of nanoseconds<br/>(Python, awk) to one nanosecond (C)"]
  single --> s["S = 2 ms (awk) to 16 ms (Python)<br/>paid once"]
  c1 --> total["T(N) = S + N * c + I/O"]
  c2 --> total
  c3 --> total
  s --> total
  total --> cross["break-even N*<br/>where the tool overtakes the loop"]
```

The job splits on where the per-item work executes.
If it executes in the shell loop body, each iteration walks the parsed command tree, expands every word, and evaluates arithmetic from text, which costs microseconds.
If it executes as an external command per item, each item pays a process creation and an `execve(2)`, which costs about 2 ms on the macOS host measured here (0.15 to 0.34 ms in a Linux container on the same host) and is largely independent of the language that starts the process.
If one process handles all items, the engine's startup `S` is paid once and the loop runs at that engine's speed: tens of nanoseconds per simple operation for awk and Python, about a nanosecond for C.
All three feed `T(N) = S + N * c + I/O`, and the last arrow, the break-even `N*`, is the number a principal engineer actually computes: below it the shell wins on startup, above it the tool wins on per-item cost.

## How it works

### The cost model and how to measure it

Every comparison in this note rests on one equation, `T(N) = S + N * c + I/O`.
`S` is everything that happens before the first item: `execve(2)` replacing the process image, the kernel mapping the binary, the dynamic loader resolving libraries, `libc` and runtime initialization, and for Python the interpreter bootstrap and the import of the `site` module (`python -S` disables that import, `(Python 3 docs, Command line and environment, option -S)`).
`c` is the marginal cost of one more item.
`I/O` is bytes moved through pipes, files, and the page cache, which belongs to the siblings [[Big-Data-Pipelines]] and [[IO-Bound-versus-CPU-Bound-Stages]].
You cannot read `S` and `c` off a single timing, so the lab measures the marginal cost directly: run the same command with `N = 0` and with `N` items, take the minimum time of each over several runs, and divide the difference by `N`.
The minimum is the least contaminated estimate on a shared machine, because noise only ever adds time.
The minimum wall time still fails when the load is sustained: with 8 busy loops pinned to 2 CPUs in the Alpine matrix container, every per-iteration wall figure grew 3 to 4x (C `lcg` from 3.2 to 13 ns), because no run ever had a CPU to itself, while the CPU time of the same runs did not move (3.2 ns); the CPU time stops counting while a process waits for a CPU.
The lab's ratio tests therefore compare CPU time, user plus system of the command and every child it waited for, and keep wall time for what a user waits for.

The lab's `timeit` (see the lab link in the worked example) spawns the command with `posix_spawnp(3)` with stdin, stdout, and stderr on `/dev/null`, waits with `waitpid(2)`, and reads `clock_gettime(CLOCK_MONOTONIC)` before and after (`(clock_gettime(2) man page)`), so the measured interval is spawn plus run plus exit plus wait and contains no terminal or pipe I/O.
It also reads `getrusage(RUSAGE_CHILDREN)` before and after each run and reports the growth of user plus system time as the run's CPU time (`(getrusage(2) man page)`).
`hyperfine` does the same job with more statistics: since 2.0 it runs commands directly without an intermediate shell by default (`--shell=none`; `hyperfine --help` for 2.0.0 says "default: none", as of 2026-11, while 1.x releases ran commands through a shell by default), and when you ask for a shell it measures the shell's startup with an empty command and subtracts it from every sample (`(hyperfine README, "Intermediate shell")`); [[Measuring-with-hyperfine]] covers its use.
`time` as specified by POSIX reports real, user, and system seconds (`(POSIX.1-2024 XCU time)`), and `getrusage(2)` gives the same CPU split per child (`(getrusage(2) man page)`), which is how you tell a compute-bound workload from one waiting on I/O.

### What one shell iteration costs, down to the source

The lab workload `lcg` iterates `x = (75 * x + 74) mod 65537` from `x = 1`.
It is a loop-carried dependency, so no compiler can replace it with a closed form, and every implementation must perform all `N` steps.
The shell version is one `[` test, two arithmetic expansions, and two assignments per iteration.

In bash 5.3 the while loop is `execute_while_or_until` (bash-5.3 execute_cmd.c, `execute_while_or_until`): each pass calls `execute_command` on the test and `execute_command` on the body, with `QUIT` and `REAP ()` checks between them.
Each simple command goes through `execute_simple_command`, which calls `expand_words` on the command's word list every time it runs (bash-5.3 execute_cmd.c, `execute_simple_command`), then dispatches `[` to the `test_builtin` builtin, which calls `test_command`, without a fork (bash-5.3 builtins/test.def, `test_builtin`; bash-5.3 test.c, `test_command`).
Each `$((...))` is handled in `param_expand`, which first expands variables inside the expression with `expand_arith_string` and then calls `evalexp` on the resulting text (bash-5.3 subst.c, `param_expand`, `expand_arith_string`).
`evalexp (const char *expr, ...)` takes the expression as a string, saves a `setjmp` environment, and calls `subexpr`, which parses and evaluates it from the characters (bash-5.3 expr.c, `evalexp`, `subexpr`).
Nothing is cached between iterations: the expression text is re-scanned every time.

dash does the same work with a smaller engine.
`expari` in `expand.c` calls `arith (start)` on the text between `$((` and `))`, and the lexer `yylex` in `arith_yylex.c` scans the characters of `arith_buf` and converts numbers with `strtoimax` (dash src/expand.c, `expari`; dash src/arith_yylex.c, `yylex`).
So both shells execute arithmetic as "parse a short string, evaluate, convert the result back to a string", which is why the measured cost is on the order of two microseconds for five tiny operations.
awk and Python avoid this by compiling the program once: Python executes bytecode, and since Python 3.11 a specializing adaptive interpreter rewrites hot instructions in place (`(PEP 659, Specializing Adaptive Interpreter)`), which the 3.11 release notes quantify as "between 10-60% faster than Python 3.10" with a 1.25x average speedup on the standard benchmark suite (`(What's New in Python 3.11, Faster CPython)`); Python 3.14 added an opt-in interpreter built from tail calls between small C functions, reported as a 3-5% geometric-mean improvement on `pyperformance` with Clang 19 or newer on x86-64 and AArch64 (`(What's New in Python 3.14, A new type of interpreter)`).
POSIX awk numbers are floating point: "All arithmetic shall follow the semantics of floating-point arithmetic as specified by the ISO C standard" (`(POSIX.1-2024 XCU awk, Expressions in awk)`), whereas shell arithmetic only needs "signed long integer arithmetic" (`(POSIX.1-2024 XCU 2.6.4)`); the difference matters for exactness beyond 2^53 (see the pitfalls).
The C version is the same loop compiled with `-O2`.

### What one external command costs

A loop that runs an external command per item does not pay an interpretive cost in the shell, it pays a process creation.
bash calls `fork ()` from `make_child` (bash-5.3 jobs.c, `make_child`, the `fork ()` call inside the retry loop that sleeps and reaps children on `EAGAIN`), then the child calls `shell_execve` (bash-5.3 execute_cmd.c, `execute_disk_command`, `shell_execve`).
dash is different: for a foreground external simple command, `evalcommand` calls `vforkexec`, which calls `vfork ()` and runs `shellexec` in the child (dash src/eval.c, `evalcommand`; dash src/jobs.c, `vforkexec`); it falls back to `forkshell`, which calls `fork ()`, for subshells and pipeline stages (dash src/jobs.c, `forkshell`).
`vforkexec` is present in both current dash and the v0.5.12 tag (dash src/jobs.c at `v0.5.12`).
`vfork(2)` suspends the parent and shares its address space with the child until `execve(2)`, avoiding the page-table copy that `fork(2)` performs: the Linux man page says `fork()` is implemented with copy-on-write pages, so its only cost is duplicating the parent's page tables and creating a task structure, and that `vfork()` avoids even that (`(fork(2) man page, NOTES)`, `(vfork(2) man page, Linux description)`).
The consequence is that on Linux the cost of `fork` scales with the parent's mapped memory, so a large Python process forking per item pays more than a small dash, whereas a `vfork` or `posix_spawn` start does not.
glibc's `posix_spawn` since 2.24 uses `clone` with `CLONE_VM | CLONE_VFORK` (`(posix_spawn(3) man page)`), and CPython's `subprocess` "defaults to using the vfork() system call internally when it is safe to do so rather than fork()" on Linux, which "greatly improves performance" (`(Python subprocess docs, Disable use of posix_spawn())`).
Other shells: zsh 5.9 `zfork` calls `fork ()` (zsh-5.9 Src/exec.c, `zfork`), mksh R59 `exchild` calls `fork ()` (mksh-R59 jobs.c, `exchild`), yash 2.58.1 `fork_and_reset` calls `fork ()` (yash-2.58.1 exec.c, `fork_and_reset`), and BusyBox ash `forkshell` calls `fork ()` (busybox-1.37.0 shell/ash.c, `forkshell`, line `pid = fork();`).
ksh93u+m 1.0.10 avoids forking the shell for an external command when job control is off: `sh_ntfork`, which the source comment calls "a combined fork/exec for systems with slow fork()", calls `path_spawn` and registers the child with `_sh_fork`/`job_fork`, and only otherwise falls back to `sh_fork`; where the system has `posix_spawn_file_actions_addtcsetpgrp_np` the job-control condition is dropped (ksh93u+m 1.0.10 src/cmd/ksh93/sh/xec.c, `sh_ntfork`, and the `SHOPT_SPAWN` and `_use_ntfork_tcpgrp` branch in `sh_exec`).

The measured result on the machine used here is that the spawn primitive hardly shows up on macOS: a shell loop that runs one external no-op per iteration cost about 2.1 to 2.3 ms per iteration in dash, bash 5.3, bash 3.2, zsh and ksh93u+, and a Python `subprocess.run` loop cost 2.3 ms per spawn with Python's own startup subtracted (numbers table below).
The exec of the child, the dynamic loader, and the kernel's process bookkeeping dominate, not which language issued the call.
On Linux the primitive is visible: in the Debian 13 matrix container on the same host (as of 2026-11), a loop running `/bin/true` 1,000 times cost about 0.15 ms per iteration in dash (`vfork`) and ksh93u+m 1.0.10 (`path_spawn`), against 0.23 ms in bash, 0.30 ms in zsh, and 0.34 ms in mksh, which all `fork` (minimum of 3 runs under load, numbers table).
So rewriting a shell loop into a Python loop that still calls `subprocess.run` once per item removes nothing.

### Startup cost `S` and where the break-even lies

Starting an engine costs a fixed amount before it does any work.
On this machine a compiled no-op started in about 1.2 ms, a dash `-c :` in about 2.4 ms, the macOS awk in about 2.2 ms, gawk 5.4.2 in about 6.6 ms, and Python 3.15.2 `-c pass` in about 16 ms (14 ms with `-S` and with `-I -S`), so most of Python's startup on this build is not the `site` import (see the numbers table).
`python -X importtime` prints the time each import takes, so you can attribute the rest (`(Python 3 docs, option -X importtime)`).
`-I` (isolated mode) implies `-E`, `-P`, and `-s` and ignores `PYTHON*` environment variables (`(Python 3 docs, option -I)`).

The break-even follows from the equation.
A script that loops in the shell has `S_shell` of one shell start and a per-item cost `c_shell`.
A tool has a larger startup `S_tool` but a smaller per-item cost `c_tool`.
They are equal when `S_shell + N * c_shell = S_tool + N * c_tool`, so `N* = (S_tool - S_shell) / (c_shell - c_tool)`.
With the measured dash startup 2.39 ms, Python startup 16.0 ms, a dash arithmetic iteration of 2.49 microseconds, and a Python iteration of 0.060 microseconds, `N*` is `13,615,000 ns * 1000 / (2,485,550 - 60,000) ps = 5,614` iterations (the lab's `bench.sh breakeven` computes this, with the inputs measured separately by hand).
Below about 5,600 iterations of this loop the shell script finishes first, above it the Python script wins and the gap grows linearly.
If the shell loop spawns an external command per item, `c_shell` is about 2 ms on this macOS host, so `N*` falls to zero against awk (which started no slower than dash here) and about seven against Python (13.6 ms / 2 ms); with the 0.15 ms Linux container figure, Python needs about 90 items.

### Data movement: pipes and parallelism

Between stages the shell connects processes with pipes: "For each command but the last, the shell shall connect the standard output of the command to the standard input of the next command as if by creating a pipe" (`(POSIX.1-2024 XCU 2.9.2)`).
Each stage is a separate process, so a pipeline of compiled tools uses several cores with no threading code, and the stages run concurrently: `sleep 3 | echo hello` prints immediately.
The cost is that every byte crosses the kernel twice per boundary, once in a `write` and once in a `read`, through a buffer whose capacity on Linux is 16 pages, 65,536 bytes with 4 KiB pages, by default (`(pipe(7) man page, Pipe capacity)`); the shell matrix measured 64 KiB on Linux and a start at 16 KiB growing to 64 KiB on macOS.
A pipeline therefore runs at the speed of its slowest stage; Drake's 2014 pipeline found `grep` pegging one core and fixed it by running four in parallel with `xargs -P4` and finally by folding the filter into `awk` (`(Drake 2014)`), the same bottleneck reasoning as [[IO-Bound-versus-CPU-Bound-Stages]].
A single Python process reading lines is single-threaded unless you add processes; free-threaded CPython became officially supported in 3.14 (`(What's New in Python 3.14, PEP 779)`), but the default build still has the GIL, and on the 3.15.2 build measured here `sys._is_gil_enabled()` printed `True`.

### What the per-line numbers say

On a 200,000-line file the shell read loop costs 1.5 to 5 microseconds per line, awk and Python cost 0.1 to 0.25 microseconds, and compiled C costs about 0.04 microseconds (numbers table).
That ordering is the mechanism in the previous sections made visible: the shell interpreter pays a read builtin call, a word split, an assignment, and an arithmetic evaluation per line, all re-interpreted; awk and Python pay a field split and a conversion in a compiled loop; C pays a `strtol`.
The chain also says what `grep`, `sort`, and `awk` buy a shell program: they are compiled loops whose startup is paid once, so a shell script that delegates the per-line work to them has `c` near the compiled value and `S` near a few milliseconds.
That is the true meaning of "shell is fast" in Drake's measurement, which scanned 3.46 GB at about 270 MB/s with `find | xargs -P4 mawk` against a Hadoop cluster that took 26 minutes for 1.75 GB: the shell contributed process orchestration, and `mawk` did the work (`(Drake 2014)`).

## Numbers and limits

All measurements below were taken on 2026-11-28 on an Apple M3 Pro (12 cores), macOS (Darwin 27.3.0), while other jobs kept the load average between 11 and 25, so absolute values are inflated and noisy, ratios are more stable, and every figure is the minimum of 3 to 5 runs unless it says "median".
"Lab report" means the output of `bench.sh report` in the lab under the named shell on that date, when it still measured wall time with 50M C, 2M awk, and 100k shell iterations; "by hand" means the lab's `timeit` and `bench.sh perit` or `bench.sh breakeven` driven manually, with the commands in the table.
Since 2026-12-06 the lab measures CPU time over interleaved `N = 0` and `N` pairs with 6M C, 400k awk (50k for BusyBox awk), and 5k shell iterations and 40 spawns, so the slowest shells finish well inside the 60-second test timeout.
Python 3.15.2 (Homebrew build, GIL enabled) is not in the lab because the matrix images have no `python3`, so every Python figure is by hand with the scripts used only for this measurement.

| Quantity | Value | Source |
| --- | --- | --- |
| `posix_spawnp` of a compiled no-op, min / median | 1.2-1.7 ms / 1.4-3.6 ms across 7 report runs | lab report, `workload=spawn impl=posix_spawn` |
| Shell loop, one external no-op per iteration | dash 2.05, bash 5.3.15 2.25, bash 3.2.57 2.19, zsh 5.9.2 2.23, ksh93u+ 2.12 ms | lab report, `workload=spawn impl=sh_loop` |
| Shell loop, one `/bin/true` per iteration, Linux | dash 0.15, ksh93u+m 1.0.10 0.16, bash 0.23, zsh 0.30, mksh 0.34 ms | by hand in the Debian 13 matrix container (Linux 7.2 VM on the same host), bash `time` of 1,000 iterations, minimum of 3 |
| Python `subprocess.run` of the same no-op, per spawn | 2.3 ms ((257.3 - 24.5) ms / 100) | by hand, `timeit -n 3 -- python3 spawn_loop.py NOOP 100` and `... 0` |
| Startup, compiled no-op | 1.2-1.3 ms | by hand and lab report, `timeit -n 20` |
| Startup, `-c :` | dash 2.4, bash 3.2.57 2.9, zsh 5.9.2 (`-fc :`) 4.9, bash 5.3.15 6.0 ms | by hand, `timeit -n 20` |
| Startup, empty awk program | macOS awk 20200816 about 2.2 ms, gawk 5.4.2 about 6.6 ms | by hand, `timeit -n 20 -- awk 'BEGIN{exit}'` |
| Startup, Python 3.15.2 `-c pass`, `-S`, `-I -S` | 16.0, 14.3, 14.1 ms | by hand, `timeit -n 20` |
| `lcg` per iteration, C (`-O2`) | 2.8 ns | lab report and `bench.sh perit`, `lcg_c`, N = 50,000,000 |
| `lcg` per iteration, awk | macOS awk 77-97 ns, gawk 5.4.2 81 ns | lab report and `bench.sh perit`, N = 2,000,000 |
| `lcg` per iteration, Python 3.15.2 | 57-66 ns | by hand, `bench.sh perit` with `lcg.py`, N = 2,000,000 |
| `lcg` per iteration, shell | ksh93u+ 1.23, zsh 5.9.2 1.94, dash 2.49, bash 5.3.15 2.95, bash 3.2.57 4.26 microseconds | lab report, `workload=lcg impl=sh`, N = 100,000 |
| Same, relative to C in the same run | awk about 28-35x, Python about 20-24x, shell about 440x (ksh93u+) to 1,500x (bash 3.2.57) | derived from the rows above |
| Line sum, 200,000 lines (1,688,895 bytes), wall time including startup | C 9.1 ms, gawk 26.7 ms, macOS awk 51.8 ms, Python 50.3 ms, dash 314 ms, bash 5.3.15 768 ms, bash 3.2.57 771 ms, zsh 1,034 ms | by hand, `timeit -n 5` (3 for shells) on `linesum` variants |
| Line sum, per line after subtracting startup | C 39 ns, gawk 100 ns, macOS awk 250 ns, Python 170 ns, dash 1.6 microseconds, bash 3.8 microseconds, zsh 5.1 microseconds | derived from the row above and the startup rows |
| Break-even Python versus dash arithmetic loop | 5,614 iterations | `bench.sh breakeven 13615000 2485550 60000` (startup delta 16.007 - 2.392 ms, 2.486 and 0.060 microseconds per iteration) |
| Pipe capacity | 65,536 bytes default on Linux (16 pages); 64 KiB on macOS after growing from 16 KiB | pipe(7) man page; shell matrix measurement |
| Python 3.11 versus 3.10 | 10-60% faster, 1.25x average | What's New in Python 3.11 |
| Python 3.14 tail-call interpreter | 3-5% geometric mean on pyperformance, Clang 19+, opt-in | What's New in Python 3.14 |
| Drake's pipeline, 3.46 GB | about 12 s, about 270 MB/s, `find`, `xargs -n4 -P4 mawk`, and a final `mawk` joined by pipes | Drake, 2014-01-18 (his laptop; author's own figure) |
| Hadoop job in the same article, 1.75 GB | about 26 minutes, 7 `c1.medium` machines | Drake, quoting the original EMR post |
| Shell arithmetic width required by POSIX | signed long | POSIX.1-2024 XCU 2.6.4 |
| awk arithmetic | floating point, ISO C semantics | POSIX.1-2024 XCU awk |

Limits of these numbers: one machine, one OS, a heavily loaded host, 3 to 5 runs, minimum rather than median, and a Python build that is newer than most deployments.
The quiet-machine absolute values are lower, the ordering and the order of magnitude are what to rely on.
The lab's ratio tests sit at least 2x below the lowest CPU-time ratio measured on 2026-12-06 under every shell of the Alpine and Debian matrix containers and the Ubuntu 24.04 replica, with and without 4x CPU oversubscription: shell versus C at least 20x against 345x (ksh93u+m) to 2,200x, awk versus C at least 3x against 12x (mawk) to 185x (BusyBox awk), a spawn per iteration at least 4x an in-process iteration against 14x (yash on Alpine, whose arithmetic loop costs about 7 microseconds) to 166x on Linux and about 400x on macOS, and a loop iteration that spawns a no-op at least half of a direct spawn against 1.0x (dash, which uses `vfork`) to 4.3x.
On Linux a spawn is far cheaper than on macOS (about 0.04 to 0.14 ms of CPU for the no-op against about 0.9 to 1.3 ms here), which is why the spawn ratio, not the shell versus C ratio, is the one that shrinks.

## Portability

Cost is not portable, correctness of the workload is.
The first table covers the shells; every cell is either a source citation (the function named is the one read in that source) or a value produced on this host.
"not run here" means the lab's matrix decides, not that the behavior is known.

| Shell | External command start | `lcg.sh 100000` prints 40222 | `lcg` per iteration measured here |
| --- | --- | --- | --- |
| POSIX sh | unspecified: POSIX specifies pipes (XCU 2.9.2) and arithmetic (XCU 2.6.4) but not the system call | required by the arithmetic rules (values stay below 2^23, so signed long is ample) | not applicable |
| macOS bash 3.2.57 (`/bin/sh`) | `fork ()` in `make_child` (bash-3.2 jobs.c, as in bash 5.3) | yes, checked here | 4.26 microseconds |
| bash 5.3.15 | `fork ()` in `make_child` (bash-5.3 jobs.c) | yes, checked here | 2.95 microseconds |
| zsh 5.9.2, native | `fork ()` in `zfork` (zsh-5.9 Src/exec.c) | yes, checked here | 1.94 microseconds |
| zsh `--emulate sh` | same engine as native zsh | yes, checked here (macOS zsh 5.9.2 and the Debian container) | not run here |
| dash (Homebrew build; Debian `sh` is 0.5.12 in the matrix) | `vfork ()` in `vforkexec` for a foreground external command, `fork ()` in `forkshell` for subshells and pipelines (dash jobs.c, eval.c) | yes, checked here | 2.49 microseconds |
| ksh93 (macOS `/bin/ksh` is 93u+ 2012-08-01) | for 93u+m 1.0.10: `sh_ntfork` -> `path_spawn` without job control, else `sh_fork` (xec.c); the 93u+ 2012-08-01 source (att/ast tag 93u, `SH_RELEASE`) has the same `sh_ntfork` -> `path_spawn` path behind the `SHOPT_SPAWN` build option, and whether the macOS build enables it was not determined | yes, checked here (93u+ 2012) and in the Debian container (93u+m 1.0.10) | 1.23 microseconds (93u+ 2012) |
| mksh R59 | `fork ()` in `exchild` (mksh-R59 jobs.c) | yes, checked in the Debian and Alpine containers | not run here |
| yash 2.58.1 | `fork ()` in `fork_and_reset` (yash-2.58.1 exec.c) | yes, checked in the Alpine container | not run here |
| posh | derived from pdksh; `fork()` in `exchild` (posh 0.14.1 jobs.c) | yes, checked in the Debian container | not run here |
| BusyBox ash | `fork ()` in `forkshell` (busybox-1.37.0 shell/ash.c) | yes, checked in the Debian container and as Alpine `sh` (1.37.0) | not run here |

The second table covers the utilities the lab and the note compare.

| Utility | Implementation facts | Source |
| --- | --- | --- |
| awk, macOS | the one true awk 20200816; 77-97 ns per `lcg` iteration, about 2.2 ms startup | measured here; version from the shell matrix notes |
| awk, gawk | 5.4.2; 81 ns per `lcg` iteration, about 6.6 ms startup; 100 ns per line on the line sum | measured here |
| awk, Debian default | mawk 1.3.4; `lcg.awk 100000` prints `40222` in the Debian container; about 40 to 46 ns per `lcg` iteration there (as of 2026-11, minimum of 3 runs with `N = 0` subtracted, `N` = 1,000,000 and 5,000,000, under load); Drake reports mawk as "often a drop-in replacement for gawk" with "better performance" | measured in the Debian container; Drake 2014 |
| awk, BusyBox | `lcg.awk 100000` prints `40222` in the Debian container and as Alpine `awk`; about 320 ns per `lcg` iteration in the Debian container (as of 2026-11, minimum of 3 runs, `N = 0` subtracted, `N` = 1,000,000, under load) | measured in the containers |
| awk, arithmetic | doubles: `printf "%.0f", 9007199254740993` printed `9007199254740992` in the macOS awk and `printf "%d", 9007199254740993` printed the same in gawk 5.4.2, while `dash -c 'echo $((9007199254740993 + 0))'` printed `9007199254740993` | measured here |
| GNU, BSD and macOS, BusyBox, uutils coreutils | cost of a no-op external command is the process creation, not the tool; the lab uses its own `noop` so no utility's implementation enters the measurement | lab design |

The lab's `lcg.sh`, `linesum.sh`, and `spawn_loop.sh` use only POSIX constructs: `[`, `$(( ))`, `read -r`, and `printf`.
Their output is identical in every shell checked here, and the lab asserts it for every shell and every installed awk through `lab_awks`; the cost assertions are ratios, not absolute times, so they stay valid when a slower shell is slower.

## Worked example

The lab is [lab](../labs/16-shell-versus-python-versus-compiled-benchmarks/).
It has one workload in three languages (`lcg`), a second workload (`linesum`), a spawn loop, a `timeit` harness, and a driver `bench.sh`.
The three `lcg` implementations are the real lab files:

```sh
#!/bin/sh
# lcg.sh: the shell implementation of the lcg workload (see lcg.c).
# One iteration is one `[` test, two arithmetic expansions, and two assignments, all in-process.
# Usage: lcg.sh N
n=${1:?usage: lcg.sh N}
x=1
i=0
while [ "$i" -lt "$n" ]; do
  x=$(((x * 75 + 74) % 65537))
  i=$((i + 1))
done
printf '%s\n' "$x"
```

```awk
# lcg.awk: the awk implementation of the lcg workload (see lcg.c).
# Usage: awk -f lcg.awk N
BEGIN {
  n = ARGV[1] + 0
  x = 1
  for (i = 0; i < n; i++) {
    x = (x * 75 + 74) % 65537
  }
  printf "%.0f\n", x
}
```

```c
/* simplified excerpt of lcg.c: the loop-carried dependency prevents a closed form */
uint32_t x = 1;
for (unsigned long long i = 0; i < n; i++) {
  x = (x * 75u + 74u) % 65537u;
}
printf("%u\n", (unsigned)x);
```

The marginal-cost measurement is `bench.sh perit`, which runs a command with `N = 0` and with `N` in alternating pairs, takes the minimum CPU time of each from `timeit`, and divides the difference by `N`; `bench.sh breakeven` is the formula from the cost model.
Run the tests, and the report under a chosen shell (compile the C programs first as `setup_file` in `benchmarks.bats` does):

```sh
bats labs/16-shell-versus-python-versus-compiled-benchmarks/benchmarks.bats
BENCH_SHELL=dash dash bench.sh report "$BIN"
```

The test run (dash as the shell under test) prints:

```text
1..12
ok 1 timeit measures wall-clock time: two runs of a one second sleep take at least one second each
ok 2 timeit reports N runs and a minimum that does not exceed the median
ok 3 timeit fails loudly on a non-zero exit, a missing command, a fatal signal, and bad usage
ok 4 the C, awk, and shell implementations of the lcg workload agree
ok 5 the C, awk, and shell read-loop implementations of the line sum agree
ok 6 break-even arithmetic rounds up, and reports never and zero in the degenerate cases
ok 7 bench.sh rejects an unknown mode and missing arguments with status 1, and fails when the benchmarked command fails
ok 8 a shell arithmetic loop costs at least 20 times more per iteration than the same loop in C
ok 9 an awk loop costs at least 3 times more per iteration than the same loop in C
ok 10 one external command per iteration costs at least 4 times more than one in-process iteration
ok 11 a shell loop iteration that spawns a no-op costs at least half of a direct spawn of the same program
ok 12 the report prints every measurement as a number and the awk break-even is a count, never, or zero
```

The report under dash on this host (one run on 2026-12-06 during load average 25 to 38; per-iteration and startup figures are CPU time, and the `posix_spawn` line adds the wall time):

```text
workload=lcg impl=c ps_per_iter=2806
workload=lcg impl=awk ps_per_iter=77528
workload=lcg impl=sh ps_per_iter=2578000
workload=spawn impl=posix_spawn min_cpu_ns=889000 min_ns=1309000 median_ns=1654000
workload=spawn impl=sh_loop ns_per_iter=2064275
workload=startup impl=awk min_cpu_ns=1124000
workload=startup impl=sh min_cpu_ns=1766000
workload=breakeven impl=awk_vs_sh iterations=0
```

Read it as: one `lcg` iteration cost about 2.8 ns of CPU in C, 78 ns in awk, and 2,578 ns in dash on that run, a ratio of 1 : 28 : 919; spawning a no-op from a shell loop cost 2.1 ms of CPU per iteration against 0.89 ms for a direct `posix_spawnp` (1.3 ms of wall time); and `iterations=0` says awk starts no slower than `dash -c :` here, so on this workload awk wins from the first iteration.
The deterministic parts are exact: the three implementations print `40222` for `N = 100000`, `bench.sh breakeven 1000000 300000 20000` prints `3572`, and `timeit` on the no-op with an argument `7` prints `timeit: ...noop exited with status 7` and exits 3.
Python is not in the lab, so the Python figures come from the same `timeit` and `bench.sh perit` pointed at `python3 lcg.py`, which is how the 57-66 ns figure was produced.

## Pitfalls

> [!warning] Timing process startup instead of work
> Trigger: a benchmark runs each candidate once on a small input, for example `time python3 -c ...` against `time awk ...`.
> Symptom: Python looks about 7x slower than the macOS awk on a 1,000-line file because `S` (16 ms here against 2.2 ms) dominates, and on the line-sum workload the verdict reverses only at about 170,000 lines (13.8 ms of extra startup over 80 ns saved per line), while gawk, which is also faster per line here (100 ns against 170 ns), stays ahead at every size.
> Fix: measure the marginal cost per item with `N = 0` and `N` (the lab's `bench.sh perit`), or use `hyperfine`, which runs a warm-up, repeats, and corrects for shell startup (`(hyperfine README, warmup runs and Intermediate shell)`).
> Report `S` and `c` separately and compute the break-even.

> [!warning] Comparing different work
> Trigger: the shell candidate is a tool pipeline and the other candidate re-implements the logic with a different algorithm, data size, or hardware.
> Symptom: Drake's 2014 article is the canonical example: the 12 s figure is for 3.46 GB on his laptop, the 26 minutes for 1.75 GB on a 7-machine cluster, and the "235x" is derived by scaling, with the article itself saying "assuming linear scaling this would have taken the Hadoop cluster approximately 52 minutes" for the larger set (`(Drake 2014)`).
> The direction of the result (a few compiled tools in a pipeline beat a cluster on 2 GB) is right and the multiplier is not a measurement of one system against another.
> Fix: same input, same output checked for equality before timing, same machine, same cache state (Drake: "don't forget to clear your OS page cache"), and say what was extrapolated.

> [!warning] Rewriting in Python but keeping a process per item
> Trigger: a shell loop `while read f; do tool "$f"; done` is ported line for line to `for f in files: subprocess.run(["tool", f])`.
> Symptom: no speedup, because the cost is the process creation and `execve`, measured here as 2.3 ms per spawn from Python and 2.1 to 2.3 ms from the shell loops.
> Fix: remove the per-item process (an in-process library call, one `awk`, one `xargs` batch), not the shell; [[Fork-Avoidance]] covers the shell-level techniques and [[while-read-Loops-versus-Single-Pass-Tools]] the loop-versus-tool trade.

> [!warning] Floating point where you expected integers
> Trigger: summing, counting, or keying with `awk` on values above 2^53 (nanosecond timestamps, 64-bit IDs, byte counters on large disks).
> Symptom: `awk 'BEGIN { printf "%.0f\n", 9007199254740993 }'` printed `9007199254740992` in the macOS awk, and gawk 5.4.2's `%d` printed the same, while `dash -c 'echo $((9007199254740993 + 0))'` printed `9007199254740993`; POSIX awk arithmetic is floating point (`(POSIX.1-2024 XCU awk, Expressions in awk)`).
> Fix: keep large integer IDs as strings in awk, use shell or C integer arithmetic for exact counters, or check `PREC` and integer options in gawk; do not trade correctness for the speedup.

> [!warning] A faster number from a more loaded or different machine
> Trigger: comparing numbers from two runs, two hosts, or two shells without recording load, the count of cores, power state, and versions.
> Symptom: on this host a 1.4x swing in the same dash `lcg` report between consecutive runs (2.49 microseconds in one, 3.55 in another) and a 2.9x swing in its spawn loop (2.05 ms against 5.9 ms) because the machine carried a load average of 11 to 25.
> Fix: take the minimum of repeated runs, record the machine, OS, shell and tool versions, and a load average, never compare absolute figures across hosts, and state ratios with their margin (the lab's tests assert at most a ratio a few times below the observed one).

> [!warning] Assuming the shell is the bottleneck of a pipeline
> Trigger: a slow `cmd1 | cmd2 | cmd3` is blamed on "shell being slow".
> Symptom: the pipeline's time equals its slowest stage (Drake's `grep` pegging one core) or the I/O rate; the shell is idle waiting in `wait`.
> Fix: look at per-stage CPU with `time` or `getrusage(2)` and at the I/O rate before rewriting anything; see [[IO-Bound-versus-CPU-Bound-Stages]].
> If one stage is CPU-bound, parallelize that stage (`xargs -P`) or replace it with a faster tool; the shell language is not the problem.

## Security and robustness

- A timing harness that builds a command line as a string and runs it through a shell inherits every quoting hazard of that shell; `timeit` takes the command as an argument vector and uses `posix_spawnp`, with no shell in between, which is also why it measures only the program, and `hyperfine` is safe in the same way only with `--shell=none`, its default since 2.0, whereas `-S` interprets shell syntax.
- A benchmark loop that forks per item can exhaust process limits and, in bash, the retry logic in `make_child` sleeps and reaps children on `EAGAIN` before giving up (bash-5.3 jobs.c, `make_child`), so a loop that "works" on a quiet host can stall or fail under `RLIMIT_NPROC` pressure on a busy one.
- Replacing a shell loop with Python or C changes the failure model: a shell loop continues past a failed command unless `set -e` is on, Python raises, and C needs explicit status checks; the lab's `timeit` makes this concrete by exiting 3 on a non-zero child, 2 on a spawn failure, and 4 on a fatal signal rather than reporting a time for a command that did not succeed, so a benchmark never publishes the speed of a crash.
- A benchmark comparing languages must also compare their results; the lab's tests assert the C, awk, and shell implementations print the same answer before the timing tests run, so a faster implementation that computes the wrong thing fails the suite.
- Python's isolated mode `-I` ignores `PYTHON*` environment variables and the user site, and does not prepend the script directory to `sys.path` (`(Python 3 docs, option -I)`); for a scheduled job it is both cheaper to reason about and, here, no slower at startup (14.1 ms against 16.0 ms for plain `-c pass`).
- Never decide on a benchmark taken on a laptop under load for a production service: re-run on the production hardware class with the production data distribution, and keep the benchmark in version control next to the decision.
- Large measurements read real data; do not commit production samples to a public repository, and use generated input as the lab does (`awk 'BEGIN { for (i = 1; i <= 1000; i++) print i, i % 7 }'`).

## The principal's view

The decision is not "which language is fastest", it is where the per-item work will run and who must maintain it.
The default for glue is shell: it starts in milliseconds, has no build step, and pipes between compiled tools use several cores for free.
Move to a single awk or Python process when the loop body is in the shell language and `N` exceeds the break-even, which on this machine was about 5,600 iterations for Python against a dash arithmetic loop and effectively zero for awk.
Move to a compiled program when the per-item cost matters at scale, for example more than a few million items per run, a latency-critical hot path, or when the work needs data structures, memory control, or a concurrent algorithm that neither shell nor the default CPython build gives you (the GIL is still enabled in the default build here).
The trade-off is the usual one: shell minimizes development and deployment cost, Python minimizes total cost for medium data and rich logic, and compiled code minimizes run cost at the price of a build, a toolchain, and more careful testing.
The costs of the shell choice are structural and named: a process per item is 0.15 to 2 ms per item (Linux container to macOS host here), an interpreted statement is microseconds, shell arithmetic is signed long, and a pipeline is bounded by its slowest stage and the pipe copy.
The costs of the Python choice are about 16 ms of startup per invocation on this build, so a tool that is invoked thousands of times (a git hook, a per-file filter, a prompt) should be a compiled binary or a long-lived process, not a Python script.
The costs of the compiled choice are build and distribution, memory-safety review, and the loss of "edit and run".
Three habits make the decision defensible: measure marginal cost and startup separately, compute the break-even rather than quoting a ratio, and write down the machine, versions, and load beside every figure.
When the break-even `N*` is far above your real `N`, stay in shell and keep the tools; when it is far below, rewrite the inner loop (not the whole program); the boundary between them is the subject of [[When-to-Stop-Writing-Shell]].

## Interview questions

> [!question] L5: A shell loop doing five small arithmetic operations per iteration runs about 1,000 times slower than the same loop in C.
> Where does the time go?
>
> > [!success]- Answer
> > The shell does not compile the loop.
> > Each iteration expands the words of every command, dispatches `[` as a builtin, and re-parses the text of each `$((...))` (bash `evalexp` calls `subexpr` on the string every time, dash's `yylex` rescans `arith_buf`).
> > That is microseconds of interpretation for work a CPU does in nanoseconds.
> > The C loop compiles to a few instructions and keeps the variable in a register.
> >
> > Follow-up: What changes if the same loop is moved into `awk`?

> [!question] L5: Why do you time a command with `N = 0` and with `N`, rather than once?
>
> > [!success]- Answer
> > Total time is `S + N * c`; one timing cannot separate the startup `S` from the per-item cost `c`.
> > `(T(N) - T(0)) / N` cancels `S`, so the figure is the marginal cost.
> > Taking the minimum of several runs rejects scheduler and load noise, since noise only adds time.
> >
> > Follow-up: When is the minimum the wrong statistic?

> [!question] L6: Python starts in 16 ms, dash in 2.4 ms, a dash arithmetic iteration costs 2.5 microseconds, a Python one 0.06 microseconds.
> About how many iterations until the Python script is faster?
>
> > [!success]- Answer
> > `N* = (16.0 - 2.4) ms / (2.49 - 0.06) microseconds`, about 5,600 iterations.
> > Below that the shell script finishes first, above it Python wins and the gap grows linearly.
> > The estimate is only as good as the four inputs, so quote it with the machine and load beside it.
> >
> > Follow-up: How does the answer change if the shell loop runs an external command per iteration?

> [!question] L6: A teammate rewrites a shell loop into Python using `subprocess.run` per item and sees no speedup.
> Why?
>
> > [!success]- Answer
> > The cost is a process creation plus `execve`, not the interpreter that issued it.
> > Measured here, a Python `subprocess.run` of a no-op cost 2.3 ms per spawn and shell loops cost 2.1 to 2.3 ms per iteration.
> > Python on Linux already uses `vfork` where it is safe, so the language gives no spawn advantage.
> > The fix is to remove the per-item process, with an in-process call or one tool over the whole input.
> >
> > Follow-up: Why can the same Python rewrite be slower than dash on Linux if the Python heap is large?

> [!question] L6: What output does this print, and what would it print in `awk`?
> ```sh
> x=1; i=0
> while [ "$i" -lt 3 ]; do x=$(((x * 75 + 74) % 65537)); i=$((i + 1)); done
> echo "$x"
> ```
>
> > [!success]- Answer
> > It prints `57305`.
> > The steps are `149`, then `11249`, then `(11249 * 75 + 74) % 65537 = 843749 - 12 * 65537 = 57305`.
> > The `awk` loop `x = (x * 75 + 74) % 65537` prints the same, because the values stay far below 2^53 where doubles are exact.
> > The lab asserts the C, awk, and shell versions agree for `N` of 0, 1, 1000, and 100,000.
> >
> > Follow-up: At what magnitude would the awk and shell answers start to differ, and why?

> [!question] L6: This script reports that awk is slow.
> What is wrong with the measurement?
> ```sh
> start=$(date +%s)
> for i in $(seq 1 1000); do awk -v n="$i" 'BEGIN { print n * 2 }'; done >out
> end=$(date +%s)
> echo "awk: $((end - start)) s"
> ```
>
> > [!success]- Answer
> > It measures 1,000 process creations, not awk's arithmetic: each iteration pays `fork`, `execve`, and awk startup of about 2 ms, so the loop mostly times spawn.
> > `date +%s` has one-second resolution, so the result is 0, 1, or 2 with no precision, and `seq` is not POSIX.
> > It also does one run, with a cold cache, and writes output to a file inside the timed region.
> > Fix: run one awk over the whole input and time it with `hyperfine` or `timeit` using `N = 0` and `N`, and time the spawn loop separately if spawn cost is the question.
> >
> > Follow-up: What would you report to say how much of the 2 ms is the shell and how much is awk?

> [!question] L7+: Why did `find`, `xargs -0 -n4 -P4 mawk`, and a final `mawk` joined by pipes process 3.46 GB in about 12 seconds?
> What bounds it?
>
> > [!success]- Answer
> > The per-line work is in compiled `mawk` processes, so `c` is a native loop, and `xargs -P4` runs four of them on separate cores.
> > The shell only orchestrates: it starts a few processes and wires the pipes.
> > The bounds are the disk and page-cache read rate (Drake measured `cat *.pgn > /dev/null` at about 13 s for the data, roughly 272 MB/s), the slowest stage, and the pipe copy between stages.
> > It is a good result for the shell as an orchestrator, and says nothing about the speed of the shell language.
> >
> > Follow-up: What would you measure to decide whether adding more `-P` helps?

> [!question] L7+: Design a benchmark that decides whether a 4,000-line log-analysis shell script should be rewritten in Python or Go.
>
> > [!success]- Answer
> > Fix the unit of work and the output, and assert equality of outputs before timing.
> > Measure `S` and `c` separately for each candidate with `N = 0` and with `N` real inputs from the production distribution, minimum of several runs after a warm-up, on the production hardware class, recording load and versions.
> > Count process creations in the shell version (for example with `strace -c -f` on Linux) because that is usually the dominant term.
> > Compute the break-even for the real `N` and the real invocation frequency.
> > Include maintenance factors that no stopwatch shows: tests, deployment, and who owns it.
> >
> > Follow-up: What result would make you keep the shell and fix only the hot loop?

> [!question] L7+: Why might a shell-versus-Python spawn comparison flip between macOS and Linux?
>
> > [!success]- Answer
> > On Linux `fork(2)` copies the parent's page tables, so its cost scales with the parent's mapped memory, whereas `vfork(2)` and `posix_spawn` (glibc uses `clone` with `CLONE_VM | CLONE_VFORK`) do not.
> > dash calls `vfork` for a foreground external command, bash and zsh call `fork`, and CPython's `subprocess` uses `vfork` where safe, so on Linux a large bash script and a large Python process can pay different costs for the same spawn.
> > On the macOS host measured here the spawn costs were equal to within about 10% across dash, bash, zsh, ksh93u+ and Python, because the exec of the child dominated.
> > In the Debian 13 matrix container on the same host (as of 2026-11) the order did change: a `/bin/true` loop cost about 0.15 ms per iteration in dash and ksh93u+m against 0.23 to 0.34 ms in bash, zsh, and mksh, which all `fork`.
> > A short C program run by hand in the same container (as of 2026-11; not in the lab) touched 1, 256, 1,024, and 4,096 MB first, then timed 300 spawns of `/bin/true`, minimum of 3 runs.
> > `fork` plus `execv` cost 0.25, 1.27, 7.76, and 21.5 ms per spawn; `vfork` and `posix_spawn` stayed at 0.13 to 0.23 ms at every size, so the parent-size effect is real and only the copying primitive pays it.
> > Python's own Linux spawn cost was not measured (the images have no `python3`); that part rests on the `subprocess` documentation quoted above.
> >
> > Follow-up: How would you measure the effect of parent RSS on spawn cost?

## Related

Prerequisites: [[IO-Bound-versus-CPU-Bound-Stages]]

Next: [[When-to-Stop-Writing-Shell]]

See also: [[Shell-Cost-Model]], [[Measuring-with-hyperfine]], [[Fork-Avoidance]], [[while-read-Loops-versus-Single-Pass-Tools]], [[Big-Data-Pipelines]], [[LC_ALL-C-for-Speed]]

## Further reading

- POSIX.1-2024 XCU 2.9.2 Pipelines and 2.6.4 Arithmetic Expansion, https://pubs.opengroup.org/onlinepubs/9799919799/utilities/V3_chap02.html: what the standard fixes (pipe connection, signed long) and what it leaves to the implementation (cost, system call).
- POSIX.1-2024 XCU awk, https://pubs.opengroup.org/onlinepubs/9799919799/utilities/awk.html: floating-point arithmetic semantics for awk.
- POSIX.1-2024 XCU time, https://pubs.opengroup.org/onlinepubs/9799919799/utilities/time.html: real, user, and system time and the precision caveat.
- Linux man pages `fork(2)`, `vfork(2)`, `posix_spawn(3)`, `execve(2)`, `pipe(7)`, `clock_gettime(2)`, `getrusage(2)`, https://man7.org/linux/man-pages/: the spawn mechanisms, the page-table cost, pipe capacity, and the clocks used for measuring.
- bash-5.3 `execute_cmd.c`, `expr.c`, `subst.c`, and `jobs.c` in https://ftp.gnu.org/gnu/bash/bash-5.3.tar.gz: how a loop iteration, an arithmetic expansion, and a `fork` actually run.
- dash `eval.c`, `jobs.c`, `expand.c`, `arith_yylex.c`, https://git.kernel.org/pub/scm/utils/dash/dash.git/: the smallest POSIX shell, and the `vfork` path for external commands.
- Python docs, command line options `-S`, `-I`, `-X importtime`, https://docs.python.org/3/using/cmdline.html: how to see and trim interpreter startup.
- Python docs, `subprocess` on Linux, https://docs.python.org/3/library/subprocess.html: why `subprocess` spawn cost is not a language penalty.
- PEP 659 and What's New in Python 3.11 and 3.14, https://peps.python.org/pep-0659/: why the per-operation cost of Python dropped, and by how much, from the maintainers.
- hyperfine README, https://github.com/sharkdp/hyperfine: warm-up, `--shell=none`, and shell-startup correction.
- Adam Drake, "Command-line Tools can be 235x Faster than your Hadoop Cluster" (2014-01-18), https://adamdrake.com/command-line-tools-can-be-235x-faster-than-your-hadoop-cluster.html: the canonical shell-pipeline result and, read carefully, the canonical example of a comparison that mixes data sizes.
