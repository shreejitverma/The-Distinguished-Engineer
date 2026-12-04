---
type: concept
track: [sde, distinguished, low-latency, cloud-ai]
level:
status: solid
last_reviewed:
sources:
  - "https://man7.org/linux/man-pages/man7/namespaces.7.html"
  - "https://man7.org/linux/man-pages/man1/unshare.1.html"
  - "https://man7.org/linux/man-pages/man1/nsenter.1.html"
  - "https://man7.org/linux/man-pages/man2/unshare.2.html"
  - "https://man7.org/linux/man-pages/man2/setns.2.html"
  - "https://man7.org/linux/man-pages/man2/clone.2.html"
  - "https://man7.org/linux/man-pages/man2/ioctl_ns.2.html"
  - "https://man7.org/linux/man-pages/man7/user_namespaces.7.html"
  - "https://man7.org/linux/man-pages/man7/pid_namespaces.7.html"
  - "https://man7.org/linux/man-pages/man7/mount_namespaces.7.html"
  - "https://man7.org/linux/man-pages/man7/network_namespaces.7.html"
  - "https://man7.org/linux/man-pages/man7/cgroup_namespaces.7.html"
  - "https://man7.org/linux/man-pages/man7/time_namespaces.7.html"
  - "https://man7.org/linux/man-pages/man7/ipc_namespaces.7.html"
  - "https://man7.org/linux/man-pages/man7/uts_namespaces.7.html"
  - "https://man7.org/linux/man-pages/man8/lsns.8.html"
  - "https://man7.org/linux/man-pages/man8/ip-netns.8.html"
  - "https://raw.githubusercontent.com/util-linux/util-linux/master/sys-utils/unshare.c"
  - "https://raw.githubusercontent.com/util-linux/util-linux/master/sys-utils/nsenter.c"
  - "https://raw.githubusercontent.com/mirror/busybox/master/util-linux/unshare.c"
  - "https://raw.githubusercontent.com/mirror/busybox/master/util-linux/nsenter.c"
  - "https://raw.githubusercontent.com/torvalds/linux/master/kernel/nsproxy.c"
  - "https://raw.githubusercontent.com/torvalds/linux/master/kernel/pid_namespace.c"
  - "https://raw.githubusercontent.com/torvalds/linux/master/kernel/user_namespace.c"
  - "https://raw.githubusercontent.com/torvalds/linux/master/Documentation/admin-guide/sysctl/user.rst"
  - "https://raw.githubusercontent.com/torvalds/linux/master/Documentation/filesystems/sharedsubtree.rst"
  - "https://pubs.opengroup.org/onlinepubs/9799919799/idx/utilities.html"
  - "https://pubs.opengroup.org/onlinepubs/9799919799/utilities/V3_chap02.html"
  - "https://pubs.opengroup.org/onlinepubs/9799919799/utilities/id.html"
  - "https://nvd.nist.gov/vuln/detail/CVE-2022-0185"
  - "https://nvd.nist.gov/vuln/detail/CVE-2022-0492"
  - "https://ubuntu.com/blog/ubuntu-23-10-restricted-unprivileged-user-namespaces"
  - "https://discourse.ubuntu.com/t/noble-numbat-release-notes/39890"
  - "https://pkgs.alpinelinux.org/contents?file=unshare&branch=v3.22&repo=main"
  - "https://services.nvd.nist.gov/rest/json/cves/2.0?cveId=CVE-2022-0185"
  - "https://services.nvd.nist.gov/rest/json/cves/2.0?cveId=CVE-2022-0492"
  - "https://www.qualys.com/2025/three-bypasses-of-Ubuntu-unprivileged-user-namespace-restrictions.txt"
  - "https://man.freebsd.org/cgi/man.cgi?query=jail&sektion=8"
  - "https://raw.githubusercontent.com/torvalds/linux/master/include/uapi/linux/capability.h"
  - "https://raw.githubusercontent.com/mirror/busybox/master/shell/ash.c"
---

# Namespaces from the Shell: unshare and nsenter

> [!summary] Claim
> `unshare(1)` and `nsenter(1)` are thin wrappers over the `unshare(2)` and `setns(2)` system calls, so every behavior they show is a kernel rule about who owns a namespace, which process joins it, and what keeps it alive.

Part of [Linux System Interfaces](README.md) in [Shell and Unix Engineering](../README.md).

## TL;DR

- Mechanism: a namespace is a per-process reference to a kernel object; `unshare(2)` creates new ones for the caller (or for its children, for PID and time), `setns(2)` joins an existing one through a file descriptor on a `/proc/PID/ns/TYPE` link or a bind mount of one.
- Rule: every non-user namespace is owned by a user namespace, and creating or joining one needs `CAP_SYS_ADMIN` in the owning user namespace, so `unshare --user --map-root-user` is the unprivileged key to all the others.
- Trap: `unshare --pid` does not move the caller; only its children join the new PID namespace, so without `--fork` the first child becomes PID 1, and once it exits the next `fork` fails with `ENOMEM`.
- Portability: Linux only, and not in POSIX.1-2024 (the utilities index has neither command); util-linux has the full option set, BusyBox implements a subset, and macOS has no namespaces at all.
- When not to use it: for anything long-lived or security-relevant (service sandboxes, multi-tenant isolation), use a unit with sandbox options or a container runtime that also applies cgroups, seccomp, and capability bounding; bare namespaces are not a security boundary.

## Mental model

```mermaid
flowchart LR
  U["unshare(1)<br/>util-linux or BusyBox"] -->|"unshare(2) with CLONE_NEW* flags"| N["new namespaces<br/>caller joins, or only its children<br/>for PID and time"]
  UNS["user namespace<br/>owner of every other type"] -->|"CAP_SYS_ADMIN check"| N
  N -->|"bind mount of /proc/PID/ns/TYPE"| F["file on disk<br/>keeps the namespace alive"]
  P["/proc/PID/ns/TYPE<br/>magic symlink"] -->|"open() gives an fd"| E["nsenter(1)"]
  F -->|"open() gives an fd"| E
  E -->|"setns(2), then fork if PID, then exec"| T["target program<br/>runs inside the joined namespaces"]
```

`unshare(1)` calls `unshare(2)` with one `CLONE_NEW*` flag per requested type, and the kernel checks `CAP_SYS_ADMIN` in the user namespace that will own the result (the new one, when `--user` is also given).
The new namespaces vanish with their last member unless something pins them, and the two pins that matter from a shell are an open descriptor and a bind mount of the `/proc/PID/ns/TYPE` link onto a file.
`nsenter(1)` opens such a link or file, calls `setns(2)` on it, forks first if a PID namespace is involved, and execs the command.
The user namespace sits above the others in the diagram because it is the owner: it decides who may touch the rest.

## How it works

### The object model

A namespace wraps a global resource so that members see a private instance (namespaces(7)).
Linux has eight types (as of 2026-11, man-pages 6.19).

| Type | Flag | `unshare` option | `nsenter` option | Isolates | Since (kernel) |
| --- | --- | --- | --- | --- | --- |
| Mount | `CLONE_NEWNS` | `-m` | `-m` | mount points | 2.4.19 |
| UTS | `CLONE_NEWUTS` | `-u` | `-u` | hostname, NIS domain name | 2.6.19 |
| IPC | `CLONE_NEWIPC` | `-i` | `-i` | System V IPC, POSIX message queues | 2.6.19 |
| Network | `CLONE_NEWNET` | `-n` | `-n` | devices, stacks, ports, abstract UNIX sockets | 2.6.24 |
| PID | `CLONE_NEWPID` | `-p` | `-p` | process IDs | `unshare(2)` flag since 3.8 |
| User | `CLONE_NEWUSER` | `-U` | `-U` | user and group IDs, capabilities, root directory, keys | 3.8 (unprivileged) |
| Cgroup | `CLONE_NEWCGROUP` | `-C` | `-C` | cgroup root directory | 4.6 |
| Time | `CLONE_NEWTIME` | `-T` | `-T` | `CLOCK_MONOTONIC` and `CLOCK_BOOTTIME` | 5.6 |

The flag column and the "Since" values come from clone(2), unshare(2), and namespaces(7); the option letters from unshare(1) and nsenter(1).
A process's memberships are visible as symbolic links in `/proc/PID/ns/` (namespaces(7)): `cgroup`, `ipc`, `mnt`, `net`, `pid`, `pid_for_children`, `time`, `time_for_children`, `user`, `uts`.
Each reads as `type:[inode]`, for example `uts:[4026531838]`, and two processes are in the same namespace exactly when the device and inode of the links match.
Opening one of the links returns a handle that keeps the namespace alive while the descriptor stays open, and a bind mount of the link keeps it alive without any process or descriptor.

### unshare(2): what it changes and what it implies

`unshare(flags)` disassociates parts of the caller's execution context (unshare(2)).
For most types the caller itself moves into the new namespace.
PID and time are the exceptions: "The calling process is not moved into the new namespace", and only its subsequently created children are (unshare(2), CLONE_NEWPID and CLONE_NEWTIME).
The reason is stated in pid_namespaces(7): moving the caller would change its own idea of its PID as reported by `getpid()`, which would break applications and libraries, so a process's PID namespace membership is fixed at creation.
`/proc/PID/ns/pid_for_children` (since Linux 4.12) shows where children will go, and it stays empty until the first child exists.

The flags also imply others (unshare(2)):

- `CLONE_NEWNS` implies `CLONE_FS`, `CLONE_NEWIPC` implies `CLONE_SYSVSEM`, `CLONE_NEWPID` implies `CLONE_THREAD`.
- `CLONE_NEWUSER` requires a single-threaded caller, implies `CLONE_THREAD`, and since Linux 3.9 implies `CLONE_FS`.
- `CLONE_NEWUSER` fails with `EPERM` if the caller's effective user or group ID has no mapping in its current user namespace, or (since 3.9) if the caller is in a chroot.
- A second `unshare(CLONE_NEWPID)` in one process fails with `EINVAL`.

The kernel side is `unshare_nsproxy_namespaces()` in `kernel/nsproxy.c` (Linux master, read 2026-11): it returns 0 when no non-user flag is set, then takes the user namespace from the new credentials if `CLONE_NEWUSER` is also requested (otherwise the current one), and returns `-EPERM` unless `ns_capable(user_ns, CAP_SYS_ADMIN)`.
That single check is why `unshare --user --mount` works for an unprivileged user while `unshare --mount` does not: user_namespaces(7) guarantees the user namespace is created first, which hands the caller a full capability set inside it.
`copy_namespaces()` in the same file makes the equivalent check on the `clone(2)` path.

### The privilege model: the user namespace owns everything

User namespaces isolate user and group IDs, the root directory, keys, and capabilities (user_namespaces(7)).
Since Linux 3.8 no privilege is needed to create one (namespaces(7)).
Rules that matter from the shell:

- The new user namespace starts with no ID mapping, and the process in it has a full capability set there and none in the parent.
- A non-user namespace is owned by the user namespace of its creator, and "privileged operations on resources governed by the nonuser namespace require that the process has the necessary capabilities in the user namespace that owns" it (user_namespaces(7)).
- A capability in a user namespace is also held in all its descendants; the creator's effective UID at creation time is recorded as the owner, and a process in the parent with that effective UID has all capabilities in the child (user_namespaces(7)).
- `setns(2)` into a user namespace needs `CAP_SYS_ADMIN` in the target, which "necessarily implies that it is only possible to join a descendant user namespace"; re-entering your own user namespace is refused so a process cannot regain dropped capabilities (setns(2)).
- Joining a mount namespace additionally needs `CAP_SYS_CHROOT` and `CAP_SYS_ADMIN` in the caller's own user namespace, and `CAP_SYS_ADMIN` in the user namespace owning the target (setns(2)).
- Operations on resources that belong to no namespace stay privileged in the initial user namespace: setting the clock (`CAP_SYS_TIME`), loading modules, `mknod`, and mounting block-backed filesystems (user_namespaces(7)).
- Mounts allowed with `CAP_SYS_ADMIN` in the owning user namespace include bind mounts, `proc` and `sysfs` (3.8), `devpts`, `tmpfs`, `ramfs`, and `mqueue` (3.9), `bpf` (4.4), and `overlayfs` (5.11) (user_namespaces(7)).

Creating a user namespace is also bounded: `create_user_ns()` in `kernel/user_namespace.c` (Linux master, read 2026-11) returns `-ENOSPC` when the parent's level is above 32, counts the namespace against the creator's per-user limit, returns `-EPERM` if `current_chrooted()` or if the creator's UID or GID has no mapping in the parent, and then calls `security_create_user_ns()`, which is the hook an LSM uses to veto creation.

### ID mappings: uid_map, gid_map, setgroups

The mapping files are `/proc/PID/uid_map` and `/proc/PID/gid_map` (since Linux 3.5).
Each line is `inner outer count`, a one-to-one range mapping.
A map can be written once, up to 340 lines (since Linux 4.16; 5 up to 4.14), in a single `write(2)` smaller than a page, at offset 0, with non-overlapping ranges; a second write fails with `EPERM`, and rule violations with `EINVAL` (user_namespaces(7)).
Unmapped IDs show up as the overflow IDs, 65534 by default (`/proc/sys/kernel/overflowuid`, `overflowgid`), and `(uid_t)-1` is deliberately never mapped: the initial namespace's own map reads `0 0 4294967295`.

An unprivileged process may write only one line, mapping its own effective UID to something inside, and for the GID map it must first write `deny` to `/proc/PID/setgroups` (user_namespaces(7)).
The reason is a real security bug: a file with mode like `rwx---rwx` gives the group fewer rights than everyone else, so dropping groups with `setgroups(2)` could grant access.
In a user namespace where an unprivileged user is root, that would have been possible without privilege, so Linux 3.19 (backported widely) added `/proc/PID/setgroups`.
Once `gid_map` is written, `deny` can no longer be written, and a `deny` is permanent for the namespace and its descendants.
Since Linux 5.12 a mapping that maps parent UID 0 additionally needs `CAP_SETFCAP` at the right place, closing a hole where a process without `CAP_SETFCAP` could mint file capabilities by creating an identity-mapped namespace.

File access maps IDs back: for permission checks the process and file credentials are both converted to the initial user namespace, so `touch` as inner root creates a file owned by the real caller's UID on disk (user_namespaces(7)).
A set-user-ID program whose owner has no mapping runs without its set-user-ID effect, as if the filesystem were `nosuid`.

`unshare(1)` automates the write sequence (util-linux `sys-utils/unshare.c`, master read 2026-11).
For `--map-root-user` (`-r`) it sets user and group maps of `0 EUID 1` and `0 EGID 1`; after `unshare()` it writes `deny` to `/proc/self/setgroups` and then writes the GID map, using `map_id()`, which opens the file and writes `from to 1`.
`--map-users` and `--map-groups` (util-linux 2.39 changed the argument order to `inner:outer:count` to match `/proc/PID/uid_map`) build multi-line maps, and unshare(1) says the mapping is created with `newuidmap(1)` and `newgidmap(1)` when `unshare` runs unprivileged.
The `auto` and `subids` values and the shorthands `--map-auto` and `--map-subids` take the first block of the caller's entry in `/etc/subuid` and `/etc/subgid`.
`--map-current-user` (`-c`) maps your IDs to themselves.
The maps are written by a forked helper in the parent's context when needed (`map_ids_from_child()`), and the code refuses a map that does not fit "the kernel 4k limit".

### PID namespaces: init, reaping, and the fork rule

The first process created in a new PID namespace has PID 1 and is its `init` (pid_namespaces(7)).
It adopts orphans (unless a nearer ancestor is a subreaper through `PR_SET_CHILD_SUBREAPER`), and signals reach it only if it installed a handler, except that `SIGKILL` and `SIGSTOP` from an ancestor namespace are forced through.
When the init dies the kernel kills everything in the namespace with `SIGKILL`; this is `zap_pid_ns_processes()` in `kernel/pid_namespace.c` (Linux master, read 2026-11), which first "Don't allow any more processes into the pid namespace".
After that, a `fork(2)` into the namespace fails with `ENOMEM` (pid_namespaces(7)).
`unshare --pid` without `--fork` therefore has this sequence: the caller execs the program in the old PID namespace, the program's first child is PID 1, and when that child exits the program's next child fails.

Other rules:

- PID namespaces nest at most 32 deep (since Linux 3.7); `create_pid_namespace()` returns `-ENOSPC` past the maximum level.
- A process sees only its own PID namespace and descendants, and has one PID per level of the hierarchy where it is visible.
- `setns(2)` into a PID namespace works only for the same or a descendant namespace (an ancestor gives `EINVAL`), and it too affects only children.
- `getppid(2)` returns 0 for a process whose parent is outside its namespace.
- `/proc/sys/kernel/ns_last_pid` is virtualized per namespace and writable with `CAP_SYS_ADMIN`, or since Linux 5.9 `CAP_CHECKPOINT_RESTORE`, in the owning user namespace.

`/proc` is the usual surprise.
A `proc` mount "shows (in the `/proc/pid` directories) only processes visible in the PID namespace of the process that performed the mount" (pid_namespaces(7)).
The process that calls `unshare` is not in the new PID namespace, so `unshare --pid --mount-proc ps` without `--fork` mounts a `proc` for the old namespace and `ps` lists the host.
`unshare --mount-proc[=DIR]` implies `--mount`, makes sure the mount at `DIR` is private (the default recursive-private propagation already covers it; otherwise `unshare.c` calls `mount` with `MS_PRIVATE|MS_REC` on it), then mounts `proc` with `MS_NOSUID|MS_NOEXEC|MS_NODEV` (unshare.c, the `procmnt` block), and does so after the `--fork`, in the child that is PID 1.
Reading `/proc/self` as a symlink gives the caller's PID in the namespace of the mounting process, which is the man page's own example: `unshare --fork --pid --mount-proc readlink /proc/self` prints `1`.

`--fork` makes `unshare` a parent that waits for the child.
By default "unshare ignores SIGINT and SIGTERM and does not forward any signals to the child" while waiting (unshare(1)); the code blocks them before the fork (the "impatient parent" problem) and restores the mask in the child.
`--forward-signals` installs a handler that forwards `SIGTERM` and `SIGINT` instead, which matters when `unshare` is a service's main process.
If the child dies from a signal, `unshare` re-raises that signal on itself, so the calling shell sees death by signal rather than an exit code.
`--kill-child[=SIGNAME]` (default `SIGKILL`) sets `PR_SET_PDEATHSIG` in the child and checks a `pidfd` on the original parent to close the reparenting race (unshare.c); with `--pid`, killing `unshare` kills the init and so the whole namespace.

### Mount namespaces and propagation

A new mount namespace starts with a copy of the caller's mount list; later `mount(2)` and `umount(2)` do not propagate unless mounts are shared (mount_namespaces(7)).
Each mount has one of four propagation types, readable from the optional fields of `/proc/PID/mountinfo`: `shared:N` (peer group N), `master:N` (slave of N), `unbindable`, or nothing for private.
The type of a new mount comes from its parent: shared if the parent is shared, else private.
systemd marks everything shared at boot, so on most systems a plain `mount` namespace would still leak mounts, which is why `unshare(1)` since util-linux 2.27 runs the equivalent of `mount --make-rprivate /` in the new namespace (default `--propagation private`; `UNSHARE_PROPAGATION_DEFAULT` is `MS_REC | MS_PRIVATE` in `unshare.c`).
`--propagation unchanged` leaves the copied types alone.

The transitions have one non-obvious cell: making the only member of a peer group a slave makes it private (mount_namespaces(7), table note [1]).
The lab shows that on a real kernel.

When the new mount namespace is owned by a different (child) user namespace than the one it was copied from, it is "less privileged": shared mounts are reduced to slaves, and mounts copied as a unit are locked together and cannot be unmounted individually, though you can stack a new mount over them (mount_namespaces(7), restrictions [1] to [4]).
The man page's example: inside `unshare --user --map-root-user --mount`, `umount /etc/shadow` fails with `EINVAL` (printed by `mount(8)` as "not mounted") although `mount --bind` over it succeeds.

### UTS, IPC, network, cgroup, and time namespaces

- UTS: hostname and NIS domain name, copied from the creator at creation (uts_namespaces(7)).
- IPC: System V objects and POSIX message queues; all objects die with the last member; the `msgmax`, `shmmax`, and related `/proc/sys/kernel` knobs and `/proc/sys/fs/mqueue` are per namespace (ipc_namespaces(7)).
- Network: devices, IPv4 and IPv6 stacks, routes, firewall rules, `/proc/net`, `/sys/class/net`, port numbers, and the abstract UNIX socket namespace; a physical device lives in exactly one network namespace and returns to the initial one when its namespace dies, and `veth(4)` devices are destroyed (network_namespaces(7)).
- Cgroup: virtualizes the paths in `/proc/PID/cgroup` and `mountinfo` by making the creator's current cgroups the root; you must remount the cgroup filesystem inside to see the effect, and mounting cgroup v2 needs `CAP_SYS_ADMIN` in the user namespace owning the cgroup namespace (cgroup_namespaces(7), user_namespaces(7)); the controllers themselves are the subject of [[cgroups-v2-from-the-Shell]].
- Time: offsets for monotonic and boottime clocks in `/proc/PID/timens_offsets`; `CLOCK_REALTIME` is not virtualized; the namespace can only be created with `unshare(2)`, children join it, and writes to the offsets fail with `EACCES` once the first process exists, so the offsets must be set before any child runs (time_namespaces(7)).
  `unshare --time --boottime N` does that for you: `unshare.c` calls `settime()` between `unshare()` and the `fork()`.

`ip netns` is a convention layered on top (ip-netns(8)): a named network namespace is a file under `/var/run/netns/NAME` that is a bind mount of the namespace, and `ip netns exec NAME cmd` creates a mount namespace and bind mounts `/etc/netns/NAME/*` files over `/etc` so tools like `resolv.conf` can differ per namespace.
Deleting a name only unmounts it, so processes still inside keep the namespace, and a physical device moved into a namespace with a lingering process does not come back until the process exits.

### Persistent namespaces

`unshare --uts=/path/file` creates the namespace and bind mounts `/proc/PID/ns/uts` on the file, which must already exist; `nsenter --uts=/path/file` joins it later; `umount /path/file` releases it (unshare(1), nsenter(1)).
For `--mount=FILE`, the file's mount must not be shared, so the man page prepares a directory with `mount --bind d d; mount --make-private d`.
Persistent PID and time namespaces use `pid_for_children` and `time_for_children`, and a persistent PID namespace needs `--fork` so a child exists; that is why `unshare.c` comments "force child forking before mountspace binding so pid_for_children is populated".
With `--mount` or `--user` plus a file, `unshare` first forks a helper (`bind_ns_files_from_child()`) that waits for the parent's `unshare()` and then binds the links; because the helper was forked before the call, the bind mounts are made in the original mount namespace, where the file lives and where `nsenter` will later look.
`lsns(8)` can list namespaces from `/proc`, but warns that it "is not able to see persistent namespaces without processes", while its `--persistent` option lists namespaces without processes; check the behavior on your version before depending on either.

### nsenter(1): join, fork, exec

Given `-t PID` (or explicit files), `nsenter` opens the files, calls `setns(2)` for each, and execs the command (nsenter.c, master read 2026-11).
Details a distinguished engineer should know:

- It opens the root and working directory descriptors before switching namespaces (`--root`, `--wd`), so a directory in the old namespace can act as a tunnel; `--wdns` opens after.
- It enters every requested namespace except the user namespace first and ignores errors, then enters the user namespace if requested, then retries the rest and reports errors.
  The source comment says why: "if we're deprivileging the container we'll enter the user namespace last and if we're privileging it then we enter the user namespace first (because the initial setns will fail)".
- With `--user` and no `--preserve-credentials` it sets UID and GID to 0 (or `--setuid` and `--setgid`; the literal `follow` takes the target's) and drops supplementary groups, trying `setgroups(0, NULL)` both before and after the join and complaining only if both fail.
- With `--all` it skips the user namespace if it is the same as the caller's, because `setns(2)` refuses re-entry (nsenter(1), nsenter.c).
- Entering a PID namespace makes it fork by default, so the command is a member and its children are too; `--no-fork` execs directly, which leaves the process outside but its children inside.
  The parent loops in `waitpid(..., WUNTRACED)` and mirrors stop and continue to the child.
- `--net-socket FD` (Linux 5.6) enters the network namespace of a socket of the target process; `--user-parent` needs Linux 4.9; selecting a namespace by ID (`--mount=:nsid`) needs Linux 6.19 (nsenter(1) NOTES, as of 2026-11).
- `--env` takes the target process's environment; without it, you keep your own.

A shell cannot do any of this itself: `setns(2)` into a mount or user namespace fails if the caller shares `CLONE_FS` state with other processes or is multithreaded (setns(2)), and there is no builtin.
The idiom for "become the namespaced shell" is `exec nsenter -t PID -a sh`, not a function.

### Seeing it at the system call level

```sh
strace -f -e trace=unshare,setns,mount,clone,clone3,openat \
  unshare --user --map-root-user --mount --pid --fork --mount-proc true
```

Look for an `unshare` call carrying the three `CLONE_NEW*` flags, then writes to `/proc/self/setgroups`, `uid_map`, and `gid_map`, a `mount` of `/` with `MS_REC|MS_PRIVATE` for propagation, a fork, and a `mount("proc", "/proc", "proc", MS_NOSUID|MS_NOEXEC|MS_NODEV, ...)` in the child.
This is the expected shape from `unshare.c`, not captured output; see [[System-Calls-and-strace]] for how to read it and why `strace` itself may be blocked in a container.

## Numbers and limits

| Quantity | Value | Source and date |
| --- | --- | --- |
| Maximum PID namespace nesting | 32 levels, since Linux 3.7 | pid_namespaces(7), man-pages 6.19; `create_pid_namespace()` returns `-ENOSPC` past `MAX_PID_NS_LEVEL`, kernel master read 2026-11 |
| Maximum user namespace nesting | 32 levels, `EUSERS` from 3.11 to 4.8, `ENOSPC` since 4.9 | user_namespaces(7), unshare(2); `create_user_ns()` tests `parent_ns->level > 32`, kernel master read 2026-11 |
| `uid_map` and `gid_map` lines | 340 since Linux 4.16, 5 up to 4.14; whole write under one page | user_namespaces(7), man-pages 6.19 |
| `unshare(1)` map buffer | 4096 bytes, error text "too large for kernel 4k limit" | util-linux `unshare.c`, `map_ids_internal()`, master read 2026-11 |
| Overflow ID for unmapped IDs | 65534 by default | user_namespaces(7); read live from `/proc/sys/kernel/overflowuid` in the lab |
| Unmappable ID | `(uid_t)-1`, shown as 4294967295 | user_namespaces(7) |
| Per-user namespace limits | `/proc/sys/user/max_{cgroup,ipc,mnt,net,pid,time,user,uts}_namespaces`; default is half of `threads-max` in the initial user namespace and `MAXINT` below; exceeding gives `ENOSPC` | namespaces(7), `Documentation/admin-guide/sysctl/user.rst` (files since 4.9, `max_time_namespaces` since 5.7) |
| Time namespace offset range | nanoseconds at most 999999999; clock may not go negative nor exceed about 146 years | time_namespaces(7) |
| Namespace handle files | `/proc/PID/ns/*`, symlinks since 3.8, `pid_for_children` since 4.12, `time` since 5.6 | namespaces(7) |
| `setns(2)` with a pidfd | since Linux 5.8; time namespaces joinable since 5.8 | setns(2) |
| `unshare(1)` private-propagation default | since util-linux 2.27 | unshare(1) |
| `nsenter` selection by namespace ID | needs Linux 6.19 | nsenter(1) NOTES, as of 2026-11 |
| Numbers produced by the lab | `uid_map` inside `--map-root-user` is `0 1000 1`; unmapped IDs read 65534; the initial map is `0 0 4294967295`; the shell under `--pid --fork` has PID 1, without `--fork` PID 108 | lab probes run once on Linux 7.2.12 (Debian 13 container, util-linux 2.41.5, uid 1000) on 2026-11-28; see Worked example |

The per-user limits are accounted against every ancestor user namespace's creator UID, so nesting cannot be used to escape them (namespaces(7)).
A limit of 0 is exceeded by the first creation, so it surfaces as `ENOSPC` ("No space left on device"), not as a permission error; if the host's `max_user_namespaces` is 0, the lab asserts exactly that text.

## Portability

| Environment | Behavior | Evidence |
| --- | --- | --- |
| POSIX.1-2024 sh and utilities | no `unshare`, `nsenter`, `chroot`, `mount`, `hostname`, or `ip` in the utilities index; `id` and `readlink` are there, and `id -u` is the effective ID while `id -ru` is the real ID | utilities index and `id` page fetched 2026-11 |
| POSIX arithmetic in the lab probe | hexadecimal constants are required in `$((...))`, but only signed long arithmetic is, which C allows to be 32 bits wide, so parsing the 41-bit `CapEff` mask (`CAP_LAST_CAP` is 40, `CAP_SYS_ADMIN` is 21) relies on the wider integers the tested shells use; the probe ran under dash 0.5.12 on 64-bit Linux | POSIX.1-2024 XCU 2.6.4; `include/uapi/linux/capability.h`, master read 2026-11 |
| macOS, any shell including bash 3.2 | no namespaces and no `/proc`; every lab mode prints `unsupported: Darwin` | lab, run on the macOS host (Darwin 27.3.0, arm64) on 2026-11-28 |
| bash, zsh (native and `--emulate sh`), dash, ksh93, mksh, yash, posh, BusyBox ash | the namespace semantics do not depend on the invoking shell, because `unshare` and `nsenter` are external programs; the lab runs one probe under each | follows from `unshare(1)` and `nsenter(1)` being external commands; the probes were run once on Linux under Debian 13 `sh` (dash 0.5.12) on 2026-11-28, not yet under every shell |
| Shells that exec the last command of `sh -c 'a; b'` in place | bash 5.1 and later, zsh, ksh93, yash, BusyBox ash do; dash, mksh, posh, and bash 4.4 and older fork it; so `unshare --pid sh -c 'a; b'` without `--fork` can keep `b` out of the namespace's child rule | measured in the shell matrix |
| Signal death of the child | `unshare` re-raises it on itself; the status the shell then reports is 128 + N in most shells, 256 + N in ksh93, 384 + N in yash | unshare.c; measured in the shell matrix |
| Native zsh | does not field split an unquoted parameter (measured), so `flags='--pid --fork'; unshare $flags cmd` would pass one word that `unshare` cannot parse (derived, not run); use positional parameters (`set -- --pid --fork`) or write the options inline | split behavior measured in the shell matrix |
| posh | aborts on an empty `"$@"` under `set -u`; wrappers should pass `${1+"$@"}` | measured in the shell matrix |
| util-linux `unshare` | all eight types, `--fork`, `--forward-signals`, `--kill-child`, `--mount-proc`, `--map-*`, `--propagation`, `--setgroups`, `--time` with `--boottime` and `--monotonic`, `--root`, `--wd`, `--setuid`, `--setgid` | unshare(1) as of 2026-11 |
| BusyBox `unshare` | `-m -u -i -n -p -U`, `-f`, `-r`, `--mount-proc[=DIR]`, `--propagation`, `--setgroups`; no cgroup, time, `--kill-child`, `--map-user`, `--map-current-user`, `--root`, or `--wd` | BusyBox `util-linux/unshare.c`, master read 2026-11; `unshare --help` of BusyBox 1.37.0 in the Alpine 3.22 matrix image, run 2026-11-28, lists exactly these |
| util-linux `nsenter` | all eight types, `--all`, `--target PID[:inode]`, `--setuid`, `--setgid`, `--preserve-credentials`, `--root`, `--wd`, `--wdns`, `--no-fork`, `--env`, `--join-cgroup` | nsenter(1) as of 2026-11 |
| BusyBox `nsenter` | `-t`, `-m -u -i -n -p -U` with optional FILE, `-S`, `-G`, `--preserve-credentials`, `-r`, `-w`, `-F`; no cgroup, time, or `--all` | BusyBox `util-linux/nsenter.c`, master read 2026-11; `nsenter --help` of BusyBox 1.37.0 on Alpine 3.22, run 2026-11-28 |
| BusyBox `hostname`, `mount` | `hostname NAME` sets; `mount` accepts `--make-shared`, `--make-slave`, `--make-private` and the `r` forms | BusyBox `networking/hostname.c`, `util-linux/mount.c`, master read 2026-11; on Alpine 3.22, `mount --make-shared` then `--make-slave` of a sole-peer tmpfs inside `unshare -rm` left it private (no optional field in `mountinfo`), run 2026-11-28 |
| BSD, macOS | FreeBSD isolates with jails (`jail(8)`, `jexec(8)`), a different mechanism with its own commands; this note does not cover the other BSDs; macOS has none | FreeBSD `jail(8)` man page, fetched 2026-11; macOS from the lab run on the host, 2026-11-28 |

Which `unshare` runs is a property of the image, not of the shell: on Alpine it is the BusyBox applet unless `util-linux-misc` is installed (Alpine 3.22 `main` ships `/usr/bin/unshare` in `util-linux-misc`, per pkgs.alpinelinux.org, as of 2026-11; the matrix's Alpine image has only the applet), so a script that needs `--time` or `--kill-child` should probe with `unshare --help 2>&1` rather than assume.

## Worked example

The lab lives at [lab](../labs/12-namespaces-from-the-shell-unshare-and-nsenter/).
It has `ns_probe.sh` (runs under the shell under test), `ns_inner.sh` (runs inside the namespaces under the system `sh`), and `ns_test.bats` (14 tests, none skipped).
Each test that creates namespaces first runs a gate (the `privilege` test reads its own capability bit instead) that tries the exact `unshare` commands it needs, and asserts the full behavior when the gate is open; when the host or container blocks it, the test asserts that the refusal text is a documented errno and that the success output is absent.
That matters because container runtimes commonly refuse `unshare` through seccomp, and Ubuntu 24.04 restricts unprivileged user namespaces (see Security and robustness).
Under the Docker default seccomp profile the Debian matrix container refused every gate line with `unshare: unshare failed: Operation not permitted`, so the capture below used `--security-opt seccomp=unconfined --security-opt apparmor=unconfined`.

A simplified excerpt of the gate (`ns_probe.sh`):

```sh
try userns unshare --user true
try rootmap unshare --user --map-root-user true
try uts unshare --user --map-root-user --uts hostname lab-gate
try mount unshare --user --map-root-user --mount mount -t tmpfs none "$scratch/g"
try pid unshare --user --map-root-user --pid --fork true
```

A simplified excerpt of the PID rule (`ns_inner.sh`, run once with `--fork` and once without):

```sh
/bin/echo first
/bin/echo second
:
```

The trailing `:` stops a shell that execs its last command in place from hiding the second `fork`.
The persistence test creates a UTS namespace in a file, joins it with `nsenter`, and releases it:

```sh
: >"$d/uts-ns"
unshare --uts="$d/uts-ns" hostname lab-persist
nsenter --uts="$d/uts-ns" uname -n    # prints lab-persist
umount "$d/uts-ns"
```

Captured on Linux 7.2.12 (Debian 13 matrix image, util-linux 2.41.5, `sh` is dash 0.5.12, UID 1000, gate open) on 2026-11-28:

```text
$ ns_probe.sh gate
userns=ok
rootmap=ok
uts=ok
mount=ok
pid=ok
$ ns_probe.sh idmap
uid=0 gid=0 uid_map=0 1000 1 setgroups=deny
$ ns_probe.sh unmapped
uid=65534 gid=65534
overflowuid=65534
$ ns_probe.sh pid-self-fork
1
$ ns_probe.sh pid-self-nofork
108
$ ns_probe.sh pid-kids-nofork
first
$ echo $?
2
$ ns_probe.sh pid-kids-fork
first
second
$ ns_probe.sh persist
entered=lab-persist
outer-is-unchanged=yes
after-umount=refused
$ ns_probe.sh target
target=lab-target
$ ns_probe.sh mountprop
new=private
made-shared=shared
slave-of-sole-peer=private
inside=inside-file
outside=
```

The `pid-kids-nofork` probe discards standard error; run by hand, the same step prints `sh: 1: Cannot fork` from dash for the second command and exits 2, which is the `ENOMEM` rule seen from a shell.
The `privilege` probe in that container printed `cap_sys_admin=0` and `plain-uts=blocked:unshare: unshare failed: Operation not permitted`, the `CAP_SYS_ADMIN` check without a user namespace.

Captured on the macOS host (Darwin 27.3.0, arm64, bats, `sh`) on 2026-11-28, where only the "unsupported" branch exists:

```text
1..14
ok 1 procns lists every handle namespaces(7) documents for a process
...
ok 14 a non-user namespace needs CAP_SYS_ADMIN
```

All 14 passed on the host.
On Linux the probes above were run once by hand, not through `bats`; the integrator's matrix run decides the Linux branches of the suite under every shell.

An interactive recipe that uses everything above, unprivileged:

```sh
unshare --user --map-root-user --mount --pid --fork --mount-proc sh -c 'echo "pid=$$"; ps -o pid,comm'
```

It should print `pid=1` and a `ps` listing of only that shell and `ps` (only `ps` if your `sh` execs its last command in place), provided the container permits mounting `proc`.
In the Debian matrix container it did not, even with seccomp and AppArmor unconfined: `unshare: mount /proc failed: Operation not permitted` (measured 2026-11-28).
If it prints the host's processes, `--fork` was dropped.

## Pitfalls

> [!warning] --pid without --fork
> Trigger: `unshare --pid cmd`.
> Symptom: `cmd` itself keeps a host PID, only its first child is PID 1, and when that child exits the next `fork` fails with `ENOMEM` ("Cannot fork" or "Cannot allocate memory"); a shell script that runs two external commands loses the second.
> Fix: always pair `--pid` with `--fork`, then `--mount-proc` if tools read `/proc` (pid_namespaces(7); unshare(1) says `--fork` "is useful when creating a new PID namespace").

> [!warning] ps shows the host after --mount-proc
> Trigger: `unshare --pid --mount-proc ps` without `--fork`.
> Symptom: the process list is the host's, because a `proc` mount reflects the PID namespace of the process that mounted it, and the mounting process is still in the old namespace.
> Fix: add `--fork`; check with `readlink /proc/self`, which prints `1` in the right setup (pid_namespaces(7), unshare(1) example).

> [!warning] Unmapped user namespace
> Trigger: `unshare --user cmd` with no `--map-root-user`.
> Symptom: `id -u` prints 65534, `chown` and `setuid` calls fail, and files look owned by "nobody"; writing maps later fails with `EPERM` once one was written.
> Fix: use `--map-root-user` for a single identity, or `--map-users` with `/etc/subuid` for a range, and remember that an unprivileged map is one line plus `setgroups deny` (user_namespaces(7)).

> [!warning] Mount propagation leaks
> Trigger: creating a mount namespace by hand (`unshare(2)` from C, or `--propagation unchanged`) on a systemd host where `/` is shared.
> Symptom: mounts made in the new namespace appear in the host namespace, because the copied mounts are peers (mount_namespaces(7) NOTES says systemd remounts everything shared).
> Fix: use the `unshare(1)` default (`--make-rprivate /`, util-linux 2.27 and later) or call `mount(NULL, "/", MS_SLAVE | MS_REC, NULL)` yourself.

> [!warning] Persistent mount namespace on a shared mount
> Trigger: `unshare --mount=/some/file` where the file's mount is shared.
> Symptom: the bind mount of the namespace link fails with an error instead of creating the file's binding (unshare(1): "file must be located on a mount whose propagation type is not shared").
> Fix: `mount --bind d d; mount --make-private d` on the directory first, as the man page example does.

> [!warning] Locked mounts in a less privileged namespace
> Trigger: `umount` of an inherited mount inside `unshare --user --map-root-user --mount`.
> Symptom: `umount: /etc/shadow: not mounted.`, with `EINVAL` from `umount2(2)` under `strace`; the mount is locked, and a bind mount over it works instead (in the Debian matrix container, `unshare -Urm umount /etc/hostname` printed `umount: /etc/hostname: not mounted.` with status 32, measured 2026-11-28).
> Fix: stack over it rather than unmount, or create the namespace in the initial user namespace if you need real privilege (mount_namespaces(7), restriction [3]).

> [!warning] Time namespace offsets after the first child
> Trigger: `unshare --time bash` then writing `/proc/$$/timens_offsets` from a shell that has already run an external command.
> Symptom: `Permission denied` (`EACCES`), because the first process in the namespace freezes the offsets.
> Fix: pass `--boottime` and `--monotonic` to `unshare`, which sets them before the fork (time_namespaces(7); the man page's own session needs `bash --norc` to avoid the problem).

> [!warning] Deleting a network namespace with a live process
> Trigger: moving a physical NIC into a namespace, leaving a process there, then `ip netns del`.
> Symptom: the device is missing from the default namespace until the process exits (ip-netns(8)).
> Fix: `ip netns pids NAME | xargs kill` before `ip netns del NAME`.

> [!warning] Signals do not reach the namespaced program
> Trigger: running `unshare --fork prog` as a service's main process and stopping the service with `SIGTERM`.
> Symptom: `unshare` ignores `SIGTERM` and `SIGINT` while waiting for the child, so the child does not run its cleanup handlers (unshare(1)).
> Fix: add `--forward-signals`, or `--kill-child` if killing the whole tree is acceptable; a PID 1 without a handler for a signal also ignores it from inside the namespace (pid_namespaces(7)).

> [!warning] A namespace is not a sandbox
> Trigger: relying on `unshare --user` to confine untrusted code.
> Symptom: the code runs with a full capability set in its namespace and can reach every kernel interface that checks only namespaced capabilities; CVE-2022-0185 (a heap overflow in the filesystem context code) was reachable by an unprivileged user precisely "in case of unprivileged user namespaces enabled, otherwise needs namespaced CAP_SYS_ADMIN privilege" (NVD, published 2022-02-11), and CVE-2022-0492 let `release_agent` in cgroup v1 "bypass the namespace isolation unexpectedly" (NVD, published 2022-03-03).
> Fix: add seccomp ([[seccomp]]), capability bounding ([[Linux-Capabilities]]), and cgroup limits; consider disabling unprivileged user namespaces where nothing needs them.

## Security and robustness

- Attack surface: unprivileged user namespaces let an ordinary user reach code paths that were root-only (filesystem mounting, netfilter, `fsconfig`).
  Distributions answer in two ways: a sysctl that turns the feature off wholesale, and per-application policy.
  The Ubuntu blog for 23.10 says several distro kernels "carry a patch that allows for a sysctl to disable unprivileged user namespaces" and describes AppArmor policy that permits creation only to confined profiles with a `userns,` rule; the Noble 24.04 release notes say unprivileged and unconfined programs are restricted by default, with `kernel.apparmor_restrict_unprivileged_userns=0` as the system-wide opt-out (both fetched 2026-11).
  The 24.04 notes say the default profile allows creating the namespace but denies any use of capabilities inside it, so expect `unshare --user` to succeed while a later step such as writing `uid_map` is refused; the failing step is the map write: on 24.04, `unshare -U -r -m /bin/sh` as an ordinary user printed `unshare: write failed /proc/self/uid_map: Operation not permitted` (Qualys advisory on bypasses of the Ubuntu restriction, 2025), which is why the lab gate separates `userns` from `rootmap`.
- Disabling: setting `user.max_user_namespaces=0` makes `unshare(2)` return `ENOSPC` for user namespaces (`Documentation/admin-guide/sysctl/user.rst`; unshare(2)); see [[sysctl-and-proc-sys]].
  Per-user limits also bound fork-bomb-style namespace creation.
- Mapping safety: `setgroups` is denied for unprivileged maps because of `rwx---rwx` files; the `CAP_SETFCAP` rule since Linux 5.12 prevents an identity-mapped namespace from minting file capabilities usable in the parent.
- Inherited privilege: an `nsenter -t 1 -a` by anyone holding `CAP_SYS_ADMIN` and able to see the host's PID 1 enters every host namespace of that process; privileged containers that share the host PID namespace make that a one-line escape, so treat `--pid=host` plus `CAP_SYS_ADMIN` as host root (mechanism from setns(2); no incident is claimed here).
- Process hygiene: `nsenter` clears supplementary groups when entering a user namespace, and `--keep-caps` converts permitted capabilities to ambient for the exec; leave both defaults unless you can say why.
- Robustness in scripts: bound every wait on a namespaced process (a PID 1 that ignores a signal never dies from it), use `--kill-child` so killing the wrapper cleans up the tree, remove persistent namespace files with `umount`, and never `rm -rf` a directory that still has a namespace bind mounted in it.
- Environment: `nsenter` keeps your environment unless `--env` is given, and `unshare` has `--clear-env` and `--whitelist-env` to avoid leaking secrets into the child.

## The principal's view

The decision is whether the isolation is a convenience or a guarantee.
For a convenience (a private `/tmp`, a hostname in a test, a network namespace to test a client against a dead link, a PID namespace so a test harness can kill everything with one signal) `unshare` and `nsenter` in a shell script are the right tool: no daemon, no image, a few system calls, and the behavior is exactly the kernel's.
For a guarantee (untrusted code, multi-tenant execution, anything where a bypass is an incident) the trade-off flips: namespaces alone give views, not limits, and every part of the kernel that checks only `ns_capable` is attack surface, so the isolation must come with a seccomp filter, a capability bound, cgroup limits, and a policy on unprivileged user namespaces (the CVEs above are the pattern).
Use a unit with sandbox options or a container runtime for that, and keep the shell recipe for debugging and tests.

Costs and downsides, stated plainly: it is Linux-only and so breaks macOS developer machines unless wrapped; util-linux and BusyBox expose different option sets, so portable scripts must feature-detect; unprivileged mode depends on distro policy that can change under you; and PID namespaces plus `/proc` have enough sharp edges (fork rule, `proc` mounting, signal handling) that a script longer than a screen belongs in a program that calls `clone(2)` or `clone3(2)` directly and controls the order of operations.
When one process must reach another's view (debugging a container, running `tcpdump` in its network namespace), `nsenter -t PID -n` is the sanctioned shell tool and avoids installing tools inside the container.

## Interview questions

> [!question] L5: What does `unshare --user --map-root-user id -u` print, and why can an unprivileged user run it?
>
> > [!success]- Answer
> > It prints 0.
> > `--user` creates a user namespace first, which gives the process a full capability set inside it.
> > `--map-root-user` writes `0 EUID 1` to `uid_map` and `deny` to `setgroups` before the `gid_map` line.
> > An unprivileged process may write exactly one line mapping its own effective UID, so the kernel allows it.
> >
> > Follow-up: What does the same command print without `--map-root-user`?
> > It prints the overflow ID, 65534 by default, because the namespace has no mapping yet.

> [!question] L5: How do you keep a namespace alive after the process that created it exits, and how do you re-enter it?
>
> > [!success]- Answer
> > Bind mount the `/proc/PID/ns/TYPE` link onto a file, or keep a descriptor open on it.
> > `unshare --uts=FILE` does the bind mount, `nsenter --uts=FILE cmd` re-enters, and `umount FILE` releases it.
> > For a mount namespace the file's mount must not be shared.
> >
> > Follow-up: What else can pin a namespace besides these?
> > A child namespace of a hierarchical type, a user namespace that owns other namespaces, a `proc` or `mqueue` mount that refers to it, and a `pid_for_children` or `time_for_children` reference (namespaces(7)).

> [!question] L5: Predict the output of this command, assuming user namespaces are allowed.
>
> ```sh
> unshare --user --map-root-user --pid sh -c '/bin/echo a; /bin/echo b; :'
> ```
>
> > [!success]- Answer
> > It prints `a` on standard output, and the shell reports a failed fork for the second command on standard error (dash: `sh: 1: Cannot fork`, exit status 2, measured on Linux 7.2.12 on 2026-11-28).
> > Without `--fork` the shell stays in the old PID namespace and `/bin/echo a` is its first child, so that child is PID 1.
> > When it exits the namespace is torn down and the next fork returns `ENOMEM`.
> > With `--fork` it prints `a` and `b`.
> >
> > Follow-up: What changes if the trailing `:` is removed and `sh` is bash 5.2 or BusyBox ash?
> > Those shells exec the last command in place, so `/bin/echo b` runs without a fork in the old namespace and prints `b` (BusyBox ash printed `a` and `b`, measured on the same kernel; the bash behavior is from the shell matrix).

> [!question] L6: Why does `nsenter -t PID -p cmd` fork, and why does it enter the user namespace in a separate pass?
>
> > [!success]- Answer
> > `setns(2)` on a PID namespace changes only where future children go, never the caller's own PID namespace, so `nsenter` forks and runs `cmd` in the child.
> > Without the fork the command would stay outside and only its children would be inside; `--no-fork` gives that behavior on purpose.
> > It enters the other namespaces first and the user namespace last when deprivileging, because joining a user namespace removes capabilities in the previous one, and first when privileging, because the earlier `setns` calls would fail.
> >
> > Follow-up: Why can a shell function not do this itself?
> > There is no builtin for `setns`, and a process that shares `CLONE_FS` state or is multithreaded cannot join a new mount or user namespace, so a helper process must exec the command.

> [!question] L6: Debug this script, which should list only the container's processes but prints the whole host.
>
> ```sh
> #!/bin/sh
> exec unshare --pid --mount-proc ps -ef
> ```
>
> > [!success]- Answer
> > `--pid` does not move `unshare` into the namespace, so the `proc` mounted by `--mount-proc` is a view of the old PID namespace, and `ps` runs there too.
> > Add `--fork` so the program runs in a child that is PID 1: `exec unshare --pid --fork --mount-proc ps -ef`.
> > Add `--user --map-root-user` as well if the script runs unprivileged.
> >
> > Follow-up: How do you verify the fix without `ps`?
> > `readlink /proc/self` prints `1` inside the namespace (pid_namespaces(7)).

> [!question] L6: Why does `umount /etc/shadow` fail inside `unshare -Urm` although `mount --bind` over it works?
>
> > [!success]- Answer
> > The new mount namespace is owned by a less privileged user namespace than the one it was copied from, so the inherited mounts are locked together.
> > `umount2(2)` returns `EINVAL` for a locked mount, but stacking a new mount on top is allowed, because it only changes the view in this namespace.
> > The lock exists so that a bind mount hiding `/etc/shadow` in a privileged namespace cannot be removed to reveal the file.
> >
> > Follow-up: What happens to shared mounts in such a namespace?
> > They are reduced to slave mounts, so mounts made there never propagate back to the more privileged namespace.

> [!question] L7+: Why does a service started with `unshare --fork --pid -- app` ignore `systemctl stop` until the stop timeout expires, and what do you change?
>
> > [!success]- Answer
> > While waiting, `unshare` ignores `SIGINT` and `SIGTERM` and does not forward them, so `app` never sees the termination request.
> > Use `--forward-signals`, which forwards both signals to the child and implies `--fork`, and add `--kill-child` so the namespace tree dies with the wrapper.
> > Better still, let the unit apply sandbox options directly so there is no wrapper process; see [[systemd-Units-for-Scripts]].
> >
> > Follow-up: What does a signal sent from inside the namespace need in order to reach PID 1?
> > PID 1 must have installed a handler for it, because only `SIGKILL` and `SIGSTOP` from an ancestor namespace are forced through (pid_namespaces(7)).

> [!question] L7+: Security wants unprivileged user namespaces off fleet-wide while CI relies on rootless containers, so how do you decide and what do you measure?
>
> > [!success]- Answer
> > Unprivileged user namespaces expose root-only kernel code to local users, as the NVD record for CVE-2022-0185 states, so hosts that run untrusted local code should have them off or policy-gated.
> > The options are a sysctl (`user.max_user_namespaces=0`, which makes creation fail with `ENOSPC`), an LSM policy that allows named applications (the Ubuntu AppArmor model), or confining the use to dedicated CI hosts.
> > Measure the exposure first: which binaries create user namespaces (an audit of `unshare` and `clone` with `CLONE_NEWUSER`), and what breaks when the limit is 0.
> > The trade-off is breakage of browsers, build sandboxes, and rootless containers against a smaller kernel attack surface.
> >
> > Follow-up: What is the failure signature when policy blocks only part of the setup?
> > `unshare --user` can succeed while a later step is refused, so a probe must exercise the whole command line, not only the first call.

> [!question] L7+: Design a test harness that runs each test in a throwaway network, mount, and PID namespace without root, and cleans up after crashes.
>
> > [!success]- Answer
> > Start each test with `unshare --user --map-root-user --net --mount --pid --fork --mount-proc --kill-child`, so the harness is PID 1, `/proc` is accurate, and killing the wrapper kills the tree.
> > Inside, bring up the loopback device (`ip link set lo up`; a new network namespace starts with it down: `unshare -r -n ip link` on Alpine 3.22 printed `lo: <LOOPBACK> mtu 65536 qdisc noop state DOWN`, measured on Linux 7.2.12 on 2026-11-28) and mount a private `tmpfs` for scratch.
> > Gate the whole thing on a feature probe that runs the same flags on a no-op command, and fail loudly with the errno text when the host forbids it, because a silent fallback to no isolation hides leaks between tests.
> > Time-box each test, and make PID 1 reap and report its children.
> >
> > Follow-up: What breaks on macOS developer machines?
> > Everything: the commands and namespaces do not exist, so the harness needs a Linux VM or container, and the gate must say so rather than skip.

## Related

Prerequisites: [[System-Calls-and-strace]]

Next: [[cgroups-v2-from-the-Shell]]

See also: [[01-CS-Foundations/Operating-Systems/AOS/labs/lab-24-security/README|AOS lab 24: capabilities and namespaces]], [[Linux-Capabilities]], [[seccomp]], [[sysctl-and-proc-sys]], [[systemd-Units-for-Scripts]]

Across the vault: [[Docker-and-Container-Runtimes]].

## Further reading

- namespaces(7), https://man7.org/linux/man-pages/man7/namespaces.7.html - the type table, `/proc/PID/ns`, lifetime rules, and `/proc/sys/user` limits.
- user_namespaces(7), https://man7.org/linux/man-pages/man7/user_namespaces.7.html - the privilege model, map-writing rules, and the `setgroups` security story.
- pid_namespaces(7), https://man7.org/linux/man-pages/man7/pid_namespaces.7.html - init semantics, orphan adoption, `/proc` behavior, and the 32-level limit.
- mount_namespaces(7), https://man7.org/linux/man-pages/man7/mount_namespaces.7.html - shared subtrees, propagation tables, and locked mounts.
- unshare(1), https://man7.org/linux/man-pages/man1/unshare.1.html and nsenter(1), https://man7.org/linux/man-pages/man1/nsenter.1.html - the option sets and the persistent-namespace recipes.
- unshare(2) and setns(2), https://man7.org/linux/man-pages/man2/unshare.2.html and https://man7.org/linux/man-pages/man2/setns.2.html - flag implications, error cases, and join rules.
- util-linux `sys-utils/unshare.c` and `nsenter.c`, https://github.com/util-linux/util-linux/tree/master/sys-utils - the order of operations the tools really use.
- Linux `kernel/nsproxy.c`, `pid_namespace.c`, and `user_namespace.c`, https://github.com/torvalds/linux/tree/master/kernel - where the capability, limit, and teardown checks live.
- `Documentation/filesystems/sharedsubtree.rst`, https://github.com/torvalds/linux/blob/master/Documentation/filesystems/sharedsubtree.rst - the original design of propagation.
- ip-netns(8), https://man7.org/linux/man-pages/man8/ip-netns.8.html - the named-namespace convention under `/var/run/netns`.
- NVD CVE-2022-0185 and CVE-2022-0492, https://nvd.nist.gov/vuln/detail/CVE-2022-0185 and https://nvd.nist.gov/vuln/detail/CVE-2022-0492 - why namespaces alone are not a boundary.
- Ubuntu on restricted unprivileged user namespaces, https://ubuntu.com/blog/ubuntu-23-10-restricted-unprivileged-user-namespaces - the policy model and its sysctl.
