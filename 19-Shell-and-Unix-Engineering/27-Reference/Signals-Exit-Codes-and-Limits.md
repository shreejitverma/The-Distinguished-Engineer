---
type: concept
track: [sde, distinguished]
level:
status: solid
last_reviewed:
sources:
  - "https://pubs.opengroup.org/onlinepubs/9799919799/utilities/V3_chap02.html"
  - "https://pubs.opengroup.org/onlinepubs/9799919799/utilities/kill.html"
  - "https://pubs.opengroup.org/onlinepubs/9799919799/utilities/ulimit.html"
  - "https://pubs.opengroup.org/onlinepubs/9799919799/utilities/timeout.html"
  - "https://pubs.opengroup.org/onlinepubs/9799919799/utilities/nohup.html"
  - "https://pubs.opengroup.org/onlinepubs/9799919799/utilities/env.html"
  - "https://pubs.opengroup.org/onlinepubs/9799919799/utilities/wait.html"
  - "https://pubs.opengroup.org/onlinepubs/9799919799/utilities/getconf.html"
  - "https://pubs.opengroup.org/onlinepubs/9799919799/basedefs/limits.h.html"
  - "https://pubs.opengroup.org/onlinepubs/9799919799/basedefs/signal.h.html"
  - "https://pubs.opengroup.org/onlinepubs/9799919799/functions/V2_chap02.html"
  - "https://man7.org/linux/man-pages/man7/signal.7.html"
  - "https://man7.org/linux/man-pages/man2/execve.2.html"
  - "https://man7.org/linux/man-pages/man2/wait.2.html"
  - "https://man7.org/linux/man-pages/man2/getrlimit.2.html"
  - "https://man7.org/linux/man-pages/man2/sigaction.2.html"
  - "https://raw.githubusercontent.com/torvalds/linux/master/kernel/exit.c"
  - "https://raw.githubusercontent.com/torvalds/linux/master/fs/exec.c"
  - "https://raw.githubusercontent.com/torvalds/linux/master/include/uapi/linux/binfmts.h"
  - "https://raw.githubusercontent.com/torvalds/linux/master/include/uapi/linux/limits.h"
  - "https://raw.githubusercontent.com/torvalds/linux/master/kernel/signal.c"
  - "https://raw.githubusercontent.com/apple-oss-distributions/xnu/main/bsd/sys/signal.h"
  - "https://raw.githubusercontent.com/apple-oss-distributions/xnu/main/bsd/sys/syslimits.h"
  - "https://sources.debian.org/data/main/b/bash/5.2.37-2/jobs.c"
  - "https://sources.debian.org/data/main/b/bash/5.2.37-2/execute_cmd.c"
  - "https://sources.debian.org/data/main/b/bash/5.2.37-2/shell.h"
  - "https://git.kernel.org/pub/scm/utils/dash/dash.git/plain/src/exec.c"
  - "https://git.kernel.org/pub/scm/utils/dash/dash.git/plain/src/jobs.c"
  - "https://raw.githubusercontent.com/zsh-users/zsh/zsh-5.9/Src/exec.c"
  - "https://raw.githubusercontent.com/MirBSD/mksh/master/exec.c"
  - "https://raw.githubusercontent.com/magicant/yash/2.58.1/exec.c"
  - "https://raw.githubusercontent.com/magicant/yash/2.58.1/exec.h"
  - "https://raw.githubusercontent.com/magicant/yash/2.58.1/job.h"
  - "https://raw.githubusercontent.com/mirror/busybox/master/shell/ash.c"
  - "https://raw.githubusercontent.com/ksh93/ksh/dev/src/cmd/ksh93/include/shell.h"
  - "https://sources.debian.org/data/main/p/posh/0.14.1/exec.c"
  - "https://sources.debian.org/data/main/p/posh/0.14.1/io.c"
  - "https://raw.githubusercontent.com/MirBSD/mksh/mksh-R59c/exec.c"
  - "https://www.freedesktop.org/software/systemd/man/latest/systemd.exec.html"
  - "https://www.cons.org/cracauer/sigint.html"
  - "https://services.nvd.nist.gov/rest/json/cves/2.0?cveId=CVE-2024-6387"
  - "https://services.nvd.nist.gov/rest/json/cves/2.0?cveId=CVE-2025-25204"
---

# Signals, Exit Codes, and Limits

> [!summary] Claim
> A process's fate reaches its parent as one 16-bit wait status, the shell flattens it into the single integer `$?` with offsets that differ per shell, and the limits that bound the whole exchange (exec argument size, name and path length, descriptors, signal numbers) are constants that differ per operating system, so a portable script reads them at run time and never hard-codes a number it has not looked up.

Part of [Reference](README.md) in [Shell and Unix Engineering](../README.md).

## TL;DR

- Mechanism: the kernel stores `(status & 0xff) << 8` for a normal exit or the signal number in the low 7 bits for a death by signal, `waitpid()` hands that to the shell, and the shell folds it into `$?` as the exit byte, `128 + N`, `256 + N` (ksh93), or `384 + N` (yash).
- Rule: treat `$?` above 128 as "probably a signal", decode it with the shell's own `kill -l "$?"` rather than arithmetic, keep your own exit codes in 1-125, and read every limit from `getconf`, `ulimit`, or `limits.h` instead of copying a number from a blog.
- Trap: status 127 does not always mean "not found" (zsh returns it for `E2BIG`, "Argument list too long"), status 143 does not prove a `SIGTERM` (an `exit 143` looks identical in 128-offset shells), and the same signal has a different number, and so a different `$?`, on Linux and macOS.
- Portability fact: POSIX fixes only 126, 127, "greater than 128 for a signal", and the eight `kill -signal_number` values (0, 1, 2, 3, 6, 9, 14, 15); everything else here (`SIGUSR1` is 10 on Linux and 30 on macOS, `PIPE_BUF` is 4096 and 512, `PATH_MAX` is 4096 and 1024) is implementation-defined.
- When not to use it: do not smuggle a structured failure into an 8-bit status; once a caller needs which item failed or whether to retry, write a report to stdout or a file and keep the status as the summary.

## Mental model

```mermaid
flowchart TD
  Done["Process ends"] --> How{"How"}
  How -->|"_exit(n)"| Exit["wait status<br/>(n and 0xff) in bits 8-15"]
  How -->|"fatal signal S"| Sig["wait status<br/>S in bits 0-6, core flag bit 7"]
  How -->|"shell cannot exec it"| Fail["shell sets 126 or 127<br/>no child ever ran the command"]
  Exit --> Shell["shell turns it into $?"]
  Sig --> Shell
  Shell -->|"exit byte"| Plain["$? = n"]
  Shell -->|"signal"| Off["$? = 128+S<br/>ksh93 256+S, yash 384+S"]
  Fail --> Use
  Plain --> Use["consumers: if, &&, set -e,<br/>cron, CI, systemd"]
  Off --> Use
  Limits["limits: ARG_MAX, PATH_MAX,<br/>NAME_MAX, RLIMIT_*"] -.->|"exec or syscall fails"| Fail
  Limits -.->|"RLIMIT_CPU, RLIMIT_FSIZE"| Sig
```

The top path is what a process can tell its parent: an 8-bit number or the number of the signal that killed it, never both.
The shell is the only place the two are merged, and POSIX lets it merge them any way it likes as long as a signal death is greater than 128, which is why one wait status becomes 143, 271, or 399 depending on the shell.
The third branch is not a child's outcome at all: when `execve()` fails, the shell itself writes 126 or 127 into `$?`, and which `errno` maps to which of the two is the shell's choice.
The dotted arrows are the limits: an oversize argument list turns an exec into a failure the shell must classify, and a resource limit such as `RLIMIT_FSIZE` turns into a signal death the shell must number.

## How it works

### The wait status

A terminating process stores one integer for its parent.
On Linux the `exit_group` system call is `do_group_exit((error_code & 0xff) << 8)`, so only the low 8 bits of the argument survive and they sit in bits 8 to 15 (Linux `kernel/exit.c`, `SYSCALL_DEFINE1(exit_group)`, master as fetched 2026-11).
A death by signal leaves the high byte zero and puts the signal number in bits 0 to 6, with bit 7 set when a core image was written (`wait(2)` documents `WCOREDUMP`).
`waitpid()` returns that value and `WIFEXITED`, `WEXITSTATUS`, `WIFSIGNALED`, `WTERMSIG`, and `WIFSTOPPED` take it apart.
POSIX states the consequence for C programs: the shell's status for a normal exit equals the value passed to `_Exit()`, `_exit()`, or `exit()` modulo 256 (POSIX.1-2024 XCU 2.8.2).
The lab probe shows the encoding without a shell in the way: `_exit(42)` yields raw status `0x2a00`, `_exit(256)` yields `0x0000`, `_exit(300)` yields `0x2c00`, and a `SIGTERM` death yields `0x000f` (lab tests 4 and 5).
The details of the macros, `waitid()`, and why `WEXITSTATUS` without a `WIFEXITED` check is a bug are in [[Exit-Status-and-Wait-Status]].

### Signals: numbers, defaults, and the three that cannot be caught

POSIX gives the `kill` utility a fixed table of eight numbers: 0, 1 `SIGHUP`, 2 `SIGINT`, 3 `SIGQUIT`, 6 `SIGABRT`, 9 `SIGKILL`, 14 `SIGALRM`, and 15 `SIGTERM`; any other number passed to `kill` has undefined effect (POSIX.1-2024 XCU kill, `-signal_number`).
Every other number is the platform's.
Linux numbers signals by architecture, and the table below is x86 and ARM (and most others); Alpha, SPARC, MIPS, and PA-RISC differ (`signal(7)`).
macOS numbers them from the BSD tradition (XNU `bsd/sys/signal.h`).
The default action column is POSIX.1-2024 (`<signal.h>`): T terminate, A terminate and allow a core image, I ignore, S stop, C continue.

| Signal | Linux (x86, ARM) | macOS | Default | `$?` if it kills (Linux, macOS, 128 offset) |
|---|---|---|---|---|
| `SIGHUP` | 1 | 1 | T | 129, 129 |
| `SIGINT` | 2 | 2 | T | 130, 130 |
| `SIGQUIT` | 3 | 3 | A | 131, 131 |
| `SIGILL` | 4 | 4 | A | 132, 132 |
| `SIGTRAP` | 5 | 5 | A | 133, 133 |
| `SIGABRT` | 6 | 6 | A | 134, 134 |
| `SIGBUS` | 7 | 10 | A | 135, 138 |
| `SIGFPE` | 8 | 8 | A | 136, 136 |
| `SIGKILL` | 9 | 9 | T, cannot be caught | 137, 137 |
| `SIGUSR1` | 10 | 30 | T | 138, 158 |
| `SIGSEGV` | 11 | 11 | A | 139, 139 |
| `SIGUSR2` | 12 | 31 | T | 140, 159 |
| `SIGPIPE` | 13 | 13 | T | 141, 141 |
| `SIGALRM` | 14 | 14 | T | 142, 142 |
| `SIGTERM` | 15 | 15 | T | 143, 143 |
| `SIGCHLD` | 17 | 20 | I | not fatal |
| `SIGCONT` | 18 | 19 | C | not fatal |
| `SIGSTOP` | 19 | 17 | S, cannot be caught | not fatal |
| `SIGTSTP` | 20 | 18 | S | not fatal |
| `SIGTTIN`, `SIGTTOU` | 21, 22 | 21, 22 | S | not fatal |
| `SIGURG` | 23 | 16 | I | not fatal |
| `SIGXCPU` | 24 | 24 | A | 152, 152 |
| `SIGXFSZ` | 25 | 25 | A | 153, 153 |
| `SIGVTALRM` | 26 | 26 | T | 154, 154 |
| `SIGWINCH` | 28 | 28 | I | not fatal |
| `SIGSYS` | 31 | 12 | A | 159, 140 |

The numbers are from `signal(7)` and XNU `signal.h`; the macOS column was also printed by the lab probe on the host (lab test 2), and the probe's delivery test confirms the T, S, and I classes by actually raising each signal (lab test 6).
Two rows deserve a second look: status 138 is `SIGUSR1` on Linux but `SIGBUS` on macOS, and 140 is `SIGUSR2` on Linux but `SIGSYS` on macOS, so a CI rule that maps statuses to causes is wrong on one of the two systems.
`SIGKILL` and `SIGSTOP` cannot be given a disposition: `sigaction()` fails with `EINVAL` (POSIX.1-2024 XSH 2.4.3 "SIG_IGN" and `sigaction(2)`; lab test 7).
A signal whose default action is "stop" is discarded rather than delivered when the process is in an orphaned process group, which applies to `SIGTSTP`, `SIGTTIN`, and `SIGTTOU` but not to `SIGSTOP` (POSIX.1-2024 XSH 2.4.3).
Dispositions, masks, and the kernel delivery path are in [[Signals-Dispositions-Masks-and-Delivery]], and terminal-generated stops in [[Job-Control-Signals]].

Standard signals do not queue: ten `kill -USR1` sent while the signal is blocked leave one pending (`signal(7)`).
Real-time signals queue, default to terminating the process, and are numbered `SIGRTMIN` to `SIGRTMAX`.
The Linux kernel supports 32 to 64, but glibc reserves the first two or three for its threads and raises `SIGRTMIN` to 34 or 35, so `signal(7)` tells programs never to hard-code a real-time signal number.
The lab probe shows the split on a Linux host through `NSIG` 65 and `SIGRTMIN` 34 or 35, and on macOS through `NSIG` 32 and no real-time signals at all (lab test 3).

### From wait status to `$?`

POSIX orders the cases, and the order matters (POSIX.1-2024 XCU 2.8.2):

1. If the command is not found, the status is 127.
2. Otherwise, if it was found but is not an executable utility, the status is 126.
3. Otherwise, if it was terminated by a signal, the status is greater than 128, identifies the signal in an implementation-defined way, and may exceed 255.
4. Otherwise it is the `WEXITSTATUS` value, which for a C program is the `_exit()` argument modulo 256.

Steps 1 and 2 are the shell's own findings, made before or instead of a child running; step 3 is where the offset is chosen.
bash computes `128 + WTERMSIG(status)` in `process_exit_status()` (bash 5.2.37 `jobs.c`, as packaged by Debian).
dash does `retval = WTERMSIG(status)` followed by `retval += 128` in `getstatus()` (dash `src/jobs.c`, master as fetched 2026-11).
ksh93 reserves a bit, `SH_EXITSIG` of `0400` (256), for "signal exit" (ksh93 `include/shell.h`), so its signal statuses are `256 + N`.
yash's `job.h` defines `TERMSIGOFFSET` as 384 and carries the comment "128 in bash/zsh/dash/pdksh/mksh/posh, 256 in ksh" (yash 2.58.1 `job.h`).
The consequence is measurable without any signal-sending machinery: in a 128-offset shell, a program that dies of `SIGTERM` and a program that calls `_exit(143)` produce the same `$?`, while ksh93 reports 271 for the first and yash 399 (lab test 9; measured by hand 2026-11 with ksh93u+ 2012-08-01 giving `signal=271 exit=143`).
POSIX gives the reverse mapping: `kill -l` with an `exit_status` operand that is a `$?` value for a signal death writes the signal name, and the standard's own example is `echo job terminated by signal SIG$(kill -l $stat).` (POSIX.1-2024 XCU kill).
That works only where the shell understands its own offset: measured by hand 2026-11, `kill -l 143` prints `TERM` in bash 5.3, bash 3.2, dash, zsh 5.9, and ksh93u+ 2012, while `kill -l 271` is rejected by bash ("invalid signal specification") and dash ("invalid signal number or exit status"), decoded to `TERM` by ksh93u+ and by Apple's `/bin/zsh` 5.9, and echoed back unchanged as `271` with status 0 by zsh 5.9.2 (not asserted in the lab).

The `exit` utility closes the loop (POSIX.1-2024 XCU 2.15 exit).
With no operand it uses the current `$?`, so `exit` after a signal death in a 128-offset shell is a plain exit with status 143, not a signal death, and the signal is lost to the next parent.
An operand from 0 to 255 becomes that exit status; since POSIX.1-2024, an operand above 256 that equals the status the shell assigns to a signal death must make the wait status show death by that signal, and any other value, including exactly 256, is unspecified.
In practice the shells fold: `exit 256` gives 0 and `exit 300` gives 44 (lab test 10), and [[Exit-Status-and-Wait-Status]] records the one exception, ksh93u+ 2012 dying by signal 1 on `exit 257`.
The idiom that keeps the signal visible to the parent is to reset the disposition and re-raise it, covered in [[Cleanup-Traps-and-Re-Raising-Signals]]; POSIX makes `timeout` do exactly that, terminating itself "with the same signal" when the utility was killed by one (POSIX.1-2024 XCU timeout).

### 126 and 127: who decides, and on which `errno`

Both statuses are produced by the shell after a failed `execve()` (or a failed path search), so the mapping from `errno` to 126 or 127 lives in each shell and the shells disagree on the less common errors.

| Shell | Reported as not found (127) | Reported as not executable (126) | Source |
|---|---|---|---|
| POSIX.1-2024 | the command is not found | the command is found but is not an executable utility | XCU 2.8.2 |
| bash 5.2.37 | `ENOENT` | every other `errno` | `shell_execve()`: `last_command_exit_value = (i == ENOENT) ? EX_NOTFOUND : EX_NOEXEC`, with `EX_NOEXEC` 126 and `EX_NOTFOUND` 127 in `shell.h` |
| dash | `ELOOP`, `ENAMETOOLONG`, `ENOENT`, `ENOTDIR` | every other `errno` | `shellexec()` in `src/exec.c`, "Map to POSIX errors" |
| BusyBox ash | `ELOOP`, `ENAMETOOLONG`, `ENOENT`, `ENOTDIR` | every other `errno` | `shellexec()` in `shell/ash.c`, same switch |
| mksh | `ENOENT`, `ELOOP`, `ENAMETOOLONG` (master); none after a path search found the file (R59c, 2020) | every other `errno` (master); every `execve()` error but `ENOEXEC` (R59c) | master `exec.c`, `switch (rv)` after `execve()`; R59c `exec.c`, `errorfx(126, ...)` after `execve()` |
| yash 2.58.1 | `ENOENT` | every other `errno` | `exec.c`: `(saveerrno == ENOENT) ? Exit_NOTFOUND : Exit_NOEXEC`; `Exit_NOEXEC` 126 and `Exit_NOTFOUND` 127 in `exec.h` |
| zsh 5.9 | every `errno` except the two in the next column, including `E2BIG` | `EACCES` and `ENOEXEC` only | `execute()` in `Src/exec.c`, after `zexecve()` returns the `errno`: `_exit((eno == EACCES \|\| eno == ENOEXEC) ? 126 : 127)` |
| ksh93u+ 2012 | a missing path (measured) | a plain file, a directory, and `E2BIG` (measured) | lab tests 11 and 12 |
| posh 0.14.1 | the not-found path (`rv = 127`) | a command found but not executable (`rv = 126;` with the comment `POSIX`); a failed `execve()` other than `ENOEXEC`, `E2BIG` included, goes to `errorf()`, which sets `exstat = 1`, so by source reading it is 1, not 126 (not run) | `exec.c`; `errorf()` in `io.c` |

The zsh row is the one that bites: an `E2BIG` is neither `EACCES` nor `ENOEXEC`, so zsh reports 127, the "command not found" status, for a command that exists and was handed too much.
The lab proves it by building a real payload and running `/usr/bin/env true "$payload"`: bash, dash, and ksh93u+ give 126, zsh and `zsh --emulate sh` give 127 (lab test 12, measured by hand on the host 2026-11), and mksh, yash, and BusyBox ash follow from the source rows above.
Other utilities reuse the same two numbers for the same two conditions: `env` returns 126 and 127 for "found but could not be invoked" and "could not be found" and reserves 1 to 125 for its own errors (POSIX.1-2024 XCU env), `nohup` returns 126 and 127 (POSIX.1-2024 XCU nohup), and `timeout` adds 124 for "the time limit was reached" and 125 for "an error other than the two described below occurred", the two being 126 and 127 (POSIX.1-2024 XCU timeout).
The exit `128` is reserved by POSIX for "an unrecoverable read error was detected by the shell while reading commands" (POSIX.1-2024 XCU 2.15 exit, APPLICATION USAGE).
That leaves 1 to 125 as the range an application can use without colliding with anything the shell or `env`, `nohup`, and `timeout` say, a convention developed in [[Exit-Code-Contracts]].

### Limits: three mechanisms, and which one answers which question

A limit reaches a script by one of three routes.
Compile-time constants in `<limits.h>` give a minimum that every conforming system meets (`_POSIX_ARG_MAX` 4096, `_POSIX_CHILD_MAX` 25, `_POSIX_NAME_MAX` 14, `_POSIX_NGROUPS_MAX` 8, `_POSIX_OPEN_MAX` 20, `_POSIX_PATH_MAX` 256, `_POSIX_PIPE_BUF` 512, `_POSIX_RTSIG_MAX` 8, `_POSIX_SIGQUEUE_MAX` 32; POSIX.1-2024 XBD `<limits.h>`).
Run-time queries, `sysconf()` and `pathconf()` in C and the `getconf` utility in a shell, give this system's value, and for the path-related ones the value depends on the file system you ask about (POSIX.1-2024 XCU getconf).
Resource limits, `getrlimit()` and `setrlimit()` in C and the `ulimit` builtin in a shell, are per-process caps with a soft and a hard value: a process may move its soft limit anywhere up to the hard limit, may irreversibly lower the hard limit, and only a privileged process may raise it (POSIX.1-2024 XCU ulimit).
`ulimit` options POSIX defines are `-H`, `-S`, `-a`, `-c` (512-byte units), `-d` (1024), `-f` (512), `-n` (a count, one greater than the highest descriptor), `-s` (1024), `-t` (seconds, XSI), and `-v` (1024); a bare `ulimit -n N` with neither `-H` nor `-S` sets both limits.
The lab compares the shell's `ulimit -Sn` and `ulimit -Hn` with the kernel's `RLIMIT_NOFILE` read by `getrlimit()` and finds them identical in every shell that has the builtin; posh has none (lab test 13).
[[Resource-Limits-and-ulimit]] covers each resource, the units that differ between bash and everything else, and enforcement.

Three limits decide most real failures, and each has a mechanism worth knowing.

`ARG_MAX` bounds the bytes of arguments plus environment that one `execve()` accepts, and the shell's own variables are not subject to it, because a builtin never execs.
On Linux 2.6.23 and later the limit is derived from the soft `RLIMIT_STACK`: in `bprm_stack_limits()` the kernel takes the smaller of three quarters of `_STK_LIM` and a quarter of the stack limit, then raises it to at least the legacy 32 pages (`ARG_MAX` 131072) and subtracts the space for the `argv` and `envp` pointers (Linux `fs/exec.c`; `execve(2)`).
With the default 8 MiB stack that is a quarter of 8 MiB, 2 MiB (arithmetic from `bprm_stack_limits()`, lines `limit = _STK_LIM / 4 * 3; limit = min(limit, bprm->rlim_stack.rlim_cur / 4);` and `_STK_LIM` of 8 MiB in `include/uapi/linux/resource.h`, read 2026-11-29; not run, because the lab ran on macOS), and an unlimited stack caps at three quarters of `_STK_LIM`, 6 MiB.
Separately, a single argument or environment string may not exceed `MAX_ARG_STRLEN`, 32 pages (Linux `include/uapi/linux/binfmts.h`), which is 131072 bytes with 4 KiB pages, so on Linux one 200000-byte argument fails with `E2BIG` even though `getconf ARG_MAX` reports megabytes (`execve(2)`).
macOS is simpler: `ARG_MAX` is the constant 1 MiB for macOS targets (XNU `bsd/sys/syslimits.h`), and the probe reads 1048576 from `sysconf()`.
The lab uses a payload of exactly `getconf ARG_MAX` bytes, which exceeds the limit on both systems for different reasons, and a 100000-byte control that passes on both (lab test 12).
The full arithmetic, `xargs` batching, and the environment's share are in [[Program-Startup-argv-envp-and-ARG_MAX]].

`PATH_MAX` and `NAME_MAX` bound a whole path and one component.
Linux defines `PATH_MAX` 4096, `NAME_MAX` 255, and `PIPE_BUF` 4096 (Linux `include/uapi/linux/limits.h`); macOS defines 1024, 255, and 512 (XNU `syslimits.h`).
The boundary is exact and the lab finds it by building real objects rather than reading a header: a path of `PATH_MAX - 1` bytes made of `./` pairs resolves, a path of `PATH_MAX` bytes fails with `ENAMETOOLONG`, a file name of `NAME_MAX` bytes is created, and one of `NAME_MAX + 1` bytes fails with `ENAMETOOLONG` (lab tests 17 and 18, run on macOS arm64).
`PIPE_BUF` is the largest write that is atomic on a pipe, not the pipe's capacity (see [[PIPE_BUF-and-Write-Atomicity]]).

`RLIMIT_NOFILE` bounds open descriptors; exceeding it fails `open`, `pipe`, and `dup` with `EMFILE` (`getrlimit(2)`).
Two resource limits turn into signals rather than errors: `RLIMIT_CPU` raises `SIGXCPU` and `RLIMIT_FSIZE` raises `SIGXFSZ` (`getrlimit(2)`), and by the table above those deaths read 152 and 153 in a 128-offset shell.

### The exit-code ranges in circulation

| Range or value | Meaning | Source |
|---|---|---|
| 0 | success | POSIX.1-2024 XCU 2.8.2 |
| 1-125 | the application's own; `env` and `timeout` reserve part of it for themselves | POSIX.1-2024 XCU env, timeout |
| 2 | bash's `EX_BADUSAGE`, "usage messages by builtins" | bash 5.2.37 `shell.h` |
| 64-78 | `sysexits.h` (`EX_USAGE` 64 to `EX_CONFIG` 78), still listed by systemd | `systemd.exec(5)`, "BSD exit codes" |
| 124 | `timeout`: the time limit was reached | POSIX.1-2024 XCU timeout |
| 125 | `timeout`: an error in `timeout` itself | POSIX.1-2024 XCU timeout |
| 126 | found but not executable | POSIX.1-2024 XCU 2.8.2 |
| 127 | not found | POSIX.1-2024 XCU 2.8.2 |
| 128 | unrecoverable read error while reading commands | POSIX.1-2024 XCU 2.15 exit |
| 129 and up | a signal, `128 + N` in most shells, `256 + N` in ksh93, `384 + N` in yash | XCU 2.8.2; shell sources above |
| 200-245 | systemd's own exec failures, for example 203 `EXIT_EXEC` when `execve()` fails | `systemd.exec(5)`, "Process Exit Codes" (as of 2026-11) |

The sysexits and systemd ranges overlap nothing in POSIX, but a service whose own code lands in 200 to 245 reads as a systemd failure in its journal.

## Numbers and limits

| Quantity | Linux | macOS | Source and date |
|---|---|---|---|
| Exit status bits the parent can see | 8 (`(code & 0xff) << 8`) | 8 | Linux `kernel/exit.c`; lab test 4 (macOS, Darwin 27.3.0 arm64, 2026-11) |
| `_exit(300)` seen by `waitpid()` | 44 | 44 | lab test 4 (macOS); Linux by the same source line |
| Raw wait status `_exit(42)`, `_exit(256)`, `SIGTERM`, `SIGKILL` | `0x2a00`, `0x0000`, `0x000f`, `0x0009` | same | lab tests 4 and 5 (macOS) |
| Raw wait status of a `SIGSTOP`ped child | `0x137f` (stop signal 19) | `0x117f` (stop signal 17) | macOS measured by hand with `wstatus signal STOP` 2026-11; Linux computed from `signal(7)` (stop signal 19 in bits 8-15, `0x7f` in the low byte) |
| Signals 1-31 | yes (x86, ARM); `NSIG` 65 | yes; `NSIG` 32 | lab test 3; `signal(7)`; XNU `signal.h` |
| Real-time signals | kernel 32-64; glibc `SIGRTMIN` 34, musl 35; `SIGRTMAX` 64 | none | `signal(7)`; lab test 3; musl value measured in the shell matrix (as of 2026-10) |
| Signal exit offset | 128 (most shells), 256 (ksh93), 384 (yash) | same | lab tests 8 and 9 (bash, dash, zsh, ksh93u+ on the host); yash and ksh93u+m from the shell matrix (as of 2026-10) |
| `SIGTERM` death in `$?` | 143, 271, 399 | same | as above |
| Exit status for `exit 256`, `exit 300` in a shell | 0, 44 | 0, 44 | lab test 10 (host shell); sibling lab for the other shells |
| `ARG_MAX` | derived from the stack limit: 2 MiB at the default 8 MiB stack, floor 128 KiB, cap 6 MiB | 1048576 (1 MiB) | Linux `fs/exec.c`, `execve(2)` (Linux value computed, not run here); macOS XNU `syslimits.h` and lab test 16 |
| Longest single argument or environment string | `MAX_ARG_STRLEN`: 32 pages, 131072 bytes with 4 KiB pages | within `ARG_MAX` | Linux `binfmts.h`, `execve(2)` |
| `PATH_MAX`, `NAME_MAX`, `PIPE_BUF` | 4096, 255, 4096 | 1024, 255, 512 | Linux `limits.h`; XNU `syslimits.h`; lab tests 16 to 18 (macOS) |
| `sysconf(_SC_CHILD_MAX)`, `sysconf(_SC_OPEN_MAX)`, `NGROUPS_MAX` | rlimit-derived | 6000, 1048576, 16 | printed by the probe's `limits` mode, which lab test 15 runs but checks only against the POSIX minimums (macOS host, re-run 2026-11-29); the headers say 266, 10240, 16, so the header constant is not the run-time value |
| `ulimit -Sn`, `ulimit -Hn` | kernel default, then the launcher's | 1048576, unlimited on this host (the login shell had raised the soft limit above the launchd default) | lab test 13 (macOS host, 2026-11) |
| POSIX minimums | `_POSIX_ARG_MAX` 4096, `_POSIX_CHILD_MAX` 25, `_POSIX_NAME_MAX` 14, `_POSIX_NGROUPS_MAX` 8, `_POSIX_OPEN_MAX` 20, `_POSIX_PATH_MAX` 256, `_POSIX_PIPE_BUF` 512, `_POSIX_RTSIG_MAX` 8, `_POSIX_SIGQUEUE_MAX` 32 | same | POSIX.1-2024 XBD `<limits.h>`; lab test 15 checks the measured values against them |
| Signal that follows `RLIMIT_CPU`, `RLIMIT_FSIZE` | `SIGXCPU` 24, `SIGXFSZ` 25 | 24, 25 | `getrlimit(2)`; XNU `signal.h` |

## Portability

Shell behavior.
"Lab" cells are assertions of the lab or hand measurements on the macOS host (bash 3.2.57, bash 5.3.20, dash from Homebrew `dash-shell` 0.5.13.5, zsh 5.9, ksh93u+ 2012-08-01, 2026-11); "source" cells cite the file read; "matrix" cells come from the vault's shell matrix runs of 2026-10 and have not been re-run for this page.

| Behavior | POSIX sh | macOS bash 3.2 | bash 5.x | zsh | zsh `--emulate sh` | dash | ksh93 | mksh | yash | posh | BusyBox ash |
|---|---|---|---|---|---|---|---|---|---|---|---|
| `$?` after a `SIGTERM` death | greater than 128 | 143 (lab) | 143 (lab) | 143 (lab) | 143 (lab) | 143 (lab) | u+: 271 (lab); u+m: 271 (matrix) | 143 (matrix) | 399 (matrix) | 143 (matrix) | 143 (matrix) |
| `exit 143` equals a `SIGTERM` death | not required | yes (lab) | yes (lab) | yes (lab) | yes (lab) | yes (lab) | no (lab, u+) | yes (matrix) | no (matrix) | yes (matrix) | yes (matrix) |
| `exit 256`, `exit 300` give 0, 44 | 256 unspecified | yes (lab) | yes (lab) | yes (lab) | yes (lab) | yes (lab) | yes (lab, u+) | yes ([[Exit-Status-and-Wait-Status]] lab) | yes (same) | yes (same) | yes (same) |
| Missing command is 127, non-executable file or directory is 126 | required | yes (lab) | yes (lab) | yes (lab) | yes (lab) | yes (lab) | yes (lab, u+) | yes (source) | yes (source) | yes (source) | yes (source) |
| `E2BIG` on exec | 126 (not executable) | 126 (lab) | 126 (lab) | 127 (lab) | 127 (lab) | 126 (lab) | 126 (lab, u+) | 126 (source) | 126 (source) | 1 by source (`errorf()`), not run; the lab asserts only non-zero | 126 (source) |
| `ulimit -Sn`, `-Hn` builtin | defined (XCU ulimit) | yes (lab) | yes (lab) | yes (lab) | yes (lab) | yes (lab) | yes (lab, u+) | yes ([[Resource-Limits-and-ulimit]] lab) | yes (same) | no builtin (same) | yes (same) |
| `kill -l "$?"` after a 128-offset death | names the signal | `TERM` (hand) | `TERM` (hand) | `TERM` (hand) | not run | `TERM` (hand) | `TERM` (hand, u+) | not run | not run | not run | not run |
| `kill -l` on a 256-offset status (271) | not specified | rejected (hand) | rejected (hand) | 5.9 `/bin/zsh`: `TERM`; 5.9.2: prints `271` (hand) | not run | rejected (hand) | `TERM` (hand, u+) | not run | not run | not run | not run |
| `kill -0 PID` fails for a reaped child | non-zero (XCU kill) | yes (lab) | yes (lab) | yes (lab) | yes (lab) | yes (lab) | yes (lab, u+) | asserted by lab test 14, not run here | asserted, not run here | asserted, not run here | asserted, not run here |

"Not run" cells are deliberate: this page claims nothing for a shell it did not execute or read the source of for that behavior.

Utilities and system interfaces.
The shell under test does not change which of these runs.

| Item | GNU or Linux | BSD and macOS | BusyBox | uutils |
|---|---|---|---|---|
| `getconf NAME [PATH]` | yes (glibc); rejects `_POSIX_PIPE_BUF` in glibc 2.41 (glibc BZ 29147, fixed in 2.43), matrix 2026-10 | yes; `PIPE_BUF` 512 (lab test 15) | not examined | not examined |
| `kill` builtin versus `/bin/kill` | builtin in every shell; `/bin/kill` from procps or util-linux | builtin; `/bin/kill -l 143` prints `TERM` (hand) | applet | not examined |
| `timeout` | GNU coreutils (124, 125, 126, 127 per POSIX) | in the base system as `/usr/bin/timeout` on macOS 27.3 (BSD usage with `-f`, `-k`, `-p`, `-s`; measured 124 at the time limit and 127 for a missing utility, 2026-11); `/opt/homebrew/bin/timeout` here is GNU coreutils from Homebrew and comes first in `PATH` | applet | not examined |
| `prlimit` | util-linux | absent here (`command -v prlimit` empty) | not examined | not examined |
| Signal numbers above 15 | `signal(7)` table | XNU `signal.h` | as the kernel | as the kernel |

## Worked example

The [lab](../labs/27-signals-exit-codes-and-limits/) has a C probe, `limits_probe.c`, for the kernel and libc side and a shell script, `exit_status_map.sh`, for what the shell under test does with it; `signals_exit_codes_limits.bats` asserts 18 facts per shell family.
The listings are simplified excerpts: the probe's real `wstatus` mode also validates arguments and bounds the child with an alarm, and the script's `signal` mode polls for the exec before it kills.

```c
/* limits_probe.c, mode "wstatus" (simplified excerpt): print the raw wait status of a child */
pid_t pid = fork();
if (pid == 0) {
  if (sig == 0) _exit((int)code);           /* wstatus exit N */
  prepare_victim(sig);                       /* no core file, default disposition, unblocked */
  raise(sig);                                /* wstatus signal NAME */
  _exit(77);                                 /* reached only if the default action is ignore or continue */
}
waitpid(pid, &st, WUNTRACED);
if (WIFSTOPPED(st))        printf("raw=0x%04x\nclass=stopped\nsignal=%d\n", st, WSTOPSIG(st));
else if (WIFSIGNALED(st))  printf("raw=0x%04x\nclass=killed\nsignal=%d\n", st, WTERMSIG(st));
else                       printf("raw=0x%04x\nclass=exited\ncode=%d\n", st, WEXITSTATUS(st));
```

```sh
# exit_status_map.sh, modes "signal" and "e2big" (simplified excerpt)
signal)
  /bin/sleep 30 &
  child=$!
  wait_for_exec "$child"                 # poll /proc/PID/comm or ps until it says sleep
  kill -s "$2" "$child"
  { wait "$child"; st=$?; } 2>/dev/null  # hide bash 3.2's job notice
  echo "$st"
  ;;
e2big)
  payload=$(head -c "$2" /dev/zero | tr '\0' a)   # a real payload of the requested size
  echo "held=${#payload}"                           # the shell holds it: the limit is exec's
  /usr/bin/env true "$payload" 2>/dev/null
  echo "status=$?"
  ;;
```

Output captured on the macOS host (Darwin 27.3.0, arm64) on 2026-11-28 and 2026-11-29, by running the probe and the script modes by hand once, with `getconf ARG_MAX` 1048576:

```text
$ limits_probe wstatus exit 300
raw=0x2c00
class=exited
code=44
$ limits_probe wstatus signal TERM
raw=0x000f
class=killed
signal=15
core=0
$ limits_probe wstatus signal STOP
raw=0x117f
class=stopped
signal=17
$ limits_probe wstatus signal CHLD
raw=0x4d00
class=exited
code=77
$ limits_probe catch KILL
KILL=EINVAL
$ limits_probe pathlen DIR
PATH_MAX=1024
at_limit_minus_1=ok
at_limit=ENAMETOOLONG
$ limits_probe namelen DIR
NAME_MAX=255
at_limit=ok
over_limit=ENAMETOOLONG
```

The same script modes under each shell found on the host:

```text
mode                 bash 3.2/5.3   dash   zsh / zsh-sh   ksh93u+ 2012
signal HUP           129            129    129            257
signal TERM          143            143    143            271
signal KILL          137            137    137            265
signal USR1          158            158    158            286
ambiguity            143 143        143 143  143 143      271 143
exit 300 / exit 256  44 / 0         44 / 0   44 / 0       44 / 0
missing / plain / dir  127 126 126  same     same         same
e2big 1048576        126            126    127            126
kill0                self=0 gone=nonzero in all
```

The `USR1` row is 158 because macOS numbers `SIGUSR1` 30; on Linux the same rows read 138 and 266.
The lab asserts the offset per family (`bash`, `zsh`, `zsh-sh`, `dash`, `mksh`, `posh`, `busybox` add 128; `ksh93` adds 256; `yash` adds 384) and the number from the probe, so the expected value is computed on every platform.
The suite ran on the macOS host (Darwin 27.3.0 arm64, 2026-11-29) with bash 5.3.15 as the shell under test, and all 18 tests passed.
An earlier run had failed test 9 (the `$?` ambiguity) because bash printed a "Terminated: 15" notice for the killed foreground child into the captured output; the script now wraps that call in a group redirected to `/dev/null`, which is why the test passes.

## Pitfalls

> [!warning] Reading 143 as "SIGTERM"
> Trigger: a supervisor or CI rule that maps `$?` of 143 to "terminated by `SIGTERM`" and 137 to "killed (probably out of memory)".
> Symptom: a program that calls `exit 143` is reported as killed; in ksh93 and yash the real `SIGTERM` death is 271 or 399 and matches no rule; on macOS 138 is a bus error where on Linux it is `SIGUSR1`.
> Fix: use `waitid()` or the language's process API (`si_code` of `CLD_KILLED` versus `CLD_EXITED`) in a supervisor, `kill -l "$?"` in a shell, and never write an exit code of 129 or above from your own program (lab test 9).

> [!warning] 127 means "not found" only until it does not
> Trigger: `if [ $? -eq 127 ]; then echo "tool is not installed"` after running a command under zsh, or a wrapper that exits 127 for its own reasons.
> Symptom: a command that exists but was given an oversize argument list (`E2BIG`) is reported missing, because zsh returns 127 for every exec error except `EACCES` and `ENOEXEC`; bash, dash, mksh, yash, and BusyBox ash return 126 for the same failure (lab test 12; zsh 5.9 `Src/exec.c`, `execute()`).
> Fix: test for the tool with `command -v tool` before running it, and treat 126 and 127 as "the exec itself failed" without attaching a cause.

> [!warning] Trusting `getconf ARG_MAX` for a single argument
> Trigger: passing one large value (a JSON blob, a certificate chain, a generated query) as a command-line argument or environment variable on Linux after checking that it is below `getconf ARG_MAX`.
> Symptom: `Argument list too long`, status 126 (or 127 in zsh), with an argument well below the reported megabytes, because a single string is also capped at 32 pages, 131072 bytes with 4 KiB pages (`execve(2)`, Linux `binfmts.h`); a 100000-byte argument passes on macOS, whose limit is the 1 MiB total (lab test 12).
> Fix: pass big data through a file, a descriptor, or standard input, and never put a secret larger than the string cap in the environment (see [[Program-Startup-argv-envp-and-ARG_MAX]]).

> [!warning] Using `exit` with a computed or inherited value
> Trigger: `exit "$errors"` where the count can exceed 255, or a bare `exit` in a trap after a command died of a signal.
> Symptom: `exit 256` is status 0, "success" to cron, CI, and `&&`; a bare `exit` after a signal death reports 143 as a normal exit, so the parent shell no longer sees a signal and a `while` loop around the script ignores Ctrl-C (lab test 10; POSIX.1-2024 XCU 2.15 exit).
> Incident: CVE-2025-25204 shows what a wrong zero costs even without any truncation: `gh attestation verify` in GitHub CLI 2.49.0 to before 2.67.0 returned exit status 0 when no attestations were present, so deployment gates keyed on its exit code could accept unverified artifacts (NVD, published 2025-02-14).
> Fix: clamp counts (`[ "$n" -gt 125 ] && n=125`), and re-raise a caught signal instead of exiting with a number (see [[Cleanup-Traps-and-Re-Raising-Signals]]).

> [!warning] Hard-coding a signal number or a real-time signal
> Trigger: `kill -10 "$pid"` meaning `SIGUSR1`, or a script or C program that uses signal 34 as a private channel.
> Symptom: signal 10 is `SIGUSR1` on Linux x86 and ARM but `SIGBUS` on macOS and `SIGUSR1` is 30 there; 34 is the first real-time signal under glibc and an ordinary reserved one under musl, whose first is 35 (lab tests 2 and 3).
> Fix: use names (`kill -s USR1`), which POSIX requires `kill` to accept, and `SIGRTMIN + n` with a range check in C (`signal(7)`).

> [!warning] Assuming a signal can be trapped or ignored
> Trigger: `trap '' KILL`, or a cleanup trap on `INT` in a script started as `./job &` from a non-interactive shell.
> Symptom: `SIGKILL` and `SIGSTOP` are rejected with `EINVAL` by `sigaction()` (lab test 7), and a command in an asynchronous list started with job control off inherits `SIGINT` and `SIGQUIT` as ignored, so the trap never runs (POSIX.1-2024 XCU 2.12; posh and Alpine's mksh R59 2020 differ, per the matrix).
> Fix: do cleanup on `TERM` and `EXIT`, accept that `SIGKILL` leaves no chance to clean up, and make the work idempotent (see [[Traps-and-EXIT]] and [[Signals-Dispositions-Masks-and-Delivery]]).

> [!warning] Noise on stderr from a signal-killed foreground child
> Trigger: a non-interactive bash script that runs a program which dies of a signal, with its stderr captured by a test harness or a log parser.
> Symptom: bash 5.3 prints `Terminated: 15  "$probe" selfkill TERM` to stderr; this page's own lab test 9 failed on it, because bats merged stderr into the output it compared (measured 2026-11 with GNU bash 5.3.15).
> Fix: group the command and redirect the group's stderr (`{ cmd; st=$?; } 2>/dev/null`), keeping the status in a variable, or compare stdout only.

> [!warning] Lowering the hard limit by accident
> Trigger: `ulimit -n 256` in a script, with neither `-S` nor `-H`.
> Symptom: POSIX sets both the soft and the hard limit, and a process can raise a hard limit only with privilege, so every later `ulimit -n 4096` in that process and its children fails (POSIX.1-2024 XCU ulimit; zsh sets only the soft limit, per [[Resource-Limits-and-ulimit]]).
> Fix: write `ulimit -S -n` to change the soft limit, and do it in a subshell when the change should not outlive the command.

## Security and robustness

Exit status is an authorization channel in deployment gates and admission scripts, so a status must fail closed: `set -e` and `set -o pipefail` where the shell has them, a positive check that the expected output exists instead of only a zero status, and an explicit test for "the verifier ran at all" (CVE-2025-25204 is the cost of treating an absent check as a pass).
A C supervisor that reads `WEXITSTATUS()` without `WIFEXITED()` reads a crash (`SIGSEGV`, `SIGKILL`) as exit 0, and the same supervisor must not store the wait status in a `char`.
Signals are an input from other processes: `kill(2)` succeeds only for processes the sender may signal, `kill -0` followed by `kill` is a race against pid reuse, and a handler that does more than set a flag is a vulnerability class, as in CVE-2024-6387, where NVD describes "a race condition which can lead sshd to handle some signals in an unsafe manner" and which an unauthenticated remote attacker may be able to trigger by failing to authenticate within a set time period (NVD, published 2024-07-01; mechanism in [[Async-Signal-Safety]]).
Resource limits are the cheap containment layer: `RLIMIT_CORE` of 0 keeps secrets out of core files (the lab probe sets it before raising `SIGQUIT`), `RLIMIT_NPROC` bounds a fork bomb with `EAGAIN`, `RLIMIT_FSIZE` and `RLIMIT_CPU` convert a runaway into `SIGXFSZ` or `SIGXCPU` (status 153 or 152), and `RLIMIT_NOFILE` turns a descriptor leak into `EMFILE` instead of exhaustion of the whole host.
A caller can also use the limits against you: an environment of the maximum size makes an `execve()` of your helper fail with `E2BIG`, so a privileged script must not assume that a failed exec means a missing binary, and must clear or bound the environment it passes (see [[Environment-Variables-and-Inheritance]]).
The PID 1 case belongs here too: the kernel discards `SIGTERM` and `SIGINT` at default disposition for a container's init, so a service started as PID 1 without a handler ignores `docker stop` until `SIGKILL` arrives (Linux `kernel/signal.c`, `SIGNAL_UNKILLABLE`; [[Signals-Dispositions-Masks-and-Delivery]]).

## The principal's view

The decision is how much meaning to put in an exit status and where to stop.
An 8-bit number is a good verdict (success, definite no, usage error, a few classes the caller must treat differently) and a bad report: nothing in the kernel interface tells the caller which item failed, how many, or whether a retry is safe, and shells then bend the number further by offset and by `errno` mapping.
So the contract is small and written down: 0 success, 1 a definite negative, 2 usage, 3 to 125 for the handful of classes a caller really handles differently, 126 and 127 left to the shell, 128 and up left to signals, and 200 to 245 left to systemd, with structured detail on stdout or in a file ([[Exit-Code-Contracts]]).
For signals the decision is to cooperate: catch only what you must, clean up on `TERM` and `EXIT`, then restore the default and re-raise so the parent sees a signal rather than a number, and never design a protocol on signals when a pipe or socket will do, since standard signals coalesce.
For limits the decision is to measure at run time and to fail early with a clear message: check `ulimit -n` against what the job needs at startup, size batches from `getconf ARG_MAX` or avoid argv altogether, and keep a hard-coded number only if a standard fixes it.
The downside of this discipline is cost: portable status decoding and limit handling add code to scripts that would otherwise be one line, and each added branch has to be tested on both Linux and macOS.
Reach for another tool when the work needs a structured child result, graceful stop and restart, or per-child resource accounting: a supervisor (systemd, a process manager) or a language with a real process API (Go's `ProcessState`, Rust's `ExitStatusExt::signal()`) already separates "exited N" from "killed by S" and does not need the 128-offset convention at all.

## Interview questions

> [!question] L5: A command returns 137 in your CI log.
> What happened, and how do you know it was not the program's own choice?
>
> > [!success]- Answer
> > In most shells 137 is `128 + 9`, so the process most likely died of `SIGKILL`, which the kernel's out-of-memory killer and `kill -9` both send.
> > The program could also have called `exit 137`, and a 128-offset shell cannot tell the two apart.
> > A supervisor that calls `waitid()` can: `si_code` is `CLD_KILLED` for the signal and `CLD_EXITED` for the exit.
> > In ksh93 the signal death would be 265, and in yash 393, so the number itself is shell-dependent.
> >
> > Follow-up: What would you check in the kernel log to confirm an OOM kill?

> [!question] L5: What does `exit 256` do, and what does `exit 300` do?
>
> > [!success]- Answer
> > The kernel keeps only the low 8 bits, so `exit 256` is status 0 and `exit 300` is 44.
> > POSIX says a value above 255 leaves the wait status unspecified, except a value that equals the shell's own signal-death status, which must make the shell die by that signal.
> > Every shell in the lab folds modulo 256 for 256 and 300.
> > A reporting script that exits with an error count therefore reports success at exactly 256 errors.
> >
> > Follow-up: How would you report an error count above 125 to a caller without losing it?

> [!question] L5: Why does `getconf PIPE_BUF /` print 4096 on Linux and 512 on macOS, and which one may you rely on?
>
> > [!success]- Answer
> > Each system chooses its own pipe write atomicity: Linux defines `PIPE_BUF` as 4096 and macOS as 512 in the headers the lab read.
> > POSIX guarantees only `_POSIX_PIPE_BUF`, 512, so portable code may rely on 512 and no more.
> > `PIPE_BUF` is the largest atomic write, not the pipe's capacity, which is 64 KiB on Linux.
> >
> > Follow-up: What happens to a 4096-byte `write()` from two processes into one pipe on macOS?

> [!question] L6: Predict the output on Linux with bash, then with ksh93.
>
> ```sh
> /bin/sh -c 'kill -s USR1 $$'
> echo "status=$?"
> ```
>
> > [!success]- Answer
> > The inner shell kills itself with `SIGUSR1`, which is signal 10 on Linux x86 and ARM.
> > bash prints `status=138` (`128 + 10`); on macOS the same line prints 158 because `SIGUSR1` is 30 there.
> > ksh93 prints `status=266` (`256 + 10`) when it is the outer shell, and yash `status=394`.
> > The inner `/bin/sh` is a separate program, so the offset comes from the shell that is running `echo`, not from the one that died.
> >
> > Follow-up: Which line of the status table would collide with this value on macOS?

> [!question] L6: Debug this script.
> It reports "tool missing" on one developer's machine, where the tool is installed.
>
> ```sh
> #!/bin/zsh
> big=$(head -c 3000000 /dev/zero | tr '\0' x)
> /usr/bin/env true "$big"
> if [ $? -eq 127 ]; then
>   echo "tool missing"
> fi
> ```
>
> > [!success]- Answer
> > The shell held the 3 MB string without trouble, because a variable is not subject to `ARG_MAX`; the exec of `env` failed with `E2BIG`.
> > zsh maps every exec error except `EACCES` and `ENOEXEC` to 127, so it reports the oversize argument list as "not found", where bash, dash, and ksh93 report 126.
> > Test for the tool with `command -v`, and keep large data out of argv.
> > The string is also over the 131072-byte single-argument cap on Linux, so the failure is not macOS-specific.
> >
> > Follow-up: Which status would the other shells give, and what does the error text say?

> [!question] L6: Why does `getconf ARG_MAX` report 2097152 on Linux while an argument of 200000 bytes still fails?
>
> > [!success]- Answer
> > `ARG_MAX` is the budget for all arguments plus the environment, derived from a quarter of the stack limit.
> > A single string is capped separately at `MAX_ARG_STRLEN`, 32 pages, which is 131072 bytes with 4 KiB pages.
> > An argument over that fails with `E2BIG` no matter how much of the total budget is unused.
> > Page size matters: on a kernel with 16 KiB pages the cap is four times larger.
> >
> > Follow-up: How would you pass a 1 MB payload to a command that only accepts it as an argument?

> [!question] L7: Design the exit codes for a CLI that cron, CI, and systemd all run.
>
> > [!success]- Answer
> > Use 0 for success, 1 for a definite negative result, 2 for a usage error, and a short list in 3 to 125 for conditions a caller must treat differently.
> > Avoid 126 and 127 because shells use them for exec failures, 128 and up because shells use them for signals, and 200 to 245 because systemd reports its own exec failures there.
> > Document the codes and test that each outcome produces its code, because nothing else enforces the contract.
> > Anything richer goes to stdout or a file as a structured report, with the status as its one-number summary.
> >
> > Follow-up: What do you do when the same tool must also be callable as a library?

> [!question] L7: A cleanup trap does `exit 130` on `SIGINT`.
> Why is that wrong, and what is the right shape?
>
> > [!success]- Answer
> > The parent shell sees a normal exit with status 130 instead of a death by `SIGINT`, so it cannot tell whether the user meant to abort the whole script.
> > A loop that runs the script keeps going after Ctrl-C.
> > The right shape runs the cleanup, resets the disposition to default, and sends the signal to itself, so the wait status shows death by that signal.
> > POSIX's own `timeout` does this when its child is killed by a signal.
> >
> > Follow-up: What can still go wrong if the signal is blocked when the script re-raises it?

> [!question] L7: A process hits `RLIMIT_FSIZE` while writing.
> What do the caller and the shell each see, and how do you make the failure visible and recoverable?
>
> > [!success]- Answer
> > By default the kernel sends `SIGXFSZ`, whose default action is to terminate with a core image, so the wait status shows death by signal 25 and a 128-offset shell reports 153.
> > If the process ignores `SIGXFSZ`, the `write()` fails with `EFBIG` instead, and the program can handle it as an ordinary error.
> > A supervisor sees the difference through `WIFSIGNALED` versus a non-zero exit.
> > To make it recoverable, catch or ignore `SIGXFSZ`, check `write()` results, and set the limit on the child through a wrapper rather than on your own shell.
> >
> > Follow-up: Which other resource limits end in a signal instead of an error return?

## Related

Prerequisites: [[Userland-Differences-Map]]

Next: [[ShellCheck-Warning-Index]]

See also:
- [[Exit-Status-and-Wait-Status]]
- [[Signals-Dispositions-Masks-and-Delivery]]
- [[Resource-Limits-and-ulimit]]
- [[Program-Startup-argv-envp-and-ARG_MAX]]
- [[PIPE_BUF-and-Write-Atomicity]]
- [[SIGPIPE-and-EPIPE]]
- [[Job-Control-Signals]]
- [[Traps-and-EXIT]]
- [[Exit-Code-Contracts]]
- [[Cleanup-Traps-and-Re-Raising-Signals]]
- [[Async-Signal-Safety]]
- [[Environment-Variables-and-Inheritance]]
- [[Special-Parameters]]
- [[Shell-Feature-Portability-Map]]
- [[Shell-and-Unix-Glossary]]
- [[Four-Userlands-GNU-BSD-BusyBox-uutils]]

## Further reading

- [POSIX.1-2024 Shell Command Language, 2.8.2 Exit Status for Commands and 2.15 exit](https://pubs.opengroup.org/onlinepubs/9799919799/utilities/V3_chap02.html): the normative order of 127, 126, signal, and `WEXITSTATUS`, and the `exit` operand rules.
- [POSIX.1-2024 kill](https://pubs.opengroup.org/onlinepubs/9799919799/utilities/kill.html): the eight portable signal numbers and the `kill -l` exit-status mapping.
- [POSIX.1-2024 ulimit](https://pubs.opengroup.org/onlinepubs/9799919799/utilities/ulimit.html): the options, units, and soft and hard limit rules.
- [POSIX.1-2024 limits.h](https://pubs.opengroup.org/onlinepubs/9799919799/basedefs/limits.h.html): every `_POSIX_*` minimum quoted above.
- [POSIX.1-2024 signal actions (XSH 2.4.3)](https://pubs.opengroup.org/onlinepubs/9799919799/functions/V2_chap02.html): default actions and the orphaned process group rule for stop signals.
- [signal(7)](https://man7.org/linux/man-pages/man7/signal.7.html): the Linux signal number table by architecture, default actions, and real-time signal notes.
- [execve(2)](https://man7.org/linux/man-pages/man2/execve.2.html): the argument and environment size rules, including the per-string cap.
- [Linux fs/exec.c](https://raw.githubusercontent.com/torvalds/linux/master/fs/exec.c): `bprm_stack_limits()` is the formula behind `ARG_MAX` on Linux.
- [Linux kernel/exit.c](https://raw.githubusercontent.com/torvalds/linux/master/kernel/exit.c): the `(error_code & 0xff) << 8` that makes the exit status 8 bits wide.
- [XNU bsd/sys/signal.h](https://raw.githubusercontent.com/apple-oss-distributions/xnu/main/bsd/sys/signal.h): the macOS signal numbers.
- [XNU bsd/sys/syslimits.h](https://raw.githubusercontent.com/apple-oss-distributions/xnu/main/bsd/sys/syslimits.h): the macOS `ARG_MAX`, `PATH_MAX`, and `PIPE_BUF` constants.
- [zsh Src/exec.c](https://raw.githubusercontent.com/zsh-users/zsh/zsh-5.9/Src/exec.c): the mapping at the end of `execute()` is the reason zsh reports 127 for `E2BIG`.
- [dash src/exec.c](https://git.kernel.org/pub/scm/utils/dash/dash.git/plain/src/exec.c): the "Map to POSIX errors" switch that most small shells copy.
- [systemd.exec(5)](https://www.freedesktop.org/software/systemd/man/latest/systemd.exec.html): the exit-code ranges systemd claims for itself.
- [Cracauer, Proper handling of SIGINT/SIGQUIT](https://www.cons.org/cracauer/sigint.html): why a process that catches a fatal signal should die by it.
- [NVD CVE-2025-25204](https://nvd.nist.gov/vuln/detail/CVE-2025-25204) and [NVD CVE-2024-6387](https://nvd.nist.gov/vuln/detail/CVE-2024-6387): a zero exit status trusted by a gate, and an unsafe signal handler in a network daemon.
