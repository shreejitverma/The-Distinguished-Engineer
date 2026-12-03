---
type: playbook
track: [sde, distinguished, low-latency]
level:
status: solid
last_reviewed:
sources:
  - "https://man7.org/linux/man-pages/man2/sched_setaffinity.2.html"
  - "https://man7.org/linux/man-pages/man7/sched.7.html"
  - "https://man7.org/linux/man-pages/man2/sched_setscheduler.2.html"
  - "https://man7.org/linux/man-pages/man2/getrlimit.2.html"
  - "https://man7.org/linux/man-pages/man1/chrt.1.html"
  - "https://man7.org/linux/man-pages/man1/taskset.1.html"
  - "https://man7.org/linux/man-pages/man7/cpuset.7.html"
  - "https://man7.org/linux/man-pages/man5/proc_pid_status.5.html"
  - "https://man7.org/linux/man-pages/man5/proc_pid_stat.5.html"
  - "https://man7.org/linux/man-pages/man5/systemd.exec.5.html"
  - "https://docs.kernel.org/scheduler/sched-rt-group.html"
  - "https://docs.kernel.org/scheduler/sched-eevdf.html"
  - "https://docs.kernel.org/admin-guide/cgroup-v2.html"
  - "https://raw.githubusercontent.com/torvalds/linux/master/kernel/sched/syscalls.c"
  - "https://raw.githubusercontent.com/torvalds/linux/master/kernel/sched/core.c"
  - "https://raw.githubusercontent.com/torvalds/linux/master/kernel/sched/rt.c"
  - "https://raw.githubusercontent.com/torvalds/linux/v7.2/kernel/sched/deadline.c"
  - "https://raw.githubusercontent.com/torvalds/linux/master/fs/proc/array.c"
  - "https://raw.githubusercontent.com/torvalds/linux/master/lib/vsprintf.c"
  - "https://raw.githubusercontent.com/util-linux/util-linux/master/schedutils/taskset.c"
  - "https://raw.githubusercontent.com/util-linux/util-linux/master/schedutils/chrt.c"
  - "https://raw.githubusercontent.com/coreutils/gnulib/master/lib/nproc.c"
  - "https://raw.githubusercontent.com/coreutils/coreutils/master/NEWS"
  - "https://raw.githubusercontent.com/uutils/coreutils/main/src/uu/nproc/src/nproc.rs"
  - "https://raw.githubusercontent.com/apple-oss-distributions/xnu/main/osfmk/mach/thread_policy.h"
  - "https://raw.githubusercontent.com/apple-oss-distributions/xnu/main/osfmk/kern/thread_policy.c"
  - "https://pubs.opengroup.org/onlinepubs/9799919799/functions/V2_chap02.html"
  - "https://pubs.opengroup.org/onlinepubs/9799919799/functions/sched_setscheduler.html"
  - "https://www.cs.unc.edu/~anderson/teach/comp790/papers/mars_pathfinder_long_version.html"
  - "https://raw.githubusercontent.com/torvalds/linux/v7.1/kernel/sched/rt.c"
  - "https://raw.githubusercontent.com/torvalds/linux/v7.2/kernel/sched/rt.c"
  - "https://raw.githubusercontent.com/torvalds/linux/v6.12/kernel/sched/deadline.c"
  - "https://raw.githubusercontent.com/torvalds/linux/master/include/linux/sched/rt.h"
  - "https://raw.githubusercontent.com/torvalds/linux/master/Makefile"
  - "https://github.com/torvalds/linux/commit/c2e390197ad1360db6686a8c89abaafaf83adf72"
  - "https://github.com/torvalds/linux/commit/5f6bd380c7bdbe10f7b4e8ddcceed60ce0714c6d"
  - "https://raw.githubusercontent.com/util-linux/util-linux/master/lib/cpuset.c"
  - "https://raw.githubusercontent.com/mirror/busybox/master/util-linux/taskset.c"
  - "https://raw.githubusercontent.com/mirror/busybox/master/util-linux/chrt.c"
  - "https://raw.githubusercontent.com/mirror/busybox/master/coreutils/nproc.c"
  - "https://ss64.com/mac/taskpolicy.html"
  - "https://man.freebsd.org/cgi/man.cgi?query=cpuset&sektion=1"
  - "https://man.freebsd.org/cgi/man.cgi?query=rtprio&sektion=1"
  - "https://man7.org/linux/man-pages/man5/limits.conf.5.html"
  - "https://man7.org/linux/man-pages/man8/pam_limits.8.html"
  - "https://raw.githubusercontent.com/moby/profiles/main/seccomp/default.json"
---

# CPU Affinity and chrt

> [!summary] Claim
> On Linux, `taskset` and `chrt` are thin wrappers over two independent per-thread kernel attributes, a CPU mask (where a thread may run) and a policy plus priority (who wins when it competes), and both are inherited across `fork` and `execve`, enforced only by the scheduler and never a substitute for isolation.

Part of [Observability and Incident Response](README.md) in [Shell and Unix Engineering](../README.md).

## TL;DR

- Mechanism: `sched_setaffinity(2)` writes a per-thread `cpus_mask`, `sched_setscheduler(2)` and `sched_setattr(2)` write policy, priority and nice; `taskset` and `chrt` (util-linux) make the change with exactly those calls, adding only reads such as `sched_getaffinity`, `getpriority` and `/proc/PID/task` (util-linux `taskset.c`, `chrt.c`).
- Rule: read before you write (`taskset -pc PID`, `chrt -p PID`, `Cpus_allowed_list` in `/proc/PID/status`), change with `-a` when the target has threads, and read again to prove it took.
- Trap: success means "the thread will not run outside the mask", not "it moved", and a `SCHED_FIFO` thread that spins on a pinned CPU starves everything that is pinned there too.
- Portability: affinity is Linux-only API (POSIX specifies scheduling policies, not affinity), macOS has no `sched_setaffinity` and `THREAD_AFFINITY_POLICY` returns `KERN_NOT_SUPPORTED` on Apple silicon, and musl's `sched_setscheduler` wrapper returns `ENOSYS`.
- When not to use it: for latency isolation use cpusets, `isolcpus` and IRQ affinity ([[isolcpus-and-IRQ-Affinity]]); for a CPU ceiling use cgroup `cpu.max`; for fairness use `nice`.

## Mental model

```mermaid
flowchart LR
  A["taskset / chrt / systemd unit<br/>(util-linux, CPUAffinity=)"] -->|"sched_setaffinity(2)<br/>sched_setattr(2)"| B["task_struct, one per thread<br/>cpus_mask + user_cpus_ptr<br/>policy, rt_priority, nice"]
  C["cpuset / cgroup v2<br/>cpuset.cpus.effective"] -->|"intersect, always wins"| B
  D["CAP_SYS_NICE<br/>RLIMIT_RTPRIO, RLIMIT_NICE"] -->|"permission gate"| B
  B -->|"wakeup: select_task_rq<br/>one CPU: no search"| E["per-CPU runqueue<br/>stop > deadline > RT > fair > idle"]
  E -->|"RT runs too long"| F["fair server<br/>50 ms runtime per 1000 ms"]
  B -->|"fork, clone, execve"| G["child copies mask, policy, nice"]
  G --> B
```

The tool in the top left turns your request into one of two system calls, and the permission gate (capability or resource limit) and the cpuset both sit in front of the per-thread record: the gate can refuse the write, the cpuset silently intersects it.
The record is what the scheduler consults at every wakeup, so the mask decides which runqueues are candidates and the class and priority decide who runs next on the chosen CPU.
A real-time thread that never blocks is held back only by the fair server (which guarantees fair-class tasks a slice per CPU) and by `RLIMIT_RTTIME` if one is set, and the loop at the bottom shows why a change made to a shell reaches every command that shell starts afterwards.

## How it works

### Two attributes, one granularity: the thread

Linux keeps scheduling state per thread, not per process, so the `pid` argument of every call below is really a thread id.
`sched_setaffinity(2)`: passing zero targets the calling thread, passing `gettid()` a specific thread, and passing `getpid()` the main thread only, so a process's other threads keep their old mask (sched_setaffinity(2), man-pages 6.19, NOTES).
The same holds for policy and priority, and Linux even makes `nice` per thread although POSIX says it should be per process (sched(7), man-pages 6.19, "The nice value").
This is why `taskset -a` and `chrt -a` exist: they walk `/proc/PID/task` and apply the call to every tid (taskset(1) and chrt(1), util-linux 2.43.devel).

The lab proves it with a real program.
After the main thread pins itself with a `getpid()`-style call, a thread created earlier still reports the wide mask and a thread created afterwards reports one CPU, because a new thread copies the mask of the thread that created it (lab test "a pid-style affinity call reaches only the main thread").

### The affinity path, system call to migration

All names below are in the Linux tree at 7.4.0-rc4 (the `Makefile` of `torvalds/linux` master on 2026-11-29); the same shape is present in earlier releases.

1. `SYSCALL_DEFINE3(sched_setaffinity, pid, len, user_mask_ptr)` calls `get_user_cpu_mask()`: a user buffer shorter than the kernel mask is zero-filled, a longer one is truncated to `cpumask_size()` (kernel/sched/syscalls.c, `get_user_cpu_mask`).
2. `sched_setaffinity(pid, in_mask)` finds the task, then applies three refusals in this order: `PF_NO_SETAFFINITY` gives `EINVAL` (per-CPU kernel threads), a caller whose `euid` matches neither the target's `euid` nor `uid` needs `CAP_SYS_NICE` in the target's user namespace or gets `EPERM`, and the security module hook `security_task_setscheduler` may veto (kernel/sched/syscalls.c, `sched_setaffinity` and `check_same_owner`).
3. It stores the caller's exact request in a separate `user_cpus_ptr` mask (flag `SCA_USER`) so the kernel remembers what the user asked for, apart from what is currently possible.
4. `__sched_setaffinity()` intersects the request with `cpuset_cpus_allowed(p)`, rejects it with `EBUSY` for a `SCHED_DEADLINE` task unless the mask covers the whole root domain (`dl_task_check_affinity`), then calls `__set_cpus_allowed_ptr()`.
5. `__set_cpus_allowed_ptr_locked()` fails with `EINVAL` if the mask is not inside `task_cpu_possible_mask(p)` or if no active CPU is left (`cpumask_any_and_distribute` returns `>= nr_cpu_ids`), does nothing if the mask is unchanged, and otherwise calls `do_set_cpus_allowed()` and `affine_move_task()`.
6. If the thread is running or queued on a CPU the new mask excludes, `affine_move_task()` migrates it with the per-CPU stopper thread (`migration_cpu_stop`, scheduled by `stop_one_cpu_nowait`), which is why the per-CPU `migration/N` stopper threads exist and why the call can return before the thread has actually moved (kernel/sched/core.c, `affine_move_task`).
7. Back in `__sched_setaffinity()` the cpuset is re-read; if a concurrent cpuset update removed CPUs from the new mask, the kernel resets the mask to the cpuset's CPUs and returns `EINVAL` even though a mask was applied.

Two consequences matter in incidents.
The mask the scheduler uses at wakeup is `cpus_mask`, and `select_task_rq()` skips the class's placement search entirely when `nr_cpus_allowed` is 1, picking `cpumask_any(p->cpus_ptr)`, so a single-CPU pin also removes wakeup-placement decisions (kernel/sched/core.c, `select_task_rq`).
And the success exit status of `taskset` promises only that the thread "will not migrate to a CPU outside the new affinity mask": the `taskset(1)` page shows `kswapd0` accepted a mask of `1` with status 0 while still sitting on CPU 4, and shows `ksoftirqd/0` refused with `Invalid argument` and status 1 (taskset(1), EXIT STATUS; util-linux `taskset.c`, `do_taskset`, which prints "affinity cannot be set due to PF_NO_SETAFFINITY flag set" when `/proc/PID/stat` field 9 has that flag).

### Reading the mask back: three views that differ

| View | Source | What it shows |
|---|---|---|
| `sched_getaffinity(2)` | `cpus_mask` AND `cpu_active_mask` (kernel/sched/syscalls.c, `sched_getaffinity`) | CPUs the thread may use right now |
| `Cpus_allowed`, `Cpus_allowed_list` in `/proc/PID/status` | `task->cpus_mask` printed with `%*pb` and `%*pbl` (fs/proc/array.c, `task_cpus_allowed`) | the stored mask, including CPUs that are not currently active |
| `/proc/PID/stat` field 39 `processor` | the CPU the thread last ran on (proc_pid_stat(5)) | where it actually executed, not where it may |

The list format prints every maximal run as `a-b` and a single CPU as `a`, so two adjacent CPUs read `0-1` (lib/vsprintf.c, `bitmap_list_string`).
util-linux's own `taskset -pc` printer uses a different heuristic, so `0,1` can appear there for two adjacent CPUs (util-linux lib/cpuset.c, `cpulist_create`); compare sets, not strings, when you parse both.

glibc's `cpu_set_t` is a fixed 128 bytes, which caps it at CPU 1023, and on a kernel whose mask is larger `sched_getaffinity(pid, sizeof(cpu_set_t), &mask)` fails with `EINVAL`; the supported pattern is `CPU_ALLOC` plus a probing loop that doubles the size until the call succeeds (sched_setaffinity(2), "Handling systems with large CPU affinity masks").
The raw system call returns the number of bytes copied, the smaller of `len` and `cpumask_size()`, and rejects a `len` that is not a multiple of `sizeof(long)` (kernel/sched/syscalls.c, `sched_getaffinity` syscall).
The lab probe (`affinity_probe.c`) uses that probing loop, and `cpu_probe.sh` shows that CPU 1023 needs a 256-digit hex mask.

### How the mask is later widened or narrowed under you

- A cpuset or cgroup v2 `cpuset.cpus.effective` change outranks your call: "cpuset placement is enforced even if it means overriding" affinity, by silently restricting the request (cpuset(7), man-pages 6.19, DESCRIPTION; cgroup-v2 admin guide, `cpuset.cpus.effective`).
- When your remembered `user_cpus_ptr` is still a non-empty intersection, later kernel-initiated updates are intersected with it, so a pin survives a cpuset widening; the code is in `__set_cpus_allowed_ptr()` (kernel/sched/core.c, the `p->user_cpus_ptr` branch).
- CPU hot-unplug can break a pin outright: `select_fallback_rq()` first tries the cpuset, then the possible mask, and logs `process %d (%s) no longer affine to cpu%d` (rate limited) when it had to widen the mask (kernel/sched/core.c, `select_fallback_rq`).
  Treat that line in `dmesg` as the definitive record that a pinned process lost its pin.

### The policy path

`sched(7)` defines the vocabulary: `SCHED_OTHER` (named `SCHED_NORMAL` in kernel source), `SCHED_BATCH`, `SCHED_IDLE` at static priority 0, `SCHED_FIFO` and `SCHED_RR` at 1 to 99, and `SCHED_DEADLINE` set only through `sched_setattr(2)` (sched(7), man-pages 6.19).
The kernel asserts the class order at boot: stop, deadline, real-time, fair, idle (kernel/sched/core.c, the `sched_class_above` checks in `sched_init`), so any runnable `SCHED_FIFO` thread preempts any fair thread, and any runnable deadline thread preempts both.
The fair class is EEVDF in current kernels; the in-tree document says the transition happened in 6.6 (docs.kernel.org, sched-eevdf).

`SCHED_FIFO` rules that bite in practice (sched(7)):
- A running FIFO thread keeps the CPU until it blocks, is preempted by a higher priority, or calls `sched_yield(2)`; there is no time slice.
- A thread whose priority is raised goes to the end of the new list and can preempt an equal-priority running thread; one whose priority is lowered goes to the front.
- `SCHED_RR` adds a quantum; the default is `RR_TIMESLICE`, 100 ms in jiffies (include/linux/sched/rt.h), tunable with `/proc/sys/kernel/sched_rr_timeslice_ms` (kernel/sched/rt.c, `sched_rt_sysctls`) and readable with `sched_rr_get_interval(2)`.

Permission logic lives in `user_check_sched_setscheduler()` (kernel/sched/syscalls.c) and is worth knowing line by line, because it decides whether `chrt` works for an ordinary user:

| Request | Allowed without `CAP_SYS_NICE` when |
|---|---|
| Switch into `SCHED_FIFO` or `SCHED_RR` | `RLIMIT_RTPRIO` soft limit is non-zero and the priority is within it |
| Raise real-time priority | new priority is at most the old one or at most `RLIMIT_RTPRIO` |
| Any `SCHED_DEADLINE` request | never; the code goes straight to the capability check |
| Lower nice (more favourable) | new nice is within `RLIMIT_NICE`; the ceiling is `20 - rlim_cur` (getrlimit(2)) |
| Leave `SCHED_IDLE` for `SCHED_OTHER` or `SCHED_BATCH` | the thread's nice value is within `RLIMIT_NICE` |
| Change another user's thread | `euid` equal to the target's `euid` or `uid` |
| Clear reset-on-fork | never |

The `SCHED_IDLE` row is a one-way door: with the default `RLIMIT_NICE` of 0 a nice-0 thread has `nice_to_rlimit(0) = 20`, which is greater than 0, so the return to `SCHED_OTHER` needs the capability (kernel/sched/syscalls.c, `is_nice_reduction`; sched(7) says unprivileged switch-back is allowed "so long as its nice value falls within the range permitted by its RLIMIT_NICE").
The lab asserts this from observed `EPERM` or success rather than from the source (test "an unprivileged switch to SCHED_IDLE is accepted and the way back needs RLIMIT_NICE >= 20").

`chrt` picks `sched_setattr(2)` when the headers have it and falls back to `sched_setscheduler(2)`; with `sched_setattr` it copies the current nice value into the request so it does not reset it, and it maps `--reset-on-fork` to `SCHED_FLAG_RESET_ON_FORK` (util-linux chrt.c, `set_sched_one`).
The fallback calls `syscall(SYS_sched_setscheduler, ...)` directly because "musl libc returns ENOSYS for its sched_setscheduler library function" (util-linux chrt.c, `set_sched_one_by_setscheduler`).
With no policy flag `chrt PRIO CMD` uses `SCHED_RR` (chrt.c `main`, `.policy = SCHED_RR`; chrt(1)).
Newer options map to newer kernels: `-T` sets a custom slice for `SCHED_OTHER` and `SCHED_BATCH` (Linux 6.12), `-e` selects `SCHED_EXT` (6.12, BPF-defined), `-U` and `-X` set utilisation clamps (5.3), and `-O` asks for `SIGXCPU` when a deadline task overruns (4.16) (chrt(1)).
The deadline options (`-T`, `-D`, `-P`) fill `runtime <= deadline <= period`, copying period to deadline and deadline to runtime when omitted, and leave range checking to the kernel (chrt.c, `main`); the kernel then enforces `sched_runtime <= sched_deadline <= sched_period`, a 1024 ns floor, and an admission test that fails with `EBUSY` (sched(7), "SCHED_DEADLINE").

### Real-time runaway protection, and what changed in 2024 to 2026

A non-blocking loop under `SCHED_FIFO`, `SCHED_RR` or `SCHED_DEADLINE` "can potentially block all other threads from accessing the CPU forever" (sched(7)).
Three independent brakes exist.

1. `RLIMIT_RTTIME` (since 2.6.25) caps consecutive CPU time without a blocking system call; the soft limit raises `SIGXCPU`, the hard limit `SIGKILL` (getrlimit(2); sched(7)).
2. Bandwidth control through `/proc/sys/kernel/sched_rt_period_us` (default 1,000,000) and `sched_rt_runtime_us`.
   Up to and including v7.1 the default runtime was 950,000, reserving 5% (sched(7); kernel/sched/rt.c at v7.1 says "default: 0.95s" and initialises `sysctl_sched_rt_runtime = 950000`).
   At v7.2 and later the same file says "default: 1s", and the commit that did it states that "FIFO/RR tasks are already throttled by fair-servers and ext-servers, and the sysctl_sched_rt_runtime parameter now only defines the total bw that is allowed to deadline entities" (kernel/sched/rt.c at v7.2; commit "sched/rt: Update default bandwidth for real-time tasks to ONE").
   The man-pages 6.19 text and the in-tree `sched-rt-group` page still say 950000 (as of 2026-11); trust the source for your kernel, and read `/proc/sys/kernel/sched_rt_runtime_us` rather than quoting a default.
3. The fair server: each CPU runs a deadline-class server with 50 ms runtime in a 1000 ms period for fair tasks (kernel/sched/deadline.c, `sched_init_dl_servers` at v7.2, and the same constants in `dl_server_start` at v6.12; commit "sched/rt: Remove default bandwidth control", whose message reads "Now that fair_server exists, we no longer need RT bandwidth control unless RT_GROUP_SCHED").
   The server's parameters are visible under `/sys/kernel/debug/sched/fair_server/cpuX/` (docs.kernel.org, sched-rt-group).

So a FIFO spinner on CPU 3 no longer freezes the box, but fair tasks pinned to CPU 3 still get only about 5% of it; the guarantee is per CPU, which is exactly why mixing pinned fair tasks with a pinned real-time thread is the classic incident.

### Inheritance and the shell

Children created by `fork(2)` inherit the parent's affinity mask and the mask is preserved across `execve(2)` (sched_setaffinity(2)); policy and parameters follow the same rule (sched(7), Miscellaneous).
Two exceptions are deliberate: a `SCHED_DEADLINE` thread's `fork` fails with `EAGAIN` unless reset-on-fork is set, and reset-on-fork turns a `SCHED_FIFO` or `SCHED_RR` child into `SCHED_OTHER` and a negative nice into 0 (sched(7), "Resetting scheduling policy for child processes").
Reset-on-fork can be cleared again only with `CAP_SYS_NICE`.

For a shell this has one practical meaning.
`taskset -c 2 sh -c 'a; b | c; d &'` pins every process the shell starts, in every construct (subshell, command substitution, pipeline stage, background job), because each is a `fork` of a pinned parent; `taskset -p MASK $$` inside a running shell affects only commands started afterwards.
The lab runs that statement through the shell under test: it pins the shell itself with the probe and checks that a plain command, a subshell, a command substitution, a pipeline stage and a background job all report one allowed CPU.

### Where `nproc`, systemd and the other operating systems fit

- `nproc` reports the size of the affinity mask, so `taskset -c 2 nproc` prints 1 and `make -j"$(nproc)"` under a pin runs one job (gnulib lib/nproc.c, `num_processors` via `sched_getaffinity`; BusyBox `nproc` sums the bits of `get_malloc_cpu_affinity(0, ...)`).
  GNU `nproc` also lets `OMP_NUM_THREADS` and `OMP_THREAD_LIMIT` override it (gnulib `parse_omp_threads`), and since coreutils 9.8 (2025-09-22) it honours cgroup v2 `cpu.max` quotas (coreutils NEWS); `nproc --all` ignores affinity, quota and the OpenMP variables.
  uutils `nproc` implements the same OpenMP and quota rules and skips the quota when the process runs under `SCHED_FIFO`, `SCHED_RR` or `SCHED_DEADLINE` (uutils src/uu/nproc/src/nproc.rs, `available_parallelism`).
- A persistent setting belongs in the unit file, not in a `taskset` call from `ExecStartPost=`: `CPUAffinity=`, `CPUSchedulingPolicy=`, `CPUSchedulingPriority=`, `CPUSchedulingResetOnFork=` and `Nice=` exist for this, and the first four are documented by pointing at `sched_setaffinity(2)` and `sched_setscheduler(2)` (systemd.exec(5)).
- macOS has no thread-to-CPU pinning.
  The SDK's `<sched.h>` declares only `sched_yield`, `sched_get_priority_min` and `sched_get_priority_max` (macOS SDK 27.2, measured: a program calling `sched_setscheduler` fails to compile with an undeclared-function error).
  XNU does define a `THREAD_AFFINITY_POLICY`, but the header calls it "experimental" and defines it as a cache-sharing hint between threads with the same tag, not a CPU binding (xnu osfmk/mach/thread_policy.h), and `thread_policy_set` returns `KERN_NOT_SUPPORTED` when `thread_affinity_is_supported()` is false (osfmk/kern/thread_policy.c); the lab measured exactly that result on an Apple silicon host (kern_return 46).
  The supported levers on macOS are QoS classes and `taskpolicy(8)`, where `-b` runs a program at `PRIO_DARWIN_BG` and `-B` moves a process out of it (taskpolicy(8) on macOS 27.3); the ss64 mirror of that page adds that on Apple silicon the process "may now run on the efficiency or performance cores" after `-B`, a sentence the local man page does not contain.
- FreeBSD ships `cpuset(1)` for masks (`cpuset -l LIST -p PID`) and `rtprio(1)` and `idprio(1)`, documented on one manual page, for real-time and idle priorities (FreeBSD 16.0-CURRENT manual pages), with no Linux-compatible `taskset`.

## Numbers and limits

| Quantity | Value | Source and date |
|---|---|---|
| glibc `cpu_set_t` capacity | 128 bytes, CPUs 0 to 1023 | sched_setaffinity(2), man-pages 6.19 (2026-02-08) |
| Hex digits for a mask covering CPU 1023 | 256 | lab, `cpu_probe.sh list2mask 1023`, run 2026-11-29 on macOS |
| Linux real-time priorities | 1 to 99 (`SCHED_FIFO`, `SCHED_RR`); 0 for the other policies | sched_setscheduler(2), sched(7) |
| macOS `sched_get_priority_min/max` for FIFO, RR and OTHER | 15 to 47 each | lab, `affinity_probe prio-range`, macOS 27.3 arm64, 2026-11-29 |
| POSIX minimum distinct priorities for FIFO and RR | 32 | POSIX.1-2024 XSH 2.8.4 |
| Linux nice range, effect per step | -20 to +19, factor 1.25 per unit (CFS description) | sched(7), man-pages 6.19 |
| `RLIMIT_NICE` ceiling | `20 - rlim_cur`, useful range 1 to 40 | getrlimit(2) |
| Default `SCHED_RR` quantum | 100 ms (`RR_TIMESLICE`) | include/linux/sched/rt.h, master 2026-11-29 |
| `sched_rt_runtime_us` default | 950000 up to v7.1; 1000000 from v7.2 | kernel/sched/rt.c at v7.1 and v7.2 |
| Fair server per CPU | 50 ms runtime per 1000 ms period | kernel/sched/deadline.c, v6.12 and v7.2 |
| `SCHED_DEADLINE` parameter floor | 1024 ns, and `runtime <= deadline <= period` | sched(7) |
| `SCHED_DEADLINE` minimum period (the kernel limit that `chrt -P` documents) | 100 microseconds | chrt(1), util-linux 2.43.devel |
| Two processes each making 100,000,000 `getppid()` calls: same CPU versus different cores | real 14.75 s versus 7.89 s (11.52 s on two CPUs of one core) | sched_setaffinity(2) EXAMPLES, one x86 box with two cores of two CPUs each; illustrative, not a benchmark of yours |
| `fork` by a `SCHED_DEADLINE` thread without reset-on-fork | fails with `EAGAIN` | sched(7) |
| `/proc/PID/stat` fields | 39 `processor`, 40 `rt_priority`, 41 `policy` | proc_pid_stat(5) |

## Portability

| Environment | Pin a thread to CPUs | Set policy and priority | Evidence |
|---|---|---|---|
| Linux, util-linux `taskset` and `chrt` | yes; `-p`, `-a`, `-c` | yes; `-f`, `-r`, `-o`, `-b`, `-i`, `-d`, `-e`, `-R`, `-T`, `-P`, `-D` | taskset(1), chrt(1), util-linux 2.43.devel |
| Linux, BusyBox `taskset`, `chrt` | yes; hex mask, `-c` list only when `FEATURE_TASKSET_CPULIST` is built | yes; `-r -f -o -b -i` and `-m`, `-p`; no deadline, ext or reset-on-fork options | BusyBox util-linux/taskset.c, chrt.c usage text |
| Linux, musl libc | yes | the libc wrapper returns `ENOSYS`; use the raw system call | util-linux chrt.c; the lab probe uses `syscall(2)` |
| macOS | no API | no `sched_setscheduler`; `pthread_setschedparam` only, range 15 to 47 | lab (probe measured on macOS 27.3 arm64); macOS SDK 27.2 `sched.h` |
| macOS, `THREAD_AFFINITY_POLICY` | hint only; `KERN_NOT_SUPPORTED` on Apple silicon | n/a | lab measurement; xnu thread_policy.c |
| FreeBSD | `cpuset(1)` | `rtprio(1)`, `idprio(1)` | FreeBSD manual pages |
| POSIX.1-2024 | none specified | `SCHED_FIFO`, `SCHED_RR`, `SCHED_OTHER`, and the optional `SCHED_SPORADIC`; privileges implementation-defined | XSH 2.8.4, `sched_setscheduler` |
| GNU coreutils `nproc` | follows the mask, OpenMP variables, cgroup v2 quota (9.8) | n/a | gnulib nproc.c, coreutils NEWS |
| uutils `nproc` | follows the mask, OpenMP variables, quota | n/a | uutils nproc.rs |
| BusyBox `nproc` | follows the mask; no OpenMP handling | n/a | BusyBox coreutils/nproc.c; lab test "nproc follows the affinity mask" |

The shells are not what varies here, because the mask and policy live in the kernel and `fork` copies them.
The row for each shell below is what the lab asserts through `run_lab_c` on a Linux host (the matrix run decides; none of the Linux assertions could be executed on the author's macOS machine, see Worked example).

| Shell | Children inherit the shell's mask and policy | `sh -c 'cmd1; cmd2'` forks or execs the last command (matters when `$$` is the target) |
|---|---|---|
| POSIX sh (the standard says nothing on affinity) | n/a | n/a |
| bash (macOS 3.2, current) | yes, kernel semantics (sched_setaffinity(2)) | execs the last command in 5.1 and later; forks in 4.4 and earlier (matrix) |
| zsh, native and `--emulate sh` | yes | execs (matrix) |
| dash | yes | forks (matrix) |
| ksh93, mksh | yes | ksh93 execs, mksh forks (matrix) |
| yash, posh | yes | yash execs, posh forks (matrix) |
| BusyBox ash | yes | execs (matrix) |

Every "yes" in the middle column is one lab test, "children of the shell under test inherit its affinity through fork and exec", and the last column repeats facts already confirmed in the shell matrix.
No Linux run of that test has been captured for this note, so the "yes" cells rest on the kernel rule that `fork(2)` copies the mask and `execve(2)` preserves it (sched_setaffinity(2), NOTES), not on a measurement.
On macOS the same test asserts the opposite: the probe reports `allowed=n/a` in every context because no affinity exists to inherit.

## Worked example

The lab is [lab](../labs/20-cpu-affinity-and-chrt/).
It contains `affinity_probe.c` (a C probe that does what `taskset` and `chrt` do through the raw system calls), `cpu_probe.sh` (converts between the `--cpu-list` notation and hex masks in POSIX shell and `awk`), and `cpu_affinity.bats` (16 tests).

The pure-shell converter is the part every shell and every `awk` runs (simplified excerpt of `cpu_probe.sh`):

```sh
list2mask() {
  ${AWK} -v list="$1" '
    BEGIN {
      n = split(list, tok, ",")
      # ... each token is N, A-B or A-B:STRIDE; set bit[i] for every CPU named ...
      digits = int(max / 4) + 1
      for (d = digits - 1; d >= 0; d--) {
        v = 0
        for (k = 0; k < 4; k++)
          if (bit[4 * d + k] == 1) v += (k == 0 ? 1 : (k == 1 ? 2 : (k == 2 ? 4 : 8)))
        out = out substr("0123456789abcdef", v + 1, 1)
      }
      print out
    }'
}
```

The inheritance test pins the shell under test itself and measures five kinds of child (verbatim from `cpu_affinity.bats`):

```sh
run_lab_c '"$1" set-affinity $$ first >/dev/null
  "$1" show
  ( "$1" show )
  x=$("$1" show); echo "$x"
  "$1" show | cat
  "$1" show & wait' sh "$PROBE"
```

Output captured on the author's machine (macOS 27.3, Apple silicon, `LAB_SHELL=sh` which is bash 3.2.57, 2026-11-29, one run):

```text
$ affinity_probe show
allowed=n/a online=12 list=n/a cpu=n/a policy=other prio=31 nice=5
$ affinity_probe prio-range
range: fifo=15/47 rr=15/47 other=15/47
$ affinity_probe darwin-affinity
thread_policy_set(THREAD_AFFINITY_POLICY)=46 KERN_NOT_SUPPORTED
$ cpu_probe.sh list2mask 0-2,6      -> 47
$ cpu_probe.sh list2mask 0-10:2     -> 555
$ cpu_probe.sh list2mask 0-31:2     -> 55555555
$ cpu_probe.sh list2mask 0-3,7      -> 8f
$ cpu_probe.sh mask2list 0x32       -> 1,4-5
$ cpu_probe.sh mask2list 00000003   -> 0-1
$ cpu_probe.sh list2mask 1023       -> a 256-digit mask (top digit 8, the rest 0)
1..16
ok 1 list2mask reproduces the taskset(1) and BusyBox examples under every awk
...
ok 16 nproc follows the affinity mask, and OMP_NUM_THREADS overrides it except in BusyBox
```

All 16 tests passed on macOS.
Their Linux halves (affinity pinning, the thread-scope test, the policy tests and the `nproc` test) were not executed by the author: the brief for this note forbade containers and the host is macOS.
The Linux branch of the C file was type-checked against a stub header and the macOS branch was compiled and run; the lines below are therefore what the assertions require, not captured output.

Expected on a Linux host with at least two allowed CPUs, as a non-root user with `RLIMIT_RTPRIO` 0 (these lines are what the Linux assertions in `cpu_affinity.bats` require, not captured output, because no Linux run has been made for this note):

```text
$ affinity_probe set-affinity 0 first affinity_probe show
ok
allowed=1 online=N list=K cpu=K policy=other prio=0 nice=0      # K is the first CPU of the unpinned list
$ affinity_probe thread-scope
before=N main=1 early=N late=1
$ affinity_probe set-policy 0 fifo 1
errno=EPERM
$ affinity_probe idle-roundtrip
to_idle=ok to_other=EPERM nice_rlimit=0 euid=1000
$ affinity_probe prio-range
range: fifo=1/99 rr=1/99 other=0/0 batch=0/0 idle=0/0
$ affinity_probe set-affinity 0 first nproc
ok
1
```

The commands a reader types on a Linux host to see the same facts with the real tools (illustrative, outputs depend on the machine):

```sh
taskset -pc "$$"                  # current affinity list of this shell
taskset -c 2 sh -c 'nproc; grep Cpus_allowed_list /proc/self/status'
chrt -p "$$"                      # policy and priority of this shell
chrt -m                           # min and max priority per policy
taskset -apc 2-3 "$pid"           # every thread of $pid, not only the main one
```

## Pitfalls

> [!warning] A process pinned with `taskset -p` still runs its other threads everywhere
> Trigger: `taskset -pc 2 "$pid"` on a multithreaded service.
> Symptom: `ps -L -o tid,psr` shows threads on many CPUs; only the thread whose tid equals the pid moved.
> Fix: use `-a` (`taskset -apc 2 "$pid"`) and verify per thread, or set the mask before the threads exist (`taskset -c 2 cmd`, or `CPUAffinity=` in the unit), since a new thread copies its creator's mask.
> Source: sched_setaffinity(2) NOTES; taskset(1) `--all-tasks`; lab test "a pid-style affinity call reaches only the main thread".

> [!warning] A spinning real-time thread starves everything pinned beside it
> Trigger: `chrt -f 50 ./busyloop` pinned to the same CPU as a fair-class daemon, or an RT thread that polls without ever blocking.
> Symptom: the daemon on that CPU makes progress only in the fair server's slice (about 5% with the default 50 ms per 1000 ms), `ssh` logins hang if their threads are pinned there, and `top` shows the RT thread at 100%.
> Fix: give RT threads a CPU of their own, set `RLIMIT_RTTIME` so a runaway gets `SIGXCPU`, keep an emergency shell on a different CPU, and keep application priorities clear of the kernel's own real-time threads, since the migration thread is a real-time process and starving it destabilises the system (docs.kernel.org `sched-rt-group`, section 0).
> Source: sched(7), "Limiting the CPU usage of real-time and deadline processes"; kernel/sched/deadline.c.

> [!warning] Priority inversion turns a high priority into a reset
> Trigger: a high-priority real-time thread blocks on a lock held by a low-priority thread, while medium-priority threads run.
> Symptom: the high-priority thread misses its deadline although the CPU is busy with lower-priority work; on Mars Pathfinder in 1997 a scheduler task found the high-priority `bc_dist` task unfinished at a hard deadline and reset the computer.
> Fix: use priority-inheritance mutexes (`PTHREAD_PRIO_INHERIT`, POSIX.1-2024 XSH 2.8.4) for any lock a real-time thread can wait on; the Pathfinder team enabled the priority-inheritance option on the semaphores of the `select()` mechanism and the resets stopped.
> Source: Glenn Reeves, "What really happened on Mars?" (email, 1997-12-15), the software lead's account.

> [!warning] A pinned process silently loses its pin
> Trigger: CPU hot-unplug, a cpuset or cgroup v2 `cpuset.cpus` change, or `echo 0 > /sys/devices/system/cpu/cpuN/online` on the pinned CPU.
> Symptom: latency returns after a maintenance event with no error anywhere; `dmesg` has `process 4242 (worker) no longer affine to cpu5`.
> Fix: re-apply the mask from a supervisor after any topology or cpuset change, alert on that `dmesg` line, and prefer cpuset partitions for stable placement.
> Source: kernel/sched/core.c, `select_fallback_rq`; cpuset(7) on cpuset overriding affinity.

> [!warning] `taskset` exiting 0 does not mean the thread moved
> Trigger: `taskset -p 1 82` on a kernel thread, or on any thread that is sleeping.
> Symptom: status 0 but `ps -o psr` unchanged; for per-CPU kernel threads the call fails with `Invalid argument` and status 1.
> Fix: read the mask back and sample `/proc/PID/stat` field 39 over time; treat the mask as a constraint, not a placement.
> Source: taskset(1), EXIT STATUS (the `kswapd0` and `ksoftirqd/0` examples).

> [!warning] `nproc` lies about hardware on purpose
> Trigger: `make -j"$(nproc)"` or a thread-pool sizer in a pinned shell, a CPU-limited container, or with `OMP_NUM_THREADS` set in the environment.
> Symptom: a build runs with one job after an unrelated `taskset`, or runs with the OpenMP value regardless of the mask: with the mask pinned to one CPU, GNU `nproc` prints 1 and `OMP_NUM_THREADS=3 nproc` prints 3.
> Fix: use `nproc --all` when you mean installed CPUs, and set `OMP_NUM_THREADS` deliberately or not at all.
> Source: gnulib lib/nproc.c (`num_processors`, `NPROC_CURRENT_OVERRIDABLE`); coreutils NEWS 9.8; lab test "nproc follows the affinity mask".

> [!warning] `nice` does nothing between two terminals when autogroup is on
> Trigger: `nice -n 19 ./job` in one terminal while a CPU-bound job runs in another, on a kernel with `CONFIG_SCHED_AUTOGROUP` and `/proc/sys/kernel/sched_autogroup_enabled` set to 1.
> Symptom: the niced job still gets half the CPU, because each session is its own task group and nice only ranks threads inside one group.
> Fix: write the nice value of the whole session with `echo 10 > /proc/self/autogroup`, use a cgroup `cpu.weight`, or run the jobs in one session.
> Source: sched(7), "The autogroup feature" and "The nice value and group scheduling".

> [!warning] `SCHED_IDLE` is a one-way door for an unprivileged process
> Trigger: `chrt -i 0 cmd`, then `chrt -o 0 -p PID` as the same non-root user with the default `RLIMIT_NICE` of 0.
> Symptom: `Operation not permitted` on the way back, and every child already inherited the idle policy.
> Fix: switch back only from a privileged context, or use `nice` or `SCHED_BATCH` for deprioritising work you may want to restore, or raise the soft `RLIMIT_NICE` to 20 before the switch.
> Source: sched(7), "Privileges and resource limits"; kernel/sched/syscalls.c (`user_check_sched_setscheduler`); lab test "an unprivileged switch to SCHED_IDLE".

> [!warning] 1024 CPUs is a library limit, not a kernel limit
> Trigger: a program using a plain `cpu_set_t` on a machine whose kernel mask is larger than 1024 bits.
> Symptom: `sched_getaffinity` fails with `EINVAL` and the program concludes it has no CPUs.
> Fix: allocate with `CPU_ALLOC`, probe with doubling sizes, and iterate only up to `CPU_COUNT_S`.
> Source: sched_setaffinity(2), "Handling systems with large CPU affinity masks"; the lab probe's `get_set`.

> [!warning] `chrt` fails in containers and libc wrappers
> Trigger: `chrt -f 10 cmd` as root inside a container without `CAP_SYS_NICE`, or a static musl binary calling `sched_setscheduler`.
> Symptom: `Operation not permitted`, or `ENOSYS` from the musl wrapper.
> Fix: grant the capability or `RLIMIT_RTPRIO` deliberately (`--cap-add SYS_NICE` or `LimitRTPRIO=` in the unit), and call the system call directly when you must support musl.
> Docker's default seccomp profile does not cause the refusal: it allows `sched_setaffinity`, `sched_setattr`, `sched_setparam` and `sched_setscheduler` unconditionally, so the failure is the capability or the limit.
> Source: util-linux chrt.c comment on musl; sched(7), "Privileges and resource limits"; moby `profiles/seccomp/default.json` (as of 2026-11).

## Security and robustness

- `CAP_SYS_NICE` is the single capability that gates changing another user's nice, raising priority, setting real-time and deadline policies, and changing the affinity of another user's process (sched_setaffinity(2), ERRORS; kernel `user_check_sched_setscheduler` and `sched_setaffinity`).
  Granting `RLIMIT_RTPRIO` to a user hands them the ability to freeze a CPU for everyone pinned there, so pair it with `RLIMIT_RTTIME`.
- Because `fork` copies policy and priority, a real-time launcher that is compromised mints real-time children; set reset-on-fork (`chrt -R`, `CPUSchedulingResetOnFork=true`) on supervisors and on anything that spawns untrusted work.
- A pin is a hint to the scheduler, not a security boundary: any process of the same `euid` can change the mask of its sibling, and a cpuset can override a pin; use cgroups and cpuset partitions when the placement must be enforced.
- Scripts that tune scheduling should be idempotent and self-verifying: read the current state, apply, read back, compare, and exit non-zero on mismatch, with the original state saved so a `trap` can restore it.
  Bound every long-running `chrt` child with `timeout` and an `RLIMIT_RTTIME`, because a hung real-time child is an outage, not a slow job.
- Never parse `taskset -p` output with a hard-coded format when the same data is available as `Cpus_allowed_list` in `/proc/PID/status`; compare parsed sets, not strings, because util-linux and the kernel format lists differently.
- `pidof` may return several PIDs and the PID may exit between lookup and use; target a stable unit (`systemctl show -p MainPID`) or a pidfd-aware tool, and treat `ESRCH` as a normal outcome.

## The principal's view

The decision is whether the problem is placement, priority, or isolation, because each has a different tool and a different failure mode.
Placement (`taskset`, `CPUAffinity=`) is cheap and reversible and is right for cache and NUMA locality on a box you control; its cost is that a pinned thread cannot be load-balanced away from a busy neighbour, and a single noisy pinned neighbour is invisible to the global load average.
Priority (`chrt`, `nice`) fixes ordering among runnable tasks and is right for a bounded real-time thread with a measured worst-case run time; its cost is that it converts a latency problem into a starvation problem for everyone else on that CPU, so it needs `RLIMIT_RTTIME`, a CPU to itself, and priority-inheritance locks.
Isolation (cpuset partitions, `isolcpus`, IRQ affinity, `nohz_full`) is the only thing that removes interference rather than reordering it, and it belongs to the next note ([[isolcpus-and-IRQ-Affinity]]).

Use a different tool when:
- the limit is a budget, not a placement: use cgroup `cpu.max` and `cpu.weight`, not nice or masks, remembering that `cpu.max` throttles only fair-class tasks and tasks of a BPF scheduler, never `SCHED_FIFO` or `SCHED_RR` (cgroup v2 admin guide, `cpu.max`);
- the workload is portable across macOS and Linux: use QoS classes and `pthread` priorities, and treat affinity as a Linux optimisation behind a feature test;
- the requirement is a hard deadline: use `SCHED_DEADLINE` with admission control, or an RTOS-grade kernel configuration (`CONFIG_PREEMPT_RT`, mainline since 6.12, sched(7)), and measure with `cyclictest`-style tools rather than asserting;
- the problem is "one thread is slow": profile first ([[perf-from-the-Shell]]) because pinning an unprofiled hot thread usually moves the problem.

A staff-level default is: no application pins itself; the operator pins through the unit file, the platform team owns the set of isolated CPUs, and any real-time thread has a documented worst-case execution time, a CPU budget, and a runbook step that proves its policy and mask after every deploy ([[Runbooks-as-Tested-Scripts]]).

## Interview questions

> [!question] L5: What does `taskset -pc 2 1234` change on a process with 40 threads, and how do you change all of them?
>
> > [!success]- Answer
> > It calls `sched_setaffinity` with pid 1234, which is the tid of the main thread, so only that thread's mask changes.
> > The other 39 threads keep their mask because affinity is per thread.
> > Use `taskset -apc 2 1234`, which walks `/proc/1234/task` and sets every tid, or set the mask before the threads are created because a new thread copies its creator's mask.
> >
> > Follow-up: Does a thread created after the call inherit the new mask?

> [!question] L5: What is the difference between `nice -n 10 cmd` and `chrt -f 10 cmd`?
>
> > [!success]- Answer
> > `nice` biases the fair class weight for `SCHED_OTHER` and `SCHED_BATCH`; the thread still shares the CPU and can be preempted by anything real-time.
> > `chrt -f 10` moves the thread to the real-time class, where it preempts every fair thread, runs without a time slice, and can starve them.
> > The first needs no privilege to lower priority, the second needs `CAP_SYS_NICE` or a non-zero `RLIMIT_RTPRIO`.
> >
> > Follow-up: What stops a `chrt -f` busy loop from freezing the machine on a current kernel?

> [!question] L6: Predict the output on an 8-CPU Linux host with GNU coreutils 9.8 or later and no cgroup CPU quota.
>
> ```sh
> taskset -c 2 sh -c 'nproc; OMP_NUM_THREADS=4 nproc; nproc --all'
> ```
>
> > [!success]- Answer
> > It prints `1`, then `4`, then `8`.
> > `nproc` counts the bits of the affinity mask, which is one CPU; `OMP_NUM_THREADS` overrides the mask-derived value and returns 4 without consulting the mask; `--all` ignores affinity, quota and the OpenMP variables and reports installed CPUs.
> > BusyBox `nproc` would print `1`, `1`, `8` because it has no OpenMP handling.
> >
> > Follow-up: What changes if the shell runs in a cgroup with `cpu.max` of `200000 100000`?

> [!question] L6: Debug this script, which is meant to pin a worker to CPU 3 and give it real-time priority.
>
> ```sh
> pid=$(pidof worker)
> taskset -pc 3 $pid
> chrt -f -p 80 $pid
> ```
>
> > [!success]- Answer
> > `pidof` can print several PIDs, and the unquoted expansion then breaks the fixed argument layout of both tools.
> > Neither command uses `-a`, so only the main thread is affected.
> > `chrt -f -p 80` makes the main thread real-time with no `RLIMIT_RTTIME` and no CPU of its own, and nothing reads the result back or checks `$?`.
> > A correct version targets a stable PID, uses `taskset -apc` and `chrt -a -f -p`, verifies with `Cpus_allowed_list` and `chrt -p`, and picks a moderate priority and a CPU the worker owns.
> >
> > Follow-up: How would you make this survive a service restart?

> [!question] L6: `taskset -p 1 PID` printed the new mask and exited 0, yet `ps -o psr` shows the old CPU. Is that a bug?
>
> > [!success]- Answer
> > No.
> > Success means the system call accepted the mask, which guarantees the thread will not run outside it, not that it already moved: migration happens through the stopper thread or at the next wakeup.
> > `taskset(1)` documents this with the `kswapd0` example.
> > Check the mask with `Cpus_allowed_list` and sample `/proc/PID/stat` field 39 over time.
> >
> > Follow-up: Which `taskset` failure shows that a thread can never be pinned?

> [!question] L6: Why can `chrt -f 10 ./app` fail with `Operation not permitted` for a user whose `/etc/security/limits.conf` grants `rtprio 50`, and what are three causes?
>
> > [!success]- Answer
> > `pam_limits` applies `limits.conf` to a user login session, and the page says the settings are "per login" and last only for the session (limits.conf(5), pam_limits(8)), so a process that did not start from such a session, such as a service, never received it; check `ulimit -r` in the failing context (`RLIMIT_RTPRIO`) and give a service `LimitRTPRIO=` (systemd.exec(5)).
> > A container or unit lacks `CAP_SYS_NICE` and has `RLIMIT_RTPRIO` 0.
> > A kernel built with `CONFIG_RT_GROUP_SCHED` gives new cgroups zero real-time runtime, which makes real-time requests fail until a runtime is assigned.
> >
> > Follow-up: Why does `chrt -o 0 -p PID` fail after the same user ran `chrt -i 0`?

> [!question] L7+: A latency-critical thread pinned to CPU 5 at `SCHED_FIFO` 80 still shows a p99.9 ten times its p50, so what do you check and why is affinity plus priority not enough?
>
> > [!success]- Answer
> > Affinity only keeps your thread on CPU 5; it does not keep anything else off CPU 5.
> > Check the other runnable tasks and per-CPU kernel threads on CPU 5, device IRQs and softirqs routed to CPU 5 (`/proc/interrupts`, `smp_affinity`), timer ticks and RCU callbacks, and the sibling hyperthread of CPU 5, none of which a thread priority controls.
> > Then check for priority inversion on locks and for page faults or `mlock` gaps, since the real-time policy does not fix paging.
> > The structural fix is isolation: a cpuset partition or `isolcpus`, IRQ affinity away from the CPU, and `nohz_full`, covered in [[isolcpus-and-IRQ-Affinity]].
> >
> > Follow-up: How do you prove the interference source before changing anything?

> [!question] L7+: Why did real-time throttling change between 6.12 and 7.2, and what must a runbook say about it?
>
> > [!success]- Answer
> > Up to v7.1 the sysctl `sched_rt_runtime_us` defaulted to 950000 of 1000000, reserving 5% for non-real-time work.
> > A per-CPU fair server (50 ms per 1000 ms, present at v6.12) provides that guarantee, and the commit that removed the default bandwidth control says it is no longer needed unless `RT_GROUP_SCHED`; at v7.2 the sysctl default is 1000000, and the commit that changed it says the sysctl "now only defines the total bw that is allowed to deadline entities", since FIFO and RR tasks are already throttled by the fair and ext servers.
> > A runbook should record the kernel version, read `/proc/sys/kernel/sched_rt_runtime_us` and the fair server parameters instead of assuming 5%, and state that the guarantee is per CPU.
> >
> > Follow-up: What happens to fair tasks pinned to the CPU that a `SCHED_FIFO` spinner occupies?

> [!question] L7+: Design a rollout that moves a trading-style process onto dedicated CPUs without a restart and with a rollback.
>
> > [!success]- Answer
> > Use the unit file as the source of truth (`CPUAffinity=`, `CPUSchedulingPolicy=`, `CPUSchedulingResetOnFork=`) so a restart reproduces it, and apply the live change for the current process through a script that records each thread's mask and policy first.
> > Apply with `taskset -a` and `chrt -a`, read every thread back, compare against the intended set, and exit non-zero on any difference.
> > Alert on the kernel's `no longer affine` line and on `Cpus_allowed_list` drift; the rollback is the saved state, restored by the same script.
> > Gate the real-time step behind a measured worst-case run time and `RLIMIT_RTTIME`, and keep an emergency shell on a non-isolated CPU.
> >
> > Follow-up: Which part of this plan is wrong if the process is containerised with a cpuset limit?

## Related

Prerequisites: [[macOS-Diagnostics]]

Next: [[isolcpus-and-IRQ-Affinity]]

See also: [[top-and-Load-Average]], [[ps-and-Process-States]], [[perf-from-the-Shell]], [[vmstat-iostat-and-mpstat]], [[Sixty-Second-Linux-Analysis]], [[Runbooks-as-Tested-Scripts]], [[Resource-Limits-and-ulimit]], [[Processes-fork-exec-and-wait]], [[The-proc-Filesystem]], [[Signals-Dispositions-Masks-and-Delivery]]

Across the vault: [[Linux Thread Pinning and Core Affinity]], [[Chapter_96_Threading_Discipline]].

## Further reading

- `sched_setaffinity(2)` (man7.org): the authoritative statement of per-thread masks, inheritance, the 1024-CPU glibc limit and the cpuset interaction.
- `sched(7)` (man7.org): every policy, the permission and resource-limit rules, reset-on-fork and the real-time runaway section.
- `sched_setscheduler(2)` (man7.org): the Linux return-value deviation from POSIX and the per-thread note.
- POSIX.1-2024 XSH 2.8.4 Process Scheduling and `sched_setscheduler` (pubs.opengroup.org): what is portable, and what is deliberately implementation-defined.
- Linux kernel `kernel/sched/syscalls.c` and `kernel/sched/core.c`: the exact permission checks, `__set_cpus_allowed_ptr_locked`, and `select_fallback_rq`.
- docs.kernel.org `sched-rt-group` and `sched-eevdf`: real-time bandwidth and the fair class, read together with the v6.12 to v7.2 source history above.
- util-linux `schedutils/chrt.c` and `taskset.c`: the shortest correct usage of the system calls, including the musl workaround.
- cgroup v2 admin guide, cpuset controller: `cpuset.cpus.effective` and partitions, the mechanism that overrides your pin.
- Glenn Reeves, "What really happened on Mars?" (1997-12-15): the primary account of a priority-inversion outage and its one-flag fix.
- macOS `taskpolicy(8)` and XNU `osfmk/mach/thread_policy.h`: what Apple provides instead of affinity.
