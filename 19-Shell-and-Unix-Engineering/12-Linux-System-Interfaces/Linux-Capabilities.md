---
type: concept
track: [sde, distinguished, low-latency, cloud-ai]
level:
status: solid
last_reviewed:
sources:
  - "https://man7.org/linux/man-pages/man7/capabilities.7.html"
  - "https://man7.org/linux/man-pages/man2/capget.2.html"
  - "https://man7.org/linux/man-pages/man2/prctl.2.html"
  - "https://man7.org/linux/man-pages/man2/PR_SET_NO_NEW_PRIVS.2const.html"
  - "https://man7.org/linux/man-pages/man2/PR_CAP_AMBIENT.2const.html"
  - "https://man7.org/linux/man-pages/man2/execve.2.html"
  - "https://man7.org/linux/man-pages/man7/user_namespaces.7.html"
  - "https://man7.org/linux/man-pages/man5/proc_pid_status.5.html"
  - "https://man7.org/linux/man-pages/man8/setcap.8.html"
  - "https://man7.org/linux/man-pages/man1/capsh.1.html"
  - "https://man7.org/linux/man-pages/man1/setpriv.1.html"
  - "https://man7.org/linux/man-pages/man5/systemd.exec.5.html"
  - "https://raw.githubusercontent.com/torvalds/linux/master/include/uapi/linux/capability.h"
  - "https://raw.githubusercontent.com/torvalds/linux/master/include/uapi/linux/securebits.h"
  - "https://raw.githubusercontent.com/torvalds/linux/master/include/linux/capability.h"
  - "https://raw.githubusercontent.com/torvalds/linux/master/security/commoncap.c"
  - "https://raw.githubusercontent.com/torvalds/linux/master/kernel/capability.c"
  - "https://raw.githubusercontent.com/torvalds/linux/v3.10/kernel/capability.c"
  - "https://raw.githubusercontent.com/torvalds/linux/master/kernel/user_namespace.c"
  - "https://raw.githubusercontent.com/torvalds/linux/master/Documentation/userspace-api/no_new_privs.rst"
  - "https://raw.githubusercontent.com/moby/moby/master/daemon/pkg/oci/caps/defaults.go"
  - "https://raw.githubusercontent.com/containerd/containerd/main/pkg/oci/spec.go"
  - "https://services.nvd.nist.gov/rest/json/cves/2.0?cveId=CVE-2000-0506"
  - "https://services.nvd.nist.gov/rest/json/cves/2.0?cveId=CVE-2022-0492"
  - "https://github.com/torvalds/linux/commit/24f6008564183aa120d07c03d9289519c2fe02af"
  - "https://raw.githubusercontent.com/torvalds/linux/v6.13/include/uapi/linux/securebits.h"
  - "https://raw.githubusercontent.com/torvalds/linux/v6.14/include/uapi/linux/securebits.h"
  - "https://raw.githubusercontent.com/torvalds/linux/master/Documentation/networking/ip-sysctl.rst"
  - "https://raw.githubusercontent.com/torvalds/linux/v4.11/net/ipv4/sysctl_net_ipv4.c"
  - "https://raw.githubusercontent.com/mirror/busybox/master/util-linux/setpriv.c"
---

# Linux Capabilities

> [!summary] Claim
> A Linux process is not "root or not root": the kernel checks one of 41 named privilege bits (as of 2026-11) in the thread's effective set, and `execve(2)` recomputes five per-thread sets from the file's `security.capability` attribute, the old sets, and the uid-0 compatibility rules, so you secure a program by controlling that transformation, not by choosing a uid.

Part of [Linux System Interfaces](README.md) in [Shell and Unix Engineering](../README.md).

## TL;DR

- Mechanism: privileged kernel operations call `capable()`, which tests one bit in the thread's effective set (`cap_capable()` in `security/commoncap.c`), and `execve(2)` computes `pP' = (pI & fI) | (fP & pB) | pA'` and `pE' = fE ? pP' : pA'` (capabilities(7)).
- Rule: grant the narrowest bit through the narrowest channel (ambient set from a unit file, or a file capability on one binary), shrink the bounding set, set `no_new_privs`, and read `/proc/PID/status` to prove the result.
- Trap: dropping capabilities without changing the uid is undone by the next `execve(2)`, because a process with uid 0 gets `pP' = pI | pB` back.
- Portability: capabilities are Linux only (the man page says no standard governs them; they derive from the withdrawn POSIX.1e draft), so on macOS and the BSDs the lab probe prints `unsupported` and there is no `/proc` to read.
- When not to use it: bits such as `CAP_SYS_ADMIN`, `CAP_SYS_MODULE`, and `CAP_SYS_PTRACE` are root in practice, so "least privilege" with them is theatre; use a separate process, a user namespace, or a VM boundary instead.

## Mental model

```mermaid
flowchart LR
  F["file xattr security.capability<br/>fP fI fE, revision 1 2 3"] -->|"execve"| X["cap_bprm_creds_from_file<br/>commoncap.c"]
  P["thread sets before<br/>pI pB pA pP pE"] -->|"execve"| X
  R["uid 0 or set-user-ID-root<br/>handle_privileged_root"] --> X
  V["no_new_privs, nosuid mount,<br/>ptrace, SECBIT_NOROOT"] -.->|"can veto or reshape"| X
  X --> N["thread sets after<br/>pP' pE' pA'"]
  N --> C["capable ns cap<br/>cap_capable"]
  C -->|"bit set in pE of the matching user namespace"| OK["privileged operation proceeds"]
  C -->|"otherwise"| E["EPERM"]
  N -->|"capset, prctl"| P
```

The file's three sets and the thread's old sets go into `execve(2)`, together with the root compatibility rules; vetoes such as `no_new_privs`, a `nosuid` mount, or being ptraced can strip the file's grants.
The result is a new permitted, effective, and ambient set, and only the effective set is consulted when the kernel asks `capable()` about a bit in a given user namespace.
The loop back from the new sets to the old ones is the thread's own `capset(2)` and `prctl(2)` calls, which can only shrink permitted and effective and can only add inheritable and ambient bits that are already allowed.

## How it works

### What a capability is

Capabilities split the traditional superuser power into units that can be enabled and disabled independently, and they are a per-thread attribute (capabilities(7), "DESCRIPTION", since Linux 2.2).
Each is a bit index in a 64-bit mask.
The kernel header defines indices 0 to 40, from `CAP_CHOWN` (0) to `CAP_CHECKPOINT_RESTORE` (40), and `CAP_LAST_CAP` is `CAP_CHECKPOINT_RESTORE` (`include/uapi/linux/capability.h`, as of 2026-11).
The 64-bit width is a hard technical limit that the man page cites as a reason to attach new features to an existing bit instead of adding one.
`/proc/sys/kernel/cap_last_cap` exposes the highest bit the running kernel knows (since Linux 3.2).

The man page's guidance to kernel developers is the best summary of the design: split root into pieces so that a compromised program with one bit can do less damage than a compromised root program.
It also names the failure of that design: `CAP_SYS_ADMIN` is overloaded to the point that the man page calls it "the new root" and tells developers not to choose it.
The lab's `capmask.sh decode` carries the 41 names, and the table in `name_of()` is the same list.

### The check: `capable()` to `cap_capable()`

A privileged operation in the kernel calls `capable(cap)` or `ns_capable(ns, cap)`.
`ns_capable_common()` in `kernel/capability.c` calls `security_capable()` and, when it succeeds, sets `PF_SUPERPRIV` on the task, so the kernel records that the task used a capability.
With only the capabilities module active, that reaches `cap_capable()` in `security/commoncap.c`, which walks from the target user namespace toward the root (`cap_capable_helper()`):

1. If the target namespace is the credential's own user namespace, the answer is whether the bit is set in `cred->cap_effective`.
2. If the target is at the same level or above the credential's namespace, the answer is no.
3. If the target's parent is the credential's namespace and the credential's effective uid owns the target namespace, the answer is yes for every capability.
4. Otherwise step to the parent namespace and repeat, so a capability in an ancestor namespace is a capability in all its descendants.

The comment above `cap_capable()` records a trap for kernel readers: it returns 0 for "has the capability" while `capable()` returns true.
Note the user-visible consequence of step 2: a capability is always relative to a user namespace, and a bit that you hold in a child namespace is worthless against a resource owned by the parent.

### The five thread sets

Each thread has five sets (capabilities(7), "Thread capability sets"):

| Set | Role | Rule worth memorising |
|---|---|---|
| Effective (pE) | the set the kernel tests | must be a subset of permitted at all times (`cap_capset()`) |
| Permitted (pP) | limiting superset for effective | can only shrink; regained only through `execve(2)` of a file that grants it |
| Inheritable (pI) | preserved across `execve(2)`, ANDed with the file's inheritable set | the new pI must be a subset of old pI plus the bounding set, and without `CAP_SETPCAP` also a subset of old pI plus old pP |
| Bounding (pB) | masks what a file can grant (`fP & pB`) and limits pI growth | per thread since 2.6.25; drop with `PR_CAPBSET_DROP` (needs `CAP_SETPCAP`), never restore |
| Ambient (pA) | survives an `execve(2)` of an unprivileged program | invariant: a bit is ambient only if it is both permitted and inheritable; since 4.3 |

`cap_capset()` in `security/commoncap.c` is the enforcement point for the `capset(2)` rules: inheritable growth is checked against `old pI | old pP` unless the caller has `CAP_SETPCAP`, and then in every case against `old pI | old pB`; the new permitted set must be a subset of the old permitted set; the new effective set must be a subset of the new permitted set; ambient is then masked to `pP & pI`.
That ordering is why a process that has dropped everything cannot get anything back, whatever its uid, and the lab's `capset` mode asserts the three `EPERM` results.

### System calls

`capget(2)` and `capset(2)` are the raw interface, and glibc has no wrapper, so you use `syscall(2)` or libcap (capget(2)).
The header carries a version and a pid, and the data is an array of two 32-bit triples (effective, permitted, inheritable) for versions 2 and 3:

| Version constant | Value | Notes |
|---|---|---|
| `_LINUX_CAPABILITY_VERSION_1` | `0x19980330` | one 32-bit word, capabilities 0 to 31 only |
| `_LINUX_CAPABILITY_VERSION_2` | `0x20071026` | two words; deprecated, the header comments "use v3" |
| `_LINUX_CAPABILITY_VERSION_3` | `0x20080522` | two words; the preferred value (`_KERNEL_CAPABILITY_VERSION` in `include/linux/capability.h`) |

`cap_validate_magic()` in `kernel/capability.c` handles an unknown version by writing the preferred version back into the header and returning `-EINVAL`.
`SYSCALL_DEFINE2(capget, ...)` then turns that `-EINVAL` into success when the data pointer is `NULL`, so the supported probe is `capget(&hdr, NULL)` with `hdr.version = 0`, which returns 0 and leaves `0x20080522` in the header.
The same `NULL` handling is present in `kernel/capability.c` at tags v3.10, v4.4, and v5.4 (as of 2026-11).
With a non-NULL data pointer the same call fails with `EINVAL`, which is what the man page documents, and the lab's `version` mode shows both.
`capset(2)` accepts only `pid` 0 or the caller's own thread id (`pid != 0 && pid != task_pid_vnr(current)` returns `-EPERM`), which is the kernel code behind the man page statement that VFS capabilities obsolete cross-process capability setting.

The `prctl(2)` operations that touch capabilities are:

- `PR_CAPBSET_READ` and `PR_CAPBSET_DROP` for the bounding set (invalid bit gives `EINVAL`, drop without `CAP_SETPCAP` gives `EPERM`; `cap_prctl_drop()` tests `CAP_SETPCAP` first, so an unprivileged drop of an invalid bit also gets `EPERM`).
- `PR_CAP_AMBIENT` with `RAISE`, `LOWER`, `IS_SET`, and `CLEAR_ALL`; `RAISE` fails with `EPERM` unless the bit is permitted and inheritable and `SECBIT_NO_CAP_AMBIENT_RAISE` is clear.
- `PR_SET_SECUREBITS` and `PR_GET_SECUREBITS`, `PR_SET_KEEPCAPS` and `PR_GET_KEEPCAPS`, and `PR_SET_NO_NEW_PRIVS` and `PR_GET_NO_NEW_PRIVS`.

From a shell you read the result in `/proc/PID/status`: `CapInh`, `CapPrm`, `CapEff` are hex masks, `CapBnd` has been there since 2.6.26, `CapAmb` since 4.3, and `NoNewPrivs` since 4.10 (proc_pid_status(5)).
Before Linux 3.8, nonexistent capabilities were shown as set, which is why old output is full of `f` digits; since 3.8 bits above `CAP_LAST_CAP` read as 0 (capabilities(7), "NOTES").

### File capabilities

Since Linux 2.6.24 a capability set can be attached to an executable in the extended attribute `security.capability`; writing it needs `CAP_SETFCAP`, and since 2.6.33 the feature is always compiled in (capabilities(7)).
The three file sets are permitted (formerly "forced"), inheritable (formerly "allowed"), and a single effective bit.
The attribute is a little-endian struct (`include/uapi/linux/capability.h`): a `magic_etc` word whose top byte is the revision and whose low bit `VFS_CAP_FLAGS_EFFECTIVE` is the effective flag, followed by two (permitted, inheritable) word pairs.

| Revision | `magic_etc` top byte | Size in bytes | Added |
|---|---|---|---|
| `VFS_CAP_REVISION_1` | `0x01` | 12 (`4 * (1 + 2*1)`) | original, 32-bit masks |
| `VFS_CAP_REVISION_2` | `0x02` | 20 (`4 * (1 + 2*2)`) | Linux 2.6.25, 64-bit masks |
| `VFS_CAP_REVISION_3` | `0x03` | 24 (`4 * (2 + 2*2)`) | Linux 4.14, adds `rootid` for namespaced file capabilities |

Revision 3 exists so that a root inside a user namespace can attach capabilities that apply only to processes whose uid 0 maps to the recorded root id, or to descendants of such a namespace.
The kernel converts between revisions transparently (`cap_convert_nscap()`, `cap_inode_getsecurity()`), so `setcap(8)` and `getcap(8)` need no changes; `setcap -n ROOTUID` records an explicit root id.

Three behaviours matter in practice:

- A file's capabilities are read in `get_file_caps()`, which returns early without granting anything if file capabilities are disabled (`no_file_caps` boot option), if `mnt_may_suid()` is false (the filesystem is mounted `nosuid`), or if the current task is not in the filesystem's user namespace or a descendant.
- Modifying the file removes the attribute: `cap_inode_need_killpriv()` reports whether `security.capability` exists, and `cap_inode_killpriv()` removes it with `__vfs_removexattr()`.
- `setcap -r` removes the attribute, but "setting an empty capability set is not the same as removing it": an empty set pins the file to no privilege even when the prevailing ambient and inheritable sets would otherwise bestow capabilities (setcap(8)).

### `execve(2)`: the transformation

The formula from capabilities(7), "Transformation of capabilities during execve()", with P for the thread before, P' after, and F for the file:

```
P'(ambient)     = (file is privileged) ? 0 : P(ambient)
P'(permitted)   = (P(inheritable) & F(inheritable)) | (F(permitted) & P(bounding)) | P'(ambient)
P'(effective)   = F(effective) ? P'(permitted) : P'(ambient)
P'(inheritable) = P(inheritable)
P'(bounding)    = P(bounding)
```

A "privileged" file here is one that has file capabilities or the set-user-ID or set-group-ID bit.
The implementation is `cap_bprm_creds_from_file()` in `security/commoncap.c`, in this order:

1. `get_file_caps()` clears `pP'`, reads the attribute, and `bprm_caps_from_vfs_caps()` computes `pP' = (pB & fP) | (pI & fI)`.
   If the file has its effective bit set (a "capability-dumb" binary that cannot be taught to raise bits itself) and `fP` has any bit that `pP'` lacks, the exec fails with `EPERM` (execve(2) lists this error), because running such a binary with less than it needs is a security risk.
   If the effective bit is clear the shortfall is silent, and the program is expected to cope.
2. `handle_privileged_root()` applies the compatibility rules unless `SECBIT_NOROOT` is set.
   If the file has capabilities and the exec is a set-user-ID-root exec by a non-root caller (`has_fcap && __is_suid(root_uid, new)`), nothing changes, so the process gains exactly the file's grant (the man page's "Set-user-ID-root programs that have file capabilities").
   The function returns before the effective flag is forced on, so in this case the file's own effective bit decides whether `pE'` is the new permitted set or empty.
   Otherwise, if the real or effective uid is root, `pP'` is overwritten with `pB | pI`, and if the effective uid is root the effective flag is forced on.
   The man page's simplification is `pP' = pI | pB` and `pE' = pP'`.
3. If the exec changes the effective uid or gid, or `pP'` gained bits over the old permitted set, and either `bprm->unsafe` has a flag other than the ptrace one (`no_new_privs` is one such flag, `LSM_UNSAFE_NO_NEW_PRIVS`) or the ptracer lacks the capability in the new namespace, the kernel clips the grant (`pP' = pP' & old pP`) and, if the caller lacks `CAP_SETUID` or `no_new_privs` is set, resets the effective ids to the real ids.
4. `pA'` is cleared if the file has capabilities or the ids changed; then `pP' |= pA'`; then `pE' = effective ? pP' : pA'`.
5. `SECURE_KEEP_CAPS` is cleared, and `bprm->secureexec` is set when the ids changed or the exec gave a non-root-real-uid process effective or permitted-beyond-ambient capabilities; the man page adds that ambient capabilities raised by `execve(2)` do not trigger the secure-execution mode of `ld.so(8)`.

The lab's `capmask.sh exec` is this algorithm over bit strings, with `--root`, `--suid-root`, `--nnp`, and the six sets as options.
It deliberately omits ptrace and LSM vetoes, and the lab's tests pin it to the man page's rows, for example "root with a bounding set of only `CAP_NET_BIND_SERVICE` ends with exactly that bit".

### uid changes and the securebits

To keep the 0-to-nonzero uid transition meaningful, `cap_task_fix_setuid()` calls `cap_emulate_setxuid()` on `setresuid(2)` and friends (unless `SECBIT_NO_SETUID_FIXUP`), with these effects (capabilities(7), "Effect of user ID changes on capabilities"):

- If one of the real, effective, and saved uids was 0 and all three become nonzero, permitted and effective and ambient are cleared, unless `SECBIT_KEEP_CAPS` is set (then permitted is kept, ambient is still cleared, and effective is cleared by the next rule whenever the effective uid left 0).
- If the effective uid goes from 0 to nonzero, effective is cleared.
- If the effective uid goes from nonzero to 0, permitted is copied to effective.
- A filesystem-uid change from 0 clears the file-related set `CAP_CHOWN`, `CAP_DAC_OVERRIDE`, `CAP_DAC_READ_SEARCH`, `CAP_FOWNER`, `CAP_FSETID`, `CAP_LINUX_IMMUTABLE`, `CAP_MAC_OVERRIDE`, and `CAP_MKNOD` from the effective set, and a change to 0 raises those of them that are in the permitted set (`CAP_FS_SET` in `include/linux/capability.h`, used by `cap_task_fix_setuid()`).

The securebits (`include/uapi/linux/securebits.h`) are per-thread flags, each with a companion "locked" bit at the next position:

| Flag | Bit | Companion lock | Effect |
|---|---|---|---|
| `SECBIT_NOROOT` | 0 | 1 | uid 0 gets no special treatment on `execve(2)` |
| `SECBIT_NO_SETUID_FIXUP` | 2 | 3 | skip the uid-change adjustments above |
| `SECBIT_KEEP_CAPS` | 4 | 5 | keep permitted across a uid change; always cleared by `execve(2)` |
| `SECBIT_NO_CAP_AMBIENT_RAISE` | 6 | 7 | forbid `PR_CAP_AMBIENT_RAISE` |

The header in the current tree also defines `SECURE_EXEC_RESTRICT_FILE` (8) and `SECURE_EXEC_DENY_INTERACTIVE` (10) with locks at 9 and 11, and the kernel treats those two as unprivileged restrictions that a task may place on itself (`SECURE_ALL_UNPRIVILEGED` in `securebits_need_setpcap()`).
They first appear in Linux 6.14: the `include/uapi/linux/securebits.h` of tag v6.13 does not define them and that of tag v6.14 does.

`PR_SET_SECUREBITS` needs `CAP_SETPCAP` except for those unprivileged bits, a non-change "requires privilege for legacy reasons", and the comment above `securebits_need_setpcap()` says "go read about the 'sendmail capabilities bug'".
The man page's recipe for a capabilities-only environment sets `SECBIT_KEEP_CAPS_LOCKED | SECBIT_NO_SETUID_FIXUP | SECBIT_NO_SETUID_FIXUP_LOCKED | SECBIT_NOROOT | SECBIT_NOROOT_LOCKED`, which locks the thread and all descendants into a mode where only file capabilities (and ambient bits) can grant privilege.
Creating a user namespace resets the securebits to their defaults, keeping only the unprivileged ones in the current tree (`set_cred_user_ns()` in `kernel/user_namespace.c`).

### `no_new_privs`

`prctl(PR_SET_NO_NEW_PRIVS, 1, 0, 0, 0)` (since Linux 3.5) promises that `execve(2)` grants nothing the caller could not already do: set-user-ID and set-group-ID bits and file capabilities become non-functional.
It is inherited by `fork` and `clone`, preserved across `execve`, and cannot be unset (setting the second argument to anything but 1 fails with `EINVAL`).
Its two uses, from the kernel documentation, are letting an unprivileged task install a seccomp filter (see [[seccomp]]) and cutting the attack surface of every setuid and file-capability binary for a whole uid.
The kernel document also warns that it does not stop privilege changes that do not use `execve()` (an appropriately privileged task can still call `setuid(2)`), and that LSMs may decline to tighten as well as to relax constraints, so a generic launcher that sets it can interfere with LSM sandboxing.

### User namespaces

A process that creates a user namespace with `CLONE_NEWUSER` or `unshare(2)`, or joins one with `setns(2)`, starts with a full capability set in the new namespace and no capabilities in the previous one, and `set_cred_user_ns()` sets `pP = pE = pB = ` the full set and `pI = pA = ` empty.
`execve(2)` then recomputes everything, so the process keeps its power only if its uid inside the namespace is 0 (after the uid map is written) or the file has a nonempty inheritable mask (user_namespaces(7), "Capabilities").
The lab's `userns` mode does exactly that sequence unprivileged and checks that, after the exec, the effective set equals the bounding set, which is the root branch of the formula observed on a real kernel.
Ubuntu 24.04 is the exception the lab also asserts: with `kernel.apparmor_restrict_unprivileged_userns` on, `unshare(CLONE_NEWUSER)` succeeds but moves the task to AppArmor's `unprivileged_userns` profile, the sets read inside the new namespace are empty, and writing the uid or gid map is refused (`userns=partial`; measured on the GitHub `ubuntu-24.04` runner on 2026-12-07).
The ownership rule means the namespace creator's euid in the parent namespace has all capabilities in it.
File-related bits (`CAP_CHOWN`, `CAP_DAC_OVERRIDE`, `CAP_DAC_READ_SEARCH`, `CAP_FOWNER`, `CAP_FSETID`) need the file's uid and gid to be mapped in the namespace, and `CAP_FOWNER` needs only the uid mapped (user_namespaces(7), "Operation of file-related capabilities").
The wider treatment of namespaces is in [[Namespaces-from-the-Shell-unshare-and-nsenter]].

### Containers and services

Docker's default capability list in `daemon/pkg/oci/caps/defaults.go` and containerd's `defaultUnixCaps()` in `pkg/oci/spec.go` are the same 14 bits: `CAP_CHOWN`, `CAP_DAC_OVERRIDE`, `CAP_FSETID`, `CAP_FOWNER`, `CAP_MKNOD`, `CAP_NET_RAW`, `CAP_SETGID`, `CAP_SETUID`, `CAP_SETFCAP`, `CAP_SETPCAP`, `CAP_NET_BIND_SERVICE`, `CAP_SYS_CHROOT`, `CAP_KILL`, and `CAP_AUDIT_WRITE` (as of 2026-11).
Summing their bit values gives the mask `00000000a80425fb`, and the lab decodes it back to those 14 names; containerd's default spec sets the bounding, permitted, and effective sets to this list and leaves inheritable and ambient empty (`spec.go`).
`CAP_SYS_ADMIN`, `CAP_NET_ADMIN`, `CAP_SYS_PTRACE`, and `CAP_SYS_MODULE` are not in the list.

systemd exposes the same knobs for services (systemd.exec(5)): `CapabilityBoundingSet=` removes bits from the bounding set (and from effective, permitted, and inheritable), `AmbientCapabilities=` sets the ambient set and automatically adds `keep-caps` to `SecureBits=` so a `User=` switch retains them, `NoNewPrivileges=` sets the flag for the service and its children, and `SecureBits=` takes `keep-caps`, `keep-caps-locked`, `no-setuid-fixup`, `no-setuid-fixup-locked`, `noroot`, and `noroot-locked`.
Prefix a list with `~` to invert it.
The unit-file mechanics belong to [[systemd-Units-for-Scripts]]; the cgroup side of containment is in [[cgroups-v2-from-the-Shell]].

### Tools from the shell

- `grep '^Cap' /proc/PID/status` shows the five masks, and `capsh --decode=MASK` prints names (`capsh --decode=3` gives `cap_chown,cap_dac_override`); `capsh --print` shows the prevailing state, and `capsh --drop=` removes bits from the bounding set (it needs `CAP_SETPCAP`).
- `setpriv` (util-linux) sets `--inh-caps`, `--ambient-caps`, `--bounding-set`, `--no-new-privs`, and `--securebits` for the command it runs, with the restrictions that an inheritable bit must be in the bounding set and an ambient bit must be both permitted and inheritable; its manual warns that dropping a bit from the bounding set without also dropping it from the inheritable set will confuse you.
- `setcap` and `getcap` (libcap) write and read the file attribute: `setcap cap_net_bind_service=ep FILE`, `setcap -v` to verify, `setcap -r` to remove.
- `getpcaps PID` prints another process's sets (libcap; named in capabilities(7), "SEE ALSO").

## Numbers and limits

| Quantity | Value | Source and date |
|---|---|---|
| Capabilities defined | 41 (indices 0 to 40); `CAP_LAST_CAP = CAP_CHECKPOINT_RESTORE` | `include/uapi/linux/capability.h`, as of 2026-11 |
| Width of a set | 64 bits ("currently limited to 64 bits") | capabilities(7), man-pages 6.19 |
| `capget` version constants | `0x19980330`, `0x20071026` (deprecated), `0x20080522` (preferred) | capability.h, `include/linux/capability.h`, as of 2026-11 |
| `security.capability` size | 12, 20, 24 bytes for revisions 1, 2, 3 | `XATTR_CAPS_SZ_*` in capability.h, as of 2026-11 |
| Default container capabilities | 14, mask `00000000a80425fb` | moby and containerd sources, as of 2026-11; mask summed and decoded by the lab (35 tests, macOS run) |
| File capabilities first available | 2.6.24; always on since 2.6.33 | capabilities(7) |
| Per-thread bounding set, 64-bit file masks | 2.6.25 | capabilities(7) |
| Securebits | 2.6.26 | capabilities(7) |
| Ambient set | 4.3 | capabilities(7), PR_CAP_AMBIENT(2const) |
| `no_new_privs` | 3.5; `NoNewPrivs` in `/proc/PID/status` since 4.10 | PR_SET_NO_NEW_PRIVS(2const), proc_pid_status(5) |
| Namespaced file capabilities (revision 3) | 4.14 | capabilities(7) |
| `CAP_BPF`, `CAP_PERFMON` | 5.8 | capabilities(7) |
| `CAP_CHECKPOINT_RESTORE` | 5.9 | capabilities(7) |
| Nonexistent bits shown as 1 in `/proc` | before 3.8 | capabilities(7), "NOTES" |

## Portability

| Environment | Behaviour | Evidence |
|---|---|---|
| Linux kernel | the full model above | kernel sources and man pages cited above |
| macOS | no Linux capabilities, no `/proc/PID/status`; `capmask.sh proc` prints `procfs: unavailable` and the C probe prints `unsupported` | lab tests "proc decoding reports the five sets on Linux and says unavailable elsewhere" and the probe tests, run on macOS 2026-11-29 |
| FreeBSD and other BSDs | not run here; capabilities(7) says no standard governs capabilities and the Linux design derives from the withdrawn POSIX.1e draft | capabilities(7), "STANDARDS" |
| Linux in a container | bounding set and effective set come from the runtime (Docker default is 14 bits); a restrictive seccomp policy can deny `unshare(CLONE_NEWUSER)`, and the probe's `userns` test asserts `ok`, `partial` (Ubuntu 24.04 AppArmor), and `denied` | moby and containerd sources; the test asserts all three arms |
| POSIX sh, macOS bash 3.2 (POSIX mode) | `capmask.sh` decode, encode, exec model, and `proc` give identical output | all 35 bats tests passed under `/bin/sh` (bash 3.2.57) on macOS, 2026-11-29 |
| `/bin/bash` (also 3.2.57 here), native zsh, dash, macOS `ksh` | `decode` and `encode` output identical to the above when run by hand; `exec` vectors identical under `/bin/sh`, native zsh, and dash | hand-run 2026-11-29 before the final reformat, not bats-asserted; no bash newer than 3.2 was run |
| current bash, `zsh --emulate sh`, ksh93u+m, mksh, yash, posh, BusyBox ash | not run for this lab; no output from these shells is claimed | none |
| GNU, BSD, BusyBox, uutils utilities | `capmask.sh` uses only `sort` (in one test, for ordering) and shell builtins; `capsh`, `setcap`, `getcap`, `getpcaps` come from libcap and `setpriv` from util-linux, none from coreutils; BusyBox has its own `setpriv` applet with `--nnp`, and `--inh-caps` and `--ambient-caps` when built with `FEATURE_SETPRIV_CAPABILITIES`, but no `--bounding-set` or `--securebits` | man pages; BusyBox [`util-linux/setpriv.c`](https://raw.githubusercontent.com/mirror/busybox/master/util-linux/setpriv.c) (as of 2026-11) |

## Worked example

The lab is [lab](../labs/12-linux-capabilities/): `capmask.sh` (pure `sh`), `cap_probe.c` (Linux syscalls), and `caps_test.bats`.

The decoder reads the sets as strings of 0 and 1 so that no shell needs 64-bit arithmetic; this is a simplified excerpt of its nibble loop:

```sh
# hex digit -> four bits, least significant bit first, appended starting at the last digit
case $hb_d in
  0) BITS=${BITS}0000 ;;
  1) BITS=${BITS}1000 ;;
  a | A) BITS=${BITS}0101 ;;
  f | F) BITS=${BITS}1111 ;;
esac
```

Captured on macOS 2026-11-29 under `/bin/sh` (bash 3.2.57), from `./capmask.sh`:

```
$ ./capmask.sh decode 00000000a80425fb
CAP_CHOWN
CAP_DAC_OVERRIDE
CAP_FOWNER
CAP_FSETID
CAP_KILL
CAP_SETGID
CAP_SETUID
CAP_SETPCAP
CAP_NET_BIND_SERVICE
CAP_NET_RAW
CAP_SYS_CHROOT
CAP_MKNOD
CAP_AUDIT_WRITE
CAP_SETFCAP
$ ./capmask.sh encode CAP_NET_BIND_SERVICE SYS_ADMIN 0
0000000000200401
$ ./capmask.sh exec --fp 400 --fe
pP'=0000000000000400
pE'=0000000000000400
pA'=0000000000000000
$ ./capmask.sh exec --fp 400 --fe --pb 0
EPERM capability-dumb
$ ./capmask.sh exec --root --pb 0400
pP'=0000000000000400
pE'=0000000000000400
pA'=0000000000000000
$ ./capmask.sh exec --suid-root --nnp --pp 0
pP'=0000000000000000
pE'=0000000000000000
pA'=0000000000000000
```

The same run of `bats caps_test.bats` printed `1..35` and 35 `ok` lines.
That run was on macOS, so the Linux arms of the probe tests (the `HAS_LINUX = yes` branches) were not executed; there the tests asserted the `unsupported` fallback.
A later fact-check corrected the model's set-user-ID-root case with file capabilities (`pE'` now follows the file's effective bit, as `handle_privileged_root()` returns before forcing it); the corrected test's two vectors were rerun by hand under `/bin/sh` and gave the asserted output, but bats was not rerun.

The probe, run on a Linux host as an unprivileged user, is expected to print the following (expected, not captured: no Linux host was available for this draft, and these values come from the kernel code cited above):

```
$ cap_probe version
null_data_ret=0 null_data_preferred=0x20080522
with_data_ret=-1 with_data_errno=EINVAL with_data_preferred=0x20080522
$ cap_probe capset
had_permitted=no
drop_all=OK
after_eff=0000000000000000 after_prm=0000000000000000 after_inh=0000000000000000
grow_permitted=EPERM
effective_not_in_permitted=EPERM
grow_inheritable=EPERM
restore=n/a
$ cap_probe nnp
get_before_set=0
set=OK
get_after_set=1
proc_nnp=1
unset=EINVAL
get_after_exec=1
$ cap_probe keepcaps
get_before_set=0
set=OK
get_after_set=1
get_after_exec=0
```

`get_before_set` can be 1 when the harness already runs with `no_new_privs`; the test does not assert it for `nnp`.
In the `userns` mode the expected output is `userns=denied errno=EPERM` (a seccomp or sysctl policy refuses `CLONE_NEWUSER`), `userns=partial` with empty sets (Ubuntu 24.04's AppArmor restriction), or `userns=ok`, followed by `exec_uid=0` and `exec_eff_equals_bnd=yes`, which is the root branch of the `execve(2)` formula observed on a real kernel.

## Pitfalls

> [!warning] Dropping capabilities but staying uid 0
> Trigger: a launcher empties the thread's permitted set with `capset(2)` or `capsh --caps=` and then `exec`s the service as uid 0.
> Symptom: the service has every capability in its bounding set again, because for a root exec the kernel overwrites `pP'` with `pB | pI` (`handle_privileged_root()`).
> Fix: shrink the bounding set (`capsh --drop=`, `setpriv --bounding-set`, or `CapabilityBoundingSet=`), or set `SECBIT_NOROOT` and lock it, or drop to a nonzero uid and grant only ambient bits.

> [!warning] Inheritable bits without ambient bits
> Trigger: `setpriv --inh-caps=+net_bind_service` or a unit that only lists the bit as inheritable, with a nonzero uid and a binary with no file capabilities.
> Symptom: the exec leaves `CapEff` empty, because the inheritable set only matters when the file's inheritable set also has the bit (`pI & fI`).
> Fix: use the ambient set, which exists for exactly this case; capabilities(7) says inheritable bits "are not generally preserved across execve" for non-root users and points to ambient.

> [!warning] File capabilities on a nosuid mount or under no_new_privs
> Trigger: `setcap cap_net_bind_service=ep ./server` succeeds, the binary lives on a filesystem mounted `nosuid` (a data volume, a container layer) or the caller set `no_new_privs`.
> Symptom: `bind(2)` to port 80 fails with `EACCES` and `CapEff` is `0000000000000000`; `getcap` still shows the attribute.
> Fix: execve(2) says the file's capabilities are ignored in both cases, and `get_file_caps()` returns early when `mnt_may_suid()` is false; move the binary, or use an ambient grant from the service manager.

> [!warning] A capability-dumb binary fails to exec
> Trigger: a file has the effective bit and a permitted bit that the caller's bounding set masks out (for example in a container that dropped it).
> Symptom: `execve(2)` fails with `EPERM`, not a runtime error from the program (`bprm_caps_from_vfs_caps()` returns `-EPERM` only when the effective flag is set).
> Fix: put the bit back in the bounding set, or give the file the permitted bit without the effective bit and let the program raise it with libcap; `capmask.sh exec --fp 400 --fe --pb 0` reproduces the case.

> [!warning] Capabilities that disappear when the file is rewritten or copied
> Trigger: `cp`, a package upgrade, an editor that writes in place, or `tar` without extended attributes.
> Symptom: the binary works until deployment, then fails with `EACCES` on the privileged call; `getcap` prints nothing.
> Fix: the kernel removes `security.capability` when the file is modified (`cap_inode_killpriv()`), and a copy that does not carry xattrs never had it; assign capabilities at install time (a package script) or move the grant into the unit file with `AmbientCapabilities=`.

> [!warning] Treating `CapBnd` all ones as "full" on old kernels
> Trigger: a script compares `CapBnd` with `ffffffffffffffff` or counts set bits to decide whether the process is privileged.
> Symptom: the answer is wrong across kernels; before Linux 3.8 nonexistent bits read as 1, since 3.8 they read as 0, and newer kernels add bits (the mask for 41 bits is `000001ffffffffff`).
> Fix: compare against the kernel's own bound (`/proc/sys/kernel/cap_last_cap`), or test the one bit you need; the lab's decoder marks bits above 40 as unassigned so a future capability fails a test loudly.

> [!warning] Setting `SECBIT_KEEP_CAPS` and expecting it to stick
> Trigger: a daemon calls `prctl(PR_SET_KEEPCAPS, 1)` before `setuid(2)`, then re-executes itself or a helper.
> Symptom: the helper has no capabilities; the flag is cleared by `execve(2)` (the code does `new->securebits &= ~issecure_mask(SECURE_KEEP_CAPS)`), and even with it set the effective set is cleared when the effective uid becomes nonzero, so the process must re-raise bits itself.
> Fix: prefer the ambient set; the lab's `keepcaps` mode asserts the flag reads 1 before the exec and 0 after.

> [!warning] A privilege drop that does not actually drop
> Trigger: a setuid program expects `setuid(getuid())` to be permanent while capability state still grants privilege; the historical Linux case is the "sendmail capabilities bug" (the name used in a `commoncap.c` comment), for which NVD records CVE-2000-0506: "Linux before 2.2.16 allows local users to cause a denial of service or gain privileges by setting the capabilities to prevent a setuid program from dropping privileges".
> Symptom: the program keeps a privileged identity after its drop code ran.
> Fix: after dropping, read `/proc/self/status` (or call `capget(2)`, `getresuid(2)`) and abort if any privileged state remains; lock the securebits so the kernel cannot reinstate it.

> [!warning] Namespace-local root is not host root, but namespace bugs are host bugs
> Trigger: a feature gates on a capability and the kernel checks it against the wrong user namespace, or a service is run with a broad bit such as `CAP_SYS_ADMIN` "to make it work".
> Symptom: NVD describes CVE-2022-0492 (the cgroups v1 `release_agent` write path in `kernel/cgroup/cgroup-v1.c`) as allowing privilege escalation that bypasses "namespace isolation unexpectedly".
> Fix: keep `CAP_SYS_ADMIN` out of the bounding set, use a user namespace so the capability is local to a namespace you own, and run the seccomp filter in [[seccomp]].
> The upstream fix (commit `24f6008564183aa120d07c03d9289519c2fe02af`, "cgroup-v1: Require capabilities to set release_agent") names the missing check: the release agent runs through `call_usermodehelper` with a full capability set, so `cgroup_release_agent_write()` and the `release_agent` mount option now return `EPERM` unless the opener's user namespace is `init_user_ns` and `capable(CAP_SYS_ADMIN)` holds, which is exactly a namespace-local `CAP_SYS_ADMIN` being accepted for a host-wide effect.

## Security and robustness

- Verify, do not assume: after any drop, read the five masks from `/proc/self/status` (or `capget(2)`) and compare with the intended sets, and test the negative case (the operation must fail with `EPERM`).
- Order the drop to fail closed: set `no_new_privs`, drop the bounding set, set and lock the securebits, change uid and gid and groups, and only then `exec` the service; each step narrows what the next step can regain.
- `no_new_privs` and the bounding set limit what `execve(2)` can grant; they do not limit what the process already holds, and `no_new_privs` does not stop `setuid(2)` by a still-privileged task (kernel documentation).
- Treat bits as classes, not names: `CAP_SYS_ADMIN` bundles mount, namespaces, `setns(2)`, many `ioctl(2)` calls, and seccomp filter installation without `no_new_privs`, and the man page's list for it is among the longest; `CAP_SYS_PTRACE` allows tracing and reading `/proc/PID/mem` of arbitrary processes; `CAP_DAC_READ_SEARCH` allows `open_by_handle_at(2)`; `CAP_SYS_MODULE` loads kernel code; `CAP_SETUID` and `CAP_SETGID` write user-namespace maps; `CAP_SETFCAP` writes file capabilities.
  Any of these in an unconfined service is a path to full root, so list them in a review checklist.
- Capabilities are per thread, so in a multithreaded program a `capset(2)` call changes only the calling thread; dropping in one thread and doing the work in another leaves the work privileged (capabilities(7): "Capabilities are a per-thread attribute").
- Audit: the kernel logs file-capability and ambient raises through `audit_log_bprm_fcaps()` when `nonroot_raised_pE()` says a non-root exec gained effective capabilities.
- Capabilities are the first LSM layer, not the last: SELinux, AppArmor, and Smack (the `CAP_MAC_*` bits are implemented for Smack) can deny more, and seccomp (see [[seccomp]]) can remove the system call entirely.

## The principal's view

The decision is where privilege lives: in a uid, in a file, in a process's inherited sets, or in a separate process that you talk to.
For a long-running service the best default is an ambient grant from the service manager (`AmbientCapabilities=` with a `CapabilityBoundingSet=` that lists the same bits and `NoNewPrivileges=yes`), because it is declarative, survives package upgrades, appears in code review, and avoids file state that `cp` and editors destroy.
File capabilities fit single standalone binaries such as `ping`, where the grant should travel with the file.
The trade-off is blast radius against operability: every bit you keep is a line in an incident review, and a bit like `CAP_NET_ADMIN` is large enough that "we only gave it one capability" is not an argument.
When the needed privilege is one operation, such as binding a low port, prefer designs that need no capability at all (socket activation handing a bound socket to an unprivileged process), and a sysctl that lowers the unprivileged port floor is an alternative to examine in [[sysctl-and-proc-sys]]: `net.ipv4.ip_unprivileged_port_start` (since Linux 4.11) is per network namespace, defaults to 1024, and set to 0 disables privileged ports for that namespace (`Documentation/networking/ip-sysctl.rst`).
Use a different tool when the bit is root in practice: split the privileged part into a small separate process with its own seccomp filter, run it in a user namespace you own, or isolate it with a VM, and use capabilities only as one layer in that stack.
For non-Linux targets, capabilities do not exist as described here; this note does not cover FreeBSD's Capsicum, which is a different model.

## Interview questions

> [!question] L5: What does `CAP_NET_BIND_SERVICE` do, and how does a non-root service get it?
>
> > [!success]- Answer
> > It lets a thread bind a socket to Internet-domain privileged ports, those below 1024 (capabilities(7)).
> > The service gets it from the ambient set via the service manager, or from a file capability set with `setcap cap_net_bind_service=ep` on the binary.
> > In both cases the bit must reach the effective set after `execve(2)`, which you verify with `CapEff` in `/proc/PID/status`.
> >
> > Follow-up: Why is the file's effective bit needed for a program that was not written for capabilities?

> [!question] L5: What are the five capability sets of a thread, and which one does the kernel test?
>
> > [!success]- Answer
> > Effective, permitted, inheritable, bounding, and ambient.
> > The kernel tests only the effective set, in `cap_capable()`.
> > Permitted limits what effective can hold, the bounding set limits what a file can grant, and inheritable and ambient decide what survives an `execve(2)`.
> >
> > Follow-up: Which set can never grow after a `capset(2)` call, and why?

> [!question] L5: Predict the output: `capmask.sh exec --pi 2000 --fi 2000`.
>
> > [!success]- Answer
> > The permitted set becomes `0000000000002000` because `pI & fI` contains bit 13 (`CAP_NET_RAW`), and the effective set is `0000000000000000` because the file's effective bit is not set.
> > The ambient set stays empty because the file has capabilities.
> > The program has the permission available but must raise the bit itself (with libcap) before the kernel will honour it.
> >
> > Follow-up: What would change if the file's effective bit were set?

> [!question] L6: A service started as root with `capsh --caps=` emptied its sets, yet it can still load kernel modules.
> What happened, and how do you fix it?
>
> > [!success]- Answer
> > The service `execve`d as uid 0, so `handle_privileged_root()` replaced `pP'` with `pB | pI`, and the bounding set still held `CAP_SYS_MODULE`.
> > Dropping the permitted set does not survive an exec for root.
> > Fix it by dropping `CAP_SYS_MODULE` from the bounding set (needs `CAP_SETPCAP`), or by setting and locking `SECBIT_NOROOT`, or by running the service as a nonzero uid with only the ambient bits it needs.
> >
> > Follow-up: Why can a thread not add `CAP_SYS_MODULE` back to the bounding set once dropped?

> [!question] L6: Debug this script.
> The binary has the right capability, yet binding port 80 fails.
>
> ```sh
> #!/bin/sh
> mount -o nosuid,nodev /dev/vdb1 /srv/app
> setcap cap_net_bind_service=ep /srv/app/server
> getcap /srv/app/server
> exec setpriv --reuid=1000 --regid=1000 --init-groups /srv/app/server --port 80
> ```
>
> > [!success]- Answer
> > `getcap` prints the attribute, which proves nothing about execution: the filesystem is mounted `nosuid`, so `execve(2)` ignores the file's capabilities (execve(2) says so, and `get_file_caps()` returns early when `mnt_may_suid()` is false).
> > `CapEff` of the server shows all zeros.
> > Fix: put the binary on a filesystem without `nosuid`, or grant `CAP_NET_BIND_SERVICE` as an ambient capability from the unit file and leave the file without the attribute.
> > A second check is `grep NoNewPrivs /proc/PID/status`, because `no_new_privs` also disables file capabilities.
> >
> > Follow-up: How do you confirm which of the two causes applies without changing the script?

> [!question] L6: Why does `capget(&hdr, NULL)` with `hdr.version = 0` return 0, while the same call with a data buffer fails?
>
> > [!success]- Answer
> > `cap_validate_magic()` writes the kernel's preferred version (`0x20080522`) into the header and returns `-EINVAL` for an unknown version.
> > `SYSCALL_DEFINE2(capget, ...)` converts that `-EINVAL` into success when the data pointer is `NULL`, so a probe call learns the version without touching data; with a buffer the error is reported.
> > The man page documents the `EINVAL` with data and the allowance for a `NULL` data pointer, and the lab's `version` mode shows both.
> >
> > Follow-up: What size is the data array for version 3, and why are there two elements?

> [!question] L7: Walk through what `execve(2)` does to the capability sets of a non-root process that runs a file with `fP = CAP_NET_RAW`, `fE = 1`, in a container whose bounding set lacks `CAP_NET_RAW`.
>
> > [!success]- Answer
> > `pP' = (pB & fP) | (pI & fI)` is empty because the bounding set masks `fP`.
> > The file has the effective bit and a permitted bit that `pP'` lacks, so the binary is "capability-dumb" and `bprm_caps_from_vfs_caps()` returns `-EPERM`, which `execve(2)` reports as `EPERM`.
> > Without the effective bit the exec would succeed with empty sets and the program would have to cope.
> > `capmask.sh exec --fp 2000 --fe --pb 0` prints `EPERM capability-dumb` and exits 1.
> >
> > Follow-up: Why does the kernel make the failure loud only for the effective-bit case?

> [!question] L7: Design the privilege model for a network daemon that must bind port 443, read a TLS key owned by root, and never be able to become root again.
>
> > [!success]- Answer
> > Start it as a nonzero uid from a unit with `CapabilityBoundingSet=CAP_NET_BIND_SERVICE`, `AmbientCapabilities=CAP_NET_BIND_SERVICE`, and `NoNewPrivileges=yes`.
> > Give the key to the service's group or load it before the drop through a credential mechanism, rather than adding `CAP_DAC_READ_SEARCH`.
> > Add a seccomp filter (see [[seccomp]]) and consider a user namespace so the remaining bit is local.
> > Verify in a test that `CapEff` equals `CapBnd` equals the one bit, that `NoNewPrivs` is 1, and that `execve` of a setuid helper does not change the uid.
> >
> > Follow-up: What do you give up compared with a separate privileged helper process that passes the bound socket?

> [!question] L7: A container escape report says "container root has `CAP_SYS_ADMIN` in its own user namespace, so it should be harmless".
> What does that claim miss?
>
> > [!success]- Answer
> > A capability in a user namespace is valid only against resources governed by namespaces that user namespace owns (user_namespaces(7)).
> > The claim is true when every privileged code path checks the capability against the right namespace, and false when a path checks against the wrong one or exposes a global resource through a namespace-local check, which is the shape of the namespace-isolation bypass NVD records for CVE-2022-0492.
> > A new user namespace gives a full set in that namespace by design (`set_cred_user_ns()`), so the safety rests on the kernel's per-path checks and on seccomp or sysctls that restrict who may create the namespace.
> >
> > Follow-up: Which part of that defence can an administrator reduce without a kernel patch?

## Related

Prerequisites: [[cgroups-v2-from-the-Shell]]

Next: [[seccomp]]

See also: [[01-CS-Foundations/Operating-Systems/AOS/labs/lab-24-security/README|AOS lab 24: capabilities and namespaces]], [[Proc-Filesystem-and-Process-Credentials]]

## Further reading

- [capabilities(7)](https://man7.org/linux/man-pages/man7/capabilities.7.html): the normative description of the sets, the `execve(2)` formula, securebits, and the user-namespace interaction.
- [capget(2)](https://man7.org/linux/man-pages/man2/capget.2.html): the raw system call, the version constants, and the error list.
- [`security/commoncap.c`](https://raw.githubusercontent.com/torvalds/linux/master/security/commoncap.c): `cap_capable()`, `cap_capset()`, `cap_bprm_creds_from_file()`, `handle_privileged_root()`, and `cap_task_prctl()` are the behaviour, not the documentation.
- [`kernel/capability.c`](https://raw.githubusercontent.com/torvalds/linux/master/kernel/capability.c): `cap_validate_magic()` and the system call entry points.
- [`include/uapi/linux/capability.h`](https://raw.githubusercontent.com/torvalds/linux/master/include/uapi/linux/capability.h): the capability numbers, the attribute layout, and the in-source guidance for each bit.
- [user_namespaces(7)](https://man7.org/linux/man-pages/man7/user_namespaces.7.html): how capabilities scope to a namespace and how file-related bits depend on id mappings.
- [`no_new_privs.rst`](https://raw.githubusercontent.com/torvalds/linux/master/Documentation/userspace-api/no_new_privs.rst): why the flag exists and what it does not cover.
- [systemd.exec(5)](https://man7.org/linux/man-pages/man5/systemd.exec.5.html): `CapabilityBoundingSet=`, `AmbientCapabilities=`, `NoNewPrivileges=`, and `SecureBits=` for services.
- [setpriv(1)](https://man7.org/linux/man-pages/man1/setpriv.1.html) and [capsh(1)](https://man7.org/linux/man-pages/man1/capsh.1.html): the shell tools for building and decoding capability environments.
- [NVD CVE-2000-0506](https://services.nvd.nist.gov/rest/json/cves/2.0?cveId=CVE-2000-0506): the original "setuid/setcap" privilege-drop vulnerability behind the kernel's securebits comment.
