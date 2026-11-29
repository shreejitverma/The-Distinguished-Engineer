---
type: concept
track: [sde, distinguished, low-latency]
level:
status: solid
last_reviewed:
sources:
  - "https://pubs.opengroup.org/onlinepubs/9799919799/utilities/V3_chap01.html"
  - "https://pubs.opengroup.org/onlinepubs/9799919799/utilities/V3_chap02.html"
  - "https://pubs.opengroup.org/onlinepubs/9799919799/utilities/basename.html"
  - "https://pubs.opengroup.org/onlinepubs/9799919799/utilities/dirname.html"
  - "https://pubs.opengroup.org/onlinepubs/9799919799/utilities/find.html"
  - "https://pubs.opengroup.org/onlinepubs/9799919799/utilities/xargs.html"
  - "https://ftpmirror.gnu.org/bash/bash-5.3.tar.gz"
  - "https://git.kernel.org/pub/scm/utils/dash/dash.git/plain/src/eval.c"
  - "https://git.kernel.org/pub/scm/utils/dash/dash.git/plain/src/jobs.c"
  - "https://git.kernel.org/pub/scm/utils/dash/dash.git/plain/src/main.c"
  - "https://git.kernel.org/pub/scm/utils/dash/dash.git/log/src/eval.c"
  - "https://raw.githubusercontent.com/zsh-users/zsh/zsh-5.9/Src/exec.c"
  - "https://raw.githubusercontent.com/mirror/busybox/master/shell/ash.c"
  - "https://raw.githubusercontent.com/MirBSD/mksh/master/mksh.1"
  - "https://raw.githubusercontent.com/ksh93/ksh/v1.0.10/src/cmd/ksh93/sh.1"
  - "https://magicant.github.io/yash/doc/exec.html"
  - "https://man7.org/linux/man-pages/man2/fork.2.html"
  - "https://man7.org/linux/man-pages/man2/vfork.2.html"
  - "https://man7.org/linux/man-pages/man1/strace.1.html"
  - "https://www.microsoft.com/en-us/research/publication/a-fork-in-the-road/"
---

# Fork Avoidance

> [!summary] Claim
> A shell script costs about as much as the number of processes it starts, so the work is to replace every fork that exists only for convenience (a utility per loop item, a command substitution around a builtin, a subshell for a pipeline stage) with an in-process expansion, a builtin, a batched call, or an exec in place, and to prove the result by counting processes instead of timing them.

Part of [Performance of Shell Programs](README.md) in [Shell and Unix Engineering](../README.md).

## TL;DR

- Mechanism: an external utility costs a `fork`, an `execve`, a `wait` and usually a pipe, while a parameter expansion, an arithmetic expansion, a builtin or a `read` runs inside the shell's own process (POSIX.1-2024 XCU 2.9.1.6 requires a separate utility environment for every non-built-in utility).
- Rule: inside a loop that runs more than a few hundred times, do not start a process per item; use `${x##*/}`, `$((n + 1))` and `read` for the work, and `xargs`, `find -exec ... {} +` or one `awk` for the rest.
- Trap: `$(...)` forks even when everything inside it is a builtin, so `x=$(echo hi)` costs a fork and `x=hi` costs nothing, and the naive replacement `${x##*/}` is not `basename` (a trailing slash gives an empty string).
- Portability: `${...#}`, `${...%}`, `${#x}` and `$((...))` are POSIX and fork-free everywhere; `printf -v`, `${ cmd; }`, `lastpipe` and `$(<file)` are extensions that exist in some shells only, and whether `sh -c 'a; b'` execs `b` in place differs by shell and release (bash 5.1 and later, zsh, ksh93, yash and BusyBox ash do; dash 0.5.12, mksh, posh and bash 4.4 and earlier do not).
- When not to use it: when the loop runs a handful of times, when the loop is not the bottleneck (measure with [[Measuring-with-hyperfine]]), or when a forkless rewrite is harder to read than the one `awk` that replaces the whole loop.

## Mental model

```mermaid
flowchart TD
  W["one item in a hot loop"] --> Q{"what produces<br/>the value?"}
  Q -->|"expansion, arithmetic,<br/>builtin, read"| A["runs in this process<br/>0 forks, 0 execs"]
  Q -->|"$(builtin or function)"| B["fork, no exec<br/>pipe, read, wait"]
  Q -->|"$(utility) or utility"| C["fork + exec + wait<br/>(+ pipe inside $( ))"]
  Q -->|"stage of a pipeline"| D["one fork per stage"]
  B -->|"${ cmd; } in bash 5.3,<br/>ksh93, mksh"| A
  B -->|"result in a variable:<br/>printf -v, REPLY"| A
  C -->|"batch the items:<br/>xargs, find -exec +"| E["1 exec per<br/>argument list"]
  C -->|"it is the last command:<br/>exec cmd"| F["shell is replaced,<br/>no extra fork"]
  D -->|"redirect instead of pipe,<br/>lastpipe, zsh, ksh93"| A
```

Every item of work starts at the decision node: what produces the value.
Work that the shell can do itself stays in the process and costs nothing (first arrow).
A command substitution always gets its own process, even around a builtin, so it pays the fork but not the exec (second arrow), and a utility pays both (third arrow); each stage of a pipeline is one more fork (fourth arrow).
The remaining arrows are the escapes: a construct that evaluates in the current shell (`${ cmd; }`, a variable-returning function, `printf -v`) removes the substitution's fork; batching divides the number of execs by the batch size; `exec` removes the shell's own fork for the final command; and avoiding the pipeline (a redirection, `lastpipe`, or a shell that runs the last stage in place) removes the stage's fork.

## How it works

### What one process creation costs

A shell starts a non-built-in utility with `fork`, then `execve` in the child, then `wait` in the parent.
POSIX.1-2024 XCU 2.9.1.6 states the contract: unless the `exec` special built-in is used, "the shell shall execute the utility in a separate utility environment", and with `exec` the new process image replaces the current shell execution environment.
The kernel side is where the cost sits.
On Linux, `fork` "is implemented using copy-on-write pages, so the only penalty that it incurs is the time and memory required to duplicate the parent's page tables, and to create a unique task structure for the child" (Linux man-pages `fork(2)`, NOTES); `vfork(2)` skips the page-table copy by suspending the caller until the child execs or exits.
`execve` then discards the copied image and loads a new one, which for a dynamically linked utility means running the dynamic linker and the C library initializer before `main`.
Microsoft Research's "A fork() in the road" (HotOS 2019) argues that `fork` is now a liability as a general process-creation primitive; the argument matters here because it is why `posix_spawn` and `vfork` exist (see [[Posix-Spawn-and-Vfork]]).

The shells differ in the call they use.
Bash calls `fork` from `make_child` and retries on `EAGAIN` (bash-5.3 `jobs.c`, `make_child`); no `vfork` or `posix_spawn` appears in `jobs.c`, `execute_cmd.c` or `subst.c`.
Dash calls `vfork` for an external simple command (dash `src/jobs.c`, `vforkexec`, called from `evalcommand` in `src/eval.c`); the dash git log lists the commit "eval: Add vfork support" dated 2018-05-28.
BusyBox ash has `forkshell` and zsh has `zfork`, which calls `fork()` after queueing signals (BusyBox `shell/ash.c`; zsh-5.9 `Src/exec.c`, `zfork`), and I found no `vfork` in the BusyBox file.
A shell therefore cannot make a fork cheap from the script; the script can only make fewer of them.

A command substitution adds a pipe and a read loop to the fork: bash's `command_substitute` creates the pipe and calls `make_child` with `FORK_COMSUB`, and `read_comsub` reads to end of file (bash-5.3 `subst.c`; the full mechanism is in [[Command-Substitution]]).
The substitution forks whether or not the commands inside it are builtins, because POSIX XCU 2.13 places command substitution in a subshell environment: "Command substitution, commands that are grouped with parentheses, and asynchronous AND-OR lists shall be executed in a subshell environment", and "each command of a multi-command pipeline is in a subshell environment; as an extension, however, any or all commands in a pipeline may be executed in the current environment".

### What POSIX lets a shell do in process

POSIX.1-2024 XCU 1.6 says any standard utility "may be implemented as regular built-in utilities", usually "to increase the performance of frequently used utilities".
Only the intrinsic utilities of XCU 1.7 are guaranteed to be in process and exempt from the `PATH` search: `alias`, `bg`, `cd`, `command`, `fc`, `fg`, `getopts`, `hash`, `jobs`, `kill`, `read`, `type`, `ulimit`, `umask`, `unalias` and `wait`.
`test`, `[`, `echo`, `printf`, `true` and `pwd` are not on that list, so a script cannot assume POSIX makes them builtins, although the five shells run here (bash 3.2.57, bash 5.3.15, dash, zsh and ksh93u+) run `[`, `test`, `echo`, `true` and `pwd` in process, and the lab asserts it for every shell in the matrix.
The command search (XCU 2.9.1.4) says that for a name that is not intrinsic, the shell searches `PATH`, and a built-in or function is invoked only "if the system has implemented the utility as a built-in or as a shell function, and the built-in or function is associated with the directory that was most recently tested during the successful PATH search"; the lab depends on this by putting logging stubs for `[` and `test` first on `PATH` and observing that no shell calls them.

The expansions are in process by construction.
`${parameter#word}`, `${parameter##word}`, `${parameter%word}`, `${parameter%%word}` and `${#parameter}` are required by XCU 2.6.2, and arithmetic expansion (XCU 2.6.4) requires "only signed long integer arithmetic".
These five forms plus `read`, `case` and arithmetic replace most of what scripts reach for `basename`, `dirname`, `expr`, `wc -c`, `cut`, `head -n 1` and `sed` to do.

### The catalogue of avoidable forks

#### 1. A utility per loop item

Each row replaces one process per item with an in-process form; the lab asserts the equivalence for the first, second, third, fourth and fifth rows.

| Utility call | In-process form | Works in | Edge case where the forms differ |
|---|---|---|---|
| `$(basename "$p")` | `${p##*/}` | every POSIX shell | trailing slash: `a/b/` gives `b` for `basename` and an empty string for the expansion |
| `$(basename "$p" .txt)` | `b=${p##*/}; b=${b%.txt}` | every POSIX shell | `basename` keeps a suffix identical to the whole name (`.txt` stays `.txt`), the expansion would empty it |
| `$(dirname "$p")` | `${p%/*}` | every POSIX shell | no slash: `dirname a` is `.`, the expansion returns `a`; `/a` gives `/` and the expansion gives an empty string |
| `$(expr "$i" + 1)` | `$((i + 1))` | every POSIX shell | `expr` treats operands such as `match` or a leading `-` as syntax; arithmetic evaluates variable contents (see Security) |
| `$(printf '%s' "$x" \| wc -c)` | `${#x}` | every POSIX shell | `${#x}` counts characters in the current locale, `wc -c` counts bytes |
| `$(printf '%s\n' "$l" \| cut -d: -f2)` | `r=${l#*:}; r=${r%%:*}` | every POSIX shell | none for a single-character delimiter; `cut` keeps a line with no delimiter whole, the expansion needs a guard |
| `$(head -n 1 "$f")` | `IFS= read -r r <"$f"` | every POSIX shell | `read` returns non-zero at end of file without a trailing newline although it still fills `r` |
| `$(cat "$f")` | `$(<"$f")` | bash, zsh, ksh93, mksh only | dash, yash, posh and BusyBox ash give an empty string with status 0 (measured in the shell matrix) |
| `$(echo x \| sed 's/a/b/')` | `${x//a/b}` | bash, ksh93, zsh, mksh (an extension) | POSIX XCU 2.6.2 has no substitution form |
| `$(date +%s)` | `$EPOCHSECONDS` | bash 5.0 and later (defined in bash-5.3 `variables.c`; introduced in bash-5.0-alpha, `CHANGES` item b) | other shells leave it unset, so the result is empty |
| `$(which x)` | `command -v x` | every POSIX shell | `command` is an intrinsic utility (XCU 1.7), so it is in process everywhere |

The correct forkless `basename` and `dirname` are not the one-line expansions.
The lab's `fa-lib.sh` follows the POSIX steps (XCU `basename`: strip trailing slashes, then everything through the last slash, then the suffix when it is a proper suffix; XCU `dirname`: strip trailing slashes, drop the last component, strip again, and return `.` when no slash remains) and leaves the answer in `REPLY`, because returning it by printing would force the caller back into `$(...)`.
It matches the macOS utilities on 23 inputs, including `///`, `a//b`, `/a/b///`, `-x` and a suffix equal to the whole name; the two inputs POSIX leaves open, the empty string and exactly `//`, are excluded.

#### 2. A command substitution around work the shell can do

`x=$(echo "$y")` and `n=$(count_lines)` where `count_lines` is a shell function both fork a subshell for no reason a process is needed: the value could have been assigned.
Four ways remove the fork, in decreasing portability.

- Assign directly, or let the function leave its answer in a global such as `REPLY` and have the caller read it.
  This works in every shell and is what `fa_basename` does; the trade-off is that the function now writes a variable the caller must know about.
- `printf -v NAME FORMAT ARGS` formats into a variable with no substitution.
  It is a bash builtin option (bash-5.3 `builtins/printf.def` handles `-v`), it worked in zsh 5.9.2 and macOS bash 3.2.57 in an ad hoc check on 2026-11-29, `dash` rejects it ("Illegal option -v"), ksh93u+ 2012 rejects it, and ksh93u+m 1.0.10 documents it (`sh.1`: `printf [ -v vname ] format [ arg ... ]`); see [[printf-v-and-printf-q]].
- `${ command; }` runs the commands in the current shell and substitutes their output, with no fork and no pipe.
  Bash 5.3 added it (bash-5.3 `NEWS`, new feature s: "to capture the output of COMMAND without forking a child process and using pipes"); `function_substitute` in `subst.c` does the work, writing the output to an anonymous file (`anonopen ("sh-nfc", ...)`) and reading it back, so the cost moves from a fork to file I/O.
  ksh93 has it (`sh.1`, "Command Substitution": "in a brace group preceded by a dollar sign") and mksh calls it a funsub that runs "in the current environment" (`mksh.1`).
  The companion `${| command; }` is a valsub: it substitutes the value of `REPLY` and shares the shell's standard output (`mksh.1`; bash-5.3 `NEWS` item s lists `${|command;}`).
  Because the commands run in the current shell, assignments and `cd` inside the braces persist, which is the opposite of `$(...)` and is a correctness hazard as well as the point.
- `$(<file)` reads a file without a `cat`: bash tests for the form in `command_substitute` with `can_optimize_cat_file` (bash-5.3 `subst.c`), and zsh does the same.
  It is empty with status 0 in dash, yash, posh and BusyBox ash, so it cannot be used under `#!/bin/sh` unless the interpreter is known.

#### 3. A subshell for a pipeline stage

`cmd | while read line; do total=$((total + 1)); done` forks one process per stage, and the loop's assignments die with the stage's process.
POSIX XCU 2.13 lets a shell run any or all stages in the current environment, and the shells split.
Zsh and ksh93 run the last stage in the current shell (zsh `execcmd_exec` in `Src/exec.c` forks a pipeline's last stage only in `sh` emulation, the `last1 == 2 && input && EMULATION(EMULATE_SH)` test; ksh93's `sh.1` lists "all elements of a pipeline except the last" among the commands run in a subshell).
Bash 4.2 and later do it with `shopt -s lastpipe` when job control is off (bash-5.3 `doc/bash.1`: "If set, and job control is not active, the shell runs the last command of a pipeline not executed in the background in the current shell environment").
Mksh runs every stage in a subshell ("All commands of a pipeline are executed in separate subshells", `mksh.1`), BusyBox ash forks every stage (`evalpipe` calls `forkshell` for each element), and dash forks every stage (`evalpipe` in `src/eval.c`).
The portable fix is not to have the pipe: `while read line; do ...; done <"$file"` or a here-document keeps the loop in the current shell and starts no process.
The cost of the loop body itself belongs to [[while-read-Loops-versus-Single-Pass-Tools]].

#### 4. One process per item instead of one per batch

When the per-item work must be a utility, divide the number of processes by the batch size.
POSIX `xargs` builds "a command line consisting of the utility and argument operands specified followed by as many arguments read in sequence from standard input as fit in length and number constraints", limited so that the argument and environment lists do not exceed `{ARG_MAX}-2048` bytes; `-n number` caps the arguments per invocation.
POSIX `find` with `-exec utility_name [argument ...] {} +` aggregates pathnames into sets and invokes the utility "once for each set of aggregated pathnames", where the semicolon form invokes it once per pathname.
POSIX.1-2024 `xargs` has `-r` to run the utility zero times on empty input, and without `-r` it runs it exactly once, which matters when the utility has side effects.
The lab shows the counts for 25 items: a shell loop gives 25 invocations, `xargs` gives 1, `xargs -n 5` gives 5, `find ... {} +` gives 1 and `find ... {} \;` gives 25, and the arguments received add up to 25 in every case.
Parallelism is a separate lever; see [[xargs-and-Argument-Batching]], [[find-print0-and-exec-Plus]] and [[xargs-P]].

#### 5. The shell's own fork for the last command

A shell that is about to exit after its final command does not need to fork it, and several shells exec it in place.
Dash's `evalcommand` has the branch "Fork off a child process if necessary" guarded by `!(flags & EV_EXIT) || have_traps()`, and otherwise calls `shellexec` directly (dash `src/eval.c`); `evalstring` clears `EV_EXIT` for every command except the last one the parser reads, via `parser_eof()`, and `main` passes `EV_EXIT` for `-c` (dash `src/main.c`).
BusyBox ash has the same shape with a comment that says it directly: "Can we avoid forking? For example, very last command in a script or a subshell does not need forking, we can just exec it", guarded by `may_have_traps` (BusyBox `shell/ash.c`, `evalcommand`; `evalstring(minusc, EV_EXIT)` for `-c`).
Zsh calls it a fake exec: the conditions are that the command is the last in a subshell or after `-c`, that no traps are set and that no temporary files need deleting (zsh-5.9 `Src/exec.c`, `execcmd_exec`).
Bash decides in `should_optimize_fork`, which requires among other things no `EXIT`, `ERR` or other trap, no redirections on the command, and no `time` or `!` prefix (bash-5.3 `builtins/evalstring.c`); `execute_in_subshell` applies it to `( cmd )`, with a comment that "things like ( sleep 10 ) will only cause one fork" (`execute_cmd.c`).
What each shell and release does is a divergence, so the lab measures it instead of assuming it (the Portability table below).
A script author does not need to rely on the optimization: ending a wrapper with `exec "$real" "$@"` removes the extra process in every shell, and POSIX gives the semantics (XCU 2.9.1.6 and the `exec` utility: "If utility is specified and is executed, exec shall not return to the shell").

### How to prove a fork is gone

Timing a loop shows that something got faster; it does not show which forks are gone, and it is noisy on a shared machine.
Counting is exact.
The lab's `fork-probe.sh count` builds a directory of wrapper scripts for `basename`, `dirname`, `expr`, `cut`, `head`, `[`, `test`, `echo`, `true` and `pwd`, puts it first on `PATH`, and each wrapper appends its name to a log and execs the real utility; the number of log lines is the number of processes the shell started through a `PATH` search.
A builtin never reaches a wrapper, so a count of zero proves the work stayed in process, and the equal `result` values prove the two forms compute the same thing.
This counts execs, so it misses a fork with no exec (`$(echo hi)` forks and execs nothing).
`fork-probe.sh where` closes that gap: it runs a helper script that writes `$PPID` to a file and compares it with the shell's own `$$`, so `parent=same` means the construct ran in the shell's own process and `parent=other` means a forked child ran it.
Both probes are deterministic and need no timing.
On Linux, `strace -f -c -e trace=%process` counts the process-lifecycle system calls of a whole script (strace(1): `-f` follows forks, `-c` summarizes, and `%process` is the class of calls associated with "process lifecycle (creation, exec, termination)").
Bash's xtrace repeats the first character of `PS4` once per level of indirection, which makes substitutions visible in a trace but does not count forks (bash-5.3 `doc/bash.1`, `PS4`).

## Numbers and limits

| Quantity | Value | Source |
|---|---|---|
| Processes started per 25 items by `basename`, `dirname`, `expr`, `cut` in a pipeline, `head` | 25 each | lab (`fork-probe.sh count`), dash on macOS 27.3, run 2026-11-29 |
| Processes started per 25 items by the matching expansions, arithmetic, `read` | 0 each, identical results | lab, same run |
| Processes started by 25 calls of `[`, `test`, `echo`, `true`, `pwd` with same-named stubs first on `PATH` | 0 | lab (`builtins` variant), dash, same run |
| Items 25: one process each, `xargs`, `xargs -n 5`, `find {} +`, `find {} \;` | 25, 1, 5, 1, 25 invocations; 25 arguments in every case | lab (`batch-*` variants), dash, same run |
| One utility call in a loop, mean wall time per iteration (200 iterations, 10 runs) | dash 0.5.13.5: 5.4 ms (`basename`), 5.7 ms (`expr`), 7.9 ms (`cut` pipeline), 6.3 ms (`head`); bash 5.3.15: 4.8, 5.5, 6.4, 3.0 ms | ad hoc `hyperfine -N --warmup 2 --runs 10` of `fork-probe.sh run`, 2026-11-29, Apple M3 Pro, macOS 27.3, hyperfine 2.0.0 |
| The same loop with the in-process form, mean per iteration | dash: 0.10 ms (`basename`), 0.08 ms (`$(( ))`), 0.13 ms (two expansions), 0.15 ms (`read`); bash: 0.11, 0.09, 0.08, 0.10 ms | same measurement; each figure includes a process baseline of about 18 ms (dash) and 25 ms (bash) for the 200-iteration `noop` run, so they are at the noise floor |
| Spread of those utility measurements | standard deviation 88 to 547 ms per 200-iteration run, minimum 2.2 to 5.8 ms per call | same measurement; the machine was shared with other build jobs, so read the table as an order of magnitude (roughly 30 to 80 times), not as a constant |
| `fork` then `_exit`, parent holding 1, 64, 512 MiB of touched memory | 799, 666, 629 microseconds per child | `forkcost.c`, one run of 200 iterations each, same machine and date |
| `fork` then `execv` of `/usr/bin/true` at the same sizes | 3560, 1993, 1919 microseconds | same run |
| `posix_spawn` of `/usr/bin/true` at the same sizes | 1496, 1232, 1164 microseconds | same run |
| Growth of `fork` cost with the parent's resident memory | not visible on macOS arm64 between 1 and 512 MiB; on Linux the man page names the page-table copy as the cost | same run; Linux `fork(2)` NOTES |
| Bash retry when `fork` fails with `EAGAIN` | sleeps 1, 2, 4 and 8 seconds between attempts, stops when the delay would reach `FORKSLEEP_MAX` (16) | bash-5.3 `jobs.h` and `jobs.c`, `make_child` |
| `xargs` command line limit | argument plus environment lists at most `{ARG_MAX}-2048` bytes; default length at least `{LINE_MAX}` | POSIX.1-2024 `xargs` |
| Arithmetic range a script may rely on | signed long | POSIX.1-2024 XCU 2.6.4 |
| Processes for `sh -c 'a; b'` | 1 if the shell execs `b` in place, 2 if it forks `b` | lab (`pidecho.sh`), per shell in the Portability table |

## Portability

Evidence labels: lab means a test in the lab asserts it and I ran it on macOS 27.3 arm64 with bash 3.2.57, bash 5.3.15, dash 0.5.13.5, zsh 5.9.2 (native and `--emulate sh`) and ksh93u+ 2012-08-01; matrix means measured in the shell matrix (macOS host, Alpine 3.22, Debian 13, on 2026-10-25 and 2026-10-26); source means a manual or source file I read (a matrix cell for ksh93u+m, mksh, yash, posh or BusyBox ash in the last four columns was measured on the matrix's Debian and Alpine images on 2026-11-29); arm means the lab asserts a per-family value that I could not run here, so the integrator's matrix is the proof.

| Shell | `${ cmd; }` | Last pipeline stage runs in the current shell | Last `-c` command is exec'd in place | `$(<file)` reads the file | `( cmd; true )` and `$( cmd; true )` fork |
|---|---|---|---|---|---|
| POSIX.1-2024 | not defined (XCU 2.6.3 has `$(` and backquotes) | allowed as an extension (XCU 2.13) | not specified | unspecified for a string of only redirections (XCU 2.6.3) | required to run in a subshell environment (XCU 2.13) |
| macOS bash 3.2.57 | error (lab) | no (lab) | forks (lab) | yes (matrix) | yes (lab) |
| bash 5.3.15 | yes (lab) | no; yes with `shopt -s lastpipe` (lab; source `bash.1`) | execs (lab) | yes (matrix) | yes (lab) |
| zsh 5.9.2 native | error (lab) | yes (lab) | execs (lab) | yes (matrix) | yes (lab) |
| `zsh --emulate sh` | error (lab) | no (lab) | execs (lab) | yes (matrix) | yes (lab) |
| dash | error (lab) | no (lab) | 0.5.12 forks (matrix), 0.5.13.5 execs (lab) | empty (matrix) | yes (lab) |
| ksh93u+ 2012 (macOS `/bin/ksh`) | yes (lab) | yes (lab) | execs (lab) | yes (matrix) | no, virtual subshell (lab) |
| ksh93u+m 1.0.10 | yes (matrix; source `sh.1`) | yes (matrix; source `sh.1`) | execs (matrix) | yes (matrix) | no, virtual subshell (matrix) |
| mksh R59 | yes (matrix, R59 2020/10/31 and 2025/04/26; source `mksh.1`, master as of 2026-11) | no (matrix; source `mksh.1`) | forks (matrix) | yes (matrix) | yes (matrix) |
| yash 2.58.1 | error (matrix) | no (matrix; the manual says pipelines use subshells) | execs (matrix) | empty (matrix) | yes (matrix) |
| posh 0.14.1 | error (matrix) | no (matrix) | forks (matrix) | empty (matrix) | yes (matrix) |
| BusyBox ash 1.37.0 | error (matrix) | no (matrix; source `ash.c` `evalpipe`) | execs (matrix; source `ash.c` `evalcommand`) | empty (matrix) | yes (matrix) |

Two notes on the table.
An unsupported `${ cmd; }` is an error everywhere it is unsupported (dash: "Bad substitution"; zsh and bash 3.2: "bad substitution"), so the failure is loud, but it is a runtime error at the first expansion and not a parse error, so a script fails halfway.
Dash reports no version variable, so the lab accepts both outcomes for dash's last-command behavior and says why in the test; it asserts that a trap forces the fork, which holds in both releases.

Utility behavior matters in three places, and none of it is shell-dependent.
`basename` and `dirname` agree with the POSIX steps for the 23 lab inputs on macOS (BSD userland, lab); the full 23-input comparison was not run against GNU, BusyBox or uutils.
A spot check on the Debian matrix image (2026-11-29) found GNU coreutils and BusyBox `basename` agreeing with POSIX on a suffix equal to the whole name (`basename abc abc` is `abc`), on `a/b/`, `///` and `a//b`; uutils was not installed there.
`xargs -n` and `find -exec {} +` batching gave 5 and 1 invocations for 25 items on macOS (BSD `xargs` and `find`, lab).
On empty input, POSIX.1-2024 `xargs` runs the utility exactly once without `-r`; GNU findutils 4.11.0 did that (`printf '' | xargs echo ran` printed `ran`) and the macOS `xargs` ran it zero times, in an ad hoc check on 2026-11-29, so a script that pipes a possibly empty list passes `-r` where it exists and does not depend on either default (see [[Four-Userlands-GNU-BSD-BusyBox-uutils]]).
BusyBox can run applets inside ash without a fork when it is built with `FEATURE_SH_STANDALONE` and `FEATURE_SH_NOFORK` (`ash.c`, the `run_nofork_applet` branch of `evalcommand`), which would make a utility count zero there; in both matrix images (BusyBox 1.37.0 on Alpine and Debian) a `basename` stub first on `PATH` still ran under `busybox sh` (measured on 2026-11-29), so applets do not pre-empt the `PATH` search there and the counts hold.

## Worked example

The lab is [lab](../labs/16-fork-avoidance/); it has 19 tests, `fork-probe.sh` (modes `count`, `run`, `where`, `edge`), `fa-lib.sh`, two one-line helpers, and `forkcost.c`.
This is a simplified excerpt of the probe's per-item variants and of the library.

```sh
# step VARIANT I: one iteration; the -ext forms start a process, the -pe forms do not
basename-ext) r=$(basename "$p") ;;        basename-pe) r=${p##*/} ;;
arith-ext)    r=$(expr "$2" + 1) ;;        arith-pe)    r=$(($2 + 1)) ;;
field-ext)    r=$(printf '%s\n' "a:b$2:c" | cut -d: -f2) ;;
field-pe)     r=a:b$2:c; r=${r#*:}; r=${r%%:*} ;;
line-ext)     r=$(head -n 1 "$work/lines") ;;   line-read) IFS= read -r r <"$work/lines" ;;

# fa-lib.sh: basename that follows the POSIX steps and returns through REPLY
fa_basename() {
  _fa_p=$1
  case $_fa_p in '') REPLY=; return 0 ;; *[!/]*) ;; *) REPLY=/; return 0 ;; esac
  while :; do case $_fa_p in */) _fa_p=${_fa_p%/} ;; *) break ;; esac; done
  _fa_p=${_fa_p##*/}
  if [ "$#" -ge 2 ] && [ -n "$2" ] && [ "$_fa_p" != "$2" ]; then _fa_p=${_fa_p%"$2"}; fi
  REPLY=$_fa_p
}
```

Output of the probe under dash 0.5.13.5 on macOS 27.3, captured from the lab on 2026-11-29 (25 items):

```text
variant=basename-ext n=25 execs=25 args=0 result=191:lib25.so
variant=basename-pe n=25 execs=0 args=0 result=191:lib25.so
variant=batch-each n=25 execs=25 args=25 result=-
variant=batch-xargs n=25 execs=1 args=25 result=-
variant=batch-xargs-n5 n=25 execs=5 args=25 result=-
variant=batch-find-plus n=25 execs=1 args=25 result=-
variant=batch-find-semi n=25 execs=25 args=25 result=-
variant=builtins n=25 execs=0 args=0 result=50:ok
kind=group parent=same
kind=subshell parent=other
kind=cmdsub parent=other
kind=pipelast parent=other
```

The same `where` probe under bash 5.3.15, zsh 5.9.2 and ksh93u+ 2012 (captured 2026-11-29):

```text
bash:  subshell=other cmdsub=other funsub=same  pipelast=other
zsh:   subshell=other cmdsub=other funsub=none  pipelast=same
ksh93: subshell=same  cmdsub=same  funsub=same  pipelast=same
```

The exec-in-place check, `sh -c 'echo "$$"; "$1"' sh pidecho.sh`, prints the shell's pid and then the helper's pid; under dash 0.5.13.5 the two are equal (`93268` and `93268` in the captured run), and with `trap : USR1` first they differ (`93272` and `93274`), so the trap made the shell fork the last command.

The equivalence probe prints, among 23 lines, the two that show why `${x##*/}` is not `basename` (`edge` mode, captured under dash):

```text
input=<a/b/> suffix=<> basename=<b> fa=<b> naive=<> dirname=<a> fa=<a> naive=<a/b>
input=<a> suffix=<> basename=<a> fa=<a> naive=<a> dirname=<.> fa=<.> naive=<a>
checked=23 mismatches=0
```

The `bats` run under dash (`LAB_SHELL=dash`, `CC=clang`), TAP summary: 19 of 19 passed, abbreviated:

```text
ok 1 basename through the utility starts one process per call, a parameter expansion starts none and gives the same values
ok 7 one process per item, per argument list of five, or per argument list that fits: the item total is the same
ok 12 the brace form of command substitution runs in this shell where it exists and is an error elsewhere
ok 14 the last command of sh -c replaces the shell in most shells and is forked in others
ok 19 fork hands the child a copy of the parent's memory, exec and posix_spawn run the program, and a failing program is counted
```

## Pitfalls

> [!warning] The one-line expansion is not basename or dirname
> Trigger: `f=${p##*/}` or `d=${p%/*}` on a path that can end in a slash or contain no slash.
> Symptom: `a/b/` gives an empty name instead of `b`, and `a` gives the directory `a` instead of `.`, so `mkdir "$d"` or `cd "$d"` hits the wrong path; the lab prints both results next to the real utilities.
> Fix: strip trailing slashes first, or use the lab's `fa_basename` and `fa_dirname`, and keep the naive form only where the input is known to be a clean absolute path.

> [!warning] A function called through a substitution still forks
> Trigger: a builtin-only shell function `fa_pad() { printf '%05d' "$1"; }` called as `x=$(fa_pad 7)` in a loop.
> Symptom: a count of `PATH` hits shows zero, yet every call forks a subshell; the lab's `where cmdsub` shows `parent=other` in every shell but ksh93.
> Fix: return through a variable (`REPLY`), or use `${ cmd; }` where the shell has it and the script declares that shell.

> [!warning] `$(<file)` is empty, not an error, where it is unsupported
> Trigger: replacing `$(cat file)` with `$(<file)` in a script that runs under `#!/bin/sh` on Debian or Alpine.
> Symptom: the variable is empty and the status is 0 under dash, yash, posh and BusyBox ash (measured in the shell matrix), so the failure surfaces much later as a missing configuration value.
> Fix: use `IFS= read -r` for one line, or `cat` where the whole file is needed, or declare bash as the interpreter.

> [!warning] `${ cmd; }` makes a script fail halfway on an older bash
> Trigger: using the bash 5.3 brace form in a script that also runs under macOS `/bin/bash` 3.2.57 or an older distribution bash.
> Symptom: `bad substitution` at the first expansion, after earlier commands have already run; the lab shows an error status in bash 3.2, dash, zsh and the shells that lack it.
> Fix: gate by version (`(( BASH_VERSINFO[0] > 5 || (BASH_VERSINFO[0] == 5 && BASH_VERSINFO[1] >= 3) ))` in bash, true in bash 5.3.15 and false in bash 3.2.57 when checked on 2026-11-29; a bare `-gt 5` test on the major number is false in bash 5.3 itself), or avoid the form in shared scripts.

> [!warning] Moving work out of a subshell moves its side effects into the shell
> Trigger: turning `( cd "$d" && make )` or `x=$(set_state)` into a `{ ...; }` group or a `${ ...; }` to save a fork.
> Symptom: the `cd`, `set`, `trap` or assignment now persists, so later commands run in the wrong directory; the lab asserts that a group keeps an assignment and a subshell and a substitution lose it in every shell.
> Fix: keep the subshell where isolation is the point, and save the fork elsewhere.

> [!warning] A trap silently turns the exec optimization off
> Trigger: adding `trap cleanup EXIT` to a wrapper that relied on the shell exec'ing its last command.
> Symptom: the wrapper process now stays alive and forks the program, so signals sent to the wrapper's pid no longer reach the program and `$$` changes; the lab shows a new pid for the last command after `trap : USR1` in bash, zsh, dash and the others, including ksh93u+m 1.0.10, yash and BusyBox ash (measured in the shell matrix); ksh93u+ 2012 is the exception and execs in place even with the trap set (lab).
> Fix: use an explicit `exec` for the final command when the wrapper must not remain; the cleanup trap is then not run, because the shell never reaches its own exit (ad hoc check, 2026-11-29: `trap "echo trap-ran" EXIT; exec /bin/echo replaced` printed only `replaced` in bash, dash and zsh).

> [!warning] An unbounded fork loop retries silently
> Trigger: a loop that starts background jobs with no bound on a host near its process limit.
> Symptom: bash prints `fork: retry` and sleeps 1, 2, 4 and 8 seconds between attempts before giving up, so the script appears to hang (bash-5.3 `jobs.c`, `make_child`).
> Fix: bound the number of jobs (see [[Bounded-Job-Pools]]) and treat a failed substitution as an error.

> [!warning] Optimizing a loop that is not the bottleneck
> Trigger: rewriting a script that starts 20 processes in total because a profile of the whole run was not read.
> Symptom: a less readable script that is not measurably faster, and an `fa-lib.sh` to maintain.
> Fix: measure first with [[Measuring-with-hyperfine]]; count processes with the lab's technique; stop when the count stops scaling with the input size.

## Security and robustness

Arithmetic expansion evaluates the contents of a variable, and in bash and ksh93 that evaluation can run a command.
With `x='a[$(echo PWNED >&2)]'`, `echo $((x))` printed `PWNED` and `0` under macOS bash 3.2.57 and bash 5.3.15, printed `PWNED` and then failed with `a: parameter not set` under ksh93u+ 2012, printed only `0` under zsh 5.9.2, and failed with `Illegal number` under dash 0.5.13.5 (ad hoc check, 2026-11-29).
Replacing `$(expr "$n" + 1)` with `$((n + 1))` therefore moves untrusted text from an operand that `expr` treats as data into an evaluator.
The matrix recorded the same class of issue in ksh93u+ 2012 and its fix in ksh93u+m, which rejects the form since 2021-03-04 (measured in the shell matrix).
Validate before arithmetic: `case $n in '' | *[!0-9]*) echo "not a number: $n" >&2; exit 2 ;; esac`, and note that a leading `-` needs its own branch.

A function that returns by variable name (`eval "$1=\$REPLY"`) is an injection point if the name comes from the caller.
Allow only names that match `[A-Za-z_][A-Za-z_0-9]*`, check with `case`, and prefer a fixed `REPLY` over a caller-chosen name.

`exec` in place changes signal and cleanup semantics.
The wrapper no longer exists to forward a signal, to run its `EXIT` trap or to report the child's status in its own words; the program receives signals directly, and the exit status of the pipeline is the program's.
That is usually the desired behavior and sometimes a regression for a wrapper that cleaned up a lock or a temporary directory.

A forkless rewrite must keep error handling intact.
`$(cmd)` that fails to fork or to run leaves an empty value and a non-zero status; an in-process `read` at end of file also returns non-zero while still filling the variable, so a loop that tests the status of `read` and then uses the variable must handle the last line without a newline.
The lab's stubs are scripts that `exec` the real utility by absolute path, found by walking `PATH` with parameter expansion; a probe that prepends a directory to `PATH` should never do that in a script that runs with elevated privileges or on untrusted input.

## The principal's view

The decision is not "avoid forks"; it is "make the process count independent of the input size, and stop there".
A script that starts three processes for a million lines is fast; a script that starts one per line is slow in proportion to the input, and no amount of micro-tuning of the one remaining `$(...)` changes the shape.
The order of preference is therefore: first remove the per-item process by changing the algorithm (one `awk`, one `sort`, one `xargs`), then replace the per-item utility with a POSIX expansion or `read`, then, and only for a script that declares its interpreter, use `printf -v`, `${ cmd; }` or `lastpipe`.
The trade-off is explicit: each step buys speed with portability, with readability, or with a new class of edge-case bug (the `basename` and `dirname` equivalence is the lab's example, and the arithmetic injection above is the security one).

Three rules keep the trade-off honest.
Write the forkless helper once, in a library with tests against the real utility, and never inline the one-liner at forty call sites.
Pin the interpreter: `#!/bin/sh` scripts use only POSIX expansions and `read`, and anything bash-only says `#!/usr/bin/env bash` and states the minimum version, because macOS ships bash 3.2.57.
Count processes in a test (the lab's `count` mode is about forty lines) so that a later edit that reintroduces a loop of `$(basename ...)` fails a test instead of showing up as a slow deploy.

Stop writing shell when the process count cannot be made independent of the input, when the loop body needs data structures the shell lacks, or when the forkless version is longer and subtler than the compiled or Python version it imitates.
The next notes quantify those boundaries: [[Shell-versus-Python-versus-Compiled-Benchmarks]] and [[When-to-Stop-Writing-Shell]].

## Interview questions

> [!question] L5: Why is this loop slow on a large directory, and what is the smallest fix?
>
> > [!success]- Answer
> > The script is `for f in *.log; do b=$(basename "$f" .log); ...; done`.
> > Each iteration forks a subshell and execs `basename`, so the cost grows with the number of files and is a few milliseconds per call.
> > The fix is `b=${f##*/}; b=${b%.log}`, which is POSIX and starts no process.
> > In this case `f` comes from a glob and has no slash, so `${f%.log}` alone is enough.
> >
> > Follow-up: What input makes `${p##*/}` differ from `basename "$p"`?

> [!question] L5: Which of these start a process: `[ -f x ]`, `x=$(echo hi)`, `{ cmd; }`, `( cmd )`, `cmd &`?
>
> > [!success]- Answer
> > `[ -f x ]` is a builtin in the shells measured and starts none.
> > `x=$(echo hi)` forks a subshell even though `echo` is a builtin.
> > `{ cmd; }` runs in the current shell and forks only if `cmd` is external.
> > `( cmd )` forks a subshell, except in ksh93, which runs it virtually in the same process.
> > `cmd &` forks.
> >
> > Follow-up: How would you prove each answer without timing anything?

> [!question] L5: Predict the output.
>
> ```sh
> p=a/b/
> echo "[$(basename "$p")] [${p##*/}] [$(dirname "$p")] [${p%/*}]"
> ```
>
> > [!success]- Answer
> > The output is `[b] [] [a] [a/b]` in every POSIX shell.
> > `basename` strips trailing slashes before taking the last component, so it prints `b`.
> > `${p##*/}` removes the longest prefix ending in a slash, which is the whole string here, leaving nothing.
> > `dirname` also strips the trailing slash first and prints `a`, while `${p%/*}` removes only the final slash and prints `a/b`.
> >
> > Follow-up: Write a function that returns the right answer for both with no process.

> [!question] L6: A teammate replaced `$(cat conf)` with `$(<conf)` for speed and the script now reads an empty config on Debian but works on macOS. Debug it.
>
> > [!success]- Answer
> > The script starts with `#!/bin/sh`, which is dash on Debian and bash 3.2 (in POSIX mode) on macOS.
> > `$(<file)` is not specified by POSIX; bash, zsh, ksh93 and mksh read the file, and dash, yash, posh and BusyBox ash substitute an empty string with status 0.
> > The failure is silent because nothing errors.
> > Use `IFS= read -r line <conf` for one line, or `cat` when the whole file is needed, or change the shebang to bash and accept the dependency.
> >
> > Follow-up: What test would have caught this before release?

> [!question] L6: Does `x=$(printf '%s' "$a")` start a process, and what are your options in bash 5.3 versus a POSIX shell?
>
> > [!success]- Answer
> > It forks a subshell because a command substitution always does, and it execs nothing because `printf` is a builtin, so a count of `PATH` hits shows zero while the fork is real.
> > In a POSIX shell, assign directly (`x=$a`) or return through a variable.
> > In bash, `printf -v x '%s' "$a"` formats with no substitution, and bash 5.3 adds `x=${ printf '%s' "$a"; }`, which runs in the current shell with the output captured through an anonymous file.
> >
> > Follow-up: What changes semantically when the commands run in the current shell?

> [!question] L6: How many processes does `sh -c 'cmd1; cmd2'` start for `cmd2` in bash 5.3, dash 0.5.12 and zsh, and what changes it?
>
> > [!success]- Answer
> > Bash 5.1 and later, zsh, ksh93, yash and BusyBox ash exec `cmd2` in place, so there is no extra process; dash 0.5.12, mksh, posh and bash 4.4 and earlier fork it.
> > Dash 0.5.13.5 execs it in place (measured here).
> > Any installed trap handler defeats the optimization in bash, zsh, dash, yash, ksh93u+m 1.0.10 and BusyBox, because the shell must stay alive to run the handler; ksh93u+ 2012 execs in place anyway (measured in the lab and the shell matrix).
> > An explicit `exec cmd2` removes the dependence on the shell's heuristics.
> >
> > Follow-up: What is lost if the wrapper `exec`s and had a cleanup trap?

> [!question] L6: Debug this script, which should count lines but prints 0.
>
> ```sh
> #!/bin/sh
> n=0
> printf '%s\n' a b c | while read -r line; do
>   n=$((n + 1))
> done
> echo "$n"
> ```
>
> > [!success]- Answer
> > In dash, bash, mksh, yash, posh and BusyBox ash the `while` is the last stage of a pipeline and runs in a forked subshell, so `n` is incremented there and the parent still has 0.
> > Native zsh and ksh93 run the last stage in the current shell and print 3, which is why the bug hides on some machines; zsh started as `sh` (or `zsh --emulate sh`) forks the last stage and prints 0 (lab).
> > Remove the pipe: read from a here-document or a file (`done <<EOF`), or in bash use `shopt -s lastpipe` when job control is off.
> >
> > Follow-up: Why does the portable fix also save a process?

> [!question] L7+: Design a way to cut the process count of a 200-script shell codebase, and say how you know it worked.
>
> > [!success]- Answer
> > Measure first: count processes per script run with a wrapper-stub harness or `strace -f -c`, and rank scripts by count and by how it scales with input.
> > Fix the algorithmic cases (a per-item utility becomes one `awk` or one `xargs`), then replace the per-item utilities that have exact POSIX expansions, behind a tested library.
> > Pin interpreters and minimum versions, so extension forms are used only where declared.
> > Add a regression test that asserts the process count of the hot paths stays constant as the input grows, because timing tests are noisy and process counts are exact.
> >
> > Follow-up: Which scripts do you leave alone, and why?

> [!question] L7+: Why would a shell with a 2 GiB heap fork slowly on Linux, and what does this lab show on macOS?
>
> > [!success]- Answer
> > On Linux `fork` copies the page tables (the `fork(2)` man page names this as the cost), so the cost grows with the mapped size even though the data pages are copy-on-write.
> > `vfork` and `posix_spawn` avoid the copy, which is why dash uses `vfork` for external commands.
> > In the lab's `forkcost.c`, one run at 1, 64 and 512 MiB gave 799, 666 and 629 microseconds per forked child on macOS arm64, so no growth was visible there; do not assume the Linux behavior from a macOS measurement or the reverse.
> >
> > Follow-up: Which design change would remove the dependence on the parent's size?

> [!question] L7+: A script uses `$((x))` on a value taken from a request; what is the risk, and how do you keep the speed?
>
> > [!success]- Answer
> > Bash and ksh93 evaluate a variable's contents as an arithmetic expression, so `a[$(cmd)]` runs `cmd`; the lab host showed it under bash 3.2.57, bash 5.3.15 and ksh93u+ 2012, while dash and zsh did not run it.
> > Validate with `case` that the value is digits only (and an optional leading minus) before the arithmetic, which costs no process.
> > The speed is kept, and the untrusted text never reaches the evaluator.
> >
> > Follow-up: What does `expr` do differently with the same input?

## Related

Prerequisites: [[Measuring-with-hyperfine]]

Next: [[while-read-Loops-versus-Single-Pass-Tools]]

See also: [[Shell-Cost-Model]], [[Big-Data-Pipelines]], [[IO-Bound-versus-CPU-Bound-Stages]], [[Shell-versus-Python-versus-Compiled-Benchmarks]], [[When-to-Stop-Writing-Shell]], [[Command-Substitution]], [[Subshells-and-the-Execution-Environment]], [[Parameter-Expansion]], [[Arithmetic-Expansion]], [[The-read-Builtin]], [[The-exec-Builtin]], [[Posix-Spawn-and-Vfork]], [[Processes-fork-exec-and-wait]], [[The-Fork-Decision-and-Exec-Optimization]], [[printf-v-and-printf-q]], [[xargs-and-Argument-Batching]], [[find-print0-and-exec-Plus]], [[Command-Hashing]]

## Further reading

- POSIX.1-2024 XCU 1.6 and 1.7 (https://pubs.opengroup.org/onlinepubs/9799919799/utilities/V3_chap01.html): which utilities may be built in and which are intrinsic.
- POSIX.1-2024 XCU 2.6.2, 2.6.3, 2.6.4, 2.9.1.4, 2.9.1.6 and 2.13 (https://pubs.opengroup.org/onlinepubs/9799919799/utilities/V3_chap02.html): the expansion forms, command search, separate utility environments and the subshell rules.
- POSIX.1-2024 `basename`, `dirname`, `find` and `xargs` (https://pubs.opengroup.org/onlinepubs/9799919799/utilities/basename.html): the exact steps the forkless library reproduces and the batching rules.
- bash-5.3 `subst.c`, `jobs.c`, `builtins/evalstring.c` and `NEWS` (https://ftpmirror.gnu.org/bash/bash-5.3.tar.gz): `command_substitute`, `function_substitute`, `make_child` and `should_optimize_fork`.
- dash `src/eval.c` and `src/jobs.c` (https://git.kernel.org/pub/scm/utils/dash/dash.git/plain/src/eval.c): `evalcommand`, `evalstring` and `vforkexec`.
- zsh-5.9 `Src/exec.c` (https://raw.githubusercontent.com/zsh-users/zsh/zsh-5.9/Src/exec.c): the fake-exec conditions in `execcmd_exec`.
- BusyBox `shell/ash.c` (https://raw.githubusercontent.com/mirror/busybox/master/shell/ash.c): the `EV_EXIT` exec in place and the `NOFORK` applet branch.
- mksh `mksh.1` and ksh93 `sh.1` (https://raw.githubusercontent.com/MirBSD/mksh/master/mksh.1): funsubs, valsubs and which pipeline stages run in subshells.
- Linux man-pages `fork(2)` and `vfork(2)` (https://man7.org/linux/man-pages/man2/fork.2.html): the page-table cost and the `vfork` contract.
- strace(1) (https://man7.org/linux/man-pages/man1/strace.1.html): counting process creation on Linux.
- Baumann et al., "A fork() in the road", HotOS 2019 (https://www.microsoft.com/en-us/research/publication/a-fork-in-the-road/): the argument against `fork` as a general primitive.
