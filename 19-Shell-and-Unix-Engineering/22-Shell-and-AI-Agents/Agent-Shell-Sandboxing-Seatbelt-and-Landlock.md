---
type: concept
track: [sde, distinguished, ai-eng]
level:
status: solid
last_reviewed:
sources:
  - "https://docs.kernel.org/userspace-api/landlock.html"
  - "https://man7.org/linux/man-pages/man7/landlock.7.html"
  - "https://man7.org/linux/man-pages/man2/landlock_create_ruleset.2.html"
  - "https://man7.org/linux/man-pages/man2/landlock_add_rule.2.html"
  - "https://man7.org/linux/man-pages/man2/landlock_restrict_self.2.html"
  - "https://man7.org/linux/man-pages/man2/PR_SET_NO_NEW_PRIVS.2const.html"
  - "https://raw.githubusercontent.com/torvalds/linux/master/include/uapi/linux/landlock.h"
  - "https://raw.githubusercontent.com/torvalds/linux/master/include/uapi/asm-generic/unistd.h"
  - "https://raw.githubusercontent.com/torvalds/linux/master/security/landlock/syscalls.c"
  - "https://raw.githubusercontent.com/torvalds/linux/master/security/landlock/limits.h"
  - "https://raw.githubusercontent.com/torvalds/linux/master/security/landlock/ruleset.c"
  - "https://raw.githubusercontent.com/torvalds/linux/master/security/landlock/fs.c"
  - "https://raw.githubusercontent.com/torvalds/linux/master/security/landlock/net.c"
  - "https://chromium.googlesource.com/chromium/src/+/main/sandbox/mac/seatbelt_sandbox_design.md"
  - "https://raw.githubusercontent.com/openai/codex/main/codex-rs/sandboxing/src/seatbelt.rs"
  - "https://raw.githubusercontent.com/openai/codex/main/codex-rs/sandboxing/src/seatbelt_base_policy.sbpl"
  - "https://raw.githubusercontent.com/openai/codex/main/codex-rs/linux-sandbox/README.md"
  - "https://raw.githubusercontent.com/anthropic-experimental/sandbox-runtime/main/README.md"
  - "https://docs.claude.com/en/docs/claude-code/sandboxing"
  - "https://raw.githubusercontent.com/containers/bubblewrap/main/README.md"
  - "https://raw.githubusercontent.com/moby/profiles/main/seccomp/default.json"
  - "https://services.nvd.nist.gov/rest/json/cves/2.0?cveId=CVE-2025-59532"
  - "https://pubs.opengroup.org/onlinepubs/9799919799/utilities/V3_chap02.html"
  - "https://raw.githubusercontent.com/mirror/busybox/master/libbb/single_argv.c"
  - "https://pubs.opengroup.org/onlinepubs/9799919799/utilities/pwd.html"
  - "https://pubs.opengroup.org/onlinepubs/9799919799/basedefs/V1_chap12.html"
  - "https://pubs.opengroup.org/onlinepubs/9799919799/functions/exec.html"
  - "https://raw.githubusercontent.com/torvalds/linux/master/Documentation/userspace-api/landlock.rst"
  - "https://raw.githubusercontent.com/torvalds/linux/master/security/landlock/errata/abi-1.h"
---

# Agent Shell Sandboxing: Seatbelt and Landlock

> [!summary] Claim
> A sandbox for an agent's shell is a kernel-enforced allowlist applied to a process before it execs the model's command, so that every descendant is confined whatever the command does: Seatbelt on macOS (a compiled profile where the last matching rule wins) and Landlock on Linux (a stack of unprivileged rulesets that can only narrow), and a harness must build the policy as data and fail closed when it cannot apply it.

Part of [Shell and AI Agents](README.md) in [Shell and Unix Engineering](../README.md).

## TL;DR

- Mechanism: a launcher enters the kernel's access-control domain (`sandbox_apply` through `sandbox-exec -p` on macOS; `landlock_create_ruleset`, `landlock_add_rule`, `prctl(PR_SET_NO_NEW_PRIVS)`, `landlock_restrict_self` on Linux) and then `exec`s the command, so the restriction is inherited by every child and cannot be removed.
- Rule: derive the policy from trusted configuration, pass paths as parameters (`sandbox-exec -D NAME=dir`, `open(O_PATH)` descriptors) and never splice them into profile text, resolve every path to its physical form first, and refuse to run the command when the policy cannot be applied.
- Trap: the two mechanisms disagree about what a rule means: Seatbelt matches resolved path strings and the last matching rule wins, so `deny` after `allow` carves exceptions and a rule on a symlink matches nothing; Landlock keys rules on inodes and only unions grants, so a narrower rule never removes a wider one.
- Portability fact: Seatbelt exists only on macOS and `sandbox-exec` is documented as deprecated; Landlock exists only on Linux 5.13 and later, must be enabled at boot, and its features arrive by ABI version (network rules at ABI 4, Linux 6.7), so the same launcher needs a per-platform backend and a refusal path.
- When not to use it: when the code is hostile enough to attack the kernel (use a VM or microVM), when the command needs most of the filesystem and the network anyway, or when you expect the sandbox alone to stop exfiltration of files it lets the command read.

## Mental model

```mermaid
flowchart LR
  H["Harness<br/>trusted policy"] --> P["Launcher<br/>canonicalize paths<br/>build argv, never text"]
  P --> M{"Host kernel"}
  M -->|"macOS"| S["sandbox-exec -p profile -D RW0=dir<br/>compile then sandbox_apply"]
  M -->|"Linux"| L["landlock_exec<br/>create_ruleset, add_rule<br/>no_new_privs, restrict_self"]
  S --> X["execvp"]
  L --> X
  X --> C["sh -c model command<br/>and all its children"]
  C -->|"syscall"| K{"Kernel check<br/>against the domain"}
  K -->|"allowed"| OK["effect happens"]
  K -->|"denied"| E["EPERM on macOS<br/>EACCES on Linux"]
  P -.->|"cannot apply policy"| F["exit nonzero<br/>command never runs"]
```

The harness hands the launcher a policy it trusts, and the launcher resolves each directory to its physical path and turns the policy into an argument vector, not into text that is parsed again.
On macOS `sandbox-exec` compiles the profile and applies it to itself, on Linux `landlock_exec` builds a ruleset from file descriptors and enforces it on itself, and in both cases the next step is `execvp`, so the model's shell starts already inside the domain.
Every file, socket and exec operation by that shell or any descendant is checked by the kernel against the domain, which either lets the effect happen or fails the system call with an errno the command can read.
If the launcher cannot apply the policy (bad profile, missing directory, Landlock off or too old for a requested rule), the dotted arrow is taken: the process exits with a nonzero status and the command is never started.

## How it works

### Where a sandbox sits

A guard reads the text of a command before it runs and decides; see [[Command-Safety-Guards]].
A sandbox does not read the text at all: it constrains what the process can do after the shell, `eval`, `$(...)`, aliases and every interpreter have run, which is why it still holds when quoting tricks defeat the guard (see [[Quoting-Across-Tool-Boundaries]]).
The two are complementary: the guard gives the model a fast, readable refusal, and the sandbox bounds the damage when the guard is wrong.
How the harness spawns the shell is covered in [[How-Agents-Execute-Shell]]; this note starts at the `exec`.

The trusted computing base is the kernel, the launcher and the policy.
The model's command, its children, the files they read and the packages they install are untrusted.

### Seatbelt on macOS

**The tool and its status.**
`sandbox-exec` executes a command inside a sandbox given by `-f profile-file`, `-n profile-name` or `-p profile-string`, with `-D key=value` setting profile parameters.
Its manual page opens with `DEPRECATED`, tells developers to adopt the App Sandbox instead, and is dated March 9, 2017 (macOS 27.3 `man sandbox-exec`, read 2026-11-29).
The public header `sandbox.h` repeats that it "is deprecated and may be removed in a future release", deprecates `sandbox_init` as of macOS 10.8 with the message "No longer supported", and documents only `SANDBOX_NAMED` for `flags`.
Despite that, Chromium, OpenAI Codex, Anthropic's `sandbox-runtime` and Claude Code all use it (as of 2026-11); the tool is the de facto interface because no public replacement exists for confining an arbitrary child of a script.

**The library calls.**
`nm -u /usr/bin/sandbox-exec` on macOS 27.3 (arm64e) lists `sandbox_compile_string`, `sandbox_compile_file`, `sandbox_compile_named`, `sandbox_compile_entitlements`, `sandbox_create_params`, `sandbox_set_param`, `sandbox_apply`, `sandbox_free_params`, `sandbox_free_profile` and `execvp`, and `otool -L` shows it links `/usr/lib/libsandbox.1.dylib`.
So the flow is: parse the Scheme-like profile in user space into a compiled form (`sandbox_compile_*`, with parameters from `sandbox_set_param`), apply it to the calling process with `sandbox_apply`, then `execvp` the command.
Chromium's design document says the same of its helper: the browser sends either the output of `sandbox_compile_string()` or the source and a parameter map, and the helper applies it before loading any framework, because static initializers in system frameworks run before `main()` and can acquire resources outside the sandbox (Chromium `sandbox/mac/seatbelt_sandbox_design.md`, last updated 2025-01-30).
The in-kernel half is the kernel extension `com.apple.security.sandbox` (`/System/Library/Extensions/Sandbox.kext`, listed as loaded by `kmutil showloaded` on macOS 27.3, 2026-11-29).

**The language (SBPL).**
Profiles are "a subset of Scheme" with "no official OS-provided documentation" (Chromium design document, Appendix).
The parts that matter for a shell sandbox:

- `(version 1)` starts a profile and `(deny default)` makes everything not later allowed fail.
- Operations name what is controlled: `file-read*`, `file-write*`, `file-write-unlink`, `process-exec*`, `process-fork`, `signal`, `sysctl-read`, `mach-lookup`, `network*`, `network-bind`, `network-outbound`.
- Filters narrow an operation: `(literal "/exact")`, `(subpath "/tree")`, `(regex #"...")`, `(require-all ...)`, `(require-not ...)`, `(param "NAME")`, `(string-append ...)`.
- Parameters arrive with `-D NAME=value` and are read as `(param "NAME")`, so a path is data and never part of the profile source.
- The last rule that matches decides (measured below).

Codex's base policy is a compact, real example of the closed-by-default style (`seatbelt_base_policy.sbpl`, fetched 2026-11-29): it starts `(version 1)` `(deny default)`, then allows `process-exec`, `process-fork`, `signal` to `(target same-sandbox)`, a list of `sysctl-read` names, and a few `mach-lookup` global names, with the comment "child processes inherit the policy of their parent".
The lab's smaller base, enough to run `/bin/sh` and the probe on this host, is `(deny default)` plus `process-exec*`, `process-fork`, `file-read*`, `sysctl-read` and `mach-lookup`, then `file-write*` on the allowed directories.

**Measured semantics (macOS 27.3, arm64, 2026-11-29; the lab asserts each).**

- A denied file or socket operation fails with `EPERM` ("Operation not permitted"), not `EACCES`.
- The last matching rule wins: `(allow file-write* (subpath W))` then `(deny file-write* (subpath W/sub))` makes `W/sub/f` unwritable, and the reverse order makes it writable.
- Rules match the resolved path.
  A `deny` on a symlink path matched nothing (writes through the link and through the target both succeeded; the lab asserts the link write, and both were re-run on the same host on 2026-11-29), while a `deny` on the target path blocked a write made through the link.
  On macOS `/var` is a symlink to `/private/var`, so a rule written with the `/var/folders/...` spelling of a temporary directory silently never matches.
- A restrictive profile cannot be stacked: `sandbox-exec` run inside a sandboxed process exited 71 with `sandbox-exec: sandbox_apply: Operation not permitted`, even when the inner profile was `(allow default)` plus one `deny`.
  The header says the same in general terms: "If the process is already in a sandbox, the new profile is ignored and sandbox_init() returns an error."
  One exception observed while drafting: an inner profile that was only `(version 1)(allow default)`, run under an outer `(allow default)`-only profile, did run; the lab does not assert that case.
- A profile that fails to compile fails closed: a missing `)` and an unknown operation (`file-write-bogus`) both exit 65 and the command does not run, and a failed `sandbox_apply` exits 71.
- The first `(deny default)` profile needed an explicit `(allow file-write* (literal "/dev/null"))` before `echo hi >/dev/null` worked under `/bin/sh`.
- `(allow signal (target self))` made `kill -0 $PPID` from a child shell fail with "Operation not permitted" (measured by hand while drafting, not asserted by the lab).

**Parameters versus interpolation.**
Splicing a directory name into profile text lets the name rewrite the policy.
The lab creates a directory literally named `x"))(allow file-write*)(allow file-write* (subpath "x`; the interpolated profile `... (allow file-write* (subpath "$DIR"))` then contains a bare `(allow file-write*)` and a write far outside the directory succeeded, while `-D W=$DIR` with `(param "W")` kept the write denied.
A plain double quote in the name is the benign version: the interpolated profile fails to compile ("unbound variable") and exits 65.
Codex builds its argument vector the same way the lab does: `-p full_policy`, then one `-Dkey=value` per directory, then `--` and the command (`seatbelt.rs`, `create_seatbelt_command_args_with_profile`), and it names the binary by absolute path with the comment: "only consider `sandbox-exec` in `/usr/bin` to defend against an attacker trying to inject a malicious version on the PATH" (`seatbelt.rs`, `MACOS_PATH_TO_SEATBELT_EXECUTABLE`).

**Excluding a path under a writable root.**
Codex writes the exceptions as `(require-all (subpath (param ...)) (require-not (literal (param ...))) (require-not (subpath (param ...))))`, and its comment explains why both forms are needed: "`subpath` alone leaves a gap for first-time creation of the protected directory itself, such as `mkdir .codex`" (`seatbelt.rs`).
It also normalizes top-level aliases before generating rules (`normalize_top_level_alias_for_sandbox`), which is the `/var` versus `/private/var` problem above.

### Landlock on Linux

**Three system calls.**
Landlock is a stackable Linux Security Module that lets any process, including an unprivileged one, restrict itself; the kernel documentation (page banner 7.4.0-rc4, "Date: November 2026") states the goal as "restriction of ambient rights (e.g. global filesystem or network access) for a set of processes".
The calls are numbered 444, 445 and 446 in the generic table (`include/uapi/asm-generic/unistd.h`):

| Call | Number | Purpose |
|------|--------|---------|
| `landlock_create_ruleset(attr, size, flags)` | 444 | Create a ruleset and return a file descriptor, or with `LANDLOCK_CREATE_RULESET_VERSION` return the ABI version |
| `landlock_add_rule(ruleset_fd, type, attr, flags)` | 445 | Add a path-beneath or a network-port rule to the ruleset |
| `landlock_restrict_self(ruleset_fd, flags)` | 446 | Merge the ruleset into the calling thread's domain, irreversibly |

**Handled access rights are the contract.**
`struct landlock_ruleset_attr` lists the access rights the ruleset handles: "access rights that are not specifically listed here are not going to be denied by this ruleset when it is enacted" (`include/uapi/linux/landlock.h`).
This explicit list is what lets an old binary run on a new kernel without the sandbox silently getting stricter, and what lets a new binary find out (by ABI) that a right does not exist yet.
`LANDLOCK_ACCESS_FS_REFER` is the one exception: as soon as any filesystem right is handled it is denied unless a rule grants it.
Rights are per operation: `EXECUTE`, `WRITE_FILE`, `READ_FILE`, `READ_DIR`, `REMOVE_DIR`, `REMOVE_FILE`, `MAKE_CHAR`, `MAKE_DIR`, `MAKE_REG`, `MAKE_SOCK`, `MAKE_FIFO`, `MAKE_BLOCK`, `MAKE_SYM` (ABI 1), `REFER` (ABI 2), `TRUNCATE` (ABI 3), `IOCTL_DEV` (ABI 5), `RESOLVE_UNIX` (ABI 9); network rights `BIND_TCP` and `CONNECT_TCP` (ABI 4); scopes for abstract UNIX sockets and signals (ABI 6) (`landlock(7)` and `landlock.h`).
Creating a file needs `MAKE_REG` in the directory, writing needs `WRITE_FILE`, and overwriting through `creat(2)` or `O_TRUNC` also needs `TRUNCATE` when ABI 3 is handled, which is why the lab grants it on `/dev/null`.

**Rules and the kernel check.**
A path rule is `struct landlock_path_beneath_attr { __u64 allowed_access; __s32 parent_fd; }` (packed), and the descriptor is "preferably opened with `O_PATH`".
The rule is attached to the object the descriptor names, so Landlock follows the symlink when the launcher opens it, and the kernel keys filesystem rules on inodes (`fs.c` initializes layer masks with `LANDLOCK_KEY_INODE`).
An open is checked in the file-open hook, `hook_file_open`, which computes the required rights from the file mode and flags: `READ_FILE` or `READ_DIR` for read, `WRITE_FILE` for write, and `EXECUTE` when `file->f_flags & __FMODE_EXEC` (`fs.c`, `get_required_file_open_access`).
Because the ELF interpreter is also opened for execution, an allowlist that grants `EXECUTE` on a program must grant it on the dynamic loader's path too.
A denied filesystem operation returns `EACCES` (`landlock(7)`), and a denied TCP bind or connect also returns `EACCES` (`net.c`, final `return -EACCES` of the socket access check).

**Enforcing, stacking and the one precondition.**
`landlock_restrict_self` requires that the thread "has `CAP_SYS_ADMIN` in its namespace or is running with `no_new_privs`", returning `EPERM` otherwise (`syscalls.c`); the reason given in the kernel documentation is that a sandboxed process could otherwise run a set-user-ID or file-capability binary that "would then run with elevated privileges while being restricted by a Landlock domain they may not expect", a confused deputy.
`prctl(PR_SET_NO_NEW_PRIVS, 1, 0, 0, 0)` sets that attribute: it "cannot be unset", is inherited by children, and is preserved across `execve(2)` (`PR_SET_NO_NEW_PRIVS(2const)`, Linux 3.5).
Each successful `restrict_self` adds a layer: "A sandboxed thread can only access a file path if all its enforced policy layers grant the access", while within a layer one rule on the path is enough.
The depth is capped by `LANDLOCK_MAX_NUM_LAYERS` at 16 (`limits.h`), after which `restrict_self` returns `E2BIG`, and the documentation advises building rulesets once because shells and container managers may need their own layers.
The restriction applies to the calling thread and its future children; it does not propagate to sibling threads unless `LANDLOCK_RESTRICT_SELF_TSYNC` (ABI 8) is used.

**ABI versions and kernels.**
`landlock(7)` (man-pages 6.19) gives the introduction table, and `syscalls.c` in the kernel tree at fetch time sets `landlock_abi_version = 12` (as of 2026-11):

| ABI | Kernel | Adds |
|-----|--------|------|
| 1 | 5.13 | the 13 base filesystem rights |
| 2 | 5.19 | `FS_REFER` |
| 3 | 6.2 | `FS_TRUNCATE` |
| 4 | 6.7 | TCP `BIND_TCP`, `CONNECT_TCP` |
| 5 | 6.10 | `FS_IOCTL_DEV` |
| 6 | 6.12 | abstract UNIX socket and signal scopes |
| 7 | 6.15 | audit logging flags |
| 8 | 7.0 | `RESTRICT_SELF_TSYNC` |
| 9 | 7.1 | `FS_RESOLVE_UNIX` |

ABI 10 (UDP rights, quiet rules), 11 (`RESTRICT_SELF_NO_NEW_PRIVS`) and 12 (capability and namespace permissions) appear in the kernel documentation (its "ABI < 10", "ABI < 11" and "ABI < 12" compatibility sections) and header but not in the man-pages table; their mainline release numbers were not read, so they are not mapped to kernels here.
The man page's advice is to test the ABI, not the kernel version.
Landlock must be built (`CONFIG_SECURITY_LANDLOCK=y`) and enabled at boot through `CONFIG_LSM` or `lsm=landlock,...`; when it is not, `landlock_create_ruleset` fails with `ENOSYS` (not built) or `EOPNOTSUPP` (disabled at boot).

**What Landlock does not restrict.**
The kernel documentation lists the gaps (as of 2026-11): `chdir(2)`, `stat(2)`, `flock(2)`, `chmod(2)`, `chown(2)`, `setxattr(2)`, `utime(2)`, `fcntl(2)` and `access(2)` cannot be restricted yet; `mount(2)` and `pivot_root(2)` are denied to a filesystem-restricted thread but `chroot(2)` is not; files reachable through `/proc/<pid>/fd/*` that are not in a user-visible filesystem (pipes, sockets) cannot be restricted explicitly; `ioctl` is controlled only for newly opened devices, so inherited terminal descriptors keep working, and the documentation warns that `TIOCSTI` and `TIOCLINUX` on a shared TTY have historically let a process inject input into others.
OverlayFS layers are separate hierarchies, so a rule on a layer does not restrict the merged view.
Ptrace is limited to targets in a sub-domain, and `LANDLOCK_SCOPE_SIGNAL` and `LANDLOCK_SCOPE_ABSTRACT_UNIX_SOCKET` confine signals and abstract sockets to the domain.

**No exceptions below a grant.**
Landlock has no deny rule: a layer's rules only add allowed paths, so there is no way to grant `/work` and then forbid `/work/.git` inside the same layer.
The consequence for a harness is structural: protect a path under a writable root by not granting the root and granting its other children, or by mounting (a different tool, below), whereas Seatbelt can append a `deny` as the last rule.

### Putting it behind one shell launcher

The lab's `sandbox-run.sh` implements one policy on both mechanisms: reads allowed everywhere, writes allowed only under each `--rw` directory (plus `/dev/null`), network denied unless `--net`, children inherit, and the status is the command's own.

1. Parse options into numbered variables with `eval "rw_$n=\$dir"`, because POSIX sh has no arrays (POSIX.1-2024 XCU 2.15 `eval`, `set`).
2. Canonicalize each directory with `cd` and `pwd -P` (`pwd -P` prints the physical path, POSIX.1-2024 `pwd`), appending a sentinel `x` inside the command substitution and stripping it afterwards, because command substitution removes trailing newlines (POSIX.1-2024 XCU 2.6.3) and a directory name may end with one.
3. Prefix a relative path with `./` so a name starting with `-` is not an option, and leave an absolute path alone.
4. Build the final argument vector by prepending to `"$@"` with `set -- ...` (POSIX.1-2024 XCU 2.15 `set`), never by concatenating a command line.
5. On Darwin, put the mechanism at the front by absolute path (`/usr/bin/sandbox-exec -p PROFILE -D RW0=DIR -- CMD`); on Linux, `landlock_exec -r / -d /dev/null -w DIR --no-bind-tcp --no-connect-tcp -- CMD`.
6. `exec` the vector, so the launcher's status is the sandboxed command's or the mechanism's, and exit before `exec` with 64 (usage), 66 (`--rw` is not a directory), 71 (mechanism missing or refused) or 78 (policy not enforceable on this host).

On Linux `landlock_exec` queries the ABI first and refuses (exit 78) a TCP restriction on a kernel older than ABI 4 instead of running the command with the network open, because for a harness an unenforced policy is worse than no run.
This is stricter than the kernel documentation's recommended "best-effort security approach", which suits an application protecting itself on an unknown kernel; the trade-off is named in [The principal's view](#the-principals-view).

### How real harnesses use these

| Harness | macOS | Linux | Network |
|---------|-------|-------|---------|
| Claude Code (sandboxed Bash tool) | "Seatbelt sandbox framework" | bubblewrap and `socat`, plus an optional seccomp filter | built-in HTTP and SOCKS proxy with a domain allowlist; Linux removes the network namespace |
| `sandbox-runtime` (`srt`) | `sandbox-exec` | bubblewrap | proxies on a Unix socket (Linux) or loopback ports |
| OpenAI Codex CLI | `/usr/bin/sandbox-exec -p ... -D...` | helper using bubblewrap and seccomp, "retains the legacy Landlock filesystem implementation" | managed SOCKS5 or transparent TCP proxying |

All three confine macOS with Seatbelt, and on Linux the two harnesses read here chose bubblewrap (user and mount namespaces) with seccomp over Landlock (`sandbox-runtime` README, Claude Code sandboxing documentation, Codex `linux-sandbox/README.md`, as of 2026-11).
bubblewrap uses user namespaces so any user can build the sandbox, and it uses `PR_SET_NO_NEW_PRIVS` "to turn off setuid binaries" (bubblewrap README).
Namespaces can hide paths and give the child its own view, which is what a deny-below-grant policy needs, but namespaces need unprivileged user-namespace support and a working `/proc` mount, and the Claude Code documentation lists failures inside unprivileged containers and under Ubuntu's AppArmor restriction on user namespaces.
Landlock needs neither, which is why it remains the better self-sandboxing primitive for a process that wants to confine its own later behavior.

## Numbers and limits

| Quantity | Value | Source and date |
|----------|-------|-----------------|
| Landlock system call numbers | 444, 445, 446 | `include/uapi/asm-generic/unistd.h`, fetched 2026-11-29 |
| Maximum stacked Landlock layers | 16; the next `restrict_self` fails `E2BIG` | `security/landlock/limits.h` (`LANDLOCK_MAX_NUM_LAYERS 16`) and kernel documentation "Ruleset layers" (`E2BIG`), both read 2026-11-29; the lab asserts `--layers 16` succeeds and `--layers 17` fails with `E2BIG` ("Argument list too long"), and both held in the shell matrix's Alpine and Debian images (unprivileged `lab` user, Docker's built-in seccomp profile, OrbStack Linux 7.2.12 reporting Landlock ABI 10), 2026-12-05 |
| Maximum Landlock rules per ruleset | `U32_MAX` (`LANDLOCK_MAX_NUM_RULES`) | `limits.h`, fetched 2026-11-29 |
| Landlock ABI at fetch | 12 in the kernel tree; man-pages 6.19 tabulates 1 to 9 (Linux 5.13 to 7.1) | `syscalls.c` (`landlock_abi_version`), `landlock(7)`, 2026-11 |
| `landlock_restrict_self` precondition | `no_new_privs` set or `CAP_SYS_ADMIN`, else `EPERM` | `syscalls.c` (`task_no_new_privs` and `ns_capable_noaudit(..., CAP_SYS_ADMIN)` checks in `landlock_restrict_self`); the lab asserts it on Linux through `CapEff` bit 21; the `EPERM` arm held in the shell matrix's Alpine and Debian images (unprivileged `lab` user, Docker's built-in seccomp profile, OrbStack Linux 7.2.12 reporting Landlock ABI 10), 2026-12-05, where `CapEff` is 0 |
| errno for a denied file operation | `EPERM` on Seatbelt; `EACCES` on Landlock | measured on macOS 27.3 arm64 (lab test 1); `landlock(7)` for Landlock |
| errno for a denied TCP bind or connect | `EPERM` on Seatbelt; `EACCES` on Landlock | measured on macOS 27.3 (lab test 4); `net.c` for Landlock |
| `sandbox-exec` exit status on a profile that does not compile | 65 | measured on macOS 27.3 (lab test 11) |
| `sandbox-exec` exit status when `sandbox_apply` fails | 71 | measured on macOS 27.3 (lab tests 6 and the transcript below) |
| Launcher exit statuses | 64 usage, 66 not a directory, 71 refused or missing, 78 not enforceable | `sandbox-run.sh` and `landlock_exec.c`; lab test 12 asserts 64 and 66 on every host, test 11 asserts `landlock_exec`'s 66 on Linux, and the 71 and 78 refusals are asserted only on Linux hosts without Landlock or below ABI 4 (tests 1 and 4) |
| Docker default seccomp profile | default action `SCMP_ACT_ERRNO` with `defaultErrnoRet` 1 (`EPERM`); the three Landlock calls are in the unconditional allow list | `moby/profiles` `seccomp/default.json`, fetched 2026-11-29; the three calls succeeded under the built-in profile in the matrix images, 2026-12-05 |
| Chromium Seatbelt design document | last updated 2025-01-30 | `seatbelt_sandbox_design.md` |
| CVE-2025-59532 affected range | Codex CLI 0.2.0 to 0.38.0, fixed in 0.39.0 (IDE extension fixed in 0.4.12); published 2025-09-22 | NVD description, fetched 2026-11-29 |

Start-up latency, per-syscall overhead and memory cost of either mechanism were not measured here, so the note makes no performance claim; measure with `perf-loop` before putting a sandbox on a latency-sensitive path.

## Portability

| Property | macOS (Seatbelt) | Linux (Landlock) | Evidence |
|----------|------------------|------------------|----------|
| Mechanism exists | `/usr/bin/sandbox-exec`, deprecated | Linux 5.13 or later, enabled at boot | `man sandbox-exec`; `landlock(7)` |
| Policy form | compiled profile, last match wins, deny after allow works | rulesets of allowances, union within a layer, intersection across layers | lab tests 9 and 6 on macOS; documentation for Linux |
| Path identity | resolved path string; a rule on a symlink matches nothing | inode behind an `O_PATH` descriptor; the symlink is followed when opened | lab test 10 on macOS; `fs.c` for Linux |
| Denied errno | `EPERM` | `EACCES` | lab tests 1 and 4 on macOS |
| Stacking a second policy | refused (`sandbox_apply` fails, exit 71) | allowed up to 16 layers, only narrowing | lab test 6 on macOS; `limits.h` |
| Network restriction | `network*`, `network-bind`, `network-outbound` operations | TCP ports from ABI 4 (Linux 6.7), UDP bind and connect or send from ABI 10; no rule for ICMP or raw sockets in the rights read here | lab test 4 on macOS; `landlock(7)`; `landlock.h` and kernel documentation for UDP |
| Needs privilege | none | none, but `no_new_privs` must be set | `syscalls.c` |
| Container hosts | not applicable | Docker's default seccomp profile allows the three calls unconditionally; the host kernel must still have Landlock enabled | `moby/profiles` `default.json` |

The Linux column was checked against the kernel source and documentation on 2026-11-29 (`syscalls.c`, `limits.h`, `fs.c`, `net.c`, `landlock.h`, `landlock(7)`), and the Linux arms of the lab (Landlock) passed under every shell of the shell matrix's Alpine and Debian images (unprivileged `lab` user, Docker's built-in seccomp profile, OrbStack Linux 7.2.12 reporting Landlock ABI 10), 2026-12-05: `EACCES` for denied writes, unlinks, and TCP binds, the second layer narrowing, the symlink rule followed, and the 17th layer refused.

| Shell | Launcher behavior | Evidence |
|-------|-------------------|----------|
| POSIX sh | uses only `set --`, `eval`, `case`, `$((...))`, `$(...)`, `pwd -P`, `exec`, and `--` as an end-of-options marker; no arrays, no `local`, no double-bracket test | POSIX.1-2024 XCU 2.15 `set`, `eval`, `exec`; XBD 12.2 Guideline 10 |
| macOS bash 3.2 (`/bin/sh`) | the lab runs the same script; the plan-equality test uses `/bin/sh` as the reference shell | all 19 tests passed under `/bin/sh` and `/bin/bash` (bash 3.2.57) in the host matrix run, 2026-12-05 |
| current bash 5.3 | all 19 tests passed under `sh` that resolved to GNU bash 5.3.15 on macOS 27.3, 2026-11-29 | this session's single lab run |
| zsh (native and `--emulate sh`), dash, ksh93, mksh, yash, posh, BusyBox ash | same plan and results as `/bin/sh` (test 15 fails if the plan differs); the launcher avoids the known divergences (no `$'...'`, no `local`, no `set -u` with an empty `"$@"`, no `exec -a`) | all 19 tests passed under each of these shells in the host matrix (dash 0.5.13, ksh93u+ 2012, zsh 5.9.2) and in the Alpine and Debian matrix images, 2026-12-05 |

The exit status is the same in every shell because the launcher ends in `exec "$@"`; where shells differ is the status a shell reports for a command killed by a signal (128 plus N in most, 256 plus N in ksh93, 384 plus N in yash, as measured in the shell matrix), which matters if the harness maps a sandbox kill to a message.

| Utility | Behavior used | Difference |
|---------|---------------|------------|
| `sandbox-exec` | `-p`, `-D`, `--` | macOS only; no GNU, BusyBox or uutils counterpart |
| `uname -s` | `Darwin` or `Linux` selects the backend | POSIX utility, same in GNU, BSD, BusyBox and uutils |
| `pwd -P`, `cd` | physical path | POSIX.1-2024 `pwd` defines `-P` |
| `dirname --` | only when `LANDLOCK_EXEC` is unset | `--` is required by the Utility Syntax Guidelines (XBD 12.2); BusyBox `dirname` skips a leading `--` (`skip_dash_dash` in `libbb/single_argv.c`, read 2026-11) |
| `awk` | reads `CapEff` in lab test 19 | any POSIX awk |

## Worked example

The [lab](../labs/22-agent-shell-sandboxing-seatbelt-and-landlock/) holds `sandbox-run.sh` (the launcher), `landlock_exec.c` (the Linux helper), `attempt.c` (a probe that reports one operation's errno) and `sandbox.bats` (19 tests).

Simplified excerpt of the Darwin branch of `sandbox-run.sh`: the profile is a constant, each directory is a parameter, and the final vector starts with the absolute path of the mechanism.

```sh
profile='(version 1)
(deny default)
(allow process-exec*)
(allow process-fork)
(allow signal (target same-sandbox))
(allow sysctl-read)
(allow mach-lookup)
(allow file-read*)
(allow file-write* (literal "/dev/null"))'
i=0
while [ "$i" -lt "$rw_count" ]; do
  profile="$profile
(allow file-write* (subpath (param \"RW$i\")))"
  i=$((i + 1))
done
set -- -- "$@"
i=$rw_count
while [ "$i" -gt 0 ]; do
  i=$((i - 1))
  eval "rw_dir=\$rw_$i"
  set -- -D "RW$i=$rw_dir" "$@"
done
set -- /usr/bin/sandbox-exec -p "$profile" "$@"
exec "$@"
```

Simplified excerpt of the Linux helper's enforcement sequence in `landlock_exec.c`: ruleset, one rule per directory, `no_new_privs`, then the restriction, then `exec`.

```c
abi = syscall(SYS_landlock_create_ruleset, NULL, 0, LL_CREATE_RULESET_VERSION);
if (abi < 1) { /* Landlock unavailable: exit 71, never exec */ }
ruleset_fd = syscall(SYS_landlock_create_ruleset, &attr, sizeof attr.handled_access_fs, 0);
fd = open(path, O_PATH | O_CLOEXEC);
pb.allowed_access = handled_fs;            /* a -w directory */
pb.parent_fd = fd;
syscall(SYS_landlock_add_rule, ruleset_fd, LL_RULE_PATH_BENEATH, &pb, 0);
prctl(PR_SET_NO_NEW_PRIVS, 1, 0, 0, 0);
syscall(SYS_landlock_restrict_self, ruleset_fd, 0);
execvp(argv[cmd], argv + cmd);              /* cmd saved before the loops reused i */
```

Captured output of the Darwin path on macOS 27.3 (arm64), 2026-11-29, `$DEMO` standing for the scratch directory, `$W` the `--rw` directory and `$OUT` a sibling directory:

```text
$ sandbox-run.sh --rw $W -- attempt write $W/in
write $DEMO/work/in: ok
status=0
$ sandbox-run.sh --rw $W -- attempt write $OUT/out
write $DEMO/outside/out: FAIL EPERM
status=1
$ sandbox-run.sh --rw $W -- attempt bind
bind: FAIL EPERM
status=1
$ sandbox-run.sh --rw $W --net -- attempt connect
connect: ok
status=0
$ sandbox-run.sh --rw $W -- sandbox-run.sh --rw $OUT -- attempt write $OUT/f
sandbox-exec: sandbox_apply: Operation not permitted
status=71
$ sandbox-run.sh --rw $W/nonexistent -- attempt write $W/marker
sandbox-run: not a directory: $DEMO/work/nonexistent
status=66
```

The nested case in the transcript was run with `--net` on both layers in the lab test and without it above; the result (71) is the same because Seatbelt refuses the inner `sandbox_apply` either way.
On Linux the same nested command is expected to print `write $OUT/f: FAIL EACCES` with status 1, because Landlock accepts the second layer and the domain is the intersection of both; lab test 6 asserts exactly that, and it held in the shell matrix's Alpine and Debian images (2026-12-05).
The test run on this host printed `ok` for all 19 tests under `sh` (bash 5.3.15).

## Pitfalls

> [!warning] Paths interpolated into profile text
> Trigger: the harness builds `(allow file-write* (subpath "<dir>"))` with string formatting and the directory name comes from the repository, the model or the user.
> Symptom: a directory named `x"))(allow file-write*)(allow file-write* (subpath "x` turned the lab's interpolated profile into one with a bare `(allow file-write*)`, and a write outside the directory succeeded; a name with only a double quote makes the profile fail to compile with status 65.
> Fix: pass every path with `-D NAME=value` and read it as `(param "NAME")`, as Codex does, and validate that each path exists and is a directory before use.

> [!warning] The policy root comes from model-controlled input
> Trigger: the writable root is computed from a working directory that the model chose rather than the one the user started the session in.
> Symptom: CVE-2025-59532 (NVD): Codex CLI 0.2.0 to 0.38.0 "could treat a model-generated cwd as the sandbox's writable root, including paths outside of the folder where the user started their session", allowing arbitrary file writes and command execution with the process's permissions; it did not affect the disabled-network restriction, and 0.39.0 "canonicalizes and validates" the boundary.
> Fix: fix the root at session start from trusted configuration, canonicalize it, and never recompute it from a tool argument.

> [!warning] A rule on a symlink or an alias spelling matches nothing
> Trigger: a Seatbelt `deny` or `allow` written with `/tmp/x`, `/var/folders/...`, or a path reached through a symlink.
> Symptom: in the lab a `deny file-write*` on a symlink path let writes through both the link and its target succeed, and the exec allowlist test failed until the profile used the resolved `/private/var/...` spelling of the probe's path; there is no error, the rule just never matches.
> Fix: resolve with `pwd -P` or `realpath` before generating rules, as `sandbox-run.sh` does and Codex does with `normalize_top_level_alias_for_sandbox`, and add a test that the denied write really fails.

> [!warning] Expecting a deny to carve an exception out of a grant on Landlock
> Trigger: porting a Seatbelt policy `(allow file-write* (subpath "/work"))` followed by `(deny file-write* (subpath "/work/.git"))` to Landlock.
> Symptom: Landlock has only allow rules, so a `-w /work` rule and a `-r /work/.git` rule still leave `/work/.git` writable (lab test 9 asserts `write $W/sub/f: ok` on Linux); the order of rules is meaningless.
> Fix: grant the writable children of `/work` individually and not `/work`, or protect the path in a mount namespace, and test the protected path with a write.

> [!warning] Sandboxed tools that sandbox themselves
> Trigger: a command inside the sandbox starts `sandbox-exec` (build systems, test runners, browsers with their own Seatbelt policy).
> Symptom: macOS 27.3 refuses with `sandbox_apply: Operation not permitted` and status 71, so the tool aborts rather than adding a layer; on Linux, user-namespace-based tools fail where the outer sandbox forbids new namespaces, and the Claude Code documentation says that setting `allowNestedUserNamespaces` to true means you "turn off a security boundary".
> Fix: exclude those commands from the sandbox deliberately and log the decision, or give the tool a flag to skip its own sandbox when it is already confined.

> [!warning] Silent best-effort on an old or filtered kernel
> Trigger: a harness copies the kernel documentation's best-effort example and runs on a kernel without ABI 4, or on a host where Landlock is built but not in `lsm=`.
> Symptom: network rules are dropped without an error, or `landlock_create_ruleset` returns `ENOSYS` or `EOPNOTSUPP` and the harness proceeds unsandboxed, so the agent looks confined and is not.
> Fix: decide per policy which rights are mandatory, exit 78 when one is unavailable (the launcher's behavior), and print the ABI in the startup log; the kernel documentation says to check for `landlock: Up and running` in `dmesg`.

> [!warning] A helper that loses track of its command vector
> Trigger: a C helper parses options with an index `i`, then reuses `i` for the layer loop of `landlock_restrict_self`, and calls `execvp(argv[i], argv + i)` afterwards.
> Symptom: the helper executes whatever argument sits at `layers + 1`; an earlier version of the lab's `landlock_exec.c` did exactly this and ran `exec /` (the `-r` argument), which failed with `EACCES`, so every enforced Linux test failed instead of sandboxing the command (found in the Alpine and Debian matrix images, 2026-12).
> Fix: save the command index before any other loop (`cmd = i`), and keep a Linux test that runs a real command through the helper, so a wrong `exec` cannot hide behind the macOS-only runs.

> [!warning] Reading everywhere plus any network path leaks secrets
> Trigger: a policy that allows reads of the whole filesystem and a network allowlist.
> Symptom: the Claude Code documentation states that "without network isolation, a compromised agent could exfiltrate sensitive files like SSH keys", and that filtering by hostname without TLS inspection leaves domain fronting possible, and that allowing a broad domain such as `github.com` can create exfiltration paths.
> Fix: deny reads of credential directories explicitly, keep the network closed unless a task needs it, and treat an allowed host as a trusted recipient of anything readable.

> [!warning] An allowed Unix socket is an escape
> Trigger: allowing `/var/run/docker.sock` or another service socket so a tool works.
> Symptom: the Claude Code documentation says allowing the Docker socket "effectively grants access to the host system through the Docker socket".
> Fix: allow no service sockets by default; on Linux note that `sandbox-runtime` ignores `allowUnixSockets` because seccomp "can't filter by path".

> [!warning] The unsandboxed retry
> Trigger: the harness lets the model retry a failing command with the sandbox off.
> Symptom: Claude Code's `dangerouslyDisableSandbox` retry runs unsandboxed, and in `bypassPermissions` mode it runs without a prompt, so a prompt-injected model can ask for it after any failure.
> Fix: set `allowUnsandboxedCommands` to false (the documented way to ignore the parameter) and add an `ask` rule for the retry where it must exist.

> [!warning] A terminal shared with the sandboxed process
> Trigger: the sandboxed child keeps the harness's controlling terminal.
> Symptom: Landlock's `IOCTL_DEV` only governs newly opened devices, so an inherited TTY keeps `TIOCSTI`-style input injection where the kernel allows it; the bubblewrap README says `--new-session` is needed when seccomp does not filter `TIOCSTI`.
> Fix: run the child in a new session with no controlling terminal, and close or reopen inherited terminal descriptors.

## Security and robustness

**Threat model.**
The adversary is the model's command and anything it installs or downloads, steered by prompt injection from files, web pages and tool output.
The sandbox's job is to bound reads, writes, execs and network egress of that process tree regardless of what the shell parses.
It is not a defense against a kernel or sandbox-implementation vulnerability, against what the policy deliberately allows, or against the harness itself being compromised.

**Defaults.**

- Deny by default on both platforms: `(deny default)` on macOS, handled rights with no matching rule on Linux.
- Reads of the whole filesystem are a policy choice, not a safe default: they expose `~/.ssh`, cloud credentials and shell history, so pair them with a closed network and explicit credential-path denials.
- Fail closed: exit before `exec` with a distinct status when the mechanism is missing, the profile does not compile, a path is not a directory, or Landlock cannot enforce a mandatory right.
- Policy as data: paths travel as parameters or descriptors, so a hostile directory name cannot become policy.
- Paths in rules are resolved first, because Seatbelt compares resolved strings and Landlock binds to the inode the launcher opened.
- Environment: the lab launcher and `landlock_exec` do not scrub it, and `sandbox-exec` is documented only as running the command under the profile, so API keys in the harness's environment are visible to the command; scrub variables in the launcher before `exec` (the lab launcher does not).

**TOCTOU and renames.**
Landlock attaches a rule to the inode behind the descriptor opened at policy time, so renaming or replacing the directory path afterward does not move the grant to a different directory, and the `REFER` right controls whether a sandboxed process can reparent files and so widen what a path exposes; kernel documentation erratum 3 ("Disconnected directory handling", `security/landlock/errata/abi-1.h`) records a fix for access widening through rename or link of disconnected directories.
Seatbelt judges an access by its resolved target (lab test 10: the rule on the target denied a write made through the link), so a symlink the command creates inside a writable root can point at a path outside it only if the policy allows writes there; keep that in mind when a root also holds links the model can create (`MAKE_SYM` on Linux).

**Observability.**
Denials are the signal that a policy is wrong or an attack is under way.
Seatbelt violations go to the system log, and `sandbox-runtime` documents tapping "the system's sandbox violation log store" for real-time alerts; Landlock ABI 7 added audit logging controlled by the `LOG_*` flags and tracepoints.
Return the errno and the denied operation to the model in tool output, so it can adapt rather than retry blindly (see [[Agent-Friendly-Output-and-Errors]]).

**Not covered here.**
Syscall filtering (seccomp), namespaces and containers, VMs, egress proxies and CI runner hardening belong to [[Sandboxing-and-Hermetic-Execution-Internals]], [[AI-Coding-Agents-Sandboxes-Worktrees-and-Ship-Gates]], [[OpenSSF-Scorecard-and-CI-CD-Pipeline-Hardening]] and [[Audit-and-Harden-a-GitHub-Actions-Release-Pipeline]].

## The principal's view

The decision is not Seatbelt versus Landlock, it is which boundary the agent runs inside and what that boundary must make impossible.

- Put the sandbox at the process, not the prompt: a deny list in a guard is advice, a kernel domain is a fact.
  Keep both; the guard is cheap and gives the model feedback, the sandbox is the boundary.
- Fail closed for a harness, best-effort for an application.
  The kernel documentation recommends best-effort enforcement because an application protecting itself should degrade gracefully on an old kernel; a harness that promises a boundary to a user cannot, so it refuses to start when a mandatory right is unavailable.
  The downside is support load: an old kernel or a locked-down host means the agent will not run, and you need a visible, audited switch for a weaker mode.
- On Linux choose by what you must hide.
  Landlock is enough to confine a process's own file and TCP access with no privilege and no namespaces, and it composes with whatever the host already does.
  bubblewrap with seccomp gives a private view of the filesystem, deny-below-grant exceptions, and a removable network namespace, at the cost of needing user namespaces; both agent harnesses read for this note chose it for Linux (as of 2026-11).
  Use a VM or microVM when the threat includes kernel exploits or when you cannot afford a policy bug to reach the host; Landlock, bubblewrap and Seatbelt all share the host kernel.
- On macOS there is no stronger unprivileged option than Seatbelt short of a VM, and Apple has marked its interface deprecated, so isolate the dependency behind a launcher with tests that prove each denial, and watch each macOS release for profile breakage (Chromium's document calls this compatibility risk versus security risk).
- Treat the escape hatch as a security feature: who can request an unsandboxed run, who approves it, and whether bypass modes honor it.
- Govern the policy: reviews for every new allowed path, host, socket and Mach service, because each is a hole the model can use, and a regression test that tries the forbidden operation.
- Use a different tool when the work is a fixed build graph (hermetic builds, see [[Sandboxing-and-Hermetic-Execution-Internals]]), when untrusted code must run for hours with its own network (a container or VM), or when the real risk is credentials (short-lived tokens and a proxy that holds the secrets).

## Interview questions

> [!question] L5: Why does a write blocked by Seatbelt fail with `EPERM` while one blocked by Landlock fails with `EACCES`, and why does it matter to a harness?
>
> > [!success]- Answer
> > Seatbelt reports a policy denial as `EPERM`, and Landlock follows the filesystem convention and returns `EACCES` (`landlock(7)`; measured on macOS 27.3).
> > A harness that maps errors to messages must not assume `EACCES` means a file-mode problem: both mean "the sandbox or the permissions said no".
> > Reporting the operation and the errno to the model lets it distinguish a policy denial from a missing file (`ENOENT`).
> >
> > Follow-up: How would you tell a sandbox denial from an ordinary mode-bit denial on Linux?

> [!question] L5: What does `(deny default)` do, and why does the lab still add `process-exec*`, `process-fork`, `file-read*`, `sysctl-read` and `mach-lookup`?
>
> > [!success]- Answer
> > `(deny default)` makes every operation fail unless a later rule allows it.
> > Starting `/bin/sh` and a dynamically linked program needs to exec, fork, read the dynamic loader and libraries, read some sysctls and look up Mach services, so those operations are allowed and writes are then limited to the allowed directories.
> > Without them the command cannot start, and redirecting to `/dev/null` needed its own `file-write*` rule in the measurements.
> >
> > Follow-up: How would you find the smallest allowed set for a new tool?

> [!question] L5: Why does the launcher pass directories as `-D RW0=dir` instead of formatting them into the profile?
>
> > [!success]- Answer
> > Profile text is code in a Scheme-like language, so a directory name containing `"` and parentheses can add rules.
> > In the lab a directory named `x"))(allow file-write*)(allow file-write* (subpath "x` made an interpolated profile allow every write, while the `-D` parameter kept the same name inert data.
> > A plain `"` in the name instead makes the interpolated profile fail to compile with status 65.
> >
> > Follow-up: Which other injection surface exists if the profile source itself comes from a config file?

> [!question] L6: Predict what `attempt write "$W/sub/f"` prints under each of the two profiles below, with `$W/sub` existing?
>
> ```
> A: (version 1)(deny default)... (allow file-write* (subpath (param "W")))
>    (deny file-write* (subpath (string-append (param "W") "/sub")))
> B: (version 1)(deny default)... (deny file-write* (subpath (string-append (param "W") "/sub")))
>    (allow file-write* (subpath (param "W")))
> ```
>
> > [!success]- Answer
> > Under A it prints `write $W/sub/f: FAIL EPERM`, because the last matching rule is the `deny`.
> > Under B it prints `write $W/sub/f: ok`, because the later `allow` on the parent wins.
> > A write to `$W/top` succeeds under A, since only the `deny` filter on `sub` is narrower.
> > This is the opposite of Landlock, which has no `deny`, so the same intent there must be expressed by not granting the parent.
> >
> > Follow-up: How would you express "writable except `.git`" in Landlock?

> [!question] L6: Debug this script, which passes its tests under `$HOME` but denies every write when the project is `/tmp/work`, and name its second flaw.
>
> ```sh
> #!/bin/sh
> dir=$1; shift
> exec /usr/bin/sandbox-exec -p "(version 1)(deny default)(allow process-exec*)(allow process-fork)(allow file-read*)(allow sysctl-read)(allow mach-lookup)(allow file-write* (subpath \"$dir\"))" "$@"
> ```
>
> > [!success]- Answer
> > On macOS `/tmp` is a symlink to `/private/tmp` and Seatbelt compares resolved paths, so the rule spelled `/tmp/work` never matches and `(deny default)` then denies every write.
> > The second flaw is that the profile interpolates `$dir`, so a name with `"` or `)` can rewrite it, and a hostile name can add `(allow file-write*)`.
> > The fix is `dir=$(cd "$1" && pwd -P)`, `-D W="$dir"` with `(param "W")`, an absolute `/usr/bin/sandbox-exec` (already present), and a test that a write outside the directory fails.
> >
> > Follow-up: What status should the script return if `$1` is not a directory?

> [!question] L6: Why must a Landlock launcher call `prctl(PR_SET_NO_NEW_PRIVS)` before `landlock_restrict_self`, and what happens without it?
>
> > [!success]- Answer
> > An unprivileged thread must have `no_new_privs` set or `restrict_self` returns `EPERM`; this prevents a sandboxed process from executing a set-user-ID or file-capability binary that runs with elevated privileges inside a domain it does not expect (`syscalls.c`; kernel documentation).
> > `no_new_privs` cannot be unset, is inherited and survives `execve`.
> > A caller with `CAP_SYS_ADMIN` may skip it, but the documentation calls that risky, and ABI 11 added `LANDLOCK_RESTRICT_SELF_NO_NEW_PRIVS` to set it only on success.
> >
> > Follow-up: Which setuid binary would break inside the sandbox once `no_new_privs` is set?

> [!question] L6: A host reports Landlock ABI 3, so what can the harness enforce and what should it do about network policy?
>
> > [!success]- Answer
> > ABI 3 (Linux 6.2) covers the base filesystem rights plus `REFER` and `TRUNCATE`, but TCP rules start at ABI 4 (Linux 6.7), `IOCTL_DEV` at ABI 5, and scopes at ABI 6.
> > A harness that promises no network cannot enforce it with Landlock here, so it must refuse (the launcher exits 78) or fall back to a mechanism that can, such as a network namespace.
> > Running with the network open and a log line is the best-effort choice, and it hides a missing guarantee from the user.
> >
> > Follow-up: What would you log at startup to make the choice auditable?

> [!question] L7+: Landlock or bubblewrap for an agent harness that must keep `.git` read-only inside a writable project?
>
> > [!success]- Answer
> > Landlock cannot carve `.git` out of a writable root because it has only allow rules, so the options are to grant every other child individually, which breaks when new top-level entries appear, or to use a mount namespace.
> > bubblewrap can bind the project read-write and then bind `.git` read-only over it, and `seccomp` plus a removed network namespace add the rest; the price is unprivileged user namespaces, which some distributions restrict (the Claude Code documentation covers the Ubuntu AppArmor case).
> > I would choose bubblewrap with seccomp, keep Landlock as a second layer where available, and fail closed with a clear error when neither works.
> >
> > Follow-up: How does Codex express the same exclusion on macOS?

> [!question] L7+: What policy should govern a model asking to retry a failed command with the sandbox disabled?
>
> > [!success]- Answer
> > The retry is a privilege escalation that the attacker can induce, so it is a policy decision and not a model decision.
> > Disable it by default (`allowUnsandboxedCommands: false` in Claude Code), require explicit human approval where it exists, make bypass modes honor an `ask` rule, and log every use with the command.
> > Prefer widening the policy with a reviewed, narrow rule (one host, one path) over disabling the sandbox, since the reason for the failure is usually one denied operation.
> >
> > Follow-up: How would you detect that a repository's settings file tried to widen the policy?

> [!question] L7+: What is the sandbox's blind spot if the policy allows reading everything and a domain allowlist, and how do you close it?
>
> > [!success]- Answer
> > Anything readable can be sent to any allowed host, and hostname allowlists without TLS inspection do not stop domain fronting.
> > Close it in layers: deny reads of credential paths, mask or proxy secrets so the sandbox never holds them, keep the network closed by default, allow only task-specific hosts, and inspect or terminate TLS at a proxy when the threat model requires it.
> > Accept that the remaining risk is data a command is allowed to read being sent to a host it is allowed to reach.
> >
> > Follow-up: What would make you move this workload into a microVM?

## Related

Prerequisites: [[Command-Safety-Guards]]

Next: [[Designing-Commands-for-Agents]]

See also: [[Sandboxing-and-Hermetic-Execution-Internals]], [[AI-Coding-Agents-Sandboxes-Worktrees-and-Ship-Gates]], [[OpenSSF-Scorecard-and-CI-CD-Pipeline-Hardening]], [[Audit-and-Harden-a-GitHub-Actions-Release-Pipeline]]

Across the vault: [[Chapter_03_Sandboxing_and_Least_Privilege]].

## Further reading

- [Landlock: unprivileged access control](https://docs.kernel.org/userspace-api/landlock.html): the maintainer's userspace guide, with the ABI history, the limitations list, the errata and the best-effort example code.
- [landlock(7)](https://man7.org/linux/man-pages/man7/landlock.7.html): the rights, the ABI-to-kernel table and the compatibility pattern.
- [landlock_create_ruleset(2)](https://man7.org/linux/man-pages/man2/landlock_create_ruleset.2.html), [landlock_add_rule(2)](https://man7.org/linux/man-pages/man2/landlock_add_rule.2.html) and [landlock_restrict_self(2)](https://man7.org/linux/man-pages/man2/landlock_restrict_self.2.html): the three calls with their errors.
- [security/landlock/syscalls.c](https://raw.githubusercontent.com/torvalds/linux/master/security/landlock/syscalls.c) and [fs.c](https://raw.githubusercontent.com/torvalds/linux/master/security/landlock/fs.c): where the `no_new_privs` check, the ABI constant and the open hook live.
- [PR_SET_NO_NEW_PRIVS(2const)](https://man7.org/linux/man-pages/man2/PR_SET_NO_NEW_PRIVS.2const.html): what the attribute guarantees and why Landlock needs it.
- [Chromium Mac Sandbox V2 design](https://chromium.googlesource.com/chromium/src/+/main/sandbox/mac/seatbelt_sandbox_design.md): the best public description of SBPL, parameters and applying a profile before frameworks load.
- [Codex `seatbelt.rs`](https://raw.githubusercontent.com/openai/codex/main/codex-rs/sandboxing/src/seatbelt.rs) and [its base policy](https://raw.githubusercontent.com/openai/codex/main/codex-rs/sandboxing/src/seatbelt_base_policy.sbpl): a production agent's profile generation, absolute-path rule and `require-not` exclusions.
- [Claude Code sandboxing](https://docs.claude.com/en/docs/claude-code/sandboxing) and [sandbox-runtime](https://raw.githubusercontent.com/anthropic-experimental/sandbox-runtime/main/README.md): a second production design, with the escape hatch and the stated limitations.
- [bubblewrap README](https://raw.githubusercontent.com/containers/bubblewrap/main/README.md): the user-namespace alternative on Linux and the `--new-session` warning.
- [NVD CVE-2025-59532](https://services.nvd.nist.gov/rest/json/cves/2.0?cveId=CVE-2025-59532): the record of a sandbox boundary taken from model-controlled input.
- [POSIX.1-2024 Shell Command Language](https://pubs.opengroup.org/onlinepubs/9799919799/utilities/V3_chap02.html): `set`, `eval`, `exec` and command substitution, the constructs the launcher is built from.
