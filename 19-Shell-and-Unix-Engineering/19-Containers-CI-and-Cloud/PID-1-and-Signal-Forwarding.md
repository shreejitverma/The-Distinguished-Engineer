---
type: concept
track: [sde, distinguished, cloud-ai]
level:
status: solid
last_reviewed:
sources:
  - "https://pubs.opengroup.org/onlinepubs/9799919799/utilities/V3_chap02.html"
  - "https://pubs.opengroup.org/onlinepubs/9799919799/utilities/wait.html"
  - "https://pubs.opengroup.org/onlinepubs/9799919799/functions/V2_chap02.html"
  - "https://man7.org/linux/man-pages/man7/pid_namespaces.7.html"
  - "https://man7.org/linux/man-pages/man2/kill.2.html"
  - "https://man7.org/linux/man-pages/man7/signal.7.html"
  - "https://man7.org/linux/man-pages/man2/unshare.2.html"
  - "https://raw.githubusercontent.com/torvalds/linux/master/kernel/signal.c"
  - "https://raw.githubusercontent.com/torvalds/linux/master/kernel/fork.c"
  - "https://raw.githubusercontent.com/torvalds/linux/master/kernel/exit.c"
  - "https://raw.githubusercontent.com/torvalds/linux/master/kernel/pid_namespace.c"
  - "https://sources.debian.org/data/main/b/bash/5.3-4/jobs.c"
  - "https://sources.debian.org/data/main/b/bash/5.3-4/builtins/wait.def"
  - "https://sources.debian.org/data/main/d/dash/0.5.12-12/src/jobs.c"
  - "https://sources.debian.org/data/main/d/dash/0.5.12-12/src/trap.c"
  - "https://raw.githubusercontent.com/mirror/busybox/master/shell/ash.c"
  - "https://raw.githubusercontent.com/MirBSD/mksh/master/histrap.c"
  - "https://raw.githubusercontent.com/krallin/tini/master/src/tini.c"
  - "https://raw.githubusercontent.com/krallin/tini/master/README.md"
  - "https://blog.phusion.nl/docker-and-the-pid-1-zombie-reaping-problem/"
  - "https://docs.docker.com/reference/cli/docker/container/stop/"
  - "https://docs.docker.com/reference/cli/docker/container/run/"
  - "https://docs.docker.com/reference/cli/docker/container/attach/"
  - "https://docs.docker.com/reference/dockerfile/"
  - "https://kubernetes.io/docs/concepts/workloads/pods/pod-lifecycle/"
  - "https://kubernetes.io/docs/tasks/configure-pod-container/share-process-namespace/"
  - "https://kubernetes.io/docs/concepts/policy/pid-limiting/"
  - "https://nvd.nist.gov/vuln/detail/CVE-2019-5736"
  - "https://pubs.opengroup.org/onlinepubs/9799919799/utilities/kill.html"
  - "https://docs.docker.com/engine/security/seccomp/"
  - "https://raw.githubusercontent.com/moby/profiles/main/seccomp/default.json"
  - "https://man7.org/linux/man-pages/man1/systemd.1.html"
  - "https://ubuntu.com/blog/ubuntu-23-10-restricted-unprivileged-user-namespaces"
---

# PID 1 and Signal Forwarding

> [!summary] Claim
> The first process of a container is the one process the Linux kernel refuses to kill with a signal it has no handler for, so a shell or an application started as PID 1 must either install handlers and forward signals to its children, or replace itself with `exec` so that the real program is PID 1.

Part of [Containers, CI, and Cloud](README.md) in [Shell and Unix Engineering](../README.md).

## TL;DR

- Mechanism: the kernel marks the first process of a PID namespace `SIGNAL_UNKILLABLE`, and a signal whose disposition is `SIG_DFL` is dropped before delivery when it comes from inside the namespace, or from outside it unless it is `SIGKILL` or `SIGSTOP` (Linux `kernel/signal.c`, `sig_task_ignored`, as of 2026-11).
- Rule: end an entrypoint script with `exec "$@"`, or, when it must outlive the application, `trap` the stop signals, run the child in the background, `wait` in a loop, and exit with the child's status.
- Trap: `docker stop` sends `SIGTERM`, a PID 1 with no handler ignores it, and the daemon waits 10 seconds and sends `SIGKILL`, which kills every process in the container uncleanly.
- Portability fact: a trapped signal makes `wait` return at once with a status above 128 in POSIX shells, but only after the foreground command finishes when no `wait` is running, and ksh93 returns 1 from an interrupted `wait`.
- When not to use it: a shell loop is the wrong PID 1 for a container that runs several processes or spawns grandchildren, because it cannot reap adopted orphans reliably; use `docker run --init`, `tini`, or `dumb-init`.

## Mental model

```mermaid
flowchart TD
    Stop["docker stop or kubelet<br/>kill(PID 1, SIGTERM)"] --> Kernel{"Kernel send path<br/>sig_task_ignored()"}
    Kernel -- "PID 1 has no handler<br/>disposition SIG_DFL" --> Dropped["Signal dropped<br/>kill() still returns 0"]
    Kernel -- "PID 1 installed a handler" --> Handler["Handler runs<br/>wrapper or application"]
    Handler --> Fwd["Wrapper: kill -s TERM child<br/>then wait for the child"]
    Fwd --> Exit["Child finishes cleanup<br/>PID 1 exits with its status"]
    Dropped --> Grace["Grace period expires<br/>10 s docker, 30 s Kubernetes"]
    Grace --> Kill["SIGKILL from the parent namespace<br/>always delivered"]
    Kill --> Zap["PID 1 dies, kernel SIGKILLs<br/>every process in the namespace"]
    Exit --> Clean["Container stops cleanly"]
```

The orchestrator signals the container's first process from outside its PID namespace, and the kernel decides at send time whether the signal is dropped.
With no handler installed, `SIGTERM` is silently dropped and the sender sees success, so the only remaining path is the grace period followed by `SIGKILL`, which the kernel forces through, and the death of PID 1 makes the kernel kill everything else in the namespace.
With a handler, as a forwarding wrapper or a well-written application installs, the signal runs the handler, which relays it to the real child and keeps waiting so that the child can finish and the container exits with the child's status.
The `exec` form removes the wrapper: the application itself is PID 1 and must install the handler, which is the same decision one level down.

## How it works

### PID 1 is special in the kernel, not in the shell

A PID namespace has a first process with PID 1 inside it.
When `copy_process()` creates a task that is the child reaper of its namespace, it records it in `ns->child_reaper` and sets `SIGNAL_UNKILLABLE` in its signal flags (Linux `kernel/fork.c`, `copy_process`, as of 2026-11).
That flag is the whole mechanism: it is what makes the process immune to signals it did not ask for.
The same flag is why the kernel forbids `CLONE_PARENT` for such a process, since a sibling of init would have no parent to reap it (Linux `kernel/fork.c`, `copy_process`).

The send path decides at generation time.
`prepare_signal` returns `!sig_ignored(...)`, so a signal that is ignored is never queued and does not even interrupt a blocking system call (Linux `kernel/signal.c`, `prepare_signal`).
`sig_ignored` calls `sig_task_ignored`, which has two relevant rules (Linux `kernel/signal.c`, `sig_task_ignored`):

1. For the global init, `SIGKILL` and `SIGSTOP` are always ignored (`is_global_init(t) && sig_kernel_only(sig)`).
2. For any task with `SIGNAL_UNKILLABLE` whose handler is `SIG_DFL`, the signal is ignored unless it is forced and is `SIGKILL` or `SIGSTOP` (`handler == SIG_DFL && !(force && sig_kernel_only(sig))`).

The `force` flag is computed in `send_signal_locked`.
It is true when the sender is in an ancestor PID namespace (the sender has no PID in the target's namespace, so `task_pid_nr_ns(current, task_active_pid_ns(t))` is 0), or when the signal is kernel-generated (`SEND_SIG_PRIV`, or `si_code == SI_KERNEL`), and in the ancestor case the kernel rewrites `si_pid` to 0 (Linux `kernel/signal.c`, `send_signal_locked`).
A second filter exists at dequeue time: when the action is the default, `get_signal` skips any signal that is not `sig_kernel_only` for a `SIGNAL_UNKILLABLE` task, with the comment "Global init gets no signals it doesn't want.
Container-init gets no signals it doesn't want from same container" (Linux `kernel/signal.c`, `get_signal`).

The man pages state the same contract in prose.
"Only signals for which the "init" process has established a signal handler can be sent to the "init" process by other members of the PID namespace.
This restriction applies even to privileged processes" and a process in an ancestor namespace can signal the init of a child namespace "only if the "init" process has established a handler for that signal", except that `SIGKILL` and `SIGSTOP` "are forcibly delivered when sent from an ancestor PID namespace" (`pid_namespaces(7)`).
`kill(2)` adds the global case: "The only signals that can be sent to process ID 1, the init process, are those for which init has explicitly installed signal handlers."

The result is a four-cell table, and the lab proves it where a PID namespace can be created.

| Sender | PID 1 disposition | `SIGTERM` | `SIGKILL` |
|---|---|---|---|
| Same namespace (a sibling, `kill -9 1` inside the container) | `SIG_DFL` | dropped, `kill()` returns 0 | dropped, `kill()` returns 0 |
| Same namespace | handler | delivered | not catchable, dropped |
| Ancestor namespace (the container runtime, `docker stop`) | `SIG_DFL` | dropped | forced, PID 1 dies |
| Ancestor namespace | handler | delivered, `si_pid` is 0 | forced, PID 1 dies |

Two consequences matter in practice.
First, a process that is not PID 1 behaves normally: the flag is set only for the namespace's reaper, so with a shared PID namespace in Kubernetes the application is no longer PID 1 and a default `SIGTERM` kills it again (see the Kubernetes section).
Second, `SIGINT` from a keyboard is also a signal with default disposition for a PID 1 without a handler, so Ctrl-C appears to do nothing; Docker documents it: "A process running as PID 1 inside a container is treated specially by Linux: it ignores any signal with the default action.
So, the process doesn't terminate on SIGINT or SIGTERM unless it's coded to do so" (Docker `docker attach` reference, as of 2026-11).

### When PID 1 dies, so does everything

When the last thread of the namespace's init exits, `find_child_reaper` calls `zap_pid_ns_processes` (Linux `kernel/exit.c`, `find_child_reaper`).
That function disables PID allocation, ignores `SIGCHLD` so that dying children auto-reap, sends `SIGKILL` to every remaining task in the namespace, and waits until none are left (Linux `kernel/pid_namespace.c`, `zap_pid_ns_processes`).
`pid_namespaces(7)` states the user-visible result: "If the "init" process of a PID namespace terminates, the kernel terminates all of the processes in the namespace via a SIGKILL signal", and later `fork(2)` calls into that namespace fail with `ENOMEM`.
This is the second half of the shutdown trap: the application's own children get no chance to run their handlers, because the kernel kills them as a side effect of PID 1's exit, not because anyone chose to.
Phusion's 2015 write-up describes the same failure for a bash entrypoint: bash receives `SIGTERM`, terminates without signalling its children, and the kernel then `SIGKILL`s the rest (Phusion, "Docker and the PID 1 zombie reaping problem", 2015-01-20).

For the global init the kernel panics instead: `do_exit` calls `panic("Attempted to kill init! ...")` when the last thread of the global init exits (Linux `kernel/exit.c`, `do_exit`).
A container's PID 1 is never the global init, so its exit is survivable for the host.

### The container runtime's side

`docker stop` sends the container's stop signal to PID 1, and "after a grace period, SIGKILL" (Docker `docker container stop` reference, as of 2026-11).
The stop signal is `SIGTERM` unless the image sets `STOPSIGNAL` or the container runs with `--stop-signal` (Docker `Dockerfile` reference, `STOPSIGNAL`).
The default timeout "is 10 seconds for Linux containers, and 30 seconds for Windows containers", configurable with `--timeout` or `--stop-timeout`.
`docker run` and `docker attach` default to `--sig-proxy=true`, which proxies signals received by the CLI to the container's main process (Docker `docker container run` reference).
`docker run --init` "indicate[s] that an init process should be used as the PID 1 in the container", reaping zombies; the bundled `docker-init` "is backed by tini" (Docker `docker container run` reference; the flag is marked API 1.25+).
`STOPSIGNAL` and the signal sent by Ctrl-C are independent: Ctrl-C sends `SIGINT` "regardless of the STOPSIGNAL setting" (Docker `Dockerfile` reference).

The Dockerfile `ENTRYPOINT` shell form is the classic way to lose the signal: it "starts your ENTRYPOINT as a subcommand of `/bin/sh -c`, which does not pass signals", so "your executable doesn't receive a SIGTERM from `docker stop`" (Docker `Dockerfile` reference, `ENTRYPOINT`).
Whether a given `/bin/sh -c 'cmd'` execs its last command depends on the shell: `sh -c 'cmd1; cmd2'` execs the last command in bash 5.1 and later, zsh, ksh93, yash, BusyBox ash, and upstream dash (Alpine 0.5.12, Homebrew 0.5.13), and forks it in Debian's dash 0.5.12-12 package, mksh, posh, and bash 4.4 and older (measured in the shell matrix, 2026-10 and 2026-12).
The Docker reference's own advice for scripts is `exec`: "ensure that the final executable receives the Unix signals by using exec and gosu".
The full exec-form versus shell-form treatment is in [[Dockerfile-Shell-and-Exec-Form]]; this note starts from the case where the process that ends up as PID 1 is a shell or an application, and asks what it must do.

### Kubernetes

The kubelet "attempts graceful shutdown" by "first sending a TERM (aka. SIGTERM) signal, with a grace period timeout, to the main process in each container", and "once the grace period has expired, the KILL signal is sent to any remaining processes"; the default grace period is 30 seconds (Kubernetes Pod Lifecycle, as of 2026-11).
So the Kubernetes sequence has the same shape as Docker's, with a longer default.
With `shareProcessNamespace: true` the container process "no longer has PID 1", and `kill -HUP 1` "will signal the pod sandbox (/pause in the above example)" (Kubernetes, Share Process Namespace between Containers in a Pod, as of 2026-11).
By the kernel rules above, an application in a shared namespace is not `SIGNAL_UNKILLABLE`, so a default `SIGTERM` then terminates it, while the pause process (the namespace's init) is the one that is hard to kill.
Probes, init containers, and readiness during termination are in [[Probes-and-Init-Containers]].

### What a shell must do as PID 1 or as a wrapper

A POSIX shell gives a script three tools, and each has a precisely specified timing.

`trap` sets the action for a signal.
"Signals that were ignored on entry to a non-interactive shell cannot be trapped or reset, although no error need be reported when attempting to do so" (POSIX.1-2024 XCU 2.15, `trap`).
Commands executed by the shell inherit its signal actions unless `trap` changed them (POSIX.1-2024 XCU 2.12).
After `fork` a child inherits dispositions, and across `execve` handled signals reset to default while ignored signals stay ignored (`signal(7)`).
So a `trap` is never inherited by the program you `exec`, but `trap '' TERM` is, and an entrypoint that ignores `SIGTERM` for itself starts an application that also ignores it.

Delivery timing is the part that surprises people.
"When a signal for which a trap has been set is received while the shell is waiting for the completion of a utility executing a foreground command, the trap associated with that signal shall not be executed until after the foreground command has completed" (POSIX.1-2024 XCU 2.12).
"When the shell is waiting, by means of the wait utility, for asynchronous commands to complete, the reception of a signal for which a trap has been set shall cause the wait utility to return immediately with an exit status >128, immediately after which the trap associated with that signal shall be taken" (POSIX.1-2024 XCU 2.12).
That asymmetry is why a forwarder runs the child in the background and calls `wait`: a foreground `/usr/sbin/app` would hold the trap until the application had already exited.

`wait "$pid"` returns the child's real status, "if the process terminated abnormally due to the receipt of a signal, the exit status shall be greater than 128 and shall be distinct from the exit status generated by other signals, but the exact value is unspecified" (POSIX.1-2024 `wait`).
Once a PID has been successfully waited for it is forgotten, so a second `wait` on it returns 127 (POSIX.1-2024 `wait`: "wait shall treat them as if they were known process IDs that exited with exit status 127").
An interrupted `wait` does not forget the PID, because the child has not terminated; that is why the second `wait` works.
The ambiguity POSIX leaves is that a status above 128 can mean "interrupted" (XCU 2.12), "killed by a signal", or "the child exited with that code"; the `wait` application usage already notes "there is no way for the application to know if the waited-for process exited with that value or was killed by a signal" (POSIX.1-2024 `wait`), so a robust loop does not infer anything from the number.
Instead its trap sets a flag, and the loop combines the flag with `kill -0 "$child"`, because neither alone is enough (measured in the shell matrix under load, 2026-12-05):

- `kill -0` alone races: when the forwarded signal ends the child and the shell reaps it before `kill -0` runs, the loop stops with the interrupted status in hand, so the wrapper exits 129 for a forwarded `HUP` instead of the application's 43 (BusyBox ash 1.37.0, Alpine image, 9 of 240 runs).
- The flag alone races the other way: zsh 5.9 can run the trap and still let `wait` collect the child's real status, so a loop that waits again because the flag is set gets 127 and "pid N is not a child of this shell" (`zsh --emulate sh`, Debian image, 1 of 45 runs).
- Together: no trap means `wait` returned the child's status; a trap and a child that still exists (a zombie counts) means `wait` was interrupted, so wait again; a trap and a reaped child means one more `wait`, which returns the status if no `wait` reported it yet and 127 if the last one already did.

Implementations realize the early return differently.
Bash's `wait` builtin sets `status = 128 + wait_signal_received` after a longjmp out of the wait (bash-5.3 `builtins/wait.def`, `wait_builtin`).
Dash's `waitcmd` returns `128 + pending_sig` when `dowait` reports a signal, and its `waitproc` combines a non-blocking `wait3` with `sigsuspend` so that "waitcmd exits promptly upon the reception of a signal" (dash 0.5.12 `src/jobs.c`, `waitcmd`, `waitproc`).
BusyBox ash does the same, returning `128 | pending_sig` from `waitcmd`, and installs a `SIGCHLD` handler because, in its source's words, "SIG_DFL handler does not wake sigsuspend()" (BusyBox `shell/ash.c`, `waitcmd`, and the comment in `waitone` above its `waitproc` call, as of 2026-11).
ksh93 returns 1 from an interrupted `wait` instead of a value above 128 (measured in the shell matrix, ksh93u+m 1.0.10 and ksh93u+ 2012, 2026-10).
zsh 5.9 can fail to return early when a `SIGCHLD` from the sender's exit lands in the same wake-up as the trapped signal, so a test that signals a zsh wrapper must keep the sender alive afterwards (measured in the shell matrix, 2026-10).

The canonical forwarder therefore has five parts, and the lab's `entry-forward.sh` is exactly this:

1. Set the traps before starting the child, so that no signal can arrive while no handler exists.
2. Start the child in the background and record `$!`.
3. In a loop, clear a flag and `wait` for it; if no trap set the flag, stop; if the child still exists, wait again; otherwise collect it with one last `wait` and keep the earlier status if that one returns 127.
4. In the trap action, set the flag and `kill -s SIGNAL "$child"`, never anything slower, and tolerate the child being gone.
5. `exit` with the last `wait` status, so that the container's exit code reports the application's.

Where the last status is above 255 (ksh93 reports 256 + N, yash reports 384 + N for a signalled child), POSIX.1-2024 says that for `exit n` with such a value "the wait status of the shell or subshell shall indicate that it was terminated by that signal" (POSIX.1-2024 XCU 2.15, `exit`, Austin Group Defect 51), which is the right thing for a wrapper.
macOS ksh93u+ 2012 does so: its parent bash reports `ksh -c 'exit 271'` as 143, death by `SIGTERM`, not as 15 (measured on the macOS host, 2026-11-28); yash and ksh93u+m are not measured here, so a wrapper that cares should test it on its shell.

### Who reaps adopted orphans

PID 1 is the parent of every orphan in the namespace (`pid_namespaces(7)`, "Adoption of orphaned children"; Linux `kernel/exit.c`, `find_child_reaper`, `find_new_reaper`), so a PID 1 that never calls `wait` accumulates zombies; the full mechanism is in [[Zombies-and-Orphans]].
Shells differ in how they reap, and the difference decides whether a script is a tolerable PID 1.
Bash installs `sigchld_handler`, which calls `waitchld(-1, 0)`, a `waitpid(-1, ...)` loop, so it reaps any child, including adopted ones, asynchronously as they die (bash-5.3 `jobs.c`, `sigchld_handler`, `waitchld`).
Dash's `SIGCHLD` handler only sets `gotsigchld` (dash 0.5.12 `src/trap.c`, `onsig`), and it collects statuses with `wait3` only inside `dowait`, which runs from `waitcmd`, `waitforjob`, and `showjobs` (dash 0.5.12 `src/jobs.c`); a dash that is idle in a builtin never reaps, and one blocked in `wait` reaps whatever `wait3(-1)` returns.
That reading of the source is not a measurement; no lab here runs a shell as PID 1, so treat it as a claim to test on the shell you ship.
`tini` closes the gap with a different design: it blocks every signal with `sigprocmask` except the synchronous fault signals and `SIGTTIN` and `SIGTTOU` (`SIGFPE`, `SIGILL`, `SIGSEGV`, `SIGBUS`, `SIGABRT`, `SIGTRAP`, `SIGSYS`; tini `src/tini.c`, `configure_signals`), loops on `sigtimedwait`, forwards each with `kill(child, sig)` (or `kill(-child, sig)` with `-g`), and runs `reap_zombies`, a `waitpid(-1, ..., WNOHANG)` loop, so no signal is lost to handler timing (tini `src/tini.c`, `wait_and_forward_signal`, `reap_zombies`, as of 2026-11).
Its README and the next note cover the details: [[tini-and-dumb-init]].

## Numbers and limits

| Quantity | Value | Source, date |
|---|---|---|
| PID of the first process in a PID namespace | 1 | `pid_namespaces(7)` |
| Default `docker stop` grace period, Linux containers | 10 s | Docker `docker container stop` reference, as of 2026-11 |
| Default `docker stop` grace period, Windows containers | 30 s | same page |
| Default stop signal | `SIGTERM`; override with `STOPSIGNAL` or `--stop-signal` | Docker `Dockerfile` reference, as of 2026-11 |
| Kubernetes default `terminationGracePeriodSeconds` | 30 s | Kubernetes Pod Lifecycle, as of 2026-11 |
| Signals that no process can catch, block, or ignore | `SIGKILL`, `SIGSTOP` | POSIX.1-2024 XSH 2.4.3; `signal(7)` |
| Exit status of a child killed by `SIGTERM`, `SIGKILL`, `SIGHUP`, `SIGINT` | 143, 137, 129, 130 in most shells | 128 + N; known per-shell exceptions below |
| Same, in ksh93 and yash | 256 + N (271 for `SIGTERM`), 384 + N (399) | measured in the shell matrix, 2026-10 |
| `wait` status when a trapped signal interrupts it | above 128; 143 for `SIGTERM` in bash and dash; 1 in ksh93 | POSIX.1-2024 XCU 2.12; bash-5.3 `wait.def`; dash `jobs.c`; matrix, 2026-10 |
| Failure of `fork` after PID 1 of a namespace exits | `ENOMEM` | `pid_namespaces(7)` |
| Lab on this host (macOS, `sh` = bash 5.3.15, bats TAP) | 11 of 11 tests passed, including the 3 kernel tests that took their refusal branch | produced by the lab, 2026-11-28 |
| Lab PID-namespace results (`INIT_PID=1`, `INIT_SIGNAL=9`, ...) | not produced here: macOS has no PID namespaces | the matrix decides |

The numbers that bound the failure are the grace period and the application's drain time: the application must finish cleanup in less than the grace period minus the time the signal takes to reach it, and every second of an ignored `SIGTERM` is a second of wasted grace.

## Portability

| Shell or platform | `wait` interrupted by a trapped signal | Untrapped `SIGTERM` to a non-interactive shell running a child | `sh -c 'a; b'` execs `b` | Status of a child killed by `SIGTERM` |
|---|---|---|---|---|
| POSIX sh (specification) | returns at once, status above 128 (XCU 2.12) | default action; actions inherited (XCU 2.12) | not specified | above 128, distinct per signal, exact value unspecified (`wait`) |
| macOS bash 3.2.57 | lab asserts above 128 (matrix pending) | lab asserts the shell dies | forks (bash 4.4 and older fork; matrix) | 143 |
| bash 5.3 | `128 + wait_signal_received` (`wait.def`); 143 measured on 5.3.15 | lab asserts the shell dies; measured on 5.3.15 | execs (5.1 and later; matrix) | 143 |
| zsh 5.9 native | lab asserts above 128; can miss the signal if `SIGCHLD` coincides (matrix) | lab asserts the shell dies | execs (matrix) | 143 |
| zsh `--emulate sh` | same as native zsh (lab asserts above 128) | lab asserts the shell dies | execs (matrix) | 143 |
| dash 0.5.12 | `128 + pending_sig`, 143 (`jobs.c`, `waitcmd`) | lab asserts the shell dies | forks (matrix) | 143 |
| ksh93u+m 1.0.10 and ksh93u+ 2012 | 1 (matrix); lab asserts 1 | lab asserts the shell dies | execs (matrix) | 271, which is 256 + 15 (matrix) |
| mksh R59 | lab asserts above 128 | catches `SIGTERM` itself (`histrap.c`, `inittraps`: `setsig(&sigtraps[SIGTERM], trapsig, ...)`) and acts on it only when the foreground child ends, then `runtrap` sets status 143 and unwinds; lab asserts the wrapper is alive a second later and exits 143 after the application does (matrix, Alpine R59 2020/10/31 and Debian R59 2025/04/26, 2026-12) | forks (matrix); Alpine's R59 2020 differs on async jobs | 143 |
| yash 2.58.1 | lab asserts above 128 | lab asserts the shell dies | execs (matrix) | 399, which is 384 + 15 (matrix) |
| posh 0.14.1 | lab asserts above 128 | catches `SIGTERM` (its `SigCgt` mask has bit 15) and, like mksh, dies with 143 only when the foreground child ends (lab, matrix 2026-12) | forks (matrix) | 143 |
| BusyBox ash 1.37.0 | 128 OR-ed with `pending_sig`, 143 (`ash.c`, `waitcmd`) | lab asserts the shell dies | execs (matrix) | 143 |

Utilities: the labs use only the `kill` builtin, which every shell above provides, and `awk`, `grep`, and `sed` in their portable subsets, so GNU, BSD and macOS, BusyBox, and uutils differences do not affect the assertions.
The one external behavior that matters is `kill -s NAME`, the POSIX spelling; `kill -TERM` and `kill -15` are the XSI-option forms `kill -signal_name` and `kill -signal_number` (POSIX.1-2024 `kill`, SYNOPSIS), so scripts for this purpose use `-s`.
Every "lab asserts" cell is a per-family assertion in the bats file that the integrator's matrix runs; the "matrix" cells cite the confirmed divergences from earlier matrix runs; only the bash 5.3.15 cells were run for this note.

## Worked example

The lab is [lab](../labs/19-pid-1-and-signal-forwarding/).
It compiles two small C programs with `"${CC:-cc}"`: `sigprobe.c`, the "application" (it logs `READY pid=P ppid=PP`, then logs each signal it handles), and `pid1_probe.c`, which tries to create a PID namespace and become its PID 1.
Six shell wrappers run under the shell under test: `entry-naive.sh`, `entry-exec.sh`, `entry-forward.sh`, `entry-forward-once.sh`, `entry-trap-defer.sh`, and `entry-wait-intr.sh`.

The correct forwarder, verbatim:

```sh
#!/bin/sh
# Correct forwarding wrapper: trap, background the child, wait in a loop, exit with its status.
# Usage: entry-forward.sh TARGET LOG [LINGER_SECS]
child=
trapped=0
# shellcheck disable=SC2329 # invoked from the trap strings below
forward() {
  trapped=1
  if [ -n "$child" ]; then
    kill -s "$1" "$child" 2>/dev/null
  fi
}
trap 'forward TERM' TERM
trap 'forward HUP' HUP
trap 'forward USR1' USR1
"$1" serve "$2" "${3:-0}" &
child=$!
while :; do
  trapped=0
  wait "$child"
  rc=$?
  # No trap ran, so wait returned the child's own status.
  [ "$trapped" -eq 1 ] || break
  # A trap ran. A child that still exists (even as a zombie) means wait was interrupted: wait again.
  if kill -0 "$child" 2>/dev/null; then
    continue
  fi
  # The child is gone and the shell has reaped it. If no wait has reported it yet, this one returns its
  # status at once; if the last wait already did (zsh can run the trap and still collect the child),
  # the PID is no longer known and wait returns 127, so the status in hand is the child's.
  wait "$child" 2>/dev/null
  last=$?
  [ "$last" -eq 127 ] || rc=$last
  break
done
exit "$rc"
```

The buggy variant differs in one place: it waits once, so the trapped signal ends the only `wait` and the wrapper exits while the application is still shutting down.

```sh
#!/bin/sh
# Buggy forwarder: the same traps, but one wait.
# The trapped signal ends that wait early, so the wrapper exits while the child is still shutting down.
# Usage: entry-forward-once.sh TARGET LOG [LINGER_SECS]
child=
# shellcheck disable=SC2329 # invoked from the trap strings below
forward() {
  if [ -n "$child" ]; then
    kill -s "$1" "$child" 2>/dev/null
  fi
}
trap 'forward TERM' TERM
trap 'forward HUP' HUP
"$1" serve "$2" "${3:-0}" &
child=$!
wait "$child"
exit "$?"
```

The deferral probe shows that a trap set around a foreground command waits for it:

```sh
#!/bin/sh
# A trap set while a foreground command runs is deferred until that command completes.
# Usage: entry-trap-defer.sh TARGET LOG MARK SECS
log=$2
mark=$3
trap 'if [ -e "$mark" ]; then echo TRAP-AFTER-FOREGROUND-COMMAND; else echo TRAP-BEFORE-FOREGROUND-COMMAND; fi >>"$log"' TERM
"$1" nap "$log" "$mark" "$4"
echo FOREGROUND-DONE >>"$log"
```

And the PID 1 kernel probe's same-namespace experiment, as a simplified excerpt (the lab file has the full program with the orphan and ancestor modes):

```c
/* inside the child that unshare(CLONE_NEWUSER | CLONE_NEWPID) made PID 1 */
pid_t sibling = fork();
if (sibling == 0) {
  int term = kill(1, SIGTERM);   /* both calls return 0 ... */
  int kill9 = kill(1, SIGKILL);  /* ... and both signals are dropped */
  _exit(term == 0 && kill9 == 0 ? 0 : 1);
}
waitpid(sibling, &status, 0);
printf("SAME_NS_DEFAULT_SURVIVED=1\n"); /* PID 1 is still running */
```

Run it with the shell under test selected by `LAB_SHELL`:

```sh
LAB_SHELL=dash bats labs/19-pid-1-and-signal-forwarding/pid_1_and_signal_forwarding.bats
```

Captured output from this host (macOS, `sh` resolved to bash 5.3.15, 2026-11-28; the kernel tests ran their refusal branch because macOS has no PID namespaces):

```text
1..11
ok 1 exec form: the application keeps the wrapper's PID and receives the signal itself
ok 2 shell form: TERM never reaches the application; the wrapper dies at once, or in mksh and posh when the application ends
ok 3 forwarding wrapper: TERM reaches the application, which finishes, and the wrapper exits with its status
ok 4 forwarding wrapper: a non-fatal signal is forwarded and the wrapper keeps waiting for HUP
ok 5 a wrapper that waits only once exits while the application is still shutting down
ok 6 a trapped signal is deferred until the foreground command completes (POSIX.1-2024 XCU 2.12)
ok 7 wait returns early with a status above 128 when a trapped signal arrives, and the child keeps running
ok 8 exec keeps an ignored signal ignored but resets a trapped one to its default action
ok 9 kernel: PID 1 of a PID namespace drops same-namespace TERM and KILL unless it has a handler
ok 10 kernel: an orphan is reparented to PID 1, which holds it as a zombie until it waits
ok 11 kernel: from the parent namespace PID 1 ignores TERM until it has a handler, and KILL always works
```

The application logs the tests assert, line by line after `READY`:

| Wrapper | Signals sent to the wrapper | Application log after `READY` | Wrapper exit status |
|---|---|---|---|
| `entry-exec.sh` | `TERM` | `GOT TERM`, `CLEANUP-DONE` | 42 (same PID as the application) |
| `entry-naive.sh` | `TERM`, then `USR1` to the application | `GOT USR1` only | above 128 (killed by `SIGTERM`) |
| `entry-naive.sh` under mksh or posh | `TERM`, then `HUP` to the application | `GOT HUP` only | 143, after the application exits |
| `entry-forward.sh` with 1 s linger | `TERM` | `GOT TERM`, `CLEANUP-DONE` | 42 |
| `entry-forward.sh` | `USR1`, then `HUP` | `GOT USR1`, `GOT HUP` | 43 |
| `entry-forward-once.sh` with 3 s linger | `TERM` | `GOT TERM` as the wrapper exits (it can land just after), `CLEANUP-DONE` 3 s later | 143 (1 in ksh93) |
| `entry-trap-defer.sh` | `TERM` | `TRAP-AFTER-FOREGROUND-COMMAND`, `FOREGROUND-DONE` | 0 |

Where a PID namespace can be created (Linux with unprivileged user namespaces), the kernel tests assert these exact outputs; they follow from the kernel source and `pid_namespaces(7)` quoted above, and the author has not captured them from a Linux run (the macOS host cannot create a PID namespace):

```text
PIDNS=ok
INIT_PID=1
SAME_NS_KILL_RC=0
SAME_NS_DEFAULT_SURVIVED=1
SAME_NS_HANDLER_RAN=1
INIT_EXIT=0
```

and, for the ancestor experiment, `ANCESTOR_TERM_RC=0`, `ANCESTOR_TERM_DEFAULT_SURVIVED=1`, `ANCESTOR_HANDLER_RAN=1 SI_PID=0`, `ANCESTOR_KILL_RC=0`, `INIT_SIGNAL=9`.
Where the host refuses (Docker's default seccomp profile allows `unshare` only with `CAP_SYS_ADMIN` and otherwise fails it with errno 1, `EPERM`: Docker seccomp documentation and the moby `default.json` profile, `defaultErrnoRet: 1`, as of 2026-11; `unshare(2)` itself documents `EPERM` and `ENOSPC`), the probe prints `PIDNS=unavailable errno=NAME` and the test checks that name against the documented set.
The shell matrix's Alpine and Debian images are such hosts: run as the unprivileged `lab` user under Docker's built-in seccomp profile (OrbStack, Linux 7.2.12), all three modes print `PIDNS=unavailable errno=EPERM` (measured 2026-12-05), so the `PIDNS=ok` outputs above still await a Linux host that allows unprivileged user namespaces.

## Pitfalls

> [!warning] Shell form puts a shell between the runtime and your application
> **Trigger:** `ENTRYPOINT command arg` or `CMD command arg` (shell form) in a Dockerfile, or a script that runs `./app` without `exec`.
> **Symptom:** `docker stop` takes the full 10 seconds and the application is killed by `SIGKILL` without running its shutdown code; with the shell as PID 1 the signal is dropped, and with the shell not as PID 1 the shell dies of `SIGTERM` and orphans the application (lab tests 2 and 5).
> **Fix:** use the exec form, and end every wrapper script with `exec "$@"`; the Docker reference says the shell form "does not pass signals" (Docker `Dockerfile` reference, `ENTRYPOINT`).

> [!warning] Ignoring a signal in the wrapper, then exec
> **Trigger:** `trap '' TERM` (or `trap '' INT`) near the top of an entrypoint that ends with `exec app`.
> **Symptom:** the application inherits `SIG_IGN` across `execve` and ignores `SIGTERM` even though it installs no handler of its own; lab test 8 shows the application running to completion after a `TERM` while a `trap "echo caught" TERM` before the same `exec` was reset and the application died (`signal(7)`: "the dispositions of ignored signals are left unchanged").
> **Fix:** never ignore a stop signal in a script that will `exec`; use a handler only while the wrapper itself must survive, and `trap - TERM` before the `exec` if a handler was installed.

> [!warning] A single `wait` after installing a trap
> **Trigger:** `app & wait $!` or `trap 'kill "$child"' TERM; app & child=$!; wait "$child"; exit $?`.
> **Symptom:** the trapped `SIGTERM` ends the only `wait` with 143 immediately, the wrapper exits, the container's PID 1 is gone, and the kernel `SIGKILL`s the application mid-cleanup (lab test 5: the wrapper has exited before `CLEANUP-DONE` is logged; in the lab the application is merely orphaned and finishes, but as the container's PID 1 the wrapper's exit makes the kernel kill it).
> **Fix:** loop on `wait` for as long as a trap has run since the last `wait`, as `entry-forward.sh` does, or hand PID 1 to `tini`.

> [!warning] `set -e` turns the interrupted `wait` into an exit
> **Trigger:** `set -e` at the top of the entrypoint, then `wait "$child"`.
> **Symptom:** a forwarded signal makes `wait` return a status above 128, which `set -e` treats as a failed simple command, so the script exits before the second `wait` (POSIX.1-2024 XCU 2.15, `set`; not exercised by the lab, but measured on the macOS host on 2026-11-28: bash 5.3.15, bash 3.2.57, dash, and zsh all ran the trap and then exited 143 without reaching the next command).
> **Fix:** write `wait "$child" || rc=$?`, which keeps the status and leaves the loop in control (the lab's wrappers say `rc`, not `status`, because `status` is a read-only special parameter in native zsh, where `status=$?` is an error).

> [!warning] A foreground long-running command defers every trap
> **Trigger:** an entrypoint that traps `TERM` and then runs `sleep infinity` or the server in the foreground.
> **Symptom:** the trap runs only after the foreground command ends, which for a server is never within the grace period, so `docker stop` ends in `SIGKILL` (POSIX.1-2024 XCU 2.12; lab test 6 logs `TRAP-AFTER-FOREGROUND-COMMAND` only after the 3 s foreground command finished).
> **Fix:** run the long command in the background and `wait`, or replace the shell with `exec`.

> [!warning] Language runtimes as PID 1 ignore SIGTERM and Ctrl-C
> **Trigger:** running an application whose runtime never installs a `SIGTERM` handler directly as PID 1.
> **Symptom:** `docker stop` hangs for the grace period, and Ctrl-C does nothing; Docker's own reference says PID 1 "ignores any signal with the default action" (Docker `docker attach` reference).
> **Fix:** install handlers for `SIGTERM` and `SIGINT` in the application, or run it under `docker run --init` or `tini`.

> [!warning] Orphan zombies accumulate under a script PID 1
> **Trigger:** a PID 1 shell (or application) that starts daemons which double-fork, or any tool that leaves grandchildren.
> **Symptom:** `<defunct>` entries pile up until the cgroup or node PID limit makes `fork` fail with `EAGAIN`; Phusion described the same failure mode for containers in 2015 (Phusion, "Docker and the PID 1 zombie reaping problem").
> **Fix:** reap with an init (`--init`, `tini`, `dumb-init`) or a subreaper; the mechanism and the kernel code are in [[Zombies-and-Orphans]].

> [!warning] Forwarding to a stale PID
> **Trigger:** a trap that does `kill -s TERM "$child"` after the child was already waited for, or a `kill -0` loop in a container that forks quickly.
> **Symptom:** after `wait` reaps the child, its PID is free; in a namespace with a small PID range or a long-lived wrapper, a recycled PID can receive the signal (a theoretical but real hazard of PID-based signalling; no incident is cited here).
> **Fix:** clear `child` as soon as `wait` returns the real status, as the final `break` of `entry-forward.sh` effectively does, and keep the window short.

> [!warning] Signalling `-PGID` from a shell without job control
> **Trigger:** `kill -s TERM -- "-$child"` to reach grandchildren.
> **Symptom:** in a shell without job control the background child is in the shell's own process group, so there is no `-$child` group (`ESRCH`), and `kill -- -$$` would signal the wrapper itself.
> **Fix:** run the child in its own session or process group with `setsid` (an external utility, not POSIX), or use `tini -g`, which forwards with `kill(-child_pid, sig)` (tini `src/tini.c`, `wait_and_forward_signal`).

## Security and robustness

- PID 1 cannot be killed from inside its own container: with default dispositions `kill -9 1` returns 0 and does nothing (`pid_namespaces(7)`; lab test 9 where the host allows a namespace).
That protects the container from accidents and from a compromised process, and it also means an unresponsive PID 1 can be stopped only from outside, by the runtime's `SIGKILL`.
- The signal sender is not authenticated beyond UID rules: any process with the same UID that shares a PID namespace can send `SIGTERM` to a PID 1 that installed a handler.
With `shareProcessNamespace`, "processes are visible to other containers in the pod", including `/proc` contents "such as passwords that were passed as arguments or environment variables", "protected only by regular Unix permissions" (Kubernetes, Share Process Namespace).
- Never build a `trap` action with double quotes and a variable that holds untrusted text, because the action is `eval`-ed when the signal fires (POSIX.1-2024 XCU 2.15, `trap`: "executed in a manner equivalent to eval action").
Use single quotes and call a function that reads variables at signal time.
- Entrypoints commonly run as root and are the first code an attacker-controlled image executes; CVE-2019-5736 in runc was reachable by "the ability to execute a command as root within" a container started from an attacker-controlled image (NVD CVE-2019-5736).
Minimizing what runs as root PID 1, and keeping the wrapper to a few lines, shrinks that surface.
- Unclean shutdown is a data-integrity risk, not only a latency one: `SIGKILL` skips every handler and every `trap ... EXIT`, so any state that needs a flush (WAL checkpoint, lock file, deregistration) must complete inside the grace period.
Set `terminationGracePeriodSeconds` or `--stop-timeout` above the application's measured drain time.
- PID exhaustion is a resource-isolation concern: "it is important to ensure that PIDs are limited among Pods" (Kubernetes, Process ID Limits And Reservations), and zombies count against the limit until reaped.
- Exit status is part of the interface: a wrapper that exits 0 after the application was killed hides failures from the orchestrator.
Always `exit "$rc"` from the last `wait`.

## The principal's view

The decision is about who owns signals and reaping in the container, and the order of preference is stable.
First choice: one process per container, started with the exec form, that installs its own `SIGTERM` handler; there is no wrapper to get wrong, and the application is PID 1 with defined semantics.
Second choice: a short entrypoint script that does setup (render config, wait for a dependency, drop privileges) and ends in `exec "$@"`, so that the script disappears before the application starts; the downside is that nothing remains to do post-exit work.
Third choice: `docker run --init` or `tini` in front of the application, when the container may spawn children or the runtime cannot be changed; the downside is one more binary in the image and a signal path to understand, which [[tini-and-dumb-init]] covers.
Last choice, and only when post-exit logic is a hard requirement: a shell forwarder like `entry-forward.sh`; its downsides are that signals coalesce (standard signals do not queue, so two `SIGTERM`s may be handled as one: `signal(7)`), a child whose own exit status is 127 is indistinguishable from "already collected" in the last step of the loop, handler timing depends on the shell, adopted orphans are reaped only as far as the shell's `waitpid` logic goes, and it needs a test per shell.
Use a different tool when the container runs a supervisor tree (a real init or a process manager is the right PID 1) or when exit-status and signal fidelity matter more than image size (write the supervisor in C, Go, or Rust, where `sigtimedwait` or signalfd and `waitpid(-1)` are available without handler races).
Systemd as a container's PID 1 is possible and expects a different stop signal: on `SIGTERM` the system manager "serializes its state, reexecutes itself and deserializes the saved state again", while `SIGRTMIN+3` "halts the machine" (`systemd(1)`, as of 2026-11), so such an image sets `STOPSIGNAL SIGRTMIN+3`.
Treat the grace period as a budget: measure the application's drain time, set the grace to a multiple of it, and alert on containers that exit by `SIGKILL` (exit status 137), because that is the signature of a PID 1 that ignored `SIGTERM`.
The same logic applies to CI runners, where `SIGTERM` on job cancellation meets the same PID 1 rules (see [[GitHub-Actions-Shells-and-Flags]]).

## Interview questions

> [!question] L5: A container takes exactly 10 seconds to stop and exits with status 137.
> What happened?
>
> > [!success]- Answer
> > `docker stop` sent `SIGTERM` to PID 1, which had no handler, so the kernel dropped it.
> > The daemon waited the default 10 seconds (Linux containers) and sent `SIGKILL`, which the kernel forces through even to a namespace init.
> > Status 137 is 128 + 9, the signature of death by `SIGKILL`.
> >
> > Follow-up: How do you confirm it was a missing handler and not a slow shutdown?
> > (Check `SigCgt` in `/proc/1/status` for the `SIGTERM` bit, or run the image with `--init` and see the stop time drop.)

> [!question] L5: What is the difference between `CMD ./app` and `CMD ["./app"]` for signals?
>
> > [!success]- Answer
> > The shell form runs `/bin/sh -c ./app`, so the shell is PID 1 and the application is its child.
> > The Docker reference says the shell "does not pass signals", so the application never sees `SIGTERM`.
> > The exec form starts the application directly as PID 1.
> >
> > Follow-up: Why can the shell form look fine on one base image and fail on another?
> > (A shell may exec its last command or fork it; for `sh -c 'a; b'` the matrix shows BusyBox ash exec'ing and dash forking.)

> [!question] L5: Predict the output and the timing.
>
> > [!success]- Answer
> > ```sh
> > #!/bin/sh
> > trap 'echo caught' TERM
> > sleep 5
> > echo done
> > ```
> > Run in the background, then `kill -s TERM` it after one second.
> > It prints `caught` and then `done`, both after about five seconds, not after one, and exits 0.
> > POSIX.1-2024 XCU 2.12 defers the trap until the foreground `sleep` completes.
> >
> > Follow-up: What single change makes `caught` print after one second?
> > (Run `sleep 5 &` and `wait`; the trap then interrupts `wait`.)

> [!question] L6: Debug this entrypoint.
> `docker stop` still takes 10 seconds.
>
> > [!success]- Answer
> > ```sh
> > #!/bin/sh
> > set -e
> > trap 'kill "$child"' TERM
> > ./server &
> > child=$!
> > wait "$child"
> > ```
> > There are three defects.
> > The first `wait` is interrupted by the trapped `SIGTERM` and returns 143, and `set -e` exits the script at once, so PID 1 dies before `./server` finishes (and the kernel `SIGKILL`s it).
> > Even without `set -e`, a single `wait` would end the script early.
> > The script also does not exit with the application's status, and `kill "$child"` sends `SIGTERM` only by default, which may not be the application's stop signal.
> > The fix is a loop: a trap that sets a flag and forwards, then `wait "$child" || rc=$?`, repeated while the flag says a trap ran and `kill -0` finds the child, then `exit "$rc"`.
> >
> > Follow-up: Why a flag set by the trap as well as `kill -0`, and not "wait again if the status is above 128"?
> > (A status above 128 may be the child's real exit status and ksh93 reports an interrupted `wait` as 1; `kill -0` alone fails as soon as the shell reaps a child the forwarded signal just ended, before its status was collected, and the flag alone misleads in zsh, which can run the trap and still collect the child.)

> [!question] L6: Why can root inside a container not kill PID 1 with `kill -9 1`?
>
> > [!success]- Answer
> > PID 1 of a namespace carries `SIGNAL_UNKILLABLE`, and `sig_task_ignored` drops `SIGKILL` and `SIGSTOP` from the same namespace when the handler is `SIG_DFL`; they are forced through only from an ancestor namespace.
> > `kill()` returns 0 because the permission check passes; the signal is simply discarded at generation.
> > A process in the host's namespace can kill it.
> >
> > Follow-up: Does a handler for `SIGKILL` change that?
> > (No: `SIGKILL` cannot be caught, so the same-namespace case is always dropped.)

> [!question] L6: Why does a forwarder call `wait` twice, and what does the second call return?
>
> > [!success]- Answer
> > A trapped signal makes the first `wait` return immediately with a status above 128 while the child is still running (POSIX.1-2024 XCU 2.12).
> > The child is still a known PID, so a second `wait` blocks until it ends and returns its real status.
> > If the first `wait` returned the real status, the PID is forgotten and a second `wait` returns 127, which is why the loop decides from its own trap flag and `kill -0`, never from the number, and treats a 127 from its last `wait` as "already collected".
> >
> > Follow-up: What returns the interrupted status in ksh93?
> > (1, not a value above 128.)

> [!question] L7+: The application behaves in a shared PID namespace Pod but not in a normal one.
> Explain.
>
> > [!success]- Answer
> > With `shareProcessNamespace: true` the Pod's pause process is PID 1, so the application is not the namespace init and has no `SIGNAL_UNKILLABLE`.
> > A default-disposition `SIGTERM` now terminates it normally, which hides a missing handler that would have caused a 30 second stall in a normal Pod.
> > Conversely, `kill -HUP 1` from a container now signals the pause process, not the application.
> >
> > Follow-up: What does the kubelet send, and to whom?
> > (`SIGTERM` to the main process of each container, then `SIGKILL` after the grace period.)

> [!question] L7+: Design the PID 1 for a container that runs a web server and a log shipper.
> Why not a shell loop?
>
> > [!success]- Answer
> > Use an init that blocks all signals, forwards them with `sigtimedwait` and `kill`, and reaps with `waitpid(-1, WNOHANG)` (as `tini` does) or a supervisor that implements restart and ordering.
> > A shell loop has handler races (standard signals coalesce), signal timing that depends on the shell (`wait` returns early only for trapped signals, not for foreground commands), and unproven reaping of adopted orphans in some shells.
> > It also cannot easily forward to a process group without job control.
> >
> > Follow-up: When would you split it into two containers instead?
> > (When the processes have different lifecycles or failure domains; then Kubernetes restarts them independently.)

> [!question] L7+: A rolling deploy loses in-flight requests only on some pods.
> How do you decide whether signal handling is the cause?
>
> > [!success]- Answer
> > Check the exit status of the old containers: 137 means `SIGKILL`, so the application did not finish within the grace period, which points to an ignored or deferred `SIGTERM`.
> > Compare the time from the stop request to exit with the grace period, test the image with `--init` to see whether the delay disappears, and read `SigCgt` and `SigIgn` in `/proc/1/status`.
> > If the application exits 0 quickly but requests were lost, the problem is readiness and connection draining, not signals ([[Probes-and-Init-Containers]]).
> >
> > Follow-up: What would make the loss depend on the pod?
> > (A wrapper that exec's only on some code paths, or a slow drain on pods with more connections.)

## Related

Prerequisites: [[Dockerfile-Shell-and-Exec-Form]]

Next: [[tini-and-dumb-init]]

See also: [[Entrypoint-Script-Patterns]], [[Probes-and-Init-Containers]], [[Waiting-for-Dependencies]], [[Zombies-and-Orphans]], [[Signals-Dispositions-Masks-and-Delivery]], [[Traps-and-EXIT]], [[Cleanup-Traps-and-Re-Raising-Signals]], [[The-exec-Builtin]], [[Exit-Status-and-Wait-Status]], [[Sessions-Process-Groups-and-Controlling-Terminals]], [[GitHub-Actions-Shells-and-Flags]]

Across the vault: [[Graceful-Shutdown-SIGTERM-Drain-Windows-and-Kubernetes-PreStop-Hooks]].

## Further reading

- POSIX.1-2024 Shell Command Language, 2.12 Signals and Error Handling and the `trap`, `exec`, and `exit` special built-ins in 2.15 - the normative timing of traps, `wait`, and inherited signal actions: https://pubs.opengroup.org/onlinepubs/9799919799/utilities/V3_chap02.html
- POSIX.1-2024 `wait` - the exit status rules and the 127 status for unknown PIDs: https://pubs.opengroup.org/onlinepubs/9799919799/utilities/wait.html
- POSIX.1-2024 XSH 2.4.3 Signal Actions - `SIG_DFL`, `SIG_IGN`, and the rule that `SIGKILL` and `SIGSTOP` cannot be caught or ignored: https://pubs.opengroup.org/onlinepubs/9799919799/functions/V2_chap02.html
- `pid_namespaces(7)` - the contract for init's signals, orphan adoption, and what happens when init exits: https://man7.org/linux/man-pages/man7/pid_namespaces.7.html
- `kill(2)` and `signal(7)` - the PID 1 signal rule and the fork and exec inheritance of dispositions: https://man7.org/linux/man-pages/man2/kill.2.html and https://man7.org/linux/man-pages/man7/signal.7.html
- Linux `kernel/signal.c` (`sig_task_ignored`, `send_signal_locked`, `get_signal`), `kernel/fork.c` (`copy_process`), `kernel/exit.c` (`find_child_reaper`), and `kernel/pid_namespace.c` (`zap_pid_ns_processes`) - the implementation of every claim in "How it works": https://github.com/torvalds/linux/tree/master/kernel
- Phusion, "Docker and the PID 1 zombie reaping problem" (2015) - the original postmortem of signal and zombie failures under a shell PID 1: https://blog.phusion.nl/docker-and-the-pid-1-zombie-reaping-problem/
- Docker `docker container stop`, `run`, `attach`, and the Dockerfile reference - grace period, stop signal, `--init`, `--sig-proxy`, and the shell-form warning: https://docs.docker.com/reference/cli/docker/container/stop/ and https://docs.docker.com/reference/dockerfile/
- Kubernetes Pod Lifecycle and Share Process Namespace - the termination sequence and what changes when the pause process is PID 1: https://kubernetes.io/docs/concepts/workloads/pods/pod-lifecycle/ and https://kubernetes.io/docs/tasks/configure-pod-container/share-process-namespace/
- tini `src/tini.c` and README - a minimal correct init: signal forwarding with `sigtimedwait`, reaping, and `-g` group forwarding: https://github.com/krallin/tini
- bash `builtins/wait.def` and `jobs.c` (https://sources.debian.org/data/main/b/bash/5.3-4/), dash `src/jobs.c` and `src/trap.c` (https://sources.debian.org/data/main/d/dash/0.5.12-12/src/), BusyBox `shell/ash.c` (https://raw.githubusercontent.com/mirror/busybox/master/shell/ash.c) - the implementations of interruptible `wait` compared in the Portability table.
- NVD CVE-2019-5736 - the runc container-escape record cited in the security section: https://nvd.nist.gov/vuln/detail/CVE-2019-5736
