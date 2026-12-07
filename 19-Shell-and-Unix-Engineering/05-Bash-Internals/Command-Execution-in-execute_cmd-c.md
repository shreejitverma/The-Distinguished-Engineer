---
type: concept
track: [sde, distinguished]
level:
status: solid
last_reviewed:
sources:
  - "https://ftpmirror.gnu.org/bash/bash-5.3.tar.gz"
  - "https://pubs.opengroup.org/onlinepubs/9799919799/utilities/V3_chap02.html"
  - "https://pubs.opengroup.org/onlinepubs/9799919799/utilities/command.html"
  - "https://raw.githubusercontent.com/tklauser/dash/master/src/eval.c"
  - "https://raw.githubusercontent.com/tklauser/dash/master/src/exec.c"
  - "https://raw.githubusercontent.com/torvalds/linux/master/fs/binfmt_script.c"
  - "https://raw.githubusercontent.com/torvalds/linux/master/include/uapi/linux/binfmts.h"
  - "https://man7.org/linux/man-pages/man2/execve.2.html"
  - "https://mywiki.wooledge.org/BashFAQ/024"
  - "https://zsh.sourceforge.io/Doc/Release/Shell-Grammar.html"
  - "https://services.nvd.nist.gov/rest/json/cves/2.0?cveId=CVE-2014-6271"
---

# Command Execution in execute_cmd.c

> [!summary] Claim
> Bash runs a parsed command by walking its tree in `execute_cmd.c`, deciding per node whether to fork before any word is expanded, resolving a simple command as function, then builtin, then hash table and `PATH`, and finishing in `execve(2)` with a fallback that makes the child re-enter the shell on the file.

Part of [Bash Internals](README.md) in [Shell and Unix Engineering](../README.md).

## TL;DR

- Mechanism: `execute_command` calls `execute_command_internal`, which switches on the node type (`cm_simple`, `cm_connection`, `cm_for`, ...); a simple command is expanded, resolved, and then run in place (function, builtin) or in a child (`make_child` plus `shell_execve`), all with `longjmp` as the only non-local exit.
- Rule: the fork happens before expansion for any command that is a pipeline element or asynchronous, so `x=1` in `echo a | x=1` cannot touch the parent, and every redirection of an external command is performed in the child after the fork.
- Trap: `set -e` is implemented by a `CMD_IGNORE_RETURN` flag pushed down the tree, so a function called from `if f`, `f || true`, or `f && g` runs with errexit off for its whole body.
- Portability fact: bash, dash, zsh, and ksh93 agree on the 126/127 ladder but not on the corners: a missing `#!` interpreter is 126 in bash 3.2 and 5.3 but 127 in bash 5.2, and 127 in dash, zsh, and ksh93u+, and the last element of a pipeline runs in the current shell only in ksh93, native zsh, and bash with `lastpipe`.
- When not to use it: do not lean on any behavior this note marks "unspecified" or "bash only" (assignment persistence after a function, `command_not_found_handle`, `lastpipe`, function-over-special-builtin) in a script that must run under `sh`; and do not write a hot loop of external commands when a builtin or a single `awk` does the job.

## Mental model

```mermaid
flowchart TD
    A["execute_command<br/>fd_bitmap, unwind frame"] --> B["execute_command_internal<br/>switch on command->type"]
    B -->|"cm_subshell, async,<br/>or compound with a pipe"| C["make_child<br/>execute_in_subshell"]
    B -->|"cm_connection"| D["execute_connection<br/>; && || & and execute_pipeline"]
    B -->|"cm_for, cm_while, cm_if,<br/>cm_case, cm_group"| E["loop, test, or case body<br/>re-enters execute_command"]
    B -->|"cm_simple"| F["execute_simple_command"]
    D --> B
    E --> B
    C --> B
    F --> G{"pipe or async?<br/>dofork"}
    G -->|"yes"| H["make_child BEFORE<br/>word expansion"]
    G -->|"no"| I["expand_words"]
    H --> I
    I -->|"no words left"| J["execute_null_command<br/>redirections only"]
    I -->|"function or builtin"| K["execute_builtin_or_function<br/>in this shell, redirections undone after"]
    I -->|"neither"| L["execute_disk_command<br/>search_for_command: hash, then PATH"]
    L --> M["child: signals reset,<br/>do_piping, redirections"]
    M --> N["shell_execve<br/>execve(2)"]
    N -->|"ENOEXEC and text file"| O["child re-enters the shell<br/>sh_longjmp subshell_top_level"]
    N -->|"ENOENT, EACCES, E2BIG"| P["status 127 or 126<br/>message from the child"]
```

Every arrow into `execute_command_internal` is a recursive call, so a compound command is just a node whose body is another tree handed back to the same switch.
A node that needs its own process (a `( list )`, an `&` list, a compound command at either end of a pipe) is forked first and then re-dispatched in the child with the flag that asked for the fork cleared, which is what prevents the "infinite loop of executions" the source comments warn about.
A simple command takes the left branch at `dofork` only when it is part of a pipeline or asynchronous, so that expansion and assignment side effects land in the child; otherwise it expands in the current shell, and only then discovers whether it is a function, a builtin, or a program.
The disk branch is the only one that always ends in `execve`; the child gets its signals reset, its pipe ends dup'ed onto 0 and 1, and its redirections applied before `shell_execve`, and an `ENOEXEC` result makes the child become a new shell reading that file instead of failing.

## How it works

### 1. Entry, the unwind stack, and non-local control

`execute_command` allocates an `fd_bitmap` of `FD_BITMAP_DEFAULT_SIZE` (32) entries, pushes an unwind frame so the bitmap is freed on any `longjmp`, and calls `execute_command_internal(command, 0, NO_PIPE, NO_PIPE, bitmap)` `(bash-5.3 execute_cmd.c, execute_command)`.
`NO_PIPE` is -1 and `REDIRECT_BOTH` is -2 `(bash-5.3 shell.h)`.
Bash has no exceptions: `break`, `continue`, `return`, `exit`, a failed `set -e`, and a fatal expansion error all travel by `longjmp`, and every frame that owns a resource (redirections, fifos, temporary environment, function context) registers an unwind-protect so the jump releases it `(bash-5.3 execute_cmd.c, begin_unwind_frame and add_unwind_protect calls throughout)`.
`break` and `continue` are the exception: they set the counters `breaking` and `continuing`, and `execute_command_internal` returns immediately while either is non-zero, so loops unwind by returning, not by jumping.
`read_but_dont_execute` (`set -n`) makes the same early return, which is why `bash -n` runs nothing but still parses everything.

### 2. The dispatcher: execute_command_internal

The function runs, in this order `(bash-5.3 execute_cmd.c, execute_command_internal)`:

1. Return `last_command_exit_value` if `breaking`, `continuing`, or `read_but_dont_execute`; return success for a null command.
2. `run_pending_traps()`: this is where a trap whose signal arrived earlier actually runs, between commands (see [[Deferred-Traps-and-Signal-Safety]]).
3. Record `currently_executing_command`, read `invert` from `CMD_INVERT_RETURN` (the `!` prefix), and, if `set -e` is on and the status will be inverted, set `CMD_IGNORE_RETURN` so a failing inverted command cannot exit the shell.
4. If the node is a `cm_subshell` with `CMD_NO_FORK`, or a coprocess, hand off to `execute_in_subshell` or `execute_coproc`.
5. Decide whether this node needs a subshell: it is a `( ... )`, or carries `CMD_WANT_SUBSHELL` or `CMD_FORCE_SUBSHELL`, or it is a shell control structure (`for`, `while`, `if`, `case`, `{ }`, a function definition, `((`, `[[`, `select`) with a pipe on either side or `asynchronous` set.
6. If so, `make_child` (the printed command text becomes the job's name), and in the child `execute_in_subshell` runs the node and the caller calls `sh_exit` or `subshell_exit`; in the parent, an output pipe means "return and let the last element be waited for", asynchronous means `DESCRIBE_PID` and a status of 0 (POSIX 2013 2.9.3.1 is quoted in the source), and otherwise `wait_for(paren_pid)` supplies the status.
7. Otherwise perform the node's own redirections with `do_redirections(command->redirects, RX_ACTIVE|RX_UNDOABLE)`; a failure becomes `EXECUTION_FAILURE`, runs the ERR trap, and exits under `set -e` only when nothing is inverted, ignored, or piped.
8. `switch (command->type)`: `cm_simple` calls `execute_simple_command` and then, if a child was forked, `wait_for(last_made_pid)`; the loop and conditional types call their executors; `cm_group` for `{ ...; }` simply recurses on the body (and forces a subshell only when asynchronous); `cm_connection` calls `execute_connection`; `((`, `[[`, and function definitions share one case, and the first two also set `PIPESTATUS`.
9. Undo the redirections, invert the status if asked, store `last_command_exit_value`, and `run_pending_traps()` once more.

The flags that steer all this live in `command.h`: `CMD_WANT_SUBSHELL` 0x01, `CMD_FORCE_SUBSHELL` 0x02, `CMD_INVERT_RETURN` 0x04, `CMD_IGNORE_RETURN` 0x08, `CMD_NO_FUNCTIONS` 0x10, `CMD_INHIBIT_EXPANSION` 0x20, `CMD_TIME_PIPELINE` 0x80, `CMD_COMMAND_BUILTIN` 0x0800, `CMD_TRY_OPTIMIZING` 0x8000 `(bash-5.3 command.h)`.
`CMD_NO_FORK` and `CMD_TRY_OPTIMIZING` are the hooks for the exec optimization; their policy (`optimize_subshell_command`, `optimize_connection_fork`, `should_optimize_fork`) is the subject of [[The-Fork-Decision-and-Exec-Optimization]] and is not repeated here.

### 3. errexit is a flag, not a mode

POSIX says that with `-e` the shell exits when a command fails, except for a non-last pipeline element, the compound list after `while`, `until`, `if`, or `elif`, a pipeline beginning with `!`, and any command of an AND-OR list other than the last `(POSIX.1-2024 XCU 2.15 set, option -e)`.
Bash implements the exceptions by marking nodes `CMD_IGNORE_RETURN` before they run, and every executor copies the mark to its children: `execute_while_or_until` sets it on the loop test, `execute_if_command` sets it on the `if` test, `execute_connection` sets it on the left side of `&&` and `||` and on both sides of `;` when the whole list is ignored, and `execute_function` copies it onto the function body `(bash-5.3 execute_cmd.c, execute_if_command, execute_while_or_until, execute_connection, execute_function)`.
The exit itself is `jump_to_top_level(ERREXIT)`, taken after a simple command, a pipeline, a subshell, a redirection failure, or a compound command whose status is non-zero and whose `CMD_IGNORE_RETURN` bit is clear `(bash-5.3 execute_cmd.c, execute_command_internal and execute_connection)`.
This is why the function `f() { false; echo reached; }` prints `reached` under `if f` and under `f || true` but never under a bare `f`: the flag is a property of the call site that the body inherits, not of the function.
Dash does the same job with a flag word instead of a node field: `evaltree` passes `EV_TESTED` to the test of an `if`, to the left side of `AND` and `OR` nodes, and to `NNOT`, and only `NCMD`, `NSUBSHELL`, `NBACKGND`, and `NPIPE` set `checkexit = ~flags & EV_TESTED`, which is then compared with `eflag` `(dash src/eval.c, evaltree)`.
Both designs have the same corner: the status of a function body is decided by the call site, which no static analysis of the function can see.

### 4. Connections: lists, AND-OR, and asynchronous

`execute_connection` switches on the connector `(bash-5.3 execute_cmd.c, execute_connection)`:

- `;` and newline: run `first` through `execute_command` (a fresh `fd_bitmap`, so its redirections and fifos are scoped), then call `optimize_connection_fork`, then run `second`.
- `&&` and `||`: if `asynchronous`, force a subshell for the whole list; otherwise run `first` with `CMD_IGNORE_RETURN` and run `second` only when the status matches the connector.
  This is POSIX `(POSIX.1-2024 XCU 2.9.3)`: the two operators have equal precedence and associate left.
- `&`: mark `first` with `CMD_AMPERSAND`, and when there is no job control (or the shell is itself a subshell) and the input is not already redirected, mark it `CMD_STDIN_REDIR`, so its stdin becomes `/dev/null` `(bash-5.3 execute_cmd.c, execute_connection and async_redirect_stdin)`; then run `second` in the foreground.
  The status of the `&` list is 0, as POSIX requires `(POSIX.1-2024 XCU 2.9.3.1)`.
- `|`: `execute_pipeline`, below.

### 5. Pipelines

POSIX only requires that the shell connect each stdout to the next stdin "as if by creating a pipe", wait for the last command, and take the status from the last command, or from the rightmost failure when `pipefail` is on `(POSIX.1-2024 XCU 2.9.2)`.
`execute_pipeline` walks the left-leaning chain of `|` connections iteratively and, for each one `(bash-5.3 execute_cmd.c, execute_pipeline)`:

1. Blocks `SIGCHLD` with `BLOCK_CHILD` so a child that dies instantly cannot be reaped before it is entered in the job.
2. Calls `pipe(2)`; on failure it kills the half-built pipeline and `throw_to_top_level`.
3. Builds a new `fd_bitmap` (size `fildes[0] + 8` if the read end is beyond the old size) with the read end marked.
   The source comment explains why: with close-on-exec, the read end would stay open in the writer and no `SIGPIPE` could ever arrive, so each child closes the bitmap's descriptors after the fork.
4. Runs the left command with `pipe_in = prev`, `pipe_out = fildes[1]`, then closes `prev` and `fildes[1]` in the parent.

The rightmost command is executed last with `pipe_out = NO_PIPE`, and its `wait_for(last_made_pid)` waits for the whole job, which is how the pipeline status is produced.
Under `shopt -s lastpipe` with job control off and a synchronous pipeline, the parent instead moves its stdin to a high descriptor (`move_to_high_fd`), `do_piping`s the pipe onto fd 0, runs the last element in the current shell, restores stdin, and waits for the other elements by pid; with `pipefail` the final status is `exec_result | lstdin` `(bash-5.3 execute_cmd.c, execute_pipeline)`.
The `lastpipe` option arrived in bash 4.2 `(bash-5.3 NEWS, section "bash-4.2 since bash-4.1", item t)`; the lab proves it with `BASHPID`: the last element reports the parent's pid and a middle element reports a different one.
That behavior is the default, not an option, in ksh88, ksh93, and zsh, and not in mksh or other pdksh derivatives `(BashFAQ/024)`; the lab measured zsh and ksh93u+ as running `echo x | read -r v` in the current shell and `zsh --emulate sh` as not.

### 6. The simple command

`execute_simple_command` is where POSIX 2.9.1 lives `(bash-5.3 execute_cmd.c, execute_simple_command)`; the numbered steps below follow the code.

1. Build the printed command (`print_simple_command`), then run the DEBUG trap (in `debugging_mode`, a non-zero trap status skips the command).
2. `dofork = pipe_in != NO_PIPE || pipe_out != NO_PIPE || async`, except for an asynchronous command outside a pipeline whose first word begins with `%` (such as `%2 &`), which must resume the job with `bg` instead of forking.
   If `dofork`, call `maybe_make_export_env` and `make_child` now, before expansion; the child sets `subshell_environment = SUBSHELL_FORK|SUBSHELL_IGNTRAP` (plus `SUBSHELL_PIPE` and `SUBSHELL_ASYNC` as they apply), closes the bitmap's descriptors, and `do_piping`s.
   The parent returns, closing its pipe ends, and keeps `$?` unchanged for non-final pipeline elements.
3. `fix_assignment_words` and `fix_arrayref_words` mark the arguments of declaration utilities (`export`, `declare`, `local`) so their `name=value` words get assignment expansion without splitting or globbing, as POSIX 2.9.1.1 requires `(POSIX.1-2024 XCU 2.9.1.1)`.
4. `expand_words` runs all the expansions (see [[Word-Expansion-in-subst-c]]); `comsub_ignore_return` carries `CMD_IGNORE_RETURN` into command substitutions.
5. If no words remain (a word such as an unset `$v` expanded to nothing, or the command was only assignments and redirections), call `execute_null_command` and finish; see section 7.
6. Look the name up.
   In POSIX mode, `find_special_builtin` is tried first and `builtin_is_special` is set.
   Otherwise (and in POSIX mode when no special builtin matched) `find_function` is tried, and only when it fails does `find_shell_builtin` run; in POSIX mode a name containing a slash (`absolute_program`) is never looked up as a function.
   In the default mode a function therefore shadows even a special builtin, which the lab asserts (test "a function named like a special builtin ..."): `eval() { echo FUNC; }; eval x` prints `FUNC` in default bash, in zsh (both modes), and in BusyBox ash, while dash reports `Bad function name` and ksh93 reports `invalid function name`.
   mksh, yash, and posh accept the definition but find the special builtin first, so `eval x` runs `x` and the status is 127.
   In POSIX mode bash 4.4 and later refuse to define the function (`` `eval': is a special builtin ``, status 2, and the non-interactive shell exits), while bash 3.2 (macOS `/bin/sh`) accepts it and, like mksh, runs the builtin; the lab asserts both whenever the shell under test is bash started as `sh`.
7. The `command` builtin is peeled off in a loop with `check_command_builtin`, which accepts only `command [-p] [--] name`; the flags it sets are `CMD_COMMAND_BUILTIN`, `CMD_NO_FUNCTIONS`, and, for `-p`, `CMD_STDPATH`.
   This is why `command` can suppress function lookup `(POSIX.1-2024 utilities/command)` without a fork.
8. The last word is remembered for `$_`, and job-control special cases run: a `%job` word becomes `fg` or `bg`, and with `auto_resume` set a bare word may resume a stopped job by name.
9. Function or builtin: if the command is already in a forked child (`already_forked`), the child resets signal handlers, applies `setup_async_signals` when asynchronous, and calls `execute_subshell_builtin_or_function`, which never returns; otherwise call `execute_builtin_or_function` in this shell.
10. Neither: `execute_disk_command`.
11. Finally `bind_lastarg` sets `_`, and the unwind frame disposes of the words.

The ordering matches POSIX 2.9.1.4 except where it must not: POSIX says special builtins are found before functions, the table of "unspecified" names (`alloc`, `autoload`, `bind`, `declare`, `local`, `shopt`, `source`, `typeset`, ...) is open to extension, and a function that implements a standard utility is only found through the `PATH` search `(POSIX.1-2024 XCU 2.9.1.4)`.
Bash's default order (function before special builtin) is a documented deviation that POSIX mode removes.
dash resolves in two `find_command` passes: the first, with `DO_REGBLTIN`, stops before the `PATH` search, so it can only return a function or a builtin, which is what lets `evalcommand` detect special builtins and `exec` and peel off `command`; the second, with `DO_ERR`, does the full lookup including the `PATH` `(dash src/eval.c, evalcommand; src/exec.c, find_command)`.

### 7. Commands with no command name

`execute_null_command` covers `> file`, `x=1`, and `$(cmd)` alone.
If any redirection is `{var}>` (`REDIR_VARASSIGN`), targets fd 0, or targets bash's own input, or if there is a pipe or `&`, it forks a child, does the piping and redirections there, and exits `0` or `1`.
Otherwise the redirections are done in the current shell and immediately undone; the status is 1 if they failed, the status of the last command substitution if one ran, and 0 otherwise `(bash-5.3 execute_cmd.c, execute_null_command)`.
That matches POSIX 2.9.1.3 `(POSIX.1-2024 XCU 2.9.1.3)`, which also says the redirections are performed in a subshell environment.
zsh differs when a redirection is present: `$(exit 6) >/dev/null` reports 0 in native zsh and in `zsh --emulate sh`, and 6 in every other measured shell.

### 8. Builtins and functions in the current shell

`execute_builtin_or_function` first performs the redirections with `RX_ACTIVE|RX_UNDOABLE`, which records an undo list; a failure returns `EX_REDIRFAIL` (259) without running the builtin.
`exec` is the one builtin whose redirections are never undone (the code swaps in `exec_redirection_undo_list`), and it is the only reason that list exists.
It then calls `execute_builtin` or `execute_function`, flushes stdout, and undoes the redirections `(bash-5.3 execute_cmd.c, execute_builtin_or_function)`.

`execute_builtin` handles the temporary environment and the recursion limits `(bash-5.3 execute_cmd.c, execute_builtin)`:

- For `source`, `eval`, `unset`, and `mapfile` (and `fc` and `read` with readline), a temporary environment is pushed as a `VC_BLTNENV` scope, because those builtins run other commands that must see the assignment.
- `eval` and `source` increment `evalnest` and `sourcenest` and compare them with `evalnest_max` and `sourcenest_max`; the compile-time defaults are 0, meaning no limit `(bash-5.3 config-top.h, EVALNEST_MAX and SOURCENEST_MAX)`.
- When `eval`, `source`, or `command` runs under `CMD_IGNORE_RETURN`, bash switches errexit and the ERR trap off around the call, because `parse_and_execute` would otherwise exit on the inner failure.

`execute_function` is the function-call machinery `(bash-5.3 execute_cmd.c, execute_function)`:

- `FUNCNEST`, when greater than 0, bounds `funcnest`; exceeding it prints `maximum function nesting level exceeded (N)`, runs the unwind protects, and `jump_to_top_level(DISCARD)`, which aborts the whole command line (measured on the host, not part of the lab: status 1 and no further output from `bash -c 'FUNCNEST=3; f() { f; }; f; echo st=$?'` in bash 5.3).
  By default bash imposes no limit `(bash-5.3 doc/bash.1, FUNCNEST)`, and in the same probe (also not part of the lab) bash 3.2 and dash, which have no such limit (bash 3.2 ignores `FUNCNEST`), died of the unbounded recursion with status 139.
- It copies the stored `COMMAND` tree (`copy_command`), pushes a variable context (`push_context`), saves and restores line numbers, `return_catch`, `loop_level`, and the getopts state (`OPTIND`) with unwind protects, and pushes `FUNCNAME`, `BASH_SOURCE`, and `BASH_LINENO`.
- DEBUG and RETURN traps are removed inside the function unless `functrace` is set or the function has the trace attribute, and the ERR trap is removed unless `errtrace` is set.
- `remember_args(words->next, 1)` swaps the positional parameters; `$0` is untouched, as POSIX 2.9.5 requires `(POSIX.1-2024 XCU 2.9.5)`.
- `setjmp_nosigs(return_catch)` is the target of `return`; the body runs with `execute_command_internal(fc, 0, NO_PIPE, NO_PIPE, fds_to_close)`.

Whether an assignment that precedes a function call (`X=1 f`) survives the call is explicitly unspecified `(POSIX.1-2024 XCU 2.9.1.2)`.
Measured: gone in default bash (3.2 through 5.3), in bash 5.1, 5.2, and 5.3 in POSIX mode, in dash, and in native zsh; kept in `zsh --emulate sh`, ksh93u+, and bash 3.2 and 4.4 in POSIX mode.
The lab asserts the cells for bash, native zsh, dash, `zsh --emulate sh`, and ksh93, including the POSIX-mode bash cell whenever the shell under test is bash started as `sh` (macOS `/bin/sh` is bash 3.2); bash 5.0 was not measured.
For a special builtin, POSIX requires the assignment to persist `(POSIX.1-2024 XCU 2.9.1.2)`; bash does so only in POSIX mode (`merge_temporary_env` after a special builtin when `posixly_correct`), and native zsh and default bash do not.

### 9. External commands: execute_disk_command

The header comment lists the steps: fork, connect pipes, look up the command, do redirections, `execve`, and fall back to script interpretation `(bash-5.3 execute_cmd.c, execute_disk_command)`.
The real order is slightly different, and the differences matter:

1. `search_for_command(pathname, CMDSRCH_HASH|...)` runs in the parent, because the hash table lives there (the source comment: "the filename hashing stuff has to take place up here, in the parent").
   See [[Command-Hashing]].
2. If the fork is being optimized away (`CMD_NO_FORK` with no pipes), bash calls `adjust_shell_level(-1)`, because the `exec` it is about to do replaces the shell, and `SHLVL` goes down as it would for the `exec` builtin.
3. `put_command_name_into_env` sets `_` in the child's environment; `maybe_make_export_env` rebuilds `export_env` if the temporary environment changed.
4. `make_child` forks (unless no-fork); in the child: `reset_terminating_signals`, `restore_original_signals` (the traps are cancelled), `setup_async_signals` for `&` (SIGINT and SIGQUIT to `SIG_IGN` when job control is off), `close_fd_bitmap`, `do_piping`, and only then the command's own redirections.
   Because redirections happen after the fork, a failed redirection exits the child with `EXECUTION_FAILURE`, and the "command not found" message is already subject to them; the source comment says the child is made before the existence check "since we want the error messages to be redirected".
5. If `command` is null (not found), the child looks for a function named `command_not_found_handle`; if it exists it runs it with the original words as arguments and exits with its status, else it prints `NAME: command not found` and exits 127 (`EX_NOTFOUND`) `(bash-5.3 execute_cmd.c, execute_disk_command; doc/bash.1, COMMAND EXECUTION)`.
   Because the handler runs in the forked child, assignments it makes are lost; a manual probe (not part of the lab) showed `BASHPID` inside the handler differing from the shell's.
6. Otherwise `exit(shell_execve(command, args, export_env))`.
   `argv[0]` is the word as the user typed it, not the resolved path, which is also what POSIX specifies (`arg0` set to the command name) `(POSIX.1-2024 XCU 2.9.1.6)`; the lab's C probe reports `argv0=probe`.

### 10. shell_execve: the end of the road

`shell_execve` calls `execve(command, args, env)`; on return it inspects `errno` `(bash-5.3 execute_cmd.c, shell_execve)`:

| `errno` | What bash does | Status |
| --- | --- | --- |
| `ENOEXEC` | reads up to 128 bytes (`HASH_BANG_BUFSIZ`); an empty file returns success; `check_binary_file` on the sample prints `cannot execute binary file` | 126 (`EX_BINARY_FILE`) for a binary |
| `ENOEXEC`, text | `reset_parser`, `initialize_subshell`, replace `args[0]` with `shell_name`, then `sh_longjmp(subshell_top_level, 1)`: the child re-enters `main` as a new shell on the file | the script's own |
| `ENOENT` and the file starts with `#!` | `sys_error("%s: %s: %s", command, interp, "bad interpreter")`; a trailing carriage return in the interpreter is printed as `^M` | 126 (`EX_NOEXEC`); 127 in bash 5.2, see below |
| `ENOENT`, no `#!` | `cannot execute: required file not found` | 127 (`EX_NOTFOUND`) |
| directory | `Is a directory` | 126 |
| `E2BIG`, `ENOMEM` | `file_error` (for example `Argument list too long`) | 126 |
| `EACCES` and other errors | `file_error` (for example `Permission denied`) | 126 |

The code first sets `last_command_exit_value = (i == ENOENT) ? EX_NOTFOUND : EX_NOEXEC`, so every error except a missing file is 126, and then returns `EX_NOEXEC` explicitly for the bad-interpreter case, which is why bash 3.2 and 5.3 report 126 for a missing interpreter while dash (whose `shellexec` maps `ENOENT` to 127 `(dash src/exec.c, shellexec)`), zsh, and ksh93u+ report 127; the lab asserts both.
The `bad interpreter` branch was restored between 5.2 and 5.3-alpha: "Fixed the message printed when the shell gets ENOENT from execve: specific message about a bad interpreter before the generic error message" `(bash-5.3 CHANGES, section 5.2-release to 5.3-alpha, item i)`.
In bash 5.2 the generic `ENOENT` message wins, so a missing interpreter (including a CRLF `#!/bin/sh` line) prints `cannot execute: required file not found` and returns 127, in default and POSIX mode alike (measured in the shell matrix with bash 5.2.37 on Debian 13 and Alpine 3.22); bash 3.2 and 5.3 print `bad interpreter` and return 126 (measured on macOS).

POSIX describes the same fallback in prose: on `ENOEXEC` the shell "shall execute a command equivalent to having a shell invoked with the pathname ... as its first operand", may apply a heuristic (for example a NUL byte before the first newline in a fixed-length prefix) to refuse binaries, and then exits 126 `(POSIX.1-2024 XCU 2.9.1.6)`.
Bash re-enters itself; dash re-executes `_PATH_BSHELL` (`/bin/sh`) with `argv` shifted `(dash src/exec.c, tryexec)`; so on macOS, where `/bin/sh` is bash 3.2 in POSIX mode, a hand probe of a shebang-less file run from dash printed `ran:bash` (the lab asserts only that it runs), and on Debian the same file would run under dash.

On the kernel side, the `#!` line is parsed by `load_script` in `fs/binfmt_script.c`, not by the shell, whenever the kernel supports it `(Linux fs/binfmt_script.c, load_script)`.
The buffer is `BINPRM_BUF_SIZE` 256 bytes `(Linux include/uapi/linux/binfmts.h)`; the code requires a newline, or a space, tab, or NUL after the interpreter, so a truncated interpreter path is refused with `ENOEXEC`, and one optional argument is passed as a single string.
The per-string limit is `MAX_ARG_STRLEN` (32 pages, 128 KiB with 4 KiB pages), the total of `argv` and `envp` is limited to one quarter of `RLIMIT_STACK` (floor 32 pages, ceiling 3/4 of `_STK_LIM`, 8 MiB), and `E2BIG` is the error `(Linux man-pages execve(2), "Limits on size of arguments and environment", ERRORS)`.
The shell has no say in any of those limits; it only translates `E2BIG` into a message and 126 (zsh translates it into 127, measured).

### 11. The subshell child

`execute_in_subshell` runs only in a freshly forked child `(bash-5.3 execute_cmd.c, execute_in_subshell)`.
It increments `subshell_level`, clears `login_shell` and `interactive`, resets `loop_level` to 0 (so `break` in a subshell cannot reach the parent's loop, per the POSIX interpretation 842 that the source comment cites), sets `subshell_environment` to `SUBSHELL_PAREN` (a `( list )`) or to `SUBSHELL_ASYNC`, `SUBSHELL_PIPE`, `SUBSHELL_COPROC` as appropriate, resets signal handlers without freeing the trap strings (`SUBSHELL_RESETTRAP` frees them lazily on the first `trap` call), calls `setup_async_signals` for `&`, forgets all jobs (`without_job_control`), closes the `fd_bitmap`, pipes, redirects stdin from `/dev/null` for an asynchronous list that has no stdin redirection, and then runs the body with its own `setjmp` for `exit` and `return`.
A user subshell (`( list )`) runs an EXIT trap set inside it itself (`run_exit_trap` at the end of `execute_in_subshell`); a `{ ...; }` group that is only a forced subshell (`{ ...; } &`, or a group at either end of a pipe) has it run by the caller through `subshell_exit` `(bash-5.3 execute_cmd.c, execute_command_internal)`.
Which subshells skip the fork is decided before this function is called, and that decision is the next note, [[The-Fork-Decision-and-Exec-Optimization]]; the variable scoping of the temporary environment and of exported functions is [[Variable-Contexts-and-Exported-Functions]]; the job table that `wait_for` consults is [[Job-Table-and-SIGCHLD]].

### 12. Compound commands

- `for` (`execute_for_command`): the word list is expanded once, up front, with `expand_words_no_vars`, before the loop variable is bound; the lab asserts that reassigning the list inside the body does not change the iteration.
  Each iteration runs the DEBUG trap, binds the variable (through a nameref if it is one), and calls `execute_command` on the body; `breaking` and `continuing` are decremented after each pass.
- `while` and `until` (`execute_while_or_until`): the test has `CMD_IGNORE_RETURN` set; the status is that of the last body command, and 0 if the body never ran, matching POSIX 2.9.4.5 and the lab's `loop never-ran-status` and `loop body-status` lines.
- `if` (`execute_if_command`): the test is ignored for errexit; the status is that of the executed branch; an `if` with no executed branch yields 0.
- `case` (`execute_case_command`): the subject is expanded with `expand_word_leave_quoted` and dequoted without word splitting, each pattern is expanded the same way, and the match is `strmatch` with `FNMATCH_EXTFLAG|FNMATCH_IGNCASE`; the clause flags `CASEPAT_FALLTHROUGH` and `CASEPAT_TESTNEXT` implement the bash `;&` and `;;&` terminators `(bash-5.3 execute_cmd.c, execute_case_command)`.
- Function definition (`execute_intern_function`): the name is checked with `valid_function_word`; in POSIX mode a special builtin name is rejected with status 2 (`EX_BADUSAGE`) and a non-interactive shell exits; a readonly function cannot be redefined.
  None of the body is expanded at definition time, as POSIX 2.9.5 requires `(POSIX.1-2024 XCU 2.9.5)`.

### 13. Where this note stops

The parse tree that `execute_command` receives is built by [[The-Bash-Parser]] and [[The-Bash-Lexer-and-Here-Documents]]; the words are expanded by [[Word-Expansion-in-subst-c]]; the hash table is [[Command-Hashing]]; the `fork` elision and the `-c` last-command `exec` are [[The-Fork-Decision-and-Exec-Optimization]]; and the build of the binary these source names come from is [[Building-Bash-from-Source]].
To step through this code in a debugger, see [[Debugging-Bash-with-lldb]]; to write the same dispatcher yourself, see [[How-to-Write-a-Shell]].

## Numbers and limits

| Quantity | Value | Source |
| --- | --- | --- |
| `fd_bitmap` default size | 32 descriptors | `(bash-5.3 execute_cmd.c, FD_BITMAP_DEFAULT_SIZE)` |
| Pipeline bitmap growth | `fildes[0] + 8` when the read end is beyond the old size | `(bash-5.3 execute_cmd.c, execute_pipeline)` |
| Bytes read to classify a non-executable file | 128 (`HASH_BANG_BUFSIZ`) | `(bash-5.3 execute_cmd.c, shell_execve)` |
| Exit status for command not found / not executable | 127 / 126 | `(POSIX.1-2024 XCU 2.8.2)`; `EX_NOTFOUND`, `EX_NOEXEC` in `(bash-5.3 shell.h)` |
| Internal-only statuses above 256 | `EX_BADSYNTAX` 257, `EX_USAGE` 258, `EX_REDIRFAIL` 259, `EX_BADASSIGN` 260, `EX_EXPFAIL` 261, `EX_DISKFALLBACK` 262, `EX_UTILERROR` 263 | `(bash-5.3 shell.h)`; mapped to 1 or 2 by `builtin_status` |
| `eval` and `source` nesting limits | 0 (none) by default | `(bash-5.3 config-top.h, EVALNEST_MAX, SOURCENEST_MAX)` |
| `FUNCNEST` | unset, no limit | `(bash-5.3 doc/bash.1, FUNCNEST)` |
| Exit status after a fatal signal | 128+N in most shells, 256+N in ksh93 (271 for `SIGTERM`), 384+N in yash (399) | shell matrix 2026-10; lab test "a child killed by SIGTERM" |
| Kernel `#!` line buffer | 256 bytes | `(Linux include/uapi/linux/binfmts.h, BINPRM_BUF_SIZE)` (as of 2026-11) |
| Single `argv` or `envp` string | 32 pages = 131072 bytes with 4 KiB pages | `(Linux man-pages execve(2))` |
| Total `argv`+`envp` on Linux | 1/4 of `RLIMIT_STACK`, floor 32 pages, ceiling 3/4 of 8 MiB | `(Linux man-pages execve(2))` |
| `getconf ARG_MAX` | 1048576 | measured here, macOS 27.3 arm64, 2026-11-29 |
| Cost of one `:` (builtin) | 2.5 us | measured here (one run of 2000 iterations, bash 5.3.15, macOS arm64, `EPOCHREALTIME`) |
| Cost of one call of an empty function | 3.4 us | same run |
| Cost of one `/usr/bin/true` (fork plus exec) | 2131.5 us | same run |
| Cost of one `( : )` (fork, no exec) | 1015.8 us | same run |
| Cost of one `/usr/bin/true \| /usr/bin/true` | 2522.7 us | same run |

The timing rows are one unreplicated run on a loaded laptop, with no warm-up control; read them as an order-of-magnitude statement (a builtin or function is roughly three orders of magnitude cheaper than a process), not as a benchmark.
The fork-versus-exec split (a `( : )` costs about half of a fork-plus-exec) is a measured property of this macOS host; Linux numbers are different, and [[The-Fork-Decision-and-Exec-Optimization]] is the right place to measure them.

## Portability

Rows are shells; every cell is either asserted by a lab test (the shell matrix decides the ones not run on this host) or cited.
"Measured" means I ran the lab test on this host (macOS 27.3 arm64, 2026-11-29) with bash 5.3.15, bash 3.2.57, dash (Homebrew), zsh 5.9, and ksh93u+ 2012-08-01.
"Spec" means the lab asserts the value POSIX requires and I could not run that shell here; the shell matrix is the judge.

| Shell | `X=1 :` persists | `#!` interpreter missing | Last pipe element in current shell | Redirect error on `:` ends the shell | Async stdin | Async `SIGINT` and `SIGQUIT` | Fatal-signal status |
| --- | --- | --- | --- | --- | --- | --- | --- |
| POSIX sh | yes `(POSIX.1-2024 XCU 2.9.1.2)` | 127 or 126 not specified for this case; 127 for "not found" `(XCU 2.8.2)` | either `(XCU 2.13)` | yes `(XCU 2.8.1)` | `/dev/null` without job control `(XCU 2.9.3.1)` | ignored `(XCU 2.12)` | greater than 128 `(XCU 2.8.2)` |
| macOS bash 3.2 (`bash`) | no, yes as `/bin/sh` (POSIX mode, measured) | 126 (measured; bash 5.2.37 on Debian and Alpine gives 127, measured in the shell matrix) | no (measured, no `lastpipe`) | no, yes as `/bin/sh` (POSIX mode, measured) | `/dev/null` (measured) | ignored (shell matrix, bash) | 143 (measured) |
| bash 5.3 | no, yes under `--posix` (measured) | 126 (measured) | no, yes with `lastpipe` (measured) | no, yes under `--posix` (measured) | `/dev/null` (measured) | ignored (measured) | 143 (measured) |
| zsh 5.9 native | no (measured) | 127 (measured) | yes (measured) | no (measured) | inherited, not `/dev/null` (measured) | ignored (shell matrix) | 143 (measured) |
| zsh `--emulate sh` | yes (measured) | 127 (measured) | no (measured) | yes (measured) | inherited, not `/dev/null` (measured) | ignored (shell matrix) | 143 (measured) |
| dash | yes (measured) | 127 (measured) | no (measured) | yes (measured) | `/dev/null` (measured) | ignored (shell matrix) | 143 (measured) |
| ksh93u+ 2012 | yes (measured) | 127 (measured) | yes (measured) | yes (measured) | `/dev/null` (measured) | ignored (shell matrix) | 271 (measured) |
| mksh | yes (spec) | 126, also for a CRLF `#!` line (shell matrix) | no `(BashFAQ/024)` | yes (spec) | `/dev/null` (spec) | ignored in R59 2025, default in R59 2020 (shell matrix) | 143 (shell matrix) |
| yash | yes (spec) | 127 (spec) | no (spec; BashFAQ/024 names only ksh88, ksh93, zsh, and bash 4.2 lastpipe as exceptions) | no, yes with `-o posix` (shell matrix, 2.58.1; status 2) | `/dev/null` (spec) | ignored (shell matrix) | 399 (shell matrix) |
| posh | yes (spec) | 1, as for every `execve` failure but `EACCES` once the file is found (shell matrix) | no (spec; same BashFAQ/024 list) | yes (spec) | `/dev/null` (spec) | default, not ignored (shell matrix) | 143 (shell matrix) |
| BusyBox ash | yes (spec) | 127 (spec) | no (spec; same BashFAQ/024 list) | yes (spec) | `/dev/null` (spec) | ignored (shell matrix) | 143 (shell matrix) |

Other measured facts that fit no column:

- `command_not_found_handle` is invoked by bash 4 and later with the full command line and its return status kept; bash 3.2, dash, zsh, mksh, yash, posh, and ksh93u+ 2012 print their own message and return 127 (measured).
  BusyBox ash 1.37 also calls the function, but with the command name as its only argument, and the status is 127 whatever the handler returns (measured in both matrix images).
  zsh's analogous hook has a different name.
  ksh93u+m was not measured and the lab accepts either answer there.
- A shebang-less executable text file runs under the caller itself in bash (the lab asserts `ran:bash` for bash) and in ksh93u+, and under `/bin/sh` in dash and in zsh (both modes) (measured: `ran:bash` on macOS because `/bin/sh` is bash 3.2).
  An empty executable file exits 0 everywhere measured.
- A binary file with the execute bit: 126 in bash, both zsh modes, and ksh93u+ (measured), and 126 from dash on macOS only because its `/bin/sh` fallback is bash 3.2 there; the lab asserts 126 for bash and zsh and only "not 0" for the other shells, whose answer depends on the fallback.
- `E2BIG`: 126 in bash, dash, and ksh93u+; 127 in both zsh modes (measured); 1 in posh 0.14.1, which also returns 1 for a missing or CRLF `#!` interpreter (shell matrix).
- A function named like a special builtin: shadows it in bash default mode, in zsh (both modes), and in BusyBox ash; accepted but never reached in mksh, yash, posh, and bash 3.2 in POSIX mode, where the special builtin is found first; rejected in bash 4.4 and later in POSIX mode, dash, and ksh93 (all lab assertions, measured in the shell matrix).
- `$(exit 6) >/dev/null` leaves status 6 in bash, dash, and ksh93u+, and 0 in both zsh modes (measured).
- Utilities: the lab runs no GNU, BSD, BusyBox, or uutils utility whose behavior matters except `/bin/sh` (identity differs per host, see above), `head`, and `tr` for building the 2000000-byte payload; the C probe is the only compiled program.

## Worked example

The lab is [lab](../labs/05-command-execution-in-execute_cmd-c/).
`walk.sh` is the whole program; it creates a scratch `PATH` directory with one external `probe_cmd`, a non-executable file, and a file whose `#!` names `/nonexistent/interp`, and prints one computed line per decision.
This is a simplified excerpt (the file also covers pipelines, assignments, redirections, errexit, and loops):

```sh
probe_cmd() { printf FUNC; }
r=$(probe_cmd)
printf 'order function-over-path: %s\n' "$r"
r=$(command probe_cmd)
printf 'order command-bypass: %s\n' "$r"
unset -f probe_cmd
r=$(probe_cmd)
printf 'order path-after-unset: %s\n' "$r"

{ "$dir/data"; } 2>/dev/null
printf 'status not-executable: %s\n' "$?"
{ "$dir/badinterp"; } 2>/dev/null
printf 'status bad-interpreter: %s\n' "$?"

body() {
  false
  printf reached
}
out=$(
  set -e
  if body; then :; fi
)
printf 'errexit if-context: [%s]\n' "$out"
```

`probe.c` is a short C program that prints what the external command inherited: its `argv[0]`, `argc`, the variable `X`, whether fd 0 is `/dev/null`, and the dispositions of `SIGINT` and `SIGQUIT`.
`execution.bats` has 22 tests; each asserts exact values per shell family, and a test that cannot name the shell fails with `*) false`.

Output captured from `bash 5.3.15` (macOS arm64, 2026-11-29), which the lab asserts:

```text
order function-over-path: FUNC
order command-bypass: PATH
order path-after-unset: PATH
status not-found: 127
status not-executable: 126
status directory: 126
status bad-interpreter: 126
status comsub-only: 5
status comsub-with-redirect: 6
pipeline status: 0 1
pipeline pipefail: 1
pipeline last-in-current-shell: no
assignment special-builtin-persists: no
assignment function-sees: 1
assignment function-persists: no
redirect special-builtin-error-continues: yes
redirect regular-builtin-error-continues: yes
errexit if-context: [reached]
errexit or-context: [reached]
errexit plain-context: []
loop for-expands-once: abc
loop never-ran-status: 0
loop body-status: 3
```

The same file under the other measured shells differs on these lines only:

| Line | dash | zsh 5.9 native | ksh93u+ 2012 |
| --- | --- | --- | --- |
| `status bad-interpreter` | 127 | 127 | 127 |
| `status comsub-with-redirect` | 6 | 0 | 6 |
| `pipeline last-in-current-shell` | no | yes | yes |
| `assignment special-builtin-persists` | yes | no | yes |
| `assignment function-persists` | no | no | yes |
| `redirect special-builtin-error-continues` | no | yes | no |

And the C probe, started in a pipeline so that its stdin is a pipe, in the foreground and with `&`:

```text
foreground:  argv0=/path/probe argc=1 X=- stdin=other  sigint=dfl sigquit=dfl
async, bash: argv0=/path/probe argc=1 X=- stdin=devnull sigint=ign sigquit=ign
async, zsh:  argv0=/path/probe argc=1 X=- stdin=other  sigint=ign sigquit=ign
```

The first line was captured from the probe run directly in a pipe; the async lines are what the lab test asserts and what the manual runs of `cat &` showed for the two shells (`cat` read nothing under bash and dash, and printed the piped data under zsh).

## Pitfalls

> [!warning] errexit does not see inside a function called from a tested context
> Trigger: `set -e; f() { false; echo reached; }; if f; then :; fi`, or `f || true`, or `f && g`.
> Symptom: `reached` prints and the function's later commands run, in every shell measured (bash 5.3, bash 3.2, dash, zsh, ksh93u+); the safety net is silently off for the whole body.
> Cause: `CMD_IGNORE_RETURN` is set on the call site and copied into the body `(bash-5.3 execute_cmd.c, execute_function and execute_if_command)`; dash passes `EV_TESTED` the same way `(dash src/eval.c, evaltree)`; POSIX specifies it `(POSIX.1-2024 XCU 2.15 set, option -e)`.
> Fix: do not combine `set -e` with functions called in conditions; test explicit statuses (`f || return`) or run the body in a subshell whose own tested context you control.

> [!warning] The 126 versus 127 split for a missing interpreter
> Trigger: a script whose `#!` names a missing interpreter, most often a CRLF file (`#!/bin/sh` followed by a carriage return) or a path that exists on the developer's machine only.
> Symptom: bash 3.2 and 5.3 print `file: /bin/sh^M: bad interpreter: No such file or directory` and return 126; bash 5.2 prints `file: cannot execute: required file not found` and returns 127; zsh prints `bad interpreter: INTERP: no such file or directory` (measured with a missing `/nonexistent/interp`) but returns 127; dash and ksh93u+ print `not found` and return 127; mksh R59 returns 126; posh 0.14.1 prints `No such file or directory` and returns 1 (shell matrix); so a wrapper that treats 127 as "dependency missing" and 126 as "permission" classifies the same defect differently by shell and even by bash version.
> Cause: `shell_execve` returns `EX_NOEXEC` explicitly for the bad-interpreter branch `(bash-5.3 execute_cmd.c, shell_execve)`, a branch bash 5.2 reaches only after its generic `ENOENT` path (`bash-5.3 CHANGES`, 5.3-alpha item i; 5.2.37 measured in the shell matrix); dash maps `ENOENT` to 127 in `shellexec` `(dash src/exec.c)`, and zsh and ksh93u+ were measured at 127.
> Fix: normalize line endings in CI, and in launchers branch on the message, not the number; where the number matters, test it under each target shell (the lab does).

> [!warning] Function names that shadow special builtins in default bash
> Trigger: `eval() { ...; }` or `cd() { ...; }` in a script run by bash outside POSIX mode.
> Symptom: the function replaces the builtin for the rest of the shell; under `bash --posix` (4.4 and later), dash, and ksh93 the definition is an error instead; under mksh, yash, posh, and bash 3.2 in POSIX mode it is accepted but silently never called; under `zsh --emulate sh` and BusyBox ash it shadows the builtin.
> Cause: `execute_simple_command` looks up special builtins first only when `posixly_correct` is set `(bash-5.3 execute_cmd.c, execute_simple_command)`; POSIX says the function name shall not be a special builtin `(POSIX.1-2024 XCU 2.9.5)`.
> Fix: wrap a builtin with a differently named function that calls `builtin NAME` or `command NAME`, and never override `eval`, `exec`, `set`, `.`, or `trap`.

> [!warning] A redirection error on a special builtin ends one shell and not another
> Trigger: `: > /read/only/path` or `exec 3< /missing` in a non-interactive script.
> Symptom: dash, ksh93u+, `bash --posix`, `yash -o posix`, and `zsh --emulate sh` terminate the script; default bash, default yash, and native zsh print the error and continue with the next line.
> Cause: `execute_builtin_or_function` returns `EX_REDIRFAIL`, and only `posixly_correct && builtin_is_special && interactive_shell == 0` converts it into `jump_to_top_level(ERREXIT)` `(bash-5.3 execute_cmd.c, execute_simple_command)`; POSIX requires the exit `(POSIX.1-2024 XCU 2.8.1)`.
> Fix: check the open explicitly (`exec 3< file || exit 1`) so the script's behavior does not depend on the shell.

> [!warning] A pipeline into `read` loses the variable
> Trigger: `printf 'x\n' | read -r v; echo "$v"`.
> Symptom: empty in bash, dash, and `zsh --emulate sh`; `x` in native zsh and ksh93.
> Cause: the last element is a forked child unless the shell chooses otherwise; POSIX allows both `(POSIX.1-2024 XCU 2.13)`, and bash only changes with `shopt -s lastpipe` and job control off `(bash-5.3 execute_cmd.c, execute_pipeline)`.
> Fix: use a here-document or process substitution (`read -r v <<EOF`), or `lastpipe` in a bash-only script; BashFAQ/024 catalogues the alternatives.

> [!warning] Asynchronous commands and stdin
> Trigger: `cmd &` inside a script whose stdin is a pipe or a file.
> Symptom: the background command reads `/dev/null` in bash, dash, and ksh93u+, but in zsh (native and `--emulate sh`) it inherits the script's stdin and can steal data meant for the next command.
> Cause: POSIX requires `/dev/null` "if, and only if, job control is disabled" `(POSIX.1-2024 XCU 2.9.3.1)`; bash implements it with `CMD_STDIN_REDIR` and `async_redirect_stdin` `(bash-5.3 execute_cmd.c, execute_connection and execute_in_subshell)`; zsh 5.9 does not (measured).
> Fix: always give a background command an explicit stdin (`cmd </dev/null &`).

> [!warning] `Argument list too long` is 126, not a not-found
> Trigger: `cmd "$huge"` or a `$(...)` that expands to megabytes, on Linux more than 128 KiB in one word.
> Symptom: `E2BIG` from `execve`; bash, dash, and ksh93u+ report 126; zsh reports 127.
> Cause: `shell_execve` classifies any `errno` other than `ENOENT` as 126 `(bash-5.3 execute_cmd.c, shell_execve)`; the limits are the kernel's `(Linux man-pages execve(2))`.
> Fix: stream through a file or `xargs`, and check for 126 and 127 separately.

> [!warning] A script with no `#!` runs under whatever the caller decides
> Trigger: an executable text file without a first line, run from another script.
> Symptom: bash runs it with bash (`BASH_VERSION` set); dash re-executes `/bin/sh`, which is bash 3.2 on macOS and dash on Debian, measured on macOS as `ran:bash`; behavior of the same file differs by host.
> Cause: POSIX only says "a shell" `(POSIX.1-2024 XCU 2.9.1.6)`; bash re-enters itself `(bash-5.3 execute_cmd.c, shell_execve)`, dash re-executes `_PATH_BSHELL` `(dash src/exec.c, tryexec)`.
> Fix: always write the `#!` line.

## Security and robustness

- The execution path runs whatever `PATH` finds first, so an attacker-controlled directory early in `PATH` (or a bare `.` or an empty element) is code execution; the hash table in [[Command-Hashing]] and `command -p` narrow it, and `-p` uses `CMD_STDPATH` to get a default path `(POSIX.1-2024 utilities/command)`.
- `CVE-2014-6271` (Shellshock) is an execution-path bug, not a lookup bug: bash through 4.3 processed trailing strings after a function definition in an environment variable, so setting an environment crossing a privilege boundary (the NVD entry names the OpenSSH `ForceCommand` feature, Apache `mod_cgi`, and DHCP clients) executed attacker code `(NVD CVE-2014-6271, published 2014-09-24)`.
  The import mechanism belongs to [[Variable-Contexts-and-Exported-Functions]]; the lesson for this note is that anything that evaluates a string in the shell is a call to `execute_command`.
- `command_not_found_handle` runs arbitrary shell code on every typo and in a forked child; do not define it in a login file for a privileged account, and do not let a package-hook handler (the usual `command-not-found` integration) run in scripts.
- `eval` and `source` are the two builtins that re-enter the dispatcher with new text; a nesting guard exists (`EVALNEST_MAX`, `SOURCENEST_MAX`) but is off by default `(bash-5.3 config-top.h)`, so untrusted recursive input needs an explicit limit, as does `FUNCNEST` for functions.
- Redirection errors, `E2BIG`, and missing interpreters are all statuses, and each shell chooses its own: a robust wrapper treats any non-zero as failure, logs the message, and does not infer the cause from 126 versus 127.
- The `-e` flag is not a reliability mechanism: it is disabled in every tested context and inside any function called from one (see the first pitfall), so critical cleanup belongs in an EXIT trap and explicit checks.
- A shell that runs a file as a script after `ENOEXEC` will interpret any text file with the execute bit as commands; bash screens binaries by `check_binary_file` on the first bytes, and POSIX permits the same heuristic `(POSIX.1-2024 XCU 2.9.1.6)`, but a text file that is merely misnamed will run.

## The principal's view

The decision is how much of this behavior a program may depend on.
The POSIX core (lookup order for ordinary names, the 126/127 ladder, last-command pipeline status, errexit exemptions, `command`, redirections of compound commands) is stable across every shell in the matrix and can be relied on in `sh` scripts.
Everything bash adds (function over special builtin, `command_not_found_handle`, `lastpipe`, `FUNCNEST`, `PIPESTATUS`, `coproc`, `;&`) is a reason to declare `#!/usr/bin/env bash` and a minimum version, because the 3.2 that macOS ships lacks `lastpipe` and the handler.
The trade-off of relying on shell internals is portability against expressiveness: a bash-only script can use arrays, `lastpipe`, and `FUNCNEST`, but it cannot run on dash-based containers without a bash install.
Use a different tool when the work is mostly process creation (a loop of thousands of external commands costs milliseconds each on the measured host; use `awk`, `xargs -P`, or a real language), when exit-status semantics must be exact (use `subprocess` with explicit `wait` status decoding, because the shell collapses signals and `E2BIG` into numbers that differ by implementation), or when the program must survive hostile input (a shell evaluates strings by design; move to an argv-array API that never builds a command line).
When writing a shell or a portable launcher, the sibling [[How-to-Write-a-Shell]] gives the minimal executor, and this note is the checklist of the places where a naive one diverges: fork-before-expansion, redirections after fork, the `ENOEXEC` fallback, and the errexit flag.

## Interview questions

> [!question] L5: What is the order in which bash resolves a simple command name, and how do you bypass each stage?
> > [!success]- Answer
> > Alias expansion happens at parse time; then a function, then a builtin, then the hash table and `PATH`; POSIX mode puts special builtins before functions.
> > `command name` suppresses function lookup, `builtin name` skips functions and aliases, a name with a slash skips the search, and `\name` or quoting skips alias expansion.
> > `command -v` and `type -a` report what would run without running it.
> > Follow-up: What does `command -v` print for a function, a regular builtin, and a program found in `PATH`?

> [!question] L5: What are the exit statuses for "command not found" and "found but not executable", and what is the status when a command is killed by `SIGTERM`?
> > [!success]- Answer
> > 127 and 126 `(POSIX.1-2024 XCU 2.8.2)`.
> > A signal death is 128 plus the signal number in most shells, so 143 for `SIGTERM`.
> > ksh93 uses 256 plus N (271) and yash 384 plus N (399), which is why `test "$?" -gt 128` is the portable check.
> > Follow-up: Which of these does a script see when `execve` returns `E2BIG`, and does the answer depend on the shell?

> [!question] L6: Predict the output under bash 5.3, `dash`, and native zsh: `set -e; f() { false; echo reached; }; if f; then echo then; fi; f || true; f; echo end`.
> > [!success]- Answer
> > The three shells agree: `reached`, `then`, `reached`, and then the script ends without printing `end`.
> > The first two calls run with errexit ignored because they are tested contexts, so `false` does not exit and `echo reached` runs.
> > The bare `f` runs with errexit active, so `false` exits the shell before the third `reached`.
> > In bash this is `CMD_IGNORE_RETURN` on the call site; in dash it is `EV_TESTED`.
> > Follow-up: What changes if `f` is run as `( f )`?

> [!question] L6: Why does `echo a | x=1` leave `x` unchanged but `x=1` alone changes it, in terms of what `execute_simple_command` does?
> > [!success]- Answer
> > A pipeline element has `pipe_in` or `pipe_out` set, so `dofork` is true and `make_child` runs before `expand_words`; the assignment is processed in the child and dies with it.
> > A bare assignment has no pipes, so there is no fork, the words are empty after expansion, and `execute_null_command` does the redirections and the assignment stays in the current shell.
> > Native zsh and ksh93 run the last pipeline element in the current shell, so there the assignment survives.
> > Follow-up: How would you observe the difference in the process tree with `BASHPID`?

> [!question] L6: Debug this script.
> It works when run as `bash deploy.sh` and fails with `bad interpreter: /bin/bash^M` (126) when run as `./deploy.sh`.
> Why, and why does `bash deploy.sh` work?
> > [!success]- Answer
> > The file has CRLF line endings, so the kernel parses the interpreter path as `/bin/bash` plus a carriage return, which does not exist, and `execve` returns `ENOENT`.
> > `shell_execve` sees `ENOENT`, the file is executable and starts with `#!`, and prints `bad interpreter` with the carriage return shown as `^M`, returning 126 (bash 3.2 and 5.3; bash 5.2 instead prints `cannot execute: required file not found` and returns 127, measured in the shell matrix).
> > `bash deploy.sh` never goes through the kernel's `#!` parser; bash reads the file directly, and a trailing carriage return is just whitespace on the other lines (most of the time).
> > Fix with `sed -i 's/\r$//'` or `dos2unix`, and add `.gitattributes` `eol=lf` for shell files.
> > Follow-up: What status would dash give for the same file, and what does that imply for a wrapper that tests for 127?

> [!question] L6: A function is defined as `eval() { echo hi; }`.
> What happens in bash, `bash --posix`, and dash?
> > [!success]- Answer
> > Default bash accepts it and later `eval x` calls the function, because `execute_simple_command` only looks for special builtins first when `posixly_correct` is set.
> > `bash --posix` (4.4 and later) rejects the definition with `` `eval': is a special builtin ``, dash reports `Bad function name`, and ksh93 reports `invalid function name`; bash 3.2 in POSIX mode accepts it but still runs the builtin.
> > POSIX says the function name shall not be a special built-in `(POSIX.1-2024 XCU 2.9.5)`.
> > Follow-up: How do you wrap `cd` portably so that your own function can call the original?

> [!question] L7+: Explain what bash does between `execve` returning `ENOEXEC` and the first command of the script running, and name two ways it differs from dash.
> > [!success]- Answer
> > In the forked child, `shell_execve` reads up to 128 bytes, returns success for an empty file, refuses a binary with `cannot execute binary file` (126), and otherwise calls `reset_parser`, `initialize_subshell` (drop aliases and job state, reset options, close the script fd, zero the function and `eval` depths), builds `args` with `shell_name` first, and `sh_longjmp`s to `subshell_top_level`, so the child re-enters `main` and reads the file as a new shell that inherits the parent's hash table.
> > Dash re-executes `_PATH_BSHELL` with the file as the argument, so the interpreter is `/bin/sh`, not dash itself, and its binary check is whatever that shell does.
> > The other difference: bash 5.3 prints a bad-interpreter message and returns 126 when the `#!` target is missing, dash returns 127 (and so does bash 5.2, measured in the shell matrix).
> > Follow-up: Why does the kernel's 256-byte `#!` limit make a very long interpreter path fail with `ENOEXEC`, and who then handles it?

> [!question] L7+: Why does bash fork before expanding words for a pipeline element, and what breaks if it expanded first?
> > [!success]- Answer
> > Expansion can have side effects in the current shell: `${x:=default}`, `$((i++))`, and assignments such as `x=1 cmd`.
> > In `a | b` both sides are separate execution environments `(POSIX.1-2024 XCU 2.13)`, so those effects must not reach the parent; forking first, then expanding, guarantees it.
> > Expanding first would apply the parent's side effects once and then fork, making `echo a | : "${x:=1}"` set `x` in the parent, which no POSIX shell allows for a forked element.
> > The source comment in `execute_simple_command` states exactly this reason.
> > Follow-up: What does the `lastpipe` option change about this, and why does it require job control to be off?

> [!question] L7+: Design question.
> You are writing a CI launcher that must report "tool missing" differently from "tool failed" for `tool` run through `sh -c`.
> What can you rely on, and what can you not?
> > [!success]- Answer
> > You can rely on 127 for "not found by `PATH` search" and 126 for "found but not executable" in every shell measured, since POSIX defines both `(POSIX.1-2024 XCU 2.8.2)`.
> > You cannot rely on a missing `#!` interpreter (126 versus 127), on `E2BIG` (126 versus 127 in zsh), or on `command_not_found_handle` being absent, since a user's bash may define one that returns anything.
> > Check for the tool first with `command -v tool` (specified by POSIX, no execution), and treat a non-zero status after a successful `command -v` as "failed".
> > Follow-up: Why is `which tool` the wrong check?

## Related

Prerequisites: [[Word-Expansion-in-subst-c]]

Next: [[The-Fork-Decision-and-Exec-Optimization]]

See also: [[The-Bash-Parser]], [[The-Bash-Lexer-and-Here-Documents]], [[Job-Table-and-SIGCHLD]], [[Deferred-Traps-and-Signal-Safety]], [[Variable-Contexts-and-Exported-Functions]], [[Command-Hashing]], [[Building-Bash-from-Source]], [[Debugging-Bash-with-lldb]], [[How-to-Write-a-Shell]]

## Further reading

- GNU bash 5.3 source, `execute_cmd.c`, `command.h`, `shell.h`, and `doc/bash.1` (release tarball): the primary source for every function named above; read `execute_command_internal`, `execute_simple_command`, and `shell_execve` in that order.
- POSIX.1-2024 XCU chapter 2 (Shell Command Language), sections 2.8 (exit status and errors), 2.9 (shell commands), 2.13 (execution environment), and 2.15 (special built-ins, `set`): the contract the code implements and the places it chooses to deviate.
- POSIX.1-2024 `command` utility page: the exact meaning of `-p`, `-v`, and `-V` and the suppression of function lookup.
- dash `src/eval.c` and `src/exec.c`: a 1,000-line evaluator with the same responsibilities, useful as a contrast (`EV_TESTED`, `EV_EXIT`, `tryexec`).
- Linux `fs/binfmt_script.c` and `include/uapi/linux/binfmts.h`: the `#!` parser that runs before any shell code and the 256-byte buffer it uses.
- Linux man-pages `execve(2)`: the source for `E2BIG`, `ENOEXEC`, the `argv` and `envp` size limits, and interpreter scripts.
- BashFAQ/024 (Greg's Wiki): which shells run the last pipeline element in the current shell, with the practical workarounds.
- NVD entry for CVE-2014-6271: the primary record of the Shellshock vulnerability and the contexts in which it was exploited.
