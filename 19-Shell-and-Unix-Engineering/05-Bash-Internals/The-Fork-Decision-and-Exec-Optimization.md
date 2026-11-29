---
type: concept
track: [sde, distinguished]
level:
status: solid
last_reviewed:
sources:
  - "https://pubs.opengroup.org/onlinepubs/9799919799/utilities/V3_chap02.html"
  - "https://pubs.opengroup.org/onlinepubs/9799919799/utilities/sh.html"
  - "https://pubs.opengroup.org/onlinepubs/9799919799/functions/fork.html"
  - "https://pubs.opengroup.org/onlinepubs/9799919799/functions/posix_spawn.html"
  - "https://mirrors.kernel.org/gnu/bash/bash-5.3.tar.gz"
  - "https://mirrors.kernel.org/gnu/bash/bash-5.1.tar.gz"
  - "https://mirrors.kernel.org/gnu/bash/bash-4.4.tar.gz"
  - "https://mirrors.kernel.org/gnu/bash/bash-3.2.tar.gz"
  - "http://gondor.apana.org.au/~herbert/dash/files/dash-0.5.12.tar.gz"
  - "https://git.kernel.org/pub/scm/utils/dash/dash.git/plain/src/eval.c?h=v0.5.12"
  - "https://git.kernel.org/pub/scm/utils/dash/dash.git/plain/src/trap.c?h=v0.5.12"
  - "https://git.kernel.org/pub/scm/utils/dash/dash.git/plain/src/jobs.c?h=v0.5.12"
  - "https://raw.githubusercontent.com/mirror/busybox/master/shell/ash.c"
  - "https://raw.githubusercontent.com/MirBSD/mksh/master/main.c"
  - "https://raw.githubusercontent.com/MirBSD/mksh/master/exec.c"
  - "https://raw.githubusercontent.com/MirBSD/mksh/master/sh.h"
  - "https://raw.githubusercontent.com/magicant/yash/trunk/exec.c"
  - "https://raw.githubusercontent.com/zsh-users/zsh/master/Src/exec.c"
  - "https://raw.githubusercontent.com/coreutils/coreutils/master/src/env.c"
  - "https://raw.githubusercontent.com/coreutils/coreutils/master/src/timeout.c"
  - "https://raw.githubusercontent.com/coreutils/coreutils/master/src/nice.c"
  - "https://raw.githubusercontent.com/coreutils/coreutils/master/src/nohup.c"
  - "https://git.kernel.org/pub/scm/utils/dash/dash.git/plain/src/main.c?h=v0.5.12"
  - "https://salsa.debian.org/debian/dash/-/blob/debian/unstable/debian/patches/0004-SHELL-Disable-sh-c-command-sh-c-exec-command-optimiza.diff"
  - "https://man7.org/linux/man-pages/man2/fork.2.html"
  - "https://man7.org/linux/man-pages/man2/vfork.2.html"
  - "https://man7.org/linux/man-pages/man2/execve.2.html"
  - "https://raw.githubusercontent.com/freebsd/freebsd-src/main/usr.bin/env/env.c"
  - "https://raw.githubusercontent.com/freebsd/freebsd-src/main/usr.bin/nohup/nohup.c"
  - "https://raw.githubusercontent.com/freebsd/freebsd-src/main/usr.bin/nice/nice.c"
  - "https://raw.githubusercontent.com/freebsd/freebsd-src/main/bin/timeout/timeout.c"
  - "https://raw.githubusercontent.com/openbsd/src/master/usr.bin/env/env.c"
  - "https://raw.githubusercontent.com/openbsd/src/master/usr.bin/nohup/nohup.c"
  - "https://raw.githubusercontent.com/openbsd/src/master/usr.bin/nice/nice.c"
  - "https://raw.githubusercontent.com/openbsd/src/master/usr.bin/timeout/timeout.c"
  - "https://raw.githubusercontent.com/uutils/coreutils/main/src/uu/env/src/env.rs"
  - "https://raw.githubusercontent.com/uutils/coreutils/main/src/uu/nohup/src/platform/unix.rs"
  - "https://raw.githubusercontent.com/uutils/coreutils/main/src/uu/nice/src/nice.rs"
  - "https://raw.githubusercontent.com/uutils/coreutils/main/src/uu/timeout/src/timeout.rs"
  - "https://raw.githubusercontent.com/ksh93/ksh/dev/src/cmd/ksh93/sh/xec.c"
  - "https://raw.githubusercontent.com/ksh93/ksh/dev/src/cmd/ksh93/sh/main.c"
  - "https://salsa.debian.org/clint/posh/-/raw/master/main.c"
  - "https://salsa.debian.org/clint/posh/-/raw/master/exec.c"
---

# The Fork Decision and Exec Optimization

> [!summary] Claim
> A shell forks a child for a command only when it must keep running afterwards, and when the command is the last thing the shell would ever do, a good shell skips the fork and `execve`s the command in the shell's own process, which is invisible to POSIX semantics and visible only in pids, process trees, and `SHLVL`.

Part of [Bash Internals](README.md) in [Shell and Unix Engineering](../README.md).

## TL;DR

- Mechanism: bash sets the flag `CMD_NO_FORK` on a simple command that is provably the last thing its process does, and `execute_disk_command` then calls `shell_execve` directly instead of `make_child` (bash-5.3 execute_cmd.c, execute_disk_command).
- Rule: the fork is elided only for the tail command of a `-c` string, of a `( ... )` subshell, or of a command substitution, and only with no pending trap, no redirection (in bash and yash), no `!`, and no `time`; the explicit `exec` builtin is the only form POSIX guarantees (POSIX.1-2024 XCU 2.9.1.6).
- Trap: anything the shell must still do after the command (an `EXIT` trap, cleanup, a status inversion) silently turns the optimization off, and the explicit `exec` silently turns the `EXIT` trap off, so a wrapper that ends in `exec` never cleans up.
- Portability: the boundary moves by version, by shell, and by distribution; bash 5.1 added `;` lists and command substitutions, upstream dash, zsh, ksh93, yash and BusyBox ash go further and elide even the subshell fork, mksh elides only a `-c` string that is one simple command with no quoting or `$` characters, posh 0.14.1 never elides, and Debian's dash (Debian's `/bin/sh`) never elides because a Debian patch removes the optimization (lab, shell matrix, and source as cited below).
- When not to use it: never rely on it for correctness or for process identity; write `exec cmd` when you mean "replace me", and if you need to spawn thousands of processes per second, stop forking from a shell at all (see [[Posix-Spawn-and-Vfork]] and [[Fork-Avoidance]]).

## Mental model

```mermaid
flowchart TD
  A["simple command reaches the executor"] --> B{"builtin or function?"}
  B -- "yes" --> C["runs inside the shell process<br/>no fork unless piped or async"]
  B -- "no, external utility" --> D{"pipeline stage or async?"}
  D -- "yes" --> E["fork early, before expansion<br/>child execs the utility<br/>depth 1"]
  D -- "no" --> F{"is the shell finished<br/>after this command?"}
  F -- "no" --> G["fork, child execs<br/>shell waits<br/>depth 1"]
  F -- "yes: tail of -c, subshell, comsub" --> H{"does the shell still owe work?<br/>trap, redirection undo, ! or time"}
  H -- "yes" --> G
  H -- "no" --> I["execve in place<br/>same pid, no wait<br/>depth 0"]
```

An external utility must run in a separate utility environment, so a shell normally forks and waits.
Builtins and functions run in the shell itself, and the shell forks early only when the command is a pipeline stage or is asynchronous, so assignments in the command cannot leak into the parent.
For a plain external command the shell asks one more question: after this command returns, would the shell do anything observable at all?
If the answer is no, because this is the last command of a `-c` string or the last command of a subshell that is about to exit, then `fork` followed by `wait` followed by `exit` is equivalent to `execve`, and the shell takes the shorter path.
Any pending obligation, such as an `EXIT` trap, a redirection to undo, an inverted status, or a timing report, sends the command down the fork path instead.

## How it works

### What POSIX requires and what it leaves open

POSIX.1-2024 never mentions this optimization.
It specifies behavior that the optimization must preserve.

- A non-built-in utility executes "in a separate utility environment" unless it is run through the `exec` special built-in, which replaces the current shell execution environment; in a subshell environment it replaces the subshell and the shell continues in the environment that invoked the subshell (POSIX.1-2024 XCU 2.9.1.6).
- The shell reaches the utility with "actions equivalent to calling the `execl()` function"; on `ENOEXEC` it runs the file as a shell script, and a not-found command exits 127 (POSIX.1-2024 XCU 2.9.1.6).
- Command substitution, `( ... )`, and asynchronous lists run in a subshell environment, and "as an extension" any or all commands of a multi-command pipeline may run in the current environment (POSIX.1-2024 XCU 2.13).
- In a subshell, `$` still expands to the pid of the invoked shell (POSIX.1-2024 XCU 2.5.2), which is why a probe can compare `$$` to its own pid and tell whether the shell replaced itself.
- "A trap action on EXIT shall be executed before the shell terminates", in "the environment immediately after the last command executed" (POSIX.1-2024 XCU 2.15, trap and exit).
- `sh -c command_string` interprets the string "as if the string were the argument to the `system()` function" (POSIX.1-2024 XCU sh).

The `EXIT` rule is the load-bearing one.
If the shell `execve`d the last command, the `EXIT` action would never run, so every correct implementation must keep the fork when a trap is set.
Everything else (exit status mapping, `$$`, the fd table, signal dispositions) is preserved by construction because `execve` keeps the pid and the open descriptors (execve(2), "Effect on process attributes", and its NOTES: "there is no new process" and the PID is unchanged).

### The default path in bash 5.3

`execute_simple_command` decides first whether to fork before expanding any word.
It computes `dofork = pipe_in != NO_PIPE || pipe_out != NO_PIPE || async`, with one carve-out for `%2 &`, which restarts a job instead of forking.
When `dofork` is set, `make_child` runs before word expansion, which keeps assignment statements in the command from changing the parent shell's environment, and the child continues with `already_forked = 1` (bash-5.3 execute_cmd.c, execute_simple_command).

Otherwise the command runs in the current shell: builtins and functions in place, an external utility through `execute_disk_command`.
That function reads `nofork = (cmdflags & CMD_NO_FORK)`, resolves the path with `search_for_command`, and branches (bash-5.3 execute_cmd.c, execute_disk_command):

```c
if (nofork && pipe_in == NO_PIPE && pipe_out == NO_PIPE)
  pid = 0;
else
  pid = make_child (p = savestring (command_line), fork_flags);
if (pid == 0) { /* child, or the shell itself */
  ...
  exit (shell_execve (command, args, export_env));
}
```

When `nofork` is set the shell takes the `pid == 0` branch itself.
The "child" code is therefore shared: signal restoration, `do_piping`, redirections, the not-found diagnostic with `exit(EX_NOTFOUND)` (127), and `shell_execve` all run in the original process.
A redirection failure or a missing command terminates the shell, which is correct because this was the last command.
In the `nofork` case bash also calls `adjust_shell_level(-1)` first, so a nested bash that the command starts inherits the same `SHLVL` the shell itself had (bash-5.3 execute_cmd.c, execute_disk_command; the `exec` builtin does the same).

### Who sets CMD_NO_FORK

`CMD_NO_FORK` is bit `0x40` of the command flags (bash-5.3 command.h).
Five places set it; all of them are in the "this is the last thing my process does" family.

1. **The `-c` string.**
   `parse_and_execute` (bash-5.3 builtins/evalstring.c) calls `should_suppress_fork` for each parsed command.
   It requires `startup_state == 2` (bash was started with `-c`, or the code is in a command or process substitution), `parse_and_execute_level == 1`, `*bash_input.location.string == '\0'` (the parser has consumed the whole string, so this command is provably last), no pending alias expansion, no active job control, and `should_optimize_fork`.
   `should_optimize_fork` demands: not inside a trap, a simple command, no `EXIT` or `ERROR` trap, no `RETURN` trap while in a function, `any_signals_trapped() < 0` (no signal trapped at all), no redirections on the command (the subshell variant waives this), no `time`, and no `!` (bash-5.3 builtins/evalstring.c).
   Because a script read from a file or from stdin cannot know a line is the last until it hits EOF, this never applies to `bash script.sh`; it exists only where the whole program text is in memory.
2. **The right side of a connector.**
   When the parsed command is a connection joined by `&&`, `||`, or `;` whose second operand is a simple command, `parse_and_execute` marks that operand `CMD_TRY_OPTIMIZING` (`can_optimize_connection`), and `execute_connection` calls `optimize_connection_fork` after the first operand has run (bash-5.3 execute_cmd.c, execute_connection; builtins/evalstring.c).
   The decision is therefore made at run time: a trap that the first command installs is seen.
   Bash's parser builds `A ; B && C` as `A ; (B && C)`, so the second operand is itself a connection and is not a candidate; only the tail of a flat chain is (research run: `printf ...; : && cmd` is depth 1 in bash 5.1.0 and 5.3.15, while `printf ... && cmd` is depth 0, which the lab asserts).
3. **A subshell.**
   `execute_in_subshell` marks the single command inside `( ... )` with `CMD_NO_FORK` when it is a simple command or a nested subshell and neither timed nor inverted (the source comment says `( sleep 10 )` then costs only one fork).
   In 5.3 `optimize_subshell_command` also marks the simple right operand of an `A ; B`, `A && B` or `A || B` list inside the parentheses `CMD_TRY_OPTIMIZING` (bash-5.3 builtins/evalstring.c), which 5.1.0 did not (research run: `( : ; cmd )` is depth 1 in 5.3.15 and depth 2 in 5.1.0; measured in the shell matrix: depth 1 in Debian's bash 5.2.37).
   The subshell itself is always a fork in bash.
4. **A command substitution.**
   `command_substitute` always forks once (it needs the pipe), then in the child sets `startup_state = 2` and, since 5.1, `parse_and_execute_level = 0` before calling `parse_and_execute`, so the tail command of `$(...)` execs in the substitution child instead of forking again (bash-5.3 subst.c, command_substitute).
   Before 5.1 the level was 1 when the substitution ran inside a `-c` string, `should_suppress_fork` failed, and the substitution paid two forks (lab, `comsub` scenario: depth 2 in bash 3.2.57, depth 1 in 5.1.0 and 5.3).
   `$(<file)` is recognized earlier (`can_optimize_cat_file`) and reads the file with no child at all, and 5.3's `${ cmd; }` form runs in the current shell by design (bash-5.3 NEWS item s).
5. **Function tails.**
   `optimize_shell_function` marks the last simple command of a function body when the function runs as the body of a command substitution that was already marked, or in an asynchronous subshell (bash-5.1 NEWS, "optimize away forks in the last command in a function body under appropriate circumstances"; bash-5.3 execute_cmd.c, execute_function and execute_subshell_builtin_or_function).
   A plain call `f` from a `-c` string is not optimized (research run: `f() { cmd; }; f` is depth 1 in bash 5.3.15, 5.1.0 and 3.2.57; also depth 1 in bash 5.2.37 in the shell matrix).

The `command` builtin is handled as a pseudo reserved word in `execute_simple_command` so that `command cmd` keeps `CMD_NO_FORK` (research run: `command cmd` is depth 0 in 5.x, 1 in 3.2; depth 0 in bash 5.2.37 in the shell matrix).
Process substitution temp FIFOs veto the whole thing: `if (already_forked == 0 && (cmdflags & CMD_NO_FORK) && fifos_pending () > 0) cmdflags &= ~CMD_NO_FORK`, because an exec'd process would leak them into `$TMPDIR` (bash-5.3 execute_cmd.c, execute_simple_command).

### The `exec` builtin is the explicit version

`exec_builtin` (bash-5.3 builtins/exec.def) resolves the command (`absolute_program` or `search_for_command`), decrements `SHLVL` unless `exec -c` is used or the shell is inside a `( )` subshell, builds the export environment, resets signal handlers while leaving the trap strings in place, ends job control, syncs the buffered script input with `sync_buffered_stream` (so a script that is still being read from a file resumes at the right offset if `exec` fails), and calls `shell_execve`.
It never calls `run_exit_trap`, so the `EXIT` action does not run on a successful `exec`.
On failure a non-interactive shell exits with the status, unless `shopt -s execfail`, and an interactive one restores its signal handlers and traps and keeps going; this is the behavior POSIX specifies for a failing `exec` (POSIX.1-2024 XCU 2.15, exec).

### `shell_execve` and the ENOEXEC fallback

`shell_execve` (bash-5.3 execute_cmd.c) calls `execve`, and on failure sorts the errno.
`ENOENT` becomes 127 and every other non-`ENOEXEC` failure 126 (`EX_NOEXEC`), with a distinct message for a directory, a non-executable file, `E2BIG` or `ENOMEM`, and a `#!` line whose interpreter is missing ("bad interpreter").
On `ENOEXEC` it reads at most `HASH_BANG_BUFSIZ` (128) bytes, returns 126 "cannot execute binary file" if `check_binary_file` says the sample is binary, and otherwise does not return to its caller at all: it rewrites `args` and `sh_longjmp`s to `subshell_top_level`, so the same process becomes a shell interpreting the file.
When the fork was elided that process is the original shell, so a script without a shebang as the last command runs inside the shell that was started with `-c`, with `$0` and the positional parameters replaced (lab, the shebang-less test).
This is how POSIX describes the fallback ("a command equivalent to having a shell invoked with the pathname"), implemented without a second `fork`.

### make_child and the cost being avoided

The fork path is `make_child` (bash-5.3 jobs.c).
It blocks `SIGCHLD`, `SIGINT` and `SIGTERM`, syncs the buffered input, and calls plain `fork()`; bash does not use `vfork` or `posix_spawn` (a grep of jobs.c, nojobs.c, subst.c, execute_cmd.c, shell.c and builtins/*.def found `fork ()` call sites only in the `make_child` functions of jobs.c and nojobs.c).
On `EAGAIN` it reaps finished children with `waitchld`, prints `fork: retry`, sleeps `forksleep` seconds and doubles it while `forksleep < FORKSLEEP_MAX` (16 in jobs.h), so the sleeps are 1, 2, 4 and 8 seconds, up to 15 seconds in total, before `sys_error ("fork")`, `terminate_current_pipeline`, and `throw_to_top_level` with status `EX_NOEXEC` (126).
`fork(2)` documents the `EAGAIN` causes, among them the `RLIMIT_NPROC` soft limit.
An elided fork cannot fail this way.
The kernel cost is, per fork(2) NOTES, "the time and memory required to duplicate the parent's page tables, and to create a unique task structure for the child" under Linux copy-on-write; `vfork(2)` explains why systems retained `vfork`: a small performance advantage, systems without an MMU, and avoiding the commit of a large parent's memory just to exec a small helper.

### Other shells, read from source

- **dash 0.5.12.** `main` passes `EV_EXIT` for `-c` unless `-s` (`evalstring(minusc, sflag ? 0 : EV_EXIT)`), and `evalstring` strips `EV_EXIT` from every command except the last (`flags & ~(parser_eof() ? 0 : EV_EXIT)`).
  `evalcommand` forks only `if (!(flags & EV_EXIT) || have_traps())`, via `vforkexec`, otherwise it calls `shellexec` directly; `evalsubshell` skips the subshell fork too (`!backgnd && flags & EV_EXIT && !have_traps()`), so `EV_EXIT` flows through `if`, `{ }`, `&&` and `( )` (dash 0.5.12 eval.c).
  `have_traps()` is `trapcnt`, which `trapcmd` increments only for a non-empty action (dash 0.5.12 trap.c), so `trap '' INT` does not block it (research run, dash 0.5.12).
  dash forks external commands with `vfork` (`vforkexec`, dash 0.5.12 jobs.c).
  Debian's build does none of this for `-c`: `debian/patches/0004-SHELL-Disable-sh-c-command-sh-c-exec-command-optimiza.diff` (2011, for Debian bugs #642706 and #642835) changes the call to `evalstring(minusc, 0)`, so `EV_EXIT` is never set and Debian's dash 0.5.12-12, which is Debian's `/bin/sh`, forks even `sh -c cmd` (measured in the shell matrix: depth 1 for every scenario, while Alpine's dash 0.5.12-r3 gives the upstream depths).
- **BusyBox ash.** Same structure as dash: `evalstring(minusc, EV_EXIT)` for `-c`, `evalcommand` forks `if (!(flags & EV_EXIT) || may_have_traps)`, `evalsubshell` has `goto nofork`, and `may_have_traps` is set only `if (action[0])` (BusyBox master shell/ash.c, fetched 2026-11).
- **zsh.** `execcmd_exec` documents the "fake exec": possible when `last1 == 1` (the source comment describes this as the last command after the `-c` option or the last stage of a subshell), there are no traps (`nsigtrapped`), no files to delete (`havefiles()`), and no held file locks (zsh Src/exec.c, execcmd_exec).
- **yash.** `exec_commands` computes `short_circuit = type == E_SELF && !doing_job_control_now && !any_trap_set && (count == 1 || !shopt_pipefail)`, `exec_pipelines` computes `self = finally_exit && !p->next && !p->pl_neg`, and a `CT_SUBSHELL` with `finally_exit` calls `become_child(0)` instead of forking (yash exec.c).
  A redirection does block it: `exec_simple_command_with_words` passes `finally_exit && savefd == NULL` to `invoke_simple_command`, so a command whose redirection saved a descriptor for undoing is forked (yash exec.c; measured in the shell matrix: `cmd 2>&1` last is depth 1 in yash 2.58.1).
- **mksh.** `main_init` sets the flag `SF_MAYEXEC` ("special sh -c optimisation hack", sh.h) only if the `-c` string contains no character of class `C_QUOTE`, and `shell` then sets `DOTCOMEXEC` only if the parsed tree is a single simple command (`t->type == TCOM`); `execute` honors `XEXEC` as "don't fork".
  A list such as `a; b` therefore forks, and the source comment in `shell` records that POSIX wants `EXIT` traps "taken in the environment immediately after the last command executed" (mksh main.c, main_init and shell; exec.c, execute).
  `C_QUOTE` includes `$`, both quote characters, `;`, `&`, `(`, `)` and `|`, so any `-c` string that expands a parameter is never a candidate (mksh sh.h, `C_QUOTE`, `CiSS`, `CiQC`, `CiQCL`); measured in the shell matrix, `mksh -c /path/to/probe` is depth 0 and `mksh -c '"$PROBE"'` is depth 1 (R59c on Debian, R59 2020/10/31 on Alpine).
- **ksh93.** `check_exec_optimization` in ksh93u+m `sh/xec.c` returns 0 (fork) for an asynchronous or pipe-out command, a non-last command, a pending `trapdontexec` (set when a trap action exists), a command already inside a subshell, a shell with job control on (`SH_MONITOR`), and a pipeline with `pipefail` or timing; it does not reject ordinary redirections, only `<>;`, which is why `cmd 2>&1` last is depth 0.
  `main` in `sh/main.c` sets `SH_NOFORK` for the last command of the input once the stream is at EOF and is not a terminal or unseekable, and the `TPAR` case in `xec.c` runs the last `( ... )` in the shell itself (ksh93u+m dev branch, read 2026-11).
  The values in the table are from the lab on ksh93u+ 2012-08-01 and from the shell matrix on ksh93u+m 1.0.10, which gave the same depth in every scenario.
- **posh.** posh 0.14.x is derived from pdksh, and its `-c` path in `main.c` calls `execute(t, 0, NULL)` with no `XEXEC` flag; `exec.c` sets `XEXEC` only for the explicit `exec` builtin, so posh never elides implicitly (posh master on salsa.debian.org, read 2026-11).
  This matches the shell matrix, where posh 0.14.1 forked in every scenario, including a `-c` string that is one literal path with no `$` or quote.

## Numbers and limits

| Quantity | Value | Source |
|---|---|---|
| Forks between shell and command, tail of `-c` list | 0 in bash 5.1+, upstream dash, zsh, ksh93, yash, BusyBox ash; 1 in bash 5.0 and older, Debian's dash, mksh, posh | lab `tail` scenario; bash-5.1 NEWS; shell matrix for bash 5.2.37, Debian and Alpine dash, ksh93u+m, yash, BusyBox, mksh, posh |
| Forks for `$(cmd)` in a `-c` string | 2 in bash 3.2.57, 1 in bash 5.1.0, 5.2.37 and 5.3.x, 1 in dash, zsh, ksh93, yash, BusyBox ash, mksh, posh | lab `comsub` scenario; shell matrix |
| `CMD_NO_FORK` | `0x40` | bash-5.3 command.h |
| `FORKSLEEP_MAX` | 16; retry sleeps 1, 2, 4, 8 s, at most 15 s total | bash-5.3 jobs.h, jobs.c make_child |
| `HASH_BANG_BUFSIZ` | 128 bytes read for the ENOEXEC fallback | bash-5.3 execute_cmd.c |
| `EX_NOEXEC`, `EX_NOTFOUND` | 126, 127 | bash-5.3 shell.h; POSIX.1-2024 XCU 2.9.1.6 (127); lab (both statuses) |
| Cost of one `bash -c` launch, and the extra `fork` of a non-elided tail | 9.2 to 13.2 ms per `bash -c /usr/bin/true` iteration; the elided and forked variants swapped order between two rounds of 500, so the fork's share is below the noise | re-measured once on macOS 27.3, bash 5.3.20, 2026-11-29, not asserted by the lab; the fork cost is not resolved by this run |
| Elision introduced for `&&` and `\|\|` right side | bash 4.4 | bash-5.3 NEWS (bash-4.4 section), bash-4.4 builtins/evalstring.c `optimize_fork` |
| Elision for `;` in `-c`, comsub, function tails | bash 5.1 | bash-5.1 NEWS items b and rr; bash-5.1 subst.c `parse_and_execute_level = 0` |
| Elision for `( A; cmd )` lists | not in 5.1.0, present in 5.2.37 and 5.3.15 | research run; shell matrix (Debian bash 5.2.37); bash-5.1 and bash-5.3 `optimize_subshell_command` |
| `${ cmd; }` funsub | bash 5.3 | bash-5.3 NEWS item s |

## Portability

Cells are depths from the lab (0 means the shell replaced itself, 1 means one fork), as of 2026-11.
"Lab" means asserted by `fork-decision.bats` and run on the authoring machine (bash 3.2.57, 5.1.0, 5.3.20, dash 0.5.12 and 0.5.13.5, zsh 5.9, zsh `--emulate sh`, ksh93u+ 2012-08-01).
"Source" means read from the cited file; "matrix" means measured with the lab's scenario code in the shell matrix images (Alpine 3.22, Debian 13) on 2026-11-29, and the lab asserts the same value.
The trap column uses an `EXIT` trap in every row.

| Shell | `A; cmd` in `-c` | `A && cmd` | `( cmd )` | `cmd 2>&1` last | `$( cmd )` | trap set before cmd |
|---|---|---|---|---|---|---|
| POSIX sh | unspecified | unspecified | unspecified | unspecified | unspecified | `EXIT` action must still run (XCU 2.15) |
| macOS bash 3.2.57 | 1 (lab) | 1 (lab) | 1 (lab) | 1 (lab) | 2 (lab) | 1 (lab) |
| bash 5.1.0 | 0 (lab) | 0 (lab) | 1 (lab) | 1 (lab) | 1 (lab) | 1 (lab, `EXIT`) |
| bash 5.2.37 (Debian, Alpine) | 0 (matrix) | 0 (matrix) | 1 (matrix) | 1 (matrix) | 1 (matrix) | 1 (matrix, `EXIT`) |
| bash 5.3 | 0 (lab) | 0 (lab) | 1 (lab) | 1 (lab) | 1 (lab) | 1 (lab, `EXIT`) |
| zsh (native and `--emulate sh`) | 0 (lab) | 0 (lab) | 0 (lab) | 0 (lab) | 1 (lab) | 1 (lab, `EXIT`; source: `nsigtrapped`) |
| dash 0.5.12 upstream and Alpine 0.5.12-r3 | 0 (lab) | 0 (lab) | 0 (lab) | 0 (lab) | 1 (lab) | 1 (lab, `EXIT`) |
| Debian dash 0.5.12-12 (Debian `sh`) | 1 (matrix; Debian patch 0004) | 1 (matrix) | 1 (matrix) | 1 (matrix) | 1 (matrix) | 1 (matrix, `EXIT`) |
| ksh93u+ 2012 | 0 (lab) | 0 (lab) | 0 (lab) | 0 (lab) | 1 (lab) | 1 (lab, `EXIT`) |
| ksh93u+m 1.0.10 | 0 (matrix) | 0 (matrix) | 0 (matrix) | 0 (matrix) | 1 (matrix) | 1 (matrix, `EXIT`) |
| mksh R59c, R59 2020 | 1 (matrix; source `DOTCOMEXEC`) | 1 (matrix) | 1 (matrix) | 1 (matrix) | 1 (matrix) | 1 (matrix, `EXIT`) |
| yash 2.58.1 | 0 (matrix) | 0 (matrix) | 0 (matrix; source: `become_child`) | 1 (matrix; source: `savefd == NULL`) | 1 (matrix) | 1 (matrix, `EXIT`; source: `any_trap_set`) |
| posh 0.14.1 | 1 (matrix) | 1 (matrix) | 1 (matrix) | 1 (matrix) | 1 (matrix) | 1 (matrix, `EXIT`) |
| BusyBox ash 1.37.0 | 0 (matrix) | 0 (matrix; source) | 0 (matrix; source: `evalsubshell`) | 0 (matrix) | 1 (matrix) | 1 (matrix, `EXIT`; source: `may_have_traps`) |

| Utility | Does it fork its command? | Source |
|---|---|---|
| GNU `env`, `nice`, `nohup` | no, `execvp` in place | coreutils src/env.c, nice.c, nohup.c (master, fetched 2026-11) |
| GNU `timeout` | yes, `fork` then `execvp` in the child, because it must outlive the command | coreutils src/timeout.c (`monitored_pid = fork ()`) |
| macOS `/usr/bin/env`, `nice`, `nohup` | no, the command keeps the utility's pid | measured on macOS 27.3 (as of 2026-11); macOS ships no `timeout` |
| BusyBox 1.37.0 `env`, `nice`, `nohup`, `timeout` | no, the command keeps the utility's pid, `timeout` included | measured in the shell matrix (Alpine) |
| FreeBSD and OpenBSD `env`, `nohup`, `nice` | no, `execvp` in place | FreeBSD usr.bin/env/env.c, usr.bin/nohup/nohup.c, usr.bin/nice/nice.c; OpenBSD usr.bin/env/env.c, nohup.c, nice.c (main branches, read 2026-11, source only, not run) |
| FreeBSD and OpenBSD `timeout` | yes, `fork` then `execvp` in the child | FreeBSD bin/timeout/timeout.c, OpenBSD usr.bin/timeout/timeout.c (read 2026-11, source only) |
| uutils coreutils `env`, `nice`, `nohup` | no, `execvp` or `Command::exec` in place on Unix | uutils src/uu/env/src/env.rs, nice/src/nice.rs, nohup/src/platform/unix.rs (main branch, read 2026-11, source only) |
| uutils coreutils `timeout` | yes, `Command::spawn` and a wait loop | uutils src/uu/timeout/src/timeout.rs (main branch, read 2026-11, source only) |

Three portability facts the lab does not need a table for.
`SHLVL` bookkeeping is not part of POSIX, so the `-1` adjustment is a bash behavior (zsh Src/exec.c also mentions `SHLVL` in its fake-exec path).
`$$` in a subshell names the invoked shell in every conforming shell, which is what makes the probe portable.
mksh's optimization depends on the text of the command: a `-c` string with a `C_QUOTE` character (for example `$`, `"`, `'`, `;`, `|`, `<`, `>`, `=`, `#`, a tab or a newline) is never a candidate (mksh main.c, main_init; sh.h, `C_QUOTE`).

## Worked example

[lab](../labs/05-the-fork-decision-and-exec-optimization/)

The probe is a three-line script that reports its own pid and its parent's pid.

```sh
#!/bin/sh
# Print this process's pid and its parent's pid, so a caller can count the forks between itself and
# this probe: "probe PID PPID".
printf 'probe %s %s\n' "$$" "$PPID"
```

Each scenario prints `top PID` (the shell's own pid, stable inside subshells) and then runs the probe once.
Comparing the two lines gives the number of forks.

Simplified excerpt of the lab's `scenario_code` and `depth_of` (diagnostics trimmed):

```bash
scenario_code() {
  local top='printf "top %s\n" "$$"'
  case $1 in
    tail) printf '%s; "$PROBE"\n' "$top" ;;
    notlast) printf '%s; "$PROBE"; :\n' "$top" ;;
    sub) printf '%s; ( "$PROBE" )\n' "$top" ;;
    comsub) printf '%s; echo "$("$PROBE")"\n' "$top" ;;
    exittrap) printf 'trap "echo trap-ran" EXIT; %s; "$PROBE"\n' "$top" ;;
  esac
}

depth_of() {
  run_lab_c "$(scenario_code "$1")"
  # parse "top T" and "probe P PP" out of $output, then:
  if [ "$pid" = "$top" ]; then DEPTH=0      # the shell exec'd the probe in place
  elif [ "$ppid" = "$top" ]; then DEPTH=1   # one fork
  else DEPTH=2; fi                          # two or more
}
```

The first test, simplified:

```bash
@test "the last command of a -c list takes over the shell only where the fork is elided" {
  case $(lab_shell_family) in
    bash)
      case $(lab_shell_version) in
        [34].* | 5.0*) want=1 ;;
        5.* | [6-9].*) want=0 ;;
      esac ;;
    dash) want=$(dash_elision_depth) ;;   # 1 for Debian's patched build, else 0
    zsh | zsh-sh | ksh93 | yash | busybox) want=0 ;;
    mksh | posh) want=1 ;;
  esac
  expect_depth tail "$want"
}
```

Expected output under bash 5.3 (captured from `LAB_SHELL=/opt/homebrew/bin/bash bats --tap fork-decision.bats` on the authoring machine, 2026-11-29; the `#` lines are the depth each scenario measured):

```text
1..11
# tail: depth 0 under bash 5.3.20(1)-release
ok 1 the last command of a -c list takes over the shell only where the fork is elided
# notlast: depth 1 under bash 5.3.20(1)-release
ok 2 a command that is not last always costs one fork
# exec: depth 0 under bash 5.3.20(1)-release
ok 3 the exec builtin never forks
# bg: depth 1 under bash 5.3.20(1)-release
ok 4 a background command costs exactly one fork
# and: depth 0 under bash 5.3.20(1)-release
ok 5 the right side of && takes over the shell where the fork is elided
# sub: depth 1 under bash 5.3.20(1)-release
ok 6 a subshell around one command costs one fork in bash and none in shells that exec the subshell itself
# redir: depth 1 under bash 5.3.20(1)-release
ok 7 a redirection on the last command blocks the elision in bash and yash but not in dash, zsh, ksh93 or BusyBox
# comsub: depth 1 under bash 5.3.20(1)-release
ok 8 the last command of a command substitution takes over the substitution's subshell
# exittrap: depth 1 under bash 5.3.20(1)-release
ok 9 an EXIT trap keeps the shell alive, and the trap still runs after the command
ok 10 a missing last command is 127 and a non-executable one is 126, even where the shell execs it in place
ok 11 a last command without a shebang is still run as a script by the shell
```

The lab's `dash_elision_depth` expects depth 1 from Debian's patched dash in tests 1, 5, 6 and 7, and test 7 expects depth 1 from yash; all 11 tests passed once each under Debian's dash 0.5.12-12, Alpine's dash 0.5.12-r3 and yash 2.58.1 in the shell matrix (2026-11-29).

## Pitfalls

> [!warning] The EXIT trap that never runs after `exec`
> Trigger: a wrapper script sets `trap 'rm -rf "$tmp"' EXIT`, then finishes with `exec ./server "$tmp"` to "save a process".
> Symptom: the temp directory is never removed, because `execve` replaces the shell and the `EXIT` action only runs "before the shell terminates" (POSIX.1-2024 XCU 2.15, exit); a research run confirmed that the trap is silent after `exec` in bash 5.3.20 and 3.2.57, dash 0.5.12, zsh 5.9, and ksh93u+ 2012.
> Fix: do not `exec` when a trap owns cleanup; run the server as a child and `wait`, or give the server the cleanup duty, or use a supervisor.
> The implicit tail optimization is safe here because every shell in the lab keeps the fork when an `EXIT` trap is set (lab, `exittrap` scenario).

> [!warning] Assuming the process tree is stable across versions
> Trigger: monitoring, `pgrep -f`, a pidfile written with `$$`, or a signal sent to `$!` or to the wrapper pid, written against bash 5.0 and run on 5.1+ (or the reverse).
> Symptom: `ps` shows the command where a shell used to be; `sh -c 'cmd1; cmd2'` makes `$$` name `cmd2`'s process in bash 5.1+, upstream dash, zsh, ksh93, yash and BusyBox ash, and the shell's pid in Debian's dash, mksh, posh and bash 5.0 and older (shell matrix for all but bash 5.0, bash-5.1 NEWS for that); the lab's `tail` scenario shows both outcomes.
> The same `sh -c` therefore gives a different process tree on Debian (`sh` is the patched dash) and on Alpine (`sh` is BusyBox ash), with no shell version change at all.
> The signal target changes: a `SIGTERM` sent to the wrapper pid reaches the command when the shell replaced itself, and reaches only a waiting shell otherwise (see [[Signal-Propagation-to-Children]]).
> Fix: if the tree matters, make it explicit with `exec`, or with a trailing command you control; never infer it from the version.

> [!warning] Appending `; :` or `; exit` to a wrapper
> Trigger: adding a trailing `:`, `true`, `exit $?`, or a `time` prefix to the last command "to keep the exit status".
> Symptom: the elision turns off, the shell stays resident as an extra process, and `SHLVL` accounting changes (research run: `env -u SHLVL bash -c 'bash -c "echo \$SHLVL"'` prints 1 in bash 5.1.0 and 5.3.15 and 2 in bash 3.2.57; adding `; :` makes it 2 everywhere).
> Fix: the status of the last command is already the status of `-c`; delete the trailer, or use `exec` explicitly.

> [!warning] `-c` optimization does not apply to script files
> Trigger: expecting the last line of `./deploy.sh` to be exec'd in place because the same text passed to `bash -c` is.
> Symptom: the script's last command still forks, because `parse_and_execute` only elides when the whole text has been consumed (`*bash_input.location.string == '\0'`), which a streamed file cannot promise (bash-5.3 builtins/evalstring.c, should_suppress_fork).
> Fix: end the script with an explicit `exec` if you need the exec semantics.

> [!warning] A redirection or `!` on the last command costs a process
> Trigger: `bash -c 'cmd >out'` or `sh -c '! cmd'`.
> Symptom: the redirection gives depth 1 in bash and yash where upstream dash, zsh, ksh93 and BusyBox ash give depth 0 (lab, `redir` scenario; shell matrix for yash and BusyBox); `should_optimize_fork` rejects `command->redirects` and `CMD_INVERT_RETURN`, and yash execs in place only when `savefd == NULL` (yash exec.c).
> The `!` gave depth 1 in every shell of the research run (bash 3.2.57, 5.1.0 and 5.3.15, dash 0.5.12, zsh 5.9, ksh93u+ 2012) and of the shell matrix (bash 5.2.37, ksh93u+m 1.0.10, yash 2.58.1, BusyBox ash 1.37.0, mksh, posh), because the shell must invert the status after the command returns.
> Fix: none needed for correctness; use `exec cmd >out` if the process count matters.

> [!warning] Fork failure retries stall for up to 15 seconds
> Trigger: the user is at `RLIMIT_NPROC` (or memory is tight) and a script forks.
> Symptom: `bash: fork: retry: Resource temporarily unavailable`, then pauses of 1, 2, 4 and 8 seconds, then `fork: Resource temporarily unavailable` and status 126 (bash-5.3 jobs.c, make_child; jobs.h, FORKSLEEP_MAX); the elided tail command is immune because it never forks.
> Fix: find the process leak (see [[Resource-Limits-and-ulimit]] and [[Zombies-and-Orphans]]); do not widen the retry.

> [!warning] Elision does not rescue an exec failure
> Trigger: the last command fails at `execve` (missing file, no execute bit, `E2BIG`).
> Symptom: the shell exits with 127 or 126 inside the same process, with the same diagnostic text it would print from a child (lab, 127 and 126 test); the exit status is the same, but a debugger attached to the shell pid sees the failure in the shell itself.
> Fix: none; this is the semantics POSIX specifies for the last command (POSIX.1-2024 XCU 2.9.1.6).

## Security and robustness

- **Pids as identity.** An exec'd-in-place command keeps the shell's pid, cgroup, session, and controlling terminal (execve(2) keeps all process attributes except those listed there), so a pidfile or audit record written by the wrapper continues to name the live process.
  A forked command has a new pid, and a wrapper that records `$$` records a shell that may outlive or die before it.
- **Descriptors and environment.** The elision does not change which descriptors or environment variables the command inherits; the fork path and the in-place path call the same `shell_execve` with the same `export_env`.
  The leak surface for descriptors above 2 without `FD_CLOEXEC` is the same, and POSIX leaves it unspecified for the `exec` builtin (POSIX.1-2024 XCU 2.15, exec); see [[Close-on-Exec-and-Descriptor-Inheritance]].
- **Failure atomicity.** An elided command that cannot be exec'd terminates the shell right there, and in a `-c` string that is the end of the program anyway.
  The forked path returns the status to a shell that may continue; do not write recovery code after a tail command in a `-c` string and assume it runs.
- **Resource exhaustion.** Because every elided command is one process instead of two, a shell-heavy workload under `RLIMIT_NPROC` fails later and more gracefully with the optimization, and the 15-second retry loop makes the failure mode a hang rather than an error (see the pitfall above).
- **Untrusted input.** The optimization is not a security boundary, and `bash -c "$input"` is exactly as injectable with or without it; use `exec` only on a path you resolved yourself and quote it (see [[The-exec-Builtin]]).
- **Multi-threaded callers.** After `fork` in a multi-threaded process the child may only call async-signal-safe functions until it execs (POSIX.1-2024, fork); a shell is single-threaded, so this is the reason the in-process fork path is safe in a shell and risky in a library that embeds one (see [[Async-Signal-Safety]]).

## The principal's view

The decision a staff-plus engineer makes is between three ways to run the last step of a wrapper: let the shell elide it, write `exec` explicitly, or do not use a shell wrapper at all.

- **Write `exec` when you mean it.** The optimization is unspecified by POSIX, differs by shell and by version, and is silently disabled by a trap, a redirection, a `time`, or a `!`.
  `exec` is specified, portable, and says what you intend; the cost is that it disables the `EXIT` trap, so it belongs at the end of a wrapper whose cleanup is somebody else's job.
- **Never depend on the elision.** Use it as a free performance gift and as a debugging fact, not as a design input.
  The downside of depending on it is a process tree and pid semantics that change across a bash upgrade (5.0 to 5.1 is a real boundary, as the lab shows).
- **Cost it before you chase it.** One elided fork is small enough that a 500-iteration loop on this machine could not resolve it from the 9 to 13 ms that a `bash -c` launch costs (one-off run, 2026-11-29); it matters when something launches shells at a high rate (`find -exec sh -c`, `xargs sh -c`, test harnesses), and almost nowhere else.
  Measure with a harness (see [[Measuring-with-hyperfine]]) before and after, and prefer fewer shell launches to cleverer shell launches.
- **When to use another tool.** If the job is to start many short processes per second, a shell is the wrong dispatcher: use `xargs -P`, a compiled launcher with `posix_spawn` or `vfork` (see [[Posix-Spawn-and-Vfork]]), or a language runtime with a process pool.
  If the job is supervising one long process, use a real supervisor, not a shell that happens to exec.

## Interview questions

> [!question] L5: What does the `exec` builtin do in a script, and what happens to an `EXIT` trap set earlier?
>
> > [!success]- Answer
> > `exec cmd` replaces the shell process with `cmd` using `execve`, so the pid stays the same and no child is created (POSIX.1-2024 XCU 2.9.1.6).
> > The shell never gets to run its `EXIT` trap, because the trap runs "before the shell terminates" and the shell no longer exists.
> > In bash, dash, zsh and ksh93 the trap output is absent after `exec /usr/bin/true` (rechecked on the macOS host with bash 3.2.57 and 5.3.20, dash 0.5.13.5, zsh 5.9 and ksh93u+ 2012, 2026-11-29).
> >
> > Follow-up: How do you get cleanup and still hand the pid to the server?

> [!question] L5: Predict the output on bash 5.3 and on bash 3.2: `env -u SHLVL bash -c 'bash -c "echo \$SHLVL"'`.
>
> > [!success]- Answer
> > Bash 5.3 prints 1, and bash 3.2 prints 2.
> > In 5.3 the inner `bash -c` is the tail command, so the outer shell skips the fork, decrements `SHLVL` to compensate (`adjust_shell_level(-1)` in `execute_disk_command`), and the inner bash increments it back to 1.
> > In 3.2 the inner bash is a forked child of a shell that already set `SHLVL` to 1, so it prints 2; with a trailing `; :` both versions print 2.
> >
> > Follow-up: Why is the decrement needed at all?

> [!question] L5: Find the bug that leaves the temp directory behind in this script.
>
> ```sh
> #!/bin/sh
> tmp=$(mktemp -d)
> trap 'rm -rf "$tmp"' EXIT
> prepare "$tmp"
> exec ./server --state "$tmp"
> ```
>
> > [!success]- Answer
> > The `exec` replaces the shell with `./server`, so the `EXIT` trap never runs and `$tmp` is never removed.
> > Remove the `exec`: then the shell forks `./server`, waits, and runs the trap when the server exits.
> > Or have the server delete its own state directory, or hand the cleanup to a supervisor.
> > Note that the same script without `exec` is safe even where the shell would otherwise elide the fork, because a set trap disables the elision.
> >
> > Follow-up: What changes if the script is started with `bash -c` and the last command is `./server` with no `exec`?

> [!question] L6: Why does `bash -c 'cmd'` skip the fork but a script whose last line is `cmd` does not?
>
> > [!success]- Answer
> > The decision requires knowing the command is the last one, and bash encodes that as `*bash_input.location.string == '\0'` after parsing, meaning the input string is fully consumed (bash-5.3 builtins/evalstring.c, `should_suppress_fork`).
> > A script is read incrementally from a file descriptor, so bash cannot know a command is last until it reads EOF, and by then the command would already have run.
> > The same reasoning applies to stdin.
> >
> > Follow-up: Which other bash input mode has the whole text in memory, and does it get the optimization?

> [!question] L6: Why is the elision decision made at run time for `A; cmd` and not when the line is parsed?
>
> > [!success]- Answer
> > Because `A` may install a trap, and a trap forbids the elision.
> > Bash marks the right operand `CMD_TRY_OPTIMIZING` at parse time and calls `optimize_connection_fork` from `execute_connection` after the first operand has run, so `should_optimize_fork` sees the traps that exist then (bash-5.3 execute_cmd.c, execute_connection).
> > A parse-time decision would miss `bash -c 'trap "echo bye" EXIT; cmd'` and lose the trap.
> >
> > Follow-up: Why does `A; B && C` not get the optimization on `C`?

> [!question] L6: Which of `( cmd )` and `cmd` at the end of a `-c` string forks in bash, and in dash, and why do they differ?
>
> > [!success]- Answer
> > In bash, `( cmd )` costs one fork, because the subshell is always a real process and the optimization only removes the inner fork (`execute_in_subshell` marks `cmd` `CMD_NO_FORK`); bare `cmd` costs zero in 5.1+.
> > In upstream dash, both cost zero, because `evalsubshell` skips the subshell fork too when `EV_EXIT` is set and no traps exist (`!backgnd && flags & EV_EXIT && !have_traps()`).
> > The lab's `sub` scenario shows depth 1 for bash and depth 0 for upstream dash, zsh and ksh93.
> > Debian's dash is the exception: its patch 0004 never sets `EV_EXIT` for `-c`, so both forms cost one fork there (shell matrix).
> >
> > Follow-up: Why can dash skip the subshell fork without changing semantics?

> [!question] L6: A colleague says `trap '' INT` before the last command disables the optimization; is that right?
>
> > [!success]- Answer
> > No for the shells examined.
> > dash counts only non-empty trap actions in `trapcnt` and BusyBox sets `may_have_traps` only `if (action[0])`, and in a research run bash 5.3.15, dash 0.5.12, zsh 5.9 and ksh93u+ still exec the probe in place with `trap "" INT` set; so did bash 5.2.37, ksh93u+m 1.0.10, yash 2.58.1 and BusyBox ash 1.37.0 in the shell matrix.
> > An ignored signal needs no shell code after the command, and `SIG_IGN` is inherited across `execve` (execve(2): only caught signals reset to default).
> > A non-empty trap action does disable it, as the lab's `exittrap` scenario shows for `EXIT`.
> >
> > Follow-up: What would break if the shell elided the fork with a handler trap set?

> [!question] L7: What do you change, in order, when 100,000 `sh -c "$step"` launches per minute from a CI runner show up as process creation in a profile?
>
> > [!success]- Answer
> > First measure where the time goes: `bash` startup (9 to 13 ms per launch in the one-off run) dwarfs one fork, which that run could not even resolve from noise, so the biggest win is fewer shell launches, for example batching steps or using `dash` as `sh`.
> > Second, make the tail command exec explicitly (`exec cmd`) in wrappers that own no cleanup, which removes one process and one `wait` per step without depending on a version.
> > Third, if the launcher is a program rather than a shell, use `posix_spawn` or `vfork` plus `exec`, which POSIX defines as equivalent to `fork` plus `exec` without copying the address space (see [[Posix-Spawn-and-Vfork]]).
> > Do not rely on bash 5.1's elision, because a trap, a redirection or an older `/bin/bash` on the runner disables it, and on a Debian runner `sh` is a dash patched never to elide.
> >
> > Follow-up: How would you prove that a given change removed a process rather than moved it?

> [!question] L7: What invariants must any fork elision preserve, and which implementations break which?
>
> > [!success]- Answer
> > The shell must preserve: the `EXIT` trap running after the last command (POSIX.1-2024 XCU 2.15), the exit status mapping (126 and 127 for exec failures), `$$` naming the invoked shell, the fd table and signal dispositions the command would have had, status inversion by `!`, and the reporting of `time`.
> > Every implementation read here refuses the elision when an `EXIT` action exists (bash `should_optimize_fork`, dash `have_traps`, BusyBox `may_have_traps`, zsh `nsigtrapped`, yash `any_trap_set`, mksh by restricting itself to a single simple command).
> > bash and yash refuse for `!` (`CMD_INVERT_RETURN`, `!p->pl_neg`), and in the research run and the shell matrix dash, zsh, ksh93 and BusyBox ash also kept the fork for `!`.
> > bash and yash refuse on a plain redirection; yash's source shows why, since it execs in place only when `savefd == NULL`, that is, when no descriptor was saved for undoing the redirection (yash exec.c); bash's reason is likely the same (an inference, its source gives none), while upstream dash, zsh, ksh93 and BusyBox ash redirect in the process that is about to exec.
> > An incorrect implementation would be visible as a lost `EXIT` trap or a wrong status, which the lab checks with the `exittrap`, 127 and 126 tests.
> >
> > Follow-up: Is it ever valid to elide the fork for a command inside a `while` loop body?

> [!question] L7: Why does bash keep a `fork` retry loop with exponential sleep, and what does it imply for scripts under `RLIMIT_NPROC`?
>
> > [!success]- Answer
> > `fork` returns `EAGAIN` when the per-user process limit is reached or kernel resources are short, and often transiently, because children are about to exit; bash reaps finished children with `waitchld`, prints `fork: retry`, and sleeps 1, 2, 4, 8 seconds (`forksleep` doubles while below `FORKSLEEP_MAX` = 16) before giving up with status 126 (bash-5.3 jobs.c, make_child).
> > The implication is that a fork-heavy script at its limit does not fail fast: it stalls for up to 15 seconds per failed fork, which looks like a hang.
> > Commands the shell exec's in place (tail elision, `exec`) never enter this loop.
> >
> > Follow-up: What would you monitor to catch a process leak before the limit?

## Related

Prerequisites: [[Command-Execution-in-execute_cmd-c]]

Next: [[Job-Table-and-SIGCHLD]]

See also: [[Deferred-Traps-and-Signal-Safety]], [[Variable-Contexts-and-Exported-Functions]], [[Command-Hashing]], [[How-to-Write-a-Shell]], [[Processes-fork-exec-and-wait]], [[Posix-Spawn-and-Vfork]], [[The-exec-Builtin]], [[Subshells-and-the-Execution-Environment]], [[Command-Substitution]], [[Traps-and-EXIT]], [[Fork-Avoidance]]

## Further reading

- POSIX.1-2024 XCU 2.9.1.6 Non-built-in Utility Execution, 2.13 Shell Execution Environment, and 2.15 (`exec`, `trap`): the behavior any elision must preserve, https://pubs.opengroup.org/onlinepubs/9799919799/utilities/V3_chap02.html
- POSIX.1-2024 `sh`: `-c` is defined "as if" by `system()`, https://pubs.opengroup.org/onlinepubs/9799919799/utilities/sh.html
- POSIX.1-2024 `posix_spawn`: the standardized fork-plus-exec for programs that launch processes, https://pubs.opengroup.org/onlinepubs/9799919799/functions/posix_spawn.html
- bash-5.3 `builtins/evalstring.c` (`should_optimize_fork`, `should_suppress_fork`, `optimize_connection_fork`, `optimize_subshell_command`, `optimize_shell_function`) and `execute_cmd.c` (`execute_simple_command`, `execute_disk_command`, `shell_execve`): the whole mechanism in about 300 lines, https://mirrors.kernel.org/gnu/bash/bash-5.3.tar.gz
- bash-5.3 `NEWS` (items under bash-5.1 and bash-4.4): dates the version boundaries, same tarball.
- dash `src/eval.c` (`evalstring`, `evalcommand`, `evalsubshell`) and `src/trap.c` (`trapcmd`): the `EV_EXIT` design, https://git.kernel.org/pub/scm/utils/dash/dash.git
- mksh `main.c` and `exec.c` (`SF_MAYEXEC`, `DOTCOMEXEC`, `XEXEC`): the narrowest implementation, https://github.com/MirBSD/mksh
- zsh `Src/exec.c` (`execcmd_exec`, "fake exec"): the clearest written statement of the conditions, https://github.com/zsh-users/zsh
- Linux man-pages `fork(2)`, `vfork(2)`, `execve(2)`: costs, rationale, and which process attributes survive, https://man7.org/linux/man-pages/man2/execve.2.html
