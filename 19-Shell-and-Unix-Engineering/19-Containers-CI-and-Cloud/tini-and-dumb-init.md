---
type: concept
track: [sde, distinguished, cloud-ai]
level:
status: solid
last_reviewed:
sources:
  - "https://raw.githubusercontent.com/krallin/tini/master/src/tini.c"
  - "https://raw.githubusercontent.com/krallin/tini/v0.19.0/src/tini.c"
  - "https://raw.githubusercontent.com/Yelp/dumb-init/v1.2.5/dumb-init.c"
  - "https://services.nvd.nist.gov/rest/json/cves/2.0?keywordSearch=dumb-init"
  - "https://raw.githubusercontent.com/krallin/tini/master/README.md"
  - "https://raw.githubusercontent.com/krallin/tini/master/CMakeLists.txt"
  - "https://api.github.com/repos/krallin/tini/releases"
  - "https://api.github.com/repos/krallin/tini/issues/8"
  - "https://raw.githubusercontent.com/Yelp/dumb-init/master/dumb-init.c"
  - "https://raw.githubusercontent.com/Yelp/dumb-init/master/README.md"
  - "https://api.github.com/repos/Yelp/dumb-init/releases"
  - "https://raw.githubusercontent.com/moby/moby/master/hack/dockerfile/install/tini.installer"
  - "https://docs.docker.com/reference/cli/docker/container/run/"
  - "https://docs.docker.com/reference/cli/docker/container/stop/"
  - "https://raw.githubusercontent.com/containers/podman/main/docs/source/markdown/options/init.md"
  - "https://raw.githubusercontent.com/openSUSE/catatonit/main/README.md"
  - "https://kubernetes.io/docs/tasks/configure-pod-container/share-process-namespace/"
  - "https://raw.githubusercontent.com/kubernetes/kubernetes/master/build/pause/linux/pause.c"
  - "https://blog.phusion.nl/docker-and-the-pid-1-zombie-reaping-problem/"
  - "https://man7.org/linux/man-pages/man2/PR_SET_CHILD_SUBREAPER.2const.html"
  - "https://man7.org/linux/man-pages/man2/PR_SET_PDEATHSIG.2const.html"
  - "https://man7.org/linux/man-pages/man7/pid_namespaces.7.html"
  - "https://man7.org/linux/man-pages/man2/wait.2.html"
  - "https://man7.org/linux/man-pages/man2/sigtimedwait.2.html"
  - "https://man7.org/linux/man-pages/man3/getopt.3.html"
  - "https://git.kernel.org/pub/scm/linux/kernel/git/torvalds/linux.git/plain/kernel/signal.c?h=v6.12"
  - "https://git.kernel.org/pub/scm/linux/kernel/git/torvalds/linux.git/plain/kernel/exit.c?h=v6.12"
  - "https://git.kernel.org/pub/scm/linux/kernel/git/torvalds/linux.git/plain/kernel/pid_namespace.c?h=v6.12"
  - "https://git.musl-libc.org/cgit/musl/plain/src/misc/getopt.c"
  - "https://pubs.opengroup.org/onlinepubs/9799919799/functions/_Exit.html"
  - "https://pubs.opengroup.org/onlinepubs/9799919799/functions/V2_chap02.html"
  - "https://pubs.opengroup.org/onlinepubs/9799919799/functions/sigaction.html"
  - "https://pubs.opengroup.org/onlinepubs/9799919799/functions/sigwait.html"
  - "https://pubs.opengroup.org/onlinepubs/9799919799/functions/kill.html"
  - "https://pubs.opengroup.org/onlinepubs/9799919799/basedefs/V1_chap03.html"
  - "https://pubs.opengroup.org/onlinepubs/9799919799/utilities/V3_chap02.html"
---

# tini and dumb-init

> [!summary] Claim
> A container init is a few hundred lines of C that does three kernel-mandated jobs for one child - forward signals, reap orphans, and report the child's status - and tini and dumb-init differ only in where they put that child, which signals they rewrite, and what they do when it exits.

Part of [Containers, CI, and Cloud](README.md) in [Shell and Unix Engineering](../README.md).

## TL;DR

- Mechanism: both programs run as PID 1, block every signal, fork one child, forward each signal they receive to it, loop on `waitpid(-1, ..., WNOHANG)` to reap whatever the kernel re-parented to them, and exit with the child's status (128 plus N for a signal).
- Rule: put the init in `ENTRYPOINT` in exec form and always write `--` (`ENTRYPOINT ["/sbin/tini", "--"]`), or let Docker do it with `docker run --init`.
- Trap: both exit the moment the main child exits, so the kernel `SIGKILL`s every other process in the PID namespace, and a shell child that does not `exec` its server turns every `docker stop` into a hard kill of the server.
- Portability: the real programs are Linux tools (`prctl`, `sigtimedwait`, a Linux-specific `MAXSIG`), and even the argument parser differs by libc, because glibc `getopt` permutes arguments and musl and BSD do not.
- When not to use it: when the container is a Kubernetes pod with a shared process namespace (the `pause` process reaps), when the single process already behaves as a correct PID 1, or when you need restarts and ordered shutdown, which are the job of a supervisor (s6, runit, systemd) and not an init shim.

## Mental model

```mermaid
flowchart TD
  K["kernel<br/>PID 1 of a PID namespace<br/>no default signal actions, adopts orphans"] -->|"docker stop sends SIGTERM"| I["init: tini or dumb-init<br/>every signal blocked or given a dummy handler<br/>loop: wait for a signal, forward it, reap"]
  I -->|"kill(child) or kill(-pgid)"| C["main child<br/>not PID 1, so default signal actions apply"]
  C -->|"forks, then exits"| G["orphaned grandchild"]
  G -->|"reparented to PID 1 or a subreaper"| I
  G -->|"exits, becomes a zombie"| I
  I -->|"waitpid(-1, WNOHANG) until it returns 0"| Z["zombie removed from the process table"]
  C -->|"exit status, or 128 plus N for a signal"| I
  I -->|"exit(status) as soon as the main child is reaped"| X["PID 1 gone: kernel sends SIGKILL to the rest of the namespace"]
```

The kernel makes the first process in a PID namespace special: signals sent from inside the namespace are dropped unless that process has installed a handler, and orphans are re-parented to it.
A normal server as PID 1 therefore ignores `SIGTERM` and leaks zombies, so the init shim takes the PID 1 role and forwards each signal to its child, which is not PID 1 and gets the ordinary default actions.
The child's orphans come back to the init (or to a registered subreaper), whose reap loop removes them from the process table.
When the child exits, the init exits with the child's status, and that exit makes the kernel kill whatever is still running in the namespace.

## How it works

### What the kernel does differently for PID 1

- A PID namespace's first process is its "init", and orphans re-parent to it (`pid_namespaces(7)`, "The namespace init process" and "Adoption of orphaned children").
- Only signals for which init has a handler can be sent to it by other members of the namespace, even by root (`pid_namespaces(7)`).
- `SIGKILL` and `SIGSTOP` sent from an ancestor namespace are forced through, which is how `docker kill` and the 10 second fallback of `docker stop` always work (`pid_namespaces(7)`).
- The mechanism is the `SIGNAL_UNKILLABLE` flag: `sig_task_ignored()` returns true when the flag is set, the handler is `SIG_DFL`, and the signal is not a forced `SIGKILL` or `SIGSTOP` (linux v6.12 `kernel/signal.c`, `sig_task_ignored`).
- `send_signal_locked()` sets `force` when the sender is in an ancestor namespace (`kernel/signal.c`, `send_signal_locked`).
- `sig_ignored()` returns false for a blocked signal, so a signal that is blocked stays pending even for an init with default dispositions (`kernel/signal.c`, `sig_ignored`).
- That last rule is what lets tini work without installing any handler: it blocks everything and collects signals with `sigtimedwait()`.
- When init exits, `zap_pid_ns_processes()` sends `SIGKILL` to every remaining task in the namespace and then waits for them (linux v6.12 `kernel/pid_namespace.c`).
- A later `fork()` into that namespace fails with `ENOMEM` (`pid_namespaces(7)`).

Reparenting is in `forget_original_parent()` and `find_new_reaper()` (linux v6.12 `kernel/exit.c`).
The new parent is another live thread of the dying process, else the nearest ancestor with `is_child_subreaper` set inside the same PID namespace, else the namespace's child reaper (PID 1).
`prctl(PR_SET_CHILD_SUBREAPER, 1)` sets that attribute, exists since Linux 3.4, is not inherited by `fork`, and survives `execve` (`PR_SET_CHILD_SUBREAPER(2const)`).
POSIX states the same rule generically: the parent of existing children becomes "an implementation-defined system process" (POSIX.1-2024 XSH `_Exit`, "Consequences of Process Termination").
A zombie is the remains of a terminated process until its parent consumes the status (POSIX.1-2024 XBD 3.426), and until then it occupies a process table slot, so a full table stops all further `fork` calls (`wait(2)`, NOTES).
For the zombie and orphan basics see [[Zombies-and-Orphans]] and [[PID-1-and-Signal-Forwarding]].

### tini, step by step (v0.19.0, `src/tini.c`)

1. `parse_args()` runs `getopt()` with `"p:hvwgle:s"` (the `s` exists only when `PR_SET_CHILD_SUBREAPER` is defined at compile time), and `--version` is handled only when it is the sole argument.
2. `parse_env()` reads `TINI_SUBREAPER`, `TINI_KILL_PROCESS_GROUP` (both enabled by being set to anything at all, because the code tests `getenv(...) != NULL`) and `TINI_VERBOSITY` (via `atoi`).
3. `configure_signals()` builds a set with `sigfillset()` minus `SIGFPE`, `SIGILL`, `SIGSEGV`, `SIGBUS`, `SIGABRT`, `SIGTRAP`, `SIGSYS`, `SIGTTIN`, `SIGTTOU`, blocks it with `sigprocmask(SIG_SETMASK)`, remembers the old mask, and sets `SIGTTIN` and `SIGTTOU` to `SIG_IGN`, remembering the old actions.
4. The comment in the source explains the last step: tini makes the child the foreground process group, so tini can end up not controlling the tty, and a `TOSTOP` tty would block tini on its own debug writes with `SIGTTOU`.
5. With `-p SIGNAL`, `prctl(PR_SET_PDEATHSIG, sig)` asks for a signal when tini's own parent dies; the name table has 28 entries (`PR_SET_PDEATHSIG(2const)`: since Linux 2.1.57, cleared on `fork`, cleared on set-user-ID exec).
6. With `-s` or `TINI_SUBREAPER`, `prctl(PR_SET_CHILD_SUBREAPER, 1)` registers tini as a subreaper; `EINVAL` is reported as "Are you using Linux >= 3.4?".
7. `reaper_check()` returns silently if `getpid() == 1` or `PR_GET_CHILD_SUBREAPER` reports 1, and otherwise prints the warning that zombies "will not be re-parented to Tini".
8. `spawn()` forks.
9. In the child, `isolate_child()` calls `setpgid(0, 0)` so the child leads a new process group, then `tcsetpgrp(STDIN_FILENO, getpgrp())`, tolerating `ENOTTY` and `ENXIO`.
10. In the child, `restore_signals()` puts back the inherited mask and the inherited `SIGTTIN` and `SIGTTOU` actions, then `execvp()`; on failure the child maps `ENOENT` to 127, `EACCES` to 126, anything else to 1, and returns that from `main`.
11. The parent loops: `wait_and_forward_signal()` calls `sigtimedwait(set, &sig, 1 second)`; `EAGAIN` and `EINTR` are not errors; `SIGCHLD` is not forwarded; every other signal is sent with `kill(kill_process_group ? -child_pid : child_pid, signo)`, and `ESRCH` is only a warning.
12. `reap_zombies()` then loops `waitpid(-1, &status, WNOHANG)` until it returns 0 or `ECHILD`; for the main child it records `WEXITSTATUS` or `128 + WTERMSIG`, reduces modulo 256, and sets the code to 0 if `-e` marked it; for any other pid it only logs under `-w`.
13. `main` returns the recorded code as soon as it is set, which happens on the same pass that reaped the main child, so tini does not wait for other processes.

Why this shape is correct.
Standard signals do not queue, and a second `SIGCHLD` generated while one is pending may be merged (POSIX.1-2024 XSH 2.4.1: it is implementation-defined whether a pending signal is "delivered or accepted more than once").
So one wake-up can stand for several dead children, and the portable idiom is to call `waitpid()` with `WNOHANG` "until waitpid() returns zero" (POSIX.1-2024 `sigaction` rationale).
The 1 second timeout makes tini reap even if a `SIGCHLD` was missed or merged, which the catatonit authors point out as a difference from pure `sigwait` loops (catatonit README).
Blocking instead of handling avoids every async-signal-safety question: no code runs in a handler, and all forwarding happens in ordinary context.
The cost is that tini never learns about a signal that arrives before `configure_signals()` runs, and a signal that reaches it before the child has called `setpgid()` is forwarded to a process group that does not exist yet, which fails with `ESRCH` under `-g` (inferred from the code, not reproduced).

### dumb-init, step by step (v1.2.5, `dumb-init.c`)

1. `parse_command()` uses `getopt_long()` with `"+hvVcr:"`, where the leading `+` stops option parsing at the first non-option, so `--` is optional and the child's own flags are safe on every libc.
2. The environment is read with exact comparisons: `DUMB_INIT_DEBUG` must equal `"1"` and `DUMB_INIT_SETSID` must equal `"0"`.
3. In the default session mode, `SIGTSTP`, `SIGTTOU`, and `SIGTTIN` are rewritten to `SIGSTOP` unless the user already gave a rewrite for them.
4. `main()` blocks all signals with `sigprocmask(SIG_BLOCK)` and then calls `signal(i, dummy)` for every signal from 1 to `MAXSIG` (31), because on FreeBSD "ignored signals cannot be waited on by `sigwait`" (comment in the source).
5. In session mode the parent calls `ioctl(STDIN_FILENO, TIOCNOTTY)` to give up its controlling tty, and when it was a session leader it arranges to ignore the first `SIGHUP` and `SIGCONT`, because the kernel sends both to the group on detach (the comment cites issue 136).
6. The child unblocks all signals, calls `setsid()` (exit 1 on failure), tries `ioctl(STDIN_FILENO, TIOCSCTTY, 0)`, and calls `execvp()`; on failure it prints `[dumb-init] NAME: STRERROR` and returns 2, whatever the errno was.
7. The parent does `chdir("/")` and then loops forever on `sigwait(&all_signals, &signum)` followed by `handle_signal(signum)`, so handling happens in ordinary context, like tini.
8. For `SIGCHLD`, `handle_signal` loops `waitpid(-1, &status, WNOHANG)`; for the main child it calls `forward_signal(SIGTERM)` and then `exit(status)` immediately.
9. For anything else it calls `forward_signal(signum)`, which applies the rewrite table and then `kill(use_setsid ? -child_pid : child_pid, signum)`; a rewrite to 0 drops the signal.
10. For `SIGTSTP`, `SIGTTOU`, and `SIGTTIN`, dumb-init then stops itself with `kill(getpid(), SIGSTOP)`, even if the user rewrote the signal.

Two consequences follow from reading step 8.
The final `SIGTERM` goes through the rewrite table too, so `--rewrite 15:3` also changes that last signal to `SIGQUIT`, and `--rewrite 15:0` suppresses it.
In `--single-child` mode the child has already been reaped when `kill(child_pid, SIGTERM)` runs, so the signal goes to a pid that no longer exists (or, rarely, a reused one), and only session mode reliably cleans up descendants.

### Process groups, sessions, and why dumb-init rewrites `SIGTSTP`

`kill(-pgid, sig)` signals every member of a process group (POSIX.1-2024 XSH `kill`: "If pid is negative, but not -1 ... whose process group ID is equal to the absolute value of pid").
tini puts the child in a new process group of tini's own session, so the group is not orphaned: its members' parent (tini) is outside the group but inside the session.
dumb-init puts the child in a new session, so the parent is outside the session, the group is orphaned (POSIX.1-2024 XBD 3.247: every member's parent is in the group or outside the group's session), and POSIX says such a process "shall not be allowed to stop in response to the `SIGTSTP`, `SIGTTIN`, or `SIGTTOU` signals" and the signal "shall be discarded" (POSIX.1-2024 XSH 2.4.3).
Linux does exactly that in `get_signal()` through `is_current_pgrp_orphaned()`, and its comment adds that "`SIGSTOP` always works" (linux v6.12 `kernel/signal.c`, `get_signal`).
That is the whole reason for dumb-init's default `SIGTSTP`, `SIGTTIN`, `SIGTTOU` to `SIGSTOP` rewrite (README, "Signal rewriting special case"), and the lab reproduces both halves on the host.
For the general theory see [[Sessions-Process-Groups-and-Controlling-Terminals]] and [[Job-Control-Signals]].

### Exit status

- Both report `WEXITSTATUS` for a normal exit and 128 plus the signal number for a signal death, the same convention shells use for `$?` (see [[Exit-Status-and-Wait-Status]]).
- tini reduces the value modulo 256 and offers `-e CODE` to turn one code into 0, which is the documented fix for a JVM that exits 143 after `SIGTERM` (README, "Remapping exit codes").
- dumb-init has no equivalent flag.
- On an exec failure tini exits 127 (`ENOENT`), 126 (`EACCES`) or 1, and dumb-init always exits 2.
- `docker stop` sends the stop signal and, after a timeout that is 10 seconds by default for Linux containers, `SIGKILL` (Docker `stop` reference), and a container killed that way reports 137.

### How the runtimes use them

- `docker run --init` runs "an init process" as PID 1, the first `docker-init` found in the daemon's path, "backed by tini" (Docker `run` reference).
- Moby builds that binary from the tini repository with `make tini-static`, defaulting to tag `v0.19.0` (moby `hack/dockerfile/install/tini.installer`, as of 2026-11).
- Podman documents `--init` as "Run an init inside the container that forwards signals and reaps processes", mounted at `/run/podman-init` (podman `options/init.md`).
- Kubernetes has no init flag; the sandbox's `pause` process installs a `SIGCHLD` handler that loops `waitpid(-1, NULL, WNOHANG)` and exits on `SIGINT` or `SIGTERM` (kubernetes `build/pause/linux/pause.c`), and with `shareProcessNamespace: true` the containers' processes share that PID 1 (Kubernetes task page).
- The same page warns that "the container process no longer has PID 1" and that `kill -HUP 1` then signals the sandbox.

## Numbers and limits

| Quantity | Value | Source and date |
| --- | --- | --- |
| Latest tini release | v0.19.0, published 2020-04-19 | GitHub releases API, fetched 2026-11-29 |
| Latest dumb-init release | v1.2.5, published 2021-02-02 | GitHub releases API, fetched 2026-11-29 |
| tini `sigtimedwait` timeout | 1 second (`ts.tv_sec = 1`) | `src/tini.c` v0.19.0 |
| Signals in tini's `-p` name table | 28 | `src/tini.c` v0.19.0, `signal_names[]` |
| tini `-e` accepted range | 0 to 255, any number of times (bit set of 8 words) | `src/tini.c` v0.19.0 |
| tini exec-failure codes | 127 `ENOENT`, 126 `EACCES`, else 1 | `src/tini.c` v0.19.0; lab test "exec failure" |
| dumb-init exec-failure code | 2 for every errno | `dumb-init.c` v1.2.5; lab test "exec failure" |
| dumb-init signals handled | 1 to 31 (`MAXSIG`); the source calls the portability of this limit "likely not" outside Linux | `dumb-init.c` v1.2.5 |
| tini binary size | "in the 10KB range" dynamic, static "< 1M" | tini README (maintainer claim, not measured here) |
| dumb-init binary size | static glibc "over 700KB", musl "around 20KB" | dumb-init README (maintainer claim, not measured here) |
| `docker stop` grace period | 10 seconds for Linux containers | Docker `stop` reference, fetched 2026-11-29 |
| Exit status after a hard stop | 137 (128 + 9) | convention in both sources; lab test "killed by SIGKILL" |
| Linux subreaper support | since Linux 3.4 | `PR_SET_CHILD_SUBREAPER(2const)` HISTORY, man-pages 6.19 |
| Parent-death signal support | since Linux 2.1.57 | `PR_SET_PDEATHSIG(2const)` HISTORY, man-pages 6.19 |
| Signal mask the child sees | 0 blocked signals out of 1 to 31 under both inits | lab test "empty signal mask", measured on the macOS host, 2026-11-29 |
| Lab runtime | 18 tests in 17.2 s wall time, one full run | measured on the macOS host with `bats` and `sh`, as of 2026-11 |
| CVEs | NVD keyword search returned 0 results for "dumb-init" and for "krallin tini" | NVD API, fetched 2026-11-29; absence of a record is not proof of absence of a bug |

## Portability

The real programs are written for Linux, so the first table is about platforms and libcs.
The lab models keep the control flow but build on macOS, which is why some cells say "model".

| Concern | Linux glibc | Linux musl | macOS and BSD | Source |
| --- | --- | --- | --- | --- |
| tini builds as shipped | yes (needs `sys/prctl.h` and `sigtimedwait`) | yes (Alpine ships a package, `/sbin/tini`) | no, the model falls back to `sigwait` and has no `-s` | tini README and `src/tini.c`; lab test "subreaper option exists" |
| `-s` subreaper option | present when `PR_SET_CHILD_SUBREAPER` is defined | same | absent from the model | `src/tini.c` `OPT_STRING`; lab |
| `getopt()` without `--` | permutes, so the child's `-c` is parsed by tini | stops at the first non-option, the child runs | stops at the first non-option (measured), the child runs | `getopt(3)`; musl `getopt.c`; lab test "without --" |
| dumb-init option parsing | `getopt_long` with `+`, never permutes | same | same | `dumb-init.c`; lab test "without --" |
| Blocked, default-ignored signals reach `sigwait` | yes (tini relies on it) | yes | no: on macOS a blocked `SIGCHLD` left at `SIG_DFL` is discarded and never becomes pending, while the same signal with a dummy handler stays pending (measured with a `sigpending()` probe on the macOS host, as of 2026-11), so the tini model hung until it was given dummy handlers, as dumb-init does for FreeBSD | dumb-init source comment on FreeBSD; `tini_model.c` |
| Exec failure code | tini 127 or 126, dumb-init 2 | same | same (model) | lab test "exec failure" |

The second table is about the shell as the supervised program, which is what an entrypoint script is.
Every cell states a fact from the shell matrix or from the lab; a blank means not exercised.

| Shell | `sh -c 'a; b'` execs the last command | Signal exit status seen by that shell's `$?` | Inherited blocked mask |
| --- | --- | --- | --- |
| POSIX sh (the standard) | not specified | greater than 128, possibly above 255 (POSIX.1-2024 XCU 2.8.2) | not specified |
| macOS bash 3.2 | no (bash 4.4 and older fork) | 128 plus N | passed to children |
| current bash | yes from 5.1 | 128 plus N | passed to children |
| zsh native | yes | 128 plus N | passed to children |
| zsh `--emulate sh` | yes | 128 plus N | passed to children |
| dash | no | 128 plus N | unblocked at startup |
| ksh93 | yes | 256 plus N | unblocked at startup |
| mksh | no | 128 plus N | unblocked at startup |
| yash | yes | 384 plus N | passed to children |
| posh | no | 128 plus N | passed to children |
| BusyBox ash | yes | 128 plus N | passed to children |

The columns after the shell name are "measured in the shell matrix" facts, except the POSIX row, which is the standard's text.
Non-interactive mksh catches `SIGTERM`, and when it leads its process group (as under tini's `setpgid(0, 0)`) its handler sends `kill(0, SIGTERM)` and kills its background jobs too, whereas under `dumb-init --single-child` it is not a group leader and its background job survives (traced and asserted in the lab).
The lab itself, which asserts 143 for a child shell killed by `SIGTERM` from the init, passed on 2026-12-06 under every shell of the Debian and Alpine matrix images and of the macOS host matrix.
Utilities in the lab: `kill -s NAME` and `trap '' USR1` are shell builtins, `/bin/sleep`, `ps -o stat= -p` (macOS) and `/proc/PID/stat` (Linux) are the only external tools, and no GNU, BSD, BusyBox, or uutils utility difference is asserted beyond `getopt` above, and uutils is not exercised.
POSIX says signals ignored on entry to a non-interactive shell stay ignored, and the lab uses `trap '' USR1` to start an init with `SIGUSR1` ignored (POSIX.1-2024 XCU 2.15, `trap`).

## Worked example

The lab is [lab](../labs/19-tini-and-dumb-init/).
It compiles two small C models, `tini_model.c` and `dumb_init_model.c`, and a `sigprobe.c` that prints the signal state a process inherited.
The driver `drive.sh` starts an init around a workload run by the shell under test and reports what happened.
The models are not the real programs: they keep the control flow of tini v0.19.0 and dumb-init v1.2.5 and leave out tty hand-off, `-p`, and the license and version text, as each file header states.
The models use `sigwait` where tini uses `sigtimedwait` off Linux, and dumb-init's model takes signal names where the real one takes numbers.

Simplified excerpt of the tini model's reap loop (`tini_model.c`, comments removed):

```c
static int reap_zombies(pid_t child_pid, int *child_exitcode) {
  for (;;) {
    int status;
    pid_t pid = waitpid(-1, &status, WNOHANG);
    if (pid == -1) return errno == ECHILD ? 0 : 1;
    if (pid == 0) return 0;
    if (pid == child_pid) {
      if (WIFEXITED(status)) *child_exitcode = WEXITSTATUS(status);
      else if (WIFSIGNALED(status)) *child_exitcode = 128 + WTERMSIG(status);
      *child_exitcode %= 256;
      if (expect_status[*child_exitcode]) *child_exitcode = 0;
    } else if (warn_on_reap) {
      WARN("Reaped zombie process with pid=%i", (int)pid);
    }
  }
}
```

Simplified excerpt of the driver's `group` scenario (`drive.sh`): the workload starts a background `sleep`, then waits; the driver sends `SIGTERM` to the init and asks who is still alive.

```sh
CODE_GROUP='/bin/sleep 60 & echo $! >"$1.grand"; echo $$ >"$1"; : >"$2"; wait'
# ...
    start_init "$dir" "$CODE_GROUP" "$@"
    read -r gpid <"$dir/child.pid.grand"
    wait_until 5 has_comm "$gpid" sleep || die "grandchild never became sleep"
    kill -s TERM "$ipid"
    wait_until 5 is_dead "$ipid" || die "init did not exit after TERM"
    wait "$ipid"
    echo "rc=$?"
```

Run the suite from the lab directory (needs `bats` and a C compiler; the matrix swaps the shell with `LAB_SHELL`):

```sh
bats tini_dumb_init.bats
```

Captured output on the macOS host with `sh` as the shell under test, from one full run of all 18 tests (as of 2026-11):

```text
1..18
ok 1 the subreaper option exists exactly where the kernel has PR_SET_CHILD_SUBREAPER (Linux)
ok 2 tini model: the child's exit status becomes the init's exit status
ok 3 tini and dumb-init models: a child killed by SIGKILL gives 128 + 9
ok 4 exec failure: tini maps ENOENT to 127 and EACCES to 126, dumb-init exits 2 for both
ok 5 tini model -e remaps one exit code to 0 and leaves the others alone
ok 6 the child starts with an empty signal mask under both inits
ok 7 tini puts the child in its own process group, dumb-init in its own session
ok 8 dumb-init replaces an inherited SIG_IGN with the default, tini keeps it
ok 9 a signal sent to the init is forwarded to the child (TERM gives 143, HUP gives 129)
ok 10 tini default: SIGTERM reaches only the direct child, the shell's background job survives
ok 11 tini -g: SIGTERM goes to the whole process group, the background job dies
ok 12 dumb-init default: signals go to the child's process group, the background job dies
ok 13 dumb-init --single-child: only the direct child is signalled, the background job survives
ok 14 SIGTSTP under tini stops the child (its group is not orphaned) and not tini
ok 15 SIGTSTP under dumb-init is rewritten to SIGSTOP: the child and dumb-init both stop
ok 16 dumb-init without the rewrite: the orphaned session discards SIGTSTP, only dumb-init stops
ok 17 orphans are reaped by the init only when it is PID 1 or a registered subreaper
ok 18 without --, glibc's getopt() permutes and takes the child's -c as a tini option; musl and BSD do not
```

The driver's results for the same scenarios, captured on the macOS host with bash as the shell under test and condensed to one line per scenario (the driver itself prints one `key=value` per line); tests 10 to 17 assert these values:

```text
group, tini default:        rc=143 grand=alive
group, tini -g:             rc=143 grand=dead
group, dumb-init default:   rc=143 grand=dead
group, dumb-init -c:        rc=143 grand=alive
jobctl, tini, TSTP:         child=T init=S
jobctl, dumb-init, TSTP:    child=T init=T
jobctl, dumb-init -r TSTP:TSTP: child=S init=T
reap, tini -w (macOS):      orphan_parent_is_init=no rc=0 reaped=0
```

What the output shows.
The `grand=alive` lines are the shell-script trap: the shell died of `SIGTERM`, its background job did not, and only the group-wide variants (`-g`, or dumb-init's default) reached it.
Inside a container the survivor would not survive long, because the init exits right after the shell and the kernel then sends `SIGKILL` to the namespace, which is why the lab runs on the host and not in a PID namespace.
The `reap` line is the macOS answer: no subreaper exists there, so the orphans went to `launchd` and tini only warned.
On Linux the same scenario with `-s` takes the first branch of test 17 and prints `orphan_parent_is_init=yes`, `rc=0`, and `reaped=3` under shells that fork for `( ... )`, while `ksh93u+m` 1.0.10 runs the parenthesized list in a virtual subshell so the sleeps stay children of the workload until its `exec`'d `sleep` exits and are then reparented to and reaped by tini (`reaped=3`).

## Pitfalls

> [!warning] Missing `--` turns the child's flags into tini's flags
> Trigger: `ENTRYPOINT ["/tini"]` with `CMD ["sh", "-c", "exit 7"]` on glibc, or any child with options.
> Symptom: `tini: invalid option -- 'c'` and exit status 1, because glibc `getopt` permutes the arguments before tini ever sees where its own options end (README; `getopt(3)`).
> It works on musl and BSD, so an image can pass on Alpine and fail on Debian.
> Fix: always write `["/tini", "--", ...]`, as the README advises; lab test 18 asserts the split between glibc and the rest, and as of 2026-11 only its BSD side has run (the glibc side rests on `getopt(3)`, which documents the permutation).

> [!warning] A non-PID-1 tini reaps nothing
> Trigger: tini started by an entrypoint script instead of as PID 1, a nested tini, or `docker run --init` with an image whose `ENTRYPOINT` is also tini.
> Symptom: the warning "Tini is not running as PID 1 and isn't registered as a child subreaper", and zombies pile up under the real PID 1 (Phusion describes the same leak: the zombie holds a process table slot, and a full table blocks `fork`).
> The nested case still reaps correctly, because the outer init is PID 1, but it warns every start (inferred from `reaper_check()`).
> Fix: `exec tini ...` so it is PID 1, or pass `-s` or set `TINI_SUBREAPER` (Linux 3.4 or later); the lab shows the warning and the zero reaps.

> [!warning] Any value of `TINI_SUBREAPER` or `TINI_KILL_PROCESS_GROUP` enables the option
> Trigger: `ENV TINI_KILL_PROCESS_GROUP=0` or `=false` in a Dockerfile.
> Symptom: tini now signals the whole process group, because the code tests `getenv(...) != NULL` and never looks at the value.
> dumb-init is the opposite: `DUMB_INIT_SETSID=1` does not disable anything, and only the exact string `0` turns session mode off.
> Fix: leave the variable unset to leave the option off.

> [!warning] The init exits with the main child, and the kernel kills the rest
> Trigger: a shell child that starts the real server in the background, or a main process that forks workers.
> Symptom: `docker stop` sends `SIGTERM`, the shell dies, the init exits at once with 143, and the server is `SIGKILL`ed by the kernel with no chance to drain connections.
> `-g` or dumb-init's session mode deliver the `SIGTERM` to the server too, but the init still exits on the same pass, so the server's graceful shutdown races the kernel's `SIGKILL`.
> Fix: make the server the direct child with `exec` (see [[Entrypoint-Script-Patterns]] and [[Dockerfile-Shell-and-Exec-Form]]), or use a real supervisor if several processes need ordered shutdown.

> [!warning] Exit codes 143 and 137 read as failures
> Trigger: a JVM or Node server that exits 143 after `SIGTERM`, or any process hit by the 10 second `SIGKILL`.
> Symptom: orchestrators record a failed container on a clean shutdown (the tini README names Java).
> Fix: `tini -e 143 -- ...` for a known clean-exit code; never remap 137, which means the process did not stop in time.

> [!warning] Verbose tini writes to stdout
> Trigger: `-v` or `TINI_VERBOSITY=2` or higher in an image whose stdout is a data stream.
> Symptom: `[INFO  tini (...)]` and `[DEBUG tini (...)]` lines mix into the child's output, because `PRINT_INFO`, `PRINT_DEBUG`, and `PRINT_TRACE` use `stdout` while warnings and fatal messages use `stderr` (`src/tini.c`).
> Fix: keep verbosity at the default of 1 in production and raise it only while debugging.

> [!warning] Dynamic tini in an image without a libc
> Trigger: copying `/tini` into a `scratch` or distroless image.
> Symptom: the container fails to start before any of your code runs; the README says a failing start is the cue to use the statically linked build.
> Fix: use `tini-static`, which is the build Docker's own `docker-init` uses (moby `tini.installer`).

> [!warning] The path differs by distribution
> Trigger: copying an `ENTRYPOINT` line between images.
> Symptom: `/sbin/tini` on Alpine's package and `/usr/bin/tini` on Debian's, while the release binary people download is `/tini` (README).
> The container then fails to exec its entrypoint.
> Fix: resolve the path in the image that installs it, or install the pinned release binary yourself.

> [!warning] dumb-init's session mode is not transparent
> Trigger: stacking inits, or running a tool that needs the inherited session.
> Symptom: the child is a session leader, its group is orphaned, and job-control signals are discarded unless rewritten, which the lab shows (`child=S` without the rewrite).
> Fix: pass `--single-child` when you need transparency (the README says you can even chain `dumb-init dumb-init`), accepting that signals then go only to the direct child.

## Security and robustness

- The init is the one process in the container that cannot be killed from inside; only an ancestor namespace can force `SIGKILL` or `SIGSTOP` through (`pid_namespaces(7)`).
- Because tini and dumb-init block or catch every signal, any process in the container can make them forward a signal to the child, so `kill -TERM 1` inside the container reaches the application; without an init it would be ignored (derived from `sig_ignored()` and `sig_task_ignored()`; this is an observation about the code, not a lab test).
- That is useful for `docker exec` based shutdown scripts and surprising for anyone who assumed PID 1 was protected, so do not rely on PID 1 immunity as a control.
- The programs have no network code, no config file, and no privileged operation beyond `prctl`, `setsid`, and `kill`; the risk is the supply chain and the privileges they run with (usually root).
- tini publishes a GPG key (`595E85A6B1B4779EA4DAAEC70B588DFF0527A9B7`) and SHA1 and SHA256 sums; verify them, and do not copy the README's `wget --no-check-certificate` line.
- Pin the version: dumb-init's last release is 2021 and tini's is 2020, so a base image upgrade will not bring fixes, and you own the binary (as of 2026-11).
- NVD has no entry for either by keyword (searched 2026-11-29), which says little about code that nobody audits formally.
- Failure modes to expect: `fork` failing when a pids cgroup limit is reached (tini logs "fork failed" and exits 1), a zombie leak whenever the init is not the reaper, and lost signals in the instant between `fork` and the child's `setpgid` or `setsid`.
- Neither is a supervisor: a crashed child ends the container, and restarts belong to the orchestrator (see [[Probes-and-Init-Containers]]).

## The principal's view

The default is simple: every container image that runs a process which can fork gets an init, and the cheapest way to get one is `docker run --init` or an `ENTRYPOINT` of tini in exec form, with `--`.
The decision is between tini and dumb-init only when you need what dumb-init adds.
Choose dumb-init when the child is a script or tool that starts background jobs and you want the whole group signalled by default, or when the platform always sends one signal and the application wants another (`--rewrite 15:3`, for example SIGTERM to SIGQUIT).
Choose tini when you want the semantics of `docker-init`, an exit-code remap (`-e`), a subreaper for processes that cannot be PID 1, or the least surprise in a nested or tty setup.
The downside of both is the same: they add a binary to every image, they stop at the first child's exit, and they give a false sense that shutdown is solved.
Graceful shutdown of several processes is a supervisor's job: use s6-overlay, runit, supervisord, or systemd, or split the processes into separate containers and let the orchestrator order them.
On Kubernetes, prefer one process per container, an `exec`ed entrypoint, and a tini `ENTRYPOINT` for images that fork; `shareProcessNamespace: true` is the alternative, at the cost the Kubernetes page lists (the application is no longer PID 1, and every container's processes are visible to the others).
The catatonit authors argue that `sigwait`-based inits such as these two are less robust than a `signalfd` one and wrote their own for Podman and Docker's `docker-init` role (catatonit README); that is their claim, and it is a reason to read the init you ship, not a reason to switch.
Use another tool or language when the answer is "make the application a correct PID 1" (install a handler for `SIGTERM`, reap with `waitpid(-1)`), which is cheap in a language with a runtime that already does it and expensive in a shell script, where the `wait` builtin was never designed to reap strangers.

## Interview questions

> [!question] L5: Why does a container's main process ignore `SIGTERM` when it is PID 1, and what does tini change?
>
> > [!success]- Answer
> > The first process in a PID namespace is marked unkillable by the kernel, so a signal sent from inside the namespace is dropped when the process has not installed a handler for it (`pid_namespaces(7)`).
> > tini is PID 1 instead, blocks all signals, and forwards each one to a child that is not PID 1 and therefore gets the default action.
> > It also reaps orphans, which the application would not.
> >
> > Follow-up: Why can `docker kill` still stop a PID 1 that ignores everything?

> [!question] L5: What is a zombie, and why can a leak of them stop a container from forking?
>
> > [!success]- Answer
> > A zombie is a terminated process whose parent has not yet called `wait`, and it keeps a slot in the kernel's process table (`wait(2)`).
> > Orphans are adopted by PID 1, so if PID 1 never calls `waitpid` they stay forever.
> > A full table or a pids cgroup limit then makes `fork` fail.
> >
> > Follow-up: Which kernel setting do you check to see how many processes a container may create?

> [!question] L6: Why do tini and dumb-init loop on `waitpid(-1, WNOHANG)` instead of calling it once per `SIGCHLD`?
>
> > [!success]- Answer
> > Standard signals do not queue, so several children can die while one `SIGCHLD` is pending (POSIX.1-2024 XSH 2.4.1).
> > One wake-up can therefore stand for many dead children.
> > The portable idiom is to call `waitpid` with `WNOHANG` until it returns 0 (POSIX.1-2024 `sigaction` rationale).
> >
> > Follow-up: Why does tini also wake up once a second even when no signal arrived?

> [!question] L6: With `ENTRYPOINT ["/tini", "--"]` and `CMD /app/start.sh`, `docker stop` returns at once with exit 143 and the server's shutdown hook never runs; why?
>
> > [!success]- Answer
> > Shell-form `CMD` makes `sh -c` the child, and the shell does not forward `SIGTERM` to a server it started without `exec`.
> > The shell dies of the signal, tini exits 143 on the same pass, and the kernel `SIGKILL`s the server before it can run any handler.
> > Use the exec form, put `exec` before the server in `start.sh`, or add `-g` so the server is signalled as well.
> >
> > Follow-up: Why is `-g` still not a full fix for graceful shutdown of the server?

> [!question] L6: Predict the output of this run on a plain host with no PID namespace.
>
> `tini -- sh -c '/bin/sleep 60 & echo $! >p; wait'` is started in the background and sent `SIGTERM`.
> What is tini's exit status, and is the `sleep` still running a second later?
>
> > [!success]- Answer
> > tini forwards `SIGTERM` to the shell only, the shell dies of it, and tini exits 143 (128 plus 15).
> > The `sleep` was never signalled, so it is still running, re-parented to whatever adopts orphans on that host.
> > Inside a container the kernel would `SIGKILL` it as soon as tini exits, and with `-g` on the host it would die too.
> >
> > Follow-up: What does the same experiment print under dumb-init in its default mode?

> [!question] L6: Debug this entrypoint, which takes the hard-kill path on every deploy.
>
> The container is started with `ENTRYPOINT ["/tini", "--", "/entrypoint.sh"]`.
>
> ```sh
> #!/bin/sh
> set -e
> /app/migrate
> /app/server &
> wait
> ```
>
> > [!success]- Answer
> > The shell is the main child and `/app/server` is its background job, so `SIGTERM` reaches only the shell, which dies.
> > tini exits on the same pass and the kernel `SIGKILL`s the server, so it never drains.
> > Replace the last two lines with `exec /app/server`, which makes the server the main child and the target of every forwarded signal.
> >
> > Follow-up: How would you keep the shell and still shut the server down gracefully?

> [!question] L7+: Why does dumb-init rewrite `SIGTSTP`, `SIGTTIN`, and `SIGTTOU` to `SIGSTOP`, and why does tini not need to?
>
> > [!success]- Answer
> > dumb-init runs the child in a new session, so its process group is orphaned, and POSIX requires the kernel to discard those three signals in an orphaned group (POSIX.1-2024 XSH 2.4.3; Linux `get_signal()`).
> > `SIGSTOP` is exempt, so the rewrite is the only way to stop the child.
> > tini keeps the child in the same session, so the group has a parent in the session, is not orphaned, and `SIGTSTP` stops the child normally.
> >
> > Follow-up: Why does dumb-init also stop itself after forwarding the signal?

> [!question] L7+: A pod needs zombie reaping but the team cannot change the images; what are the options and their costs?
>
> > [!success]- Answer
> > Set `shareProcessNamespace: true`, so the sandbox's `pause` process becomes PID 1 and reaps (kubernetes `pause.c`).
> > The cost is that no application is PID 1, `kill -HUP 1` hits the sandbox, and processes and `/proc` are visible across containers (Kubernetes task page).
> > The alternative is to rebuild the images with an init as `ENTRYPOINT`, which has no isolation cost but needs a rebuild and a pinned binary.
> >
> > Follow-up: When is not reaping at all the right choice?

> [!question] L7+: Why does tini work as PID 1 without installing a single signal handler?
>
> > [!success]- Answer
> > It blocks every signal with `sigprocmask` and collects them with `sigtimedwait`.
> > The kernel drops signals for an unkillable init only when they are not blocked: `sig_ignored()` returns false for a blocked signal, so it stays pending (linux v6.12 `kernel/signal.c`).
> > That also means any process inside the container can make tini forward a signal, which is why `kill -TERM 1` works.
> >
> > Follow-up: Which signals does tini leave unblocked, and why?

> [!question] L7+: Why is a bash script a worse minimal init than a few hundred lines of C?
>
> > [!success]- Answer
> > The shell's `wait` builtin was designed to wait for its own jobs, and its behavior differs across shells (bare `wait` forgets every job in bash and yash, and keeps them in dash, BusyBox ash, ksh93, and zsh, per the shell matrix).
> > Signal forwarding needs a trap per signal and a `wait` loop, and zsh does not reliably make `wait` return early for a trapped signal.
> > Exit status of a signalled child differs too: 128 plus N in most shells, 256 plus N in ksh93, 384 plus N in yash.
> >
> > Follow-up: What do you lose by using a 20 KB static C binary instead?

## Related

Prerequisites: [[PID-1-and-Signal-Forwarding]]

Next: [[Entrypoint-Script-Patterns]]

See also: [[Dockerfile-Shell-and-Exec-Form]], [[Probes-and-Init-Containers]], [[Waiting-for-Dependencies]], [[Zombies-and-Orphans]], [[Sessions-Process-Groups-and-Controlling-Terminals]], [[Signals-Dispositions-Masks-and-Delivery]], [[Job-Control-Signals]], [[Exit-Status-and-Wait-Status]]

## Further reading

- tini `src/tini.c` and README (https://github.com/krallin/tini): the entire implementation and the maintainer's option documentation; read all 681 lines of the v0.19.0 tag (688 on `master`, which only adds `void` prototypes, a `basename()` copy, and "can be repeated" to the `-e` help).
- dumb-init `dumb-init.c` and README (https://github.com/Yelp/dumb-init): the session, rewrite, and job-control design with the reasoning in comments.
- tini issue 8, "What is advantage of Tini?" (https://github.com/krallin/tini/issues/8): the maintainer's own explanation of PID namespaces, signals, and when you do not need it.
- `pid_namespaces(7)` (https://man7.org/linux/man-pages/man7/pid_namespaces.7.html): the init process rules, `SIGKILL` on init exit, and adoption.
- `PR_SET_CHILD_SUBREAPER(2const)` (https://man7.org/linux/man-pages/man2/PR_SET_CHILD_SUBREAPER.2const.html): the mechanism behind tini `-s`.
- Linux v6.12 `kernel/signal.c`, `kernel/exit.c`, `kernel/pid_namespace.c`: `sig_task_ignored`, `find_new_reaper`, and `zap_pid_ns_processes` are the code behind every claim in the first half of this note.
- POSIX.1-2024 `_Exit` "Consequences of Process Termination", XSH 2.4 Signal Concepts, XBD 3.247 Orphaned Process Group (https://pubs.opengroup.org/onlinepubs/9799919799/): the specification of reparenting, signal coalescing, and orphaned-group job control.
- Docker `run` and `stop` references (https://docs.docker.com/reference/cli/docker/container/run/): the `--init` flag, `docker-init`, and the stop timeout.
- Phusion, "Docker and the PID 1 zombie reaping problem" (https://blog.phusion.nl/docker-and-the-pid-1-zombie-reaping-problem/): the original explanation of the leak that tini and dumb-init exist to prevent.
- Kubernetes `pause.c` and "Share Process Namespace between Containers in a Pod": how the sandbox reaps, and what sharing a PID namespace costs.
