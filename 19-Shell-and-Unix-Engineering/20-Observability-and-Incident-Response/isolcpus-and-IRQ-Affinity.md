---
type: playbook
track: [sde, distinguished, low-latency]
level:
status: solid
last_reviewed:
sources:
  - "https://git.kernel.org/pub/scm/linux/kernel/git/torvalds/linux.git/plain/Documentation/admin-guide/kernel-parameters.txt"
  - "https://git.kernel.org/pub/scm/linux/kernel/git/torvalds/linux.git/plain/Documentation/admin-guide/kernel-parameters.rst"
  - "https://git.kernel.org/pub/scm/linux/kernel/git/torvalds/linux.git/plain/Documentation/admin-guide/cpu-isolation.rst"
  - "https://git.kernel.org/pub/scm/linux/kernel/git/torvalds/linux.git/plain/Documentation/admin-guide/kernel-per-CPU-kthreads.rst"
  - "https://git.kernel.org/pub/scm/linux/kernel/git/torvalds/linux.git/plain/Documentation/timers/no_hz.rst"
  - "https://git.kernel.org/pub/scm/linux/kernel/git/torvalds/linux.git/plain/Documentation/core-api/irq/irq-affinity.rst"
  - "https://git.kernel.org/pub/scm/linux/kernel/git/torvalds/linux.git/plain/Documentation/core-api/irq/managed_irq.rst"
  - "https://git.kernel.org/pub/scm/linux/kernel/git/torvalds/linux.git/plain/Documentation/admin-guide/cgroup-v2.rst"
  - "https://git.kernel.org/pub/scm/linux/kernel/git/torvalds/linux.git/plain/Documentation/networking/scaling.rst"
  - "https://git.kernel.org/pub/scm/linux/kernel/git/torvalds/linux.git/plain/Documentation/core-api/workqueue.rst"
  - "https://git.kernel.org/pub/scm/linux/kernel/git/torvalds/linux.git/plain/Documentation/ABI/testing/sysfs-devices-system-cpu"
  - "https://git.kernel.org/pub/scm/linux/kernel/git/torvalds/linux.git/plain/kernel/sched/isolation.c"
  - "https://git.kernel.org/pub/scm/linux/kernel/git/torvalds/linux.git/plain/include/linux/sched/isolation.h"
  - "https://git.kernel.org/pub/scm/linux/kernel/git/torvalds/linux.git/plain/kernel/irq/proc.c"
  - "https://git.kernel.org/pub/scm/linux/kernel/git/torvalds/linux.git/plain/kernel/irq/manage.c"
  - "https://git.kernel.org/pub/scm/linux/kernel/git/torvalds/linux.git/plain/kernel/irq/irqdesc.c"
  - "https://git.kernel.org/pub/scm/linux/kernel/git/torvalds/linux.git/plain/kernel/irq/affinity.c"
  - "https://git.kernel.org/pub/scm/linux/kernel/git/torvalds/linux.git/plain/kernel/irq/cpuhotplug.c"
  - "https://git.kernel.org/pub/scm/linux/kernel/git/torvalds/linux.git/plain/kernel/irq/migration.c"
  - "https://git.kernel.org/pub/scm/linux/kernel/git/torvalds/linux.git/plain/kernel/cgroup/cpuset.c"
  - "https://git.kernel.org/pub/scm/linux/kernel/git/torvalds/linux.git/plain/Documentation/admin-guide/kernel-parameters.txt?h=v4.14"
  - "https://git.kernel.org/pub/scm/linux/kernel/git/torvalds/linux.git/plain/Documentation/admin-guide/kernel-parameters.txt?h=v4.15"
  - "https://git.kernel.org/pub/scm/linux/kernel/git/torvalds/linux.git/plain/Documentation/admin-guide/kernel-parameters.txt?h=v5.5"
  - "https://git.kernel.org/pub/scm/linux/kernel/git/torvalds/linux.git/plain/Documentation/admin-guide/kernel-parameters.txt?h=v5.6"
  - "https://git.kernel.org/pub/scm/linux/kernel/git/torvalds/linux.git/plain/drivers/base/cpu.c"
  - "https://git.kernel.org/pub/scm/linux/kernel/git/torvalds/linux.git/plain/lib/bitmap-str.c"
  - "https://git.kernel.org/pub/scm/linux/kernel/git/torvalds/linux.git/plain/lib/vsprintf.c"
  - "https://raw.githubusercontent.com/Irqbalance/irqbalance/master/irqbalance.1"
  - "https://raw.githubusercontent.com/Irqbalance/irqbalance/master/cputree.c"
  - "https://man7.org/linux/man-pages/man2/sched_setaffinity.2.html"
  - "https://pubs.opengroup.org/onlinepubs/9799919799/utilities/V3_chap02.html"
---

# isolcpus and IRQ Affinity

> [!summary] Claim
> `isolcpus=` takes CPUs out of the scheduler's load balancing but moves no interrupt, so a CPU is only quiet after you also steer IRQs with `irqaffinity=` and `smp_affinity_list`, accept that managed IRQs follow different rules, and prove the result with `/proc/interrupts` deltas.

Part of [Observability and Incident Response](README.md) in [Shell and Unix Engineering](../README.md).

## TL;DR

- Mechanism: `isolcpus=` fills the kernel's housekeeping masks (scheduler domain, managed IRQ, tick and RCU noise), while interrupts move only through `irqaffinity=` (the default for IRQs requested later), `/proc/irq/default_smp_affinity`, and `/proc/irq/N/smp_affinity_list`.
- Rule: set what boot can set, pin every user-movable IRQ to housekeeping CPUs, and then verify with `effective_affinity_list` and two `/proc/interrupts` snapshots, because the configuration files describe intent and the counters describe fact.
- Trap: `isolcpus=2-7` alone leaves every NIC queue, timer, and IPI free to land on CPUs 2-7, and a managed IRQ (an NVMe queue, say) refuses writes to its affinity file altogether.
- Portability: Linux only; the flag syntax grew over time (`domain` is documented from v4.15, `managed_irq` from v5.6), the `/proc/irq` file set depends on kernel config, and macOS has no equivalent, which is why the lab audits a captured tree.
- When not to use it: if tail latency is not the product, if you cannot afford the idle cores, or if the workload can take a kernel-bypass or real-time route; prefer cpuset isolated partitions when you need to change the layout without a reboot.

## Mental model

```mermaid
flowchart LR
  A["boot line<br/>isolcpus= nohz_full=<br/>rcu_nocbs= irqaffinity="] --> B["housekeeping masks<br/>DOMAIN, MANAGED_IRQ,<br/>KERNEL_NOISE"]
  B --> C["unbound kthreads and<br/>workqueues leave<br/>isolated CPUs"]
  B --> D["tick, timers and RCU<br/>callbacks offloaded"]
  A --> E["irq_default_affinity"]
  E --> F["IRQs requested later<br/>start on housekeeping CPUs"]
  G["/proc/irq/N/smp_affinity_list"] --> H["irq_set_affinity<br/>user-movable IRQs only"]
  B --> I["managed IRQs avoid<br/>isolated CPUs<br/>best effort"]
  F --> J["effective_affinity_list"]
  H --> J
  I --> J
  J --> K["/proc/interrupts deltas<br/>prove or refute isolation"]
```

The boot line feeds two separate machines.
The left machine is the housekeeping masks in `kernel/sched/isolation.c`, which decide where unbound kernel work (workqueues, kthreads, timers, RCU callbacks) may run and which CPUs a managed interrupt should avoid.
The right machine is the IRQ core, which only learns about isolation through `irqaffinity=`, the default mask, your writes to `/proc/irq`, and the narrow `managed_irq` rule.
Both converge on `effective_affinity_list`, the CPU that really takes the interrupt, and the only trustworthy end of the diagram is the counter delta, because a mask can permit a CPU the hardware never uses and a stale mask can hide one it does.

## How it works

All kernel citations below are to the Linux mainline tree fetched on 2026-11-28 (its `Makefile` reported 7.4.0-rc4), plus the two older tags named where I compared them.
Kernel behavior here changes between releases; the version-sensitive facts are dated in the numbers table.

### What "noise" is and which knob owns it

`Documentation/admin-guide/cpu-isolation.rst` defines CPU isolation as leaving a CPU exclusive to a workload "without any undesired code interference from the kernel", and splits the interference into asynchronous events (interrupts, timers, scheduler preemption by workqueues and kthreads) and synchronous ones (syscalls and page faults).
Housekeeping is the work the kernel must still do, and housekeeping CPUs are the non-isolated CPUs where that work is moved.
Unbound work can simply migrate; bound (per-CPU) work needs a locked implementation (RCU callback offload), a shutdown of the feature (lockup watchdog, unreliable clocksources), or a heavyweight coping mechanism (the stopped tick).

| Noise source | Owner | Control |
| --- | --- | --- |
| Scheduler placement and load balancing | scheduler domains | `isolcpus=domain,...` at boot, or a cpuset isolated partition at run time |
| Unbound kthreads and unbound workqueues | housekeeping `DOMAIN` mask | follow the domain flag; the global workqueue cpumask in `/sys/devices/virtual/workqueue/cpumask` for the residual tick |
| Device interrupts, non-managed | IRQ core | `irqaffinity=`, `/proc/irq/default_smp_affinity`, `/proc/irq/N/smp_affinity_list` |
| Device interrupts, managed (multi-queue NVMe, many NICs) | IRQ core plus driver | `isolcpus=managed_irq,...` (best effort); not writable from user space |
| Periodic scheduler tick | tick subsystem | `nohz_full=` or `isolcpus=nohz,...`, needs `CONFIG_NO_HZ_FULL` |
| RCU callbacks | RCU | `rcu_nocbs=` (implied by `nohz_full=`); pin the `rcuo` kthreads yourself |
| Per-CPU kthreads, softirqs, IPIs | various | listed one by one in `Documentation/admin-guide/kernel-per-CPU-kthreads.rst` |
| SMI, SMT siblings, C-state exit, frequency changes | firmware and hardware | BIOS settings, `processor.max_cstate`, `nosmt` (the checklist in `cpu-isolation.rst`) |

### The `isolcpus=` parameter and its parser

The documented format is `isolcpus=[flag-list,]<cpu-list>` with flags `nohz`, `domain`, and `managed_irq`, and "domain" as the default when no flag is given (`Documentation/admin-guide/kernel-parameters.txt`, `isolcpus=`).
The parser is `housekeeping_isolcpus_setup()` in `kernel/sched/isolation.c`:

- It loops while the next character is alphabetic and strips a leading `nohz,`, `domain,`, or `managed_irq,` (each match includes the comma), accumulating flag bits.
- An unrecognized word is skipped up to the next comma with a `pr_info("isolcpus: Skipped unknown flag ...")`, unless it contains a character that is not a letter or underscore, in which case the kernel prints `isolcpus: Invalid flag` and `return 0`, discarding the entire parameter.
  So `isolcpus=managed-irq,2-7` (hyphen) does not isolate anything.
- If the loop finishes with no flag, the code sets the domain flag, so `isolcpus=2-7` means `isolcpus=domain,2-7`.
  The converse matters more: `isolcpus=nohz,2-7` and `isolcpus=managed_irq,2-7` set only those flags, with no scheduler domain isolation.
- The remainder goes to `housekeeping_setup()`, which parses it with `cpulist_parse()`, subtracts it from the possible CPUs to get the housekeeping set, and, if that set holds no present CPU, falls back to the boot CPU with the warning "must include one present CPU, using boot CPU".
- The parameter may repeat.
  On a second call, any flag already set must be given the identical CPU set, otherwise the kernel prints `nohz_full= must match isolcpus=` and ignores the whole new parameter, flags it could have set included.
  A second call that combines `nohz_full` and `domain` isolation must also leave one present CPU in neither set, or the kernel prints "must include one present CPU neither in nohz_full= nor in isolcpus=domain, ignoring setting" and drops it.
  The kernel documentation relies on this: `isolcpus=domain,2-7 isolcpus=managed_irq,1-3,5-7` gives each flag its own mask (`Documentation/core-api/irq/managed_irq.rst`).
- `isolcpus=nohz,...` is documented as equivalent to `nohz_full=`, and `nohz_full=` is a separate `__setup` that calls the same `housekeeping_setup()` with the kernel-noise flag.

The state lives in `enum hk_type` in `include/linux/sched/isolation.h`: `HK_TYPE_DOMAIN_BOOT` (inverse of the boot-time `isolcpus=`), `HK_TYPE_DOMAIN` (the same plus cpuset isolated partitions, always a subset of the boot mask), `HK_TYPE_MANAGED_IRQ`, and `HK_TYPE_KERNEL_NOISE` (the inverse of `nohz_full=` or `isolcpus=nohz`).
`HK_TYPE_KTHREAD` is an alias of the domain type, which is why a domain-isolated CPU also sheds unbound kthreads and workqueues (`cpu-isolation.rst`, "Scheduler domain isolation").
`housekeeping_update()` rewrites the `DOMAIN` mask at run time, flushes the workqueues that depend on it, and updates the unbound workqueues, the timer migration hierarchy, and kthread affinity; its caller is the cpuset code (`kernel/cgroup/cpuset.c`, when the set of isolated partition CPUs changes), which matches the enum comment that `HK_TYPE_DOMAIN` includes the cpuset isolated partitions.

The boot-time domain flag is documented as irreversible: "it's not possible to bring back a CPU to the domains once isolated through this boot time configuration", and cpusets are the dynamic alternative.
This guidance changed over time.
The `kernel-parameters.txt` of tag v4.15 marks the whole parameter "[Deprecated - use cpusets instead]", the current text no longer does, and `sched_setaffinity(2)` still calls `isolcpus` "the preferred mechanism of isolating CPUs (versus the alternative of manually setting the CPU affinity of all processes on the system)", which echoes the v4.14 text ("This option is the preferred way to isolate CPUs").
The current `cpu-isolation.rst` recommends cpuset isolated partitions for domain isolation because they are tunable at run time.

What `isolcpus=domain` guarantees is narrow.
The documentation says the target "isn't part of the load balancing", and that tasks will not migrate either from or to it unless affined explicitly.
You can still put a task there with `sched_setaffinity(2)` or a cpuset, which is exactly how your workload gets onto the CPU (see [[CPU-Affinity-and-chrt]]).
It does nothing about interrupts.

### `nohz_full=` and RCU offload

`nohz_full=<cpulist>` needs `CONFIG_NO_HZ_FULL=y`; without it `housekeeping_setup()` prints a "nohz unsupported" warning that tells you to build with `CONFIG_NO_HZ_FULL`, and ignores the parameter.
The tick stops on those CPUs "whenever possible", which means with one runnable task, and "the boot CPU will be forced outside the range to maintain the timekeeping" (`kernel-parameters.txt`, `nohz_full=`).
`Documentation/timers/no_hz.rst` adds the constraints: at least one non-adaptive-tick CPU must remain, POSIX CPU timers keep a CPU out of adaptive-tick mode, user/kernel transitions get slightly more expensive, and every CPU named in `nohz_full=` also gets its RCU callbacks offloaded as if it had been listed in `rcu_nocbs=`.
`cpu-isolation.rst` lists the same constraints plus the cost model: RCU runs locked and offloaded, kernel entry and exit pay fully ordered read-modify-write operations to keep userspace an RCU extended quiescent state, and housekeeping CPUs run a 1 Hz residual remote tick.
The isolcpus text adds that this residual tick is offloaded to workqueues, which you must affine to housekeeping through `/sys/devices/virtual/workqueue/cpumask` unless you also use the `domain` flag.
Offloaded callbacks run in `rcuo` kthreads, and `no_hz.rst` is explicit that "it is up to userspace to pin the rcuo kthreads to specific CPUs if desired" (`kernel-per-CPU-kthreads.rst` repeats it).

### The IRQ side: `/proc/irq`

`register_irq_proc()` in `kernel/irq/proc.c` builds one directory per IRQ with these files:

| File | Mode | Meaning |
| --- | --- | --- |
| `smp_affinity` | `0644`, or `0444` when user space may not set it | allowed CPUs as a hex mask |
| `smp_affinity_list` | same | allowed CPUs as a list such as `0-1,8` |
| `effective_affinity`, `effective_affinity_list` | `0444`, only with `CONFIG_GENERIC_IRQ_EFFECTIVE_AFF_MASK` | the CPUs the hardware is actually programmed to use |
| `affinity_hint` | `0444` | a driver's hint, never applied by the kernel |
| `node` | `0444` | NUMA node of the device |
| `spurious` | `0444` | spurious-interrupt statistics |

The write bit is the first thing to read.
`register_irq_proc()` adds `S_IWUSR` only if `irq_can_set_affinity_usr()` holds, and that function in `kernel/irq/manage.c` is true only when the IRQ is balanceable, its chip has an `irq_set_affinity` callback, and `irqd_affinity_is_managed()` is false.
So a `0444` `smp_affinity_list` means "the kernel will refuse", either because the interrupt is managed or because its controller has no affinity support.
`write_irq_affinity()` double-checks: for a non-writable IRQ it returns `-EPERM`, so even root gets "Operation not permitted" from the `write(2)` while the `open(2)` succeeded, and an ordinary user gets `EACCES` at open because the file mode lacks `S_IWUSR`.
This is read from `kernel/irq/proc.c` (mainline 7.4.0-rc4, as of 2026-11), not observed on a Linux run: a container mounts `/proc/irq` read-only and cannot exercise it.
That is why the lab decides "movable" from the file mode and not from the caller's uid.

The write path (`write_irq_affinity()`, shared by both files) parses with `cpumask_parse_user()` (hex mask) or `cpumask_parselist_user()` (list), rejects a mask that intersects no online CPU, and otherwise calls `irq_set_affinity()`.
The comment says why: "Do not allow disabling IRQs completely - it's a too easy way to make the system unusable accidentally".
For the empty set it calls `irq_select_affinity_usr()`, which on generic kernels returns `-EINVAL`, so the write fails.
`show_irq_affinity()` prints `irq_common_data.affinity` for `smp_affinity` and `smp_affinity_list`, but prints the pending mask instead while a move is pending, so a read right after a write can show the new request before the hardware has moved.
`irq_do_set_affinity()` then ANDs the request with `cpu_online_mask` before calling the irqchip, stores the requested mask in `irq_common_data.affinity` (that is what `smp_affinity` shows), and the chip reports the real target (that is `effective_affinity`).
If a chip does not update the effective mask the kernel prints `irq_chip %s did not update eff. affinity mask of irq %u` once.
Where the architecture cannot move the interrupt from process context, `irq_set_affinity_locked()` queues a pending move (`irqd_set_move_pending`), and `irq_move_masked_irq()` in `kernel/irq/migration.c` applies the pending mask from the interrupt path the next time the interrupt fires, rescheduling it "for the next interrupt" again when the vector cleanup is still busy (`-EBUSY`); so the move takes effect only once the interrupt fires, and you should always re-read `effective_affinity_list` after traffic.

Mask and list syntax differ in ways that bite:

- `smp_affinity_list` takes `0-1,8`; `smp_affinity` takes comma-separated 32-bit hex chunks, most significant first.
  `echo 4 > smp_affinity` means CPU 2, `echo 4 > smp_affinity_list` means CPU 4.
- `bitmap_parse()` in `lib/bitmap-str.c` documents "Each chunk defines exactly 32 bits", returns `-EOVERFLOW` for a chunk wider than 32 bits, and accepts whitespace and a trailing newline.
- The kernel prints masks through `bitmap_string()` in `lib/vsprintf.c`: 32-bit chunks, comma separated, and the top chunk is only `DIV_ROUND_UP(bits, 4)` digits wide.
  The width is `nr_cpu_ids` (`cpumask_pr_args()`), so an 8-CPU machine prints `ff` and a 40-CPU machine `ff,ffffffff`, not the zero-padded `000000ff` that `irq-affinity.rst` still shows.
  The lab's `mask` subcommand reproduces this rule.
- The kernel documentation's own example for the list form restricts an IRQ to CPUs 1024 to 1031 and notes that the mask form "would require 32 bitmasks of zero to follow the pertinent one" (`Documentation/core-api/irq/irq-affinity.rst`).

### Defaults: `irqaffinity=` and `default_smp_affinity`

An IRQ that is requested later (a module load, a hot-plugged device, a new virtual function) starts life on the default mask.
`irq_setup_affinity()` in `kernel/irq/manage.c` takes `irq_default_affinity`, unless the IRQ is managed or `IRQD_AFFINITY_SET` records an earlier user setting, and it narrows the result to the device's NUMA node when the intersection is non-empty.
So writing `/proc/irq/default_smp_affinity` changes only IRQs not yet activated; existing ones keep their masks (`irq-affinity.rst`: it "applies to all non-active IRQs").
The file is mask-only: `proc_create("irq/default_smp_affinity", ...)` has a write handler that parses hex, with no `_list` sibling, and it rejects a mask with no online CPU with `-EINVAL`.

`irqaffinity=<cpulist>` sets the same default at boot.
`irq_affinity_setup()` in `kernel/irq/irqdesc.c` always adds the boot CPU to whatever you give ("We don't want to end up with bugreports caused by random commandline masks"), and on a malformed list it clears the mask, warns `irqaffinity: incorrect CPU range, using default`, and falls back to all CPUs.
Run `irqaffinity=` for a machine that has isolated CPUs, or the first device a service loads later will put an interrupt on an isolated core.

### Managed interrupts and `isolcpus=managed_irq`

Multi-queue devices allocate "affinity managed" vectors: `irq_create_affinity_masks()` in `kernel/irq/affinity.c` spreads the queue vectors over the CPUs, marks them `is_managed`, and gives the pre and post vectors (admin queues, link events) `irq_default_affinity`.
Managed affinity is "handled entirely in the kernel and cannot be modified from user space through the /proc interfaces" (`managed_irq.rst`), and when the last CPU of a managed IRQ's mask goes offline the interrupt is shut down instead of migrated.
The motivation in the same document is vector exhaustion: an x86 CPU has 256 vectors, the kernel reserves some, and a 128-queue NVMe device on a 128-CPU system times two devices would otherwise overflow one CPU during suspend.

`isolcpus=managed_irq,<cpulist>` is therefore the only isolation knob for those interrupts.
`irq_do_set_affinity()` implements it: for a managed IRQ with housekeeping enabled it intersects the requested mask with `housekeeping_cpumask(HK_TYPE_MANAGED_IRQ)`, and if that result contains an online CPU it programs only those, otherwise it keeps the original mask.
Three consequences follow from the code and `kernel-parameters.txt`:

1. The flag does nothing for non-managed IRQs.
   Many NIC drivers allocate non-managed vectors, and those are yours to steer through `/proc/irq`.
2. It is best effort.
   A queue whose mask holds only isolated CPUs keeps that mask, and its interrupts arrive "only when tasks running on those isolated CPUs submit IO".
   The fix is to stop submitting that I/O from the isolated CPU, or to change the queue count, not to write a file.
3. The avoided CPUs stay in `smp_affinity_list`.
   If every housekeeping CPU in the mask goes offline, the interrupt moves onto an isolated one (`managed_irq.rst`).

The kernel documentation's 8-CPU QEMU example shows the effect: with `irqaffinity=0,1 isolcpus=domain,2-7 isolcpus=managed_irq,1-3,5-7`, queue interrupt 48 with mask `4-7` is served on CPU 4, and with `managed_irq,1-3,4-5,7` on CPU 6.
The lab's `cmdline` subcommand parses exactly that two-parameter form.

### What follows an interrupt

Moving the hard IRQ is not enough.

- Threaded interrupts run in `irq/N-name` kthreads; `irq_set_thread_affinity()` delegates the CPU change to the thread itself (it cannot call `set_cpus_allowed_ptr()` under the descriptor lock), and `kernel-per-CPU-kthreads.rst` tells you to "use irq affinity to force the irq threads to execute on some other CPU".
- Softirq work runs where the hard IRQ ran, or in `ksoftirqd`; the same document gives per-vector recipes, for example NET_RX needs the network interrupts and the network I/O initiation on other CPUs.
- Receive Packet Steering is off until configured: `rps_cpus` is zero by default, "in which case packets are processed on the interrupting CPU" (`Documentation/networking/scaling.rst`); if you enable it, keep isolated CPUs out of the mask, and the same page warns that a running `irqbalance` "may override any manual settings".
- IPIs (reschedule, function call, TLB shootdown) are not device interrupts and no affinity file moves them; they appear as `RES`, `CAL`, `TLB` rows in `/proc/interrupts` and are reduced by keeping other tasks and other threads of the same process off the CPU.
- `kworker` threads follow the workqueue's CPU mask, and a `WQ_SYSFS` workqueue can be confined through `/sys/devices/virtual/workqueue/*/cpumask`.
  Affinity scopes for unbound pools arrived in Linux v6.5 (`Documentation/core-api/workqueue.rst`).

### Hotplug, and what it does to your layout

Offlining a CPU migrates its interrupts.
`migrate_one_irq()` in `kernel/irq/cpuhotplug.c` returns the interrupt to any online CPU when its mask holds none, but for a managed IRQ it sets the managed-shutdown state and leaves the mask untouched.
`kernel-per-CPU-kthreads.rst` also describes the old trick of forcing a CPU offline and back online so recurring timers migrate away.
The practical rule is to finish hotplug operations before the workload starts, and to treat anything that offlines CPUs (a suspend takes all secondary CPUs offline, per `managed_irq.rst`) as a reason to re-run the audit.

### `irqbalance`

`irqbalance` is the userspace daemon that rewrites `smp_affinity` for load.
Its `cputree.c` in `setup_banned_cpus()` bans, by default, the CPUs listed in `/sys/devices/system/cpu/isolated` and `/sys/devices/system/cpu/nohz_full`, and lets `IRQBALANCE_BANNED_CPULIST` override that.
The older `IRQBALANCE_BANNED_CPUS` mask variable is "discarded" with a warning in the same function.
The man page adds `--banirq=<irqnum>`, `--banmod=<module>`, a `--policyscript` that can print `ban=true`, and `--oneshot` to run once and exit.
Two consequences deserve care.
First, in the irqbalance source I read (master, as of 2026-11) a boot-time `isolcpus=` is already banned by default, so "disable `irqbalance`" is a blunt answer to a narrower problem.
Second, the `isolated` file in the fetched kernel is computed from `HK_TYPE_DOMAIN_BOOT` (`print_cpus_isolated()` in `drivers/base/cpu.c`), so CPUs isolated at run time through a cpuset partition do not appear in it, and `irqbalance` will not ban them by default.
Ban them explicitly, or stop the daemon.

### Runtime isolation with cpusets, and what to read back

`cpuset.cpus.partition` set to `isolated` puts the partition in "an isolated state without any load balancing from the scheduler" (`Documentation/admin-guide/cgroup-v2.rst`), and the read-only root file `cpuset.cpus.isolated` lists every CPU isolated by a partition or by the boot-time `domain` flag.
`cpu-isolation.rst` ends with a full eight-CPU example (`nohz_full=7 irqaffinity=0-6 isolcpus=managed_irq,7 nosmt` plus an isolated cpuset) and a tracing recipe that enables `sched_switch` and `irq_vectors` events and reads `per_cpu/cpu7/trace`.
For measurement beyond counters, that document points to `rtla osnoise` and the `cpunoise` tool.

### What the lab models

The lab (`irqtool.sh`) is a model of these rules built from the sources above, run against a captured tree so it works on any host.
Its subcommands map one to one onto the mechanisms:

- `expand`, `mask`, `unmask`, `minus`, `inter`, `union`: list and mask arithmetic, including the kernel's chunking and top-chunk width.
- `cmdline` and `check`: the `isolcpus=` flag parser (default flag, hyphen invalidation, repeated parameters, the same-CPUs rule) plus checks for a missing `irqaffinity=`, a missing domain or `managed_irq` flag, an `irqaffinity=` that overlaps isolated CPUs, and isolation that leaves no housekeeping CPU.
- `audit`, `plan`, `apply`: classify every IRQ as `OK`, `WIDE`, `LEAK`, or `STUCK` from `smp_affinity_list`, `effective_affinity_list`, and the file mode, and (for `plan` and `apply`) fix what user space is allowed to fix.
- `delta`: the `/proc/interrupts` counter growth on chosen CPUs between two snapshots.

It does not model the pending-move path, NUMA narrowing, hotplug, the `N` and `used/group` CPU-list syntax (it reports that it cannot model them), quoting in the kernel command line, or the sub-cases of `housekeeping_setup()` that need the CPU count at boot.

## Numbers and limits

| Quantity | Value | Source and date |
| --- | --- | --- |
| Kernel tree read for this note | mainline, `Makefile` VERSION 7, PATCHLEVEL 4, EXTRAVERSION `-rc4` | git.kernel.org plain files, fetched 2026-11-28 |
| `isolcpus=` flag list (`domain`, `nohz`) first in `kernel-parameters.txt` | tag v4.15 (absent at v4.14) | file at those tags, compared 2026-11-28 |
| `isolcpus=managed_irq` first in `kernel-parameters.txt` | tag v5.6 (absent at v5.5) | same comparison |
| Residual tick on `nohz_full` CPUs | 1 Hz, run on housekeeping CPUs | `cpu-isolation.rst`, `kernel-parameters.txt`, 2026-11-28 |
| Mask chunk size | 32 bits, comma separated, most significant first | `bitmap_parse()` and `bitmap_string()`, 2026-11-28 |
| Hex digits printed for an N-CPU mask | `8 * (ceil(N/32) - 1) + ceil((N - 32 * (ceil(N/32) - 1)) / 4)` | derived from `bitmap_string()`; lab asserts 8 CPUs -> 2 digits, 40 -> 10 digits plus a comma |
| x86 interrupt vectors per CPU | 256, "the kernel reserves a subset" | `managed_irq.rst`, 2026-11-28 |
| NVMe queue example | 128 I/O queues, one vector each, two devices -> 256 vectors | `managed_irq.rst`, 2026-11-28 |
| Workqueue affinity scopes | introduced in v6.5; default scope `cache_shard` (sub-LLC shards of at most 8 cores) in the fetched tree | `workqueue.rst`, as of 2026-11 |
| `/sys/devices/system/cpu/isolated` and `nohz_full` | introduced Apr 2015; `housekeeping` Oct 2025 | `sysfs-devices-system-cpu` ABI file, 2026-11-28 |
| Largest CPU number the lab accepts | 8191 | an arbitrary guard in `cpulist.sh`, so `0-99999999` cannot spin |
| Lab fixture | 8 CPUs, CPUs 2-7 isolated, 6 IRQs: 3 OK, 1 WIDE, 1 LEAK, 1 STUCK | produced by the lab (`audit`, as asserted in `irqtool.bats`) |
| Lab delta fixture | 317 counts on CPUs 2-7 over the snapshot interval | synthetic data in `fixture.sh`, not a measurement |
| Latency or jitter figures | none | not measured here; use `rtla osnoise` or the `cpunoise` tool named in `cpu-isolation.rst` |

## Portability

The kernel features are Linux-only.
The question for a shell author is whether the audit script runs the same everywhere, so this table is about the lab scripts and the shell facts they were written around.
The lab was run under bats on the authoring Mac (macOS, `sh` resolving to GNU bash 5.3.15 in the PATH used, one-true-awk 20200816 and gawk 5.4.2 as the installed awks), twice on 2026-11-28 (the second run after lint-driven edits to the tests), and both runs passed 51 of 51 tests; the integrator's matrix decides every other row, and nothing in a "not run here" cell is claimed.
A verifier reran the worked-example subcommands once against a fresh fixture (as of 2026-11), and every output and exit status matched what is shown below.

| Shell | Status of the lab scripts | Fact the code is written around |
| --- | --- | --- |
| POSIX sh | uses only POSIX constructs (`case`, `${var%%pat}`, `$(( ))`, `read -r`, `printf`) with no `local`, no arrays, no `set -u`, no process substitution; ShellCheck accepts the scripts as `sh` | parameter expansion (POSIX.1-2024 XCU 2.6.2) and arithmetic expansion (POSIX.1-2024 XCU 2.6.4) are the only expansion forms beyond `case` patterns; the library never relies on field splitting (POSIX.1-2024 XCU 2.6.5) |
| bash as `sh` (5.3.15) | measured: 51 of 51 pass | `sh` in the authoring PATH is bash 5.3 |
| macOS bash 3.2 | not run here; the scripts avoid bash 4 features | matrix confirms `sh -c` on macOS is bash 3.2.57 in POSIX mode |
| current bash | measured as above (5.3.15) | `$((08))` fails in bash, dash, posh, and BusyBox ash (matrix), so numbers pass through `cpu_num`, which strips leading zeros as text |
| zsh (native) | not run here | native zsh does not split unquoted parameters (matrix), so the library keeps sets as strings tested with `case` and never loops over an unquoted expansion |
| zsh `--emulate sh` | not run here | splits like POSIX sh (matrix) |
| dash | not run here | `$((08))` aborts (matrix), handled as above |
| ksh93 | not run here | ksh93u+ 2012 and ksh93u+m differ on subscript evaluation (matrix); the scripts use no array subscripts |
| mksh | not run here | arithmetic is only done on small values: masks are built one hex digit at a time, so the code makes no assumption about integer width |
| yash | not run here | `<(cmd)` is not process substitution in yash (matrix); the scripts use heredocs instead |
| posh | not run here | posh aborts on an empty `"$@"` under `set -u` (matrix), so the scripts never use `set -u` |
| BusyBox ash | not run here | `busybox awk` is a two-word command; `run_awk` special-cases it rather than relying on word splitting |

| Utility | Behavior the lab depends on | Status |
| --- | --- | --- |
| `awk` (one-true-awk 20200816, gawk 5.4.2) | `-v` assignment, `FNR`, `index`, multi-key arrays, `(i, k) in arr` | measured: identical `delta` and label output |
| `awk` (mawk, BusyBox awk, original-awk 2025) | same constructs | not run here; the lab loops over `lab_awks`, so the matrix decides |
| `find -perm -200 -print` | POSIX `-perm -onum`: true when the owner write bit is set, independent of the caller's uid | measured on the macOS `find`; GNU, BusyBox, and uutils behavior not run here |
| `sort -n`, `sort -k1,1nr -k2,2` | POSIX options; `LC_ALL=C` fixes the tie order | measured on macOS `sort`; other implementations not run here |
| `/proc` and `/sys` | exist only on Linux; the live-system tests assert "reads it" on Linux and "reports its absence" elsewhere | measured on macOS (absent); Linux not run here |

## Worked example

The lab is [lab](../labs/20-isolcpus-and-irq-affinity/).
`fixture.sh` builds a fake 8-CPU host whose boot line isolates CPUs 2-7 (`isolcpus=managed_irq,domain,2-7 nohz_full=2-7 rcu_nocbs=2-7`) but sets no `irqaffinity=` and pins no IRQ, and `irqtool.sh` audits it.
`FX` below stands for the fixture directory the tests create (the real output prints the absolute path).

The classification at the heart of `irqtool.sh` is below as a simplified excerpt (the full function also prints, counts, and writes):

```sh
sc_hit=$(cpu_op inter "$sc_eff" "$PROT")      # effective CPU inside the protected set?
sc_reach=$(cpu_op inter "$sc_smp" "$PROT")    # allowed mask reaches it?
if [ -n "$sc_hit" ] && [ "$sc_mv" = yes ]; then
  sc_st=LEAK                                  # writable and landing on an isolated CPU: fix it
elif [ -n "$sc_hit" ]; then
  sc_st=STUCK                                 # read-only and landing there: managed or no chip support
elif [ -n "$sc_reach" ] && [ "$sc_mv" = yes ]; then
  sc_st=WIDE                                  # not there now, but allowed to be
else
  sc_st=OK
fi
```

`sc_mv` comes from `find "$sc_d/smp_affinity_list" -perm -200 -print`, the owner write bit that `register_irq_proc()` sets only for user-movable IRQs.

Boot parameters first:

```console
$ irqtool.sh cmdline FX
domain=2-7
managed_irq=2-7
nohz=2-7
rcu_nocbs=2-7
irqaffinity=none
$ irqtool.sh check FX
warn: irqaffinity= is not set: IRQs allocated after boot default to every CPU, including 2-7
check: 1 warning(s)
```

Then the audit, which exits 1:

```console
$ irqtool.sh audit FX
audit root=FX protected=2-7 source=sysfs
LEAK  default_smp_affinity=ff cpus=0-7 overlap=2-7
OK    irq 0 timer smp=0 eff=0 movable=no
LEAK  irq 24 eth0-TxRx-0 smp=0-7 eff=3 movable=yes
STUCK irq 25 nvme0q1 smp=2-3 eff=2 movable=no
OK    irq 26 nvme0q2 smp=0-7 eff=1 movable=no
WIDE  irq 27 ens5-rx-1 smp=0-7 eff=0 movable=yes
OK    irq 28 mlx5_comp1 smp=0-1 eff=1 movable=yes
summary: irqs=6 ok=3 wide=1 leak=1 stuck=1 default=leak
```

Read it line by line.
The default mask `ff` means a device loaded later starts anywhere.
IRQ 24 is a non-managed NIC queue sitting on isolated CPU 3 and is fixable.
IRQ 25 is a managed NVMe queue whose whole mask is `2-3`: no file write can help, only the `managed_irq` flag, a different queue count, or keeping I/O off CPU 2.
IRQ 26 is also managed, but its mask reaches housekeeping CPU 1, so `managed_irq` did its job.
IRQ 27 currently sits on CPU 0 but would be free to move onto an isolated CPU at the next rebalance, so it is `WIDE`.

`plan` prints the writes without performing them (paths shortened; the default mask is sized from the CPU count, so 8 CPUs print as `03`):

```console
$ irqtool.sh plan FX
echo 03 > FX/proc/irq/default_smp_affinity
echo 0-1 > FX/proc/irq/24/smp_affinity_list
# STUCK irq 25 nvme0q1 is not writable from user space: use isolcpus=managed_irq or change the device queue count
echo 0-1 > FX/proc/irq/27/smp_affinity_list
# plan: protected=2-7 leak=1 wide=1 stuck=1
```

`apply` performs the same writes, skips files that already hold the target, and a second run writes nothing.
On a real host the `plan` lines run as root against `/proc/irq`, and the audit is rerun afterwards, because only `effective_affinity_list` after traffic proves the move.

The counter check compares two `/proc/interrupts` snapshots on the isolated CPUs.
The fixture's second snapshot is synthetic, built so that the leaked NIC queue, the managed queue, the residual tick, and two IPIs all show up:

```console
$ irqtool.sh delta FX/proc/interrupts FX/proc/interrupts.after 2-7
delta on CPUs 2-7 between snapshots:
    200 24: eth0-TxRx-0
     60 LOC: Local_timer_interrupts
     50 25: nvme0q1
      4 RES: Rescheduling_interrupts
      3 TLB: TLB_shootdowns
total 317
```

The `LOC` line is six CPUs times ten ticks, which is the shape of a residual 1 Hz tick across ten seconds; it is the figure you want to see on a correctly configured `nohz_full` CPU.
The command exits 1 whenever the total is above zero, so a runbook can treat "any growth" as failure (see [[Runbooks-as-Tested-Scripts]]).

The mask and list arithmetic is pure shell, and its output is exactly what the kernel would print:

```console
$ irqtool.sh mask 8 0-3
0f
$ irqtool.sh mask 40 32-39,0
ff,00000001
$ irqtool.sh unmask ff,00000001
0,32-39
```

## Pitfalls

> [!warning] isolcpus without irqaffinity
> Trigger: boot with `isolcpus=2-7` and nothing else.
> Symptom: `/proc/interrupts` columns for CPUs 2-7 keep growing for NIC, disk, and timer rows, because the scheduler flag never touched an IRQ.
> Fix: add `irqaffinity=<housekeeping list>`, write `/proc/irq/default_smp_affinity` for the running system, pin each movable IRQ, and gate the result on a counter delta.

> [!warning] A flag without a scheduler domain
> Trigger: `isolcpus=nohz,2-7` or `isolcpus=managed_irq,2-7` (the kernel's own full-isolation example uses the latter together with `nohz_full=7`).
> Symptom: the scheduler still balances tasks onto those CPUs, and a second runnable task ends the single-task condition that `nohz_full` needs.
> Fix: list `domain` explicitly (`isolcpus=domain,managed_irq,2-7`) or build a cpuset isolated partition; `irqtool.sh check` warns about the missing flag.
> Source: `housekeeping_isolcpus_setup()` sets the default domain flag only when no flag was given.

> [!warning] A hyphen where the kernel wants an underscore
> Trigger: `isolcpus=managed-irq,2-7`.
> Symptom: no isolation at all and a single `isolcpus: Invalid flag managed-irq` line in `dmesg`, because a non-letter, non-underscore character makes the handler return 0 for the whole parameter.
> Fix: spell it `managed_irq`; grep `dmesg` for `Housekeeping:` and `isolcpus:` after every boot-line change, and compare `/sys/devices/system/cpu/isolated` with what you intended.

> [!warning] Writing the default mask and expecting existing IRQs to move
> Trigger: `echo 03 > /proc/irq/default_smp_affinity` on a running host.
> Symptom: nothing changes for IRQs that already exist; only IRQs requested afterwards start on CPUs 0-1.
> Fix: write each existing IRQ's `smp_affinity_list` too.
> Source: `irq-affinity.rst` ("applies to all non-active IRQs") and `irq_setup_affinity()`.

> [!warning] Writing to a managed IRQ
> Trigger: a script loops over `/proc/irq/*/smp_affinity_list` and writes `0-1` to each.
> Symptom: `Operation not permitted` (root) or `Permission denied` (others) on NVMe and multi-queue NIC vectors; a script that ignores errors reports success while those interrupts stay on isolated CPUs.
> Fix: read the file mode first, check every write's status, and use `isolcpus=managed_irq` plus a lower queue count or I/O placement for managed vectors.

> [!warning] Mask versus list
> Trigger: `echo 2 > smp_affinity_list` when you meant `smp_affinity`, or the reverse.
> Symptom: the IRQ lands on CPU 2 instead of CPU 1, or on CPU 1 instead of CPU 2, and `effective_affinity_list` shows the surprise.
> Fix: use the list file for humans and scripts; when you must write a mask, generate it (the lab's `mask NCPUS LIST`), because past 32 CPUs the comma-grouped chunks and the top-chunk width are easy to get wrong.

> [!warning] irqbalance and run-time isolation
> Trigger: isolating CPUs with a cpuset partition while `irqbalance` runs.
> Symptom: IRQs reappear on the partition's CPUs, because the daemon's default ban list comes from `/sys/devices/system/cpu/isolated` and `nohz_full`, and in the fetched kernel the `isolated` file shows only the boot-time domain isolation.
> Fix: set `IRQBALANCE_BANNED_CPULIST` (not the discarded `IRQBALANCE_BANNED_CPUS`), or ban individual IRQs with `--banirq`, or stop the daemon on that host.

> [!warning] The tick does not stop
> Trigger: `nohz_full=` on a CPU with two runnable threads, a POSIX CPU timer, an unreliable TSC that needs the watchdog, or no `CONFIG_NO_HZ_FULL`.
> Symptom: `LOC` keeps counting at the full tick rate on that CPU; with no `CONFIG_NO_HZ_FULL` the kernel logs `Housekeeping: nohz unsupported` and ignores the parameter.
> Fix: one task per CPU, no CPU timers, a stable clocksource, and check `/sys/devices/system/cpu/nohz_full` is non-empty; the `tick_stop` tracepoint (named in `cpu-isolation.rst`) says why a tick was kept.

> [!warning] Housekeeping starvation
> Trigger: isolating almost every CPU, or isolating CPUs without leaving one per NUMA node.
> Symptom: the kernel logs `Housekeeping: must include one present CPU, using boot CPU:0` (the boot CPU's number), and every offloaded RCU callback, residual tick, and unbound kthread piles onto one or two CPUs.
> Fix: keep at least one housekeeping CPU, and more on a large machine, for example one per NUMA node (`cpu-isolation.rst`).

> [!warning] Unpinned helper threads
> Trigger: a correct boot line and IRQ layout, but the `rcuo*` kthreads, `irq/N-name` threads, and workqueues are free-floating.
> Symptom: the scheduler runs them on isolated CPUs because nothing moved them, and `sched_switch` traces show unrelated tasks on the isolated CPU.
> Fix: pin `rcuo` kthreads, force threaded-IRQ affinity through the IRQ files, and set the unbound workqueue mask; see [[CPU-Affinity-and-chrt]] for the per-task tools.

> [!warning] Non-persistent writes
> Trigger: pinning IRQs by hand after login.
> Symptom: the layout disappears at the next reboot, device hot-add, driver reload, or `irqbalance` restart.
> Fix: put the durable part on the boot line, put the rest in a unit that runs `irqtool.sh apply` (or your equivalent) after the network and storage drivers load, and run the audit as a health check.

> [!warning] Leading zeros in shell arithmetic
> Trigger: a script that does `cpu=$((cpu + 1))` on a string such as `08` pulled from a list.
> Symptom: bash, dash, posh, and BusyBox ash fail with an invalid-number or arithmetic syntax error, while zsh, ksh93, and mksh silently read `08` as decimal and print 9 for `$((x + 1))`.
> Fix: strip leading zeros as text before arithmetic, as `cpu_num` does (the divergence is measured in the shell matrix, Debian 13 and Alpine 3.22; yash was not measured).

## Security and robustness

- Writing `/proc/irq/*` needs root.
  A script that does so is a privileged tool: reject a malformed CPU list before writing, never build a path from unchecked input, and never `eval` a value read from `/proc` or the command line.
- The kernel refuses the dangerous writes itself (a mask with no online CPU), but not the unwise ones: moving a timer or storage interrupt to a single busy CPU can stall I/O.
  `plan` before `apply`, and apply to a canary host first.
- Treat every write as fallible.
  The lab's `apply` counts and reports failures instead of printing success, and exits non-zero when any write failed.
  The failure branch itself is not exercised by the lab, because making a write fail portably (as root and as an ordinary user) needs privilege tricks the harness does not have.
- Isolation reduces jitter, not exposure.
  It is not a security boundary, and the boot-line choices (`nosmt` in the kernel's checklist, for instance) carry their own performance cost.
- Fail safe on a missing kernel interface: `audit` exits 2 with a clear message when `/proc/irq` is absent, and "no isolated CPUs" is a distinct, successful answer, so a fleet check cannot confuse "not applicable" with "healthy".
- A boot-line mistake is a reboot to correct.
  Keep a known-good entry in the boot loader, and read `dmesg` for the `Housekeeping:` and `isolcpus:` messages the parser prints on rejection.
- Bound every probe that can block: `/proc/interrupts` reads are fast, but a tracing session left enabled (`tracing_on`) keeps costing CPU, so end every recipe by turning it off.

## The principal's view

The decision is not "isolate or not" but "how much of the machine do I pay for determinism, and how do I know I got it".
Start from a measurement: `rtla osnoise` or `cpunoise` on the target CPU says whether the workload's p99.9 problem is kernel noise at all, and a flat profile saves the entire exercise.
If it is noise, climb the cheapest rung that fixes it:

1. Pin the thread and the IRQs (no reboot, reversible): `smp_affinity_list` and `default_smp_affinity`, with `irqbalance` banned from those CPUs.
2. Add `irqaffinity=` and `isolcpus=managed_irq` (one boot parameter set) so a driver reload or a hot-added device cannot undo step 1.
3. Isolate scheduler domains, preferably with a cpuset partition because it can change at run time, and the current kernel documentation recommends it; use `isolcpus=domain` only when the layout is fixed for the host's life.
4. Add `nohz_full` and `rcu_nocbs` only for a single-threaded, mostly-userspace loop that never makes system calls, because it taxes every kernel entry and exit and gives housekeeping CPUs a 1 Hz job per isolated CPU.
5. Past that, change the architecture (kernel-bypass networking, a real-time kernel, dedicated hardware) rather than tuning harder.

The trade-off is capacity for predictability.
Isolated cores are idle to everyone else, the boot line couples your application to a kernel version and a hardware topology (queue counts, NUMA layout, SMT), and every host in the fleet needs the same configuration or the same audit.
That last point is where the shell earns its keep: make the audit a tested script in a runbook, run it in CI against captured `/proc` trees (as the lab does), run it on the fleet after each boot and driver change, and alert on `LEAK` and `STUCK`.
When the audit logic outgrows what a POSIX shell expresses clearly (topology-aware placement, NUMA matching, many hosts), write that part in Python or Go and keep the shell for the thin edge that reads and writes `/proc`.
Use an existing tool (`irqbalance` with a ban list, or your platform's CPU manager) before writing placement logic of your own, and keep the audit regardless, because it checks results and not intentions.

## Interview questions

> [!question] L5: What does `isolcpus=2-7` do, and what does it not do?
>
> > [!success]- Answer
> > With no flag it means the `domain` flag: CPUs 2-7 are removed from the scheduler's load balancing, so tasks neither migrate onto nor off them unless affined explicitly.
> > As a side effect unbound kthreads and unbound workqueues also leave those CPUs.
> > It does not move any interrupt, stop the tick, offload RCU callbacks, or pin your workload.
> > Those need `irqaffinity=` and `/proc/irq` writes, `nohz_full=` and `rcu_nocbs=`, and `taskset` or a cpuset respectively.
> >
> > Follow-up: Which kernel parameter would you add so a driver loaded after boot does not put an interrupt on CPU 3?

> [!question] L5: What is the difference between `smp_affinity` and `smp_affinity_list`, and which would you script against?
>
> > [!success]- Answer
> > Both express the same allowed-CPU set; `smp_affinity` is comma-grouped 32-bit hex chunks and `smp_affinity_list` is a CPU list such as `0-1,8`.
> > `echo 4` means CPU 2 for the mask file and CPU 4 for the list file.
> > Script against the list file because it is readable and has no chunk or width rules; generate a mask only for `default_smp_affinity`, which has no list variant.
> >
> > Follow-up: On a 40-CPU machine, what does the kernel print for a mask of CPUs 32-39 and CPU 0?

> [!question] L6: Why do the interrupts of a NIC queue still hit an isolated CPU after you set `isolcpus=managed_irq,2-7`?
>
> > [!success]- Answer
> > The `managed_irq` flag acts only on managed interrupts, in `irq_do_set_affinity()`, and many NIC drivers allocate ordinary non-managed vectors that the flag never touches.
> > Those you steer through `/proc/irq/N/smp_affinity_list`.
> > Even for a managed vector the flag is best effort: if the queue's mask holds only isolated CPUs it is kept, and that queue fires when tasks on those CPUs submit I/O.
> >
> > Follow-up: How can you tell from the filesystem, without knowing the driver, whether an IRQ is user-movable?

> [!question] L6: A script writes `0-1` to every `smp_affinity_list` and exits 0, yet an NVMe interrupt still fires on CPU 2.
> Explain.
>
> > [!success]- Answer
> > The NVMe vectors are managed, so their affinity files are not user-writable and each write fails with `EPERM` (root) or `EACCES` (others).
> > The script ignored the status, so it reported success.
> > Check the return of every write, read the file mode first, and handle managed vectors with `isolcpus=managed_irq`, queue-count changes, or by keeping I/O submission off the isolated CPU.
> >
> > Follow-up: Which file proves where the interrupt really goes, and why can it differ from `smp_affinity_list`?

> [!question] L6: Predict the output of `irqtool.sh mask 40 32-39,0` and of `irqtool.sh unmask 4`.
>
> > [!success]- Answer
> > The first prints `ff,00000001`: a 40-CPU mask has two 32-bit chunks, the top chunk covers 8 CPUs and so prints two hex digits (`ff` for CPUs 32-39), and the low chunk has only bit 0 set (`00000001`).
> > The second prints `2`: hex `4` is bit 2, which is CPU 2, not CPU 4.
> >
> > Follow-up: Why does an 8-CPU machine print `ff` for its default mask rather than `000000ff`?

> [!question] L6: Debug this script, meant to keep IRQs off CPUs 2-7 on an 8-CPU host.
> ```sh
> #!/bin/sh
> for irq in /proc/irq/*; do
>   echo 3 > $irq/smp_affinity
> done
> ```
>
> > [!success]- Answer
> > The mask `3` is CPUs 0-1, which is right for this host, but the script has five problems.
> > The glob includes `default_smp_affinity`, so one iteration writes to a path that does not exist.
> > It ignores every write status, so managed IRQs that refuse the write look like success.
> > It never sets `default_smp_affinity`, so IRQs requested later start anywhere.
> > It writes a hard-coded mask instead of deriving the housekeeping set from the isolated list.
> > And it never reads `effective_affinity_list` or two `/proc/interrupts` snapshots afterwards, so it proves nothing.
> > A fix iterates the numeric directories, checks the write bit, writes the list file, counts failures, sets the default mask, and ends with a counter delta.
> >
> > Follow-up: What else, besides this script, can undo the result a minute later?

> [!question] L7: You are asked to guarantee jitter below a threshold on isolated CPUs across a fleet.
> What do you build?
>
> > [!success]- Answer
> > First a measurement, because a guarantee needs a metric: `rtla osnoise` or an equivalent on each CPU class, with the threshold and the percentile agreed.
> > Then a declarative layout (boot line, IRQ placement, `irqbalance` ban list, workqueue and `rcuo` masks) generated from one source per hardware class.
> > Then an audit run after every boot, driver load, and kernel change that classifies each IRQ from effective affinity and file mode and compares interrupt counters on isolated CPUs against zero, with `LEAK` and `STUCK` as alerts.
> > Roll out through a canary class, keep a known-good boot entry, and put the audit script under test with captured `/proc` trees so changes to it are checked.
> >
> > Follow-up: Which parts of the guarantee cannot be proven by software on the host, and who owns them?

> [!question] L7: When would you choose a cpuset isolated partition over `isolcpus=domain`, and when the reverse?
>
> > [!success]- Answer
> > Choose the partition when the isolated set must change without a reboot or differs between workloads: it is tunable at run time, and the current kernel documentation recommends it.
> > Choose the boot parameter when the layout is fixed, it must exist before any userspace starts, or the tooling cannot drive cgroup v2.
> > Know the visibility gap: the boot-time CPUs show in `/sys/devices/system/cpu/isolated`, partition CPUs show in `cpuset.cpus.isolated`, and tools such as `irqbalance` read the first one.
> >
> > Follow-up: What does a partition not do that `nohz_full` and `irqaffinity=` do?

> [!question] L7: A host with `nohz_full=2-7` still shows the `LOC` counter rising fast on CPU 4.
> Walk through the diagnosis.
>
> > [!success]- Answer
> > Confirm `/sys/devices/system/cpu/nohz_full` lists CPU 4 and the kernel was built with `CONFIG_NO_HZ_FULL` (otherwise the parameter is ignored with a warning in `dmesg`).
> > Then check the conditions that keep a tick: more than one runnable task on CPU 4, a POSIX CPU timer, an unreliable clocksource, and kernel entries from the workload itself.
> > Enable the `tick_stop` tracepoint, which records why the tick was retained, and compare `sched_switch` on that CPU.
> > A steady 1 Hz is the expected residual tick, so rate matters.
> >
> > Follow-up: Which housekeeping configuration must exist for that residual 1 Hz tick not to land on CPU 4?

## Related

Prerequisites: [[CPU-Affinity-and-chrt]]

Next: [[Runbooks-as-Tested-Scripts]]

See also: [[14-Low-Latency-Systems/01 - Market & Microstructure Fundamentals/Drill - 05 Diagnosing Production OS Jitter|Drill: diagnosing production OS jitter]], [[perf-from-the-Shell]], [[vmstat-iostat-and-mpstat]], [[The-proc-Filesystem]], [[Kernel Boot Parameters for Core Isolation]], [[Interrupt Routing and MSI-X Tuning]]

Across the vault: [[Lab - 05 Production Core Isolation and Jitter Measurement]].

## Further reading

- `Documentation/admin-guide/cpu-isolation.rst` (kernel.org): the definition of housekeeping, the isolation features and their costs, the checklist, and a traced full-isolation example.
- `Documentation/admin-guide/kernel-parameters.txt`, entries `isolcpus=`, `nohz_full=`, `irqaffinity=`, `rcu_nocbs=`: the normative flag syntax, and `kernel-parameters.rst` for the CPU-list grammar including `N` and `used/group`.
- `Documentation/core-api/irq/irq-affinity.rst` and `Documentation/core-api/irq/managed_irq.rst`: the `/proc/irq` interface, and the managed-interrupt rules with worked QEMU examples.
- `Documentation/timers/no_hz.rst` and `Documentation/admin-guide/kernel-per-CPU-kthreads.rst`: what the tick and RCU offload cost, and the per-kthread jitter recipes.
- `kernel/sched/isolation.c`, `kernel/irq/proc.c`, `kernel/irq/manage.c`, `kernel/irq/irqdesc.c`: the parser, the write path, the managed-IRQ housekeeping rule, and the boot default; reading them settles every question the documentation leaves open.
- `lib/bitmap-str.c` and `lib/vsprintf.c`: the mask grammar the kernel accepts and prints.
- `Documentation/admin-guide/cgroup-v2.rst`, section on `cpuset.cpus.partition` and `cpuset.cpus.isolated`: run-time isolation.
- `irqbalance.1` and `cputree.c` in the irqbalance repository: the ban list, its defaults, and the policy script.
- `sched_setaffinity(2)` in man-pages: how affinity interacts with `isolcpus`.
