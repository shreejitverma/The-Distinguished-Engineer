---
type: concept
track: [sde, distinguished]
level:
status: solid
last_reviewed:
sources:
  - "https://pubs.opengroup.org/onlinepubs/9799919799/utilities/V3_chap02.html"
  - "https://pubs.opengroup.org/onlinepubs/9799919799/utilities/wait.html"
  - "https://pubs.opengroup.org/onlinepubs/9799919799/functions/V2_chap02.html"
  - "https://ftp.gnu.org/gnu/bash/bash-5.3.tar.gz"
  - "https://ftpmirror.gnu.org/bash/bash-3.2.tar.gz"
  - "https://git.kernel.org/pub/scm/utils/dash/dash.git/snapshot/dash-0.5.12.tar.gz"
  - "https://busybox.net/downloads/busybox-1.37.0.tar.bz2"
  - "https://sourceforge.net/projects/zsh/files/zsh/5.9/zsh-5.9.tar.xz/download"
  - "https://man7.org/linux/man-pages/man7/signal-safety.7.html"
  - "https://www.qualys.com/2024/07/01/cve-2024-6387/regresshion.txt"
  - "https://services.nvd.nist.gov/rest/json/cves/2.0?cveId=CVE-2024-6387"
---

# Deferred Traps and Signal Safety

> [!summary] Claim
> A shell never runs a trap action from inside the C signal handler: the handler only records that the signal arrived, and the interpreter runs the action later at a safe point, which is why a trap can wait as long as the foreground command runs.

Part of [Bash Internals](README.md) in [Shell and Unix Engineering](../README.md).

## TL;DR

- Mechanism: the C handler sets async-signal-safe state (a flag or counter) and returns; the interpreter polls that state between commands and when `wait` or `read` is interrupted, then evaluates the action as if by `eval` (POSIX.1-2024 XCU 2.12 and 2.15 `trap`; bash-5.3 trap.c, `trap_handler` and `run_pending_traps`).
- Rule: a trap action waits for the foreground command to finish, but `wait` returns early with a status above 128 and the action runs right after (POSIX.1-2024 XCU 2.12); keep long work in the background and `wait` for it.
- Trap: pending state is a flag, not a queue, so three deliveries between two safe points usually run the action once (bash, dash, ksh93u+ measured), zsh queues every delivery and runs it three times, and bash 3.2 re-enters a trap action for its own signal when a second signal arrives inside it (all measured, as of 2026-11).
- Portability: only the deferral past a foreground command and the early return from `wait` are specified; the status an interrupted `wait` returns (ksh93 returns 1), whether `read` restarts, and whether actions nest are shell-specific, and zsh can run the action inside the handler when `TRAPS_ASYNC` is set.
- When not to use it: a trap is a flag-poll at command boundaries, so it cannot give prompt, exactly-once, or ordered event handling; use a process supervisor, `timeout`, or a language with a real signal channel (`signalfd`, `sigwait`, a self-pipe) for that.

## Mental model

```mermaid
flowchart LR
  K["kernel delivers<br/>the signal"] --> H["C handler<br/>sets a flag, saves errno,<br/>returns at once"]
  H --> P[("pending state<br/>flag or counter")]
  I["interpreter loop<br/>runs one command"] --> S{"safe point?<br/>command boundary,<br/>EINTR in wait or read"}
  P --> S
  S -- "pending" --> T["run the action<br/>as if by eval,<br/>keep the old status"]
  T --> I
  S -- "nothing pending" --> I
  H -. "wait builtin only:<br/>longjmp or sigsuspend wake-up" .-> S
```

The kernel interrupts the interpreter at an arbitrary instruction, so the handler may touch only a few kinds of state and writes a flag into the pending state, then returns.
The interpreter keeps running its current command; when that command finishes it reaches a safe point, tests the pending state, and runs the trap action in ordinary context where allocation, parsing, and `eval` are all legal.
Only the `wait` builtin gets a shortcut, drawn as the dashed arrow: because POSIX requires `wait` to return as soon as a trapped signal arrives, the handler (bash) or the sleeping `sigsuspend` loop (dash, BusyBox ash) forces control to the safe point right away.

## How it works

### Two execution contexts

A signal handler runs on top of whatever the process was doing, at any instruction.
POSIX.1-2024 XSH 2.4.3 makes the behavior undefined if a handler touches any object with static storage that is not a lock-free atomic, other than by assigning to a `volatile sig_atomic_t`, or calls any function not on the async-signal-safe table.
The table covers `write`, `kill`, `sigprocmask`, `waitpid`, `_exit` and similar; `malloc`, `free`, and the whole of stdio are absent.
`errno` is the one exception worth memorizing: reading and writing it is safe only if the handler saves it on entry and restores it before returning (POSIX.1-2024 XSH 2.4.3; Linux `signal-safety(7)`).
Linux man-pages state the reason with stdio: the library keeps a static buffer plus indexes, so a handler that calls `printf` while the interrupted code is mid-`printf` operates on inconsistent data (`signal-safety(7)`).

A shell interpreter is the opposite kind of program: it allocates, builds a parse tree, expands words, forks.
None of that may run in handler context, so the design splits in two: a tiny handler that records, and an interpreter that polls.
POSIX.1-2024 XCU 2.12 states the observable half of that contract.

### What POSIX.1-2024 requires

- A signal arriving while the shell waits for a foreground utility: the trap "shall not be executed until after the foreground command has completed" (XCU 2.12).
- A signal arriving while `wait` waits for asynchronous commands: `wait` "shall return immediately with an exit status >128, immediately after which the trap associated with that signal shall be taken" (XCU 2.12).
- Several pending trapped signals: "the order of execution of trap actions is unspecified" (XCU 2.12).
- The action runs "in a manner equivalent to: `eval action`" (XCU 2.15 `trap`), and `$?` after the action "shall be the value it had before the trap action was executed" (XCU 2.15 `trap`).
- A signal ignored on entry to a non-interactive shell cannot be trapped; entering a subshell resets non-ignored traps to default (XCU 2.15 `trap`).
- Exit status of `wait` for a signalled child is greater than 128, and the standard's APPLICATION USAGE warns the caller cannot tell a status above 128 from a real exit with that value (XCU `wait`, APPLICATION USAGE).

POSIX says nothing about `read`, about nested trap actions, about whether three deliveries run the action once or three times, or about which status an interrupted `wait` carries beyond "greater than 128".
At the kernel level, POSIX.1-2024 XSH 2.4.1 leaves it implementation-defined whether a second occurrence of an already pending signal is delivered more than once, which is why the pending state in a shell is a flag in most implementations.

### bash: the handler

`set_signal` in trap.c installs `trap_handler` through `set_signal_handler` in sig.c, which calls `sigaction` with `sa_flags = 0` and an empty `sa_mask` for ordinary traps (bash-5.3 sig.c, `set_signal_handler`).
Only SIGCHLD, SIGWINCH, and the interactive SIGTERM handler get `SA_RESTART`; without it, a blocking `read(2)` or `waitpid(2)` returns `EINTR`, which is how the interpreter notices a signal that arrived while it slept.
`trap_handler` (bash-5.3 trap.c) does four things:

1. Returns at once if the signal is not marked `SIG_TRAPPED`.
2. In a subshell that has not yet reset its traps (`SUBSHELL_IGNTRAP`), restores the original disposition and re-sends the signal to itself, to keep the POSIX rule that a subshell starts with default traps.
3. Otherwise calls `set_trap_state(sig)`, which sets `catch_flag = 1`, increments `pending_traps[sig]`, and records `trapped_signal_received`.
4. If the running builtin is `wait`, sets `wait_signal_received = sig`, and if `waiting_for_child && wait_intr_flag` also hold, calls `sh_longjmp (wait_intr_buf, 1)`; under readline it also sets the event hook so character input wakes up.

It saves and restores `errno` around the body.
One honest observation from the source: `pending_traps` is a plain `int` array and `catch_flag` a `static int`, not `volatile sig_atomic_t`, so bash relies on platform behavior rather than the letter of the C and POSIX rule (bash-5.3 trap.c); dash declares `pending_sig` as `volatile sig_atomic_t` but its `gotsig` array as plain `char` (dash-0.5.12 trap.c).
Terminating signals (SIGHUP, SIGTERM and kin) take a separate path: `termsig_sighandler` stores the number in `volatile sig_atomic_t terminating_signal`, and the next `QUIT` or `CHECK_TERMSIG` macro at a safe point calls `termsig_handler`, which runs the EXIT trap and then `kill_shell` re-sends the signal with the default disposition so the parent sees death by signal (bash-5.3 quit.h, sig.c `termsig_handler` and `kill_shell`).
SIGINT works the same way through `interrupt_state` and `throw_to_top_level` (bash-5.3 quit.h).

### bash: the safe points

`run_pending_traps` opens with `if (catch_flag == 0) return;`, so the cost on the fast path is one load and compare per call (bash-5.3 trap.c).
It is called from these places (bash-5.3, by function):

| Safe point | Where |
|---|---|
| start of every command | `execute_command_internal`, after `QUIT` (execute_cmd.c) |
| end of every command, after `last_command_exit_value` is set | end of `execute_command_internal` (execute_cmd.c) |
| after starting an asynchronous list or coprocess, and before leaving on an errexit failure | several functions in execute_cmd.c (`execute_command_internal`, `execute_coproc`) |
| before each prompt or script line is parsed | `parse_command` (eval.c) |
| before each `read(2)` of script text and after an `EINTR` | `getc_with_restart` (input.c) |
| after `open(2)` returns `EINTR` on a redirection | `redir_open` (redir.c) |
| after `EINTR` inside the `read` builtin (`check_signals_and_traps` while a builtin runs) | `zread` (lib/sh/zread.c) |
| readline event hook | `bashline.c` calling `check_signals_and_traps` |

`run_pending_traps` itself (bash-5.3 trap.c):

- saves `$?` and the pipe status array, and restores them at the end, which implements the POSIX rule that `$?` is unchanged;
- scans signals 1 to `NSIG - 1` in numeric order, which is why simultaneous signals run lowest number first in bash although POSIX leaves the order unspecified;
- clears `pending_traps[sig]` before running the action (the 5.3 source marks this with "XXX - set pending_traps[sig] = 0 here?"), so a second delivery during the action is recorded for the next pass;
- runs the string with `parse_and_execute (trap_command, "trap", ...)` with the flags `SEVAL_NONINT|SEVAL_NOHIST|SEVAL_RESETLINE|SEVAL_NOOPTIMIZE`, the last of which tells `parse_and_execute` "don't try to turn on optimizing flags" (bash-5.3 builtins/evalstring.c; the fork-eliding optimizations are the subject of [[The-Fork-Decision-and-Exec-Optimization]]);
- bumps `evalnest`, which is capped by `EVALNEST_MAX`, whose default in config-top.h is 0, meaning no limit.

The comment inside the loop, "this could be made into a counter by using `while (pending_traps[sig]--)`", records that bash counts deliveries but deliberately runs the action once per pass (SIGCHLD alone is run once per reaped child, see [[Job-Table-and-SIGCHLD]]).

### bash: wait and read are the interruption points

A foreground external command is waited for in `wait_for` (jobs.c) through `waitchld`; when `waitpid` fails with `EINTR`, `waitchld` runs only `CHECK_TERMSIG` and `CHECK_WAIT_INTR` and goes back to `waitpid`, so a trapped signal sets the pending state, the loop continues, and nothing runs until the command is reaped and `execute_command_internal` reaches its tail.
The `wait` builtin is different (builtins/wait.def, `wait_builtin`):

- It sets `wait_intr_flag = 1` and `setjmp_sigs (wait_intr_buf)`, so that `trap_handler` can jump back out of a blocking wait.
- Before waiting it calls `first_pending_trap ()`; if a trapped signal is already pending it returns `128 + signal` immediately, except that SIGCHLD is skipped outside POSIX mode (`opt == SIGCHLD && posixly_correct == 0`).
- On the jump it sets `status = 128 + wait_signal_received`, cleans up the SIGINT handler (`wait_sigint_cleanup`), and returns; the trap then runs at the tail of the `wait` command.
- `wait_sigint_handler` (jobs.c) handles SIGINT specially while the shell waits without job control, so that `wait` is interruptible but a foreground wait is not.

The `longjmp` out of a signal handler is the one place bash jumps non-locally from handler context; it is guarded by `this_shell_builtin == wait_builtin` and `wait_intr_flag`, which are set only while `wait_builtin` is the active builtin and `wait_intr_buf` is valid.

`read` has its own rule (bash-5.3 builtins/read.def, lib/sh/zread.c, and NEWS for 4.3).
In default mode it calls `zreadc`, which reaches `zread` (on a pipe or FIFO `read_builtin` sets `unbuffered_read` and calls `zread` directly); that function loops while `read(2)` fails with `EINTR`, and while a builtin is executing it first calls `check_signals_and_traps`, so the trap action runs in the middle of the blocked `read` and the read then resumes, which is why the late line still arrives.
In POSIX mode it calls `zreadcintr` or `zreadintr`, which do not retry; `read_builtin` then sees `EINTR`, calls `check_signals`, takes `lastsig` from `LASTSIG()` or `trapped_signal_received`, and returns `128 + lastsig`.
NEWS for bash-4.3 says that in POSIX mode `read` is interruptible by a trapped signal, and that after running the trap handler `read` returns 128+signal and throws away any partially-read input.

### dash and BusyBox ash

dash and BusyBox ash share a lineage and the same shape (dash-0.5.12 trap.c, jobs.c, eval.c; busybox-1.37.0 shell/ash.c).

- `onsig` (dash) and `signal_handler` (ash) set `gotsig[signo - 1] = 1` and `pending_sig = signo`; SIGCHLD only sets `gotsigchld` or `got_sigchld` unless it is trapped.
- `dotrap` clears `pending_sig`, saves the exit status, scans `gotsig` in signal order, clears each flag before the action, and evaluates `trap[i + 1]` with `evalstring`; a comment above it says "Perhaps we should avoid entering new trap handlers while we are executing a trap handler", and the code does nothing to prevent that.
- `dotrap` is called at the start and at the `out:` label of `evaltree` (dash eval.c), so every command, including each one inside a trap action, is a safe point.
- The handlers are installed with `sigfillset (&act.sa_mask)` and `sa_flags = 0`; ash carries the comment `TODO: why not SA_RESTART?`.
- For `wait`, `waitproc` runs a non-blocking `wait3` or `waitpid` and then `sigsuspend`s in a loop `while (!gotsigchld && !pending_sig)` with every signal blocked until the suspend, which is the lost-wake-up-free pattern shown below; `waitcmd` returns `128 + pending_sig` (dash) or `128 | pending_sig` (ash) when a signal ends the wait (dash jobs.c `waitcmd`; ash.c `waitcmd`).
- The foreground path uses blocking `wait3(..., 0, ...)` retried on `EINTR` (dash `waitproc` with `DOWAIT_BLOCK`), so it cannot return early.
- The `read` builtin in dash retries on `EINTR` only while `!pending_sig`; with a trapped signal pending it takes the end-of-input exit with status 1, assigns whatever it had read so far, and returns (dash miscbltin.c, `readcmd`), which a script sees as end of input.

ash adds `may_have_traps`, set by `trapcmd` when any non-empty trap action is installed; `evalsubshell` and `evalcommand` then refuse to `exec` the last command of a subshell or `-c` string in place, because the shell must stay alive to run the trap (ash.c, `trapcmd`, `evalsubshell`, `evalcommand`).

### zsh: the opposite design

zsh runs trap actions from the handler unless told to queue (zsh-5.9 Src/signals.c, `zhandler`, `handletrap`, `queue_traps`).

- `zhandler` blocks all signals with `sigfillset`, and if `queueing_enabled` is set it appends the signal to a ring `signal_queue[MAX_QUEUE_SIZE]` (128 entries, signals.h) and returns; otherwise it restores the mask and dispatches in handler context, for example `handletrap (SIGHUP)`.
- The rest of zsh protects its global state by wrapping critical sections in `queue_signals()` and `unqueue_signals()` instead of keeping the handler tiny, which is the choice (b) in `signal-safety(7)`: block delivery around the unsafe regions.
- To honor POSIX, `queue_traps (wait_cmd)` sets `trap_queueing_enabled` while zsh waits for a foreground job unless the `TRAPS_ASYNC` option is set or the waiter is the `wait` builtin; `handletrap` then appends the signal to `trap_queue`, and `unqueue_traps` runs one `handletrap` per queued entry after the child is reaped.
- Because each delivery gets its own queue entry, N deliveries run the action N times; a full queue silently drops the newest entry (`signals.c`, `zhandler`).
- The manual describes the option as handling signals and running traps immediately while waiting for a program to exit, and says that otherwise the trap runs after a child process has exited (zsh-5.9 Doc/Zsh/options.yo, `TRAPS_ASYNC`).

### The kernel half: lost wake-ups, masks, coalescing

Three rules from the kernel and POSIX explain every choice above, and the C probe `sigsafe.c` proves each one.

- Standard signals coalesce: raising `SIGUSR1` three times while it is blocked ran the handler once, so a shell cannot count deliveries from the kernel (`coalesce` mode).
- Testing a flag and then calling `pause()` loses a signal that lands between the two: the handler ran, the flag is set, and `pause()` still sleeps until an unrelated alarm (`naive-wait` mode); blocking the signal, testing, and calling `sigsuspend` with the old mask cannot lose it because the unblock and the sleep are one atomic step (`mask-wait` mode). dash and BusyBox ash use the second pattern in `waitproc`, and the BusyBox source comments the first as "simpler, but unsafe: a signal can set pending_sig after check, but before pause()".
- `sa_mask` decides whether a second signal can nest inside a handler: with an empty mask, as in bash, a `SIGUSR2` raised inside the `SIGUSR1` handler runs first (event order `12eE`); with a full mask, as in dash, ash, and zsh, it waits (`1E2e`, `nest-full` mode).
- A handler that does not save `errno` corrupts the interrupted code's `errno`: after `raise` the interrupted code saw `EBADF` instead of `ENOENT` (`errno-bad` and `errno-good` modes).

### Re-entrancy of the actions themselves

Deferral can still allow re-entrancy: in shells such as bash and dash, a different signal arriving during a slow trap action can run its own action inside the first.
bash 4.3 made this deliberate: CHANGES for bash-4.3-rc2 says "The shell no longer blocks receipt of signals while running trap handlers for those signals, and allows most trap handlers to be run recursively".
Before that, bash blocked the signal with `sigprocmask` around its own action and cleared `pending_traps[sig]` only after `parse_and_execute` (bash-3.2 trap.c, `run_pending_traps`), so a different signal that triggered a nested pass found the first signal's flag still set and ran the same action again; macOS ships bash 3.2.57 and the lab shows `usr1: begin` twice for a single `SIGUSR1`.
The same signal arriving a second time during its own action behaves differently again: in a one-off probe on the macOS host, bash 5.3.15 and dash nested a second copy, bash 3.2.57 (whose `sigprocmask` kept the signal blocked) ran it after the first copy ended, and zsh 5.9.2 and ksh93u+ 2012 never ran it at all (as of 2026-11).

## Numbers and limits

Source versions are bash 5.3, bash 3.2, dash 0.5.12, BusyBox 1.37.0, and zsh 5.9 (as of 2026-11); "lab" rows were produced by the lab on the macOS arm64 host on 2026-11-28.

| Quantity | Value | Source |
|---|---|---|
| State a handler may write | `volatile sig_atomic_t`, lock-free atomics, and the async-signal-safe functions only | POSIX.1-2024 XSH 2.4.3 |
| Delivery of a second occurrence of a pending signal | implementation-defined | POSIX.1-2024 XSH 2.4.1 |
| Handler runs for 3 raises of a blocked standard signal | 1 | lab `sigsafe coalesce`, macOS arm64, 2026-11-28 |
| Action runs for 3 deliveries one second apart, between two safe points | 1 in bash 3.2.57, bash 5.3.15, dash, ksh93u+ 2012; 3 in zsh 5.9 and 5.9.2 | lab `trap-probe.sh coalesce`, macOS arm64, 2026-11-28 |
| zsh signal ring and trap ring size | 128 entries each; a full ring drops the newest | zsh-5.9 Src/signals.h `MAX_QUEUE_SIZE`, `zhandler` |
| Exit status of an interrupted `wait` | 158 (128 + 30, `SIGUSR1` is 30 on macOS) in bash, dash, zsh; 1 in ksh93u+ 2012 | lab `trap-probe.sh wait`, macOS arm64 |
| Exit status of an interrupted `read` | 128 + signal in bash 4.3 and later in POSIX mode (158 for USR1 on macOS); 1 in dash; 286 (256 + 30) in ksh93u+ 2012; the line arrives and status is 0 in bash default mode and zsh | lab `trap-probe.sh read`, `read-posix` |
| Time a trap is deferred behind a foreground command | the command's whole run time (3 s in the lab), with no upper bound in the shell | POSIX.1-2024 XCU 2.12; lab `foreground` |
| Trap recursion cap in bash | none by default (`EVALNEST_MAX` is 0) | bash-5.3 config-top.h |
| `sa_mask` of the trap handler | empty in bash; full in dash, BusyBox ash, zsh | bash-5.3 sig.c `set_signal_handler`; dash trap.c `setsignal`; ash.c `setsignal`; zsh signals.c `zhandler` |
| `SA_RESTART` on trap handlers | not set in bash (except SIGCHLD, SIGWINCH), dash, ash | same sources |
| Cost of the fast path when nothing is pending | one load and compare of `catch_flag` (bash) or `pending_sig` (dash, ash) per safe point | bash-5.3 trap.c; dash-0.5.12 trap.c `dotrap` |

## Portability

Measured cells come from `deferred-traps.bats`, run on the macOS host with the shells named; cells marked "source" come from reading the implementation, not from a run.
An independent run of every probe mode on the macOS host on 2026-11-28 (bash 5.3.15, bash 3.2.57, `/bin/dash`, ksh93u+ 2012, zsh 5.9.2 native and `--emulate sh`) reproduced every measured cell; the "Second signal inside an action" column uses a different second signal (`USR2` inside the `USR1` action).

| Shell | Action waits for foreground command | Interrupted `wait` | `read` blocked when the signal arrives | 3 deliveries run the action | Second signal inside an action |
|---|---|---|---|---|---|
| POSIX sh | yes (XCU 2.12) | returns >128, then trap (XCU 2.12) | not specified by XCU 2.12 | not specified | not specified |
| macOS bash 3.2.57 | yes (measured) | 158 (measured) | restarts, line arrives, status 0, also in `set -o posix` (measured) | 1 (measured) | reruns the first action: `begin, begin, end, usr2, end` (measured) |
| bash 5.3.15 | yes (measured) | 158 (measured) | restarts, status 0; POSIX mode returns 158 (measured) | 1 (measured) | nests: `begin, usr2, end` (measured) |
| zsh 5.9 native | yes by default, runs at once with `TRAPS_ASYNC` (measured) | 158 (measured) | restarts, status 0 (measured) | 3 (measured) | nests (measured) |
| `zsh --emulate sh` | same as native (measured) | 158 (measured) | restarts, status 0 (measured) | 3 (measured) | nests (measured) |
| dash (macOS `/bin/dash`, version not determined; source read is 0.5.12) | yes (measured) | 158 (measured) | returns status 1 with no data (measured; source `readcmd`) | 1 (measured) | nests (measured) |
| ksh93u+ 2012 | yes (measured) | 1, not >128 (measured) | returns 286 with no data (measured) | 1 (measured) | nests (measured) |
| BusyBox ash 1.37.0 | yes (source `evaltree`, `waitproc`) | `128 \| pending_sig` (source `waitcmd`) | returns status 1 with no data (Alpine) | 1 (source `dotrap`) | nests (source `dotrap` via `evalstring`) |
| GNU, BSD and macOS, BusyBox, uutils utilities | not utility-dependent: the probe uses only POSIX `sleep` with integer operands, `kill -s`, `cat`, and `sh -c` | | | | |

## Worked example

The lab is [lab](../labs/05-deferred-traps-and-signal-safety/).
`trap-probe.sh` signals itself from a background sender and prints what the shell does; `sigsafe.c` is a small C program for the kernel rules; `deferred-traps.bats` asserts both per shell family.

Excerpt from `trap-probe.sh` (verbatim), the sender and the `wait` and `wait-loop` modes:

```sh
# send_after SECONDS SIGNAL...: after SECONDS, signal the shell once per name, a second apart.
# The sender lingers for a second after the last signal so its exit cannot coincide with it.
send_after() {
  delay=$1
  shift
  (
    /bin/sleep "$delay"
    for sig in "$@"; do
      kill -s "$sig" "$me"
      /bin/sleep 1
    done
  ) >/dev/null 2>&1 &
}
```

```sh
  wait)
    trap 'echo "trap: ran"' USR1
    /bin/sleep 3 &
    child=$!
    send_after 1 USR1
    wait "$child"
    st=$?
    above=no
    [ "$st" -gt 128 ] && above=yes
    echo "wait: status>128 is $above ($st)"
    if kill -0 "$child" 2>/dev/null; then echo "wait: child still running"; else echo "wait: child gone"; fi
    ;;
```

```sh
  wait-loop)
    # An interrupted wait returns early with the child still running; looping on kill -0
    # recovers the child's real exit status (5 here), including in ksh93.
    trap 'echo "trap: ran"' USR1
    /bin/sh -c '/bin/sleep 3; exit 5' &
    child=$!
    send_after 1 USR1
    rounds=0
    while :; do
      wait "$child"
      st=$?
      rounds=$((rounds + 1))
      kill -0 "$child" 2>/dev/null || break
    done
    echo "wait-loop: status=$st rounds=$rounds"
    ;;
```

The sender signals at t=1 and lingers a second after the last signal so its exit cannot coincide with the signal; every foreground job ends at least one second away from every signal, which is the margin on a stalled runner.
The `nested` mode needs that rule most: sending `USR2` at t=2, as the main `/bin/sleep 2` ends, left both signals pending at one safe point and gave `begin, end, usr2` in bash 5.3.15 and `usr2, begin, end` in dash, so the lab sends `USR2` from a second sender at t=3, inside the action's own sleep.
Yash 2.58.1 waits for the first action to finish before running the second one, even when it receives the second signal during that sleep.

Expected output, captured on macOS arm64 with bash 5.3.15 (2026-11-28):

```text
$ PROBE_DIR=$PWD/scratch bash trap-probe.sh foreground
trap: child reaped
foreground: returned
$ PROBE_DIR=$PWD/scratch bash trap-probe.sh wait
trap: ran
wait: status>128 is yes (158)
wait: child still running
$ PROBE_DIR=$PWD/scratch bash trap-probe.sh wait-loop
trap: ran
wait-loop: status=5 rounds=2
$ PROBE_DIR=$PWD/scratch bash trap-probe.sh coalesce
deliveries=3 runs=1
```

`foreground` proves the deferral by what the trap itself observes: the action runs `kill -0` on the child's pid and finds it already reaped; `PROBE_DIR=... zsh trap-probe.sh foreground-async` prints `trap: child alive` because zsh runs the action inside the handler.
`wait-loop` is the fix for the ambiguous status: the loop calls `wait` again while the child lives, and the second `wait` returns the child's real status 5 in bash, dash, zsh, and ksh93u+ (measured), including ksh93, whose first `wait` returned 1.

The `status` probe expects the foreground command's exit status 7 after a trap action whose subshell exits 3.
Debian's ksh93u+m 1.0.10 instead prints `after trap: status=3` in this probe.

These captures show the differences across the host shells and Alpine yash.

```text
$ zsh trap-probe.sh coalesce
deliveries=3 runs=3
$ /bin/bash trap-probe.sh nested          # bash 3.2.57
usr1: begin
usr1: begin
usr1: end
usr2: ran
usr1: end
main: returned
$ bash trap-probe.sh nested               # bash 5.3.15, also dash, zsh, ksh93u+
usr1: begin
usr2: ran
usr1: end
main: returned
$ yash trap-probe.sh nested               # yash 2.58.1 in Alpine
usr1: begin
usr1: end
usr2: ran
main: returned
$ bash trap-probe.sh read                 # default mode: the trap ran, read restarted
trap: ran
read: status=0 line=<late>
$ sh trap-probe.sh read                   # PATH resolves sh to bash 5.3.15 in POSIX mode
trap: ran
read: status=158 line=<>
$ /bin/sh trap-probe.sh read              # Apple bash 3.2.57 in POSIX mode
trap: ran
read: status=0 line=<late>
$ dash trap-probe.sh read                 # read gave up: looks like end of input
trap: ran
read: status=1 line=<>
```

The C probe prints (the numbers are what `sigsafe.c` computes, macOS arm64):

```text
$ ./sigsafe errno-bad
handler ran=1, errno is EBADF
$ ./sigsafe errno-good
handler ran=1, errno is ENOENT
$ ./sigsafe naive-wait
naive: flag=1, woken by the watchdog alarm=1, waited at least 0.9 s=1
$ ./sigsafe mask-wait
mask: flag=1, watchdog alarm fired=0
$ ./sigsafe coalesce
raised 3, handler ran 1
$ ./sigsafe nest-open
event order: 12eE (1/E = usr1 enter/exit, 2/e = usr2 enter/exit)
$ ./sigsafe nest-full
event order: 1E2e (1/E = usr1 enter/exit, 2/e = usr2 enter/exit)
```

## Pitfalls

> [!warning] The trap that waits for an hour
> Trigger: `trap 'cleanup; exit 143' TERM` followed by a long foreground command such as `./server` or `sleep 3600`.
> Symptom: `kill PID` on the script appears to do nothing for as long as the command runs, because the action is deferred until the foreground command completes (POSIX.1-2024 XCU 2.12; lab `foreground`).
> Fix: set the trap first, then start the long command in the background and wait for it, so the trap fires at once: `trap 'kill "$child"; exit 143' TERM; ./server & child=$!; wait "$child"`; add the `wait-loop` shown above when the real exit status matters.

> [!warning] A status above 128 from `wait` is not the child's status
> Trigger: `wait "$pid"` in a script that also traps a signal.
> Symptom: the trap fires, `wait` returns 158 or similar while the child is still running, and the script goes on as if the child had died; POSIX itself warns that a status above 128 cannot be told apart from a real exit with that value (XCU `wait`, APPLICATION USAGE); ksh93 returns 1, which looks like an ordinary failure (shell matrix, 2026-10; lab `wait`).
> Fix: loop on `kill -0 "$pid"` as in `wait-loop`, which returned the real status in bash, dash, zsh, and ksh93u+ here.

> [!warning] `read` that silently becomes end of input
> Trigger: `while read -r line; do ...; done < fifo` in a script that traps a signal, run under dash.
> Symptom: the signal makes `read` return status 1, the loop ends, and the rest of the input is never processed, with no error message (dash miscbltin.c `readcmd` leaves the loop on `EINTR` when a signal is pending; lab `read`, status 1 and `line=<>`); ksh93u+ returns 286 and bash POSIX mode returns 158, so `while read` ends there too.
> Fix: have the trap only set a flag, and in the loop treat a failed `read` with the flag set as "interrupted", clear the flag, and read again; or avoid traps in scripts that stream from a blocking descriptor.

> [!warning] The action runs twice at once
> Trigger: a slow trap action, such as `trap 'cleanup' INT TERM` where `cleanup` removes a directory tree, and an impatient second `Ctrl-C` or a second signal.
> Symptom: a different second signal (a `TERM` during the `INT` cleanup) runs its action inside the first in bash 4.3 and later, zsh, dash, and ksh93, and in bash 3.2 it even reruns the first action (lab `nested`, `usr1: begin` twice).
> The same signal a second time (an impatient second `Ctrl-C`) splits the shells: bash 5.3.15 and dash ran a second copy inside the first, bash 3.2.57 ran it after the first copy ended, and zsh 5.9.2 and ksh93u+ 2012 never ran it (one-off probe on the macOS host, as of 2026-11); wherever two copies run, they race on the same files. bash 4.3 made recursion deliberate, and bash-5.3 has no depth cap by default (`EVALNEST_MAX` is 0).
> Fix: make the action idempotent with a guard variable (`[ -n "${cleaning-}" ] && return; cleaning=1`), or ignore the signal for the duration with `trap '' INT TERM` as the first statement of the action.

> [!warning] Doing real work in a C signal handler
> Trigger: a daemon calls `syslog`, `printf`, or `free` from its SIGALRM or SIGTERM handler.
> Symptom: rare, load-dependent deadlocks or heap corruption that no test reproduces; CVE-2024-6387 (regreSSHion) is the standing example: sshd's SIGALRM handler, run when a client misses `LoginGraceTime` (120 seconds by default), called functions that are not async-signal-safe such as `syslog()`, a regression of CVE-2006-5051 that Qualys dates to OpenSSH 8.5p1 and that affects 8.5p1 up to but not including 9.8p1 (Qualys advisory, 2024-07-01; NVD CVE-2024-6387).
> Fix: copy the shell's design: the handler writes a `volatile sig_atomic_t` (or one byte to a self-pipe) and returns, saves and restores `errno`, and the main loop does the work; if the process must exit from the handler, call `_exit`.

> [!warning] Counting on one run per delivery, or on none
> Trigger: a trap that increments a counter, appends to a log, or spawns a worker per signal.
> Symptom: the same script logs once in bash, dash, and ksh93 and three times in zsh for three deliveries between safe points (lab `coalesce`); a burst of signals during a long command is therefore not a count of events in any shell.
> Fix: treat a trap as "something happened since I last looked", read the real state (a spool directory, a pid file) inside the action, and do not encode counts in signal deliveries; use real-time signals through `sigqueue` in a C helper when counts matter.

## Security and robustness

- The action text is stored and re-parsed later, so what the string contains at trap time is what runs: `trap "rm -f $tmp" EXIT` expands `$tmp` at registration, and a name containing a quote or `;` becomes code; write `trap 'rm -f -- "$tmp"' EXIT` and keep the data in a variable (POSIX.1-2024 XCU 2.15 `trap`: the action runs as `eval action`).
- A signal ignored on entry stays ignored and cannot be trapped by a non-interactive shell (POSIX.1-2024 XCU 2.15 `trap`), and a signal the shell ignores is ignored in the utilities it runs while a caught one goes back to its default (POSIX.1-2024 XCU 2.13), so a wrapper that ignores `SIGTERM` makes every child immune to a plain `kill`, whereas a trapped signal is reset to default in children.
- Handler-context bugs are exploitable: CVE-2024-6387 turned async-signal-unsafe calls such as `syslog()` in sshd's SIGALRM handler into an unauthenticated remote code execution race as root on glibc-based Linux, per Qualys (advisory; NVD CVE-2024-6387), which is why shells keep the handler to a flag.
- Deferred traps cannot interrupt a critical section, but terminating signals still can: bash reaches its next safe point, runs the EXIT trap, then kills itself with the original signal so the parent sees death by signal (bash-5.3 sig.c `termsig_handler`, `kill_shell`); a cleanup that must survive `SIGKILL` has to live in another process.
- Because a trap waits behind the foreground command, a stuck child defeats the shutdown path; give every long child a `timeout` or run it in the background so the trap and `wait` can act.

## The principal's view

The decision is whether a signal is an event your program must handle or a request to stop.
For a request to stop, a trap is enough: keep the action to a handful of idempotent statements (kill the child, remove the scratch directory, `exit`), start long work in the background and `wait` for it, and accept that the action runs late and at most once per safe point.
The downside is that a shell trap gives neither latency nor delivery guarantees, and its edge behavior (status of an interrupted `wait`, `read` restarts, nesting, zsh queueing) varies by shell and by version, with macOS's bash 3.2.57 the oldest and oddest in common use.

Switch tools when a signal is an event stream: a supervisor (systemd, `s6`, a container runtime) for lifecycle, `timeout(1)` for deadlines, and C, Go, or Rust with `signalfd`, `sigwait`, a self-pipe, or a channel for anything that needs prompt, counted, or ordered handling.
Write portable scripts to the POSIX subset only: rely on deferral and on `wait` returning early, loop on `kill -0` for the real status, never rely on counts, nesting, or `read` behavior, and pin the shell with the shebang when you must use more.

## Interview questions

> [!question] L5: When does `caught` print, and why?
> A script runs `trap 'echo caught' TERM` and then `sleep 60`.
> You send `SIGTERM` after five seconds.
>
> > [!success]- Answer
> > It prints when `sleep` exits, after about 60 seconds.
> > The C handler only records the signal, and POSIX.1-2024 XCU 2.12 forbids running the action until the foreground command has completed.
> > The shell is blocked in `waitpid` and resumes only when the child is reaped, then reaches a safe point.
> >
> > Follow-up: How would you make the trap fire at once? (Run `sleep 60 &` and `wait`, which returns early on a trapped signal.)

> [!question] L5: Predict the output of this script.
> ```sh
> trap 'echo trap' USR1
> /bin/sleep 3 &
> child=$!
> ( /bin/sleep 1; kill -USR1 $$; /bin/sleep 1 ) &
> wait "$child"
> echo "status>128: $([ $? -gt 128 ] && echo yes || echo no)"
> ```
>
> > [!success]- Answer
> > `trap` prints first, then `status>128: yes` in bash, dash, and zsh; ksh93 prints `no` because it returns 1.
> > The signal reaches the shell at t=1 while it waits; POSIX requires `wait` to return at once with a status above 128 and the trap to run immediately after.
> > `$$` inside the subshell is the parent's pid, so the signal goes to the script; the sender lingers a second so its own exit does not coincide with the signal.
> > The `$?` in the final line is the status of `wait` because the trap preserves it.
> >
> > Follow-up: Is the background `sleep` finished when `wait` returns? (No; the lab prints `wait: child still running`.)

> [!question] L6: Debug this script. `kill PID` takes forever to stop it, and the temp directory sometimes survives.
> ```sh
> #!/bin/sh
> tmp=$(mktemp -d)
> trap 'rm -rf "$tmp"; exit 143' TERM
> ./encode-video "$tmp" input.mov
> ```
>
> > [!success]- Answer
> > The trap is deferred until `encode-video` returns, so a `TERM` mid-encode does nothing for minutes.
> > Run the job in the background and wait: `./encode-video "$tmp" input.mov & child=$!`, set `trap 'kill "$child" 2>/dev/null; rm -rf "$tmp"; exit 143' TERM`, then `wait "$child"`.
> > Add an `EXIT` trap for the normal path, and loop on `kill -0` after `wait` if the real status is needed.
> >
> > Follow-up: What if `SIGKILL` arrives? (Nothing in the script runs; cleanup needs a supervisor or a `tmpfs`.)

> [!question] L6: Why does a loop of builtins such as `while [ "$stop" = 0 ]; do :; done` still obey a trap, and where exactly does bash check?
>
> > [!success]- Answer
> > bash calls `run_pending_traps` at the start and the end of every command in `execute_command_internal`, so each iteration of the loop passes through a safe point.
> > The handler set `catch_flag` and `pending_traps[sig]`; the next check sees `catch_flag != 0` and runs the action, which here sets `stop=1`.
> > dash and ash do the same in `evaltree` through `dotrap`.
> >
> > Follow-up: What would stop a trap from running inside a tight C loop in the interpreter? (Nothing: the interpreter must contain a safe-point check in every long loop, for instance in `read` and in pathname expansion.)

> [!question] L6: How often does the action run in bash, in dash, and in zsh, and why?
> Three `SIGUSR1` arrive during one long foreground command.
>
> > [!success]- Answer
> > Once in bash and dash, three times in zsh (measured).
> > bash keeps a counter but runs the action once per pass; dash keeps a per-signal flag; both clear the flag before running the action.
> > zsh appends each delivery to `trap_queue` while waiting for the child and runs one action per entry in `unqueue_traps`.
> >
> > Follow-up: What does the kernel do with three raises of a blocked standard signal? (Delivers one: POSIX leaves it implementation-defined and the lab `sigsafe coalesce` shows 1.)

> [!question] L6: Was the job killed by `SIGTERM`, or did a signal interrupt the wait?
> `wait "$pid"` returns 143.
>
> > [!success]- Answer
> > You cannot tell from the number: POSIX.1-2024 XCU `wait` says a status above 128 is ambiguous between a signalled child and an exit with that value.
> > Check `kill -0 "$pid"`: if the child is alive the wait was interrupted, so call `wait` again.
> > The `wait-loop` mode loops until `kill -0` fails and got the real status in bash, dash, zsh, and ksh93u+ (measured), including ksh93, whose interrupted wait returns 1.
> >
> > Follow-up: Is `kill -0` after the final `wait` race-free? (Not strictly: after `wait` reaps the child its pid could in theory be reused before `kill -0` runs; the window is microseconds and the loop ends on the first `wait` that returns the real status, so the risk is negligible but not zero.)

> [!question] L7+: Why can a C signal handler not call `printf`, `malloc`, or `syslog`, and what does bash do instead?
>
> > [!success]- Answer
> > The handler can interrupt the program inside the same function, and those functions keep static state (stdio buffers, the allocator's free lists, locks); re-entering them corrupts the state or deadlocks (Linux `signal-safety(7)`).
> > POSIX.1-2024 XSH 2.4.3 allows only `volatile sig_atomic_t` writes, lock-free atomics, and the async-signal-safe functions, with `errno` saved and restored.
> > bash's `trap_handler` saves `errno`, sets `catch_flag`, increments `pending_traps[sig]`, and returns; `run_pending_traps` does the real work later.
> >
> > Follow-up: What is the one place bash performs a `longjmp` from handler context? (`trap_handler` into `wait_intr_buf`, guarded by `wait_intr_flag` and `this_shell_builtin == wait_builtin`.)

> [!question] L7+: Explain the lost wake-up with `while (!flag) pause();` and show how dash avoids it.
>
> > [!success]- Answer
> > If the signal lands after the test of `flag` and before `pause()`, the handler sets the flag, `pause()` then sleeps with nothing left to wake it, and the program hangs until some unrelated signal; the lab `naive-wait` shows the wake-up coming from the watchdog alarm instead.
> > The fix blocks the signal, tests the flag, and calls `sigsuspend` with the old mask, which unblocks and sleeps atomically; the pending signal is delivered the instant the mask opens.
> > dash's `waitproc` does exactly that: `sigblockall`, `while (!gotsigchld && !pending_sig) sigsuspend (&oldmask)`.
> >
> > Follow-up: Why does a non-blocking `wait3` come before the `sigsuspend`? (To reap children that exited before the loop started, so the loop only sleeps when nothing is reapable.)

> [!question] L7+: State the root cause of CVE-2024-6387, why shells avoid the whole class, and how you would review a daemon for it.
> CVE-2024-6387 is an async-signal-safety bug.
>
> > [!success]- Answer
> > sshd's SIGALRM handler, run on a missed `LoginGraceTime`, called `syslog()` and other functions that are not async-signal-safe, and an unlucky interleaving with the interrupted code turned that into a remotely exploitable race; the regression came from removing an `#ifdef` that had kept the handler safe since CVE-2006-5051 (Qualys advisory; NVD).
> > Shells avoid it by never running interpreter code in the handler: the handler records, the main loop acts.
> > Review: list every function transitively reachable from each handler, compare with the POSIX async-signal-safe table, check `errno` handling, and replace the handler body with a flag and a `sigsuspend`, self-pipe, or `signalfd` loop.
> >
> > Follow-up: What does zsh do differently, and what does it cost? (It runs actions in the handler and keeps global state safe with `queue_signals`; every new global access in zsh code must respect that discipline.)

> [!question] L7+: Where do you put safe points, how do you make `wait` interruptible, and what do you do about `read`?
> You are designing a shell.
>
> > [!success]- Answer
> > Put a check at the start and end of each command, in every loop iteration, after every `EINTR`, and before each prompt or line of script is read; make it a single load of a flag so the cost is negligible.
> > For `wait`, either `longjmp` from the handler under a strict guard as bash does, or loop on `sigsuspend` with a non-blocking `waitpid` as dash does, and return 128 plus the signal number.
> > For `read`, choose and document one of restart or fail-with-status; the lab shows the real shells split, and scripts should not rely on either.
> >
> > Follow-up: What breaks if two signals arrive and you keep one flag per shell rather than per signal? (You lose which signal ran and the order, and `$?` of an interrupted `wait` cannot name the signal; see [[How-to-Write-a-Shell]].)

## Related

Prerequisites: [[Job-Table-and-SIGCHLD]]

Next: [[Variable-Contexts-and-Exported-Functions]]

See also: [[Traps-and-EXIT]], [[Async-Signal-Safety]], [[Signals-Dispositions-Masks-and-Delivery]], [[Background-Jobs-and-wait]], [[Cleanup-Traps-and-Re-Raising-Signals]], [[Signal-Propagation-to-Children]], [[Exit-Status-and-Wait-Status]], [[The-Fork-Decision-and-Exec-Optimization]], [[Command-Execution-in-execute_cmd-c]], [[How-to-Write-a-Shell]], [[Bash-POSIX-Mode]], [[Bash-3-2-on-macOS]]

## Further reading

- POSIX.1-2024 XCU 2.12 Signals and Error Handling, https://pubs.opengroup.org/onlinepubs/9799919799/utilities/V3_chap02.html - the three sentences that define deferral, early `wait`, and unspecified order.
- POSIX.1-2024 XCU 2.15 `trap`, same page - `eval` equivalence, subshell reset, `$?` preservation, `trap -p` reinput.
- POSIX.1-2024 XCU `wait`, https://pubs.opengroup.org/onlinepubs/9799919799/utilities/wait.html - the status above 128 ambiguity in APPLICATION USAGE.
- POSIX.1-2024 XSH 2.4 Signal Concepts, https://pubs.opengroup.org/onlinepubs/9799919799/functions/V2_chap02.html - what a handler may touch, and delivery of repeated signals.
- Linux man-pages `signal-safety(7)`, https://man7.org/linux/man-pages/man7/signal-safety.7.html - why `printf` in a handler fails, and the `errno` rule.
- bash-5.3 source, https://ftp.gnu.org/gnu/bash/bash-5.3.tar.gz - `trap.c` (`trap_handler`, `run_pending_traps`), `sig.c`, `quit.h`, `builtins/wait.def`, `builtins/read.def`, `jobs.c`, and the NEWS and CHANGES files for the 4.3 changes.
- bash-3.2 source, https://ftpmirror.gnu.org/bash/bash-3.2.tar.gz - `run_pending_traps` as macOS still ships it.
- dash-0.5.12, https://git.kernel.org/pub/scm/utils/dash/dash.git/snapshot/dash-0.5.12.tar.gz - `trap.c` `onsig` and `dotrap`, and `jobs.c` `waitproc`, the smallest complete implementation.
- BusyBox 1.37.0 `shell/ash.c`, https://busybox.net/downloads/busybox-1.37.0.tar.bz2 - `signal_handler`, `dotrap`, `waitproc`, and the in-source comment on the `pause()` race.
- zsh 5.9 `Src/signals.c`, https://sourceforge.net/projects/zsh/files/zsh/5.9/zsh-5.9.tar.xz/download - `zhandler`, `handletrap`, `queue_traps`, and `Doc/Zsh/options.yo` for `TRAPS_ASYNC`.
- Qualys, regreSSHion advisory for CVE-2024-6387, https://www.qualys.com/2024/07/01/cve-2024-6387/regresshion.txt - the postmortem of an async-signal-safety regression in sshd.
- NVD CVE-2024-6387, https://services.nvd.nist.gov/rest/json/cves/2.0?cveId=CVE-2024-6387 - the record that names CVE-2006-5051 as the original defect.
