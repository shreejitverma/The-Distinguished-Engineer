---
type: concept
track: [sde, distinguished]
level:
status: solid
last_reviewed:
sources:
  - "https://pubs.opengroup.org/onlinepubs/9799919799/utilities/wait.html"
  - "https://pubs.opengroup.org/onlinepubs/9799919799/utilities/nohup.html"
  - "https://pubs.opengroup.org/onlinepubs/9799919799/utilities/V3_chap02.html"
  - "https://pubs.opengroup.org/onlinepubs/9799919799/basedefs/V1_chap03.html"
  - "https://pubs.opengroup.org/onlinepubs/9799919799/basedefs/limits.h.html"
  - "https://mirrors.kernel.org/gnu/bash/bash-5.3.tar.gz"
  - "https://sources.debian.org/data/main/d/dash/0.5.12-12/src/jobs.c"
  - "https://raw.githubusercontent.com/zsh-users/zsh/zsh-5.9/Src/jobs.c"
  - "https://raw.githubusercontent.com/zsh-users/zsh/zsh-5.9/Src/exec.c"
  - "https://busybox.net/downloads/busybox-1.37.0.tar.bz2"
  - "https://raw.githubusercontent.com/ksh93/ksh/v1.0.10/src/cmd/ksh93/sh/jobs.c"
  - "https://raw.githubusercontent.com/ksh93/ksh/v1.0.10/src/cmd/ksh93/sh/subshell.c"
  - "https://raw.githubusercontent.com/ksh93/ksh/v1.0.10/src/cmd/ksh93/sh/xec.c"
  - "https://github.com/ksh93/ksh/issues/124"
  - "https://github.com/ksh93/ksh/commit/7caa4f43fe12f6fdcceaee082295b5315e531ac4"
  - "https://sources.debian.org/data/main/p/posh/0.14.1/jobs.c"
  - "https://raw.githubusercontent.com/magicant/yash/2.58.1/job.c"
  - "https://bugs.debian.org/992885"
  - "https://sources.debian.org/data/main/m/mksh/59c-43/jobs.c"
  - "https://sources.debian.org/data/main/m/mksh/59c-43/funcs.c"
  - "https://sources.debian.org/data/main/m/mksh/59c-9/exec.c"
  - "https://sources.debian.org/data/main/m/mksh/59c-43/debian/changelog"
  - "https://man7.org/linux/man-pages/man2/wait.2.html"
  - "https://man7.org/linux/man-pages/man2/pidfd_open.2.html"
  - "https://docs.kernel.org/admin-guide/sysctl/kernel.html"
  - "https://docs.docker.com/engine/containers/multi-service_container/"
---

# Background Jobs and wait

> [!summary] Claim
> Start each worker with `&`, save `pid=$!` in the launching shell at once, and collect each worker exactly once with `wait "$pid"` in that same shell, because every other way of collecting status (bare `wait`, job specs, a subshell, a second `wait`) is either undefined by POSIX or measurably different between shells.

## TL;DR

- Mechanism: `cmd &` forks a subshell for the whole AND-OR list, sets `$!` to its process ID, and returns status 0 at once; `wait` is a builtin that blocks in `waitpid(2)` (or consumes a status the shell already reaped on `SIGCHLD`) for processes in the shell's private list of known PIDs.
- Rule: `pid=$!` on the line after `&`, then `if wait "$pid"; then rc=0; else rc=$?; fi` once per worker, in the shell that forked it.
- Trap: nothing about a failed worker is visible until `wait` runs, bare `wait` always returns 0 and discards statuses in some shells, and a worker started inside `$(...)` holds the capture pipe open and hangs the substitution.
- Portability fact: after a bare `wait`, a later `wait "$pid"` returns the real status in dash, BusyBox ash, ksh93 and zsh, returns 127 in bash and yash, and returns 127 only for jobs that were still running in mksh and posh.
- When not to use it: unbounded fan-out, completion-order fail-fast, per-task deadlines, or killing a whole process tree; use [[Bounded-Job-Pools]], `xargs -P`, a supervisor with `pidfd_open(2)`, or a service manager.

## Mental model

```mermaid
flowchart TD
  L["Parent shell runs: worker with ampersand<br/>fork, set dollar-bang to child PID, status 0"]
  C["Child subshell sets up<br/>stdin from /dev/null, SIGINT and SIGQUIT ignored<br/>then runs the list or execve"]
  Z["Child exits or is killed<br/>kernel keeps a zombie and sends SIGCHLD"]
  R["Shell reaps with waitpid<br/>stores status in its job table or PID cache"]
  W["Script runs: wait PID<br/>blocks on a live child or reads the cached status"]
  T["Trapped signal reaches the shell<br/>wait returns early with status over 128<br/>child keeps running"]
  L --> C
  C --> Z
  Z --> R
  L --> W
  R --> W
  W -.-> T
```

The parent forks the child and moves on immediately, so the only things it learns synchronously are the PID and a status of 0.
The child configures its own environment (standard input, `SIGINT` and `SIGQUIT`) before it runs the list or calls `execve(2)`.
When the child dies the kernel keeps a zombie holding the PID and wait status, and signals the parent with `SIGCHLD`.
The shell may reap that zombie at any later point, even while it runs other commands, and moves the decoded status into userspace bookkeeping; a later `wait "$pid"` then returns that cached value.
If a trapped signal reaches the shell while it sits in `wait`, `wait` returns early and the trap runs, but the child is untouched.

## How it works

### The asynchronous list: `&`

POSIX defines `&` as terminating an entire AND-OR list: the shell executes the list asynchronously in a subshell environment and does not wait for it, even at end of script (POSIX.1-2024 XCU 2.9.3.1).
Because `&&` and `||` bind tighter than `;` and `&`, `prep && work &` backgrounds the whole `prep && work` chain, while `prep; work &` runs `prep` in the foreground and backgrounds only `work`.
Writing `{ prep && work; } &` makes the same thing explicit, and the lab shows a brace group behaves like a simple command for stdin and signals.
The exit status of an asynchronous list in the parent is always zero (XCU 2.9.3.1), so a command that does not exist (127 in the child) or fails a millisecond later never trips `set -e` in the parent; the failure exists only if a later `wait` collects it.

`$!` expands to the decimal process ID associated with the most recent asynchronous AND-OR list started from the current shell execution environment (XCU 2.5.2).
POSIX does not say which process of a pipeline that is.
The lab asserts that for `a | b &` every shell family reports the PID of the last stage, so `wait "$!"` returns the status of `b` and hides a failure of `a` (lab `wait_probe.sh pipeline`: stage 1 exits 3, stage 2 exits 4, `wait` returns 4).
For `{ a; b; } &` the PID is the subshell that sequences the group, not a PID for `a` or `b`.

With job control disabled, which is the default in a script, an asynchronous list "may become a non-job-control background job" with a job number, or "a background command but not a background job" (XCU 2.9.3.1).
With job control enabled (`set -m`), the list becomes a job-control background job and the shell makes the child a process group leader (XCU 2.11); that is what gives it a separate group so a terminal `Ctrl-C` does not reach it.
A script run without a controlling terminal cannot turn job control on: in the shell matrix `set -m` printed "can't access tty; job control turned off" in dash and BusyBox ash, "can't change option: -m" in zsh, "unknown option" in posh, and yash disabled it after failing to open `/dev/tty`.
Treat `set -m` in scripts as a terminal feature, not a concurrency feature.

### What the child inherits

If, and only if, job control is disabled, the child's standard input starts as an open file description that behaves as if `/dev/null` had been opened read-only, and an explicit redirection on the list overrides it (XCU 2.9.3.1).
The reason is that a background command must not race the foreground script for bytes of its input.
Also with job control disabled, commands in an asynchronous list inherit a signal action of ignored for `SIGINT` and `SIGQUIT` (XCU 2.12), so a terminal `Ctrl-C` aimed at the foreground group does not kill background workers that share it; `SIGTERM` stays at whatever the shell started with, normally the default.
Signals set to ignore survive `execve(2)`, while a handler installed by `trap` is reset to the default in the new image, which is why an exec'd child can report `int=ignored quit=ignored term=default` (XCU 2.13, utility environment).
Every other open descriptor is inherited too, which is the source of most background-job hangs (see the pitfalls and the next section).

Two shells depart from the stdin rule, and two from the signal rule; all four are asserted by the lab, per family:

- zsh 5.9: `entersubsh()` in `Src/exec.c` closes fd 0 and opens `/dev/null` only inside `if (isatty(0))`, so when the script's stdin is a file or pipe an asynchronous command, group, or first pipeline stage keeps it.
- bash 3.2 and 5.3: a simple command and a brace group get `/dev/null`, but the first stage of an ungrouped asynchronous pipeline (`a | b &`) keeps the script's stdin; `{ a | b; } &` or `a </dev/null | b &` avoids it (both workarounds checked by hand under macOS `/bin/bash` 3.2.57 and bash 5.3.20, 2026-11-29: stage 1 saw a character device instead of the regular file).
- posh 0.14.1: an exec'd asynchronous child starts with `SIGINT` and `SIGQUIT` at their default action.
- mksh R59: Alpine's build (R59 2020/10/31) leaves them at default, while Debian's R59 2025/04/26 ignores them as POSIX requires.
  The Debian source (59c-43 `exchild()` in `jobs.c`) sets `SIGINT` and `SIGQUIT` to ignored in an asynchronous child when job control is off, which matches the Debian result; the older Alpine source was not read, so the cause of its default action is not traced.
  The two images also split on a different case, Debian bug 992885, "buggy ignored trap handling on subshell with only one command": after `trap "" INT`, `(cmd)` still ignores `SIGINT` on Debian and not on Alpine (measured in the shell matrix on 2026-11-29).
  The Debian changelog for 59c-12 closes that bug by dropping the exec-time `SIGINT` and `SIGQUIT` restore for one-command subshells, a code path that excludes asynchronous lists (`!(flags & XBGND)` in 59c-9 `exec.c`), so it is not the cause of the asynchronous difference.

The lab reads these facts with a C helper, `bgvictim probe`, which calls `fstat(2)` on fd 0 and `sigaction(2)` on `SIGINT`, `SIGQUIT`, and `SIGTERM`, so the shell cannot misreport its own state.

### Surviving the parent

A shell that reaches end of file does not wait for asynchronous lists (XCU 2.9.3.1).
The surviving child is adopted by `init(1)` or the nearest subreaper set with `prctl(PR_SET_CHILD_SUBREAPER)`, and that process reaps it when it exits (`wait(2)` NOTES).
Nothing in POSIX makes a non-interactive shell send `SIGHUP` to its background jobs when it exits.
`nohup` is the POSIX tool for a different problem: it sets `SIGHUP` to ignored before invoking the utility and, if standard output is a terminal, appends output to `nohup.out` in the current directory or, if that cannot be created or opened for appending, to `$HOME/nohup.out`, creating it with mode `S_IRUSR | S_IWUSR` (POSIX.1-2024 `nohup`).
`nohup` does not background anything; `nohup cmd &` needs the `&`.
A caller that waits for EOF on a pipe the child inherited (a CI log reader, `ssh host script`, `$(...)`) will keep waiting after the script exits, which is why the lab's `exit` probe redirects the child's output with `>/dev/null 2>&1`.

### What `wait` is, and what it can see

`wait [pid...]` must be a builtin: POSIX says "This utility is required to be intrinsic" (XCU `wait`, APPLICATION USAGE), because only the shell that forked a child can `waitpid(2)` for it (any other process gets `ECHILD`) and because the list of known process IDs lives in the shell's memory.
The same text notes that `(wait)`, `nohup wait`, and `find . -exec wait ... \;` return immediately because there are no known PIDs in those environments.

The rules (XCU `wait`, DESCRIPTION and EXIT STATUS):

- No operands: wait for every known child and exit 0.
- With operands: wait for all of them and return the status of the last operand.
- A PID not known in this shell environment is treated as known and exited with 127; so is a PID the shell already removed.
- A child killed by a signal gives a status above 128 that is distinct per signal; the exact value is unspecified, and `kill -l` converts it back.
- Once a known PID has been successfully waited for, it is removed from the list of known PIDs and its job from the job list.
- `wait` must not return merely because a child stopped; the rationale is that a portable script cannot tell "stopped" from `exit(n)` with the same number.
- A PID operand or a job ID (`%1`, `%%`, `%+`, `%-`, `%string`, `%?string`; XBD 3.182) is accepted, and job IDs work with job control disabled for non-job-control background jobs "if supported".

How long a PID stays known is spelled out in XCU 2.9.3.1.
It stays known until one of these happens, and "may continue to remain known after":

1. The process terminates and the application waits for the PID or its job ID.
2. The list did not become a background job and another asynchronous list starts before `"$!"` is expanded.
3. The list became a background job and `jobs` reports its termination status.
4. The shell is interactive, the list became a background job, and a completion message is written to standard error.

Separately, "the implementation need not retain more than the `{CHILD_MAX}` most recent entries" (XCU 2.9.3.1), and the `wait` rationale allows discarding the status of an asynchronous list whose `"$!"` was never referenced, and says outright that a successful bare `wait` discards the statuses of all asynchronous lists.
That rationale sentence is why the bare-`wait` behavior in the next paragraphs is a spec-permitted trap, not a bug.

### Down to the kernel

`waitpid(2)` returns a 16-bit status word (`wait(2)`):

- Normal exit: low 7 bits zero, `WEXITSTATUS(w)` is `(w >> 8) & 0xff`.
- Killed by signal N: `WIFSIGNALED(w)` true, `WTERMSIG(w)` is `w & 0x7f`, `WCOREDUMP(w)` reports bit 0x80.
- Stopped: low byte `0x7f`, stop signal in bits 8 to 15.

`waitid(2)` fills a `siginfo_t` instead, distinguishes `CLD_EXITED`, `CLD_KILLED`, `CLD_DUMPED`, `CLD_STOPPED`, and `CLD_CONTINUED`, and with `WNOWAIT` leaves the child waitable (`wait(2)`).
Shells fold the word into one number.
Most use `128 + N` for a signal death, so `SIGTERM` is 143 and `SIGKILL` is 137.
ksh93 uses `256 + N` (271 and 265 in the lab; `jobs.c` ORs `SH_EXITSIG` into the saved status) so a signal death cannot collide with `exit 143`; yash uses `WTERMSIG(status) + TERMSIGOFFSET` (399 and 393 in the lab, `job.c`).
All three satisfy POSIX, which fixes only "greater than 128 and distinct".
A script that wants "was it a signal" must accept that a plain `exit 143` and a `SIGTERM` death look identical in 128-based shells.

The kernel keeps a zombie "in order to allow the parent to later perform a wait", and "as long as a zombie is not removed from the system via a wait, it will consume a slot in the kernel process table, and if this table fills, it will not be possible to create further processes" (`wait(2)` NOTES).
Shells reap children as they exit (bash does it from `sigchld_handler()` through `waitchld()`) and keep the status in userspace, so zombies under a live shell are short-lived; the leak is a parent that never waits at all, or a PID 1 that does not reap adopted orphans.
The same man page notes that if `SIGCHLD` is explicitly set to `SIG_IGN`, children are not zombified and `wait` blocks until all children end and then fails with `ECHILD`; a C supervisor can use this, but a shell script that traps `CHLD` should not assume `wait` still returns statuses.

### Implementation: where the status lives

The same sentence, "wait for PID", is implemented four different ways.

GNU bash 5.3 (`jobs.c`, `builtins/wait.def`):

- `waitchld()` reaps with `waitpid` and updates `PROCESS` nodes on `jobs[]`.
- When a job slot is removed, `delete_job()` copies the last process's PID and status into `bgpids` through `bgp_add()`.
- `bgpids` is a circular array (`bgpids.storage`) plus a hash index `pidstat_table` of `PIDSTAT_TABLE_SZ` = 4096 buckets, indexed by `pid * 0x9e370001UL % 4096` in `pshash_getbucket()`.
- `bgp_resize()` starts the array at `BGPIDS_TABLE_SZ` = 512, doubles it until it covers `js.c_childmax`, and hard-caps it at `MAX_CHILD_MAX` = 32768 (`DEFAULT_CHILD_MAX` is 4096 when the build does not define it).
- When `bgpids.head` wraps, `bgp_getindex()` calls `pshash_delindex(bgpids.head)` and overwrites the oldest entry.
- `make_child()` calls `bgp_delete(pid)` on every new child, with the comment "new process, discard any saved status", because the kernel may have recycled the PID.
- `wait_for_single_pid()` first calls `find_pipeline()`, then `bgp_search()`; the saved status is deleted by `bgp_delete()` only `if (posixly_correct)`.
  That is why a second `wait "$pid"` returns the status again in default mode and 127 in POSIX mode.
- `wait_for_background_pids()` (bare `wait`) loops over running background jobs, then calls `mark_dead_jobs_as_notified(1)`, `cleanup_dead_jobs()`, and `bgp_clear()`, which frees `bgpids.storage`.
  Its comment reads "POSIX.2 says the shell can discard the statuses of all completed jobs if `wait' is called with no arguments."
  A bare `wait` therefore forgets statuses of both finished and newly finished jobs, and returns `EXECUTION_SUCCESS` (builtins/wait.def).
- A trapped signal interrupts through `CHECK_WAIT_INTR` after `wait_for_single_pid()` finishes its wait.

dash 0.5.12 and BusyBox ash 1.37.0 (`jobs.c`, `shell/ash.c`):

- There is no separate PID cache: every job is a `struct job` on a list from `curjob` through `prev_job`, with a `state` and a `waited` flag.
- `waitcmd()` for a numeric operand walks the list comparing the last process's PID (`job->ps[job->nprocs - 1].pid` in dash, `.ps_pid` in BusyBox), calls `dowait()` on that job (`DOWAIT_WAITCMD` in dash, `DOWAIT_BLOCK_OR_SIG` in BusyBox), then sets `job->waited = 1` and returns `getstatus(job)` without calling `freejob()`.
- Bare `wait` sets `jp->waited = 1` on finished jobs and loops on `dowait()` (`DOWAIT_WAITCMD_ALL` in dash, `DOWAIT_BLOCK_OR_SIG` in BusyBox) while one is still `JOBRUNNING`.
- Because `waited` jobs stay on the list, a second `wait "$pid"`, and a `wait "$pid"` after bare `wait`, both find the node and return the saved status.
- `makejob()` scans the table from the start and takes the first slot that is unused, or that is `JOBDONE` and `waited` with job control off, calling `freejob()` on the latter (dash `jobs.c`).
  So that retention is incidental, not a guarantee: as soon as a later `&` command reuses the slot (possibly the very next one) the old status is gone and `wait` returns 127.

zsh 5.9 (`Src/jobs.c`):

- Live jobs sit in `jobtab[]`; when a background job is reaped, `addbgstatus(pid, status)` pushes its PID and status on `bgstatus_list`, capped at `sysconf(_SC_CHILD_MAX)` or 1024 if that is 0, evicting the oldest entry.
- `bin_fg()` implements `wait`: for each PID operand `findproc()` looks in `jobtab`; if the job is gone, `getbgstatus(pid)` scans the list and removes the entry it finds, so a second `wait "$pid"` gives 127.
- Bare `wait` calls `zwaitjob()` on active jobs and never clears `bgstatus_list`, so statuses survive it.
- `retval` is declared once and the live-job branch is guarded by `if (retval == 0)`: after an earlier operand returns nonzero, a later operand that is still in `jobtab` is not waited for.
  The lab shows `wait "$p_fail" "$p_slow"` returning 5 at once with `p_slow` still running; nothing in the 5.9 source resets `retval`.
- Slot `%1` can be held by the enclosing compound command: `bin_fg()` ignores slots flagged `STAT_NOPRINT`, so `wait %1` for the first job started inside a `case` arm returns 127 in the lab (the job is `%2`).

ksh93u+m 1.0.10 (`sh/jobs.c`; Apple's ksh93u+ 2012-08-01 gave the same results in the lab, and its sources were not read):

- Live processes are on a `struct process` list, and finished background PIDs are saved in a `struct jobsave` list (`bck.list`); `job_chksave(pid)` finds and unlinks one when a numeric `wait` asks for it, so a second `wait "$pid"` gives 127.
- `job_bwait()` handles operands: for a `%` operand it calls `job_bystring()`, and if that returns NULL it executes `return;` without setting `sh.exitval`, so `wait %%` after the only job was already reaped returns whatever status was last set (0 in the lab) instead of 127.
- An interrupted `wait` ends with `if (intr && sh.trapnote) sh.exitval = 1;` in `job_wait()`, which is why ksh93 returns 1 rather than a value above 128.

posh 0.14.1 (`jobs.c`): `waitfor(NULL, ...)` scans `job_list` for the first job of this shell with `state == PRUNNING` and waits for that job, and it never selects jobs that were already dead; mksh R59 has the same selection: `waitfor(NULL, ...)` in 59c-43 `jobs.c` breaks out of its scan only at a job with `ppid == procpid && state == PRUNNING` (the comment says it will not wait for stopped jobs), and the lab asserts the resulting "forget only the jobs that were running" split.
yash 2.58.1 (`job.c`): `wait_builtin_has_job()` removes every job that is `JS_DONE` (or legacy) before it asks whether anything is still running, so a bare `wait` empties the table.

### Bash extensions for completion order

Bash adds three options POSIX does not have (bash-5.3 `NEWS`, `builtins/wait.def`):

- `wait -n [id ...]`: return when the next job, or the next one in the list, finishes (4.3; the list form in 5.1).
- `wait -p VAR`: bind the PID that `-n` or bare `wait` reported to `VAR` (5.1).
- `wait -f`: keep waiting until the job terminates instead of returning when it stops (5.0).

In 5.3, `wait -n` with a list first calls `check_nonjobs()`, which looks in `bgpids` and at terminated process substitutions, so a PID that finished and was reaped before `wait -n` ran is still returned.
BusyBox 1.37.0 `waitcmd()` supports only `wait -n` with no operands (`nextopt("n")` under `BASH_WAIT_N`, which `ash.c` defines as `ENABLE_ASH_BASH_COMPAT`; with operands the flag is parsed and ignored) and does not know `-p` or `-f`.
The other shells in the matrix have none of the three: in the Debian image `wait -n` is an unknown option in ksh93u+m 1.0.10, dash, mksh, and posh, and "job not found: -n" in zsh (measured in the shell matrix, 2026-11-29); yash 2.58.1 `wait_builtin()` accepts only `--help`.
Deep treatment is in [[wait-n-and-wait-p]].

### Signals that arrive during `wait`

XCU 2.12 draws the line: while the shell waits for a foreground utility, a trap for a signal that arrives is deferred until the utility finishes.
While it waits "by means of the `wait` utility, for asynchronous commands", the arrival of a signal with a trap "shall cause the `wait` utility to return immediately with an exit status >128, immediately after which the trap associated with that signal shall be taken."
Neither the shell nor the kernel signals the child, so after the trap runs the worker is still alive and still unreaped; in the lab it is a `bgvictim hold` process that reports `child_alive=yes`.
Observed status for a trapped `SIGTERM`: 143 in bash, dash, BusyBox ash, zsh, mksh, posh; 399 in yash (384 + 15); 1 in ksh93.
The ksh93 value is a real divergence from POSIX (above), not a different encoding.

zsh 5.9 has a separate race.
Its `waitforpid()` and `zwaitjob()` set `last_signal = -1`, call `signal_suspend(SIGCHLD, wait_cmd)`, and return `128 + last_signal` only if `last_signal != SIGCHLD` and that signal has a trap.
`last_signal` is one global, so if the signal sender is a child of the shell and exits so that its `SIGCHLD` is delivered in the same wake-up, `last_signal` ends up `SIGCHLD`, the trapped signal is hidden, and `wait` keeps waiting.
The lab makes its sender linger one second after the `kill` so the exit cannot coincide.

### Subshells and the known-PID list

`$$`, `$!` and your variables are copied into a subshell environment, so `"$pid"` expands to the same digits, but the known-PID list is not (XCU 2.13, XCU `wait` APPLICATION USAGE).
A forked subshell is also a sibling of the parent's children, so even `waitpid(2)` would give `ECHILD`.
`(wait "$pid")` therefore returns 127 at once in every shell the lab runs, and `(wait)` returns 0 at once, leaving the parent's child alive.

ksh93 is the exception for the bare form.
A subshell that has not forced a real fork is a virtual subshell inside the parent's OS process, and `job_bwait()` with no operands calls `job_wait((pid_t)-1)`, which calls `waitpid(-1, ...)` on the shared process.
The lab shows `(wait)` blocking for the parent's 3-second child and reaping it in ksh93u+ 2012 and ksh93u+m 1.0.10 alike.
The same boundary explains why `producer | while read -r p; do wait "$p"; done` is unreliable: POSIX puts each command of a multi-command pipeline in a subshell environment and only allows an implementation to run some of them in the current environment as an extension (XCU 2.13), so whether the loop can see the PIDs depends on the shell.

### Command substitution holds the pipe

`out=$(worker & echo hi)` runs the commands in a subshell environment and replaces the substitution with their standard output (XCU 2.6.3); implementations connect that output to the write end of a pipe and the parent reads until EOF.
`worker &` inherits that descriptor across `fork`, so EOF cannot arrive until `worker` exits or closes it, and the substitution blocks for the worker's lifetime even though `echo hi` finished at once.
With the worker's descriptors moved away (`worker >/dev/null 2>&1 &`) every shell in the lab returns immediately except ksh93u+m 1.0.10.
There `sh_exec()` sets `sh.spid = parent` for every fork made while `sh.subshell` is set (a virtual subshell, which a command substitution is), and `sh_subshell()` calls `job_wait(sh.spid)` before returning, so the substitution waits for a child that closed every shared descriptor; Apple's ksh93u+ 2012 does not.
That belongs to ksh93 issue 124, "command substitution botches output of non-waited-for child processes" (closed 2026-10-29).
Its fix on the development branch, commit `7caa4f43fe12` (NEWS entry 2026-10-29), cites exactly this case (`: $( (redirect >/dev/null; sleep 3) & )` "takes a full 3 seconds") and adds, on top of the existing string-buffer and temporary-file mechanism, a pipe for the output of children forked inside a command substitution that the parent drains until all writers close.
Either way the PID in `$!` belongs to the substitution's subshell, so the outer shell cannot `wait` for it.
See [[Command-Substitution]].

## Numbers and limits

| Quantity | Value | Source |
| :--- | :--- | :--- |
| `_POSIX_CHILD_MAX` minimum | 25 simultaneous processes per real user ID | POSIX.1-2024 XBD limits.h |
| Statuses a shell must remember | at least the `{CHILD_MAX}` most recent known PIDs | POSIX.1-2024 XCU 2.9.3.1 |
| `sysconf(_SC_CHILD_MAX)` and `ulimit -u` on this macOS host | 6000 and 6000 | measured here with `getconf CHILD_MAX` and `ulimit -u`, 2026-11-29 |
| bash 5.3 `bgpids` array | starts at 512, doubles to cover `js.c_childmax`, hard cap 32768; `DEFAULT_CHILD_MAX` fallback 4096 | bash-5.3 `jobs.c`, `bgp_resize()` and `set_maxchild()` |
| bash 5.3 PID hash | 4096 buckets, `pid * 0x9e370001UL % 4096` | bash-5.3 `jobs.c`, `pshash_getbucket()` |
| zsh 5.9 saved background statuses | `sysconf(_SC_CHILD_MAX)`, or 1024 if that is 0 | zsh-5.9 `Src/jobs.c`, `addbgstatus()` |
| Status of `cmd &` itself | 0 | POSIX.1-2024 XCU 2.9.3.1 |
| Status of bare `wait` | 0 (bash 5.3 returns `EXECUTION_SUCCESS`) | POSIX.1-2024 XCU `wait`; bash-5.3 `builtins/wait.def` |
| Status of an unknown last PID operand | 127 | POSIX.1-2024 XCU `wait` |
| Child killed by `SIGTERM` or `SIGKILL` | 143 and 137 (128 + N); 271 and 265 (256 + N) in ksh93; 399 and 393 (384 + N) in yash | lab `wait_probe.sh signal`, per shell family |
| `wait` interrupted by a trapped `SIGTERM` | 143 (128 + N), 399 in yash, 1 in ksh93 | lab `wait_probe.sh trap` |
| `reap.sh a:3:0 b:0:3 c:3:9` wall time | 3 s, against 6 s for sequential `a` then `c` | measured here under macOS `/bin/bash` 3.2.57 on 2026-11-29 |
| macOS bash 3.2 here | `/bin/bash` 3.2.57; PATH `bash` is 5.3.15 | `bash --version`, 2026-11-29 |

`{CHILD_MAX}` does two jobs that are easy to confuse.
In the kernel it bounds simultaneous processes per real user ID, and `fork(2)` fails with `EAGAIN` beyond it (`_POSIX_CHILD_MAX`).
In the shell it bounds how many finished-but-unwaited statuses the shell must remember before it may evict the oldest.
Neither is a good concurrency target; size workers by cores, memory, descriptors, and the downstream service.
The kernel's `pid_max` sysctl is the "PID allocation wrap value", and "PIDs of value `pid_max` or larger are not allocated" (kernel admin guide, `kernel.pid_max`); read `/proc/sys/kernel/pid_max` on the machine in question instead of assuming a number.

## Portability

All rows describe a non-interactive script with job control off, started with no controlling terminal.
Each cell is either a lab assertion (per shell family) or a cited source; the integrator's matrix executes the lab under every family below.
"Bash" covers macOS bash 3.2.57 and bash 5.3 unless a cell says otherwise; "POSIX mode" means `set -o posix` or `/bin/sh` on macOS.

Table A: what the background child inherits, and job IDs.

| Shell | Async simple command or group: stdin | First stage of `a \| b &`: stdin | Exec'd async child: `SIGINT` and `SIGQUIT` | `wait %1` for first job inside a `case` arm | `wait %%` after the only job already exited 6 |
| :--- | :--- | :--- | :--- | :--- | :--- |
| POSIX.1-2024 | `/dev/null` | `/dev/null` (the list's stdin) | ignored (XCU 2.12) | job ID if supported | 6 if still known, else 127 |
| bash (3.2.57, 5.3) | `/dev/null` | script's own stdin (file stays) | ignored | job's status | 6 |
| zsh 5.9 native and `--emulate sh` | script's own stdin (`isatty(0)` gate) | script's own stdin | ignored | 127 (slot 1 is the `case`) | 127 (slot deleted; PID still works) |
| dash 0.5.12 | `/dev/null` | `/dev/null` | ignored | job's status | 6 |
| ksh93u+ 2012 and 93u+m 1.0.10 | `/dev/null` | `/dev/null` | ignored | job's status | 0 (`job_bwait()` returns early) |
| mksh R59 | `/dev/null` | `/dev/null` | ignored in 2025/04/26; default in Alpine 2020/10/31 | job's status | 6 |
| yash 2.58.1 | `/dev/null` | `/dev/null` | ignored | job's status | 6 |
| posh 0.14.1 | `/dev/null` | `/dev/null` | default (not ignored) | job's status | 6 |
| BusyBox ash 1.37.0 | `/dev/null` | `/dev/null` | ignored | job's status | 6 |

Table B: `wait` semantics.

| Shell | Second `wait "$pid"` after a 42 exit | After bare `wait`: job still running / job already done | `wait P2 P1`, P2 fails at 1 s, P1 runs to 3 s | Trapped `SIGTERM` interrupts `wait` | Bare `(wait)` while the parent's child runs | `$(w >/dev/null 2>&1 & echo hi)` | `wait -n` and `-p` |
| :--- | :--- | :--- | :--- | :--- | :--- | :--- | :--- |
| POSIX.1-2024 | 127 (PID removed) | 127 / 127 (bare `wait` may discard) | waits for both, returns P1 | returns above 128, trap runs | returns 0 at once | returns at once | not in POSIX |
| bash 3.2.57, 5.3 default mode | 42 (`bgpids` keeps it) | 127 / 127 | 0 after 3 s | 143 | 0 at once | returns at once | 5.3: both; 3.2: neither |
| bash POSIX mode | 127 (`posixly_correct` deletes) | 127 / 127 | 0 after 3 s | 143 | 0 at once | returns at once | same as default mode |
| zsh 5.9 native and `--emulate sh` | 127 | 5 / 6 | returns 5 at once, P1 still alive | 143, unless the sender's `SIGCHLD` lands in the same wake-up | 0 at once | returns at once | neither |
| dash 0.5.12 | 42 (`waited` job kept) | 5 / 6 | 0 after 3 s | 143 | 0 at once | returns at once | neither |
| ksh93u+ 2012 | 127 | 5 / 6 | 0 after 3 s | 1 | blocks 3 s and reaps the child | returns at once | neither |
| ksh93u+m 1.0.10 | 127 | 5 / 6 | 0 after 3 s | 1 | blocks 3 s and reaps the child | blocks 3 s (`sh.spid`) | neither |
| mksh R59 | 127 | 127 / 6 | 0 after 3 s | 143 | 0 at once | returns at once | neither |
| yash 2.58.1 | 127 | 127 / 127 | 0 after 3 s | 399 | 0 at once | returns at once | neither |
| posh 0.14.1 | 127 | 127 / 6 | 0 after 3 s | 143 | 0 at once | returns at once | neither |
| BusyBox ash 1.37.0 | 42 (`waited` job kept) | 5 / 6 | 0 after 3 s | 143 | 0 at once | returns at once | `wait -n` with no operands only |

Two further portability facts are mechanical, not behavioral:

- `$!` after `a | b &` is the last stage's PID in every family the lab asserts.
- `wait` as an external utility cannot work: `nohup wait` and `find -exec wait` have no known PIDs and return at once (POSIX.1-2024 XCU `wait`, APPLICATION USAGE).
  GNU, BSD, BusyBox, and uutils utilities therefore never differ here; the divergences above are all in the shell.

## Worked example

The lab runs a batch of tasks in parallel and reports each status in launch order; it never uses bare `wait`.
Scripts, the C helper, and the Bats tests are in the [lab](../labs/15-background-jobs-and-wait/); `bgvictim` is a real exec'd process so a shell builtin (ksh93's `sleep`, Alpine mksh's `cat`) cannot change what is measured.

```sh
#!/bin/sh
# reap.sh NAME:SECONDS:STATUS...: start every task in the background, then collect every exit status.
# A task is `"$VICTIM" after SECONDS STATUS`: it sleeps, then exits with STATUS.
# All tasks run at once; statuses are collected with `wait PID` in launch order, so a task that
# finished early is still reported correctly, and the bare `wait` (which discards statuses in some
# shells) is never used.
# Exit status: 0 if every task exited 0, 1 if any task failed, 2 for a usage error.
# Example: VICTIM=./bgvictim ./reap.sh a:3:0 b:0:3 c:3:9
#   a status=0
#   b status=3
#   c status=9
#   summary: 3 tasks, 2 failed
if [ "$#" -eq 0 ] || [ -z "${VICTIM-}" ]; then
  printf 'usage: VICTIM=PATH reap.sh NAME:SECONDS:STATUS...\n' >&2
  exit 2
fi

for spec in "$@"; do
  rest=${spec#*:}
  secs=${rest%%:*}
  code=${rest#*:}
  case $spec in
    ?*:*:*) ;;
    *)
      printf 'reap.sh: bad task %s\n' "$spec" >&2
      exit 2
      ;;
  esac
  case $secs:$code in
    :* | *: | *[!0-9:]* | *:*:*)
      printf 'reap.sh: bad task %s\n' "$spec" >&2
      exit 2
      ;;
    *) ;;
  esac
done

pids=
for spec in "$@"; do
  rest=${spec#*:}
  secs=${rest%%:*}
  code=${rest#*:}
  "$VICTIM" after "$secs" "$code" &
  pids="$pids $!"
done

failed=0
total=0
for spec in "$@"; do
  pids=${pids# }
  pid=${pids%% *}
  pids=${pids#"$pid"}
  wait "$pid"
  rc=$?
  printf '%s status=%s\n' "${spec%%:*}" "$rc"
  total=$((total + 1))
  if [ "$rc" -ne 0 ]; then
    failed=$((failed + 1))
  fi
done
printf 'summary: %s tasks, %s failed\n' "$total" "$failed"
[ "$failed" -eq 0 ]
```

Run once under macOS `/bin/bash` 3.2.57 with stdin from `/dev/null` and a 20-second alarm (2026-11-29):

```text
a status=0
b status=3
c status=9
summary: 3 tasks, 2 failed
```

The command exited 1 and took 3 seconds by `date +%s` timestamps; running `a` then `c` in sequence takes 6.
Task `b` (0 seconds, status 3) finished and was reaped while the script was still blocked in `wait` for `a`; the shell kept `b`'s status, so the second `wait` returned 3 at once and nothing was lost.
The price of launch-order collection is latency in reporting, not correctness: `b` failed at t = 0 and the script learned that at t = 3.
Completion-order harvesting and a cap on running workers are in [[Bounded-Job-Pools]].

The probe that shows the command-substitution hazard is below (a simplified excerpt of `wait_probe.sh cmdsub_quiet`; `bgvictim touch 3 FILE` sleeps 3 seconds and then creates `FILE`).

```sh
captured=$(
  "$victim" touch 3 "$dir/done" >/dev/null 2>&1 &
  echo hi
)
printf 'captured=%s\n' "$captured"
if [ -e "$dir/done" ]; then
  printf 'done_at_return=yes\n'
else
  printf 'done_at_return=no\n'
fi
```

The lab asserts `captured=hi` and `done_at_return=no` in every family except ksh93u+m 1.0.10, which asserts `done_at_return=yes` because of the `sh.spid` wait, and yash 2.58.1, which also asserts `done_at_return=yes`.
yash runs an asynchronous command that carries a redirection inside an extra yash subshell, and only the command inside gets `/dev/null`; the subshell keeps the original standard output, the capture pipe, until the child ends (measured in the Alpine matrix image, 2026-12-04: `$(...)` returned after 3 seconds instead of at once, and `$!` names that yash, not the command).
Under yash the fix is to redirect the shell's own descriptors with `exec` before the `&`, as `wait_probe.sh exit` does.
That output was not re-captured in this revision (the lab was run once, for `reap.sh` only, as instructed).
Delete `>/dev/null 2>&1` from the excerpt and the same test asserts `done_at_return=yes` everywhere (`cmdsub_held`).

Other probes in `wait_probe.sh` and `async_state.sh` back the claims above: `status`, `operands`, `reuse`, `forget`, `subshell`, `jobspec`, `jobnum`, `jobspec_late`, `pipeline`, `trap`, `signal`, `exit`, `cmdsub_held`, and `cmdsub_quiet`, plus `async_state.sh list` and `pipeline`.

## Pitfalls

> [!warning] Bare `wait` as a barrier throws away statuses
> **Trigger:** `a & b & wait`, then `wait "$pid_a"` to learn which worker failed.
> **Symptom:** bash and yash answer 127 for every PID, finished or not; mksh and posh answer 127 for jobs that were still running when bare `wait` began and the real status for jobs that had already finished, so the result depends on load; dash, BusyBox ash, ksh93, and zsh keep them.
> **Fix:** never use bare `wait` when status matters; save each `$!` and `wait` for it once.
> Source: POSIX.1-2024 `wait` RATIONALE ("a successful call to wait with no operands discards the exit status of all asynchronous AND-OR lists"); bash-5.3 `wait_for_background_pids()`.

> [!warning] `wait "$pid"` under `set -e` kills the script on the first failed worker
> **Trigger:** `set -e`, then `wait "$pid"` for a worker that exited nonzero.
> **Symptom:** the shell exits at that line, the remaining workers are never waited for, and any cleanup after the loop is skipped.
> **Fix:** `if wait "$pid"; then rc=0; else rc=$?; fi`, or `wait "$pid" || rc=$?`; the `-e` setting is ignored for the condition of `if` and for any command of an AND-OR list except the last (POSIX.1-2024 XCU `set`, `-e`).
> See [[errexit-Semantics-and-Exceptions]].

> [!warning] Status 127 is ambiguous
> **Trigger:** `wait "$pid"` returns 127.
> **Symptom:** it may mean the PID was never known, was already waited for, was evicted from the status cache, or the child really ran `exit 127` (a missing command in the child's `execve`).
> **Fix:** wait exactly once per saved PID, keep fewer workers in flight than `{CHILD_MAX}`, and have workers write a result file or distinct status for "could not start".

> [!warning] A worker started inside `$(...)` hangs the substitution
> **Trigger:** `pid=$(worker & echo $!)` or `out=$(daemon & printf ready)`.
> **Symptom:** the substitution returns only when the worker closes the capture pipe, often never; `$!` names a child of a subshell, so the outer `wait "$pid"` returns 127.
> In ksh93u+m 1.0.10 it hangs even with `>/dev/null 2>&1` because of the `sh.spid` wait (issue 124, commit `7caa4f43fe12`).
> **Fix:** start workers in the supervising shell: `worker >/dev/null 2>&1 </dev/null & pid=$!`.
> See [[Command-Substitution]].

> [!warning] A trapped signal ends `wait` early and the child lives on
> **Trigger:** `trap 'cleanup' TERM` then `wait "$pid"`, and an external `kill -TERM` of the shell.
> **Symptom:** `wait` returns 143 (399 in yash, 1 in ksh93) with `child_alive=yes`, the trap runs, and a script that then falls through treats 143 as the worker's own status; in zsh the signal can be missed entirely if the sender's `SIGCHLD` lands in the same wake-up.
> **Fix:** set a flag in the trap, forward a signal to the worker PIDs (or their process group), then `wait` again; do not read `$?` after an interrupted `wait` as a worker result.
> See [[Graceful-Shutdown]] and [[Cleanup-Traps-and-Re-Raising-Signals]].

> [!warning] Multi-operand `wait` in zsh skips live jobs after a failure
> **Trigger:** `wait "$p1" "$p2"` in zsh 5.9 where `p1` exits nonzero and `p2` is still running.
> **Symptom:** `wait` returns `p1`'s status at once and leaves `p2` running, because `retval` is never reset between operands in `bin_fg()`.
> **Fix:** one `wait` per PID in a loop.

> [!warning] Job specs are shell-specific bookkeeping
> **Trigger:** `wait %1` or `wait %%` in a script.
> **Symptom:** zsh numbers the first job `%2` inside a `case` arm and deletes a job slot at reap, giving 127; ksh93 returns 0, not 127, when the spec names a job it already reaped.
> **Fix:** `wait "$pid"` with the saved decimal PID.

> [!warning] `wait` inside a subshell or pipeline stage cannot see the parent's jobs
> **Trigger:** `( wait "$pid" )`, `$(wait ...)`, or `producer | while read -r p; do wait "$p"; done`.
> **Symptom:** 127 at once while the worker keeps running; in ksh93, bare `(wait)` instead reaps the parent's children.
> **Fix:** call `wait` from the shell that ran `&`; pass results across the boundary by file or FIFO ([[Named-Pipes-for-IPC]]).

> [!warning] Unredirected stdin lets a background job steal the script's input
> **Trigger:** `reader &` or `a | b &` in zsh, or `a | b &` in bash, while the script itself is fed on stdin (`sh < script`, a pipe, a here-document).
> **Symptom:** the background process reads bytes the foreground commands expected.
> **Fix:** write `</dev/null` on the command (or on stage 1) explicitly.

> [!warning] `$!` of a pipeline hides every stage but the last
> **Trigger:** `a | b &` then `wait "$!"`.
> **Symptom:** a failure in `a` is invisible; the lab has stage 1 exit 3 and `wait` report stage 2's 4.
> **Fix:** wrap the pipeline in a function or `sh -c` that applies `set -o pipefail` and returns one combined status, and wait for that.

> [!warning] A child that outlives the script keeps its caller waiting
> **Trigger:** a background worker inherits the script's stdout or stderr and the script exits, run from `ssh`, CI, `docker run`, or `$(...)`.
> **Symptom:** the caller sees no EOF until the worker finishes; the script itself has long since exited (XCU 2.9.3.1: the shell does not wait for the list at exit).
> **Fix:** redirect the worker's descriptors (`>log 2>&1 </dev/null`) or `wait` before exit.

> [!warning] Orphans reparented to a PID 1 that never reaps become zombies
> **Trigger:** a container whose main process is an application, not an init; background children outlive the script.
> **Symptom:** `Z` entries in `ps`; with enough of them `fork` fails with `EAGAIN` ("it will not be possible to create further processes", `wait(2)` NOTES).
> **Fix:** `docker run --init` or an init such as tini; Docker's documentation says the `--init` flag "inserts a tiny init-process into the container as the main process, and handles reaping of all processes when the container exits".
> See [[PID-1-and-Signal-Forwarding]].

## Security and robustness

PID reuse.
Once a child is reaped the kernel may recycle its number.
`wait "$pid"` is safe because the shell consults its own table (bash's `make_child()` runs `bgp_delete(pid)` for exactly that reason), but `kill "$pid"` is a direct `kill(2)` that bypasses the table.
A timeout handler doing `kill -0 "$pid" && kill -TERM "$pid"` has a time-of-check to time-of-use window and can signal an unrelated process of the same user.
Narrow the window by killing only while the job is known to be unreaped, and kill the group you created (`kill -- "-$pgid"` needs your own `setsid` or `set -m`), not a bare number.
When the race is unacceptable use a pidfd: "Even if the child has already terminated by the time of the `pidfd_open()` call, its PID will not have been recycled" provided `SIGCHLD` is not set to `SIG_IGN` (`pidfd_open(2)`); that needs a C, Rust, Go, or Python supervisor, not POSIX shell.

Untrusted operands.
`wait "$x"` treats a word starting with `%` as a job ID, and bash's `wait -n` accepts job specs too, so validate that a PID read from a file or another process is all digits before passing it on.
A negative number given to `kill` signals a process group, which is an easy way to hit more than you meant.

Descriptor inheritance.
A child inherits every open descriptor that is not close-on-exec: a pipe write end keeps a reader from seeing EOF, a descriptor that holds an `flock(2)` lock keeps the lock after the parent closes its copy, and a credential file left on fd 3 is readable through `/proc/self/fd/3` by whatever the child execs.
Close or redirect on the launch line:

```sh
exec 3</run/secrets/token
worker 3<&- </dev/null >"$log_dir/worker.log" 2>&1 &
pid=$!
exec 3<&-
if wait "$pid"; then rc=0; else rc=$?; fi
```

Resource exhaustion.
`for i in "$@"; do work "$i" & done` forks as fast as the kernel allows and has no backpressure.
At `RLIMIT_NPROC` (6000 on this macOS host) `fork(2)` fails with `EAGAIN`; shells also keep only a bounded number of finished statuses (bash 32768, zsh 1024 if `_SC_CHILD_MAX` is unusable), so with more finished-but-unwaited workers than that the oldest `wait "$pid"` can return 127.
Cap the number in flight and reap as you go: [[Bounded-Job-Pools]], [[Descriptor-Semaphores]].

Quiet failure.
A job that fails to exec reports 127 only to `wait`; `cmd &` itself reports 0 and `set -e` does not fire.
Always collect every PID, and treat "never collected" as a bug, not a success.

## The principal's view

The decision is how much coordination a shell script should own.
`&` plus one `wait "$pid"` per worker is the right tool for a small, fixed fan-out of coarse tasks (two to a dozen: build three architectures, fetch four artifacts, start a server and its readiness probe) when each worker is started in the top-level shell, has its descriptors redirected, and is collected once, so none of the cross-shell differences above can bite.

It stops being the right tool when any of these appear:

- The set of tasks is data-driven or large: you need a cap, so [[Bounded-Job-Pools]], [[xargs-P]], or [[GNU-parallel]].
- You need fail-fast in completion order: launch-order `wait` blocks on the head of the queue; bash 5.1+ has `wait -n -p`, but that is not portable to dash, BusyBox, or macOS bash 3.2, so use a pool design or a language that has the primitive.
- You need cancellation of a worker tree, a per-task timeout, or a guarantee that a signal reaches the right process: those need process groups, cgroups, a pidfd-based supervisor, or a service manager ([[Signal-Propagation-to-Children]], [[Graceful-Shutdown]]); `wait` has no timeout argument.
- You need results from the workers beyond an exit code: write files or use a FIFO ([[Named-Pipes-for-IPC]]), because variables set in a background subshell never reach the parent.

The trade-off is portability against ergonomics: the strict POSIX subset (`&`, `$!`, `wait "$pid"` once, no job specs, no bare `wait`) behaves the same in every shell tested here, while the conveniences (`wait -n`, `wait -p`, arrays of PIDs) quietly tie the script to bash.
Past a few hundred lines of orchestration, move to Python, Go, or a build tool that models the task graph.

## Interview questions

> [!question] L5: What does `$?` hold right after `worker &`, and why does `set -e` not catch a failing worker?
>
> > [!success]- Answer
> > The exit status of an asynchronous AND-OR list is always zero (POSIX.1-2024 XCU 2.9.3.1), so `$?` is 0 and `set -e` sees success.
> > The worker's real status (127 for a missing command, anything else it returns) is visible only through `wait`.
> > Capture `pid=$!` immediately and test `if wait "$pid"; then rc=0; else rc=$?; fi`, which also keeps `-e` from exiting at the `wait`.
> >
> > Follow-up: In `a | b &`, which process does `$!` name, and what does `wait "$!"` return when `a` exits 3 and `b` exits 4?

> [!question] L5: What does a background command read from standard input in a non-interactive script, and where does that guarantee fail?
>
> > [!success]- Answer
> > With job control disabled, the child's stdin starts as `/dev/null` opened read-only, and an explicit redirection overrides it (XCU 2.9.3.1).
> > zsh 5.9 only does this when fd 0 is a terminal, so a script fed from a file or pipe lets the background command read it.
> > bash applies it to simple commands and brace groups but not to the first stage of an ungrouped asynchronous pipeline.
> > Write `</dev/null` explicitly or wrap the pipeline in braces.
> >
> > Follow-up: How would you prove this on a given shell without trusting its documentation?

> [!question] L6: Predict the output of this script in bash 5.3 and in zsh 5.9.
> ```sh
> (sleep 1; exit 5) &
> p1=$!
> (sleep 3; exit 0) &
> p2=$!
> wait "$p1" "$p2"
> printf 'wait_rc=%s\n' "$?"
> if kill -0 "$p2" 2>/dev/null; then echo p2_alive=yes; else echo p2_alive=no; fi
> ```
>
> > [!success]- Answer
> > bash waits for both operands (about 3 seconds) and returns the status of the last operand, so it prints `wait_rc=0` and `p2_alive=no`.
> > zsh 5.9 waits for `p1`, gets 5, and then skips `p2` because `bin_fg()` guards the live-job branch with `if (retval == 0)` and never resets `retval`; it prints `wait_rc=5` after about 1 second and `p2_alive=yes`.
> > POSIX requires waiting for all operands, so zsh is wrong, and the safe form is one `wait` per PID.
> >
> > Follow-up: Why does the same zsh script return the right answer if a foreground `sleep 4` runs before the `wait`?

> [!question] L6: Debug this: the command substitution takes 60 seconds. Why, and what changes in ksh93u+m 1.0.10?
> ```sh
> msg=$(/bin/sleep 60 & printf 'started:%s\n' "$!")
> printf '%s\n' "$msg"
> ```
>
> > [!success]- Answer
> > The substitution reads a pipe until EOF, and `/bin/sleep 60 &` inherited the write end as its stdout, so EOF cannot come until sleep exits.
> > Adding `>/dev/null 2>&1` to the sleep fixes it in every shell the lab runs except ksh93u+m 1.0.10, where `sh_exec()` records the child in `sh.spid` and `sh_subshell()` calls `job_wait(sh.spid)`; that was fixed on the development branch in commit `7caa4f43fe12`.
> > Even when it returns, `$!` is the PID of a child of the substitution's subshell, so the outer shell cannot `wait` for it.
> > Start the worker in the outer shell and read `$!` there.
> >
> > Follow-up: What if the worker needs to report readiness to the parent?

> [!question] L6: Why does `( wait "$pid" )` return 127 immediately, and why does bare `(wait)` behave differently in ksh93?
>
> > [!success]- Answer
> > A subshell copies variables, so `"$pid"` expands, but starts with an empty list of known PIDs, and as a sibling process it could not `waitpid(2)` for the parent's child anyway (POSIX.1-2024 XCU `wait`, APPLICATION USAGE).
> > ksh93 runs `( ... )` as a virtual subshell inside the same OS process, and `job_bwait()` with no operands calls `job_wait(-1)`, which waits on the shared process's children, so it blocks and reaps the parent's job.
> > Every other shell in the lab returns 0 at once and leaves the child alive.
> >
> > Follow-up: Why is `producer | while read -r p; do wait "$p"; done` unreliable?

> [!question] L6: Your script traps `TERM` and sits in `wait "$pid"`. What does `wait` return when the shell gets `SIGTERM`, and what must the trap do?
>
> > [!success]- Answer
> > POSIX requires `wait` to return at once with a status above 128 and then run the trap (XCU 2.12): 143 in bash, dash, BusyBox ash, zsh, mksh, and posh, 399 in yash, and 1 in ksh93.
> > The child is not signaled and is still running, so the trap must record that it was interrupted, signal the worker or its group, and `wait` again.
> > Treating that 143 as the worker's status is a bug, because a worker that exits 143 on its own is indistinguishable from the interrupted `wait` in 128-based shells.
> >
> > Follow-up: How can the script tell the two cases apart?

> [!question] L7: How does bash 5.3 remember the status of a background job that exited long before `wait "$pid"`, and how does that differ from dash and zsh?
>
> > [!success]- Answer
> > `waitchld()` reaps the zombie on `SIGCHLD` and stores the status on the job's `PROCESS` node; when `delete_job()` frees the slot it calls `bgp_add()`, which writes the PID and status into the circular `bgpids.storage` (512 slots, doubling to cover `CHILD_MAX`, capped at 32768) with a 4096-bucket hash index.
> > `wait_for_single_pid()` checks live pipelines, then `bgp_search()`, and deletes the entry only in POSIX mode; bare `wait` frees the whole array with `bgp_clear()`.
> > dash and BusyBox keep every job on one list and set a `waited` flag, so the node survives until `makejob()` reuses it, and zsh moves reaped PIDs to `bgstatus_list`, removed on first lookup and capped at `_SC_CHILD_MAX` or 1024.
> >
> > Follow-up: What happens in bash when the kernel recycles a PID that is still in `bgpids` and the shell forks a child that gets it?

> [!question] L7: Design the failure modes of a long-running shell supervisor that tracks thousands of background PIDs and cancels slow ones with `kill "$pid"`.
>
> > [!success]- Answer
> > Reaped PIDs can be recycled, so `kill "$pid"` (even after `kill -0`) can hit an unrelated process of the same user; the shell's own table protects `wait`, not `kill`.
> > More finished-but-unwaited workers than the shell's cache holds (32768 in bash, 1024 in zsh's fallback) makes the oldest `wait "$pid"` return 127, indistinguishable from an unknown PID.
> > Unbounded forking hits `RLIMIT_NPROC` and `EAGAIN`, and every inherited descriptor without close-on-exec stays open for the longest-lived worker.
> > Fixes: a bounded pool, process groups for cancellation, explicit descriptors, and above a few dozen workers a supervisor using `pidfd_open(2)`, `pidfd_send_signal(2)`, and `poll(2)`.
> >
> > Follow-up: Why can a pidfd not be used from a POSIX shell's `wait`?

> [!question] L7: A colleague replaces `wait "$p1"; wait "$p2"` with a bare `wait` "to simplify". What is wrong, and how would you test the replacement across shells?
>
> > [!success]- Answer
> > POSIX gives bare `wait` a status of 0, so failures vanish, and the rationale lets the shell discard every saved status, which bash and yash do and mksh and posh do for jobs still running at entry.
> > Any later `wait "$pid"` check is then 127 or load-dependent.
> > The test is the lab's `forget` probe: a job already finished before bare `wait` and a job running at entry, each queried afterwards, run under every shell, showing 127 / 127, 127 / 6, or 5 / 6 per family.
> >
> > Follow-up: When is bare `wait` acceptable?

## Related

Prerequisites: [[Processes-fork-exec-and-wait]], [[Exit-Status-and-Wait-Status]], [[Subshells-and-the-Execution-Environment]], [[Special-Parameters]], [[Pipelines-and-And-Or-Lists]]
Next: [[Bounded-Job-Pools]]
See also: [[wait-n-and-wait-p]], [[Job-Table-and-SIGCHLD]], [[Command-Substitution]], [[errexit-Semantics-and-Exceptions]], [[Signal-Propagation-to-Children]], [[Graceful-Shutdown]], [[Cleanup-Traps-and-Re-Raising-Signals]], [[Named-Pipes-for-IPC]], [[Descriptor-Semaphores]], [[Output-Interleaving-and-Append-Atomicity]], [[xargs-P]], [[GNU-parallel]], [[PID-1-and-Signal-Forwarding]]

## Further reading

- [POSIX.1-2024 Shell Command Language](https://pubs.opengroup.org/onlinepubs/9799919799/utilities/V3_chap02.html): asynchronous lists (2.9.3.1), `$!` (2.5.2), command substitution (2.6.3), job control (2.11), signals (2.12), execution environments (2.13), and `set -e`.
- [POSIX.1-2024 wait](https://pubs.opengroup.org/onlinepubs/9799919799/utilities/wait.html): known PIDs, status 127, signal statuses, intrinsic requirement, and the bare-`wait` rationale.
- [POSIX.1-2024 nohup](https://pubs.opengroup.org/onlinepubs/9799919799/utilities/nohup.html): `SIGHUP` ignore and `nohup.out` rules.
- [Linux wait(2)](https://man7.org/linux/man-pages/man2/wait.2.html): status macros, zombies, adoption by init or a subreaper, `SIGCHLD` ignored.
- [Linux pidfd_open(2)](https://man7.org/linux/man-pages/man2/pidfd_open.2.html): the race-free alternative to raw PIDs.
- [bash 5.3 source](https://mirrors.kernel.org/gnu/bash/bash-5.3.tar.gz): `jobs.c` (`bgpids`, `wait_for_single_pid`, `wait_for_background_pids`) and `builtins/wait.def`.
- [dash 0.5.12 jobs.c](https://sources.debian.org/data/main/d/dash/0.5.12-12/src/jobs.c): `waitcmd()`, `makejob()`, and the `waited` flag.
- [zsh 5.9 Src/jobs.c](https://raw.githubusercontent.com/zsh-users/zsh/zsh-5.9/Src/jobs.c): `bin_fg()` and `bgstatus_list`.
- [ksh93 issue 124](https://github.com/ksh93/ksh/issues/124) and [commit 7caa4f43fe12](https://github.com/ksh93/ksh/commit/7caa4f43fe12f6fdcceaee082295b5315e531ac4): the command-substitution wait and its fix.
- [Docker: run multiple processes in a container](https://docs.docker.com/engine/containers/multi-service_container/): why PID 1 must reap, and `--init`.
