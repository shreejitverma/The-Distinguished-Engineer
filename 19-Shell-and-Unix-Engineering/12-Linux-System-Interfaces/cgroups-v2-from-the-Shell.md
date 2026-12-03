---
type: concept
track: [sde, distinguished, low-latency, cloud-ai]
level:
status: solid
last_reviewed:
sources:
  - "https://raw.githubusercontent.com/torvalds/linux/master/Documentation/admin-guide/cgroup-v2.rst"
  - "https://raw.githubusercontent.com/torvalds/linux/master/Documentation/accounting/psi.rst"
  - "https://raw.githubusercontent.com/torvalds/linux/master/Documentation/scheduler/sched-bwc.rst"
  - "https://raw.githubusercontent.com/torvalds/linux/master/kernel/cgroup/cgroup.c"
  - "https://raw.githubusercontent.com/torvalds/linux/master/kernel/cgroup/cgroup-v1.c"
  - "https://raw.githubusercontent.com/torvalds/linux/master/kernel/cgroup/pids.c"
  - "https://raw.githubusercontent.com/torvalds/linux/master/kernel/sched/core.c"
  - "https://raw.githubusercontent.com/torvalds/linux/master/kernel/sched/sched.h"
  - "https://raw.githubusercontent.com/torvalds/linux/master/mm/memcontrol.c"
  - "https://raw.githubusercontent.com/torvalds/linux/master/lib/kstrtox.c"
  - "https://raw.githubusercontent.com/torvalds/linux/master/fs/kernfs/dir.c"
  - "https://man7.org/linux/man-pages/man7/cgroups.7.html"
  - "https://man7.org/linux/man-pages/man7/cgroup_namespaces.7.html"
  - "https://raw.githubusercontent.com/systemd/systemd/main/docs/CGROUP_DELEGATION.md"
  - "https://www.freedesktop.org/software/systemd/man/latest/systemd.resource-control.html"
  - "https://www.freedesktop.org/software/systemd/man/latest/systemd-run.html"
  - "https://www.freedesktop.org/software/systemd/man/latest/systemctl.html"
  - "https://pubs.opengroup.org/onlinepubs/9799919799/utilities/V3_chap02.html"
  - "https://services.nvd.nist.gov/rest/json/cves/2.0?cveId=CVE-2022-0492"
  - "https://raw.githubusercontent.com/torvalds/linux/master/kernel/cgroup/cpuset.c"
  - "https://raw.githubusercontent.com/torvalds/linux/master/kernel/events/core.c"
  - "https://raw.githubusercontent.com/inotify-tools/inotify-tools/master/README.md"
  - "https://raw.githubusercontent.com/uutils/coreutils/main/src/uu/sleep/locales/en-US.ftl"
---

# cgroups v2 from the Shell

> [!summary] Claim
> A cgroup v2 hierarchy is one directory tree in which `mkdir` creates a resource domain, a single-PID write to `cgroup.procs` moves a process into it, and a handful of plain-text files per directory set, meter and signal its limits, so a shell script can supervise a workload with no library as long as it respects the kernel's three structural rules (single hierarchy, top-down controller enablement, no processes in inner nodes).

## TL;DR

- Mechanism: `mount -t cgroup2` exposes one tree (magic `0x63677270`); `mkdir` makes a cgroup, `echo PID > cgroup.procs` migrates a process, `echo +memory > cgroup.subtree_control` hands a resource to the children, and `memory.max`, `cpu.max`, `pids.max`, `io.max` and `cgroup.kill` act on the subtree.
- Rule: a non-root cgroup either holds processes or enables domain controllers for children, never both, so build `parent/` (controllers, no processes) over `leaf/` (processes) and put the processes in the leaf before you count on any limit.
- Trap: the files are parsed by the kernel, not by your shell: `echo 010 > cgroup.procs` moves PID 8 (base 0), `echo 1 2 > cgroup.procs` is `EINVAL` (one process per write), `echo 0` means "the writer itself", and an external `/bin/echo 0` names the short-lived child instead of your shell.
- Portability: Linux only (there is no cgroup filesystem on macOS or BSD), v2 is the only mode systemd supports as of 2026-11 (v1 and hybrid support was removed in systemd v258), and from a shell the only moving part is word splitting (native zsh does not split unquoted expansions).
- When not to use it: for anything that outlives one script or needs another tool to agree on ownership, ask the owner (systemd with `Delegate=`, or the container runtime) instead of writing to the tree, and for anything needing atomic multi-file transactions or event waiting at scale, write the supervisor in a language with `inotify`, `poll(2)` and `clone3(2)`.

## Mental model

```mermaid
flowchart LR
  root["root cgroup /sys/fs/cgroup<br/>cgroup.controllers: cpu io memory pids<br/>may hold processes"]
  parent["parent cgroup job.slice<br/>cgroup.subtree_control: memory pids<br/>must hold no processes"]
  leaf["leaf cgroup worker<br/>memory.max, memory.high, pids.max, cpu.max<br/>cgroup.procs: 4242"]
  sh["shell script<br/>echo PID > cgroup.procs"]
  root -->|"+memory +pids in subtree_control"| parent
  parent -->|"mkdir worker, controllers appear"| leaf
  sh -->|"one write(2), one PID, base 0"| leaf
  leaf -->|"memory.events, cgroup.events, memory.pressure"| sh
```

Resources flow down the tree: the root decides which controllers its children may use (`cgroup.subtree_control`), each child sees exactly that set in its own `cgroup.controllers`, and a child can only pass on a subset.
Processes live in the leaves, because a controller needs to compare siblings and cannot weigh a process against a cgroup.
The shell sits outside as the writer: one write migrates one process, the limit files bound the subtree beneath the directory they live in, and the event files flow back (a counter in `memory.events`, a `populated` flip in `cgroup.events`, or a stall percentage in `memory.pressure`) so the shell can react.

## How it works

### The filesystem and its identity

cgroup v2 is a pseudo filesystem of type `cgroup2` built on kernfs; mounting it needs no controller list because all controllers that are not bound to a v1 hierarchy attach automatically (Documentation/admin-guide/cgroup-v2.rst, "Mounting").
The filesystem magic is `0x63677270`, the ASCII letters `cgrp` (same section).
A controller used by a v1 hierarchy is not available in v2 and vice versa; moving one between hierarchies needs it to be unreferenced and can take time because per-cgroup state is destroyed asynchronously (same section).
The kernel boot parameter `cgroup_no_v1=` keeps selected v1 controllers from being claimed so they appear in v2 (same section, and cgroups(7), "Cgroups v2 unified hierarchy").
Source: `cgroup2_fs_type` and `CGROUP2_SUPER_MAGIC` in kernel/cgroup/cgroup.c.

The mount options this kernel line knows are listed by a file, not by guesswork: `/sys/kernel/cgroup/features` (kernel master prints `nsdelegate`, `favordynmods`, `memory_localevents`, `memory_recursiveprot`, `memory_hugetlb_accounting`, `pids_localevents`) (linux master kernel/cgroup/cgroup.c, `features_show`; the same six names were read from the file in the shell matrix's Debian image on a Linux 7.2 kernel, as of 2026-11).
`/sys/kernel/cgroup/delegate` lists the files whose ownership a delegater must hand to a delegatee (since Linux 4.15, cgroups(7), "/sys/kernel/cgroup files"; master builds it from the core and controller file tables in `delegate_show`).

Detecting the layout from a shell, in order of reliability:

```sh
# 1. the mount table names the filesystem type; field 3 is "cgroup2" for v2
awk '$3 == "cgroup2" { print $2 }' /proc/self/mounts
# 2. the membership file: a lone "0::/path" line means a pure v2 host, extra "N:controllers:path" lines mean v1 or hybrid
cat /proc/self/cgroup
# 3. controllers this cgroup may enable
cat /sys/fs/cgroup/cgroup.controllers
```

`/proc/cgroups` is "meaningless for v2" (Documentation/admin-guide/cgroup-v2.rst, "Deprecated v1 Core Features"): its hierarchy column is `0` for a controller on the unified hierarchy, so use `cgroup.controllers` instead (cgroups(7), "/proc files").
`stat -f -c %T /sys/fs/cgroup` is a GNU coreutils idiom that prints a filesystem type name, `cgroup2fs` for this magic (measured in the shell matrix's Debian image with GNU coreutils 9.7 on a Linux 7.2 kernel, as of 2026-11), and the same command fails on macOS (measured here: `stat: %T: stat: No such file or directory`).
The lab's `live` mode uses the mount table because it needs no GNU extension (the portability section covers the rest).

### Membership: `/proc/PID/cgroup`

A process is in exactly one cgroup of the v2 tree; all threads of a process share it unless thread mode is on (Documentation/admin-guide/cgroup-v2.rst, "What is cgroup?").
`/proc/PID/cgroup` has one line per hierarchy in the form `hierarchy-ID:controller-list:path`; the v2 line is always `0::/path`, with an empty controller field (cgroups(7), "/proc files").
The path is relative to the mount point and virtualized by the reader's cgroup namespace (see "Namespaces" below).
A zombie keeps its cgroup until reaped, and if the cgroup was removed the line gains the suffix ` (deleted)` (linux master kernel/cgroup/cgroup.c, `proc_cgroup_show`).
A path can contain colons, so split on the first two colons only: the lab's `self-path` takes everything after `0::`.

`mkdir` refuses a name containing a newline, with a comment giving the reason: it would make `/proc/<pid>/cgroup` unparsable (linux master kernel/cgroup/cgroup.c, `cgroup_mkdir`).

### Creating and destroying cgroups

`mkdir NAME` inside a cgroup creates a child, `rmdir NAME` removes it (Documentation/admin-guide/cgroup-v2.rst, "Processes").
`rmdir` fails with `EBUSY` while the cgroup has a userspace-visible task or an online child (linux master kernel/cgroup/cgroup.c, `cgroup_destroy_locked`); a cgroup associated only with zombies counts as empty (cgroup-v2.rst, "Processes").
After `rmdir` the cgroup is dying, not gone: `cgroup.stat` reports `nr_dying_descendants`, a process cannot enter a dying cgroup, a dying cgroup cannot be revived, and it can keep consuming resources up to the limits active at deletion (cgroup-v2.rst, "Core Interface Files").
`cgroup.max.depth` and `cgroup.max.descendants` (default `max`) cap the nesting and the count under a cgroup; creation past the cap fails with `EAGAIN` (cgroups(7), "Limiting the number of descendant cgroups"; `cgroup_mkdir` returns `-EAGAIN` when `cgroup_check_hierarchy_limits` fails).
Both limits are checked up the whole ancestor chain, so a delegater bounds a delegatee by setting them on the delegated root.

Name collisions are your problem: interface files and child cgroups share one directory, core files start with `cgroup.`, each controller's files start with `NAME.`, and "cgroup doesn't do anything to prevent name collisions" (cgroup-v2.rst, "Avoid Name Collisions").
systemd escapes a name that could collide by prefixing an underscore (systemd CGROUP_DELEGATION.md, "Some Dos").
The lab's `reserved-name` mode checks a name against the prefixes the kernel documentation names.

### Moving a process: the `cgroup.procs` write path

The write is a full parse-and-check path; knowing it explains most error messages.

1. `cgroup_procs_write` calls `__cgroup_procs_write(of, buf, true)`; `cgroup_threads_write` is the same with `threadgroup` false (linux master kernel/cgroup/cgroup.c).
2. `cgroup_procs_write_start` runs `kstrtoint(strstrip(buf), 0, &pid)`; a parse error or a negative value is `EINVAL`.
   Base 0 means a leading `0x` followed by a hex digit is hexadecimal, any other leading `0` is octal, otherwise decimal (linux master lib/kstrtox.c, `_parse_integer_fixup_radix`).
   `strstrip` first removes leading and trailing whitespace, so `echo`'s newline or extra blanks around the number are harmless; after that, one trailing newline is accepted and anything else after the digits is `EINVAL` (`_kstrtoull`).
   An out-of-range value makes `kstrtoint` return `ERANGE`, but `cgroup_procs_write_start` maps every parse failure to `EINVAL`, so that is what the writer sees.
   A single leading `+` is accepted (`kstrtoull`) and a leading `-` is consumed by `kstrtoll`, so `-0` parses as 0 while `-5` is later rejected as negative.
3. If the parsed PID is 0 the target is `current`, the writing task; otherwise it is `find_task_by_vpid`, with `ESRCH` if it does not exist in the writer's PID namespace.
   For `cgroup.procs` the target becomes the thread group leader.
4. Tasks with `PF_NO_SETAFFINITY` (set on many kernel threads, for example per-CPU workers) or `no_cgroup_migration` are refused with `EINVAL`; the check is on those flags, not on being a kernel thread as such (`cgroup_procs_write_start`).
5. `cgroup_attach_permissions` checks, using the credentials of the open file (the code comment says this protects against inherited-fd attacks), `cgroup_procs_write_permission`, `cgroup_migrate_vet_dst`, and a thread-domain check:
   - write permission on the destination's `cgroup.procs`, which the VFS checks when the file is opened for writing, and on the `cgroup.procs` of the nearest common ancestor of source and destination, which `cgroup_procs_write_permission` checks through `cgroup_may_write` at write time (`EACCES` otherwise);
   - if the mount has `nsdelegate`, both cgroups must be inside the writer's cgroup namespace root, else `ENOENT`;
   - the destination must be a valid domain, else `EOPNOTSUPP`, and unless it is (or can become) a thread root or is threaded, a non-empty `subtree_control` on it makes the move `EBUSY` (the no-internal-process rule at migration time);
   - a per-thread move across resource domains is `EOPNOTSUPP`.
6. `cgroup_attach_task` migrates.

Consequences for a shell:

- The PID is parsed by the kernel, not the shell: `echo 010` is PID 8, `echo 08` is `EINVAL`, `echo 0x1f` is PID 31.
  The lab's `pid-parse` mode models exactly this parse; for an out-of-range value it prints `kstrtoint`'s own `ERANGE`, which the real write reports as `EINVAL`.
- One process per `write(2)` (cgroup-v2.rst, "Processes"): `echo 100 200 > cgroup.procs` is `EINVAL`, so loop.
- `echo 0 > cgroup.procs` moves the process doing the write.
  With a shell builtin `echo` that is the shell itself; with `/bin/echo` it is the short-lived child, which exits at once, so the shell stays where it was.
  The lab proves the building block: an external command is a child of the shell (its `PPID` equals the shell's `$$`) and has a different `$$`.
- `$$` inside `( ... )` or `$( ... )` is the parent shell's PID (POSIX.1-2024 XCU 2.5.2), so `( echo $$ > cgroup.procs )` migrates the parent, not the subshell.
- Memory the process already allocated stays charged to the old cgroup (cgroup-v2.rst, "Memory Ownership"), so migrating a hot process "to apply a limit" does not bound what it already holds.
  The documentation's guideline is to place a workload once at start-up and then change limits through interface files ("Organize Once and Control").
- A process can start in its target cgroup with no race: `clone3(2)` with `CLONE_INTO_CGROUP` (cgroups(7), "Cgroups v2 delegation"; `cgroup_css_set_fork` in kernel/cgroup/cgroup.c handles the flag).
  A shell cannot call `clone3`, so the shell idiom is `sh -c 'echo 0 > "$1/cgroup.procs" && shift && exec "$@"' sh LEAF CMD ARGS...`, which keeps the PID across `exec` (the process enters the cgroup before the payload runs, but its fork happened in the old cgroup, so the exec'd image's early allocations are charged to the new one while the shell's own were charged to the old one).

### Controllers, `cgroup.controllers` and `cgroup.subtree_control`

No controller is enabled by default (cgroup-v2.rst, "Enabling and Disabling").
`cgroup.controllers` (read-only) lists what this cgroup may enable, which equals the parent's `cgroup.subtree_control` (cgroups(7), "Cgroups v2 subtree control").
Writing `+name` or `-name` tokens to `cgroup.subtree_control` enables or disables a controller for the children; if any token fails, none applies, and the last mention of a controller wins (same section; `cgroup_subtree_control_write` parses all tokens first and applies them together).
Enabling a controller on a cgroup creates the controller's interface files in its children: controller files belong to the parent's decision, which is why the cgroup that is the root of a delegated tree must not be writable by the delegatee beyond the three delegatable files.

Failure modes, from `cgroup_subtree_control_write` and `cgroup_vet_subtree_control_enable` (linux master kernel/cgroup/cgroup.c):

| Write | Errno | Cause |
|-------|-------|-------|
| a token without `+` or `-`, or an unknown name | `EINVAL` | parse |
| `+name` when `name` is not in this cgroup's `cgroup.controllers` | `ENOENT` | parent did not enable it, or a v1 hierarchy owns it (a controller the kernel lacks or has disabled at boot matches no name, so it is `EINVAL`) |
| `-name` while a child has it enabled | `EBUSY` | top-down constraint |
| `+name` of a domain controller in a cgroup that has processes | `EBUSY` | no internal process constraint (threaded controllers alone are accepted while the cgroup can still become a thread root) |
| domain controller inside a threaded subtree | `EOPNOTSUPP` | thread mode |

The no-internal-process constraint: only domain cgroups without processes may enable domain controllers, which guarantees that a controller only ever compares siblings that are cgroups, never a process against a cgroup (cgroup-v2.rst, "No Internal Process Constraint").
The root cgroup is exempt (it holds kernel threads and anonymous consumption), and the constraint does not apply while `subtree_control` is empty.
The procedure the documentation gives for a populated cgroup: create children, move every process into them, then enable controllers.
The v1 rationale is in the same document: v1 let threads and child cgroups compete, and the cpu controller mapped nice levels to weights, io created a hidden leaf with `leaf_` knobs, and memory had no defined behavior ("Competition Between Inner Nodes and Threads").

### Thread mode

By default a process's threads share a cgroup.
Writing `threaded` to `cgroup.type` makes a cgroup join its parent's resource domain; it is one-way, and `cgroup.type` then reads `threaded`, a domain serving threads reads `domain threaded`, and a cgroup in a bad topology reads `domain invalid` (cgroup-v2.rst, "Threads").
Only threaded controllers work inside: `cpu`, `cpuset`, `perf_event`, `pids` on kernel master, each declared with `.threaded = true` (kernel/sched/core.c, kernel/cgroup/cpuset.c, kernel/events/core.c, kernel/cgroup/pids.c) and collected in `cgrp_dfl_threaded_ss_mask`; cgroups(7) lists only `cpu`, `perf_event` and `pids` "as at Linux 4.19", so check an older kernel before relying on a threaded `cpuset`.
In a threaded subtree `cgroup.procs` is not readable (`EOPNOTSUPP`), `cgroup.threads` is the way to list and move threads, and `cgroup.kill` is `EOPNOTSUPP`.
The cost: `cgroup.threads` writes must stay inside one resource domain, and systemd's note is that a threaded cgroup must sit two levels below the delegated unit cgroup because `.control` must be a normal domain (systemd CGROUP_DELEGATION.md, "Delegation").
The lab's `check-tree` mode exempts these four names from the no-internal-process check for that reason.

### Delegation and containment

A cgroup can be delegated in two ways (cgroup-v2.rst, "Model of Delegation"):

1. To a less privileged user by giving that user write access to the directory and to `cgroup.procs`, `cgroup.threads` and `cgroup.subtree_control`; the delegatee must not get write access to the controller files of the delegated directory, because those files decide what the parent gives to the delegated tree.
2. Automatically to a cgroup namespace when the mount has `nsdelegate`; the kernel then rejects writes to every file on a namespace root from inside the namespace except those listed in `/sys/kernel/cgroup/delegate` (cgroup-v2.rst, same section; cgroups(7) says such a write fails with `EPERM`).

Containment (cgroup-v2.rst, "Delegation Containment"): a process with a non-root euid can migrate a target only if it can write the destination's `cgroup.procs` and the `cgroup.procs` of the common ancestor of source and destination.
Consequence: moves inside the delegated tree work, moves in from or out to outside are `EACCES`, and "the unprivileged delegatee can't place the first process into the delegated subtree; instead, the delegater must place the first process" (cgroups(7), "Cgroup delegation containment rules").
Before Linux 4.11 an additional euid-matches-target rule applied in v2 (same section).
The lab's `common-ancestor` and `can-move` modes model this rule, using the kernel documentation's C0/C00/C01/C1/C10 example.

The cgroups(7) man page contains an internal inconsistency worth knowing: it says `nsdelegate` is "since Linux 4.15" in the mount-option list and "Starting with Linux 4.13" in the delegation section.
The `/sys/kernel/cgroup/features` description in the same page says 4.15; treat 4.15 as the safe bound and test for the feature file.

### Resource distribution models

The kernel documentation defines four models and each interface file follows one (cgroup-v2.rst, "Resource Distribution Models"):

| Model | Range and default | Over-commit | Example files |
|-------|-------------------|-------------|---------------|
| Weight | `[1, 10000]`, default 100 | work-conserving, shares among active children | `cpu.weight`, `io.weight` |
| Limit | `[0, max]`, default `max` | allowed, sum may exceed parent | `memory.max`, `io.max`, `pids.max`, `cpu.max` |
| Protection | `[0, max]`, default 0 | allowed, only the parent's amount is protected | `memory.min`, `memory.low` |
| Allocation | `[0, max]`, default 0 | not allowed, so some writes are rejected | the documentation names no example file |

File conventions: the token `max` means infinity on read and write, the default time unit is microseconds, `min`/`max` are hard guarantee/limit and `low`/`high` are best-effort versions, and each controller file is prefixed by the controller name (cgroup-v2.rst, "Conventions").
Four formats: new-line separated values, space separated values, flat keyed (`KEY VAL`), nested keyed (`KEY SUB=VAL ...`); for keyed files only one key can be written at once and nested sub keys may come in any order.
New keys may appear in the middle of `memory.stat` and similar files, so always look values up by key (cgroup-v2.rst, "memory.stat"); the lab's `flat-get` and `nested-get` do that.

### The CPU controller

Files (cgroup-v2.rst, "CPU Interface Files"): `cpu.stat` (`usage_usec`, `user_usec`, `system_usec` always; `nr_periods`, `nr_throttled`, `throttled_usec`, `nr_bursts`, `burst_usec` when the controller is enabled, counting only the cgroup's own bandwidth limit, not ancestors), `cpu.weight` (`[1,10000]`, default 100), `cpu.weight.nice` (`[-20,19]`, closest approximation), `cpu.max` (`$MAX $PERIOD`, default `max 100000`), `cpu.max.burst`, `cpu.pressure`, `cpu.uclamp.min|max`, `cpu.idle`.
Writing one number to `cpu.max` updates `$MAX` only (cgroup-v2.rst), matching `cpu_period_quota_parse` in kernel/sched/core.c, which reads `max` or an integer and an optional period.

How bandwidth control works (Documentation/scheduler/sched-bwc.rst): in each period a group may use up to quota microseconds of CPU; quota is handed to per-CPU runqueues in slices as threads become runnable (the slice is `/proc/sys/kernel/sched_cfs_bandwidth_slice_us`, default 5 ms); when the group's quota for the period is used up, its threads are throttled until the next period boundary.
The range check in master `tg_set_bandwidth` (kernel/sched/core.c): quota and period must be at least 1 ms (`min_bw_quota_period_us`), period at most 1 s (`max_bw_quota_period_us`), quota at most `MAX_BW` (`(1ULL << (64 - BW_SHIFT)) - 1` with `BW_SHIFT` 20, kernel/sched/sched.h, a bit over 203 days), and burst at most quota; the root cgroup cannot be limited (`EINVAL`).
The lab's `bandwidth` mode reproduces those checks (as of 2026-11 on master; older kernels had the same limits in `tg_set_cfs_bandwidth`).
The tail-latency implication is arithmetic: a quota of 150000 us per 100000 us period is 1.5 CPUs on average, but 8 busy threads exhaust it in about 18.75 ms of wall time, then stall for the remaining 81.25 ms of the period.
`cpu.weight` has no such cliff and is work-conserving, so latency-sensitive services usually want weight plus cpuset isolation and a loose `cpu.max`, while `cpu.max` is for hard caps (billing, noisy-neighbor containment).

Limits to know: with `CONFIG_RT_GROUP_SCHED` the cpu controller can only be enabled when all real-time processes are in the root cgroup (cgroup-v2.rst, "CPU"), and the root cgroup's threads compete as if each were a child with a weight derived from nice (Non-normative: "CPU controller root cgroup process behaviour").

### The memory controller

What is charged: page cache and anonymous memory, kernel structures such as dentries and inodes, and TCP socket buffers (cgroup-v2.rst, "Memory").
Charges stay with the cgroup that instantiated the memory until the memory is freed, even if the process migrates ("Memory Ownership"), and a page shared across cgroups ends up in whichever has headroom.
`POSIX_FADV_DONTNEED` relinquishes ownership of file pages when one cgroup sweeps data meant for others.

| File | Role | Semantics worth knowing |
|------|------|-------------------------|
| `memory.current` | usage including descendants | includes page cache, so a high value is not by itself a problem |
| `memory.min` | hard protection | not reclaimed under any conditions, OOM killer runs if no unprotected memory exists |
| `memory.low` | best-effort protection | reclaimed only if nothing reclaimable in unprotected cgroups |
| `memory.high` | throttle limit | over it, tasks are throttled and put into direct reclaim; never invokes the OOM killer; may be breached |
| `memory.max` | hard limit | reclaim fails -> the OOM killer runs inside this cgroup |
| `memory.oom.group` | kill whole cgroup | all tasks in the cgroup tree die together or none; `oom_score_adj` -1000 tasks excepted |
| `memory.events` | counters | `low high max oom oom_kill oom_group_kill sock_throttled`, hierarchical since Linux 5.2 |
| `memory.events.local` | same, local only | |
| `memory.stat` | breakdown in bytes | look up keys by name |
| `memory.swap.max`, `.high`, `.current`, `.events` | swap accounting | separate from memory in v2 |
| `memory.pressure` | PSI | see below |

Semantics from the source: a write to `memory.max` first stores the new limit with `xchg`, then (unless the file was opened `O_NONBLOCK`) loops draining per-CPU stock, reclaiming, and finally calling `mem_cgroup_out_of_memory`, and it also stops when a signal is pending or the cgroup is dying (linux master mm/memcontrol.c, `memory_max_write`).
So lowering `memory.max` below current usage is not a race the way v1's `limit_in_bytes` was ("Setting the original memory.limit_in_bytes below the current usage was subject to a race condition", cgroup-v2.rst, "Controller Issues and Remedies"), but the writing shell blocks in the kernel doing the reclaim and can be OOM-killed itself if it is inside the cgroup.
Opening with `O_NONBLOCK` skips the synchronous reclaim and OOM kill; a shell cannot request that flag, so an admin tool that adjusts limits for a live job needs a small C helper.
`memory.high` throttling sleeps are capped: the computed penalty is limited to `MEMCG_MAX_HIGH_DELAY_JIFFIES`, defined as `2UL*HZ` (mm/memcontrol.c), so a cgroup over `high` appears slow, not frozen.
The documentation names `memory.high` the main mechanism and says over-committing it is viable because breaching it throttles rather than kills ("Usage Guidelines"); it also explains the design: working-set size is hard to estimate, a strict limit invites OOM kills or slack, and `high` degrades gracefully ("Controller Issues and Remedies").

The documentation says that "an empty or all-whitespace write is accepted and sets the limit to 0" for the limit files, and to write `max` to disable a limit (as of 2026-11, kernel master documentation; older kernels may reject an empty write).
`memory.peak` and `memory.swap.peak` are readable maxima; a write of any non-empty string resets the peak for subsequent reads through the same file descriptor, so a shell that opens the file twice sees two different baselines.

Mount options that change semantics (cgroup-v2.rst, "Mounting"): `memory_localevents` (events local to the cgroup, the pre-5.2 behavior), `memory_recursiveprot` (apply `memory.min` and `memory.low` recursively to subtrees), `memory_hugetlb_accounting` (count HugeTLB toward memory.current and risks `SIGBUS` on a charge failure).

### The IO controller

`io.stat` is nested keyed by `MAJ:MIN` with `rbytes wbytes rios wios dbytes dios`; `io.max` takes `rbps wbps riops wiops` per device with `max` to remove a limit and "temporary bursts are allowed"; `io.weight` is flat keyed with a `default` line and `MAJ:MIN` overrides (cgroup-v2.rst, "IO Interface Files").
Absolute limits are enforced by blk-throttle, proportional weights by the iocost cost model (`CONFIG_BLK_CGROUP_IOCOST`) or by BFQ if that scheduler is in use for the device, and latency protection by `io.latency` (same section).
Buffered writes are attributed correctly only on filesystems that implement cgroup writeback (ext2, ext4, btrfs, f2fs and xfs per the documentation); elsewhere writeback IO is charged to the root cgroup ("Writeback").
The lab's `nested-get` parses `io.stat` using the documentation's own example lines.

### The pids controller

`pids.max` (default `max`) limits tasks (kernel PIDs count threads) in the cgroup and its descendants; `pids.current`, `pids.peak`, `pids.events` (`max`) and `pids.events.local` expose state (cgroup-v2.rst, "PID Interface Files").
`fork` and `clone` fail with `EAGAIN` at the limit (linux master kernel/cgroup/pids.c, `pids_can_fork`), so a fork bomb in the cgroup ends in `Resource temporarily unavailable` rather than starving the host; but attaching processes can push `pids.current` over `pids.max`, because organizational operations are not blocked.
The documentation's rationale: tasks can be exhausted in ways other controllers do not prevent, "a fork bomb is likely to exhaust the number of tasks before hitting memory restrictions."

### cpuset, devices and the rest

`cpuset.cpus` and `cpuset.mems` restrict placement hierarchically; their `*.effective` counterparts show what was actually granted, and an empty request means "inherit from the nearest ancestor with a non-empty setting"; `cpuset.cpus.partition` creates exclusive scheduling domains (`root`, `isolated`) and can read back `root invalid (<reason>)`; changing `cpuset.mems` migrates memory and is costly (cgroup-v2.rst, "Cpuset Interface Files").
The v2 devices controller has no interface files; it is implemented by attaching a `BPF_PROG_TYPE_CGROUP_DEVICE` program with `BPF_CGROUP_DEVICE` to a cgroup, and a denied access fails with `EPERM` ("Device controller").
Other controllers exist (`rdma`, `dmem`, `hugetlb`, `misc`), and `perf_event` is enabled automatically on the v2 hierarchy so events can be filtered by cgroup path ("Others").
This note does not cover their knobs; all of them follow the file conventions above.

### Notifications and waiting

`cgroup.events` (non-root) has `populated` (1 if the cgroup or any descendant has live processes) and `frozen`; changes generate file-modified events, delivered as `inotify` `IN_MODIFY` or as `POLLPRI|POLLERR` from `poll(2)` (cgroups(7), "Cgroups v2 cgroup.events file").
The populated state is recursive: in the documentation's A(4) - B(0) - C(1) example, when C's only process exits both B and C flip to 0 (cgroup-v2.rst, "[Un]populated Notification").
v1's `release_agent` forked and exec'd a helper for every event, was not recursive, and allowed one agent per hierarchy; v2 replaced it with the `populated` key so one process can watch many files (cgroups(7), "Cgroup v2 release notification").
A shell without `inotifywait` (from the inotify-tools package, whose README describes it as a tool to wait for filesystem events from shell scripts) can only poll; always bound the loop.

Other event files: `memory.events`, `memory.swap.events`, `pids.events`, `hugetlb.*.events`, `misc.events`, `rdma.events`; all generate modified events on change, and the `.local` variants count only the cgroup itself.

### Freezing and killing

`cgroup.freeze` (write 0 or 1) freezes the cgroup and descendants; `frozen` in `cgroup.events` flips when done; frozen processes can still be killed by a fatal signal and can enter or leave by migration (cgroup-v2.rst, "Core Interface Files").
`cgroup.kill` (write-only, value 1) sends `SIGKILL` to every process in the cgroup and its live descendants; any other integer is `ERANGE` and a non-number is `EINVAL` (`kstrtoint`), a write in a threaded cgroup is `EOPNOTSUPP`, and it skips kernel threads (`PF_KTHREAD`) and tasks already dying (linux master kernel/cgroup/cgroup.c, `cgroup_kill_write` and `__cgroup_kill`); the documentation states it handles concurrent forks and is protected against migrations (cgroup-v2.rst, "Core Interface Files").
That fixes the classic v1 shell loop of "read `tasks`, `kill` each, repeat", which races with fork.
After `cgroup.kill` the cgroup is not empty until the processes are reaped; wait for `populated 0` before `rmdir`.

### Pressure stall information

PSI measures time lost to contention rather than usage (Documentation/accounting/psi.rst).
Each of `cpu.pressure`, `memory.pressure` and `io.pressure` (per cgroup, and `/proc/pressure/*` system wide) has a `some` line (share of time at least one task is stalled) and a `full` line (all non-idle tasks stalled at once; system-wide CPU `full` is undefined and, since Linux 5.13, reported as zero for backward compatibility), with `avg10`, `avg60`, `avg300` percentages and a cumulative `total` in microseconds.
A trigger is registered by writing `some|full STALL_US WINDOW_US` to the file opened `O_RDWR|O_NONBLOCK` and waiting with `poll(2)` for `POLLPRI`; windows run from 500 ms to 10 s, unprivileged users may only use windows that are a multiple of 2 s, notifications are rate limited to one per window, a write to an fd that already has a trigger fails with `EBUSY`, and while stalled the kernel samples the growth ten times per window.
`cgroup.pressure` can be set to 0 to switch PSI accounting off for a non-leaf cgroup that does not need it (cgroup-v2.rst, "Core Interface Files").
A shell can only read the averages and `total`, never wait on a trigger; a `total` delta over a sample interval is exact where the `avg*` files are exponentially smoothed.
The kernel documentation text under "Usage Guidelines" still says a memory pressure monitoring mechanism "isn't implemented yet"; that sentence is stale next to psi.rst, which documents `memory.pressure`.

### Namespaces

A cgroup namespace virtualizes the view of `/proc/PID/cgroup` and of cgroup mounts: the cgroupns root is the cgroup of the process that called `unshare(2)` or `clone(2)` with `CLONE_NEWCGROUP`, and paths are shown relative to it (cgroup-v2.rst, "Namespace").
From a sibling namespace the path climbs with `/..` components, because the relative path always starts with `/` and kernfs prints the shortest relative path (linux master fs/kernfs/dir.c, `kernfs_path_from_node_locked`: from `/n1/n2/n3/n4` to `/n1/n2/n5` the result is `/../../n5`).
The lab's `view` mode implements that arithmetic and checks the three kernfs comment examples.
A namespace-private cgroup mount needs `CAP_SYS_ADMIN` against both the user and the mount namespaces, and `setns(2)` into a cgroup namespace needs `CAP_SYS_ADMIN` in the current user namespace and in the target namespace's user namespace (cgroup-v2.rst, "Interaction with Other Namespaces" and "Migration and setns(2)").
How to create the namespace and mount from a shell belongs to [[Namespaces-from-the-Shell-unshare-and-nsenter]].
Note the documentation's sibling-view example prints `/../container_id2/sub_cgrp_1` for a process in `container_id1/sub_cgrp_1`; that looks like a typo for `container_id1`, and the lab asserts the kernfs rule, not the document's example.

### systemd on top

systemd supports only the unified hierarchy in current releases: legacy and hybrid modes "were deprecated in v256, and eventually got removed in v258" (systemd CGROUP_DELEGATION.md, "Hierarchy and Controller Support"; as of 2026-11).
Two design rules shape everything: no processes in inner nodes (kernel enforced on v2) and a single writer per cgroup (not enforced; "if your container manager creates and manages cgroups in the system's root cgroup you violate rule #2").
Unit types map to the tree: a `.slice` is an inner node, a `.service` or `.scope` is a leaf; `foo-bar-baz.slice` maps to `/foo.slice/foo-bar.slice/foo-bar-baz.slice/`.
`Delegate=` on a service or scope is the cut-off: systemd stops touching the subtree, `chown`s it to `User=` if set, and installs BPF IP filters with `BPF_F_ALLOW_MULTI`; it is not allowed on slices.
Delegation makes controllers available but does not enable them; the delegatee still writes `+memory` to its own `cgroup.subtree_control`.
If the unit has `ExecStartPost=`, `ExecReload=`, `ExecStop=` or `ExecStopPost=`, those run in a `.control/` subgroup, so the main cgroup becomes an inner node and the main process must move itself into a sub-cgroup before it notifies readiness; since systemd 254 `DelegateSubgroup=` can place it there at once.
The `user.delegate` extended attribute is set to `1` on delegated cgroup directories (kernel 5.6 and later with systemd 251 and later).

Resource-control properties map onto the files (systemd.resource-control): `CPUWeight=` to `cpu.weight`, `CPUQuota=` to `cpu.max` (with `CPUQuotaPeriodSec=` as its second field), `MemoryMin=`/`MemoryLow=` to `memory.min`/`memory.low`, `MemoryHigh=` to `memory.high`, `MemoryMax=` to `memory.max`, `MemorySwapMax=` to `memory.swap.max`, `TasksMax=` to `pids.max`, `IOWeight=` to `io.weight`.
Writing the same files by hand under a unit systemd manages is a single-writer violation: systemd may rewrite them.
Writing unit files is the job of [[systemd-Units-for-Scripts]]; this note stays at the file level.

## Numbers and limits

| Quantity | Value | Source |
|----------|-------|--------|
| cgroup2 filesystem magic | `0x63677270` ("cgrp") | cgroup-v2.rst, "Mounting" |
| Weight range and default | `[1, 10000]`, default 100 | cgroup-v2.rst, "Weights" |
| `cpu.max` default | `max 100000` (unlimited, 100 ms period) | cgroup-v2.rst, "CPU Interface Files" |
| Minimum quota and period | 1000 us (1 ms) | kernel/sched/core.c, `min_bw_quota_period_us`, master as of 2026-11 |
| Maximum period | 1,000,000 us (1 s) | kernel/sched/core.c, `max_bw_quota_period_us` |
| Maximum quota | `(1 << 44) - 1` us, 17592186044415 | kernel/sched/sched.h, `MAX_BW` with `BW_SHIFT` 20 |
| Quota slice transferred to a runqueue | 5 ms default | sched-bwc.rst, `sched_cfs_bandwidth_slice_us` |
| `memory.high` throttle sleep cap | `2*HZ` jiffies | mm/memcontrol.c, `MEMCG_MAX_HIGH_DELAY_JIFFIES` |
| `pids.max` default | `max` (kernel `PIDS_MAX` is `PID_MAX_LIMIT + 1`) | kernel/cgroup/pids.c |
| PSI averaging windows | 10 s, 60 s, 300 s | psi.rst |
| PSI trigger window | 500 ms to 10 s; unprivileged multiples of 2 s | psi.rst |
| `cgroup.max.depth`, `cgroup.max.descendants` default | `max` | cgroup-v2.rst, "Core Interface Files" |
| Controller availability in v2 | io, memory, pids 4.5; perf_event, rdma 4.11; cpu 4.15; cpuset 5.0; freezer 5.2; hugetlb 5.6 | cgroups(7), "Cgroups v2 controllers" |
| Thread mode, `cgroup.stat`, depth and descendant limits | Linux 4.14 | cgroups(7) |
| `nsdelegate`, `/sys/kernel/cgroup/delegate`, `features` | Linux 4.15 | cgroups(7) |
| `memory_localevents` | 5.2; `memory_recursiveprot` 5.7 | cgroups(7) |
| Lab: cores for quota 150000, period 100000 | 1.50 | `cgtool.sh cpu-max`, lab output below |
| Lab: PID the kernel sees for the text `010` | 8 | `cgtool.sh pid-parse`, models `kstrtoint` base 0 |
| Lab: tests that pass on the macOS host (bash 3.2 as `sh`) | 38 of 38 on the final run | this build, host `Darwin 27.3.0` |

Version columns are as the man page states them; kernel documentation and source were read at the master branch on 2026-11-29, so a feature in the controller sections may be newer than the long-term kernel you run.

## Portability

cgroups are a Linux kernel feature; the portability questions are which hosts have the tree and how a script's own parsing behaves across shells.

| Environment | What matters | Evidence |
|-------------|--------------|----------|
| Linux with unified v2 | `/proc/self/cgroup` is a lone `0::/path` line and `/sys/fs/cgroup` is `cgroup2` | cgroup-v2.rst "Processes"; systemd as only supported mode, systemd CGROUP_DELEGATION.md |
| Linux hybrid or v1 | `0::` line plus `N:ctrl:path` lines; v2 mounted at `/sys/fs/cgroup/unified` on older systemd | cgroups(7); lab `self-path` hybrid case |
| macOS, BSD | no cgroup filesystem; `/proc` absent; the lab's `live` mode prints `cgroup2-mounts=0`, `self: absent`, `controllers=unreadable` | measured on Darwin 27.3.0 (captured below) |
| POSIX sh | `$$` is the same in a subshell; builtin output redirection opens the file in the shell | POSIX.1-2024 XCU 2.5.2; lab test "a subshell reports the parent's process ID" |
| macOS bash 3.2 (`/bin/sh`) | the whole lab (38 tests) passes as `sh`, including `tr -s ' \t' '\n\n'`, `sort -u`, `find -type d` | measured on the host, final run |
| current bash | lab asserts identical output; not run here | lab (matrix result pending) |
| zsh native | unquoted `$x` is not split, so `for kv in $rest` sees one word; `cgtool.sh` calls `emulate -R sh` first | known matrix divergence; lab test "unquoted expansion splits in every family except native zsh" |
| zsh `--emulate sh` | splits like POSIX | same lab test |
| dash, ksh93, mksh, yash, BusyBox ash | lab asserts identical output; not run here | lab (matrix result pending) |
| posh | inherits `IFS` from the environment and aborts on an empty `"$@"` under `set -u`; `cgtool.sh` runs `unset IFS` first and never uses `set -u` | matrix-measured divergences (posh 0.14.1) |
| ksh93u+m 1.0.10 | `"$*"` with a null `IFS` gains a backslash when a positional parameter is empty; `cgtool.sh` only joins words with `IFS` unset | matrix-measured divergence |
| GNU `stat -f -c %T` | prints `cgroup2fs` for `/sys/fs/cgroup`; absent on macOS and BSD | measured in the shell matrix's Debian image (GNU coreutils 9.7); measured failure on macOS: `stat: %T: stat: No such file or directory` |
| GNU, BSD and macOS, BusyBox, uutils utilities | the lab uses only POSIX `tr`, `sed`, `sort`, `find`, `cat`, `grep`, `printf`; uutils was not tested | lab; uutils not run |
| `sleep 0.1` in a wait loop | fractional seconds are not POSIX; present in GNU, BSD and BusyBox, and documented for uutils (`NUMBER may be an arbitrary floating point number`, as of 2026-11) | uutils `sleep` help text (src/uu/sleep/locales/en-US.ftl), read not run |

## Worked example

[lab](../labs/12-cgroups-v2-from-the-shell/)

The lab's `cgtool.sh` is a read-side model: it parses the file formats and re-implements the structural rules so you can test a script's assumptions without root, without Linux and without risk of breaking a host.
The tests build fixture files from the kernel documentation's own examples, so every assertion is about a format or rule the documentation states.
The excerpts are simplified: the real file has argument checks and the `unset IFS` / `set -f` / `emulate -R sh` preamble.

Simplified excerpt: the no-internal-process rule and the parent/child controller rule (`mode_check_tree`):

```sh
# domain controllers (anything but cpu, cpuset, perf_event, pids) need an empty cgroup.procs
for t in $subtree_control; do
  case $t in
    cpu | cpuset | perf_event | pids) ;;
    *) domain="$domain $t" ;;
  esac
done
if [ -s "$dir/cgroup.procs" ] && [ -n "$domain" ]; then
  printf 'VIOLATION no-internal-process %s%s\n' "$rel" "$domain"
fi
# top-down: what a cgroup sees equals what its parent enabled
if [ "$controllers" != "$parent_subtree_control" ]; then
  printf 'VIOLATION controllers-differ-from-parent-subtree-control %s\n' "$rel"
fi
```

Simplified excerpt: the climb shared by `view`, `common-ancestor` and `can-move` (`cg_up`); the trailing slash keeps `/a/bc` from matching `/a/bcd`:

```sh
while :; do
  case "$b/" in
    "$a"/*) break ;;
  esac
  a=${a%/*}
  dots="$dots/.."
done
rest=${b#"$a"}
```

Simplified excerpt: the `cgroup.procs` parse (`pid-parse`): the base is picked the way `_parse_integer_fixup_radix` does it:

```sh
case $s in
  0[xX][0-9a-fA-F]*) base=16; s=${s#??} ;;
  0*) base=8 ;;
  *) base=10 ;;
esac
# then accumulate n = n * base + digit and stop at the first non-digit; leftovers mean EINVAL
```

Commands and the output captured from the lab on the macOS host (a fixture directory stands in for `DIR`; there is no cgroup filesystem on this host, so `live` shows the absent case):

```sh
$ cgtool.sh self-path DIR/cg
path=/batchjobs/container_id1/sub_cgrp_1 deleted=no v1lines=0
$ cgtool.sh cpu-max DIR/cpu.max
quota=150000 period=100000 cores=1.50
$ cgtool.sh flat-get DIR/memory.events oom_kill
5
$ cgtool.sh nested-get DIR/io.stat 8:0 wbytes
299008000
$ cgtool.sh view /batchjobs/container_id1/sub_cgrp_1 /batchjobs/container_id2
/../container_id1/sub_cgrp_1
$ cgtool.sh can-move /C1/C10 /C0/C00 /C0 /C1
EACCES
$ cgtool.sh pid-parse 010
pid=8
$ cgtool.sh pid-parse 08
EINVAL
$ cgtool.sh bandwidth 999 100000
EINVAL quota-below-1ms
$ cgtool.sh check-tree DIR/t
VIOLATION no-internal-process /a memory
$ cgtool.sh live
cgroup2-mounts=0
self: absent
controllers=unreadable
```

On a Linux host with a v2 mount, `live` prints `cgroup2-mounts=1`, a line `self: path=/... deleted=no v1lines=0` and a `controllers=` line; the test asserts it against an independent `grep -c` of `/proc/self/mounts` and `sed` of `/proc/self/cgroup`, so a parser regression fails on any Linux box and the host-absent case fails on macOS.

The write-side recipe a script uses on a real host, assuming it already runs in a cgroup it owns (for example `sudo systemd-run --scope -p Delegate=yes sh -c '...'`) and with the failure modes labelled:

```sh
#!/bin/sh
# Run CMD in a leaf cgroup with a memory ceiling, then clean up. Needs a delegated cgroup.
self=$(sed -n 's/^0:://p' /proc/self/cgroup)
base=/sys/fs/cgroup$self
leaf=$base/job.$$

mkdir "$base/supervisor" "$leaf" || exit 1
# the supervisor must leave the inner node before controllers can be enabled in it
echo "$$" >"$base/supervisor/cgroup.procs" || exit 1
# ENOENT here: memory is not in $base/cgroup.controllers (not delegated, or v1 owns it)
echo +memory +pids >"$base/cgroup.subtree_control" || exit 1
echo 536870912 >"$leaf/memory.high"
echo 1073741824 >"$leaf/memory.max"
echo 256 >"$leaf/pids.max"

# enter the leaf, then replace the shell: the PID survives exec
sh -c 'echo 0 >"$1/cgroup.procs" && shift && exec "$@"' sh "$leaf" "$@"
status=$?

# cgroup.kill reaches the whole subtree; wait for populated 0 before rmdir
echo 1 >"$leaf/cgroup.kill"
i=0
while [ "$(sed -n 's/^populated //p' "$leaf/cgroup.events")" = 1 ] && [ "$i" -lt 50 ]; do
  sleep 0.1
  i=$((i + 1))
done
rmdir "$leaf" "$base/supervisor"
exit "$status"
```

This recipe is not run by the lab (it needs root and a delegated cgroup); each line is checked by reading the source behaviors cited above.
It also does not wait for the exec'd payload's children to exit before reading the status, which is why the kill and poll follow.

## Pitfalls

> [!warning] Enabling controllers in a cgroup that has processes
> Trigger: `echo +memory > cgroup.subtree_control` in a cgroup whose `cgroup.procs` is not empty, or moving a process into a cgroup that already has a non-empty `subtree_control`.
> Symptom: `Device or resource busy` (`EBUSY`) from `cgroup_vet_subtree_control_enable` or `cgroup_migrate_vet_dst`; the same write on an empty cgroup works.
> Fix: create a child, move every process into it, then enable the controllers; the systemd documentation calls this the no-processes-in-inner-nodes rule and notes that a service that turns on `Delegate=` must move its main process into a sub-cgroup before readiness.

> [!warning] Octal and hex in `echo PID`
> Trigger: a script builds PIDs with `printf '%03d'` or a leading zero and writes them to `cgroup.procs`.
> Symptom: `010` moves PID 8, `08` and `09` fail with `EINVAL`, `0x10` moves PID 16, with no hint that the value was reinterpreted (base 0 in `kstrtoint`).
> Fix: write the decimal PID from `$$` or `pgrep` unmodified, and test the exact string with the lab's `pid-parse`.

> [!warning] Several PIDs in one write
> Trigger: `echo $pids > cgroup.procs` with a list.
> Symptom: `Invalid argument`, and no process moves (after the first digits the kernel sees a space, which is trailing garbage).
> Fix: `for p in $pids; do echo "$p" > cgroup.procs || break; done`; the documentation states one process per `write(2)`.

> [!warning] `echo 0` from the wrong process
> Trigger: `/bin/echo 0 > cgroup.procs`, `( echo $$ > cgroup.procs )`, or a pipeline stage doing the write.
> Symptom: the write succeeds but the shell stays in its old cgroup (the child was moved and exited), or the parent shell moves unexpectedly (POSIX specifies `$$` in a subshell as the current shell's PID).
> Fix: use the builtin `echo`/`printf` in the shell that should move, in the foreground, and then `exec`; confirm with `cat /proc/self/cgroup`.

> [!warning] Resetting a limit with an empty write
> Trigger: `echo "" > memory.max` or `echo $unset_var > memory.max` with the variable empty.
> Symptom: per the kernel documentation (as of 2026-11 master), an empty or all-whitespace write to a limit file sets the limit to 0, which OOM-kills the workload as soon as it allocates; the documentation says to write `max` to disable a limit.
> Fix: validate the value before writing and write the literal `max` when you mean infinity; check the behavior on your kernel before relying on either reading.

> [!warning] Moving a process to "apply" a memory limit
> Trigger: starting a big process, then migrating it into a limited cgroup.
> Symptom: `memory.current` of the new cgroup is near zero, the old cgroup keeps the charge, and the limit never bites; the old cgroup keeps being reclaimed.
> Fix: start the process in the cgroup (`echo 0 > cgroup.procs && exec cmd`, or `CLONE_INTO_CGROUP` in a real program); the documentation says charges do not follow a migrating process.

> [!warning] `memory.high` looks like a hang, not a limit
> Trigger: setting `memory.high` below the working set.
> Symptom: the workload slows, `memory.events` shows a growing `high` counter, no OOM kill, and `memory.pressure` climbs, because over-`high` tasks are throttled and sent to direct reclaim with sleeps capped at `2*HZ`.
> Fix: watch `memory.events` and `memory.pressure`, raise `high` or add a `memory.max` backstop; the documentation's own model is `high` for graceful degradation and `max` as the last line.

> [!warning] CPU quota throttling at tail latency
> Trigger: `echo "50000 100000" > cpu.max` on a multi-threaded service.
> Symptom: a service that averages 0.3 CPU stalls for most of each 100 ms period when its threads burst together, visible as a rising `nr_throttled` and `throttled_usec` in `cpu.stat` and as p99 latency spikes.
> Fix: use `cpu.weight` and cpuset for isolation, a larger quota, or `cpu.max.burst`; remember the five bandwidth counters in `cpu.stat` are not hierarchical, so a throttled child under a throttled parent may show `nr_throttled` 0 (use `cpu.stat.local` for the child's own runqueue throttling).

> [!warning] Parsing `memory.stat` by line number
> Trigger: `sed -n 5p memory.stat` or `awk 'NR==3'`.
> Symptom: after a kernel upgrade the number is a different counter; the documentation says new entries can show up in the middle.
> Fix: look up by key (`flat-get` in the lab does).

> [!warning] Writing under a cgroup systemd owns
> Trigger: `mkdir /sys/fs/cgroup/mine` and then writing limits, or writing `memory.max` under a service's cgroup.
> Symptom: systemd later rewrites or removes what you set, and your processes are moved or left alone depending on what it considers its own; the systemd document says "if you create cgroups directly in the cgroup root, then all you do is ask for trouble."
> Fix: obtain a delegated subtree (`Delegate=yes` on a scope or service) or set the limit as a unit property (`systemctl set-property`), never both.

> [!warning] Removing a cgroup that still has members
> Trigger: `rmdir` right after `echo 1 > cgroup.kill`, or in a cleanup `trap`.
> Symptom: `Device or resource busy`, because a killed process stays visible until it exits and is reaped.
> Fix: poll `populated` in `cgroup.events` to 0 with a bound, then `rmdir`; do not treat a dying cgroup (`nr_dying_descendants`) as a leak, because it is normal.

> [!warning] Cgroup name collides with an interface file
> Trigger: a container or job named `memory.stat`, `cpu.max`, `io.stat`.
> Symptom: `mkdir` fails with `EEXIST` because the interface file exists, or a later controller enablement masks a child.
> Fix: escape by prefixing an underscore as systemd does, or restrict job names; the lab's `reserved-name` shows the prefix test.

> [!warning] Leaking the host's cgroup path into a container
> Trigger: a container started without a cgroup namespace.
> Symptom: `/proc/self/cgroup` shows the full host path, for example `0::/batchjobs/container_id1`, which the kernel documentation calls system data that is undesirable to expose.
> Fix: start containers in a new cgroup namespace and mount the cgroup filesystem inside it; see [[Namespaces-from-the-Shell-unshare-and-nsenter]].

## Security and robustness

Treat the cgroup tree as a privileged interface: the writes that matter (`cgroup.procs` into a delegated cgroup, `cgroup.subtree_control`, controller files) are the same writes that bound a container, so ownership of the directory and these three files is the whole delegation model, and the kernel's list of delegatable files is `/sys/kernel/cgroup/delegate`.
The permission check for `cgroup.procs` uses the credentials of the open file, not those of the current task, specifically to defend against an unprivileged process writing through a file descriptor it inherited (linux master kernel/cgroup/cgroup.c, `__cgroup_procs_write`: "Check permissions using the credentials from file open to protect against inherited fd attacks"); do not pass an open cgroup file to a less privileged child.
Escape lessons from v1: `release_agent` runs a helper with full capabilities, the current v1 code requires `CAP_SYS_ADMIN` in the initial user namespace against the file's opener (`cgroup_release_agent_write`, linux master kernel/cgroup/cgroup-v1.c), and the vulnerability record for CVE-2022-0492 describes a flaw in exactly that function that allowed privilege escalation and namespace-isolation bypass (NVD CVE-2022-0492).
v2 has no `release_agent` at all, which is one reason to prefer it; see [[Linux-Capabilities]] for the capability side.

Containment and denial of service:
- Use `pids.max` to stop fork bombs and `memory.max` plus `memory.oom.group` to make an OOM kill take the whole workload rather than a random half.
- Set `cgroup.max.depth` and `cgroup.max.descendants` on a delegated root: the documentation says cgroup "doesn't impose any restrictions on the number of cgroups in or nesting depth of a delegated sub-hierarchy" by default.
- `nsdelegate` makes a cgroup namespace a delegation boundary; without it a nested delegatee owning both levels can rewrite its own limits (cgroups(7), "Cgroups v2 delegation: nsdelegate and cgroup namespaces").
- Device access is controlled by a BPF program, not by files, so an audit script that only reads the tree misses it.
- A path from `/proc/PID/cgroup` is attacker-influenced data if the cgroup name came from a tenant: quote it, never `eval` it, and check that `mkdir` rejected newlines (it does).

Robust scripting rules:
- Quote every path built from `/proc/self/cgroup`, because the v2 tree allows spaces and colons in names.
- Check every write's exit status; a controller write failing is an error the kernel reports only through `write(2)`, and with `set -e` the redirection error aborts the script only in shells that treat it so.
- Bound every wait for `populated` and kill after a deadline; a stuck uninterruptible process keeps the cgroup populated.
- Never run a limit-changing script as root against `/sys/fs/cgroup` on a systemd host without a delegated scope.
- A shell cannot set `O_NONBLOCK` on `memory.max`, so changing a live limit blocks in reclaim; run it from a cgroup that is not the one being limited, or write a small program.

## The principal's view

The decision is who owns the cgroup tree on each host and whether a shell script should write to it at all.
On a systemd host systemd owns the tree; the supported ways in are unit properties (`MemoryMax=`, `CPUQuota=`, `TasksMax=`) and a `Delegate=yes` scope or service for a manager that needs its own subtree.
The principal's rule is that two writers on one cgroup is a design error, and the cheapest control is the one that composes: unit properties for services, a delegated scope for a supervisor, `systemd-run` for ad hoc limits.
Raw cgroup writes from a shell are right for three cases: a lab or CI box with no systemd claim, a small supervisor inside a delegated cgroup that you wrote, and a post-mortem read of an already limited workload.

Trade-offs:
- Memory: prefer `memory.high` with monitoring plus a `memory.max` backstop over `max` alone, because `high` degrades instead of killing; the cost is a service that gets slow rather than failing fast, so pair it with `memory.pressure` alerts.
- CPU: `cpu.weight` is work-conserving and has no tail cliff; `cpu.max` bounds a noisy neighbor but converts bursts into stalls; choose by whether the workload is latency-sensitive or a cost cap.
- Visibility: PSI (`some` and `full` `total` deltas) is a better health signal than usage; `memory.current` includes page cache and will look full on a healthy host.
- Isolation: cpuset partitions and `isolated` give real exclusivity at the price of taking CPUs away from load balancing.

When to use something else: a supervisor that must wait on thousands of `cgroup.events` or PSI triggers, move processes without a race (`CLONE_INTO_CGROUP`), or reset a limit with `O_NONBLOCK` belongs in a language with `epoll`/`poll`, `inotify` and `clone3` access, or in systemd or a container runtime; the shell is the right tool to read, to prototype and to run the three-line placement idiom.
Do not use a shell loop as an OOM or freeze policy: the loop competes for the resource it manages; use a dedicated daemon that watches PSI triggers (systemd.resource-control points to systemd-oomd for this).

## Interview questions

> [!question] L5: How do you tell, from a shell, whether a host is on cgroup v1, v2 or hybrid, and where does a process find its own cgroup?
>
> > [!success]- Answer
> > Read `/proc/self/mounts` for filesystem type `cgroup2` and read `/proc/self/cgroup`.
> > A pure v2 host has one line, `0::/path`; a v1 host has lines like `5:cpu,cpuacct:/path`; a hybrid host has both and mounts v2 under a separate directory.
> > The v2 path is relative to the mount point, which is `/sys/fs/cgroup` on a typical host.
> > `/proc/cgroups` is not the right test because it is meaningless for v2.
> >
> > Follow-up: what does the path look like inside a container started with its own cgroup namespace, and why does it matter for security?

> [!question] L5: Why does `echo +memory > cgroup.subtree_control` fail with `Device or resource busy` in a cgroup that has processes, and what is the supported way to set up limits for a service?
>
> > [!success]- Answer
> > The no internal process constraint forbids a non-root domain cgroup from having processes and also distributing a domain controller to children.
> > Create a leaf, move the processes into it, then enable the controller in the parent.
> > In systemd, put limits on the unit or set `Delegate=yes` and let the service move itself into a sub-cgroup before enabling controllers.
> >
> > Follow-up: which controllers are exempt, and what is the cost of thread mode?

> [!question] L6: Predict the output: what does `cgtool.sh pid-parse 010` print, and what does `echo 010 > cgroup.procs` do on a real kernel?
>
> > [!success]- Answer
> > The lab prints `pid=8`.
> > The kernel parses the write with `kstrtoint(..., 0, ...)`, so a leading `0` makes it octal and PID 8 is migrated, if it exists and the permissions allow.
> > `08` prints `EINVAL` because 8 is not an octal digit.
> > `0x1f` is hexadecimal and parses as 31.
> >
> > Follow-up: how would you write a safe `move_pid` function in `sh` that rejects a value that is not plain decimal?

> [!question] L6: Debug this script. It runs as root inside a delegated scope and fails; fix it.
>
> > [!success]- Answer
> > The script is: `mkdir "$base/job"`, then `echo +memory > "$base/job/cgroup.subtree_control"`, then `echo $$ > "$base/job/cgroup.procs"`, then `mkdir "$base/job/leaf"`.
> > Two bugs: moving `$$` into `job` fails with `EBUSY` after the controller was enabled there (the destination has a non-empty `subtree_control` and would hold a process), and the process should live in a leaf, not in `job`.
> > Fix the order: create `job/leaf`, move `$$` into `job/leaf`, then enable `+memory` in `job` (and make sure `$base/cgroup.subtree_control` already contains `memory`, else the first write is `ENOENT`).
> > Also check every redirection's exit status; the original script ignores them.
> >
> > Follow-up: what changes if the script is the supervisor and must stay in `$base`?

> [!question] L6: A service runs with `memory.max` set and users report it is slow but never killed. What do you check and what is probably wrong?
>
> > [!success]- Answer
> > A `memory.high` below the working set throttles tasks into direct reclaim without invoking the OOM killer, with sleeps bounded at `2*HZ`.
> > Check `memory.events` for a growing `high` counter, `memory.pressure` for `some` and `full` averages, and `memory.stat` for the page cache and anonymous split.
> > Fix by raising `memory.high` or by capacity planning; keep `memory.max` as the backstop.
> >
> > Follow-up: why is `memory.current` close to the limit on a healthy file-serving cgroup?

> [!question] L6: What does `echo 0 > cgroup.procs` do, and why does `/bin/echo 0 > cgroup.procs` not do the same thing for your shell?
>
> > [!success]- Answer
> > A PID of 0 means the task doing the write (`current` in `cgroup_procs_write_start`), so a builtin `echo` moves the shell and an external `/bin/echo` moves its own short-lived child.
> > The child is a separate process whose `PPID` is the shell, which the lab proves, so the shell is not moved.
> > After the builtin write the shell can `exec` the workload; the PID survives `exec`.
> >
> > Follow-up: what does `( echo $$ > cgroup.procs )` move, and which POSIX rule decides it?

> [!question] L7: Design the cleanup path for a supervisor script that runs a batch job in its own cgroup and must not leave processes behind.
>
> > [!success]- Answer
> > Run the job in a leaf created per run, write `1` to `cgroup.kill` (it is race-safe against concurrent forks and migration), wait with a bound for `populated 0` in `cgroup.events`, then `rmdir`.
> > Poll or use `inotify` on `cgroup.events` (a file-modified event fires when `populated` flips).
> > Handle `EBUSY` on `rmdir` by looping to the bound, and report a leak if the deadline passes.
> > Dying cgroups after `rmdir` are normal and visible in `nr_dying_descendants`.
> >
> > Follow-up: what is the failure mode of the v1 "loop over `tasks` and `kill`" approach?

> [!question] L7: A fleet is moving from a hybrid layout to unified v2. List the risks and what you test first.
>
> > [!success]- Answer
> > Tooling that reads `/sys/fs/cgroup/<controller>/` or v1 files (`memory.limit_in_bytes`, `cpu.cfs_quota_us`, `tasks`, `cgroup.clone_children`) breaks; v2 names are `memory.max`, `cpu.max`, `cgroup.procs`.
> > Semantics change: memory+swap accounting is replaced by separate swap control, `memory.events` is hierarchical since 5.2, and thread-granularity cgroups need explicit thread mode.
> > systemd removed v1 and hybrid support in v258, so the migration is eventually forced.
> > Test controller availability (`cgroup.controllers`), delegation through the runtime, and the PSI and `memory.high` behavior of the workloads.
> >
> > Follow-up: how do you keep one script working on both layouts, and should you?

> [!question] L7: When is a shell script the wrong place to implement a resource policy built on cgroups, and what do you use instead?
>
> > [!success]- Answer
> > When it needs to wait on many events (`cgroup.events`, PSI triggers) without polling, to start a process directly in a cgroup (`CLONE_INTO_CGROUP`), to open `memory.max` with `O_NONBLOCK`, or to coordinate with systemd as the single writer.
> > Use unit properties and `Delegate=` for services, a PSI-trigger daemon for pressure policy, and a language with `epoll`, `inotify` and `clone3` for a supervisor.
> > The shell stays for prototyping and for reading state during an incident.
> >
> > Follow-up: what would you log from the policy daemon so an on-call can reconstruct why a cgroup was killed?

## Related

Prerequisites: [[Namespaces-from-the-Shell-unshare-and-nsenter]]

Next: [[Linux-Capabilities]]

See also: [[systemd-Units-for-Scripts]], [[Init-Systems-SysV-and-systemd]], [[sysctl-and-proc-sys]], [[System-Calls-and-strace]], [[seccomp]], [[journald]]

Across the vault: [[Docker-and-Container-Runtimes]].

## Further reading

- Documentation/admin-guide/cgroup-v2.rst (https://raw.githubusercontent.com/torvalds/linux/master/Documentation/admin-guide/cgroup-v2.rst): the authoritative interface and design document, including the v1 rationale.
- Documentation/accounting/psi.rst (https://raw.githubusercontent.com/torvalds/linux/master/Documentation/accounting/psi.rst): the pressure interface, trigger syntax and limits.
- Documentation/scheduler/sched-bwc.rst (https://raw.githubusercontent.com/torvalds/linux/master/Documentation/scheduler/sched-bwc.rst): how quota, period, slice and burst work.
- kernel/cgroup/cgroup.c (https://raw.githubusercontent.com/torvalds/linux/master/kernel/cgroup/cgroup.c): the write paths and error codes cited above.
- lib/kstrtox.c (https://raw.githubusercontent.com/torvalds/linux/master/lib/kstrtox.c): why `cgroup.procs` accepts octal and hex.
- cgroups(7) (https://man7.org/linux/man-pages/man7/cgroups.7.html): version history of every v2 feature and the containment rules.
- cgroup_namespaces(7) (https://man7.org/linux/man-pages/man7/cgroup_namespaces.7.html): the namespace view and mount rules.
- Control Group APIs and Delegation, systemd (https://raw.githubusercontent.com/systemd/systemd/main/docs/CGROUP_DELEGATION.md): the single-writer rule and `Delegate=`.
- systemd.resource-control (https://www.freedesktop.org/software/systemd/man/latest/systemd.resource-control.html): how unit properties map to cgroup files.
- POSIX.1-2024 XCU 2.5.2 (https://pubs.opengroup.org/onlinepubs/9799919799/utilities/V3_chap02.html): the specification of `$$` in a subshell.
- CVE-2022-0492 (https://services.nvd.nist.gov/rest/json/cves/2.0?cveId=CVE-2022-0492): the v1 `release_agent` privilege-escalation record.
