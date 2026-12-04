---
type: concept
track: [sde, distinguished, low-latency, cloud-ai]
level:
status: solid
last_reviewed:
sources:
  - "https://raw.githubusercontent.com/torvalds/linux/master/kernel/module/main.c"
  - "https://raw.githubusercontent.com/torvalds/linux/master/kernel/module/kmod.c"
  - "https://raw.githubusercontent.com/torvalds/linux/master/kernel/module/procfs.c"
  - "https://raw.githubusercontent.com/torvalds/linux/master/include/linux/moduleparam.h"
  - "https://raw.githubusercontent.com/torvalds/linux/master/kernel/printk/printk.c"
  - "https://raw.githubusercontent.com/torvalds/linux/master/kernel/panic.c"
  - "https://raw.githubusercontent.com/torvalds/linux/master/include/linux/kern_levels.h"
  - "https://raw.githubusercontent.com/torvalds/linux/master/include/linux/printk.h"
  - "https://raw.githubusercontent.com/torvalds/linux/master/init/Kconfig"
  - "https://raw.githubusercontent.com/torvalds/linux/master/Documentation/ABI/testing/dev-kmsg"
  - "https://raw.githubusercontent.com/torvalds/linux/master/Documentation/admin-guide/tainted-kernels.rst"
  - "https://raw.githubusercontent.com/torvalds/linux/master/Documentation/admin-guide/sysctl/kernel.rst"
  - "https://raw.githubusercontent.com/torvalds/linux/master/Documentation/admin-guide/module-signing.rst"
  - "https://raw.githubusercontent.com/torvalds/linux/master/Documentation/admin-guide/kernel-parameters.txt"
  - "https://man7.org/linux/man-pages/man2/init_module.2.html"
  - "https://man7.org/linux/man-pages/man2/delete_module.2.html"
  - "https://man7.org/linux/man-pages/man2/syslog.2.html"
  - "https://raw.githubusercontent.com/kmod-project/kmod/master/man/modprobe.8.scd"
  - "https://raw.githubusercontent.com/kmod-project/kmod/master/man/modprobe.d.5.scd"
  - "https://raw.githubusercontent.com/kmod-project/kmod/master/man/modules.dep.5.scd"
  - "https://raw.githubusercontent.com/util-linux/util-linux/master/sys-utils/dmesg.c"
  - "https://services.nvd.nist.gov/rest/json/cves/2.0?cveId=CVE-2011-1019"
  - "https://raw.githubusercontent.com/kmod-project/kmod/master/NEWS"
  - "https://raw.githubusercontent.com/torvalds/linux/master/Makefile"
  - "https://raw.githubusercontent.com/torvalds/linux/master/kernel/module/version.c"
  - "https://raw.githubusercontent.com/torvalds/linux/master/kernel/params.c"
  - "https://raw.githubusercontent.com/torvalds/linux/master/include/linux/panic.h"
  - "https://raw.githubusercontent.com/torvalds/linux/master/include/linux/module.h"
  - "https://raw.githubusercontent.com/torvalds/linux/master/kernel/printk/internal.h"
  - "https://raw.githubusercontent.com/kmod-project/kmod/master/tools/modprobe.c"
  - "https://raw.githubusercontent.com/kmod-project/kmod/master/tools/insmod.c"
  - "https://raw.githubusercontent.com/util-linux/util-linux/master/lib/monotonic.c"
  - "https://raw.githubusercontent.com/mirror/busybox/master/util-linux/dmesg.c"
  - "https://raw.githubusercontent.com/mirror/busybox/master/modutils/modprobe.c"
  - "https://raw.githubusercontent.com/mirror/busybox/master/modutils/lsmod.c"
  - "https://pubs.opengroup.org/onlinepubs/9799919799/idx/utilities.html"
---

# Kernel Modules and dmesg

> [!summary] Claim
> A loadable kernel module enters the running kernel through one privileged system call, `finit_module(2)` or `init_module(2)`, and everything it says about success, failure, and taint ends up in a single in-kernel ring buffer that `dmesg` reads, so the shell-level skill is to read that buffer and the `/proc` and `/sys` files around it as the kernel's real error channel instead of trusting the exit status of `modprobe`.

Part of [Linux System Interfaces](README.md) in [Shell and Unix Engineering](../README.md).

## TL;DR

- Mechanism: `modprobe` resolves dependencies from `modules.dep.bin` and calls `finit_module(2)`; the kernel parses the ELF, checks version and signature, resolves symbols, taints itself if needed, runs the init function, and every step logs with `printk` into a ring buffer exposed at `/dev/kmsg`, `syslog(2)`, and `dmesg`.
- Rule: after any module failure read `dmesg` first; the errno the tool prints (`Exec format error`, `Unknown symbol in module`) is a lossy summary of a kernel log line.
- Trap: a taint is permanent for the boot; unloading a proprietary or out-of-tree module does not clear `/proc/sys/kernel/tainted`, and `dmesg -T` timestamps drift after suspend.
- Portability fact: only Linux has this model; macOS has `dmesg(8)` for its own message buffer (root only) and loads kernel extensions with `kmutil`, and there is no `/proc/modules` or `modprobe` there.
- When not to use it: do not script against `modules.dep` text or `/proc/modules` addresses, and do not use `insmod -f` or `rmmod -f` as a fix; use `modinfo`, `modprobe -n -v`, and `/sys/module` for stable facts.

## Mental model

```mermaid
flowchart LR
  subgraph US[userspace]
    MP[modprobe<br/>kmod]
    DEP[modules.dep.bin<br/>modprobe.d]
    DM[dmesg<br/>journald]
  end
  subgraph K[kernel]
    SC[finit_module<br/>delete_module]
    LM[load_module<br/>ELF, vermagic,<br/>signature, symbols]
    MOD[module init<br/>and exit]
    RM[request_module<br/>usermode helper]
    PK[printk]
    RB[(ring buffer<br/>LOG_BUF_SHIFT)]
    TN[taint mask]
  end
  MP -->|reads| DEP
  MP -->|fd, params, flags| SC
  SC -->|CAP_SYS_MODULE<br/>modules_disabled| LM
  LM --> MOD
  LM -->|license, oot,<br/>unsigned| TN
  MOD --> PK
  LM --> PK
  PK --> RB
  RB -->|/dev/kmsg<br/>syslog 2| DM
  RM -->|exec -q -- name| MP
  KSUB[subsystem needs<br/>a missing driver] --> RM
```

Userspace `modprobe` reads the dependency database and hands the kernel an open file descriptor through `finit_module`; the syscall checks `CAP_SYS_MODULE` and the one-way `modules_disabled` switch before `load_module` parses and validates the image, possibly sets taint bits, and finally runs the module's init function.
Every stage and the module itself call `printk`, which appends a record to one ring buffer, and `dmesg` or the journal reads records back through `/dev/kmsg` or `syslog(2)`.
The second path runs the other way: when a kernel subsystem wants a driver that is not loaded (the kernel documentation gives an unknown filesystem type passed to `mount(2)` as the example), `request_module` executes `modprobe -q -- NAME` as a usermode helper, which re-enters the first path.

## How it works

### The userspace tools

The `kmod` project provides `modprobe`, `insmod`, `rmmod`, `lsmod`, `modinfo`, and `depmod` as one multi-call binary family on current distributions.
`insmod` loads exactly one file and does no dependency resolution, so a module that needs symbols from another module fails with `Unknown symbol` in the kernel log.
`modprobe` looks in the module directory for the running kernel (`uname -r`), reads `modules.dep.bin` generated by `depmod`, loads dependencies first, and passes any arguments after the module name to the kernel as module parameters (kmod `modprobe.8`).
The text file `modules.dep` exists only for human reading and no kmod tool uses it; the manual page says the format may change and tells scripts to use `modinfo` (kmod `modules.dep.5`).

In names, `-` and `_` are interchangeable across all the commands, because underscore conversion happens automatically (kmod `modprobe.d.5`).
The kernel itself reports underscores in `/proc/modules` and `/sys/module`, so a script that compares names must normalise them; the lab's `modules-parse.sh norm` does exactly that.

`modprobe` reads configuration from `/etc/modprobe.d`, `/run/modprobe.d`, `/usr/local/lib/modprobe.d`, the distribution directory, and `/lib/modprobe.d` (kmod `modprobe.d.5`).
A file name seen in an earlier directory hides a same-named file in a later one, and all files are then processed in lexicographic order regardless of directory, so a file ordered later can override part of an earlier one.
The commands, with the manual's own caveats:

| Command | Effect | Caveat from the manual |
|---|---|---|
| `alias PATTERN MODULE` | Alternate name, wildcards allowed | No alias to an alias; module-internal aliases (`pci:...`) are used last |
| `blacklist MODULE` | Ignore that module's internal aliases | Does not stop a direct `modprobe NAME`; `--use-blacklist` (udev uses it) changes that |
| `mask MODULE` | Refuse loading directly or through any alias | The supported way to forbid a module |
| `options MODULE OPT` | Add parameters at every insertion | Options from alias, module, and command line are all added together |
| `install MODULE CMD` | Run a shell command instead of inserting | Discouraged, may gain a deprecation warning; use `--ignore-install` inside it to avoid recursion |
| `remove MODULE CMD` | Same, for `modprobe -r` | |
| `softdep MODULE pre: A post: B` | Optional ordering dependencies | `softdep` wins over `install` or `remove` for the same module |
| `weakdep MODULE A B` | Tell initramfs builders to include A and B | Userspace does not load them; the kernel may request them while probing |

Kernel command-line forms exist as well: `modprobe.blacklist=`, `modprobe.mask=`, and `<module>.<option>` are read by `modprobe` (kmod `modprobe.8`), while `module_blacklist=` is read by the kernel itself and refuses the load (kernel `kernel-parameters.txt`, `module_blacklist`).

### The system calls

There are three: `init_module(2)` takes an ELF image in memory, `finit_module(2)` takes a file descriptor, and `delete_module(2)` takes a name; glibc has no wrappers, so tools and the lab's `modctl.c` use `syscall(2)` (init_module(2) man page).
`finit_module` exists because the caller can then rely on where the file lives to judge its authenticity instead of a signature (init_module(2) man page).
Its `flags` are `MODULE_INIT_IGNORE_MODVERSIONS` (1), `MODULE_INIT_IGNORE_VERMAGIC` (2), and `MODULE_INIT_COMPRESSED_FILE` (4) (`include/uapi/linux/module.h`), and the kernel rejects any other bit with `EINVAL` (`SYSCALL_DEFINE3(finit_module...)` in `kernel/module/main.c`).
The kmod 34 release notes describe libkmod handing the open descriptor to the kernel so the kernel decompresses it, falling back to userspace decompression libraries only when the kernel cannot (kmod `NEWS`, 34).

Both loading calls begin with `may_init_module()`, which returns `-EPERM` unless the caller has `CAP_SYS_MODULE` and `modules_disabled` is zero (`kernel/module/main.c`, `may_init_module`).
`delete_module` performs the same test inline before it copies the name (`kernel/module/main.c`, `SYSCALL_DEFINE2(delete_module...)`).
Consequence: an unprivileged caller gets `EPERM` for any argument, including a module that does not exist and a file descriptor of -1, because the capability check precedes argument handling (in `finit_module` it even precedes the `flags` test); the lab's `modctl` is written to demonstrate this on Linux, but it has not yet been run on Linux for this note.
The error values for loading are in the man page: `ENOEXEC` for a non-ELF or wrong-architecture image, `EEXIST` when the name is already loaded, `ENOKEY` and `EBADMSG` for signature failures, `ETXTBSY` when the file is open read-write, and `EBUSY` for a symbol-resolution timeout.
`ENOKEY` is returned only when the kernel was built with `CONFIG_MODULE_SIG_FORCE`; without it an unsigned module loads and taints the kernel (init_module(2) man page).

`delete_module` follows three rules from the man page.
If other modules use this one, it fails (the source returns `EWOULDBLOCK` when `source_list` is not empty).
If the reference count is zero, the module unloads.
If the count is nonzero, `flags` decides: `O_NONBLOCK` returns an error at once, `O_NONBLOCK | O_TRUNC` forces the unload and taints the kernel with `TAINT_FORCED_RMMOD` (`R`), and the man page says that no `O_NONBLOCK` blocks the caller in uninterruptible sleep until the count drops to zero.
The current source no longer has that wait: `try_stop_module()` returns `-EWOULDBLOCK` for any nonzero count unless `try_force_unload()` succeeds, whether or not `O_NONBLOCK` is set (`kernel/module/main.c`, master 7.4-rc4, as of 2026-11).
A module that has an init function but no exit function cannot be removed unless `O_TRUNC` is given, and `O_TRUNC` is ignored if the kernel lacks `CONFIG_MODULE_FORCE_UNLOAD` (delete_module(2) man page; `kernel/module/main.c` shows the `mod->init && !mod->exit` check and `try_force_unload`).

### What `load_module` checks and taints

Without reproducing the whole function: the kernel validates the ELF header and section table (the `Invalid ELF header ...` messages in `kernel/module/main.c`), checks the version magic string unless `MODULE_INIT_IGNORE_VERMAGIC` is set (a mismatch logs `NAME: version magic 'X' should be 'Y'` and returns `ENOEXEC`, `check_modinfo()`), checks symbol CRCs when `CONFIG_MODVERSIONS` is on unless `MODULE_INIT_IGNORE_MODVERSIONS` is set (a mismatch logs `NAME: disagrees about version of symbol SYM`, `kernel/module/version.c`), resolves undefined symbols against the kernel and other loaded modules (a failure logs `Unknown symbol NAME (err N)`), applies relocations, and calls the init function.
`module_augment_kernel_taints()` then sets bits based on the module's `.modinfo` strings (`kernel/module/main.c`):

| Condition | Taint | Log line |
|---|---|---|
| No `intree` modinfo tag | `O` (`TAINT_OOT_MODULE`) | `loading out-of-tree module taints kernel.` |
| License not GPL-compatible, or no license | `P` (`TAINT_PROPRIETARY_MODULE`) | `module license 'X' taints kernel.` |
| `staging` tag | `C` (`TAINT_CRAP`) | `module is from the staging directory...` |
| Livepatch module | `K` | `tainting kernel with TAINT_LIVEPATCH` |
| `test` tag | `N` | `loading test module taints kernel.` |
| Signature absent or unverified (`CONFIG_MODULE_SIG`) | `E` (`TAINT_UNSIGNED_MODULE`) | `module verification failed: signature and/or required key missing - tainting kernel` |
| `insmod -f` style force load | `F` | none in this function; `try_to_force_load()` logs `NAME: REASON: kernel tainted.` when `CONFIG_MODULE_FORCE_LOAD` is set and otherwise refuses with `ENOEXEC` |

A module with no `MODULE_LICENSE` is treated as `unspecified` and therefore proprietary, which is why a forgotten license macro in a toy module makes `P` appear in the oops line (`module_license_taint_check`, tainted-kernels.rst bit 0 text).
The 20 global bits, their letters, and their order come from `taint_flags[]` in `kernel/panic.c`; the documentation table in `tainted-kernels.rst` matches it (as of the tree fetched 2026-11-29, which `Makefile` identified as 7.4-rc4).
`/proc/sys/kernel/tainted` is the bitmask; the oops header prints `Tainted:` with a letter or blank per bit, and bit 0 prints `G` when clear (`taint_flags[]`, `PROPRIETARY_MODULE, 'P', 'G'`).
The lab's `taint-decode.sh` reproduces that decoding.
Each module also has its own taint string, shown in parentheses as the last field of its `/proc/modules` line.

### `/proc/modules` and `/sys/module`

`m_show()` in `kernel/module/procfs.c` prints `name size`, then a space, the reference count, a space, the comma-terminated list of users, then `Live`, `Loading`, or `Unloading`, a pointer printed as `0x%px`, and, if the module is tainted, a parenthesised flag string.
The users field is `-` when empty, and the comment in the source says the trailing comma is deliberate so userspace can tell the current format from the old multi-field one.
A module with an init function and no exit function appends `[permanent],` to that field.
When the reader may not see kernel addresses (`kallsyms_show_value` is false for the opener's credentials), the address prints as zero, so an unprivileged `lsmod` shows zeros and the lab fixture does too.
The module's size is `module_total_size`, not the file size.
`lsmod` is a formatting wrapper over this file; `/sys/module/NAME/refcnt` and `/sys/module/NAME/holders/` give the same facts per module in a form that does not need column parsing, and `refcnt` is a `0444` attribute (`kernel/module/main.c`, `modinfo_refcnt`).
A directory under `/sys/module` is not proof of a loadable module: built-in code with parameters appears there too (`param_sysfs_builtin()` and `version_sysfs_builtin()` in `kernel/params.c`).

### Autoloading

`request_module()` is what makes a `mount(2)` of a filesystem whose module is not yet loaded work (`sysctl/kernel.rst`, `modprobe`).
In `kernel/module/kmod.c`, `__request_module` formats the name into a buffer of `MODULE_NAME_LEN` bytes (returning `-ENAMETOOLONG` if it does not fit), calls the `security_kernel_module_request` LSM hook, takes a semaphore, and executes the helper named by `modprobe_path` with the argument vector `modprobe -q -- NAME` and a fixed environment of `HOME=/`, `TERM=linux`, and `PATH=/sbin:/usr/sbin:/bin:/usr/bin`.
The semaphore allows `MAX_KMOD_CONCURRENT` (50) simultaneous helpers; if all 50 are busy for `MAX_KMOD_ALL_BUSY_TIMEOUT` (5) seconds the request fails with a rate-limited warning, which the source attributes to a probable recursive module dependency loop.
Duplicate requests for the same name are collapsed (`kmod_dup_request_exists_wait`).
The kernel's own comment states that a successful return does not mean the service is available, because the module may have unloaded again after an init error.

`/proc/sys/kernel/modprobe` holds the helper path (default from `CONFIG_MODPROBE_PATH`, normally `/sbin/modprobe`).
Setting it to the empty string disables autoloading completely: the kernel runs no helper and skips the LSM hook (`sysctl/kernel.rst`, `modprobe`, and `if (!modprobe_path[0]) return -ENOENT;` in the source).
The same document says this sysctl affects only autoloading and not explicit insertion, and it shows a wrapper script that logs every request, which is the standard way to find out which process triggers which module.

### One-way switches

`kernel.modules_disabled` is registered with `proc_dointvec_minmax` and both minimum and maximum equal to one, so the only legal write is `1`; the source comment says it handles "only a transition from default 0 to 1" (`kernel/module/main.c`).
After it is set, modules can be neither loaded nor unloaded until reboot, and the documentation suggests pairing it with `kexec_load_disabled` (`sysctl/kernel.rst`).
The `nomodule` boot parameter sets the same variable early (`core_param(nomodule, modules_disabled, bint, 0)`).
Signature enforcement is a build option (`CONFIG_MODULE_SIG_FORCE`) or the `module.sig_enforce=1` boot parameter (`module-signing.rst`).
Details of the sysctl interface itself are in [[sysctl-and-proc-sys]].

### The kernel log

`printk` messages carry a level written as a `KERN_SOH` byte (`\001`) followed by a digit: `KERN_EMERG` 0, `ALERT` 1, `CRIT` 2, `ERR` 3, `WARNING` 4, `NOTICE` 5, `INFO` 6, `DEBUG` 7 (`include/linux/kern_levels.h`).
Records go into a lockless ring buffer sized by `CONFIG_LOG_BUF_SHIFT`, default 17 (128 KiB), range 12 to 25 (`init/Kconfig`), raised at boot by `log_buf_len=` and, on large machines, by a per-CPU term controlled by `CONFIG_LOG_CPU_MAX_BUF_SHIFT`.
When the buffer is full the oldest records are overwritten whole; there are never partial records (`dev-kmsg` ABI document).
The `printk` sysctl holds four integers: `console_loglevel`, `default_message_loglevel`, `minimum_console_loglevel`, and `default_console_loglevel`; a message is sent to the console only if its level is numerically below `console_loglevel` (`sysctl/kernel.rst`, and `console_loglevel` tests in `printk.c`).
Console level never affects the ring buffer: every record is stored, and the level only decides what also appears on the console.

There are three readers.

1. `/dev/kmsg` (since Linux 3.5) returns one record per `read(2)` in the form `pri,seq,usec,flags;text`, where `pri` is facility times 8 plus level, `seq` is a 64-bit sequence number, `usec` is a monotonic timestamp in microseconds, and `flags` is `-` or `c` for a fragment; a leading space marks a continuation line carrying `KEY=VALUE` context (ABI document).
   Readers are independent because the read position is kept per open file, not in the kernel.
   If the reader falls behind and records are overwritten, the next `read` returns `-EPIPE` and the position jumps to the oldest remaining record, and the gap is computable from the sequence numbers.
   In `devkmsg_read` the position is advanced before the size check, so a buffer smaller than the record fails with `EINVAL` and that record is consumed and lost to this reader.
   Seeking supports only `SEEK_SET 0`, `SEEK_END 0`, and `SEEK_DATA 0` (after the last clear).
2. `syslog(2)` (`klogctl`) has the actions `READ`, `READ_ALL`, `READ_CLEAR`, `CLEAR`, `CONSOLE_OFF`, `CONSOLE_ON`, `CONSOLE_LEVEL`, `SIZE_UNREAD`, and `SIZE_BUFFER`, numbered 2 to 10 in the syslog(2) man page (0 and 1 are the no-op `CLOSE` and `OPEN`).
   It exists for compatibility with the original `/proc/kmsg` consumer, which is a single-reader interface that consumes records.
3. `dmesg` from util-linux reads `/dev/kmsg` by default and uses `syslog(2)` when told to (`-S`) or when `/dev/kmsg` cannot be used (`dmesg.c`, `DMESG_METHOD_KMSG` and `DMESG_METHOD_SYSLOG`).
   It prints `[%5ld.%06ld]` stamps; with `-T` it computes wall-clock time as boot time plus the total time suspended so far (`CLOCK_BOOTTIME` minus `CLOCK_MONOTONIC`, `get_suspended_time()` in util-linux `lib/monotonic.c`) plus the record's monotonic stamp (`record_time()` in `dmesg.c`, master as of 2026-11), and its own help text warns that suspend and resume make `ctime` and `iso` timestamps inaccurate.
   `-w` follows, `-x` decodes facility and level to names, `-l` filters by level, `-C` clears, and `--since` and `--until` select by time (`dmesg.c` option table).

Writing to `/dev/kmsg` injects a record.
A `<N>` prefix gives priority and facility, with the low three bits the level and the rest the facility; if no facility is given, or the facility is 0, the kernel forces `LOG_USER` (1) so that a userspace line can never be mistaken for a kernel line (`devkmsg_write` in `printk.c`, and the ABI document).
Writes are rate limited per open file unless `printk_devkmsg` is `on`, and an `off` setting makes opening fail with `EPERM` (`devkmsg_open`, `devkmsg_write`, and `sysctl/kernel.rst`).
Reading is gated by `check_syslog_permissions`: with `dmesg_restrict` set, `CAP_SYSLOG` is required; with it clear, `READ_ALL` and `SIZE_BUFFER` are open to everyone and every other action needs privilege (`syslog_action_restricted` in `printk.c`; the man page records that before Linux 2.6.37 the check was `CAP_SYS_ADMIN` and still lists `CAP_SYS_ADMIN` as a deprecated alternative, but `check_syslog_permissions` in master tests only `CAP_SYSLOG`, as of 2026-11).
The default of `dmesg_restrict` comes from `CONFIG_SECURITY_DMESG_RESTRICT`.
`kptr_restrict` separately controls the `%pK` format; at 0 pointers are hashed, at 1 they are zeroed unless the reader has `CAP_SYSLOG` and matching real and effective ids, and at 2 always zeroed (`sysctl/kernel.rst`).

Ordering with the rest of the system is covered elsewhere: how the journal ingests `/dev/kmsg` is in [[journald]], when modules load during boot is in [[initramfs-and-Boot-Scripts]], the capability model behind `CAP_SYS_MODULE` and `CAP_SYSLOG` is in [[Linux-Capabilities]], and tracing the syscalls themselves is in [[System-Calls-and-strace]].

## Numbers and limits

| Quantity | Value | Source and date |
|---|---|---|
| Module name buffer `MODULE_NAME_LEN` | `64 - sizeof(unsigned long)`: 56 bytes on 64-bit, 60 on 32-bit, including the NUL | `__MODULE_NAME_LEN` in `include/linux/moduleparam.h`, aliased as `MODULE_NAME_LEN` in `include/linux/module.h`, master, 2026-11 |
| Concurrent autoload helpers | 50 (`MAX_KMOD_CONCURRENT`) | `kernel/module/kmod.c`, master, 2026-11 |
| Autoload all-busy timeout | 5 seconds | `kernel/module/kmod.c`, master, 2026-11 |
| Default log buffer | `CONFIG_LOG_BUF_SHIFT` 17 = 128 KiB; allowed 12 to 25 | `init/Kconfig`, master, 2026-11 |
| Historic `LOG_BUF_LEN` | 4096, then 8192 (1.3.54), then 16384 (2.1.113), configurable since 2.4.23 and 2.6 | syslog(2) man page |
| Log levels | 0 to 7; console level minimum 1; `CONSOLE_LOGLEVEL_MOTORMOUTH` 15 | `kern_levels.h`, `printk.h`, master, 2026-11 |
| Taint bits | 20 (bits 0 to 19) | `kernel/panic.c`, master 7.4-rc4, 2026-11 |
| `printk_ratelimit` / burst | 5 seconds / 10 messages | `sysctl/kernel.rst`, master, 2026-11 |
| `finit_module` flags | 1, 2, 4 | `include/uapi/linux/module.h`, master, 2026-11 |
| `/dev/kmsg` records per `read(2)` | exactly one | ABI document, kernel 3.5 |
| Lab tests | 24 tests; all 24 pass on the macOS host with `LAB_SHELL=/bin/sh` (bash 3.2.57) and under every shell of both matrix images | produced by the lab and `run-matrix.sh`, 2026-12-04 |

The `/dev/kmsg` sequence number is 64-bit, so a counter wrap is not a practical concern.
The timestamp is a different matter for a shell decoder: mksh integers are 32-bit, so `$((100000123456 / 1000000))` is `1215` there and `100000` in every other matrix shell (lab `kmsg: shell arithmetic on a microsecond timestamp wraps in mksh ...`).
The lab's decoder therefore splits the microsecond field as a string (the last six digits are the fraction), and a test confirms `100000123456` prints as `[100000.123456]` under every shell (the shell matrix, 2026-12-04).
Its sequence-gap check still uses arithmetic, so under mksh it is exact only while sequence numbers stay below 2^31.

## Portability

| Platform or shell | Behavior | Evidence |
|---|---|---|
| Linux (kmod and util-linux) | Everything in this note | Kernel and util-linux sources fetched 2026-11-29 |
| macOS | `dmesg(8)` "displays the contents of the system message buffer" and needs root; `kextstat` and `kmutil` exist; no `/proc`, no `modprobe` | `man dmesg` and `command -v` on the macOS host, 2026-11-29 |
| macOS host, lab | `live-probe.sh` prints `platform=not-linux`; `modctl` prints `platform=not-linux`; 24 of 24 tests pass under `/bin/sh` (bash 3.2.57) | the lab, 2026-12-04 |
| Linux container (OrbStack, Debian 13 and Alpine 3.22 images) | `live-probe.sh` prints `kmsg=absent` because the container has no `/dev/kmsg`, and `modules=0`; unprivileged `modctl delete` and `modctl finit` print `ret=-1 errno=EPERM` | the shell matrix, 2026-12-04 |
| POSIX sh | The lab scripts use only `read -r`, parameter-expansion trimming, `case`, and arithmetic expansion; `mktemp` is used by `modules-parse.sh unload-order` and is not a POSIX utility | POSIX.1-2024 has no `utilities/mktemp.html` page (HTTP 404 at pubs.opengroup.org, 2026-11-29); `mkstemp()` and `mkdtemp()` are functions only |
| bash 3.2 to 5.3, dash, ksh93, mksh, yash, posh, BusyBox ash, zsh | All 24 tests pass; the one difference the lab hit is mksh's 32-bit arithmetic, which the decoder avoids for timestamps | `run-matrix.sh` in both images, 2026-12-04 |
| zsh (native) | Native zsh does not field split unquoted expansions, so the scripts never rely on `set -- $var`; header splitting uses `${x%%,*}` trimming | Measured in the shell matrix; not run here |
| posh | posh 0.14.1 aborts on an empty `"$@"` under `set -u`; the scripts do not use `set -u` | Measured in the shell matrix |
| Utilities | `tr`, `cut`, `grep`, `cat` used with POSIX options only | Lab, macOS host; other implementations not run |
| BusyBox `dmesg`, `modprobe`, `lsmod` | Exist as applets with fewer options: `dmesg [-cr] [-n LEVEL] [-s SIZE]` reads through `klogctl` (`syslog(2)` action 3, or 4 with `-c`), not `/dev/kmsg`, so it has no `-T`, `-w`, `-x`, or `-l`; full `modprobe` takes `-a -l -r -D -b` (`-b` applies the blacklist); `lsmod` takes no options | BusyBox master `util-linux/dmesg.c`, `modutils/modprobe.c`, `modutils/lsmod.c` (GitHub mirror), 2026-11-29 |

The kernel side is not portable across Unix kernels at all; the shell side differs only in whether `/proc/modules` exists.
A script that must run on both should test `uname -s` first, which is what `live-probe.sh` does.

## Worked example

The [lab](../labs/12-kernel-modules-and-dmesg/) has five probes and one bats file.
`kmsg-decode.sh` turns `/dev/kmsg`-format records into `facility.level [sec.usec] text`, reports lost records from sequence gaps, filters by level, and never expands escapes.
This is the lab's decoder loop, a simplified excerpt that leaves out the facility and level name tables and the argument handling:

```sh
while IFS= read -r line; do
  case $line in
    ' '*)
      [ "$show" -eq 1 ] && printf '    %s\n' "${line# }"
      continue
      ;;
    *) ;;
  esac
  head=${line%%\;*}
  text=${line#*\;}
  pri=${head%%,*}
  rest=${head#*,}
  seq=${rest%%,*}
  rest=${rest#*,}
  usec=${rest%%,*}
  rest=${rest#*,}
  flags=${rest%%,*}
  level=$((pri & 7))
  facility=$((pri >> 3))
  if [ -n "$prev" ] && [ "$seq" -gt "$((prev + 1))" ]; then
    printf -- '-- lost %d records --\n' "$((seq - prev - 1))"
  fi
  prev=$seq
  ...
done
```

The fixture is the example from the kernel's `dev-kmsg` ABI document plus three records of the lab's own; running `kmsg-decode.sh fixtures/kmsg.txt` printed (captured on the macOS host, 2026-11-29):

```
kern.debug [    0.424069] pci_root PNP0A03:00: host bridge window [io  0x0000-0x0cf7] (ignored)
    SUBSYSTEM=acpi
    DEVICE=+acpi:PNP0A03:00
-- lost 178 records --
kern.info [    5.140900] NET: Registered protocol family 10
daemon.info [    5.690716] udevd[80]: starting version 181
-- lost 4 records --
kern.warn [    5.700000] fragment one (fragment)
-- lost 4 records --
kern.err [   12.000123] usb 1-1: device descriptor read/64, error -71
```

With `-l 3` only the `err` record survives, but the three gap markers remain because they are computed before filtering.
`modules-parse.sh unload-order fixtures/proc-modules.txt nf_conntrack` printed the removal order, users first:

```
xt_nat
nf_nat
xt_conntrack
nf_conntrack
```

`taint-decode.sh 4609` prints `Tainted: P        W  O       ` followed by `0 P proprietary module`, `9 W warning`, and `12 O out-of-tree module`, matching the example in `tainted-kernels.rst` (the lab asserts this exactly).
The Linux-only probes are `live-probe.sh` and `modctl.c`; their output below was captured in the Debian matrix image as the unprivileged `lab` user (2026-12-04), and the errno lines agree with the source (`may_init_module()` runs before argument handling):

```
$ ./modctl delete nosuchmod   # Linux container, unprivileged
ret=-1 errno=EPERM
$ ./modctl finit               # Linux container, unprivileged
ret=-1 errno=EPERM
$ ./live-probe.sh
platform=linux
modules_disabled=0
dmesg_restrict=1
printk=7 4 1 7
tainted=0
kmsg=absent
modules=0
modules_without_sysfs_dir=0
```

On Linux `live-probe.sh` prints `platform=linux`, then `modules_disabled=`, `dmesg_restrict=`, `printk=` (four integers), `tainted=`, `kmsg=open-ok`, `kmsg=open-denied`, or `kmsg=absent` (a container without the device), `modules=`, and `modules_without_sysfs_dir=`; the values depend on the machine, and the test asserts their shape and that `kmsg=` agrees with an independent `open` in the test itself.

## Pitfalls

> [!warning] `insmod` of a module with dependencies
> Trigger: `insmod ./foo.ko` where `foo` uses symbols exported by another module.
> Symptom: `insmod: ERROR: could not insert module ./foo.ko: Unknown symbol in module`; the real cause is a line like `foo: Unknown symbol bar_init (err -2)` in `dmesg` (`kernel/module/main.c` prints that format).
> Fix: use `modprobe` after `depmod -a`, or load dependencies by hand in `modinfo -F depends` order; read `dmesg | tail` before anything else.

> [!warning] `rmmod` fails with "in use" for two different reasons
> Trigger: `rmmod nf_conntrack` while `nf_nat` is loaded, or while a process holds the module.
> Symptom: the first is `EWOULDBLOCK` because the module has users in `source_list` (the `users` column in `/proc/modules`); the second is a nonzero `refcnt`, which in current kernels also returns `EWOULDBLOCK` (`try_stop_module()`); a module with an init and no exit function gives `EBUSY` (delete_module(2) man page).
> Fix: unload the users first (the lab's `unload-order` does this walk), find the holder with `ls /sys/module/NAME/holders` and `lsof`, and never reach for `rmmod -f` (`O_TRUNC`), which taints with `R` (delete_module(2) man page).

> [!warning] Blacklisting does not block `modprobe NAME`
> Trigger: `blacklist floppy` in `/etc/modprobe.d/x.conf`, then a script or service runs `modprobe floppy`.
> Symptom: the module loads anyway; the manual says `blacklist` only drops the module's internal aliases unless `--use-blacklist` is passed (kmod `modprobe.d.5`).
> Fix: use `mask floppy` to forbid it, or `install floppy /bin/false`, and verify with `modprobe -c | grep floppy` and `modprobe -n -v floppy`.

> [!warning] Wall-clock timestamps from `dmesg -T`
> Trigger: a laptop or VM that has been suspended, then `dmesg -T` to place an event.
> Symptom: records logged before a suspend print too late by the suspend time that followed them, because the kernel stamps records with a monotonic clock that stops during suspend and current `dmesg` adds one correction, the total time suspended so far, to every record; records after the last resume come out right; util-linux's own help says `-T` "may be inaccurate" and that suspend and resume break `ctime` and `iso` stamps (`dmesg.c` `record_time()`, `lib/monotonic.c` `get_suspended_time()`, master as of 2026-11).
> Fix: correlate on the monotonic `[sec.usec]` stamp or on the journal's own timestamps, and treat `-T` as approximate.

> [!warning] A shrinking read buffer on `/dev/kmsg`
> Trigger: a reader that calls `read(2)` on `/dev/kmsg` with a buffer smaller than one record, or one that falls behind a busy writer.
> Symptom: `EINVAL` for the small buffer, and the record is skipped for this reader because the position moves first; `EPIPE` when records were overwritten (`devkmsg_read` in `printk.c`).
> Fix: use a buffer of at least the maximum record size (the source allocates `PRINTK_MESSAGE_MAX` for its own copy), treat `EPIPE` as "continue and count the gap from `seq`", and never loop forever on `EINVAL`.

> [!warning] A taint hides the next bug report
> Trigger: loading any out-of-tree or unsigned module on a production host, then hitting an unrelated oops.
> Symptom: `Tainted: P W O` or `E` in every later oops header and `/proc/sys/kernel/tainted` nonzero; upstream developers "often ignore" reports from tainted kernels (`tainted-kernels.rst`), and unloading the module does not clear it.
> Fix: record the value at boot and after each load (`taint-decode.sh --live`), reproduce on a clean boot before filing, and sign or upstream the module.

> [!warning] Parsing `lsmod` or `/proc/modules` addresses
> Trigger: scripts that read column 6 of `/proc/modules` as an address, or run as non-root and compare it.
> Symptom: all zeros for an unprivileged reader (`kallsyms_show_value` false, `procfs.c`); and a script that splits on spaces breaks when a taint string such as `(PO)` is present as an extra field.
> Fix: use `modinfo` and `/sys/module` for facts; if you must parse, read exactly six fields and treat the rest as optional.

## Security and robustness

The module system calls are the largest single capability in the kernel: `CAP_SYS_MODULE` is equivalent to arbitrary kernel code execution, and `may_init_module()` plus the `modules_disabled` ratchet are the only in-kernel gates besides signatures (`kernel/module/main.c`).
After provisioning, set `kernel.modules_disabled=1` on hosts whose driver set is fixed; because the sysctl accepts only `1`, an attacker with root cannot turn it back off, and a reboot is the only reset.
Enable signature enforcement (`CONFIG_MODULE_SIG_FORCE` or `module.sig_enforce=1`) so an unsigned module is refused with `ENOKEY` instead of loading with an `E` taint (`module-signing.rst`, init_module(2) man page).

Autoloading widens the attack surface because an unprivileged action can trigger a load.
CVE-2011-1019 (NVD record fetched 2026-11-29) describes `dev_load` in `net/core/dev.c` before 2.6.38 letting a local user with `CAP_NET_ADMIN` load arbitrary modules without `CAP_SYS_MODULE`; the fix class is to restrict which names an unprivileged path may request, and the operational mitigation is `kernel.modprobe` set to the empty string on hosts that never need autoload, or `mask` entries for modules that should never load (kernel `kernel.rst`, kmod `modprobe.d.5`).
The usermode helper path is itself a root-execution hook: whoever can write `/proc/sys/kernel/modprobe` controls what the kernel runs as root on the next autoload request, so treat that file like any other root-only control (`kernel.rst` shows exactly this writable-wrapper technique for debugging).

The kernel log leaks kernel addresses and layout.
`dmesg_restrict=1` limits reading to `CAP_SYSLOG`, and `kptr_restrict` controls `%pK`; the kernel documentation warns that `%pK` is checked at `read()` time and calls it a temporary solution (`kernel.rst`).
In containers, the log is the host's: do not mount `/dev/kmsg` into an untrusted container, because a reader sees the whole host log and a writer can inject lines (although injected lines carry facility `user`, never `kern`, by design).
A log consumer must treat message text as untrusted: the kernel escapes non-printable characters and backslash as `\xNN` in `/dev/kmsg` output (ABI document), and the lab's decoder keeps those escapes literal rather than expanding them, which is the safe default for anything that ends up on a terminal.

Robustness for scripts:

- After `modprobe`, check the state you wanted (`[ -d /sys/module/NAME ]`) instead of `$?` alone, because the kernel's own comment says a successful request does not mean the module is still loaded.
- `modprobe` returns success when the module is already loaded; use `--first-time` when a script needs to know it actually did something (kmod `modprobe.8`).
- Save `dmesg` output around a failing load with a bounded `dmesg | tail -n 50`, since the ring is small and busy hosts overwrite it in seconds.

## The principal's view

The decision is how much of the module and log machinery a service may depend on.
For a fleet, the right default is a fixed module set loaded in the initramfs or early boot, signature enforcement on, `modules_disabled=1` after boot, and `dmesg_restrict=1`, which turns the kernel from a dynamic loader into a static image and removes the whole class of "load a module to escalate".
The cost is operational: hot-fixing a driver now needs a reboot, DKMS-built out-of-tree drivers need a signing key and a pipeline, and a bad `modules_disabled` write cannot be undone.
For development and CI machines the opposite is right, and a taint is expected.

For observability, the kernel log is a bounded, lossy, per-boot buffer; durable collection belongs to the journal ([[journald]]) or a log shipper reading `/dev/kmsg` with sequence-gap accounting, not to a cron job calling `dmesg`.
If you need to know that something happened, count `seq` gaps and alert on them; if you need to explain why, keep the surrounding records.
Prefer `modinfo`, `/sys/module`, and `/sys/module/NAME/holders` over parsing `lsmod` or `modules.dep`, and prefer a small C or Python program with `finit_module` only when you control the whole path, because the kmod tools already handle compression, signatures, aliases, and softdeps.
When a problem is not a module problem (a device node missing, a firmware blob absent) the module loaded fine and the evidence is a later line in the same `dmesg`, so read forward from the load.

## Interview questions

> [!question] L5: A `modprobe foo` prints "Exec format error". Where do you look and why?
>
> > [!success]- Answer
> > The kernel returned `ENOEXEC` from `finit_module`, and kmod's `modprobe` prints `strerror(ENOEXEC)`, which is that string (`tools/modprobe.c`; `insmod` maps the same errno to "Invalid module format", `tools/insmod.c`).
> > The specific reason is only in the kernel log, so run `dmesg | tail`.
> > Causes that return `ENOEXEC` in `kernel/module/main.c` include a version-magic mismatch (`NAME: version magic 'X' should be 'Y'`, `check_modinfo()`), a `module_layout` CRC disagreement (`check_modstruct_version()`), any `Invalid ELF ...` header or section message, and a forced load refused because `CONFIG_MODULE_FORCE_LOAD` is off (`try_to_force_load()`).
> > An ordinary symbol-version mismatch is different: it logs `NAME: disagrees about version of symbol SYM` (`kernel/module/version.c`) and `Unknown symbol SYM (err -22)`, and the call fails with `EINVAL` ("Invalid argument"), not `ENOEXEC`.
> > Also run `modinfo foo` to compare `vermagic` with `uname -r`.
> >
> > Follow-up: Which flags let `modprobe` ignore those checks, and why are they dangerous?

> [!question] L5: What does a `Tainted: P W O` line mean, and does unloading the module clear it?
>
> > [!success]- Answer
> > Bit 0 `P` is a proprietary module, `W` is a warning, and `O` is an out-of-tree module.
> > No: the kernel stays tainted after the cause is undone, because it can no longer be trusted to have been in a known state.
> > Read `/proc/sys/kernel/tainted` for the bitmask.
> >
> > Follow-up: Which bit means an unsigned module was loaded, and what does it change in bug triage?

> [!question] L6: Predict the output of `sh taint-decode.sh 4609`.
>
> > [!success]- Answer
> > The first line is `Tainted: ` followed by 20 characters: `P`, eight blanks, `W`, two blanks, `O`, seven blanks.
> > Then three reason lines for bits 0, 9, and 12.
> > 4609 is 4096 + 512 + 1, so the bits set are 12, 9, and 0.
> >
> > Follow-up: Why does a clear bit 0 print `G` instead of a blank?

> [!question] L6: Debug this script: it unloads a module and reports success, but the module is still loaded.
>
> ```sh
> #!/bin/sh
> modprobe -r -q nf_nat
> echo "unloaded"
> lsmod | grep -q nf_nat || echo "gone"
> ```
>
> > [!success]- Answer
> > `-q` suppresses the error message but not the exit status, and the script never checks `$?`, so "unloaded" prints even on failure.
> > `modprobe -r` fails if another module (for example `xt_nat`) uses `nf_nat`, which `/proc/modules` shows in the users column.
> > Check the status, read `dmesg`, and remove users first.
> > Test state with `[ -d /sys/module/nf_nat ]` rather than `lsmod | grep`, which can also match `nf_nat_ftp`.
> >
> > Follow-up: What errno does `delete_module` return in each failing case?

> [!question] L6: Why does a blacklisted module still load?
>
> > [!success]- Answer
> > `blacklist` only tells `modprobe` to ignore that module's internal aliases (the ones udev uses to autoload by device ID).
> > A direct `modprobe NAME` ignores it unless `--use-blacklist` is given.
> > Use `mask` or `install NAME /bin/false`, or `module_blacklist=` on the kernel command line, which the kernel itself enforces.
> >
> > Follow-up: Which of these also stops an autoload triggered by `request_module`?

> [!question] L7+: Design the least-privilege module policy for a fleet of identical servers.
>
> > [!success]- Answer
> > Build the driver set into the image or load it from the initramfs, and enable `CONFIG_MODULE_SIG_FORCE`.
> > Set `kernel.modprobe` to the empty string if no autoload is needed, then `kernel.modules_disabled=1` at the end of boot.
> > Set `dmesg_restrict=1` and `kptr_restrict=2` so a compromised unprivileged service cannot learn kernel addresses.
> > Accept that driver updates need a reboot, and ship logs off-box because the ring buffer is small.
> > Verify in CI by booting the image and asserting `/proc/sys/kernel/modules_disabled` is 1 and `finit_module` returns `EPERM` for root.
> >
> > Follow-up: What breaks if a container runtime needs to load a network module on first use?

> [!question] L7+: How would you build a lossless kernel-log shipper, and what does `seq` give you?
>
> > [!success]- Answer
> > Read `/dev/kmsg` with a buffer larger than any record, one record per `read`, and persist the last `seq`.
> > A jump in `seq` between consecutive records is the exact number of lost records (the lab prints `-- lost N records --`); `EPIPE` signals an overwrite and resets the position.
> > On restart, reopen and skip to the stored `seq`, accepting that records older than the ring are gone.
> > `/proc/kmsg` is a single consuming reader, so it cannot be shared with another consumer.
> >
> > Follow-up: What does `SEEK_DATA` do after `dmesg -C`?

> [!question] L7+: Why can an unprivileged `modprobe`-like helper trigger code in kernel space at all?
>
> > [!success]- Answer
> > It cannot load a module directly: both `init_module` calls check `CAP_SYS_MODULE` first.
> > But kernel code on its behalf (opening a socket of an unloaded family, `mount` of an unknown filesystem) calls `request_module`, which runs `/sbin/modprobe` as root via the usermode helper.
> > That path is why CVE-2011-1019 mattered: `dev_load` let `CAP_NET_ADMIN` reach arbitrary names.
> > Mitigations are masks, an empty `kernel.modprobe`, and `modules_disabled`.
> >
> > Follow-up: Does `modules_disabled=1` stop the helper from being spawned?

> [!question] L5: What is the difference between `lsmod` and `/sys/module`?
>
> > [!success]- Answer
> > `lsmod` formats `/proc/modules`, whose layout is a text format with an optional taint field.
> > `/sys/module/NAME` gives per-module attributes such as `refcnt` and `holders/`, one value per file.
> > `/sys/module` presence alone is not proof of a loadable module, because built-in code with parameters also gets a directory there (`param_sysfs_builtin()` in `kernel/params.c`); `/proc/modules` is the list of loaded modules.
> >
> > Follow-up: Which file lists exactly the modules the kernel has loaded?

## Related

Prerequisites: [[sysctl-and-proc-sys]]
Next: [[initramfs-and-Boot-Scripts]]
See also: [[journald]], [[Linux-Capabilities]], [[System-Calls-and-strace]], [[seccomp]], [[Init-Systems-SysV-and-systemd]], [[systemd-Units-for-Scripts]]

## Further reading

- Linux `Documentation/ABI/testing/dev-kmsg` - the exact `/dev/kmsg` record format, seek rules, and error values.
- Linux `Documentation/admin-guide/tainted-kernels.rst` - the authoritative taint bit table and decode instructions.
- Linux `kernel/module/main.c` and `kernel/module/kmod.c` - the loader, the capability and `modules_disabled` checks, taint logic, and the usermode helper.
- Linux `kernel/printk/printk.c` - `devkmsg_read`, `devkmsg_write`, and `check_syslog_permissions`, which define reader semantics and privilege.
- Linux `Documentation/admin-guide/sysctl/kernel.rst` - `modprobe`, `modules_disabled`, `dmesg_restrict`, `kptr_restrict`, `printk`, and `printk_devkmsg`.
- Linux `Documentation/admin-guide/module-signing.rst` - how signature enforcement is configured.
- man7.org `init_module(2)`, `delete_module(2)`, `syslog(2)` - the system call contracts and error lists.
- kmod `man/modprobe.8.scd`, `modprobe.d.5.scd`, `modules.dep.5.scd` - the userspace side, configuration precedence, and the blacklist versus mask distinction.
- util-linux `sys-utils/dmesg.c` - how `dmesg` reads `/dev/kmsg`, computes `-T`, and falls back to `syslog(2)`.
- NVD record CVE-2011-1019 - the autoload capability bypass used in this note.
