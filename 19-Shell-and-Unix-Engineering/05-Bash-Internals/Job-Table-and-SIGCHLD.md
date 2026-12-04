---
type: concept
track: [sde, distinguished]
level:
status: solid
last_reviewed:
sources:
  - "https://pubs.opengroup.org/onlinepubs/9799919799/utilities/wait.html"
  - "https://pubs.opengroup.org/onlinepubs/9799919799/utilities/V3_chap02.html"
  - "https://pubs.opengroup.org/onlinepubs/9799919799/functions/waitpid.html"
  - "https://pubs.opengroup.org/onlinepubs/9799919799/functions/sigaction.html"
  - "https://pubs.opengroup.org/onlinepubs/9799919799/basedefs/limits.h.html"
  - "https://mirrors.kernel.org/gnu/bash/bash-5.3.tar.gz"
  - "https://git.kernel.org/pub/scm/utils/dash/dash.git/plain/src/jobs.c"
  - "https://git.kernel.org/pub/scm/utils/dash/dash.git/plain/src/trap.c"
  - "https://raw.githubusercontent.com/zsh-users/zsh/master/Src/jobs.c"
  - "https://raw.githubusercontent.com/MirBSD/mksh/master/jobs.c"
  - "https://raw.githubusercontent.com/mirror/busybox/master/shell/ash.c"
  - "https://raw.githubusercontent.com/torvalds/linux/master/kernel/signal.c"
  - "https://man7.org/linux/man-pages/man7/signal.7.html"
  - "https://man7.org/linux/man-pages/man2/sigaction.2.html"
  - "https://man7.org/linux/man-pages/man2/wait.2.html"
  - "https://services.nvd.nist.gov/rest/json/cves/2.0?cveId=CVE-2024-6387"
  - "https://services.nvd.nist.gov/rest/json/cves/2.0?cveId=CVE-2006-0058"
  - "https://raw.githubusercontent.com/krallin/tini/master/README.md"
  - "https://mirrors.kernel.org/gnu/bash/bash-3.2.57.tar.gz"
  - "https://mirrors.kernel.org/gnu/bash/bash-4.4.tar.gz"
  - "https://mirrors.kernel.org/gnu/bash/bash-5.0.tar.gz"
  - "https://mirrors.kernel.org/gnu/bash/bash-5.3-patches/"
  - "https://raw.githubusercontent.com/bminor/glibc/master/sysdeps/unix/get_child_max.c"
  - "https://raw.githubusercontent.com/bminor/glibc/master/sysdeps/posix/sysconf.c"
---

# Job Table and SIGCHLD

> [!summary] Claim
> A shell's job table is a userspace ledger of child processes that the kernel can only describe one `waitpid` at a time, and `SIGCHLD` is a doorbell that says "something changed" rather than a counter of what changed, so every correct shell and every correct script reaps in a loop and trusts the table, never the signal count.

Part of [Bash Internals](README.md) in [Shell and Unix Engineering](../README.md).

## TL;DR

- Mechanism: the kernel keeps an exited child as a zombie and raises `SIGCHLD`; the shell's handler loops on `waitpid(-1, ..., WNOHANG)`, records each status in a table of jobs (bash: a `PROCESS` ring per `JOB`), and `wait`, `$!`, and the `SIGCHLD` trap all read that table.
- Rule: `wait "$pid"` is the only portable way to get a background command's status, and it is only guaranteed for pids whose `$!` you read; a bare `wait` returns 0 and may discard every other status.
- Trap: `SIGCHLD` does not queue, so n simultaneous exits can mean one signal; a trap that counts exits runs once in dash (and in mksh, BusyBox ash, and yash), never in posh, and n times in a non-interactive bash 5.0 or later (bash `CHANGES`, bash-4.3-alpha: "executed once per exited child"; bash 4.4 and earlier run a trap only when job control is on, so a script sees 0 runs there), and a counter-driven wait loop hangs in one of them.
- Portability fact: after a pid has been waited for, POSIX says it is unknown (a second `wait` gives 127), yet bash outside POSIX mode and dash still return the saved status, and bash 3.2.57 on macOS never ran a `CHLD` trap in this lab because `waitchld` gates it on job control, which a script does not have.
- When not to use it: do not build a scheduler, a counting semaphore, or a supervisor out of `trap ... CHLD` and `wait`; use per-pid `wait`, a bounded worker pool, or a real supervisor.

## Mental model

```mermaid
flowchart LR
  S["Script<br/>cmd & ; p=last pid"] -->|"make_child: fork"| K["Kernel<br/>child exits -> zombie<br/>SIGCHLD pending (1 bit)"]
  K -->|"signal"| H["sigchld_handler<br/>waitchld loop"]
  H -->|"waitpid -1 WNOHANG<br/>until it returns 0"| T["Job table<br/>PROCESS.status<br/>JOB.state"]
  T -->|"async job removed<br/>delete_job"| B["bgpids ring<br/>pid -> status<br/>up to CHILD_MAX"]
  H -->|"children_exited = n"| Q["Trap queue<br/>pending_traps CHLD += n"]
  Q -->|"between commands"| R["run_sigchld_trap<br/>runs the action n times"]
  S -->|"wait pid"| W["wait builtin<br/>wait_for_single_pid"]
  W -->|"find_pipeline"| T
  W -->|"bgp_search"| B
```

The script forks a child through `make_child`, which registers the new pid in the job table before the handler can process the child's exit (the parent blocks `SIGCHLD` across the fork).
When the child exits the kernel leaves a zombie and sets one pending bit for `SIGCHLD`; if five children exit while the bit is pending, the handler still runs once, so the handler loops on `waitpid` with `WNOHANG` and counts the children it actually reaped, which is the number `children_exited` that later drives the trap.
Reaped statuses land in the job table; when an asynchronous job is finally deleted its last pid and status move into the `bgpids` ring, which is what a late `wait "$pid"` consults.
The `wait` builtin never talks to the kernel about a pid that is already dead: it reads the table first, then the ring, and only blocks in `waitpid` for a job that is still running.

## How it works

### Layer 1: what the kernel gives the shell

- A child that exits stays a zombie until its parent calls `wait`, `waitpid`, or `waitid` (Linux man-pages `wait(2)`, NOTES).
  The zombie holds a process-table slot, so enough of them stop `fork` from succeeding (same page).
- The kernel generates `SIGCHLD` when a child terminates, and also when it stops or continues unless the handler was installed with `SA_NOCLDSTOP` (POSIX.1-2024 `sigaction`, `SA_NOCLDSTOP`; `sigaction(2)`).
- Standard signals do not queue: if several arrive while the signal is blocked, one instance is pending and the handler runs once (Linux man-pages `signal(7)`, "Queueing and delivery semantics for standard signals").
  This is the single fact that makes a `SIGCHLD` count meaningless.
- POSIX therefore expects applications that catch `SIGCHLD` to call `waitpid` with `WNOHANG` repeatedly from the handler until it returns zero (POSIX.1-2024 `sigaction`, RATIONALE).
  The `waitpid` rationale describes an implementation that discards a pending `SIGCHLD` whenever a wait call returns that child, which would make signals countable (POSIX.1-2024 `waitpid`, RATIONALE).
  That is an option for implementations, not a requirement for applications to rely on: Linux documents that standard signals do not queue, and the lab measured one handler call for five exits on macOS.
- Setting `SIGCHLD` to `SIG_IGN` or `SA_NOCLDWAIT` changes the contract: terminated children do not become zombies, and `wait` blocks until all children are gone and then fails with `ECHILD` (`wait(2)`, NOTES; POSIX.1-2024 `waitpid`, APPLICATION USAGE).
  In Linux this is implemented in `do_notify_parent` in `kernel/signal.c`, which sets `autoreap` when the parent's action is `SIG_IGN` or has `SA_NOCLDWAIT` (Linux master, fetched 2026-11).
  Shells install their own handler (bash `initialize_job_control` ends with `set_signal_handler (SIGCHLD, sigchld_handler)`, dash forces `S_CATCH` for `SIGCHLD` in `trap.c`, mksh's init comment reads "Make sure SIGCHLD isn't ignored"), so an inherited ignore does not reach a script; a C helper that sets `SIG_IGN` and then runs `waitpid` does lose every status.

### Layer 2: what the standard requires of the shell

- An asynchronous AND-OR list runs in a subshell, its pid becomes known in the shell execution environment, and `$!` holds the pid of the most recent one (POSIX.1-2024 XCU 2.9.3.1 and 2.5.2).
  Its exit status as a command is zero; the real status is available only through `wait` (XCU 2.9.3.1, "Exit Status").
- The pid stays known until it is waited for, until `jobs` reports it (job-control jobs), or, for a non-job background command, until another asynchronous list starts before `$!` was expanded; the implementation need not retain more than `{CHILD_MAX}` entries (XCU 2.9.3.1).
  `{CHILD_MAX}` has a minimum acceptable value of `_POSIX_CHILD_MAX`, which is 25 (POSIX.1-2024 XBD `limits.h`).
- `wait` with no operands waits for all known pids and exits 0; with operands it returns the status of the last operand; an unknown pid is treated as exited with 127; once a known pid has been successfully waited for it is removed from the known list and its background job is removed from the job list (POSIX.1-2024 XCU `wait`).
- A subshell has its own environment, so `(wait)`, `nohup wait`, and `find -exec wait` return at once because they know no pids (XCU `wait`, APPLICATION USAGE; XCU 2.13).
- The rationale gives the shell permission to drop the status of any process whose pid the script cannot obtain, to remember only `{CHILD_MAX}` of them, and says a successful `wait` with no operands discards the status of all asynchronous lists (XCU `wait`, APPLICATION USAGE).
  It also warns that a loop that references `$!` for every job it starts "causes the shell to monitor all of the jobs started until the script terminates or runs out of memory" unless the script occasionally waits (XCU `wait`, RATIONALE).
- When a signal with a trap arrives while the shell is in `wait`, `wait` returns immediately with a status above 128 and the trap runs right after; in a foreground command the trap waits until the command finishes (XCU 2.12).
  POSIX.1-2024 does not single out `SIGCHLD`, and the standard `wait` has no options: `-n`, `-f`, and `-p` are extensions, and the standard lists a variable-name option only as a future direction (XCU `wait`, FUTURE DIRECTIONS).
- POSIX.1-2024 added a separate section for job control, XCU 2.11, which defines job-control background jobs, suspended jobs, and the messages an interactive shell writes when a background job completes (immediately with `set -b`, otherwise before the next prompt).

### Layer 3: bash's data structures

Everything below is `bash-5.3` `jobs.c` and `jobs.h` unless named otherwise.
The measured binary is bash 5.3.20, and of the 20 official patches only bash53-001, bash53-005, and bash53-010 touch `jobs.c` or `trap.c`, none changing a path described here: 001 narrows the POSIX-mode ring lookup of `wait -n` to the named pids, 005 clears the trapped flag when a subshell restores a default disposition, and 010 stops the bare-`wait` loop from treating a stale `ECHILD` as a reason to mark every job dead (patches read from https://mirrors.kernel.org/gnu/bash/bash-5.3-patches/).

| Object | What it is | Where |
|---|---|---|
| `PROCESS` | one child: `pid`, raw `WAIT status`, `running` (`PS_DONE`, `PS_RUNNING`, `PS_STOPPED`), `command` text, linked in a circular chain | `jobs.h` `struct process` |
| `JOB` | one pipeline: the chain, `pgrp`, `state` (`JRUNNING`, `JSTOPPED`, `JDEAD`, `JMIXED`), `flags` (`J_FOREGROUND`, `J_NOTIFIED`, `J_JOBCONTROL`, `J_ASYNC`, `J_WAITING`, ...), working directory, cleanup hook | `jobs.h` `struct job` |
| `jobs` | the array of `JOB *`; slot index plus one is the job number `%n` | `jobs.c` |
| `js` | `struct jobstats`: `c_childmax`, `c_living`, `c_reaped`, `c_injobs`, `c_totforked`, `c_totreaped`, `j_jobslots`, `j_lastj`, `j_firstj`, `j_njobs`, `j_ndead`, `j_current`, `j_previous` | `jobs.h` |
| `bgpids` | ring buffer of `struct pidstat` (pid, 8-bit status, hash chain links) plus the hash table `pidstat_table` | `jobs.c` |
| `last_asynchronous_pid` | the pid that `$!` expands to | `jobs.c`, set in `make_child` |

The ring and the table are two views of the same thing.
`bgp_add` takes the next ring slot (`bgp_getindex`), first clearing whatever pid the slot previously held (`pshash_delindex`), and links the new entry at the head of its hash bucket (`pid * 0x9e370001UL % PIDSTAT_TABLE_SZ`).
The ring supplies the order POSIX needs ("the last `CHILD_MAX` processes"), and the hash supplies O(1) lookup; the comment above `bgp_resize` says so in nearly those words.
`bgp_resize` grows the ring from `BGPIDS_TABLE_SZ` (512) by doubling until it holds at least `c_childmax` entries, capped at `MAX_CHILD_MAX` (32768).

`c_childmax` comes from `set_maxchild`, called at the end of `initialize_job_control`: it asks `sysconf (_SC_CHILD_MAX)` through `getmaxchild` (`lib/sh/oslib.c`), falls back to `MAX_CHILD_MAX` when the limit is unlimited and to `DEFAULT_CHILD_MAX` (4096) when it is unknown, and a script can raise (never lower) it by assigning `CHILD_MAX`, because the variable's hook `sv_childmax` calls `set_maxchild` and the function clamps the result to at least the system value.

### Layer 4: how a job gets into the table

1. `execute_cmd.c` decides to fork (see [[The-Fork-Decision-and-Exec-Optimization]]) and calls `make_child`.
2. `make_child` blocks `SIGCHLD`, `SIGINT`, and `SIGTERM`, then forks.
   On `EAGAIN` it unblocks, calls `waitchld (-1, 0)` to reap zombies that may be eating the process table, prints `fork: retry`, sleeps 1 s, and doubles the sleep while it is below `FORKSLEEP_MAX` (16); that is sleeps of 1, 2, 4, and 8 seconds, 15 seconds in total, before the failure is final.
   A final failure kills the processes of the current pipeline and aborts to top level with `EX_NOEXEC` (`make_child`).
3. In the child, with job control on, `setpgid` puts the process in the pipeline's group before anything else, as POSIX requires; the first child's pid becomes `pipeline_pgrp`.
4. In the parent, `add_process` appends a `PROCESS` to `the_pipeline`, `last_asynchronous_pid` is set when the command is asynchronous, `delete_old_job (pid)` and `bgp_delete (pid)` discard any stale entry for a recycled pid, `js.c_living` is incremented, and only then is the signal mask restored.
   A pipeline keeps `SIGCHLD` blocked until every stage is created (the comment in `make_child` points at `execute_pipeline`), so the table cannot see a half-built job.
5. `stop_pipeline` turns `the_pipeline` into a `JOB`.
   It first calls `cleanup_dead_jobs`, then picks a slot.
   An interactive shell scans from the end of the array backward and takes the slot after the highest used one; a non-interactive shell scans forward from `j_lastj + 1` for the first free slot and does not wrap.
   When a non-interactive shell (or any subshell) fills `MAX_JOBS_IN_ARRAY` (4096) slots it calls `compact_jobs_list` to reap dead jobs and repack; otherwise the array grows by `JOB_SLOTS` (8).
   The new job gets `J_FOREGROUND` or, for `&`, `J_ASYNC`, and `J_JOBCONTROL` when job control is on.

The table exists even when job control is off.
`initialize_job_control` sets `job_control = 0` for a non-interactive shell, but `make_child` still runs `add_process` ("Place all processes into the jobs array regardless of the state of job_control") and the handler is installed either way.
What job control adds is process groups, `WUNTRACED` and `WCONTINUED` in `waitchld`, terminal ownership, and the user-visible `%n` machinery; it is not what makes `wait` work.

A bash built without `JOB_CONTROL` compiles `nojobs.c` instead, a simpler child list, and `wait.def` then offers only `wait [pid ...]` without `-f`, `-n`, or `-p` (bash-5.3 builtins/wait.def, the `$DEPENDS_ON !JOB_CONTROL` variant).

### Layer 5: reaping, `sigchld_handler` and `waitchld`

`sigchld_handler` is a few lines: save `errno`, increment `sigchld`, and, unless `queue_sigchld` is non-zero, call `waitchld (-1, 0)` (bash-5.3 jobs.c, sigchld_handler).
`waitchld` is the engine, and both the handler and the foreground wait path call it (bash-5.3 jobs.c, waitchld):

1. Pick `waitpid` flags: `WUNTRACED|WCONTINUED` only when job control is on and this is not a subshell, plus `WNOHANG` when invoked from the handler (`sigchld` non-zero) or non-blocking.
2. Call `waitpid (-1, &status, flags)`.
   On `ECHILD` return -1 (or stop if something was already reaped); on `EINVAL` with `WCONTINUED` clear that flag and retry (a run-time fix for a glibc problem, per the comment).
3. For each pid returned, `find_process (pid, 1, &job)` locates the `PROCESS`.
   A pid with no record (a command-substitution child, for example) is counted and dropped.
   Otherwise `child->status` and `child->running` are set, `js.c_reaped` and `js.c_totreaped` move, and `set_job_status_and_cleanup (job)` recomputes the job: still running if any member runs, `JSTOPPED` if none runs but one is stopped, otherwise `JDEAD` with `js.j_ndead` incremented and the optional cleanup hook called once.
4. Loop while `waitpid` keeps returning pids (`while ((sigchld || block == 0) && pid > 0)`).
5. After the loop: update the current job, run or queue the `SIGCHLD` trap, and, if the shell is interactive with `set -b`, call `notify_of_job_status (-1)` from this very context.

Because the handler itself runs this code, the table must be protected from re-entry.
Two mechanisms do it: `BLOCK_CHILD` and `UNBLOCK_CHILD` wrap every table walk with a `sigprocmask` on `SIGCHLD`, and `queue_sigchld` makes the handler a no-op that only bumps `sigchld`, with `UNQUEUE_SIGCHLD` replaying one `waitchld (-1, 0)` afterward if a signal was missed.
That is careful engineering, but it is not async-signal-safe by the POSIX list (the handler walks and mutates linked structures and, in `set -b` mode, prints), which is why the `CHANGES` file records `SIGCHLD` fixes release after release; see Pitfalls and [[Deferred-Traps-and-Signal-Safety]], which covers the deferred-trap discipline this handler departs from.
Examples from the bash-5.3 `CHANGES` file: bash-2.04 "Fixed a bug that could cause a core dump if a SIGCHLD was received while performing an assignment statement using command substitution"; bash-4.2 "Fixed a bug that caused an arriving SIGCHLD to interrupt output functions like those invoked by echo or printf"; bash-4.3 "Worked around a kernel problem that caused SIGCHLD to interrupt open(2) on a FIFO used for process substitution, even if the SIGCHLD handler was installed with the SA_RESTART flag"; bash-5.1-beta "Make sure SIGCHLD is blocked in all cases where waitchld() is not called from a signal handler".

### Layer 6: waiting, the `wait` builtin and `wait_for`

- A foreground command goes through `wait_for (pid, flags)`.
  It blocks `SIGCHLD`, sets `queue_sigchld = 1`, and loops `waitchld (pid, 1)`, which is a blocking `waitpid (-1, ...)`, until the job is no longer `RUNNING`.
  It waits for any child, not the one pid, so the status of every other child that dies in the meantime is recorded as a side effect; this is the property POSIX's rationale asks of `wait` ("so that the status information of other processes is not consumed").
- `wait_builtin` (`builtins/wait.def`) parses `-fnp:`, checks for pending traps first, and then dispatches.
  With no operands it calls `wait_for_background_pids`, which loops over the table waiting for the last pid of each running non-foreground job, warns about stopped jobs, then calls `mark_dead_jobs_as_notified (1)`, `cleanup_dead_jobs ()`, and `bgp_clear ()`, and returns 0 regardless of any child's status.
- With a pid operand it calls `wait_for_single_pid`: `find_pipeline` in the table, else `bgp_search` in the ring, else error 257 mapped to status 127 with `wait: pid N is not a child of this shell`.
  If the job is dead it sets `J_NOTIFIED`; in POSIX mode it also calls `cleanup_dead_jobs ()` and `bgp_delete (pid)` so that the status is gone after the first wait, and outside POSIX mode the ring entry survives, which is why a second `wait` returns the same status.
- With a `%` job spec it calls `wait_for_job`.
- `wait -n` (`wait_for_any_job`) first returns an already-dead, un-notified job, then (in POSIX mode only) a ring entry, then blocks.
  Patch bash53-001 (5.3.1) makes the POSIX-mode ring lookup skip `wait -n` calls that name pid operands.
  The option arrived in bash 4.3, `-f` in 5.0, `-p VAR` and list arguments for `-n` in 5.1, and process-substitution results in 5.3 (bash `NEWS`).
- A bare `wait` has one subtle exemption: `mark_dead_jobs_as_notified (1)` skips a dead job when the shell is non-interactive and `find_last_pid (i, 0) == last_asynchronous_pid`.
  The job that `$!` currently names is therefore kept across a bare `wait`, matching POSIX's remark that a shell must at most keep the last asynchronous list; the lab shows it (`bare-last` versus `bare-forget`).

### Layer 7: the `SIGCHLD` trap

- `waitchld` counts `children_exited` (every reaped pid that is not a mere continue).
  When `SIGCHLD` is trapped it either queues the trap (`queue_sigchld_trap (children_exited)` adds the count to `pending_traps[SIGCHLD]`) or, when the shell is inside the `wait` builtin and not in POSIX mode, runs `run_sigchld_trap` immediately with the jobs list frozen so the action cannot delete jobs.
- The trap runs in a script only since bash 5.0.
  Up to bash 4.4 the test in `waitchld` reads `if (job_control && children_exited && ...)` (bash-3.2.57 `jobs.c` has the same `job_control &&` gate), and `initialize_job_control` sets `job_control = 0` in a non-interactive shell, so a script's `CHLD` trap never ran; the 5.0 `NEWS` lists "The SIGCHLD trap is run once for each exiting child process even if job control is not enabled when the shell is in Posix mode", and the 5.0 and 5.3 sources have no `job_control` term in that test, which matches the 6 runs measured outside POSIX mode.
  With `set -m` the same script runs the trap 6 times in both macOS `/bin/bash` 3.2.57 and a bash 4.4.0 built from the release tarball (measured 2026-11-28).
- `run_sigchld_trap (nchild)` executes the trap string `nchild` times with `parse_and_execute`, after replacing the trap with a sentinel so it cannot recurse, and saves and restores `last_command_exit_value`, `last_made_pid`, and `the_pipeline`.
  This loop is the reason the lab sees 6 runs for 6 exits in bash 5.3.
- Foreground behavior follows POSIX 2.12: the trap runs after the foreground command ends, never inside it.
- Interrupting `wait` for a trapped `SIGCHLD` is POSIX mode only since bash 4.1 (`NEWS`), and the code agrees: `wait_builtin` ignores a pending `SIGCHLD` unless `posixly_correct`, and in `waitchld` the POSIX branch sets `wait_signal_received = SIGCHLD` and longjmps out, giving a status of 128 plus the signal number.
  On this Mac that is 148 (`SIGCHLD` is 20 on macOS, where `kill -l 20` prints `CHLD`, and 17 on Linux x86 and ARM, per `signal(7)`).

### Layer 8: how other shells differ in structure

| Shell | Table | Reaping | Source evidence |
|---|---|---|---|
| dash | `jobtab`, an array of `struct job` grown 4 at a time by `growjobtab`; no saved-status ring | `SIGCHLD` is always caught (`S_CATCH`); the handler `onsig` only sets `gotsigchld`, and marks a trap pending only when `trap[SIGCHLD]` is set; `waitproc` does a non-blocking `wait3` and then `sigsuspend`, so `wait` is promptly interruptible | `jobs.c` `makejob`, `growjobtab`, `dowait`, `waitproc`; `trap.c` `setsignal`, `onsig` |
| BusyBox ash | same design (a dash derivative): `jobtab`, `signal_handler` setting `got_sigchld`; `wait -n` only when built with `BASH_WAIT_N` (defined as `ENABLE_ASH_BASH_COMPAT`), and that `wait -n` marks already-finished jobs as waited and blocks for the next running one | pending only when trapped, like dash | `shell/ash.c` `signal_handler`, `waitcmd` |
| zsh | `jobtab` grown by `MAXJOBS_ALLOC`, hard cap `MAX_MAXJOBS` 1000, error "job table full or recursion limit exceeded"; separate `bgstatus_list` capped at `_SC_CHILD_MAX` | `update_job` calls `dotrap (SIGCHLD)` once per job whose status changed, except the job being waited for in the foreground; `waitforpid` loops on `signal_suspend` | `Src/jobs.c` |
| mksh | job list with zombie jobs; `j_set_async` removes the oldest zombie while `nzombie > CHILD_MAX` (25 when the platform does not define it) | `j_sigchld` handler | `jobs.c` |

dash's slot reuse rule is worth knowing: `makejob` reuses a slot only when the job is done and has been waited for (and job control is off), so a loop that starts unwaited background jobs keeps one table slot per job (dash `jobs.c` `makejob`: a used slot is skipped unless the job is `JOBDONE` and `waited`, otherwise `growjobtab` adds 4; established by reading the source, since the table size is not observable from a script).
The same file's `waitcmd` finds a pid by scanning the table for a job whose last process has that pid, so a done job still in the table answers a second `wait` with its status, and a pid never seen answers 127; that explains the lab's `second=7` for dash.

## Numbers and limits

| Quantity | Value | Source and date |
|---|---|---|
| POSIX minimum for `{CHILD_MAX}` | 25 (`_POSIX_CHILD_MAX`) | POSIX.1-2024 XBD `limits.h`, fetched 2026-11 |
| `getconf CHILD_MAX` and `ulimit -u` on the test Mac | 6000 and 6000 | measured 2026-11-28, macOS 27.3 arm64 |
| bash `MAX_JOBS_IN_ARRAY` (production build) | 4096 jobs before compaction | bash-5.3 `jobs.c` |
| bash `JOB_SLOTS` growth step | 8 slots | bash-5.3 `jobs.c` |
| bash `PIDSTAT_TABLE_SZ`, `BGPIDS_TABLE_SZ` | 4096 hash buckets; ring starts at 512 entries and doubles | bash-5.3 `jobs.c`, `bgp_resize` |
| bash saved-status ring at `CHILD_MAX` 6000 | 8192 entries (512 doubled until >= 6000); about 128 KiB if each `struct pidstat` is 16 bytes (derived, 4-byte `pid_t` assumed) | derived from `bgp_resize` and `struct pidstat` |
| bash `MAX_CHILD_MAX` and `DEFAULT_CHILD_MAX` | 32768 hard cap; 4096 fallback when `sysconf` has no answer | bash-5.3 `jobs.c` `set_maxchild` |
| bash fork retry on `EAGAIN` | sleeps 1, 2, 4, 8 s (15 s) then fails | bash-5.3 `make_child`, `FORKSLEEP_MAX` 16 |
| dash job table growth | +4 slots per `growjobtab` | dash `jobs.c` |
| zsh job table cap | 1000 slots (`MAX_MAXJOBS`) | zsh `Src/jobs.c` |
| `SIGCHLD` number | 17 on Linux x86 and ARM; 20 on macOS | `signal(7)`; on the test Mac `kill -l 20` prints `CHLD`, and the lab measured a wait status of 148 |
| exit status for a child killed by `SIGTERM` | 143 in bash, zsh, dash; 271 in ksh93u+ | measured by the lab 2026-11-28; yash 399, ksh93u+m 271, and mksh, posh, BusyBox 143 measured in the shell matrix the same day |
| 5 children exit together, `SIGCHLD` handler calls | 1 | measured, `sigchld_probe coalesce-single`, macOS arm64 |
| handler reaps with one `waitpid` per call | 1 reaped, 4 zombies left | measured, same run |
| handler reaps with a `WNOHANG` loop | 5 reaped, 0 left | measured, `coalesce-loop` |
| `CHLD` trap runs for 5 children that exit together, plus the foreground `sleep` as a sixth | bash 5.3.20: 6; bash 4.4.0 (built from the release tarball): 0; bash 3.2.57: 0; dash 0.5.13.5: 1; zsh 5.9.2: 5; ksh93u+ 2012-08-01: 5; in the shell matrix bash 5.2.37: 6, ksh93u+m 1.0.10: 5, mksh R59: 1, BusyBox ash 1.37.0: 1, yash 2.58.1: 1, posh 0.14.1: 0 | measured, `sigchld-trap.sh count` |
| `wait` for a long job while a short child exits with `CHLD` trapped | returns early with 148 in dash 0.5.13.5 and in bash 5.3.20 `--posix`; waits in bash non-POSIX, zsh, ksh93u+; on Linux returns early with 145 in dash 0.5.12, mksh, and BusyBox ash and 401 in yash, and waits in bash 5.2.37, ksh93u+m, and posh | measured, `sigchld-trap.sh early` (Linux values in the shell matrix) |

Every measured row came from the lab on one machine (the Mac and the shell matrix's Docker images on it) and is not a benchmark of speed; timing in the lab is a margin (children sleep 1 s, the parent 2 s), not a measurement.
Linux `CHILD_MAX` was measured only inside the Debian 13 container, where `getconf CHILD_MAX` printed 64279 (2026-11-28).
On glibc `sysconf (_SC_CHILD_MAX)` returns the soft `RLIMIT_NPROC` limit, or -1 when it is unlimited (glibc `sysdeps/unix/get_child_max.c`), so a bare-metal host reports whatever `ulimit -u` is there and the bash ring size follows from it.

## Portability

All "measured" cells below come from running the lab on macOS 27.3 arm64 on 2026-11-28 with: bash 5.3.20 (Homebrew), bash 3.2.57 (`/bin/bash`), dash 0.5.13.5, zsh 5.9.2 (native and `--emulate sh`), and ksh93u+ 2012-08-01 (`/bin/ksh`).
Cells marked "matrix" were measured on 2026-11-28 by running the same lab scripts once in the shell matrix's Linux aarch64 images: Debian 13 (ksh93u+m 1.0.10, mksh R59 2025/04/26, posh 0.14.1, dash 0.5.12, bash 5.2.37) and Alpine 3.22 (BusyBox ash 1.37.0, yash 2.58.1, mksh R59 2020/10/31, bash 5.2.37).
In those images dash 0.5.12 and bash 5.2.37 gave the same results as dash 0.5.13.5 and bash 5.3.20 on the Mac, and both mksh builds agreed with each other.

| Shell | Second `wait $pid` after success | Bare `wait` then `wait $old_pid` | Status of a `SIGTERM`-killed child | `CHLD` trap runs for 6 near-simultaneous exits | Trapped `CHLD` makes `wait` return early | `wait -n` |
|---|---|---|---|---|---|---|
| POSIX sh (XCU `wait`, 2.12) | 127 (pid no longer known) | may be forgotten; 0 returned | greater than 128, exact value unspecified | unspecified | a trapped signal makes `wait` return > 128 (2.12), `SIGCHLD` not exempted | not in the standard |
| macOS bash 3.2.57 | saved status (7), measured; 127 in POSIX mode, measured | 127 for a job that is not `$!`, measured | 143, measured | 0 runs, measured; upstream 3.2.57 `waitchld` gates the trap on `job_control`, so the Apple build matches upstream (6 runs under `set -m`, measured) | no, measured | no (status 2), measured |
| bash 5.3.20 | saved status (7), measured; 127 with `--posix`, measured | 127 for a non-`$!` job; the `$!` job survives (6), measured | 143, measured | 6, measured | no; yes with `--posix` (148), measured | yes, status 4 with the slow job alive, measured |
| zsh 5.9.2 native | 127, measured | kept (5), measured | 143, measured | 5, measured (`update_job` skips the waited foreground job) | no, measured | no (status 127), measured |
| zsh `--emulate sh` | 127, measured | kept (5), measured | 143, measured | 5, measured | no, measured | no (status 127), measured |
| dash 0.5.13.5 | 7, measured (job still in `jobtab`) | kept (5), measured | 143, measured | 1, measured | yes (148), measured | no (status 2), measured |
| ksh93u+ 2012 | 127, measured | kept (5), measured | 271 (256 + 15), measured | 5, measured | no, measured | no (status 2), measured |
| ksh93u+m 1.0.10 | 127, matrix | kept (5), matrix | 271, matrix | 5, matrix | no, matrix | no (status 2), matrix |
| mksh R59 | 127, matrix | keeps a job that had already exited (5), matrix | 143, matrix | 1, matrix | yes (145), matrix | no (status 1), matrix |
| yash 2.58.1 | 127, matrix | forgets (127), and forgets the `$!` job too (`bare-last` 127), matrix | 399 (384 + 15), matrix | 1, matrix | yes (401, 384 + 17), matrix | no (status 2), matrix |
| posh 0.14.1 | 127, matrix | keeps a job that had already exited (5), matrix | 143, matrix | 0 (the trap never ran), matrix | no, matrix | no (status 1), matrix |
| BusyBox ash 1.37.0 | 7, matrix (job still in `jobtab`, like dash) | kept (5), matrix | 143, matrix | 1, matrix | yes (145), matrix | accepted (`BASH_WAIT_N`, which is `ENABLE_ASH_BASH_COMPAT`), but it skips jobs that already finished: status 0 only after the 3 s job ended, matrix and `ash.c` `waitcmd` |

The bare-`wait` column describes what the lab's `bare-forget` mode does: a job that exited before `wait` started and is not the `$!` job.
In bash, the `$!` job survives (`bare-last` prints `after=6` in bash 3.2.57, bash 5.3.20 with and without `--posix`, zsh, dash, and ksh93u+, and in every matrix shell except yash, which prints `after=127`).
Utilities are not in play beyond `/bin/sh -c`, `/bin/sleep`, and `kill`, whose behavior the lab does not differentiate between GNU, BSD, BusyBox, and uutils.

## Worked example

The lab is [lab](../labs/05-job-table-and-sigchld/): three shell probes, one C probe, and one bats file with 16 tests.
Every child is an external `/bin/sh` or `/bin/sleep`, so each `&` is a real fork and exec, and every probe prints `key=value` lines on standard output only.

Simplified excerpt of `wait-status.sh`, mode `twice` (what POSIX says a shell must forget):

```sh
/bin/sh -c 'exit 7' &
p=$!
wait "$p"
echo "first=$?"
wait "$p"
echo "second=$?"
```

Simplified excerpt of `sigchld-trap.sh`, mode `count` (five children exit within milliseconds while the shell is inside one foreground command):

```sh
n=0
trap 'n=$((n + 1))' CHLD
i=0
while [ "$i" -lt 5 ]; do
  /bin/sh -c '/bin/sleep 1; exit 0' &
  i=$((i + 1))
done
/bin/sleep 2
echo "traps=$n"
```

Simplified excerpt of `sigchld_probe.c`: block `SIGCHLD`, fork five children that `_exit`, sleep one second, unblock, and count.

```c
sigprocmask(SIG_BLOCK, &block, &old);
for (i = 0; i < NCHILD; i++)
  spawn_exiting_child(0);
pause_one_second();
sigprocmask(SIG_SETMASK, &old, NULL);   /* handler runs now, once */
```

Output captured by running the lab scripts on 2026-11-28 (macOS 27.3 arm64):

```text
$ sigchld_probe coalesce-single
children=5
handler_calls=1
reaped_in_handler=1
zombies_left_for_main=4
$ sigchld_probe coalesce-loop
children=5
handler_calls=1
reaped_in_handler=5
zombies_left_for_main=0
$ sigchld_probe default
exited_child_visible=yes
waitpid=pid exit=3
$ sigchld_probe ignore
exited_child_visible=ESRCH
waitpid=-1 errno=ECHILD

                       wait-status.sh twice          bare-forget    sigchld-trap.sh count
bash 5.3.20            first=7 second=7              after=127      traps=6
bash 5.3.20 --posix    first=7 second=127            after=127      traps=6
bash 3.2.57            first=7 second=7              after=127      traps=0
dash 0.5.13.5          first=7 second=7              after=5        traps=1
zsh 5.9.2              first=7 second=127            after=5        traps=5
zsh --emulate sh       first=7 second=127            after=5        traps=5
ksh93u+ 2012-08-01     first=7 second=127            after=5        traps=5
```

The 16 tests passed under bash 5.3.20, bash 3.2.57, `/bin/sh` (bash 3.2.57 in POSIX mode), dash, zsh, zsh `--emulate sh`, and ksh93u+ on the same machine before the final edit of the `CHLD` trap-count arms (now exact values per shell family), and again under bash 4.4.0 built from the release tarball after it; for the other shells the probe scripts (not the bats suite) were run once in the shell matrix's Debian 13 and Alpine 3.22 images, and their results are the "matrix" cells of the Portability table.

## Pitfalls

> [!warning] Counting children with a `CHLD` trap
> Trigger: `running=5; trap 'running=$((running - 1))' CHLD`, then start five jobs and loop `while [ "$running" -gt 0 ]; do sleep 1; done`.
> Symptom: in dash the five simultaneous exits and the loop's `sleep` produce one trap run (lab: `traps=1`), so `running` stays at 4 and the loop never ends; in macOS bash 3.2.57 and bash 4.4 the trap never ran in a script because it is gated on job control (lab: `traps=0`); in zsh the count is 5, one short of the six children, because zsh skips the job being waited for (lab: `traps=5`); in the shell matrix mksh, BusyBox ash, and yash ran it once and posh never ran it (`traps=0`).
> Fix: keep the pids and `wait` for each (`wait "$p1"; wait "$p2"`), or poll `kill -0`; never infer a count from signals, because standard signals do not queue (`signal(7)`) and POSIX does not even require a trap to run per child.

> [!warning] A second `wait $pid` does not mean the same thing in every shell
> Trigger: a helper that waits twice for the same pid, or a retry loop around `wait "$pid"`.
> Symptom: the second call returns 127 in zsh, ksh93u+, and bash `--posix` (and in ksh93u+m, mksh, yash, and posh in the shell matrix), which is what POSIX specifies (XCU `wait`: once waited for, the pid is removed from the known list), and the saved status again in bash outside POSIX mode, in dash, and in BusyBox ash (lab: `second=7`).
> Fix: capture the status on the first call (`wait "$p"; st=$?`) and never rely on a repeat; a script that must work under `sh` on macOS, where `/bin/sh` is bash in POSIX mode, gets 127.

> [!warning] A bare `wait` is a barrier that also discards statuses
> Trigger: starting several jobs, calling `wait`, then calling `wait "$pid"` for one of them to read its status.
> Symptom: `wait` returns 0 even when a job failed, and the later `wait "$pid"` returns 127 in bash for every job except the one `$!` still names, and in yash for every job including that one (lab: `after=127` in bash and yash, `after=5` in dash, zsh, ksh93u+, and, in the shell matrix, ksh93u+m, mksh, posh, and BusyBox ash).
> Fix: collect statuses with `wait "$pid"` per job first, or use `wait -n` where it exists, and treat the bare form only as "block until quiet"; POSIX itself says a successful bare `wait` discards the statuses (XCU `wait`, APPLICATION USAGE).

> [!warning] Referencing `$!` in an endless loop
> Trigger: `while :; do job & echo "started $!"; sleep 60; done` with no `wait`.
> Symptom: the POSIX rationale for `wait` describes this exact script and says the shell "monitors all of the jobs started until the script terminates or runs out of memory"; bash caps its saved statuses at `CHILD_MAX` (the `bgpids` ring) but keeps unreaped dead jobs in the table until they are cleaned, and dash's `makejob` reuses only waited slots (source reading of `jobs.c`).
> Fix: `wait` for finished jobs periodically, or hand the loop to a supervisor; do not rely on the shell to bound it.

> [!warning] `wait` returns early with a status above 128 and the job still running
> Trigger: `trap ... CHLD` in dash, BusyBox ash, mksh, or yash, or in bash 5.3 with `set -o posix`, while another child exits during `wait "$long"`.
> Symptom: `wait` returns 148 (macOS) or 145 (Linux; 401 in yash, measured in the shell matrix) immediately, `kill -0 "$long"` still succeeds, and a script that treats a non-zero status as failure aborts a healthy job (lab: `status=148 long=alive`).
> Fix: after any `wait` that returns more than 128, test `kill -0 "$pid"` and wait again; or avoid `trap ... CHLD` entirely.

> [!warning] Ignoring `SIGCHLD` outside the shell loses statuses
> Trigger: a C, Python, or daemon parent sets `SIGCHLD` to `SIG_IGN` (or `SA_NOCLDWAIT`) and later runs `waitpid` on a child it forked.
> Symptom: children never become zombies, `waitpid` fails with `ECHILD` (lab: `waitpid=-1 errno=ECHILD`, `kill(pid, 0)` already `ESRCH`), and the exit status is gone; Linux man-pages record that historical BSD and System V behavior differ here, so only catching `SIGCHLD` and calling `wait` is fully portable (`sigaction(2)`, HISTORY).
> Fix: leave `SIGCHLD` at default or catch it; the shell protects its own scripts by installing its handler, so this bites the program that launches the shell.

> [!warning] Zombie accumulation under a PID-1 shell, and `fork` retry stalls
> Trigger: a container whose PID 1 is a shell script that does not reap orphans, or a script that forks until the process table is full.
> Symptom: reparented orphans stay zombies and eventually `fork` returns `EAGAIN`; bash prints `fork: retry: Resource temporarily unavailable` and sleeps 1, 2, 4, then 8 seconds before failing, so the script appears hung for 15 seconds (`make_child`).
> Fix: run a real init as PID 1 (the tini README says it exists to reap zombies and notes zombies are re-parented to it when it is PID 1), bound concurrency, and reap with `wait`; see [[Zombies-and-Orphans]].

> [!warning] Waiting in the wrong execution environment
> Trigger: `( wait )`, `cmd | while read x; do wait; done`, or `$(wait)`.
> Symptom: `wait "$p"` returns 127 immediately in a subshell for a parent's child (lab: `in-subshell=127`, `in-parent=0`) because a subshell starts with no known pids (POSIX.1-2024 XCU 2.13, `wait` APPLICATION USAGE).
> Fix: wait in the shell that forked the child, or have the subshell fork and wait for its own children.

> [!warning] Diagnostics from waited, signaled children differ by release
> Trigger: `wait "$p"` for a child killed by a signal in a non-interactive script.
> Symptom: bash 3.2.57 printed a `Terminated: 15` line to stderr for it while bash 5.3.20 did not in the same script (measured by hand during the research, and the shell matrix has also seen bash 3.2 print such a notice when a lab kills its own job); `notify_of_job_status` suppresses `SIGINT` and trapped signals only, and `wait_for_single_pid` sets `J_NOTIFIED` on a dead job it just waited for, which is the 5.3 path.
> Fix: do not parse the shell's stderr; read the status.

## Security and robustness

- PID reuse is the main hazard: a pid read from `$!` is only safe to `kill` while the job is unreaped.
  bash defends its own table by calling `delete_old_job (pid)` and `bgp_delete (pid)` for every new child ("new process, discard any saved status") and, on systems that recycle pids, setting `last_asynchronous_pid` to 1 on a collision.
  Scripts should `wait` first or use a job spec (`kill %1`) while the shell still owns the process group.
- `wait "$untrusted"` is a parsing decision, not just a number: bash treats an operand that starts with a digit as a pid and one that starts with `%` as a job spec (`wait.def`), so validate that the value is all digits before passing it.
- Process-table exhaustion is a denial of service for the whole user: `CHILD_MAX` and `RLIMIT_NPROC` are per user, and zombies count against the table (`wait(2)`, NOTES).
  Bound fan-out explicitly and reap as you go.
- Signal-handler discipline has a security history.
  OpenSSH `sshd` was assigned CVE-2024-6387, a regression of CVE-2006-5051, for "a race condition which can lead sshd to handle some signals in an unsafe manner", triggerable by an unauthenticated remote attacker who fails to authenticate within a set time period (NVD description), and sendmail 8.13.x before 8.13.6 had a signal-handler race (CVE-2006-0058) that allowed remote code execution by triggering timeouts that interrupt the `setjmp` and `longjmp` calls (both records fetched from NVD, 2026-11).
  bash's `SIGCHLD` handler is a production example of a handler that does real work, kept correct by blocking and queueing rather than by being async-signal-safe, which is why edits there need care.
- Exit statuses above 128 are ambiguous: `wait` cannot tell exit code 143 from `SIGTERM` (POSIX.1-2024 XCU `wait`, APPLICATION USAGE), so a script that must distinguish them should not rely on `$?` alone.
- A utility the shell runs inherits the traps the shell had ignored as ignored (POSIX.1-2024 XCU 2.13), so an inherited ignore of a signal in a non-shell parent is a property of that parent's design, not something a script can repair.

## The principal's view

The decision is whether the control plane for concurrent work is the shell or something else.
A shell is appropriate for a handful of children whose statuses you read with `wait "$pid"` right after you start them; it is the wrong tool once you need a bounded pool, retries with backoff, per-task timeouts, or a cancellation tree.

- Use per-pid `wait` in start order for fan-out and fan-in; it is POSIX, it keeps every status you referenced through `$!`, and it fails closed (127) when you hold a stale pid.
- Use `wait -n` only when the script is explicitly bash 4.3 or later (or another shell that provides it), and say so in the shebang and the docs; it is not in POSIX.1-2024, ksh93u+ and zsh 5.9.2 did not accept it in the lab, dash, mksh, yash, and posh reject it, and BusyBox ash accepts it but ignores jobs that had already finished.
- Never use `trap ... CHLD` for accounting, scheduling, or progress counting.
  The kernel does not queue the signal, dash runs the trap once for many exits, zsh counts one fewer, and bash 3.2.57 on macOS and posh did not run it in the lab.
  The only portable uses are "wake up and look at the table".
- The trade-off is simplicity against throughput: sequential `wait` serializes your reads and head-of-line blocks on the slowest child, while a bounded pool built from `xargs -P` or a language runtime keeps cores busy.
  The downside of leaving the shell is a second language, a second set of signal semantics, and a harder bootstrap story.
- Use a real supervisor (systemd, a process manager, or a Go or Python program with a child watcher) when the work must survive the shell, restart, or be observed.
  Use [[How-to-Write-a-Shell]] if you are implementing job control yourself: the data structure to copy is a small table of pipelines with a saved-status ring bounded by `CHILD_MAX`, a handler that only loops on `waitpid (-1, ..., WNOHANG)`, and everything else deferred.
- Debugging stance: when a script hangs in `wait`, check for a stale pid (127), a subshell, a trap-induced early return (status above 128 with the job alive), and an ignored `SIGCHLD` in the parent, in that order.

## Interview questions

> [!question] L5: What does `wait` with no operands return, and what does it do to the statuses of finished background jobs?
>
> > [!success]- Answer
> > It waits for all known children and returns 0, regardless of how any of them exited.
> > POSIX.1-2024 says a successful `wait` with no operands discards the status of all asynchronous lists, and in practice bash and yash then answer 127 to `wait "$pid"` for those pids, while dash, zsh, ksh93, and BusyBox ash still return the status (mksh and posh keep it only for a job that had already exited when the bare `wait` started).
> > bash keeps the one job that `$!` currently names; yash does not.
> >
> > Follow-up: how would you collect every status safely?

> [!question] L5: Predict the output of this script under bash, bash `--posix`, and dash.
> ```sh
> /bin/sh -c 'exit 7' &
> p=$!
> wait "$p"; echo "first=$?"
> wait "$p"; echo "second=$?"
> ```
>
> > [!success]- Answer
> > All three print `first=7`.
> > POSIX says a waited pid is no longer known, so `second=127` under bash `--posix` (and under zsh and ksh93u+, measured).
> > Plain bash and dash print `second=7`, because bash keeps the status in its `bgpids` ring outside POSIX mode and dash leaves the finished job in its `jobtab`.
> >
> > Follow-up: which of the two behaviors is the bug?

> [!question] L5: Why does `wait` in `( wait )` return immediately?
>
> > [!success]- Answer
> > A subshell is a duplicate execution environment with no known child pids, because the pids belong to the parent's environment (POSIX.1-2024 XCU 2.13).
> > POSIX's `wait` page lists `(wait)`, `nohup wait`, and `find . -exec wait` as examples that return at once.
> >
> > Follow-up: what does `wait "$p"` return in the subshell for a parent's child?

> [!question] L6: Debug this script, which hangs under dash and never finishes under macOS `/bin/sh`.
> ```sh
> running=5
> trap 'running=$((running - 1))' CHLD
> i=0
> while [ "$i" -lt 5 ]; do /bin/sleep 1 & i=$((i + 1)); done
> while [ "$running" -gt 0 ]; do /bin/sleep 1; done
> ```
>
> > [!success]- Answer
> > The script treats a signal as a counter, but `SIGCHLD` does not queue.
> > In dash five simultaneous exits plus the loop's own `sleep` run the trap once, so `running` stalls at 4.
> > On macOS bash 3.2.57 (`/bin/sh`) the trap does not run in a script at all, because bash up to 4.4 gates it on job control.
> > Fix: save the pids and `wait` for each, or poll with `kill -0`.
> >
> > Follow-up: why does bash 5.3 happen to print the "right" count, and why is that still not safe to rely on?

> [!question] L6: Why does a handler that calls `waitpid` once per `SIGCHLD` leak zombies?
>
> > [!success]- Answer
> > Because five exits can produce one pending `SIGCHLD`; the lab shows `handler_calls=1` and one reaped child, leaving four zombies.
> > The handler must loop on `waitpid (-1, &status, WNOHANG)` until it returns 0, which is what POSIX.1-2024 recommends and what bash's `waitchld` does.
> >
> > Follow-up: what must the handler save and restore around that loop?

> [!question] L6: How does bash let `wait "$pid"` succeed for a child that exited long ago?
>
> > [!success]- Answer
> > While the job is in `jobs`, `find_pipeline` finds its `PROCESS` and the stored status.
> > When an asynchronous job is deleted, `delete_job` calls `bgp_add (pid, status)` to copy the last pid and status into the `bgpids` ring, which holds at least `CHILD_MAX` entries and is indexed by a hash of the pid.
> > `wait_for_single_pid` looks in the table, then the ring (`bgp_search`), and in POSIX mode deletes the ring entry after use.
> >
> > Follow-up: what bounds the ring, and what happens to pids beyond it?

> [!question] L6: When does `wait` return early because of a `SIGCHLD` trap, and how should a script defend against it?
>
> > [!success]- Answer
> > POSIX 2.12 says a trapped signal makes `wait` return above 128 at once.
> > dash and BusyBox ash do it for `SIGCHLD` (dash: `onsig` marks the trap pending, `waitcmd` returns `128 + pending_sig`), mksh and yash do too in the shell matrix, and bash does it only in POSIX mode since 4.1; zsh, ksh93u+, ksh93u+m, and posh did not in the lab.
> > Defend by checking `kill -0 "$pid"` after any status above 128 and waiting again.
> >
> > Follow-up: what status does an early return report on macOS and on Linux?

> [!question] L7+: Design a shell script that runs 10,000 short tasks with at most 16 in flight and reports every failure.
>
> > [!success]- Answer
> > Per-pid `wait` is the only status-safe POSIX primitive, so keep a small array or file of in-flight pids and wait for the oldest before starting a new task once 16 are running.
> > That head-of-line blocks on the slowest task; `wait -n` removes it but ties you to bash 4.3 or later, and bash 5.1 added `wait -p` to learn which pid finished.
> > Do not use a `CHLD` trap to release slots: coalescing makes the count unreliable.
> > Beyond a few hundred tasks, or with timeouts and retries, a worker pool in a real language or `xargs -P` is the better design.
> >
> > Follow-up: how does the answer change if the tasks must survive the shell exiting?

> [!question] L7+: Write down what a SIGCHLD handler in a C supervisor must and must not do, and say where bash's own handler departs from it.
>
> > [!success]- Answer
> > Save and restore `errno`, loop on `waitpid (-1, ..., WNOHANG)` until it returns 0, touch only async-signal-safe state, and defer any real work to the main loop (the self-pipe or `signalfd` pattern).
> > Do not assume one signal per child, and do not rely on `SA_NOCLDWAIT` if you need statuses.
> > bash's `sigchld_handler` calls `waitchld`, which mutates the job table and can run notification code; it stays correct by blocking `SIGCHLD` around every table walk (`BLOCK_CHILD`) and by `queue_sigchld`, and the `CHANGES` file shows a long tail of fixes.
> >
> > Follow-up: what would you change to make that path async-signal-safe?

## Related

Prerequisites: [[The-Fork-Decision-and-Exec-Optimization]]

Next: [[Deferred-Traps-and-Signal-Safety]]

See also: [[Command-Execution-in-execute_cmd-c]], [[How-to-Write-a-Shell]], [[Debugging-Bash-with-lldb]], [[Building-Bash-from-Source]], [[Zombies-and-Orphans]], [[Exit-Status-and-Wait-Status]], [[Signals-Dispositions-Masks-and-Delivery]], [[Async-Signal-Safety]], [[Job-Control-Signals]], [[fg-bg-jobs-and-the-Foreground-Process-Group]], [[Processes-fork-exec-and-wait]], [[BusyBox-ash]], [[mksh]], [[Dash-and-Bashisms]]

Across the vault: [[Rebuild-a-Minimal-Shell-With-Job-Control]].

## Further reading

- POSIX.1-2024 XCU `wait` (https://pubs.opengroup.org/onlinepubs/9799919799/utilities/wait.html): the normative statement of known pids, the 127 rule, and the rationale about `CHILD_MAX` and `$!`.
- POSIX.1-2024 XCU 2.9.3.1, 2.11, 2.12, 2.13 (https://pubs.opengroup.org/onlinepubs/9799919799/utilities/V3_chap02.html): asynchronous lists, job control, trap interaction with `wait`, and subshell environments.
- POSIX.1-2024 `waitpid` and `sigaction` (https://pubs.opengroup.org/onlinepubs/9799919799/functions/waitpid.html and https://pubs.opengroup.org/onlinepubs/9799919799/functions/sigaction.html): the `WNOHANG` loop idiom, `SA_NOCLDWAIT`, and why `SIGCHLD` counts are not guaranteed.
- GNU bash 5.3 source, `jobs.c`, `jobs.h`, `builtins/wait.def`, `trap.c`, `CHANGES`, `NEWS` (https://mirrors.kernel.org/gnu/bash/bash-5.3.tar.gz): the implementation this note reads.
- dash `jobs.c` and `trap.c` (https://git.kernel.org/pub/scm/utils/dash/dash.git/plain/src/jobs.c): the minimal table-and-flag design.
- zsh `Src/jobs.c` (https://raw.githubusercontent.com/zsh-users/zsh/master/Src/jobs.c): the `bgstatus_list` comment explains the same CHILD_MAX trade-off in prose.
- Linux `signal(7)`, `sigaction(2)`, `wait(2)` (https://man7.org/linux/man-pages/man7/signal.7.html): standard signals do not queue, zombie semantics, and `SIG_IGN` auto-reaping.
- Linux `kernel/signal.c`, `do_notify_parent` (https://raw.githubusercontent.com/torvalds/linux/master/kernel/signal.c): where the kernel decides to auto-reap.
- NVD records for CVE-2024-6387 and CVE-2006-0058 (fetched from https://services.nvd.nist.gov/rest/json/cves/2.0): real cost of unsafe signal handlers.
- tini README (https://raw.githubusercontent.com/krallin/tini/master/README.md): why a container needs an init that reaps.
