---
type: playbook
track: [sde, distinguished, low-latency]
level:
status: solid
last_reviewed:
sources:
  - "https://raw.githubusercontent.com/lsof-org/lsof/master/Lsof.8"
  - "https://raw.githubusercontent.com/lsof-org/lsof/master/00FAQ"
  - "https://raw.githubusercontent.com/lsof-org/lsof/master/lib/dialects/linux/dproc.c"
  - "https://raw.githubusercontent.com/lsof-org/lsof/master/lib/dialects/linux/dnode.c"
  - "https://raw.githubusercontent.com/lsof-org/lsof/master/lib/dialects/linux/dsock.c"
  - "https://raw.githubusercontent.com/lsof-org/lsof/master/lib/dialects/darwin/dproc.c"
  - "https://raw.githubusercontent.com/lsof-org/lsof/master/lib/misc.c"
  - "https://api.github.com/repos/lsof-org/lsof/releases"
  - "https://man7.org/linux/man-pages/man5/proc_pid_fd.5.html"
  - "https://man7.org/linux/man-pages/man5/proc_pid_fdinfo.5.html"
  - "https://man7.org/linux/man-pages/man5/proc_pid_limits.5.html"
  - "https://man7.org/linux/man-pages/man5/proc_sys_fs.5.html"
  - "https://man7.org/linux/man-pages/man5/proc.5.html"
  - "https://man7.org/linux/man-pages/man2/unlink.2.html"
  - "https://man7.org/linux/man-pages/man2/getrlimit.2.html"
  - "https://man7.org/linux/man-pages/man2/open.2.html"
  - "https://pubs.opengroup.org/onlinepubs/9799919799/functions/unlink.html"
  - "https://pubs.opengroup.org/onlinepubs/9799919799/utilities/V3_chap02.html"
  - "https://raw.githubusercontent.com/torvalds/linux/master/fs/d_path.c"
  - "https://raw.githubusercontent.com/torvalds/linux/master/fs/proc/fd.c"
  - "https://raw.githubusercontent.com/torvalds/linux/master/fs/proc/base.c"
  - "https://raw.githubusercontent.com/uutils/findutils/main/src/xargs/mod.rs"
  - "https://raw.githubusercontent.com/mirror/busybox/master/coreutils/mktemp.c"
  - "https://www.gnu.org/software/coreutils/manual/html_node/mktemp-invocation.html"
  - "https://raw.githubusercontent.com/apple-oss-distributions/xnu/main/bsd/sys/proc_info.h"
  - "https://raw.githubusercontent.com/apple-oss-distributions/xnu/main/bsd/kern/proc_info.c"
  - "https://raw.githubusercontent.com/lsof-org/lsof/master/00DIST"
  - "https://raw.githubusercontent.com/lsof-org/lsof/master/lib/common.h"
  - "https://raw.githubusercontent.com/lsof-org/lsof/master/src/main.c"
  - "https://pubs.opengroup.org/onlinepubs/9799919799/idx/utilities.html"
  - "https://man7.org/linux/man-pages/man1/xargs.1.html"
  - "https://raw.githubusercontent.com/mirror/busybox/master/findutils/xargs.c"
  - "https://raw.githubusercontent.com/mirror/busybox/master/coreutils/sleep.c"
  - "https://gitlab.alpinelinux.org/alpine/aports/-/raw/master/main/busybox/busyboxconfig"
---

# lsof

> [!summary] Claim
> `lsof` is a join across the kernel's process, descriptor, open-file-description, and inode tables, rendered as text, so it answers "who holds this file, port, or disk space right now" only if you select narrowly, skip name lookups, and parse its `-F` field output instead of its columns.

Part of [Observability and Incident Response](README.md) in [Shell and Unix Engineering](../README.md).

## TL;DR

- Mechanism: `lsof` walks every process and prints one row per cwd, root, executable, mapping, and descriptor, reading `/proc/PID/fd` plus `/proc/net/*` on Linux and `proc_pidinfo(PROC_PIDLISTFDS)` on macOS (lsof master `dproc.c`, `process_id`; xnu `proc_info.h`).
- Rule: selectors given without `-a` are ORed, so write `-a` whenever you mean "and", add `-nP` to skip DNS and service lookups, and parse `-F` output, never the column layout.
- Trap: an unprivileged `lsof` silently omits other users' processes (on macOS 4.91 `lsof -p 1` printed nothing and exited 1), and a file held open after `rm` keeps its disk space, which only `+L1` or a `(deleted)` name reveals.
- Portability: `lsof` is not in POSIX; macOS ships lsof 4.91 while the current release is 4.99.7 (2026-06-16), so `-Q`, `-J`, `-j`, the `f` field default, the deleted-file name, and the `-X` meaning all differ (as of 2026-11).
- When not to use it: for socket tables at scale use `ss`, for one known PID read `/proc/PID/fd` directly, and for continuous fleet monitoring export descriptor counts instead of running `lsof` from a cron job.

## Mental model

```mermaid
flowchart LR
  P["Process table<br/>pid, uid, comm"] --> T["Per-process fd table<br/>fd number, close-on-exec"]
  T --> D["Open file description<br/>offset, flags, locks"]
  D --> I["Inode or vnode<br/>dev, inode, link count, size"]
  D --> S["Socket<br/>protocol control block"]
  I --> N["Directory entry<br/>name, possibly unlinked"]
  L["lsof"] -. "Linux: readlink, stat, fdinfo<br/>on /proc/PID/fd/N" .-> T
  L -. "macOS: proc_pidinfo<br/>PROC_PIDLISTFDS" .-> T
  L -. "Linux: /proc/net/tcp, udp, unix<br/>matched by socket inode" .-> S
```

The solid arrows are the kernel's own indirection: a process owns a table of small integers, each integer points to an open file description that holds the offset and flags, and the description points to an inode (or a socket) that holds the link count and size.
The directory entry is a separate, optional fourth object, which is why `unlink` can remove the name while the inode, the description, and the descriptor all live on.
The dotted arrows are `lsof`'s read path: it never sees the file's name directly, it reconstructs it from the descriptor (a `readlink` of `/proc/PID/fd/N` on Linux, a vnode path returned by `proc_pidinfo` on macOS) and joins sockets to protocol tables by inode number.
Everything `lsof` prints is therefore a snapshot of those tables taken process by process, not an atomic view.

## How it works

### The kernel objects being joined

A descriptor is an index into a per-process table.
`dup` and `fork` copy the index so that both entries point at the same open file description, which is why a child that reads through a shared descriptor moves the parent's offset (the lab's `fd-offset.sh`: a child `dd` reads 5 bytes and `lsof -o -F fo` then reports `0t5` for the parent's descriptor).
A second `open` of the same path creates a separate description with its own offset.
`unlink` removes a directory entry only: when the link count reaches 0 while a process still holds a descriptor or mapping, the removal of the contents is postponed until the last reference goes away (POSIX.1-2024 XSH `unlink`; Linux `unlink(2)`).
That rule is the reason `lsof +L1` exists: it selects open files whose link count is less than 1 (lsof master `Lsof.8`, `+|-L [l]`), and the Linux dialect implements the test by copying `st_nlink` from the `stat` of the descriptor link and flagging the file when it is below the requested number (`dnode.c`, `process_proc_node`).
A file created with `O_TMPFILE` is born unnamed and "will be lost when the last file descriptor is closed, unless the file is given a name" (`open(2)`), so by the same reasoning it appears under `+L1` from the start (inference, not run here).

### Linux: a walk of /proc

For each numeric entry under `/proc`, `process_id()` in the Linux dialect (`lib/dialects/linux/dproc.c`) emits rows in a fixed order.
It first resolves `cwd` and `rtd` with `readlink`, then the executable as `txt`, then parses `/proc/PID/maps` into `mem` and `DEL` rows (`process_proc_map`), and finally opens the directory `/proc/PID/fd` and loops over its numeric entries.
For each descriptor it calls `readlink` on the link (`getlinksrc`), then `lstat` and `stat` on the link path, and for the file-position and flag columns it reads `/proc/PID/fdinfo/N` (`get_fdinfo`, which looks for the `pos:` and `flags:` lines).
The link text is the whole interface:

| Link text | Meaning | Source |
|---|---|---|
| `/abs/path` | a file with a name; `lsof` stats the path | `proc_pid_fd(5)` |
| `/abs/path (deleted)` | the dentry is unlinked | kernel `d_path()`, `fs/d_path.c` |
| `socket:[2248868]` | a socket; the number is its inode, to be looked up under `/proc/net` | `proc_pid_fd(5)` |
| `pipe:[N]` | a pipe, same form | `proc_pid_fd(5)` |
| `anon_inode:[eventpoll]` | a descriptor with no inode path (epoll, eventfd, inotify, timerfd, and others) | `proc_pid_fd(5)` |

The `(deleted)` suffix is added by the kernel, not by `lsof`: when `d_unlinked(path->dentry)` is true, `d_path()` calls `prepend()` with `" (deleted)"` before it prepends the path components, and because the buffer is filled from its end the string lands after the path; its own comment says the string "is appended. Note that this is ambiguous" (linux master `fs/d_path.c`, `d_path`).
A live file literally named `report (deleted)` produces the same text, so a script that matches the suffix can be fooled; `+L1`, which tests the link count, cannot.
The kernel side of the descriptor link is `proc_fd_link()` in `fs/proc/fd.c`, which hands back the open file's `f_path`; because following the link jumps to that path rather than to a name lookup, opening `/proc/PID/fd/N` reopens the same inode even after its last name is gone, which is what makes the recovery recipe below work.
Access to those links is gated by `ptrace_may_access(task, PTRACE_MODE_READ_FSCREDS)` (linux master `fs/proc/base.c`, `call_proc_get_link`), the same check `proc_pid_fd(5)` documents, so an unprivileged `lsof` can read only descriptors of processes it could ptrace-read.
When the check or an underlying call fails, `lsof` does not drop the row: it prints the failure inside NAME as `(readlink: Permission denied)`, `(stat: ...)`, or, when the whole `fd/` directory cannot be opened, a single row with FD `NOFD` and `(opendir: ...)`, and the `-w` option suppresses those messages (`00FAQ` 10.5.1, 10.5.2, 10.6; `dproc.c`, `process_id`).
Mounting `/proc` with `hidepid=1` or `2` hides other users' `/proc/PID` contents, which has the same effect (`proc(5)`, `hidepid`).

Sockets are the expensive part.
A socket descriptor gives only an inode number, so `lsof` reads the protocol tables (`/proc/net/tcp`, `udp`, `raw`, `unix`, `packet`, `netlink`, and the IPv6 variants; functions such as `get_raw()` and `get_unix()` in `dsock.c`) and joins on inode.
The cost therefore scales with the number of sockets on the host, not with the number you asked about, and the Linux-only `-X` option skips the TCP and UDP tables entirely, which `00FAQ` 10.8.1 recommends when you only care about regular files.
`lsof` refuses `-X` together with `-i` with the message "-i is useless when -X is specified" (`00FAQ` 10.8.2).

### macOS: libproc instead of /proc

There is no `/proc`.
The Darwin dialect (`lib/dialects/darwin/dproc.c`) calls `proc_listpids(PROC_ALL_PIDS, ...)` to enumerate processes, `proc_pidinfo(pid, PROC_PIDTASKALLINFO, ...)` for command and owner, `PROC_PIDVNODEPATHINFO` for the current and root directories, `PROC_PIDLISTFDS` for the descriptor list, and `PROC_PIDLISTFILEPORTS` for Mach file ports (the `fp.` FD kind).
`PROC_PIDLISTFDS` returns an array of `struct proc_fdinfo` holding only `proc_fd` and `proc_fdtype` (`PROX_FDTYPE_VNODE`, `_SOCKET`, `_PIPE`, `_KQUEUE`, and others), and `lsof` then processes each descriptor by its type, so the path, size, and socket addresses come from records the kernel returns rather than from a link you could read yourself (xnu `proc_info.h`; `darwin/dproc.c`, which reads the cwd and root paths from `vip_path` of the vnode path info).
The permission model is different from Linux: `proc_security_policy()` returns `EPERM` when the caller's uid differs from the target's unless the caller holds the global process-info privilege (xnu `bsd/kern/proc_info.c`, `proc_security_policy`).
Observed consequence on macOS 4.91 as an ordinary user: `lsof -p 1` prints nothing and exits 1, which is indistinguishable from "no such process" (measured 2026-11-28, one run).
The name printed for an open file is the resolved vnode path: opening a file through a symbolic link and listing it printed the target's real path (measured once, macOS 4.91), which is also why the lab canonicalizes with `pwd -P` before comparing names.
macOS reports an unlinked file under its old path with no suffix; only the link count (`k0`, or NLINK `0` under `+L`) reveals it (lab, `holder-probe.sh unlinked`).

### Selection: OR by default, AND with -a

Every selection option adds to an ORed set, and `-a` turns the whole set into an AND (lsof master `Lsof.8`, OPTIONS).
The one exception is negated items (`-u ^root`, `-p ^123`, `-c ^name`, `-g ^N`, and `^` protocol states with `-s`): they are exclusions, applied first and absolutely, neither ORed nor ANDed.
Items inside one option (a comma list of PIDs, several `-i` options) are ORed together before they take part in any AND.
Placement of `-a` does not scope it: "it causes the ANDing of all selection options" wherever it appears.
The lab shows the consequence: for a process listening on a loopback port, `lsof -nP -p PID -iTCP:PORT` lists every file of that process plus every TCP file on the port, while the same command with `-a` lists exactly one row (`holder-probe.sh listen`: `and-files=1`, `or-lists-more=yes`).
Process-level selectors (`-p`, `-u`, `-g`, `-c`) are the cheapest because they prune before the descriptor scan; file-level selectors (`-i`, `-d`, names) still scan every process (`Lsof.8`, repeat mode).

A path operand is resolved through symbolic links and matched by device and inode, not by string, except for UNIX-domain socket names, which are matched by the characters stored in the kernel (`Lsof.8`, `names`).
A directory operand means "processes that have this directory open or as cwd", not "files inside it"; use `+d` for one level and `+D` for the whole tree, and note that `+D` stats every file below it and builds a list in memory, so the manual itself warns it can be slow (`Lsof.8`, `+D D`).
A mount point or block device operand is treated as a file system and lists everything open on it, and `-f` or `+f` forces the interpretation (`Lsof.8`, `names`, `+|-f`).

### Field output is the API

`-F` selects one-character fields and a terminator; a process set starts with `p`, a file set starts with `f`, and fields that do not apply are omitted (`Lsof.8`, OUTPUT FOR OTHER PROGRAMS).
The fields this note uses: `p` pid, `c` command, `f` descriptor, `a` access mode (`r`, `w`, `u`), `l` lock, `t` type, `D` device, `s` size, `o` offset, `i` inode, `k` link count, `n` name, `T` TCP info, `R` parent pid, `0` NUL terminator.
Two traps are specific to field output.
First, the field list is the same argument: `-F ksn` selects three fields, but `-F k s n` selects `k` and then treats `s` and `n` as file names, which on macOS 4.91 printed `lsof: status error on s: No such file or directory` followed by the usage text (observed while writing the lab).
Second, in releases after 4.93.2 the `f` field is no longer always produced; the manual says versions 4.88 to 4.93.2 always emitted it and later versions emit only what you ask for, so a parser that splits file sets on `f` must request `f` (`Lsof.8`, OUTPUT FOR OTHER PROGRAMS), and macOS 4.91 still emits `f` even for `-F n` (measured).
`-F0` ends fields with NUL and sets with a newline, which suits `xargs -0` (`Lsof.8`).
Because `lsof` prints only isprint characters and escapes the rest, a name containing a newline or control byte cannot forge a new record: it is printed in a C `\n` form, a `^X` form, or `\xHH` (`Lsof.8`, OUTPUT), and `safestrprt()` in `lib/misc.c` also escapes the backslash itself, so a literal backslash prints as two.
The lab proves this on a file named with a newline, a space, and a backslash: the `n` field is the single line `a\nb c\\d` and the whole `-F pfn` output is 3 lines.
That escaping is lossy in one direction: a name containing a literal backslash followed by `n` and a name containing a newline are distinguishable only because the backslash is doubled, so decode in that order.

### Blocking, timeouts, and the device cache

`lstat`, `stat`, and `readlink` on a dead NFS mount block in the kernel, so `lsof` runs them under timers and child processes and prints a warning when it breaks a block; the default timeout is 15 seconds, the minimum for `-S` is 2, `-b` avoids the blocking calls entirely (and then requires that you name only file systems for which the mount table supplies a device number), and `-O` skips the protection and "may also cause lsof to hang" (`Lsof.8`, BLOCKS AND TIMEOUTS, AVOIDING KERNEL BLOCKS).
On Linux `+e` and `-e` exempt a named file system from those calls by path name, which the manual itself flags as easy to mis-apply (`Lsof.8`, `+|-e s`).
Dialects that read `/dev` keep a device cache file, `.lsof_HOSTNAME` with mode 0600 in the home directory of the real user, and `-Di` ignores it; Linux does not use one (`Lsof.8`, DEVICE CACHE FILE; `00FAQ` 10.2.9).

### Two incident recipes

Disk full but `du` is small: some process holds deleted files.
`lsof -nP +L1` lists every open file with a link count below 1, with SIZE; sum SIZE by command to find the culprit.
Linux recovery, in order of preference: restart or signal the process so it reopens its log; or truncate in place without restarting with `: > /proc/PID/fd/N` (this works because following the link jumps to the open file's path through `nd_jump_link` in `proc_pid_get_link`, `fs/proc/base.c`, so `open(2)` with `O_TRUNC` "will be truncated to length 0" on a regular file whose name is gone; the open still needs write permission on the inode, as `proc_pid_fd(5)` shows for pipes; this note's lab does not run the truncation); or copy the content out first with `cp /proc/PID/fd/N saved` (the Linux branch of the lab's `unlinked` probe asserts that `wc -c` on that path returns the full 1048576 bytes, unrun here).
On macOS there is no such path to reopen, and `/dev/fd/N` names only the calling process's own descriptors.

Descriptor leak or `EMFILE`: count numeric descriptors per process and compare with the limit.
`RLIMIT_NOFILE` is "a value one greater than the maximum file descriptor number that can be opened" and exceeding it yields `EMFILE`; the system-wide ceiling is `/proc/sys/fs/file-max` with `ENFILE`, and `/proc/PID/limits` shows each process's soft and hard limits (`getrlimit(2)`, `proc_sys_fs(5)`, `proc_pid_limits(5)`).
Count with field output, not `wc -l`, because the row count includes `cwd`, `rtd`, `txt`, and `mem` rows, and on Linux thread rows too: the manual's description of `-K i` says it ignores tasks "particularly in the default, list-everything case", and the source agrees, because the default selection mask `SELALL` includes `SELTASK` (lsof master `lib/common.h`) and `main.c` removes it only when `-K i` sets `IgnTasks` (row counts not reproduced on Linux here); add `-K i` on Linux when tasks inflate the count, but macOS 4.91 has no `-K` (`Lsof.8`; macOS `lsof -h`):

```sh
lsof -nP -F pcf | awk '
  /^p/ { pid = substr($0, 2) }
  /^c/ { cmd = substr($0, 2) }
  /^f[0-9]+$/ { n[pid " " cmd]++ }
  END { for (k in n) print n[k], k }' | sort -rn | head
```

The lab's `holder-probe.sh fds 50` uses the same `^f[0-9]+$` filter against a helper that holds exactly 50 extra descriptors and gets 53 (the 50 plus stdin, stdout, stderr).

## Numbers and limits

| Quantity | Value | Source and date |
|---|---|---|
| Latest lsof release | 4.99.7, 2026-06-16 | GitHub releases API, fetched 2026-11-29 |
| lsof shipped on this macOS host | 4.91, libproc-based | `lsof -v` on macOS 27.3, measured 2026-11-28 |
| Default COMMAND column width | 9 characters; `+c 0` prints all the kernel supplies | `Lsof.8`, `+c w` (master, fetched 2026-11-29) |
| Default and minimum blocked-call timeout | 15 s default, 2 s minimum for `-S` | `Lsof.8`, `-S` |
| `-i` addresses per invocation | up to 100 | `Lsof.8`, `-i` |
| Offset form switch | `0t` decimal up to 8 digits, then `0x` hex; `-o o` changes the 8 | `Lsof.8`, `-o o` |
| FD above 9999 in column output | abbreviated to `*` plus the last three digits (10001 shows as `*001`) | `Lsof.8`, OUTPUT, FD |
| `/proc/sys/fs/nr_open` default | 1048576, the ceiling for `RLIMIT_NOFILE` for privileged and unprivileged processes | `proc_sys_fs(5)`, man-pages 6.19 |
| `file-nr` fields | allocated, free (always 0 since Linux 2.6), maximum | `proc_sys_fs(5)` |
| `fdinfo` fields | `pos`, octal `flags`, `mnt_id` (since 3.15), `ino` (since 5.14) | `proc_pid_fdinfo(5)` |
| In-flight descriptors over UNIX sockets | capped by `RLIMIT_NOFILE` for processes without `CAP_SYS_RESOURCE`, since Linux 4.5 | `getrlimit(2)` |
| macOS `kern.maxfiles` and `kern.maxfilesperproc` | 276480 and 138240 | `sysctl`, measured on this host 2026-11-28 |
| Cost of a full scan, this host | `lsof -nP` took 0.26 to 0.33 s real and printed 28526 lines (3 runs); `lsof -nP -p PID` took 0.03 to 0.06 s (3 runs) | measured ad hoc on macOS 27.3, lsof 4.91, not by the lab; one host, one day |
| Lab: descriptors for a helper with 50 extra | 53 numeric `f` fields | lab `holder-probe.sh fds 50`, run on macOS 4.91 |
| Lab: held unlinked file | size 1048576, link count 0 | lab `holder-probe.sh unlinked 1048576`, run on macOS 4.91 |

The full-scan figure is a shape, not a benchmark: it says a selective `-p` skips about nine tenths of the work on this host, and on a Linux host with many sockets the `/proc/net` joins would dominate instead.
Measure on your own fleet before putting `lsof` in a loop.

## Portability

`lsof` itself is not specified by POSIX (it is absent from the POSIX.1-2024 XCU utilities index), so the portability axes are the `lsof` implementation and the shell that consumes its output.

### lsof implementations

| Behavior | lsof-org 4.99.x on Linux | Apple lsof 4.91 on macOS |
|---|---|---|
| Process and fd source | `/proc/PID`, `/proc/PID/fd`, `/proc/net/*` (`dproc.c`, `dsock.c`) | libproc `proc_pidinfo` (`darwin/dproc.c`) |
| Other users' processes as non-root | rows with `(readlink: Permission denied)` or `NOFD`, unless `hidepid` hides them (`00FAQ` 10.2.5, 10.6; `proc(5)`) | nothing printed, exit 1 (lab host, `lsof -p 1`; xnu `proc_security_policy`) |
| Unlinked file NAME | the old path plus ` (deleted)` (`00FAQ` 10.2.4; lab asserts it wherever `/proc/self/fd` exists) | the old path, no suffix; link count 0 (lab) |
| `-Q` ignore failed search terms | documented (`Lsof.8` master); added in 4.95.0 (`00DIST`) | `illegal option character: Q`, exit 1 (measured; the lab's `-Q` test reads the installed revision and asserts rejection below 4.95.0 and acceptance from it) |
| `-J` JSON and `-j` JSON Lines | added in 4.99.7, 2026-06-16 (`00DIST`; GitHub release notes) | not in the 4.91 help output (measured) |
| `f` field with `-F n` | not produced unless requested (current man page) | still produced (measured) |
| Offset | the offset is read from `fdinfo` `pos` (`dproc.c`, `get_fdinfo`); the lab asserts `0t5` through `-o -F fo`, not run on Linux here | `-o` column showed the file size 12 where the true offset was 5; `-o -F o` gave `0t5` (measured; lab uses the field form) |
| `-X` | skip `/proc/net/tcp*` and `udp*` parsing (`Lsof.8`) | help text: "file descriptor table only" (measured); not the same option |
| UDP state in `-s` | available | "Apple Darwin does not provide UDP state info to lsof" (`Lsof.8`, `-s`) |
| `+L1` | works; lab asserts link count 0 | works; lab asserts link count 0 |

### Shells that consume lsof output

The lab's scripts run unchanged under every shell; the only shell-dependent result is how an unquoted `$pids` holding two newline-separated PIDs splits.

| Shell | `set -- $pids` (variable) | `set -- $(lsof -t ...)` | Evidence |
|---|---|---|---|
| POSIX sh | 2 words (field splitting of expansions, XCU 2.6.5) | 2 | specification; lab arm |
| macOS bash 3.2 | 2 | 2 | lab arm; the same expansions measured ad hoc with `/bin/bash` 3.2, not this script |
| bash 5.3 | 2 | 2 | lab `pid-list.sh`, ran here |
| zsh native | 1 word | 2 | measured here with `x=$(printf '1\n2\n'); set -- $x`; known divergence of the shell matrix; lab arm |
| zsh `--emulate sh` | 2 | 2 | measured here; lab arm |
| dash, ksh93, mksh, yash, posh, BusyBox ash | 2 | 2 | lab arms; the same expansions measured ad hoc under macOS dash and ksh93u+ 2012; mksh, yash, posh, and BusyBox ash not run |

`pid-list.sh` saves one `lsof -t` listing that shows both holders and splits that listing both ways (`$pids`, and `$(cat LISTING)` for the command substitution).
A separate `lsof` run for each split is not reliable: on this macOS host under a load average above 100, a third `lsof -t` call returned no PID while both holders still had the file open (2026-12-06).

The lab's offset check `dd bs=1 count=5 <&3` followed by `cat <&3` printed ` world` under bash 5.3, dash, and macOS ksh93u+ 2012 in an ad hoc run here, confirming that the description is shared; the other shells are covered by the lab arm only.
Every shell supports `exec 3<file` and `exec 5<>file` in the lab's scripts; shells differ for descriptor numbers above 9 (`exec 10<file`), which the lab deliberately avoids.

### Utilities around lsof

| Utility | Behavior used | Evidence |
|---|---|---|
| `xargs` with empty input | macOS `xargs` ran no command for empty input (measured); the `lsof` manual's own example passes `-r` to `xargs`, because GNU `xargs` runs once on empty input without it ("Normally, the command is run once even if there is no input"), and BusyBox `xargs` does the same unless `-r` sets `OPT_NO_EMPTY`; uutils `xargs` also runs the command on empty input unless `--no-run-if-empty` is given, because it executes when `!no_run_if_empty || have_pending_command` | measured; `Lsof.8`, `-t`; GNU `xargs(1)`; BusyBox `findutils/xargs.c`; uutils `findutils` `src/xargs/mod.rs` |
| `awk` | the scripts use only `ENVIRON`, `index`, `substr`, `sub`, and POSIX regular expressions, so any POSIX `awk` works | specification; lab matrix decides for mawk and BusyBox awk |
| `sleep 0.1` | `/bin/sleep 0.1` worked on macOS (measured); BusyBox `sleep` accepts fractional seconds only when built with `FEATURE_FANCY_SLEEP` and `FLOAT_DURATION`, which Alpine's BusyBox configuration enables (as of 2026-11) | measured; BusyBox `coreutils/sleep.c`; Alpine aports `busyboxconfig` |
| `wc -c` | BSD `wc` pads the count with spaces, so the lab normalizes through `awk '{ print $1 }'` | lab, Linux branch |
| `mktemp -d TEMPLATE` | template form with `XXXXXX` works on macOS (lab host); GNU `mktemp` requires "at least three consecutive `X`s in the last component", and BusyBox documents that the "TEMPLATE must end with XXXXXX", so the lab's `lsof-probe.XXXXXX` is valid on both | lab; GNU coreutils manual, `mktemp invocation`; BusyBox `coreutils/mktemp.c` |

## Worked example

[lab](../labs/20-lsof/): `holder.c` is a helper that holds known objects, the shell scripts query `lsof` about them, and `lsof.bats` asserts exact output under whichever shell `LAB_SHELL` names.
The lab needs the real lsof-org `lsof` on `PATH` and a C compiler (`"${CC:-cc}"`); a missing tool fails the test.

The shell inspects itself: three descriptors with three access modes (`fd-self.sh`, verbatim):

```sh
#!/bin/sh
# fd-self.sh DIR: open three descriptors on files in DIR, then ask lsof about this very shell.
# Prints one line per descriptor: fd=N access=A type=T name=NAME-RELATIVE-TO-DIR.
set -eu
dir=$(cd "$1" && pwd -P)
printf 'hello world\n' >"$dir/in"
: >"$dir/out"
: >"$dir/rw"
exec 3<"$dir/in" 4>"$dir/out" 5<>"$dir/rw"
lsof -a -p "$$" -d 3,4,5 -F fatn | DIR="$dir/" awk '
  /^f/ { fd = substr($0, 2) }
  /^a/ { access = substr($0, 2) }
  /^t/ { type = substr($0, 2) }
  /^n/ {
    name = substr($0, 2)
    dir = ENVIRON["DIR"]
    if (index(name, dir) == 1) {
      name = substr(name, length(dir) + 1)
    }
    printf "fd=%s access=%s type=%s name=%s\n", fd, access, type, name
  }' | sort
```

Output captured on macOS 27.3 with lsof 4.91 under bash 5.3:

```text
fd=3 access=r type=REG name=in
fd=4 access=w type=REG name=out
fd=5 access=u type=REG name=rw
```

The descriptor offset lives in the shared description (`fd-offset.sh`, simplified excerpt; the lab file also computes the directory):

```sh
exec 3<"$dir/in"
dd bs=1 count=5 <&3 >/dev/null 2>&1
off=$(lsof -o -a -p "$$" -d 3 -F fo | awk '/^o/ { print substr($0, 2) }')
rest=$(cat <&3)
```

```text
lsof-offset=0t5
rest=[ world]
```

Who holds a file, and what `lsof -t` returns when nobody does (`holders.sh`, verbatim):

```sh
#!/bin/sh
# holders.sh FILE: who has FILE open?
# Starts a reader in the background, finds it with lsof -t, and prints the exit status lsof
# returns while FILE is held and after the reader has exited.
file=$1
gate=$file.gate
mkfifo "$gate" || exit 1
job=
cleanup() {
  if [ -n "$job" ]; then
    kill -KILL "$job" 2>/dev/null || :
    { wait "$job" || :; } 2>/dev/null
  fi
  rm -f "$gate"
}
trap cleanup EXIT
(
  exec 3<"$file"
  # Block until the parent ends the holder after its last query.
  read -r _ <"$gate"
) &
job=$!
tries=0
pids=
while [ "$tries" -lt 100 ]; do
  if pids=$(lsof -t -- "$file" 2>/dev/null); then
    break
  fi
  tries=$((tries + 1))
  /bin/sleep 0.1
done
if [ "$pids" = "$job" ]; then
  echo "holder-is-job=yes"
else
  echo "holder-is-job=no pids=[$pids] job=$job"
fi
lsof -t -- "$file" >/dev/null 2>&1
echo "status-while-held=$?"
cleanup
job=
lsof -t -- "$file" >/dev/null 2>&1
echo "status-after-release=$?"
```

```text
holder-is-job=yes
status-while-held=0
status-after-release=1
```

A name that tries to break the record format (`fields.sh`, verbatim):

```sh
#!/bin/sh
# fields.sh DIR: hold a file whose name contains a newline, a space, and a backslash, and show
# how lsof -F prints it. Prints name=NAME-RELATIVE-TO-DIR and the number of -F output lines.
set -eu
dir=$(cd "$1" && pwd -P)
name=$(printf 'a\nb c\\d')
: >"$dir/$name"
exec 3<"$dir/$name"
lsof -a -p "$$" -d 3 -F n | DIR="$dir/" awk '
  /^n/ {
    name = substr($0, 2)
    dir = ENVIRON["DIR"]
    if (index(name, dir) == 1) {
      name = substr(name, length(dir) + 1)
    }
    printf "name=%s\n", name
  }'
lsof -a -p "$$" -d 3 -F pfn | awk 'END { print "output-lines=" NR }'
```

```text
name=a\nb c\\d
output-lines=3
```

An unlinked 1 MiB file found by link count (`holder.c` mode `unlinked` writes the file, calls `unlink`, and keeps the descriptor; the `unlinked` branch of `holder-probe.sh`, simplified excerpt):

```sh
listing=$(lsof -nP +L1 -a -p "$pid" -d "$fd" -F ksn) || exit 3
printf '%s\n' "$listing" | awk '
  /^k/ { print "link-count=" substr($0, 2) }
  /^s/ { print "size=" substr($0, 2) }
  /^n/ { if ($0 ~ / \(deleted\)$/) print "lsof-name-deleted=yes"; else print "lsof-name-deleted=no" }'
```

```text
size=1048576
link-count=0
lsof-name-deleted=no
named-in-dir=no
```

That output is from macOS.
On a host with `/proc/self/fd` the lab asserts `lsof-name-deleted=yes` and three more lines, `proc-link-deleted=yes` and `recovered-bytes=1048576` after `named-in-dir=no`; those Linux lines were not run here.
The lab also checks that the listener found by `-iTCP:PORT -sTCP:LISTEN` is the helper (`listener-found-by-port=yes`, `name=127.0.0.1:PORT`) and that `-p` with `-i` and `-a` lists exactly one file (`and-files=1`).
Whole-lab result on macOS with `LAB_SHELL=bash`: 11 of 11 tests passed in one run; the `-Q` test was rewritten afterward to be version-aware and passed when run alone (lsof 4.91, rejected, exit 1).

## Pitfalls

> [!warning] Selectors OR unless you say -a
> Trigger: `lsof -p 1234 -i` or `lsof -u deploy -i :8080`.
> Symptom: output has every file of the process plus every network file, so a script that expects one row gets hundreds (the lab: all rows of the helper process versus exactly one).
> Fix: add `-a` and put it with the selectors, and check with `-F f | wc -l` in a test; remember `^` exclusions are always applied first.

> [!warning] An unprivileged run reports silence, not an error
> Trigger: running `lsof` as a normal user against another user's process.
> Symptom: on macOS 4.91 `lsof -p 1` prints nothing and exits 1, the same result as a nonexistent PID (lab host); on Linux you get `(readlink: Permission denied)` or a `NOFD` row unless `-w` hides it (`00FAQ` 10.2.5, 10.6).
> Fix: run with `sudo` for incident work, treat "no output" as "no visibility" until you have confirmed your uid, and never conclude "nobody holds this file" from an unprivileged run.

> [!warning] Disk is full but nothing in the directory is large
> Trigger: a log or temp file deleted while a daemon keeps writing to it.
> Symptom: `df` shows the file system full, `du` of the tree shows far less, and `ls` has no such name; the space returns only when the last descriptor closes (POSIX.1-2024 XSH `unlink`).
> Fix: `lsof -nP +L1` (SIZE column) or `lsof -nP +L1 -F pcsn`, then make the owner reopen its log; do not match on the text `(deleted)`, which the kernel documents as ambiguous (`fs/d_path.c`), and remember macOS prints no such suffix.

> [!warning] Name resolution makes lsof slow or stuck
> Trigger: `lsof -i` on a busy host without `-n` and `-P`.
> Symptom: the run waits on reverse DNS and `/etc/services` lookups; the manual says `-n` and `-P` "may make lsof run faster" and are "useful when host name lookup is not working properly" (`Lsof.8`, `-n`, `-P`).
> Fix: use `-nP` in every incident command and resolve names only for the rows you keep.

> [!warning] A dead NFS server hangs the scan
> Trigger: any `lsof` while a mounted NFS server is unreachable.
> Symptom: `lstat`, `stat`, or `readlink` blocks; `lsof` breaks the block after its timeout and prints a warning, with less information for that file system (`Lsof.8`, BLOCKS AND TIMEOUTS; `00FAQ` 10.2.7.2).
> Fix: narrow with `-p` or `-u` first, use `-b -w` with a file system name whose device number the mount table provides, tune `-S`, and treat `-O` as a last resort.

> [!warning] Parsing the columns
> Trigger: `lsof | awk '{ print $9 }'` or `lsof | wc -l`.
> Symptom: COMMAND is cut at 9 characters and a space in it prints as `\x20`, the column count varies by type, NAME may contain spaces, and the row count includes `cwd`, `txt`, `mem`, and thread duplicates (`Lsof.8`, OUTPUT).
> Fix: use `-F` with an explicit field list in one argument, count with `^f[0-9]+$`, and pass `-K i` when you do not want tasks.

> [!warning] -F takes its field list from the same word
> Trigger: `lsof -F k s n -p PID`.
> Symptom: macOS 4.91 printed `lsof: status error on s: No such file or directory` and `... on n: ...`, then the usage text, and exited 1.
> Fix: write `-F ksn`, and put `--` before a file name that follows a bare `-F`.

> [!warning] Unquoted pid lists in zsh
> Trigger: `pids=$(lsof -t -- "$f"); kill $pids` in native zsh.
> Symptom: zsh does not split an unquoted parameter, so `kill` receives one argument `111<newline>222` and fails; `$(lsof -t ...)` written directly is split (lab: native zsh gives 1 word via the variable and 2 via the substitution).
> Fix: use `${=pids}` in zsh, `xargs`, or read into an array; in portable scripts use `lsof -t -- "$f" | xargs kill` and handle empty input.

> [!warning] Empty result under set -e and pipefail
> Trigger: `lsof -t -- "$f"` in a script with `set -e`.
> Symptom: no holder means exit 1 and the script aborts; the manual says exit 1 covers "any error ... including the failure to locate" the item (`Lsof.8`, DIAGNOSTICS), and `-Q` that makes absence exit 0 is missing from macOS 4.91.
> Fix: `if pids=$(lsof -t -- "$f" 2>/dev/null); then ...`, which distinguishes holders from none without `-Q`; do not depend on stderr text to tell "not found" from "error".

> [!warning] Matching the wrong end of a connection
> Trigger: `lsof -i :80 | awk 'NR > 1 { print $2 }' | xargs kill`.
> Symptom: `-i :80` selects any socket with port 80 at either end, so browsers and health checkers connecting to port 80 are killed along with the server, and the header line goes to `kill` too.
> Fix: `lsof -t -nP -a -iTCP:80 -sTCP:LISTEN`, and read the list before killing anything.

> [!warning] Acting on a stale snapshot
> Trigger: `lsof -t file | xargs kill` on a busy host.
> Symptom: `lsof` scans process by process, so a PID can exit and be reused between the listing and the `kill`; the manual's BUGS section notes that "rapid changes in kernel memory may produce unpredictable results".
> Fix: keep the window short, re-verify the command line of the PID immediately before signaling, and prefer asking the owning service to reopen its file or restart cleanly.

## Security and robustness

- Treat `lsof` output as untrusted text: file names are attacker-controlled bytes, and `lsof` prints only printable characters, escaping the rest, which keeps one name from forging a record in `-F` output (lab: the newline name prints as one `n` field); decode escapes before using a name as a path.
- Prefer `-F0` with `xargs -0`, or field parsing in `awk`, over `for f in $(lsof ...)`, which splits names on spaces.
- Privilege: `lsof` can list all open files by default, but a build with `HASSECURITY` restricts non-root users to their own, and with `HASNOSOCKSECURITY` anyone may list sockets with `-i` (`Lsof.8`, SECURITY; `00FAQ` 3.42); `lsof -h` prints which build you have.
- On dialects that keep a device cache (not Linux; the macOS 4.91 help lists no `-D`), the cache is written to the home directory of the real UID, so a root run can create `.lsof_HOSTNAME` in `/` or `/root`; `-Di` avoids it, and the `-k` and `-m` options name alternate kernel files and are access-checked against the real user (`Lsof.8`, SECURITY; `00FAQ` 10.2.9).
- Output reveals secrets by name: paths with tokens, socket names, and command names; scrub before pasting into a ticket.
- Reading `/proc/PID/fd/N` to recover a deleted file is subject to the same ptrace-read check as `lsof`; a file recovered from a deleted secret is still a secret.
- Never signal from an `lsof` listing without a human reading it: matches can include your own shell, a terminal multiplexer, or the service you are trying to protect.
- Robustness: always bound `lsof` with `timeout` in automation, because a hung mount can stall it past its own timers, and run it with `-w` plus an explicit exit-status policy in cron jobs.

## The principal's view

The decision is whether `lsof` is a debugging tool or a data source, and it should be only the first.
For an interactive incident it is the right instrument: it is installed or one package away, it joins processes, files, and sockets in one command, and its selectors answer the three recurring questions (who holds this file, who owns this port, who is leaking descriptors) without writing code.
As a data source it is poor: it is a point-in-time scan whose cost grows with processes times descriptors times sockets, it can block on a bad mount, its version and option set differ by platform (macOS ships 4.91, current is 4.99.7), and its columns are unstable.
So the policy a staff-plus engineer sets is: runbooks use `lsof -nP` with `-a` and `-F`, pin the options to the intersection that the oldest supported platform accepts (no `-Q`, no `-J` unless the version is checked), and fail loudly when `lsof -v` reports something unexpected.
Continuous signals belong elsewhere: export per-process descriptor counts and the ratio to the `Max open files` soft limit from `/proc/PID/limits` and alert on the ratio, use `ss -p` for socket ownership at scale ([[ss-and-Socket-States]]), and use tracing for "who opened this" rather than "who has it open" ([[strace-for-Incidents]], [[bpftrace-One-Liners]]).
The trade-off to name explicitly: `lsof` gives you ownership at one instant with a lot of text; tracing gives you causality over time but needs more privilege and setup.
When a script needs one PID's descriptors on Linux, reading `/proc/PID/fd` directly is cheaper, has no version skew, and is 10 lines of shell; when the script must run on macOS too, keep `lsof` and constrain it to `-p`.
For fleet policy, the cheapest durable fix for the deleted-log class of incident is configuration, not tooling: log rotation that signals or reopens rather than unlinking under a live writer, and a descriptor-usage alert.

## Interview questions

> [!question] L5: A script runs `lsof -p 1234 -i`: what does it print, and how do you restrict it to the network files of PID 1234?
>
> > [!success]- Answer
> > Selection options are ORed by default, so it prints every open file of PID 1234 and every network file of every process.
> > Add `-a` to AND them: `lsof -a -p 1234 -i`.
> > Negated items such as `-p ^1234` are applied first and are not part of the OR or AND.
> >
> > Follow-up: What changes if you write `-a` between the two options instead of before them?

> [!question] L5: `df` says the file system is 100% full, `du -sh` of everything on it is 12 GiB of 100 GiB. What is your next command and why?
>
> > [!success]- Answer
> > `lsof -nP +L1`, run as root, because `unlink` only removes the name; the space is freed when the last descriptor closes (POSIX.1-2024 XSH `unlink`).
> > `+L1` selects open files with a link count below 1, and the SIZE column shows how much each holds.
> > Then make the owner reopen or restart; on Linux you can also truncate through `/proc/PID/fd/N`.
> >
> > Follow-up: Why is matching the text `(deleted)` less reliable than `+L1`?

> [!question] L5: Predict the output of this script, given a file `f` containing `hello world` and a newline.
>
> ```sh
> exec 3<f
> dd bs=1 count=5 <&3 >/dev/null 2>&1
> cat <&3
> ```
>
> > [!success]- Answer
> > It prints a space, `world`, and a newline: ` world`.
> > `dd` inherited descriptor 3 as its standard input, so it shares the open file description and moved its offset to 5; `cat` continues from there.
> > `lsof -o -F fo` on the parent shell would report `o0t5` at that moment.
> >
> > Follow-up: What would `cat f` print, and why does it differ?

> [!question] L5: Debug this script, which is meant to restart whatever listens on port 80.
>
> ```sh
> lsof -i :80 | awk '{ print $2 }' | xargs kill
> ```
>
> > [!success]- Answer
> > The header line puts the literal `PID` into the list, `-i :80` matches port 80 at either end so clients such as browsers are killed too, and without `-n` and `-P` it may wait on lookups.
> > `kill` on `PID` fails, and the clients die.
> > Use `lsof -t -nP -a -iTCP:80 -sTCP:LISTEN`, review the list, and prefer the service manager's restart.
> >
> > Follow-up: What does `xargs` do on an empty list, and how does that differ between GNU and BSD?

> [!question] L6: Explain how `lsof` obtains a socket's local and remote address on Linux, and why `lsof -i` can be slow on a busy host.
>
> > [!success]- Answer
> > The `/proc/PID/fd/N` link for a socket reads `socket:[inode]`, which carries no addresses.
> > `lsof` reads the protocol tables under `/proc/net` (`tcp`, `udp`, `unix`, `raw`, and the IPv6 variants) and joins on that inode (`dsock.c`).
> > Cost therefore scales with the total socket count, and name resolution adds DNS and service lookups unless `-nP` is given.
> > The Linux `-X` option skips the TCP and UDP tables when you only need regular files.
> >
> > Follow-up: What would you use instead for a host with 500000 sockets, and what do you lose?

> [!question] L6: A service logs `EMFILE`: how do you find the cause with `lsof`, and which two limits are involved?
>
> > [!success]- Answer
> > `EMFILE` is the per-process `RLIMIT_NOFILE` limit; `ENFILE` is the system-wide `file-max` (`getrlimit(2)`, `proc_sys_fs(5)`).
> > Read the limit from `/proc/PID/limits`, count numeric descriptors with `lsof -nP -p PID -F f | awk '/^f[0-9]+$/ { c++ } END { print c }'`, and group the open files by type and name to see what leaks (sockets in `CLOSE_WAIT`, unclosed pipes, a log file opened per request).
> > Do not use `lsof | wc -l`, which counts `cwd`, `txt`, `mem`, and thread duplicates.
> >
> > Follow-up: How would you make the alert fire before the incident rather than after it?

> [!question] L6: Your parser of `lsof -F` output breaks on a few files: what are the likely causes?
>
> > [!success]- Answer
> > The field list was passed as separate words (`-F p c f`), so everything after the first became a file name, and `lsof` printed a usage error.
> > The parser may assume an `f` line begins each file set, but current versions omit `f` unless requested.
> > Or it decodes escapes in the wrong order: `lsof` prints a newline in a name as `\n` and a backslash as `\\`, so decode `\\` last or tokenise left to right.
> >
> > Follow-up: Which terminator would you pick for piping into `xargs`, and why?

> [!question] L6: `lsof` hangs during an incident: what do you check and which options help?
>
> > [!success]- Answer
> > Suspect a blocked `stat`, `lstat`, or `readlink` on an unreachable NFS mount; `lsof` normally breaks the block after 15 seconds and warns (`Lsof.8`, BLOCKS AND TIMEOUTS).
> > Narrow with `-p` or `-u`, use `-b -w` with a file system name whose device number the mount table supplies, tune `-S`, or use `+e` and `-e` on Linux for named mounts.
> > `-O` removes the protection and can hang for real.
> >
> > Follow-up: Why does `lsof` need `stat` on the mount at all, and what does the mount table supply instead?

> [!question] L7+: Design fleet-wide detection of descriptor leaks and deleted-but-held files for 10000 Linux and macOS hosts: where does `lsof` fit?
>
> > [!success]- Answer
> > Do not run `lsof` fleet-wide on a schedule: its cost grows with processes, descriptors, and sockets, it can block on mounts, and macOS 4.91 differs from 4.99.x.
> > Export per-process descriptor count and soft limit from `/proc/PID/fd` and `/proc/PID/limits` on Linux, alert on the ratio, and track `+L1`-class files with a bounded, low-frequency, per-host check that runs `lsof -nP +L1 -F pcsn` under `timeout`.
> > Keep `lsof` for the incident drill-down that the alert points to, and add a log-rotation policy that reopens files so the class of incident stops recurring.
> > Name the trade-off: direct `/proc` reads are cheap and version-stable but Linux-only, while `lsof` is portable but heavy and a snapshot.
> >
> > Follow-up: How do you prevent `lsof -t | xargs kill` from killing a reused PID, and what Linux primitive removes the race?

> [!question] L7+: A process holds 200 GiB of deleted files and its owner cannot restart it for a week: what are your options and what do you verify first?
>
> > [!success]- Answer
> > First confirm with `+L1` that the files are unlinked and that they are not memory-mapped or shared with another process whose space you would free.
> > Then, on Linux, truncating through `/proc/PID/fd/N` frees the space without a restart but destroys data the process may still read, so only do it for write-only logs after copying anything you need; the reopen behavior comes from `proc_fd_link` returning the file's `f_path` (`fs/proc/fd.c`) and has not been run in this note's lab.
> > On macOS there is no equivalent path, so restart or signal the writer.
> > Record the decision, because truncating a file a process is mid-write on can leave sparse or inconsistent content.
> >
> > Follow-up: What configuration change prevents the incident, and how would you verify it in staging?

## Related

Prerequisites: [[vmstat-iostat-and-mpstat]]

Next: [[ss-and-Socket-States]]

See also: [[System-Inspection-and-Syscall-Tracing-From-the-Shell]], [[strace-for-Incidents]], [[ps-and-Process-States]], [[macOS-Diagnostics]], [[Runbooks-as-Tested-Scripts]]

## Further reading

- lsof master `Lsof.8` (https://raw.githubusercontent.com/lsof-org/lsof/master/Lsof.8): the option, output, field, and diagnostics reference this note follows.
- lsof `00FAQ` (https://raw.githubusercontent.com/lsof-org/lsof/master/00FAQ): the Linux sections 10.2 to 10.8 explain `(deleted)`, `NOFD`, `(readlink: ...)`, and `-X`.
- lsof `lib/dialects/linux/dproc.c` (https://raw.githubusercontent.com/lsof-org/lsof/master/lib/dialects/linux/dproc.c): `process_id`, `getlinksrc`, and `get_fdinfo` show the exact `/proc` walk.
- lsof `lib/dialects/darwin/dproc.c` (https://raw.githubusercontent.com/lsof-org/lsof/master/lib/dialects/darwin/dproc.c): the libproc calls used on macOS.
- `proc_pid_fd(5)` (https://man7.org/linux/man-pages/man5/proc_pid_fd.5.html): the link text forms and the ptrace permission rule.
- `proc_pid_fdinfo(5)` (https://man7.org/linux/man-pages/man5/proc_pid_fdinfo.5.html): `pos`, `flags`, `mnt_id`, and `ino`.
- `proc_sys_fs(5)` (https://man7.org/linux/man-pages/man5/proc_sys_fs.5.html): `file-max`, `file-nr`, and `nr_open`.
- `getrlimit(2)` (https://man7.org/linux/man-pages/man2/getrlimit.2.html): `RLIMIT_NOFILE`, `EMFILE`, and in-flight descriptors.
- POSIX.1-2024 `unlink` (https://pubs.opengroup.org/onlinepubs/9799919799/functions/unlink.html): the rule that file contents persist while a descriptor is open.
- Linux `fs/d_path.c` (https://raw.githubusercontent.com/torvalds/linux/master/fs/d_path.c): where `" (deleted)"` is appended and why it is ambiguous.
- xnu `bsd/kern/proc_info.c` (https://raw.githubusercontent.com/apple-oss-distributions/xnu/main/bsd/kern/proc_info.c): the macOS permission check behind the silent empty result.
