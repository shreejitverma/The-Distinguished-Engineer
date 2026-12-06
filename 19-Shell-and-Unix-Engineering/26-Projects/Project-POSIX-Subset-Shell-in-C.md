---
type: playbook
track: [sde, distinguished]
level:
status: solid
last_reviewed:
sources:
  - "https://pubs.opengroup.org/onlinepubs/9799919799/utilities/V3_chap02.html"
  - "https://pubs.opengroup.org/onlinepubs/9799919799/utilities/sh.html"
  - "https://pubs.opengroup.org/onlinepubs/9799919799/utilities/wait.html"
  - "https://pubs.opengroup.org/onlinepubs/9799919799/functions/fork.html"
  - "https://pubs.opengroup.org/onlinepubs/9799919799/functions/waitpid.html"
  - "https://pubs.opengroup.org/onlinepubs/9799919799/functions/execvp.html"
  - "https://pubs.opengroup.org/onlinepubs/9799919799/functions/pipe.html"
  - "https://pubs.opengroup.org/onlinepubs/9799919799/functions/dup2.html"
  - "https://pubs.opengroup.org/onlinepubs/9799919799/functions/setpgid.html"
  - "https://git.kernel.org/pub/scm/utils/dash/dash.git/plain/src/jobs.c"
  - "https://git.kernel.org/pub/scm/utils/dash/dash.git/plain/src/exec.c"
  - "https://git.kernel.org/pub/scm/utils/dash/dash.git/plain/src/eval.c"
  - "https://git.kernel.org/pub/scm/utils/dash/dash.git/plain/src/redir.c"
  - "https://man7.org/linux/man-pages/man2/execve.2.html"
  - "https://man7.org/linux/man-pages/man2/wait.2.html"
  - "https://man7.org/linux/man-pages/man7/pipe.7.html"
  - "https://man7.org/linux/man-pages/man7/signal.7.html"
  - "https://man7.org/linux/man-pages/man2/setpgid.2.html"
  - "https://services.nvd.nist.gov/rest/json/cves/2.0?cveId=CVE-2014-6271"
  - "https://git.kernel.org/pub/scm/utils/dash/dash.git/plain/configure.ac"
---

# Project: A POSIX-Subset Shell in C

> [!summary] Claim
> A shell is a loop that parses one complete command, expands its words, and turns each command into a `fork`, a few `dup2` calls, an `execve`, and a `waitpid`; writing a 2700-line one proves you know where every file descriptor, signal disposition, and exit status comes from.

Part of [Projects](README.md) in [Shell and Unix Engineering](../README.md).

## TL;DR

- Mechanism: read text, tokenize it without expanding anything, build a tree one `complete_command` at a time, expand at execution time, then `fork`/`dup2`/`execve` in the child and `waitpid` for specific pids in the parent.
- Rule: fork only when the semantics demand a separate environment (external commands, pipeline stages, subshells, asynchronous lists, command substitutions), run builtins and functions in the shell itself with saved and restored descriptors, and close every pipe end you do not use.
- Trap: every bounded buffer in the design is a deadlock waiting for a big input, namely a here-document written to a pipe before the reader exists, a command substitution not drained before `wait`, and a write end left open in a sibling.
- Portability: POSIX fixes only that exit status 127 means not found, 126 means found but not executable, and a signal death is above 128; whether the last command of `sh -c 'a; b'` is exec'd in place, and which number a signal death reports, differ per shell (measured in the lab and the shell matrix below).
- When not to use it: never ship a hand-written shell as `/bin/sh` or as the way to run user-supplied commands; to run a program without shell semantics call `posix_spawn` or `execve` with an argument vector.

## Mental model

```mermaid
flowchart LR
  src["script text<br/>file, -c string, or stdin"] --> lex["lexer<br/>XCU 2.3, quotes kept in tokens"]
  lex --> parse["parser<br/>one complete_command"]
  parse --> tree["syntax tree<br/>simple, pipeline, list, compound"]
  tree --> run["run_node<br/>tree walk"]
  run --> exp["expansion at run time<br/>XCU 2.6 order"]
  exp --> need{"separate process<br/>needed?"}
  need -->|"builtin or function"| inproc["run in the shell<br/>save fds, apply redirs, restore"]
  need -->|"external, pipeline stage,<br/>subshell, async, $( )"| kid["fork<br/>child: dup2, close, exec or run node"]
  kid --> wait["parent: waitpid each pid<br/>decode status"]
  inproc --> st["last_status"]
  wait --> st
  st -->|"next complete_command"| parse
```

The text is tokenized once and parsed one `complete_command` at a time, so a syntax error on line 5 cannot stop line 1 from running (XCU 2.3 says each command executes before the next is tokenized).
Tokens keep their quotes, and expansion happens only when the tree is executed, which is why `$x` inside a loop body is expanded on every iteration.
The executor either runs a command inside the shell process (builtins and functions, with every redirected descriptor saved at 10 or above and restored afterwards) or forks a child that rearranges descriptors with `dup2`, closes what it does not need, and then execs or keeps walking the tree.
The parent waits for exactly the pids it created, turns each `wait` status into a shell exit status, stores it in `last_status`, and goes back to the parser.

## How it works

### The specification of the subset (what "done" means)

The shell is `msh.c` in the lab, about 2700 lines of C99, plus `labtool.c` (102 lines) for process-level probes.
It is non-interactive: a script file, `-c STRING`, or standard input.
The following are in scope, each with the specification section that defines it.

| Area | In the subset | Deliberately left out |
| --- | --- | --- |
| Lexing (XCU 2.3) | words with `'`, `"`, backslash, `$(...)`, `${...}`, backquotes; operators; comments; `IO_NUMBER`; here-documents `<<` and `<<-` | aliases, `$'...'` (see [[Dollar-Single-Quotes]]), line editing |
| Grammar (XCU 2.10) | simple commands, `!`, pipelines, `&&`, `||`, `;`, `&`, newline, `{ }`, `( )`, `if`, `while`, `until`, `for`, `case`, functions | double-bracket tests, arrays, `select`, the `function name` form |
| Expansion (XCU 2.6) | leading tilde, `$name`, `${name}` with `-`, `=`, `?`, `+` (with and without `:`), `${#name}`, `%`, `%%`, `#`, `##`, `$(...)`, `$((...))`, field splitting, `glob(3)`, quote removal | `~user`, `${x/a/b}`, locale-aware length |
| Redirection (XCU 2.7) | `<`, `>`, `>>`, `<>`, `<&`, `>&`, `<<`, `<<-`, descriptors 0 to 9 | `{var}>file`, `noclobber` |
| Execution (XCU 2.9) | command search, assignments, pipelines with `pipefail`, asynchronous lists, `wait`, subshells | job control (XCU 2.11), `trap` |
| Errors (XCU 2.8) | 126, 127, 128 plus signal; the exit-or-continue table | interactive mode |
| Builtins (XCU 2.15) | special: `:` `.` `break` `continue` `eval` `exec` `exit` `export` `readonly` `return` `set` `shift` `unset`; regular: `cd` `echo` `false` `pwd` `read` `test` `[` `true` `wait` | `trap`, `getopts`, `command`, `umask`, `printf` (the external one runs) |

The command line is `msh [-efu] [-o pipefail] [-c STRING [NAME [ARG...]]] | [FILE [ARG...]]`.
With no file and no `-c` it reads standard input.
A syntax error exits with status 2 (POSIX.1-2024 XCU 2.8.1: a non-interactive shell exits on a syntax error).

### Reading input: one command at a time, never ahead

`parse_line` parses one `complete_command` (and-or lists up to an unquoted newline) and `run_parser` executes it before the next is read.
For a script file the whole file is read into memory first.
For standard input `refill` calls `read(2)` one byte at a time until a newline, because POSIX sh requires that the shell "shall not read ahead in such a manner that any characters intended to be read by the invoked command are consumed by the shell" (POSIX.1-2024 sh, STDIN).
The cost is one system call per input byte; reading blocks is only safe if the shell can seek back to the end of the command, which a pipe does not allow.
Without this rule `printf 'cat\nfoo\n' | msh` would print nothing, because `cat` would find the descriptor already at end of file.

### Tokens are raw text, expansion comes later

The lexer follows XCU 2.3: an unquoted blank or operator character ends a word, quote characters and `$(...)`, `${...}`, and backquote units are copied verbatim into the token ("the result token shall contain exactly the characters that appear in the input unmodified, including any embedded or enclosing quotes"), and a word of digits directly followed by `<` or `>` becomes an `IO_NUMBER`.
That last rule is why `echo \2>a` writes the character 2 into the file `a` while `echo 2>a` redirects descriptor 2 (XCU 2.7 gives exactly this example).
Reserved words such as `if` and `}` are recognized by the parser only in command position, so `echo }` prints a brace.
A here-document body is consumed by the lexer at the moment it emits the `NEWLINE` token that follows the `<<` operator (XCU 2.3), which is how `cat <<A; cat <<B` reads two bodies in order.

### The tree and the operators

The tree has one node type per construct (`N_SIMPLE`, `N_PIPE`, `N_AND`, `N_OR`, `N_SEQ`, `N_ASYNC`, `N_SUBSHELL`, `N_BRACE`, `N_IF`, `N_WHILE`, `N_UNTIL`, `N_FOR`, `N_CASE`, `N_FUNC`).
`&&` and `||` have equal precedence and associate to the left (XCU 2.9.3: `false && echo foo || echo bar` and `true || echo foo && echo bar` both print only `bar`), so `parse_and_or` builds a left-leaning chain.
A pipeline of one command without `!` collapses to the command itself, so `set -e` logic only sees real pipelines.
`break`, `continue`, and `return` are not exceptions: they set a global `ctl` and a count, every list stops executing when `ctl` is set, and each loop consumes one level in `loop_ctl`.

### Expansion: a mask of quoted characters

Expansion is the part of a shell where most bugs live.
`msh` expands a raw word into a field builder that holds two parallel byte strings, the text and a mask that is 1 for every character that came from quotes or a quoted expansion.
Field splitting (XCU 2.6.5) and pathname expansion consult the mask, so `"a*"` never globs and `"$x"` never splits.
The splitting algorithm keeps a small state: after an IFS whitespace character the next IFS character of either kind is absorbed into the same delimiter, a non-whitespace IFS character closes a field even if it is empty, and a trailing delimiter does not create a trailing empty field.
`"$@"` produces one field per positional parameter and no field at all when there are none, which needs a special case when the closing quote is reached.
`"$*"` joins with the first character of `IFS`, with a space if `IFS` is unset, and with nothing if `IFS` is null (XCU 2.5.2).
Pathname expansion builds a pattern in which every quoted metacharacter is preceded by a backslash and calls `glob(3)`; if nothing matches, the field stays as written.
At startup `msh` sets `IFS` to space, tab, newline and ignores the environment's value, because XCU 2.5.3 says "the shell shall set IFS to space, tab, newline when it is invoked" and the sh rationale gives the reason: importing `IFS` "prevents many optimizations" and is a security hazard.
`export` and `readonly` are declaration utilities: their `NAME=value` operands are expanded as assignments with no field splitting, so `export x=$v` with `v="a b"` exports `a b` (XCU 2.9.1.1).

Known gaps, checked by running the same text under `msh` and under the host's `/bin/dash` (as of 2026-11): the word of `${u:-"a b"}` is expanded to a plain string and then split like any result, so `set -- ${u:-"a b"}` gives 2 parameters where dash gives 1; a `case` command with an unquoted pattern `)` inside `$(...)` is a syntax error, because the paren matcher counts parentheses instead of parsing recursively (`echo $(case x in x) echo y;; esac)` fails in `msh`); `${#x}` counts bytes, not characters, because `msh` never calls `setlocale`.

### Running a simple command (XCU 2.9.1)

`run_simple` follows the order in XCU 2.9.1.1: expand the words, then the assignments, then apply redirections.
With no command name the assignments take effect in the shell, the redirections are applied and undone, and the exit status is that of the last command substitution performed, or 0 (XCU 2.9.1.3; the lab checks that `z=$(exit 7); echo $?` prints 7).
Otherwise the command is classified in a simplified form of the order of XCU 2.9.1.4: special builtin, then function, then regular builtin, then a `PATH` search.
POSIX.1-2024 is stricter: after functions it runs only the intrinsic utilities (XCU 1.7) without a search, and any other builtin runs only when the `PATH` search succeeds in the directory it is associated with, so `msh` runs `echo` and `test` as builtins even when `PATH` would not find them.
Assignments before a special builtin persist; before anything else `msh` exports them for the duration of the command and then restores them, which XCU 2.9.1.2 requires for a utility and allows for a function (whether a function's prefix assignments persist after it returns is unspecified).
A readonly variable in an assignment prefix is a variable assignment error, which exits a non-interactive shell (XCU 2.8.1), and `msh` exits with status 2.

### From a name to a process: search, fork, exec, wait

External commands run through `fork`, `child_exec`, and `wait_pid`.
`find_command` walks `PATH` (an empty element means the current directory), keeps only regular files, and remembers whether it saw a file that exists but is not executable.
`exec_path` calls `execve(2)` with an environment rebuilt from the exported variables.
If `execve` fails with `ENOEXEC` the shell must run the file as a script (POSIX.1-2024 XCU 2.9.1.6), which `msh` does by exec'ing itself with the file as operand; XCU 2.9.1.6 also allows a heuristic that rejects files that cannot be scripts, and `msh` uses the one the standard's note names, a NUL byte before a newline "within a fixed-length prefix of the file", with the prefix length its own choice of 256 bytes (`looks_binary` in `msh.c`; the standard fixes no length), and then reports 126.
The `execvp` rationale records the history: many implementations return `ENOEXEC` from `execve` for a script and let `execlp` and `execvp` fall back to a shell, which POSIX.1-2024 now requires, and the standard leaves the process name (`argv[0]`) of that fallback shell unspecified (POSIX.1-2024 execvp RATIONALE).
The error mapping is the one dash uses (dash `src/exec.c`, `shellexec`): `ENOENT`, `ENOTDIR`, `ELOOP`, and `ENAMETOOLONG` give 127, everything else gives 126.
The parent decodes `waitpid` status as `WEXITSTATUS` for a normal exit and 128 plus the signal number for a signal death (XCU 2.8.2 requires "greater than 128" and allows more than 255; ksh93 uses 256 plus N and yash 384 plus N, see Portability).
The parent always waits for specific pids, never `wait(-1)`, so an asynchronous child that finishes early is not reaped by an unrelated foreground wait.

### Pipelines (XCU 2.9.2)

`run_pipeline` creates one pipe per boundary with `pipe(2)` and sets `FD_CLOEXEC` on both ends, forks one child per stage, and in each child calls `dup2` onto descriptors 0 and 1 and closes every other end.
The parent closes its copy of each write end as soon as the child that owns it exists, and closes the read end once the next child has been forked.
If any process keeps a write end open, the reader never sees end of file; the `pipe(7)` page says an application using `pipe` and `fork` "should use suitable close(2) calls to close unnecessary duplicate file descriptors; this ensures that end-of-file and SIGPIPE/EPIPE are delivered when appropriate", and the lab's `echo hi | cat` under a timeout is the test for it.
A stage that is a builtin or function runs in the forked child, so `echo hi | read x` cannot assign `x` in the parent (XCU 2.13 allows an implementation to run any stage in the current environment; `msh` does not).
dash does the same dance in `evalpipe` (dash `src/eval.c`): `pipe`, `forkshell`, then in the child `dup2(prevfd, 0)` and `dup2(pip[1], 1)` with the originals closed, and in the parent `close(prevfd)` and `close(pip[1])`.
The status is the last command's, unless `pipefail` is set, in which case it is the last non-zero status; `!` negates the result after that (XCU 2.9.2 table, which also says the `pipefail` setting at the start of the pipeline is the one that counts).
The shell waits for every stage even though POSIX only requires waiting for the last one ("may also wait for all commands"), so no stage becomes a zombie.
A writer whose reader has exited gets `SIGPIPE`, which `msh` leaves at its default disposition, so `yes | head -n 1` ends and, with `pipefail`, `msh` reports 141 (128 plus 13).

### Asynchronous lists and `wait` (XCU 2.9.3.1, 2.12)

`cmd &` forks a subshell that does two things before running the list.
It sets `SIGINT` and `SIGQUIT` to ignored, because with job control disabled "the commands in the list shall inherit from the shell a signal action of ignored (SIG_IGN) for the SIGINT and SIGQUIT signals" (XCU 2.12), and it opens `/dev/null` onto descriptor 0, because "if, and only if, job control is disabled, the standard input for the subshell ... shall initially be assigned" `/dev/null` (XCU 2.9.3.1); an explicit `<file` in the list is applied later and wins.
dash's `forkchild` does the same for `FORK_BG`: `ignoresig(SIGINT); ignoresig(SIGQUIT);` and, for the first process of the job, `close(0); sh_open(_PATH_DEVNULL, O_RDONLY, 0)` (dash `src/jobs.c`).
The parent records `$!` and the pid in a table of 1024 entries; `wait` with no operand waits for all of them, `wait PID` waits for one, and an unknown pid returns 127 (POSIX.1-2024 wait: an unknown pid is treated "as if they were known process IDs that exited with exit status 127").
The exit status of the asynchronous list itself is 0.
`execve` resets caught signals to default but leaves ignored ones ignored (execve(2): "the dispositions of any signals that are being caught are reset to the default"), so the ignore set in the child survives into the exec'd program, which is what the lab's `labtool sigdisp` probe observes.

### Redirections (XCU 2.7)

`apply_redirs` processes redirections left to right.
A redirection that runs in the shell process (a builtin, a function, or a compound command) first saves the target descriptor with `fcntl(fd, F_DUPFD_CLOEXEC, 10)`, so the copy cannot be inherited by anything and does not collide with the 0 to 9 range that POSIX requires users to be able to use; `rs_restore` puts it back with `dup2` or closes the descriptor if it was not open before.
In a forked child no saving is needed.
That is why `2>&1 >/dev/null` and `>/dev/null 2>&1` differ: the first points descriptor 2 at the pipe and then descriptor 1 at the null device, the second sends both to the null device.
A failed redirection on a command with a name gives status 1 and the command does not run; on a special builtin in a non-interactive shell it exits the shell (XCU 2.8.1 table).
`exec` with no command applies its redirections permanently, which is how `exec 3>file` opens a descriptor for the rest of the script.

### Here-documents: where the body lives

The body is expanded (unless the delimiter had any quoting) and written to a file created with `mkstemp` in `$TMPDIR`, unlinked immediately, rewound with `lseek`, and passed as the descriptor.
Writing the body to a pipe from the shell itself is wrong for a large body: the pipe holds 65536 bytes on Linux (pipe(7)), the shell would block in `write` before it had forked the reader, and nothing would ever read.
dash avoids this explicitly (dash `src/redir.c`, `openhere`): when the body is longer than `PIPESIZE` (defined as `PIPE_BUF` when that is defined) it uses a `memfd_create` descriptor where available, and otherwise forks a child whose only job is to `xwrite` the body into the pipe.
The lab's 220000-byte here-document is the test for this.

### Command substitution (XCU 2.6.3)

`run_capture` creates a pipe with `FD_CLOEXEC`, forks, points the child's descriptor 1 at the write end, and runs the text with `run_string` in the child.
The parent closes the write end, reads until end of file, and only then calls `waitpid`; waiting first would deadlock as soon as the output exceeds the pipe capacity, and the lab substitutes 200000 bytes to prove the order.
Trailing newlines are removed, interior ones are kept (XCU 2.6.3), and the child's status is remembered for the "no command name" rule above.
Because the child is a fork, assignments inside `$(...)` do not reach the parent, which XCU 2.13 requires: "Command substitution, commands that are grouped with parentheses, and asynchronous AND-OR lists shall be executed in a subshell environment".

### Errors and `set -e` (XCU 2.8.1, set -e)

`set -e` is a counter, not a flag check at every command.
`noerr` is incremented while evaluating the left side of `&&` and `||`, the condition of `if` and `while`, and a pipeline starting with `!`; a failing simple command, pipeline, or subshell exits the shell only when `noerr` is zero.
This reproduces the exceptions in the `set` description: "The -e setting shall be ignored when executing the compound list following the while, until, if, or elif reserved word, a pipeline beginning with the ! reserved word, or any command of an AND-OR list other than the last", and it also reproduces the famous consequence that a function called in an `if` condition runs with `-e` ignored throughout its body (the corpus case `19-errexit` shows `after-f` printed).
The same spec text says the setting applies to each subshell environment separately: in `set -e; (false; echo one) | cat; echo two` the subshell exits at `false`, and `two` is still printed because the pipeline status is zero.

### What job control would add (not implemented)

XCU 2.11 requires an interactive shell to put each job in its own process group and hand it the terminal.
dash's `forkchild` and `forkparent` show the shape: the child calls `setpgid(0, pgrp)` and, for a foreground job, `xxtcsetpgrp(pgrp)`, under the comment "This can fail because we are doing it in the parent also", and the parent calls `setpgid(pid, pgrp)` too, under the mirror comment "This can fail because we are doing it in the child also" (dash `src/jobs.c`, `forkchild` and `forkparent`), because whichever runs first must win.
The parent then waits with the terminal reassigned (`xxtcsetpgrp(rootpid)` in `waitforjob`).
The rest of the machinery is covered in [[Job-Control-Signals]], [[fg-bg-jobs-and-the-Foreground-Process-Group]], and [[Sessions-Process-Groups-and-Controlling-Terminals]]; this project stops where the terminal begins.

### The test suite that defines done

The lab has two layers.
The golden corpus is 26 scripts (`corpus/NN-name.case`) with expected stdout plus `exit=N` (`NN-name.expected`); msh must match byte for byte, and so must the shell under test, which is what makes the goldens trustworthy rather than self-fulfilling (native zsh has per-case goldens, `NN-name.zsh.expected`, for three cases because it does not split unquoted expansions and treats an unmatched glob as an error, which aborts the sourced case file with status 126 in zsh 5.9 on macOS, Alpine, and Debian).
The process tests assert what a C shell must get right and a corpus cannot show: exit statuses 126, 127, 143, and 137; `ENOEXEC` and the NUL heuristic; `SIGINT`, `SIGQUIT`, and stdin of asynchronous lists; no leaked descriptor above 2 in pipeline stages, substitutions, and redirected groups; no hang on `echo hi | cat`; `SIGPIPE` and `pipefail`; a 40-stage pipeline; the 220000-byte here-document; the 200000-byte substitution; stdin read without read-ahead; early commands running before a syntax error; non-interactive exit rules; `set -u`, `set -f`, and `set -e` subshell rules; `IFS` from the environment; declaration utilities; `$$` and `$!`; the status kept after a bare `wait`; and the fork-versus-exec decision.

### Review checklist for the project

1. Every `pipe` end is closed in every process that does not use it; every pipe and saved descriptor is `FD_CLOEXEC` or explicitly closed before an `exec`.
2. The parent never `wait`s before it drains a pipe it created for output capture.
3. Exit status mapping: 127 for not found, 126 for found but unusable, 128 plus N for signals, and the status of `$(...)` preserved for an assignment with no command.
4. `$$` does not change in subshells; `$!` changes only for asynchronous lists; `$?` is preserved into a subshell.
5. Special builtin errors exit a non-interactive shell; regular builtin errors do not; syntax errors exit with 2.
6. No read-ahead on standard input; a here-document never depends on a bounded pipe.
7. Asynchronous lists get `/dev/null` for stdin and ignore `SIGINT` and `SIGQUIT`.
8. No `strcpy`, `sprintf`, or unbounded copy of input-sized data into a fixed buffer; the build is warning-free at `-Wall -Wextra` (the lab builds with `-Werror`) and the corpus is clean under AddressSanitizer and UndefinedBehaviorSanitizer.
9. The tests would fail if the behavior were absent: each one uses a real payload size, a real fork or exec, and a timeout through `labtool`.

## Numbers and limits

| Quantity | Value | Source |
| --- | --- | --- |
| `msh.c` size | 2710 lines, 72728 bytes; `labtool.c` 102 lines | `wc -l` and `ls -l` in this job, 2026-11-29 |
| `msh` binary | 87416 bytes (`cc -std=c99 -O1`, Apple clang 21.0.0, arm64); a rebuild with the same flags gave 87408 | measured here, 2026-11-29; the size varies by a few bytes between builds |
| Startup, 500 runs of `-c :` through a `/bin/sh` loop | msh 1.44 s, dash 1.10 s, bash 5.3.15 5.44 s (about 2.9, 2.2, 10.9 ms per run) | measured here once, macOS 27.3 arm64, `time -p`, no repetitions, indicative only |
| Three-stage pipeline `true \| true \| true`, 300 runs | msh 1.52 s, dash 1.21 s (about 5.1 and 4.0 ms per run) | measured here once, same caveats |
| Linux pipe capacity | 65536 bytes (16 pages of 4096) since Linux 2.6.11 | pipe(7), man7.org |
| `PIPE_BUF` | at least 512 by POSIX; 4096 on Linux | pipe(7); the matrix measured 512 on macOS and 4096 on Linux |
| macOS pipe buffer | starts at 16 KiB and grows to 64 KiB (65536 bytes measured) | shell matrix, 2026-10 |
| Here-document in the lab | 220000 bytes (20000 lines of 11 bytes) | lab test, 3.4 times the Linux pipe capacity |
| Command substitution in the lab | 200000 bytes | lab test |
| Pipeline in the lab | 40 stages | lab test |
| Redirection descriptors | 0 to 9 required by POSIX.1-2024 XCU 2.7; `msh` accepts 0 to 9 and keeps its saved copies at 10 and above | spec and `msh.c` |
| Asynchronous child table | 1024 entries in `msh`; POSIX only requires remembering the most recent `{CHILD_MAX}` | `msh.c`; POSIX.1-2024 XCU 2.9.3.1 |
| Signal death status | 128 plus N in most shells, 256 plus N in ksh93, 384 plus N in yash | shell matrix, 2026-10 |
| Sanitizers | 26 corpus scripts run under AddressSanitizer and UndefinedBehaviorSanitizer with no report | measured here, Apple clang 21.0.0, 2026-11-29 |
| Recursion depth | no limit: `f() { f; }; f` ends with status 139 (`SIGSEGV`) | measured here |
| Lab status | 29 bats tests pass under the host's `sh` (macOS bash 3.2.57 in POSIX mode) | final of several runs, 2026-11-29; the full matrix is run by the integrator |

The startup numbers include the fork and exec of the measured shell by the loop's own shell, so they show only that a 2700-line shell with a linear variable table starts in the same range as dash; they are not a benchmark.
`msh` looks variables up linearly and rebuilds `envp` for every external command, which costs O(variables) per exec and is irrelevant at script sizes.

## Portability

Rows are shells; columns are behaviors a shell implementer has to choose.
"Lab" means the lab asserts it per family in `test.bats`; "matrix" means the vault's shell matrix measured it (2026-10); "spec" cites POSIX.1-2024.

| Shell | Last command of `-c 'a; b'` exec'd in place | `IFS` imported from the environment | `export x=$v` splits `v` | Signal death status | Asynchronous `SIGINT` and `SIGQUIT` | Bare `wait` forgets finished jobs |
| --- | --- | --- | --- | --- | --- | --- |
| POSIX sh (spec) | not addressed in the sections read | no: shell sets `IFS` at invocation (XCU 2.5.3) | no: declaration utility (XCU 2.9.1.1) | above 128 (XCU 2.8.2) | ignored (XCU 2.12) | n/a |
| msh (this project) | no, always forks (lab) | no (lab) | no (lab) | 128 plus N (lab: 143, 137) | ignored (lab) | no, keeps statuses (lab) |
| macOS bash 3.2.57 | no (lab) | no (lab) | no (lab) | 128 plus N (matrix) | ignored (matrix) | forgets all (lab, matrix) |
| bash 5.1 and later | yes (lab, matrix) | no (lab) | no (lab) | 128 plus N (matrix) | ignored (matrix) | forgets all (lab, matrix) |
| zsh native | yes (lab, matrix) | no (lab) | no (lab); unquoted `$v` is never split (lab) | 128 plus N (matrix) | ignored (matrix) | keeps (lab, matrix) |
| zsh `--emulate sh` | yes (lab, matrix) | no (lab) | no (lab) | 128 plus N (matrix) | ignored (matrix) | keeps (lab, matrix) |
| dash | upstream builds yes (Alpine 0.5.12, Homebrew 0.5.13 on macOS), Debian 13's 0.5.12-12 package no (matrix 2026-12; the lab does not assert dash because the build decides) | no (lab) | no (lab) | 128 plus N (matrix) | ignored (matrix) | keeps (lab, matrix) |
| ksh93 (u+m 1.0.10 and u+ 2012) | yes (lab, matrix) | no (lab) | no (lab) | 256 plus N (matrix) | ignored (matrix) | keeps (lab, matrix) |
| mksh | no (lab, matrix) | no (lab) | no (lab) | 128 plus N (matrix); a `SIGTERM` that lands before the child's `execve` can be swallowed | ignored in R59 2025/04/26, left at default in Alpine's R59 2020/10/31 (matrix) | forgets a job that was still running when the bare `wait` began (lab, matrix) |
| yash | yes (lab, matrix) | no (lab) | no (lab) | 384 plus N (matrix) | ignored (matrix) | forgets all (lab, matrix) |
| posh 0.14.1 | no (lab, matrix) | yes: inherits it (lab) | yes: splits (lab) | 128 plus N (matrix) | left at default (matrix) | forgets a job that was still running when the bare `wait` began (lab, matrix) |
| BusyBox ash 1.37.0 | yes (lab, matrix) | no (lab) | no (lab) | 128 plus N (matrix) | ignored (matrix) | keeps (lab, matrix) |

The `IFS` and `export` columns were also run by hand in the shell matrix's Debian and Alpine images on 2026-11-29 (dash, bash, zsh, ksh93, mksh, yash, posh, BusyBox ash): only posh imported `IFS` (2 fields) and split `export x=$v` (`[a]`).
The "bash 5.1 and later" row is the lab's version arm (`5.[1-9]*`); bash 4.5 to 5.0 is not covered by the matrix notes and the lab does not assert it.

Utilities the lab depends on, and what to expect from each userland:

| Utility | Why the lab uses it | Difference that matters |
| --- | --- | --- |
| `wc -c` | counts the here-document bytes | the macOS (BSD) `wc` pads the number with leading spaces (measured here: `printf abc \| wc -c` prints spaces then 3), so the lab strips spaces with `tr -d ' '` and accepts any width |
| `head -c N /dev/zero \| tr '\000' a` | builds a 200000-byte payload without an interpreter | the matrix images have no `python3`, so the payload comes from `head`, `tr`, and `awk` |
| `yes`, `head -n 1` | a writer that must die of `SIGPIPE` | all present in GNU, BSD, and BusyBox; only the exit statuses are asserted |
| `kill`, `sleep` | external commands, so the shell has to fork, exec, and wait | the lab never uses a builtin where a fork is the point |
| `awk` | generates the large here-document script | any awk works because the program only prints |

## Worked example

The lab is [lab](../labs/26-project-posix-subset-shell-in-c/).
`msh-build.sh` compiles `msh.c` and `labtool.c` with `"${CC:-cc}" -std=c99 -O1 -Wall -Wextra -Werror` (a missing compiler is a test failure, never a skip), and `test.bats` drives them.
`msh.c` defines `_XOPEN_SOURCE 700` rather than `_POSIX_C_SOURCE 200809L` because `realpath` is an XSI function: under `-std=c99` glibc and musl declare it only with the XSI macro, and gcc 14 rejects the implicit declaration (Alpine and Debian matrix images, 2026-12).
The heart of the shell is `run_pipeline`, shown here as a simplified excerpt that omits the `pipe` failure path and the `bang` bookkeeping:

```c
static int run_pipeline(Node *n) {
  int nc = n->ncmds;
  pid_t *pids = xmalloc((size_t)nc * sizeof *pids);
  int prev = -1, pfd[2] = {-1, -1};
  for (int i = 0; i < nc; i++) {
    pfd[0] = pfd[1] = -1;
    if (i < nc - 1) pipe_cloexec(pfd);        /* both ends FD_CLOEXEC */
    pid_t pid = xfork();
    if (pid == 0) {
      if (prev >= 0 && prev != 0) dup2(prev, 0);
      if (pfd[1] >= 0 && pfd[1] != 1) dup2(pfd[1], 1);
      if (prev > 2) close(prev);
      if (pfd[0] > 2) close(pfd[0]);
      if (pfd[1] > 2) close(pfd[1]);
      shell_exit(run_child_node(n->cmds[i]));   /* exec directly if simple */
    }
    pids[i] = pid;
    if (prev >= 0) close(prev);                 /* parent drops its copies */
    if (pfd[1] >= 0) close(pfd[1]);
    prev = pfd[0];
  }
  int st = 0, failed = 0;
  for (int i = 0; i < nc; i++) {
    int s = wait_pid(pids[i]);                  /* by pid, never wait(-1) */
    if (i == nc - 1) st = s;
    if (s != 0) failed = s;
  }
  if (opt_pipefail && failed) st = failed;
  free(pids);
  return st;
}
```

The test that guards the descriptor discipline runs `labtool fds` (which prints any open descriptor from 3 to 63) at five places, and `labtool` itself closes everything above 2 before it starts the shell, so what is printed is what `msh` leaked or deliberately kept:

```bash
@test "no descriptor above 2 leaks into pipeline stages, command substitutions or redirected compound commands" {
  run_msh_c '"$1" fds | cat; echo x | "$1" fds; v=$("$1" fds); echo "$v"; { "$1" fds; } >out; cat out; exec 3>f; "$1" fds' lab "$TOOL"
  [ "$status" -eq 0 ]
  [ "${lines[0]}" = none ]
  [ "${lines[1]}" = none ]
  [ "${lines[2]}" = none ]
  [ "${lines[3]}" = none ]
  [ "${lines[4]}" = "fd 3" ]
}
```

The last line is the control: `exec 3>f` opens a descriptor on purpose, so the probe must find it; a probe that always printed `none` would fail there.

Expected output (captured on the host: macOS 27.3 arm64, bats with `LAB_SHELL` unset, so `sh` is bash 3.2.57 in POSIX mode; final run on 2026-11-29, after the fixes of earlier runs):

```text
1..29
ok 1 the build script compiles msh and labtool under the shell under test
ok 2 msh runs a command and prints its output
ok 3 golden corpus: msh reproduces every expected output and exit status
ok 4 golden corpus: the shell under test prints the same, so the goldens are what real shells print
ok 5 native zsh keeps an unquoted expansion in one field, every other shell splits it
ok 6 exit status 127 for a missing command, 126 for a file that cannot run, 128+n for a signal
ok 7 a script without a shebang runs through the ENOEXEC fallback, a file with a NUL before the first newline gives 126
ok 8 an asynchronous list gets stdin from /dev/null and ignores SIGINT and SIGQUIT, a foreground command does not
ok 9 an explicit redirection overrides the /dev/null stdin of an asynchronous list
ok 10 no descriptor above 2 leaks into pipeline stages, command substitutions or redirected compound commands
ok 11 pipelines terminate: every write end is closed, and SIGPIPE ends the writer
ok 12 pipefail reports the last non-zero status, and ! negates after pipefail is applied
ok 13 a forty-stage pipeline delivers its data
ok 14 a here-document of 220000 bytes works, so the body does not travel through a bounded pipe
ok 15 a command substitution of 200000 bytes works, so the parent drains the pipe before it waits
ok 16 two here-documents on one line are read in order after the newline
ok 17 a script on standard input is read without read-ahead, so a child sees the rest of it
ok 18 an earlier command runs before a later syntax error, then the shell exits with status 2
ok 19 non-interactive error consequences: readonly assignment and special built-in redirection exit, others do not
ok 20 set -u makes an unset expansion fatal, set -f turns off pathname expansion
ok 21 set -e applies to each subshell separately and to the failure of a whole pipeline, not to its stages
ok 22 msh ignores IFS from the environment, as POSIX requires, and posh does not
ok 23 export and readonly are declaration utilities in msh, and not in posh
ok 24 $$ names the original shell in a subshell and a command substitution, $! names the last async child
ok 25 msh keeps the status of a job after a bare wait, and the families that forget it are the ones the matrix named
ok 26 wait returns 127 for a pid that is not a child, and exec replaces the shell
ok 27 redirections are applied left to right
ok 28 arithmetic uses C constants: octal, hexadecimal, and truncating division
ok 29 msh forks for the last command of -c, while some shells exec it in place
```

The observations the tests assert, as printed by the shell itself (host run, then the same lines under `labtool reset`):

```text
$ msh -c '"$1" sigdisp & wait; "$1" sigdisp' lab labtool
INT=ign QUIT=ign
INT=dfl QUIT=dfl
$ msh -c 'sleep 5 & kill -TERM $!; wait $!; echo "term=$?"'
term=143
$ msh -c 'f() { f; }; f'; echo $?
139
```

The last command is not a test; it records the missing recursion limit named in the Numbers table.

## Pitfalls

> [!warning] A here-document written to a pipe before the reader exists
> Trigger: the shell creates a pipe, writes the whole body, and only then forks the command that reads it.
> Symptom: small bodies work; a body larger than the pipe capacity (65536 bytes on Linux, pipe(7)) hangs the shell forever in `write`.
> Fix: use a temporary file or `memfd_create`, or fork a writer, as dash does in `openhere` (dash `src/redir.c`); the lab's 220000-byte body is the regression test.

> [!warning] Waiting for a command substitution before reading its output
> Trigger: `x=$(cmd)` implemented as fork, `waitpid`, then read.
> Symptom: output above the pipe capacity blocks the child in `write`, the parent blocks in `waitpid`, and the script hangs only for large outputs, which makes it a production-only bug.
> Fix: read to end of file first, then wait, as `run_capture` does; the lab substitutes 200000 bytes.

> [!warning] A leaked write end
> Trigger: a pipeline stage (or any later fork) inherits the write end of a pipe it does not use, or the parent keeps its copy open.
> Symptom: the reader never sees end of file, so `producer | consumer` hangs after the producer exits; `pipe(7)` names the cure as closing the unnecessary duplicates.
> Fix: close every unused end in every process, and make every pipe `FD_CLOEXEC` so an `exec` cannot carry a stray copy; the lab's `echo hi | cat` under a 20-second kill is the test.

> [!warning] Reading standard input ahead of the script
> Trigger: a shell reads its script from stdin in blocks, or a child such as `cat` or `read` is started while the shell holds buffered input.
> Symptom: the child sees end of file or the middle of a line, and the shell then interprets the data the child should have consumed; POSIX sh forbids this: the shell "shall not read ahead in such a manner that any characters intended to be read by the invoked command are consumed by the shell".
> Fix: read one line at a time without buffering beyond it (`msh` reads byte by byte), or use a seekable descriptor and seek back; the lab runs `printf 'cat\nfoo\nbar\n' | msh`.

> [!warning] A command that eats the loop's input
> Trigger: `printf 'a\nb\nc\n' | while read -r x; do echo "got $x"; cat >/dev/null; done`, or any command in a `while read` body that reads the same standard input.
> Symptom: the loop runs once; the inner command consumed `b` and `c` (measured with `msh`: it prints only `got a`).
> Fix: give the inner command its own input, `cat </dev/null`, or read the loop's data from another descriptor with `while read -r x <&3`.

> [!warning] Mapping `execve` errors wrongly
> Trigger: returning 127 for every failed `execve`, or running a binary blob as a script.
> Symptom: a non-executable file reports "not found", scripts that call `./tool` get the wrong status, and garbage files print confusing "command not found" lines for their own bytes.
> Fix: 127 only for `ENOENT`, `ENOTDIR`, `ELOOP`, and `ENAMETOOLONG`, 126 otherwise (dash `src/exec.c`, `shellexec`), fall back to a shell on `ENOEXEC` (POSIX.1-2024 XCU 2.9.1.6), and reject a file with a NUL byte before its first newline with 126; the lab has all three files.

> [!warning] Importing `IFS` from the environment
> Trigger: a shell that takes `IFS` from its environment as it takes `PATH`.
> Symptom: a caller that exports `IFS=:` changes how every script's unquoted expansions split; posh 0.14.1 does this (measured in the lab and the shell matrix), and the POSIX sh rationale lists the performance and security reasons for ignoring it.
> Fix: set `IFS` to space, tab, newline at startup (XCU 2.5.3); the lab asserts per family.

> [!warning] `set -e` inside a function called from a condition
> Trigger: `set -e; f() { false; echo after; }; if f; then ...; fi`.
> Symptom: `after` prints, because the failure inside `f` happens while `-e` is being ignored, and nobody notices that the function is not protected (corpus case `19-errexit`).
> Fix: do not rely on `set -e` inside functions used as conditions; check statuses explicitly, and read [[errexit-Semantics-and-Exceptions]] for the full rules.

> [!warning] Stealing statuses with `wait(-1)`
> Trigger: reaping with `wait(-1)` or `waitpid(-1, ...)` in a foreground wait loop.
> Symptom: an asynchronous child that finishes during a pipeline is reaped by the wrong wait, and a later `wait $!` returns 127 (`waitpid(2)` returns whichever child ends first when asked for any child).
> Fix: wait for the pids you created, and keep the status of asynchronous jobs in a table until `wait` asks for them, as `msh` does.

> [!warning] Environment functions and import hazards
> Trigger: a shell that parses function definitions out of environment variable values.
> Symptom: Shellshock, CVE-2014-6271: "GNU Bash through 4.3 processes trailing strings after function definitions in the values of environment variables, which allows remote attackers to execute arbitrary code via a crafted environment" (NVD, published 2014-09-24); see [[Shellshock]].
> Fix: do not import code from the environment; `msh` imports only variables with valid names, as XCU 2.5.3 requires, and never interprets a value as code.

## Security and robustness

A shell is an interpreter that runs with the caller's authority, so every place it turns data into code is a boundary: `eval`, `.`, command substitution, and `PATH` lookup.
`msh` keeps the list short and explicit: it executes only text given to `-c`, a script file, standard input, `eval`, or `.`, and it never evaluates an environment variable's value.
Its `PATH` search treats an empty element as the current directory (the historical meaning), so a script run with an empty `PATH` component executes whatever is in the working directory; see [[PATH-Hijacking]].
Here-document files are created with `mkstemp` (mode 0600), unlinked at once, and live only as an open descriptor; they sit in `$TMPDIR`, which an attacker who controls the environment can point somewhere surprising, so a setuid use of this shell would need a fixed directory (see [[Temporary-File-Attacks]]).
The pipes the shell creates and the descriptors it saves are `FD_CLOEXEC`, so an exec'd child cannot inherit the shell's saved copies or a pipe it never owned; descriptors opened by a script's own redirections are inherited on purpose.
The robustness gaps are real and should be stated: there is no recursion limit (`f() { f; }; f` crashes with `SIGSEGV`), the syntax tree is never freed (a long-running script grows without bound), a script that exceeds 1024 asynchronous children loses the ability to `wait` for the rest, there is no fuzzing, and the sanitizer run covered only the 26 corpus scripts and a few probes.
The parser is C code reading untrusted text: every buffer is a growing `Buf`, diagnostics use `snprintf` into a fixed buffer, and the code contains no `strcpy`, `sprintf`, or `gets`; none of that substitutes for a fuzzing campaign before the parser faces hostile input.
Never use this shell to run user-supplied command strings with elevated privileges; the safe pattern for running a program with attacker-influenced arguments is `execve` or `posix_spawn` with an argument vector, which has no quoting layer to attack (see [[Command-Injection]] and [[Argument-Injection-and-Double-Dash]]).

## The principal's view

The decision is almost never "write a shell".
A staff-plus engineer builds a POSIX-subset shell once, as a forcing function, because it is the shortest path to understanding where descriptors, signals, and statuses come from; the knowledge pays back in every debugging session about hung pipelines, zombie processes, and wrong exit codes.
The trade-off is the opposite of what the code size suggests: the first 2000 lines are easy and the last 20 percent (job control, traps, locale-aware expansion, every historical quirk of `echo`, `test`, and `read`) is where real shells spend decades.
The shipping decision follows from that.
For `/bin/sh` use dash or BusyBox ash and test scripts across them ([[Cross-Shell-CI-Matrices]]).
For an interactive shell use bash or zsh.
For "run this command and capture the output" in a service, use `posix_spawn` or `execve` with an argument vector in a language with a real process API and no shell in the middle ([[Posix-Spawn-and-Vfork]]).
For an embedded command language with restricted authority (an installer, a CI runner, a container entrypoint), a small purpose-built interpreter is defensible, but then it should not claim to be POSIX sh, should be written in a memory-safe language or fuzzed continuously, and should have no `eval` and no environment import.
The cost the project teaches is the cost of every bounded buffer, every inherited descriptor, and every status that must survive a `fork`; the design rule that falls out is to make each of them explicit, close them early, and test them with payloads larger than the kernel's buffers.

## Interview questions

> [!question] L5: What system calls does `ls | wc -l` cause in a shell, in order?
>
> > [!success]- Answer
> > The shell calls `pipe` once, then `fork` twice.
> > Each child calls `dup2` to put one end of the pipe on descriptor 1 (the `ls` side) or descriptor 0 (the `wc` side), closes both original pipe descriptors, and calls `execve`.
> > The parent closes both pipe ends and calls `waitpid` for each child.
> > If the parent kept the write end open, `wc` would never see end of file.
> >
> > Follow-up: Which descriptors would you mark `FD_CLOEXEC`, and why does the mark not replace the explicit closes?

> [!question] L5: Why does `echo hi | read x; echo "$x"` print an empty line in most shells?
>
> > [!success]- Answer
> > Each stage of a pipeline runs in its own subshell environment unless the shell chooses otherwise (POSIX.1-2024 XCU 2.13).
> > The `read` builtin runs in a forked child, so its assignment dies with the child.
> > Some shells run the last stage in the current environment, which makes the same script print `hi`; measured on the host, 2026-11-29: zsh 5.9, ksh93u+ 2012-08-01, and bash 5.3.15 with `shopt -s lastpipe` print `[hi]`, while dash and bash without `lastpipe` print `[]`.
> >
> > Follow-up: How would you restructure the script so it works in every shell?

> [!question] L5: Predict the output of `{ echo out; echo err >&2; } 2>&1 >/dev/null | cat` and of the same group with `>/dev/null 2>&1`.
>
> > [!success]- Answer
> > The first prints `err`, and the second prints nothing.
> > Redirections apply left to right (XCU 2.7).
> > In the first, descriptor 2 is duplicated from descriptor 1 while descriptor 1 is still the pipe, and then descriptor 1 goes to the null device.
> > In the second, descriptor 1 goes to the null device first, so the duplicate of it for descriptor 2 does too.
> > The lab asserts both lines.
> >
> > Follow-up: Which descriptor numbers does the shell have to save and restore when the same redirections are applied to a builtin?

> [!question] L6: Debug this script: it prints `got a` and stops, although the input has three lines.
>
> ```sh
> printf 'a\nb\nc\n' | while read -r x; do
>   echo "got $x"
>   cat >/dev/null
> done
> ```
>
> > [!success]- Answer
> > `cat` inherits the loop's standard input and reads the rest of it, so `read` finds end of file on the next iteration.
> > A shell must not read ahead of what it consumes (POSIX sh, STDIN) precisely so that children can do this, which makes it a feature that bites here.
> > Give the inner command its own input with `cat </dev/null`, or read the data from another descriptor with `while read -r x <&3` and open it with `exec 3<file`.
> >
> > Follow-up: Why does `msh` read one byte at a time when its script comes from standard input but not when it comes from a file?

> [!question] L6: Why must the parent read from the pipe before it calls `waitpid` when it implements `$(...)`?
>
> > [!success]- Answer
> > The child writes into a pipe that holds a bounded amount (65536 bytes on Linux, pipe(7)).
> > Once the buffer is full the child blocks in `write`, so it never exits, and a parent blocked in `waitpid` never reads.
> > The failure appears only above the capacity, so tests with small outputs pass.
> > The lab substitutes 200000 bytes.
> >
> > Follow-up: What changes if the output goes to a file instead of a pipe, and what do you lose?

> [!question] L6: What exit status must a shell report for a missing command, for a file that exists but is not executable, and for a command killed by `SIGTERM`?
>
> > [!success]- Answer
> > 127 for a missing command, 126 for a found file that cannot be executed, and a value above 128 for a signal (POSIX.1-2024 XCU 2.8.2).
> > Most shells use 128 plus the signal number, so `SIGTERM` gives 143; ksh93 uses 256 plus N and yash 384 plus N.
> > POSIX allows values above 255 for exactly this reason.
> > A script that tests for 143 therefore works in dash and bash and not in yash.
> >
> > Follow-up: How can a script portably tell "the command was killed by a signal" from "the command exited with 143"?

> [!question] L6: Why is a here-document body not written to a pipe by the shell?
>
> > [!success]- Answer
> > The shell would write the body before the reader process exists or while it is blocked on something else, and any body larger than the pipe capacity blocks the shell in `write` with no reader to drain it.
> > dash uses a `memfd_create` descriptor for bodies longer than `PIPESIZE`, and otherwise forks a process that only writes (dash `src/redir.c`, `openhere`).
> > `msh` uses an unlinked temporary file.
> > The lab uses 220000 bytes, which is more than three times the Linux capacity.
> >
> > Follow-up: What is the difference in failure behavior between a temporary file and a `memfd` when `/tmp` is full or read-only?

> [!question] L7: Design the changes needed to add interactive job control to `msh`.
>
> > [!success]- Answer
> > Put every pipeline in its own process group: both parent and child call `setpgid` so that whichever runs first wins (dash does this in `forkchild` and `forkparent`).
> > Give a foreground job the terminal with `tcsetpgrp`, and take it back after `waitpid` (`waitforjob` calls `xxtcsetpgrp(rootpid)` in dash).
> > Wait with `WUNTRACED` so stops are reported, keep a job table, handle `SIGCHLD`, and ignore `SIGTTOU`, `SIGTTIN`, and `SIGTSTP` in the shell itself.
> > Children must restore default dispositions before `exec`, and the shell must not do job control in subshells.
> > POSIX.1-2024 XCU 2.11 gives the required behaviors, and the lab needs a pseudo-terminal to test it, because the suites run with no controlling terminal.
> >
> > Follow-up: What happens to a background job that reads the terminal, and which signal does the kernel send?

> [!question] L7: A colleague proposes running user commands through `system()` in a daemon for convenience: what is your position, and when would you accept a shell?
>
> > [!success]- Answer
> > Reject it for anything that includes user-influenced data, because the shell adds a second parser (quoting, expansion, redirection, `eval`-like constructs) that the caller's input must survive, and every historical shell injection incident is a failure of that layer.
> > Use `posix_spawn` or `execve` with an argument vector, and a fixed `PATH` or absolute paths.
> > Accept a shell only for fixed, reviewed command text where the authors want shell features such as pipelines, and then run it with `sh -c` on a literal string, passing data as positional arguments (`sh -c 'cmd "$1"' sh "$value"`), never by concatenation.
> >
> > Follow-up: What does a `posix_spawn` replacement lose, and how would you build a pipeline with it?

> [!question] L7: Why does the test suite run every case under the shell under test as well as under `msh`?
>
> > [!success]- Answer
> > A golden file written from `msh`'s own output proves only that `msh` is consistent with itself.
> > Running the same case under dash, bash, and the other shells in the matrix shows the goldens are what real shells print, and the cases where shells legitimately differ are named (native zsh does not split unquoted expansions, and some shells differ on `IFS` import and declaration utilities).
> > The process-level tests then cover what a corpus cannot, such as leaked descriptors, `SIGPIPE`, and a 220000-byte here-document, with payloads larger than the kernel buffers so that they fail on a design that depends on a bounded pipe.
> >
> > Follow-up: Which behaviors in the corpus would you refuse to put in the reference comparison, and why?

## Related

Prerequisites: [[Processes-fork-exec-and-wait]], [[Shell-Grammar]], [[Expansion-Order]], [[Pipes-and-FIFOs]], [[Exit-Status-and-Wait-Status]]
Next: [[Project-Production-CLI-in-Bash]]
See also: [[How-to-Write-a-Shell]], [[Token-Recognition]], [[Here-Documents]], [[Field-Splitting-and-IFS]], [[Redirection-Order-and-Semantics]], [[Pipelines-and-And-Or-Lists]], [[Special-Built-ins-versus-Utilities]], [[Command-Search-and-PATH]], [[errexit-Semantics-and-Exceptions]], [[Subshells-and-the-Execution-Environment]], [[Signals-Dispositions-Masks-and-Delivery]], [[Close-on-Exec-and-Descriptor-Inheritance]], [[Job-Control-Signals]], [[Posix-Spawn-and-Vfork]], [[Cross-Shell-CI-Matrices]], [[Project-Legacy-Script-Rescue]], [[Project-Multi-Gigabyte-Pipeline]], [[Project-Upstream-Contribution]]

Across the vault: [[Rebuild-a-Minimal-Shell-With-Job-Control]].

## Further reading

- POSIX.1-2024 XCU chapter 2, Shell Command Language: https://pubs.opengroup.org/onlinepubs/9799919799/utilities/V3_chap02.html - the normative source for every expansion, redirection, execution, and error rule used here.
- POSIX.1-2024 `sh`: https://pubs.opengroup.org/onlinepubs/9799919799/utilities/sh.html - the STDIN no-read-ahead rule and the rationale for ignoring `IFS` on entry.
- POSIX.1-2024 `wait`: https://pubs.opengroup.org/onlinepubs/9799919799/utilities/wait.html - exit status 127 for unknown pids and the no-operand behavior.
- POSIX.1-2024 `fork`, `waitpid`, `execvp`, `pipe`, `dup2`, `setpgid`: https://pubs.opengroup.org/onlinepubs/9799919799/functions/fork.html and the sibling pages - the system-call contracts and the `ENOEXEC` rationale.
- dash `src/jobs.c`, `src/exec.c`, `src/eval.c`, `src/redir.c`: https://git.kernel.org/pub/scm/utils/dash/dash.git/tree/src - a small, readable reference implementation of fork discipline, `shellexec`, `evalpipe`, and `openhere` (read from git master, `configure.ac` 0.5.13.6, 2026-11-29).
- Linux `execve(2)`, `wait(2)`, `pipe(7)`, `signal(7)`, `setpgid(2)`: https://man7.org/linux/man-pages/ - exact kernel behavior for signal dispositions across `exec`, pipe capacity, and process groups.
- NVD CVE-2014-6271: https://services.nvd.nist.gov/rest/json/cves/2.0?cveId=CVE-2014-6271 - the canonical record of what happens when a shell imports code from the environment.
