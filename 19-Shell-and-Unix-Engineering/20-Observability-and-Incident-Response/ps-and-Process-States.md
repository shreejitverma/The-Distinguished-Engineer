---
type: playbook
track: [sde, distinguished, low-latency]
level:
status: solid
last_reviewed:
sources:
  - "https://pubs.opengroup.org/onlinepubs/9799919799/utilities/ps.html"
  - "https://pubs.opengroup.org/onlinepubs/9799919799/utilities/V3_chap02.html"
  - "https://man7.org/linux/man-pages/man1/ps.1.html"
  - "https://man7.org/linux/man-pages/man5/proc_pid_stat.5.html"
  - "https://man7.org/linux/man-pages/man5/proc_pid_status.5.html"
  - "https://man7.org/linux/man-pages/man5/proc_pid_wchan.5.html"
  - "https://man7.org/linux/man-pages/man5/proc_pid_comm.5.html"
  - "https://man7.org/linux/man-pages/man5/proc.5.html"
  - "https://man7.org/linux/man-pages/man2/ptrace.2.html"
  - "https://man7.org/linux/man-pages/man2/PR_SET_NAME.2const.html"
  - "https://git.kernel.org/pub/scm/linux/kernel/git/torvalds/linux.git/plain/fs/proc/array.c"
  - "https://git.kernel.org/pub/scm/linux/kernel/git/torvalds/linux.git/plain/fs/proc/base.c"
  - "https://git.kernel.org/pub/scm/linux/kernel/git/torvalds/linux.git/plain/include/linux/sched.h"
  - "https://git.kernel.org/pub/scm/linux/kernel/git/torvalds/linux.git/plain/kernel/fork.c"
  - "https://git.kernel.org/pub/scm/linux/kernel/git/torvalds/linux.git/plain/kernel/exit.c"
  - "https://git.kernel.org/pub/scm/linux/kernel/git/torvalds/linux.git/plain/fs/exec.c"
  - "https://gitlab.com/procps-ng/procps/-/raw/master/src/ps/output.c"
  - "https://gitlab.com/procps-ng/procps/-/raw/master/src/ps/display.c"
  - "https://gitlab.com/procps-ng/procps/-/raw/master/library/readproc.c"
  - "https://raw.githubusercontent.com/mirror/busybox/master/procps/ps.c"
  - "https://raw.githubusercontent.com/mirror/busybox/master/libbb/procps.c"
  - "https://man.freebsd.org/cgi/man.cgi?query=ps&sektion=1&format=html"
  - "https://services.nvd.nist.gov/rest/json/cves/2.0?cveId=CVE-2018-1120"
  - "https://github.com/uutils/procps/blob/main/src/uu/ps/src/picker.rs"
  - "https://github.com/uutils/procps/blob/main/src/uu/ps/src/ps.rs"
  - "https://services.nvd.nist.gov/rest/json/cves/2.0?cveId=CVE-2018-1121"
  - "https://services.nvd.nist.gov/rest/json/cves/2.0?cveId=CVE-2018-1123"
  - "https://www.brendangregg.com/blog/2017-08-08/linux-load-averages.html"
  - "https://gitlab.com/procps-ng/procps/-/raw/master/NEWS"
  - "https://git.kernel.org/pub/scm/linux/kernel/git/torvalds/linux.git/plain/kernel/signal.c"
---

# ps and Process States

> [!summary] Claim
> `ps` is a lossy, racy snapshot of a kernel's task table whose state letter means something different on Linux, macOS, and BusyBox, so you read the first letter only, ask for the columns you need, and never treat a PID from it as an identity.

Part of [Observability and Incident Response](README.md) in [Shell and Unix Engineering](../README.md).

## TL;DR

- Mechanism: on Linux, procps-ng `ps` reads `/proc/PID/stat` and friends for each process, and the letter after the parenthesised name is `task_state_array` indexed by `(__state | exit_state) & TASK_REPORT`; macOS and FreeBSD read their kernel process tables, and POSIX defines no state column at all.
- Rule: compare only the first character of `STAT` (`R S D T t Z I` on Linux, `I R S T U Z` on macOS), select with `-A`, name columns with POSIX `-o` keywords, put `comm` and `args` last, and end every column list with the knowledge that the output is a snapshot.
- Trap: the name field of `/proc/PID/stat` can contain spaces and `)`, so splitting the line on blanks reads the wrong state, and `ps` itself can hang or lie (a FUSE-backed `cmdline` read, a PID that exited, a `comm` of 15 bytes).
- Portability fact: `comm` is a 15-byte basename on Linux but the full executable path on macOS (measured), BusyBox `ps` has no `-p`, and the letter `I` means "kernel idle thread" on Linux but "asleep for more than about 20 seconds" on macOS and FreeBSD.
- When not to use it: for rates (`%CPU` is a lifetime average), for attribution of waits (use `/proc/PID/stack`, `strace`, or `offcputime`), and for liveness or identity checks in a script (use `kill -0` with a start time, a pidfile lock, or a supervisor).

## Mental model

```mermaid
flowchart TD
    subgraph kernel["Kernel task states (Linux)"]
        New["fork or clone<br/>new task"] --> R["R<br/>running or runnable<br/>TASK_RUNNING = 0"]
        R -->|"waits for an event"| S["S<br/>interruptible sleep<br/>TASK_INTERRUPTIBLE"]
        S -->|"event or signal"| R
        R -->|"waits where a signal must not interrupt"| D["D<br/>uninterruptible sleep<br/>TASK_UNINTERRUPTIBLE or KILLABLE"]
        D -->|"event completes"| R
        R -->|"SIGSTOP, SIGTSTP, SIGTTIN, SIGTTOU"| T["T<br/>stopped<br/>__TASK_STOPPED"]
        T -->|"SIGCONT"| R
        R -->|"ptrace stop"| Tt["t<br/>tracing stop<br/>__TASK_TRACED"]
        Tt -->|"tracer resumes"| R
        R -->|"exit, parent has not waited"| Z["Z<br/>zombie<br/>exit_state = EXIT_ZOMBIE"]
        Z -->|"parent wait or reparent to init"| Gone["gone from /proc"]
    end
    kernel -.->|"/proc/PID/stat, one read per process"| Snap["ps snapshot<br/>STAT = state letter + modifiers"]
    Snap --> Reader["your script or your eyes<br/>already stale when read"]
```

A task starts runnable and moves between `R`, `S`, and `D` as it computes and waits, between `R` and `T` or `t` when a signal or a debugger holds it, and out through `Z` when it exits before its parent has collected the status.
`ps` is not part of that machine: it reads each task's `/proc/PID/stat` once, in the order it enumerates `/proc`, and prints the letter the kernel computed at that instant.
By the time the bytes reach a terminal or a pipe the process may have changed state, exited, or been replaced by a new process with the same PID.
The rest of this note is about reading that letter correctly, knowing what the other columns mean, and knowing where the snapshot lies.

## How it works

### What POSIX specifies and what it leaves out

POSIX requires `ps` to "write information about processes, subject to having appropriate privileges", and by default to select "all processes with the same effective user ID as the current user and the same controlling terminal as the invoker" (POSIX.1-2024 XCU `ps`, DESCRIPTION).
Selection options `-a -A -d -e -g -G -p -t -u -U` are additive: "ps shall select the processes represented by the inclusive OR of all the selection-criteria options", and `-f -l -n -o` only change what is printed (POSIX.1-2024 XCU `ps`, OPTIONS).
POSIX.1-2024 shades the whole `ps` utility XSI, so only an XSI-conformant system must provide it, and Issue 8 added `-w` (behave as if `COLUMNS` were at least 132) through Austin Group Defect 905 (POSIX.1-2024 XCU `ps`, SYNOPSIS and CHANGE HISTORY).
The portable output control is `-o`: a blank- or comma-separated list of names, each with a default header that `name=text` overrides, and if every header is empty "no header line shall be written" (POSIX.1-2024 XCU `ps`, STDOUT).
The names POSIX guarantees in the POSIX locale are `ruser user rgroup group pid ppid pgid pcpu vsz nice etime time tty comm args`.
There is no `state`, `stat`, or `s` keyword in that list: the state appears only as the `S` column of the XSI `-l` listing, and the standard says the "precise meanings of these fields are implementation-defined" (POSIX.1-2024 XCU `ps`, STDOUT).
The only state the standard names is one marker, in the description of the `CMD` field: "A process that has exited and has a parent, but has not yet been waited for by the parent, shall be marked defunct."
Only `comm` and `args` may contain blanks, `vsz` is in 1024-byte units, `etime` has the form `[[dd-]hh:]mm:ss` (day and hour parts optional), `time` has the form `[dd-]hh:mm:ss` (day part optional), and `pcpu` is the ratio of "CPU time used recently" to CPU time available, with "recently" left unspecified.
The exit status is 0 on success and greater than 0 "if an error occurred" (POSIX.1-2024 XCU `ps`, EXIT STATUS).
APPLICATION USAGE warns that "the snapshot it gives is only true for an instant, and might not be accurate by the time it is displayed", and that `args` may be a truncated or modified copy of the command line.
The rationale adds that "there is very little commonality between BSD and System V implementations of ps", which is why the portable core is small and every real `ps` has a large personal dialect.

### Where Linux gets the data: /proc

procps-ng `ps` works "by reading the virtual files in /proc" and "does not need to be setuid kmem or have any privileges to run" (ps(1) NOTES, procps-ng man page dated 2025-04-23).
For each process it reads `/proc/PID/stat` first, and reads `cmdline`, `environ`, `status`, `wchan`, `cgroup`, and others only when a requested column needs them, because the library fills only the fields the output format asks for (procps-ng `src/ps/output.c`, `pr_cmd_or_cmdline`, whose `setREL3(CMDLINE,CMD,STATE)` declares what that column needs).
The kernel side of `/proc/PID/stat` is `do_task_stat()` in `fs/proc/array.c` (as of 2026-11, mainline); `proc_tgid_stat()` calls it with `whole = 1` for the thread-group view and `proc_tid_stat()` with `whole = 0` for one thread.
The line it prints has 52 space-separated fields (proc_pid_stat(5), man-pages 6.19): `pid (comm) state ppid pgrp session tty_nr tpgid flags minflt cminflt majflt cmajflt utime stime cutime cstime priority nice num_threads itrealvalue starttime vsize rss ...`.
Field 2 is the name in parentheses, written by `proc_task_name(m, task, false)` into a 64-byte buffer and printed with `%.64s`, with no escaping: the `status` file calls the same function with `escape = true`, which passes the name through `seq_escape_str()` with `ESCAPE_SPACE | ESCAPE_SPECIAL` and the extra characters newline and backslash (Linux `fs/proc/array.c`, `proc_task_name`, `proc_pid_status`, `do_task_stat`).
For kernel threads and workqueue workers `proc_task_name` asks `get_kthread_comm()` or `wq_worker_comm()` instead of reading the task's `comm`.
Field 3 is a single character produced by `*get_task_state(task)`.
Several fields are zeroed unless the reader passes a `ptrace_may_access(task, PTRACE_MODE_READ_FSCREDS | PTRACE_MODE_NOAUDIT)` check, and `eip` and `esp` are zero unless the task is exiting or dumping core.
Field 35, `wchan`, is no longer an address: the kernel prints `0` or `1` ("a 0/1 flag ... to signal to user-space whether there's a wchan field in /proc/PID/wchan"), computed as `!task_is_running(task)` and left `0` for a multi-threaded process in the thread-group view, even though proc_pid_stat(5) still describes an address (Linux `fs/proc/array.c`, `do_task_stat`).

### How the state letter is computed

`include/linux/sched.h` (as of 2026-11, mainline) defines the state bits and the reporting function:

| Kernel bit | Value | Meaning |
|---|---|---|
| `TASK_RUNNING` | `0x00` | running or on a run queue |
| `TASK_INTERRUPTIBLE` | `0x01` | sleeping, a signal wakes it |
| `TASK_UNINTERRUPTIBLE` | `0x02` | sleeping, only the awaited event wakes it |
| `__TASK_STOPPED` | `0x04` | stopped by a job-control signal |
| `__TASK_TRACED` | `0x08` | stopped for a tracer |
| `EXIT_DEAD` | `0x10` | in `exit_state`, being released |
| `EXIT_ZOMBIE` | `0x20` | in `exit_state`, waiting for the parent's `wait` |
| `TASK_PARKED` | `0x40` | a parked kernel thread |
| `TASK_NOLOAD` | `0x400` | modifier: the sleep is not load |

`TASK_REPORT` is the OR of the first eight rows, and `__task_state_index()` computes `(tsk_state | tsk_exit_state) & TASK_REPORT`, overrides it with `TASK_REPORT_IDLE` when `(tsk_state & TASK_IDLE) == TASK_IDLE` (`TASK_IDLE` is `TASK_UNINTERRUPTIBLE | TASK_NOLOAD`), and returns `fls(state)`.
`task_index_to_char()` then indexes the string `"RSDTtXZPI"`, and `task_state_array[]` in `fs/proc/array.c` holds the long names printed after `State:` in `/proc/PID/status`: `R (running)`, `S (sleeping)`, `D (disk sleep)`, `T (stopped)`, `t (tracing stop)`, `X (dead)`, `Z (zombie)`, `P (parked)`, `I (idle)`.
Because of `fls`, a state that sets several reportable bits reports the highest one, and `TASK_RUNNING` being zero is why "running" is index 0.
Two cases are deliberately lied about: a task in `TASK_RTLOCK_WAIT` or `TASK_FROZEN` is reported as `TASK_UNINTERRUPTIBLE`, so it shows as `D` ("we're lying here", says the source comment in `__task_state_index`).

What each letter means in practice:

- `R` is "running or runnable (on run queue)" (ps(1)): it counts tasks waiting for a CPU as well as tasks on one, so a count of `R` is not a count of busy cores.
- `S` is a wait that a signal can end: `read` on a socket, `nanosleep`, `futex`, `poll`, `epoll_wait`, `wait`.
- `D` is a wait that a signal cannot end, "usually I/O" (ps(1)), such as a block-layer or NFS wait; the same bit pattern covers `TASK_KILLABLE` (`TASK_WAKEKILL | TASK_UNINTERRUPTIBLE`), where a fatal signal does work.
- `T` is a stop by `SIGSTOP`, `SIGTSTP`, `SIGTTIN`, or `SIGTTOU`, ended by `SIGCONT`; `t` is a stop for a tracer (`gdb`, `strace`) and has been distinct since Linux 2.6.33 (proc_pid_stat(5)).
- `Z` is set by `exit_notify()` in `kernel/exit.c`, which stores `tsk->exit_state = EXIT_ZOMBIE` and then upgrades it to `EXIT_DEAD`, releasing the task at once, only if `autoreap` is true (the parent ignores `SIGCHLD` or set `SA_NOCLDWAIT`, or the task is a non-leader thread); the zombie keeps its PID and exit status but no memory or descriptors, so signals cannot affect it (see [[Zombies-and-Orphans]]).
- `I` is "idle kernel thread" (ps(1)), added in Linux 4.14 (proc_pid_stat(5)); it is `TASK_IDLE`, an uninterruptible wait with the `NOLOAD` bit, and `__task_state_index()` reports it as `I` instead of `D`.
- `X` is "dead (should never be seen)" (ps(1)), and `P` is a parked kernel thread: `proc_pid_stat(5)` says `P` was reported only in Linux 3.9 to 3.13, but the mainline table in `fs/proc/array.c` contains `"P (parked)"` again (as of 2026-11), so treat the man page as lagging.

The `D` letter is the one that matters most in an incident, and a `vfork` shows it in miniature: `wait_for_vfork_done()` in `kernel/fork.c` waits with `TASK_KILLABLE | TASK_FREEZABLE`, so the parent of a `vfork` child shows `D` for as long as the child has not exec'd or exited, even though nothing is wrong (Linux `kernel/fork.c`, `wait_for_vfork_done`).
The lab's `vfork` test asserts that arm for Linux and asserts `S` on macOS, where the same parent was measured sleeping normally; one run in the shell matrix images printed `parent_stat=D` under both procps-ng 4.0.4 (Debian 13) and BusyBox 1.37.0 (Alpine).

### What the STAT column adds

The first letter is the state; every later character is a modifier computed by `ps`, not by the kernel.
procps-ng builds `STAT` in `pr_stat()` (`src/ps/output.c`) in this order: the state letter, then `<` if the nice value is negative or `N` if positive, `L` if any memory is locked, `s` if the session ID equals the thread-group ID (a session leader), `l` if `nlwp > 1` (multi-threaded), and `+` if the process group equals the terminal's foreground group.
The `S` keyword and the `state` alias print only the first character (`pr_s()`), and `stat` prints the whole string, so `Ss+` is a sleeping session leader in the foreground and `Sl` is a sleeping multi-threaded process.
BusyBox builds a different `stat` string in `procps_scan()` (`libbb/procps.c`): the state letter, a `W` in the second slot when `vsz` is 0 and the state is not `Z` (a kernel thread), and `<` or `N` for a negative or positive nice value.
macOS and FreeBSD report the whole string under `state` with the alias `stat`, so on macOS `ps -o state` and `ps -o stat` are the same column and a niced sleeper is `SN` (measured here).

### Process, thread, and what the state belongs to

`/proc/PID/stat` describes the task the path names, so the `State` of a multi-threaded process in `ps` is the state of its thread-group leader's task, while the CPU times and fault counts are summed over the group (`do_task_stat`, `whole = 1`).
A multi-threaded server whose main thread sits in `pthread_join` shows `S` even when every worker is `R` or `D`.
The reverse also follows from `exit_notify()`: a thread-group leader that exits while other threads still run is not autoreaped (`autoreap = thread_group_empty(tsk) && ...`), so its `exit_state` stays `EXIT_ZOMBIE` and `ps` shows the process as `Z` while its workers keep running (derived from the code, not run here).
`ps -L` and `ps -T` list one line per thread, and `-o lwp,nlwp,stat` (procps-ng keywords `lwp`, `nlwp`) shows which thread is in which state.
`comm` is also per thread: a thread may change its own or a sibling's name through `prctl(PR_SET_NAME)` or by writing `/proc/self/task/TID/comm`, and "strings longer than TASK_COMM_LEN (16) characters (including the terminating null byte) are silently truncated" (proc_pid_comm(5), PR_SET_NAME(2const)).

### comm, args, and what ps shows as the name

Three different strings get called "the command":

- The task `comm`, set at `execve` in `begin_new_exec()` (`fs/exec.c`) as `__set_task_comm(me, kbasename(bprm->filename), true)`: the last path component of the file that was executed, cut to `TASK_COMM_LEN - 1 = 15` bytes (`include/linux/sched.h`: `TASK_COMM_LEN = 16`).
  When `bprm->comm_from_dentry` is set (a transparent interpreter such as `binfmt_misc`), the same function uses the file's dentry name instead.
  For a script started through `#!` the shell matrix measured that `comm` is the script's name and not the interpreter's (Debian 13 and Alpine, both for `a) R 9 (b` and for `a_really_long_script_name_x`, cut to `a_really_long_s`).
- The `args` string, which `ps` reads from `/proc/PID/cmdline`, the process's own `argv` memory; a process may overwrite it, and POSIX says "applications cannot depend on being able to modify their argument list and having that modification be reflected" (POSIX.1-2024 XCU `ps`, STDOUT).
- The executable path from the `exe` link, which `ps -o exe` prints and which names the executed file, whatever the process wrote over its `argv`.

The procps-ng `comm` and `args` printers differ for zombies, and the difference changed in procps-ng 4.0.5 ("ps: Zombies show <defunct> in the commandname", issue #355, procps-ng NEWS): on master `pr_cmd_or_cmdline()` with `use_cmdline = false` appends `" <defunct>"` to the name when the state is `Z`, while procps-ng 4.0.4 (Debian 13) prints `comm` as plain `sleep` and `args` as `[sleep] <defunct>` (measured in the shell matrix).
A process whose arguments cannot be read prints its name in square brackets (ps(1), "args" keyword), which is why kernel threads appear as `[kthreadd]` and a zombie's `args` is `[sleep]` on BusyBox (measured on Alpine).
BusyBox adds a convention of its own: when the basename of `argv[0]` no longer matches `comm`, `read_cmdline()` in `libbb/procps.c` prefixes `args` with `{comm}`, so a process that retitled itself shows `{ps_probe} RENAMED-TITLE` (measured on Alpine).
macOS has the opposite convention: `comm` is the executable path as given to `exec`, `ucomm` is the accounting name (`sleep`), a zombie's command column is the literal `<defunct>`, and a process blocked while exiting is `<exiting>` (macOS ps(1) as installed on this host).
The brief window between `fork` and `exec` is visible too: a `ps` taken in that window shows the parent's name, which the drafter saw as `comm=sh` for a child stopped before it had exec'd `/bin/sleep` (observed while developing the lab, not asserted by a test; the lab now waits for `args` to show `/bin/sleep` before it signals).

### The other columns, and why %CPU is not what you think

`utime` and `stime` are "measured in clock ticks (divide by sysconf(_SC_CLK_TCK))" (proc_pid_stat(5)); `time` is their sum, `etime` is the time since `starttime`, field 22, which is itself in ticks since boot.
procps-ng's own man page admits the weakness: "CPU usage is currently expressed as the percentage of time spent running during the entire lifetime of a process" (ps(1) NOTES).
It adds that this "is not ideal" and "does not conform to the standards that ps otherwise conforms to".
POSIX leaves "recently" undefined, so `%CPU` from `ps` answers "how busy has this process been on average since it started", and a process that went hot a minute ago after days of idling shows a tiny number.
For a rate, take two samples of `utime + stime` from `/proc` or use [[top-and-Load-Average]], `pidstat`, or [[perf-from-the-Shell]].
`vsz` is virtual size in KiB, `rss` is resident pages the kernel counts toward text, data, and stack, and procps-ng warns that "SIZE and RSS fields don't count some parts of a process including the page tables, kernel stack, struct thread_info, and struct task_struct" (ps(1) NOTES).

### wchan: where a sleeper sleeps

`ps -o wchan` is documented as the "name of the kernel function in which the process is sleeping" (ps(1)), and the kernel exposes that name in `/proc/PID/wchan`, which `fs/proc/base.c` registers only `#ifdef CONFIG_KALLSYMS` and fills in `proc_pid_wchan()`: if `ptrace_may_access(task, PTRACE_MODE_READ_FSCREDS)` fails, or no symbol is found, it prints the single character `0`.
The sibling files are stricter: `/proc/PID/stack` returns `-EACCES` unless the opener has `CAP_SYS_ADMIN` in the initial user namespace (`proc_pid_stack()`, with the comment that the unwinder "can also allow an attacker to leak kernel stack contents"), and `/proc/PID/syscall` is mode `S_IRUSR`.
A column list for D-state triage that stays within what an unprivileged user can read is therefore `pid,stat,wchan:32,comm` (procps-ng accepts `wchan:14` style widths in its man-page examples), and the next step as root is the stack.

### Selection: what ps decides before it prints

procps-ng accepts three option dialects and mixes them: Unix options with a dash, BSD options without one, and GNU long options (ps(1) DESCRIPTION).
The two dialects select differently by default: "the use of BSD-style options will also change the process selection to include processes on other terminals (TTYs) that are owned by you", and `ps -aux` is not recommended because under Unix rules it means "all processes with a TTY plus all processes owned by a user named x", falling back to `ps aux` only if no such user exists (ps(1) NOTES).
`-e` and `-A` select everything; `-C name` selects by executable name (and, since the 15-character truncation was removed, "if you depended on matching only 15 characters, you may no longer get a match"); `-p`, `--ppid`, `-s`, `-t`, `-u`, `-U`, `-g`, `-G` filter by ID; `-N` negates; `-q` is "quick mode" that reads only the listed PIDs and allows no other selection or sorting.
`--sort` and `k` sort, `-H` and `--forest` draw the tree, and `LIBPROC_HIDE_KERNEL` is "equivalent to selecting --ppid 2 -p 2 --deselect" to hide kernel threads (ps(1) ENVIRONMENT VARIABLES).
When nothing is selected procps-ng prints the header and exits with status 1: `show_one_proc((proc_t *)-1, ...)` ends with `exit(1)` if nothing was ever printed (`src/ps/output.c`), which makes `ps -p PID` usable as a liveness test on procps-ng and macOS (the lab asserts exit 1 for a reaped PID, and procps-ng 4.0.4 printed 1 in the shell matrix) and unusable on BusyBox, which has no `-p` (Alpine's BusyBox 1.37.0 exits 1 for `ps -p $$` as a usage error, measured).

### BusyBox, macOS, and FreeBSD

BusyBox `ps` (`procps/ps.c`, master as fetched 2026-11) accepts `-o` with a fixed keyword table (`user group comm args pid ppid pgid etime nice rgroup ruser time tty vsz sid stat rss`, several gated by `CONFIG_DESKTOP`), parses `name=HEADER`, takes and ignores `-a -A -d -e -f -l`, and has no `-p`, no `state`, and no `lstart`; an unknown keyword is a fatal error ("bad -o argument 'state', supported arguments: ..." on Alpine, measured).
Its main loop prints every entry `procps_scan()` returns with no selection filter and always returns `EXIT_SUCCESS`, so BusyBox `ps` lists every process it can read and never signals an empty selection (`procps/ps.c`, `ps_main`).
Its `comm` width is 16 and it splits `/proc/PID/stat` with `strrchr(buf, ')')`, the same last-parenthesis rule as procps-ng.
macOS `ps` is the BSD program: the page installed on this host (`/usr/share/man/man1/ps.1`, dated March 20, 2005) lists first-character states `I R S T U Z` and modifier characters `+ < > A E L N S s V W X`, calls `I` "idle (sleeping for longer than about 20 seconds)" and `S` "sleeping for less than about 20 seconds", and marks `U` "uninterruptible wait".
FreeBSD ps(1) differs again: first-character states `D I L R S T W Z`, where `D` is a disk "(or other short term, uninterruptible) wait", `L` is a lock wait, and `W` is an idle interrupt thread, and modifiers include `C J E V X` (FreeBSD ps(1), `state` keyword).
The macOS binary is setuid root (`-rwsr-xr-x root wheel`, measured with `ls -l /bin/ps`), unlike procps-ng, which needs no privilege and sees only what `/proc` lets it see.

## Numbers and limits

| Quantity | Value | Source and scope |
|---|---|---|
| `TASK_COMM_LEN` | 16 bytes including the NUL, so 15 visible bytes | `include/linux/sched.h` (as of 2026-11) |
| Linux state letters | 9: `R S D T t X Z P I`, indexed by `fls((state or exit_state) and TASK_REPORT)` | `include/linux/sched.h` `task_index_to_char`, `__task_state_index` (as of 2026-11) |
| `/proc/PID/stat` fields | 52 | proc_pid_stat(5), man-pages 6.19 |
| Name field buffer for `stat` | 64 bytes, printed with `%.64s` and no escaping | `fs/proc/array.c` `proc_task_name` (as of 2026-11) |
| `I` state introduced | Linux 4.14 | proc_pid_stat(5) |
| `t` state distinct from `T` | Linux 2.6.33 onward | proc_pid_stat(5) |
| macOS "idle" threshold for `I` | about 20 seconds of sleep | macOS ps(1) on this host |
| `kern.maxproc`, `kern.maxprocperuid` | 9000 and 6000 | `sysctl`, macOS 27.3, Apple silicon (measured 2026-11) |
| `getconf CLK_TCK`, `getconf LINE_MAX` | 100 and 2048 | macOS 27.3 (measured 2026-11) |
| Cost of one `ps -A -o pid,stat,comm` | 0.036 s wall with 996 processes; ten runs of `ps -A -o pid,stat` took 0.188 s in total | one run each, zsh `time`, macOS 27.3, Apple silicon; not a benchmark |
| `%CPU` window | the whole lifetime of the process | ps(1) NOTES, procps-ng 2025-04-23 page |
| `vsz` unit, `etime`, `time` formats | 1024-byte units; `etime` is `[[dd-]hh:]mm:ss` and `time` is `[dd-]hh:mm:ss` (the day part is optional in `time`, and the hour part also in `etime`) | POSIX.1-2024 XCU `ps` |
| Exit status | 0 on success, greater than 0 on error; procps-ng and macOS also exit 1 when nothing is selected; BusyBox returns `EXIT_SUCCESS` after any listing | POSIX.1-2024 XCU `ps`; `show_one_proc` in procps-ng `output.c`; measured on macOS and procps-ng 4.0.4 with `ps -p` of a reaped PID; BusyBox `procps/ps.c` `ps_main` |
| Lab timings | state polls run up to 5 s at 0.1 s steps; the `vfork` child sleeps 5 s and the parent is sampled at 1 s | `psdemo.sh` |

PID, thread, and process limits (`pid_max`, `kern.maxproc` as a kill-switch for `fork`, per-user process caps) are measured and cited in [[Zombies-and-Orphans]] and [[Resource-Limits-and-ulimit]], so they are not repeated here.

## Portability

Shell-side facts the lab depends on (the shell runs `psdemo.sh`; the processes it observes are always started by `/bin/sh` or `/bin/sleep`):

| Shell | `${line##*") "}` (quoted pattern) | `${line##*) }` (unquoted `)`) | Background job, `$!`, `kill -STOP` and `-CONT`, `trap ... EXIT`, `mktemp -d` |
|---|---|---|---|
| POSIX sh | defined: `${parameter##word}` removes "the largest portion of the prefix matched by the pattern" (POSIX.1-2024 XCU 2.6.2) | not stated here; use the quoted form | `$!` is the asynchronous list's process ID (POSIX.1-2024 XCU 2.9.3.1) |
| macOS `/bin/sh` (bash 3.2.57, POSIX mode) | lab test passes (measured 2026-11) | accepted, prints `S` (measured 2026-11) | whole suite passed under `LAB_SHELL=/bin/sh` (measured 2026-11) |
| Current bash (5.3.15 as `sh` on macOS, 5.2.37 on Debian 13) | lab test passes (measured 2026-11); Debian bash 5.2.37 prints `S` (measured in the shell matrix) | accepted (measured 2026-11, both versions) | whole suite passed on macOS (measured 2026-11); `$!`, `kill -STOP`/`-CONT`, `trap ... EXIT`, `mktemp -d` work on Debian (measured in the shell matrix) |
| zsh native (5.9.2 macOS, 5.9 Debian) | prints `S` (measured 2026-11, both) | accepted (measured 2026-11, both) | `named`, `stopped`, `zombie` modes ran and printed the expected values (measured 2026-11) |
| zsh `--emulate sh` | prints `S` (zsh 5.9, Debian, measured in the shell matrix) | accepted (measured in the shell matrix) | `$!`, `kill -STOP`/`-CONT`, `trap ... EXIT`, `mktemp -d` work (measured in the shell matrix) |
| dash | prints `S` (measured 2026-11, macOS and Debian dash 0.5.12) | accepted (measured 2026-11, macOS and Debian) | `named` and `stopped` modes ran and printed the expected values (measured 2026-11); every `psdemo.sh` mode ran under Debian `sh` (dash) in the shell matrix |
| ksh93 | prints `S` under macOS ksh93u+ 2012-08-01 and Debian ksh93u+m 1.0.10 (measured 2026-11) | rejected by both: `syntax error at line 1: ')' unexpected` (measured 2026-11), which is why the lab quotes the pattern | `named` and `stopped` modes ran under ksh93u+ 2012 and printed the expected values, and ksh93 prints a `Stopped (SIGSTOP)` job line on stderr (measured 2026-11); the job primitives work under ksh93u+m 1.0.10 (measured in the shell matrix) |
| mksh, yash, posh, BusyBox ash | prints `S` under mksh R59 2025/04/26 and posh 0.14.1 (Debian), mksh R59 2020/10/31, yash 2.58.1 and BusyBox ash 1.37.0 (Alpine) (measured in the shell matrix) | accepted by all five (measured in the shell matrix) | `$!`, `kill -STOP`/`-CONT`, `trap ... EXIT`, `mktemp -d` work in all five, and every `psdemo.sh` mode ran under Alpine `sh` (BusyBox ash) (measured in the shell matrix); the matrix confirmed earlier that `sh -c 'a; b'` forks the last command in dash, mksh, posh and bash 4.4 or older but execs it in bash 5.1+, zsh, ksh93, yash and BusyBox ash, so `$!` names `sh` or the last command accordingly (measured in the shell matrix) |

Two further shell facts from the matrix change what `ps` shows, and the lab sidesteps both: ksh93's `sleep` is a builtin that runs inside a forked ksh, so its process name never becomes `sleep` (the lab starts `/bin/sleep`), and a `kill` that lands between `fork` and the child's `exec` can be swallowed by mksh (the lab uses `SIGSTOP` and `SIGKILL`, which cannot be caught, and waits for the `exec` to show before sending them).

`ps` itself, by implementation:

| Facet | POSIX.1-2024 | procps-ng (Linux) | BusyBox (Alpine) | macOS (BSD) |
|---|---|---|---|---|
| Select every process | `-A`, `-e` (the utility is XSI; `-e` is also inside the option markers) | `-A`, `-e`; BSD `ax` | `-A` and `-e` accepted and ignored by `getopt32`; `ps_main` prints every process `procps_scan()` returns, with no selection (`procps/ps.c`) | `-A`, `-e` |
| Select one PID | `-p proclist` | `-p`, `--pid`, `-q`; exit 1 if the PID is gone (lab asserts it; procps-ng 4.0.4 measured in the shell matrix, `show_one_proc` in source) | no `-p`; the lab asserts `ps -p $$` fails, and BusyBox 1.37.0 exits 1 (measured in the shell matrix) | `-p`; exit 1 for a gone PID (measured) |
| `-o` keyword for state | none | `s`, `state` (one letter), `stat` (letter and modifiers) | `stat` only; `-o state` is rejected with "bad -o argument" (measured in the shell matrix) | `state` and `stat` are one column holding the full string |
| First-letter states | not specified | `R S D T t X Z P I` | the kernel's letters, same as procps-ng | `I R S T U Z` |
| Meaning of `I` | not specified | idle kernel thread (since Linux 4.14) | the kernel's `I` | asleep more than about 20 s |
| `comm` | "the name of the command being executed (argv[0] value)" | 15-byte basename of the executed file; a script's name; for zombies `sleep <defunct>` from procps-ng 4.0.5, plain `sleep` with `args` `[sleep] <defunct>` in 4.0.4 (lab asserts both forms; 4.0.4 measured in the shell matrix) | `comm` 16 columns wide, from `stat`; a zombie keeps `comm` `sleep` and `args` `[sleep]` (measured in the shell matrix) | the full executable path, for a script the interpreter (`/bin/sh`), `<defunct>` for zombies (lab asserts both) |
| `args` after the process rewrites `argv` | unspecified | shows the new text, `comm` unchanged (lab asserts it; measured in the shell matrix) | `{ps_probe} RENAMED-TITLE`: `read_cmdline()` prefixes `{comm}` when the basename of `argv[0]` differs, `comm` unchanged (lab asserts it; measured in the shell matrix) | `comm` and `args` both change, `ucomm` does not (lab asserts it) |
| Header suppression | all headers empty means no header | `-o pid=`, `--no-headers` (`-o pid=` prints no header, measured in the shell matrix) | `-o col=HEADER` parsed; `-o pid=` prints no header line (BusyBox 1.37.0, measured in the shell matrix) | `-o pid=` |
| Unknown `-o` keyword | exit greater than 0 | non-zero (lab asserts it; exit 1 measured in the shell matrix) | non-zero, lists the supported keywords (lab asserts it; exit 1 measured in the shell matrix) | non-zero, lists the valid keywords (measured) |
| Threads | not specified | `-L`, `-T`, `H`, `m`; `lwp`, `nlwp` | `-T` if built with `FEATURE_SHOW_THREADS` | `-M` per-thread lines |
| uutils `ps` (Rust, `uutils/procps`; read from source, not run, as of 2026-11) | n/a | n/a: a separate reimplementation, not procps-ng | `-A`, `-e`, `-p`, `-o` and `--no-headers` are parsed (`src/uu/ps/src/ps.rs`); `stat`, `state` and `s` map to the headers `STAT` and `S`, but `collect_pickers` in `src/uu/ps/src/picker.rs` has no arm for them and prints `-`, so it cannot report the process state; `pid`, `ppid`, `comm` and `args` are implemented | n/a |

macOS and Linux behavior that the lab proves is marked above; the Linux arms (procps-ng and BusyBox) are encoded in `ps_states.bats`, and every `psdemo.sh` mode was run once in the shell matrix images, Debian 13 with procps-ng 4.0.4 and Alpine with BusyBox 1.37.0 (as of 2026-11), whose output matched the arms after two corrections: the procps-ng zombie `comm` and the BusyBox `{comm}` prefix on `args`.

## Worked example

The lab is [lab](../labs/20-ps-and-process-states/): `psdemo.sh` induces one state, waits (bounded) until `ps` shows it, and prints what `ps` says; `ps_probe.c` rewrites its own `argv` or `vfork`s; `ps_states.bats` asserts each state, each implementation's `comm` convention, the `/proc/PID/stat` parse, and the shell-side expansion.
Run it with `bats labs/20-ps-and-process-states/ps_states.bats`, or under another shell with `LAB_SHELL=dash`.

Simplified excerpt of `psdemo.sh` (the real file adds the other modes, bounds, and cleanup):

```sh
# ps_col PID COLUMN: one column of one process, even when the value has blanks.
# -A, -o and pid are the portable subset; BusyBox ps has no -p, so select with awk.
ps_col() {
  ps -A -o "pid,$2" | awk -v p="$1" '$1 == p { $1 = ""; sub(/^ +/, ""); sub(/ +$/, ""); print }'
}

# A zombie: the inner shell backgrounds a child, prints its PID, then execs sleep, which never waits.
sh -c '/bin/sleep 0 & echo $!; exec /bin/sleep 30' >"$tmp/zpid" &

# The state after the LAST ") ": the name field may contain ") ".
IFS= read -r line <"/proc/$pid/stat"
rest=${line##*") "}
printf 'proc_state=%s\n' "${rest%% *}"
```

Captured on macOS 27.3 (Apple silicon, `sh` = bash 5.3.15; `stat=SN` because this session runs at a positive nice value, which is why the tests compare only the first letter):

```
--- sleeping          --- stopped          --- zombie
mode=sleeping         mode=stopped         mode=zombie
state=S               state=T              state=Z
stat=SN               stat=TN              stat=ZN
comm=/bin/sleep       comm=/bin/sleep      comm=<defunct>

--- named 'a) R 9 (b'          --- title (argv rewritten by ps_probe)
ps_state=S                     ps_comm=RENAMED-TITLE
ps_comm=/bin/sh                ps_args=RENAMED-TITLE
proc_state=n/a                 proc_comm=n/a

--- vfork
parent_stat=SN

bats ps_states.bats: 14 tests, all ok under LAB_SHELL=/bin/sh (bash 3.2.57);
under the default sh (bash 5.3.15) the first 13 passed in one run and the 14th, the expansion test, passed alone
```

Captured on Linux by one run of every mode in the shell matrix images (Debian 13 with procps-ng 4.0.4 under dash, and Alpine with BusyBox 1.37.0 under BusyBox ash, as of 2026-11): `state=S`, `state=T`, `state=Z` with `comm=sleep` on both, `args=[sleep] <defunct>` on procps-ng 4.0.4 and `args=[sleep]` on BusyBox (procps-ng 4.0.5 and later print `comm=sleep <defunct>`, per its NEWS); for the script named `a) R 9 (b` the lines `ps_state=S`, `ps_comm=a) R 9 (b`, `proc_state=S`, `naive_state=R`, and `proc_comm=a) R 9 (b` on both; for the script `a_really_long_script_name_x` both `proc_comm` and `ps_comm` equal `a_really_long_s`; for `title` the lines `ps_comm=ps_probe`, `proc_comm=ps_probe`, and `ps_args=RENAMED-TITLE` on procps-ng but `ps_args={ps_probe} RENAMED-TITLE` on BusyBox; and for `vfork` `parent_stat=D` on both.
The `naive_state=R` line is the point of the second test: field 3 by blanks is the `R` inside the name, and the real state is the `S` after the last `) `.

## Pitfalls

> [!warning] ps -aux is not ps aux
> Trigger: typing `ps -aux` from muscle memory.
> Symptom: procps-ng treats it as the Unix options `-a -u x`, lists processes with a terminal plus those of a user named `x`, and prints an error or the wrong set unless there is no such user, in which case it falls back to BSD `aux` (ps(1) NOTES).
> Fix: use `ps aux` (BSD) or `ps -ef` / `ps -eo ...` (Unix), and in scripts always use the dashed POSIX forms `-A -o`.

> [!warning] Splitting /proc/PID/stat on blanks
> Trigger: `awk '{ print $3 }' /proc/$pid/stat`, or `cut`, or `read a b c` on the line.
> Symptom: a process whose name contains spaces or parentheses, such as one called `a) R 9 (b`, reports the wrong state; the lab prints `naive_state=R` for a task that is really `S`.
> Fix: cut after the last `) ` (`${line##*") "}`), as procps-ng does with `strrchr(S, ')')` and the comment "being careful not to trip over processes with names like ':-) 1 2 3 4 5 6'" (procps-ng `library/readproc.c`, `stat2proc`); better, read `/proc/PID/status` or let `ps -o` do it.

> [!warning] Comparing the whole STAT string
> Trigger: `[ "$(ps -o stat= -p "$pid")" = S ]`.
> Symptom: the test is false for `S+`, `Ss`, `Sl`, and `SN`; the lab's niced harness reports `SN` for a plain sleeper.
> Fix: take the first character: `s=$(ps ...); case $s in S*) ... ;; esac`, or `${s%"${s#?}"}`.

> [!warning] The letter I is two different things
> Trigger: a portable script or dashboard that treats `I` as "idle, fine".
> Symptom: on Linux `I` is a kernel idle thread (a `TASK_IDLE` kernel worker); on macOS and FreeBSD any user process asleep for more than about 20 seconds is `I`, so a healthy daemon flips from `S` to `I` and back and an alert keyed on `S` fires.
> Fix: treat `S` and `I` together as "sleeping" on BSD systems, and never use the first letter alone to infer health.

> [!warning] A D-state process that cannot be killed
> Trigger: a hung NFS server, a failing disk, or a driver that never returns; also any code path using `TASK_UNINTERRUPTIBLE`, of which Gregg counted nearly 400 in Linux 4.12.
> Symptom: `kill -9` does nothing, `ps` shows `D`, and the load average climbs although the CPUs are idle, because Linux counts `D` tasks in the load average (Brendan Gregg, "Linux Load Averages: Solving the Mystery").
> Fix: find the wait with `ps -o pid,stat,wchan:32,comm`, read `/proc/PID/stack` as root, repair or unmount the resource, and remember that a `TASK_KILLABLE` wait (`vfork`, many filesystem paths) does react to fatal signals while a plain uninterruptible one does not; see [[strace-for-Incidents]] and [[lsof]] for what the process holds.

> [!warning] ps hangs while reading cmdline
> Trigger: a process whose argument memory is a FUSE-backed `mmap`, or any wedged `/proc/PID/cmdline` or `environ` read.
> Symptom: `ps`, `w`, and every program that reads `/proc/PID/cmdline` block indefinitely or for a time the attacker controls (CVE-2018-1120, Linux before 4.17, NVD).
> Fix: in an incident, request only columns that come from `stat` (`pid,ppid,stat,comm`), avoid `args`, `-f`, and `e`, and wrap the call in `timeout`.

> [!warning] ps | grep matches itself, and substrings
> Trigger: `ps -ef | grep myd | awk '{ print $2 }'`.
> Symptom: the `grep myd` process matches itself, `mydb` and `mydaemon` match, and zero or many PIDs reach `kill`.
> Fix: `ps -A -o pid= -o comm=` with an exact `awk` comparison (remembering the 15-byte `comm` on Linux), `pgrep -x`, a pidfile with a lock ([[Locking-and-Stale-Locks]]), or the service manager.

> [!warning] Acting on a stale PID
> Trigger: `kill "$(ps ... )"` or any use of a PID that was read earlier.
> Symptom: the process exited and the kernel reused the PID, so the signal lands on an unrelated process; POSIX says the snapshot "might not be accurate by the time it is displayed", and `$!` is only remembered by the shell until the process "terminates and the application waits" (POSIX.1-2024 XCU `ps`, XCU 2.9.3.1).
> Fix: pair the PID with its start time (field 22 of `/proc/PID/stat`, or `-o lstart`), verify before signalling, or signal through a parent that has not yet reaped the child.

> [!warning] Reading %CPU as current load
> Trigger: sorting by `-o pcpu` during an incident.
> Symptom: a runaway process that started an hour ago after days of idling ranks below a steady background job, because `%CPU` is `cputime / elapsed` over the whole lifetime (ps(1) NOTES).
> Fix: sample twice and subtract, or use [[top-and-Load-Average]] or `pidstat`.

> [!warning] Parsing columns that contain blanks
> Trigger: `ps -eo pid,comm,stat | awk '{ print $3 }'`.
> Symptom: a `comm` with a space (a Java thread called `GC Thread#0`, a macOS path with a space) shifts every later field; POSIX allows blanks only in `comm` and `args`.
> Fix: put `comm` and `args` last and take "the rest of the line", as `ps_col` does, or use `-o pid=`, `-o stat=` one column per call.

> [!warning] Truncated or unlimited output width
> Trigger: `ps -ef | grep -- --long-flag` where the match is past the terminal width.
> Symptom: when `ps` cannot determine the width, as when output is piped, "the output width is undefined (it may be 80, unlimited, determined by the TERM variable, and so on)" (ps(1)), so the flag you grep for may be cut off.
> Fix: use `ps -ww` on procps-ng (`w` twice means unlimited; BusyBox spells it as the argument `w` in builds without `CONFIG_DESKTOP`) or set `COLUMNS`; POSIX.1-2024 `-w` only promises at least 132 columns; and keep lines under `{LINE_MAX}` if a downstream utility needs a text file (POSIX.1-2024 XCU `ps`, APPLICATION USAGE).

## Security and robustness

- Treat `ps` output as untrusted data: a process controls its own `args` and `comm`, and procps-ng defends the terminal by replacing non-printable bytes with `?` in `escape_str_utf8()` (`src/ps/output.c`), but raw `/proc/PID/stat` and `cmdline` reads have no such protection, so a name with a newline or an escape sequence can corrupt a script or a terminal; see [[Terminal-Escape-Injection]].
- Command lines and, with `e` or `-E`, environments are visible to every user by default: `/proc` is mounted with `hidepid=0` unless the administrator chose `hidepid=1` (hide other users' `/proc/PID` contents) or `hidepid=2` (hide the directories as well; the option and `gid=` both exist since Linux 3.3), and a `gid=` option exempts one group (proc(5)); never pass secrets in `argv` ([[Secrets-in-argv-env-and-History]]).
- `ps` can be fooled and blinded: a process can hide from procps-ng by racing the `/proc` scan, because the kernel returns PID entries in ascending order and a process "can use inotify events to determine when the process list is being scanned, and fork/exec to obtain a lower PID" (CVE-2018-1121, procps-ng up to 3.3.15, NVD), and a buffer overflow in `ps` through an mmap buffer crashed it in procps-ng before 3.3.15 (CVE-2018-1123, NVD); on a host you suspect is compromised, `ps` is evidence, not proof, and `/proc` and the process table need independent views.
- `ps` has side effects only through the data it requests: opening `cmdline` or `environ` can block (CVE-2018-1120), so incident tooling requests the minimum columns and wraps `ps` in `timeout`, and a monitoring daemon should read `/proc` itself rather than fork `ps` once a second.
- macOS `ps` is setuid root while procps-ng is unprivileged, so a memory-safety bug in the macOS binary is a potential privilege escalation and the same bug in procps-ng runs as the invoking user; keep both packages current.
- Idempotence: `ps` is read-only, so a runbook may run it freely, but a runbook that signals what it found must re-verify identity (PID plus start time, or a pidfile lock) between the read and the `kill`; see [[Runbooks-as-Tested-Scripts]].

## The principal's view

`ps` is the first tool in an incident and the worst foundation for automation, and the decision is where to draw that line.
Use it interactively and in runbooks for one question: what is the state, parent, name, and wait channel of these specific processes right now.
For that, a short fixed column list is enough, and on Linux procps-ng the useful forms (syntax from ps(1) examples, not run in this lab) are:

```sh
ps -eo pid,ppid,stat,wchan:32,comm | awk 'NR == 1 || $3 ~ /^D/'    # who is in uninterruptible sleep, and where
ps -eo pid,ppid,stat,comm | awk '$3 ~ /^Z/'                          # zombies and their parents
ps -Lo pid,tid,stat,comm -p 4242                                     # per-thread states of one process (no -e: selections are ORed)
ps -C nginx -o pid= -o lstart=                                       # PIDs with start times, for an identity check
```

The trade-off is portability against fidelity: POSIX `-A -o pid,ppid,comm,etime,args` runs everywhere but has no state, while `stat`, `wchan`, `lwp`, and `lstart` are extensions with per-implementation meanings, so a script that needs them carries a `uname`-keyed branch or reads `/proc` directly on Linux and sticks to `ps -o state` on macOS.
Do not build liveness, identity, or supervision on `ps`: a pidfile guarded by a lock, `kill -0` plus a start time, `wait` for your own children, a cgroup or service manager, and on current Linux a pidfd are all race-resistant where `ps | grep` is not.
Do not use it for rates (`%CPU` is a lifetime ratio), for explanations (a `D` needs `/proc/PID/stack`, `strace`, or `offcputime --state 2`, which Gregg added for exactly this), or for high-frequency monitoring (each call forks a process and reads one `/proc` file set per PID; read `/proc` from the monitoring process).
When the question is "why is the load high", move on to [[top-and-Load-Average]], [[vmstat-iostat-and-mpstat]], and [[perf-from-the-Shell]]; when it is "what is this process doing", move to [[strace-for-Incidents]] and [[lsof]]; on macOS use [[macOS-Diagnostics]].

## Interview questions

> [!question] L5: What do the `STAT` letters `R`, `S`, `D`, `T`, and `Z` mean, and which can `kill -9` end?
>
> > [!success]- Answer
> > `R` is running or runnable, `S` is an interruptible sleep, `D` is an uninterruptible sleep, `T` is stopped by a job-control signal, and `Z` is a zombie.
> > `kill -9` ends an `R`, `S`, or `T` process (a stopped process dies on `SIGKILL`), cannot end a `Z` because it has no execution context left, and works on a `D` only if the wait is `TASK_KILLABLE`.
> > A zombie goes away when its parent calls `wait` or exits, so the fix is the parent.
> >
> > Follow-up: Why does a `vfork` parent show `D` on Linux and `S` on macOS?

> [!question] L5: What do the extra characters in `Ss+`, `Sl`, and `R<` mean?
>
> > [!success]- Answer
> > The first character is the kernel state and the rest are modifiers that `ps` computes.
> > `s` is a session leader, `+` is the foreground process group of its terminal, `l` is multi-threaded, `<` is a negative nice value, `N` a positive one, and `L` locked memory.
> > A script that compares the whole string to `S` is wrong for `S+` and `Ss`.
> >
> > Follow-up: Which modifier would you check to know whether a process is in the terminal's foreground group?

> [!question] L5: Why does `ps -aux` behave differently from `ps aux`?
>
> > [!success]- Answer
> > With the dash it is Unix syntax, meaning `-a`, `-u`, and a user named `x`.
> > procps-ng warns about it and falls back to BSD `aux` only if no user `x` exists.
> > Scripts should use POSIX forms such as `ps -A -o pid,ppid,comm`.
> >
> > Follow-up: What does a BSD option without a dash change about default process selection?

> [!question] L6: Predict the output.
>
> ```sh
> line='123 (a) R 9 (b) S 1 2 3'
> rest=${line##*") "}
> printf '%s %s\n' "${rest%% *}" "$(echo "$line" | awk '{ print $3 }')"
> ```
>
> > [!success]- Answer
> > It prints `S R`.
> > `${line##*") "}` removes the largest prefix ending in `) `, leaving `S 1 2 3`, whose first word is `S`.
> > `awk` splits on blanks, so field 3 is the `R` inside the process name `a) R 9 (b`.
> > The lab asserts exactly this line in every shell, and the quoted expansion found `S` in every shell of the matrix, while the unquoted `${line##*) }` is a syntax error in both ksh93u+ 2012 and ksh93u+m 1.0.10.
> >
> > Follow-up: Why must the pattern be written `") "` rather than `) ` in ksh93u+ 2012?

> [!question] L6: Debug this script.
>
> ```sh
> #!/bin/sh
> pid=$(ps -ef | grep myd | awk '{ print $2 }')
> kill $pid
> ```
>
> > [!success]- Answer
> > The `grep myd` process matches itself, `mydb` and `mydaemon` match as substrings, and zero or several PIDs reach `kill` unquoted.
> > `ps -ef` output is racy, the PID may have been reused by the time `kill` runs, and `comm` is only 15 bytes on Linux.
> > Use an exact comparison on `ps -A -o pid= -o comm=`, or better a pidfile with a lock and a start-time check, or the service manager.
> >
> > Follow-up: How do you make this safe when the process name is longer than 15 bytes?

> [!question] L6: Why does `ps -o comm` show `sleep` on Linux but `/bin/sleep` on macOS, and what does it show for a script?
>
> > [!success]- Answer
> > On Linux `comm` is the task name, set at `execve` to the basename of the executed file and cut to 15 bytes, and for a `#!` script it is the script's name.
> > macOS reports the executable path as passed to `exec` as `comm`, the accounting name as `ucomm`, and for a script the interpreter path `/bin/sh`.
> > A process that rewrites its `argv` changes `args` on both and `comm` only on macOS, which the lab asserts.
> >
> > Follow-up: Which of the two can a process change without an `exec`, and how?

> [!question] L7: With a load average of 40 and CPUs 90 percent idle, how do you use `ps` to find out why?
>
> > [!success]- Answer
> > Linux counts tasks in `D` in the load average, so list them: `ps -eo pid,ppid,stat,wchan:32,comm` filtered to `D`.
> > Group by `wchan` to see whether they wait on one resource such as NFS or a block device, then as root read `/proc/PID/stack`, which requires `CAP_SYS_ADMIN`.
> > Confirm with `offcputime --state 2` or `strace`, and check whether the waits are killable.
> > Fix or detach the resource rather than the processes.
> >
> > Follow-up: Why does a plain `ps` possibly hang on such a host, and how do you protect yourself?

> [!question] L7: Design an identity check so a script never signals the wrong process after a PID reuse.
>
> > [!success]- Answer
> > Record the PID together with the process start time, field 22 of `/proc/PID/stat` in clock ticks since boot on Linux or `ps -o lstart=` where the keyword exists.
> > Before signalling, re-read both and compare; a mismatch means a different process.
> > Better, avoid the problem: hold the child as your own with `wait`, use a pidfile with a lock, signal through a service manager or cgroup, or on current Linux a pidfd.
> > The check still has a window between the read and the `kill`, which is why ownership beats observation.
> >
> > Follow-up: Inside a container, which `/proc/PID/status` field tells you the PID the host sees?

> [!question] L7: A monitoring script that runs `ps` every second shows rare wrong or missing processes; what are the failure modes?
>
> > [!success]- Answer
> > `ps` reads each `/proc/PID` at a different instant, so a process can exit, fork, or change state between the enumeration and the read, and a short-lived process can be missed entirely.
> > A process can hide from the scan by racing the ascending PID order (CVE-2018-1121), and a wedged `cmdline` read can stall the whole `ps` (CVE-2018-1120).
> > Parsing blanks in `comm` and `args`, the 15-byte `comm`, and `%CPU` as a lifetime ratio add wrong answers rather than missing ones.
> > Read `/proc` from the monitor, request only `stat`-derived fields, and sample twice for rates.
> >
> > Follow-up: What would you use instead to count short-lived processes?

## Related

Prerequisites: [[Sixty-Second-Linux-Analysis]]

Next: [[top-and-Load-Average]]

See also: [[System-Inspection-and-Syscall-Tracing-From-the-Shell]], [[Zombies-and-Orphans]], [[The-proc-Filesystem]], [[Sessions-Process-Groups-and-Controlling-Terminals]], [[Job-Control-Signals]], [[Posix-Spawn-and-Vfork]], [[Program-Startup-argv-envp-and-ARG_MAX]], [[Exit-Status-and-Wait-Status]], [[Resource-Limits-and-ulimit]], [[Secrets-in-argv-env-and-History]], [[Terminal-Escape-Injection]], [[Locking-and-Stale-Locks]], [[Runbooks-as-Tested-Scripts]], [[strace-for-Incidents]], [[lsof]], [[vmstat-iostat-and-mpstat]], [[perf-from-the-Shell]], [[macOS-Diagnostics]]

Across the vault: [[Off-CPU-Analysis-Thread-States-and-Causal-Profiling]].

## Further reading

- POSIX.1-2024 XCU `ps` (https://pubs.opengroup.org/onlinepubs/9799919799/utilities/ps.html): the portable option and `-o` keyword set, and the statement that the snapshot is "only true for an instant".
- POSIX.1-2024 XCU 2.6.2 and 2.9.3.1 (https://pubs.opengroup.org/onlinepubs/9799919799/utilities/V3_chap02.html): `${parameter##word}` and the lifetime of the PID that `$!` names.
- ps(1), procps-ng (https://man7.org/linux/man-pages/man1/ps.1.html): the Linux state codes, the BSD-versus-Unix option rules, and the admission that `%CPU` is a lifetime average.
- proc_pid_stat(5) and proc_pid_status(5) (https://man7.org/linux/man-pages/man5/proc_pid_stat.5.html): every field of `/proc/PID/stat`, with the version in which each state letter appeared.
- proc(5) (https://man7.org/linux/man-pages/man5/proc.5.html): the `hidepid` and `gid` mount options that decide who can see other users' processes.
- Linux `fs/proc/array.c` (https://git.kernel.org/pub/scm/linux/kernel/git/torvalds/linux.git/plain/fs/proc/array.c): `task_state_array`, `do_task_stat`, and the unescaped name field.
- Linux `include/linux/sched.h` (https://git.kernel.org/pub/scm/linux/kernel/git/torvalds/linux.git/plain/include/linux/sched.h): the `TASK_*` bits and `__task_state_index`, the whole state computation in about thirty lines.
- Linux `kernel/fork.c`, `kernel/exit.c`, `fs/exec.c`, `fs/proc/base.c`: `wait_for_vfork_done`, `exit_notify`, `begin_new_exec`, and `proc_pid_wchan` and `proc_pid_stack`.
- procps-ng `src/ps/output.c` and `library/readproc.c` (https://gitlab.com/procps-ng/procps/-/raw/master/src/ps/output.c): `pr_stat`, `pr_cmd_or_cmdline`, `show_one_proc`, and `stat2proc`, the reference for how a production `ps` parses and prints.
- BusyBox `procps/ps.c` and `libbb/procps.c` (https://raw.githubusercontent.com/mirror/busybox/master/procps/ps.c): the smallest real `ps`, and the source of the "no `-p`" fact.
- FreeBSD ps(1) (https://man.freebsd.org/cgi/man.cgi?query=ps&sektion=1&format=html): the BSD state letters and modifiers that macOS inherits and extends.
- NVD CVE-2018-1120, CVE-2018-1121, and CVE-2018-1123 (https://nvd.nist.gov/vuln/detail/CVE-2018-1121): the three procps-ng and kernel flaws that make `ps` blockable, hideable from, and crashable.
- Brendan Gregg, "Linux Load Averages: Solving the Mystery" (https://www.brendangregg.com/blog/2017-08-08/linux-load-averages.html): why `D` tasks raise the load average and how `offcputime --state 2` finds them.
