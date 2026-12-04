---
type: concept
track: [sde, distinguished]
level:
status: solid
last_reviewed:
sources:
  - "https://pubs.opengroup.org/onlinepubs/9799919799/utilities/V3_chap02.html"
  - "https://pubs.opengroup.org/onlinepubs/9799919799/utilities/kill.html"
  - "https://pubs.opengroup.org/onlinepubs/9799919799/utilities/wait.html"
  - "https://pubs.opengroup.org/onlinepubs/9799919799/utilities/nohup.html"
  - "https://pubs.opengroup.org/onlinepubs/9799919799/functions/kill.html"
  - "https://pubs.opengroup.org/onlinepubs/9799919799/functions/exec.html"
  - "https://pubs.opengroup.org/onlinepubs/9799919799/functions/_Exit.html"
  - "https://pubs.opengroup.org/onlinepubs/9799919799/basedefs/V1_chap11.html"
  - "https://mirrors.kernel.org/gnu/bash/bash-5.3.tar.gz"
  - "https://git.kernel.org/pub/scm/utils/dash/dash.git/tree/src/jobs.c"
  - "https://git.kernel.org/pub/scm/utils/dash/dash.git/tree/src/trap.c"
  - "https://git.kernel.org/pub/scm/utils/dash/dash.git/tree/src/eval.c"
  - "https://git.kernel.org/pub/scm/utils/dash/dash.git/tree/src/main.c"
  - "https://github.com/coreutils/coreutils/blob/master/src/timeout.c"
  - "https://github.com/torvalds/linux/blob/master/kernel/signal.c"
  - "https://github.com/torvalds/linux/blob/master/kernel/pid.c"
  - "https://github.com/krallin/tini/blob/master/src/tini.c"
  - "https://man7.org/linux/man-pages/man7/signal.7.html"
  - "https://man7.org/linux/man-pages/man7/pid_namespaces.7.html"
  - "https://man7.org/linux/man-pages/man2/prctl.2.html"
  - "https://man.archlinux.org/man/PR_SET_PDEATHSIG.2const.en.raw"
  - "https://man.archlinux.org/man/PR_SET_CHILD_SUBREAPER.2const.en.raw"
  - "https://man7.org/linux/man-pages/man2/pidfd_send_signal.2.html"
  - "https://man7.org/linux/man-pages/man2/pidfd_open.2.html"
  - "https://man7.org/linux/man-pages/man5/systemd.kill.5.html"
  - "https://man7.org/linux/man-pages/man5/systemd-system.conf.5.html"
  - "https://man7.org/linux/man-pages/man5/proc_sys_kernel.5.html"
  - "https://www.kernel.org/doc/html/latest/admin-guide/cgroup-v2.html"
  - "https://github.com/torvalds/linux/blob/v5.14/Documentation/admin-guide/cgroup-v2.rst"
  - "https://docs.docker.com/reference/cli/docker/container/stop/"
  - "https://docs.docker.com/reference/dockerfile/"
  - "https://kubernetes.io/docs/concepts/workloads/pods/pod-lifecycle/"
  - "https://www.cons.org/cracauer/sigint.html"
  - "https://github.com/magicant/yash/blob/trunk/NEWS"
  - "https://github.com/zsh-users/zsh/blob/master/ChangeLog"
  - "https://github.com/MirBSD/mksh/blob/master/mksh.1"
---

# Signal Propagation to Children

> [!summary] Claim
> A signal reaches exactly one process or one process group and never follows parent-child links, so a shell that must stop its children has to forward the signal, share a group with them, or `exec` itself out of the way.

Part of [Concurrency and Scheduling](README.md) in [Shell and Unix Engineering](../README.md).

## TL;DR

- Mechanism: `kill(2)` addresses one PID, one process group (`pid == 0` or `pid < -1`), or everything (`pid == -1`); the kernel keeps `ppid` only for orphan adoption and `wait`, so killing a shell leaves its background children running and reparented.
- Rule: tear a tree down by signaling its group (`kill -TERM -- -"$pgid"`, `--` required), or end the wrapper with `exec "$@"` so no wrapper exists; forward with a trap only when the shell must do work after the child.
- Trap: a trap on a signal does not run while the shell waits for a foreground command (`POSIX.1-2024 XCU 2.12`), so a wrapper that runs its child in the foreground does not react to `SIGTERM` until that child ends on its own; run the child with `&` and block in `wait`.
- Portability fact: a signal-killed child reports `128 + N` in most shells, `256 + N` in ksh93, and `384 + N` in yash, and an interrupted `wait` returns `1` in ksh93; only `> 128` is standard (`XCU 2.8.2`), so test with `kill -0`, never with a fixed number.
- When not to use it: a shell that is container PID 1 or supervises long-lived services should not hand-roll forwarding; use `exec`, a mini-init such as `tini`, or a cgroup (`cgroup.kill`, systemd `KillMode=control-group`).

## Mental model

```mermaid
flowchart TD
    S["Sender<br/>kill, terminal, runtime"]
    P["Shell P<br/>pid P, pgid G"]
    F["Foreground child F<br/>pgid G, trap waits for it"]
    B["Background child C<br/>pgid G, INT and QUIT ignored"]
    O["C after P exits<br/>ppid 1 or subreaper"]
    S -->|"kill -TERM P<br/>one PID"| P
    P -.->|"no cascade"| B
    P -->|"P exits: reparent"| O
    S -->|"kill -TERM -- -G<br/>whole group"| P
    S -->|"kill -TERM -- -G"| F
    S -->|"kill -TERM -- -G"| B
```

A signal sent to the positive PID of the shell is queued on that one process; the dotted edge to the background child does not exist in the kernel.
If the shell then dies, the kernel only rewrites the child's `ppid` to PID 1 or the nearest subreaper, and the child keeps running.
If the shell traps the signal but is blocked on a foreground child, the trap waits for that child; the same trap fires at once when the shell is blocked in `wait` instead.
A signal sent to the negative group ID `-G` reaches the shell, the foreground child, and every background child that stayed in the group, which is why the group is the unit of teardown.
A descendant that calls `setsid(2)` or `setpgid(2)` leaves the group and is no longer reachable that way.

## How it works

### 1. Kernel addressing: kill(2)

`POSIX.1-2024 XSH kill` defines four targets, and Linux implements them in `kill_something_info` (`kernel/signal.c`, fetched 2026-11-29):
- `pid > 0`: `kill_proc_info` resolves one process with `find_vpid` and, through `kill_pid_info`, queues a process-directed signal for its thread group (`kill_pid_info_type(..., PIDTYPE_TGID)`).
- `pid == 0`: `__kill_pgrp_info` signals every member of the sender's own process group, the sender included.
- `pid < -1`: `__kill_pgrp_info` signals the group `find_vpid(-pid)`.
- `pid == -1`: `for_each_process` signals every process in the sender's PID namespace except PID 1 (`task_pid_vnr(p) > 1`) and except the sender's own thread group, subject to permission checks.

The shell utility `kill` has one trap here: `POSIX.1-2024 XCU kill` says a negative first argument is read as `-signal_number`, not as a group, so a group target must follow `--`: `kill -TERM -- -"$pgid"`.

Permission is checked per target process: the sender's real or effective UID must equal the target's real or saved UID, or the sender needs `CAP_KILL` in the target's user namespace (`kill_ok_by_cred` in `kernel/signal.c`).
`SIGCONT` is the one exception, allowed to any process in the sender's session (`POSIX.1-2024 XSH kill`), which is what lets a job-control shell resume a job whose processes changed UID.

The null signal does not tell you whether a child is still running.
`POSIX.1-2024 XSH kill` says the process lifetime covers zombies, so an implementation that returns `ESRCH` for a zombie does not conform, and the standard adds that a parent cannot use `kill(pid, 0)` to detect a child's termination and must use `waitpid` or `waitid`.
In a shell, `kill -0 "$pid"` therefore stays true for a dead child until a `wait` reaps it, and `wait` is what ends the zombie.

### 2. What exit does to children: nothing

`POSIX.1-2024 XSH _Exit` states it plainly: "Termination of a process does not directly terminate its children."
The children and zombies of the exiting process get a new parent, "an implementation-defined system process" in POSIX terms.
On Linux that is the init of the PID namespace, or the nearest living ancestor that called `prctl(PR_SET_CHILD_SUBREAPER, 1)` (`pid_namespaces(7)`, `PR_SET_CHILD_SUBREAPER(2const)`).
A subreaper attribute is not inherited by `fork` and is preserved across `execve`.

Two events do turn into signals, both from `_Exit`:
1. If the exiting process is a controlling process, `SIGHUP` goes to every process in the foreground process group of its terminal, and the terminal is disassociated from the session.
2. If the exit makes a process group orphaned and any member is stopped, every member of that group gets `SIGHUP` followed by `SIGCONT`.
   The rationale explains why: a stopped process in a group with no job-control shell would "languish forever".

An orphaned background child that is running, in a group that is not newly orphaned, receives nothing.
In the vault's matrix containers the reaper (PID 1) shares the test's session, so a child that only called `setpgid` is not in an orphaned group and `SIGTSTP` stops it indefinitely; a probe that needs an orphaned group must call `setsid` (measured in the shell matrix).

### 3. What a signal state looks like across fork and exec

`signal(7)` and `POSIX.1-2024 XSH exec` give the inheritance rules:
- `fork` copies dispositions and the signal mask to the child; the child's pending set starts empty.
- `execve` resets every caught signal to `SIG_DFL` (a handler address means nothing in a new image), keeps `SIG_IGN` as `SIG_IGN`, keeps the mask, and keeps the pending set.
  POSIX leaves it unspecified whether an ignored `SIGCHLD` stays ignored.

The shell language adds its own rules on top (`POSIX.1-2024 XCU 2.12`, `2.13`, `2.15 trap`, `2.9.3.1`):
- Asynchronous lists: when job control is disabled, `cmd &` runs with `SIGINT` and `SIGQUIT` set to `SIG_IGN` and standard input from `/dev/null`.
  The reason is the terminal: without job control the background job stays in the terminal's foreground process group, so `Ctrl-C` and `Ctrl-\` (`INTR` and `QUIT`, `XBD 11.1.9`) would otherwise kill it.
- A command run by the shell inherits the shell's own dispositions, except where `trap` changed them: a trapped signal becomes `SIG_DFL` in the child, an ignored one stays ignored (`XCU 2.13`).
- A subshell resets every trap that is not an ignore to the default (`XCU 2.15 trap`).
- A non-interactive shell cannot trap or reset a signal that was ignored on entry (`XCU 2.15 trap`).
  That is what makes `nohup` reliable: it sets `SIGHUP` to ignored before it runs the utility (`XCU nohup`), and a non-interactive shell script cannot undo that.
  zsh breaks the rule on purpose: its ChangeLog entry for 2019-05-13 (zsh-workers 44259, `Src/signals.c`) reads "Ensure we can set signal to default even if it was ignored on entry to the shell" (that entry covers resetting; the probe shows catching is allowed too), and on this host zsh 5.9.2 and `/bin/zsh` 5.9, run natively and as `zsh --emulate sh`, printed `caught` for a `TERM` trap installed under an ignored `TERM`, while dash, bash 3.2, bash 5.3, and ksh93u+ 2012 did not (2026-11-29).
  The same probe in the matrix images gave `caught` only for zsh 5.9 (native and `--emulate sh`); Debian's bash, dash, ksh93u+m 1.0.10, mksh, and posh, and Alpine's yash and BusyBox ash, kept `TERM` ignored (2026-11-29).
  Under `--emulate sh` this contradicts `XCU 2.15 trap`.

Implementations of these rules (read in source, 2026-11-29):
- bash 5.3 `setup_async_signals` (`execute_cmd.c`) sets `SIGINT` and `SIGQUIT` to `SIG_IGN` when `job_control == 0` and marks them with `set_signal_async_ignored`, a flag that is deliberately not the "hard ignored" flag, so the subshell can still `trap` them (the comment cites POSIX interpretation 751).
  It is called from `execute_in_subshell`, `execute_simple_command`, and `execute_disk_command`.
- bash marks a signal hard-ignored when it was `SIG_IGN` at entry: the `GETORIGSIG` and `SETORIGSIG` macros in `trap.c` set `SIG_HARD_IGNORE`, and `initialize_terminating_signals` in `sig.c` does it for a non-interactive shell.
- dash `forkchild` (`jobs.c`) calls `ignoresig(SIGINT)` and `ignoresig(SIGQUIT)` for `FORK_BG` when job control is not active, and for the first process of the job it reopens fd 0 on `/dev/null`.
  `setsignal` (`trap.c`) reads the inherited disposition once with `sigaction` and records `S_HARD_IGN` for a signal that was ignored, then refuses to change it.
  `clear_traps` runs on fork to reset caught traps.
- The mask is a separate matter: bash's `initialize_shell_signals` comment says all shells "use the signal mask they inherit, and pass it along to child processes", with the one exception that children never block `SIGCHLD`, so it clears only `SIGCHLD`.
  dash, ksh93, and mksh unblock the whole inherited mask at startup, while bash, zsh, yash, posh, and BusyBox ash pass it on (measured in the shell matrix).
  A script launched with `SIGTERM` blocked therefore behaves differently per shell.

### 4. Foreground deferral versus an interruptible wait

`POSIX.1-2024 XCU 2.12` gives the two timing rules that decide most real-world bugs:
- While the shell waits for a foreground command, a trapped signal's action "shall not be executed until after the foreground command has completed".
- While the shell waits in the `wait` utility, a trapped signal makes `wait` "return immediately with an exit status >128, immediately after which the trap associated with that signal shall be taken".

dash implements the first by looping: `waitproc` (`jobs.c`) calls `wait3` in `do ... while (err < 0 && errno == EINTR)`, and the handler `onsig` (`trap.c`) only records `pending_sig`; `dotrap` runs the action later.
For `wait` it uses a non-blocking `wait3` plus `sigsuspend` in `while (!gotsigchld && !pending_sig)`, so a trapped signal ends the sleep, `waitcmd` takes its `sigout` path, and the result is `128 + pending_sig`.
bash's `trap_handler` (`trap.c`) calls `set_trap_state` and, when `this_shell_builtin == wait_builtin` and `waiting_for_child && wait_intr_flag`, does `sh_longjmp(wait_intr_buf, 1)` out of the builtin, and `wait_builtin` (`builtins/wait.def`) returns `128 + wait_signal_received`; otherwise `run_pending_traps` runs the action after the foreground job returns.

Two consequences follow.
A wrapper that runs its payload in the foreground cannot react to `SIGTERM` until the payload exits.
A wrapper that runs the payload with `&` and blocks in `wait "$child"` reacts at once, but then it owns the job of forwarding: its trap must `kill` the child, then `wait` again to collect the real status, because the first `wait` returned for the signal, not the child.

Divergences in this area, all from the shell matrix:
- ksh93 (u+m 1.0.10 and u+ 2012) returns `1` from an interrupted `wait`, which violates `> 128`.
- yash reports `384 + N` for signal death, so its interrupted `wait` after `SIGTERM` is `399` (probed in the Alpine image, 2026-11-29).
- zsh 5.9 checks only `last_signal` after `signal_suspend()` in `waitforpid` and `zwaitjob` (`Src/jobs.c`), so a `SIGCHLD` from the sender's own exit that lands in the same wakeup can hide the trapped signal, and `wait` returns later with `0`.
  A trap action that runs an external command or a command substitution does this every time, because its own child's `SIGCHLD` becomes the last signal: `trap '/bin/true' TERM` makes `wait` resume, while `trap 'echo t' TERM` returns `143` at once (zsh 5.9, native and `--emulate sh`, Debian matrix image, 2026-12-03; lab test 20).
- After a bare `wait`, bash and yash forget every job (a later `wait "$pid"` gives `127`), dash, BusyBox ash, ksh93, and zsh keep every status, and mksh and posh forget only the jobs that were still running when `wait` started.
- Non-interactive mksh catches `SIGTERM`, so a `kill` that lands between `fork` and the child's `execve` is swallowed and `wait` can report `0`; wait until the child has exec'd before signaling it.
- When mksh itself dies of that caught `SIGTERM`, it sends `TERM` on to its process group, so without job control its background children die with it (lab test 1).

### 5. `$!` names one process, not the pipeline

`POSIX.1-2024 XCU 2.5.2` defines `$!` as the PID "associated with the most recent asynchronous AND-OR list", and `2.9.3.1` makes that PID known to the shell for `wait`.
Neither text lists the other stages of a pipeline.
dash's `evalpipe` calls `forkshell(jp, lp->n, n->npipe.backgnd)` for each stage and `forkshell` assigns `backgndpid = pid` for every `FORK_BG` fork (`jobs.c`, comment "set $!"), so the last stage's PID wins; the lab asserts the same last-stage rule for every shell it targets.
`kill -TERM "$!"` therefore stops the last stage and leaves the others running until a write to the dead pipe raises `SIGPIPE`, which never happens if the upstream stage is idle or ignores `SIGPIPE`.

### 6. The shell that vanishes: last-command exec under `sh -c`

When the last command of a `-c` string runs as the shell's own process, a signal to `$$` reaches the command and no wrapper survives it.
bash 5.3 sets `CMD_NO_FORK` on the last command only when `should_suppress_fork` (`builtins/evalstring.c`) holds: `startup_state == 2`, `parse_and_execute_level == 1`, the input string is exhausted, no alias is being expanded, job control is off, and `should_optimize_fork` holds: a simple command, no trap action running, no redirections, no `EXIT`, `ERR`, or `RETURN` trap, no trapped signal (`any_signals_trapped () < 0`), not timed, not inverted.
dash passes `EV_EXIT` from `main.c` (`evalstring(minusc, sflag ? 0 : EV_EXIT)`), and `evalcommand` (`eval.c`) forks unless `EV_EXIT` is set and `have_traps()` is false.
The matrix measured the outcome: bash 5.1 and later, zsh, ksh93, yash, and BusyBox 1.37.0 ash replace the shell, while bash 4.4 and older (macOS `/bin/sh` is 3.2.57), dash 0.5.12 (Debian 13's `sh`), mksh, and posh fork.
The optimization is optional and shell-specific, so a production wrapper writes `exec "$@"`.

### 7. Terminal signals: Cracauer's three strategies

`Ctrl-C` is not a `kill`.
The line discipline sends `SIGINT` to every process in the foreground process group (`POSIX.1-2024 XBD 11.1.9`), so a non-interactive script and its foreground child receive it together.
Cracauer ("Proper handling of SIGINT/SIGQUIT", fetched 2026-11-29) names three shell policies:
- IUE (immediate unconditional exit): the shell dies at once and the child keeps running, which wrecks interactive children such as an editor started through `system(3)`.
- WUE (wait and unconditional exit): the shell remembers the `SIGINT`, waits for the child, then always aborts, which breaks scripts where the child uses `Ctrl-C` for its own purposes.
- WCE (wait and cooperative exit): the shell waits, then looks at how the child ended, and aborts only if the child itself died of `SIGINT`.

bash implements WCE: while it waits for a foreground job it installs `wait_sigint_handler`, which sets `wait_sigint_received` instead of exiting (`jobs.c`), and after the child is reaped `wait_for` compares `child_caught_sigint` with `WIFSIGNALED` and `WTERMSIG == SIGINT`; if the child died of `SIGINT` and `SIGINT` is not trapped, bash restores the default and sends `SIGINT` to itself.
dash raises `SIGINT` itself only in the job-control branch of `waitforjob` (`if (jp->sigint) raise(SIGINT)`), where the shell is no longer in the terminal's foreground group and "intuits" the interrupt from the child's status.
The contract for a child is therefore fixed: after cleanup, reset the disposition to `SIG_DFL`, unblock the signal, and re-raise it.
A child that catches `SIGINT` and calls `exit(1)` looks to a WCE shell like a program that consumed the interrupt, and the surrounding `for` loop carries on.

### 8. Group teardown: what GNU `timeout` does

`timeout.c` (coreutils, fetched 2026-11-29) is a compact reference for group teardown:
- Unless `--foreground` is given, it calls `setpgid(0, 0)` so that it and everything it starts form a group it can signal, and in either mode it ignores `SIGTTIN` and `SIGTTOU` so a background child that reads the terminal cannot stop it (the child resets both to `SIG_DFL` before `execvp`).
- `cleanup` sends the signal to the monitored child first, "in case it has itself become group leader", then to the group with `send_sig(0, sig)`.
- `send_sig` ignores the signal in the sender before `kill(0, sig)` when `where == 0 && sig != SIGCHLD`, "so we don't go into a signal loop", because group 0 includes the sender.
- Unless the signal is `SIGKILL` or `SIGCONT`, it then sends `SIGCONT` to the child and to the group, because a stopped process keeps a termination signal pending until it is resumed.
  systemd does the same: "right after sending the signal specified in this setting, systemd will always send SIGCONT" (`systemd.kill(5)`).
- Exit statuses: `124` on timeout, `125` for its own failure, `126` and `127` for exec failures, and `137` when the command or `timeout` itself got `SIGKILL`.

A shell trap that does `kill -TERM -- -"$pgid"` has the same self-signal problem and needs the same two steps: `trap '' TERM` first, then the group signal, then `kill -CONT -- -"$pgid"`.

### 9. Escaping the group, and the cgroup answer

A process group is a convention, not a container: any descendant may call `setsid(2)` or `setpgid(2)` and leave it.
Linux cgroup v2 closes that hole.
Writing `1` to the write-only `cgroup.kill` file of a non-root cgroup sends `SIGKILL` to every process in that cgroup and its descendants, "will deal with concurrent forks appropriately and is protected against migrations"; in a threaded cgroup the write fails with `EOPNOTSUPP` (cgroup-v2 admin guide).
The file first appears in the Linux 5.14 documentation: `Documentation/admin-guide/cgroup-v2.rst` at tag v5.13 has no `cgroup.kill` and at tag v5.14 it does (both fetched 2026-11-29).
systemd uses the cgroup for stops: `KillMode=control-group` (the default) kills every process of the unit's cgroup, `mixed` sends `SIGTERM` to the main process and `SIGKILL` to the rest, and the stop escalates to `SIGKILL` after `TimeoutStopSec=` (`systemd.kill(5)`).

### 10. Container PID 1

Linux drops signals sent to a PID-namespace init that it has no handler for.
`sig_task_ignored` (`kernel/signal.c`) returns true when `SIGNAL_UNKILLABLE` is set, the handler is `SIG_DFL`, and the signal is not a forced `SIGKILL` or `SIGSTOP` from an ancestor namespace; for the global init it also drops `SIGKILL` and `SIGSTOP`.
`pid_namespaces(7)` states the user-visible rule: only signals the init has a handler for can be sent to it from inside the namespace, even by privileged processes, and an ancestor namespace has the same limit except `SIGKILL` and `SIGSTOP`.
A shell that is PID 1 and has no `TERM` trap leaves `TERM` at `SIG_DFL`, so `docker stop` is ignored until the daemon's grace period ends (10 seconds for Linux containers by default, per the `docker container stop` reference) and the runtime sends `SIGKILL`; when PID 1 dies the kernel kills every other process in the namespace (`pid_namespaces(7)`).
The Dockerfile reference says a shell-form `ENTRYPOINT` runs under `/bin/sh -c` and "doesn't receive a SIGTERM from docker stop".

`tini` is the standard fix and its mechanism is worth reading (`src/tini.c`): it calls `sigfillset` and `sigprocmask` to block every signal except `SIGFPE`, `SIGILL`, `SIGSEGV`, `SIGBUS`, `SIGABRT`, `SIGTRAP`, `SIGSYS`, `SIGTTIN`, and `SIGTTOU`, loops in `sigtimedwait`, forwards each signal with `kill(kill_process_group ? -child_pid : child_pid, sig)`, reaps with `waitpid(-1, &status, WNOHANG)`, and restores the original mask for the child.
A blocked signal is never ignored by the kernel (`sig_ignored` returns false for blocked signals "since the signal handler may change by the time it is unblocked"), so nothing is dropped before `sigtimedwait` takes it.
`docker run --init` inserts such an init.

### 11. Parent-death signals and pidfds (Linux)

`prctl(PR_SET_PDEATHSIG, sig)` asks the kernel to send `sig` when the parent dies (`PR_SET_PDEATHSIG(2const)`).
Details that bite:
- The setting is cleared in the child of a `fork`, so it must be set after the fork, in the child.
- It is preserved across `execve` except for set-user-ID, set-group-ID, and file-capability binaries, and it is cleared when the effective or filesystem UID or GID changes.
- "The parent in this case is considered to be the thread that created this process": if a worker thread forks the child and then exits with `pthread_exit`, the child gets the signal while the process lives on.
- If the parent thread and every ancestor subreaper are already gone when `prctl` runs, no signal is sent, so the child must record the parent's PID before `fork` and compare `getppid()` after `prctl`; `orphanwatch.c` in the lab does exactly this.
- The signal is also sent when each subreaper the child is later reparented to terminates.

A PID is only a number.
`pidfd_open(2)` (Linux 5.3) or `clone` with `CLONE_PIDFD` gives a descriptor for one process, and `pidfd_send_signal(2)` (Linux 5.1) signals through it, so a recycled PID cannot be hit by mistake; since Linux 6.9 the flag `PIDFD_SIGNAL_PROCESS_GROUP` signals the whole group of a group leader's pidfd (`pidfd_send_signal(2)`).
A shell has no pidfd, so it relies on never signaling a PID after the child was reaped.

## Numbers and limits

| Quantity | Value | Where it comes from |
| :--- | :--- | :--- |
| Status of a command killed by a signal | any value `> 128`, may exceed 255 | `POSIX.1-2024 XCU 2.8.2` |
| `SIGTERM` death or interrupted `wait` | `143` in bash, dash, zsh, mksh, posh, BusyBox ash; `271` (`256 + 15`) for a killed child in ksh93; `399` (`384 + 15`) in yash | shell matrix and lab tests 5 and 14 (as of 2026-11) |
| Interrupted `wait` in ksh93 | `1` | shell matrix, ksh93u+m 1.0.10 and ksh93u+ 2012 (as of 2026-11) |
| `wait` on an unknown PID | `127` | `POSIX.1-2024 XCU wait` |
| `exit n` with `n > 256` | ends the shell as killed by that signal if `n` is a status the shell assigns | `POSIX.1-2024 XCU 2.15 exit` (Austin Group Defect 51); yash 2.59 (2025-05-13, NEWS) "terminates with the same signal" when its exit status shows the last command died of one |
| `SIGRTMIN` | `32` kernel, `34` glibc, `35` musl | shell matrix (as of 2026-11) |
| `SIGSTOP` number | `17` on macOS, `19` on Linux | shell matrix (as of 2026-11) |
| PID namespace nesting limit | 32 levels | `pid_namespaces(7)` (as of 2026-11) |
| `pid_max` | default `32768`, raised to 1024 per possible CPU on large machines; up to `2^22` on 64-bit | `proc_sys_kernel(5)`; per-CPU scaling in `kernel/pid.c` (`PIDS_PER_CPU_DEFAULT * num_possible_cpus()`) (as of 2026-11) |
| `docker stop` grace | 10 s for Linux containers, `SIGTERM` then `SIGKILL` | `docker container stop` reference (as of 2026-11) |
| Kubernetes pod grace | 30 s default | Pod lifecycle docs (as of 2026-11) |
| systemd stop timeout | `DefaultTimeoutStopSec=` 90 s | `systemd-system.conf(5)` (as of 2026-11) |
| `timeout` exit statuses | `124` timed out, `125` internal error, `137` killed by `KILL` | `coreutils` `timeout.c` (as of 2026-11) |
| `cgroup.kill` | Linux 5.14 and later | `cgroup-v2.rst` at v5.13 versus v5.14 |
| `pidfd_send_signal`, `pidfd_open` | Linux 5.1, 5.3; `PIDFD_SIGNAL_PROCESS_GROUP` 6.9 | man pages (as of 2026-11) |
| Lab result | 19 of 19 tests pass under macOS `/bin/sh` (bash 3.2.57, POSIX mode) | run once on 2026-11-29 for this note |

## Portability

Shell rows other than macOS bash 3.2 come from the shell matrix and from the lab's per-family assertions; the lab itself ran only under macOS `/bin/sh` (bash 3.2.57).
The interrupted-`wait` and entry-ignored columns were also probed directly in the Debian and Alpine matrix images on 2026-11-29.

| Shell | Async `&` ignores `INT` and `QUIT` (no job control) | Child killed by `TERM` | Interrupted `wait` after trapped `TERM` | Traps a signal ignored on entry | Inherited blocked mask | Last command of `sh -c` replaces the shell |
| :--- | :--- | :--- | :--- | :--- | :--- | :--- |
| POSIX | required (`2.12`) | `> 128` | `> 128` | forbidden for non-interactive (`2.15 trap`) | unspecified | optional |
| macOS bash 3.2.57 (`sh`) | yes (lab test 8, run) | `143` (lab test 14, run) | `143` (lab test 5, run) | no (probe, 2026-11-29) | passed on | no, forks (lab test 15, run) |
| bash 5.3 | yes | `143` | `143` | no (probe, 2026-11-29) | passed on, `SIGCHLD` cleared (source) | yes (matrix) |
| zsh 5.9 native | yes | `143` | `143`, but a concurrent `SIGCHLD` can hide the trap | yes (probe, 2026-11-29) | passed on | yes |
| zsh 5.9 `--emulate sh` | yes | `143` | same as native | yes, a conformance bug (probe, 2026-11-29) | passed on | yes |
| dash | yes (`forkchild`) | `143` | `143` | no (`S_HARD_IGN`) | cleared | 0.5.12 forks (matrix); the git tree passes `EV_EXIT` (`main.c`) |
| ksh93u+m 1.0.10, ksh93u+ 2012 | yes | `271` | `1` (probe, 2026-11-29) | no (both probed, 2026-11-29) | cleared | yes |
| mksh R59 | `2020/10/31` leaves `dfl`; `2025/04/26` ignores (matches `mksh.1`) | `143` | `143` (probe, 2026-11-29) | no (probe, 2026-11-29) | cleared | no, forks |
| yash 2.58.1 | yes | `399` | `399` (probe, 2026-11-29) | no (probe, 2026-11-29) | passed on | yes |
| posh 0.14.1 | no, leaves `dfl` | `143` | `143` (probe, 2026-11-29) | no (probe, 2026-11-29) | passed on | no, forks |
| BusyBox 1.37.0 ash | yes | `143` | `143` (probe, 2026-11-29) | no (probe, 2026-11-29) | passed on | yes |
| GNU `timeout` | not a shell | `124` on timeout | not a shell | not a shell | passed on, except `SIGALRM` and `SIGCHLD`, which `timeout.c` unblocks (probe, 2026-11-29) | forks a monitor |

Notes on the utilities:
- `POSIX.1-2024 XCU kill` requires `--` before a negative group operand, and every shell's `kill` builtin and every `kill` utility (GNU, BSD and macOS, BusyBox, uutils) is expected to follow it; the lab uses only the builtin.
- Whether a dead child still answers `kill -0` is decided by the kernel until a `wait` reaps it, so it does not depend on the shell or the utility set.
- The row for bash lists only what was read in bash 5.3 source (`initialize_shell_signals` clears `SIGCHLD` and keeps the rest of the inherited mask); the matrix confirms that bash passes the mask on.
- GNU `timeout` always installs a handler for `SIGALRM` and its termination signal (`TERM` by default), even when they were ignored on entry (`sig_needs_handling` in `timeout.c`), so the command it runs starts with `TERM` at `SIG_DFL` across `exec`; other signals that were ignored, such as `INT` and `QUIT` in a background job, stay ignored.
  In the Debian image (coreutils 9.7) a shell run under `timeout` inside `trap '' TERM` could trap `TERM` again, while BusyBox `timeout` on Alpine left it ignored (2026-11-29).
- bash 3.2 can print a `Terminated` job notice on stderr when a script kills its own background job; wrap that cleanup in `{ ...; } 2>/dev/null`.

## Worked example

The [lab](../labs/15-signal-propagation-to-children/) builds a process tree under each signal setup, records what every process inherited, and then signals the shell or its group.
`hold.c` writes `NAME.info` with `pid`, `ppid`, `pgid`, `sid`, and the inherited disposition (`dfl`, `ign`, or `handler`) of `INT`, `QUIT`, `TERM`, and `HUP`, then waits.
`newsession.c` calls `setsid`, so the shell's PID is also the group ID and a test can signal "the group" without touching the test runner; with `-i` it hands the shell an ignored `TERM`.
`orphanwatch.c` forks a parent that exits, with and without `prctl(PR_SET_PDEATHSIG, SIGTERM)`.
`tree.sh` has fourteen modes:

```sh
#!/bin/sh
# tree.sh MODE DIR HOLD: build a small process tree under the signal setup MODE names.
# DIR is a scratch directory; HOLD is the compiled hold probe (see hold.c).
# Every mode first records its own pid in DIR/shell.pid, so a test can signal exactly this shell.
#
#   naive     background hold, then wait: no trap, nothing forwards a signal
#   forward   trap TERM and forward it to the background hold; wait until it is gone
#   exec      replace the shell with hold: one process, no wrapper to leave a child behind
#   fgtrap    trap TERM, run hold in the foreground: when does the trap run?
#   waittrap  trap TERM, run hold in the background and wait: when does the trap run?
#   forktrap  as waittrap, but the trap runs an external command and hold lasts 3 seconds
#   pipeline  an asynchronous two-stage pipeline: which process does $! name?
#   group     three background holds, one of them under a subshell
#   async     background hold: which dispositions does it inherit?
#   fg        foreground hold: which dispositions does it inherit?
#   ign       trap '' TERM, then a foreground hold
#   handler   trap ':' TERM, then a foreground hold
#   leave     background hold, then exit without waiting
#   status    background hold, kill it with TERM, print the status wait reports
set -u
mode=$1
dir=$2
hold=$3

printf '%s\n' "$$" >"$dir/shell.pid"

# report NAME: write "alive" or "dead" to DIR/trap.state, by whether hold NAME is still running.
# Built-ins only: a trap that forks changes how zsh's wait ends (see forktrap).
report() {
  read -r first <"$dir/$1.info"
  first=${first%% *}
  pid=${first#pid=}
  if kill -0 "$pid" 2>/dev/null; then
    state=alive
  else
    state=dead
  fi
  printf '%s\n' "$state" >"$dir/trap.state"
}

case $mode in
  naive)
    "$hold" "$dir/c" 30 &
    wait
    ;;
  forward)
    child=
    trap 'if [ -n "$child" ]; then kill -TERM "$child"; fi' TERM
    "$hold" "$dir/c" 30 &
    child=$!
    printf '%s\n' "$child" >"$dir/child.pid"
    while kill -0 "$child" 2>/dev/null; do
      wait "$child"
    done
    ;;
  exec)
    exec "$hold" "$dir/c" 30
    ;;
  fgtrap)
    trap 'report c' TERM
    "$hold" "$dir/c" 5
    printf '%s\n' after >"$dir/after"
    ;;
  waittrap)
    trap 'report c' TERM
    "$hold" "$dir/c" 30 &
    child=$!
    wait "$child"
    printf '%s\n' "$?" >"$dir/wait.status"
    kill -KILL "$child"
    wait "$child"
    ;;
  forktrap)
    trap 'report c; cat "$dir/c.info" >/dev/null' TERM
    "$hold" "$dir/c" 3 &
    child=$!
    wait "$child"
    printf '%s\n' "$?" >"$dir/wait.status"
    kill -KILL "$child" 2>/dev/null
    wait "$child" 2>/dev/null
    ;;
  pipeline)
    # shellcheck disable=SC2312 # the pipeline is the probe; its status is never used
    "$hold" "$dir/s1" 30 | "$hold" "$dir/s2" 30 &
    printf '%s\n' "$!" >"$dir/bang.pid"
    wait
    ;;
  group)
    "$hold" "$dir/a" 30 &
    "$hold" "$dir/b" 30 &
    (
      "$hold" "$dir/c" 30
      true
    ) &
    wait
    ;;
  async)
    "$hold" "$dir/c" 30 &
    wait
    ;;
  fg)
    "$hold" "$dir/c" 1
    ;;
  ign)
    trap '' TERM
    "$hold" "$dir/c" 1
    ;;
  handler)
    trap ':' TERM
    "$hold" "$dir/c" 1
    ;;
  leave)
    "$hold" "$dir/c" 30 &
    printf '%s\n' "$!" >"$dir/child.pid"
    # Leave only once the child has recorded its parent, so the exit is the only thing that can reparent it.
    tries=0
    while [ ! -e "$dir/c.info" ] && [ "$tries" -lt 100 ]; do
      sleep 0.1
      tries=$((tries + 1))
    done
    ;;
  status)
    "$hold" "$dir/c" 30 &
    child=$!
    tries=0
    while [ ! -e "$dir/c.info" ] && [ "$tries" -lt 100 ]; do
      sleep 0.1
      tries=$((tries + 1))
    done
    {
      kill -TERM "$child"
      wait "$child"
      rc=$?
    } 2>/dev/null
    # Not "status": zsh has a read-only special parameter of that name, and assigning it is fatal.
    printf 'status=%s\n' "$rc"
    ;;
  *)
    printf 'tree.sh: unknown mode %s\n' "$mode" >&2
    exit 2
    ;;
esac
```

Running `bats --tap signal_propagation.bats` with `LAB_SHELL=sh` (macOS `/bin/sh`, bash 3.2.57 in POSIX mode) on 2026-11-29 printed the following; it is the one captured run behind this note, and the other shells' results come from the shell matrix and the per-family assertions in the `.bats` file:

```
1..19
ok 1 naive: a TERM that kills the shell leaves its background child running, except in mksh
ok 2 forward: a TERM trap that forwards the signal takes the child down with the shell
ok 3 exec: the shell becomes the program, so there is no wrapper to leave a child behind
ok 4 fgtrap: a trap on TERM waits for the foreground command (POSIX XCU 2.12)
ok 5 waittrap: a trapped TERM interrupts wait at once and wait reports a status above 128
ok 6 pipeline: the bang parameter of an asynchronous pipeline names the last stage, and a kill misses the first
ok 7 group: one signal to the process group reaches every descendant, even under a subshell
ok 8 async: a background command inherits INT and QUIT as ignored when job control is off
ok 9 fg: a foreground command inherits default dispositions
ok 10 ign: a signal the shell ignores stays ignored in the commands it runs
ok 11 handler: a signal the shell traps is reset to the default across exec
ok 12 entry-ignored: a signal ignored on entry cannot be trapped in a non-interactive shell, except in zsh
ok 13 leave: a shell that exits without waiting leaves its background child running, reparented
ok 14 status: a child killed by TERM is reported as 128+15 (256+15 in ksh93, 384+15 in yash)
ok 15 exec optimization: the last command of sh -c replaces the shell in some shells and forks in others
ok 16 orphan: a child whose parent exits gets no signal and is reparented
ok 17 pdeathsig: PR_SET_PDEATHSIG delivers TERM to the child when the parent dies (Linux only)
ok 18 an unknown mode is rejected with status 2
ok 19 newsession without a command prints usage and exits 2
ok 20 forktrap: in zsh a trap that runs an external command lets wait resume until the child exits
```

What the tests prove, by number:
- 1 and 13: the child outlives the shell, and its `ppid` is the shell's PID until the shell dies (`naive`, `leave`); mksh is the exception in test 1, because it catches `TERM` and, as it dies, sends it on to its own process group, which holds the child (a child moved to its own session got no `TERM`; measured in both matrix images, 2026-12-03).
- 2 and 3: a forwarding trap, and `exec`, are the two ways to make "kill the shell" mean "kill the work".
- 4 and 5: the same trap on `TERM` runs after a 5 second foreground command (test 4 asserts the child is still alive one second after the signal and that the trap then sees it dead), and at once when the shell is in `wait` (test 5 asserts the trap saw the child alive and `wait` returned `143`, `399`, or `1` according to the shell family).
- 6 and 7: `$!` names the last pipeline stage and a kill by `$!` misses the first, while a group signal reaches three background commands, one of them under a subshell, and the shell itself.
- 8 to 12: dispositions across `exec`, read by `hold` from `sigaction`, including the entry-ignored case through `newsession -i`.
- 14 and 15: signal-death status per family, and whether `sh -c` replaces itself with its last command (`$$` equals the probe's PID).
  `tree.sh` keeps the status in `rc`, because `status` is a read-only special parameter in native zsh and `status=$?` aborts the script there with nothing printed (Debian matrix image, 2026-12-03).
- 16 and 17: an orphan gets no signal and is reparented, and `PR_SET_PDEATHSIG` delivers `TERM` on Linux while macOS reports `supported=no`.
- 20: in zsh a trap action that forks (here `cat`) makes the interrupted `wait` resume, so `wait` reports the child's own exit 0 three seconds later instead of `143`; `report` in `tree.sh` therefore uses only built-ins, which keeps test 5 an honest probe of the interrupt itself.

The expected non-bash results were not run here, and the same file asserts them per family: for example `ksh93` expects `status=271` in test 14 and `1` in test 5, and `yash` expects `status=399`.

## Pitfalls

> [!warning] The shell as container PID 1 silently drops SIGTERM
> Trigger: a shell-form `ENTRYPOINT` or `CMD`, or a wrapper script that is PID 1 and has no `trap` for `TERM`.
> Symptom: `docker stop` or the kubelet sends `SIGTERM`, nothing happens, and the container dies after the 10 s or 30 s grace period with `SIGKILL` (exit status 137), because `sig_task_ignored` in `kernel/signal.c` discards a `SIG_DFL` signal for a namespace init.
> The Dockerfile reference warns that a shell-form `ENTRYPOINT` "doesn't receive a SIGTERM from docker stop".
> Fix: exec form, `exec "$@"` as the last line of the wrapper, or `docker run --init` (`tini`); if the shell stays, install `trap` handlers for `TERM` and `INT` and forward.
> Caveat: a shell that replaces itself with its last `-c` command (bash 5.1 and later, BusyBox ash) makes the daemon PID 1, and then the daemon needs its own `SIGTERM` handler.

> [!warning] A trap never fires while a foreground command runs
> Trigger: `trap cleanup TERM` followed by a long foreground command.
> Symptom: `kill -TERM "$$"` appears to do nothing until the command ends; dash retries `wait3` on `EINTR` and bash defers `run_pending_traps` (`POSIX.1-2024 XCU 2.12`).
> Fix: `exec` the command if there is no post-exit work; otherwise `cmd & child=$!` and `wait "$child"` in a loop guarded by `kill -0 "$child"`, as in the `forward` mode of `tree.sh`.

> [!warning] Killing `$!` of a pipeline stops one stage
> Trigger: `producer | consumer &` then `kill "$!"`.
> Symptom: `$!` is the last stage's PID (dash `forkshell`, `backgndpid = pid`), so `producer` keeps running until it writes to the closed pipe and gets `SIGPIPE`, and forever if it never writes.
> Fix: run the pipeline in its own group (`setsid`, or a launcher like `newsession.c`) and signal `-- -"$pgid"`, or manage it under a cgroup.

> [!warning] A group signal from inside the group hits the sender, and stopped members ignore it
> Trigger: `trap 'kill -TERM 0' TERM`, or `kill -TERM -- -"$pgid"` from a process that is a member of `$pgid`, or a group that contains stopped (`SIGTSTP`) members.
> Symptom: the trap re-enters itself because group 0 includes the sender, and stopped members keep `TERM` pending without exiting.
> Fix: `trap '' TERM` before the broadcast, then `kill -CONT -- -"$pgid"` after it, as `send_sig` and `cleanup` do in coreutils `timeout.c`; escalate to `KILL` after a bounded deadline.

> [!warning] A child that catches SIGINT and calls exit(1) defeats the loop abort
> Trigger: a program inside `for f in ...; do prog "$f"; done` that handles `SIGINT`, cleans up, and then `exit(1)` or `exit(130)`.
> Symptom: `Ctrl-C` ends one iteration and the loop continues, because a WCE shell (bash, dash) sees `WIFEXITED` and concludes the child consumed the interrupt (Cracauer).
> Fix: after cleanup, reset `SIGINT` to `SIG_DFL`, unblock it, and `kill(getpid(), SIGINT)`; in shell, `trap - INT; kill -INT "$$"`.

> [!warning] Testing the interrupted-wait status against one number
> Trigger: `wait "$child"; [ "$?" -eq 143 ]`, or `-gt 128` to mean "my trap interrupted".
> Symptom: ksh93 returns `1` after an interrupted `wait`, yash reports `399`, and any child that exits with a plain status above 128 is indistinguishable from a signal death (`POSIX.1-2024 XCU wait` rationale).
> Fix: loop `while kill -0 "$child" 2>/dev/null; do wait "$child"; done` and read the real status with a final `wait`, so only the child's liveness is tested.

> [!warning] Forward-and-exit leaves the child still running
> Trigger: `trap 'kill "$child"; exit 143' TERM`.
> Symptom: the shell exits before the child has handled the signal, so the supervisor above believes the unit is stopped while the child is still writing; and `exit` inside a signal trap also runs the `EXIT` trap, so a `cleanup` registered on both runs twice (`POSIX.1-2024 XCU 2.15 trap` describes `EXIT` as occurring when the shell exits).
> Fix: in the `TERM` trap only forward and set a flag, `wait` for the child in the main flow, then exit once; if one function serves both conditions, clear it first with `trap - EXIT`.

> [!warning] PR_SET_PDEATHSIG set in the wrong place
> Trigger: setting it before `fork`, forking children from a worker thread, or skipping the `getppid` check.
> Symptom: the setting does not survive `fork`, so the child never gets the signal; a child of a thread that exits gets the signal while the process lives; and a parent that died before `prctl` ran sends nothing (`PR_SET_PDEATHSIG(2const)`).
> Fix: call `prctl` in the child after `fork`, record the parent PID first and compare `getppid()` afterwards, and fork only from the thread that will outlive the child.

## Security and robustness

- PID reuse: after a child is reaped its number can be reissued, so a late `kill "$child"` can hit an unrelated process of the same user.
  Never signal a PID after its `wait` returned; clear the variable; prefer a group or a cgroup.
  On Linux, hold a pidfd (`pidfd_open` since 5.3, or `CLONE_PIDFD`) and use `pidfd_send_signal`, which fails with `ESRCH` instead of striking a successor (`pidfd_send_signal(2)`).
- Stale PID files: `kill "$(cat app.pid)"` is a reuse race with a much longer window.
  Verify the process (`/proc/PID/cmdline`, start time) or use the service manager.
- Dangerous operands: `kill -TERM 0` signals your own group, `kill -TERM -1` signals every process you may signal, and an empty variable can turn `kill -- -"$pgid"` into a usage error or, in `kill $pid` with `pid=0` or `-1`, into one of those.
  Validate that the PID is a decimal integer greater than 1 before use.
- Permission boundary: the sender's real or effective UID must match the target's real or saved UID, or the sender needs `CAP_KILL` (`kill_ok_by_cred`), with `SIGCONT` allowed within a session (`POSIX.1-2024 XSH kill`).
  A privileged supervisor that forwards a user-supplied PID is a confused deputy.
- Credential transitions: `PR_SET_PDEATHSIG` is cleared when the child execs a set-user-ID, set-group-ID, or file-capability binary and when its effective or filesystem IDs change, so an unprivileged parent cannot time a signal into a privileged child by exiting.
- Zombies: a PID 1 that never calls `waitpid(-1, ..., WNOHANG)` keeps every reparented grandchild as a zombie holding a PID slot until `pid_max` (or the cgroup `pids.max`) is hit.
  A shell as init reaps only children it knows; `tini` reaps all.
- Escape hatches: `setsid` and `setpgid` defeat group signals, and a double-forked daemon defeats everything except a cgroup or a subreaper.

## The principal's view

The decision is how much of the process lifecycle a shell script should own.
Shell is the right place to start a process tree once, and the wrong place to supervise one: every forwarding trap is an approximation with known holes (deferred traps, `$!` pipelines, the fork-to-exec window, `setsid` escapes, dialect differences in `wait` status).
Choose the lowest tier that is sufficient:
1. Remove the wrapper: end every launcher with `exec "$@"`.
   One process, no forwarding, no deferred trap, no extra PID in `ps`.
   The cost is that cleanup after the program is impossible, so move it into the program or into a supervisor.
2. Share a group: start the tree with `setsid` or `setpgid`, signal `-- -"$pgid"` with the sender ignoring the signal, follow with `SIGCONT`, and escalate to `SIGKILL` after a bounded deadline.
   This is `timeout`'s design.
   The cost is that any descendant can leave the group.
3. Use a mini-init for containers: `tini` (or `--init`) as PID 1 forwards signals and reaps zombies; the cost is one more binary and, with `-g`, the group-escape limits of tier 2.
4. Use a cgroup: systemd `KillMode=control-group` or a direct write to `cgroup.kill` (Linux 5.14 and later) ends every process of a unit whatever it did with sessions and groups.
   This is the only tier that is complete against hostile or sloppy descendants, and it needs Linux, cgroup v2, and a delegated cgroup.

Move off shell entirely when the supervisor must restart children, apply backoff, or keep state across signals: use systemd, s6, runit, or a Go or Rust supervisor that holds pidfds and a subreaper.
Keep shell for glue, and test the signal path with a tree like the lab's, because the behavior differs per shell and per release.
For the application-level shutdown sequence (drain, grace, escalate) read [[Graceful-Shutdown]].

## Interview questions

> [!question] L5: Why does `kill -TERM "$pid"` on a parent script leave its background jobs running?
>
> > [!success]- Answer
> > `kill(2)` with a positive PID queues the signal on that one process and never walks `ppid` links (`POSIX.1-2024 XSH kill`).
> > When the shell dies, the kernel only reparents its children to PID 1 or the nearest subreaper (`POSIX.1-2024 XSH _Exit`: termination does not directly terminate children).
> > To stop them, signal the shared group with `kill -TERM -- -"$pgid"`, or make the script trap `TERM` and forward to the PIDs it recorded from `$!`.
> >
> > Follow-up: Which two cases in `XSH _Exit` do turn a process exit into `SIGHUP`?

> [!question] L5: Predict the output: the first script is sent `SIGTERM` one second after it starts, the second is the same with `&` and `wait`.
>
> ```sh
> trap 'echo trapped' TERM
> /bin/sleep 4
> echo done
> ```
>
> ```sh
> trap 'echo trapped' TERM
> /bin/sleep 4 &
> wait
> echo "wait=$? done"
> ```
>
> > [!success]- Answer
> > The first prints nothing for about 3 more seconds; at 4 seconds `sleep` exits and the shell prints `trapped` and then `done`.
> > The trap is deferred while a foreground command runs (`POSIX.1-2024 XCU 2.12`).
> > The second prints `trapped` and `wait=143 done` at about 1 second, because a trapped signal makes `wait` return at once with a status above 128; `sleep` is still running and becomes an orphan.
> > Run on 2026-11-29 under bash 5.3.20, dash, and macOS `/bin/sh`: both scripts matched, elapsed 4.0 s and 1.0 s.
> >
> > Follow-up: What does the second script print under ksh93, and under yash?

> [!question] L5: Why must you write `kill -TERM -- -"$pgid"` and not `kill -TERM -"$pgid"`?
>
> > [!success]- Answer
> > `POSIX.1-2024 XCU kill` says that if the first argument is a negative integer it is read as `-signal_number`, not as a negative PID, and that a negative first PID operand "should be preceded by `--`" to keep it from being read as an option.
> > After `-TERM` the `-123` is no longer the first argument, but an operand that begins with a hyphen is still ambiguous, and the standard requires applications to use `--` when they mean a process group.
> > The `--` ends option parsing so `-123` is an operand that selects group 123, in every shell and every `kill` utility.
> >
> > Follow-up: What does `kill -TERM 0` signal, and why is it dangerous in a trap?

> [!question] L6: Why does `kill "$!"` after `producer | consumer &` leave `producer` running, and what is the portable fix?
>
> > [!success]- Answer
> > `POSIX.1-2024 XCU 2.5.2` ties `$!` to the asynchronous AND-OR list and names one process; shells record the last stage (dash assigns `backgndpid` at each `FORK_BG` fork, so the last wins).
> > `kill` therefore reaches `consumer`, and `producer` dies only when it next writes and receives `SIGPIPE`.
> > Start the pipeline under a launcher that calls `setsid` (the lab's `newsession.c` does), so its PID is also its group ID, and signal `-- -"$pgid"`; or put it in a cgroup.
> >
> > Follow-up: Why does a producer that blocks on input never die from `SIGPIPE`?

> [!question] L6: Debug this: why does `docker stop` take 10 seconds and exit with status 137 when the entrypoint is `["/bin/sh", "-c", "/app/daemon & wait"]`, and how do you fix it?
>
> ```sh
> #!/bin/sh
> /app/daemon &
> wait
> ```
>
> > [!success]- Answer
> > The shell is PID 1 of the container's namespace, which Linux protects: `sig_task_ignored` drops a signal whose handler is `SIG_DFL` (`pid_namespaces(7)`), and the script installs no `TERM` trap.
> > Docker waits out its grace period and sends `SIGKILL`, hence `128 + 9 = 137`.
> > Replace the script with `exec /app/daemon` (and give the daemon a `SIGTERM` handler, since it is now PID 1), or keep the shell and add a trap that forwards `TERM` to the daemon and waits for it, or run under `docker run --init`.
> >
> > Follow-up: Why is a signal blocked with `sigprocmask` delivered to `tini` rather than dropped?

> [!question] L6: What is the Wait and Cooperative Exit protocol, and how does a child break it?
>
> > [!success]- Answer
> > `Ctrl-C` sends `SIGINT` to the whole foreground group, so the shell and its child both see it (`POSIX.1-2024 XBD 11.1.9`).
> > A WCE shell records it, waits for the child, and aborts the script only if the child itself died of `SIGINT`; bash does this with `wait_sigint_received` and `child_caught_sigint` in `jobs.c`.
> > A child that catches `SIGINT`, cleans up, and exits with a status looks like a program that used `Ctrl-C` for its own purpose, so the loop around it continues.
> > The child must reset `SIGINT` to the default and re-raise it.
> >
> > Follow-up: Why does dash call `raise(SIGINT)` in `waitforjob` only when job control is on?

> [!question] L7: Why does GNU `timeout` ignore the signal before `kill(0, sig)` and then send `SIGCONT`?
>
> > [!success]- Answer
> > Group 0 includes the sender, so without `signal(sig, SIG_IGN)` in `send_sig` the sender would re-enter its own handler in a loop (`SIGCHLD` is exempt because its handler sends nothing).
> > A stopped process keeps a termination signal pending until it is continued, so `cleanup` follows any signal other than `KILL` and `CONT` with `SIGCONT` to the child and the group; systemd does the same after `KillSignal=`.
> > It also puts itself in its own group with `setpgid(0, 0)` unless `--foreground`, so the group is exactly the command's tree.
> >
> > Follow-up: What does `timeout` fail to reach, and what reaches it?

> [!question] L7: List the failure modes of `PR_SET_PDEATHSIG` and how it interacts with subreapers and `execve`.
>
> > [!success]- Answer
> > The setting is cleared in a forked child, so call `prctl` in the child after `fork`.
> > If the parent is already gone when `prctl` runs, no signal is sent, so record the parent PID before `fork` and compare `getppid()` after.
> > The "parent" is the thread that created the child, so a worker thread that forks and then exits delivers the signal while the process lives.
> > It is preserved across `execve` except for set-user-ID, set-group-ID, and file-capability binaries, and cleared on a change of effective or filesystem IDs.
> > It also fires when each subreaper the child is later reparented to terminates.
> >
> > Follow-up: Why does `orphanwatch.c` re-check `getppid()` after `prctl`?

> [!question] L7: Why can a non-interactive shell not trap a signal that was ignored on entry, and where is that rule broken?
>
> > [!success]- Answer
> > `POSIX.1-2024 XCU 2.15 trap` forbids it so a launcher such as `nohup` can guarantee that a script and its children keep the signal ignored.
> > bash records `SIG_HARD_IGNORE` from the original disposition (`GETORIGSIG`, `SETORIGSIG`), dash records `S_HARD_IGN` in `setsignal`, and mksh documents it in `mksh.1`.
> > zsh allows the trap on purpose (ChangeLog 2019-05-13, zsh-workers 44259); on this host zsh 5.9.2 printed `caught` both natively and under `--emulate sh`, and the child then sees `SIG_DFL` across `exec`.
> > Under `--emulate sh` that contradicts the standard.
> >
> > Follow-up: How would you make a wrapper robust against both behaviors?

> [!question] L7: Which teardown tools still work against a service that double-forks and calls `setsid`?
>
> > [!success]- Answer
> > Signals to the shell's PID or group miss it, and `PR_SET_PDEATHSIG` misses it if it was not set before the fork chain.
> > A subreaper that adopts the orphan can find it through `SIGCHLD`, and a cgroup contains it regardless: `cgroup.kill` (Linux 5.14 and later) sends `SIGKILL` to every process in the tree and handles concurrent forks, and systemd `KillMode=control-group` does this on stop.
> > Choose the cgroup when descendants are untrusted or unknown.
> >
> > Follow-up: What does writing `cgroup.kill` in a threaded cgroup return, and why?

## Related

Prerequisites: [[Output-Interleaving-and-Append-Atomicity]]

Next: [[Graceful-Shutdown]]

See also: [[Background-Jobs-and-wait]], [[Bounded-Job-Pools]], [[Named-Pipes-for-IPC]], [[Descriptor-Semaphores]], [[xargs-P]], [[GNU-parallel]], [[Overlap-Prevention-and-Missed-Runs]], [[systemd-Timers]]

## Further reading

- [POSIX.1-2024 XCU chapter 2](https://pubs.opengroup.org/onlinepubs/9799919799/utilities/V3_chap02.html): `2.5.2` (`$!`), `2.8.2` (status above 128), `2.9.3.1` (asynchronous lists), `2.12` (signals and the two trap-timing rules), `2.13` (subshell and utility environments), `2.15` (`trap`, `exit`).
- [POSIX.1-2024 XSH `kill`](https://pubs.opengroup.org/onlinepubs/9799919799/functions/kill.html): the four targets, the `SIGCONT` session exception, and the zombie and null-signal rationale.
- [POSIX.1-2024 XSH `_Exit`](https://pubs.opengroup.org/onlinepubs/9799919799/functions/_Exit.html): children are not terminated, reparenting, and the two `SIGHUP` cases with their rationale.
- [Cracauer, "Proper handling of SIGINT/SIGQUIT"](https://www.cons.org/cracauer/sigint.html): the IUE, WUE, and WCE shell policies and what a child owes the shell.
- [pid_namespaces(7)](https://man7.org/linux/man-pages/man7/pid_namespaces.7.html): why a namespace init ignores signals it has no handler for.
- [PR_SET_PDEATHSIG(2const)](https://man.archlinux.org/man/PR_SET_PDEATHSIG.2const.en.raw) and [PR_SET_CHILD_SUBREAPER(2const)](https://man.archlinux.org/man/PR_SET_CHILD_SUBREAPER.2const.en.raw): the parent-death signal's fork, exec, and thread rules, and subreaper adoption.
- [pidfd_send_signal(2)](https://man7.org/linux/man-pages/man2/pidfd_send_signal.2.html): race-free signaling and the 6.9 process-group flag.
- [Linux cgroup v2 guide](https://www.kernel.org/doc/html/latest/admin-guide/cgroup-v2.html): `cgroup.kill`.
- [systemd.kill(5)](https://man7.org/linux/man-pages/man5/systemd.kill.5.html): `KillMode=`, `KillSignal=`, and the `SIGCONT` that follows it.
- [coreutils `timeout.c`](https://github.com/coreutils/coreutils/blob/master/src/timeout.c): the reference for group teardown.
- [tini `src/tini.c`](https://github.com/krallin/tini/blob/master/src/tini.c): a container init that blocks, collects, forwards, and reaps.
- [bash `trap.c`, `jobs.c`, `builtins/wait.def`](https://mirrors.kernel.org/gnu/bash/bash-5.3.tar.gz) and [dash `jobs.c`](https://git.kernel.org/pub/scm/utils/dash/dash.git/tree/src/jobs.c): how two shells defer a trap and interrupt `wait`.
