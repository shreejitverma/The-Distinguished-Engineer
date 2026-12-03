---
type: concept
track: [sde, distinguished, low-latency, cloud-ai]
level:
status: solid
last_reviewed:
sources:
  - "https://man7.org/linux/man-pages/man1/strace.1.html"
  - "https://man7.org/linux/man-pages/man2/syscall.2.html"
  - "https://man7.org/linux/man-pages/man2/intro.2.html"
  - "https://man7.org/linux/man-pages/man2/syscalls.2.html"
  - "https://man7.org/linux/man-pages/man2/ptrace.2.html"
  - "https://man7.org/linux/man-pages/man2/seccomp.2.html"
  - "https://man7.org/linux/man-pages/man7/vdso.7.html"
  - "https://man7.org/linux/man-pages/man7/signal.7.html"
  - "https://pubs.opengroup.org/onlinepubs/9799919799/functions/V2_chap02.html"
  - "https://pubs.opengroup.org/onlinepubs/9799919799/functions/write.html"
  - "https://pubs.opengroup.org/onlinepubs/9799919799/functions/read.html"
  - "https://raw.githubusercontent.com/torvalds/linux/master/arch/x86/entry/syscall_64.c"
  - "https://raw.githubusercontent.com/torvalds/linux/master/arch/x86/entry/entry_64.S"
  - "https://raw.githubusercontent.com/torvalds/linux/master/arch/x86/entry/syscalls/syscall_64.tbl"
  - "https://raw.githubusercontent.com/torvalds/linux/master/arch/x86/kernel/signal.c"
  - "https://raw.githubusercontent.com/torvalds/linux/master/include/linux/entry-common.h"
  - "https://raw.githubusercontent.com/torvalds/linux/master/include/linux/err.h"
  - "https://raw.githubusercontent.com/torvalds/linux/master/include/linux/errno.h"
  - "https://raw.githubusercontent.com/torvalds/linux/master/include/uapi/asm-generic/unistd.h"
  - "https://raw.githubusercontent.com/torvalds/linux/master/kernel/seccomp.c"
  - "https://raw.githubusercontent.com/torvalds/linux/master/tools/perf/Documentation/perf-trace.txt"
  - "https://raw.githubusercontent.com/bminor/glibc/master/sysdeps/unix/sysv/linux/x86_64/syscall.S"
  - "https://raw.githubusercontent.com/bminor/glibc/master/sysdeps/unix/sysv/linux/x86_64/sysdep.h"
  - "https://git.musl-libc.org/cgit/musl/plain/src/internal/syscall_ret.c"
  - "https://raw.githubusercontent.com/strace/strace/master/src/strace.c"
  - "https://raw.githubusercontent.com/moby/profiles/main/seccomp/default.json"
  - "https://man.freebsd.org/cgi/man.cgi?query=truss&sektion=1"
  - "https://www.brendangregg.com/blog/2014-05-11/strace-wow-much-syscall.html"
  - "https://nvd.nist.gov/vuln/detail/CVE-2019-13272"
  - "https://raw.githubusercontent.com/strace/strace/master/src/syscall.c"
  - "https://git.musl-libc.org/cgit/musl/plain/src/internal/syscall.h"
  - "https://git.musl-libc.org/cgit/musl/plain/src/fcntl/open.c"
  - "https://raw.githubusercontent.com/bminor/glibc/master/sysdeps/unix/sysv/linux/open64.c"
  - "https://raw.githubusercontent.com/torvalds/linux/master/Makefile"
---

# System Calls and strace

> [!summary] Claim
> A system call is the one controlled doorway from a process into the kernel, with a numbered entry, a register-level argument and error convention that libc hides, and a ptrace-visible entry and exit that lets `strace` print every crossing, so reading a trace is the fastest way to learn what a program (or a shell) really asks the kernel to do.

Part of [Linux System Interfaces](README.md) in [Shell and Unix Engineering](../README.md).

## TL;DR

- Mechanism: user code puts a call number and up to six arguments in registers, executes a trap instruction (`syscall` on x86-64, `svc #0` on arm64), and the kernel returns `-errno` in the result register; libc turns that into `-1` plus `errno`.
- Rule: debug with `strace -f -o FILE` first, then narrow with `-e trace=%file`, `-e trace=%process`, `-c`, `-y`, and `-s`, and read the return column before the arguments.
- Trap: `strace` stops the tracee twice per call, so it can slow a syscall-heavy program by 100x or more and distorts every timing; it also hides vDSO calls and cannot coexist with another tracer on the same thread.
- Portability fact: the call numbers, register conventions, and error signalling are per architecture, not per OS family; Linux returns `ENOSYS` for an unknown number while macOS kills the process with `SIGSYS`, and macOS has no `strace` (it has `dtruss`, `fs_usage`, and `ktrace`).
- When not to use it: on a latency-sensitive production path or when the question is not at the syscall boundary (use `perf trace`, eBPF, or a profiler), and never as a security control.

## Mental model

```mermaid
flowchart TD
  A["Program or shell<br/>write(1, buf, n)"] --> B["libc wrapper<br/>number in rax, args in rdi rsi rdx r10 r8 r9"]
  B -->|"syscall instruction"| C["Kernel entry<br/>entry_64.S then do_syscall_64"]
  C --> D{"syscall_work flags?"}
  D -->|"tracer attached"| E["ptrace syscall-enter-stop<br/>strace reads the registers"]
  D -->|"none"| F
  E --> F["seccomp filter<br/>sees the number the tracer left"]
  F --> G["sys_write<br/>chosen by a switch on the number"]
  G --> H["exit work<br/>ptrace syscall-exit-stop, strace reads rax"]
  H --> I["return to user space<br/>rax is the result or -errno"]
  I --> J["libc: rax in -4095 .. -1 ?<br/>errno = -rax, return -1"]
  K["vDSO call<br/>clock_gettime"] -.->|"never enters the kernel"| J
```

The program calls a libc wrapper, which loads the call number and arguments into the registers the architecture ABI names and executes the trap instruction.
The kernel entry code saves the registers, presets the result to `-ENOSYS`, and runs the entry work: if a tracer is attached it gets a syscall-enter-stop and may change the registers, then seccomp filters run on whatever number the tracer left, and only then does a switch on the number reach the handler.
On the way out the exit work gives the tracer a syscall-exit-stop with the result in place, and the kernel returns to user space with either a value or a negated error number, which libc converts.
The dotted arrow is the vDSO: calls such as `clock_gettime` are answered from a page the kernel maps into the process, so no trap happens and neither `strace` nor seccomp can see them (vdso(7)).

## How it works

### The contract at the instruction level

The kernel's user-visible API is a set of numbered entry points.
`syscall(2)` documents the per-architecture trap instruction, the register holding the number, and the registers for the result and the six or seven arguments (man-pages 6.19, `syscall(2)` "Architecture calling conventions").
Three rows are worth memorizing.

| Arch | Trap | Number | Result | Arguments |
| --- | --- | --- | --- | --- |
| x86-64 | `syscall` | `eax` (loaded via `rax`) | `rax` | `rdi rsi rdx r10 r8 r9` |
| arm64 | `svc #0` | `w8` (low half of `x8`) | `x0` | `x0 x1 x2 x3 x4 x5` |
| i386 | `int $0x80` | `eax` | `eax` | `ebx ecx edx esi edi ebp` |

The number register is 32 bits wide on both 64-bit ABIs: `syscall(2)` lists `eax` and `w8`, and the x86-64 entry stub sign-extends it with `movslq %eax, %rsi` before calling `do_syscall_64` (`entry_64.S`), which is why `-1` written by a tracer arrives as the 64-bit `-1`.

Two details cause real bugs.
The fourth argument is `r10` on x86-64, not `rcx`, because the `syscall` instruction itself overwrites `rcx` with the return address and `r11` with the saved flags (`entry_64.S`, header comment of `entry_SYSCALL_64`, which lists `rcx` as the return address and `r11` as the saved `rflags`).
That is why glibc's `syscall()` wrapper shifts its own arguments before trapping, moving `rcx` to `rdx`, `r8` to `r10`, and `r9` to `r8`, and loads argument six from the stack (glibc `sysdeps/unix/sysv/linux/x86_64/syscall.S`).
Second, on 32-bit ABIs a 64-bit argument must be split and aligned to an even register pair, so calling `pread64` or `ftruncate64` through `syscall()` is not the same as calling the wrapper (`syscall(2)`, "Architecture-specific requirements").

The call numbers differ per architecture.
x86-64 uses a legacy table (`read` is 0, `write` is 1, `getpid` is 39, `execve` is 59, `exit_group` is 231, `openat` is 257 in `arch/x86/entry/syscalls/syscall_64.tbl`), while arm64 and riscv use the generic table (`read` is 63, `write` is 64, `getpid` is 172, `execve` is 221, `exit_group` is 94, `openat` is 56 in `include/uapi/asm-generic/unistd.h`).
A trace or a seccomp filter written with raw numbers is therefore not portable between machines; use names and let the tool translate (`syscalls(2)` lists them per architecture).

### The error convention and why `-4095`

Most kernel handlers return a negative errno on failure.
`intro(2)` says the wrapper copies the absolute value into `errno` and returns `-1`.
The kernel and libc agree on a split of the return range: a result in the top 4095 values of the unsigned word is an error, everything else is a success value.
The kernel side is `MAX_ERRNO` 4095 and `IS_ERR_VALUE(x)`, true when the value is at least `-MAX_ERRNO` as an unsigned long (`include/linux/err.h`).
The glibc side is the `cmpq $-4095, %rax` then `jae` in `syscall.S`, and its `sysdep.h` explains the choice: since glibc 2.1 a successful call such as `lseek` may return a "negative" number, so libc must not test for `< 0` and relies on the kernel never returning a valid result in `-1 .. -4095`.
musl implements the same test in `__syscall_ret`: `if (r > -4096UL) { errno = -r; return -1; }`.

Not every architecture signals errors this way.
On alpha, mips, powerpc, and sparc a separate register or condition flag says "this is an error" while the value register still holds the error number (`syscall(2)` table and note 1).
macOS and the BSDs follow the same idea with the carry flag.
Application code never sees any of this unless it uses raw `syscall()`, which on Linux does set `errno` and return `-1` (`syscall(2)`, "RETURN VALUE").
The lab's `raw-close` probe is written to show both sides on Linux x86-64 and arm64: `close(-1)` returns `-1` with `errno` 9 through libc, and `-9` through an inline-assembly trap (the libc half was captured on the macOS host; the Linux raw half follows from `syscall(2)` and `err.h` but has not yet been captured).

### Kernel entry, dispatch, and the number -1

On x86-64 the entry stub pushes the registers and presets `rax` to `-ENOSYS` (`entry_64.S`: `PUSH_AND_CLEAR_REGS rax=$-ENOSYS`), so any path that never reaches a handler reports "no such call".
`do_syscall_64` then runs `syscall_enter_from_user_mode_randomize_stack`, dispatches with a `switch` on the number (`x64_sys_call`; the source comment says `sys_call_table[]` is "no longer used for system calls", it remains only for tracing), and bounds-checks with `array_index_nospec` against speculative misuse (`arch/x86/entry/syscall_64.c`, `do_syscall_x64`).
A number that is not below `NR_syscalls` falls to `-ENOSYS`, with one historical exception: the number `-1` leaves `rax` untouched, "either the preset value -ENOSYS or a value which was written by a tracer" (same file, comment in `do_syscall_64`).
The comment calls it "a historical bogosity" from when `-1` meant "syscall abort", but it is what lets a tracer cancel a call: number `-1` runs no handler and leaves `rax` for the tracer, and `strace` then writes the injected result at the exit stop (`tamper_with_syscall_exiting` in strace `src/syscall.c`).

The return path then runs the exit work and chooses between the fast `SYSRET` and the slower `IRET`: `SYSRET` is used only if, among other checks, `rcx == rip`, `r11 == rflags`, the segment registers match, and the return address is below `TASK_SIZE_MAX` (`do_syscall_64`; the comment there explains that a non-canonical address makes `SYSRET` fault in kernel mode on Intel CPUs).
Real tracing cost is therefore not the trap itself but the extra work flags: any of ptrace, seccomp, a tracepoint, or audit makes `syscall_work` non-zero and sends the call down the slow entry and exit work.

### Entry work order: ptrace, seccomp, tracepoints, audit

`syscall_trace_enter` in `include/linux/entry-common.h` runs, in order: Syscall User Dispatch, ptrace (`ptrace_report_syscall_permit_entry`), seccomp (`__seccomp_permit_syscall`, with the comment "Do seccomp after ptrace, to catch any tracer changes"), the syscall tracepoint, and audit.
Three consequences follow.
A tracer can change the number or the arguments before the seccomp filter sees them.
A seccomp filter therefore also sees a number the tracer injected, including `-1`.
`strace` itself is just one client of the ptrace stop; `perf trace`, `bpftrace`, and auditd hook the tracepoint and audit steps instead and do not stop the tracee.

### Signals, EINTR, and restarts

A blocked system call that meets a signal handler either fails with `EINTR` or is restarted, depending on the call and on `SA_RESTART` (`signal(7)`, "Interruption of system calls and library functions by signal handlers").
Inside the kernel, restartable calls return one of the private codes `ERESTARTSYS` 512, `ERESTARTNOINTR` 513, `ERESTARTNOHAND` 514, or `ERESTART_RESTARTBLOCK` 516 (`include/linux/errno.h`: "These should never be seen by user programs", but ptrace can observe them at syscall exit).
The x86 signal code decides when it builds the signal frame (`arch/x86/kernel/signal.c`, `handle_signal`): `ERESTART_RESTARTBLOCK` and `ERESTARTNOHAND` become `-EINTR`; `ERESTARTSYS` becomes `-EINTR` unless the handler has `SA_RESTART`; `ERESTARTNOINTR` and the `SA_RESTART` case rewind by setting `regs->ax = regs->orig_ax` and `regs->ip -= 2`, which re-executes the two-byte `syscall` instruction.
With no handler, `arch_do_signal_or_restart` restarts all four codes: the first three by rewinding to the original call, and `ERESTART_RESTARTBLOCK` by loading the `restart_syscall` number instead, so a relative timeout such as `nanosleep` resumes with the remaining time.
This is what `strace(1)` prints as `read(0, ..., 1) = ? ERESTARTSYS (To be restarted)`.
Some calls are never restarted regardless of `SA_RESTART`: `poll`, `select`, `epoll_wait`, `nanosleep`, `pause`, `sigsuspend`, and socket calls with `SO_RCVTIMEO` or `SO_SNDTIMEO` set (`signal(7)`).
A partial transfer is not an error: if a `read` or `write` on a slow device (pipe, terminal, socket) had already moved data when the signal arrived, it returns the short count (`signal(7)`; POSIX.1-2024 `write()` DESCRIPTION: interrupted after writing some data "shall return the number of bytes" written, and interrupted before any data it returns `-1` with `[EINTR]`).
Local disk is not a "slow device", so regular-file I/O is not interrupted by signals (`signal(7)`).
Linux additionally lets some calls fail with `EINTR` after a stop and `SIGCONT` even with no handler, which POSIX does not sanction (`signal(7)`, "Interruption of system calls and library functions by stop signals").
The lab shows all three on the host: no `SA_RESTART` gives `EINTR`, `SA_RESTART` restarts and returns the data, and an interrupted 1 MiB pipe write returns a short count with no error.

### The vDSO

The kernel maps a small shared object into every process and passes its address in the auxiliary vector as `AT_SYSINFO_EHDR`.
libc looks up symbols such as `__vdso_clock_gettime` in it, often on first use and then cached, and calls them as ordinary functions that read kernel-maintained data from memory (`vdso(7)`).
The vDSO name differs per architecture (`linux-vdso.so.1` on x86-64 and aarch64, `linux-gate.so.1` on i386).
`vdso(7)` states the operational consequence directly: calls served by the vDSO "will not appear in the trace output" of `strace` and are not visible to seccomp filters.
On the macOS host the same effect exists with different machinery: a measured raw `getppid` took 125 ns per call against 25 ns for `clock_gettime` in the lab's `bench` probe (see Numbers).

### How strace works

`strace` is a ptrace client.
Reading `src/strace.c`: it attaches with `PTRACE_SEIZE` and sets `PTRACE_O_TRACESYSGOOD | PTRACE_O_TRACEEXEC | PTRACE_O_TRACEEXIT` as the base options (`ptrace_setoptions` initializer, the `PTRACE_SEIZE` call in the attach path), restarts the tracee with `PTRACE_SYSCALL`, and waits for stops.
`PTRACE_SYSCALL` makes the tracee stop at the next system call entry and exit; the tracer sees a stop with `SIGTRAP`, or `SIGTRAP | 0x80` when `PTRACE_O_TRACESYSGOOD` is set, which is "the recommended method" to tell a syscall stop from a real `SIGTRAP` (`ptrace(2)`, "Syscall-stops").
Enter and exit stops are "indistinguishable from each other by the tracer", so `strace` must keep a state bit per thread; the manual warns that seccomp stops can produce an exit stop with no preceding enter stop.
Arguments are read from the tracee's registers and, for pointers, from its memory; output arguments are decoded only at the exit stop and only if the call succeeded, which is why a failed `lstat` prints a bare pointer (`strace(1)` DESCRIPTION).
The attachment is per thread, and a thread can have at most one tracer, which is why a second `strace` or a debugger on the same thread fails with `EPERM` (`ptrace(2)`, ERRORS: "the process may already be being traced").

Options worth knowing, all from `strace(1)`:

| Need | Option | Note |
| --- | --- | --- |
| Follow children | `-f` (also threads), `-ff -o FILE` for one file per pid | without `-f` only the first process is traced |
| Which calls | `-e trace=SET` with `%file`, `%process`, `%net`, `%desc`, `%memory`, `%signal`, `%ipc`, `%creds`, or names or `/regex` | `!` negates; a shell may need it escaped |
| Count and time | `-c` summary only, `-C` summary plus trace, `-T` per-call time, `-r` relative, `-ttt` epoch | `-c` shows system CPU time, `-w` switches to wall clock |
| Decode | `-y` paths for fds, `-yy` sockets and devices, `-s N` string size (default 32), `-v` unabbreviated, `-x` hex | filenames are never truncated |
| Data dumps | `-e write=1,2` and `-e read=0` | full hex and ASCII dump of the bytes, independent of `trace=` |
| Filter by result | `-Z` failed only, `-z` successful only | |
| Filter by path | `-P PATH`, `-e trace-fd=N` | combines with injection |
| Tamper | `--inject=SET:error=E` or `retval=V`, `:signal=`, `:delay_enter=`, `:when=first..last+step`, `--fault=` | the call is replaced by number `-1` (or `syscall=NAME` from the `%pure` set) |
| Lower overhead | `--seccomp-bpf` with `-f` | stops the tracee only for the traced calls |
| Safety | `--kill-on-exit`, `-D`, `-DD`, `-DDD`, `-I N` | `--kill-on-exit` is incompatible with `-p` |
| Output | `-o FILE`, `-o '\|cmd'`, `-A`, `--color`, `-q`, `-qq` | `-o` also keeps strace's own text off the program's stderr |

Fault injection is the underused feature.
`strace --inject=openat:error=EACCES:when=3+` fails every third and later `openat` without recompiling anything; the replaced call number defaults to `-1` "(representing an invalid system call)", which relies on the kernel's `-1` special case above (`strace(1)`, "Tampering").
The `when=` counting of injected calls "is done per system call and per tracee" (same section).

`--seccomp-bpf` changes the cost model.
`strace` installs a seccomp filter whose action is `SECCOMP_RET_TRACE` for the traced calls and allow for the rest, so untraced calls cause no ptrace stop at all.
The manual lists the limits: it needs `-f`, is incompatible with `--syscall-limit` and `-b`, does not apply to `-p`, "proceeds as usual, stopping traced processes on every system call" if setup fails, and cannot see a call that another filter already killed or denied (`strace(1)`, `--seccomp-bpf`).
In `strace.c` the restart operator after a syscall stop depends on kernel order: Linux 3.5 to 4.7 sends the seccomp stop before the enter stop, and 4.8 and later after it, and `strace` probes this at start-up (comment block in `dispatch_event`).

### Tools beside strace

`perf trace` is described by its own documentation as "strace inspired" and reads the `raw_syscalls` tracepoints instead of stopping the tracee (`tools/perf/Documentation/perf-trace.txt`).
eBPF tools attach to the same tracepoints and can aggregate in the kernel.
On FreeBSD `truss` "stops and restarts the process being monitored via ptrace(2)" and has `-f`, `-c`, and `-s` like `strace` (truss(1), FreeBSD 15.1).
macOS ships `dtruss` (a DTrace script that "only users with root privileges can run"), `fs_usage`, `sc_usage`, and `ktrace`; there is no `strace`.
A tracer that does not stop the tracee measures the program, while a ptrace tracer measures the program plus the tracer.

### What a shell looks like from the kernel

A shell is a program that makes the same calls everything else does, so `strace -f` on a shell shows its structure.
The typical Linux mapping, to be confirmed on your libc with `strace -f -e trace=%process,%desc`, is:

| Shell construct | Typical calls |
| --- | --- |
| external command | `clone` or `fork` or `vfork`, `execve` in the child, `wait4` or `waitid` in the parent |
| `cmd > file` | `openat` with `O_CREAT`, then `dup2` or `dup3`, `close` (`>>xyzzy` shows `open("xyzzy", O_WRONLY\|O_APPEND\|O_CREAT, 0666)` in the `strace(1)` manual) |
| `a \| b` | `pipe` or `pipe2`, then both sides `dup2` before `execve` |
| `$(cmd)` | `pipe`, fork, read until EOF in the parent |
| `trap` and job control | `rt_sigaction`, `rt_sigprocmask`, `setpgid`, `tcsetpgrp` (the `strace(1)` manual shows `sigprocmask(SIG_BLOCK, [CHLD TTOU], [])` before an external command) |
| `exec cmd` | `execve` only, no fork |

Shells differ in ways that show up in a trace, measured in this vault's shell matrix: `sh -c 'cmd1; cmd2'` execs the last command in place in bash 5.1 and later, zsh, ksh93, yash, and BusyBox ash, but forks it in dash, mksh, posh, and bash 4.4 and older, so the same line has one more `clone` and one fewer process in the first group.
ksh93u+m 1.0.10 connects pipeline stages with sockets rather than pipes, so its trace shows `socketpair` where bash shows `pipe`, and a vanished reader can produce `ECONNRESET` instead of `EPIPE`.
See [[Processes-fork-exec-and-wait]], [[The-exec-Builtin]], and [[The-Fork-Decision-and-Exec-Optimization]] for the language-level behavior behind those calls.

## Numbers and limits

| Quantity | Value | Source |
| --- | --- | --- |
| Error range in the result register | `-1 .. -4095` (`MAX_ERRNO` 4095) | Linux `include/linux/err.h`, glibc `sysdep.h`, musl `syscall_ret.c`, fetched 2026-11 |
| Arguments per call | 6 on x86-64 and arm64, 7 on arm EABI, powerpc, and some others | `syscall(2)`, man-pages 6.19 (2026-02-02) |
| Highest native x86-64 call number in the tree | 472 (`fchroot`); 512..547 are x32-only renumberings, and numbers have holes | Linux `syscall_64.tbl`, master 7.4-rc4, fetched 2026-11 (as of 2026-11) |
| `NR_syscalls` of the generic table | 473 | Linux `asm-generic/unistd.h`, master 7.4-rc4, fetched 2026-11 |
| ptrace stops per traced call | 2 (enter and exit) | `ptrace(2)` "Syscall-stops" |
| strace default string size | 32 bytes (`-s`) | `strace(1)` |
| strace return-value column | 40 (`-a`) | `strace(1)` |
| strace stack-trace frame limit | 256 (`-k`) | `strace(1)` |
| `--inject` `when=` ranges | `first` and `step` 1..65535, `last` 1..65534 | `strace(1)` |
| `--inject` errno range | 1..4095 | `strace(1)` |
| yama `ptrace_scope` values | 0 classic, 1 restricted (default), 2 admin-only, 3 no attach (one way) | `ptrace(2)` |
| Worst-case strace slowdown, `dd bs=1 count=500k` | 0.103851 s to 45.9599 s, 442x (2014, on that author's machine) | Gregg, strace Wow Much Syscall, 2014-05-11 |
| Warning on the same page | "over 100x" in the worst case | Gregg, same page, fetched 2026-11 |
| Raw `getppid` via `syscall()` on macOS arm64 | 125 ns per call | lab `bench 200000`, one run, 2026-11-28 |
| `clock_gettime(CLOCK_MONOTONIC)` on macOS arm64 | 25 ns per call | same run |
| Pipe buffer filled by a blocking write on the macOS host | 65536 bytes | lab `write-eintr`, one run, 2026-11-28 |
| Docker default seccomp action | `SCMP_ACT_ERRNO` with `defaultErrnoRet` 1 (EPERM); `clone3` answers 38 (ENOSYS) without `CAP_SYS_ADMIN` | moby `profiles/seccomp/default.json`, fetched 2026-11 |
| Docker default profile and ptrace | allowed on kernel 4.8 and later; before that only with `CAP_SYS_PTRACE` | same file |

The two macOS timings come from a single run on an Apple Silicon host and are an order-of-magnitude illustration only; they are not Linux numbers, and no Linux per-call cost is claimed here.

## Portability

| Environment | Tracer and call mechanism | Evidence |
| --- | --- | --- |
| Linux x86-64 and arm64, glibc | `strace` over ptrace; trap `syscall` or `svc #0`; `-errno` in the result register | `strace(1)`, `syscall(2)`, `include/linux/err.h`; the lab's `raw-close` expects `raw_ret=-9` on both (not yet captured on Linux) |
| Linux, musl (Alpine) | same kernel ABI; musl wrappers can pick a different call name: `open()` issues `SYS_open` where the architecture has it (x86-64), while glibc's `open64.c` always issues `openat` | `syscall_ret.c` for the error test; musl `src/internal/syscall.h` (`__sys_open_cp`), glibc `sysdeps/unix/sysv/linux/open64.c`; arm64 has only `openat`, so filter with `%file` |
| Linux, unknown call number | returns `-1` with `ENOSYS`; a seccomp filter may answer `EPERM` instead | `syscall(2)` ERRORS; `do_syscall_64` presets `-ENOSYS`; lab `enosys` (not yet captured on Linux); moby default profile (`defaultErrnoRet` 1) |
| macOS (XNU) | no `strace`; `dtruss` needs root; `syscall(2)` is marked deprecated since macOS 10.12 in `unistd.h` but still runs | `dtruss(1m)` on the host; the lab compiles with `-Wno-deprecated-declarations` |
| macOS, unknown call number | the process dies with `SIGSYS` (status 140 from a shell) | measured on the macOS 27.3 arm64 host 2026-11-28 (`syscall(99999)` under `/bin/bash`: "Bad system call: 12", status 140); lab `enosys` asserts `sigsys=yes` |
| FreeBSD | `truss` over ptrace(2), `-f`, `-c`, `-s` | truss(1), FreeBSD 15.1 |
| vDSO | Linux only; absent on macOS | `vdso(7)`; lab `vdso` asserts `present` on Linux and `not-linux` elsewhere (only the macOS arm captured) |
| strace on a container host | needs ptrace allowed by the seccomp profile; Docker's default allows it on kernel 4.8 and later | moby `default.json` |
| POSIX sh, dash, ksh93, mksh, yash, posh, BusyBox ash, zsh, bash | the system call layer is identical; only the call sequence differs (exec in place, pipes versus sockets) | shell matrix measurements quoted in "What a shell looks like from the kernel" |
| macOS bash 3.2 | a `#!/bin/sh` script there runs bash 3.2 in POSIX mode, so its trace matches bash, not dash | shell matrix, host `/bin/sh` is bash 3.2.57 |
| GNU, BSD, BusyBox, uutils utilities | each issues different calls for the same task (BusyBox `cat` versus GNU `cat`), so a trace is per implementation | not proven by the lab, which uses `cat` only for error text; the musl `open` versus glibc `openat` row above is one source-level instance |

## Worked example

The lab is [lab](../labs/12-system-calls-and-strace/).
It has a C probe, `sysprobe.c`, that makes the boundary observable without any tracer; two POSIX `sh` wrappers; and a bats file that runs them under the shell under test.

Simplified excerpt of the raw-call probe (x86-64 arm; the arm64 arm uses `svc #0` with `x8`):

```c
static long raw_syscall3(long nr, long a, long b, long c)
{
  long ret;
  __asm__ volatile("syscall" : "=a"(ret) : "a"(nr), "D"(a), "S"(b), "d"(c)
                   : "rcx", "r11", "memory");
  return ret;
}
/* close(-1): libc says -1 and errno 9, the kernel says -9 */
int rc = close(-1);
printf("libc_ret=%d libc_errno=%d\n", rc, errno);
printf("raw_ret=%ld\n", raw_syscall3(SYS_close, -1, 0, 0));
```

The wrapper `strace-lab.sh` is short enough to show verbatim:

```sh
#!/bin/sh
# strace-lab.sh OUTFILE STRACE_ARG...: run `strace -o OUTFILE STRACE_ARG...`.
# Exit 127 with a message when strace is not installed; otherwise exit with strace's own status,
# which is the traced command's status (strace(1) DIAGNOSTICS).
if [ "$#" -lt 2 ]; then
  echo "usage: strace-lab.sh OUTFILE STRACE_ARG..." >&2
  exit 64
fi
out=$1
shift
if ! command -v strace >/dev/null 2>&1; then
  echo "strace-lab: strace is not installed" >&2
  exit 127
fi
exec strace -o "$out" "$@"
```

Three of the tests, simplified (the file has 21):

```bash
@test "strace -f follows children; without -f only the first process is seen" {
  run_lab "$LAB/strace-lab.sh" "$BATS_TEST_TMPDIR/plain" -e trace=execve "$probe" spawn 2 "$truebin"
  count=$(grep -c "execve(" "$BATS_TEST_TMPDIR/plain")
  [ "$count" -eq 1 ]
  run_lab "$LAB/strace-lab.sh" "$BATS_TEST_TMPDIR/follow" -f -e trace=execve "$probe" spawn 2 "$truebin"
  count=$(grep -c "execve(" "$BATS_TEST_TMPDIR/follow")
  [ "$count" -eq 3 ]
}

@test "strace --inject with retval= changes what the program sees from getpid" {
  run_lab "$LAB/strace-lab.sh" "$BATS_TEST_TMPDIR/out" --inject=getpid:retval=4242:syscall=getppid "$probe" pid
  [ "$output" = "pid=4242" ]
}

@test "TracerPid shows a tracer for the traced shell only, and for children only with -f" {
  run_lab "$LAB/strace-lab.sh" "$BATS_TEST_TMPDIR/o2" "${words[@]}" "$LAB/tracerpid.sh" child
  [ "$output" = "tracerpid=0" ]
  run_lab "$LAB/strace-lab.sh" "$BATS_TEST_TMPDIR/o3" -f "${words[@]}" "$LAB/tracerpid.sh" child
  [[ $output =~ ^tracerpid=[1-9][0-9]*$ ]]
}
```

Captured output of the portable probes on the macOS 27.3 arm64 host (2026-11-28, `LAB_SHELL=bash`, 21 of 21 tests passing; the strace tests take their "strace is absent" arm there):

```text
raw-close      libc_ret=-1 libc_errno=9 ebadf=9
               raw_abi=none raw_ret=unsupported
enosys         outcome=signal sigsys=yes
pid            pid=<some positive pid>
eintr          restart=0 read_ret=-1 errno_is_eintr=yes handler_runs=1
eintr-restart  restart=1 read_ret=1 errno_is_eintr=no handler_runs=1
write-eintr    requested=1048576 wrote=65536 partial=yes errno_is_eintr=no
short-write    requested=4194304 first_short=yes first_positive=yes second_ret=-1 second_eagain=yes
vdso           vdso=not-linux
bench 200000   calls=200000 getppid_ns=125 clock_gettime_ns=25 sink_nonneg=yes
```

Not captured, because this host has no Linux kernel and no `strace`: the Linux arms.
Expected there, by the conventions above and the `strace(1)` manual, and to be confirmed by the integrator's matrix:

```text
raw-close      libc_ret=-1 libc_errno=9 ebadf=9
               raw_abi=x86_64 raw_ret=-9          (or raw_abi=aarch64)
enosys         outcome=returned ret=-1 errno=38 enosys=38   (errno=1 under a container seccomp profile)
vdso           vdso=present
strace -e trace=write -o out sysprobe hello
               out contains: write(1, "hello\n", 6) = 6
strace -f -e trace=execve ... spawn 2 /usr/bin/true
               3 execve lines with -f, 1 without
TracerPid      0 for an untraced shell; nonzero for the traced shell; a child is nonzero only with -f
```

## Pitfalls

> [!warning] strace as a production profiler
> Trigger: attaching `strace -p` to a busy service to see why it is slow.
> Symptom: the service slows by orders of magnitude, timeouts fire, health checks fail, and the timings printed by `-T` describe the tracer, not the service; Gregg measured 442x on a one-byte `dd` copy (2014) and warns of "over 100x" in the worst case, and the manual's own BUGS section says a traced process "runs more slowly".
> Fix: filter and cap it (`-e trace=...`, `--syscall-limit`, `--seccomp-bpf -f` for new processes), use `-c` for a short sample, or use `perf trace` or eBPF, which do not stop the tracee.

> [!warning] Reading raw syscall results as libc results
> Trigger: using `syscall(SYS_x, ...)` or a language runtime's raw call and testing `ret < 0` or the sign of the value.
> Symptom: a valid large result such as an `lseek` offset is treated as an error, or an error looks like a huge positive number; some architectures also return errors in a separate flag.
> Fix: test the range `-4095 .. -1` as libc does, or use the wrapper; on Linux `syscall()` already converts to `-1` plus `errno` (`syscall(2)`).

> [!warning] Unhandled EINTR and short writes
> Trigger: a handler installed without `SA_RESTART`, `SIGCHLD` or `SIGALRM` arriving during `read`, `write`, `wait`, or a socket call.
> Symptom: spurious `EINTR` failures; or a `write` to a pipe or socket returns fewer bytes than requested and the tail is silently dropped (the lab's `write-eintr` and `short-write` probes show a 64 KiB partial count out of 1 MiB and a short non-blocking write to a 4 MiB request).
> Fix: loop on `EINTR`, loop on short counts until done, and prefer `SA_RESTART` for handlers that do not need to interrupt; `poll`, `select`, and sleep calls are never restarted, so they always need the retry loop (`signal(7)`).

> [!warning] Missing calls in the trace
> Trigger: searching a trace for `clock_gettime`, `gettimeofday`, or `getcpu`.
> Symptom: the program obviously reads the clock but the trace has no such line, or a seccomp filter that denies the call has no effect.
> Fix: remember the vDSO bypasses the kernel entry; neither `strace` nor seccomp sees it (`vdso(7)`).

> [!warning] Second tracer on the same thread
> Trigger: `strace -p` or `gdb -p` on a process that another tracer already holds, or running `strace` under `strace -f`.
> Symptom: `ptrace(PTRACE_SEIZE ...)` or `PTRACE_ATTACH` fails with `EPERM` ("Operation not permitted") even as root; the lab's last test expects exactly this.
> Fix: detach the other tracer; a thread has one tracer (`ptrace(2)`, ERRORS).
> Also check `TracerPid` in `/proc/PID/status` to see who holds it (see [[The-proc-Filesystem]]).

> [!warning] Spurious EINTR on attach
> Trigger: `strace -p PID` on a process blocked in a call the kernel cannot restart transparently.
> Symptom: the target sees an `EINTR` it never saw before and, if it does not retry, misbehaves; the manual says "arguably, every instance of such behavior is a kernel bug".
> Fix: attach during a quiet period, prefer tracing a fresh copy, or accept that attaching is not perfectly invisible.

> [!warning] Scripts without a shebang under strace
> Trigger: `strace ./script` where the script has no `#!` line.
> Symptom: `ENOEXEC`, although a shell would have run it, because `strace` executes the command directly without a shell (`strace(1)` NOTES).
> Fix: give the script a shebang or run `strace sh script`.

> [!warning] Orphaned tracee after Ctrl-C
> Trigger: interrupting `strace` while tracing a command that has forked descendants.
> Symptom: the descendants keep running after `strace` exits (`strace(1)` BUGS).
> Fix: add `--kill-on-exit` (not with `-p`), or `--seccomp-bpf`, which implies it when not attaching.

> [!warning] Wrong time source in -c
> Trigger: reading `strace -c` to explain why a program is slow.
> Symptom: the table shows tiny totals while wall time is large, because `-c` reports system CPU time and not blocked time (`strace(1)`, `-c`).
> Fix: add `-w` for wall-clock, or use `-T` and `-r` per call, and remember the tracer inflates both.

> [!warning] Unknown call numbers differ by OS and sandbox
> Trigger: probing for a new call by number, or a library falling back from a missing `clone3`.
> Symptom: `ENOSYS` on stock Linux, `EPERM` under a container profile whose default action is `SCMP_ACT_ERRNO` with errno 1, and `SIGSYS` death on macOS; code that only tests `ENOSYS` breaks in the container.
> Fix: treat both `ENOSYS` and `EPERM` as "unavailable, fall back" when probing, as the Docker profile does for `clone3` by answering 38 explicitly (moby `default.json`).

## Security and robustness

- `ptrace` is a privilege boundary.
  Without `CAP_SYS_PTRACE` you can trace only processes you could signal that are not running set-user-ID programs, and the target must be dumpable (`ptrace(2)`, "Ptrace access mode checking").
  A traced setuid program runs without its privileges unless `strace` is itself root (`strace(1)` BUGS and `-u`).
- Yama's `/proc/sys/kernel/yama/ptrace_scope` (default 1 where Yama is built) limits attach to descendants unless the caller has `CAP_SYS_PTRACE`; value 3 disables attach until reboot.
  Creating a user namespace "effectively removes the protection offered by Yama" because the creator holds all capabilities inside it (`ptrace(2)`).
  The sysctl is covered in [[sysctl-and-proc-sys]] and the capability in [[Linux-Capabilities]].
- A trace is a copy of the program's secrets: `read` and `write` buffers, environment variables in `execve`, and file contents appear in the output, truncated only by `-s` (default 32 bytes) and fully dumped by `-e write=` or `-e read=`.
  Write traces with `-o` to a file with restrictive permissions, scrub them before sharing, and never paste a trace of an authenticating process into a ticket.
- `CVE-2019-13272` is the canonical ptrace incident: in Linux before 5.1.17, `ptrace_link` mishandled the credentials of a process establishing a ptrace relationship, and a local user could reach root through a parent-child arrangement (the NVD description names `PTRACE_TRACEME` and Polkit's `pkexec` as an exploitable path).
  The lesson is that ptrace is a large, old attack surface; container profiles that deny it by default on old kernels (Docker allows it only from kernel 4.8 or with `CAP_SYS_PTRACE`) are doing real work.
- Installing `strace` setuid root "is only appropriate when its use is restricted to such trusted users"; the manual recommends a mode `rwsr-x---` binary in a `trace` group (`strace(1)`, SETUID INSTALLATION).
- A process can detect a tracer by reading `TracerPid` in `/proc/self/status` (the lab's `tracerpid.sh` test asserts it is nonzero for a traced shell and zero for an untraced child without `-f`; not yet captured on Linux), so ptrace is not a stealth observation tool and anti-debug checks are trivial.
- `strace` must never be the enforcement mechanism: it stops the tracee only for reporting, and a filter built on it is raced and bypassable.
  For enforcement use seccomp (see [[seccomp]]).
- Under a seccomp filter the number that `strace --inject` leaves in place (`-1` or a `%pure` call) is what the filter evaluates, because seccomp runs after ptrace in `syscall_trace_enter`; the manual says the injected call "must have no side effects" and supports only the `%pure` set (calls that "always succeed and have no arguments") for `syscall=` (`strace(1)`, `--inject`).
  Under Docker's default profile no rule names `-1`, so it falls to the profile's `defaultAction` `SCMP_ACT_ERRNO` with `defaultErrnoRet` 1 (`EPERM`, moby `default.json`; derived from the profile and the entry order in `include/linux/entry-common.h`, not run inside a container); `strace` then rewrites the result at the exit stop, where `tamper_with_syscall_exiting` replaces an error with the injected `error=` but reports "Failed to tamper" for a `retval=` injection that unexpectedly failed (strace `src/syscall.c`), which is why the lab's `retval=` test adds `syscall=getppid`.

## The principal's view

The decision is how much of the stack to trust when something misbehaves, and the system call boundary is the cheapest place to stop guessing.
Every program, in any language, reaches the kernel through this doorway, so a trace answers "what did it open, what did it exec, what failed, and what did it wait on" without source or recompilation.
That makes `strace` the first tool for "works on my machine" failures (missing file, wrong `PATH`, permission, `ENOENT` on a config), for hangs (the last call is the blocked call), and for learning what a shell construct actually does.

The trade-off is that you pay for it with the tracee's speed and its timing.
Use `strace` freely in development and CI, where `--inject` becomes a cheap fault-injection harness for error paths that are otherwise untestable, such as `EINTR`, `ENOSPC`, and `EACCES` on exactly the third `openat`.
Use it on production only as a short, filtered, fenced sample; for continuous or latency-sensitive observation choose `perf trace`, eBPF tracepoints, or audit, which observe without stopping the process.
When the question is above the boundary (library calls, locking, allocation, CPU time) use a profiler or `ltrace`-style tools, and when it is below (page faults, scheduling, block I/O) use the kernel's tracing, because the syscall view cannot see either.

For the code you write, the principal-level rule is to depend on the libc wrapper, handle `EINTR` and partial I/O at every blocking call, and use raw `syscall()` only for a call with no wrapper, with the architecture differences in `syscall(2)` in mind.
For the platform you run on, the rule is to know that a container profile, a Yama setting, or another tracer can make `strace` itself fail, and to have a second tool ready.

## Interview questions

> [!question] L5: What does `close(-1)` return through libc, and what does the kernel itself return on Linux x86-64?
>
> > [!success]- Answer
> > Through libc it returns `-1` and sets `errno` to `EBADF`, which is 9.
> > The kernel returns `-9` in `rax`.
> > The wrapper turns a result in `-4095 .. -1` into `errno` plus `-1`.
> >
> > Follow-up: Why is the threshold `-4095` and not "any negative number"?

> [!question] L5: Why does `strace -o out cmd` not show what `cmd`'s children do, and how do you fix it?
>
> > [!success]- Answer
> > Without `-f` only the first process is traced; children created by `fork`, `vfork`, or `clone` run untraced.
> > Add `-f` to follow them, and `-ff` with `-o` to get one file per process.
> >
> > Follow-up: What does `-f` do for a multithreaded target attached with `-p`?

> [!question] L5: Predict the output: a program calls `read` on an empty pipe while `SIGALRM` fires after one second and the handler has no `SA_RESTART`, so what does `read` return and what changes with `SA_RESTART`?
>
> > [!success]- Answer
> > Without `SA_RESTART` the handler runs and `read` returns `-1` with `errno` `EINTR`.
> > With `SA_RESTART` the kernel rewinds the instruction pointer, `read` blocks again after the handler returns, and it returns the data when a writer sends it.
> > The lab prints `restart=0 read_ret=-1 errno_is_eintr=yes handler_runs=1` and `restart=1 read_ret=1 errno_is_eintr=no handler_runs=1`.
> >
> > Follow-up: Which calls ignore `SA_RESTART` and always fail with `EINTR`?

> [!question] L6: Why is a colleague wrong to conclude from `strace -c ./slow-job` reporting 0.02 seconds in system calls that the 40-second job is not waiting on the kernel?
>
> > [!success]- Answer
> > The conclusion is wrong because `-c` sums system CPU time, not time blocked in the kernel.
> > A call that sleeps in `futex`, `poll`, or `read` consumes almost no CPU while taking a long wall time.
> > Rerun with `-w` for wall-clock summaries, or `-T` per call, and look at the top blocked call.
> >
> > Follow-up: Why are those wall-clock numbers still inflated, and what could you use instead?

> [!question] L6: Debug this script, which a colleague expects to print `commands run: 4` but which prints 1 under dash and 2 under bash 5.3.
>
> ```sh
> #!/bin/sh
> strace -o trace.out -e trace=execve sh -c '/bin/true; /bin/true; /bin/true'
> n=$(grep -c 'execve(' trace.out)
> echo "commands run: $n"
> ```
>
> > [!success]- Answer
> > Without `-f` `strace` follows only the first process, so the three `/bin/true` children, forked by the shell, are never traced.
> > The one line counted is the initial `execve` of `sh`.
> > Bash 5.1 and later execs the last command in place inside the traced process, so that one extra `execve` is counted and the total is 2; dash forks it, so the total stays 1.
> > Add `-f` to follow the forks: the count is then 4 under both shells.
> >
> > Follow-up: Why is this a bad way to count commands in the first place, and what would you use instead?

> [!question] L6: Why can a seccomp filter not block `clock_gettime`, and why does `strace` not show it?
>
> > [!success]- Answer
> > On Linux the call is normally answered by the vDSO, a page of code and data the kernel maps into the process, so no trap instruction runs.
> > Neither the ptrace stop nor the seccomp filter sits on that path.
> > If the vDSO is unavailable the libc falls back to the real system call, which both then see.
> >
> > Follow-up: What would you trace instead to see time reads?

> [!question] L6: Why does `strace -f` on `sh -c 'a; b'` show one more `clone` and one more process under dash than under bash 5.3?
>
> > [!success]- Answer
> > Bash 5.1 and later, zsh, ksh93, yash, and BusyBox ash exec the last command in place, so `b` replaces the shell.
> > Dash, mksh, posh, and bash 4.4 and older fork it, so there is an extra `clone` and the shell stays alive to `wait`.
> > This was measured in the vault's shell matrix.
> >
> > Follow-up: What does it change about `$$` and `/proc/$$/comm` inside `b`?

> [!question] L7: How does `strace --inject=openat:error=EACCES:when=3` make the third `openat` fail, at the kernel level?
>
> > [!success]- Answer
> > At the syscall-enter-stop of the third `openat` `strace` rewrites only the call number, to `-1` (`tamper_with_syscall_entering` in strace `src/syscall.c`).
> > `do_syscall_64` finds `-1` is not a valid handler number, runs nothing, and for exactly `-1` leaves `rax` untouched (the preset `-ENOSYS` or whatever the tracer wrote) instead of overwriting it.
> > At the syscall-exit-stop `strace` writes `-EACCES` into the result register (`tamper_with_syscall_exiting`, `set_error`), and the return to user space delivers it, so libc returns `-1` with `errno` `EACCES`.
> > The kernel order is ptrace, then seccomp, so a seccomp filter sees the `-1` as well.
> >
> > Follow-up: Why does the manual allow `syscall=` only for the `%pure` set?

> [!question] L7: How do you find the cause of a latency spike in a production service that makes 200,000 system calls per second, and do you use `strace`?
>
> > [!success]- Answer
> > No: ptrace stops the thread twice per call, so at that rate the tracer dominates and the spike disappears or the service fails.
> > Use a non-stopping tracer: `perf trace` or an eBPF tool on the `raw_syscalls` tracepoints, filtered by pid and latency threshold, with in-kernel aggregation.
> > If `strace` is the only tool, run it on one canary replica with `-f -c` for a short window, or `--seccomp-bpf -f` filtered to the few calls of interest.
> > Treat any timing from `strace -T` as distorted.
> >
> > Follow-up: What would the trace not show even with eBPF, and what tool covers it?

> [!question] L7: Why does `strace` fail with "Operation not permitted" on an ordinary child process, as root, in a container with no other tracer, and in what order do you check the causes?
>
> > [!success]- Answer
> > First, the container seccomp profile does not allow `ptrace`; Docker's default allows it on kernel 4.8 and later but a hardened or older-kernel profile does not, and `CAP_SYS_PTRACE` is then required.
> > Second, the target (or `strace` itself) is already traced, which the test `grep TracerPid /proc/PID/status` shows.
> > Third, a Yama `ptrace_scope` of 2 or 3, or a missing capability in the target's user namespace.
> > Fourth, an LSM such as SELinux denying `ptrace`.
> >
> > Follow-up: How would each cause be told apart from the shell?

## Related

Prerequisites: [[Processes-fork-exec-and-wait]], [[Signals-Dispositions-Masks-and-Delivery]], [[The-proc-Filesystem]]

Next: [[Namespaces-from-the-Shell-unshare-and-nsenter]]

See also: [[How-Debuggers-Work-ptrace-Mach-and-Breakpoints]], [[seccomp]], [[Linux-Capabilities]], [[sysctl-and-proc-sys]], [[File-Descriptors-and-Open-File-Descriptions]], [[Async-Signal-Safety]]

Across the vault: [[System-Inspection-and-Syscall-Tracing-From-the-Shell]], [[Chapter_98_System_Calls_the_vDSO_and_Syscall_Overhead]].

## Further reading

- [strace(1)](https://man7.org/linux/man-pages/man1/strace.1.html): the authoritative option list, including `--inject`, `--seccomp-bpf`, and the BUGS section.
- [syscall(2)](https://man7.org/linux/man-pages/man2/syscall.2.html): the per-architecture register and error conventions.
- [intro(2)](https://man7.org/linux/man-pages/man2/intro.2.html): what a wrapper does with the negative error return.
- [ptrace(2)](https://man7.org/linux/man-pages/man2/ptrace.2.html): syscall stops, `PTRACE_O_TRACESYSGOOD`, access checks, and Yama.
- [signal(7)](https://man7.org/linux/man-pages/man7/signal.7.html): which calls restart and which fail with `EINTR`.
- [vdso(7)](https://man7.org/linux/man-pages/man7/vdso.7.html): why some calls never reach the kernel or the tracer.
- [seccomp(2)](https://man7.org/linux/man-pages/man2/seccomp.2.html): filter actions and precedence, including `SECCOMP_RET_TRACE`.
- [POSIX.1-2024 write()](https://pubs.opengroup.org/onlinepubs/9799919799/functions/write.html): the specified behavior for partial writes and `EINTR`.
- [Linux `arch/x86/entry/syscall_64.c`](https://raw.githubusercontent.com/torvalds/linux/master/arch/x86/entry/syscall_64.c): the dispatch and the special `-1` case.
- [Linux `include/linux/entry-common.h`](https://raw.githubusercontent.com/torvalds/linux/master/include/linux/entry-common.h): the entry work order for ptrace, seccomp, tracepoints, and audit.
- [glibc `sysdeps/unix/sysv/linux/x86_64/sysdep.h`](https://raw.githubusercontent.com/bminor/glibc/master/sysdeps/unix/sysv/linux/x86_64/sysdep.h): the source of the `-4095` rule.
- [Brendan Gregg, strace Wow Much Syscall](https://www.brendangregg.com/blog/2014-05-11/strace-wow-much-syscall.html): the measured worst-case overhead and the alternatives.
- [truss(1), FreeBSD](https://man.freebsd.org/cgi/man.cgi?query=truss&sektion=1): the BSD counterpart, also ptrace-based.
- [moby default seccomp profile](https://raw.githubusercontent.com/moby/profiles/main/seccomp/default.json): what a container does to ptrace and unknown calls by default.
- [CVE-2019-13272](https://nvd.nist.gov/vuln/detail/CVE-2019-13272): a ptrace privilege escalation, the reason the boundary is guarded.
