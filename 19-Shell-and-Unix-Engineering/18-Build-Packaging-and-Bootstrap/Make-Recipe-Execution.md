---
type: concept
track: [sde, distinguished]
level:
status: solid
last_reviewed:
sources:
  - "https://pubs.opengroup.org/onlinepubs/9799919799/utilities/make.html"
  - "https://pubs.opengroup.org/onlinepubs/9799919799/functions/system.html"
  - "https://pubs.opengroup.org/onlinepubs/9799919799/utilities/V3_chap02.html"
  - "https://pubs.opengroup.org/onlinepubs/9799919799/utilities/sh.html"
  - "https://pubs.opengroup.org/onlinepubs/9799919799/utilities/echo.html"
  - "https://ftpmirror.gnu.org/make/make-4.4.1.tar.gz"
  - "https://man.freebsd.org/cgi/man.cgi?query=make&sektion=1&format=ascii"
  - "https://raw.githubusercontent.com/freebsd/freebsd-src/main/contrib/bmake/job.c"
  - "https://raw.githubusercontent.com/torvalds/linux/master/include/uapi/linux/binfmts.h"
  - "https://man7.org/linux/man-pages/man2/execve.2.html"
  - "https://services.nvd.nist.gov/rest/json/cves/2.0?cveId=CVE-2024-3094"
  - "https://github.com/apple-oss-distributions/gnumake/blob/main/job.c"
  - "https://github.com/apple-oss-distributions/gnumake/blob/main/patches/patch-job.c"
  - "https://ftpmirror.gnu.org/make/make-3.81.tar.gz"
---

# Make Recipe Execution

> [!summary] Claim
> A make recipe line is not a line of a shell script: make either tokenizes it and runs it itself or hands the whole line, as one argument, to a fresh `$(SHELL) $(.SHELLFLAGS)` process, so state, failure, and signal behavior are fixed by make's rules rather than by the shell's.

Part of [Build, Packaging, and Bootstrap](README.md) in [Shell and Unix Engineering](../README.md).

## TL;DR

Mechanism: make splits a recipe into lines, expands every line before it runs the first, then runs each line in its own process, as a direct `execvp` when the line has no shell metacharacter or as `/bin/sh -c LINE` otherwise (GNU make 4.4.1 `src/job.c`, `construct_command_argv_internal`).
Rule: nothing survives the newline (`cd`, assignments, `set -e`), the default flags are `-c` so only the last command of a line decides success, and POSIX requires `-e` only under `.POSIX` (POSIX.1-2024 XCU make, Makefile Execution).
Trap: a line with no metacharacter bypasses the shell, so the same `echo` text can run as `/bin/echo` on one line and as the shell's builtin on the next, and the error text, exit status, and escape handling change with it (measured: lab tests 9 and 10 for the process, the error text, and the status, ad hoc for `echo` escapes, 2026-11).
Portability: macOS ships Apple's build of GNU make 3.81, which has no `.SHELLFLAGS` and ignores the `-e` that `.POSIX` requires (as upstream 3.81 does), and which, unlike the upstream 3.81 release, drops a backslash-newline pair inside single quotes and reports a missing fast-path command as `Error 1`; 4.4.1 and POSIX do not (measured, lab tests 5, 6, 7, 10, 12).
When not to use it: when a build step is a real program (more than a few commands, loops, or error handling), put it in a script, and use `.ONESHELL` ([[ONESHELL-and-SHELLFLAGS]]) only if every make that builds the project supports it.

## Mental model

```mermaid
flowchart TD
    A["Recipe text<br/>tab-prefixed lines in the Makefile"] --> B["chop_commands<br/>split at unescaped newlines<br/>scan prefixes and MAKE text"]
    B --> C["new_job<br/>expand ALL lines of the recipe now<br/>wait for a job slot"]
    C --> D["start_job_command<br/>strip @ - + , echo the line"]
    D --> E{"construct_command_argv<br/>may make skip the shell?"}
    E -->|"SHELL is /bin/sh, flags -c or -ec,<br/>no metacharacter, first word not a builtin"| F["make tokenizes the line<br/>argv for execvp"]
    E -->|"anything else"| G["argv = SHELL, .SHELLFLAGS, LINE<br/>LINE is one argument"]
    F --> H["child_execute_job<br/>posix_spawn or vfork + execvp"]
    G --> H
    H --> I["reap_children<br/>waitpid status"]
    I -->|"exit 0"| J["next line:<br/>a new process, a fresh shell"]
    J --> D
    I -->|"nonzero and no - prefix"| K["Error N, stop (or -k)"]
    I -->|"killed by a signal, or failed<br/>with .DELETE_ON_ERROR"| L["delete_child_targets"]
```

The Makefile text enters at the top and is cut into lines, and the prefix characters and a textual `$(MAKE)` are recorded per line before anything is expanded.
When the target is out of date `new_job` expands every line of its recipe in one pass, which is why a `$(shell ...)` in line 5 has already run when line 1 starts.
Each line then goes through the decision diamond: make either tokenizes the line itself, which costs one `fork` and `exec` of the program, or wraps it as the single string argument of `sh -c`, which costs a shell plus whatever the shell forks.
Either way the child is reaped by `reap_children`, and a zero status loops back to the next line in a brand-new process, which is the arrow that destroys `cd` and variable assignments.
A nonzero status without the `-` prefix stops the target, and a signal death or `.DELETE_ON_ERROR` additionally sends the target through `delete_child_targets`, which removes it if its mtime changed.

## How it works

### The contract: POSIX.1-2024 `make`

POSIX processes recipe lines "one at a time" and defines three prefixes: `-` ignores errors, `@` suppresses the echo, and `+` runs the line even under `-n`, `-q`, or `-t` (POSIX.1-2024 XCU make, Makefile Execution).
The execution line is "executed by a shell as if it were passed as the argument to the system() interface, except that if errors are not being ignored then the shell -e option shall also be in effect" (POSIX.1-2024 XCU make, Makefile Execution).
`system()` is itself specified as `execl(<shell path>, "sh", "-c", "--", command, (char *)0)` in a forked child (POSIX.1-2024 XSH system), so the unit that reaches the shell is one string, one `-c` operand.
The command's environment "shall contain all of the variables in the environment of make", and macros are not exported: the rationale says exporting them "was never the case in any historical make and would have serious consequences" (POSIX.1-2024 XCU make, RATIONALE).
The only macros that do reach the environment are command-line macro definitions, which POSIX adds to make's environment before reading makefiles (POSIX.1-2024 XCU make, Macros).
The `SHELL` macro is special: make provides it, the `SHELL` environment variable must not affect it, and defining it in a makefile must not change the environment `SHELL` (POSIX.1-2024 XCU make, Macros and ENVIRONMENT VARIABLES).
POSIX deliberately omitted `MAKESHELL`, reasoning that "for a portable make, the shell should be chosen by the makefile writer" (POSIX.1-2024 XCU make, RATIONALE).
A makefile gets exactly this behavior only if it contains `.POSIX`, and the behavior is unspecified otherwise (POSIX.1-2024 XCU make, DESCRIPTION).
The rationale records that implementations may skip `system()` and run lines without the metacharacters `= | ^ ( ) ; & < > * ? [ ] : $ ` ' " \` and newline directly with `execve()`, provided "the same results be achieved" (POSIX.1-2024 XCU make, RATIONALE).
It also records that "the default in some advanced versions of make is to group all the command lines for a target and execute them using a single shell invocation", that the System V method is one shell per line, that POSIX picks System V for compatibility, and that `.ONESHELL` is the suggested extension name for the other behavior (POSIX.1-2024 XCU make, RATIONALE).

For asynchronous events POSIX requires make, on `SIGHUP`, `SIGINT`, `SIGQUIT`, or `SIGTERM` that was not inherited as ignored, with none of `-n`, `-p`, or `-q` given, while building a target that is not a directory and not a prerequisite of `.PHONY` or `.PRECIOUS`, to catch the signal and delete the target if its modification time changed (it may also delete it if the time did not change), and to report the removal (POSIX.1-2024 XCU make, ASYNCHRONOUS EVENTS).
If make writes that report to standard error it "shall exit with a status that indicates an error occurred; otherwise, it shall set the signal to default and re-signal itself" (POSIX.1-2024 XCU make, ASYNCHRONOUS EVENTS); GNU make prints its `Deleting file` message to standard error and still re-signals itself, as described below.
POSIX.1-2024 (Issue 8) added `-j`, `.NOTPARALLEL`, `.WAIT`, `+=`, `!=`, and the `CURDIR` macro, among others (POSIX.1-2024 XCU make, CHANGE HISTORY).

### From text to lines: `chop_commands`

GNU make keeps a recipe as one blob of text until it needs it, and `chop_commands` in `src/commands.c` cuts the blob into lines (GNU make 4.4.1, `chop_commands`).
A newline ends a line unless it is preceded by an odd number of backslashes, which makes `\` followed by newline part of one logical line, and the function aborts with "Recipe has too many lines (limit %hu)" past `USHRT_MAX`, that is 65535 lines (GNU make 4.4.1, `chop_commands`).
For each line it skips blanks and `-`, `@`, `+` characters, setting `COMMANDS_NOERROR`, `COMMANDS_SILENT`, and `COMMANDS_RECURSE` flags, and then, if no `+` was found, it marks the line recursive when the unexpanded text contains the literal string `$(MAKE)` or `${MAKE}` (GNU make 4.4.1, `chop_commands`).
That scan is textual and happens before expansion, so a line that reaches make through another variable (`SUB = $(MAKE)` then `$(SUB) -v`) is not recognized and is skipped under `-n` (measured with Apple's 3.81 and 4.4.1, 2026-11).
The recipe prefix is the tab unless `.RECIPEPREFIX` (new in 3.82) changed it, and `start_job_command` removes that prefix character after each backslash-newline inside a line, as POSIX requires (GNU make 4.4.1 `start_job_command`; NEWS 3.82).

### Expansion happens once, for the whole recipe, at job start

`new_job` in `src/job.c` allocates the `child`, then loops over every command line and replaces it with `allocated_variable_expand_for_file(...)` before it calls `job_next_command` for the first line (GNU make 4.4.1, `new_job`).
Before expanding it collapses a backslash-newline that sits inside a `$(...)` or `${...}` reference into a single space, because function arguments must not see the continuation (GNU make 4.4.1, `new_job`).
Recipes of targets that are not rebuilt are never expanded, and a single dollar belongs to make while `$$` reaches the shell as one `$` (GNU make 4.4.1 manual, "Using Variables in Recipes").
Because all lines are expanded first, a `$(shell touch flag)` in line 2 runs before line 1 does, and line 1 already sees `flag` (measured, lab test 11).
The same pass explains why a make variable cannot carry state from one recipe line to the next, and why a recipe cannot make a decision in line 1 that line 2's text depends on.

### The line becomes a command: `start_job_command`

`start_job_command` takes the next expanded line and applies the prefix characters again, now to the expanded text, because the prefixes may have come out of a variable (GNU make 4.4.1, `start_job_command`).
It then calls `construct_command_argv` to build an `argv`, prints the line to standard output when `-n`, `--debug=print`, or neither `@` nor `-s` applies, and counts the command as started (GNU make 4.4.1, `start_job_command`).
An argv that is exactly a Bourne-compatible shell, `-c` or `-ec`, and the single word `:` is not executed at all: make jumps to the next line without forking, after it has already incremented `commands_started`, so `@:` costs nothing and still counts as "something was done" (GNU make 4.4.1, `start_job_command`; measured: 2000 `@:` lines took 21 to 39 ms in total, section Numbers).
Under `-n` a non-recursive line stops here, printed but not run, while `+` lines and lines containing `$(MAKE)` continue to the fork (GNU make 4.4.1, `start_job_command`; measured, lab test 4).
Under `-q` a non-recursive line with any text marks the target as needing an update and returns, and under `-t` such lines are skipped as well (GNU make 4.4.1, `start_job_command`).

### Choosing the shell: `SHELL` and `.SHELLFLAGS`

`construct_command_argv` asks make for the target-specific value of `$(SHELL)`, `.SHELLFLAGS`, and `$(IFS)` and passes them to `construct_command_argv_internal` (GNU make 4.4.1, `construct_command_argv`).
The default shell is the compile-time `default_shell`, `/bin/sh` on Unix (GNU make 4.4.1, `src/job.c`).
`define_automatic_variables` in `src/variable.c` defines `SHELL` with origin default and then discards any value that came from the environment: "Don't let SHELL come from the environment" (GNU make 4.4.1, `define_automatic_variables`).
The manual gives the reason: `SHELL` in the environment is a personal interactive choice and "it would be very bad for personal choices like this to affect the functioning of makefiles" (GNU make 4.4.1 manual, "Choosing the Shell").
`main` in `src/main.c` remembers the original environment value of `SHELL` in `shell_var` and marks it not exported, and `target_environment` appends it to each recipe's environment unless the makefile exported `SHELL` itself (GNU make 4.4.1, `main`, `target_environment`).
So a recipe sees `$SHELL` equal to the user's login shell, not the shell that is running it, unless the makefile says `export SHELL` (measured, lab test 8; GNU make 3.81 NEWS records this as a change made for POSIX compatibility).
`.SHELLFLAGS` defaults to `-c`, becomes `-ec` once `.POSIX` is seen (`check_specials` in `src/read.c` defines it), and `construct_command_argv`, only while `.SHELLFLAGS` still has its default origin and `posix_pedantic` is set, uses `-ec`, or `-c` for lines whose errors are ignored (GNU make 4.4.1, `check_specials`, `construct_command_argv`).
That exception is new in 4.4.1: 3.82 through 4.4 expand `$(.SHELLFLAGS)` for every line (make-4.3 and make-4.4 `src/job.c`), so under `.POSIX` an ignored line also runs with `-ec`, its shell stops at the failing command, and make reports `Error 1 (ignored)`; Ubuntu 24.04's make 4.3 does exactly that (CI-host replica, 2026-12), and lab test 6 asserts both sides.
Version 3.82 introduced `.SHELLFLAGS`, `.ONESHELL`, `.RECIPEPREFIX`, and the `-e` rule under `.POSIX`; its NEWS file marks the `-e` change "WARNING: Backward-incompatibility!" because POSIX.1-2008 made it mandatory and many existing makefiles relied on `-c` (GNU make NEWS, 3.82).
A multi-word `SHELL` such as `busybox ash` or `zsh --emulate sh` works because the slow path builds a command line from it and re-parses it (GNU make 4.4.1, `construct_command_argv_internal`, comment "SHELL may be a multi-word command"); the lab relies on this.

### The fast path: when make never starts a shell

`construct_command_argv_internal` first tries to produce an `argv` without a shell and gives up (jumps to `slow`) on the first of these (GNU make 4.4.1, `construct_command_argv_internal`):

- The shell string is not byte-for-byte `default_shell`, so even `SHELL = sh` or `SHELL = /usr/bin/sh` disables the fast path.
- `$(IFS)` contains anything other than space, tab, and newline.
- `.SHELLFLAGS` is anything other than exactly `-c` or `-ec`.
- A character from `sh_chars`, the 20 characters `# ; " * ? [ ] & | < > ( ) { } $` backtick `^ ~ !`, appears outside quotes.
- Inside double quotes a backslash, `$`, or backtick appears, and inside any quotes the quote is unterminated at end of line.
- An `=` appears in a word while every earlier word also contained `=`, which is a leading assignment such as `CC=gcc cmd`; `cmd CC=gcc` stays on the fast path.
- The first word is one of the 37 names in `sh_cmds`: `. : alias bg break case cd command continue eval exec exit export fc fg for getopts hash if jobs login logout read readonly return set shift test times trap type ulimit umask unalias unset wait while`.
- `.ONESHELL` is on and the line contains a newline.

If none of these applies, make does the quoting itself: it removes `'...'` and `"..."`, handles backslash escapes, splits on blanks, and passes the words to `execvp` (GNU make 4.4.1, `construct_command_argv_internal`).
Consequences follow from there being no shell at all:

- `echo` is the external `echo` found through `PATH`, not the shell builtin, so escape handling differs (measured below).
- Tilde, glob, parameter, and command expansion cannot occur, which is exactly why those characters are in `sh_chars`.
- A missing command is reported by make ("make: nosuchcmd-xyz: No such file or directory"), and its exit status is 127 in 4.4.1 and in the upstream 3.81 release but 1 in Apple's 3.81 (measured with the probe's `fast-missing` case under all three, 2026-11; lab test 10 asserts the message and the status).
- A file that is executable but has no `#!` line is a case where `execvp` returns `ENOEXEC`; make's own fallback runs it with `getenv("SHELL")` in the fork/exec build or with `default_shell` in the `posix_spawn` build (GNU make 4.4.1, `exec_command`, `child_execute_job`), and on this macOS host the libc `execvp` handled it first so the system `/bin/sh` ran it for both Apple's 3.81 and 4.4.1 (measured ad hoc).

### The slow path: one string for `-c`

On the slow path make builds the text `SHELL FLAGS LINE`, backslash-escaping every special character of `SHELL` and `LINE`, and calls itself on that text, which then takes the fast path and yields `argv = {shell words..., flag words..., LINE}` (GNU make 4.4.1, `construct_command_argv_internal`, the block after the `slow:` label).
A backslash-newline in `LINE` is kept ("POSIX says we keep the backslash-newline") and the shell decides what it means: inside single quotes it stays, inside double quotes and unquoted it disappears (POSIX.1-2024 XCU 2.2.1, 2.2.2, 2.2.3; measured, lab test 12).
The important property for limits is that the whole recipe line is one `argv` element.
Under `.ONESHELL` the line becomes the whole recipe, which is the subject of [[ONESHELL-and-SHELLFLAGS]].

### Launching: `child_execute_job`

Since GNU make 4.3 the child is started with `posix_spawn()` where the platform has it, and `--disable-posix-spawn` selects the old `vfork()` plus `execvp()` path (GNU make NEWS, 4.3; `configure.ac`, `USE_POSIX_SPAWN`).
The `posix_spawn` branch sets the signal mask and `dup2`s the redirected descriptors through file actions, searches for `argv[0]` itself, falls back to `default_shell` on `ENOEXEC`, and reports exit status 127 later if the spawn "fails after the fork" (GNU make 4.4.1, `child_execute_job`, `reap_children`).
The `vfork` branch unblocks signals, `dup2`s the descriptors, sets `environ = envp`, and calls `execvp`, so the command is searched on the `PATH` of the recipe's environment, not make's own (GNU make 4.4.1, `child_execute_job`, `exec_command`).
For more on the process primitives see [[Posix-Spawn-and-Vfork]] and [[Processes-fork-exec-and-wait]].

### Standard input and parallelism

Only one running recipe gets make's real standard input.
Every other recipe gets `get_bad_stdin()`, the read end of a pipe whose write end is closed, so it reads end-of-file; the manual states that make "will invalidate the standard input streams of all but one running recipe" (GNU make 4.4.1, `get_bad_stdin` in `src/posixos.c`, `start_job_command`; manual, "Input During Parallel Execution").
`new_job` also waits for a free job slot, or a jobserver token under `-j`, before it starts the first line of a recipe, and `reap_children` returns the slot when the last line finishes; the jobserver protocol is covered in [[Make-and-Ninja-Mechanics]].
Output interleaving under `-j` is controlled by `-O` (`output_sync`) and is likewise out of scope here.

### Waiting and statuses: `reap_children`

`reap_children` waits for a child and classifies its status as success, "trouble" (exit status 1 under `-q` for a recursive line), or failure (GNU make 4.4.1, `reap_children`).
On failure without `-` and without `-i` it prints `child_error`, which formats `*** [Makefile:LINE: target] Error N` or the signal name, sets the target's `update_status` to failed, and, if the child died from a signal or `.DELETE_ON_ERROR` is a target, calls `delete_child_targets` (GNU make 4.4.1, `reap_children`, `child_error`).
Without `-k` make then calls `die` and exits with status 2; with `-k` it continues with targets that do not depend on the failed one and prints "Target 'all' not remade because of errors" at the end (GNU make 4.4.1 manual, "Errors in Recipes"; measured).
For an ignored failure `child_error` prints the message with `(ignored)` and make runs the next line as if the status were zero (GNU make 4.4.1, `child_error`; measured, lab test 3).
make's own exit status is 0 on success, 1 for `-q` when something needs updating, and 2 for an error (GNU make 4.4.1 manual, "How to Run make").
When the recipe fails by exit status alone, GNU make leaves a half-written target in place and the next run considers it up to date, which is why the manual recommends `.DELETE_ON_ERROR` and says it is "almost always what you want" though "it is not historical practice" (GNU make 4.4.1 manual, "Errors in Recipes"; measured, lab test 16).
Exit status 127 and 126 come from the shell, not from make: POSIX gives 127 for a command that is not found and 126 for one that is found but not executable (POSIX.1-2024 XCU 2.8.2), and a missing command under `sh -c` reports `Error 127` (measured, lab test 10).

### What `-e` does and does not give you

The `-e` that POSIX requires and `.POSIX` enables applies to the shell for the whole of one line.
`set -e` is specified as exiting when "any command fails", with exceptions for pipelines other than the last stage, for the condition parts of `if`, `while`, and `until`, for `!` pipelines, and for any AND-OR list command other than the last (POSIX.1-2024 XCU 2.15, set -e).
So under `-ec`, `false; echo reached` stops at `false`, but `false && true; echo reached` and `if false; then :; fi; echo reached` do not stop, and `false | cat; echo reached` does not stop either (the exceptions are [[errexit-Semantics-and-Exceptions]]).
Under `-c`, a multi-command line reports the status of its last command only, so `rm file1; rm file2` succeeds if `file2` could be removed, and a `for` loop whose last iteration succeeds hides earlier failures.
Lines marked `-`, or all lines under `-i` or `.IGNORE`, run with `-c` rather than `-ec`, because POSIX says "-e shall not be in effect" for them (POSIX.1-2024 XCU make, Makefile Execution; GNU make 4.4.1, `construct_command_argv`; measured, lab test 6).

### The environment of a recipe: `target_environment`

`target_environment` in `src/variable.c` builds the `envp` for every child of a target from make's variable table (GNU make 4.4.1, `target_environment`).
`should_export` selects variables explicitly marked `export`, variables whose origin is the environment or the command line, and all other non-default variables only after a bare `export`, and it skips default and automatic variables and names that cannot be shell identifiers (GNU make 4.4.1, `should_export`).
A recursively expanded variable from the makefile is expanded before it is exported, while one that came from the environment goes back unchanged, except `MAKEFLAGS` (GNU make 4.4.1, `target_environment`).
The `SHELL`, `MAKELEVEL`, and `MAKEFLAGS` entries are handled separately, as described above and below.
It always sets `MAKELEVEL` to one more than make's own level and puts `MAKEFLAGS` in the environment so a sub-make inherits the options, and the lab shows `makelevel=[1]` in a recipe and `makelevel=[2]` in a sub-make (GNU make 4.4.1, `target_environment`; measured, lab test 2).
A variable that arrived in the environment and was then redefined in the makefile is still exported, with the makefile's value: with `X=fromenv` in the environment and `X = outer` in the makefile, `$$X` in a recipe is `outer`, and `-e` flips it to `fromenv` (measured with Apple's 3.81 and 4.4.1, 2026-11; POSIX leaves it unspecified whether such macros update the environment, POSIX.1-2024 XCU make, Macros).
The environment contract is otherwise the one in [[Environment-Variables-and-Inheritance]].

### Signals and cleanup: `fatal_error_signal`

make installs `fatal_error_signal` for the usual termination signals, and that function, in `src/commands.c`, runs this sequence (GNU make 4.4.1, `fatal_error_signal`):

1. set `handling_fatal_signal`, reset the handler to the default, and clean temporary files and the jobserver;
2. on `SIGTERM`, send `SIGTERM` to every child process that make started (`kill(c->pid, SIGTERM)`);
3. on `SIGTERM`, `SIGINT`, `SIGHUP`, or `SIGQUIT`, call `delete_child_targets` for every running child, which deletes a target only if it is not `.PRECIOUS` and not phony and its modification time differs from the one make recorded, printing `*** Deleting file 'out'` (`delete_target`);
4. reap the children, delete intermediate files, and re-send the same signal to itself so the parent shell sees a death by signal (`SIGQUIT` exits instead, to avoid a core dump).

The signal is sent only to make's direct children.
When the recipe shell exits on the signal without forwarding it, a command it had forked keeps running as an orphan: with `SHELL=dash` and with the macOS `/bin/sh`, a recipe `/bin/sleep 6.37; :` left `sleep` alive with parent PID 1 after make exited on `SIGTERM` (measured ad hoc, bounded to 6.37 seconds).
The lab recipe ends in `exec /bin/sleep 30`, so the shell is replaced by the program that make signals and the process is gone when make exits (lab test 14).
Some shells exec the last command of `-c` text instead of forking it (the shell matrix measured this for bash 5.1 and later, zsh, ksh93, yash, and BusyBox ash, but not for dash, mksh, or posh), which protects the last command only; any command before it, and every command under a shell that forks, can still be orphaned.
For a complete treatment of cleanup under signals see [[Cleanup-Traps-and-Re-Raising-Signals]].

### How other makes differ

FreeBSD's `make(1)` (bmake, manual dated 2025-11-11 for FreeBSD 15.1) has two modes.
In compatibility mode each line is a separate process, and a line containing any of the metacharacters `#=|^(){};&<>*?[]:$`\` and newline goes to the shell while other lines are executed directly (FreeBSD make(1), SHELL COMMANDS).
In jobs mode, selected by `-j`, "all commands associated with a target are executed in a single shell invocation as opposed to the traditional one shell invocation per line", which "can break traditional scripts which change directories on each command invocation", and `-B` restores the per-line behavior (FreeBSD make(1), `-B`, `-j`).
Its source describes the design: "All commands for a target are written into a single file, which is then given to the shell", with templates that echo the command and, for shells without error control, wrap it as `{ %s \n} || exit $?` (bmake `contrib/bmake/job.c`, `struct Shell`, the `sh` entry).
The manual's advice is that "makefiles should be written so that the mode of make operation does not change their behavior", and it shows `(cd dir && make)` in a subshell as the portable form (FreeBSD make(1), SHELL COMMANDS).
GNU make 3.81 is the version Apple ships as `/usr/bin/make`, and it predates `.SHELLFLAGS`, `.ONESHELL`, `.RECIPEPREFIX`, `posix_spawn`, and the `.POSIX` `-e` rule (GNU make NEWS 3.82 and 4.3; `make --version` on this host reports "GNU Make 3.81", measured).
Homebrew's `gmake` on the same host reports GNU Make 4.4.1, built for Darwin (measured, as of 2026-11).

## Numbers and limits

| Quantity | Value | Source and date |
|---|---|---|
| Lines per recipe | 65535 (`USHRT_MAX`), then "Recipe has too many lines" | GNU make 4.4.1 `src/commands.c`, `chop_commands` |
| Characters that force the shell | 20: `# ; " * ? [ ] & \| < > ( ) { } $` backtick `^ ~ !` | GNU make 4.4.1 `src/job.c`, `sh_chars` (Unix branch) |
| First words that force the shell | 37 builtins and keywords, from `.` to `while` | GNU make 4.4.1 `src/job.c`, `sh_cmds` (Unix branch) |
| `.SHELLFLAGS` that keep the fast path | exactly `-c` or `-ec` | GNU make 4.4.1 `src/job.c`, `construct_command_argv_internal` |
| make exit status | 0 success, 1 for `-q` needing work, 2 for an error | GNU make 4.4.1 manual, "How to Run make" |
| Exit status of a missing command | `Error 127` through `sh -c`; fast path `Error 127` in 4.4.1 and upstream 3.81, `Error 1` in Apple's 3.81 | lab test 10 (messages and statuses), measured under all three, 2026-11 |
| Process cost per line, this host | fast path about 1.1 to 1.7 ms; `sh -c 'prog; :'` about 5.2 to 6.1 ms; `@:` about 0.01 ms | measured, 2000 lines, three runs each under `gmake` and Apple's make, macOS arm64, 2026-11; the host load average was above 40, so treat as order of magnitude |
| `ARG_MAX` | 1048576 bytes on macOS | lab test 17 prints `getconf ARG_MAX`; `sysctl kern.argmax` agrees, 2026-11 |
| Longest single recipe line that ran | 100000 bytes ran; 900000 ran; 1100000 failed with `Argument list too long`, make status `Error 127` (`Error 1` in Apple's 3.81) | lab test 17 (100000 and 3000000, with the status); ad hoc for 900000 and 1100000 on macOS, 2026-11 |
| Linux per-string limit | `MAX_ARG_STRLEN` = `PAGE_SIZE * 32` = 131072 bytes at 4 KiB pages; total capped at 1/4 of the stack rlimit and 3/4 of `_STK_LIM` (8 MiB) | Linux `include/uapi/linux/binfmts.h`; execve(2), read 2026-11; in the shell matrix's Debian image (4 KiB pages) a 131071-byte argument ran and a 131072-byte one failed with `Argument list too long`, because the limit counts the terminating NUL (measured 2026-11) |
| Wait status of make killed by `SIGTERM` | 143 for most shells, 271 under ksh93, 399 under yash | lab test 14 (bash, zsh, dash, ksh93u+ measured here; the others per the shell matrix, 2026-10); a plain `sleep` child killed by `SIGTERM` and waited on gave the same values in the matrix images, 2026-11, except Alpine's mksh R59 2020/10/31, which reported 0 |
| `MAKELEVEL` nesting | recipe sees 1, sub-make recipe sees 2 | lab test 2, GNU make 4.4.1 |
| `.SHELLFLAGS` default | `-c`; `-ec` after `.POSIX`; empty and unsupported in 3.81 | lab tests 5, 6, 7 |
| GNU make releases that matter | 3.81 (2006-04-01), 3.82 (2010-07-28), 4.3 (2020-01-19), 4.4.1 (2023-02-26) | GNU make NEWS |
| POSIX `system()` shell invocation | `execl(shell, "sh", "-c", "--", command, NULL)`; exit status 127 if the shell cannot run | POSIX.1-2024 XSH system |
| bmake job model | one shell per target in `-j` mode, one per line in compat mode | FreeBSD make(1), 15.1, 2025-11-11 |

## Portability

The first table covers make implementations and the second the shell that runs the recipe, selected with `SHELL=...` so the shell, not make, produces the result.
Cells marked "not run here" are not asserted by this note: the lab will measure them in the matrix, and the entries for mksh, yash, posh, and BusyBox ash come from the shell matrix where stated and are otherwise left open.
With GNU make 4.4.1 added to the matrix images, all 18 lab tests pass under every shell of both images (Debian 13 and Alpine 3.22, 2026-12-03); the matrix images themselves ship no make, so there `setup` skips every test with `GNU make is not installed here`, and the matrix row counts the 18 skips apart from passes.

| Implementation | Default shell flags | `.POSIX` adds `-e` | `.SHELLFLAGS` honored | Shell per | Skips shell for plain lines | Backslash-newline inside `'...'` |
|---|---|---|---|---|---|---|
| POSIX.1-2024 make | `-e` unless errors ignored (system() plus `-e`) | required | not specified | line ("one at a time"); `.ONESHELL` suggested | allowed, same results required | kept in the executed line, first tab of next line dropped (XCU make, Makefile Syntax) |
| Apple make 3.81 (`/usr/bin/make`) | none (`$(.SHELLFLAGS)` empty) | no, `false; echo reached` still prints `reached` | no, `-u -c` ignored | line | yes; missing command gives `Error 1` | removed, output `ab\|cd\|ef\|` (measured, lab test 12) |
| GNU make 3.81 (upstream release tarball, built on this host) | none (`$(.SHELLFLAGS)` empty) | no, `false; echo reached` still prints `reached` | no | line | yes; missing command gives `Error 127` | kept, output `a\` newline `b\|cd\|ef\|` (measured with the probe, 2026-11) |
| GNU make 4.4.1 (Homebrew `gmake`) | `-c` | yes, `-ec` | yes | line, or recipe with `.ONESHELL` | yes; missing command gives `Error 127` | kept, output `a\` newline `b\|cd\|ef\|` (measured, lab test 12) |
| FreeBSD make 15.1 (bmake) | per mode | not run here | `.SHELL` instead | line in compat mode, target in `-j` mode | yes, in compat mode | not run here |

| Shell as recipe shell | `-ec` under `.POSIX` stops `false; echo reached` | `echo 'a\tb'` builtin prints | `a\` newline `b\|cd\|ef\|` for the backslash-newline probe | Wait status when make dies of `SIGTERM` (shell running the script) |
|---|---|---|---|---|
| POSIX sh | required (XCU 2.15, set -e) | implementation-defined if an operand contains a backslash (XCU echo) | required: kept in single quotes, removed in double quotes and unquoted (XCU 2.2.1 to 2.2.3) | greater than 128, signal identified in an implementation-defined way, and above 255 is permitted (XCU 2.8.2) |
| macOS `/bin/sh` (bash 3.2.57, POSIX mode) | yes (measured) | `a` TAB `b` (measured) | yes (measured) | 143 (measured) |
| macOS `/bin/bash` 3.2.57 | yes (measured) | `a\tb` literal (measured) | yes (measured) | 143 (measured) |
| bash 5.3.15 | yes (measured) | `a\tb` literal (measured) | yes (measured) | 143 (measured) |
| zsh 5.9.2 (native) | yes (measured) | `a` TAB `b` (measured) | yes (measured) | 143 (measured) |
| zsh 5.9.2 (`--emulate sh`) | yes (measured) | `a\tb` literal (measured) | yes (measured) | 143 (measured) |
| dash 0.5.13.5 (Homebrew) | yes (measured) | `a` TAB `b` (measured) | yes (measured) | 143 (measured) |
| ksh93u+ 2012-08-01 (macOS `/bin/ksh`) | yes (measured) | `a\tb` literal (measured) | yes (measured) | 271 (measured) |
| ksh93u+m 1.0.10 | not run here | not run here | not run here | 256 plus the signal number (shell matrix, 2026-10) |
| mksh R59 2025/04/26 (Debian), posh, BusyBox ash 1.37.0 | not run here | not run here | not run here | 128 plus the signal number (shell matrix, 2026-10; plain `sleep` child re-measured, 2026-11) |
| mksh R59 2020/10/31 (Alpine) | not run here | not run here | not run here | 0 for a `sleep` child killed by `SIGTERM` (measured 2026-11, not a make run) |
| yash | not run here | not run here | not run here | 399, which is 384 plus 15 (shell matrix, 2026-10) |
| External `/bin/echo` on macOS | not applicable | `a\tb` literal (measured, `env echo`) | not applicable | not applicable |

## Worked example

The [lab](../labs/18-make-recipe-execution/) is one probe script, `make_probe.sh`, which writes a tiny Makefile per mechanism and prints what happened, and a bats file with 18 tests.
The probe turns four leading spaces into the tab a recipe line needs, and it reports make's own status after every run (verbatim from `make_probe.sh`):

```sh
# mkfile NAME: write stdin to NAME, turning a leading run of four spaces into the tab a recipe line needs.
mkfile() {
  awk '/^    / { sub(/^    /, "\t") } { print }' >"$1"
}

# run_make ARGS...: run make with the recipe shell (if any), merge stderr into stdout, then report make's own status.
run_make() {
  if [ -n "$recipe_shell" ]; then
    "$make" "SHELL=$recipe_shell" "$@" 2>&1
  else
    "$make" "$@" 2>&1
  fi
  printf 'status=%s\n' "$?"
}
```

The first mechanism is state: one process per line (simplified excerpt of the `lines` mode; every indented line starts with a tab in the generated Makefile).

```make
all:
    @cd sub
    @echo "cwd-after-cd-line=$$(basename "$$(pwd)")"
    @x=1
    @echo "x-after-assignment-line=[$$x]"
    @cd sub && echo "joined-line-cwd=$$(basename "$$(pwd)")"
    @echo $$$$ >>pids
    @echo $$$$ >>pids
    @n=$$(sort -u pids | wc -l | tr -d ' '); echo "distinct-shell-pids=$$n"
```

The output the lab asserts (captured with GNU make 4.4.1 and `sh` as the recipe shell; the scratch directory is named `w`):

```text
cwd-after-cd-line=w
x-after-assignment-line=[]
joined-line-cwd=sub
distinct-shell-pids=2
status=0
```

The second mechanism is the fast path, shown by the parent process of a probe program (`parent_comm.sh` prints the name of its parent) and by a missing command:

```make
fast:
    @./parent_comm.sh
slow:
    @./parent_comm.sh; :
fast-missing:
    @nosuchcmd-xyz arg
slow-missing:
    @nosuchcmd-xyz $$$$
```

```text
$ make_probe.sh fastpath "" fast
parent=gmake
status=0

$ make_probe.sh fastpath "" slow
parent=sh
status=0

$ make_probe.sh fastpath "" fast-missing
gmake: nosuchcmd-xyz: No such file or directory
gmake: *** [Makefile:6: fast-missing] Error 127
status=2

$ make_probe.sh fastpath "" slow-missing
/bin/sh: nosuchcmd-xyz: command not found
gmake: *** [Makefile:8: slow-missing] Error 127
status=2
```

The test asserts `parent=*make` for the first and exactly `parent=sh` for the second, and for the missing command that the fast line says "No such file or directory" and never "not found", the slow line the reverse, and that `SHELL=sh` turns the fast line into the shell's message.
The `; :` after the probe in the slow target matters: bash 5.3, the `sh` on this host, execs a lone simple command in `-c` text, so without it the probe replaces the shell and its parent is make again (found while writing the lab: with `SHELL=sh` the fast target printed `parent=gmake`).

The third is the `-e` rule, with the same line run three ways (4.4.1; 3.81 prints `reached` in all three):

```text
$ make_probe.sh errexit sh plain        $ make_probe.sh errexit sh posix
reached                                 gmake: *** [Makefile:3: all] Error 1
status=0                                status=2
shellflags=[-c]                         shellflags=[-ec]
status=0                                status=0
```

The `ignore` variant (`@-false; echo reached` under `.POSIX`) prints `reached` and `status=0`, because the `-` prefix puts that line back on `-c` (make 4.4.1 and later; make 4.3 prints `Error 1 (ignored)` instead of `reached`).

The fourth is the cost of a half-written target and how `SIGTERM` and `.DELETE_ON_ERROR` treat it (bash 5.3 script interpreter, 4.4.1):

```text
$ make_probe.sh deleteonerror "" plain       $ make_probe.sh deleteonerror "" delete
gmake: *** [Makefile:2: out] Error 1         gmake: *** [Makefile:3: out] Error 1
status=2                                     gmake: *** Deleting file 'out'
target-after=present                         status=2
                                             target-after=absent

$ make_probe.sh sigterm "" default           $ make_probe.sh sigterm "" precious
make-wait-status=143                         make-wait-status=143
target-after=absent                          target-after=present
deleting-message-lines=1                     deleting-message-lines=0
recipe-process=gone                          recipe-process=gone
```

The probe redirects its own output around a plain `make &` instead of writing `make >log 2>&1 &`, because yash runs an asynchronous command that carries its own redirection in a child of a forked subshell, so `$!` names the subshell and the `SIGTERM` never reaches make (target left behind, recipe still running; measured in the Alpine image, 2026-12-03).

The last is the size limit: a 100000-byte line runs, and a 3000000-byte line fails before any shell starts.

```text
$ make_probe.sh argmax "" small           $ make_probe.sh argmax "" big
line-ran-100000                           gmake: /bin/sh: Argument list too long
status=0                                  gmake: *** [Makefile:2: all] Error 127
arg_max=1048576                           status=2
                                          arg_max=1048576
```

On Linux the per-string limit (131072 bytes at 4 KiB pages) would also fail a 200000-byte line, which macOS accepts; the lab uses 3000000 bytes so both fail.
Run the lab with `bats labs/18-make-recipe-execution/make_recipe.bats`, or `LAB_MAKE=gmake` and `LAB_SHELL=dash` to choose the make and the shell.
The suite was run once with `LAB_MAKE=gmake` and the default `sh` (bash 5.3.15 here): 15 of 18 tests passed, and the three failures were mistakes in the tests, not in make (wrong line indexes in tests 3 and 4, and in test 9 an assertion that a lone command under `SHELL=sh` would have the shell as parent, which bash 5.3 disproves by exec-ing it).
After correcting those, tests 3, 4, 9, and 10 were rerun and passed.
Tests 10, 12, and 17 were later extended (the make status for a missing command and an oversized line, and a branch that keeps the Apple-only expectations for `/usr/bin/make` alone); the suite was then run once more with `LAB_MAKE=gmake` and all 18 passed.
The Apple and upstream 3.81 branches were checked by running the probe directly with Apple's `make` and a 3.81 built from the release tarball, not by a bats run.

## Pitfalls

> [!warning] State dies at the newline
> Trigger: a recipe has `cd build` on one line and `cmake ..` on the next, or sets a variable in one line and uses it in another.
> Symptom: the second line runs in the wrong directory or sees an empty variable, and with `rm -rf $(DIR)/*` and an unset `DIR` the damage is not in the build tree.
> Fix: join with `&&` in one logical line, use a backslash-newline, or give the recipe `.ONESHELL` (see [[ONESHELL-and-SHELLFLAGS]]); bmake's manual recommends `(cd dir && cmd)` in parentheses so the recipe is correct in both of its modes (FreeBSD make(1), SHELL COMMANDS).
> Evidence: lab test 1; GNU make 4.4.1 manual, "Recipe Execution".

> [!warning] Dollar signs have two owners
> Trigger: `echo $PATH`, `for f in *.c; do echo $f; done`, or `$$$$` in a recipe, written as if the shell saw them directly.
> Symptom: make expands `$P` as the make variable `P` (empty) followed by `ATH`, and `$f` as `f`'s value, so the shell runs `echo ATH` and `echo`.
> Fix: write `$$PATH`, `$$f`, and `$$$$` for a shell pid, and remember that `$(X)` and `${X}` are make's.
> Evidence: lab test 2 (`plain make=from-makefile shell=[]`); GNU make 4.4.1 manual, "Using Variables in Recipes".

> [!warning] The same `echo` runs in two different programs
> Trigger: `@echo 'a\tb'` has no metacharacter and runs as the external `echo`, while `@echo 'a\tb'; true` runs the shell's builtin.
> Symptom: on macOS `/bin/sh`, the first prints `a\tb` and the second prints `a` TAB `b`, on dash the builtin prints a TAB, and under `bash` and `zsh --emulate sh` it prints the backslash form (measured, section Portability); the output changes when the line gains a metacharacter or `SHELL` changes, with no edit to the `echo` itself.
> Fix: use `printf '%s\n' '...'` for data and `printf` with format escapes when you need them, never `echo` with a backslash or `-e`; see [[printf-versus-echo]].
> Evidence: lab test 13 (printf stays literal, echo equals the recipe shell's own echo); POSIX.1-2024 XCU echo (implementation-defined with backslashes).

> [!warning] Only the last command's status counts
> Trigger: `cmd1; cmd2` in one line, or `for f in $(FILES); do check $$f; done`, under the default `-c`.
> Symptom: a failed `cmd1` or failed early iteration is ignored and the target is marked up to date, so the build "passes" with a broken artifact.
> Fix: `.POSIX:` at the top (makes GNU make 3.82 and later pass `-ec`), or `.SHELLFLAGS := -ec` where `.ONESHELL` or GNU make is required, or `&&` and `|| exit 1` inside loops; and remember `-e` has exceptions ([[errexit-Semantics-and-Exceptions]]).
> Evidence: lab tests 5 and 6; GNU make NEWS 3.82 records that adding `-e` broke makefiles written to the original standard text.

> [!warning] `.SHELLFLAGS` silently does nothing on macOS system make
> Trigger: `.SHELLFLAGS := -eu -o pipefail -c` in a Makefile built with Apple's `/usr/bin/make`.
> Symptom: GNU make 3.81 has no such variable, so it is just an ordinary make variable: a recipe using an unset shell variable prints an empty string instead of failing (measured, lab test 7) and `pipefail` never takes effect.
> Fix: require a newer make (`brew install make`, then `gmake`), check `$(MAKE_VERSION)` or `$(.FEATURES)`, or write the check into the recipe with `set -eu` as its first command.
> Evidence: lab test 7; GNU make NEWS 3.82 introduces `.SHELLFLAGS`.

> [!warning] A failed recipe leaves a "fresh" half-written target
> Trigger: `out.txt: in.txt` with the recipe `generate in.txt > out.txt` where `generate` fails after writing some output.
> Symptom: the next `make` says the target is up to date because `out.txt` is newer than `in.txt`, and downstream steps consume a truncated file.
> Fix: add `.DELETE_ON_ERROR:`, which GNU make documents as "almost always what you want", and for targets other tools read concurrently write to a temporary name and `mv` it into place ([[Atomic-Writes]]).
> Evidence: lab tests 14 and 16; GNU make 4.4.1 manual, "Errors in Recipes" and "Interrupting or Killing make".

> [!warning] `make -n` is not a dry run
> Trigger: running `make -n deploy` to see what a Makefile would do, where `deploy` calls `$(MAKE) -C sub` or an included Makefile is regenerated by a rule.
> Symptom: the `$(MAKE)` line, every `+` line, and the commands that remake included makefiles run for real, and POSIX permits this (POSIX.1-2024 XCU make, `-n`).
> Fix: keep side effects out of lines that contain `$(MAKE)`, and give previews their own target; hiding `$(MAKE)` in another variable is not a fix because the detection is textual and the line then does not run under `-n` at all, which is a different surprise (measured with Apple's 3.81 and 4.4.1, 2026-11).
> Evidence: lab test 4; GNU make 4.4.1 manual, "Instead of Executing Recipes"; `chop_commands`.

> [!warning] Backslash-newline in a quoted recipe argument differs between makes
> Trigger: a long single-quoted string split with a backslash-newline, as in `perl -e 'print "a" \` and a continuation line.
> Symptom: GNU make 4.4.1 and POSIX keep the backslash and the newline inside single quotes, so the program sees them, while Apple's `/usr/bin/make` drops both and joins the lines.
> The change is old: the upstream 3.81 tarball's ChangeLog (2005-06-25, Savannah bug #1332) records "keep the backslash-newline in the command script" in both the fast path and the slow path, and its NEWS warns that, "in order to comply with POSIX", the way make "processes backslash-newline sequences in command strings has changed".
> A 3.81 built from that tarball on this host printed `a\` newline `b` like 4.4.1, so the divergence belongs to Apple's build: its published `job.c` slow path (`construct_command_argv_internal`) contains no `PRESERVE_BSNL` and still skips every backslash-newline and the tab after it (measured, 2026-11).
> Fix: put the string in a make variable (variable definitions use the makefile rule that removes the pair) or in a separate script file.
> Evidence: lab test 12 (and the probe run under Apple's `/usr/bin/make`, upstream 3.81, and 4.4.1, 2026-11); GNU make 3.81 NEWS and ChangeLog; Apple `gnumake` `job.c`; GNU make 4.4.1 `src/job.c` and manual, "Splitting Recipe Lines".

> [!warning] Killing make can leave the recipe's processes behind
> Trigger: `Ctrl-C` or `kill -TERM` of make while a recipe line such as `compile; :` or `a | b` is running under a shell that forks its children.
> Symptom: make exits and deletes the target, but the compiler keeps running, and may finish writing the file after make removed it.
> Fix: end a line with `exec prog` so the shell is replaced, keep one command per line, use shells or scripts that forward signals ([[Cleanup-Traps-and-Re-Raising-Signals]]), and make recipes defensive with temporary files and an atomic `mv`.
> Evidence: lab test 14 (with `exec`) and the ad hoc measurement above (without it); GNU make 4.4.1, `fatal_error_signal` signals direct children only.

> [!warning] A long recipe line is one `execve` argument
> Trigger: `$(CC) -o app $(OBJS)` with tens of thousands of objects, or a long `echo` of generated text.
> Symptom: `make: /bin/sh: Argument list too long`, with `Error 127` in 4.4.1; on Linux the failure starts near 128 KiB per line, long before the total limit, because of `MAX_ARG_STRLEN`.
> Fix: move the list into a file (`@file` response files, `ar` in batches, `xargs` with `-n`), or generate the list file with `printf` and a loop that splits it ([[Program-Startup-argv-envp-and-ARG_MAX]]).
> Evidence: lab test 17; Linux `binfmts.h`; execve(2).

> [!warning] `SHELL = /bin/bash` is a portability decision
> Trigger: a Makefile that sets `SHELL = /bin/bash` for bash-only syntax such as double-bracket tests, arrays, or `pipefail`.
> Symptom: Alpine, FreeBSD, and minimal containers have no `/bin/bash`, so every recipe line fails with `Error 127` or "No such file", and because make never reads `SHELL` from the environment a user cannot override it without `make SHELL=...`.
> Fix: write POSIX `sh` recipes, or detect the shell once (`SHELL := $(shell command -v bash)`) and fail with a message; the POSIX rationale states that "for a portable make, the shell should be chosen by the makefile writer".
> Evidence: lab test 8; POSIX.1-2024 XCU make, RATIONALE.

> [!warning] Parallel recipes cannot rely on standard input
> Trigger: a recipe that reads a prompt (`read answer`, `ssh` without `-n`, `cat` with no file) under `make -j`.
> Symptom: all but one recipe get the read end of a pipe whose write end is closed, so they read end-of-file, and the manual says such a recipe "will usually incur a fatal error (a Broken pipe signal)"; which recipe gets the terminal is unpredictable.
> Fix: give such commands `< /dev/null` or an explicit input, and keep interactive steps out of `-j` builds.
> Evidence: GNU make 4.4.1 manual, "Input During Parallel Execution"; `get_bad_stdin` in `src/posixos.c`.

## Security and robustness

A makefile is a program: anything that can edit it, include it, or set its variables can run code as the user who runs make, so building an untrusted project runs its recipes.
CVE-2024-3094 shows the pattern at supply-chain scale: NVD records that "the liblzma build process extracts a prebuilt object file from a disguised test file existing in the source code", which is then used to modify library code, so a step that executes during the build was the place the attack hid (NVD CVE-2024-3094, read 2026-11).

Make substitutes text before the shell parses it, so any value that reaches a recipe through `$(VAR)` can inject commands.
With `F="a b; touch INJECTED; echo 'q'"` the recipe `echo $(F) > unsafe.out` created the file `INJECTED` under both make 3.81 and 4.4.1, while `printf '%s\n' "$$F"` with `F` exported, and `printf '%s\n' $(call sq,$(F))` with `sq = '$(subst ','\'',$(1))'`, did not (measured with Apple's 3.81 and 4.4.1, 2026-11).
The robust rule is to pass data through the environment and expand it only in double quotes in the shell (`export F` and `"$$F"`), because the environment bypasses make's text substitution and the shell's parser; when text substitution is unavoidable, define a quoting function like `sq` once and use it everywhere.
Filenames are data: a file named `a b` or `$(x)` or `-rf` breaks unquoted `$<`, `$^`, and `$(wildcard ...)` in recipes, and `--` or `./` prefixes guard against option injection ([[Argument-Injection-and-Double-Dash]], [[Hostile-Filenames]]).
`!=` and a `$(shell ...)` inside a `:=` assignment run while the makefile is being read, whether or not their target is ever built (by the definition of immediate expansion; not measured here), and since GNU make 4.4 every exported variable is also exported to `$(shell ...)` commands (GNU make NEWS 4.4).

`make -n` runs `$(MAKE)` and `+` lines, so it is not a safe preview of untrusted makefiles (lab test 4).
`include`, `-include`, and the `MAKEFILES` environment variable pull in more makefile text (GNU make 4.4.1 manual, "The Variable MAKEFILES"), and a rule that remakes an included file runs even under `-n`, because `-q` and `-n` "do not prevent updating of makefiles" (GNU make 4.4.1 manual, "How Makefiles Are Remade").
A recipe that creates its target in place is not crash-safe: write to a temporary file in the same directory and rename it, and use `.DELETE_ON_ERROR`, because make's own cleanup runs only for signals it can catch (GNU make 4.4.1 manual, "Interrupting or Killing make": "make may be killed by an uncatchable signal").
Never let an unset variable shape a destructive recipe: `rm -rf $(BUILD)/` with `BUILD` empty becomes `rm -rf /`, so guard with `test -n "$(BUILD)"` or `${BUILD:?}` and read [[Safe-rm-and-Destructive-Operations]].
A recipe traced with `set -x` prints secrets that were substituted into it, and make echoes the expanded line before the shell runs it unless `@` or `-s` hides it, so keep tokens out of command lines; `@` only hides the echo, and the command line stays visible in the process table ([[Secrets-in-argv-env-and-History]]).

## The principal's view

The question is where the line between "build graph" and "program" sits.
make is excellent at deciding what is out of date and poor at running programs, so the stable design is to keep recipes to one command each, move anything with a loop, a branch, or error handling into a script that has its own tests and `set -eu`, and let make call `./scripts/step.sh $@ $<`.
The trade-off is one more file per non-trivial step and a process per call, against recipes that behave the same under dash, bash, BusyBox, and macOS's system make, and that can be linted with ShellCheck.
Cost matters less than people assume: a shell line costs about five milliseconds here against about one for a direct command, so a build with 10000 recipe lines pays about 40 seconds extra, which is the argument for putting a many-line recipe in one script (measured, section Numbers).
Choose `.POSIX:` plus plain `sh` for a project that must build anywhere make exists; choose GNU make 4.x with `.ONESHELL` and `.SHELLFLAGS` for a project whose toolchain you control, and then require it explicitly (`ifeq` on `$(MAKE_VERSION)`) so macOS users get an error and not a silently different build.
Choose a generated build (Ninja) or a hermetic one (Nix) when the graph is large, generated, or must be reproducible, because those designs move the choice of shell out of hand-written recipes and into a generator or a builder (see [[Make-and-Ninja-Mechanics]] and [[Nix-Builders-and-stdenv-Phases]] for how each runs its commands).
Choose a script, not make, when the logic is imperative, such as installers and bootstrap steps ([[Installer-Script-Design]]), and use `configure` only when you need feature detection ([[Autoconf-and-configure]]).
Treat the Makefile, not the shell, as the contract: test it under `make -n`, under `make -j`, under the oldest make you support, and under the `SHELL` you ship, because every one of those changes the execution described above.

## Interview questions

> [!question] L5: Why does a `make` on the line after `cd src` not run inside `src`, and how do you fix it?
>
> > [!success]- Answer
> > Make starts a new process for each recipe line, so the `cd` happens in a shell that exits at the end of that line.
> > The next line starts in make's own working directory.
> > Join the commands in one line with `&&` (`cd src && $(MAKE)`), or use `$(MAKE) -C src`, which changes the directory inside the sub-make.
> > GNU make's `.ONESHELL` also works but ties the project to GNU make 3.82 or later.
> >
> > Follow-up: What does `cd src; $(MAKE)` do differently from `cd src && $(MAKE)` when `src` is missing?

> [!question] L5: What is the difference between `$X` and `$$X` in a recipe, and what does `$$$$` print?
>
> > [!success]- Answer
> > Make expands single-dollar references before the shell runs, so `$X` becomes the make variable `X` (a single-letter name) and `$$X` becomes the shell's `$X`.
> > `$$$$` reaches the shell as `$$`, which is the shell's process id.
> > Each recipe line has its own shell, so `$$$$` prints a different number on each line.
> >
> > Follow-up: Why does `$(X)` set in the Makefile not appear as `$X` in the shell unless it is exported?

> [!question] L5: Predict the output, and say what changes if the environment contains `X=fromenv`.
> ```make
> X = outer
> all:
> 	@X=inner; echo "1 $(X) $$X"
> 	@echo "2 $(X) [$$X]"
> ```
>
> > [!success]- Answer
> > With no `X` in the environment the output is `1 outer inner` and `2 outer []`.
> > Make replaces `$(X)` with `outer` before either shell starts, and line 1's `X=inner` dies with its shell, so line 2's shell has no `X`.
> > With `X=fromenv` in the environment, line 2 prints `2 outer [outer]`, because a variable that came from the environment stays exported and carries the makefile's value (measured with Apple's 3.81 and 4.4.1).
> > With `make -e`, the environment overrides the makefile and the output is `1 fromenv inner` and `2 fromenv [fromenv]`.
> >
> > Follow-up: Why does POSIX call `-e` "strongly discouraged"?

> [!question] L6: Why does this recipe print OK and exit 0 although one `gcc` call in the loop failed, and how do you fix it in two ways?
> ```make
> objs:
> 	for f in $(SRCS); do gcc -c $$f; done
> 	@echo OK
> ```
>
> > [!success]- Answer
> > The line is a shell `for` loop run with `-c`, so the exit status of the line is the status of the last `gcc`, and failures in earlier iterations are lost.
> > Fix 1: `for f in $(SRCS); do gcc -c $$f || exit 1; done`, which works with every make and every shell.
> > Fix 2: put `.POSIX:` at the top, which makes GNU make 3.82 and later run the line with `-ec` so the first failing `gcc` stops the shell; this has no effect on Apple's 3.81 (measured).
> > A better fix is to give each source its own rule and let make report which one failed.
> >
> > Follow-up: Why does `-e` not catch a failure in `gcc -c $$f | tee log`?

> [!question] L6: Why do `@echo 'a\tb'` and `@echo 'a\tb'; true` print different bytes under the default `/bin/sh`, and why does `SHELL = /bin/bash` make them agree?
>
> > [!success]- Answer
> > The first line has no shell metacharacter and `SHELL` is the default `/bin/sh`, so make runs the external `echo` itself, which prints `a\tb` unchanged (measured on macOS, `env echo`).
> > The second line contains `;`, so it goes to `/bin/sh -c` and the shell's builtin `echo` handles it, which prints a TAB under macOS `/bin/sh` (bash 3.2 in POSIX mode) and under dash (measured).
> > POSIX leaves `echo` with a backslash operand implementation-defined, so no behavior is guaranteed (POSIX.1-2024 XCU echo).
> > With `SHELL = /bin/bash` the value is not the compiled-in default, so make skips the fast path and both lines run bash's builtin, which prints the literal backslash form (measured).
> > Use `printf '%s\n' 'a\tb'` for literal text, which every shell and make passes through unchanged (lab test 13).
> >
> > Follow-up: How would you prove which program ran the `echo`?

> [!question] L6: Debug this: why does `make` report the target up to date after a failed run left a truncated file, and how do you stop it?
> ```make
> out.txt: in.txt
> 	./generate in.txt > out.txt
> ```
>
> > [!success]- Answer
> > The shell opens and truncates `out.txt` before `generate` runs, and make only checks the exit status.
> > When `generate` fails, GNU make deletes the target only if it died from a signal, so `out.txt` stays, now newer than `in.txt`, and the next `make` sees nothing to do.
> > Add `.DELETE_ON_ERROR:`, which deletes a changed target when the recipe fails.
> > For targets other programs read, write `out.txt.tmp` and `mv out.txt.tmp out.txt` as the last command, which is atomic within a file system.
> >
> > Follow-up: Which targets does `.PRECIOUS` protect, and why would you list a target in it?

> [!question] L7+: How do you diagnose a Makefile that sets `.SHELLFLAGS` and works on Linux CI but fails on a developer's Mac with an obscure shell error?
>
> > [!success]- Answer
> > First check `make --version`: Apple ships GNU make 3.81, which has no `.SHELLFLAGS`, `.ONESHELL`, or `.POSIX` `-e`, so the Makefile's assumptions silently vanish.
> > Then check which shell runs the recipe (`make SHELL=... -p` or a recipe that prints `$$0`), because macOS `/bin/sh` is bash 3.2 in POSIX mode while Debian's is dash, and `echo` escapes, `$(( ))` edge cases, and `local` differ.
> > Check whether a failing line is on the fast path: Apple's 3.81 gives `Error 1` for a missing command that 4.4.1 and upstream 3.81 report as `Error 127`.
> > Then fix the root cause by requiring the make version (check `MAKE_VERSION`) or by writing recipes that mean the same under both makes.
> >
> > Follow-up: How does the `.FEATURES` variable help you test for `oneshell` portably?

> [!question] L7+: Explain what GNU make does, in order, when you press Ctrl-C during `gcc -o app main.o` and why the half-written `app` still sometimes survives.
>
> > [!success]- Answer
> > The terminal sends `SIGINT` to the foreground process group, so make, the recipe shell, and `gcc` all receive it.
> > make's handler (`fatal_error_signal`) marks that it is dying, calls `delete_child_targets` for each running job, which unlinks a target that is not `.PRECIOUS` and not phony and whose mtime changed, reaps the children, and re-raises `SIGINT` on itself.
> > `app` can survive if the signal went to make alone (for example `kill -INT make_pid`) and a child that keeps running rewrites the file afterwards, if `app` is `.PRECIOUS`, if its mtime did not change, or if make was killed with `SIGKILL`, which cannot be caught.
> > Only direct children get `SIGTERM`, so a shell that forked `gcc` can leave `gcc` orphaned (measured with dash).
> >
> > Follow-up: What exit status does a calling shell report for a make killed by `SIGTERM`, and which shells differ?

> [!question] L7+: Why does a link line that works for 5000 objects fail with `Argument list too long` for 50000 only on Linux builders, and what is the design fix?
>
> > [!success]- Answer
> > The recipe line is a single `argv` string for `sh -c`, and the kernel limits each argument to `MAX_ARG_STRLEN`, 32 pages (131072 bytes at 4 KiB), plus a total of one quarter of the stack limit.
> > macOS reports `ARG_MAX` of 1 MiB and accepted a 900000-byte single argument here (measured), so a line that fits there can still fail on Linux below that total.
> > The design fix is to stop passing the list on the command line: write the object list to a file with a loop of `printf`, pass `@list.txt` to a compiler driver that supports response files, or use `ar` in batches and link a thin archive.
> > Also split the recipe so make, not the shell, owns the per-file work.
> >
> > Follow-up: Why does the failure show `Error 127` in GNU make 4.4.1 and `Error 1` in Apple's 3.81?

> [!question] L7+: What are the benefits and risks of making every recipe `.ONESHELL` with `set -euo pipefail`, and what do you recommend?
>
> > [!success]- Answer
> > Benefits: state and `cd` persist across lines, one shell starts per recipe instead of per line (about five milliseconds each in the measurement above), and errors stop at the first failure.
> > Risks: it needs GNU make 3.82 or later, so Apple's 3.81 ignores it and the Makefile behaves differently; the prefixes `@`, `-`, and `+` inside the recipe stop working per line (GNU make strips interior ones only for Bourne-compatible shells); `pipefail` is not POSIX, so the shell must be bash or another shell with it; and a failure in an early line aborts a recipe that previously tolerated it.
> > Recommend moving the logic into a tested script and leaving recipes one command long, adding `.ONESHELL` only behind an explicit make-version check ([[ONESHELL-and-SHELLFLAGS]]).
> >
> > Follow-up: How would you test the Makefile under both GNU make 3.81 and 4.x in CI?

## Related

Prerequisites: [[Processes-fork-exec-and-wait]], [[Simple-Commands-and-Assignment-Prefixes]], [[errexit-Semantics-and-Exceptions]]

Next: [[ONESHELL-and-SHELLFLAGS]]

See also: [[Make-and-Ninja-Mechanics]], [[Autoconf-and-configure]], [[Portable-sh-for-configure]], [[Nix-Builders-and-stdenv-Phases]], [[Installer-Script-Design]], [[Program-Startup-argv-envp-and-ARG_MAX]], [[Environment-Variables-and-Inheritance]], [[printf-versus-echo]], [[Cleanup-Traps-and-Re-Raising-Signals]], [[Posix-Spawn-and-Vfork]], [[Exit-Status-and-Wait-Status]], [[Signals-Dispositions-Masks-and-Delivery]], [[Atomic-Writes]]

## Further reading

- POSIX.1-2024 `make` utility: https://pubs.opengroup.org/onlinepubs/9799919799/utilities/make.html - the Makefile Execution, Macros, and ASYNCHRONOUS EVENTS text this note quotes, and the RATIONALE for direct execution and `.ONESHELL`.
- POSIX.1-2024 `system()`: https://pubs.opengroup.org/onlinepubs/9799919799/functions/system.html - the `sh -c --` contract make's execution lines are defined against.
- POSIX.1-2024 Shell Command Language: https://pubs.opengroup.org/onlinepubs/9799919799/utilities/V3_chap02.html - quoting (2.2), exit status (2.8), `set -e` (2.15).
- GNU make 4.4.1 source: https://ftpmirror.gnu.org/make/make-4.4.1.tar.gz - `src/job.c`, `src/commands.c`, `src/variable.c`, `src/main.c`, `src/read.c`, `NEWS`, and `doc/make.texi` are the definitive description of GNU make's behavior.
- FreeBSD `make(1)` manual: https://man.freebsd.org/cgi/man.cgi?query=make&sektion=1&format=ascii - compat versus jobs mode and the metacharacter rule for the other major make.
- bmake `job.c`: https://raw.githubusercontent.com/freebsd/freebsd-src/main/contrib/bmake/job.c - the `struct Shell` templates behind bmake's single-shell jobs mode.
- Linux `binfmts.h`: https://raw.githubusercontent.com/torvalds/linux/master/include/uapi/linux/binfmts.h - `MAX_ARG_STRLEN`, the per-argument limit that caps a recipe line.
- execve(2): https://man7.org/linux/man-pages/man2/execve.2.html - the `E2BIG` rules and total argument limit.
- NVD CVE-2024-3094: https://services.nvd.nist.gov/rest/json/cves/2.0?cveId=CVE-2024-3094 - the xz backdoor record, the build-process-as-attack-surface example.
