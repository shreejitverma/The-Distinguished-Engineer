---
type: concept
track: [sde, distinguished, low-latency]
level:
status: solid
last_reviewed:
sources:
  - "https://github.com/sharkdp/hyperfine"
  - "https://raw.githubusercontent.com/sharkdp/hyperfine/master/README.md"
  - "https://raw.githubusercontent.com/sharkdp/hyperfine/master/CHANGELOG.md"
  - "https://github.com/sharkdp/hyperfine/issues/787"
  - "https://raw.githubusercontent.com/sharkdp/hyperfine/master/src/benchmark/mod.rs"
  - "https://raw.githubusercontent.com/sharkdp/hyperfine/master/src/benchmark/executor.rs"
  - "https://raw.githubusercontent.com/sharkdp/hyperfine/master/src/timer/mod.rs"
  - "https://raw.githubusercontent.com/sharkdp/hyperfine/master/src/timer/unix_timer.rs"
  - "https://raw.githubusercontent.com/sharkdp/hyperfine/master/src/timer/wall_clock_timer.rs"
  - "https://raw.githubusercontent.com/sharkdp/hyperfine/master/src/options.rs"
  - "https://raw.githubusercontent.com/sharkdp/hyperfine/master/src/command.rs"
  - "https://raw.githubusercontent.com/sharkdp/hyperfine/master/src/shell_syntax.rs"
  - "https://raw.githubusercontent.com/sharkdp/hyperfine/master/src/outlier_detection.rs"
  - "https://raw.githubusercontent.com/sharkdp/hyperfine/master/src/quantity/statistics.rs"
  - "https://raw.githubusercontent.com/sharkdp/hyperfine/master/src/metric.rs"
  - "https://raw.githubusercontent.com/sharkdp/hyperfine/master/src/output/warnings.rs"
  - "https://raw.githubusercontent.com/sharkdp/hyperfine/master/src/benchmark/scheduler.rs"
  - "https://raw.githubusercontent.com/sharkdp/hyperfine/master/src/util/randomized_environment_offset.rs"
  - "https://raw.githubusercontent.com/sharkdp/hyperfine/master/src/main.rs"
  - "https://pubs.opengroup.org/onlinepubs/9799919799/utilities/time.html"
  - "https://pubs.opengroup.org/onlinepubs/9799919799/utilities/V3_chap02.html"
  - "https://man7.org/linux/man-pages/man2/getrusage.2.html"
  - "https://github.com/sharkdp/hyperfine/issues/787#issuecomment-6038898252"
  - "https://raw.githubusercontent.com/sharkdp/hyperfine/master/Cargo.toml"
  - "https://raw.githubusercontent.com/sharkdp/hyperfine/master/src/cli.rs"
  - "https://raw.githubusercontent.com/sharkdp/hyperfine/master/src/timer/linux_counters.rs"
---

# Measuring with hyperfine

> [!summary] Claim
> A shell benchmark measures exactly what the tool spawns, minus what it believes it can subtract, so you must know which process hyperfine timed, how many times, and what it did to the clock before you believe a number.

Part of [Performance of Shell Programs](README.md) in [Shell and Unix Engineering](../README.md).

## TL;DR

- Mechanism: hyperfine starts a timer, spawns the command, `wait4`s it, and reads wall time from a monotonic clock and CPU time and peak RSS from the child's `rusage`; it repeats that at least 10 times and aims for 3 seconds of total run time (hyperfine 2.0.0 source, as of 2026-11).
- Rule: benchmark the program, not the shell, by using the default direct mode (`-N`) in 2.0 and `-S` or `--shell` only when the command needs shell syntax; then pass `--warmup` for warm caches or `--prepare` for cold ones, and read `min` and the median as well as the mean.
- Trap: under a shell, hyperfine subtracts the mean of 50 empty `sh -c ''` runs and clamps each result at zero, so a builtin like `true` measured 0.49 ms under `-S` and 1.9 ms under `-N` on the reference host, and a fast command can print a minimum of exactly 0.0.
- Portability: the 2.0.0 breaking changes (no intermediate shell by default, JSON schema 2, lifecycle commands always in a shell) mean 1.x command lines and parsers fail loudly or silently, and `-S` runs whatever `sh` the `PATH` finds, which was bash 5.3.15 here, not `/bin/sh`.
- When not to use it: for fragments under about 1 ms, for one-shot latency, for in-process loops, or when you need to know where the time goes, use an in-script clock, a counter, or a profiler instead (see [[Shell-Cost-Model]] and the Profiling guide).

## Mental model

```mermaid
flowchart TD
  CLI["hyperfine command line"] --> SETUP["setup once<br/>always in a shell"]
  SETUP --> WARM["warmup runs<br/>prepare, command, conclude each"]
  WARM --> FIRST["prepare, first run, conclude<br/>first run is part of the sample"]
  FIRST --> PLAN["runs = max of min runs and<br/>3 s over first run time"]
  PLAN --> LOOP["remaining runs<br/>prepare, command, conclude each"]
  LOOP --> STATS["mean, sample stddev, median,<br/>min, max, modified Z of run 1"]
  STATS --> CLEAN["cleanup once"]
  FIRST --> SPAWN
  LOOP --> SPAWN
  subgraph one["one measurement"]
    SPAWN["start timer<br/>spawn the command"] --> DIRECT{"shell mode?"}
    DIRECT -->|"no: default in 2.0"| PROG["program runs<br/>stdout to /dev/null"]
    DIRECT -->|"yes: -S or --shell"| SH["sh -c command<br/>minus mean of 50 sh -c empty runs"]
    PROG --> WAIT["wait4 returns<br/>stop timer, read rusage"]
    SH --> WAIT
  end
```

The outer boxes are hyperfine's schedule: lifecycle commands wrap every warmup and every run, the first measured run is not discarded and also sizes the run count, and statistics come last.
The inner subgraph is one measurement: the timer starts before the spawn and stops after `wait4` returns, so the number includes process creation, the program, and teardown.
The shell diamond is the only place the tool applies a correction, and it applies it to wall, user, and system time but not to memory or counters.
Everything that follows is a consequence of those arrows, in particular which process sits behind "program runs" and what the correction does to a fast command.

## How it works

### One measurement

A measurement is `execute_and_measure` in `src/timer/mod.rs` (hyperfine master, v2.0.0, fetched 2026-11-28).
It builds a `std::process::Command`, sets stdin, stdout, and stderr from the I/O policy, starts a `WallClockTimer` (a Rust `Instant`, the monotonic clock), calls `command.spawn()`, drains stdout if the policy is `pipe`, and calls `CPUTimer::stop`, whose private `wait4` helper loops on `libc::wait4(pid, &mut status, 0, rusage)` and retries on `EINTR` (`src/timer/unix_timer.rs`).
Only after `wait4` returns does it call `wallclock_timer.stop()` (the one exception is macOS with hardware counters selected, where `macos_counters::wait` reaps the exit first and the wall clock stops before the counters and `wait4` are read, `src/timer/mod.rs`), so the wall time covers `fork` and `exec` (or `posix_spawn`, whichever the Rust standard library uses on the platform), the program, exit, and the kernel's reaping.
User and system time are `ru_utime` and `ru_stime`; peak RSS is `ru_maxrss`, which `unix_timer.rs` multiplies out of KiB on Linux and leaves as bytes on macOS, because "Linux and *BSD return the value in KibiBytes, Darwin flavors in bytes" (source comment).

Three consequences follow from using `wait4` rather than polling or a tracer.
- The floor of every measurement is the cost of creating a process, measured here at 1.9 ms mean for `true` run directly (`hyperfine -N`, Apple M3 Pro, macOS 27, as of 2026-11), so wall time resolves differences, not absolute costs, below a few milliseconds.
- CPU time includes the descendants that were waited for: `getrusage(2)` says `RUSAGE_CHILDREN` statistics "will include the resources used by grandchildren, and further removed descendants, if all of the intervening descendants waited on their terminated children", and the hyperfine README repeats this for `time_user` and `time_system`.
  A job that the benchmarked command backgrounds and does not wait for is invisible to `rusage` and to the wall clock (the lab proves this).
- Peak RSS is a maximum, not a sum: the man page says that for `RUSAGE_CHILDREN` it is "the resident set size of the largest child, not the maximum resident set size of the process tree", and the README adds that on Linux a command whose peak is below the peak hyperfine itself inherited at startup reports the inherited value.

Before the spawn, `run_command_and_measure_common` in `src/benchmark/executor.rs` sets stdin to `/dev/null` (or `--input FILE`), stdout and stderr to the `--output` policy, and two environment variables on every run.
`HYPERFINE_RANDOMIZED_ENVIRONMENT_OFFSET` is a string of 0 to 4095 `X` characters (`src/util/randomized_environment_offset.rs`), and its comment cites Mytkowicz et al., "Producing Wrong Data Without Doing Anything Obviously Wrong!" (2009): the size of the environment shifts the initial stack alignment, which changes the speed of a program, so randomizing it across runs turns a systematic bias into noise.
`HYPERFINE_ITERATION` is `warmup-N` during warmup and `N` (zero based) during measured runs, and it is unset for setup and cleanup.

Output policy matters more than it looks.
The default is `null`: both streams go to `/dev/null`, and a program that stats its standard output can see that and skip work.
The `--output` help text (`src/cli.rs`, printed by `hyperfine --help`) says so directly: "some programs like 'grep' detect when standard output is /dev/null and apply certain optimizations" and recommends `--output=pipe`.
With `pipe`, hyperfine connects stdout to a pipe and drains it in 64 KiB chunks, using `splice(2)` into `/dev/null` first on Linux (`discard` in `src/timer/mod.rs`), so the child pays real pipe writes.
The lab proves the detection mechanism: a probe that `fstat`s its stdout and compares `st_rdev` with `/dev/null` answers differently for the null, pipe, and file policies.

### The schedule

`Benchmark::run` in `src/benchmark/mod.rs` is the whole schedule, and its order is observable.
1. `--setup` runs once, through a shell.
2. Each of `--warmup N` runs does `--prepare`, the command, `--conclude`.
3. Then `--prepare`, the initial timing run, `--conclude`.
4. The run count is computed from that first run: `runs_in_min_time = floor(min_benchmarking_time / (first wall time + shell overhead + prepare time + conclude time))`, `count = max(runs_in_min_time, min_runs)`, capped by `max_runs` (`src/benchmark/mod.rs`).
5. Each remaining run is `--prepare`, command, `--conclude`.
6. `--cleanup` runs once.

The defaults in `Options::default` (`src/options.rs`) are `min_runs = 10`, no maximum, `warmup_count = 0`, and `min_benchmarking_time = 3.0` seconds, which the CLI hides behind `--min-benchmarking-time`.
`--runs N` sets both bounds to N, and `--max-runs M` alone lowers the minimum to `min(10, M)`.
The first measured run is not discarded: it is `measurements[0]`, it is in the mean and the standard deviation, and it is the only run the outlier warning inspects.
Hyperfine 2.0.0 run with `--warmup 2 --runs 3` and one-line logging commands produced `S P C K P C K P C K P C K P C K Z`, which is setup, five prepare-command-conclude triples (two warmups plus three runs), and cleanup; the lab asserts the same string for its model of the loop.

Benchmarks run strictly one after another: `Scheduler::run_benchmarks` iterates the commands and runs each to completion before the next (`src/benchmark/scheduler.rs`), and the first command is the reference for the "Change" and "Factor" columns.
There is no interleaving and no randomized order, so any drift in the machine (thermal state, a background job, a cache that warmed up) between command 1 and command 2 lands entirely on the comparison.

### Direct versus shell mode

hyperfine 1.x ran the command as `sh -c 'COMMAND'` by default and corrected for it; direct execution existed only as the opt-in `--shell=none` or `-N`, added in v1.13.0 (changelog).
Hyperfine 2.0.0 flipped the default: the changelog says "Benchmarked commands are now executed directly by default, without an intermediate shell (`--shell=none`). Use `-S` (an alias for `--shell=default`) to restore the previous behavior".
The rationale in issue 787 lists the advantages as "no additional noise in the measurement from launching the shell", metrics that "directly apply to the benchmarked program", and no calibration (about 100 ms saved).
The maintainer's comment announcing the 2.0 default adds that "even with this calibration and subtraction of the shell launch time, the intermediate shell adds noise on the order of ~5 ms to timing measurements" (issue 787, comment of 2026-10-07).

In direct mode `Command::get_command` splits the command line with the Rust `shell_words` crate, which handles quotes and backslashes but performs no expansion, then calls `std::process::Command::new(program)` with the remaining words.
So `$HOME`, `~`, `*`, `$(...)`, redirections, and pipes are literal arguments or errors.
To keep that from failing quietly, `main.rs` runs two pre-checks when no shell option was given (`src/shell_syntax.rs`): a command that starts with `NAME=value` is rejected with a pointer to `--env`, and any standalone, unquoted `&&`, `||`, `|`, `;`, `>`, `>>`, or `<` token is rejected with a pointer to `-S` and `-N`.
The check is deliberately conservative, "operators attached to another word (such as `hello>out`)" are not detected, so a function definition such as `f() { :; }; f` passes the check and then fails at exec with `No such file or directory (os error 2)`; a captured run is in the pitfalls.

In shell mode `ShellExecutor` builds `SHELL -c 'COMMAND'` (`-c` is replaced by `/C` for `cmd.exe`) and corrects the result.
The correction is `calibrate` in `src/benchmark/executor.rs`.
1. Run the shell with an empty command 50 times (`COUNT = 50`), discarding output.
2. Store the mean of the wall, user, and system times.
3. For every measured run, subtract those means from the corresponding times and replace a negative result with zero (`ensure_non_negative`); `time_cpu` is recomputed as user plus system.
4. Add the shell time to the estimate that decides the run count.

The correction has four limits, each visible in the source or reproduced here.
- It subtracts the cost of an empty shell, not of a shell that then runs a command: whether the shell `fork`s and `exec`s the command or executes it in place decides how many processes sit between hyperfine and the program, and the empty run cannot show that (see Portability and the lab).
- It subtracts a mean from a skewed distribution and clamps at zero, so for a command that costs about the same as the shell the corrected sample is a half-normal piece of noise with a positive bias, and its minimum is exactly 0.0 (captured below).
- It does nothing for memory (the shell's own peak is what `ru_maxrss` reports, and the calibration sample stores `memory_peak_resident: None`) or for hardware counters, which `Metric::ensure_available` rejects outright when a shell is enabled ("Metric ... is unavailable when a shell is enabled").
- It cannot help below its own noise, and the tool says so: when any run in shell mode takes under `MIN_EXECUTION_TIME` (5 ms) it prints "Command took less than 5 ms to complete. Note that the wall-clock measurements might be inaccurate because hyperfine can not calibrate the shell startup time much more precise than this limit" (`src/output/warnings.rs`), and the warning is emitted only for the shell executor.

`--shell` takes a word list ("a full command line like `bash --norc`"), `default` selects `sh` on Unix resolved through `PATH`, and `none` is direct mode.
`--setup`, `--prepare`, `--conclude`, and `--cleanup` always run through a shell in 2.0: the selected one, or the platform `sh` when none is selected (changelog and README; `RawExecutor::run_intermediate_command_and_measure` delegates to a `ShellExecutor`).
So under the default direct mode a `--prepare` command that sets a variable or uses a pipe works, while the benchmarked command next to it does not.
A shell function can be benchmarked with bash by exporting it (`export -f f; hyperfine --shell=bash f`, README) or by inlining it into the command string under `-S`.

### Statistics and warnings

`Metric::summarize` (`src/metric.rs`) reports count, mean, sample standard deviation, median, minimum, and maximum.
The standard deviation divides by `n - 1` (`standard_deviation_f64` in `src/quantity/statistics.rs`) and is absent (`None`) when only one run exists (`(values.len() > 1).then(...)`).
The terminal shows mean, sigma, min, and max; the median is in the JSON and CSV exports.

Outlier detection (`modified_zscores_f64` in `src/quantity/statistics.rs`, with the threshold `OUTLIER_THRESHOLD` in `src/outlier_detection.rs`) uses the modified Z-score of Iglewicz and Hoaglin (1993): `(x - median) / MAD`, where MAD is the median absolute deviation and a MAD of zero is replaced by `f64::EPSILON`.
The threshold constant is `1.4826 * 10.0 = 14.826`, "the number of standard deviations" being 10 after the 1.4826 factor converts MAD to a standard-deviation estimate.
The warning in `Benchmark::run` is narrower than the library: it tests only `scores[0] > OUTLIER_THRESHOLD`, a signed comparison on the first run, so an unusually slow first run warns ("The first benchmarking run for this command was significantly slower than the rest ... consider using the '--warmup' option") and an unusually fast first run, or a slow run anywhere else, does not.
Because MAD collapses to epsilon when more than half the runs are identical at the clock's resolution, a single deviating value then scores astronomically high, which is why the lab's `100 10 10 10 10 10 10 10` sample is flagged.

Exports: `--export-json` writes schema version 2 (new in 2.0.0, with `metadata`, `measurements[j].time_wall_clock.value`, and `summary.time_wall_clock.mean`), `--export-csv` writes one row per command with the columns `<metric>_unit`, `_mean`, `_stddev`, `_median`, `_min`, `_max` per metric, and Markdown, AsciiDoc, and org-mode contain only the first metric (README, changelog).
Exports are rewritten after each command so a failure in command 3 does not lose commands 1 and 2 (`scheduler.rs`).

### What `time` gives you instead

POSIX specifies `time [-p] utility [argument...]`: it writes real, user, and system times to standard error for one execution, with user time "equivalent to the sum of the tms_utime and tms_cutime fields returned by the times() function" (POSIX.1-2024 XCU `time`).
That is the same accounting hyperfine reads from `rusage`, but a single sample with no statistics, and when the unquoted word `time` is the command name of a simple command that has redirections, is directly part of a pipeline, or is followed by a reserved word or a control operator, the results are unspecified in every shell, which is what lets shells make `time` a reserved word (the page says to use `command time`, `\time`, or `{ time a; } | b` instead).
`time` is the right tool for one run you are already watching, and hyperfine is the right tool when the question is a comparison.

## Numbers and limits

| Quantity | Value | Source |
|---|---|---|
| Default minimum runs | 10 | `Options::default` (`src/options.rs`, v2.0.0, as of 2026-11) |
| Default minimum total time | 3.0 s, hidden flag `--min-benchmarking-time` | `src/options.rs`, `src/cli.rs` |
| Default warmup runs | 0 | `src/options.rs` |
| Shell calibration sample | 50 runs of the shell with an empty command | `COUNT` in `src/benchmark/executor.rs` |
| Fast-command warning threshold | 5 ms, shell mode only | `MIN_EXECUTION_TIME` in `src/benchmark/mod.rs`, `Warnings::FastExecutionTime` |
| Outlier threshold | modified Z > 14.826 on the first run only | `src/outlier_detection.rs`, `src/benchmark/mod.rs` |
| Environment pad | 0 to 4095 `X` characters per run | `src/util/randomized_environment_offset.rs` |
| Pipe drain chunk | 64 KiB | `CHUNK_SIZE` in `src/timer/mod.rs` |
| JSON schema version | 2 | changelog v2.0.0 ("schema version 2") |
| `true` run directly, 200 runs | 1.9 ms +- 0.4 ms, min 1.5, max 3.7, RSS 1008 KiB | `hyperfine -N`, M3 Pro, hand run 2026-11-28 (not asserted) |
| `true` under `-S`, 200 runs | 490 us +- 881 us, min 0.0 us, max 4662 us, RSS 4.7 MiB | `hyperfine -S`, same host, hand run (not asserted) |
| `f() { :; }; f` direct | error `No such file or directory (os error 2)` | hyperfine 2.0.0, hand run |
| Empty-shell startup, 100 runs each | dash 5.4 +- 4.1 ms, `/bin/bash` 3.2.57 4.3 +- 1.8 ms, bash 5.3.15 11.0 +- 3.5 ms, zsh 5.9.2 11.0 +- 3.4 ms, ksh93u+ 3.7 +- 1.4 ms | `hyperfine -N`, hand run on a loaded host; sigma exceeds some of the differences, so only the 2x gap to bash 5.3 and zsh is stable |
| 500-iteration loop of `x=$(:)`, bash, 15 runs | 488.9 ms +- 93.0 ms, about 0.98 ms per fork | `hyperfine --shell bash`, hand run (compare 0.83 ms in [[Shell-Cost-Model]]) |
| 500-iteration loop of `/usr/bin/true`, bash, 15 runs | 1229.1 ms +- 234.9 ms, about 2.46 ms per iteration | same run (compare 2.4 ms in [[Shell-Cost-Model]]) |
| 500-iteration builtin-only loop, bash, 15 runs | 4.6 ms +- 4.6 ms, min 0.0 ms | same run; the minimum is the zero clamp |
| `plan` for a 0.25 s first run, min 10 | 12 runs | lab test 11, asserted |
| Lab model, sleep 1 | wall 1.0 to 3.0 s, CPU under 0.2 s | lab test 1, asserted |

The hand-run rows were taken on a machine that was running other jobs; the shell-startup row shows sigma at 40 to 75 percent of the mean, so quote them as one-host orders of magnitude (as of 2026-11), not as constants.
The 1.x and 2.x differences are in the changelog; this note describes 2.0.0, which is what the reference host has (`hyperfine --version` printed `hyperfine 2.0.0`).

## Portability

Two things vary across platforms: hyperfine's metric support, and how the shell behind `-S` or `--shell` treats `-c`.

hyperfine metric support (`Metric::ensure_available` in `src/metric.rs`; README):

| Platform | Wall, user, system, CPU | Peak RSS | Hardware counters |
|---|---|---|---|
| Linux, 64-bit aarch64, x86_64, riscv64, powerpc64, loongarch64 | yes | yes | all five, direct mode only (`perf_event_open`, counting from the child's exec) |
| macOS | yes | yes (bytes) | `cpu_cycles` and `instructions` only, direct mode only, child processes excluded (README) |
| Windows | yes | not supported | not supported |

Shell behind `SHELL -c 'cmd1; cmd2'`: does the shell exec the last command in place, so that `$$` becomes the program?
This decides how many processes the corrected number covers.
The lab's test 18 asserts the row for each family it can name, using a probe that compares its own `getpid()` with the shell's `$$`.

| Shell | Last command execed in place | Basis |
|---|---|---|
| bash 5.3.15 (what `sh` resolved to on the reference host) | yes | measured by the lab here and by hand |
| macOS `/bin/sh`, bash 3.2.57 in POSIX mode | no, forks | measured here by hand |
| bash 5.1 and later | yes (5.2.37 in the Debian image); 4.4 and earlier fork, 5.0 not measured (the lab assumes it forks) | measured in the shell matrix |
| zsh 5.9.2, native and `--emulate sh` | yes | measured here by hand |
| dash 0.5.13.5 (Homebrew, and macOS `/bin/dash`) | yes | measured here by hand |
| dash 0.5.12 (Debian 0.5.12-12) | no, forks | measured in the shell matrix; version dependent, so the lab accepts either |
| ksh93u+ 2012 (macOS `/bin/ksh`) | yes | measured here by hand |
| ksh93u+m 1.0.10 (Debian), yash 2.58.1 (Alpine), BusyBox ash | yes | measured in the shell matrix |
| mksh 59c, posh 0.14.1 | no, forks | measured in the shell matrix |

The remaining rows are one claim each.
- POSIX shell, current bash, zsh native and `--emulate sh`, ksh93, dash: all accept `-c ''` as an empty command, which is what the calibration needs (lab tests 13 to 15 run the model through whichever shell the matrix selects; the lab suite ran here only under bash 5.3.15, and `SHELL -c ''` exited 0 by hand for every host shell above and for dash, bash, mksh, posh, ksh93u+m, zsh, BusyBox ash, and yash in the matrix images).
- A function defined in your interactive shell is invisible to direct mode and to a fresh `sh -c`: `bench_no_such_function` as a program name is a spawn error with errno 2, and the same name defined inside the `-c` string runs (lab test 6).
- GNU, BSD and macOS, BusyBox, and uutils utilities matter only through the benchmarked command and the `sh` resolved by `PATH`; hyperfine itself does not use `time` or any utility.

## Worked example

The lab ([lab](../labs/16-measuring-with-hyperfine/)) has three files: `bench_harness.c`, the measurement core (fork, `execvp`, `wait4`, monotonic clock, rusage, output policy, random environment pad); `bench.sh`, a POSIX sh model of the schedule, the shell correction, and the statistics; and `measuring.bats`, 18 tests.
The harness is not hyperfine and the model leaves out hyperfine's prepare and conclude time in the run-count estimate, but every mechanism the tests assert is one the source above implements.
Hyperfine itself is not in the matrix images (`command -v hyperfine` fails in both the Debian and Alpine images, checked 2026-11), so the matrix cannot run it; the real-hyperfine outputs below were captured by hand on 2026-11-28 and are labelled.

The measurement core, as the lab file has it (simplified excerpt of `run_mode`; the real function also does option parsing and error reporting):

```c
long long t0 = mono_ns();
pid_t pid = fork();
if (pid == 0) {
  /* stdin, stdout, stderr from /dev/null; random-length env pad; exec */
  execvp(cmd[0], cmd);
  /* on failure: write errno to a close-on-exec pipe, _exit(127) */
}
/* parent: drain the pipe if -o pipe, read the errno pipe */
do { w = wait4(pid, &status, 0, &ru); } while (w < 0 && errno == EINTR);
long long t1 = mono_ns();            /* stop the clock after wait4 returns */
rss = ru.ru_maxrss;
#ifndef __APPLE__
rss *= 1024;                         /* KiB on Linux, bytes on Darwin */
#endif
```

The shell correction and the schedule, as `bench.sh run` does them (simplified excerpt; the lab file also parses options and validates the command):

```sh
# calibrate: mean wall time of SHELL -c '' over 50 runs
overhead=$(stats <"$sumfile" | while read -r first; do kv "$first" mean; done)
...
aux "$setup" ''
for each warmup i:   aux "$prep" "warmup-$i"; measure "warmup-$i" "$@"; aux "$concl" "warmup-$i"
aux "$prep" 0; line=$(measure 0 "$@"); aux "$concl" 0     # the first run is part of the sample
count=$(plan "$first" 0 "$minruns" "$maxruns")             # int(3 / first), at least min, at most max
while read -r r; do correct "$r" "$overhead"; done        # max(0, raw - overhead)
aux "$cleanup" ''
```

The statistics mode requires awk's `sqrt()` to compute the sample standard deviation.
The Debian image's BusyBox awk reports that math support is missing.
The lab asserts that diagnostic and compares the full statistics output below on the other awk builds.

```text
$ printf '%s\n' 1 2 3 4 5 | bench.sh stats
n=5 mean=3.000000 stddev=1.581139 median=3.000000 min=1.000000 max=5.000000 mad=1.000000 first_score=-2 first_outlier=no
$ printf '%s\n' 0.5 0.30 0.29 0.31 0.30 | bench.sh stats          # hyperfine's own outlier test sample
n=5 mean=0.340000 stddev=0.089722 median=0.300000 min=0.290000 max=0.500000 mad=0.010000 first_score=20 first_outlier=yes
$ bench.sh plan 0.25 0 10 none
runs=12
$ bench.sh correct 0.002 0.005
0.000000
```

The lifecycle test logs one letter per step and asserts the string `S P C K P C K P C K P C K P C K Z` for `--warmup 2 --runs 3`; hyperfine 2.0.0 gave the same string on the same arguments.
The first-run test uses a marker file so a cold execution sleeps for one second.
Subsequent hot runs after iteration zero sleep for 0.1 s to give the first-outlier check a margin against millisecond-scale startup jitter.
With no warmup the model reports `first_outlier=yes`.
With `--warmup 1` it reports `no` and a maximum under 0.5 s.
With `--prepare 'rm -f MARKER'` every run is cold and the minimum stays above 0.9 s.

Timing lines are not asserted exactly because they depend on the host.
One captured run of the model (bash 5.3.15 as the shell, five runs of `/bin/sleep 0.2`), to show the shape:

```text
$ bench.sh run --harness "$H" --shell sh --runs 5 -- /bin/sleep 0.2
runs=5 overhead_s=0.012427 raw_mean_s=0.217398 n=5 mean=0.204971 stddev=0.004523 median=0.203088 min=0.200800 max=0.211052 mad=0.002288 first_score=-1 first_outlier=no
$ bench.sh run --harness "$H" --runs 5 -- /bin/sleep 0.2
runs=5 overhead_s=0.000000 raw_mean_s=0.208662 n=5 mean=0.208662 stddev=0.003181 median=0.209237 min=0.203576 max=0.211509 mad=0.001805 first_score=0 first_outlier=no
```

The first line shows the correction at work (raw mean 217.4 ms, corrected 205.0 ms, overhead 12.4 ms), the second the direct mode where nothing is subtracted.

The same comparison with real hyperfine 2.0.0 (hand run, not asserted), the case the correction cannot fix:

```text
$ hyperfine --style basic -N --runs 200 --warmup 3 'true'
  Wall Time      1.9 ms  +-     0.4 ms       1.5 ms  ...    3.7 ms
  Memory      1008.2 KiB +-   7.8 KiB    992.0 KiB  ...  1104.0 KiB
$ hyperfine --style basic -S --runs 200 --warmup 3 'true'
  Wall Time    490.4 us  +-   881.3 us       0.0 us  ...  4662.4 us
  Memory         4.7 MiB +-    0.0 MiB      4.7 MiB  ...    4.8 MiB
  Warning: Command took less than 5 ms to complete. ...
```

The command string is the same, `true`, but `-N` measured the executable `/usr/bin/true` (a fork, an exec, and a wait) and `-S` measured the shell's builtin `true`, which does no process creation, so the shell-corrected figure is mostly the zero clamp.
The memory column gives it away too: 1008 KiB is the tiny `true` binary, 4.7 MiB is the shell.

The full suite ran once on the reference host with `LAB_SHELL` unset (`sh` resolved to bash 5.3.15): 16 of 18 passed, and the two failures (tests 14 and 15) were wrong field names in the test file (`max_s` instead of `max`); after the fix I reran those two alone and they passed, so the final file has not had a second full run.
No other shell was run here, the matrix decides.

## Pitfalls

> [!warning] The same string measures different programs under -N and -S
> Trigger: `hyperfine true` in 2.0 versus `hyperfine -S true`, or any name that is both a builtin and a file (`true`, `test`, `printf`, `echo`, `kill`).
> Symptom: 1.9 ms with `-N` and 0.49 ms with `-S` on the reference host, with a minimum of exactly 0.0 us in shell mode, and 1008 KiB versus 4.7 MiB of memory.
> Fix: decide what you are measuring (the external program or the shell's builtin), use an absolute path for the program, and put the shell in the benchmark only when the shell is the thing under test.

> [!warning] Shell-mode numbers for fast commands are mostly correction
> Trigger: `-S` or `--shell` with a command under about 5 ms.
> Symptom: the "Command took less than 5 ms" warning, a mean of a clamped sample, a minimum of 0.0, and a standard deviation larger than the mean (881 us on 490 us above, and 4.6 ms +- 4.6 ms for the builtin loop).
> Fix: move the repetition inside the command (a loop of 500 iterations, as in the cost-model examples) or switch to direct mode; the 2.0 warning text itself recommends `-N`.

> [!warning] A 1.x command line or parser breaks on 2.0
> Trigger: upgrading from 1.x with commands like `hyperfine 'grep -c x f | wc -l'` or `'FOO=1 prog'`, or a script that reads `results[].mean` from `--export-json`.
> Symptom: `Error: Command 'echo a | cat' contains unquoted shell syntax ('|')` and `Error: Cannot run 'X=1 true' directly because it starts with a variable assignment` (both captured from 2.0.0, exit 1); a JSON reader gets `null` or a `KeyError` because the shape is now `results[i].summary.time_wall_clock.mean` and `measurements[j].time_wall_clock.value` (changelog v2.0.0).
> Fix: add `-S` or use `--env`, and pin the hyperfine version in CI or branch on `metadata.hyperfine_version` and `schema_version`.
> A command that evades the conservative check, such as the function definition `f() { :; }; f` or `hello>out`, fails later at exec with `No such file or directory (os error 2)` or passes the operator through as a literal argument.

> [!warning] Cold and warm are different benchmarks
> Trigger: I/O-heavy commands run with no `--warmup` and no `--prepare`.
> Symptom: the first run is slow and the outlier warning fires ("The first benchmarking run for this command was significantly slower than the rest"); the lab shows `first_outlier=yes` for an unwarmed first run, `no` after `--warmup 1`, and a mean near 1 s for every run with `--prepare` clearing the marker.
> Fix: choose warm (`--warmup`) or cold (`--prepare 'sync; echo 3 | sudo tee /proc/sys/vm/drop_caches'` on Linux, README) deliberately, and say which one in the result; remember the first run is in the sample either way.

> [!warning] Discarding output to /dev/null can change what the program does
> Trigger: benchmarking a tool that stats its standard output (hyperfine's `--output` help names `grep`) with the default `--output=null`.
> Symptom: the benchmark finishes far faster than the same command writing to a pipe or a file, because the tool detected `/dev/null` and skipped work.
> Fix: use `--output=pipe` when the real use is a pipe; the lab probe returns 10 for `/dev/null`, 11 for a pipe, 12 for a file.

> [!warning] A parameter value is pasted into the command line before any shell parses it
> Trigger: `-L`, `-P`, or `--env` values from data you do not control, used under `-S`.
> Symptom: with `hyperfine -S -L v 'a;touch INJECTED' --runs 1 'echo {v}'` the file `INJECTED` was created (hand run); substitution is plain text replacement in `Command::replace_parameters_in`.
> Fix: only parameterize with values you wrote, or quote the placeholder in the command string and keep the value free of metacharacters.

> [!warning] Backgrounded work is not measured
> Trigger: a benchmarked command that ends with `&`, or that hands work to a daemon.
> Symptom: tiny wall time and CPU time for a job that really took a second, because the shell exits and `wait4` returns for the shell only; the lab shows a wrapper with 300 ms of background CPU reporting under 150 ms of CPU and under 250 ms of wall time, with the job finishing afterwards.
> Fix: `wait` inside the command, or measure the foreground equivalent.

> [!warning] Sequential commands share one drifting machine
> Trigger: comparing two commands in one invocation on a laptop or a shared CI runner.
> Symptom: the second command inherits the thermal state, cache contents, and background load left by the first; in the hand run `true` versus `/usr/bin/true` showed 1.9 ms versus 1.5 ms (-22.0 percent) for two commands that are the same program, with sigma at 0.4 to 0.7 ms (I did not isolate whether the cause was order, `PATH` search for the bare name, or noise).
> Fix: repeat the invocation with the commands swapped, compare `min` and the median as well as the mean, and treat any difference inside one sigma as no difference.

## Security and robustness

Every benchmarked command runs at least 10 times and usually hundreds: a command that deletes, appends, sends, deploys, or locks something does it that many times.
Use `--runs 1` while developing, make the command idempotent or fence it with `--prepare` and `--cleanup`, and keep side effects inside a scratch directory.
Lifecycle commands run in a shell whether or not the benchmark does, so `--prepare 'sync; echo 3 | sudo tee /proc/sys/vm/drop_caches'` (the README example) runs `sudo` once per run: authorize it with `sudo -v` first and never put a password or token in the command string.
`--export-json` writes the command lines and, with `--env`, the environment overrides into the file (`environment` in the schema), so a results file can leak secrets that were passed on the command line; scrub before sharing.
Parameter substitution is textual, so treat `-L` values as code (injection pitfall above).
A non-zero exit aborts the benchmark by default with "terminated with non-zero exit code N" or "was terminated by a signal" and the hint to use `--show-output`, which protects you from timing a command that failed instantly; `-i` or `--ignore-failure=1,2` turns that off and adds the warning "Ignoring non-zero exit code", so use it only with a reason.
The non-zero exit also names the iteration (the lab model reports `iteration 0` and the exit code).
Setting `--shell` to a string splits it with `shell_words`, so a path with a space must be quoted inside the option value.

## The principal's view

Use hyperfine for the question it answers well: is command A or command B faster as a whole process on this host, by how much, and how noisy is the measurement.
In 2.0 that means direct mode for programs, `-S` or `--shell bash` only for pipelines and expansions you genuinely need, `--warmup` or `--prepare` chosen on purpose, `--metrics time` or `--metrics instructions` when CPU time or a deterministic counter is a better signal than wall time on a noisy machine (counters work only without a shell, on Linux and, for cycles and instructions, macOS), and a recorded hyperfine version.
The trade-off is that hyperfine cannot see inside the command: it tells you that a script is 107 times slower, not that `$(...)` forked 500 times, so pair it with the cost model in [[Shell-Cost-Model]] and a counter, and move to [[Fork-Avoidance]] once the process count is the explanation.

Use a different tool when the unit is smaller or the question is different.
For a fragment under about a millisecond, time it inside the shell with a loop and a clock, as the cost-model lab does, because process creation (1.9 ms here) swamps it.
For "where does the time go", use `strace -c`, `perf`, or the Profiling guide, not wall-clock comparison.
For regression gating in CI, hyperfine on a shared runner gives noise at the level of the effect you are trying to detect: use dedicated or pinned hardware, compare the median or the minimum, require the difference to exceed several sigma, and repeat before failing a build.
For a decision to rewrite in another language, take the evidence to [[Shell-versus-Python-versus-Compiled-Benchmarks]] and [[When-to-Stop-Writing-Shell]]: a benchmark is a datum, and whether 15 ms of shell is a problem depends on how often it runs.

## Interview questions

> [!question] L5: What does hyperfine actually time, and which clock?
>
> > [!success]- Answer
> > It starts a monotonic `Instant`, spawns the command, waits with `wait4`, and stops the clock after `wait4` returns.
> > The interval therefore includes process creation, the program, exit, and reaping.
> > User time, system time, and peak RSS come from the `rusage` that `wait4` fills in, not from the clock.
> >
> > Follow-up: Why does that put a floor of about 2 ms under every measurement on a laptop?

> [!question] L5: Why use `--warmup` and why `--prepare`, and what do they not do?
>
> > [!success]- Answer
> > `--warmup N` runs the command N extra times before measuring, to fill disk and page caches and to warm the binary, so the measured runs are warm.
> > `--prepare CMD` runs before every run, typically to make every run cold, for example by dropping the page cache.
> > Neither discards the first measured run, which is still part of the sample, and the outlier warning only looks at it.
> >
> > Follow-up: What is the order of prepare, command, and conclude during warmup?

> [!question] L5: In hyperfine 2.0, what does `hyperfine 'echo a | cat'` do and why?
>
> > [!success]- Answer
> > It exits 1 with "contains unquoted shell syntax ('|')", because 2.0 runs commands directly and a pipe would be passed as a literal argument.
> > You choose `-S` to interpret the syntax or `-N` to pass the operator literally.
> > The change is in the 2.0.0 changelog as a breaking change.
> >
> > Follow-up: Which kinds of shell syntax does the pre-check not detect?

> [!question] L6: Predict the output of `printf '%s\n' 0.5 0.30 0.29 0.31 0.30 | bench.sh stats`, and say what changes if the 0.5 moves to the second line.
>
> > [!success]- Answer
> > The median is 0.30, the MAD is 0.01, and the first run's modified Z-score is (0.5 - 0.30) / 0.01 = 20, which exceeds 14.826, so the line ends with `first_score=20 first_outlier=yes` (mean 0.34, sample stddev 0.089722).
> > Move 0.5 to the second line and the first value is 0.30, the score is 0, and `first_outlier=no`, because hyperfine inspects only the first run.
> > The same value in position two is still an outlier in the statistics, but nothing warns about it.
> >
> > Follow-up: Why is the first-run-only rule a deliberate design choice rather than a bug?

> [!question] L6: Debug this script: a CI job runs `hyperfine -S --warmup 3 'grep -c TODO big.txt'` and reports 0.8 ms while `time` shows 3 ms, so name three possible causes.
>
> > [!success]- Answer
> > First, shell correction: under `-S` hyperfine subtracts the mean of 50 empty `sh -c ''` runs and clamps at zero, so a fast command's corrected figure is biased low and not a measurement of the program; hyperfine's own warning says this for anything under 5 ms.
> > Second, builtin versus external: if the name resolves to a shell builtin in `sh`, no process is created.
> > Third, output handling: with the default `--output=null`, `grep` can detect `/dev/null` and skip work, so use `--output=pipe` when the real use is a pipe.
> > The fix is direct mode with an absolute path, `--output=pipe`, and a larger input.
> >
> > Follow-up: How would you show which of the three it is?

> [!question] L6: How does hyperfine decide how many runs to do, and what happens for a 5-second command and a 1-millisecond command?
>
> > [!success]- Answer
> > After the first run it computes `floor(3 s / (first wall time + shell overhead + prepare time + conclude time))`, takes the larger of that and `--min-runs` (default 10), and caps it by `--max-runs`.
> > A 5-second command gives 0, so 10 runs happen; a 1-millisecond command in direct mode gives about 1500 runs, since 3 / 0.002 with the 2 ms process floor is 1500.
> > `--runs N` fixes both bounds to N.
> >
> > Follow-up: Why does the count depend on a single, possibly unrepresentative first run?

> [!question] L6: Why is `peak RSS` for `hyperfine -S cmd` not the memory of `cmd`?
>
> > [!success]- Answer
> > `ru_maxrss` is the maximum over the waited-for process and its waited-for descendants, and with `-S` the waited-for child is the shell.
> > The shell's own footprint (4.7 MiB here) then dominates a small program (1008 KiB), and the correction does not touch memory.
> > The man page also says it is the size of the largest child, not of the process tree.
> >
> > Follow-up: What does `time_user` of a backgrounded job report?

> [!question] L7: How do you decide whether to believe that a shell script is 3 percent faster after a refactor, measured on your laptop?
>
> > [!success]- Answer
> > Compute the noise first: with a sigma of several percent and a sequential, non-interleaved schedule, 3 percent is inside one sigma, so it is not evidence.
> > Re-run with the commands in swapped order, use `--runs` large enough for a stable median, and compare `min` and the median besides the mean.
> > Prefer a deterministic signal if available (`--metrics instructions` in direct mode, a process count from `strace -c`, a fork count from the cost model), and pin the CPU frequency and the hyperfine version.
> > If the refactor removed a fork per iteration, the process count explains the difference without any timing.
> >
> > Follow-up: Which number would you gate CI on, and why not the mean?

> [!question] L7: Why can the shell correction be wrong even with a perfectly quiet machine?
>
> > [!success]- Answer
> > It subtracts the mean of an empty `sh -c ''`, so it assumes the shell contributes the same fixed cost regardless of the command.
> > Whether the shell execs the last command in place (bash 5.1 and later, zsh, ksh93, yash, BusyBox ash, and dash 0.5.13.5) or forks it (bash 3.2, dash 0.5.12, mksh, posh) changes the number of processes in the measured interval, and the empty calibration run cannot reveal which.
> > Parsing the command string, builtin-versus-external resolution, and clamping at zero add further bias.
> > The robust answer is not to correct but to remove the shell, as 2.0 does by default.
> >
> > Follow-up: How would you test, without strace, whether a shell execed the last command in place?

## Related

Prerequisites: [[Shell-Cost-Model]]

Next: [[Fork-Avoidance]]

See also: [[12-Performance-Engineering/02-Profiling/profiling_guide|Profiling guide]], [[Shell-versus-Python-versus-Compiled-Benchmarks]], [[IO-Bound-versus-CPU-Bound-Stages]], [[while-read-Loops-versus-Single-Pass-Tools]], [[When-to-Stop-Writing-Shell]]

Across the vault: [[Benchmark-Methodology-Noise-and-Environment-Control]].

## Further reading

- hyperfine README (sharkdp/hyperfine, master, v2.0.0): the authoritative description of warmup, prepare, shell, metrics, and export behavior.
- hyperfine CHANGELOG v2.0.0: the breaking changes (direct execution by default, JSON schema 2, lifecycle commands always in a shell) and the new metrics.
- hyperfine issue 787, "Do not use an intermediate shell by default": the rationale for the 2.0 default, in the maintainer's words.
- hyperfine `src/benchmark/mod.rs`, `src/benchmark/executor.rs`, `src/timer/`: the schedule, the calibration, and the `wait4` measurement, which are shorter than any description of them.
- hyperfine `src/outlier_detection.rs` and `src/quantity/statistics.rs`: the exact modified Z-score and sample standard deviation.
- POSIX.1-2024 XCU `time`: the specified accounting (`tms_utime + tms_cutime`) and the unspecified cases for pipelines and redirections.
- POSIX.1-2024 XCU 2.9.1 (Simple Commands) and 2.9.1.4 (Command Search and Execution): why a name can be a function, a builtin, or a file, which is what separates `-N` from `-S`.
- Linux man-pages `getrusage(2)`: `RUSAGE_CHILDREN` semantics and the `ru_maxrss` units.
- Mytkowicz, Diwan, Hauswirth, and Sweeney, "Producing Wrong Data Without Doing Anything Obviously Wrong!" (ASPLOS 2009, doi 10.1145/1508284.1508275, cited by hyperfine's source): the measurement-bias argument behind the random environment pad.
