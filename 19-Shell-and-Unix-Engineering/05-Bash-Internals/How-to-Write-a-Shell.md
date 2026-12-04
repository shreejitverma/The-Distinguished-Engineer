---
type: concept
track: [sde, distinguished]
level:
status: solid
last_reviewed:
sources:
  - "https://pubs.opengroup.org/onlinepubs/9799919799/utilities/V3_chap02.html"
  - "https://pubs.opengroup.org/onlinepubs/9799919799/utilities/sh.html"
  - "https://pubs.opengroup.org/onlinepubs/9799919799/functions/exec.html"
  - "https://pubs.opengroup.org/onlinepubs/9799919799/basedefs/V1_chap08.html"
  - "https://ftpmirror.gnu.org/bash/bash-5.3.tar.gz"
  - "https://git.kernel.org/pub/scm/utils/dash/dash.git/plain/src/eval.c?h=v0.5.12"
  - "https://git.kernel.org/pub/scm/utils/dash/dash.git/plain/src/exec.c?h=v0.5.12"
  - "https://git.kernel.org/pub/scm/utils/dash/dash.git/plain/src/jobs.c?h=v0.5.12"
  - "https://git.kernel.org/pub/scm/utils/dash/dash.git/plain/src/input.c?h=v0.5.12"
  - "https://git.kernel.org/pub/scm/utils/dash/dash.git/plain/src/main.c?h=v0.5.12"
  - "https://git.kernel.org/pub/scm/utils/dash/dash.git/plain/src/parser.c?h=v0.5.12"
  - "https://git.kernel.org/pub/scm/utils/dash/dash.git/plain/src/redir.c?h=v0.5.12"
  - "https://git.kernel.org/pub/scm/utils/dash/dash.git/plain/src/input.c"
  - "https://git.kernel.org/pub/scm/utils/dash/dash.git/log/?qt=grep&q=read"
  - "https://raw.githubusercontent.com/zsh-users/zsh/master/Src/exec.c"
  - "https://raw.githubusercontent.com/MirBSD/mksh/master/exec.c"
  - "https://salsa.debian.org/clint/posh/-/raw/master/exec.c"
  - "https://raw.githubusercontent.com/mirror/busybox/master/shell/ash.c"
  - "https://magicant.github.io/yash/doc/exec.html"
  - "https://raw.githubusercontent.com/mit-pdos/xv6-public/master/sh.c"
  - "https://man7.org/linux/man-pages/man2/execve.2.html"
  - "https://man7.org/linux/man-pages/man2/wait.2.html"
  - "https://raw.githubusercontent.com/torvalds/linux/master/include/uapi/linux/binfmts.h"
  - "https://raw.githubusercontent.com/torvalds/linux/master/fs/binfmt_script.c"
  - "https://services.nvd.nist.gov/rest/json/cves/2.0?cveId=CVE-2014-6271"
---

# How to Write a Shell

> [!summary] Claim
> A shell is a read-parse-expand-execute loop built from `fork`, `execve`, `waitpid`, `pipe`, and `dup2`, and almost every surprising shell behavior follows from which of those steps runs in which process and in what order.

Part of [Bash Internals](README.md) in [Shell and Unix Engineering](../README.md).

## TL;DR

- Mechanism: read one complete command, parse it, expand it, then for each pipeline stage `fork`, wire the pipe ends with `dup2`, apply redirections, search `PATH`, and `execve`; the parent `waitpid`s and turns the wait status into `$?` (`(POSIX.1-2024 XCU 2.9.1.1, 2.9.2)`, `(bash-5.3 execute_cmd.c, execute_command_internal)`).
- Rule: anything that must change the shell itself (`cd`, `exit`, `export`, assignments with no command, `exec` redirections) runs in the shell process, and anything in a pipeline stage runs in a child whose changes vanish at exit (`(POSIX.1-2024 XCU 2.13)`).
- Trap: the parent must close its copies of every pipe end after each `fork`, or readers never see EOF and writers never get `SIGPIPE`, and the pipeline hangs (`(bash-5.3 execute_cmd.c, execute_pipeline)`).
- Portability fact: whether the last stage of a pipeline runs in the current shell, what `$?` is after a signal death (137, 265, or 393 for `SIGKILL`), and whether `sh -c 'a; b'` execs `b` all differ by shell, while the `126` and `127` statuses and the "no read-ahead from standard input" rule are fixed by the specification (`(POSIX.1-2024 XCU 2.8.2; sh, STDIN)`).
- When not to use it: do not write your own shell to run user commands or product features; spawn an `argv` array with `posix_spawn` or a subprocess API, and reuse an existing POSIX shell when users need a shell language.

## Mental model

```mermaid
flowchart TD
  IN["Input<br/>-c string, script file, or stdin<br/>read without read-ahead"] --> LEX["Lexer<br/>words keep their quotes<br/>until expansion"]
  LEX --> PARSE["Parser<br/>list > and-or > pipeline > command<br/>a complete command at a time"]
  PARSE --> ONE{"one command<br/>in the pipeline?"}
  ONE -- "builtin, or no command name" --> INSH["Run in the shell process<br/>save fds, redirect, run, restore"]
  ONE -- "external command" --> FORK1["fork"]
  ONE -- "more than one" --> PIPES["per stage: pipe, fork<br/>parent closes its copies"]
  FORK1 --> CHILD["Child<br/>dup2 pipe ends, expand,<br/>redirect, search PATH, execve"]
  PIPES --> CHILD
  CHILD -- "execve fails" --> ERR["_exit 127 not found<br/>_exit 126 anything else"]
  CHILD -- "execve works" --> PROG["The program runs"]
  INSH --> STATUS
  PROG --> WAIT["Parent waitpid for every stage"]
  ERR --> WAIT
  WAIT --> STATUS["pipeline status:<br/>exit code, or 128 plus signal"]
  STATUS --> NEXT{"and-or operator<br/>decides the next pipeline"}
  NEXT --> PARSE
```

The input is turned into one complete command at a time, and a syntax error stops a non-interactive shell before anything on that command runs.
A pipeline with one command either runs inside the shell process, when it is a builtin or has no command name, or costs one `fork` and one `execve`; a longer pipeline costs one `pipe` and one `fork` per stage, and the stages expand their words and apply their redirections in the children.
Every child either becomes the program or exits with `127` or `126` before it gets that far, and the parent waits for each child and folds the wait statuses into one pipeline status.
That status feeds `$?` and the `&&` and `||` operators, which choose whether the loop parses and runs the next pipeline.

## How it works

### 1. The loop and the process boundary

Every shell has the same outer loop, and the implementations differ only in what a "unit" is.
In bash, `main` in `shell.c` initializes the shell (`shell_initialize`, which calls `initialize_signals` and `initialize_shell_variables`), then picks the input.
For `-c`, `config-top.h` defines `ONESHOT`, so `main` calls `run_one_command`, which calls `parse_and_execute`; for a script or standard input it falls into `reader_loop` in `eval.c` (`(bash-5.3 shell.c, main; config-top.h; eval.c, reader_loop)`).
`reader_loop` calls `read_command`, which calls `parse_command`, which calls the yacc-generated `yyparse`; the result is left in `global_command` and handed to `execute_command`, one top-level command per iteration.
A parse error in a non-interactive shell sets `EOF_Reached`, so the rest of the input is discarded, which is the behavior the specification requires for a "shell language syntax error" in a non-interactive shell (`(bash-5.3 eval.c, reader_loop)`, `(POSIX.1-2024 XCU 2.8.1)`).
dash does the same with `cmdloop` in `main.c`: `parsecmd` returns a tree, `evaltree` runs it, and the loop repeats (`(dash-0.5.12 main.c, cmdloop)`).

Two consequences follow from "a complete command at a time".
First, a command spanning several lines (an open quote, a compound command, a here-document) cannot be handled by a loop that splits input on newlines, so a real lexer must be able to ask for more input.
Second, the whole command is parsed before any part of it runs, so `echo a; | cat` prints a diagnostic and never prints `a`.
The lab's `tinysh` takes the simplest unit, one input line or one `-c` string, and says so; a multi-line quoted string is a syntax error in file mode.

### 2. Reading input without stealing bytes

When the shell reads its program from standard input, children it starts share that open file description, so the shell must not read bytes the next command is supposed to consume.
POSIX states this directly: the shell "shall not read ahead in such a manner that any characters intended to be read by the invoked command are consumed by the shell" (`(POSIX.1-2024 XCU sh, STDIN)`).
That is why `printf '/bin/cat\nhello\n' | sh` must print `hello`.

bash solves it in `input.c`.
`fd_to_buffered_stream` sizes the input buffer at 1 byte when the descriptor is not seekable and at `min(st_size, MAX_INPUT_BUFFER_SIZE)` when it is, with `MAX_INPUT_BUFFER_SIZE` 8192 (8172 with bash's own malloc) (`(bash-5.3 input.c, fd_to_buffered_stream)`).
For a seekable file bash may read ahead and then `lseek` back: `sync_buffered_stream` computes the unread bytes and seeks `-chars_left` from the current offset, and `make_child` calls it before `fork` whenever bash is reading a script, except for an asynchronous command whose stdin was already replaced, so the child sees the right file offset (`(bash-5.3 input.c, sync_buffered_stream; jobs.c, make_child)`).
For a pipe it cannot seek, so it reads one byte per `read(2)`, which costs one system call per input byte.
bash also moves its own script descriptor out of the way of user redirections with `fcntl(fd, F_DUPFD, 10)` in `save_bash_input` (`(bash-5.3 input.c, save_bash_input)`).

dash 0.5.12 reads `IBUFSIZ - 1` bytes (`BUFSIZ`) per `read` from whatever descriptor it parses, with no `lseek` anywhere in the 0.5.12 `input.c` and `main.c` that I read (`(dash-0.5.12 input.c, preadfd)`).
The development branch (source fetched 2026-11) changed that: `input_init` checks `tcgetattr` and `lseek` to decide whether stdin is bufferable, `flush_input` seeks back by the unused bytes, and a pipe on Linux is peeked with `tee(2)` into a private pipe so exactly the consumed bytes are drained, with a fallback to one-byte reads when `tee` fails with `EINVAL` (`(dash master src/input.c, input_init, stdin_tee, flush_input)`; the dash git log lists the commits "input: Use tee(2) for stdin pipe" and "input: Use lseek on stdin when possible").
I measured `printf '/bin/cat\nhello\n' | dash` on dash 0.5.13.5 (Homebrew, macOS) and it printed `hello`.
On dash 0.5.12 (Debian's 0.5.12-12, measured in the shell matrix, 2026-11) the same line printed `dash: 2: hello: not found` with status 127, and so did the same two lines given as a regular file on standard input, so 0.5.12 consumes the rest of a small write whether or not the input is seekable, as its source predicts.
The same `sh` page also requires the shell to turn off `O_NONBLOCK` on a FIFO or terminal standard input; dash prints "turning off NDELAY mode" when it does (`(POSIX.1-2024 XCU sh, STDIN; dash-0.5.12 input.c, preadfd)`).

`tinysh` reads standard input with one `read(2)` per byte (`read_line_unbuffered`) and a script file with `getline`, because a script file is opened by the shell and not shared.

### 3. Lexing, quoting, and the grammar

Tokenization keeps quotes in the word until expansion is finished; quote removal is the last step (`(POSIX.1-2024 XCU 2.6.7)`).
`tinysh` mirrors that: `word_end` finds where a word ends while honoring `'...'`, `"..."`, and backslash, and the word is stored raw, and `expand` removes quotes at execution time.
The details of token recognition, aliases, and here-documents belong to [[The-Bash-Lexer-and-Here-Documents]] and [[Token-Recognition]].

Operator precedence is where small shells go wrong.
The specification fixes it: `|` binds tighter than `&&` and `||`, which have equal precedence and associate left, and those bind tighter than `;` and `&` (`(POSIX.1-2024 XCU 2.9.3)`).
The specification's own examples are `false && echo foo || echo bar` and `true || echo foo && echo bar`, and both write only `bar`.
bash encodes this in `parse.y` with `%left '&' ';' '\n' yacc_EOF`, then `%left AND_AND OR_OR`, then `%right '|' BAR_AND`; the `%right` makes `a | b | c` a right-nested chain of `cm_connection` nodes whose connector is `|` (`(bash-5.3 parse.y, precedence declarations)`).
dash is recursive descent, with one function per level: `list`, `andor`, `pipeline`, `command`, `simplecmd` (`(dash-0.5.12 parser.c)`).
The MIT xv6 `sh.c` is also recursive descent, in 493 lines, with a `static char buf[100]` for the input line (`(xv6 sh.c)`).
`tinysh` skips the tree: `parse` fills a flat array of pipelines, each remembering the operator that joins it to the previous one.

The `&&` and `||` evaluation is a short loop once the pipelines are flat.
bash's `execute_connection` runs the first command, then runs the second only if `AND_AND` saw success or `OR_OR` saw failure; dash's `evaltree` handles `NAND`, `NOR`, and `NSEMI` the same way with one shared case; `tinysh` skips a pipeline when its operator says to and keeps the previous status, which gives the left-associative result (`(bash-5.3 execute_cmd.c, execute_connection)`, `(dash-0.5.12 eval.c, evaltree)`).

### 4. When expansion happens relative to `fork`

The order for a simple command is fixed (`(POSIX.1-2024 XCU 2.9.1.1)`).
Words that are assignments or redirections are set aside; the remaining words are expanded and the first field becomes the command name; redirections are performed; then assignments are expanded and assigned.
For a command name that is not a special built-in, assignments are exported to the command and do not change the shell (`(POSIX.1-2024 XCU 2.9.1.2)`).

The interesting part is the process in which this happens.
bash's `execute_simple_command` sets `dofork = pipe_in != NO_PIPE || pipe_out != NO_PIPE || async`, and its comment says the point is to "make the child early, before word expansion", which "keeps assignment statements from affecting the parent shell's environment when they should not" (`(bash-5.3 execute_cmd.c, execute_simple_command)`).
So in a pipeline stage, expansion and assignment happen in the child, and `echo hi | X=2` cannot leak `X` into the parent.
A lone command is expanded in the parent, because the parent has to know whether the first word is a builtin before it decides to fork at all.
`tinysh` makes the same split: `run_single` calls `expand_cmd` in the parent, and `child_run` calls it in the child for pipeline stages.

Two small facts fall out of this.
`$$` is the pid of the original shell even inside a pipeline stage (`(POSIX.1-2024 XCU 2.5.2)` says that in a subshell the `$` parameter expands to the same value as in the current shell), and bash offers `BASHPID` for the real pid of the current process (`(bash-5.3 doc/bashref.texi, BASHPID)`); `tinysh` stores `shell_pid` once at startup, and the lab checks that `$$` is the same in the parent and in a stage.
`$?` inside a stage is the status from before the pipeline started, since the pipeline has not finished.

`tinysh` stops expansion at `$?`, `$$`, `$NAME`, `${NAME}`, and quote removal.
It does no field splitting, so `x="a b"; printf '[%s]' $x` passes one argument, `[a b]`; this is also what native zsh does, and the shells that follow POSIX produce `[a][b]` (`(POSIX.1-2024 XCU 2.6.5)`; lab test "tinysh never field-splits an expansion").
For the real expansion engine read [[Word-Expansion-in-subst-c]] and [[Expansion-Order]].

### 5. Which commands run in the shell

The lookup order for a command name with no slash is: special built-ins, functions, intrinsic and regular built-ins, then the `PATH` search (`(POSIX.1-2024 XCU 2.9.1.4)`).
bash follows that in `execute_simple_command`: in POSIX mode it calls `find_special_builtin` before `find_function`, and later routes to `execute_builtin_or_function` or `execute_disk_command` (`(bash-5.3 execute_cmd.c, execute_simple_command)`).

A command has to run in the shell process exactly when its effect must survive.
The shell execution environment holds the working directory, the umask, traps, variables, functions, aliases, options, and open files, and "changes made to the subshell environment shall not affect the shell environment" (`(POSIX.1-2024 XCU 2.13)`).
A child process cannot change its parent's working directory, which is why `cd` cannot be an external program; xv6's `sh.c` says so in a comment: "Chdir must be called by the parent, not the child" (`(xv6 sh.c, main loop)`).
The same applies to `exit`, `export`, `umask`, `ulimit`, `trap`, `set`, `read`, `wait`, and `exec`.

A command with no command name, such as `X=1` or `>file`, is also handled by the shell itself: assignments go into the current environment, and redirections are performed and undone (`(POSIX.1-2024 XCU 2.9.1.2, 2.9.1.3)`; bash `execute_null_command`).
`tinysh` exports every variable because it has only the process environment; that is a simplification the lab pins with a test, since in a real shell `X=1; env` does not show `X` unless it was exported.

### 6. The external path: search, `fork`, `execve`

**Search.**
A name containing a slash is used as is; otherwise each `PATH` element is tried in order, and a zero-length element means the current directory (`(POSIX.1-2024 XBD 8.3 PATH)`).
bash does the lookup in the parent before it forks, through `search_for_command` with `CMDSRCH_HASH` (see [[Command-Hashing]]); dash does the same with `find_command`, and `evalpipe` calls `prehash`, which runs `find_command` for each stage, in the parent before the `fork` (`(bash-5.3 execute_cmd.c, execute_disk_command)`, `(dash-0.5.12 eval.c, evalpipe, prehash)`).
A lookup done in a child would update a hash table that dies with the child.
`tinysh` has no hash table, so `search_path` runs in the child.
It returns the first executable regular file, or, if only a non-executable file exists, that file, so that `execve` fails with `EACCES` and the status is `126`, not `127`.

**Where the error message goes.**
bash's `execute_disk_command` has a comment worth reading twice: "We have to make the child before we check for the non-existence of COMMAND, since we want the error messages to be redirected."
The lookup happens in the parent, but the `not found` diagnostic, with exit status `EX_NOTFOUND` (127), is printed by the child after it has applied the redirections, so `nosuch 2>/dev/null` is silent (`(bash-5.3 execute_cmd.c, execute_disk_command)`; `(bash-5.3 shell.h, EX_NOTFOUND)`).
dash gets the same result a different way: `evalcommand` expands the words, applies the redirections in the shell process with `redirectsafe(..., REDIR_PUSH|REDIR_SAVEFD2)`, and only then calls `find_command` with `DO_ERR`, so the message is already redirected; a `CMDUNKNOWN` result sets status 127 and goes to `bail`; afterwards `popredir` restores the descriptors (`(dash-0.5.12 eval.c, evalcommand)`).
The two designs differ in who owns the redirection: bash redirects in the child for an external command and in the parent (with an undo list) for builtins, while dash redirects in the parent for everything and undoes it.

**What `fork` has to do.**
bash's `make_child` blocks `SIGCHLD`, `SIGINT`, and `SIGTERM` around the `fork`, calls `sync_buffered_stream` for the script descriptor, and retries `EAGAIN` with `sleep(forksleep)` and a doubling `forksleep` while `forksleep < FORKSLEEP_MAX`, where `FORKSLEEP_MAX` is 16 in `jobs.h`; the sleeps are 1, 2, 4, and 8 seconds, so a persistent `EAGAIN` costs 15 seconds before bash gives up (`(bash-5.3 jobs.c, make_child; jobs.h)`).
If the fork fails for good, `make_child` kills the current pipeline and sets status `EX_NOEXEC`, then throws to the top level.
In the child, `execute_disk_command` resets terminating signals, restores the original signal dispositions, closes the leaked pipe descriptors in the `fds_to_close` bitmap, calls `do_piping`, then `do_redirections(redirects, RX_ACTIVE)`, and only then reports the missing command or calls `shell_execve` (`(bash-5.3 execute_cmd.c, execute_disk_command, do_piping)`).
That order is the one the specification asks for: the pipe is connected first and redirections are applied afterwards, so `cmd >file | other` sends `cmd`'s output to the file, not into the pipe (`(POSIX.1-2024 XCU 2.9.2)`).
The cost and the alternatives (dash's `vforkexec`, `posix_spawn`, bash's optimization that skips the last `fork`) are in [[The-Fork-Decision-and-Exec-Optimization]] and [[Posix-Spawn-and-Vfork]].

**`execve` and its errors.**
The kernel recognizes `#!` itself; `load_script` in `fs/binfmt_script.c` returns `-ENOEXEC` for a file that does not start with those two bytes, and the shebang line is limited by `BINPRM_BUF_SIZE`, 256 bytes in the kernel header, which `execve(2)` documents as 255 characters since Linux 5.1 and 127 before (`(linux fs/binfmt_script.c, load_script; include/uapi/linux/binfmts.h)`, `(execve(2), Interpreter scripts)`).
`E2BIG` means the arguments and environment together are too large, or one string exceeds `MAX_ARG_STRLEN`, which is `PAGE_SIZE * 32`, or 131072 bytes with 4 KiB pages (`(execve(2), E2BIG)`, `(linux include/uapi/linux/binfmts.h)`).

**What a shell does with `ENOEXEC`.**
POSIX.1-2024 says that on `ENOEXEC` the shell runs the file as if `sh` had been invoked with it as the first operand, and may refuse with status 126 if a heuristic says the file cannot be a script, with the example of finding a NUL byte before the first newline (`(POSIX.1-2024 XCU 2.9.1.6)`).
POSIX.1-2024 now also requires `execvp` and `execlp` to do the same, so a program built on `execvp` inherits the fallback on a conforming libc (`(POSIX.1-2024 XSH exec, RATIONALE)`).
bash implements it itself in `shell_execve`: after `execve` fails with `ENOEXEC` it reads a sample of the file, returns `EX_BINARY_FILE` (126) with "cannot execute binary file" when `check_binary_file` says so, and otherwise reuses the already-forked child without another `exec`: it calls `reset_parser`, `initialize_subshell`, rebuilds `args` with the shell name and the script path, and `sh_longjmp`s back into the shell's main loop with the file as input (`(bash-5.3 execute_cmd.c, shell_execve)`).
dash's `tryexec` just retries `execve` on `_PATH_BSHELL` with the command prepended (`(dash-0.5.12 exec.c, tryexec)`).
`tinysh` does the dash thing in `exec_command`.

**The status mapping.**
POSIX gives two values: 127 when the command is not found, 126 when it is found and is not an executable utility (`(POSIX.1-2024 XCU 2.8.2)`).
bash's `shell_execve` maps `ENOENT` to 127 and every other `errno` to 126; dash's `shellexec` maps `ENOENT`, `ENOTDIR`, `ELOOP`, and `ENAMETOOLONG` to 127 and everything else to 126 (`(bash-5.3 execute_cmd.c, shell_execve)`, `(dash-0.5.12 exec.c, shellexec)`).
So a path with a symlink loop is 126 in bash and 127 in dash, as read from source and measured in the shell matrix (2026-11), where bash 3.2.57, bash 5.2, ksh93u+m 1.0.10, and yash 2.58.1 gave 126 and dash 0.5.12, zsh 5.9, mksh R59, posh 0.14.1, and BusyBox ash 1.37.0 gave 127.
`tinysh` copies bash's mapping, with `ENOTDIR` added to 127, which is the case of `./file/x` where `file` is a regular file.
bash adds a courtesy for a script saved with CRLF line endings: when the kernel refuses the interpreter, `shell_execve` reads the `#!` line and, if the interpreter name ends in a carriage return, prints it with `^M` appended before "bad interpreter".

### 7. Redirections

Redirections apply from left to right, so `2>&1 >f` and `>f 2>&1` differ, and the pipeline's own connections come first (`(POSIX.1-2024 XCU 2.7, 2.9.2)`).
`n>&m` duplicates descriptor `m` onto `n` with `dup2`, `n>&-` closes `n`, and `n>file` opens the file and moves the new descriptor onto `n`.

For a command that runs in a child, redirections need no undo: the child exits or execs.
For a command that runs in the shell (a builtin, or a command with no name), the shell has to restore the descriptor afterwards, so it saves the original first.
bash builds a list of undo records in `add_undo_redirect`: it duplicates the descriptor with `fcntl(fd, F_DUPFD, ...)` at 10 or above (`SHELL_FD_BASE`), so the saved copy stays out of the way of the single-digit descriptors users redirect, falls back to base 10 and then to `F_DUPFD, 0` if that fails, and records a closing redirect for the copy; builtins and functions reach it through `execute_builtin_or_function`, which calls `do_redirections(redirects, RX_ACTIVE|RX_UNDOABLE)` (`(bash-5.3 redir.c, add_undo_redirect, do_redirections; execute_cmd.c, execute_builtin_or_function)`).
dash does the equivalent with `savefd`, which uses `F_DUPFD` at 10 and sets `FD_CLOEXEC` on the copy (`(dash-0.5.12 redir.c, savefd)`).
The `FD_CLOEXEC` matters: a saved descriptor without it would be inherited by every command the shell runs next, a descriptor leak that keeps a pipe or file open in programs that never asked for it.
`tinysh` uses `F_DUPFD_CLOEXEC` at 10 and restores in reverse order in `undo_redirs`; a saved copy of "was closed" is recorded as `-1`, and the restore closes the descriptor again.

The cases POSIX distinguishes on failure are in a table: a redirection error on a special built-in makes a non-interactive shell exit, one on a compound command, a function, or an ordinary utility does not (`(POSIX.1-2024 XCU 2.8.1)`).
The status after a failed redirection is only "greater than zero", and shells differ: `cat <nosuch` leaves `$?` as 1 in bash 5.3.15, zsh 5.9.2, and ksh93u+ 2012, and as 2 in dash 0.5.13.5 (measured here, macOS, 2026-11).
In the shell matrix (2026-11) bash 3.2.57, bash 5.2, zsh 5.9 in both modes, ksh93u+m 1.0.10, mksh R59, posh 0.14.1, and BusyBox ash 1.37.0 gave 1, and dash 0.5.12 and yash 2.58.1 gave 2.
`tinysh` reports 1.

### 8. Pipelines

`pipe(2)` returns two descriptors, and the shell forks one child per stage; the bookkeeping is the whole difficulty.
The invariant is that when a stage runs, its stdin is the previous pipe's read end, its stdout is the next pipe's write end, and no other copy of any pipe descriptor is open in it.
A leaked copy of a write end in a reader's sibling, or in the parent, keeps the pipe "open for writing", so the reader never sees EOF; a leaked copy of a read end keeps a writer from ever getting `SIGPIPE`, so a producer like `yes` runs forever after the consumer exits.

bash's `execute_pipeline` carries a long comment about exactly this.
It explains that with the close-on-exec handling, the read end `fildes[0]` stays open in the first process, so that process "will never get a SIGPIPE", and says bash therefore passes a bitmap of descriptors that each child must close, which `execute_simple_command` and `execute_disk_command` apply with `close_fd_bitmap(fds_to_close)` after the fork (`(bash-5.3 execute_cmd.c, execute_pipeline, execute_disk_command)`).
dash's `evalpipe` handles it with the plain pattern: in the child it closes `pip[0]` if there is a next stage, `dup2`s `prevfd` onto 0 and `pip[1]` onto 1, and closes the originals; in the parent it closes `prevfd` and `pip[1]` and keeps `pip[0]` for the next iteration (`(dash-0.5.12 eval.c, evalpipe)`).
`tinysh`'s `run_pipeline` is the same pattern.

The wait side has two rules.
The shell must wait for the last command and may also wait for all of them (`(POSIX.1-2024 XCU 2.9.2)`); a shell that waits only for the last command must still reap the others later, or it leaves zombies.
The exit status is the status of the last command, unless `pipefail` is on, in which case it is zero if all stages succeeded and otherwise the status of the rightmost stage that failed; `!` negates the result, and the shell uses the setting of `pipefail` at the time the pipeline starts (`(POSIX.1-2024 XCU 2.9.2)`).
`pipefail` entered the standard with POSIX.1-2024 (the change history of `set` cites Austin Group Defect 789), so a shell older than that may reject `set -o pipefail`; `tinysh` implements it so the lab can exercise the status rules without depending on the host shell.

Where the stages run is the single largest portability difference in pipelines.
POSIX says each command of a multi-command pipeline is in a subshell environment, but "as an extension, however, any or all commands in a pipeline may be executed in the current environment" (`(POSIX.1-2024 XCU 2.13)`).
The consequence is that `printf 'x\n' | read -r v; echo "${v-unset}"` prints different things in different shells.

| Shell | Last stage runs in | Evidence |
|-------|--------------------|----------|
| bash 3.2.57, bash 5.3.15 | a child, unless `shopt -s lastpipe` and job control is off | measured by the lab probe; `(bash-5.3 execute_cmd.c, execute_pipeline)` tests `lastpipe_opt && job_control == 0 && asynchronous == 0 && pipe_out == NO_PIPE && prev >= 0` |
| dash | a child (every stage is forked) | `(dash-0.5.12 eval.c, evalpipe)`; measured on 0.5.13.5, and on 0.5.12 in the shell matrix |
| zsh 5.9.2 native | the current shell | measured by the lab probe |
| zsh 5.9.2 `--emulate sh` | a child | measured by the lab probe; `(zsh Src/exec.c, execcmd_exec)` forks "the last command in a multi-stage pipeline in sh mode" |
| ksh93u+ 2012, ksh93u+m 1.0.10 | the current shell | measured by the lab probe on macOS `/bin/ksh`, and on ksh93u+m in the shell matrix |
| mksh, posh | a child | read from `execute` in `exec.c`: for `TPIPE` the last stage is run through `exchild` with `XFORK`; the lab probe printed `unset` for mksh R59 and posh 0.14.1 in the shell matrix (2026-11) |
| BusyBox ash | a child | read from `evalpipe` in `ash.c`, which calls `forkshell` for each stage; the lab probe printed `unset` for 1.37.0 in the shell matrix (2026-11) |
| yash | a subshell | the yash manual says subshells are used in "pipelines"; the lab probe printed `unset` for 2.58.1 in the shell matrix (2026-11) |

### 9. Waiting, statuses, and signals

The parent calls `waitpid(pid, &ws, 0)` and retries on `EINTR`; the macros decide the status.
`WIFEXITED` gives `WEXITSTATUS`, which is the low 8 bits of what the program passed to `exit`; `WIFSIGNALED` gives the number of the terminating signal, and the shell reports a value above 128 (`(POSIX.1-2024 XCU 2.8.2; waitpid)`, `(wait(2))`).
bash computes it in `process_exit_status` as `128 + WTERMSIG(status)` (`(bash-5.3 jobs.c, process_exit_status)`).
POSIX deliberately says only "greater than 128" and notes that a shell may assign a value above 255, which is why ksh93 reports 256 plus the signal number (`265` for `SIGKILL`) and yash reports 384 plus the signal number (`393`), as confirmed in the shell matrix on 2026-10 and by the lab probe on macOS ksh93u+.
POSIX.1-2024 makes `exit n`, for an `n` greater than 256 that matches a status the shell assigns to a signal death, end the shell by that signal, with no trap actions and no core file, so the encoding round-trips (`(POSIX.1-2024 XCU 2.15, exit)`); in a shell that reports 128 + N, `exit 137` is simply exit status 137.
For `exit n` with `n` from 0 to 255, the wait status says it exited with that status; 256 and unrelated large values are unspecified (same section).

Signals are a large topic and belong to [[Job-Table-and-SIGCHLD]] and [[Deferred-Traps-and-Signal-Safety]]; four rules matter for a first shell.
First, a command started asynchronously with job control off inherits `SIGINT` and `SIGQUIT` as ignored, and every other command inherits the shell's own dispositions unless a trap changed them (`(POSIX.1-2024 XCU 2.12)`); the matrix found that posh leaves both at the default in that case, and that Alpine's mksh R59 2020 did too.
Second, a trap action must wait until a foreground command finishes; only the `wait` utility returns early (`(POSIX.1-2024 XCU 2.12)`).
Third, children must start with the shell's handlers reset; in bash that is `restore_original_signals` in `execute_disk_command`, and dash's `forkchild` calls `forkreset`, and for a background job it ignores `SIGINT` and `SIGQUIT` and, for the first process, reopens stdin on `/dev/null`.
Fourth, a non-interactive shell must not keep running a loop after the foreground child dies of `SIGINT`; bash tracks this in `wait_sigint_handler` and `child_caught_sigint` inside `wait_for` and, when the shell itself saw the `SIGINT` and the child did not catch it, calls the original handler or, if that was the default, `termsig_handler(SIGINT)` to deliver the interrupt to itself, and the comment above dash's `waitforjob` describes the same strategy: the shell ignores interrupts while it waits for a foreground process, then sends itself an interrupt if the child was terminated by one (`(bash-5.3 jobs.c, wait_sigint_handler, wait_for)`, `(dash-0.5.12 jobs.c, waitforjob)`).
`tinysh` takes the simplest position: it leaves `SIGINT` at its default, so a terminal `Ctrl-C` kills the shell and the foreground group together.

Job control (process groups, the controlling terminal, `tcsetpgrp`) is entirely absent from `tinysh`.
bash's `make_child` shows its shape: in the child, with job control on, it sets the first child as the pipeline's process group leader, calls `setpgid(mypid, pipeline_pgrp)`, and gives the terminal to that group with `give_terminal_to` unless the job is asynchronous (`(bash-5.3 jobs.c, make_child)`).
See [[Sessions-Process-Groups-and-Controlling-Terminals]] and [[Job-Control-Signals]].

### 10. How `tinysh` maps to the real shells

| Concern | `tinysh` (this lab) | bash 5.3 | dash 0.5.12 |
|---------|---------------------|----------|-------------|
| Top loop | `main`, `run_line` | `reader_loop` (`eval.c`), `run_one_command` for `-c` | `cmdloop` (`main.c`) |
| Parse | `lex`, `parse` into a flat array | `yyparse` (`parse.y`) | `parsecmd`, `list`, `andor`, `pipeline`, `command` |
| `&&` and `||` | skip loop in `run_line` | `execute_connection` | `evaltree` cases `NAND`, `NOR`, `NSEMI` |
| Expand | `expand_cmd`, `expand` | `expand_words` (`subst.c`) | `expandarg`, `expredir` |
| Builtin in shell | `run_single`, `run_builtin` | `execute_builtin_or_function` | `evalbltin` |
| Redirect undo | `save_fd`, `undo_redirs` | `add_undo_redirect`, `do_redirections` | `savefd`, `popredir` |
| Fork | `xfork` | `make_child` | `forkshell`, `vforkexec` |
| Pipeline | `run_pipeline` | `execute_pipeline` | `evalpipe` |
| PATH search | `search_path` | `search_for_command`, `find_user_command` | `find_command`, `padvance` |
| `execve` errors | `exec_command` | `shell_execve` | `shellexec`, `tryexec` |
| Status | `status_of` | `process_exit_status` | `waitforjob` |

### 11. What a real shell adds

The remaining distance from `tinysh` to a usable shell is large, and each piece is a different note in this folder.
Command substitution is a `fork`, a `pipe`, a read loop, and trailing-newline stripping; functions and scopes need a call stack and local variable contexts ([[Variable-Contexts-and-Exported-Functions]]); traps need deferred handlers that run between commands, not inside signal handlers ([[Deferred-Traps-and-Signal-Safety]]); job control needs a job table and `SIGCHLD` handling ([[Job-Table-and-SIGCHLD]]); aliases and here-documents need the lexer to talk to the parser ([[The-Bash-Lexer-and-Here-Documents]]); and interactive use adds line editing, history, prompts, and completion.
For scale (measured here with `wc -l`, as of 2026-11): `tinysh.c` is 978 lines, the bash 5.3 files named in this note (`execute_cmd.c`, `subst.c`, `parse.y`, `jobs.c`, `redir.c`, `shell.c`, `eval.c`, `input.c`) total 37359 lines, and the dash 0.5.12 files `eval.c`, `jobs.c`, `exec.c`, `parser.c`, `main.c`, `expand.c`, and `redir.c` total 7914 lines.

## Numbers and limits

| Quantity | Value | Source |
|----------|-------|--------|
| Exit status, command not found | 127 | `(POSIX.1-2024 XCU 2.8.2)`; lab test "a missing command gives 127" |
| Exit status, found but not executable | 126 | `(POSIX.1-2024 XCU 2.8.2)`; lab test "a file without execute permission gives 126" |
| Exit status after a signal death | more than 128: 128 + N in most shells, 256 + N in ksh93, 384 + N in yash | `(POSIX.1-2024 XCU 2.8.2)`; shell matrix 2026-10; lab probe `sigstatus` |
| `exit n` range with defined meaning | 0 to 255, plus values greater than 256 that the shell assigns to a signal death | `(POSIX.1-2024 XCU 2.15, exit)` |
| bash `fork` retry policy | `EAGAIN` retried with sleeps of 1, 2, 4, 8 s (15 s total), `FORKSLEEP_MAX` is 16 | `(bash-5.3 jobs.h; jobs.c, make_child)`, derived by reading the loop |
| bash saved-descriptor base | 10 (`SHELL_FD_BASE`) | `(bash-5.3 redir.c)` |
| bash stdin buffer | 1 byte if not seekable, up to 8192 bytes (8172 with bash malloc) if seekable | `(bash-5.3 input.c, fd_to_buffered_stream; MAX_INPUT_BUFFER_SIZE)` |
| dash 0.5.12 input read size | `IBUFSIZ - 1`, where `IBUFSIZ` is `BUFSIZ + 1` | `(dash-0.5.12 input.c)` |
| Linux per-string `execve` limit | 131072 bytes (`PAGE_SIZE * 32`, with 4 KiB pages) | `(linux include/uapi/linux/binfmts.h)`, `(execve(2))`, as of 2026-11 |
| Linux shebang line limit | 255 characters since 5.1 (`BINPRM_BUF_SIZE` 256), 127 before | `(execve(2); linux binfmts.h)` |
| `ARG_MAX` | 1048576 on macOS 27.3 arm64, measured with `getconf ARG_MAX` | measured here, 2026-11 |
| `PIPE_BUF` from `getconf PIPE_BUF /` | 512 on macOS, 4096 on Linux | shell matrix 2026-10 |
| Pipe buffer capacity | 16 KiB growing to 64 KiB on macOS, 64 KiB on Linux | shell matrix 2026-10 |
| `tinysh` size | 978 lines of C | measured here, `wc -l` |
| `tinysh` limits | 256 words per command, 16 redirections, 16 commands per pipeline, 64 pipelines per line | `tinysh.c` constants `MAXW`, `MAXR`, `MAXC`, `MAXP` |
| Lab result | 32 of 32 tests pass under the default `sh` (macOS `/bin/sh`, bash 3.2.57 in POSIX mode) | final full run, bats-core 1.14.0, Apple clang 21.0.0 |

## Portability

Evidence tags: `[lab]` means a test in the lab asserts it, `[hand]` means I measured it by hand on this machine in 2026-11, `[matrix]` means it was confirmed by the shell matrix on 2026-10-25 and 2026-10-26 or by running the same line in the matrix's Debian 13 and Alpine 3.22 images in 2026-11, `[src]` means it is read from the cited source, `[spec]` means the specification requires it, and `n/m` means not measured here and not asserted.

| Behavior | POSIX | bash 3.2 | bash 5.3 | zsh native | zsh `--emulate sh` | dash | ksh93 | mksh | yash | posh | BusyBox ash |
|----------|-------|----------|----------|------------|--------------------|------|-------|------|------|------|-------------|
| `$?` after a child dies of `SIGKILL` | more than 128 `[spec]` | 137 `[lab]` | 137 `[lab]` | 137 `[lab]`, `[matrix]` | 137 `[lab]`, `[matrix]` | 137 `[lab]`, `[matrix]` | 265 `[lab]`, `[matrix]` | 137 `[lab]`, `[matrix]` | 393 `[lab]`, `[matrix]` | 137 `[lab]`, `[matrix]` | 137 `[lab]`, `[matrix]` |
| Last pipeline stage in the current shell | may `[spec]` | no `[lab]` | no, unless `lastpipe` `[lab]` | yes `[lab]`, `[matrix]` | no `[lab]`, `[matrix]` | no `[lab]`, `[matrix]` | yes `[lab]`, `[matrix]` | no `[src]`, `[matrix]` | no `[src]`, `[matrix]` | no `[src]`, `[matrix]` | no `[src]`, `[matrix]` |
| Unquoted `$x` is field split | yes `[spec]` | yes `[lab]` | yes `[lab]` | no `[lab]`, `[matrix]` | yes `[lab]`, `[matrix]` | yes `[lab]`, `[matrix]` | yes `[lab]`, `[matrix]` | yes `[lab]`, `[matrix]` | yes `[lab]`, `[matrix]` | yes `[lab]`, `[matrix]` | yes `[lab]`, `[matrix]` |
| `sh -c 'a; b'` execs `b` in place | unspecified | forks `[matrix]` | execs `[matrix]` | execs `[matrix]` | execs `[matrix]` | forks `[matrix]` | execs `[matrix]` | forks `[matrix]` | execs `[matrix]` | forks `[matrix]` | execs `[matrix]` |
| Async list with job control off ignores `SIGINT` and `SIGQUIT` | yes `[spec]` | yes `[matrix]` | yes `[matrix]` | yes `[matrix]` | yes `[matrix]` | yes `[matrix]` | yes `[matrix]` | yes (R59 2025), no (R59 2020) `[matrix]` | yes `[matrix]` | no `[matrix]` | yes `[matrix]` |
| Inherited blocked signal mask | unspecified | passes on `[matrix]` | passes on `[matrix]` | passes on `[matrix]` | passes on `[matrix]` | unblocks `[matrix]` | unblocks `[matrix]` | unblocks `[matrix]` | passes on `[matrix]` | passes on `[matrix]` | passes on `[matrix]` |
| Status of a failed redirection | greater than 0 `[spec]` | 1 (3.2.57) `[hand]` | 1 (5.3.15) `[hand]` | 1 (5.9.2) `[hand]` | 1 (5.9) `[matrix]` | 2 (0.5.13.5) `[hand]`, 2 (0.5.12) `[matrix]` | 1 (93u+ 2012) `[hand]`, 1 (93u+m 1.0.10) `[matrix]` | 1 (R59) `[matrix]` | 2 (2.58.1) `[matrix]` | 1 (0.14.1) `[matrix]` | 1 (1.37.0) `[matrix]` |
| Missing command is 127, non-executable is 126 | yes `[spec]` | yes `[lab]` | yes `[lab]` | yes `[lab]`, `[matrix]` | yes `[lab]`, `[matrix]` | yes `[lab]`, `[matrix]` | yes `[lab]`, `[matrix]` | yes `[lab]`, `[matrix]` | yes `[lab]`, `[matrix]` | yes `[lab]`, `[matrix]` | yes `[lab]`, `[matrix]` |
| Text file with no `#!` runs as a script | yes `[spec]` | yes `[lab]` | yes `[lab]` | yes `[lab]`, `[matrix]` | yes `[lab]`, `[matrix]` | yes `[lab]`, `[matrix]` | yes (93u+ 2012) `[hand]`; unreliable (93u+m 1.0.10): heap corruption, it can abort with `realloc(): invalid pointer` or segfault `[matrix]` | yes `[lab]`, `[matrix]` | yes `[lab]`, `[matrix]` | yes `[lab]`, `[matrix]` | yes `[lab]`, `[matrix]` |

The rows marked `[lab]` for every shell are compared in `tinysh.bats` with the same line run in the shell under test and in `tinysh`; I ran only the default `sh` here (bash 3.2.57), and the probe lines for bash 5.3.15, dash 0.5.13.5, zsh 5.9.2 native and `--emulate sh`, and ksh93u+ 2012 were run separately by hand on macOS on 2026-11.
The other shells' cells were checked in 2026-11 by running the lab's `probe.sh` and the same command lines in the matrix's Debian 13 and Alpine 3.22 images (zsh 5.9, dash 0.5.12, ksh93u+m 1.0.10, mksh R59, posh 0.14.1, yash 2.58.1, BusyBox ash 1.37.0), which is what their `[matrix]` tags record; the full `tinysh.bats` suite has not been run under them.
The `mksh`, `yash`, and `posh` cells for `$?` after `SIGKILL` follow the matrix rule "128 + N in most shells", 384 + N for yash, and the probe printed 137 for mksh and posh and 393 for yash.
The macOS `ksh` is ksh93u+ 2012-08-01, and the Debian `ksh93` is ksh93u+m 1.0.10; the lab asserts 265 for both, and the probe printed 265 under ksh93u+m.
ksh93u+m 1.0.10 in the Debian image corrupts the heap on its `ENOEXEC` path, and the outcome depends on the environment it inherits.
In the matrix container's environment it printed `realloc(): invalid pointer` and died of `SIGABRT` (status 262 = 256 + 6 inside ksh, 134 seen from a parent `sh`), whether the file was the last command of `-c`, an earlier one, or a line of a script.
With `env -i` it ran the file, with `env -i PATH=$PATH` it ran the file and then died of `SIGSEGV` (139), and under bats it ran the file and exited 0, all measured here (2026-11).
So the lab's test "a text file without a shebang runs as a shell script" asserts only `tinysh` for that release, and compares the shell under test with `tinysh` for every other shell; ksh93u+ 2012 on macOS runs the file.

Utility behavior the lab depends on:

| Utility | GNU | BSD and macOS | BusyBox | uutils |
|---------|-----|---------------|---------|--------|
| `wc -c <file` output | n/m | space-padded (`       0`), measured here, so the lab strips with `tr -d " "` | n/m | n/m |
| `getconf PIPE_BUF /` | 4096 (glibc on Linux) `[matrix]` | 512 `[matrix]` | n/m | not tested |
| `awk` (used only to write a 4 MiB file with `printf`) | n/m | ran here with the macOS awk | n/m | not tested |
| `/bin/pwd -P`, `env`, `grep`, `tr`, `head -n 1` | used with POSIX options only; differences n/m | same | same | not tested |

## Worked example

The lab lives at [lab](../labs/05-how-to-write-a-shell/): `tinysh.c` is a teaching shell of 978 lines of C, `build.sh` compiles it with `"${CC:-cc}"` and `-Wall -Wextra -Werror`, `probe.sh` prints two facts about whichever shell runs it, and `tinysh.bats` runs the same command lines under the shell under test and under `tinysh`.

The shape of a real shell is visible in three short pieces of `tinysh`.
This is a simplified excerpt of `run_line`, which is the `&&` and `||` loop; the real function also lexes, parses, and frees:

```c
for (int i = 0; i < np; i++) {
  if (i > 0 && ((pl[i].op == K_ANDIF && last_status != 0) || (pl[i].op == K_ORIF && last_status == 0)))
    continue; /* && and || are left associative with equal precedence (POSIX XCU 2.9.3) */
  last_status = run_pipeline(&pl[i]);
}
```

This is a simplified excerpt of `run_pipeline`, the pipe and close discipline, with error handling removed:

```c
for (int i = 0; i < p->nc; i++) {
  int fds[2] = {-1, -1};
  if (i < p->nc - 1) pipe(fds);
  pid = xfork();
  if (pid == 0) {                      /* child: wire stdin and stdout, then run */
    if (prev >= 0) { dup2(prev, 0); close(prev); }
    if (fds[1] >= 0) { close(fds[0]); dup2(fds[1], 1); close(fds[1]); }
    child_run(&p->c[i], NULL);         /* expand, redirect, search PATH, execve; never returns */
  }
  /* The parent must close its copies, or no reader ever sees EOF and no writer ever sees SIGPIPE. */
  if (prev >= 0) close(prev);
  if (fds[1] >= 0) close(fds[1]);
  prev = fds[0];
  pids[nstarted++] = pid;
}
```

This is a simplified excerpt of the builtin redirection undo, which is what lets `export A=1 >f` leave the shell's own stdout alone:

```c
s = fcntl(fd, F_DUPFD_CLOEXEC, SAVE_FD_BASE);   /* save fd at 10 or above, close-on-exec */
/* ... apply the redirection, run the builtin ... */
dup2(u->saved, u->fd); close(u->saved);          /* undo_redirs, in reverse order */
```

Running a script of commands through `tinysh` prints the following, captured on 2026-11 on macOS 27.3 arm64 with the script file `demo.txt` holding these six lines:

```sh
echo hello | tr a-z A-Z
false; echo $?
nosuchcmd; echo $?
sh -c "echo out; echo err >&2" 2>&1 >f; cat f
set -o pipefail; sh -c "i=0; while [ \$i -lt 200000 ]; do echo y; i=\$((i+1)); done" | head -n 1; echo $?
export A=1 >f; echo after; wc -c <f | tr -d " "
```

```text
HELLO
1
tinysh: nosuchcmd: not found
127
err
out
y
141
after
0
```

Line 4 shows left-to-right redirection (`2>&1` first, so `err` goes to the original stdout and `out` to `f`); line 5 shows the finite writer dying of `SIGPIPE` after `head` exits, status 141, which only works because `run_pipeline` closes its read-end copy; line 6 shows a builtin with a redirection leaving stdout intact (`after` is printed, and `f` is empty).

The test for the `SIGPIPE` case, copied from `tinysh.bats`:

```bash
@test "a pipeline whose reader exits kills the writer with SIGPIPE (needs the parent to close its pipe ends)" {
  # The writer is finite but writes about 400 KB, more than a 64 KiB pipe holds, so a tinysh that
  # leaks a read end still blocks the writer and the test then fails only at BATS_TEST_TIMEOUT.
  tiny 'set -o pipefail; sh -c "i=0; while [ \$i -lt 200000 ]; do echo y; i=\$((i+1)); done" | head -n 1; echo $?'
  expect 0 $'y\n141'
}
```

Running the suite with `BATS_TEST_TIMEOUT=60 CC=/usr/bin/cc bats labs/05-how-to-write-a-shell/tinysh.bats` printed `1..32` and `ok` for all 32 tests; the lines for the tests this note leans on are:

```text
ok 2 && and || have equal precedence and are left associative (POSIX XCU 2.9.3)
ok 9 redirections apply left to right: 2>&1 >f sends stderr to the old stdout
ok 12 a missing command gives 127 (POSIX XCU 2.8.2)
ok 13 a file without execute permission gives 126 (POSIX XCU 2.8.2)
ok 17 cd changes the shell itself, but not inside a pipeline stage
ok 23 a pipeline whose reader exits kills the writer with SIGPIPE (needs the parent to close its pipe ends)
ok 26 an argument list too long is an exec failure with status 126
ok 27 the exit status of a signal death follows the shell family
ok 28 whether the last stage of a pipeline runs in the current shell follows the shell family
ok 31 standard input is read a byte at a time so a child can read the rest
```

That run used `LAB_SHELL` unset, so it exercised the default `sh`, and each test compiles its own `tinysh` under `$BATS_TEST_TMPDIR`.
An earlier full run had one failure, test 19, because the test itself was wrong: it called `tinysh` twice and expected the first call's variable to survive in the second process; I fixed the test, and `tinysh.c` did not change.

## Pitfalls

> [!warning] Leaked pipe ends hang the pipeline
> Trigger: the parent, or a later child, keeps a copy of a pipe's write end after the stage that should own it was forked, or a copy of the read end after the consumer exits.
> Symptom: `producer | consumer` never ends because the reader never sees EOF, or `yes | head -n 1` never ends because `yes` never gets `SIGPIPE`.
> Fix: after each `fork` close `prev` and the write end in the parent, and in each child close the read end of its own output pipe after `dup2`; bash needed a descriptor bitmap, `fds_to_close`, to do the same job once close-on-exec made its first approach insufficient, as the comment in `execute_pipeline` explains.
> The lab's `SIGPIPE` test uses a finite writer, but its 200000 lines of `y` are about 400 KB, more than a 64 KiB pipe buffer, so a regression that leaks a read end still blocks the writer once the pipe fills while `tinysh` waits for it; the test then fails only when `BATS_TEST_TIMEOUT` (60 seconds) kills it, not through the status check, as the test's comment says.

> [!warning] Reading ahead on standard input
> Trigger: a shell reads its script from a pipe with a buffered `read` and then runs `cat` or `read` that expects the rest of the input.
> Symptom: the child sees an empty or truncated input, and the shell then executes lines the child was meant to consume, or loses them.
> Fix: read the input a byte at a time when it is not seekable, or buffer and `lseek` back before each `fork` when it is, as bash's `sync_buffered_stream` does; the specification requires this (`(POSIX.1-2024 XCU sh, STDIN)`).
> dash's development history shows how much work it takes to do better than byte reads on a pipe: it peeks with `tee(2)` on Linux and drains exactly what the parser consumed.

> [!warning] Running a state-changing command in a child
> Trigger: the shell forks for every command, including `cd`, `export`, `umask`, `exit`, and `read`.
> Symptom: `cd /tmp; pwd` prints the old directory because the `chdir` happened in a process that exited.
> Fix: run those utilities in the shell process, undo their redirections afterwards, and know that inside a pipeline the same utility will run in a child; `cd / | cat; /bin/pwd` leaves the directory unchanged in every shell, as the lab's test 17 asserts.

> [!warning] Reporting an exec failure from the wrong process
> Trigger: the shell searches `PATH` and prints `not found` in the parent, before the command's redirections were applied.
> Symptom: `nosuch 2>/dev/null` prints an error anyway.
> Fix: print the diagnostic after the redirections, in the child as bash does or in the parent after a pushed redirection as dash does; the lab's test 12 uses `2>/dev/null` to catch the mistake.

> [!warning] Collapsing exec failures into one status
> Trigger: every `execve` failure is mapped to 127, or to 1.
> Symptom: scripts that test for 126 and 127 mis-handle a file with no execute bit, a directory, or an argument list that is too long; `echo` with a 4 MiB argument fails with `E2BIG`, which is a 126 case.
> Fix: 127 only for `ENOENT` and `ENOTDIR` (dash also maps `ELOOP` and `ENAMETOOLONG`), 126 for the rest, and treat `ENOEXEC` as a script, per `(POSIX.1-2024 XCU 2.8.2, 2.9.1.6)`; the lab's 4 MiB word exceeds both the macOS `ARG_MAX` (1048576, measured here) and the Linux per-string limit (131072), and the test passed on macOS; on Linux (the matrix's Debian 13 image, aarch64, `tinysh.c` built by gcc 14.2.0 with `-Wall -Wextra -Werror`, 2026-11) `tinysh big.sh` printed `tinysh: echo: Argument list too long` and exited 126.

> [!warning] Treating `128 + N` as the signal encoding
> Trigger: a wrapper or supervisor compares `$?` to `137` or `143`.
> Symptom: under ksh93 the same death is 265 and under yash 393, and a comparison like `[ "$?" -eq 143 ]` silently never matches; an exit code has 8 bits, so a status above 255 cannot travel through `exit` as a plain code, and POSIX.1-2024 gives such values a meaning only when they match the shell's own signal statuses.
> Fix: test `[ "$status" -gt 128 ]` for "died of a signal", derive the signal with `kill -l` on the status, and see [[Exit-Status-and-Wait-Status]] and [[Cleanup-Traps-and-Re-Raising-Signals]]; POSIX.1-2024 `exit` now accepts the shell's own signal statuses above 256 (such as ksh93's 265 or yash's 393) and ends the process with that signal (`(POSIX.1-2024 XCU 2.15, exit)`).

> [!warning] Assuming the last pipeline stage is a subshell
> Trigger: `cmd | while read x; do ...; done; echo "$count"` relies on, or is broken by, the last stage keeping its variables.
> Symptom: the script works in zsh and ksh93 and prints an unset or zero value in bash and dash, or the reverse after a port.
> Fix: never depend on either behavior; read into a here-document or a temporary file, or use `shopt -s lastpipe` in bash with job control off, and note that `zsh --emulate sh` switches back to the subshell behavior (lab test 28).

> [!warning] A shell that ignores `fork` failure
> Trigger: `RLIMIT_NPROC` or memory pressure makes `fork` return `EAGAIN` or `ENOMEM`, and the shell prints one error and continues the pipeline.
> Symptom: half a pipeline runs, its first stage fills a pipe and blocks forever, and the other children linger.
> Fix: retry `EAGAIN` with backoff as bash does (1, 2, 4, 8 seconds), and if the fork fails for good, kill and reap the stages already started; `tinysh` retries with the same schedule and, when a later stage cannot start, waits for the started ones and reports status 1.

> [!warning] Importing the environment as code
> Trigger: a shell evaluates environment values as shell syntax, or lets an exported function body carry trailing commands.
> Symptom: GNU Bash through 4.3 "processes trailing strings after function definitions in the values of environment variables", so a crafted environment, for example from a CGI header, ran arbitrary code (CVE-2014-6271, "Shellshock", published 2014-09-24 in the NVD record).
> Fix: treat the environment as data, never as input to the parser; see [[Shellshock]] and [[Variable-Contexts-and-Exported-Functions]].

## Security and robustness

- The largest risk in anything shell-like is building a command string from untrusted data and passing it to `sh -c`; build an `argv` array and call `posix_spawn` or an equivalent, because there is then no parser between your data and the program ([[Command-Injection]]).
- A shell is a parser for a language that was designed for interactive use, so every place it parses input it did not author (environment values, `PATH` entries, filenames that start with `-`, line lengths) needs a defined behavior; the xv6 shell's `static char buf[100]` is a teaching shortcut, and `tinysh` reads arbitrary line lengths with `getline` and a growing buffer because POSIX says the shell shall not enforce line length limits (`(POSIX.1-2024 XCU sh, INPUT FILES)`).
- File descriptors leak across `exec` unless marked close-on-exec, so a shell that saves descriptors for redirections must save them with `FD_CLOEXEC`; dash's `savefd` sets it, and a comment in bash's `execute_disk_command` says closing the descriptors that redirection and piping manipulate is "now provided by close-on-exec" ([[Close-on-Exec-and-Descriptor-Inheritance]]).
- A `PATH` with an empty element or `.` makes the current directory searchable, which lets a hostile file name shadow a utility ([[PATH-Hijacking]]); `tinysh` implements the empty element because POSIX calls a zero-length prefix "a legacy feature" and tells strictly conforming applications to write `.` instead (`(POSIX.1-2024 XBD 8.3, PATH)`).
- `search_path` in `tinysh` checks `stat` and `access` before `execve`; the check and the use are separate steps, so the `execve` result is always the authority, and the check only chooses which candidate to try first.
- A shell that handles a failed `fork` by looping on it with no limit can turn a process-limit incident into a CPU-burning one; bash bounds its retry at 15 seconds in total.
- A non-interactive shell that continues after a syntax error can run a half-parsed script; the specification requires it to exit, and `tinysh` exits with 2 (`(POSIX.1-2024 XCU 2.8.1)`).

## The principal's view

The decision is almost never "write a shell"; it is "which interface do we give callers to run a command", and the answer should be the narrowest one.
If the caller knows the program and its arguments, spawn an `argv` array directly with `posix_spawn`, `subprocess` without `shell=True`, or the equivalent, and do your own redirection and pipes with explicit descriptors; this removes quoting, injection, and word splitting from the problem, and the cost is that you must wire pipes and statuses yourself, which is the subject of this note.
If users need a shell language (CI steps, hooks, build recipes), embed an existing one and pin its version, because the behaviors in the portability table above are exactly the ones a user script will depend on without knowing it; choose `dash` or BusyBox `ash` for POSIX-only scripts and bash when the scripts use its features, and see [[Choosing-a-Shell]] and [[Dash-and-Bashisms]].

Writing your own is justified in three cases.
The first is teaching and debugging: a 978-line `tinysh` makes every question about pipe closing, status mapping, and redirection undo answerable by running something, and reading bash's `execute_pipeline` afterwards goes much faster for it.
The second is a constrained command language with deliberately smaller semantics, for example a job runner that offers `cmd1 | cmd2 && cmd3` and nothing else, where the absence of field splitting, globbing, and command substitution is the security property; `tinysh` is close to that, and the trade-off is that users will expect the missing features and file bugs against the gaps.
The third is a shell with a different data model (fish, nushell, PowerShell, Oils), which is a language project, not a process-plumbing project.

The cost to weigh is not the first 1000 lines but the next 36000 or so: the bash files this note reads total 37359 lines, and nearly all of that is edge cases that users depend on.
The downside of reuse is inheriting someone else's divergences (the portability table), which you handle by testing under the shells you ship and by writing to POSIX where you can.
The downside of building is that a shell is an interface that outlives its authors: once users write scripts against it, every quirk becomes a compatibility promise.

## Interview questions

> [!question] L5: Why can't `cd` be an external program, and what happens to `cd /tmp | cat` followed by `pwd`?
>
> > [!success]- Answer
> > The working directory belongs to a process, and a child cannot change its parent's.
> > So `cd` must run in the shell process, which is why it is a builtin (xv6's `sh.c` says "Chdir must be called by the parent, not the child").
> > In `cd /tmp | cat` each stage is a subshell environment, so the `chdir` happens in a child and the next `pwd` prints the old directory.
> >
> > Follow-up: In which shell can the last stage of a pipeline change the parent's directory, and why?

> [!question] L5: Predict the output: `sh -c 'i=0; while [ $i -lt 200000 ]; do echo y; i=$((i+1)); done' | head -n 1; echo $?` with `pipefail` off, then on.
>
> > [!success]- Answer
> > Both runs print `y` first.
> > With `pipefail` off the `echo $?` prints 0, the status of `head`, the last command.
> > With `pipefail` on it prints 141 in shells that report `128 + 13` for a `SIGPIPE` death, because the writer is the rightmost failing stage; the lab measured 141 in `tinysh` (yash reports 397 for the `SIGPIPE` stage under `pipefail`, as the matrix found).
> > The writer is killed only if the shell closed its own copy of the pipe's read end.
> >
> > Follow-up: What happens to this pipeline if the parent forgets to close the read end?

> [!question] L5: Debug this: the pipeline hangs.
>
> ```c
> int fds[2];
> pipe(fds);
> if (fork() == 0) {            /* writer */
>   dup2(fds[1], 1);
>   close(fds[1]);
>   execlp("echo", "echo", "hi", (char *)0);
> }
> if (fork() == 0) {            /* reader */
>   dup2(fds[0], 0);
>   close(fds[0]);
>   execlp("cat", "cat", (char *)0);
> }
> wait(0); wait(0);
> ```
>
> > [!success]- Answer
> > The parent never closes `fds[0]` and `fds[1]`, and the writer and reader never close the pipe end they do not use.
> > `cat` stays blocked in `read` because a write end (the parent's, and the reader's own `fds[1]`) is still open, so it never sees EOF.
> > Fix: in the writer, `close(fds[0])` before `dup2`; in the reader, `close(fds[1])` before `dup2`; in the parent, close both ends right after the second `fork`, before `wait`.
> >
> > Follow-up: Would creating the pipe with `O_CLOEXEC` alone fix the hang, and which copies would still be open?

> [!question] L6: What is the difference between exit status 126 and 127, and what does a shell do on `ENOEXEC`?
>
> > [!success]- Answer
> > 127 means the command was not found, and 126 means it was found but could not be executed (`(POSIX.1-2024 XCU 2.8.2)`).
> > bash maps only `ENOENT` to 127 and everything else to 126, while dash also maps `ENOTDIR`, `ELOOP`, and `ENAMETOOLONG` to 127.
> > On `ENOEXEC` the shell runs the file as a script with `sh` (`(POSIX.1-2024 XCU 2.9.1.6)`); bash does it in the forked child with a longjmp and refuses a binary file with 126, and dash re-executes `/bin/sh`.
> >
> > Follow-up: Which kernel component returns `ENOEXEC` for a file with no `#!`, and what is the shebang length limit on Linux today?

> [!question] L6: Why does `export A=1 >f` not leave your shell's stdout pointing at `f`, and how is it implemented?
>
> > [!success]- Answer
> > A builtin runs in the shell, so a redirection applied for it changes the shell's own descriptors, and the shell must put them back.
> > Before applying each redirection the shell duplicates the target descriptor to a high number (10 or above in bash and dash) with close-on-exec set, applies the redirection, runs the builtin, then `dup2`s the saved copy back and closes it, in reverse order.
> > If the descriptor was closed to begin with, the undo step closes it again.
> >
> > Follow-up: What breaks if the saved copy is not close-on-exec?

> [!question] L6: Predict the output in bash 5.3, dash, and zsh: `printf 'x\n' | read -r v; echo "${v-unset}"`.
>
> > [!success]- Answer
> > bash 5.3 and dash print `unset`, because each pipeline stage runs in a subshell and `read` sets `v` in a child.
> > Native zsh prints `x`, because it runs the last stage in the current shell, and so does ksh93; `zsh --emulate sh` goes back to a child and prints `unset`.
> > POSIX permits both (`(POSIX.1-2024 XCU 2.13)`), and bash can be switched with `shopt -s lastpipe` when job control is off.
> >
> > Follow-up: What does `lastpipe` change about how `execute_pipeline` waits for the last command?

> [!question] L6: A shell reads its script from a pipe and runs `cat`; what must it do so `cat` receives the rest of the script, and how do bash and dash differ?
>
> > [!success]- Answer
> > It must not read ahead past the command it is running (`(POSIX.1-2024 XCU sh, STDIN)`).
> > bash uses a 1-byte buffer for non-seekable descriptors and `lseek`s back before each `fork` for seekable ones.
> > dash 0.5.12 reads `BUFSIZ` bytes per `read`, so `printf '/bin/cat\nhello\n' | dash` runs `hello` as a command there (measured on Debian's 0.5.12); its development branch added `lseek` for seekable input and `tee(2)` on Linux to peek at a pipe without consuming it.
> >
> > Follow-up: Why is byte-at-a-time reading correct but slow, and how many system calls does a 10 KB script cost?

> [!question] L7+: Design the execution of `a | b | c` with `pipefail` and a timeout, including who creates pipes, who waits, and how failures unwind.
>
> > [!success]- Answer
> > Create the pipes in the parent one at a time, so each child inherits exactly its two ends and the parent closes its copies right after each `fork`.
> > Put all stages in one process group, so a timeout can send one signal with `kill(-pgid, ...)`, and make the group leader the first child with `setpgid` called in both parent and child to avoid the race.
> > Wait for every stage, record each status, and compute the pipeline status from them with the `pipefail` setting captured at start (`(POSIX.1-2024 XCU 2.9.2)`).
> > If `pipe` or `fork` fails mid-way, kill and reap the stages already running, as bash's `make_child` does with `kill_current_pipeline`, and report a failure status.
> > On timeout, send `SIGTERM` to the group, wait a grace period, then `SIGKILL`, and still reap every child.
> >
> > Follow-up: What changes if one stage is a builtin that must run in the shell?

> [!question] L7+: A user reports that `curl ... | sh` sometimes runs the wrong script or hangs, depending on the shell; what shell implementation details could explain it?
>
> > [!success]- Answer
> > The shell reads its program from standard input, so it is sensitive to read-ahead: if it reads more than the current command, or a child that also reads stdin sees a partial stream, behavior differs by implementation and by whether the descriptor is seekable.
> > A partial download also executes a truncated script, because the parser runs each complete command as it arrives, which is part of why the pattern is dangerous ([[Piped-Installers]]).
> > POSIX also requires the shell to turn `O_NONBLOCK` off on a FIFO or terminal standard input, and dash prints a notice when it does.
> >
> > Follow-up: How would you make the installer robust against all of this without changing the shell?

> [!question] L7+: You must provide a "run this command line" feature in a multithreaded service; do you call `system`, write a small shell, or do something else?
>
> > [!success]- Answer
> > Prefer `posix_spawn` or a library wrapper with an explicit `argv`, because `fork` in a multithreaded process only keeps the calling thread, so the child may deadlock on locks held by threads that no longer exist, and `system` adds a shell parser and injection risk (see [[Async-Signal-Safety]] and [[Posix-Spawn-and-Vfork]]).
> > If the feature must accept shell syntax, run an existing shell as an isolated child with a pinned version and a minimal environment, and treat the command string as code from the user, not as data.
> > Write a custom interpreter only for a deliberately small language, test it differentially against `sh`, and keep expansions out of it.
> >
> > Follow-up: How do you cap the CPU, memory, and process count of the spawned command?

## Related

Prerequisites: [[Debugging-Bash-with-lldb]], [[Processes-fork-exec-and-wait]], [[Pipes-and-FIFOs]], [[File-Descriptors-and-Open-File-Descriptions]]
Next: [[Command-Execution-in-execute_cmd-c]], [[The-Fork-Decision-and-Exec-Optimization]], [[The-Bash-Parser]]
See also: [[The-Bash-Lexer-and-Here-Documents]], [[Word-Expansion-in-subst-c]], [[Job-Table-and-SIGCHLD]], [[Deferred-Traps-and-Signal-Safety]], [[Variable-Contexts-and-Exported-Functions]], [[Command-Hashing]], [[Building-Bash-from-Source]], [[Pipelines-and-And-Or-Lists]], [[Redirection-Order-and-Semantics]], [[Simple-Commands-and-Assignment-Prefixes]], [[Subshells-and-the-Execution-Environment]], [[Special-Built-ins-versus-Utilities]], [[Command-Search-and-PATH]], [[Exit-Status-and-Wait-Status]], [[SIGPIPE-and-EPIPE]], [[Close-on-Exec-and-Descriptor-Inheritance]], [[Posix-Spawn-and-Vfork]], [[Shellshock]], [[Command-Injection]], [[Bourne-Shell]]

Across the vault: [[Rebuild-a-Minimal-Shell-With-Job-Control]].

## Further reading

- POSIX.1-2024 Shell Command Language, chapter 2, `https://pubs.opengroup.org/onlinepubs/9799919799/utilities/V3_chap02.html`: sections 2.8 (errors and exit status), 2.9.1 to 2.9.3 (simple commands, pipelines, lists), 2.12, 2.13, and 2.15 are the contract a shell is written against.
- POSIX.1-2024 `sh` utility, `https://pubs.opengroup.org/onlinepubs/9799919799/utilities/sh.html`: the STDIN section is the source of the no-read-ahead rule.
- POSIX.1-2024 `exec` functions and rationale, `https://pubs.opengroup.org/onlinepubs/9799919799/functions/exec.html`: states that the `ENOEXEC` fallback for `execvp` is now required.
- GNU bash 5.3 source, `https://ftpmirror.gnu.org/bash/bash-5.3.tar.gz`: read `eval.c` (`reader_loop`), `execute_cmd.c` (`execute_simple_command`, `execute_pipeline`, `execute_disk_command`, `shell_execve`), `redir.c` (`add_undo_redirect`), `input.c` (`sync_buffered_stream`), and `jobs.c` (`make_child`, `wait_for`).
- dash 0.5.12 source, `https://git.kernel.org/pub/scm/utils/dash/dash.git/plain/src/eval.c?h=v0.5.12`: `eval.c` (`evalpipe`, `evalcommand`), `exec.c` (`shellexec`, `tryexec`), and `redir.c` (`savefd`) are a far smaller reading of the same design; the sibling files are at the same path with those names.
- dash master `input.c`, `https://git.kernel.org/pub/scm/utils/dash/dash.git/plain/src/input.c`: the `lseek` and `tee(2)` approach to not reading ahead on standard input.
- MIT xv6 `sh.c`, `https://raw.githubusercontent.com/mit-pdos/xv6-public/master/sh.c`: a 493-line shell with `fork`, `exec`, pipes, and redirections that is worth reading end to end before bash.
- Linux `execve(2)`, `https://man7.org/linux/man-pages/man2/execve.2.html`: the error list, the argument limits, and the interpreter-script limits.
- Linux `wait(2)`, `https://man7.org/linux/man-pages/man2/wait.2.html`: the wait status macros that every shell wraps.
- Linux `fs/binfmt_script.c` and `include/uapi/linux/binfmts.h`, `https://raw.githubusercontent.com/torvalds/linux/master/fs/binfmt_script.c`: the kernel side of `#!` and of `E2BIG`.
- NVD record for CVE-2014-6271, `https://services.nvd.nist.gov/rest/json/cves/2.0?cveId=CVE-2014-6271`: the primary record of Shellshock, a bug in how a shell treated its environment.
