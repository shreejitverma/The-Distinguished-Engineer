---
type: concept
track: [sde, distinguished, low-latency]
level:
status: solid
last_reviewed:
sources:
  - "https://pubs.opengroup.org/onlinepubs/9799919799/utilities/read.html"
  - "https://pubs.opengroup.org/onlinepubs/9799919799/utilities/V3_chap02.html"
  - "https://pubs.opengroup.org/onlinepubs/9799919799/utilities/xargs.html"
  - "https://man7.org/linux/man-pages/man2/read.2.html"
  - "https://man7.org/linux/man-pages/man7/pipe.7.html"
  - "https://raw.githubusercontent.com/mirror/bash/master/builtins/read.def"
  - "https://raw.githubusercontent.com/mirror/bash/master/lib/sh/zread.c"
  - "https://raw.githubusercontent.com/mirror/bash/master/general.c"
  - "https://raw.githubusercontent.com/mirror/bash/master/builtins/mapfile.def"
  - "https://git.kernel.org/pub/scm/utils/dash/dash.git/plain/src/miscbltin.c?h=v0.5.12"
  - "https://git.kernel.org/pub/scm/utils/dash/dash.git/plain/src/miscbltin.c"
  - "https://git.kernel.org/pub/scm/utils/dash/dash.git/plain/src/input.c"
  - "https://git.kernel.org/pub/scm/utils/dash/dash.git/plain/src/eval.c?h=v0.5.12"
  - "https://git.kernel.org/pub/scm/utils/dash/dash.git/log/src/miscbltin.c"
  - "https://git.kernel.org/pub/scm/utils/dash/dash.git/plain/configure.ac"
  - "https://raw.githubusercontent.com/zsh-users/zsh/master/Src/builtin.c"
  - "https://raw.githubusercontent.com/zsh-users/zsh/master/Src/exec.c"
  - "https://raw.githubusercontent.com/MirBSD/mksh/master/funcs.c"
  - "https://raw.githubusercontent.com/MirBSD/mksh/master/exec.c"
  - "https://raw.githubusercontent.com/magicant/yash/2.58.1/exec.c"
  - "https://raw.githubusercontent.com/mirror/bash/master/NEWS"
  - "https://raw.githubusercontent.com/mirror/busybox/master/shell/shell_common.c"
  - "https://raw.githubusercontent.com/mirror/busybox/master/shell/ash.c"
  - "https://raw.githubusercontent.com/ksh93/ksh/dev/src/cmd/ksh93/bltins/read.c"
  - "https://man.openbsd.org/ssh.1"
  - "https://mywiki.wooledge.org/BashFAQ/001"
  - "https://git.kernel.org/pub/scm/utils/dash/dash.git/plain/src/input.c?h=v0.5.13"
  - "https://git.kernel.org/pub/scm/utils/dash/dash.git/plain/src/miscbltin.c?h=v0.5.13"
  - "https://git.kernel.org/pub/scm/utils/dash/dash.git/log/src/input.c"
  - "https://man7.org/linux/man-pages/man2/tee.2.html"
  - "https://raw.githubusercontent.com/ksh93/ksh/dev/src/lib/libast/sfio/sfrd.c"
  - "https://raw.githubusercontent.com/ksh93/ksh/dev/src/lib/libast/sfio/sfpkrd.c"
  - "https://raw.githubusercontent.com/magicant/yash/2.58.1/variable.c"
  - "https://raw.githubusercontent.com/magicant/yash/2.58.1/input.c"
  - "https://raw.githubusercontent.com/magicant/yash/2.58.1/yash.c"
  - "https://sources.debian.org/data/main/p/posh/0.14.1/src/builtins.c"
  - "https://sources.debian.org/data/main/p/posh/0.14.1/io.c"
  - "https://sources.debian.org/data/main/p/posh/0.14.1/shf.c"
  - "https://raw.githubusercontent.com/uutils/findutils/main/src/xargs/mod.rs"
---

# while-read Loops versus Single-Pass Tools

> [!summary] Claim
> A `while read` loop pays a per-line cost in system calls, interpreter work, and (when the body runs an external command) a `fork` and `execve` that a single-pass tool such as `awk`, `cut`, `tr`, or `xargs` pays once, so the loop is right only when the per-line work is builtin-only, needs shell state, or is a genuinely separate action per item.

Part of [Performance of Shell Programs](README.md) in [Shell and Unix Engineering](../README.md).

## TL;DR

- Mechanism: `read` must leave every byte after the newline for the next reader, so on a pipe bash, zsh, mksh, yash, posh, ksh93 (where it cannot peek), and dash up to 0.5.12 issue one `read(2)` per byte (BusyBox issues a `poll(2)` and a `read(2)` per byte), and each external command in the body adds a `fork`, `execve`, and `wait`.
- Rule: if the body runs an external command per line, replace the loop with one pass of `awk`, `cut`, `tr`, `sed`, `sort`, or `xargs`; keep the loop for builtin-only bodies on file input.
- Trap: in `cmd | while read ...` the loop is the last pipeline stage, which bash, dash, mksh, yash, posh, BusyBox ash, and zsh in sh mode run in a subshell, so variables set in the loop vanish, and any body command that reads stdin eats the loop's input.
- Portability: POSIX lets an implementation run the last stage in the current shell or not (POSIX.1-2024 XCU 2.13); ksh93 and native zsh do, and bash 4.2 and later can with `shopt -s lastpipe`.
- When not to use the single pass: when each line triggers a genuinely separate action (a `git` or `curl` call), batch or parallelize it with `xargs -n` or `xargs -P` instead of `awk`, and when the transformation needs more than a screenful of `awk`, stop writing shell (see [[When-to-Stop-Writing-Shell]]).

## Mental model

```mermaid
flowchart LR
  IN["input<br/>regular file or pipe"] -->|"read(2): 1 byte on a pipe<br/>block plus lseek back on a file in bash"| RD["read builtin<br/>split on IFS, set variables"]
  RD --> BODY["loop body<br/>re-evaluated every line"]
  BODY -->|"builtin or expansion<br/>no process"| OUT["output"]
  BODY -->|"external command<br/>fork, execve, wait per line"| CHILD["child process"]
  CHILD --> OUT
  IN -->|"one fork and one execve in total"| TOOL["single-pass tool<br/>awk, cut, tr, sed, xargs"]
  TOOL -->|"large buffered reads<br/>compiled inner loop"| OUT
```

The top path is the loop: the shell reads input through its own `read` builtin, a few bytes or one byte per system call when the input is a pipe, then walks the loop body again for every line.
If the body is only builtins and expansions, the cost per line is interpreter work and the input syscalls; if the body names an external command, the right-hand branch adds a process creation per line, which dominates by orders of magnitude.
The bottom path hands the whole stream to one process that reads in large blocks and runs a compiled inner loop, so the process-creation cost is paid once.
The two paths read the same input, which is why the lab checks that they print the same output before it compares their process counts.

## How it works

### The loop and the status of `read`

`while` runs one compound-list for as long as another has a zero exit status, and its own status is that of the last body iteration, or zero if the body never ran (POSIX.1-2024 XCU 2.9.4.5).
`read` returns 0 when it read a line terminated by the delimiter, 1 when it hit end-of-file first, and greater than 1 on error (POSIX.1-2024 XCU read, EXIT STATUS), so `while read -r line` ends at the first EOF, and a final line with no newline both ends the loop and is delivered in the variable (see the pitfalls and [[The-read-Builtin]]).
`read` has to affect the current shell environment, so POSIX requires it to be intrinsic (POSIX.1-2024 XCU read, APPLICATION USAGE and RATIONALE); a `read` that is a separate utility could not set your variables.
That is the first cost of the loop, and also its one real advantage: `read`, `printf`, `[`, and parameter expansion run inside the shell with no process creation (see [[Fork-Avoidance]] and [[Shell-Cost-Model]]).
The exception is `printf` in posh 0.14.1 and mksh R59, which have no `printf` builtin (mksh offers `print`), so a `printf` in the loop body there runs `/usr/bin/printf` once per line; lab test 3 counts 100 runs for 100 lines in those two shells and 0 elsewhere (Debian matrix image, 2026-12-03).

### What `read` asks of the kernel

A process that reads a line must not take bytes past the newline: the next command in the script, or a child the loop body starts, shares the same open file description and so the same file offset (see [[File-Descriptors-and-Open-File-Descriptions]]), and reads whatever the loop left.
A block read would over-consume.
On a seekable file the shell can read a block and then `lseek(2)` the offset back to the end of the line, which keeps the handoff exact.
On a pipe or FIFO it cannot rewind, because a pipe has no offset to restore (read(2) and pipe(7) man pages), so the only way to stop exactly at the newline is to ask the kernel for one byte at a time.
Every implementation whose source was read for this note makes some version of that choice:

| Shell | What the source does | Source |
|---|---|---|
| bash | `read_builtin` sets `input_is_pipe` from `fd_ispipe`, which is `lseek(fd, 0, SEEK_CUR)` failing with `ESPIPE`; on a pipe `unbuffered_read = 1` and each byte comes from `zread (fd, &c, 1)`; on anything seekable it reads through `zreadc`, a 4096-byte buffer (`ZBUFSIZ`), and `zsyncfd` calls `lseek (fd, -off, SEEK_CUR)` for the bytes it did not consume | (bash master builtins/read.def, `read_builtin`; general.c, `fd_ispipe`; lib/sh/zread.c, `zreadc`, `zsyncfd`) |
| bash `mapfile` | the same split: unbuffered when `lseek` fails with `ESPIPE`, buffered through `zgetline` otherwise | (bash master builtins/mapfile.def, `mapfile`) |
| dash 0.5.12 and earlier | `readcmd` calls `read(0, &c, 1)` for every byte; the comment above it says "This uses unbuffered input, which may be avoidable in some cases" | (dash v0.5.12 src/miscbltin.c, `readcmd`) |
| dash master | `readcmd` now takes characters from `pgetc()`; stdin is buffered if it is a seekable file (then `flush_input` does `lseek(0, -left, SEEK_CUR)`) and, for a pipe, `stdin_tee` uses `tee(2)` to peek without consuming when the build defines `USE_TEE`, falling back to one-byte reads on `EINVAL`; the first release with this code is 0.5.13 (its `readcmd` calls `pgetc()`), the commits are dated 2024-06-08, and the `USE_TEE` switch arrived in master on 2026-03-14; `tee(2)` exists only on Linux (tee(2) man page, STANDARDS), so a macOS build such as Homebrew dash takes the one-byte fallback on a pipe | (dash master src/input.c, `input_init`, `stdin_tee`, `preadfd`, `flush_input`; src/miscbltin.c, `readcmd`; configure.ac, `USE_TEE`; v0.5.13 src/input.c and src/miscbltin.c; the src/input.c log) |
| zsh | `zread` calls `read(readfd, &cc, 1)` per character | (zsh master Src/builtin.c, `zread`) |
| mksh | `c_read` sets `bytesleft = 1` when the mode is line reading and calls `blocking_read(fd, xp, bytesleft)` | (mksh master funcs.c, `c_read`) |
| BusyBox ash and hush | `shell_builtin_read` runs `poll(2)` and then `read(fd, &buffer[bufpos], 1)` for every byte | (BusyBox master shell/shell_common.c, `shell_builtin_read`) |
| ksh93 | `sh_readline` reads through sfio (`sfgetr`) and sets `SFIO_SHARE` on stdin; for an unseekable shared stream `sfrd` calls `sfpkrd` with the newline as record character; `sfpkrd` peeks with `recv(2)` and `MSG_PEEK` on a socket (or `I_PEEK` on a STREAMS pipe) and then reads exactly up to the newline, and when the peek is unavailable, as on a Linux or macOS pipe, where `recv` fails because the descriptor is not a socket, it falls back to `read(fd, buf, 1)` in a loop until it sees the record character | (ksh93u+m dev src/cmd/ksh93/bltins/read.c, `sh_readline`; src/lib/libast/sfio/sfrd.c, `sfrd`; src/lib/libast/sfio/sfpkrd.c, `sfpkrd`) |
| yash | `read_builtin` calls `read_input` on `stdin_input_file_info`, created with a buffer size of 1; a regular file is read in `BUFSIZ` blocks and rewound with `lseek(2)`, anything else gets `read(info->fd, info->buf, info->bufsize)` with `bufsize` 1 | (yash 2.58.1 variable.c, `read_builtin`, `read_one_line`; input.c, `read_input`, `optimized_read_input`, `is_seekable_file`; yash.c, `stdin_input_file_info`) |
| posh | `posh_builtin_read` opens the descriptor with `shf_reopen` and the flags from `can_seek`, which adds `SHF_UNBUF` for every file that is not regular, and an `SHF_UNBUF` read stream has a 1-byte buffer, so each byte is one `blocking_read` call; the code comment says the point is not to read too much from a file that cannot seek backwards | (posh 0.14.1 src/builtins.c, `posh_builtin_read`; io.c, `can_seek`; shf.c, `shf_reopen`, `shf_fillbuf`; shf.h, `SHF_UNBUF`) |

The consequence for cost is simple arithmetic: a loop that reads a pipe makes about one syscall per input byte.
The 200000-line, 3,957,790-byte file used in the numbers below is therefore about 3.96 million `read(2)` calls through a pipe in bash, against a few hundred 4096-byte reads from a file (derived from the source above, not measured with a syscall tracer here).
This is why `cmd | while read` is slower than `while read ... done < file` even in bash, and the numbers section shows how much.

The handoff contract is observable without a tracer, and the lab proves it for every shell: after one `read -r first` the next process sees exactly the remaining bytes, whether the input was a regular file or a pipe larger than the 4096-byte block bash would otherwise use.

### The per-iteration interpreter cost

The body is evaluated again on every iteration: assignment, parameter expansion, field splitting, and command lookup each run per line.
`read` itself splits the line on `IFS` into the named variables (POSIX.1-2024 XCU read, with the splitting rules of XCU 2.6.5), which is free of any process.
A builtin-only loop therefore costs microseconds per line, not milliseconds, and it is the right tool up to roughly a million lines if the machine has a second to spare (measured below: 5.4 us per line in bash 5.3.15, 2.6 us in dash on the benchmark machine).
A single-pass `awk` over the same data cost about 0.5 us per line including its startup, and `cut` about 0.27 us per line (derived from the means below).

### The process cost of an external command in the body

Each external command in the body is a `fork`, an `execve`, the dynamic loader and runtime startup of the new image, and a `wait` (see [[Processes-fork-exec-and-wait]]).
In a pipeline inside the body the cost doubles, because every command of a multi-command pipeline is in a subshell environment (POSIX.1-2024 XCU 2.13): `printf '%s\n' "$line" | tr ...` in bash forks a subshell for the builtin `printf` stage and a child for `tr`.
On the benchmark machine below this loop cost 3.7 ms per line (5000 lines in a mean of 18.7 s), against 12 ms for one `tr` over all 5000 lines.
The ratio is the process-creation cost divided by the per-byte cost of a tool that is already running, which is why it grows with the line count rather than staying constant.

### Where the last stage of a pipeline runs

`cmd | while read -r x; do n=$((n+1)); done` hands the loop a pipe as stdin.
POSIX.1-2024 XCU 2.13 says each command of a multi-command pipeline is in a subshell environment and then allows, as an extension, that any or all commands of a pipeline be executed in the current environment, so both outcomes conform.
What the implementations do:

| Shell | Last stage runs in | Source |
|---|---|---|
| bash | a forked child by default; `shopt -s lastpipe` runs it in the current shell and has no effect if job control is enabled | lab: count is 0 by default, 7 with `lastpipe`; (bash master NEWS, the bash-4.2 section) |
| dash | a forked child: `evalpipe` calls `forkshell` for every command, last included | (dash v0.5.12 src/eval.c, `evalpipe`) |
| BusyBox ash | a forked child: `evalpipe` forks each command | (BusyBox master shell/ash.c, `evalpipe`) |
| mksh | a forked child: `execute`, `case TPIPE`, forks the last command with `exchild(t, flags \| XPCLOSE \| XPIPEST, ...)` | (mksh master exec.c, `execute`, `case TPIPE`; `exchild` itself, which creates the child, was not read); measured in the shell matrix: count 0 on mksh R59 2020/10/31 and R59 2025/04/26 |
| yash | a forked child: `exec_commands` forks per command; it skips the fork only for `E_SELF`, a pipeline that is the shell's final act before it exits | (yash 2.58.1 exec.c, `exec_commands`, `exec_T`); measured in the shell matrix: count 0 on yash 2.58.1 |
| zsh, native | the current shell: lab count is 7 | lab |
| zsh in sh emulation | a forked child: `execcmd_exec` forks "the last command in a multi-stage pipeline in sh mode" | (zsh master Src/exec.c, `execcmd_exec`) |
| ksh93 | the current shell: lab count is 7 on ksh93u+ 2012-08-01, and 7 on ksh93u+m 1.0.10 in the shell matrix | lab; measured in the shell matrix |

Two consequences follow, and the pitfalls section turns them into rules.
The variables the loop sets are lost wherever the stage is forked; and because the last stage is a separate process, its exit status and the status of the producer are different things (see [[pipefail-and-PIPESTATUS]] and [[Subshells-and-the-Execution-Environment]]).

### Why a single pass wins

A single-pass tool pays process creation once and then amortizes it: one `execve`, one startup, large buffered reads from the descriptor, and an inner loop that is compiled code rather than a tree the shell re-walks.
`awk` also carries state across lines in variables and associative arrays (`{ s += $3 } END { print s + 0 }`), which removes the usual reason to write the loop (see [[awk-Language]] and [[tr-cut-and-paste]]).
`xargs` is the single-pass form of "run a command per line": it batches arguments so that the utility runs once per batch instead of once per line, and it keeps each command line at most `{ARG_MAX}` minus 2048 bytes (POSIX.1-2024 XCU xargs, DESCRIPTION), so the number of `execve` calls is the data size over the limit, not the number of lines (see [[xargs-and-Argument-Batching]]).
The batch size is implementation-defined: with `echo` as the utility and 100000 numbers as input, macOS BSD `xargs` ran `echo` 20 times and GNU findutils 4.11.0 ran it 5 times (measured here, below).
A loop calling the utility once per line is the `-n 1` case of the same tool, at the price of the shell loop on top.

### Choosing

| Per-line work | Use | Why |
|---|---|---|
| Builtin-only, state in shell variables, file input | `while IFS= read -r ... done < file` | no process creation; microseconds per line |
| One external command per line (transform, extract, filter) | one `awk`, `cut`, `tr`, `sed`, or `grep` pass | one `execve` instead of N |
| Run a command once per line (side effects) | `xargs`, `find -exec ... {} +`, or `xargs -P` | batches or parallelizes the `execve` cost |
| Per-line control flow plus several shell commands | the loop, but read from a file or a here-document, not a pipe | keeps variables and avoids 1-byte reads |
| State machine across lines that outgrows `awk` | a real language | see [[When-to-Stop-Writing-Shell]] |

## Numbers and limits

Timings were taken once by hand with `hyperfine -N --warmup 1 --runs 5` on an Apple M3 Pro, macOS 27.3 (Darwin 27.3.0, arm64), with bash 5.3.15 (Nix), dash 0.5.13.5 (Homebrew), the macOS BSD `cut`, `tr`, and `xargs`, and the macOS `awk` (the one true awk, version 20200816); other jobs ran on the machine at the same time, so the standard deviations are wide and the figures support ratios, not absolutes (as of 2026-11-28).
The inputs came from the lab's `gen_lines.sh` (5000 lines, 82,286 bytes; and 200000 lines, 3,957,790 bytes), and the commands are the lab's `loop_probes.sh` modes, but the lab itself asserts only counts and equalities, never timings.

| Quantity | Value | Source |
|---|---|---|
| `tr` once per line (`upper-loop`, bash), 5000 lines | mean 18.713 s, sigma 6.150 s, min 15.121 s, max 29.655 s over 5 runs; about 3.7 ms per line from the mean | measured by hand, hyperfine |
| one `tr` over the same file (`upper-pass`) | mean 0.012 s, min 0.011 s; hyperfine reports 1599x faster | measured by hand, hyperfine |
| builtin-only loop (`key-loop`), 200000 lines, bash 5.3.15 | mean 1.086 s, sigma 0.008 s; 5.4 us per line | measured by hand, hyperfine |
| the same loop in dash 0.5.13.5 | mean 0.512 s, sigma 0.004 s; 2.6 us per line | measured by hand, hyperfine |
| `cut -d: -f1` over the same file | mean 0.053 s, sigma 0.001 s | measured by hand, hyperfine |
| field sum in a loop (`sum-loop`), bash / dash | mean 1.017 s (sigma 0.067) / 0.446 s (sigma 0.050) | measured by hand, hyperfine |
| field sum in one `awk` pass (`sum-awk`) | mean 0.107 s, sigma 0.007 s | measured by hand, hyperfine |
| bash loop reading a file redirection (`count-redirect`) | mean 0.855 s, sigma 0.052 s | measured by hand, hyperfine |
| the same loop fed by `cat file \|` (`count-pipe`), bash / dash | mean 3.157 s (sigma 0.512) / 3.646 s (sigma 1.908); 3.7x slower than the file form in bash | measured by hand, hyperfine; dash's variance is too wide to quote a ratio |
| `read(2)` calls to read the 3,957,790-byte file through a pipe, bash | about 3.96 million (one per byte) | derived from the source in the table above, not traced |
| `read(2)` buffer size when bash reads a file | 4096 bytes (`ZBUFSIZ`) | (bash master lib/sh/zread.c) |
| Linux pipe capacity | 65,536 bytes (16 pages) by default | (pipe(7)) |
| macOS pipe capacity | 16 KiB at start, growing to 64 KiB | measured in the shell matrix, 2026-10 |
| `xargs echo` over 100000 numbers | 20 invocations (macOS BSD `xargs`), 5 invocations (GNU findutils 4.11.0 `gxargs`, 131072-byte command buffer) | measured by hand with `wc -l` over the output |
| `getconf ARG_MAX` on the benchmark machine | 1048576 | measured by hand |
| `xargs` command-line ceiling | `{ARG_MAX}` minus 2048 bytes; the minimum `{ARG_MAX}` is 4096 | (POSIX.1-2024 XCU xargs, DESCRIPTION and RATIONALE) |
| `xargs` with empty input | POSIX: runs the utility exactly once without `-r`, zero times with `-r`; macOS BSD `xargs` runs it zero times; GNU findutils 4.10.0 and 4.11.0 and BusyBox 1.37.0 run it once | (POSIX.1-2024 XCU xargs, DESCRIPTION); lab test, measured on macOS; GNU and BusyBox measured in the shell matrix |

## Portability

The first table covers the shell-dependent facts, one row per shell.
"Lab" means a test in the lab asserts the cell; "source" means the cited source file states or implies it; a `read` cell on a pipe that cites a source is derived from that source and was not traced with a syscall tracer.
The syscall column describes `read` on a pipe.

| Shell | Last pipeline stage in current shell (count after `cat file \| while ...`) | `lastpipe` | `read` on a pipe |
|---|---|---|---|
| POSIX sh | unspecified: either is allowed (POSIX.1-2024 XCU 2.13) | not specified | no over-read allowed: lab shows the handoff |
| macOS bash 3.2.57 | no, count 0 (lab, run here) | `shopt -s lastpipe` is rejected (lab asserts status 9 through `|| exit 9`) | 1 byte per `read(2)` per the bash source above |
| bash 5.3 | no by default, count 0; yes with `shopt -s lastpipe`, count 7 (lab, run here) | yes, 4.2 and later | 1 byte per `read(2)` (source) |
| zsh 5.9.2 native | yes, count 7 (lab, run here) | no such option (lab) | 1 byte per `read(2)` (source) |
| zsh 5.9.2 `--emulate sh` | no, count 0 (lab, run here; source: `execcmd_exec`) | no such option (lab) | 1 byte per `read(2)` (source) |
| dash | no, count 0 (lab, run here on 0.5.13.5; measured on 0.5.12 in the shell matrix; source for 0.5.12) | no such option (lab) | 1 byte per `read(2)` in 0.5.12; `tee(2)` on Linux from 0.5.13, 1-byte fallback where `tee(2)` is absent, such as macOS (source) |
| ksh93 | yes, count 7 on ksh93u+ 2012-08-01 (lab, run here) and on ksh93u+m 1.0.10 (measured in the shell matrix) | no such option (lab) | `sfpkrd` peeks on a socket, else 1 byte per `read(2)` on a Linux or macOS pipe (source, ksh93u+m dev, as of 2026-11) |
| mksh | no (source: `execute`, `case TPIPE`); lab asserts count 0, measured 0 in the shell matrix | no such option (lab) | 1 byte per `read(2)` (source) |
| yash | no (source: `exec_commands`); lab asserts count 0, measured 0 in the shell matrix | no such option (lab) | 1 byte per `read(2)` on a non-regular file (source) |
| posh | no, count 0 on posh 0.14.1 (measured in the shell matrix); lab asserts count 0 | no such option (lab) | 1 byte per `read(2)` on a non-regular file (source: 1-byte `SHF_UNBUF` stream) |
| BusyBox ash | no (source: `evalpipe`); lab asserts count 0, measured 0 in the shell matrix | no such option (lab) | `poll(2)` plus 1-byte `read(2)` (source) |

The second table covers utility behavior, where the shell under test does not matter and the implementation does.

| Utility fact | GNU | BSD and macOS | BusyBox | uutils |
|---|---|---|---|---|
| `xargs` with no input and no `-r` | runs the utility once (measured with GNU findutils 4.11.0) | runs it zero times (measured on macOS 27.3; lab) | runs it once (lab asserts; measured on BusyBox 1.37.0 in the shell matrix) | runs it once: `run_pending` is `!options.no_run_if_empty || have_pending_command` (source: uutils findutils main, src/xargs/mod.rs, as of 2026-11; not run here) |
| default `xargs` batch for 100000 short numbers | 5 invocations, 131072-byte buffer (measured) | 20 invocations (measured) | not measured | default command-size budget `DEFAULT_MAX_CHARS` is 128 * 1024 characters on Unix, the same figure as GNU's buffer; the invocation count was not measured (source: uutils findutils main, src/xargs/mod.rs, as of 2026-11) |
| `xargs` runs the tool once for all arguments, and `-n 2` once per pair | yes (lab) | yes (lab, run here) | lab asserts | not covered |
| `awk -F: '{ s += $3 } END { print s + 0 }'` sums the same | gawk: lab loops over every installed awk | the one true awk 20200816: lab, run here | BusyBox awk: lab asserts when present | not covered |
| `cut -d: -f1` and `tr '[:lower:]' '[:upper:]'` | POSIX utilities, same output as the loop (lab) | same (lab, run here) | same (lab asserts) | not covered |

Everything in the lab was run here under bash 5.3.15, bash 3.2.57, dash 0.5.13.5, zsh 5.9.2 native, zsh 5.9.2 `--emulate sh`, and ksh93u+ 2012-08-01 (16 tests, all passing, as of 2026-11-28); the full suite was not run in the Alpine and Debian images (mksh, yash, posh, BusyBox ash, ksh93u+m, mawk), but the pipeline-stage probes (`count-pipe`, `count-redirect`, `count-group`), the `lastpipe` check, and `xargs` on empty input were run once there by hand, with the results given in the tables above (as of 2026-11).

## Worked example

The lab is [lab](../labs/16-while-read-loops-versus-single-pass-tools/).
It has `gen_lines.sh` (N deterministic lines `id:userID:value`), `loop_probes.sh` (one mode per behavior, each doing the same job as a loop and as a single pass), and `test.bats`.
The probes find `tr`, `cut`, `awk`, and `mytool` through `PATH`, so the test puts a stub of the same name first in `PATH` that appends one byte to a counter file and then runs the real tool; the count of bytes is the count of process creations.

The test helper that makes a counting stub (verbatim from `test.bats`):

```bash
# make_stub NAME: put a NAME in $STUBS that appends one byte to count.NAME, then runs the real NAME.
make_stub() {
  : >"$BATS_TEST_TMPDIR/count.$1"
  printf '#!/bin/sh\nprintf x >>%s\nPATH=%s\nexec %s "$@"\n' \
    "'$BATS_TEST_TMPDIR/count.$1'" "'$PATH'" "$1" >"$STUBS/$1"
  chmod +x "$STUBS/$1"
}
```

The two forms of the same job, verbatim from `loop_probes.sh`:

```sh
  upper-loop)
    # One fork+exec of tr per input line.
    while IFS= read -r line; do
      printf '%s\n' "$line" | tr '[:lower:]' '[:upper:]'
    done <"$file"
    ;;
  upper-pass)
    # One fork+exec of tr for the whole file.
    tr '[:lower:]' '[:upper:]' <"$file"
    ;;
```

The lab runs both over 50 lines with a counting `tr` and asserts 50 process creations for the loop, 1 for the single pass, and byte-identical output.
The builtin-only loop (`key-loop`) over 100 lines with stubs for `cut`, `tr`, `awk`, `sed`, `expr`, `printf`, and `echo` asserts zero process creations, and `cut -d: -f1` asserts exactly one.
The field-sum loop over 200 lines asserts zero `awk` runs and the `awk` form exactly one, with the same sum.

The pipeline-stage trap, verbatim from `loop_probes.sh`:

```sh
  count-pipe)
    # The loop is the last stage of a pipeline: whether n survives depends on the shell.
    # shellcheck disable=SC2002 # the pipeline is the point
    # shellcheck disable=SC2030 # n is set inside the pipeline stage on purpose
    # Counters start at 0: posh 0.14.1 aborts on $((n + 1)) when n is unset.
    n=0
    cat "$file" | while IFS= read -r _; do
      n=$((n + 1))
    done
    # shellcheck disable=SC2031 # n is set in the loop; whether it is visible here is what the probe reports
    printf '%d\n' "${n:-0}"
    ;;
```

and the test that asserts it per shell family, verbatim from `test.bats`:

```bash
@test "a loop on the right of a pipe loses its counter in shells that fork the last stage" {
  "$GEN" 7 >"$BATS_TEST_TMPDIR/in"
  run_probe count-pipe "$BATS_TEST_TMPDIR/in"
  [ "$status" -eq 0 ]
  case $(lab_shell_family) in
    bash | dash | busybox | mksh | yash | posh | zsh-sh) [ "$output" = 0 ] ;;
    zsh | ksh93) [ "$output" = 7 ] ;;
    *) false ;;
  esac
}
```

The stdin handoff, the thief, and the fix that keeps the loop on descriptor 3, verbatim from `loop_probes.sh`:

```sh
  handoff-pipe)
    # After one read from a pipe, the next process sees the rest of the pipe: read took no extra byte.
    /bin/cat "$file" | {
      IFS= read -r first
      rest=$(/bin/cat | awk '{ n += length($0) + 1 } END { print n + 0 }')
      printf 'first=%s rest=%s\n' "$first" "$rest"
    }
    ;;
  steal)
    # A command in the loop body that reads stdin eats the rest of the loop's input.
    n=0
    while IFS= read -r _; do
      n=$((n + 1))
      /bin/cat >/dev/null
    done <"$file"
    printf '%d\n' "$n"
    ;;
  steal-fd3)
    # The loop reads descriptor 3, so a body command that reads stdin cannot touch the loop input.
    n=0
    while IFS= read -r _ <&3; do
      n=$((n + 1))
      /bin/cat >/dev/null
    done 3<"$file"
    printf '%d\n' "$n"
    ;;
```

The final-line trap and its fix, verbatim from `loop_probes.sh`:

```sh
  lastline-plain)
    # The final line has no newline: read returns 1 with the data in the variable.
    n=0
    while IFS= read -r _; do
      n=$((n + 1))
    done <"$file"
    printf '%d\n' "$n"
    ;;
  lastline-fixed)
    n=0
    while IFS= read -r line || [ -n "$line" ]; do
      n=$((n + 1))
    done <"$file"
    printf '%d\n' "$n"
    ;;
```

Expected output, which is what the assertions check (the TAP from `LAB_SHELL=bash bats test.bats`, bash 5.3.15; the other five shells printed the same plan with no failures):

```text
1..16
ok 1 gen_lines prints N deterministic lines
ok 2 a per-line pipe into tr runs tr once per line, a single pass runs it once, same output
ok 3 a loop on read and printf forks per line only where printf is not a builtin; cut runs once, same output
ok 4 the loop and awk agree on a field sum; the loop forks nothing and awk runs once
ok 5 every installed awk computes the same sum in one pass
ok 6 a loop on the right of a pipe loses its counter in shells that fork the last stage
ok 7 a loop fed by a redirection, or a whole group on the right of a pipe, always counts
ok 8 bash lastpipe keeps the counter, and every other shell has no such option
ok 9 read from a regular file consumes exactly one line from the next process's point of view
ok 10 read from a pipe takes no byte past the newline
ok 11 a command in the loop body that reads stdin eats the rest of the loop input
ok 12 a final line without a newline is skipped by the plain loop and kept by the || [ -n ] form
ok 13 plain read trims whitespace and eats backslashes, IFS= read -r keeps the line
ok 14 xargs runs the tool once for all arguments, -n 2 once per pair, the loop once per line
ok 15 xargs with empty input runs the tool once in GNU and BusyBox and not at all in BSD xargs
ok 16 an unknown probe mode exits 64 with a diagnostic
```

Running one probe by hand shows the trap directly (7 input lines, run here, as of 2026-11-28):

```text
bash:    0
/bin/bash (3.2.57): 0
dash:    0
zsh:     7
zsh --emulate sh: 0
/bin/ksh (93u+ 2012-08-01): 7
```

To reproduce the timings, generate the inputs with `gen_lines.sh 5000` and `gen_lines.sh 200000` and run, for example, `hyperfine -N --warmup 1 --runs 5 'bash loop_probes.sh upper-loop in5k' 'bash loop_probes.sh upper-pass in5k'`.

## Pitfalls

> [!warning] The loop is the last stage of a pipeline
> Trigger: `cmd | while read -r x; do n=$((n+1)); done; echo "$n"`.
> Symptom: the final `echo` prints an empty string or 0 in bash, dash, mksh, yash, posh, BusyBox ash, and zsh in sh mode, and the real count in ksh93 and native zsh; the lab measures 0 versus 7 for the same 7-line input.
> Fix: feed the loop from a redirection (`done < file`), from a here-document, or from a temporary file; put the code that uses the variables inside a group on the right of the pipe (`cmd | { while ...; done; echo "$n"; }`, which the lab asserts always counts); or in bash 4.2 and later run `shopt -s lastpipe` with job control off.
> Cite: POSIX.1-2024 XCU 2.13 leaves it unspecified, which is why scripts must not depend on either outcome.

> [!warning] A command in the body reads the loop's stdin
> Trigger: `while read host; do ssh "$host" cmd; done < hosts`.
> Symptom: only the first host is processed, because `ssh` reads the rest of the file from the shared stdin; the lab's `steal` probe with a `/bin/cat >/dev/null` body runs exactly one iteration out of five.
> Fix: give the body command its own stdin (`ssh -n`, or `</dev/null` as in the lab's `steal-guarded`, five iterations), or read the loop's input from another descriptor (`while read -r line <&3; do ...; done 3< file`, the lab's `steal-fd3`, five iterations while the body still has its stdin).
> Cite: OpenBSD ssh(1) documents `-n` as redirecting stdin from `/dev/null`, and BashFAQ/001 names `ssh`, `ffmpeg`, and `mencoder` as commands that consume stdin inside a read loop and recommends the descriptor form.

> [!warning] An external command per line
> Trigger: `while IFS= read -r line; do printf '%s\n' "$line" | tr '[:lower:]' '[:upper:]'; done < file`.
> Symptom: about 3.7 ms per line on the benchmark machine (15 to 30 s for 5000 lines), against 12 ms for the one-pass `tr`; CPU is spent in `fork`, `execve`, and the loader.
> Fix: one `tr`, `awk`, `cut`, `sed`, or `xargs` over the whole stream, and in the loop only builtins and expansions (the lab's `key-loop` creates zero processes).
> Cite: measured above; the cost of a process is the subject of [[Fork-Avoidance]].

> [!warning] The last line has no newline
> Trigger: `printf 'a\nb\nc' | while IFS= read -r line; do ...; done`.
> Symptom: `read` returns 1 at EOF with `c` already in the variable, so the loop body never runs for `c`; the lab's plain loop counts 2 lines and the fixed one counts 3.
> Fix: `while IFS= read -r line || [ -n "$line" ]; do ...; done`; when a pathname is being read, POSIX warns that a non-empty variable with status 1 may be a truncated pathname, so decide whether a partial last record is acceptable before using it.
> Cite: POSIX.1-2024 XCU read, EXIT STATUS and APPLICATION USAGE; BashFAQ/001.

> [!warning] Plain read trims and unescapes
> Trigger: `read line` with the default `IFS` and no `-r`.
> Symptom: leading and trailing blanks vanish and a backslash escapes the next character; for the input line `  lead\tab  trail  ` the lab's plain mode gives `[leadtab  trail]` and the `IFS= read -r` mode gives the original line.
> Fix: always `IFS= read -r` unless the input format really has backslash escapes and field splitting.
> Cite: POSIX.1-2024 XCU read, DESCRIPTION; see [[The-read-Builtin]] and [[Field-Splitting-and-IFS]].

> [!warning] NUL bytes are dropped by `read`
> Trigger: reading binary or NUL-delimited data with a line loop, for example the output of `find -print0` without `-d ''`.
> Symptom: dash's `readcmd` does `if (c == '\0') continue;`, so NUL bytes are silently discarded and adjacent records merge; POSIX requires standard input to contain no null bytes unless `-d ''` is given.
> Fix: for NUL-delimited input use `read -r -d ''` in a shell that has it (POSIX.1-2024 added `-d`), or a single-pass tool that handles NUL (`xargs -0`, `find -exec ... {} +`).
> Cite: dash v0.5.12 `readcmd`; POSIX.1-2024 XCU read, STDIN and APPLICATION USAGE.

> [!warning] Hiding the producer's failure
> Trigger: `producer | while read -r line; do ...; done` under `set -e`.
> Symptom: the pipeline's status is the loop's, so a producer that failed halfway looks like success.
> Fix: read from a file the producer wrote, or use `pipefail` where the shell has it and check `PIPESTATUS`; see [[pipefail-and-PIPESTATUS]].
> Cite: POSIX.1-2024 XCU 2.9.2 (the shell waits for the last command; exit status is the last command's unless `pipefail`).

## Security and robustness

- Treat each line as data, never as shell text: `eval "$line"` and `sh -c "tool $line"` turn input into command injection; pass the value as an argument (`tool -- "$line"`) so it cannot be parsed as options or code.
- A line from an untrusted source is held whole in the shell's memory by `read`; if the input is attacker-controlled, bound it upstream (for example with `head -c` before the loop) rather than relying on the shell.
- Filenames can contain newlines, so a line loop over `ls` or `find -print` output corrupts or splits names; use `find -print0` with `read -r -d ''` or `xargs -0` (POSIX.1-2024 XCU read, APPLICATION USAGE).
- `IFS=` and `-r` on every `read`, `printf '%s\n'` rather than `echo`, and quoted expansions keep the data intact; the mangling case in the lab shows what omitting them does.
- A loop whose body starts a command that reads stdin is a silent data-loss bug, and one that depends on `lastpipe` or on ksh93's pipeline semantics is a portability bug that changes results without any error; test with the stub-and-count technique the lab uses.
- Process-creation counts are a robustness property: a loop that forks per line can hit a process limit (see [[Shell-Cost-Model]]) or exhaust PIDs under load, where the single pass cannot.

## The principal's view

The decision is about where the per-item cost goes and who has to maintain it.
Count processes first: a loop with zero external commands per line is a fine tool up to the low millions of lines, because it costs microseconds per line and keeps state in plain variables; a loop with even one external command per line has a cost of milliseconds per line on this class of machine and should be a single pass, `xargs`, or `find -exec ... {} +`.
Then choose the input form: a redirection from a file or a here-document keeps the loop in the current shell, avoids the one-byte reads on a pipe, and makes the variables visible afterwards; a pipe into the loop gives up all three in most shells.
The trade-off of `awk` over the loop is language and implementation risk: `awk` behavior differs between gawk, mawk, the one true awk, and BusyBox (see [[awk-Implementations]]), so pin the dialect or write the portable subset, and keep the program short enough to review.
The trade-off of `xargs` over the loop is that batching changes how failures and ordering surface, and that BSD and GNU differ on empty input and batch size (see [[xargs-and-Argument-Batching]]).
Reach for a different language when the per-line logic needs data structures, error handling, or tests beyond what an `awk` program of a screenful can carry, or when the data is large enough that a compiled tool is the only way to meet a latency or cost budget (see [[Shell-versus-Python-versus-Compiled-Benchmarks]] and [[When-to-Stop-Writing-Shell]]).
Before any rewrite, measure the actual stage with [[Measuring-with-hyperfine]], and for the large-data case read [[Big-Data-Pipelines]] and [[LC_ALL-C-for-Speed]].

## Interview questions

> [!question] L5: Predict the output of `printf 'a\nb\nc\n' | while read -r l; do n=$((n+1)); done; echo "${n:-0}"` in bash, dash, zsh, and ksh93.
>
> > [!success]- Answer
> > In bash and dash it prints `0`, because the loop is the last stage of a pipeline and those shells run it in a forked subshell, so the assignment to `n` never reaches the parent.
> > In native zsh and in ksh93 it prints `3`, because they run the last stage in the current shell.
> > POSIX.1-2024 XCU 2.13 allows both, so a portable script must not depend on either.
> > In bash 4.2 and later `shopt -s lastpipe` makes it print `3` when job control is off.
> >
> > Follow-up: How would you keep the pipeline and still use the count afterwards?

> [!question] L5: Why is `while read -r l; do printf '%s\n' "$l" | tr a-z A-Z; done < file` slow, and what replaces it?
>
> > [!success]- Answer
> > Every iteration creates a subshell for the builtin `printf` stage and a child for `tr`, which is a `fork`, an `execve`, loader startup, and a `wait` per line.
> > On the benchmark machine that was about 3.7 ms per line, against 12 ms for 5000 lines through one `tr`.
> > The replacement is `tr '[:lower:]' '[:upper:]' < file`, one process for the whole stream.
> >
> > Follow-up: What would you change if the per-line command had to be a command that does not read stdin, such as `mkdir`?

> [!question] L5: Debug this script: `while read host; do ssh "$host" uptime; done < hosts.txt` only reports the first host.
>
> > [!success]- Answer
> > `ssh` reads standard input, which is the same open file as the loop's input, so it consumes the rest of `hosts.txt` after the first line and the loop finds EOF.
> > Fix it with `ssh -n "$host" uptime`, or `ssh "$host" uptime </dev/null`, or read the host list on another descriptor: `while read -r host <&3; do ssh "$host" uptime; done 3< hosts.txt`.
> > Also use `IFS= read -r host` so blanks and backslashes in the line survive.
> >
> > Follow-up: Which POSIX rule makes the loop's input and the command's stdin the same file offset?

> [!question] L6: Why does a shell have to read a pipe one byte at a time in `read`, and why can bash read a regular file in blocks?
>
> > [!success]- Answer
> > The bytes after the newline belong to whoever reads next, and a shell cannot push them back into a pipe.
> > A pipe has no seekable offset, so reading ahead would lose data for the next command in the script or the loop body's children.
> > On a regular file the shell can read a 4096-byte block and then `lseek(2)` back by the unused bytes, which bash does with `zreadc` and `zsyncfd` (the check is `lseek` failing with `ESPIPE` in `fd_ispipe`).
> > The cost is that a loop fed by a pipe makes about one syscall per input byte: 3.96 million for the 200000-line file, which measured 3.7x slower than the file form in bash.
> >
> > Follow-up: What does `mapfile` do on a pipe, and does it avoid the cost?

> [!question] L6: What exactly does `{ IFS= read -r first; cat; }` do on a pipe versus a file, and why does the lab test it with a 6000-line input?
>
> > [!success]- Answer
> > In every shell `cat` must see exactly the bytes after the first line, so `read` takes no byte beyond the newline from a pipe, and on a file it must leave the offset just after the newline.
> > The lab uses 6000 lines (99,186 bytes, more than the 4096-byte block bash buffers) so that a shell reading even one block from a pipe would visibly lose bytes; it asserts that the count `cat` sees is the total minus the first line's 10 bytes, in both forms.
> > Passing it proves the handoff contract, not the number of syscalls.
> >
> > Follow-up: How would you count the actual `read(2)` calls on Linux, and what do you expect for bash on a pipe?

> [!question] L6: How many times does `xargs` run the utility for 100000 arguments, and what decides it?
>
> > [!success]- Answer
> > It is the data size over the command-line ceiling, not the line count: POSIX caps each command line at `{ARG_MAX}` minus 2048 bytes, and implementations pick their own batch size under that.
> > Here macOS BSD `xargs` ran `echo` 20 times and GNU findutils 4.11.0 ran it 5 times for 100000 numbers.
> > `-n N` forces a batch of N arguments, and `-P` runs batches in parallel on implementations that have it.
> >
> > Follow-up: What is the exit status when the utility fails in one batch?

> [!question] L7+: A nightly job reads a 50-million-line log with a bash loop calling `cut` and `date` per line and takes hours; design the replacement.
>
> > [!success]- Answer
> > First count processes per line: two external commands per line is 100 million `fork` and `execve` pairs at milliseconds each, so the process cost dominates and the cure is structural.
> > Replace the per-line `cut` with `awk -F` fields, convert dates in `awk` arithmetic or one `date` call over a batch, and read the file directly, not through a pipe.
> > If the logic carries state across lines, keep it in `awk` variables; if it outgrows a screenful of `awk`, move to a compiled tool or Python and compare with [[Shell-versus-Python-versus-Compiled-Benchmarks]].
> > Measure the baseline and each stage with hyperfine before and after, and check that the output is byte-identical on a sample, as the lab does for its loop and single-pass pairs.
> >
> > Follow-up: What locale setting is worth testing for a text-heavy `awk` or `sort` stage, and what does it risk?

> [!question] L7+: dash 0.5.12 reads every byte with `read(0, &c, 1)`, while dash master uses `pgetc` with `tee(2)`: explain the design and its limits.
>
> > [!success]- Answer
> > The contract is the same: stop exactly at the newline.
> > Master buffers when stdin is a seekable file (and then restores the offset with `lseek` in `flush_input`) and, for a pipe, uses `tee(2)` to copy up to a buffer's worth into a side pipe without consuming it from the real pipe, reads from the side pipe, and later drains from the real pipe only the bytes actually used.
> > `tee(2)` exists only on some systems; the build defines `USE_TEE` when `tee` is available, and on `EINVAL` the code falls back to one-byte reads.
> > So the speedup is platform- and version-dependent: Debian 13 ships dash 0.5.12 (the 1-byte path), the first release with the 2024-06-08 commits is 0.5.13 (dash v0.5.13 src/input.c), and `tee(2)` is Linux-only, so dash 0.5.13 on macOS still reads a pipe one byte at a time through the fallback.
> >
> > Follow-up: Why does your benchmark need to record the dash version?

> [!question] L7+: How do you prove in CI that a loop forks nothing per line, without a syscall tracer?
>
> > [!success]- Answer
> > Put counting stubs for the suspect commands first in `PATH`; each stub appends a byte to a file and then execs the real tool, so the byte count is the process count.
> > The lab does exactly that: 100 lines through the builtin-only loop with stubs for `cut`, `tr`, `awk`, `sed`, `expr`, `printf`, and `echo` must leave every counter at zero, and the single-pass form must leave its counter at one.
> > It only sees external commands found through `PATH`, so a builtin cannot be miscounted as a fork, and on Linux `strace -f -c -e trace=execve` is the complementary check (not run here).
> >
> > Follow-up: What would the stub approach miss, and how would you cover that?

## Related

Prerequisites: [[Fork-Avoidance]]

Next: [[Big-Data-Pipelines]]

See also: [[The-read-Builtin]], [[Shell-Cost-Model]], [[Measuring-with-hyperfine]], [[Subshells-and-the-Execution-Environment]], [[Pipelines-and-And-Or-Lists]], [[pipefail-and-PIPESTATUS]], [[Pipes-and-FIFOs]], [[File-Descriptors-and-Open-File-Descriptions]], [[mapfile-and-readarray]], [[Process-Substitution]], [[Field-Splitting-and-IFS]], [[xargs-and-Argument-Batching]], [[awk-Language]], [[awk-Implementations]], [[tr-cut-and-paste]], [[Four-Userlands-GNU-BSD-BusyBox-uutils]], [[LC_ALL-C-for-Speed]], [[Shell-versus-Python-versus-Compiled-Benchmarks]], [[When-to-Stop-Writing-Shell]]

## Further reading

- [POSIX.1-2024 XCU read](https://pubs.opengroup.org/onlinepubs/9799919799/utilities/read.html): defines the exit status, the intrinsic requirement, `-d`, and the end-of-file rules the loop idioms depend on.
- [POSIX.1-2024 XCU 2 Shell Command Language](https://pubs.opengroup.org/onlinepubs/9799919799/utilities/V3_chap02.html): 2.9.2 pipelines, 2.9.4.5 the `while` loop, and 2.13 the shell execution environment that allows the last pipeline stage in either place.
- [POSIX.1-2024 XCU xargs](https://pubs.opengroup.org/onlinepubs/9799919799/utilities/xargs.html): the `{ARG_MAX}` minus 2048 rule, `-n`, `-r`, and the empty-input rule.
- [Linux read(2)](https://man7.org/linux/man-pages/man2/read.2.html): the shared file offset that forces the shell to stop at the newline.
- [Linux pipe(7)](https://man7.org/linux/man-pages/man7/pipe.7.html): pipe capacity and the semantics that make a pipe unrewindable.
- [bash builtins/read.def](https://raw.githubusercontent.com/mirror/bash/master/builtins/read.def): `read_builtin` and the `unbuffered_read` decision.
- [bash lib/sh/zread.c](https://raw.githubusercontent.com/mirror/bash/master/lib/sh/zread.c): `zread`, `zreadc`, and `zsyncfd`, the buffered path and the `lseek` back.
- [dash src/input.c](https://git.kernel.org/pub/scm/utils/dash/dash.git/plain/src/input.c): the stdin buffering, `tee(2)` path, and `flush_input` in dash master.
- [dash src/miscbltin.c at v0.5.12](https://git.kernel.org/pub/scm/utils/dash/dash.git/plain/src/miscbltin.c?h=v0.5.12): the one-byte `read(0, &c, 1)` loop in `readcmd`.
- [BusyBox shell/shell_common.c](https://raw.githubusercontent.com/mirror/busybox/master/shell/shell_common.c): the `poll` and one-byte `read` per character in `shell_builtin_read`.
- [zsh Src/exec.c](https://raw.githubusercontent.com/zsh-users/zsh/master/Src/exec.c): the sh-mode rule that forks the last stage of a multi-stage pipeline.
- [mksh exec.c](https://raw.githubusercontent.com/MirBSD/mksh/master/exec.c): how `execute` runs every pipeline command through `exchild`.
- [OpenBSD ssh(1)](https://man.openbsd.org/ssh.1): the `-n` option that exists because `ssh` consumes stdin.
- [BashFAQ/001](https://mywiki.wooledge.org/BashFAQ/001): maintainer documentation of the read-loop idioms, the missing final newline, and commands that eat the loop's input.
