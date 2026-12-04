---
type: playbook
track: [sde, distinguished]
level:
status: solid
last_reviewed:
sources:
  - "https://pubs.opengroup.org/onlinepubs/9799919799/utilities/V3_chap02.html"
  - "https://pubs.opengroup.org/onlinepubs/9799919799/utilities/wait.html"
  - "https://pubs.opengroup.org/onlinepubs/9799919799/utilities/wc.html"
  - "https://pubs.opengroup.org/onlinepubs/9799919799/functions/exec.html"
  - "https://docs.python.org/3/library/subprocess.html"
  - "https://docs.python.org/3/library/signal.html"
  - "https://raw.githubusercontent.com/golang/go/master/src/os/signal/doc.go"
  - "https://raw.githubusercontent.com/golang/go/master/src/os/exec_posix.go"
  - "https://raw.githubusercontent.com/golang/go/master/src/os/exec/exec.go"
  - "https://go.dev/doc/go1.19"
  - "https://raw.githubusercontent.com/rust-lang/rust/master/library/std/src/sys/pal/unix/mod.rs"
  - "https://raw.githubusercontent.com/rust-lang/rust/master/library/std/src/sys/process/unix/unix.rs"
  - "https://google.github.io/styleguide/shellguide.html"
  - "https://martinfowler.com/bliki/StranglerFigApplication.html"
  - "https://www.hyrumslaw.com/"
  - "https://abseil.io/resources/swe-book/html/ch22.html"
  - "https://raw.githubusercontent.com/git/git/v2.20.0/Documentation/RelNotes/2.20.0.txt"
  - "https://raw.githubusercontent.com/git/git/v2.20.0/Documentation/config/rebase.txt"
  - "https://raw.githubusercontent.com/git/git/v2.22.0/Documentation/RelNotes/2.22.0.txt"
  - "https://raw.githubusercontent.com/git/git/v2.22.0/Documentation/config/stash.txt"
  - "https://ftpmirror.gnu.org/bash/bash-5.3.tar.gz"
  - "https://sources.debian.org/data/main/d/dash/0.5.12-12/src/jobs.c"
  - "https://man7.org/linux/man-pages/man2/wait.2.html"
  - "https://man7.org/linux/man-pages/man2/execve.2.html"
  - "https://man7.org/linux/man-pages/man7/signal.7.html"
  - "https://man7.org/linux/man-pages/man7/pipe.7.html"
  - "https://raw.githubusercontent.com/uutils/coreutils/0.13.0/src/uu/wc/src/wc.rs"
  - "https://raw.githubusercontent.com/uutils/coreutils/0.13.0/tests/by-util/test_wc.rs"
  - "https://raw.githubusercontent.com/apple-oss-distributions/bash/main/bash-3.2/builtins/exec.def"
  - "https://lists.busybox.net/pipermail/busybox-cvs/2017-April/036787.html"
  - "https://raw.githubusercontent.com/coreutils/coreutils/v9.12/src/wc.c"
  - "https://pubs.opengroup.org/onlinepubs/9799919799/utilities/ls.html"
  - "https://docs.python.org/3/library/atexit.html"
  - "https://docs.python.org/3/library/os.html"
  - "https://raw.githubusercontent.com/python/cpython/v3.15.2/Modules/signalmodule.c"
  - "https://raw.githubusercontent.com/python/cpython/v3.15.2/Lib/os.py"
  - "https://pkg.go.dev/os/exec"
  - "https://go.dev/src/os/exec/lp_unix.go"
  - "https://go.dev/src/runtime/signal_unix.go"
  - "https://go.dev/src/runtime/proc.go"
  - "https://go.dev/src/syscall/exec_libc2.go"
  - "https://go.dev/blog/path-security"
  - "https://doc.rust-lang.org/unstable-book/compiler-flags/on-broken-pipe.html"
  - "https://raw.githubusercontent.com/rust-lang/rust/1.99.0/library/std/src/sys/process/unix/unix.rs"
  - "https://doc.rust-lang.org/std/os/unix/process/trait.ExitStatusExt.html"
  - "https://doc.rust-lang.org/std/process/struct.Child.html"
  - "https://doc.rust-lang.org/std/process/struct.Command.html"
  - "https://man7.org/linux/man-pages/man2/kill.2.html"
---

# Migrating Shell to Real Languages

> [!summary] Claim
> A shell script is migrated safely by freezing its whole observable contract (arguments, environment, output, wait status, inherited signal dispositions) as differential tests and then moving callers one slice at a time through a stable `exec` shim with a kill switch, and the migration is finished only when the old implementation is deleted.

Part of [Shell at Organizational Scale](README.md) in [Shell and Unix Engineering](../README.md).

## TL;DR

- Mechanism: callers keep one entry point, a shim that `exec`s either the legacy script or the new program, while a parity harness runs both on the same recorded inputs and compares stdout and exit status.
- Rule: migrate on measurable triggers (Google's guide says a script over 100 lines or with non-straightforward control flow should be rewritten "now"), freeze the contract before writing code, accept differences only through a list that must shrink, and delete the legacy path on a date.
- Trap: a child-then-`exit $?` wrapper can hide a signal death, a launcher can pass an ignored `SIGPIPE` to a legacy child, and a strict error check can break code that relied on `set -e` exemptions.
- For `SIGTERM` on the measured systems, bash and dash report 143, ksh93 reports 271, yash reports 399, Python reports -15, Go `ExitCode()` returns -1, and Rust `code()` returns `None`.
- When not to use it: a short, stable script that mostly calls other utilities is the case shell is for, and a migration nobody owns to completion leaves two implementations to maintain forever.

## Mental model

```mermaid
flowchart LR
  C["Callers<br/>cron, CI, humans, other scripts"] --> S["shim<br/>stable path, execs one target"]
  S -->|"TOOL_IMPL=legacy"| L["legacy shell script"]
  S -->|"TOOL_IMPL=new"| N["new program<br/>Python, Go, Rust, C"]
  R["recorded cases<br/>production traces, fixtures"] --> P["parity harness<br/>stdout and exit status"]
  L --> P
  N --> P
  P --> E["expected-diff list<br/>a ratchet that only shrinks"]
  S --> T["usage log<br/>which impl, which caller"]
  T --> D["burn-down to zero<br/>then delete legacy and shim"]
```

Callers invoke the same path while the shim replaces itself with the selected program, preserving the target's wait status.
`TOOL_IMPL` changes the route for subsequent invocations.
The parity harness feeds the same recorded cases to the legacy script and the new program and prints one verdict per case, and every verdict other than `same` must be justified by an entry in the expected-diff list.
That list is a ratchet: an entry whose difference has vanished is reported as stale and fails the run, so the list can only shrink toward zero.
The shim's usage log drives the burn-down, and the last arrow, deletion, is part of the design rather than an afterthought.

## How it works

### The contract is everything observable

Hyrum's Law says that as an interface gains users, someone will come to depend on each observable behavior (hyrumslaw.com, fetched 2026-11-28).
For a script that means the contract includes:

- Inputs include exact `argv` element boundaries, the environment, current directory, `umask`, file descriptors, resource limits, and the inherited signal dispositions and mask (POSIX.1-2024 XCU 2.12 describes the shell execution environment).
- Outputs: stdout bytes, stderr bytes (humans and log scrapers read them), files and processes created, and the wait status.
- The wait status is two different things: an exit code (`WIFEXITED`, `WEXITSTATUS`) or a signal death (`WIFSIGNALED`, `WTERMSIG`) (wait(2), fetched 2026-11-28).
- Ordering and timing: whether stdout and stderr interleave the same way, whether output is streamed or buffered until exit, and how long startup takes.
- Invocation mode can also be part of the interface.
  Inventory callers that source a file with `. file`, run it as an executable, or launch a specific interpreter on it.
  A sourced file can change its caller's variables, working directory, traps, or descriptors in place (POSIX.1-2024 XCU 2.15, dot utility).
  To retain that API, keep a shell function or sourced adapter that applies a narrow, validated result in the caller, such as a single directory argument to `cd`.

Martin Fowler's note on strangler applications warns that "much of that behavior is stuff that isn't really wanted, so building it is a waste" while also admitting "it's hard to figure out the details of existing behavior" (martinfowler.com, StranglerFigApplication, fetched 2026-11-28).
Both are true at once, which is why the migration needs a mechanism for deciding, case by case, which legacy behavior is a bug to retire and which is a promise to keep.
That mechanism is the expected-diff list described below, not a judgment call buried in code review.

### Triggers: when a script has outgrown shell

Google's Shell Style Guide, in "When to use Shell", recommends shell for small wrappers that mainly invoke other utilities (fetched 2026-11-28).
It advises moving to a more structured language once a script exceeds 100 lines or its control flow becomes complicated.
Use the heuristic to trigger a review of the script's maintenance and operational costs.

Mechanism-level triggers are more useful because each names a way shell fails, not a size:

- POSIX sh offers positional parameters and scalar shell variables.
  Shell-specific arrays tie the implementation to that shell, and an estate that needs a map of lists benefits from an explicit data model.
- Error handling that must be right: `set -e` is ignored in most of the places a script handles errors, because POSIX.1-2024 XCU 2.15 (`set`, option `-e`) says it "shall be ignored when executing the compound list following the `while`, `until`, `if`, or `elif` reserved word, a pipeline beginning with the `!` reserved word, or any command of an AND-OR list other than the last".
- Structured input: a pipeline of `curl`, `jq`, and `awk` that parses JSON or YAML has no schema and no typed failure.
- Concurrency beyond `&` and `wait`: bounded worker pools, cancellation, and timeouts.
- Hostile input: a script that processes untrusted names or text lives or dies by quoting (see [[Quoting-Across-Tool-Boundaries]]).
- Testability becomes a trigger when logic is entangled with process setup, redirections, and external effects.
  Extract the decision logic behind a narrow interface so it can be tested independently of the subprocess boundary.

The reverse triggers matter as much: stable glue that wires utilities together, a few dozen lines long, with an owner and a passing test, is the use case shell exists for.
Rank candidates by risk and traffic, not by taste, using [[Shell-Estate-Inventory-and-Risk-Ranking]].

### Choosing the target language by what it does at the process boundary

Compare these process-boundary behaviors when choosing the target.
The measured examples use Python 3.15.2, Go 1.27.4, and Rust 1.99.0 on macOS 27.3 (as of 2026-11).

- Python `subprocess`, Go `os/exec`, and Rust `std::process::Command` accept an executable and individual arguments without parsing them as a shell command line.
  Rust's Unix fork/exec path calls `execvp`, so an executable text file that produces `ENOEXEC` can still be handed to a shell (Rust 1.99.0 `unix.rs` and POSIX.1-2024 XSH `exec`).
- For a child killed by signal `N`, Python's `returncode` is `-N`, Go's `ProcessState.ExitCode()` returns -1, and Rust's `ExitStatus::code()` returns `None`.
  Get the signal from Go's Unix `syscall.WaitStatus.Signal()` or Rust's Unix `ExitStatusExt::signal()` (Go `os/exec_posix.go` and Rust `ExitStatusExt`).
- CPython and Rust normally ignore their own `SIGPIPE` (Python `signal` docs and Rust `reset_sigpipe`).
  With default Go handling, a broken-pipe write on fd 1 or 2 exits due to `SIGPIPE`, and the corresponding write to other descriptors returns `EPIPE` (Go `os/signal`, SIGPIPE).
- What it passes to children: see "Signal dispositions cross `execve`" below.
- What a start costs: see the table in "Numbers and limits".

Verify deployment against the oldest supported host or runner image, including architecture, dynamic libraries, interpreter and dependencies, and the location of external utilities the port still invokes.
If a short script runs for every file or target in a build, batching work into one invocation changes the startup budget more directly than changing the implementation language.
Keep the original CLI as the stable entry point and test the installed artifact from the same scheduler, service runner, or CI image that will launch it.

### The strangler shim, down to the system call

`execve(2)` replaces the process image and keeps the process ID, so the parent's `waitpid` observes the target's termination directly.
A wrapper that creates a child and calls `exit $?` normally gives the parent an ordinary exit code, with the ksh93 exceptions in the Portability table.
Shells compute that code themselves: `process_exit_status` in bash-5.3 `jobs.c` returns `128 + WTERMSIG (status)` for a signaled child, and `getstatus` in dash-0.5.12 `src/jobs.c` computes `retval = WTERMSIG(status)` and then does `retval += 128`.
In bash and dash, `exit $?` after a `SIGTERM` death exits 143, so a Python parent sees `returncode == 143` where the direct child would have given `-15`.
POSIX.1-2024 XCU 2.8.2 requires a value greater than 128 that identifies the signal in an implementation-defined manner, and the `wait` utility leaves the exact value unspecified.

The lab implements selection with a single `case` statement.
It reads `TOOL_IMPL` (default `new`), maps it to a program through `TOOL_LEGACY` or `TOOL_NEW`, and fails with status 64 and a message for any other value, because a silent fallback to the legacy path hides a misconfigured rollout.
`${VAR:?message}` makes an unset program path a hard error instead of an `exec` of an empty string.
Passing `"$@"` unchanged keeps the argument boundaries, which is the first thing a naive `$*` wrapper destroys.

Git 2.20 introduced the C implementation of `git rebase` and retained the scripted version behind `rebase.useBuiltin=false` as an escape hatch for regressions (`Documentation/config/rebase.txt` and the 2.20 release notes).
Git 2.22 removed the scripted implementation and introduced a similar switch for the C rewrite of `git stash`.
The `stash.useBuiltin` documentation asked users who needed the escape hatch beyond a one-off test to report the incompatibility as a bug (`Documentation/config/stash.txt` and the 2.22 release notes).

The lab's "the shim preserves empty and literal arguments" test checks an empty argument, a space-containing argument, a literal glob, and an option-like argument.
The target ordinarily receives its own command name as `argv[0]`, which matters for multicall binaries and usage messages.
`exec -a NAME` sets `argv[0]` for a native executable on shells that support the extension (see Portability).
On Linux, when the target is a shebang script, the kernel constructs the interpreter's argument vector and discards the original `argv[0]` (Linux `execve(2)`, Interpreter scripts).
Test the invocation form the caller actually uses and pass an explicit mode if the target must dispatch on the legacy name.
Working directory, process group, and descriptors still open without `FD_CLOEXEC` cross `execve`, while caught signal handlers reset (POSIX.1-2024 XSH `exec`).
If the shim records a route selection before `exec`, use a supervisor or the target to record completion and exit status.

### Signal dispositions cross `execve`

POSIX.1-2024 XSH `exec` preserves default and ignored dispositions, with a special case for ignored `SIGCHLD`, and resets caught signals to their defaults.
`trap '' PIPE` makes the shell ignore `SIGPIPE`, and that disposition survives `exec` until a launcher or target explicitly changes it.
POSIX.1-2024 XCU 2.15 (`trap`) says signals ignored on entry to a non-interactive shell cannot be trapped or reset there.

That matters in a half-migrated estate, where a new orchestrator launches the remaining shell scripts.
The kernel's `pipe(7)` page states the consequence: with no readers, `write(2)` raises `SIGPIPE`, and "if the calling process is ignoring this signal, then write(2) fails with the error EPIPE".
A legacy pipeline stage that used to die quietly of `SIGPIPE` when `head` closed the pipe instead gets `EPIPE`, and what happens next is whatever its error handling does (see [[SIGPIPE-and-EPIPE]]).
Python's `subprocess` defaults to `restore_signals=True` on POSIX, which resets the signals that Python ignored at startup to `SIG_DFL` before exec.
The `subprocess` documentation lists `SIGPIPE`, `SIGXFZ`, and `SIGXFSZ` where available.
Measured with the lab's `probe epipe` as the child (Python 3.15.2, macOS 27.3, 2026-11-28): `subprocess.run` and `os.popen` gave `sigpipe=default`, while `os.system`, `os.posix_spawn`, and `fork` plus `os.execv` gave `sigpipe=ignored`, and `subprocess.run(..., restore_signals=False)` also gave `ignored`.
CPython's `os.popen` delegates to `subprocess.Popen`, and `os.posix_spawn` can explicitly reset the disposition with `setsigdef=(signal.SIGPIPE,)` (CPython 3.15.2 `Lib/os.py` and Python `os` documentation).
Go's default Unix launcher gives a native child a default `SIGPIPE` disposition when the Go process starts with the default disposition and has installed no application override.
On macOS, `forkAndExecInChild` calls `syscall_runtime_AfterForkInChild`, which clears installed handlers through `clearSignalHandlers` (Go `syscall/exec_libc2.go`, `runtime/proc.go`, and `runtime/signal_unix.go`).
An explicit `signal.Ignore(syscall.SIGPIPE)` passes the ignored disposition through exec.
On Unix, Rust 1.99.0's `Command` normally resets `SIGPIPE` in both its fork/exec and `posix_spawn` paths.
The unstable `-Zon-broken-pipe` options explicitly select default, ignored, or inherited behavior in the Rust program and leave the disposition for children untouched (Rust Unstable Book and `library/std/src/sys/process/unix/unix.rs`).

### Differential testing: the parity harness

Run old and new on the same inputs to collect baseline behavior, then decide which observations are promises that callers need.
The lab's `parity.sh OLD NEW CASE...` runs `OLD CASE` and `NEW CASE` for every case, with stderr discarded, and compares stdout byte for byte and the exit status.
Each case yields exactly one line:

- `same LABEL` when both agree.
- `DIFF LABEL (stdout)` or `DIFF LABEL (status 0 -> 1)` when they differ and nobody accepted the difference.
- `expected-diff LABEL (...)` when they differ and `LABEL` is in the expected-diff file.
- `STALE LABEL` when `LABEL` is in the file but the two now agree.

The exit status is 0 only if there is no `DIFF` and no `STALE`, so CI fails both when the new program regresses and when someone fixes a divergence but forgets to shrink the list.
The lab's file lists exact case labels and reports an entry as stale when that case runs and agrees.
Because the fixture's final path component is its label, use unique labels and run every listed case.
The lab accepts any difference for a listed label.
In CI, record the exact accepted delta, such as a named field change or a specific decoded wait-status pair, with an owner, reason, and expiry.
Fail if a case disappears from the corpus, a known delta changes shape, or an expiry passes.

Design points that decide whether the harness is trustworthy:

- Inputs: seed it with production traces, because Hyrum's Law says the callers' real inputs are the contract; add boundary cases (empty, huge, names with spaces, newlines, leading dashes, invalid UTF-8) and add one case for every defect found later.
- Determinism: pin what the legacy script left to the environment, such as `LC_ALL=C` for sort order (the lab's legacy script sets it explicitly, and the C replacement sorts by byte value), the clock, random seeds, and `PATH`.
- Isolation: run each implementation against its own copy of the fixture directory so side effects of the first do not feed the second, and never point two implementations at production state; a mutating script needs a dry-run mode first (see [[Dry-Run-and-Apply]]).
- What to compare: stdout and exit status are the minimum; add stderr after normalizing the shell's own message prefix (`line 4:`), the file set the run leaves behind, and, for services, the sequence of external calls.
- Wait status and not just exit code: for any script a supervisor might signal, compare the decoded wait status as the lab's `probe status` does (`exited N` versus `signaled N`).
- Shadow mode in production: run the new implementation next to the legacy one on live traffic with the legacy result authoritative, log mismatches, and flip only after a zero-mismatch window.

Capture argument arrays and environment values with an encoding that preserves empty strings and arbitrary bytes.
Record working directory and file contents by reference to immutable fixtures and redact secrets before storing request metadata.
Keep raw output where callers parse it, and normalize a field only when the contract explicitly allows it to vary, such as an allocated temporary pathname.
Put cases for timeouts, partial output, write failure, and interrupted work in the same corpus as happy-path cases.

For tests derived from legacy behavior and for golden files, see [[Characterization-Tests-for-Legacy-Scripts]] and [[Golden-Output-Tests]].

### Translation hazards, each with its mechanism

A line-by-line port keeps the syntax and loses the semantics.
These are the places where semantics hide.

Word splitting and globbing (POSIX.1-2024 XCU 2.6.5 and 2.6.6).
Legacy scripts depend on the shell splitting an unquoted expansion on `IFS` and expanding `*` in the result.
The lab's `legacy-sizes.sh` iterates over `$(LC_ALL=C ls "$dir")`, so a file named `with space` becomes two words, `wc` fails on a name that does not exist, and the script prints ` with` and ` space` with an empty size and exits 0.
The replacement treats a name as one value, which is correct and also a visible change; the harness reports it as `DIFF spaced (stdout)`, and the team must decide to list it as an expected break or to emulate the bug.

Exit and wait status (XCU 2.8.2).
Covered above: a shell converts a signal death into a number, languages keep it as a structured value, and the number is `128+N` in most shells, `256+N` in ksh93, and `384+N` in yash.
Python's documentation says `returncode` with `shell=True` "reflects the exit status of the shell itself (e.g. /bin/sh), which may map signals to codes such as 128+N".
The same Python call gave different answers on this host depending on what the shell did with the command (single command `sh -c 'probe raise 15'`: -15 under bash 3.2.57 as `/bin/sh`, dash 0.5.13.5, bash 5.3.15, zsh 5.9.2, and ksh93u+; with a trailing `; true`: 0; with `; exit $?`: 143, except ksh93u+, which re-raised and gave -15), so never write a Python caller that compares `returncode` to `143` and `-15` as if they were one thing.

Errexit exemptions (XCU 2.15, `set -e`).
In shell, `f || true` suspends `set -e` for the entire body of `f`, so `f() { false; echo reached; }; f || echo handled` prints `reached` and never prints `handled`, because `f` returns the status of its last command, `echo`.
A port that raises on every failing call (`check=True` in Python, `?` in Rust, `if err != nil` in Go) behaves differently in both directions: it stops where the shell kept going, and it reports errors the shell used to swallow.
Write the list of every place the legacy script ignores a status (`|| true`, `if cmd`, `cmd || cleanup`, the left side of `&&`) and decide each one on purpose.

Pipelines and `SIGPIPE` (XCU 2.9.2).
POSIX connects pipeline stages with pipes and selects the last stage's status by default (XCU 2.9.2).
With `pipefail` enabled when the pipeline starts, it selects the rightmost nonzero stage status or 0 if all succeed, and a leading `!` then negates success.
ksh93u+m 1.0.10 uses sockets for native-mode pipelines in the measured configuration (as of 2026-11), so preserve observed behavior when an upstream writer depends on the precise error.
The Python `subprocess` documentation builds a pipeline with two `Popen` calls and closes `p1.stdout` in the parent after connecting the second stage.
`p1.stdout` is the parent's copy of the read end of the producer's output pipe.
If it stays open after the consumer exits, the producer still has a reader and can block when the pipe fills.
Drain stdout and stderr concurrently when both are piped and bound buffered output when the old pipeline streamed it.
Wait for every stage and record its decoded status before applying the legacy aggregation rule.
Include a case where a downstream stage exits successfully after reading a prefix and the upstream stage gets `SIGPIPE`.

The environment and `PATH` lookup.
A shell resolves a command through `PATH` and returns 127 for not found and 126 for found but not executable (XCU 2.8.2).
Keep launch failures separate from a child that successfully starts and returns a nonzero status.
Since Go 1.19, `exec.Command("tool")` and `exec.LookPath("tool")` reject a relative result from `PATH` with an error matching `exec.ErrDot`.
The Unix implementation interprets empty path entries as `.`, checks that the candidate is executable, and returns `ErrDot` if it would select a relative path (`os/exec/lp_unix.go`).
That covers both `PATH=:/usr/bin:/bin` and `PATH=.:/usr/bin:/bin` when the local executable would win.
Go's `ErrDot` message is "cannot run executable found relative to current directory", and the wrapping `exec.Error` identifies the requested command (`os/exec` package documentation).
Go resolves a bare command at `exec.Command` construction using the parent's `PATH`, so assigning `Cmd.Env` or `Cmd.Dir` afterwards does not redo the search (`os/exec/exec.go` and `os/exec/lp_unix.go`).
On POSIX, Python `subprocess` can use `cwd` and the `PATH` in a supplied `env` for executable lookup, while Go's `Cmd.Env` controls the environment the started program receives.
Rust's `Command::env` overlays an environment entry, and `env_clear` removes inheritance.
Use a trusted absolute executable path where compatibility or security depends on search order (Python `subprocess`, Go `os/exec`, and Rust `std::process::Command`).

Integers and locale.
Shell arithmetic follows the shell: `m=010; echo $((m + 1))` is 9 in bash and dash and 11 in zsh and ksh93, and `08` aborts bash and dash (measured in the shell matrix, 2026-10), so the base a port parses with is a decision, not a translation.
Collation, case folding, and `ls` order depend on the locale; pin `LC_ALL=C` in both implementations before comparing.

Cleanup and signals.
A `trap cleanup EXIT` in shell runs at exit, and for fatal signals a robust script re-raises (see [[Cleanup-Traps-and-Re-Raising-Signals]]).
When `SIGTERM` has its default disposition, the OS terminates CPython without unwinding `finally` or invoking `atexit`.
CPython 3.15.2's `signal_install_handlers` does not add a `SIGTERM` handler, and the `atexit` documentation excludes termination by an unhandled signal.
When cleanup is part of the contract, arrange to stop accepting work, release resources in normal control flow, restore the signal's default disposition, and re-raise it if the caller needs the original signal wait status.
Keep cleanup bounded and idempotent because it can be interrupted.
`SIGKILL` cannot run cleanup, so persistent state and locks need a recovery path for the next invocation (Linux `signal(7)`).

Cancellation also has a process-tree boundary.
Python `Popen` can start a session or set a process group on POSIX, and `subprocess.run(timeout=...)` kills and waits for its direct child on timeout.
Go's `CommandContext` defaults to calling `Process.Kill` on that command, while `WaitDelay` can bound the wait for I/O pipes that survive the child.
Rust's `Child` does not kill or reap its process on drop.
If the old command owned a whole pipeline, isolate that pipeline in an owned process group, signal the group with a bounded grace period, and reap each child the launcher started (Python `subprocess`, Go `os/exec`, Rust `std::process::Child`, and Linux `kill(2)`).

Descriptors.
Descriptors still open in the shell when it calls `execve` survive unless marked `FD_CLOEXEC` or explicitly redirected.
Python `subprocess` on POSIX defaults to `close_fds=True`, so use `pass_fds` for named exceptions beyond 0, 1, and 2.
A legacy script that relied on a lock held on an inherited descriptor, or on fd 3 passed by a supervisor, loses it silently in a naive port.
Go `Cmd.ExtraFiles` maps element `i` to child fd `3+i`.
Enumerate allowed descriptors and ensure temporary pipes and sensitive handles close before the next exec.

Quoting through a shell.
A port that builds a command string and runs it with `shell=True` or `sh -c` reintroduces every quoting hazard; the Python documentation puts the burden on the caller: "it is the application's responsibility to ensure that all whitespace and metacharacters are quoted appropriately to avoid shell injection vulnerabilities."

### The migration as a process

A defensible sequence, each step with an exit criterion:

1. Select and rank: use the inventory and risk ranking ([[Shell-Estate-Inventory-and-Risk-Ranking]]) and write the trigger that justifies each script (a measured incident rate, a feature it cannot get in shell, a security finding), not a preference.
2. Freeze the contract: write the interface sheet (arguments, environment variables read, files touched, stdout format, exit-code meanings, signals handled, cleanup behavior) and agree who consumes each part ([[Exit-Code-Contracts]]).
3. Characterize: record a corpus from production and fixtures, and run the legacy script to produce golden outputs; the corpus is the real specification.
4. Build the new program behind the shim with parity tests in CI; every `DIFF` is either fixed or entered in the expected-diff list with an owner and a reason.
5. Shadow, then canary: shadow on live traffic, then move a small, named set of callers to `TOOL_IMPL=new` with the kill switch ready, and widen on a schedule.
6. Make `new` the default, keep `legacy` selectable for one or two release cycles (Git's two releases), and log every legacy invocation with the caller.
7. Delete: remove the legacy script, the shim's legacy branch, and the parity list when the log has been empty for the agreed window.
   The Software Engineering at Google chapter on large-scale changes explains why this step needs an owner: "organic migrations are unlikely to fully succeed, in part because engineers tend to use existing code as examples when writing new code", and "nobody likes unfunded mandates", so the cost of migration must be carried by a team that has a stake in removing the old system.

Use the existing owner or caller ID to keep canary routing stable across retries and attach the implementation, version, and invocation ID to every rollout event.
Track eligible and exercised callers, legacy invocations, unexpected mismatches per compared invocation, failures, timeouts, and startup or end-to-end latency by implementation.
Set an observation window that includes scheduled jobs and failure paths, with a rollback threshold and owner agreed before each expansion.
An entry-point switch affects future invocations.
For a tool that writes shared state, keep outputs readable by both versions through the rollback window and keep just one authoritative writer per operation.
Reconcile in-flight work before routing it again, using durable operation IDs and idempotent retries when the caller can repeat a request.
Exercise rollback on the installed artifact and retain golden cases for the contract after the approved differences become part of the new baseline.
Finish after eligible callers have exercised the new path, the legacy counter stays at zero throughout the observation window, and the old implementation and selector are removed.

## Numbers and limits

| Quantity | Value | Source |
| --- | --- | --- |
| Rewrite prompt in Google's Shell Style Guide | more than 100 lines, or non-straightforward control flow | Google Shell Style Guide, "When to use Shell" (fetched 2026-11-28) |
| Exit status of a program that exits normally | value modulo 256 | POSIX.1-2024 XCU 2.8.2 |
| `$?` after a child dies of `SIGTERM` (15) | 143 in bash, zsh, dash, BusyBox ash, posh, and mksh, 271 in ksh93, 399 in yash | lab test "the shell reports a signal death as a number above 128 that depends on the shell", with per-family expectations from the measurements in Portability |
| `$?` after a child dies of `SIGPIPE` (13) | 141 in most measured shells, 269 in ksh93, 397 in yash | lab test "with SIGPIPE at its default the same write kills the child", with per-family expectations from the measurements in Portability |
| Wait status as seen by Python, Go, Rust | -15, -1 (`ExitCode()`) and `signal: terminated`, `code()` is `None` and `signal()` is `Some(15)` | measured 2026-11-28 with Python 3.15.2, Go 1.27.4, rustc 1.99.0 on macOS 27.3 |
| Wait status of a `child; exit $?` wrapper | `exited 143` in most measured shells, `signaled 15` in ksh93u+ 2012, `exited 15` in ksh93u+m 1.0.10 | lab test "a wrapper that ends with exit $? turns a signal death into an exit status", with the measurements in Portability |
| Wait status of an `exec` shim | `signaled 15` | lab test "a shim that execs the new program keeps the signal death visible to the caller" |
| Signals Python restores in a `subprocess` child | `SIGPIPE`, `SIGXFZ`, `SIGXFSZ` | subprocess docs, `restore_signals` |
| Process start, `/bin/sh -c :` | 6.2 ms | measured 2026-11-28: 200 runs each through `timeout 20`, Apple M3 Pro, macOS 27.3, mean wall time per run |
| Process start, `dash -c :` | 5.4 ms | same measurement, dash 0.5.13.5 |
| Process start, `bash -c :` (5.3) | 8.9 ms | same measurement |
| Process start, empty C `main` | 4.9 ms | same measurement; this is the floor including `timeout` and fork/exec |
| Process start, empty Go `main` | 5.8 ms | same measurement, Go 1.27.4 |
| Process start, `python3 -c pass` | 18.9 ms | same measurement, Python 3.15.2 |
| Process start, `python3 -I -S -c pass` | 16.9 ms | same measurement |
| macOS `wc -c` output width | 8 columns for the fixture's one-digit count, 9 bytes including its newline | macOS 27.3 (as of 2026-11), lab test "wc byte-count padding differs across utility implementations" |
| Git escape hatch lifetime for `rebase.useBuiltin` | introduced in 2.20, scripted `git rebase` retired in 2.22 | Git 2.20.0 and 2.22.0 release notes |
| Lab size | 21 tests, 7 files | this lab |

The startup rows include the `timeout` wrapper's own fork and exec.
A second run on the same host on 2026-11-29, 200 calls each from a Perl `system` loop without `timeout`, gave 4.8 ms for `/bin/sh`, 5.0 ms for dash, 7.2 ms for bash, 3.2 ms for an empty C `main`, 27.0 ms for `python3 -c pass`, and 18.0 ms for `python3 -I -S -c pass`.
For `python3 -c pass` against dash, the observed gaps were 13.5 ms and 22.0 ms on this host (as of 2026-11).
The measurements used different launch methods and conditions, so they cannot isolate the cause of the difference.
Measure the real call rate before the choice, because a long-lived service pays this once.

## Portability

Shell behavior that decides whether a shim or wrapper is faithful (as of 2026-11).
"run" denotes a measurement on macOS on 2026-11-28 or 2026-11-29.
"container" denotes individual commands run with the lab's `probe`, `shim.sh`, and `shim-wait.sh` in Debian 13 or Alpine 3.22 on 2026-11-29.

| Shell | `$?` after child killed by `SIGTERM` | Wait status of `child; exit $?` | Evidence |
| --- | --- | --- | --- |
| POSIX sh | greater than 128, signal identity implementation-defined | not asserted | POSIX.1-2024 XCU 2.8.2 |
| macOS bash 3.2.57 (`/bin/sh`, POSIX mode) | 143 | `exited 143` | run |
| bash 5.3.15 | 143 | `exited 143` | run, lab; Debian and Alpine bash agree (container) |
| zsh 5.9.2, native | 143 | `exited 143` | run; zsh 5.9 in Debian and Alpine agrees (container) |
| zsh as `--emulate sh` | 143 | `exited 143` | container (zsh 5.9, Debian 13) |
| dash 0.5.13.5 (Homebrew) | 143 (141 for `SIGPIPE`) | `exited 143` | run |
| dash 0.5.12 (Debian 13) | 143 | `exited 143` | container; source `getstatus` |
| ksh93u+ 2012 (`/bin/ksh`) | 271 (269 for `SIGPIPE`) | `signaled 15` (it re-raises on `exit` above 255) | run |
| ksh93u+m 1.0.10 (Debian 13) | 271 (269 for `SIGPIPE`) | `exited 15` (consistent with the operand 271 masked to 8 bits) | container |
| mksh R59 | 143 | `exited 143` | container (Debian R59c and Alpine) |
| yash | 399 (397 for `SIGPIPE`) | `exited 143` (399 modulo 256) | container (Alpine) |
| posh 0.14.1 | 143 | `exited 143` | container (Debian 13) |
| BusyBox 1.37.0 ash | 143 | `exited 143` | container (Alpine `sh` and Debian `busybox sh`) |

Every implementation in the table gave `reached` then `done` for `set -e; f() { false; echo reached; }; f || true; echo done`.
The lab's "errexit is ignored for a whole function called on the left of ||" test asserts that output.
Every measured implementation passed an ignored `SIGPIPE` to children as required by POSIX.1-2024 XSH `exec`.
The lab's "an ignored SIGPIPE is inherited, so the child sees EPIPE instead of dying" test asserts `sigpipe=ignored`, `write=EPIPE`, and `rc=0`.
`exec -a` acceptance was observed in bash 5.3, mksh R59c, zsh 5.9, and ksh93u+m 1.0.10, with yash 2.58.1 supported and dash and posh rejecting it in the shell matrix.
The lab's "exec -a changes argv zero only on shells that implement the option" test also covers bash 3.2 and BusyBox ash, whose primary sources implement the option, and exercises native zsh and its sh emulation.
posh 0.14.1 inherits `IFS` from the environment, aborts an empty `"$@"` under `set -u`, and has no `alias` (shell matrix, 2026-10).
For a wrapper that uses `set -u` and must run on posh, pass `${1+"$@"}`.

Utilities used by legacy scripts and the lab:

| Utility | GNU coreutils | macOS | BusyBox | uutils |
| --- | --- | --- | --- | --- |
| `wc -c < file` (one three-byte input, no file operand) | `3` followed by newline (`gwc` 9.12 on the host and Debian 13 `wc`) | 7 spaces, `3`, then newline (macOS 27.3) | `3` followed by newline (BusyBox 1.37.0 in Alpine 3.22 and Debian 13, measured 2026-11-29) | `3` followed by newline (uutils 0.13.0, `compute_number_width` and `print_stats`) |

The lab's "wc byte-count padding differs across utility implementations" test checks the count, padding, and final newline for macOS `wc` and GNU `wc` when installed, and calls the BusyBox applet directly when present.
The uutils `test_wc_fixture` case `stdin_only_bytes` also asserts unpadded single-count output.
The legacy fixture strips count padding with `tr -d ' '` before formatting the line.
POSIX `ls` applies locale collation to names, so the fixture sets `LC_ALL=C` and the C replacement sorts the fixed names by byte value.

Language runtimes as migration targets:

| Behavior | Python 3.15.2 | Go 1.27.4 | Rust 1.99.0 |
| --- | --- | --- | --- |
| Child killed by signal `N` | `returncode == -N` | `ExitCode() == -1`, Unix `WaitStatus.Signal()` returns `N` | `code()` is `None`, `signal()` is `Some(N)` |
| Own `SIGPIPE` | ignored by the interpreter | fatal on fd 1 and 2, `EPIPE` elsewhere | ignored by the runtime |
| `SIGPIPE` in native children | default via `subprocess` and `os.popen` with default settings, ignored via `os.system`, `os.posix_spawn`, and `os.execv` with Python's ignored disposition | default with no custom signal handling and default disposition on entry (Go source) | reset to default unless changed with `-Zon-broken-pipe` (Rust source) |
| Executable and argument list | direct (`shell=False`) | direct | direct, with libc's `ENOEXEC` fallback on the Unix `execvp` path |
| Cleanup on unhandled `SIGTERM` | no `finally` or `atexit` (CPython source and `atexit` docs) | process terminates without running application `defer` cleanup (Go `os/signal` docs) | default process termination without unwinding Rust guards (Linux `signal(7)`) |

## Worked example

The [lab](../labs/23-migrating-shell-to-real-languages/) builds a small, realistic migration: a legacy shell script, its C replacement, a strangler shim, a naive wrapper, and a parity harness.
The C observer `probe.c` decodes child termination (`probe status CMD...`), raises a signal on itself (`probe raise N`), shows argument boundaries (`probe argv`), and reports the inherited `SIGPIPE` disposition before writing to a pipe with no reader (`probe epipe`).
The legacy script, verbatim from the lab:

```sh
#!/bin/sh
# legacy-sizes.sh DIR: print "SIZE NAME" for each visible entry of DIR in C-locale order.
# A fixture shaped like real glue code: it parses `ls`, relies on word splitting,
# strips `wc` padding with `tr`, and never looks at an exit status.
dir=$1
# shellcheck disable=SC2045 # the fixture iterates over ls output on purpose: that is the legacy bug
for f in $(LC_ALL=C ls "$dir"); do
  # shellcheck disable=SC2312 # ignoring the status of wc is the other legacy bug the fixture keeps
  size=$(wc -c <"$dir/$f" | tr -d ' ')
  echo "$size $f"
done
```

The shim and the naive wrapper, verbatim:

```sh
#!/bin/sh
# shim.sh ARG...: the strangler entry point that callers keep invoking.
# TOOL_IMPL selects the implementation (default new); TOOL_LEGACY and TOOL_NEW name the programs.
# It replaces itself with the chosen program, so the caller sees that program's own wait status.
case ${TOOL_IMPL:-new} in
  legacy) exec "${TOOL_LEGACY:?shim: TOOL_LEGACY is not set}" "$@" ;;
  new) exec "${TOOL_NEW:?shim: TOOL_NEW is not set}" "$@" ;;
  *)
    printf 'shim: unknown TOOL_IMPL %s\n' "$TOOL_IMPL" >&2
    exit 64
    ;;
esac
```

```sh
#!/bin/sh
# shim-wait.sh ARG...: the naive wrapper, kept as the counter-example to shim.sh.
# It runs the new program as a child and then exits with `$?`, so a signal death becomes an exit code.
"${TOOL_NEW:?shim-wait: TOOL_NEW is not set}" "$@"
exit $?
```

The harness, verbatim from the lab:

```sh
#!/bin/sh
# parity.sh [-e EXPECTED] OLD NEW CASE...: differential test of two implementations.
# For each CASE (a directory) it runs "OLD CASE" and "NEW CASE" and compares stdout and exit status.
# Output, one line per case:
#   same LABEL                 both implementations agree
#   DIFF LABEL (stdout|status) they disagree and nobody accepted the difference
#   expected-diff LABEL (...)  they disagree and LABEL is listed in the EXPECTED file
#   STALE LABEL                LABEL is listed in EXPECTED but the implementations now agree
# LABEL is the last path component of CASE. Exit status: 0 if every difference is accepted and no
# accepted difference went stale, 1 otherwise, 2 on a usage error.
usage() {
  echo 'usage: parity.sh [-e EXPECTED] OLD NEW CASE...' >&2
  exit 2
}
expected=
while getopts e: opt; do
  case $opt in
    e) expected=$OPTARG ;;
    *) usage ;;
  esac
done
shift $((OPTIND - 1))
[ "$#" -ge 3 ] || usage
old=$1
new=$2
shift 2
work=$(mktemp -d "${TMPDIR:-/tmp}/parity.XXXXXX") || exit 2
trap 'rm -rf "$work"' EXIT
failed=0
for case_dir in "$@"; do
  label=${case_dir##*/}
  "$old" "$case_dir" >"$work/old.out" 2>/dev/null
  old_rc=$?
  "$new" "$case_dir" >"$work/new.out" 2>/dev/null
  new_rc=$?
  what=
  cmp -s "$work/old.out" "$work/new.out" || what=stdout
  [ "$old_rc" -eq "$new_rc" ] || what="${what:+$what, }status $old_rc -> $new_rc"
  listed=0
  if [ -n "$expected" ] && grep -qxF -- "$label" "$expected"; then
    listed=1
  fi
  if [ -z "$what" ] && [ "$listed" -eq 0 ]; then
    echo "same $label"
  elif [ -z "$what" ]; then
    echo "STALE $label"
    failed=1
  elif [ "$listed" -eq 1 ]; then
    echo "expected-diff $label ($what)"
  else
    echo "DIFF $label ($what)"
    failed=1
  fi
done
exit "$failed"
```

The harness runs three fixture cases.
`plain` has `alpha` with 3 bytes, an empty `beta`, and a hidden file.
`spaced` has one file named `with space` with 5 bytes.
`missing` names a directory that does not exist.
The transcript includes stdout and a separate `exit` line for the observed status, captured on macOS 27.3 under `/bin/sh` on 2026-11-28.

```
$ ./parity.sh ./legacy-sizes.sh ./sizes plain spaced missing
same plain
DIFF spaced (stdout)
DIFF missing (status 0 -> 1)
exit 1
$ ./parity.sh -e expected ./legacy-sizes.sh ./sizes plain spaced missing
same plain
expected-diff spaced (stdout)
expected-diff missing (status 0 -> 1)
exit 0
```

The `missing` row is the second kind of finding: the legacy script prints an error to stderr and exits 0 because a `for` loop over an empty list succeeds, while the replacement exits 1.
Whether callers rely on exit 0 is exactly what the shadow phase measures.

For the second harness invocation, `expected` contains `spaced` and `missing` on separate lines.
The next transcript assumes `TOOL_LEGACY=./legacy-sizes.sh` and `TOOL_NEW=./sizes` are exported.
The C observer reports the same decoded termination a supervisor sees, and the outer shell prints `rc=...` for the `SIGPIPE` probes.

```
$ TOOL_IMPL=new ./shim.sh spaced 2>/dev/null
5 with space
$ TOOL_IMPL=legacy ./shim.sh spaced 2>/dev/null
 with
 space
$ TOOL_IMPL=bogus ./shim.sh plain
shim: unknown TOOL_IMPL bogus
exit 64
$ TOOL_IMPL=new TOOL_NEW=./probe ./probe status /bin/sh ./shim.sh raise 15 2>/dev/null
signaled 15
$ TOOL_NEW=./probe ./probe status /bin/sh ./shim-wait.sh raise 15 2>/dev/null
exited 143
$ { ./probe epipe; printf 'rc=%s\n' "$?"; } 2>/dev/null
sigpipe=default
rc=141
$ (trap '' PIPE; ./probe epipe; printf 'rc=%s\n' "$?")
sigpipe=ignored
write=EPIPE
rc=0
```

The lab passed 21 of 21 Bats tests with `LAB_SHELL=/bin/sh` (macOS bash 3.2.57 in POSIX mode, as of 2026-11).
It checks the outputs and statuses above, plus argument preservation, `exec -a` behavior, byte-count padding, both errexit cases, and the full set of five parity cases.
The other shell rows cite separate observations of the individual commands.

## Pitfalls

> [!warning] The wrapper that ends with `exit $?`
> Trigger: a compatibility wrapper runs the new program as a child and then exits with its status, as in `new-tool "$@"; exit $?`.
> Symptom: a supervisor, a CI runner, or a Python parent that used to see `WIFSIGNALED` (`returncode == -15`) now sees an ordinary exit code 143, and a program that really returns 143 is indistinguishable from a killed one; in ksh93u+ 2012 the wrapper instead re-raises the signal and in ksh93u+m 1.0.10 it exits 15, so the same wrapper behaves differently by shell (lab, shell matrix).
> Fix: end the wrapper with `exec new-tool "$@"` so the target takes over the process, and test it by decoding the wait status with an observer like `probe status` instead of reading `$?`.
> Source: POSIX.1-2024 XCU 2.8.2; bash-5.3 `jobs.c`, `process_exit_status`; dash-0.5.12 `jobs.c`, `getstatus`.

> [!warning] A launcher that leaks an ignored `SIGPIPE`
> Trigger: the new Python orchestrator starts legacy shell scripts with `os.system`, `os.posix_spawn`, or `fork` plus `os.execv`, while Python has set `SIGPIPE` to `SIG_IGN`.
> Symptom: `produce | head -1` inside a legacy script no longer kills `produce` quietly: it gets `EPIPE` ("Broken pipe" write errors, a loop that keeps running, or a changed exit status), only in production where the orchestrator is the parent; the script's own `trap` cannot undo it (POSIX.1-2024 XCU 2.15, `trap`).
> Fix: launch children with `subprocess` (default `restore_signals=True`) or call `signal.signal(signal.SIGPIPE, signal.SIG_DFL)` before spawning; add a parity case that reports the child's `SIGPIPE` disposition, as `probe epipe` does.
> Source: Python subprocess and signal docs; measured with Python 3.15.2 (above); POSIX.1-2024 XSH `exec`; pipe(7).

> [!warning] Porting the bug, or fixing it without telling anyone
> Trigger: the rewrite either reproduces accidents (word splitting, swallowed errors, `wc` padding) or silently corrects them.
> Symptom: the first costs the migration its benefit; the second breaks the callers that depended on the accident, which Hyrum's Law predicts, and the break surfaces as an incident weeks later.
> Fix: decide per difference, in a reviewed expected-diff list with an owner and a reason, announce each intended break, and let the harness fail on stale entries so the list shrinks.
> Source: hyrumslaw.com; martinfowler.com StranglerFigApplication.

> [!warning] `shell=True` brings the old quoting problem back
> Trigger: the port builds a command string with an f-string and runs it through a shell to keep the original pipeline.
> Symptom: filenames with spaces, quotes, or `$(...)` change behavior or run commands, and `returncode` reports the shell's status ("which may map signals to codes such as 128+N"), not the program's.
> Fix: pass an argument list and use explicit `Popen` objects for pipelines, closing the parent's duplicate of the producer pipe's read end with `p1.stdout.close()`.
> When shell syntax is necessary, keep the script text constant and pass values as positional arguments.
> Source: Python subprocess docs, "Security Considerations" and "Replacing shell pipeline".

> [!warning] Lost errexit exemptions
> Trigger: a script that relied on `set -e` is ported with `check=True` (or equivalent) on every call.
> Symptom: the port stops at failures the shell tolerated (`cmd || true`, `if cmd`, the left side of `&&`), or, in the other direction, a `set -e` script that kept going inside a function called from `f || handle` now stops; predict-the-output question 2 below is the minimal case.
> Fix: list every status-ignoring construct in the legacy script, assign a deliberate behavior to each, and cover each with a parity case.
> Source: POSIX.1-2024 XCU 2.15, `set -e`; lab tests on `f || true`.

> [!warning] Cleanup that depended on `trap`
> Trigger: a shell script cleans up a lock file or temporary directory in `trap ... EXIT TERM`; the port relies on `finally` or `atexit`.
> Symptom: a default `SIGTERM` kills a Python process before `finally` or `atexit` runs, so resources can remain on disk.
> Fix: arrange for a `SIGTERM` handler to request shutdown, do the cleanup in normal control flow, and re-raise with the default disposition if the supervisor expects a signal death.
> Exercise that path with a real signal sent to a running process.
> CPython's signal initialization and `atexit` docs describe the default, and [[Cleanup-Traps-and-Re-Raising-Signals]] covers the cleanup pattern.

> [!warning] Search-path behavior that changed with the language
> Trigger: a bare command resolves to a relative path because deployment places a relative, empty, or `.` entry in `PATH`.
> Symptom: the shell runs the selected program and Go returns an error matching `exec.ErrDot` (Go 1.19 onward).
> Fix: fix the `PATH`, or resolve the path explicitly and pass it as an absolute path; do not turn `GODEBUG=execerrdot=0` into a permanent setting.
> Source: Go 1.19 release notes; `os/exec/exec.go` (`ErrDot`).
> The Go team's "Command PATH security in Go" post explains why the toolchain began resolving the host compiler to a trusted absolute path before running `cgo` in a package directory.

> [!warning] The migration nobody finishes
> Trigger: the shim and the legacy script ship, but nobody owns removal.
> Symptom: two implementations drift apart, a bug fix lands in one, and the kill switch protects nobody because the legacy path has no tests; the Software Engineering at Google chapter observes that "organic migrations are unlikely to fully succeed".
> Fix: assign an owner and a date, publish the burn-down, delete on schedule; Git's own two-release lifetime for `rebase.useBuiltin` is a usable default.
> Source: Software Engineering at Google, ch. 22; Git 2.20.0 and 2.22.0 release notes.

## Security and robustness

- The shim is a trust boundary: if `TOOL_IMPL`, `TOOL_LEGACY`, or `TOOL_NEW` come from the caller's environment, anyone who controls the environment can select the older, less safe implementation or point the shim at any program.
  In privileged or multi-tenant contexts read the selection from a root-owned file, validate it against a fixed set of values (the lab's unknown-value branch exits 64 for that reason), and scrub the environment at the boundary.
- A kill switch is a downgrade path: it re-enables code with known defects, so log every use with the caller and expire it.
- Do not reintroduce injection through the port: pass arguments as lists, add `--` before operands that may begin with `-`, avoid `shell=True` and `sh -c`, and treat the shell's contract of "word splitting happens to be safe here" as gone once the code moves.
- The harness executes both implementations: run it in a sandbox against copies of fixtures, never against production state, and make mutating scripts support a no-op mode first.
  Running two mutating implementations against the same live system doubles the side effects.
- Arguments can be visible in the process list and children receive inheritable environment entries by default.
  Keep secrets out of both the recorded parity corpus and the shim's routing logs, and give the child an allowlisted environment for privileged invocations.
- Resource behavior changes: a shell pipeline streams, while a naive port that reads all of `stdout` into memory (`capture_output=True`) can exhaust memory on input the legacy script handled in constant space.
- Failure must stay loud: map every "not found", "cannot execute", and signal death to a distinct error, and log the decoded wait status rather than a bare number.

## The principal's view

The decision is not "shell or Python"; it is "which scripts justify a migration, what contract do we keep, and who finishes it".

- Default to leaving stable, small, owned glue alone, and migrate on a measured trigger: a class of incidents, a feature shell cannot express safely, a security finding, or a script whose maintainers have left.
  The migration adds artifact packaging, dependency and runtime updates, and the startup cost of the chosen deployment.
- Choose the target by the deployment constraint and the team's ability to maintain it.
  Test a Go or Rust binary's linkage on the oldest supported host and a Python package against the exact interpreter and dependency set deployed there.
  Pick the language the owning team already operates and can be on call for ([[Ownership-and-On-Call-for-Scripts]]).
- Budget for the contract, not the code: the new program is usually the smaller half of the work, and the harness, the corpus, the shim, the telemetry, and the deletion are the rest.
- Decide the bug-compatibility policy once, in writing: default to "same observable behavior except the entries in the expected-diff list", with each entry owned and dated.
- Fund the migration as a centrally owned change when the estate is large, with codemods or generated pull requests where callers must change and with shard-by-owner rollout, because organic migrations stall (see [[Playbook-Execute-a-1000-Repo-Breaking-API-Migration]]).
- Use a different tool when a different tool fits: a `jq` or `awk` one-liner for a data transform, a task runner or `make` for orchestration, a build system for builds, and a purchased tool when the script reimplements a product ([[Build-versus-Buy-for-Tooling]]).
- Make standards do the preventive work so fewer scripts reach the threshold: lint, style, and a golden path that sends new automation straight to the supported language ([[Org-Shell-Standards-and-Lint-Rollout]], [[Golden-Paths-for-Automation]]).

## Interview questions

> [!question] L5: Why must a compatibility shim `exec` the new program instead of running it and exiting with its status?
>
> > [!success]- Answer
> > `execve` replaces the process image and keeps the process ID, so the caller's `waitpid` sees the new program's own termination.
> > A child-then-`exit $?` wrapper is a separate process that the shell turns into an exit code (`128 + WTERMSIG` in bash and dash), so a signal death becomes a plain `exited 143`.
> > The caller can then no longer tell a killed program from one that returned 143, and ksh93 even re-raises the signal in some versions, so the wrapper is not portable either.
> >
> > Follow-up: What else does `exec` preserve that a wrapper loses, and what does it not preserve?

> [!question] L5: What do these commands print, and why?
>
> ```sh
> set -e
> f() { false; echo reached; }
> f || echo handled
> echo done
> ```
>
> > [!success]- Answer
> > It prints `reached` and then `done`, and never prints `handled`.
> > POSIX says `-e` is ignored for any command of an AND-OR list other than the last, and that covers the whole body of `f`, so `false` does not exit the shell.
> > `f` then returns the status of its last command, `echo`, which is 0, so the right side of `||` does not run.
> > A port that raises on the failing `false` stops where the shell continued.
> >
> > Follow-up: What changes if the call is the plain statement `f`?

> [!question] L5: Why is the Python `subprocess.run(["tool"])` result's `returncode` `-15` when the old shell wrapper's caller saw 143?
>
> > [!success]- Answer
> > The kernel reports a `wait` status that distinguishes "exited with code" from "killed by signal 15".
> > Python keeps that distinction and encodes the signal as a negative number.
> > A shell has only integers, so it reports 128 plus the signal number for the child it waited for (143), and the standard requires only a value greater than 128.
> > ksh93 reports 256 plus the number and yash 384 plus the number.
> >
> > Follow-up: What does Go's `ExitCode()` return for the same child, and how do you get the signal?

> [!question] L6: Why does this shim split arguments with spaces and report a killed job as exit 143?
>
> ```sh
> #!/bin/sh
> # bin/deploy: temporary shim during the Python migration
> python3 /opt/deploy/main.py $*
> exit $?
> ```
>
> > [!success]- Answer
> > There are two bugs.
> > `$*` is unquoted, so every argument is re-split on `IFS` and globbed; use `"$@"` to keep the original argument boundaries.
> > The child-then-`exit $?` pattern turns a signal death into 143 and a wait status into an exit code; use `exec python3 /opt/deploy/main.py "$@"`.
> > Also resolve the interpreter explicitly or from a pinned path, add a `TOOL_IMPL`-style kill switch with a loud failure for unknown values, and log which implementation ran.
> >
> > Follow-up: With `exec`, how would you still log the call, given the shim no longer runs afterwards?

> [!question] L6: What would you compare in a parity harness for a 600-line deploy script, and how would you record intended differences?
>
> > [!success]- Answer
> > Record a corpus of real invocations and environments from production and add boundary cases, then run old and new against separate copies of the fixtures with pinned locale, clock, and `PATH`.
> > Compare stdout, the decoded wait status (exit versus signal), the files left behind, and the sequence of external calls; compare stderr after normalizing the shell's own prefixes.
> > Keep intended differences in a reviewed expected-diff file with an owner and a reason, and fail the run on any unlisted difference and on any listed difference that disappeared, so the list is a ratchet.
> > Then run in shadow mode on live traffic with the legacy result authoritative and flip after a zero-mismatch window.
> >
> > Follow-up: How do you test a script whose effect is to mutate a remote system?

> [!question] L6: Why did `producer | head -1` start reporting broken pipes and sometimes run for minutes after the orchestrator moved to Python?
>
> > [!success]- Answer
> > CPython sets `SIGPIPE` to `SIG_IGN`, and ignored signals survive `execve`.
> > CPython's `subprocess` and `os.popen` restore the default in their default configuration.
> > `os.system`, `os.posix_spawn` without `setsigdef`, and `fork` plus `os.execv` carry through the ignored disposition.
> > A shell cannot `trap` it back, and POSIX says signals ignored on entry to a non-interactive shell cannot be trapped or reset.
> > The producer now gets `EPIPE` from `write` instead of dying, and whatever its error handling does with `EPIPE` happens.
> > Fix the launcher: use `subprocess` or set `SIGPIPE` to `SIG_DFL` before spawning.
> >
> > Follow-up: How would a parity test catch this before production?

> [!question] L6: Why can a Go port fail with "cannot run executable found relative to current directory" when the shell version works, and how would you fix it?
>
> > [!success]- Answer
> > One cause is an empty or `.` entry in `PATH` that makes the shell resolve the command against the current directory.
> > Since Go 1.19, `exec.Command` and `exec.LookPath` refuse results found relative to the current directory and return an error that matches `exec.ErrDot`.
> > It is a deliberate security change, so fix the `PATH` or resolve and pass an absolute path, and do not set `GODEBUG=execerrdot=0` as a permanent workaround.
> >
> > Follow-up: What attack does the new behavior prevent?

> [!question] L7+: How would you run an 18-month migration of 400 shell scripts across 60 teams, measure it, and know when to stop?
>
> > [!success]- Answer
> > Rank the estate by risk and traffic first and migrate only scripts with a written trigger, because a rewrite has a cost and a regression risk of its own.
> > Provide the shared parts once: a shim template with a kill switch and usage log, a parity harness and corpus recorder, a target-language library for the process boundary (argument, signal, and exit-status handling), and a golden path for new automation so the estate stops growing.
> > Run it as a centrally owned program with named owners per script and shard rollout by owner, since unfunded mandates and organic migrations stall.
> > Publish weekly callers-still-on-legacy, shadow mismatch rate, expected-diff count, and incidents per implementation.
> > Stop on a date per script: delete the legacy code when the legacy usage log has been empty for the agreed window, and drop from scope any script whose cost exceeds its risk.
> >
> > Follow-up: Which scripts do you deliberately leave in shell, and what do you do to make them safe to leave?

> [!question] L7+: When is the right answer "do not migrate"?
>
> > [!success]- Answer
> > When the script is short, stable, owned, and mostly calls other utilities, which is the use Google's guide accepts, and the incident history shows no class of failure a rewrite would remove.
> > When the benefit is only taste and the contract is undocumented, because the characterization cost and the regression risk exceed the gain.
> > When nobody will own the deletion, because a half-finished migration doubles the maintenance surface.
> > In those cases invest in lint, tests, a style guide, and ownership instead, and revisit on a trigger.
> >
> > Follow-up: What measurement would change your answer?

> [!question] L7+: How would you secure a privileged deployment shim that reads `TOOL_IMPL` from the caller's environment and `exec`s whatever `TOOL_NEW` names?
>
> > [!success]- Answer
> > Anyone who controls the environment chooses the implementation and the executable, which is a code-execution and downgrade path.
> > Read the selection from a root-owned configuration file, validate the value against a closed set (unknown value exits non-zero), pin the target to an absolute path with trusted ownership, and scrub the environment before `exec`.
> > Log every use of the legacy path with the caller and expire the kill switch on a date.
> >
> > Follow-up: How do you keep an emergency rollback fast without leaving the downgrade path open?

## Related

Prerequisites: [[Golden-Paths-for-Automation]]

Next: [[Ownership-and-On-Call-for-Scripts]]

See also: [[Playbook-Execute-a-1000-Repo-Breaking-API-Migration]], [[Shell-Estate-Inventory-and-Risk-Ranking]], [[Characterization-Tests-for-Legacy-Scripts]], [[Golden-Output-Tests]], [[Exit-Status-and-Wait-Status]], [[SIGPIPE-and-EPIPE]], [[Exit-Code-Contracts]], [[Cleanup-Traps-and-Re-Raising-Signals]], [[Dry-Run-and-Apply]], [[Quoting-Across-Tool-Boundaries]], [[Org-Shell-Standards-and-Lint-Rollout]], [[Build-versus-Buy-for-Tooling]]

## Further reading

- POSIX.1-2024 XCU 2.8.2 Exit Status for Commands (https://pubs.opengroup.org/onlinepubs/9799919799/utilities/V3_chap02.html): the "greater than 128" rule and the permission for statuses above 255.
- POSIX.1-2024 XCU 2.12, 2.9.2, and 2.15 (`set`, `trap`) (same page): inherited signal actions, pipeline status and `pipefail`, the errexit exemptions, and the rule that signals ignored on entry cannot be trapped.
- POSIX.1-2024 `wait` utility (https://pubs.opengroup.org/onlinepubs/9799919799/utilities/wait.html): signal exit status is unspecified, with the `kill -l $?` idiom to recover it.
- POSIX.1-2024 XSH `exec` (https://pubs.opengroup.org/onlinepubs/9799919799/functions/exec.html): ignored signals stay ignored across `exec`, the basis of the `SIGPIPE` leak.
- Linux `execve(2)`, `wait(2)`, `signal(7)`, `pipe(7)` (https://man7.org/linux/man-pages/): disposition inheritance, `WIFSIGNALED`, the signal table, and `EPIPE`.
- Python `subprocess` and `signal` documentation (https://docs.python.org/3/library/subprocess.html, https://docs.python.org/3/library/signal.html): `returncode`, `restore_signals`, `shell=True` security, shell pipeline replacement, default `SIGPIPE` handling.
- Go `os/signal` documentation and `os/exec` source (https://raw.githubusercontent.com/golang/go/master/src/os/signal/doc.go, https://raw.githubusercontent.com/golang/go/master/src/os/exec/exec.go): `SIGPIPE` rules, `ErrDot`, and `Env` semantics; Go 1.19 release notes (https://go.dev/doc/go1.19) for the `PATH` change.
- Rust standard library, `library/std/src/sys/pal/unix/mod.rs` and `library/std/src/sys/process/unix/unix.rs` (https://github.com/rust-lang/rust): where the runtime ignores `SIGPIPE` and where `Command` resets it for children.
- Google Shell Style Guide (https://google.github.io/styleguide/shellguide.html): the best-known written threshold for leaving shell.
- Martin Fowler, Strangler Fig Application (https://martinfowler.com/bliki/StranglerFigApplication.html): the incremental replacement pattern this note applies to scripts.
- Hyrum's Law (https://www.hyrumslaw.com/): why every observable behavior is part of the contract.
- Software Engineering at Google, chapter 22, Large-Scale Changes (https://abseil.io/resources/swe-book/html/ch22.html): why migrations need a central owner and tooling.
- Git 2.20.0 and 2.22.0 release notes and `rebase.useBuiltin` and `stash.useBuiltin` configuration text (https://github.com/git/git/tree/v2.22.0/Documentation): a real, documented shell-to-C migration with an escape hatch and a removal promise.
- bash-5.3 `jobs.c` (`process_exit_status`) and dash-0.5.12 `src/jobs.c` (`getstatus`): how shells turn a signaled child into a number.
- The Go team's [Command PATH security in Go](https://go.dev/blog/path-security) traces the toolchain change to compiler lookup in untrusted directories.
- The [Rust Unstable Book](https://doc.rust-lang.org/unstable-book/compiler-flags/on-broken-pipe.html) specifies parent and child `SIGPIPE` behavior for each `-Zon-broken-pipe` setting.
- The [uutils 0.13.0 implementation](https://raw.githubusercontent.com/uutils/coreutils/0.13.0/src/uu/wc/src/wc.rs) computes the width of a single stdin count and emits its line.
