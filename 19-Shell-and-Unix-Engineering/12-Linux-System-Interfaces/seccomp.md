---
type: concept
track: [sde, distinguished, low-latency, cloud-ai]
level:
status: solid
last_reviewed:
sources:
  - "https://man7.org/linux/man-pages/man2/seccomp.2.html"
  - "https://man7.org/linux/man-pages/man2/seccomp_unotify.2.html"
  - "https://man7.org/linux/man-pages/man2/PR_SET_SECCOMP.2const.html"
  - "https://man7.org/linux/man-pages/man2/PR_SET_NO_NEW_PRIVS.2const.html"
  - "https://man7.org/linux/man-pages/man5/proc_pid_status.5.html"
  - "https://man7.org/linux/man-pages/man1/setpriv.1.html"
  - "https://man7.org/linux/man-pages/man5/systemd.exec.5.html"
  - "https://raw.githubusercontent.com/torvalds/linux/master/kernel/seccomp.c"
  - "https://raw.githubusercontent.com/torvalds/linux/master/include/uapi/linux/seccomp.h"
  - "https://raw.githubusercontent.com/torvalds/linux/master/Documentation/userspace-api/seccomp_filter.rst"
  - "https://raw.githubusercontent.com/torvalds/linux/master/Documentation/userspace-api/no_new_privs.rst"
  - "https://pubs.opengroup.org/onlinepubs/9799919799/utilities/V3_chap02.html"
  - "https://docs.docker.com/engine/security/seccomp/"
  - "https://kubernetes.io/docs/tutorials/security/seccomp/"
  - "https://raw.githubusercontent.com/seccomp/libseccomp/main/README.md"
  - "https://services.nvd.nist.gov/rest/json/cves/2.0?cveId=CVE-2019-2054"
  - "https://services.nvd.nist.gov/rest/json/cves/2.0?cveId=CVE-2026-31431"
  - "https://raw.githubusercontent.com/torvalds/linux/v5.10/kernel/seccomp.c"
  - "https://raw.githubusercontent.com/torvalds/linux/v5.11/kernel/seccomp.c"
  - "https://raw.githubusercontent.com/torvalds/linux/v3.17/include/uapi/linux/seccomp.h"
  - "https://raw.githubusercontent.com/torvalds/linux/master/arch/x86/kernel/cpu/bugs.c"
  - "https://github.com/torvalds/linux/commit/f7952251ecc3"
  - "https://github.com/torvalds/linux/commit/7ba2ba74713c"
  - "https://man.freebsd.org/cgi/man.cgi?query=capsicum&sektion=4"
  - "https://man.openbsd.org/pledge.2"
  - "https://raw.githubusercontent.com/uutils/coreutils/main/src/uu/mkdir/src/mkdir.rs"
  - "https://raw.githubusercontent.com/rust-lang/rust/master/library/std/src/sys/fs/unix.rs"
---

# seccomp

> [!summary] Claim
> seccomp lets a process irrevocably attach a classic-BPF program that the kernel runs on every system call entry to decide, from the call number, the ABI and the six raw argument registers only, whether the call runs, fails, traps, is delegated or kills the process, and that bounded power is what makes it a good attack-surface reducer and a bad sandbox by itself.

Part of [Linux System Interfaces](README.md) in [Shell and Unix Engineering](../README.md).

## TL;DR

- Mechanism: `seccomp(SECCOMP_SET_MODE_FILTER, flags, &prog)` (or `prctl(PR_SET_SECCOMP, SECCOMP_MODE_FILTER, &prog)`) stacks a classic-BPF program on the thread; the kernel runs every filter, newest first, on each syscall entry and obeys the lowest action value returned.
- Rule: check `arch` before `nr`, prefer an allow-list, make the default action `SECCOMP_RET_KILL_PROCESS`, and set `no_new_privs` first (or hold `CAP_SYS_ADMIN`); filters inherit across `fork` and `execve` and can never be removed.
- Trap: the filter sees 64-bit register values but no memory, so it cannot check a path or any pointed-to struct, and the kernel may truncate an argument after the filter saw it; a filter that checks only `nr` can also be bypassed through another ABI (x32) or a sibling syscall (`mkdir` versus `mkdirat`).
- Portability fact: Linux only (the `seccomp` syscall dates from Linux 3.17); macOS and the BSDs have no `seccomp(2)`, and a shell's only seccomp-visible surfaces are `/proc/PID/status`, `/proc/sys/kernel/seccomp/`, and the exit status of a child killed by `SIGSYS` (128 + 31 in most shells, more in ksh93 and yash).
- When not to use it: as the only boundary for untrusted code, for path or network-address policy (use an LSM or Landlock), or when the filter would be larger than the attack surface it removes; use a VM or a user-space kernel when the code is hostile.

## Mental model

```mermaid
flowchart TD
  A["Thread enters a syscall<br/>SYSCALL_WORK_SECCOMP is set"] --> B["populate_seccomp_data<br/>nr, arch, ip, args 0..5"]
  B --> C{"Cached bitmap says every<br/>filter always allows this nr?"}
  C -- yes --> Z["ALLOW, no BPF run"]
  C -- no --> D["Run every filter, newest first<br/>keep the lowest action value"]
  D --> E{"Winning action"}
  E -- "KILL_PROCESS, KILL_THREAD, unknown" --> K["SIGSYS kills, call never runs"]
  E -- TRAP --> T["SIGSYS handler runs<br/>si_errno = 16-bit data"]
  E -- ERRNO --> R["call returns -data, never runs"]
  E -- USER_NOTIF --> U["thread sleeps until a<br/>supervisor replies on the listener fd"]
  E -- TRACE --> P["PTRACE_EVENT_SECCOMP<br/>then the filters run again"]
  E -- "LOG, ALLOW" --> Z2["call runs, LOG writes an audit record first"]
```

The thread's syscall entry path tests one work flag and, if it is set, builds a 64-byte `struct seccomp_data` from the saved registers.
A per-filter bitmap built at install time lets a call that every filter allows unconditionally skip BPF entirely; otherwise the kernel runs every filter from the newest to the oldest and keeps the numerically lowest action, which is the most restrictive one.
The winning action then decides between killing the process with `SIGSYS`, raising a catchable `SIGSYS`, faking an errno, sleeping while a supervisor answers, pausing for a ptrace tracer, or letting the call through.
No branch ever reads user memory, which is exactly why the filter is safe from time-of-check-to-time-of-use races and exactly why it cannot enforce path policy.

## How it works

### Where it lives

Seccomp is not part of POSIX.1-2024 (it is a Linux interface; `seccomp(2)` lists its STANDARDS as "Linux" and its HISTORY as Linux 3.17).
The per-task state is `current->seccomp`: a `mode` (0 disabled, 1 strict, 2 filter, plus an internal dead state) and a pointer to the newest filter of a singly linked list that points at older filters through `prev` (linux master `kernel/seccomp.c`, `seccomp_attach_filter`, `__seccomp_filter`; fetched 2026-11-29).
Syscall entry code that sees the `SYSCALL_WORK_SECCOMP` work flag calls `__seccomp_permit_syscall`, which dispatches on `mode`: strict mode runs `__secure_computing_strict`, filter mode runs `__seccomp_filter` (linux master `kernel/seccomp.c`, `__seccomp_permit_syscall`).
Kernels before 7.3 and most write-ups call this entry `__secure_computing`; commit `7ba2ba74713c` ("Rename and convert `__secure_computing()` to return boolean") first shipped in Linux 7.3 (checked against the v7.2 and v7.3 tags).
The mode is set once: `seccomp_may_assign_mode` refuses to change a non-zero mode to a different one, so a filtered task cannot enter strict mode and a strict task cannot take a filter, both with `EINVAL`.
The mode field is set before the work flag, with a memory barrier between them (`seccomp_assign_mode`), so another CPU never sees the flag without a filter.

Two entry points exist and share `do_seccomp`: the `seccomp(2)` syscall, and `prctl(PR_SET_SECCOMP, mode, filter)`, which `seccomp(2)` says is functionally identical when `flags` is 0 (`prctl` has no flags argument).
`PR_SET_SECCOMP` dates from Linux 2.6.23 for strict mode and Linux 3.5 for filter mode (`PR_SET_SECCOMP(2const)`); `seccomp()` arrived in Linux 3.17 with `SECCOMP_FILTER_FLAG_TSYNC`, and glibc has no wrapper, so a shell-level or C caller uses `syscall(SYS_seccomp, ...)`.

### The gate: no_new_privs or CAP_SYS_ADMIN

`seccomp_prepare_filter` returns `EACCES` unless `task_no_new_privs(current)` is true or the caller has `CAP_SYS_ADMIN` in its user namespace (linux master `kernel/seccomp.c`, `seccomp_prepare_filter`).
The reason is `execve`: a filter survives it, so an unprivileged process could otherwise install a filter that makes `setuid(2)` pretend to succeed and then exec a set-user-ID binary that believes it dropped privileges (`seccomp(2)`, SECCOMP_SET_MODE_FILTER).
`prctl(PR_SET_NO_NEW_PRIVS, 1, 0, 0, 0)` (Linux 3.5) is one-way: once set it is inherited by `fork` and `clone`, preserved across `execve`, and cannot be cleared; with it set, set-user-ID and set-group-ID bits and file capabilities no longer grant anything and LSMs do not relax on exec (`no_new_privs.rst`).
The same document warns that LSMs may also fail to tighten on exec under the bit, so a generic launcher that sets it before exec'ing daemons can interfere with LSM confinement.
The bit shows as `NoNewPrivs:` in `/proc/PID/status` since Linux 4.10 (`PR_SET_NO_NEW_PRIVS(2const)`).
The lab's `nnp-required` mode drops root first, then proves the `EACCES` and the success after `PR_SET_NO_NEW_PRIVS`; a container started with `no-new-privileges` already has the bit, which the lab reports as `nnp_initial=1`.

### What a filter is

A filter is a classic BPF program (`struct sock_fprog`: a length and an array of 8-byte `struct sock_filter {code, jt, jf, k}`), not an eBPF program.
Its input is a read-only 64-byte buffer (`struct seccomp_data`, `include/uapi/linux/seccomp.h`):

| Offset | Field | Meaning |
|---|---|---|
| 0 | `nr` (int) | system call number, architecture specific |
| 4 | `arch` (u32) | an `AUDIT_ARCH_*` value naming the calling convention |
| 8 | `instruction_pointer` (u64) | address of the instruction that made the call |
| 16..63 | `args[6]` (u64 each) | raw argument registers, always 64-bit |

`seccomp_check_filter` runs after the generic classic-BPF verifier and enforces seccomp's own rules: loads must be 32-bit words (`BPF_W`) with a `BPF_ABS` offset that is 4-byte aligned and below `sizeof(struct seccomp_data)`; `BPF_LEN` becomes an immediate holding that size; and only an explicit list of opcodes is accepted (returns, ALU add, sub, mul, div, and, or, xor, shifts, neg, immediate and scratch-memory loads and stores, `TAX`/`TXA`, and the jumps), with anything else, including `BPF_IND` and byte or half-word loads, rejected with `EINVAL` (linux master `kernel/seccomp.c`, `seccomp_check_filter`).
A program must be 1 to 4096 instructions (`BPF_MAXINSNS`) and the sum over a thread's whole filter chain must stay within `MAX_INSNS_PER_PATH`, defined as `(1 << 18) / sizeof(struct sock_filter)`, which is 32768; each already-installed filter is charged its length plus 4 (`seccomp_attach_filter`), and exceeding it gives `ENOMEM` (`seccomp(2)` ERRORS).
Endianness is the program author's problem: the kernel stores the 64-bit arguments in native order, so on a little-endian machine the low word of `args[0]` is at offset 16 and the high word at offset 20 (comment in `populate_seccomp_data`: "Endianness is explicitly ignored").

The return value is 32 bits: the top 16 select the action and the low 16 (`SECCOMP_RET_DATA`) are data for that action.
The action values are ordered as a signed integer so that `min` always picks the strictest (`include/uapi/linux/seccomp.h`):

| Action | Value | Effect |
|---|---|---|
| `SECCOMP_RET_KILL_PROCESS` | `0x80000000` | whole process dies with `SIGSYS` semantics, handler ignored, core dump (Linux 4.14) |
| `SECCOMP_RET_KILL_THREAD` (`KILL`) | `0x00000000` | calling thread dies as if by `SIGSYS` |
| `SECCOMP_RET_TRAP` | `0x00030000` | thread-directed catchable `SIGSYS`; data in `si_errno` |
| `SECCOMP_RET_ERRNO` | `0x00050000` | call returns `-data` without running |
| `SECCOMP_RET_USER_NOTIF` | `0x7fc00000` | forward to a supervisor on a listener fd (Linux 5.0) |
| `SECCOMP_RET_TRACE` | `0x7ff00000` | notify a ptrace tracer, or `ENOSYS` if none |
| `SECCOMP_RET_LOG` | `0x7ffc0000` | log, then allow (Linux 4.14) |
| `SECCOMP_RET_ALLOW` | `0x7fff0000` | run the call |

Any other action value is treated as `KILL_PROCESS` (`KILL_THREAD` before Linux 4.14) (`seccomp(2)`; the `default:` arm of `__seccomp_filter`), so a filter written for a newer kernel fails closed on an older one; `SECCOMP_GET_ACTION_AVAIL` (Linux 4.14) asks whether an action is known, returning `EOPNOTSUPP` for an unknown one, and `/proc/sys/kernel/seccomp/actions_avail` lists them in precedence order.

### Evaluation and precedence

`seccomp_run_filters` starts with `ret = SECCOMP_RET_ALLOW`, walks `f = current->seccomp.filter; f; f = f->prev` (newest first), runs each program, and replaces `ret` only when `ACTION_ONLY(cur_ret) < ACTION_ONLY(ret)` (a signed compare of the masked action).
Three consequences follow, and the lab asserts each:

- Every filter runs even after one returned `KILL`; `seccomp(2)` says this "simplif[ies] the kernel code" and avoids a check for an uncommon case.
- A newer `ALLOW` can never undo an older `ERRNO`, because `ALLOW` is the highest value (`precedence` mode: older errno 1, plus newer allow-all, still errno 1).
- With equal actions the comparison is strict, so the newest filter is evaluated first and keeps its data; `SECCOMP_RET_DATA` comes from the most recently installed filter among equals (`seccomp_filter.rst`; `precedence` mode: older errno 1, newer errno 13, result 13).

The allow-bitmap cache is an optimization layered on top: when a filter is attached, `seccomp_cache_prepare` emulates the program for each syscall number on each supported ABI with `seccomp_is_const_allow`, which understands only loads of `nr` and `arch`, `AND`, compare-and-jump and `RET K`; if the program provably returns `SECCOMP_RET_ALLOW` for that number the bit stays set, and a new filter's bitmap starts from its parent's so a call stays cached only if every filter allows it (linux master `kernel/seccomp.c`, `seccomp_cache_prepare_bitmap`; the cache exists when `SECCOMP_ARCH_NATIVE` is defined).
One consequence for authors: a rule that loads any argument for a syscall number disables the shortcut for that number, so put argument checks only on the syscalls that need them.
The cache arrived in Linux 5.11: `seccomp_cache_prepare` is absent from `kernel/seccomp.c` at the v5.10 tag and present at v5.11.
The one hard-wired exception is `seccomp_uprobe_exception`: on the native ABI, `__NR_uprobe` and `__NR_uretprobe` are always allowed in `seccomp_is_const_allow` ("Our single exception to filtering"), so the cache lets them skip the filters, and they are also in the strict-mode allow list (`mode1_syscalls`).

### The actions in detail

- `ERRNO`: `__seccomp_filter` clamps `data` to `MAX_ERRNO` (4095) and sets the return register to `-data`; so `ERRNO | 0` makes the call "succeed" with 0 without running it, and `ERRNO | 0xffff` becomes `errno 4095` (lab `errno 0` and `errno 65535`).
- `TRAP`: the kernel rolls the registers back (`syscall_rollback`) and sends a thread-directed `SIGSYS` with `si_code = SYS_SECCOMP`, `si_errno = data`, `si_syscall` and `si_arch` identifying the call, and `si_call_addr` the address of the syscall instruction; the program counter is as though the call happened and the return register holds an architecture-dependent value, so a handler that resumes must set it (`seccomp(2)`).
- `KILL_PROCESS` and `KILL_THREAD`: the mode becomes dead and the task gets a `SIGSYS` death; a killed single-threaded process dumps core since Linux 4.11 (`seccomp(2)`, `SECCOMP_RET_KILL_THREAD`), and the exit status seen by `waitpid` carries `SIGSYS`, not `SIGKILL` (`seccomp_filter.rst`).
  `KILL_THREAD` in a multithreaded process "is likely to leave the process in a permanently inconsistent and possibly corrupt state" (`seccomp(2)`), so use `KILL_PROCESS`.
- `TRACE`: a tracer that requested `PTRACE_O_TRACESECCOMP` gets `PTRACE_EVENT_SECCOMP` with the data via `PTRACE_GETEVENTMSG` and may rewrite the call number; with no tracer the call fails with `ENOSYS`.
  Before Linux 4.8 the filters were not rerun after the tracer changed the call, so a sandbox that allowed `ptrace` could be escaped; NVD records this as CVE-2019-2054 ("seccomp bypass due to seccomp policies that allow the use of ptrace", prior to kernel 4.8, Android kernel).
- `LOG`: allow after an audit record; `seccomp_filter.rst` describes it as the way to learn which syscalls an application needs without iterating test cycles.
- `USER_NOTIF`: see below.

### Strict mode

`SECCOMP_SET_MODE_STRICT` (equivalent to `prctl(PR_SET_SECCOMP, SECCOMP_MODE_STRICT)`) allows only `read`, `write`, `_exit` (not `exit_group`) and `sigreturn`; any other call ends in `do_exit(SIGKILL)` (linux master `kernel/seccomp.c`, `mode1_syscalls`, `__secure_computing_strict`).
Strict mode needs `CONFIG_SECCOMP`, filter mode needs `CONFIG_SECCOMP_FILTER`.
It is the only mode that kills with `SIGKILL`; every filter kill uses `SIGSYS`.
The man page also notes that `alarm(2)` cannot bound a strict-mode process, because `sigreturn` can block everything but `SIGKILL` and `SIGSTOP`; use `RLIMIT_CPU` or a `SIGKILL` timer.
The lab's `strict` mode expects `SIGKILL` when the mode was 0 and `EINVAL` (22) inside a container whose runtime already installed a filter, because the mode cannot change.

### Installation flags and thread synchronization

| Flag | Since | Effect and constraint |
|---|---|---|
| `TSYNC` | 3.17, with the syscall (present in the v3.17 `include/uapi/linux/seccomp.h`; `seccomp(2)` gives it no separate version) | apply the new filter to every thread of the process; fails if another thread is in strict mode or has diverged filters, returning the offending thread id |
| `LOG` | 4.14 | log every non-allow action of this filter, subject to `actions_logged` |
| `SPEC_ALLOW` | 4.17 | skip `arch_seccomp_spec_mitigate`, the speculation mitigation the kernel otherwise applies to seccomp tasks (on x86 only when booted with `spec_store_bypass_disable=seccomp` or `spectre_v2_user=seccomp`; see Security and robustness) |
| `NEW_LISTENER` | 5.0 | return a user-notification fd; at most one per thread (`EBUSY`) |
| `TSYNC_ESRCH` | 5.7 | with `TSYNC`, fail with `ESRCH` instead of returning a thread id; required to combine `TSYNC` with `NEW_LISTENER` (else `EINVAL`) |
| `WAIT_KILLABLE_RECV` | 5.19 | after a supervisor has received a notification, the target ignores non-fatal signals until the reply; requires `NEW_LISTENER` |
| `RESTART_BEFORE_RECV` | 7.4 (first in v7.4-rc1, not in v7.3; 7.4 is still a release candidate as of 2026-11) | restart a syscall interrupted before its notification is received; requires `NEW_LISTENER` (commit `f7952251ecc3`, documented in `seccomp_filter.rst`; not yet in man-pages 6.19) |

`TSYNC` takes `cred_guard_mutex` so it cannot race an `execve`, copies the filter pointer and filter count to each thread, and also sets `no_new_privs` on each so that an unprivileged task cannot launder the bit through a thread that sets it up and dies (comment in `seccomp_sync_threads`).
Without `TSYNC` a filter applies to the calling thread and to threads created afterwards; a thread that already exists keeps running unfiltered, which is the classic bug in multithreaded runtimes that install seccomp late (lab `tsync on` versus `tsync off`).
`seccomp_set_mode_filter` also rejects flag bits outside its mask with `EINVAL`.

### User-space notification

`SECCOMP_FILTER_FLAG_NEW_LISTENER` makes `seccomp()` return a file descriptor (close-on-exec) instead of 0, tied to that filter rather than to a task; filters that return `SECCOMP_RET_USER_NOTIF` put the calling thread to sleep (interruptibly) and queue a `struct seccomp_notif {id, pid, flags, data}` for the supervisor.
The supervisor sizes its buffers with `SECCOMP_GET_NOTIF_SIZES`, then loops on `ioctl(SECCOMP_IOCTL_NOTIF_RECV)` (or `poll`/`epoll`), inspects the call, reads pointer arguments through `/proc/PID/mem` (re-checking `SECCOMP_IOCTL_NOTIF_ID_VALID` to know the target is still blocked on that notification), and answers with `SECCOMP_IOCTL_NOTIF_SEND` carrying `val` and `error`, or with `SECCOMP_USER_NOTIF_FLAG_CONTINUE` to let the kernel run the call.
`SECCOMP_IOCTL_NOTIF_ADDFD` injects a file descriptor into the target, optionally at a chosen number and atomically with the reply.
The `pid` field is the task's id as seen from the listener's pid namespace (0 if invisible), which the lab checks against the worker's `gettid`.
If the listener is closed or the filter has no listener, the call returns `ENOSYS` (`seccomp_do_user_notification`: `if (!match->notif)` sets `-ENOSYS`; `seccomp_notify_detach` completes every pending notification with `-ENOSYS`); the lab's `notif-gone` mode closes the fd before the call and expects errno 38.
A notification can also vanish when the target is interrupted by a signal before the supervisor receives it, so `RECV` can fail with `ENOENT` and a supervisor must treat that as "look again" (`seccomp_unotify(2)`).

The security caveat is part of the ABI: notification is "not a method [of] implementing security policy" (`seccomp_unotify(2)`), because after a `CONTINUE` reply the kernel re-reads pointer arguments that the target, or another thread of it, may have rewritten while it waited.
A user-notification filter can also be overridden by a later filter that returns a higher-precedence action, and `include/uapi/linux/seccomp.h` spells out that a stacked newer `USER_NOTIF` filter can turn every earlier supervisor decision into a `CONTINUE`.
Use it for emulation (a container manager performing a `mount` for a less privileged container), not for denial.

### Logging, sysctls and inspection

`/proc/sys/kernel/seccomp/actions_avail` is read-only and lists the actions the kernel knows; `actions_logged` is writable (needs `CAP_SYS_ADMIN`) and defaults to every action except `allow` (the initializer of `seccomp_actions_logged`); writing `allow` returns `EINVAL`.
`seccomp(2)` gives the audit rule: allow is never logged; kill actions are logged if listed in `actions_logged`; other actions are logged when the filter has `SECCOMP_FILTER_FLAG_LOG` and the action is listed, or when auditing is on and the process is audited.
Inspection: the `Seccomp:` field (0, 1, 2) in `/proc/PID/status` since Linux 3.8, `Seccomp_filters:` (count) since Linux 5.9, `NoNewPrivs:` since 4.10 (`proc_pid_status(5)`), and `ptrace(PTRACE_SECCOMP_GET_FILTER)` to dump a task's classic-BPF programs since Linux 4.4 (`seccomp(2)`).

### ABI traps the filter cannot hide

- Always check `arch`: numbers differ between ABIs and the same CPU can enter the kernel through several (`seccomp_filter.rst` calls this "the biggest pitfall").
- On x86-64 the x32 ABI also reports `AUDIT_ARCH_X86_64` and marks itself with bit 30 (`__X32_SYSCALL_BIT`, 0x40000000) in `nr`; a deny-list on bare numbers is bypassable by setting that bit, and kernels before 5.4 also let `nr` 512 to 547 and the normal numbers ORed with the bit through to confused handlers (`seccomp(2)`).
- Arguments are raw 64-bit register contents; the kernel truncates after the filter, so an `int` argument carries garbage in the high half that the filter can see (`seccomp(2)`); the lab's `arg-trunc` mode shows a "full 64-bit equals 1" filter letting `dup(0x100000001)` through while the kernel treats it as `dup(1)`, and a low-word-only filter closing it.
- Wrappers move: `exit(3)` calls `exit_group`, `fork` calls `clone`, and glibc 2.26 switched `open` to `openat` on all architectures (`seccomp(2)`); the lab's `run-deny-mkdir` therefore denies `mkdirat` everywhere and `mkdir` where it exists.
- Calls served by the vDSO (`clock_gettime`, `gettimeofday`, `time`) never enter the kernel, so filtering them does nothing; emulated x86-64 vsyscalls honor seccomp with quirks (`seccomp_filter.rst`, Caveats).
- A deny-list needs updating for every new syscall; `seccomp(2)` "strongly recommends" an allow-list.

### Where a shell meets it

Everything above is invisible to a script until something fails, so the shell-visible surface is small and worth knowing:

- `/proc/self/status` and `/proc/PID/status` fields, readable with `read` (lab `fields`).
- `setpriv --no-new-privs` and `setpriv --seccomp-filter FILE` (raw BPF bytes from a file; the man page suggests the `enosys` tool to produce one) (`setpriv(1)`).
- systemd: `SystemCallFilter=` takes names or `@group` sets, a leading `~` makes it a deny-list, the default action is `SIGSYS` death unless `SystemCallErrorNumber=` names an errno, `execve`, `exit`, `exit_group`, `getrlimit`, `rt_sigreturn`, `sigreturn` and time and sleep calls are implicitly allowed, a command prefixed `+` is unfiltered, and `SystemCallArchitectures=native` is recommended so that other ABIs cannot bypass the filter; `SystemCallLog=` (systemd 247) logs instead; `NoNewPrivileges=yes` sets the bit (`systemd.exec(5)`; see [[systemd-Units-for-Scripts]]).
- Docker: the default profile is an allow-list with `defaultAction` `SCMP_ACT_ERRNO` that "disables around 44 system calls out of 300+" (as of 2026-11), it blocks `mount`, `ptrace` on old kernels, `bpf`, `io_uring_enter` and others, and `--security-opt seccomp=unconfined` removes it (Docker docs).
- Kubernetes: `securityContext.seccompProfile.type` is `RuntimeDefault`, `Localhost` or `Unconfined`; without the kubelet's `seccompDefault` option the default is `Unconfined` (Kubernetes seccomp tutorial, as of 2026-11).
- libseccomp: a C library with `seccomp_init`, `seccomp_rule_add`, `seccomp_load` and `seccomp_export_bpf` that hides the BPF and the per-architecture numbering (`seccomp(2)` SEE ALSO; libseccomp README lists x86, x86_64, x32, arm, aarch64, loongarch64, m68k, mips and more).
- The exit status of a child that died from a filter kill: POSIX.1-2024 XCU 2.8.2 says a command terminated by a signal gets "an exit status greater than 128" identifying the signal "in an implementation-defined manner", and permits values above 255; with `SIGSYS` = 31 that is 159 in bash, dash, zsh, mksh, posh and BusyBox ash, 287 in ksh93 (256 + N) and 415 in yash (384 + N), as measured in the shell matrix for other signals and asserted by the lab for this one.
  Read [[Exit-Status-and-Wait-Status]] for the wait-status encoding.

## Numbers and limits

| Quantity | Value | Source or proof |
|---|---|---|
| `struct seccomp_data` size | 64 bytes (4 + 4 + 8 + 6 x 8) | `include/uapi/linux/seccomp.h`, computed |
| Instructions per program | 1 to 4096 (`BPF_MAXINSNS`) | `seccomp(2)` ERRORS; lab `limits` (0 and 4097 give `EINVAL`) |
| Instructions per thread, all filters | 32768 = (1 << 18) / 8, each installed filter charged length + 4 | `kernel/seccomp.c` (`MAX_INSNS_PER_PATH`, `seccomp_attach_filter`); `seccomp(2)` |
| Filters of 4096 instructions that fit with no prior filter | 7 (4096 + 6 x 4100 = 28696 fits; the 8th needs 32796) | computed from the two lines above; lab `limits` expects `max_filters_4096=7 fail_errno=12` when no filter was inherited |
| Return data width | 16 bits (`SECCOMP_RET_DATA` = `0x0000ffff`) | `include/uapi/linux/seccomp.h` |
| `ERRNO` data cap | 4095 (`MAX_ERRNO`) | `__seccomp_filter`; lab `errno 65535` expects 4095 |
| Strict-mode allowed calls | `read`, `write`, `_exit`, `sigreturn` (plus the uprobe calls) | `seccomp(2)`; `mode1_syscalls` |
| x32 marker | bit 30, `0x40000000` | `seccomp(2)` example (`X32_SYSCALL_BIT`) |
| Docker default profile | about 44 calls blocked of 300+ (as of 2026-11) | Docker seccomp docs |

Lab figures are the lab's assertions derived from the kernel sources above; the author's host is macOS, so no Linux output was captured (see the worked example).

## Portability

seccomp is a Linux kernel feature.
The kernel decides every result, so the shell family changes only what the script sees when it reads a status file or a child's exit status.

| Environment | seccomp available | What the lab asserts or a source states |
|---|---|---|
| Linux 3.5+ with `CONFIG_SECCOMP_FILTER` | yes, `prctl` filter mode | `PR_SET_SECCOMP(2const)` |
| Linux 3.17+ | `seccomp(2)` syscall, `TSYNC` | `seccomp(2)` HISTORY |
| Linux 4.14+ | `KILL_PROCESS`, `LOG`, `actions_avail`, `GET_ACTION_AVAIL` | `seccomp(2)`; lab `action-avail` |
| Linux 5.0+ | `USER_NOTIF`, `NEW_LISTENER` | `seccomp(2)`; lab `notif` |
| macOS | no `seccomp(2)`; no `/proc/sys/kernel/seccomp` | lab `platform` expects `platform=Darwin seccomp=unavailable` |
| FreeBSD, OpenBSD | not seccomp; FreeBSD has Capsicum capability mode, OpenBSD has `pledge(2)` | FreeBSD `capsicum(4)`, OpenBSD `pledge(2)`; neither is a syscall-number filter |

| Shell or utility | Reading `Seccomp:` and `NoNewPrivs:` from `/proc/self/status` with `read` | Exit status of a child killed by `SIGSYS` (31) |
|---|---|---|
| POSIX `sh` | `IFS` with colon, tab and space splits the line (XCU 2.6.5 field splitting; `read` with `-r`) | greater than 128, value implementation-defined (XCU 2.8.2) |
| macOS bash 3.2 | no `/proc`, so not applicable | not applicable (no seccomp on the host) |
| bash (current) | lab `fields` asserts it equals the probe's own view | lab `sigsys-status` asserts 159 |
| zsh (native and `--emulate sh`) | same assertion; native zsh does not field split unquoted parameters, so the script reads into named variables instead | 159 |
| dash | same assertion | 159 |
| ksh93 (93u+m 1.0.10 and 93u+) | same assertion | 287 (256 + 31) |
| mksh | same assertion | 159 |
| yash | same assertion | 415 (384 + 31) |
| posh | same assertion | 159 |
| BusyBox ash | same assertion | 159 |
| GNU `mkdir`, BusyBox `mkdir` | lab `deny-mkdir` expects status 1 and no directory when `mkdir` and `mkdirat` are denied | not applicable |
| BSD, macOS and uutils `mkdir` | not run: the lab is Linux only and uutils is not in the shell matrix | BSD and macOS have no seccomp; uutils `mkdir` goes through Rust `DirBuilder`, which calls libc `mkdir(3)` (uutils `mkdir.rs`, Rust `library/std/src/sys/fs/unix.rs`), so the syscall is whichever the libc and architecture use, and denying both `mkdir` and `mkdirat` covers it |

The shell-status column for 159, 287 and 415 follows the signal-exit rule measured in the shell matrix (128 + N in most shells, 256 + N in ksh93, 384 + N in yash) applied to N = 31; the lab asserts it for `SIGSYS` explicitly, but that assertion has not yet been run on Linux, so the `SIGSYS` cells rest on the measured rule and on POSIX.1-2024 XCU 2.8.2.

## Worked example

The lab is [lab](../labs/12-seccomp/).
`seccomp_probe.c` is a Linux-only C program with one mode per claim; `seccomp_shell.sh` shows what a shell sees; `seccomp.bats` drives both through the shell under test.
Simplified excerpt of the filter builder in `seccomp_probe.c` (the real file adds the 4096-instruction and argument-checking builders):

```c
/* Deny-list: KILL_PROCESS on a foreign arch, `action` for each listed nr, ALLOW otherwise. */
f[p++] = BPF_STMT(BPF_LD | BPF_W | BPF_ABS, offsetof(struct seccomp_data, arch));
f[p++] = BPF_JUMP(BPF_JMP | BPF_JEQ | BPF_K, PROBE_ARCH, 1, 0);
f[p++] = BPF_STMT(BPF_RET | BPF_K, SECCOMP_RET_KILL_PROCESS);
f[p++] = BPF_STMT(BPF_LD | BPF_W | BPF_ABS, offsetof(struct seccomp_data, nr));
for (i = 0; i < n; i++)
  f[p++] = BPF_JUMP(BPF_JMP | BPF_JEQ | BPF_K, nrs[i], n - i, 0);
f[p++] = BPF_STMT(BPF_RET | BPF_K, SECCOMP_RET_ALLOW);
f[p++] = BPF_STMT(BPF_RET | BPF_K, action);
```

Shell side, verbatim from `seccomp_shell.sh`:

```sh
deny_mkdir() {
  probe=$1
  dir=$2
  /bin/mkdir "$dir/control"
  "$probe" run-deny-mkdir /bin/mkdir "$dir/denied" 2>/dev/null
  status=$?
  if [ -d "$dir/denied" ]; then denied=yes; else denied=no; fi
  if [ -d "$dir/control" ]; then control=yes; else control=no; fi
  printf 'denied: status=%s dir_exists=%s control_exists=%s\n' "$status" "$denied" "$control"
}
```

Run it with `bats seccomp.bats` on Linux with a C compiler (`CC` is honored).
Expected output, derived from the kernel sources and man pages above and not captured here (the author's host is macOS, so the lab has not been run on Linux and no Linux output has been captured).
Each line is what the matching `.bats` test asserts for an unprivileged process with no inherited filter:

```text
platform=Linux seccomp=available
actions=kill_process kill_thread trap errno user_notif trace log allow
older_errno_1: denied errno=1
plus_newer_allow_all: denied errno=1
plus_newer_errno_13: denied errno=13
after: denied errno=4095                       (errno 65535)
after: rc=0                                    (errno 0)
kill_process: terminated_by_signal=SIGSYS
full64_filter dup(1): denied errno=1
full64_filter dup(0x100000001): allowed
plus_low32_filter dup(0x100000001): denied errno=1
max_filters_4096=7 fail_errno=12
denied: status=1 dir_exists=no control_exists=yes
status=159                                     (287 in ksh93, 415 in yash)
```

Inside a container whose runtime already installed a filter, `strict` reports `set_mode_failed errno=22` and `limits` reports fewer than seven filters; the tests branch on `mode_before` and `nnp_initial` instead of assuming a clean process.

## Pitfalls

> [!warning] Filtering on the call number without checking the architecture
> Trigger: a filter compares `nr` to a deny list and never loads `arch`, or on x86-64 never handles `__X32_SYSCALL_BIT`.
> Symptom: the same code path reaches the denied call through a 32-bit or x32 entry and runs it; before Linux 5.4 numbers 512 to 547 also reached x32-flavored handlers.
> Fix: load `arch` first and kill on a mismatch, deny everything with the x32 bit or recognize both numberings, and prefer an allow-list (`seccomp(2)`, `seccomp_filter.rst` Pitfalls); on systemd add `SystemCallArchitectures=native`.

> [!warning] Denying the wrapper you know instead of the call the libc makes
> Trigger: a profile denies `open` but glibc 2.26 and later call `openat`, or denies `fork` while the libc calls `clone`.
> Symptom: the denied operation still works, or a harmless library path breaks on one libc or architecture.
> Fix: allow-list, build and test the profile on every libc and architecture you ship, and use `SECCOMP_RET_LOG` or systemd `SystemCallLog=` first to learn the real set; the lab denies `mkdir` and `mkdirat` for exactly this reason.

> [!warning] Policing a path or a pointer in the filter
> Trigger: expecting a filter to allow `open` only under `/data`.
> Symptom: impossible, because BPF cannot dereference pointers (this is also why seccomp has no TOCTOU hole); teams then move the check to a supervisor and use `SECCOMP_USER_NOTIF_FLAG_CONTINUE`, which reintroduces the race because the target can rewrite the argument while it waits.
> Fix: path policy belongs to an LSM, Landlock or mount namespaces; use notification only to perform the call on the target's behalf (copy the arguments first, and never reply `CONTINUE` on the supervisor's own authority) (`seccomp_unotify(2)`, `include/uapi/linux/seccomp.h`).

> [!warning] Allowing ptrace or stacking a notifier under a permissive parent
> Trigger: a sandbox whose policy permits `ptrace`, `seccomp` or `prctl`.
> Symptom: before Linux 4.8, a `SECCOMP_RET_TRACE` tracer could change the call after the filters ran and escape (CVE-2019-2054 in NVD); on any kernel, a process allowed to call `seccomp` can add a higher-precedence filter on top of a user-notification filter and bypass the supervisor.
> Fix: deny `ptrace`, `seccomp` and `prctl(PR_SET_SECCOMP)` in the sandboxed payload's filter, run kernels at 4.8 or later, and install the policy filter so that it cannot be shadowed.

> [!warning] Treating `SECCOMP_RET_ERRNO` with data 0 or a large value as a plain denial
> Trigger: `SECCOMP_RET_ERRNO | 0` or `| 0xffff`.
> Symptom: data 0 makes the call return 0, so the program believes the call succeeded and continues with garbage state; data above 4095 is silently capped to 4095, which no libc names.
> Fix: use a real errno in 1..4095 (`EPERM`, `EACCES`, `ENOSYS`); choose `ENOSYS` for calls whose absence the libc knows how to fall back from, and `EPERM` for a deliberate policy denial; the lab `errno` modes show both edge cases.

> [!warning] Installing the filter late in a multithreaded process
> Trigger: a runtime starts worker threads, then installs seccomp from the main thread without `SECCOMP_FILTER_FLAG_TSYNC`.
> Symptom: only the installing thread is confined; the workers keep the full syscall set, and a `KILL_THREAD` filter on a confined thread can leave the process in an inconsistent state.
> Fix: install before creating threads, or use `TSYNC` (add `TSYNC_ESRCH` if you also need a listener), and use `KILL_PROCESS`; the lab `tsync on` and `tsync off` modes show the difference.

> [!warning] Mixing strict and filter mode, or running strict mode in a container
> Trigger: calling `SECCOMP_SET_MODE_STRICT` after a filter exists, which includes every process in a container whose runtime applied its default profile.
> Symptom: `EINVAL`, because the mode cannot change once set.
> Fix: use a filter that allows only `read`, `write`, `exit_group` and `rt_sigreturn` (plus what the runtime needs) instead of strict mode; the lab `strict` and `mode-lock` modes assert the `EINVAL`.

> [!warning] Hard-coding the exit status of a seccomp-killed child
> Trigger: a wrapper script tests `$?` against 159 to detect a `SIGSYS` kill.
> Symptom: it works in bash and dash, and fails in ksh93 (287) and yash (415); POSIX.1-2024 XCU 2.8.2 only promises "greater than 128" and allows above 255.
> Fix: test `[ "$status" -gt 128 ]` and translate with `kill -l "$status"` where available, and read the status before any other command (a following `echo` overwrites `$?`).

> [!warning] Spending the instruction budget by stacking
> Trigger: a runtime, a service manager and the application each install a large filter.
> Symptom: `ENOMEM` from `seccomp()` once the 32768-instruction path budget (length + 4 per filter) is spent, often in an environment that already inherited a container profile.
> Fix: install one consolidated filter per layer, keep programs small, and treat the inherited filter's size as a budget (lab `limits` reports `existing_filters`).

> [!warning] Dropping the sandbox to "fix" a failure
> Trigger: a container fails under the default profile and the quick fix is `--security-opt seccomp=unconfined`.
> Symptom: the failure goes away together with the protection, including calls the default profile blocks on purpose; for example the Docker page says it blocks `io_uring_enter` because of vulnerabilities that can be exploited to break out of containers (moby/moby#46762, as cited by that page).
> Fix: find the denied call (`SECCOMP_RET_LOG`, `SystemCallLog=`, audit records), add exactly that call to a custom profile, and keep the rest.

## Security and robustness

- Threat model: seccomp shrinks the kernel attack surface reachable from a compromised process; it does not name files, addresses or users.
  Treat it as one layer next to namespaces, dropped capabilities ([[Linux-Capabilities]]), cgroups, an LSM or Landlock, and a read-only filesystem; `seccomp_filter.rst` states "System call filtering isn't a sandbox".
- Fail closed: make the default action `SECCOMP_RET_KILL_PROCESS`, because an unknown or future action value is also treated as a kill; use `ERRNO` only where an application is known to cope with the error.
- Version skew: an allow-list written for one kernel breaks when a libc starts using a newer syscall; test on the oldest and newest kernel you support, and decide per call between `ENOSYS` (libc falls back) and `EPERM` (hard denial).
- Spectre-class side channels: unless `SECCOMP_FILTER_FLAG_SPEC_ALLOW` is passed, `seccomp_assign_mode` calls `arch_seccomp_spec_mitigate`, which is an empty weak function except on x86 (as of 2026-11).
  The x86 hook (`arch/x86/kernel/cpu/bugs.c`) force-disables speculative store bypass for the task only when the kernel was booted with `spec_store_bypass_disable=seccomp`, and forces IBPB and STIBP only with `spectre_v2_user=seccomp`; the default `auto` selects `prctl` mode, so on a default boot a seccomp filter changes nothing here.
  The resulting state is visible as `Speculation_Store_Bypass` in `/proc/PID/status` (since Linux 4.17, `proc_pid_status(5)`).
- Observability: set `SECCOMP_FILTER_FLAG_LOG` so denials reach the audit log, keep `actions_logged` unchanged, and alert on `SIGSYS` kills; systemd's `SystemCallLog=` and `SECCOMP_RET_LOG` are the learning-mode tools.
- Supply chain: the profile is code that changes behavior; version it, review diffs, and ship a test that runs the real workload under the real profile (`seccomp(2)` warns that filters can break rarely used code paths).
- Real vulnerability classes: ptrace-based bypass before Linux 4.8 (CVE-2019-2054); Docker's page ties its `AF_ALG` socket block to CVE-2026-31431 (the NVD entry describes a fix in the kernel's `algif_aead` crypto code), which shows the intended use: denying a rarely needed, high-risk kernel interface rather than tracking each bug.
- Hostile input: never let the thing being confined choose the filter; `PTRACE_SECCOMP_GET_FILTER` and `/proc` fields let a verifier audit what is actually attached.

## The principal's view

The decision is not "should we use seccomp" but "who owns the profile, and what happens when it is wrong".
Default on: run containers with the runtime's default profile (`RuntimeDefault` in Kubernetes, set `seccompDefault` on the kubelet, as of 2026-11) and run services with `SystemCallFilter=@system-service` plus `SystemCallArchitectures=native` and `NoNewPrivileges=yes`; these cost almost nothing and remove a large class of kernel exposure.
Custom profile: write one only for a high-value, narrow-behavior component (a parser, a converter, a network-facing daemon), generate it with libseccomp or a runtime tool rather than hand BPF, learn the call set with `LOG`, and gate it with a test that exercises rare paths; the trade-off is a continuing maintenance cost every time the libc, the kernel or the code changes.
Do not use seccomp for: path or address policy (Landlock, LSM, mount and network namespaces), supervisor-based enforcement (notification is for emulation), or running genuinely hostile code, where a VM boundary or a user-space kernel is the right tool and seccomp is a hardening layer inside it.
In shell scripts the practical move is rarely to write a filter: launch the risky child through `setpriv --no-new-privs` or a transient systemd unit with the properties above, read its exit status with POSIX rules (`> 128`), and move anything that needs argument or path logic into a small compiled helper.

## Interview questions

> [!question] L5: What does `PR_SET_NO_NEW_PRIVS` have to do with installing a seccomp filter, and what error do you get without it?
>
> > [!success]- Answer
> > A filter survives `execve`, so an unprivileged process could install one that lies to a set-user-ID program and trick it into keeping privileges.
> > The kernel therefore requires `no_new_privs` or `CAP_SYS_ADMIN` in the user namespace, and returns `EACCES` otherwise.
> > The bit is inherited, preserved across `execve`, and cannot be cleared.
> >
> > Follow-up: What breaks for `sudo` or `ping` when the bit is set, and how would you see the bit from a shell?

> [!question] L5: What does the program see when a filter returns `SECCOMP_RET_ERRNO` with data 0?
>
> > [!success]- Answer
> > The call returns 0 without running, so the program believes it succeeded.
> > Data above 4095 is capped to 4095.
> > Use an errno in 1 to 4095, and pick `ENOSYS` only when the libc has a fallback.
> >
> > Follow-up: Which return action ignores an installed `SIGSYS` handler, and which one runs it?

> [!question] L6: Two filters are installed on the same call, the older returning `ERRNO(1)` and the newer `ALLOW`, and then a third returning `ERRNO(13)` is added; what does the call return after each step?
>
> > [!success]- Answer
> > After the second filter the call still fails with errno 1, because `ALLOW` is the highest action value and the strictest action wins.
> > After the third it fails with errno 13: the kernel runs the newest filter first and replaces its result only on a strictly lower action, so among equal actions the newest data survives.
> > Every filter runs regardless; the order only matters for ties.
> >
> > Follow-up: Which kill action would win over both, and does it change when it is returned by the oldest filter?

> [!question] L6: Predict the output of a script that runs `./probe die-sigsys; echo "status=$?"` where the probe is killed by `SIGSYS` (signal 31) through a seccomp kill, under bash and then under ksh93 and yash.
>
> > [!success]- Answer
> > bash prints `status=159` (128 + 31), ksh93 prints `status=287` (256 + 31), and yash prints `status=415` (384 + 31).
> > POSIX.1-2024 XCU 2.8.2 only requires a value greater than 128 that identifies the signal in an implementation-defined way, and allows values above 255.
> > A portable script tests `-gt 128` and decodes with `kill -l`.
> >
> > Follow-up: Why must the script capture `$?` before running anything else, and what does a shell print to stderr when a child dumps core?

> [!question] L6: Debug this wrapper, which is meant to report when a converter was killed by the seccomp filter:
> ```sh
> #!/bin/sh
> setpriv --no-new-privs --seccomp-filter /etc/conv.bpf /usr/bin/convert "$1" "$2"
> echo "convert finished"
> case $? in
>   159) echo "killed by seccomp" ;;
> esac
> ```
>
> > [!success]- Answer
> > `echo` runs before the `case`, so `$?` is the status of `echo` (0), not of `convert`; save it with `status=$?` first.
> > The literal 159 only matches shells that report 128 + 31; ksh93 gives 287 and yash gives 415, and some kernels or architectures number `SIGSYS` differently.
> > Use `[ "$status" -gt 128 ]`, then compare `kill -l "$status"` to `SYS`, and log the real number.
> >
> > Follow-up: How would you confirm from outside that the filter, not the converter, caused the death?

> [!question] L6: Why can't a seccomp filter implement "this process may only open files under /data", and what are your options?
>
> > [!success]- Answer
> > A classic-BPF filter sees only the call number, the architecture and six raw register values, and it cannot dereference the pointer to the path string; that is also why it has no time-of-check-to-time-of-use window.
> > Options: an LSM (SELinux, AppArmor) or Landlock for path rules, a mount namespace that contains only `/data`, or a user-notification supervisor that does the `open` itself.
> > A supervisor that replies `CONTINUE` after checking a path reintroduces the race, because the target can rewrite the buffer while it waits.
> >
> > Follow-up: Which notification features let a supervisor perform the call on the target's behalf without that race?

> [!question] L7+: Your service installs a seccomp allow-list from the main thread after starting a thread pool and a worker can still call `ptrace` in production; explain why and give two fixes.
>
> > [!success]- Answer
> > A filter applies to the installing thread and to threads created after it; existing threads keep their old filter chain unless `SECCOMP_FILTER_FLAG_TSYNC` was passed, which copies the new chain to every thread and also sets `no_new_privs` on them.
> > Fix one: install the filter before creating any thread.
> > Fix two: use `TSYNC` (with `TSYNC_ESRCH` if you also need a listener), check the return value (a thread id on failure, because another thread diverged or is in strict mode), and use `KILL_PROCESS`.
> >
> > Follow-up: What makes `TSYNC` fail, and how does it interact with a thread that is in the middle of `execve`?

> [!question] L7+: How many 4096-instruction filters can a thread stack, and why does that number change inside a container?
>
> > [!success]- Answer
> > The path budget is `(1 << 18) / 8 = 32768` instructions, and each filter already installed is charged its length plus 4.
> > With none inherited, 4096 + 6 x 4100 = 28696 fits and the eighth would need 32796, so seven fit and the eighth fails with `ENOMEM`.
> > A container runtime's default profile is already on the chain and consumes part of the budget, so the same program stacks fewer.
> >
> > Follow-up: How would you find out how many filters a process has, and how would you dump them?

> [!question] L7+: A supervisor uses `SECCOMP_RET_USER_NOTIF` to let containers run `mount` only for approved sources; name three ways this can be defeated.
>
> > [!success]- Answer
> > The target rewrites the source string while it waits, so a `CONTINUE` reply executes a different argument than the one checked.
> > The target (or code it controls) installs a newer filter with a higher-precedence action, or one whose `USER_NOTIF` filter replies `CONTINUE` for everything, if `seccomp` and `prctl` are not denied.
> > The supervisor trusts a stale id or a recycled pid: it must re-validate with `SECCOMP_IOCTL_NOTIF_ID_VALID` after reading target memory and must reply with `error` and `val` rather than `CONTINUE`, performing the mount itself.
> >
> > Follow-up: What happens to blocked calls if the supervisor dies, and how would you make that safe?

> [!question] L7+: What is your process, and what do you refuse to do, when you must ship a profile for a service that runs on x86-64 and aarch64, glibc and musl, and kernels 5.10 to 6.x?
>
> > [!success]- Answer
> > Generate the profile from a symbolic allow-list with libseccomp per architecture instead of hand-written numbers, make the default action `KILL_PROCESS`, check `arch` and handle x32, and keep `ERRNO(ENOSYS)` for calls that libc probes for.
> > Collect the real call set from integration and soak tests with `LOG`, then run the full test suite under the profile on both libcs and both architectures in CI, including rare error paths.
> > Refuse to rely on denying by number alone, to filter vDSO calls, to enforce path policy in seccomp, or to ship `unconfined` as the fix for a denial.
> >
> > Follow-up: How do you detect that a new libc release started using a syscall your profile blocks, before production does?

## Related

Prerequisites: [[Linux-Capabilities]]

Next: [[Init-Systems-SysV-and-systemd]]

See also: [[System-Calls-and-strace]], [[Namespaces-from-the-Shell-unshare-and-nsenter]], [[cgroups-v2-from-the-Shell]], [[systemd-Units-for-Scripts]], [[Exit-Status-and-Wait-Status]], [[The-proc-Filesystem]], [[Signals-Dispositions-Masks-and-Delivery]]

Across the vault: [[Sandboxing-and-Hermetic-Execution-Internals]].

## Further reading

- `seccomp(2)` (https://man7.org/linux/man-pages/man2/seccomp.2.html): the operations, flags, action precedence, error list, caveats and a complete example filter.
- `seccomp_unotify(2)` (https://man7.org/linux/man-pages/man2/seccomp_unotify.2.html): the supervisor protocol and the explicit "not a security policy" warning.
- Linux `Documentation/userspace-api/seccomp_filter.rst` (https://raw.githubusercontent.com/torvalds/linux/master/Documentation/userspace-api/seccomp_filter.rst): the kernel's own statement of what seccomp is and is not.
- Linux `Documentation/userspace-api/no_new_privs.rst` (https://raw.githubusercontent.com/torvalds/linux/master/Documentation/userspace-api/no_new_privs.rst): why the bit exists and its LSM interaction.
- Linux `kernel/seccomp.c` (https://raw.githubusercontent.com/torvalds/linux/master/kernel/seccomp.c): `seccomp_run_filters`, `seccomp_check_filter`, `seccomp_attach_filter`, `seccomp_cache_prepare`, `__seccomp_filter`.
- Linux `include/uapi/linux/seccomp.h` (https://raw.githubusercontent.com/torvalds/linux/master/include/uapi/linux/seccomp.h): the exact constants, structs and the `CONTINUE` warning.
- `proc_pid_status(5)` (https://man7.org/linux/man-pages/man5/proc_pid_status.5.html): the `Seccomp`, `Seccomp_filters` and `NoNewPrivs` fields and their introduction versions.
- `setpriv(1)` (https://man7.org/linux/man-pages/man1/setpriv.1.html): the shell-level way to set `no_new_privs` and load a raw filter.
- `systemd.exec(5)` (https://man7.org/linux/man-pages/man5/systemd.exec.5.html): `SystemCallFilter=`, `SystemCallArchitectures=`, `SystemCallErrorNumber=`, `SystemCallLog=`, `NoNewPrivileges=`.
- POSIX.1-2024 XCU 2.8.2 (https://pubs.opengroup.org/onlinepubs/9799919799/utilities/V3_chap02.html): the exit-status rule for signal-terminated commands.
- Docker seccomp documentation (https://docs.docker.com/engine/security/seccomp/): the default profile and what it blocks.
- Kubernetes seccomp tutorial (https://kubernetes.io/docs/tutorials/security/seccomp/): `RuntimeDefault`, `Localhost`, `Unconfined`, `seccompDefault`.
- libseccomp README (https://raw.githubusercontent.com/seccomp/libseccomp/main/README.md): the supported architectures and the library's purpose.
- NVD CVE-2019-2054 (https://services.nvd.nist.gov/rest/json/cves/2.0?cveId=CVE-2019-2054): the ptrace-based bypass before Linux 4.8.
