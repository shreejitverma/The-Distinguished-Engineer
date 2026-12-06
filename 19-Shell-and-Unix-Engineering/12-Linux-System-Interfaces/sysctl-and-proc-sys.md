---
type: concept
track: [sde, distinguished, low-latency, cloud-ai]
level:
status: solid
last_reviewed:
sources:
  - "https://pubs.opengroup.org/onlinepubs/9799919799/idx/utilities.html"
  - "https://pubs.opengroup.org/onlinepubs/9799919799/idx/functions.html"
  - "https://pubs.opengroup.org/onlinepubs/9799919799/utilities/V3_chap02.html"
  - "https://raw.githubusercontent.com/torvalds/linux/master/fs/proc/proc_sysctl.c"
  - "https://raw.githubusercontent.com/torvalds/linux/master/kernel/sysctl.c"
  - "https://raw.githubusercontent.com/torvalds/linux/master/lib/kstrtox.c"
  - "https://raw.githubusercontent.com/torvalds/linux/master/net/sysctl_net.c"
  - "https://raw.githubusercontent.com/torvalds/linux/master/kernel/utsname_sysctl.c"
  - "https://raw.githubusercontent.com/torvalds/linux/master/kernel/printk/sysctl.c"
  - "https://raw.githubusercontent.com/torvalds/linux/master/net/ipv4/sysctl_net_ipv4.c"
  - "https://raw.githubusercontent.com/torvalds/linux/master/Documentation/admin-guide/sysctl/index.rst"
  - "https://raw.githubusercontent.com/torvalds/linux/master/Documentation/admin-guide/sysctl/kernel.rst"
  - "https://raw.githubusercontent.com/torvalds/linux/master/Documentation/admin-guide/sysctl/vm.rst"
  - "https://raw.githubusercontent.com/torvalds/linux/master/Documentation/admin-guide/sysctl/fs.rst"
  - "https://raw.githubusercontent.com/torvalds/linux/master/Documentation/networking/ip-sysctl.rst"
  - "https://man7.org/linux/man-pages/man5/proc_sys.5.html"
  - "https://man7.org/linux/man-pages/man2/sysctl.2.html"
  - "https://man7.org/linux/man-pages/man8/sysctl.8.html"
  - "https://man7.org/linux/man-pages/man5/sysctl.conf.5.html"
  - "https://man7.org/linux/man-pages/man5/sysctl.d.5.html"
  - "https://man7.org/linux/man-pages/man8/systemd-sysctl.8.html"
  - "https://gitlab.com/procps-ng/procps/-/raw/master/src/sysctl.c"
  - "https://raw.githubusercontent.com/systemd/systemd/main/src/sysctl/sysctl.c"
  - "https://raw.githubusercontent.com/systemd/systemd/main/src/basic/sysctl-util.c"
  - "https://raw.githubusercontent.com/mirror/busybox/master/procps/sysctl.c"
  - "https://man.freebsd.org/cgi/man.cgi?query=sysctl&sektion=8&format=ascii"
  - "https://man.freebsd.org/cgi/man.cgi?query=sysctl&sektion=3&format=ascii"
  - "https://raw.githubusercontent.com/kubernetes/website/main/content/en/docs/tasks/administer-cluster/sysctl-cluster.md"
  - "https://raw.githubusercontent.com/moby/moby/master/daemon/pkg/oci/defaults.go"
  - "https://raw.githubusercontent.com/opencontainers/runtime-spec/main/config-linux.md"
  - "https://services.nvd.nist.gov/rest/json/cves/2.0?cveId=CVE-2025-52881"
  - "https://services.nvd.nist.gov/rest/json/cves/2.0?cveId=CVE-2025-31133"
  - "https://github.com/systemd/systemd/commit/1805fbcf06"
  - "https://raw.githubusercontent.com/torvalds/linux/master/kernel/params.c"
  - "https://github.com/torvalds/linux/commit/7863dcc72d0f"
  - "https://github.com/systemd/systemd/compare/v252...1805fbcf06"
  - "https://github.com/torvalds/linux/commit/be1e0283021ec73c2eb92839db9a471a068709d9"
  - "https://github.com/torvalds/linux/commit/a779e27f24aeb679969ddd1fdd7f636e22ddbc1e"
  - "https://busybox.net/downloads/busybox-1.37.0.tar.bz2"
  - "https://man.freebsd.org/cgi/man.cgi?query=sysctl.conf&sektion=5&format=ascii"
  - "https://raw.githubusercontent.com/uutils/procps/main/src/uu/sysctl/src/sysctl.rs"
  - "https://raw.githubusercontent.com/torvalds/linux/master/Documentation/admin-guide/kernel-parameters.txt"
  - "https://raw.githubusercontent.com/torvalds/linux/master/Documentation/admin-guide/sysctl/user.rst"
  - "https://raw.githubusercontent.com/torvalds/linux/master/kernel/pid.c"
  - "https://raw.githubusercontent.com/torvalds/linux/master/kernel/ucount.c"
  - "https://raw.githubusercontent.com/torvalds/linux/master/ipc/ipc_sysctl.c"
  - "https://raw.githubusercontent.com/torvalds/linux/master/kernel/pid_namespace.c"
  - "https://raw.githubusercontent.com/torvalds/linux/master/kernel/pid_sysctl.h"
  - "https://raw.githubusercontent.com/torvalds/linux/master/include/linux/threads.h"
  - "https://raw.githubusercontent.com/systemd/systemd/main/units/systemd-sysctl.service.in"
  - "https://github.com/torvalds/linux/commit/4396e46187ca5070219b81773c4e65088dac50cc"
  - "https://github.com/systemd/systemd/compare/v251...1805fbcf06"
---

# sysctl and /proc/sys

> [!summary] Claim
> `/proc/sys` is a tree of kernel variables exposed as small text files, so "set a kernel tunable" is an ordinary `open` and `write` that the kernel parses, range-checks, and applies at once, while `sysctl`, `sysctl.conf`, and `systemd-sysctl` are only name translators and boot-time replayers around that one write.

Part of [Linux System Interfaces](README.md) in [Shell and Unix Engineering](../README.md).

## TL;DR

- Mechanism: each file under `/proc/sys` is backed by a `struct ctl_table` entry (name, data pointer, `maxlen`, `mode`, handler), and a read or write calls its `proc_handler` through the procfs inode operations in `fs/proc/proc_sysctl.c`.
- Rule: write the value in one `write(2)` at offset 0 as ASCII (decimal, or `0x` hex), as the user the file's mode names; `sysctl -w`, `echo`, and `systemd-sysctl` are all the same write, and a value that must survive reboot goes in `/etc/sysctl.d/NN-name.conf`.
- Trap: the shell applies the redirection, not the command, so `sudo echo 1 > /proc/sys/...` opens the file as you; and a leading `0` is octal, so `010` is 8.
- Portability: POSIX defines no `sysctl` utility or function (neither appears in the POSIX.1-2024 utility or function indexes); `/proc/sys` and the dotted-name tool are Linux, and BSD and macOS expose an integer-vector MIB through `sysctl(3)` with no files.
- Not for: per-process limits (use `ulimit` or `prlimit`), per-service settings (use unit directives), or a value needed before userspace starts (use the kernel command line `sysctl.KEY=VALUE`, or an initramfs step); and never for blind fleet tuning copied from a blog post.

## Mental model

```mermaid
flowchart LR
  subgraph User["user space"]
    A["echo 1 > file<br/>or sysctl -w k=v"]
    B["systemd-sysctl.service<br/>reads sysctl.d at boot"]
  end
  subgraph VFS["kernel: procfs"]
    C["open: proc_sys_permission<br/>sysctl_perm on table mode"]
    D["write: proc_sys_call_handler<br/>copy_from_iter, NUL terminate"]
    E["BPF cgroup sysctl hook<br/>may reject or rewrite"]
  end
  subgraph Tab["kernel: sysctl tables"]
    F["ctl_table entry<br/>data, maxlen, mode, proc_handler"]
    G["proc_dointvec_minmax<br/>proc_dostring ..."]
    H["kernel variable<br/>for example console_loglevel"]
  end
  A --> C
  B --> C
  C --> D
  D --> E
  E --> G
  F --> G
  G --> H
  H -. "read returns text" .-> A
```

The shell tool or the boot service opens a file below `/proc/sys`, and procfs asks `proc_sys_permission` to compare the caller against the table entry's `mode`, never against capabilities.
A `write` then reaches `proc_sys_call_handler`, which copies the user buffer into a kernel buffer, lets an attached cgroup BPF program veto or edit it, and calls the entry's `proc_handler`, which parses the text, checks the range from `extra1` and `extra2`, and stores into the variable named by `data`.
The dashed arrow is the read direction: the same handler formats the variable back as text, so reading is a pure view and writing is a command.
Subsystems own the tables and register them (`register_sysctl_sz`), which is why the tree differs by kernel version, configuration, loaded modules, and network namespace.

## How it works

Kernel source quoted here was read from Linux master as fetched on 2026-11-28.
Release kernels differ in function names and refactoring, so treat a function name as a pointer into the tree and not as a stable ABI.
Anything marked "source read" was read and not executed by this job, because no Linux host was used.
A later fact-check ran a subset on Linux 7.2.12 (an OrbStack VM, through Debian and Alpine containers, with writes confined to the container's own network and UTS namespaces, 2026-11-29); those claims say "measured on Linux 7.2.12".

### The interface is a filesystem, not a system call

`/proc/sys` has existed since Linux 1.3.57 and is documented by `proc_sys(5)` as "a number of files and subdirectories corresponding to kernel variables" (man-pages 6.19, fetched 2026-11).
The older binary interface, `_sysctl(2)`, passed an integer name vector like the BSD `sysctl(3)` and was removed in Linux 5.5 and glibc 2.32 after warnings since 2.6.24; its own man page says "the object names vary between kernel versions, making this system call worthless for applications" (man-pages sysctl(2), HISTORY, NOTES, BUGS).
That decision is why Linux tunables are text files with stable string names and BSD tunables are numeric OIDs with a name-to-number service.

POSIX does not describe either.
The POSIX.1-2024 utility index and function index contain no `sysctl` entry (fetched 2026-11-28); the portable tunable calls are `sysconf` and `pathconf`, which read standard limits and cannot set anything.

### Tables, registration, and validation

Kernel code describes a tunable as a `struct ctl_table`; the fields the core reads in `fs/proc/proc_sysctl.c` and `kernel/sysctl.c` are `procname`, `data`, `maxlen`, `mode`, `proc_handler`, `extra1`, `extra2`, and `poll`.
`register_sysctl_sz(path, table, size)` attaches a table under a path in the tree and `unregister_sysctl_table` removes it (`proc_sysctl.c`).
Registration runs `sysctl_check_table`, which rejects an entry with no `procname`, no `proc_handler`, no `data` or `maxlen` for the standard integer and string handlers, an array where the handler forbids one, and a `mode` containing any bit other than the read and write bits (the check is `(entry->mode & (S_IRUGO|S_IWUGO)) != entry->mode`).
So no file under `/proc/sys` can be executable or setuid, by construction.
`register_sysctl_mount_point` creates a permanently empty directory that another filesystem can be mounted on; its source comment says this allows "subtle but important permission checks" in the case of unprivileged mounts.

### Open and permission: mode bits, not capabilities

`proc_sys_permission` first refuses `MAY_EXEC` on any regular entry, then calls `sysctl_perm`, which takes the entry's `mode`, or lets the table root override it through a `permissions` hook, and runs `test_perm` (`proc_sysctl.c`).
`test_perm` is deliberately small: if the caller's effective uid is root it uses the owner bits (`mode >>= 6`), else if it is in root's group the group bits, else the other bits.
The source comment says "sysctl_perm does NOT grant the superuser all rights automatically, because some sysctl variables are readonly even to root".
Consequence: a root process cannot write a 0444 entry such as `kernel.ngroups_max` or `kernel.cap_last_cap` (both are 0444 in `kernel/sysctl.c`), even with every capability (measured on Linux 7.2.12: `echo 1 > /proc/sys/kernel/cap_last_cap` as uid 0 in a `--privileged` container gives `Permission denied`), and a non-root process with `CAP_SYS_ADMIN` but a non-zero euid is treated as "other" and cannot write a 0644 entry.
`proc_sys_getattr` reports `table->mode` as `st_mode`, and `proc_sys_setattr` returns `-EPERM` for any attempt to change mode, owner, or group, so `chmod` cannot loosen a tunable.
`proc_sys_call_handler` repeats `sysctl_perm` at read and write time and returns `-EPERM`, which matters for a descriptor opened before the table's permission changed.

Mode bits are the default gate, but a table root or a handler can add capability checks, and three places in the tree do (all source read, Linux master 2026-11-28):

- The network tree: `net/sysctl_net.c` gives every network namespace its own `ctl_table_set` and a `net_ctl_permissions` hook: a caller with `CAP_NET_ADMIN` in the user namespace that owns the netns gets the owner's permission bits for all three classes, and `net_ctl_set_ownership` makes the files appear owned by that user namespace's root when it is mapped.
  That is how an unprivileged container that owns its netns can write `net.ipv4.*` and yet have no effect on the host.
  `ensure_safe_net_sysctl` protects the reverse direction: when a non-initial netns registers a writable entry whose `data` points into global kernel or module data, the registration fails with `-EACCES` and a `WARN`, because a per-netns write would otherwise change a host-wide variable.
- The PID namespace tree: In master, `kernel.pid_max` is registered per PID namespace through its own `ctl_table_root` (`pid_table_root` in `kernel/pid.c`) whose `pid_table_root_permissions` grants the owner bits to `ns_capable_noaudit(pidns->user_ns, CAP_SYS_ADMIN)` or to the user namespace's root uid, so a container sees and sets its own `pid_max` while the host value is untouched.
  `kernel.ns_last_pid` is mode 0666 with the comment "permissions are checked in the handler": `pid_ns_ctl_handler` returns `-EPERM` on a write unless `checkpoint_restore_ns_capable(pid_ns->user_ns)`, so the mode says "anyone may open it" and the capability decides (`kernel/pid_namespace.c`; measured on Linux 7.2.12: the file lists as `-rw-rw-rw-`, and a write as `nobody` fails with `Operation not permitted`).
- Individual handlers: `proc_do_static_key` returns `-EPERM` on a write without `capable(CAP_SYS_ADMIN)` (`kernel/sysctl.c`), and the `vm.memfd_noexec` handler requires `ns_capable(ns->user_ns, CAP_SYS_ADMIN)` and sets `extra1` to the parent namespace's scope, so `proc_dointvec_minmax` rejects a lower value (`kernel/pid_sysctl.h`).

So "the mode is the whole permission story" is true for the bulk of the tree, and the right audit question for one key is "which `ctl_table_root` and which handler".
The per-namespace `pid_max` arrived with Linux commit `7863dcc72d0f` ("pid: allow pid_max to be set per pid namespace", 2024-11-22), which is an ancestor of `v6.14-rc1` and not of `v6.13`, so it first shipped in Linux 6.14 (GitHub compare API, checked 2026-11).

### A write, byte by byte

`proc_sys_call_handler` is the choke point (`proc_sysctl.c`):

1. It finds the entry, checks `sysctl_perm`, and returns `-EINVAL` if there is no handler.
2. It rejects `count >= KMALLOC_MAX_SIZE` with `-ENOMEM`, allocates `count + 1` bytes with `kvzalloc`, copies the user bytes in, and NUL-terminates.
3. It runs `BPF_CGROUP_RUN_PROG_SYSCTL`, so a `cgroup/sysctl` BPF program can reject or rewrite the value before the handler sees it.
4. It calls `table->proc_handler(table, write, kbuf, &count, &iocb->ki_pos)`, and on a write returns `min(count, orig_count)`, the number of bytes the handler says it consumed.

Step 4's return value is the source of a subtle behavior: the handler may consume fewer bytes than were written, and `write(2)` then returns a short count.

#### Integer handlers

The family is `proc_dointvec`, `proc_dointvec_minmax`, `proc_douintvec`, `proc_douintvec_minmax`, `proc_dou8vec_minmax`, `proc_doulongvec_minmax`, `proc_dobool`, and the jiffies variants; in master they share one vector engine (`proc_vec` and `apply_conv_on_vec`, `kernel/sysctl.c`).
The rules, read from that code:

- A write is capped at `PAGE_SIZE - 1` bytes; the rest is ignored.
- Leading whitespace is skipped; elements are separated by space, tab, or newline (`proc_wspace_sep`), which matches `proc_sys(5)`: "Using other separators leads to the error EINVAL."
- Each element goes through `proc_get_long`: the first character must be a digit, or `-` followed by a digit; a leading `+` is `-EINVAL`; a `-` on an unsigned handler is `-EINVAL`.
- Parsing uses `strtoul_lenient(..., base 0)`, and `_parse_integer_fixup_radix` in `lib/kstrtox.c` defines base 0 as: `0x` followed by a hex digit is base 16, any other leading `0` is base 8, otherwise base 10.
  So `0x3FFF` works as the man page says, `010` is 8, and `08` fails because `8` is not an octal digit and is not an allowed trailer.
  Measured on Linux 7.2.12 against `net.ipv4.ip_default_ttl`: `010` stored 8, `0x10` stored 16, and `08`, `+5`, `-5`, `12abc`, and the out-of-range `256` each failed with `Invalid argument`, while leading spaces and a trailing space were accepted.
- The element is copied into a 22-byte temporary buffer (`TMPBUFLEN`); a token of 21 or more characters (sign included) is rejected as `-EINVAL`, so the longest accepted token is 20 characters, which is exactly the 20 digits of the largest 64-bit unsigned value (measured on Linux 7.2.12: the 20-character `00000000000000000010` stored 8, and the 21-character `000000000000000000010` failed with `Invalid argument`).
- The character after a number must be whitespace or the end of the buffer; `12abc` is `-EINVAL`.
- A vector handler parses at most `maxlen / sizeof(element)` elements; an array write is staged in a copy and committed only if every element parsed (`data_stage`, `commit_conv_vec`), so a bad third element does not leave the first two applied.
- `_minmax` handlers compare against `extra1` and `extra2`; the kernel-doc comments say an out-of-range value is `-EINVAL` for `proc_dointvec_minmax` and `-ERANGE` for `proc_douintvec_minmax`.
- A write that parses zero elements is `-EINVAL`.
- A read prints elements separated by a tab (`proc_put_char(&buf, &buf_left, '\t')`) and ends with one newline.
  So `/proc/sys/kernel/printk`, whose table entry has `maxlen = 4*sizeof(int)`, prints four tab-separated integers, and `ip_local_port_range` prints two, which is why `awk '{print $1}'` works on them and `cut -d' '` does not.

#### String handlers

`proc_dostring` (`_proc_do_string`) copies up to `maxlen - 1` bytes, stops at the first `NUL` or newline in the written buffer, and always NUL-terminates; a read appends a newline when the buffer has room.
That is why `echo -n value > file` and `echo value > file` set the same value, and why a string longer than `maxlen - 1` is silently truncated rather than rejected.
Measured on Linux 7.2.12 with `kernel.hostname` in a private UTS namespace: `echo -n abc` and `echo abc` both read back as `abc` (4 bytes with the newline), and a 70-character write succeeded and read back as 64 characters.
`core_pattern`, for example, is documented as at most 127 characters with default `core` (`Documentation/admin-guide/sysctl/kernel.rst`).

#### File position and `sysctl_writes_strict`

`kernel.sysctl_writes_strict` controls what a write at a non-zero file position means (`kernel/sysctl.c`, `enum sysctl_writes_mode`; `kernel.rst`):

| Value | Mode | Numeric entries | String entries |
|-------|------|-----------------|----------------|
| `1` (default in master and in `kernel.rst`) | strict | a write at a non-zero offset is ignored, if the handler advanced the position (see below) | writes continue at the file position and append |
| `0` | warn | each write is parsed from the start | restarts at the buffer start, and the first such write logs "wrote to ... when file position was not 0!" |
| `-1` | legacy | each write is parsed from the start | restarts at the buffer start, no warning |

The practical rule is that a numeric sysctl takes one complete write at offset 0.
A program that issues a second `write` on the same descriptor for a number sees that second write silently ignored in strict mode, and a number split across two writes is never assembled.
Measured on Linux 7.2.12: `printf 20 | dd bs=1 of=/proc/sys/net/core/somaxconn` set 2, because the first one-byte write lands at offset 0 and the second byte arrives at offset 1 and is ignored, and the same holds for writing `5` then `7` on one descriptor to `somaxconn` or `tcp_reordering` (both `int` handlers, the family `vm.swappiness` uses): the result is 5.
The rule depends on the handler advancing the file position, and not every release does that for every handler: on the same 7.2.12 kernel, `net.ipv4.ip_default_ttl` and `net.ipv4.tcp_syn_retries` (both `proc_dou8vec_minmax`) left the position at 0 after the first write (`pos: 0` in `/proc/self/fdinfo`), so `5` then `7` stored 7, each write parsed from the start.
Linux master routes the unsigned handlers through `proc_vec`, which ends with `*ppos += *lenp`, so this is release-dependent behavior; do not build on either outcome.
`proc_vec` also subtracts the unparsed remainder from the consumed count (`*lenp -= left_nbyte`), so trailing text after the last element a handler wants is reported as unconsumed and `write(2)` can return a short count.
Measured on Linux 7.2.12: a single `write` of `51 52` (5 bytes) to `somaxconn` returned 3 and stored 51, while the same write to the `u8` key `ip_default_ttl` returned 5 and stored 51.

#### Notification and special entries

An entry with a `poll` object supports `poll(2)`: `proc_sys_open` records the event counter, `proc_sys_poll` reports `EPOLLIN | EPOLLRDNORM | EPOLLERR | EPOLLPRI` when the counter moved, and `proc_sys_poll_notify` bumps it.
`kernel.hostname` and `kernel.domainname` use this (`utsname_sysctl.c` defines `hostname_poll` and `domainname_poll` and calls `proc_sys_poll_notify` after a write), so a daemon can wait for a hostname change without polling.
A write to `kernel.hostname` also feeds the new bytes to `add_device_randomness` (same file).
A read of `vm.stat_refresh` returns no value but flushes per-CPU VM statistics, so `sysctl -a` deliberately skips it ("verboten" in `sysctl(8)`, and the `VERBOTEN` array in procps `sysctl.c`).
`net.ipv4.ip_forward` is special too: changing it "resets all configuration parameters to their default state" for hosts and routers (`ip-sysctl.rst`), so order matters when you set forwarding together with other `net.ipv4.conf.*` keys.

### What the tools add

All three tools below end in the same `open` and `write`.

- procps `sysctl` (`src/sysctl.c`): turns a name into a path by `slashdot`, which finds the first separator and, if it is a `.`, swaps every dot and slash in the key; if the first separator is a `/` it leaves the key alone.
  It writes with `fprintf(fp, "%s\n", value)` after `stat` and a `realpath` check that the target is under `/proc/sys/`, and refuses with `EPERM` when the stat mode lacks owner-write.
  With `-p` and no file it reads `/etc/sysctl.conf`; with `--system` it reads the five `sysctl.d` directories (`/etc`, `/run`, `/usr/local/lib`, `/usr/lib`, `/lib`), keeps the first directory's copy of each `*.conf` name, sorts by file name with `strcmp`, then reads `/etc/sysctl.conf` last.
  A line is `key = value`; `#` and `;` start a comment; a line with no `=` is a syntax warning unless it begins with `-`, which makes it a glob exclusion; a `-` before an assignment ignores a failure to write it.
- `systemd-sysctl` (`src/sysctl/sysctl.c`, `src/basic/sysctl-util.c`): `sysctl_normalize` applies the same first-separator rule; the key is globbed, the file list is merged by name across `/etc`, `/run`, `/usr/local/lib`, and `/usr/lib` and processed in lexicographic order, a later assignment to the same key replaces the earlier one (logged at debug level as "Overwriting earlier assignment"), and it does not read `/etc/sysctl.conf` (`sysctl.conf(5)` says so explicitly).
  A write that fails with a permission error or a read-only filesystem is logged at debug level and does not fail the unit; a missing key does not fail the unit either, and `sysctl.d(5)` says it is logged at debug level while the current source (`sysctl_write_or_warn`, systemd main, 2026-11-28) logs it at warning level, so the man page is stale: systemd commit `1805fbcf06` ("sysctl: increase log severity on failed write", 2022-06-13, first released in systemd 252) raised the missing-key message from info to warning level; any other error is logged and makes the unit fail at the end.
  `--strict` (spelled `--strict=` in `systemd-sysctl(8)`, "Added in version 252") makes the refusals and missing keys fail too, and a leading `-` always excuses the line.
  `sysctl.extra` (a service credential, added in systemd 252) is processed last and wins over the files.
- BusyBox `sysctl` (`procps/sysctl.c` in master): no `--system` and no `sysctl.d`; `-p` with no argument reads `/etc/sysctl.conf`; and it turns names into paths differently, by probing the filesystem with `access` to find the fewest dots that must become slashes (the source comment says "Convert minimum number of '.' to '/'"; it scans from the end, so the longest existing prefix wins), so `net.ipv4.conf.eth0.100.forwarding` resolves to `net/ipv4/conf/eth0.100/forwarding` there, while the first-separator rule used by procps and systemd would produce `net/ipv4/conf/eth0/100/forwarding`.
  When the first dot comes before the first slash and both exist, BusyBox also uses the swap rule.

### Boot-time ordering is a real mechanism, not a detail

`systemd-sysctl.service` runs early.
Its unit file (`units/systemd-sysctl.service.in`, systemd main, 2026-11-28) says `DefaultDependencies=no`, `After=systemd-modules-load.service`, `Before=sysinit.target shutdown.target`, `ConditionPathIsReadWrite=/proc/sys/net/`, `Type=oneshot`, `TimeoutSec=90s`, and `ImportCredential=sysctl.*`.
Three consequences follow.
Modules named in `modules-load.d` are loaded before the sysctl step, but a module that loads later (on demand, or from udev) is not.
A container whose `/proc/sys/net/` is mounted read-only skips the whole unit through the condition rather than failing it.
And a service ordered `After=sysinit.target` sees the values already applied, while one that runs earlier does not.
`sysctl.d(5)` states the consequence: a parameter that exists only after a module loads (its example is `net.bridge.*` from `br_netfilter`) will be missing when the service runs, the write fails with `ENOENT`, and that is "logged at debug level and does not cause the service to fail", so the setting is silently not applied.
The documented fixes are a udev rule that runs `systemd-sysctl --prefix=/net/bridge` when the module appears, or a `modules-load.d` entry so the module is loaded before the sysctl step.
Per-interface keys (`net.ipv4.conf.*`, `net.ipv6.conf.*`, `net.ipv4.neigh.*`, `net.ipv6.neigh.*`) are additionally applied when each interface appears, and the documented way to cover interfaces created later is to set `net.ipv4.conf.default.*` first, then a glob, then explicit exclusions.

### Before userspace: `sysctl.KEY=VALUE` on the kernel command line

The kernel can apply a sysctl before it executes `init`.
`kernel-parameters.txt` documents `sysctl.*=` as setting "a sysctl parameter, right before loading the init process, as if the value was written to the respective /proc/sys/... file", says "Both '.' and '/' are recognized as separators", and adds that "Sysctls registered later by a loaded module cannot be set this way"; its example is `sysctl.vm.swappiness=40`.
The implementation is `do_sysctl_args` and `process_sysctl_arg` in `fs/proc/proc_sysctl.c`:

- It parses a copy of the saved command line and handles each argument whose name starts with `sysctl` followed by `.` or `/`.
- It mounts a private procfs with `kern_mount` only when the first such argument appears (the source comment says a persistent mount would force userspace not to use proc mount options), opens `sys/<name>` with `file_open_root_mnt`, and issues one `kernel_write` at position 0 of the whole value, then unmounts.
- Unlike userspace tools it turns every `.` into `/` with `strreplace`, so the dot-and-slash swap for names such as `eth0.100` does not exist here; write `sysctl.net/ipv4/conf/eth0.100/...`.
  A per-interface key for a device that is not registered yet fails with "parameter not found".
- An open or write failure is logged and the callback still returns 0: "parameter not found" for `ENOENT`, "permission denied (read-only?)" for `EACCES`, and "invalid value" for `EINVAL`, so a bad value never stops the boot.
  A parameter with no value, or an empty one, makes the callback return `-EINVAL` before any open.
  In `parse_args` (`kernel/params.c`) any return other than 0, `-ENOENT`, or `-ENOSPC` logs an "invalid for parameter" error, records the error, and keeps parsing the remaining parameters.
  `do_sysctl_args` ignores the final return value, so the boot continues.
- A small table (`sysctl_aliases`) maps historical parameters such as `hung_task_panic` to `kernel.hung_task_panic`, and the source comment says it is "not meant to add brand new aliases".

This is the right tool for a value that must hold before the first userspace process (for example a hardening switch that an early service must not be able to race), and the wrong one for anything owned by a module, because the table does not exist yet.
Its failure mode is silence: a typo produces one line in the kernel log ([[Kernel-Modules-and-dmesg]]) and a boot that continues.

### Namespaces, the `user.*` limits, and what is global

Which keys a container can see as its own is a property of the table root, not of the name.
This job read the following in Linux master and did not run it: `net.*` (per network namespace, with the exceptions that `ensure_safe_net_sysctl` enforces), the UTS keys `kernel.hostname`, `kernel.domainname`, `kernel.ostype`, and `kernel.osrelease` (`get_uts` in `kernel/utsname_sysctl.c` reads `current->nsproxy->uts_ns`), the IPC keys `kernel.shmmax`, `shmall`, `shmmni`, `msgmax`, `msgmni`, `msgmnb`, and `sem` (`ipc/ipc_sysctl.c`, registered through an `ipc_set` per IPC namespace), and `kernel.pid_max`, `kernel.ns_last_pid`, and `vm.memfd_noexec` (PID namespace).
`vm.*`, `fs.file-max`, and most of `kernel.*` are single global variables.
The `user.*` directory is different in kind: `user.max_user_namespaces`, `user.max_net_namespaces`, `user.max_pid_namespaces`, and the other `max_*_namespaces` files are per-user, per-user-namespace counters, "charged to the user in the user namespace who created the object" and "recursive" so that nesting cannot escape them (`user.rst`, written for kernel 4.9).
The check is `inc_ucount` in `kernel/ucount.c`: it walks from the creating user's counter up through every parent user namespace and fails as soon as one counter is already at or above its `ucount_max`, using `atomic_long_inc_below`, so a limit of 0 in a namespace refuses every creation charged there.

The `all`, `default`, and per-interface split has its own semantics (`ip-sysctl.rst`).
`conf/all/*` "is special, changes the settings for all interfaces", yet for many IPv4 keys the effective value combines `all` with the interface value: `rp_filter` uses "the max value from conf/{all,interface}/rp_filter", `log_martians` and `proxy_arp` are on if either is true, and `accept_redirects` needs both on a forwarding interface.
`conf/default/*` seeds interfaces created after the write, which is the reason the `sysctl.d(5)` `rp_filter` example sets it first.
Reading `conf/all/disable_ipv6` "does not have any particular meaning".

## Numbers and limits

| Quantity | Value | Source |
|----------|-------|--------|
| `/proc/sys` introduced | Linux 1.3.57 | man-pages `proc_sys(5)`, `sysctl(2)` |
| `_sysctl(2)` removed | Linux 5.5, glibc 2.32 | man-pages `sysctl(2)` |
| Longest accepted numeric token | 20 characters, sign included | `proc_get_long`, `TMPBUFLEN` 22, `kernel/sysctl.c` (Linux master, 2026-11-28; not exercised by the lab; measured on Linux 7.2.12: 20 characters accepted, 21 refused) |
| Numeric write buffer cap | `PAGE_SIZE - 1` bytes (4095 on 4 KiB pages) | `apply_conv_on_vec`, `kernel/sysctl.c` (not exercised by the lab) |
| Write rejected outright | count at or above `KMALLOC_MAX_SIZE` gives `ENOMEM` | `proc_sys_call_handler`, `proc_sysctl.c` (value is architecture-dependent; not stated here) |
| Longest `sysctl.conf` value | 4096 characters | `sysctl.conf(5)` BUGS, "due to a limitation on /proc entry length" |
| `core_pattern` length | 127 characters, default `core` | `kernel.rst` |
| `kernel.sysctl_writes_strict` | range -1 to 1, default 1 | `kernel.rst`; handler `proc_dointvec_minmax` with `SYSCTL_NEG_ONE` and `SYSCTL_ONE` |
| `vm.max_map_count` | default 65530 | `vm.rst` |
| `vm.swappiness` | 0 to 200, default 60 | `vm.rst` |
| `vm.overcommit_memory` | 0 heuristic (default), 1 always, 2 never | `vm.rst` |
| `fs.nr_open` | default 1048576 | `fs.rst` |
| `net.core.somaxconn` | default 4096 (128 before Linux 5.4) | `ip-sysctl.rst` ("Defaults to 4096. (Was 128 before linux-5.4)"); 4096 read on Linux 7.2.12 |
| `kernel.perf_event_paranoid` | default 2 | `kernel.rst` |
| `net.ipv4.tcp_syncookies` | default 1 | `ip-sysctl.rst` |
| `net.ipv4.ip_forward` | default 0 | `ip-sysctl.rst` |
| `net.ipv4.ip_local_port_range` | default 32768 to 60999, must be at least `ip_unprivileged_port_start` | `ip-sysctl.rst` |
| `net.ipv4.ip_unprivileged_port_start` | default 1024, per network namespace | `ip-sysctl.rst` |
| `kernel.pid_max` default | `PID_MAX_DEFAULT` is 0x8000 (4096 under `CONFIG_BASE_SMALL`), raised at boot from the CPU count by `pid_idr_init`, which logs `pid_max: default: ... minimum: ...` | `include/linux/threads.h`, `kernel/pid.c` (Linux master, 2026-11-28; source read) |
| `kernel.pid_max` ceiling | `PID_MAX_LIMIT` is `PAGE_SIZE * 8` with `CONFIG_BASE_SMALL`; otherwise 4 * 1024 * 1024 when `sizeof(long) > 4` and `PID_MAX_DEFAULT` when not | `include/linux/threads.h` (source read) |
| `sysctl.*` command-line write | one `kernel_write` of the whole value at position 0 | `process_sysctl_arg`, `fs/proc/proc_sysctl.c` (source read) |
| `systemd-sysctl.service` | `TimeoutSec=90s`, `After=systemd-modules-load.service`, `Before=sysinit.target` | `units/systemd-sysctl.service.in`, systemd main, 2026-11-28 |
| `tcp_tw_recycle` | removed by commit `4396e46187ca` (authored 2017-03-15); the commit message says it was already broken behind NAT and after timestamp-offset randomization broken for all connections | Linux commit message |
| `sysctl(3)` by MIB vs by name | by MIB "runs in about a third the time" | FreeBSD `sysctl(3)`, `sysctlnametomib` |
| Lines from `sysctl -a` | 1789 | measured: macOS 27.3 (Darwin 27.3.0, arm64), `sysctl -a`, this job, 2026-11-28 |
| `hw.ncpu` | 12 | measured: same host and date |
| Exit status of `sysctl -n no.such.key` | 1; with `-i`, 0 | measured by the lab test on the same macOS host |
| `st_size` of a `/proc/sys` file | 0 while a read streams bytes | kernel source: `proc_sys_make_inode` allocates the inode with `new_inode` and never sets `i_size`, and `proc_sys_getattr` reports it through `generic_fillattr` and overrides only the mode with `table->mode` (`fs/proc/proc_sysctl.c`, read 2026-11-29); lab test `a sysctl file has st_size 0 yet streams its value` asserts it, and its Linux branch passed on Linux 7.2.12 (Debian container, 2026-11-29), where `stat` reports size 0 and `wc -c` reads 6 bytes from `kernel/ostype` |

Defaults are as documented for current kernels and are volatile (as of 2026-11); distributions and cloud images change several of them at boot, so read the live value before reasoning from a default.

## Portability

POSIX.1-2024 has no `sysctl`; everything below is implementation behavior.

| Implementation | Namespace of keys | Set a value | Persist | Evidence |
|----------------|-------------------|-------------|---------|----------|
| Linux procps-ng `sysctl` | dotted or slashed names under `/proc/sys` | `sysctl -w k=v`, or `k=v` with `-w` optional | `sysctl -p`, `--system` reads `/etc/sysctl.d`, `/run`, `/usr/local/lib`, `/usr/lib`, `/lib`, then `/etc/sysctl.conf` | `sysctl(8)`, `sysctl.conf(5)`, procps `src/sysctl.c`; procps-ng 4.0.4 on Debian measured for the VLAN rows below |
| Linux `systemd-sysctl` | same names, `-`, globs, and `-key` exclusions | applies files at boot, `--prefix=`, `--strict` | `/etc/sysctl.d`, `/run/sysctl.d`, `/usr/local/lib/sysctl.d`, `/usr/lib/sysctl.d`; does not read `/etc/sysctl.conf` | `sysctl.d(5)`, `systemd-sysctl(8)`, systemd `sysctl.c` |
| Linux BusyBox `sysctl` | filesystem-probed dot to slash, plus swap form | `-w k=v`, and any argument containing `=` is a write; it opens with `O_WRONLY`, `O_CREAT`, and `O_TRUNC`, and an empty value is valid | `-p [FILE]`, default `/etc/sysctl.conf`; no `--system` | BusyBox `procps/sysctl.c` master, 2026-11-28; the 1.37.0 release tarball's copy is byte-identical (diffed 2026-11-28); the Alpine image's BusyBox resolved `net.ipv4.conf.eth0.100.forwarding` on a real VLAN interface (measured on Linux 7.2.12) |
| FreeBSD `sysctl(8)` | MIB names resolved by `sysctlnametomib`, integer OIDs | `name=value`, `-f file` | `/etc/sysctl.conf` (`sysctl.conf(5)`), applied by `/etc/rc.d/sysctl` on the way to multi-user mode, and `loader.conf(5)` for values that cannot change at run time | FreeBSD `sysctl(8)`, `sysctl(3)`, `sysctl.conf(5)` |
| macOS `sysctl` | BSD-style MIB, no `/proc` | `sysctl name=value` (macOS `sysctl(8)`: "The -w option has been deprecated and is silently ignored"); a non-root write gives "Operation not permitted" and exit 1 | `/etc/sysctl.conf`, "read in when the system goes into multi-user mode" (macOS `sysctl.conf(5)`, Apple-modified FreeBSD page); absent by default on the measured host | measured on macOS 27.3 by the lab and by hand; macOS man pages |
| uutils `procps` `sysctl` (Linux only) | every `/` is first turned into `.` and then every `.` into `/`, so a key component that contains a dot cannot be addressed | any argument containing `=` is a write; no `-w` | no `-p` and no `--system` | uutils/procps `src/uu/sysctl/src/sysctl.rs`, main, rechecked 2026-11-29 (source read, not run): `normalize_var` replaces `/` with `.`, `variable_path` replaces `.` with `/`, `handle_one_arg` writes when `splitn(2, '=')` yields a value, and the clap argument list has no `-w`, `-p`, or `--system` |

Behavior that differs between the three Linux tools, because they translate names differently:

| Input | procps and systemd | BusyBox (master) |
|-------|--------------------|------------------|
| `net.ipv4.conf.eth0.100.forwarding` | path `net/ipv4/conf/eth0/100/forwarding`, which does not exist, so `cannot stat` (procps, measured: `sysctl: cannot stat /proc/sys/net/ipv4/conf/eth0/100/forwarding`, exit 1) or `ENOENT` (systemd, source read) | path `net/ipv4/conf/eth0.100/forwarding`, found by probing (measured: printed `net.ipv4.conf.eth0/100.forwarding = 1`, exit 0) |
| `net.ipv4.conf.eth0/100.forwarding` | `net/ipv4/conf/eth0.100/forwarding` | same path (swap rule) |
| `net/ipv4/conf/eth0.100/forwarding` | left as is | left as is |

The shell layer matters only for how you invoke the writer.

| Shell | What matters for `sysctl` work | Evidence |
|-------|--------------------------------|----------|
| POSIX sh | the shell performs redirections itself, as part of the order of processing for a simple command, before the utility runs; a failed one fails the command with a status above zero, and a non-interactive shell keeps going unless the command is a special built-in | POSIX.1-2024 XCU 2.9.1.1 ("Redirections shall be performed as described in 2.7 Redirection") and the XCU 2.8.1 table; the lab test `the shell opens a redirection before it runs the command` asserts the command never ran |
| bash 3.2.57 (macOS `/bin/sh`) | the probe's `normalize`, `parse`, `intarg`, `checkkey`, and macOS `meta` lines printed as shown in the worked example | measured: this job, direct runs through the `#!/bin/sh` line, 2026-11-28 |
| bash 5.3.15 (Homebrew `sh` on the macOS host) | the whole suite, 22 of 22 tests | measured: this job, 2026-11-28 |
| native zsh versus `zsh --emulate sh` | an unquoted expansion such as a list of `key=value` words is split only under `--emulate sh`, so loop over keys with `"$@"` or a here-document, not `$list` | measured in the shell matrix |
| bash, dash, zsh, ksh93 (zero-padded values) | `m=010; echo $((m + 1))` prints 9 in bash and dash and 11 in zsh and ksh93, and `08` aborts bash and dash, so shell arithmetic and the kernel's octal rule agree in some shells and not in others; render the value as text and validate it (`intarg`) instead of computing on it | measured in the shell matrix |
| dash (Debian `/bin/sh`) | the whole suite, 22 of 22 tests, including every Linux branch, as uid 1000 on Linux 7.2.12 | measured: fact-check run in the Debian matrix image, 2026-11-29 |
| ksh93, mksh, yash, posh, BusyBox ash, native zsh on Linux | the whole suite, 22 of 22, after two portability fixes: posh 0.14.1 has no bracket character classes such as `[:space:]` in patterns (every line parsed as blank), so the sets are spelled out and expanded unquoted inside the brackets, because yash 2.58.1 stops matching when that expansion is quoted; and native zsh ties `path` to `PATH`, so a variable named `path` emptied the command search (status 127) | measured in the shell matrix (Alpine and Debian images), 2026-12-02 |

Utilities used by the lab: `tr` with a two-character set swap (`tr './' '/.'`) and `wc -c` are used on GNU, BSD, and BusyBox, and `ls -ln` reads the mode string; the test accepts only the first ten characters so an SELinux or ACL suffix such as `.` does not matter.

## Worked example

The lab is [lab](../labs/12-sysctl-and-proc-sys/): `sysctl_probe.sh` (read-only probes, a model of the `sysctl.d` line format, and two input validators) and `sysctl_test.bats` (22 tests that assert the Linux behavior on Linux and the "no procfs" behavior on macOS).
It never writes a kernel parameter, so it needs no privilege and cannot change the host.
Lab status (as of 2026-11-28): the suite was run once, on macOS 27.3 (Darwin 27.3.0, arm64) with `LAB_SHELL=sh` resolving to bash 5.3.15, and passed 22 of 22; running the script directly uses its `#!/bin/sh` line, which is bash 3.2.57 here, and printed the lines captured below.
No Linux host was used by the drafting job, so it left every Linux branch of the tests (the `/proc/sys` mode, size, tab-count, and `uname` checks) unexecuted.
The fact-check then ran the suite on Linux 7.2.12 in the Debian matrix image, as uid 1000 with `LAB_SHELL=sh` resolving to dash, and it passed 22 of 22, Linux branches included (2026-11-29).
On 2026-12-02 the full suite also passed 22 of 22 across every shell of the Debian and Alpine matrix images (ksh93, mksh, yash, posh, BusyBox ash, and native zsh).

Excerpt of `sysctl_probe.sh`, lines 21 to 77, byte for byte:

```sh
# normalize KEY: if the first separator is a dot, dots and slashes trade places; otherwise keep the key.
normalize() {
  key=$1
  before=${key%%[./]*}
  rest=${key#"$before"}
  case $rest in
    .*) printf '%s\n' "$key" | tr './' '/.' ;;
    *) printf '%s\n' "$key" ;;
  esac
}

# The character sets below are spelled out because posh 0.14.1 has no bracket character classes
# ([:space:], [:alnum:]) in patterns; they are expanded unquoted inside the brackets, because yash
# 2.58.1 stops matching when the expansion is quoted there. Both measured in the shell matrix.
# WS is the C-locale [:space:]: space, tab, newline, vertical tab, form feed, carriage return.
WS=$(printf ' \t\n\v\f\rx')
WS=${WS%x}
# KEYCHARS is the ASCII part of [:alnum:] plus _ . / -, which is also locale-independent.
KEYCHARS=ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789_./-

# trim STRING: print STRING without leading and trailing whitespace.
# shellcheck disable=SC2295 # WS must expand unquoted inside the bracket expression; see above
trim() {
  lead=${1%%[!$WS]*}
  out=${1#"$lead"}
  trail=${out##*[!$WS]}
  printf '%s\n' "${out%"$trail"}"
}

# parse LINE: classify one configuration line the way sysctl.d(5) describes it.
parse() {
  line=$(trim "$1")
  case $line in
    '') printf 'kind=blank\n' ;;
    '#'* | ';'*) printf 'kind=comment\n' ;;
    *=*)
      key=${line%%=*}
      value=${line#*=}
      ignore=no
      case $key in
        -*)
          ignore=yes
          key=${key#-}
          ;;
        *) ;;
      esac
      key=$(trim "$key")
      value=$(trim "$value")
      printf 'kind=set ignore_failure=%s key=<%s> value=<%s>\n' "$ignore" "$key" "$value"
      ;;
    -*)
      key=$(trim "${line#-}")
      printf 'kind=exclude key=<%s>\n' "$key"
      ;;
    *) printf 'kind=invalid\n' ;;
  esac
}
```

The two validators, `sysctl_probe.sh` lines 79 to 124, byte for byte.
They exist because the kernel accepts more spellings than a script should ever emit (`0x` hex, a leading `0` as octal), and because a key is a path:

```sh
# intarg VALUE: strict decimal only.
# The kernel also takes 0x hex and reads a leading 0 as octal, so a script that renders integers should emit neither.
# Accepts 0 or [1-9][0-9]* with an optional leading -, at most 20 characters (the longest token proc_get_long takes).
# It checks the shape, not the range of any one key.
intarg() {
  v=$1
  case $v in
    '' | *[!0-9-]*)
      printf 'bad\n'
      return 0
      ;;
    *) ;;
  esac
  n=${v#-}
  case $n in
    '' | -* | 0?*)
      printf 'bad\n'
      return 0
      ;;
    *) ;;
  esac
  if [ "${#v}" -gt 20 ]; then
    printf 'bad\n'
    return 0
  fi
  printf 'ok\n'
}

# checkkey KEY: after the sysctl.d(5) normalization, accept only characters that occur in real keys
# and refuse an empty or dot-only component, an absolute path, and a trailing slash.
# KEYCHARS lists ASCII letters explicitly, so no locale can widen it to non-ASCII letters.
checkkey() {
  p=$(normalize "$1")
  case $p in
    '' | /* | */ | *//* | . | .. | ./* | ../* | */. | */.. | */./* | */../*)
      printf 'bad\n'
      return 0
      ;;
    *[!$KEYCHARS]*)
      printf 'bad\n'
      return 0
      ;;
    *) ;;
  esac
  printf 'ok\n'
}
```

Captured on macOS 27.3 (Darwin 27.3.0, arm64), `/bin/sh` bash 3.2.57, 2026-11-28:

```text
$ ./sysctl_probe.sh normalize 'net.ipv4.conf.enp3s0/200.forwarding'
net/ipv4/conf/enp3s0.200/forwarding
$ ./sysctl_probe.sh normalize 'net/ipv4/conf/enp3s0.200/forwarding'
net/ipv4/conf/enp3s0.200/forwarding
$ ./sysctl_probe.sh parse '-net.ipv4.conf.all.rp_filter'
kind=exclude key=<net.ipv4.conf.all.rp_filter>
$ ./sysctl_probe.sh parse 'kernel.modprobe = /sbin/mod probe'
kind=set ignore_failure=no key=<kernel.modprobe> value=</sbin/mod probe>
$ ./sysctl_probe.sh value kern.ostype
Darwin
$ ./sysctl_probe.sh unknown no.such.key
rc=1 rc_ignore=0
$ ./sysctl_probe.sh meta kernel.ngroups_max
error: unknown key kernel.ngroups_max
$ ./sysctl_probe.sh intarg 10
ok
$ ./sysctl_probe.sh intarg 010
bad
$ ./sysctl_probe.sh intarg 0x10
bad
$ ./sysctl_probe.sh intarg 18446744073709551615
ok
$ ./sysctl_probe.sh intarg 123456789012345678901
bad
$ ./sysctl_probe.sh checkkey 'net.ipv4.conf.eth0.100.forwarding'
ok
$ ./sysctl_probe.sh checkkey '../../etc/passwd'
bad
$ ./sysctl_probe.sh checkkey 'net.ipv4..ip_forward'
bad
```

The `meta` line exits 2 on macOS because there is no `/proc/sys`; the test asserts exactly that.
The `intarg`, `checkkey`, and `meta` lines were captured again in this job's final run (2026-11-28); the lines before them came from the earlier attempt on the same host, and the full suite under bash 5.3.15 passed 22 of 22 in this run.

Captured on Linux 7.2.12 (OrbStack VM, arm64), Debian matrix image, `sh` is dash, uid 1000, `/proc/sys` mounted read-only by the container runtime, 2026-11-29:

```text
$ ./sysctl_probe.sh meta kernel.ngroups_max
mode=-r--r--r-- size=0 bytes=6 r=yes w=no x=no
$ ./sysctl_probe.sh meta kernel.sysctl_writes_strict
mode=-rw-r--r-- size=0 bytes=2 r=yes w=no x=no
$ ./sysctl_probe.sh shape kernel.printk
lines=1 tabs=3
$ ./sysctl_probe.sh shape net.ipv4.ip_local_port_range
lines=1 tabs=1
$ ./sysctl_probe.sh value kernel.ostype
Linux
```

`bytes` is the byte length of the value plus its newline (`65536` and `1` here); the test asserts only that it is positive.
Run as uid 0 on a writable `/proc/sys`, the second line would end `w=yes x=no` instead.
The commands to do the real thing, as root, are:

```sh
sysctl -w vm.swappiness=10                      # one-off
printf 'vm.swappiness = 10\n' | sudo tee /etc/sysctl.d/60-swap.conf
sudo systemd-sysctl /etc/sysctl.d/60-swap.conf  # apply that file now
sysctl -n vm.swappiness                         # verify by reading back
```

## Pitfalls

> [!warning] The redirection runs as you, not as root
> Trigger: `sudo echo 1 > /proc/sys/net/ipv4/ip_forward`.
> Symptom: `Permission denied`, because the invoking shell performs the redirection before `sudo` starts (POSIX.1-2024 XCU 2.9.1.1), and the kernel checks the open against your euid (`proc_sys_permission`, `test_perm`).
> The command never runs at all when the open fails: the lab test `the shell opens a redirection before it runs the command` proves that with `touch` and an unopenable target.
> Fix: `echo 1 | sudo tee /proc/sys/net/ipv4/ip_forward`, `sudo sh -c 'echo 1 > ...'`, or `sudo sysctl -w net.ipv4.ip_forward=1`.

> [!warning] Leading zero is octal
> Trigger: `echo 010 > /proc/sys/vm/swappiness` or a templated value with zero padding.
> Symptom: the value is 8, not 10; `08` fails with `Invalid argument` because `8` is not an octal digit.
> Fix: never zero-pad, and check the text with a strict pattern before it reaches the file (the lab's `intarg` accepts only `0` or `[1-9][0-9]*` with an optional `-`, at most 20 characters).
> Shell arithmetic does not help: `m=010; echo $((m + 1))` is 9 in bash and dash and 11 in zsh and ksh93 (measured in the shell matrix).
> Source: `_parse_integer_fixup_radix` in `lib/kstrtox.c` and `proc_get_long` in `kernel/sysctl.c` (read by the drafting job; measured on Linux 7.2.12 by the fact-check: `010` stored 8 and `08` gave `Invalid argument`).

> [!warning] Dotted names that contain a dot
> Trigger: `sysctl -w net.ipv4.conf.eth0.100.forwarding=1` for a VLAN interface `eth0.100`.
> Symptom: procps reports `cannot stat /proc/sys/net/ipv4/conf/eth0/100/forwarding`, and `systemd-sysctl` logs `ENOENT` (warning level since systemd 252, debug level per the stale `sysctl.d(5)` text) without failing the unit, so the line is not applied and nothing stops the boot.
> Fix: write the slash form `net/ipv4/conf/eth0.100/forwarding`, or the mixed form `net.ipv4.conf.eth0/100.forwarding`, both of which `sysctl.d(5)` documents.
> BusyBox resolves the all-dots spelling by probing, so a script that works on Alpine can fail on Debian.

> [!warning] A boot-time setting for a module that loads later
> Trigger: `net.bridge.bridge-nf-call-iptables = 0` in `/etc/sysctl.d/` on a host where `br_netfilter` loads after `systemd-sysctl`.
> Symptom: no error in the unit status; the key is missing when the service runs, the `ENOENT` is logged (debug level per `sysctl.d(5)`, warning level in systemd source since release 252) without failing the unit, and the bridge later behaves with the default.
> Fix: load the module first with `/etc/modules-load.d/*.conf`, or add the udev rule shown in `sysctl.d(5)`, and always verify with `sysctl -n` after boot, not by reading the file you edited.
> See [[Kernel-Modules-and-dmesg]] for module loading.

> [!warning] Setting `conf/all` and expecting existing interfaces to change
> Trigger: writing `net.ipv4.conf.default.rp_filter=1` after interfaces exist, or reading `conf/all/disable_ipv6` to learn whether IPv6 is on.
> Symptom: `default` only seeds interfaces created later, and the `all` read "does not have any particular meaning" (`ip-sysctl.rst`).
> Fix: set `default`, then a glob over existing interfaces, then exclude `all` explicitly, exactly as the `sysctl.d(5)` `rp_filter` example does, and read per-interface values.

> [!warning] Two writes for one number
> Trigger: a tool that writes the digits and the newline as two `write(2)` calls on one descriptor, or a retry after a short write, with the default `kernel.sysctl_writes_strict=1`.
> Symptom: the second write at a non-zero offset is ignored for numeric entries, so a number split across two writes is not assembled and only the first piece, if it parses, takes effect.
> On Linux 7.2.12 the `u8` handler keys (`ip_default_ttl`, `tcp_syn_retries`) instead leave the position at 0 and parse each piece from the start, so the last piece wins (measured); either way the number is not assembled.
> Fix: open, write the whole string once at offset 0, close; for a retry, reopen.
> Source: `proc_first_pos_non_zero_ignore` and `enum sysctl_writes_mode` in `kernel/sysctl.c`; the log line "wrote to X when file position was not 0!" appears in warn mode.

> [!warning] Read a "verboten" file and change state
> Trigger: `cat /proc/sys/vm/stat_refresh` in a loop, or a monitoring agent that walks every file in `/proc/sys`.
> Symptom: each read flushes per-CPU VM statistics, a side effect that `sysctl(8)` considers reason enough to skip the entry.
> Fix: use `sysctl -a`, which skips `stat_refresh` (procps `VERBOTEN` list, `sysctl(8)`), or exclude it in your own walker.

> [!warning] A write that is accepted by the kernel and refused on read
> Trigger: a sysctl whose handler accepts a value on write that a later read cannot reproduce.
> Symptom: the write succeeds, the read shows a different value or fails.
> Fix: read back and compare, restoring the saved original when they differ.
> Incident: the comment in systemd's `sysctl_write_verify` (`src/basic/sysctl-util.c`) says `core_pattern` began accepting invalid values on write with kernel commit `be1e0283021e` ("coredump: don't pointlessly check and spew warnings", v6.17, backported to v6.16.8) and was fixed by `a779e27f24ae` ("coredump: fix core_pattern input validation", v6.18, backported to v6.17.5), and that systemd now saves the original, writes, reads back, and restores on mismatch (commit subjects checked in the Linux tree; release versions as stated in the systemd comment).

> [!warning] A tuning list that names a key the kernel no longer has
> Trigger: a copied `sysctl.d` file or a runbook that sets `net.ipv4.tcp_tw_recycle`, or any key from a kernel that is older than the host.
> Symptom: `sysctl -w` reports `cannot stat /proc/sys/net/ipv4/tcp_tw_recycle`; `systemd-sysctl` logs a warning and the boot continues; procps reports the failure, and a line that starts with `-` is excused from it.
> Fix: audit each key against the running kernel (`sysctl -N KEY`, or `test -e /proc/sys/...`) and against its documentation, and delete lines whose key is gone.
> Incident: Linux commit `4396e46187ca` ("tcp: remove tcp_tw_recycle", authored 2017-03-15) says the option "was already broken for connections behind NAT" and, after timestamp-offset randomization, "broken for all types of connections", so it was removed.
> A value that changed meaning is the quieter version: `net.core.somaxconn` moved from 128 to 4096 in Linux 5.4 (`ip-sysctl.rst`).

> [!warning] A `sysctl.KEY=VALUE` on the kernel command line that does nothing
> Trigger: `sysctl.net.ipv4.conf.eth0.100.forwarding=1`, a key owned by a module, or a typo, in the boot loader entry.
> Symptom: the system boots normally; the only trace is a kernel log line such as "Failed to set sysctl parameter ... parameter not found" (`process_sysctl_arg` logs and returns 0).
> Fix: use it only for built-in, always-present keys, spell separators as the real path (the kernel turns every `.` into `/`), and check `dmesg` and the live value after boot ([[Kernel-Modules-and-dmesg]]).

> [!warning] Container tuning that works only when /proc/sys is writable
> Trigger: a startup script in a container runs `sysctl -w` or `echo > /proc/sys/...`.
> Symptom: `Read-only file system` or `Permission denied`; Docker's default runtime config lists `/proc/sys` among `ReadonlyPaths` (`moby daemon/pkg/oci/defaults.go`), and an unprivileged user in a user namespace has no authority over host-global entries (`ensure_safe_net_sysctl`).
> Fix: declare namespaced sysctls at container creation (the OCI `linux.sysctl` object, Docker `--sysctl`, a Kubernetes pod `securityContext.sysctls`), and set node-level sysctls on the node.
> The runtime's protection of `/proc` is itself a security boundary: NVD records CVE-2025-52881 (runc, writes to `/proc` redirected to other procfs files by a racing container with shared mounts) and CVE-2025-31133 (runc, a `maskedPaths` bypass because the masking source was not verified to be a real `/dev/null`), both fixed in runc 1.2.8, 1.3.3, and 1.4.0-rc.3.

## Security and robustness

- Treat every tunable as a privileged, global side effect with no transaction: a write is applied immediately, there is no rollback except your own saved value, and a typo in a persistent file is replayed on every boot.
- Authority is the file mode plus the caller's uid by default: only euid 0 gets the owner bits (`test_perm`), and a mode-0444 entry is immutable to everyone.
  The exceptions add a capability check instead of replacing the mode: the network tree (`net_ctl_permissions`, `CAP_NET_ADMIN` in the owning user namespace), the PID-namespace tree (`pid_table_root_permissions`, `CAP_SYS_ADMIN` in the namespace's user namespace), and individual handlers such as `proc_do_static_key` and `pid_ns_ctl_handler`.
  Audit a key by its table root and handler, not only by `ls -l`.
- The surface is bigger than it looks: `kernel.modules_disabled` is one-way until reboot (`kernel.rst`), `kernel.unprivileged_bpf_disabled=1` cannot be cleared (`kernel.rst`), and a `kernel.core_pattern` that starts with `|` makes the kernel run the rest as a command that receives the core dump on standard input (`kernel.rst`), so write access to it is code-execution access on the next crash; protect it with the read-only `/proc/sys` mount that container runtimes apply (`moby` `ReadonlyPaths`).
- Hardening knobs worth auditing (current values, not recommendations to flip blindly): `kernel.kptr_restrict`, `kernel.dmesg_restrict`, `kernel.perf_event_paranoid`, `kernel.randomize_va_space`, `fs.protected_symlinks`, `fs.protected_hardlinks`, `fs.protected_fifos`, `fs.protected_regular`, `fs.suid_dumpable`, and `net.ipv4.conf.*.rp_filter` and `tcp_syncookies`; each is described in the kernel documents cited in `sources`.
- For automation, validate the key against a pattern and the value against an integer pattern before building a path or a line, because a key containing `..` or `/` segments is a path (the lab's `checkkey` and `intarg` are small examples: they refuse `../../etc/passwd`, `net.ipv4..ip_forward`, `010`, `+5`, and `0x10`, and are shape checks only, not range checks); procps guards with `realpath` and a `/proc/sys/` prefix check (`is_proc_path`), and systemd normalizes and rejects non-normalized paths (`path_is_normalized`).
- Make persistence idempotent and observable: one file per concern, numbered, in `/etc/sysctl.d`; apply with `systemd-sysctl FILE` or `sysctl -p FILE`; then read the live value back and alert on drift.
- The cgroup `sysctl` BPF hook (`BPF_CGROUP_RUN_PROG_SYSCTL` in `proc_sys_call_handler`) lets a node agent veto or rewrite container writes, which is the enforcement point if you want a policy tighter than file modes.

## The principal's view

The decision is almost never "which value" but "who owns the setting and how it is verified".
A tunable has three possible owners: the image or distro (a file under `/usr/lib/sysctl.d`), the workload (a pod or unit declaration), and the node operator (a file under `/etc/sysctl.d` pushed by configuration management).
Pick one owner per key, put it in version control, apply it at the earliest point the key exists, and verify by reading the live value, because the boot service does not fail on a missing key (a warning) or on a refused write (debug level), so a green unit proves nothing.

The trade-off is global effect versus locality.
Sysctls are the cheapest lever and the least reviewable one; they change behavior for every process in a namespace with no per-service attribution.
Prefer the narrowest mechanism that works: a unit directive such as `LimitNOFILE=` or `MemoryMax=`, a `setsockopt` call, `prlimit`, a cgroup control file ([[cgroups-v2-from-the-Shell]]), or a capability grant ([[Linux-Capabilities]]), and reserve sysctls for what only the kernel can decide: overcommit policy, memory-map and file-handle ceilings, listen backlog and port ranges, reverse-path filtering, and the hardening switches above.

For performance work, measure first and change one key at a time; the documented defaults are conservative general-purpose values, and copied "tuning" lists routinely carry stale values (`somaxconn` moved from 128 to 4096 in Linux 5.4, so advice written before that is wrong by 32x).
For containers, prefer namespaced sysctls declared at creation; if the setting is node-level, say so in the runbook and accept that the workload is no longer portable across nodes.
Use a different tool when the setting must exist before userspace (kernel command line, [[initramfs-and-Boot-Scripts]]), when it is per-process (`prlimit`, unit directives), or when you are on BSD or macOS, where `sysctl(3)` with a MIB is the programmatic interface and there is no file to write.

## Interview questions

> [!question] L5: What actually happens when you run `sysctl -w vm.swappiness=10`?
>
> > [!success]- Answer
> > `sysctl` turns the dotted name into the path `/proc/sys/vm/swappiness`, checks that it is a writable regular file under `/proc/sys`, opens it for writing, and writes `10` and a newline.
> > The kernel checks the open against the entry's mode and the caller's euid, copies the bytes in, and calls the entry's handler, which parses the integer, checks the range, and stores it.
> > Nothing else happens: there is no daemon and no config file involved, and the change is lost at reboot unless a `sysctl.d` file replays it.
> >
> > Follow-up: How would you do the same thing with no `sysctl` binary installed?

> [!question] L5: Why does `sudo echo 1 > /proc/sys/net/ipv4/ip_forward` fail, and what are two correct spellings?
>
> > [!success]- Answer
> > The shell performs the redirection before it starts `sudo`, so the open is done as the unprivileged user and fails with `Permission denied`.
> > `echo 1 | sudo tee /proc/sys/net/ipv4/ip_forward` moves the open into a root process.
> > `sudo sh -c 'echo 1 > /proc/sys/net/ipv4/ip_forward'` puts the redirection inside the root shell.
> > `sudo sysctl -w net.ipv4.ip_forward=1` is the third.
> >
> > Follow-up: What would the same command do if the shell itself ran as root and the file were mode 0444?

> [!question] L5: Predict the output of these two commands on a default kernel.
> ```sh
> cat /proc/sys/kernel/printk | tr '\t' ','
> cat /proc/sys/kernel/ostype
> ```
>
> > [!success]- Answer
> > The first prints four integers joined by commas, for example `4,4,1,7`, because the entry has room for four ints and a read separates elements with a tab; the exact numbers depend on the system.
> > The second prints `Linux`, the same string `uname -s` returns, because both read the same kernel variable.
> >
> > Follow-up: How many bytes does `wc -c` report for `ostype`, and what does `ls -l` report as its size?

> [!question] L6: Why is the `/etc/sysctl.d` file for `net.bridge.bridge-nf-call-iptables` sometimes silently ignored at boot?
>
> > [!success]- Answer
> > The key exists only after the `br_netfilter` module is loaded, and `systemd-sysctl.service` runs early, usually before that.
> > A write to a missing key is `ENOENT`, which `systemd-sysctl` logs (debug level per the man page, warning level in the source since systemd 252) and does not treat as a failure, so the unit is green and the setting is not applied.
> > Fix it by loading the module through `modules-load.d` or by a udev rule that runs `systemd-sysctl --prefix=/net/bridge` when the module appears.
> > Verify by reading the key after boot.
> >
> > Follow-up: What does `--strict` change, and why might you not want it on every host?

> [!question] L6: Two files set the same key, so which one wins in systemd and in procps?
>
> > [!success]- Answer
> > In both, files are merged by name across the directories (a file in `/etc` shadows a same-named file in `/usr/lib`) and then processed in lexicographic order, so the lexicographically last file wins.
> > That is why packages ship `10-` to `40-` files and local configuration uses `60-` to `90-`.
> > procps additionally reads `/etc/sysctl.conf` last, so it overrides everything; `systemd-sysctl` does not read that file at all.
> > A host that uses both tools can therefore differ depending on which one applies the settings.
> >
> > Follow-up: How do you disable a vendor file without editing it?

> [!question] L6: Debug this script, which should enable forwarding on a VLAN interface, passes on the BusyBox image, and fails on Debian.
> ```sh
> #!/bin/sh
> set -eu
> sysctl -w net.ipv4.conf.eth0.100.forwarding=1
> ```
>
> > [!success]- Answer
> > procps swaps every dot and slash when the first separator is a dot, so it looks for `net/ipv4/conf/eth0/100/forwarding`, which does not exist, and reports `cannot stat`.
> > BusyBox probes the filesystem and finds `net/ipv4/conf/eth0.100/forwarding`.
> > Write the key in a form that is unambiguous everywhere: `net.ipv4.conf.eth0/100.forwarding` or `net/ipv4/conf/eth0.100/forwarding`.
> > Also quote the key if it comes from a variable, and check that `ip_forward` was set before per-interface keys, because changing it resets the others.
> >
> > Follow-up: Why is the failure silent under `systemd-sysctl`?

> [!question] L6: What does `echo 08 > /proc/sys/vm/swappiness` do, and what does `echo 010` do?
>
> > [!success]- Answer
> > The kernel parses with base 0, so a leading `0` means octal.
> > `010` is 8 and succeeds; `08` stops at the `8`, which is not an octal digit and not an allowed trailer, so the write fails with `EINVAL`.
> > The man page promises only decimal and `0x` hex, and the octal behavior is a side effect worth knowing so templating never zero-pads.
> >
> > Follow-up: What does `echo +5` do, and why?

> [!question] L7: How do per-namespace sysctls work, and why can a container write `net.ipv4.ip_local_port_range` but not `vm.swappiness`?
>
> > [!success]- Answer
> > `net.*` tables are registered per network namespace, so a write changes that netns's own variable, and `net_ctl_permissions` lets `CAP_NET_ADMIN` in the owning user namespace write them.
> > `vm.swappiness` is one global variable; no namespace owns it, and a container's `/proc/sys` is mounted read-only by default (Docker `ReadonlyPaths`) in any case.
> > The kernel enforces the boundary for `net`: `ensure_safe_net_sysctl` refuses to register a writable entry in a non-initial netns if its data points into global memory.
> > Kubernetes expresses the same line as "namespaced" and "safe" sysctls and requires the cluster admin to allow the unsafe ones per node.
> >
> > Follow-up: Which IPC sysctls are per namespace, and what does that imply for a shared-memory-heavy database pod?

> [!question] L7: Design sysctl management for a fleet of 10,000 hosts: what do you ship, how do you apply it, and how do you detect drift?
>
> > [!success]- Answer
> > Ship one numbered file per concern in `/etc/sysctl.d` from configuration management, with an owner per key and a comment with the reason and the measurement that justified it.
> > Apply at boot with `systemd-sysctl`, and re-apply on change with `systemd-sysctl FILE` so a bad line fails that one file.
> > Handle late-appearing keys with `modules-load.d` or udev; do not rely on boot order.
> > Detect drift by reading live values (`sysctl -n` or the file) and comparing them to the rendered files, and alert on mismatch, because a running process, a container runtime, or an admin can change them and the files will not show it.
> > For writes that the kernel may accept but not honor (the `core_pattern` incident), read back after write.
> > Gate rollout by canary with a measured metric, since a global tunable has no per-service blast-radius control.
> >
> > Follow-up: How do you roll back, given there is no kernel-side undo?

> [!question] L7: Why did Linux remove `_sysctl(2)`, and what does the replacement design cost you?
>
> > [!success]- Answer
> > The binary interface used integer name vectors whose numbers changed between kernel versions and were not all documented, so applications could not rely on them; the man page calls it "worthless for applications", it warned from 2.6.24, and it was removed in Linux 5.5.
> > Text files with string names fix stability and let any tool use `cat` and redirection, and they inherit file permissions and mount-namespace control.
> > The costs are a parse per access, a one-write-at-offset-0 rule for numbers, no atomic multi-key update, no type information beyond the entry's handler, and the name-mangling ambiguity for names containing dots.
> > BSD kept the numeric MIB and added `sysctlnametomib` so a program resolves once and then calls by vector, which FreeBSD documents as about three times faster than by name.
> >
> > Follow-up: What guarantees does Linux give that a `/proc/sys` name will exist on the next kernel?

> [!question] L6: How do you set a sysctl before the first userspace process runs, and what do you lose compared with `sysctl.d`?
>
> > [!success]- Answer
> > Put `sysctl.KEY=VALUE` on the kernel command line, for example `sysctl.vm.swappiness=40`.
> > `do_sysctl_args` runs right before `init`, mounts a private procfs, and issues one `kernel_write` per parameter at position 0, exactly as if you had written the file.
> > You lose three things: modules (their tables do not exist yet, so the key is "parameter not found"), the dot-and-slash swap (every `.` becomes `/`), and any error signal (the failure is one kernel log line and the boot continues).
> > So verify the live value after boot and keep a `sysctl.d` file for anything a module owns.
> >
> > Follow-up: Why does the kernel mount a temporary procfs instead of keeping one?

> [!question] L7: Why can `/proc/sys/kernel/ns_last_pid` be mode 0666 yet refuse an unprivileged write, and what does that say about auditing sysctl permissions?
>
> > [!success]- Answer
> > The handler, `pid_ns_ctl_handler` in `kernel/pid_namespace.c`, returns `-EPERM` on a write unless `checkpoint_restore_ns_capable` holds for the PID namespace's user namespace; the source comment on the table entry says "permissions are checked in the handler".
> > Other examples are `proc_do_static_key` (`capable(CAP_SYS_ADMIN)`) and the per-namespace roots for `net` and `kernel.pid_max`, whose `permissions` hooks grant the owner bits to a namespace's capable user.
> > So the mode is the default gate and not the whole story: audit by table root and handler, and test by actually attempting the write as the identity in question.
> >
> > Follow-up: Why does `test_perm` refuse to give root write access to a 0444 entry, and what would break if it did?

## Related

Prerequisites: [[initramfs-and-Boot-Scripts]]

Next: [[Kernel-Modules-and-dmesg]]

See also: [[Linux-Capabilities]], [[cgroups-v2-from-the-Shell]], [[Namespaces-from-the-Shell-unshare-and-nsenter]], [[systemd-Units-for-Scripts]], [[Init-Systems-SysV-and-systemd]], [[System-Calls-and-strace]], [[seccomp]], [[journald]], [[The-proc-Filesystem]], [[Resource-Limits-and-ulimit]]

## Further reading

- Linux kernel `fs/proc/proc_sysctl.c` - the procfs side: permission checks, the read/write path, registration, and the table validator.
- Linux kernel `kernel/sysctl.c` - the integer and string handlers, `sysctl_writes_strict`, and the parsing rules quoted above.
- Linux kernel `lib/kstrtox.c` - `_parse_integer_fixup_radix`, the source of the leading-zero octal behavior.
- Linux kernel `net/sysctl_net.c` - how per-network-namespace sysctls get permissions and ownership, and the "safe sysctl" registration check.
- Linux kernel `Documentation/admin-guide/sysctl/` and `Documentation/networking/ip-sysctl.rst` - the authoritative description and defaults of individual keys.
- man-pages `proc_sys(5)` and `sysctl(2)` - the value syntax promised to users and the history of the removed system call.
- `sysctl(8)`, `sysctl.conf(5)` (procps-ng) and `sysctl.d(5)`, `systemd-sysctl(8)` - the two persistence formats and their precedence rules.
- procps-ng `src/sysctl.c` and systemd `src/sysctl/sysctl.c` - the exact name translation, glob, and error-handling behavior.
- BusyBox `procps/sysctl.c` - the filesystem-probing name translation that differs from procps.
- FreeBSD `sysctl(3)` and `sysctl(8)` - the MIB design that Linux chose not to follow.
- Kubernetes "Using sysctls in a Kubernetes Cluster" and the OCI runtime-spec `config-linux.md` - how namespaced and node-level sysctls are exposed to containers.
- NVD CVE-2025-52881 and CVE-2025-31133 - what a failure of the `/proc` write protections looks like in a container runtime.
- Linux `Documentation/admin-guide/kernel-parameters.txt` entry `sysctl.*` and `process_sysctl_arg` in `fs/proc/proc_sysctl.c` - setting a sysctl before `init`, and why it fails quietly.
- systemd `units/systemd-sysctl.service.in` - the ordering and conditions that decide whether a boot-time file applies.
- Linux `kernel/pid.c`, `kernel/pid_namespace.c`, `kernel/pid_sysctl.h`, `kernel/ucount.c`, and `Documentation/admin-guide/sysctl/user.rst` - per-namespace tables, handler-level capability checks, and the per-user limits under `user.*`.
- POSIX.1-2024 XCU 2.8.1 and 2.9.1.1 - who performs a redirection and what a redirection error does to the command and to the shell.
- Linux commit `4396e46187ca` - a worked example of a tunable that was removed, and why copied tuning lists rot.
