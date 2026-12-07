---
type: concept
track: [sde, distinguished, ai-eng]
level:
status: solid
last_reviewed:
sources:
  - "https://pubs.opengroup.org/onlinepubs/9799919799/utilities/sh.html"
  - "https://pubs.opengroup.org/onlinepubs/9799919799/utilities/V3_chap02.html"
  - "https://pubs.opengroup.org/onlinepubs/9799919799/utilities/test.html"
  - "https://pubs.opengroup.org/onlinepubs/9799919799/functions/setsid.html"
  - "https://pubs.opengroup.org/onlinepubs/9799919799/functions/isatty.html"
  - "https://pubs.opengroup.org/onlinepubs/9799919799/functions/kill.html"
  - "https://pubs.opengroup.org/onlinepubs/9799919799/basedefs/limits.h.html"
  - "https://man7.org/linux/man-pages/man2/execve.2.html"
  - "https://man7.org/linux/man-pages/man7/pipe.7.html"
  - "https://man7.org/linux/man-pages/man7/pty.7.html"
  - "https://man7.org/linux/man-pages/man1/bash.1.html"
  - "https://ftpmirror.gnu.org/gnu/bash/bash-5.3.tar.gz"
  - "https://git.kernel.org/pub/scm/utils/dash/dash.git/plain/src/main.c"
  - "https://git.kernel.org/pub/scm/utils/dash/dash.git/plain/src/eval.c"
  - "https://raw.githubusercontent.com/mirror/busybox/master/shell/ash.c"
  - "https://raw.githubusercontent.com/torvalds/linux/master/fs/exec.c"
  - "https://raw.githubusercontent.com/torvalds/linux/master/include/uapi/linux/binfmts.h"
  - "https://raw.githubusercontent.com/libuv/libuv/v1.x/src/unix/process.c"
  - "https://code.claude.com/docs/en/tools-reference"
  - "https://code.claude.com/docs/en/settings"
  - "https://platform.claude.com/docs/en/agents-and-tools/tool-use/bash-tool"
  - "https://raw.githubusercontent.com/openai/codex/main/codex-rs/core/src/exec.rs"
  - "https://raw.githubusercontent.com/openai/codex/main/codex-rs/core/src/spawn.rs"
  - "https://raw.githubusercontent.com/openai/codex/main/codex-rs/core/src/shell.rs"
  - "https://raw.githubusercontent.com/openai/codex/main/codex-rs/core/src/shell_snapshot.rs"
  - "https://raw.githubusercontent.com/openai/codex/main/codex-rs/core/src/unified_exec/mod.rs"
  - "https://raw.githubusercontent.com/openai/codex/main/codex-rs/utils/pty/src/process_group.rs"
  - "https://raw.githubusercontent.com/openai/codex/main/codex-rs/utils/pty/src/lib.rs"
  - "https://raw.githubusercontent.com/google-gemini/gemini-cli/main/packages/core/src/services/shellExecutionService.ts"
  - "https://raw.githubusercontent.com/torvalds/linux/master/include/uapi/linux/limits.h"
  - "https://raw.githubusercontent.com/torvalds/linux/master/drivers/tty/n_tty.c"
  - "https://raw.githubusercontent.com/apple-oss-distributions/xnu/main/bsd/kern/kern_sig.c"
---

# How Agents Execute Shell

> [!summary] Claim
> A coding agent's shell tool is a small process supervisor: it forks a shell with `-c STRING` in its own session, wires stdin to `/dev/null` and stdout plus stderr to one pipe or a pty, and then turns exit status, a deadline, and a size cap into a text result, so every surprise comes from process, descriptor, and shell-startup semantics rather than from the model.

Part of [Shell and AI Agents](README.md) in [Shell and Unix Engineering](../README.md).

## TL;DR

- Mechanism: the harness runs `fork`, `setsid`, `dup2`, `execve` of `SHELL -c COMMAND_STRING` with stdin on `/dev/null`, stdout and stderr on one descriptor, then waits for exit or a deadline and reports the wait status.
- Rule: own the whole process group (`kill(-pgid, SIGKILL)` on timeout) and decide "done" by the shell's exit, not by pipe EOF, because any background child that inherited the pipe keeps EOF away.
- Trap: nothing persists between calls (`cd`, `export`), and anything that reads stdin, leaves a quote open, or forks a pipe holder can hang or corrupt a harness that frames results with a sentinel line or with EOF.
- Portability: whether the last command of `-c` replaces the shell (bash 5.1 and later, zsh, ksh93, BusyBox ash) or is forked (bash 3.2, mksh, posh), which startup files a non-interactive shell reads, and how a signal death appears in `$?` (137, 265, or 393) all differ by shell.
- When not to: do not route internal tool calls through a shell string at all; use argv-level `execve` or `posix_spawn` when the command is not model-authored, and use a pty only when the program needs a terminal.

## Mental model

```mermaid
flowchart LR
  M["Model<br/>tool call with a command string"] --> H["Harness<br/>policy, env, deadline, caps"]
  H -->|"fork, setsid, dup2, execve"| S["SHELL -c STRING<br/>new session, pgid = pid"]
  S -->|"fork and exec, or exec in place"| C["commands and background children"]
  S -->|"stdout and stderr"| P["one pipe, or a pty"]
  C -->|"inherited descriptors"| P
  P -->|"read until EOF or shell exit"| H
  S -.->|"wait status"| H
  H -.->|"deadline: kill(-pgid, SIGKILL)"| S
  H -->|"truncate, add exit code"| R["Tool result text"]
  R --> M
```

The model emits one string, and the harness is the only party that knows about processes.
The harness forks a child that becomes a session leader (so the child's pid is also its process group id), points its stdin at `/dev/null` and its stdout and stderr at a single pipe, and executes the shell with `-c STRING`.
The shell then forks and executes the commands in the string, or replaces itself with the last one, and every descendant inherits the same pipe, which is why the harness reading side sees one interleaved stream and why a single leaked descendant can keep it from ever seeing EOF.
Two things come back: the stream, which the harness truncates, and the wait status of the shell, which the harness turns into an exit code; the dashed arrows are the harness's only control channel, a deadline that kills the whole group.

## How it works

### 1. The contract is a string handed to a shell

POSIX defines `sh -c` as reading commands from the `command_string` operand, setting special parameter `0` from the next operand and the positional parameters from the rest, and reading nothing from stdin (POSIX.1-2024 XCU `sh`, OPTIONS, `-c`).
The `command_string` is interpreted "as if the string were the argument to the system() function" (POSIX.1-2024 XCU `sh`, OPERANDS).
That one sentence is the whole contract: the harness gets full shell grammar (pipes, redirections, expansions, background lists) for free, and inherits every quoting hazard of `system()`.
Harnesses therefore keep the command as a single string in the tool schema and build the argv themselves.
Codex does this in `Shell::derive_exec_args`, which returns `[shell_path, "-lc" or "-c", command]` for zsh, bash, and sh, and `-Command` or `/c` for PowerShell and cmd (`codex-rs/core/src/shell.rs`, `derive_exec_args`).
The `-l` form is the login-shell variant: dash reads `/etc/profile` and `$HOME/.profile` for a login shell before it evaluates the string (dash `src/main.c`, `read_profile` calls), which is how a harness picks up `PATH` edits made in profile files.

The classic mistake sits in the operand rule.
`sh -c 'echo "$1"' a b` prints `b`, not `a`, because `a` becomes `$0`; the lab asserts this in every shell (see the worked example).

### 2. Spawning: session, descriptors, environment, cwd

The sequence a careful harness runs, with the Codex implementation as the reference (`codex-rs/core/src/spawn.rs`, `spawn_child_async`):

1. Build the command from `program` and `args`, set `current_dir`, call `env_clear()` and then install an explicit environment, so the child sees exactly the variables the harness chose (`spawn.rs`, `env_clear`, `envs`).
2. In the forked child before `execve` (`pre_exec`): call `setsid()`; on Linux call `prctl(PR_SET_PDEATHSIG, SIGTERM)` and then compare `getppid()` with the pid captured before the fork, raising `SIGTERM` itself if the parent is already gone, which closes the race between fork and prctl; on macOS close descriptors the child inherited by accident (`spawn.rs`, `pre_exec`; `codex-rs/utils/pty/src/process_group.rs`, `set_parent_death_signal`, `detach_from_tty`).
3. Set stdin to `Stdio::null()`, stdout and stderr to pipes.
4. `kill_on_drop(true)`, so a dropped handle kills the child.

Each step has a reason that costs an incident when skipped.

- **`setsid` rather than `setpgid`.** `setsid()` makes the caller session leader and process group leader of a new group, and the new group id equals the caller's pid; it fails with `EPERM` if the caller is already a group leader (POSIX.1-2024 XSH `setsid`).
  The harness can then signal `-pid` and be sure it addresses exactly this call's descendants.
  Codex falls back to `setpgid(0, 0)` when `setsid` returns `EPERM` (`process_group.rs`, `detach_from_tty`).
  A new session also drops the controlling terminal, so the child cannot be hit by the harness's terminal `SIGINT` or `SIGHUP`, and a program that opens `/dev/tty` fails instead of prompting a human who is not there.
  Gemini CLI on the non-pty path gets the same effect with Node's `detached: true`, and carries a comment that Bun does not call `setsid()` for detached children, which leaves them in the parent's session without a controlling terminal and delivers `SIGHUP` immediately, so it disables `detached` under Bun (`packages/core/src/services/shellExecutionService.ts`, `childProcessFallback`, the `cpSpawn` call).
- **stdin on `/dev/null`.** The Codex source says why in a comment: a descriptor on stdin "may hang forever waiting for input", and ripgrep has a heuristic where it tries to read stdin when it looks like a pipe (`spawn.rs`, comment above `cmd.stdin(Stdio::null())`).
  With `/dev/null` a reader sees EOF at once.
  The lab's `cat; echo done` test fails by timing out if stdin is anything that never reports EOF.
- **One pipe for both streams.** Duplicating one pipe write end onto fds 1 and 2 makes both writers share one open file description, so bytes arrive in the order the kernel accepted the writes; two separate pipes would lose the ordering, and an error message could appear after the output it explains.
  The Anthropic bash-tool reference states the same design for its persistent session: "The session interleaves stderr with stdout, so error messages land where they occurred".
- **Explicit environment.** The child inherits whatever the harness passes; Codex drops variables matching `is_non_inheritable_env_var` and sets `CODEX_SANDBOX_NETWORK_DISABLED_ENV_VAR` to `1` when network is off (`spawn.rs`).
  Gemini CLI sanitizes the environment, sets `PAGER` and `GIT_PAGER` to `cat` unless the user configured a pager, and then forces `GIT_TERMINAL_PROMPT=0`, `GIT_ASKPASS` and `SSH_ASKPASS` empty, `GH_PROMPT_DISABLED=1`, `GCM_INTERACTIVE=never`, and an empty `DISPLAY` and `DBUS_SESSION_BUS_ADDRESS`, each a way to stop an interactive prompt from blocking a call that has no human (`shellExecutionService.ts`, `prepareExecution`, `baseEnv`).
- **Parent death.** Without `PR_SET_PDEATHSIG` a child outlives a crashed harness.
  It is Linux only: the Codex comment says "This relies on prctl(2), so it only works on Linux", and the macOS branch only closes descriptors.
  On macOS a killed harness leaves orphans unless a supervisor reaps the group.

`execve` itself can fail, and the failure must not be confused with the command's own exit status.
The child cannot print to the harness after `execve` failed, so the standard trick is a close-on-exec pipe: if `execve` succeeds the pipe closes with no data, and if it fails the child writes `errno` and exits.
The lab harness does this and reports `exec_error=`; the matching test asks for a missing shell and gets `No such file or directory` and exit 127, never a silent success.

### 3. The shell side: what `-c` does inside the shell

**Parsing and execution.**
dash evaluates the string with `evalstring(minusc, sflag ? 0 : EV_EXIT)` (dash `src/main.c`), and `evalstring` clears `EV_EXIT` for every command except the last one parsed (`src/eval.c`, `evalstring`, `parser_eof()`).
bash sets `startup_state = 2`, then calls `run_one_command (command_execution_string)` under `ONESHOT`, and exits with `last_command_exit_value` (bash-5.3 `shell.c`, `main`; `run_one_command` calls `parse_and_execute` with `SEVAL_NOHIST|SEVAL_RESETLINE`).
BusyBox ash calls `evalstring(minusc, EV_EXIT)` and carries the comment `// dash: evalstring(minusc, sflag ? 0 : EV_EXIT);` (busybox `shell/ash.c`).

**Exec in place.**
`EV_EXIT` on a simple command means "this is the last thing the shell will do, so do not fork".
dash's `evalcommand` forks only `if (!(flags & EV_EXIT) || have_traps())` and otherwise calls `shellexec` directly (dash `src/eval.c`, `evalcommand`); BusyBox ash has the same test with `may_have_traps` in place of `have_traps()` (busybox `shell/ash.c`, `evalcommand`).
bash's `should_suppress_fork` is stricter and is the clearest statement of the conditions: `startup_state == 2` (a `-c` string), `parse_and_execute_level == 1`, the whole string consumed, no alias being expanded, job control inactive, and `should_optimize_fork`, which requires a simple command with no redirections, no `EXIT`, `ERR`, or `RETURN` trap, no trapped signal, not timed, and not negated (bash-5.3 `builtins/evalstring.c`, `should_suppress_fork`, `should_optimize_fork`).
`optimize_connection_fork` extends the idea to the right operand of `;`, `&&`, and `||`, which is why bash 5.1 and later also replaces itself for `cmd1; cmd2`, while bash 3.2 (the macOS `/bin/bash`) always forks (measured in the lab on `/bin/bash` 3.2.57 and bash 5.3.15; the 5.1 boundary is from the shell matrix and from the bash-5.1-alpha entry in bash's `CHANGES`: "Bash attempts to optimize the number of times it forks when executing commands in subshells and from `bash -c`").
The observable difference is the process tree: with exec in place the harness's child pid is the command, so `kill(pid)` hits the real work, and `$$` inside the string names a process that is later replaced; with a fork the shell stays as a parent and the command is a grandchild of the harness.
The lab detects it with no `/proc`: the string prints its own `$$`, then runs `/bin/sh -c 'echo $PPID'` as the last command; equal numbers mean the last command was forked, different numbers mean it replaced the shell.
Any `EXIT` trap disables the optimization in every shell checked (the lab asserts this for bash, zsh, dash, BusyBox, mksh, posh, and ksh93), and POSIX requires the trap to run when the shell exits (POSIX.1-2024 XCU 2.15, `trap`: "The EXIT condition shall occur when the shell terminates normally"), which is exactly why a shell cannot exec away its own process while a trap is pending.

**Startup files.**
A harness believes it starts a clean shell, and the shell may read configuration anyway:

- POSIX: `ENV` is expanded "when and only when an interactive shell is invoked" (POSIX.1-2024 XCU `sh`, ENVIRONMENT VARIABLES).
  A `-c` shell is non-interactive unless `-i` is given or stdin and stderr are terminals and the shell reads stdin (XCU `sh`, OPTIONS).
- bash: a non-interactive bash reads the file named by `BASH_ENV`, as if `if [ -n "$BASH_ENV" ]; then . "$BASH_ENV"; fi` were run, without a `PATH` search (bash(1), INVOCATION).
  Invoked as `sh`, or in POSIX mode, it does not: `run_startup_files` calls `execute_env_file` only when `posixly_correct == 0 && act_like_sh == 0` (bash-5.3 `shell.c`).
  The lab measured this: bash 5.3.15 and 3.2.57 as `bash` source the file, `/bin/sh` (bash 3.2.57 in POSIX mode) does not, and no tested shell reads `ENV` for `-c`.
- bash, special case: when bash is non-interactive, not a login shell, run with `-c`, not named `sh`, at `SHLVL` below 2, and stdin "connected to a network connection", it reads `~/.bashrc` (bash(1), INVOCATION, the `rshd` and `sshd` paragraph).
  The code is `if ((run_by_ssh || isnetconn (fileno (stdin))) && shell_level < 2) { ... execute_bashrc_file (); }` in `run_startup_files` (bash-5.3 `shell.c`), and `isnetconn` is a `getpeername` probe that answers yes for any connected socket (bash-5.3 `lib/sh/netconn.c`).
  The `SSH_SOURCE_BASHRC` compile option, which controls the `run_by_ssh` environment test, is commented out in `config-top.h`, but the `isnetconn` test is unconditional in 5.3.
  A Node `child_process` with `stdio: 'pipe'` gives the child a socketpair, not a pipe (libuv `src/unix/process.c`: `UV_CREATE_PIPE` calls `uv_socketpair(SOCK_STREAM, ...)`), so such a harness makes `bash -c` source `~/.bashrc`.
  The lab reproduces it with `-U` and asserts it in the `bash` family only.
- zsh: `.zshenv` is read for every invocation, including `-c`, from `$ZDOTDIR` when set.
  The lab measured that native zsh reads it and `zsh --emulate sh` does not.
- Login (`-l`): dash and bash read the profile files; a harness that wants the user's `PATH` pays for it with every call (Codex exposes `use_login_shell` for this).

**Shell snapshots.**
Reading `~/.zshrc` for every call is slow and unsafe, so the two big harnesses precompute it.
Claude Code documents that it "starts a non-interactive shell, sources `~/.zshrc` for Zsh or `~/.bashrc` for Bash, and applies the aliases, functions, and shell options it captures to Bash commands" (Claude Code tools reference, Bash tool behavior).
Codex builds a snapshot file under a `shell_snapshots` directory with a 10 second timeout, validates it, and falls back when capture fails (`codex-rs/core/src/shell_snapshot.rs`, `SNAPSHOT_TIMEOUT`, `SNAPSHOT_DIR`, `validate_snapshot`).
The design is a cache of the interactive environment: the per-call shell stays cheap and non-interactive, and aliases and functions still exist.

### 4. Descriptors: pipe, pty, or socketpair

What the child's stdout is decides what programs do.

| Choice | stdin | stdout and stderr | Who uses it |
|---|---|---|---|
| Pipes | `/dev/null` | one pipe | Codex `RedirectForShellTool`; Gemini CLI fallback (`stdio: ['ignore', 'pipe', 'pipe']`) |
| Socketpair | a socket | sockets | Node `child_process` with `stdio: 'pipe'` (libuv `uv_socketpair`) |
| Pty | the tty | the tty (merged) | Codex unified exec; Gemini CLI with `@lydell/node-pty` |

A pipe says "not a terminal" to `isatty` (POSIX.1-2024 XSH `isatty`; `test -t` is the shell form, XCU `test`), so well-behaved programs turn off color, progress bars, and pagers.
A pty says "terminal", and then the line discipline applies: output post-processing turns each `\n` into `\r\n` (the lab asserts `printf 'a\nb\n'` is 4 bytes on a pipe and 6 bytes on a pty), input echo is on, and a pager waits for a keypress.
Gemini CLI answers by setting `PAGER=cat` and `GIT_PAGER=cat` (unless a pager is configured) and `TERM=xterm-256color` in the environment it builds for both the pty and the pipe path (`shellExecutionService.ts`, `prepareExecution`, `baseEnv`).
The pty master reports the end of the child by read returning 0 or failing with `EIO` once every slave descriptor is closed; the lab harness treats both as EOF (on Linux the `EIO` form comes from `n_tty_wait_for_input`, which returns `-EIO` once `TTY_OTHER_CLOSED` is set, in `drivers/tty/n_tty.c`).

A pipe has bounded capacity: 16 pages, 65,536 bytes on Linux with 4 KiB pages (pipe(7), "Pipe capacity"), and the writer blocks when it is full.
The harness must therefore keep reading even after it has stopped keeping output, or a chatty child stalls and the deadline fires.
The lab proves it: a producer writes 200,000 bytes, three times the pipe capacity, with the harness keeping only 1,000, and the call completes with `timeout=no`.

EOF is the second trap.
A reader sees end of file only when every write end is closed, and a background child inherited a write end when the shell forked it.
`/bin/sleep 4 & echo started` finishes in milliseconds, but `-w eof` returns after 4,009 ms in the lab capture below, because `sleep` still holds the pipe.
POSIX permits this: an asynchronous list runs in a subshell and "the shell shall not wait for the subshell to terminate before exiting" (POSIX.1-2024 XCU 2.9.3.1), so the shell exits while its child lives on with the same descriptors.
Codex documents the same hazard in the source: if grandchildren "inherited its stdout/stderr file descriptors those pipes may stay open after we `kill` the direct child on timeout", which would "block on `read()` indefinitely, effectively hanging the whole agent", so it bounds the drain with `IO_DRAIN_TIMEOUT_MS = 2_000` (`codex-rs/core/src/exec.rs`).

### 5. Persistence: three designs

State (`cd`, `export`, shell variables, functions) lives in a shell process.
Harnesses pick one of three ways to give the model the feeling of one terminal.

**Fresh process per call, with explicit carry-over.**
Each call is a new `SHELL -c`; the harness copies the pieces it wants to keep.
Claude Code states it plainly: "The Bash tool runs each command in a separate process", the working directory carries over only "from a foreground command that exits 0" that ends inside the project or an added directory, otherwise it resets and appends `Shell cwd was reset to <dir>` to the result, and "Environment variables don't persist" unless `CLAUDE_ENV_FILE` names a script it sources (Claude Code tools reference, Bash tool behavior).
The lab shows the base fact: call one runs `cd "$1" && export AGENT_X=1 && probe cwd-env` and sees both; call two, a new process, sees its original directory and `AGENT_X=unset`.
Advantages: a hung call is killed without losing a session, calls are independent, and the cost is one fork and exec of the shell, plus snapshot sourcing.

**One long-lived shell with a sentinel.**
The Anthropic bash-tool reference describes a persistent session: "Start one long-lived bash process and run every command inside it", and because "a pipe to a live process never reports end-of-file", the session prints a unique sentinel line after each command; the sample sets `start_new_session=True` ("own process group: a timeout can kill every child"), and the text warns that "A command that never completes, such as one that waits for input, blocks the session forever because its sentinel line never arrives" and that the right response is to stop the shell and everything it started, then restart the session.
The lab replays the protocol by feeding a script on stdin (`-i`) and asserts state persists across lines.
The lab shows three ways a sentinel can be lost.

- If `cat` reads the queued `printf` line before the shell does, the harness prints the line as command output and no sentinel runs.
  In the matrix, dash and BusyBox ash read ahead on the pipe, so `cat` receives EOF and the shell prints `__DONE__ 0` itself.
  POSIX.1-2024 XCU `sh` requires the input file pointer to be directly after the command when it starts.
- An unbalanced quote makes the sentinel part of the string; the shell then reports a syntax error at EOF, exits nonzero, and never prints it (bash 2, dash 2, zsh 1, ksh93 3 in the local runs).
- `exit` inside a command ends the session.

**A pty session with explicit input.**
Codex's unified exec gives the model a session id, a pty, a `yield_time` that returns whatever output exists, and a `write_stdin` call to send keys (`codex-rs/core/src/unified_exec/mod.rs`: `MIN_YIELD_TIME_MS = 250`, `MAX_YIELD_TIME_MS = 30_000`, `MIN_EMPTY_YIELD_TIME_MS = 5_000`, `MAX_UNIFIED_EXEC_PROCESSES = 64`).
It is the right shape for REPLs, interactive installers, and `ssh`, and the wrong shape for anything that must be killed cleanly, because there is no per-call process to wait for.

### 6. Deadlines, signals, and wait status

A deadline needs three decisions.

- **What to kill.** The leader alone is wrong.
  The lab starts `( /bin/sleep 2; echo survived >"$FLAG" ) & wait`, times out at 1 s, and checks 3 s later: with group kill the flag file never appears; with leader-only kill the orphan writes it at about 2 s.
  Codex calls `kill_child_process_group` and then `start_kill` on timeout, and on cancellation sends `SIGTERM` to the group, gives `CANCELLATION_TERMINATION_GRACE_PERIOD` of 50 ms, then `SIGKILL`s whatever remains (`exec.rs`).
- **Which signal.** `SIGKILL` cannot be caught, so a `trap` cleanup never runs (POSIX.1-2024 XCU 2.15 `trap` notes the `EXIT` condition "may occur" on abnormal termination by a signal "(other than SIGKILL)").
  A staged `SIGTERM`, short grace, `SIGKILL` is the polite shape and costs one timer.
- **What to report.** The harness reads a wait status, not a shell variable: `WIFEXITED`/`WEXITSTATUS` or `WIFSIGNALED`/`WTERMSIG` (see [[Exit-Status-and-Wait-Status]]).
  Codex synthesizes `128 + 64` for a timeout (`EXIT_CODE_SIGNAL_BASE + TIMEOUT_CODE`) and also defines `EXEC_TIMEOUT_EXIT_CODE` of 124, commented as the conventional `timeout` exit code.
  Collapsing "killed by timeout" into a plain exit number loses the difference between a program that returned 137 and one that was killed.

Inside the shell a signal death is just a number: the shell assigns "an exit status greater than 128" and "shell implementations are permitted to assign an exit status greater than 255" (POSIX.1-2024 XCU 2.8.2).
In the lab a child killed with `kill -9` leaves `$?` at 137 in bash, zsh (native and `--emulate sh`), dash, BusyBox ash, posh, and mksh, at 265 (256 + 9) in ksh93, and at 393 (384 + 9) in yash.
If the shell itself is the one killed, the harness sees `WIFSIGNALED` with signal 9 and no exit code at all, and the lab asserts that too.
A non-interactive bash also writes a notice about the death of a child to stderr (the lab capture shows `Killed: 9` with the pid in the stream under bash 5.3.15), so a harness that merges stderr sees extra text unless the command wraps the child in `{ ...; } 2>/dev/null`.

POSIX fixes the two lookup failures: 127 when the command is not found and 126 when it is found but not executable (POSIX.1-2024 XCU 2.8.2); the lab asserts both in every shell.

### 7. Output: capture, cap, and truncation

The harness reads in fixed chunks (Codex `READ_CHUNK_SIZE` 8,192 bytes), appends to a buffer up to a cap, and keeps draining past the cap.
Where the cap sits is a product decision, and the numbers in the next section differ by two orders of magnitude between tools.
Two details matter for correctness more than size.
First, Claude Code classifies results: exit 1 from `grep`, `rg`, `egrep`, `fgrep`, `find`, `diff`, `test`, `[`, `git diff`, and `git grep` is a "valid result" and the output is returned in full up to the inline limit, while any other nonzero exit is a failure and the output is cut to a head-and-tail excerpt (Claude Code tools reference, Output limits); an agent that wraps commands in `|| true` therefore changes how much of the output it receives.
Second, Claude Code streams output to a file as the command runs and kills a command whose output passes 5 GB, which makes the harness's memory independent of the child's volume.
Gemini CLI additionally sniffs the first 4,096 bytes for binary content and stops streaming text (`shellExecutionService.ts`, `MAX_SNIFF_SIZE`).

### 8. Argument size: the one place the string can fail before the shell starts

`-c STRING` is one `argv` element, so the kernel's limits apply to the model's command.
Linux caps one string at `MAX_ARG_STRLEN`, 32 pages (131,072 bytes with 4 KiB pages), and caps the total of `argv` plus `envp` at one quarter of the stack limit, with a ceiling of three quarters of `_STK_LIM` and a floor of the kernel's `ARG_MAX`, 131,072 bytes whatever the page size (the source comment calls it "32 pages"), so the floor does not scale with the page size the way `MAX_ARG_STRLEN` does (execve(2); `include/uapi/linux/binfmts.h`; `include/uapi/linux/limits.h`; `fs/exec.c`, `bprm_stack_limits`).
macOS has a single total of `ARG_MAX` = 1,048,576 bytes, measured with `getconf ARG_MAX` and `sysctl kern.argmax` on macOS 27.3.
The lab sends a 200,000-byte command string, or on Linux 1,000 bytes more than `MAX_ARG_STRLEN` (32 times the `getconf PAGESIZE` value) when that is larger: on Linux `execve` fails with `E2BIG` ("Argument list too long") and the shell never starts, on macOS the 200,000 bytes run; the same 200,000 bytes in a script file run everywhere.
Large commands, such as a model that pastes a file with a here-document, belong in a file or on stdin, not in `-c`.

## Numbers and limits

| Quantity | Value | Source |
|---|---|---|
| `_POSIX_ARG_MAX` minimum | 4,096 bytes | POSIX.1-2024 `limits.h` |
| `_POSIX_PIPE_BUF` minimum | 512 bytes | POSIX.1-2024 `limits.h` |
| macOS `ARG_MAX` | 1,048,576 bytes | `getconf ARG_MAX` and `sysctl kern.argmax`, macOS 27.3, measured here (as of 2026-11) |
| Linux per-string limit `MAX_ARG_STRLEN` | 131,072 bytes (32 pages of 4 KiB; `PAGE_SIZE * 32` scales with the page size, so 2 MiB on 64 KiB pages, derived) | `binfmts.h`, `execve(2)` (as of 2026-11) |
| Linux total `argv` plus `envp` | min(3/4 of `_STK_LIM`, stack limit / 4), at least `ARG_MAX` = 131,072 bytes; 2 MiB for an 8 MiB stack | `execve(2)`, `fs/exec.c` `bprm_stack_limits` (2 MiB is derived, not measured) |
| Linux pipe capacity | 65,536 bytes (16 pages) | pipe(7) |
| macOS pipe buffer | grows from 16 KiB to 64 KiB | measured in the shell matrix, 2026-10 |
| Local 200,000-byte write, cap 1,000 | `bytes=200000`, `kept=1000`, no timeout | lab, bash 5.3.15, macOS 27.3 arm64 |
| `/bin/sleep 4 &` with `-w eof` | `elapsed_ms=4009` | lab capture below |
| `/bin/sleep 4 &` with `-w exit` | `elapsed_ms=61` | lab capture below |
| Same command, deadline 2 s | `timeout=yes`, `exit=0`, `elapsed_ms=2001` | lab capture below |
| Deadline 1 s, group kill | `signal=9`, `elapsed_ms=1001` | lab capture below |
| `printf 'a\nb\n'` on a pipe versus a pty | 4 bytes versus 6 bytes | lab capture below |
| Codex default exec timeout | 10,000 ms | `exec.rs`, `DEFAULT_EXEC_COMMAND_TIMEOUT_MS`, main branch fetched 2026-11-28 |
| Codex I/O drain timeout | 2,000 ms | `exec.rs`, `IO_DRAIN_TIMEOUT_MS` |
| Codex retained output cap | 1 MiB | `pty/src/lib.rs`, `DEFAULT_OUTPUT_BYTES_CAP`, `exec.rs` `EXEC_OUTPUT_MAX_BYTES` |
| Codex cancellation grace | 50 ms | `exec.rs` |
| Codex unified exec | yield 250 ms to 30,000 ms, 64 processes, 300,000 ms background timeout | `unified_exec/mod.rs` |
| Claude Code foreground timeout | 2 min default, 10 min ceiling (`BASH_DEFAULT_TIMEOUT_MS`, `BASH_MAX_TIMEOUT_MS`) | Claude Code tools reference (as of 2026-11) |
| Claude Code inline output | about 30,000 characters for a valid result, about 10,000 for a failure | same |
| Claude Code read-back window | 30,000 characters default, 150,000 ceiling (`BASH_MAX_OUTPUT_LENGTH`); `bashOutputMaxChars` up to 128,000 from v2.1.261 | same |
| Claude Code kill threshold | output above 5 GB kills the command | same |
| Claude Code background limit | 30 min default, 2 hours ceiling for unattended sessions (v2.1.285 and later) | same |
| Gemini CLI child buffer | 16 MiB (`MAX_CHILD_PROCESS_BUFFER_SIZE`) | `shellExecutionService.ts` main branch fetched 2026-11-28 |

Tool limits change between releases, so treat the harness rows as a snapshot of the documentation and source named in the last column.

## Portability

The rows below combine what the lab asserts per family with facts the shell matrix measured and the cited sources state.
"Lab, here" means the assertion ran on macOS 27.3 with that shell; "matrix" means the shell matrix measured it in 2026-10; an "arm" cell is asserted by the lab but not run on this machine.

| Shell | `$?` after a killed child | Last command of `-c` | Startup file read by `-c` |
|---|---|---|---|
| POSIX `sh` | greater than 128, implementation-defined (XCU 2.8.2) | unspecified | `ENV` only when interactive (XCU `sh`) |
| macOS bash 3.2.57 as `bash` | 137 (lab, here) | forked (lab, here) | `BASH_ENV` read (lab, here); `~/.bashrc` when stdin is a socket (lab, here) |
| macOS `/bin/sh` (bash 3.2.57, POSIX mode) | 137 (lab, here) | forked (lab, here) | none: `BASH_ENV` and the socket case both ignored (lab, here) |
| current bash 5.3.15 | 137 (lab, here) | replaced (lab, here; source `should_suppress_fork`) | `BASH_ENV` read; `~/.bashrc` when stdin is a socket (lab, here) |
| zsh 5.9 native | 137 (lab, here) | replaced (lab, here) | `.zshenv` from `ZDOTDIR` read (lab, here) |
| zsh `--emulate sh` | 137 (lab, here) | replaced (lab, here) | `.zshenv` not read (lab, here) |
| dash | 137 (lab, here, 0.5.13.5) | replaced (lab, here, 0.5.13.5; `evalstring(minusc, sflag ? 0 : EV_EXIT)` and the `evalcommand` test read the same in the 0.5.12 and 0.5.13 sources) | none (lab, here) |
| ksh93 | 265 (lab, here, 93u+ 2012; u+m from the matrix) | replaced (lab, here) | none (lab, here) |
| mksh | 137 (matrix) | forked (matrix) | arm only: not run here |
| yash | 393 (matrix) | replaced (matrix) | arm only: not run here |
| posh | 137 (matrix) | forked (matrix) | arm only: not run here |
| BusyBox ash | 137 (matrix) | replaced (matrix; `ash.c` `evalstring(minusc, EV_EXIT)`) | arm only: not run here |

An `EXIT` trap forces a fork in every shell the lab ran here (bash, zsh, dash, ksh93) and is asserted for BusyBox ash, mksh, and posh (`may_have_traps` in `ash.c`); the yash arm only requires that the trap output appear.
Utilities: the lab uses `head -c`, `tr` with an octal `\000` operand, `env -u`, `sed '1,/re/d'`, and `/bin/sleep`; they ran against the macOS (BSD) versions here, and the Linux, BusyBox, and uutils runs belong to the matrix.
The mksh, yash, posh, and BusyBox cells marked "arm" assert POSIX behavior; if the matrix disagrees, the matrix is right and the arm needs correcting.

## Worked example

Run it from the [lab](../labs/22-how-agents-execute-shell/) directory.
`harness.c` is a 376-line version of the loop above; `agent-shell.bats` asserts 27 behaviors against the shell the matrix selects, and `agent-probe.sh` prints which descriptors are terminals and the current directory.

Core of the harness, as a simplified excerpt (error handling and option parsing removed):

```c
pid_t pid = fork();
if (pid == 0) {
  setsid();                                    /* own session: pgid == pid */
  dup2(open("/dev/null", O_RDONLY), 0);        /* stdin: immediate EOF */
  dup2(outp[1], 1);                            /* stdout and stderr share */
  dup2(outp[1], 2);                            /* one pipe */
  execvp(cargv[0], cargv);                     /* SHELL -c STRING */
  /* on failure: write errno to a close-on-exec pipe, _exit(127) */
}
while (!eof) {                                 /* poll in 50 ms steps */
  if (now_ms() >= deadline) { timed_out = 1; break; }
  /* read a chunk; keep the first keep_max bytes, count all of them */
  if (!wait_eof && waitpid(pid, &status, WNOHANG) == pid) break;
}
if (timed_out) kill(kill_group ? -pid : pid, SIGKILL);
if (kill_group) kill(-pid, SIGKILL);           /* reap strays */
```

The test helpers, verbatim from `agent-shell.bats`:

```bash
# agent ARG...: run the harness against the shell under test; ARG... are harness arguments.
agent() {
  run_lab_c '"$@"' agent "$HARNESS_BIN" -S "${LAB_SHELL:-sh}" "$@"
  parse_report
}

# parse_report: split the harness report held in $output into rep_NAME, one per key=value line
# before the "--" line (exec_error, exit, signal, timeout, eof, bytes, kept, elapsed_ms), and
# rep_body, the captured output after it. A key the report does not carry is empty.
parse_report() {
  local header key value
  rep_exec_error='' rep_exit='' rep_signal='' rep_timeout='' rep_eof='' rep_bytes='' rep_kept='' rep_elapsed_ms=''
  case $output in
    *$'\n--\n'*) rep_body=${output#*$'\n'--$'\n'} ;;
    *) rep_body='' ;;
  esac
  header=${output%%$'\n'--*}
  while IFS='=' read -r key value; do
    case $key in
      exec_error | exit | signal | timeout | eof | bytes | kept | elapsed_ms) printf -v "rep_$key" '%s' "$value" ;;
      *) ;;
    esac
  done <<<"$header"
}
```

Two of the tests, verbatim:

```bash
@test "the deadline kills the whole process group, so a background child cannot outlive a timed-out call" {
  flag="$BATS_TEST_TMPDIR/flag-group"
  export FLAG="$flag"
  agent -t 1 -k group -- -c '( /bin/sleep 2; echo survived >"$FLAG" ) & wait'
  [ "$rep_timeout" = yes ]
  [ "$rep_signal" = 9 ]
  [ "$rep_elapsed_ms" -ge 1000 ]
  [ "$rep_elapsed_ms" -lt 4000 ]
  sleep 3
  [ ! -e "$flag" ]
}
```

```bash
@test "waiting for EOF holds the call open while a background child keeps the pipe; waiting for exit does not" {
  agent -t 30 -w eof -- -c '/bin/sleep 4 & echo started'
  [ "$rep_body" = started ]
  [ "$rep_eof" = yes ]
  [ "$rep_elapsed_ms" -ge 3000 ]
  agent -t 30 -w exit -- -c '/bin/sleep 4 & echo started'
  [ "$rep_body" = started ]
  [ "$rep_eof" = no ]
  [ "$rep_elapsed_ms" -lt 3000 ]
}
```

Captured output on macOS 27.3 arm64 with bash 5.3.15 (as of 2026-11-28; `elapsed_ms` varies from run to run, the rest is what the tests assert):

```text
$ harness -S bash -- -c 'echo one; echo two >&2; exit 7'
exit=7
timeout=no
eof=yes
bytes=8
kept=8
elapsed_ms=17
--
one
two
$ harness -S bash -w eof  -- -c '/bin/sleep 4 & echo started'
exit=0
timeout=no
eof=yes
bytes=8
kept=8
elapsed_ms=4009
--
started
$ harness -S bash -w exit -- -c '/bin/sleep 4 & echo started'
exit=0
timeout=no
eof=no
bytes=8
kept=8
elapsed_ms=61
--
started
$ harness -S bash -t 2 -- -c '/bin/sleep 30 & echo started'
exit=0
timeout=yes
eof=no
bytes=8
kept=8
elapsed_ms=2001
--
started
$ harness -S bash -t 1 -k group -- -c '( /bin/sleep 2; echo survived >"$FLAG" ) & wait'
signal=9
timeout=yes
eof=no
bytes=0
kept=0
elapsed_ms=1001
--
$ harness -S bash -- -c 'printf "a\nb\n"'   (pipe), then the same with -P (pty)
pipe: bytes=4
pty:  bytes=6
```

Last-command verdict per shell, from the lab's probe (equal numbers mean the last command was forked):

```text
bash: sh=49207 last-ppid=49204
/bin/bash: sh=49213 last-ppid=49213
zsh: sh=49218 last-ppid=49215
/opt/homebrew/bin/dash: sh=49223 last-ppid=49219
/bin/ksh: sh=49228 last-ppid=49225
```

Output cap: 200,000 bytes produced, 1,000 kept, no timeout:

```text
$ harness -S bash -m 1000 -- -c 'head -c 200000 /dev/zero | tr "\\000" x'
exit=0
timeout=no
eof=yes
bytes=200000
kept=1000
elapsed_ms=29
--
```

## Pitfalls

> [!warning] The background child that holds the pipe
> Trigger: a command starts `server &` or `sleep 30 &` and the harness reads until EOF.
> Symptom: the call returns only when the child exits, or the harness times out with `exit=0`: the lab's `/bin/sleep 30 & echo started` under a 2 s deadline reports `timeout=yes` and `exit=0`.
> Fix: decide completion by the shell's exit, drain what is readable, then kill the group (`-w exit`), bound the drain (Codex uses 2 s), and tell the model to redirect `>/dev/null 2>&1` for background work.
> The lab shows the redirect returns EOF in milliseconds.
> Source: Codex `exec.rs`, the comment above `IO_DRAIN_TIMEOUT_MS`.

> [!warning] Killing the pid instead of the group
> Trigger: timeout handling that calls `kill(pid, SIGKILL)` on the shell.
> Symptom: the subshell and its `sleep` keep running and write after the harness has reported the call dead; the lab's leader-only run writes the flag file at about 2 s.
> Fix: `setsid` in the child, `kill(-pid, SIGKILL)` on timeout and after normal exit; Gemini CLI keeps a direct-pid fallback for runtimes where group kill fails, and Codex adds `PR_SET_PDEATHSIG` on Linux.
> Source: Codex `process_group.rs`; Gemini `shellExecutionService.ts`, `killProcessGroup` comment.

> [!warning] Inherited stdin
> Trigger: leaving stdin on the harness's own descriptor.
> Symptom: `cat`, `python -`, or a tool with a "read stdin if piped" heuristic blocks until the deadline, the failure that Codex cites for ripgrep.
> Fix: open `/dev/null` for stdin, as the Codex source does, or hand the child a pty on purpose.
> Source: Codex `spawn.rs`.

> [!warning] A sentinel framed session loses its frame
> Trigger: a persistent shell that appends `printf '__DONE__ %d\n' "$?"` to each command, then runs a command that reads stdin (`cat`, `read`, `python`), leaves a quote open, or calls `exit`.
> Symptom: the sentinel text comes back as output, or the shell waits forever for a closing quote, or the session dies; the lab asserts the first two and shows exit statuses 1 to 3 across the shells.
> Fix: run each command as `. ./cmd.txt </dev/null` written to a file (the dot command runs in the current shell, so `cd` and `export` persist, and its `</dev/null` keeps the command from reading the queued sentinel; POSIX.1-2024 XCU `.`; this is a design suggestion, not something the lab proves), restart on timeout as the Anthropic reference prescribes, or use a fresh process per call.
> Source: Anthropic bash-tool reference, "Use command timeouts"; POSIX.1-2024 XCU `sh`, STDIN.

> [!warning] bash sources `~/.bashrc` because stdin is a socket
> Trigger: a harness written on Node with `stdio: 'pipe'` runs `bash -c`.
> Symptom: aliases, functions, a `PS1` setup, an `nvm` loader, or an `echo` in `~/.bashrc` run on every call, slow it down, and print into the result; the lab sets `MARK=bashrc` in a private `HOME` and sees it with `-U` and not without.
> Fix: give stdin as `/dev/null` (`'ignore'`), not `'pipe'`; guard `~/.bashrc` with `case $- in *i*) ;; *) return ;; esac`; or run bash with `--norc`.
> Source: bash-5.3 `shell.c` (`isnetconn`) and `lib/sh/netconn.c`; libuv `process.c`; bash(1), INVOCATION.

> [!warning] `-c` consumed the first argument as `$0`
> Trigger: `sh -c 'script' arg1 arg2` expecting `$1` to be `arg1`.
> Symptom: the script sees `arg2` as `$1`; off-by-one in every quoting layer.
> Fix: always pass a name operand: `sh -c 'script' name arg1 arg2`.
> Asserted in every shell by the lab.
> Source: POSIX.1-2024 XCU `sh`, `-c`.

> [!warning] A 200,000-byte command string
> Trigger: a model pastes a whole file into one command.
> Symptom: Linux `execve` fails with `E2BIG` and the shell never starts; the lab reports `exec_error=Argument list too long`, while macOS accepts the same bytes.
> Fix: write large payloads to a file and run the file, or feed the shell on stdin; check the `execve` errno through a close-on-exec pipe so the failure is not mistaken for exit 127.
> Source: `execve(2)`; Linux `binfmts.h`.

> [!warning] Reading shell state off `$?`
> Trigger: scripts that report `$?` of a killed child, or compare exit codes across shells.
> Symptom: 137 in bash, 265 in ksh93, 393 in yash, and a bash notice `Killed: 9` in the merged stream; an exit code of 137 from a program that called `exit 137` is indistinguishable from a kill.
> Fix: have the harness read the wait status of the shell it spawned and report signal and exit separately.
> Source: POSIX.1-2024 XCU 2.8.2; lab assertions.

> [!warning] Terminal-dependent output on a pty
> Trigger: choosing a pty for fidelity.
> Symptom: `\r\n` line endings (6 bytes instead of 4 in the lab), colors and cursor control sequences in the text the model reads, pagers waiting for keys, prompts that wait for input.
> Fix: pty only for interactive programs; otherwise pipes, and still set `PAGER=cat`, `GIT_TERMINAL_PROMPT=0`, and the other no-prompt variables that Gemini CLI sets.
> Source: pty(7); Gemini `shellExecutionService.ts`.

> [!warning] Orphans after a harness crash
> Trigger: the harness is killed with `SIGKILL`, or a call is abandoned.
> Symptom: dev servers and watchers keep running; on Linux `PR_SET_PDEATHSIG` helps, on macOS nothing in the Codex source does the equivalent.
> Fix: a supervisor that owns the session or group, a pid file per call, or running the shell inside a container or VM whose teardown kills everything.
> Source: Codex `process_group.rs` (`set_parent_death_signal`, Linux only).

> [!warning] `kill(-pgid)` answers `EPERM` on macOS when only zombies remain
> Trigger: the cleanup `kill(-pid, SIGKILL)` after the leader and all children have exited but a child is not yet reaped.
> Symptom: in the first run of the lab harness here, the cleanup call returned `EPERM` and the harness aborted with `kill: Operation not permitted`; POSIX specifies `ESRCH` when "no process or process group can be found", and its rationale counts a zombie as a process, so an implementation that answers `ESRCH` for a zombie "does not conform" and the conforming answer for a zombie-only group is success (POSIX.1-2024 XSH `kill`, ERRORS and RATIONALE).
> Fix: treat both `ESRCH` and `EPERM` as "nothing left to signal" in cleanup, as the lab harness now does; Codex instead retries a denied group signal against each member it lists with `proc_listpgrppids` (`process_group.rs`, `signal_process_group_with_member_fallback`).
> The cause is in the XNU source: the process-group branch of `killpg1` skips members with `p_stat == SZOMB`, under the comment "XXX shouldn't this allow signalling zombies?", and when it finds no live member it returns `EPERM` for the POSIX `kill` call (xnu `bsd/kern/kern_sig.c`, `killpg1`, main branch as of 2026-11).
> Source: observed in this lab, macOS 27.3; xnu `kern_sig.c`; POSIX.1-2024 XSH `kill`.

## Security and robustness

The model's string is code, and the harness runs it with the user's full authority unless something outside the shell narrows it; the shell is not a security boundary.
Layering belongs to siblings: command allow and deny rules and prompts are [[Command-Safety-Guards]], kernel confinement is [[Agent-Shell-Sandboxing-Seatbelt-and-Landlock]], and quoting hazards between layers are [[Quoting-Across-Tool-Boundaries]].
What belongs to execution itself:

- **Scrub and set the environment.** Start from an empty environment and add what the call needs (Codex `env_clear` then `envs`; Gemini's sanitizer).
  Secrets in the harness environment otherwise reach every command, and every child process can read `/proc/PID/environ` or print `env` into the transcript.
  Never put credentials in argv, which `ps` shows to every local user.
- **Never let a call block on a human.** No inherited stdin, `GIT_TERMINAL_PROMPT=0`, no `SSH_ASKPASS`, `PAGER=cat`; a call that waits for input burns the whole deadline.
- **Bound everything.** Deadline, output cap with continued draining, process count (Codex's 64 sessions), and a file-size or byte kill (Claude Code kills at 5 GB).
  Without them a runaway loop is a denial of service against the developer's machine.
- **Treat output as untrusted input to the model.** Terminal escape sequences and text in command output can carry instructions or hide text; see [[Terminal-Escape-Injection]].
  Strip or escape control bytes before the text reaches the model or a terminal.
- **Close inherited descriptors and mark yours close-on-exec.** A leaked descriptor shows up as an open file in the child (Codex closes stray descriptors on macOS before `execve`); see [[Close-on-Exec-and-Descriptor-Inheritance]].
- **Name the shell and record its version.** The shell matters: `/bin/bash` on macOS is 3.2.57 and forks the last command, while a user's `bash` on `PATH` is 5.3; log the resolved path and `BASH_VERSION` with each call so a report can be reproduced.
- **Exit status is data, not a verdict.** Tool results should carry the structured pair (exit, signal, timeout) so a model never has to parse text to learn a call was killed.

## The principal's view

The decision is how much of a terminal to emulate.
The cheapest correct design is a fresh process per call with explicit carry-over of exactly the state the product promises (working directory, a small environment file, an optional snapshot of aliases and functions), a session and process group per call, stdin on `/dev/null`, one pipe, a deadline with group kill, and a capped drain.
Its cost is that the model cannot rely on shell variables or functions defined in a previous call, which is a feature: calls are independent, a hung call is killed without a restart, and a replay reproduces the result.
Choose a long-lived sentinel session only when state continuity is the product, accept that you must restart on every timeout, and run commands from a file with stdin on `/dev/null` so a stray `cat` cannot eat the frame.
Choose a pty session (Codex unified exec) only for programs that need a terminal, give it an explicit session id, and keep it separate from the one-shot path, because the failure modes (echo, `\r\n`, pagers, no EOF) are different.

Trade-offs to state out loud:

- Pinning the shell (a known `bash`) gives reproducible behavior and loses the user's login environment; using the user's shell keeps `PATH` and aliases and imports every quirk in the table above.
  Claude Code and Codex lean to the user's shell plus a snapshot; if you cannot afford the variance, pin and document.
- Login shells (`-l`) fix `PATH` problems and cost a profile read per call; a snapshot amortizes it and can go stale.
- A shell string is the right interface for a model and the wrong interface for a program.
  When your own code runs a command, use `execve` or `posix_spawn` with an argv array and never build a string, which removes the entire quoting problem rather than patching it.
- Write the harness in a language with real process APIs (Go `os/exec` with `Setpgid`, Rust `std::process` with `pre_exec`, Python `subprocess` with `start_new_session=True`); a shell script harness cannot atomically do `setsid` plus `dup2` plus deadline plus group kill without helpers.

Use a different tool when: the work is a build graph (use the build tool), a long-running service (use a supervisor), or untrusted code (use a sandbox and a container, not a clever shell).

## Interview questions

> [!question] L5: What does `sh -c 'echo "$1"' a b` print, and why?
>
> > [!success]- Answer
> > It prints `b`.
> > The `-c` option takes the next operand after the command string as special parameter `0`, and only the remaining operands become `$1`, `$2`, and so on (POSIX.1-2024 XCU `sh`, `-c`).
> > So `a` is `$0` and `b` is `$1`.
> >
> > Follow-up: how do you write the call so the first real argument is `$1`?
> > Pass a name operand: `sh -c 'script' name arg1`.

> [!question] L5: Why does a harness set stdin to `/dev/null` for each call?
>
> > [!success]- Answer
> > A child that inherits a live descriptor can block waiting for input that never comes, and some tools read stdin when it looks like a pipe.
> > `/dev/null` reports EOF immediately, so `cat` and similar commands return at once.
> > The Codex source cites a ripgrep heuristic as the concrete case.
> >
> > Follow-up: when would you give the child a pty instead?
> > When the program needs a terminal (a REPL, an installer with prompts), with an explicit session so the model can send input.

> [!question] L5: A command ends with `&` and the shell exits at once, so why does the harness call take 30 seconds?
>
> > [!success]- Answer
> > The background child inherited the pipe's write end.
> > The harness reads until EOF, and EOF arrives only when every writer has closed, so the call lasts as long as the child.
> > The lab shows 4,009 ms for `/bin/sleep 4 &` with `-w eof` and 61 ms with `-w exit`.
> >
> > Follow-up: what is the model-side fix?
> > Redirect the background job's output (`>/dev/null 2>&1 &`), which releases the pipe at once.

> [!question] L6: Predict the output of this probe run with `bash -c` under bash 3.2.57 and under bash 5.3.15, and say whether the two printed numbers are equal.
>
> ```sh
> printf 'sh=%s\n' $$; /bin/sh -c 'echo "last-ppid=$PPID"'
> ```
>
> > [!success]- Answer
> > Under bash 3.2.57 the numbers are equal: bash forks the last command, so the child's parent is the shell and `$PPID` equals `$$`.
> > Under bash 5.3.15 they differ: bash 5.1 and later replace the shell with the last command of a `-c` string when no trap, redirection, or job control is active, so the process that ran `printf` became `/bin/sh`, and its parent is the harness, not a process with the printed pid.
> > The lab captures `sh=49213 last-ppid=49213` for `/bin/bash` and `sh=49207 last-ppid=49204` for bash 5.3.15.
> > It measures whether the last command is exec'd in place.
> >
> > Follow-up: what disables the optimization in bash 5.3?
> > An `EXIT` trap, a trapped signal, a redirection on that command, job control, or `time` (bash `should_optimize_fork`).

> [!question] L6: Debug this harness wrapper and say what each of its two calls prints.
>
> ```sh
> run() {
>   local out=$(sh -c "$1" 2>&1)
>   echo "status=$? out=$out"
> }
> run 'echo started; exit 3'
> run 'sleep 60 & echo started'
> ```
>
> > [!success]- Answer
> > The first call prints `status=0 out=started`, not `status=3`: `local out=$(...)` makes `$?` the status of `local`, which succeeds, so the command's failure is masked (see [[Exit-Status-and-Wait-Status]]).
> > The second call blocks for 60 seconds: the command substitution reads until EOF, and the backgrounded `sleep` inherited the pipe's write end, so EOF waits for `sleep` even though the shell exited at once.
> > The fix is `local out; out=$(...)` for the status, and, for the hang, a harness that waits for the shell's exit rather than for EOF, runs the command in its own process group, and kills the group on a deadline.
> >
> > Follow-up: how does the lab show the second bug without `sleep 60`?
> > `/bin/sleep 4 & echo started` takes 4,009 ms with `-w eof` and 61 ms with `-w exit`.

> [!question] L6: Why does `cd` in one agent call not affect the next call, and how do harnesses fake persistence?
>
> > [!success]- Answer
> > Each call is a new process, and a working directory belongs to the process, so it dies with it.
> > Claude Code carries the working directory over only from a foreground command that exits 0 and ends inside the project or an added directory, otherwise it resets and says so in the result; environment variables do not carry over unless an env file is sourced.
> > A persistent-shell harness keeps one process and frames each result with a sentinel.
> >
> > Follow-up: what breaks the sentinel design?
> > A command that reads stdin, an unbalanced quote, or `exit`.

> [!question] L6: Your harness spawns `bash -c` from Node and `~/.bashrc` runs on every call although the shell is non-interactive, so explain why.
>
> > [!success]- Answer
> > With `stdio: 'pipe'` libuv creates a socketpair for the child's stdio.
> > bash, when non-interactive, not a login shell, run with `-c`, not named `sh`, at `SHLVL` below 2, tests stdin with `getpeername`; a connected socket looks like an `rshd` or `sshd` connection, so it executes `~/.bashrc` (bash-5.3 `shell.c`, `isnetconn`).
> > Use `'ignore'` for stdin, `--norc`, or guard `~/.bashrc` on `$-`.
> >
> > Follow-up: why is the lab test restricted to the bash family and to a non-`sh` invocation?
> > Because bash named `sh` never reads it, and other shells have no such test.

> [!question] L7+: Design the timeout and cleanup path of a shell tool so no descendant of a call outlives it, on Linux and macOS.
>
> > [!success]- Answer
> > Put the child in a new session with `setsid` so its pid is its group id, and signal `-pgid`, never the pid.
> > On expiry send `SIGTERM` to the group, wait a short grace (Codex waits 50 ms), then `SIGKILL` the group; on every normal exit also send `SIGKILL` to the group to reap strays, treating `ESRCH` and macOS `EPERM` as "nothing left".
> > Bound the pipe drain independently (Codex 2 s), because a grandchild that escaped the group (a daemon that called `setsid` itself) can hold the pipe.
> > Add `PR_SET_PDEATHSIG` on Linux so the child dies with the harness; on macOS rely on a supervisor, a container, or a launchd job, because the parent-death signal does not exist there.
> > Report the wait status of the leader and a separate timeout flag, and never encode the timeout as an exit code a command could also return.
> >
> > Follow-up: what escapes this design?
> > Processes that create their own session (daemons) and anything that reparents out of the group; only a container, a cgroup, or a VM catches those.

> [!question] L7+: A long command works in the user's terminal but fails in the agent with `Argument list too long`, so find the cause and the fix.
>
> > [!success]- Answer
> > The model passed the whole command as one `-c` string, and Linux caps one `argv` string at `MAX_ARG_STRLEN`, 131,072 bytes with 4 KiB pages, independent of the total limit, which derives from the stack limit (`execve(2)`, `binfmts.h`).
> > On macOS the same string works until the 1,048,576-byte total, which hides the bug on the developer's laptop and breaks it in a Linux CI container.
> > Detect the failure by reading `errno` through a close-on-exec pipe so it is not reported as exit 127.
> > The fix is to write the command to a file or feed it on stdin and run that, and to cap or split what the model may send.
> >
> > Follow-up: why would an `ARG_MAX` raise from `ulimit -s` not fix it?
> > The per-string limit is a compile-time constant, not derived from `RLIMIT_STACK`.

> [!question] L7+: Argue whether a product used by 100,000 developers should use a persistent shell session or a fresh process per call.
>
> > [!success]- Answer
> > Fresh process per call: independent failures, a killable unit, a reproducible transcript, and a state model small enough to document (cwd and a file of exports); the cost is a shell start per call, which a snapshot keeps near the cost of one `fork` and `exec`.
> > Persistent shell: the model's habits (a `cd` followed by a build, an exported variable) just work, but every timeout, stray `cat`, or syntax error corrupts the frame and forces a restart that loses the state the design existed to keep.
> > At that scale, the failure rate of the framing protocol dominates, so choose the fresh process, give explicit carry-over for the few pieces of state that matter, and add a separate pty session type for the cases that truly need continuity.
> > Instrument the harness: exit, signal, timeout, drain-timeout, and truncation counts per call, and the shell path and version.
> >
> > Follow-up: what would change your answer?
> > A product built around REPLs or a debugger, where state continuity is the product.

## Related

Prerequisites: [[Processes-fork-exec-and-wait]], [[Exit-Status-and-Wait-Status]], [[Pipes-and-FIFOs]], [[Sessions-Process-Groups-and-Controlling-Terminals]], [[Environment-Variables-and-Inheritance]], [[Program-Startup-argv-envp-and-ARG_MAX]], [[Bash-Startup-Files-and-Modes]]

Next: [[Quoting-Across-Tool-Boundaries]]

See also: [[Command-Safety-Guards]], [[Agent-Shell-Sandboxing-Seatbelt-and-Landlock]], [[Designing-Commands-for-Agents]], [[Agent-Friendly-Output-and-Errors]], [[Pseudo-Terminals]], [[Timeouts-in-Scripts]], [[Background-Jobs-and-wait]], [[Traps-and-EXIT]], [[13-Agentic-AI/Agentic-Harness/components/claude-code-config|Claude Code configuration]]

Across the vault: [[Chapter_07_Code_Execution_As_A_Tool]].

## Further reading

- POSIX.1-2024 XCU `sh` (https://pubs.opengroup.org/onlinepubs/9799919799/utilities/sh.html): defines `-c`, the `$0` operand rule, the stdin no-read-ahead rule, and `ENV`.
- POSIX.1-2024 XCU 2.8.2, 2.9.3.1, 2.12, 2.15 `trap` (https://pubs.opengroup.org/onlinepubs/9799919799/utilities/V3_chap02.html): exit statuses 126 and 127, asynchronous lists, signal inheritance in background jobs, the `EXIT` condition.
- POSIX.1-2024 XSH `setsid`, `isatty`, `kill` (https://pubs.opengroup.org/onlinepubs/9799919799/functions/setsid.html): the session, terminal, and signal primitives a harness depends on.
- `execve(2)` (https://man7.org/linux/man-pages/man2/execve.2.html): `E2BIG`, the argument limits, and interpreter scripts.
- `pipe(7)` and `pty(7)` (https://man7.org/linux/man-pages/man7/pipe.7.html): pipe capacity, EOF and `SIGPIPE`, pseudoterminal semantics.
- bash(1), INVOCATION (https://man7.org/linux/man-pages/man1/bash.1.html): `BASH_ENV`, the `sshd` and `rshd` clause, and `sh` mode.
- GNU bash 5.3 `shell.c`, `builtins/evalstring.c`, `lib/sh/netconn.c` (https://ftpmirror.gnu.org/gnu/bash/bash-5.3.tar.gz): the exec-in-place conditions and the socket test.
- dash `src/main.c` and `src/eval.c` (https://git.kernel.org/pub/scm/utils/dash/dash.git/plain/src/eval.c): `EV_EXIT` and the no-fork path.
- BusyBox `shell/ash.c` (https://raw.githubusercontent.com/mirror/busybox/master/shell/ash.c): the same path with `may_have_traps`.
- Linux `fs/exec.c` and `binfmts.h` (https://raw.githubusercontent.com/torvalds/linux/master/fs/exec.c): where the argument limits are computed.
- libuv `src/unix/process.c` (https://raw.githubusercontent.com/libuv/libuv/v1.x/src/unix/process.c): why Node children get sockets.
- Claude Code tools reference, Bash tool behavior (https://code.claude.com/docs/en/tools-reference): state carry-over, timeouts, output limits, background commands.
- Anthropic bash tool reference (https://platform.claude.com/docs/en/agents-and-tools/tool-use/bash-tool): the persistent-session and sentinel design and the restart contract.
- OpenAI Codex `codex-rs/core/src/exec.rs`, `spawn.rs`, `shell.rs`, `unified_exec/mod.rs` (https://github.com/openai/codex): a production Rust harness with process-group kill and drain timeout.
- Gemini CLI `shellExecutionService.ts` (https://github.com/google-gemini/gemini-cli): the pty path and the pipe fallback with environment hardening.
