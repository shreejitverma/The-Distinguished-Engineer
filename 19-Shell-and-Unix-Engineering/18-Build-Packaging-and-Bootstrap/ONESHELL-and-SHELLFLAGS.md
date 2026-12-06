---
type: concept
track: [sde, distinguished]
level:
status: solid
last_reviewed:
sources:
  - "https://pubs.opengroup.org/onlinepubs/9799919799/utilities/make.html"
  - "https://pubs.opengroup.org/onlinepubs/9799919799/utilities/sh.html"
  - "https://pubs.opengroup.org/onlinepubs/9799919799/utilities/V3_chap02.html"
  - "https://raw.githubusercontent.com/mirror/make/4.4.1/src/job.c"
  - "https://raw.githubusercontent.com/mirror/make/4.4.1/src/commands.c"
  - "https://raw.githubusercontent.com/mirror/make/4.4.1/src/read.c"
  - "https://raw.githubusercontent.com/mirror/make/4.4.1/src/main.c"
  - "https://raw.githubusercontent.com/mirror/make/master/src/job.c"
  - "https://raw.githubusercontent.com/mirror/make/master/src/read.c"
  - "https://raw.githubusercontent.com/mirror/make/master/doc/make.texi"
  - "https://raw.githubusercontent.com/mirror/make/master/NEWS"
  - "https://man.netbsd.org/make.1"
  - "https://man.freebsd.org/cgi/man.cgi?query=make&sektion=1&format=html"
  - "https://raw.githubusercontent.com/torvalds/linux/master/include/uapi/linux/binfmts.h"
  - "https://git.kernel.org/pub/scm/utils/dash/dash.git/plain/src/eval.c"
  - "https://raw.githubusercontent.com/mirror/make/master/configure.ac"
---

# .ONESHELL and .SHELLFLAGS

> [!summary] Claim
> `.ONESHELL` makes GNU make pass a whole recipe, newlines included, to one `SHELL` process as a single `-c` argument, and `.SHELLFLAGS` sets the words before that argument, so together they decide whether a recipe is a series of independent processes or one script with one exit status.

Part of [Build, Packaging, and Bootstrap](README.md) in [Shell and Unix Engineering](../README.md).

## TL;DR

- Mechanism: without `.ONESHELL` GNU make runs `SHELL .SHELLFLAGS LINE` once per recipe line; with it, make runs `SHELL .SHELLFLAGS RECIPE` once, where `RECIPE` is every line joined by newlines and `.SHELLFLAGS` defaults to `-c` (`-ec` under `.POSIX`).
- Rule: a `.ONESHELL` recipe has the status of its last command, so write `.SHELLFLAGS = -ec` (or `set -e`) and `-o pipefail` yourself, and keep `-c` as the last flag word.
- Trap: only the first line's `@`, `-` and `+` count, `$(MAKE)` on any line makes `make -n` run the whole recipe, and `SHELL` with arguments (`bash -e`) fails with ENOENT.
- Portability: `.ONESHELL` and `.SHELLFLAGS` arrived in GNU make 3.82 (2010) and are ignored by Apple's make 3.81 and absent from the NetBSD and FreeBSD make(1) pages, and POSIX.1-2024 only suggests `.ONESHELL` as an extension.
- When not to use it: for any recipe that is really a program, put the program in a script file with a shebang so ShellCheck and tests can see it, and keep `.ONESHELL` out of makefile fragments that other projects include.

## Mental model

```mermaid
flowchart TD
  A["recipe text<br/>first tab removed by the reader"] --> B{"one_shell set?"}
  B -- "no" --> C["one entry per line<br/>flags read per line"]
  C --> D["fast path: exec directly<br/>or SHELL FLAGS LINE"]
  B -- "yes" --> E["one entry for the whole recipe<br/>flags read from line 1 only"]
  E --> F{"basename of SHELL is<br/>sh bash dash ksh rksh zsh ash?"}
  F -- "yes" --> G["strip blanks and @ - + from<br/>the start of lines 2..n"]
  F -- "no" --> H["lines 2..n kept as written"]
  G --> I["argv = SHELL, words of .SHELLFLAGS, whole recipe"]
  H --> I
  D --> J["execve"]
  I --> J
  J --> K["one exit status per execve<br/>decides whether make stops"]
```

The reader (`read.c`) strips the first tab of every recipe line and `chop_commands` then turns the recipe into a list of command lines: one per physical line normally, exactly one entry under `.ONESHELL`.
For each entry make reads the leading `@`, `-` and `+` into flags, so under `.ONESHELL` only the first line of the recipe can set them.
Without `.ONESHELL` the line may take the fast path (executed directly, no shell) or the slow path (`SHELL .SHELLFLAGS LINE`); with it the line always goes to the shell because a newline forces the slow path, and make additionally removes interior prefix characters when the basename of `SHELL` names a POSIX-style shell.
Both branches end in one `execve`, and the exit status of that process is the only thing make learns about the recipe.

## How it works

### What the standard says

POSIX.1-2024 describes execution as one line at a time: "Makefile command lines shall be processed one at a time" and each execution line "shall then be executed by a shell as if it were passed as the argument to the system() interface, except that if errors are not being ignored then the shell -e option shall also be in effect" (POSIX.1-2024 XCU make, "Makefile Execution").
That is the System V model: one `sh -ec LINE` per line, and `-e` off for lines made ignorable with `-`, `-i` or `.IGNORE`.
The `SHELL` macro "shall be provided by make and set to the pathname of the shell command language interpreter", the `SHELL` environment variable "shall not affect the value of the SHELL macro", and "other effects of defining SHELL in the makefile or on the command line are implementation-defined" (POSIX.1-2024 XCU make, "Macros").
The rationale records the history: some makes group all lines of a target into one shell (BSD "and others"), the single-shell method has "advantages in performance and the lack of a requirement for many continued lines", "converting to this newer method has caused portability problems with many historical makefiles", and so the standard keeps the System V behavior and "suggested that the special target .ONESHELL be used as an implementation extension" (POSIX.1-2024 XCU make, RATIONALE).
`.SHELLFLAGS` does not appear in the standard at all; the rationale records that "the historical MAKESHELL feature, and related features provided by other make implementations, were omitted", and that a mechanism for specifying an alternate shell was not standardized because "existing implementations do not agree on such a mechanism" (POSIX.1-2024 XCU make, RATIONALE).
The default errexit setting is the one place GNU make diverges from the standard on purpose: POSIX 2008 required `-e`, GNU make kept plain `-c` for compatibility, and only a makefile that names `.POSIX` gets `-ec` (GNU make NEWS, version 3.82).

### Where make decides: read time

`.ONESHELL` and `.POSIX` are recognized while the makefiles are read, by `check_specials` (make-4.4.1 `src/read.c`, `check_specials`): a target named `.POSIX` sets `posix_pedantic`, defines `.SHELLFLAGS` as `-ec` with origin default, and also sets default `CC=c99`, `CFLAGS=-O1`, `FC=fort77`, `FFLAGS=-O1`, `SCCSGETFLAGS=-s` and `ARFLAGS=-rv`; a target named `.ONESHELL` sets the global `one_shell` (make-4.4.1 `src/main.c` declares `posix_pedantic` and `one_shell` as plain ints).
Three consequences follow from "recognized as a target name":

- The switch is global to the make run, not to the target or the file: the manual says that if `.ONESHELL` "appears anywhere in the makefile then all recipe lines for each target will be provided to a single invocation of the shell" (make manual, "Using One Shell"), and the check does not look at prerequisites, so `.ONESHELL: other` is as global as `.ONESHELL:`.
- It is order-independent: recipes run after every makefile is read, so a mention at the bottom of an included file changes recipes defined above it, and `make --eval='.ONESHELL:'` turns it on for a makefile that never mentions it.
- There is no way to turn it off again for one target, but `.SHELLFLAGS` and `SHELL` are ordinary variables and can be target-specific.

The lab proves the global scope (`.ONESHELL: other`, `--eval`) and the target-specific flags.

### From recipe text to one execve

The path in make-4.4.1 is `new_job` -> `chop_commands` -> `start_job_command` -> `construct_command_argv` -> `construct_command_argv_internal`.

1. `new_job` (`src/job.c`) calls `chop_commands` and then expands every line of the recipe before the first one runs, so a `$(shell ...)` or `$(info ...)` on line 9 has run before line 1 starts, with or without `.ONESHELL`.
2. `chop_commands` (`src/commands.c`) has the whole `.ONESHELL` branch: when `one_shell` is set it makes `nlines = 1`, copies the recipe text into `lines[0]`, and strips the trailing newline; otherwise it splits at each newline that is not preceded by an odd number of backslashes, and fails with "Recipe has too many lines (limit %hu)" when the count reaches `USHRT_MAX`, which is 65535 on the platforms make supports.
   The per-entry flags come from the leading run of `-`, `@`, `+` and blanks of each entry, and if no `+` was seen, a literal `$(MAKE)` or `${MAKE}` anywhere in the entry sets `COMMANDS_RECURSE`, which under `.ONESHELL` means anywhere in the recipe.
3. `start_job_command` skips leading blanks and prefix characters (setting silent, recursive, and noerror), then removes one more recipe-prefix character after every newline in the text ("POSIX requires that a recipe prefix after a backslash-newline should be ignored"), then asks `construct_command_argv` for an argv.
   Next comes the null-command optimization: if `argv[0]` is a Bourne-style name, `argv[1]` is `-c` or `-ec`, and `argv[2]` is exactly `:`, no process is created at all.
   Finally, under `-n` the command is only printed unless its flags carry `COMMANDS_RECURSE`; `-q` and `-t` are handled the same way.
4. `construct_command_argv` (`src/job.c`) expands `SHELL` and chooses the flags: if `.SHELLFLAGS` is undefined the flags are empty; if `.POSIX` is on and the variable still has its default origin the flags are `-c` for a line whose flags contain noerror (the `-` prefix) and `-ec` otherwise; any other value is expanded in the context of the target and used verbatim (make-4.4.1 `construct_command_argv`; the development tree at 4.4.90 also consults `-i`, 4.4.1 does not).
Releases before 4.4.1 have no such exception: make 4.3 and 4.4 expand `$(.SHELLFLAGS)`, which `.POSIX` set to `-ec`, for every line, so a recipe whose first line starts with `-` still stops at the first failure, and make prints `Error 1 (ignored)` (make-4.3 `src/job.c`; measured on Ubuntu 24.04's make 4.3 in the CI-host replica, 2026-12; lab tests 11 and 13 assert both sides).
5. `construct_command_argv_internal` has the fast path and the slow path.
   The fast path is allowed only if `SHELL` equals the built-in default (`/bin/sh`), `IFS` contains nothing but blank, tab and newline, and the flags are exactly `-c` or `-ec`; it then tokenizes the line itself and `goto slow` as soon as it sees one of the 20 characters in `sh_chars` (`#;"*?[]&|<>(){}$` followed by the backquote, `^`, `~`, `!`), a newline when `one_shell` is set, a first word in the 37-entry `sh_cmds` list (`:`, `cd`, `exit`, `set`, `export`, `read`, `trap`, `wait`, `while` and so on), or a leading `NAME=value`.
   This is the performance path POSIX mentions ("as a performance enhancement, they select lines without shell metacharacters for direct execution by execve()").
   Changing `SHELL` or `.SHELLFLAGS` to anything else therefore turns the fast path off for every line.
6. The slow path, non-`.ONESHELL` case, builds a new line of the form `SHELL .SHELLFLAGS LINE` with every character special to the shell escaped and recurses to tokenize it; the code comment says "SHELL may be a multi-word command", which is why `SHELL = bash -e` works without `.ONESHELL`.
7. The slow path, `.ONESHELL` case, does something different.
   First, if `is_bourne_compatible_shell(shell)` is true, it copies the recipe while skipping, at the start of every line after the first, all blanks and every `@`, `-` and `+`; the copy keeps an escaped newline (an odd number of backslashes) inside the same logical line.
   Second, it allocates an argv whose element 0 is the entire `SHELL` string (not split into words), then the words of `.SHELLFLAGS` (parsed by `construct_command_argv_internal` itself, so quotes work), then the recipe as the last element.
   `is_bourne_compatible_shell` compares the text after the last `/` of `SHELL` with exactly `sh`, `bash`, `dash`, `ksh`, `rksh`, `zsh` and `ash`; `mksh`, `yash`, `posh` and `busybox` are not on the list, and neither is `bash -o pipefail`.

There are therefore three separate removals of leading characters on lines 2..n of a `.ONESHELL` recipe, and they are easy to confuse:

| Stage | Where | What it removes | When |
|-------|-------|-----------------|------|
| 1 | reader, `eval` in `read.c` | the first recipe-prefix character (a tab) of each source line | always |
| 2 | `start_job_command` | one more recipe-prefix character after each newline | always |
| 3 | `construct_command_argv_internal` | every blank and every `@`, `-`, `+` at the start of each line | only when `SHELL` has a POSIX-shell basename |

The lab asserts stage 3 by showing that a here-document body loses its indentation for `SHELL = .../bin/sh` and keeps its spaces (but still loses one tab) for a symlink named `notashell`.

### What `.SHELLFLAGS` is

`.SHELLFLAGS` is a make variable defined in `main.c` with the value `-c` and origin default; the manual says its default "is `-c` normally, or `-ec` in POSIX-conforming mode" (make manual, "Choosing the Shell"; GNU make NEWS 3.82: "New special variable: .SHELLFLAGS allows you to change the options passed to the shell when it invokes recipes").
Make does not know what the words mean.
It splits them, puts them between `SHELL` and the recipe, and the shell parses them as ordinary options, which has four practical consequences:

- The recipe must be the operand of `-c`.
  `.SHELLFLAGS = -e` makes the shell read the recipe text as the name of a script file (the manual's Perl example does exactly that on purpose, because `perl -e CODE` takes its program as the next argument).
  ksh93 is the exception: both 93u+ 2012 and 93u+m 1.0.10 run an operand that has no slash and names no file as a command string, so the recipe runs and make sees success (measured on macOS `/bin/ksh` and in the Debian matrix image, 2026-12-03).
- Combined options work (`-ec`, `-xec`) and so do option-arguments (`-o pipefail -ec`), because the shell sees the same argv it would from a terminal.
  The lab prints the argv to prove it: `4 args: <-o> <pipefail> <-ec> <recipe>`.
- The value is expanded when the recipe starts, in the variable context of the target, so `all: .SHELLFLAGS = -ec` affects only that target.
- Any non-default value disables the fast path (see step 5), and `SHELL` need not be a shell at all.

### The shell side: what the recipe's exit status means

With one process the status of the recipe is the status of that process, and that is the status of the last command executed unless the shell exits earlier.
`set -e` (the `-e` in `-ec`) is defined in POSIX.1-2024 XCU 2.15 (`set`): the shell "immediately shall exit" when any command fails, with exceptions that matter here: the failure of an individual command in a multi-command pipeline, "the compound list following the while, until, if, or elif reserved word, a pipeline beginning with the ! reserved word, or any command of an AND-OR list other than the last" (POSIX.1-2024 XCU 2.15, `set -e`).
The same section gives `set -e; (false; echo one) | cat; echo two`, which prints `two`; and because `-e` is ignored for the whole execution of a non-final AND-OR command, it is also off inside a function called as `f && next` (a consequence of that rule, not a separate sentence in the standard).
`-o pipefail` is in POSIX.1-2024 (XCU 2.15 `set -o pipefail`, XCU 2.9.2 Pipelines); in the standard's words it "determines which command in the pipeline the exit status is derived from", and without it `-e` cannot see a failing producer.
One shell gets this wrong: macOS `/bin/ksh` (ksh93u+ 2012-08-01) accepts `-o pipefail` and gives `false | true` status 1, but `-e` does not exit on it, so `ksh -o pipefail -ec 'false | true; echo reached'` prints `reached` and exits 0 (measured here, as of 2026-11); ksh93u+m 1.0.10 stops as expected (measured in the shell matrix image).
See [[errexit-Semantics-and-Exceptions]] and [[Pipelines-and-And-Or-Lists]] for the full rules; the point for this note is that `.SHELLFLAGS = -ec` does not mean "stop at the first failure", it means "apply POSIX errexit to one script".

The `-` prefix keeps its meaning but at a coarser grain: under `.ONESHELL` it can only appear on the first line, and then it means that make ignores the status of the whole recipe, not that the shell skips one failing command.
With `.SHELLFLAGS = -ec` the shell still exits at the first failing command; make merely prints "Error 1 (ignored)" and carries on.
Under `.POSIX` with no explicit `.SHELLFLAGS`, a recipe whose first line starts with `-` is run with `-c`, so the shell does not stop at all.
Both cases are in the lab (`failmid-dash.mk`).

### Parsing differences that become visible

A multi-line `-c` string is parsed by the shell, not by make, and shells differ in whether they parse it all before running anything.
dash's `evalstring` loops `parsecmd` and `evaltree` one command at a time (dash `src/eval.c`, `evalstring`), so lines before a syntax error have already run; the same output was observed here with bash 5.3.15, bash 3.2.57 and ksh93u+ 2012 (`echo first` then an unterminated `if` prints `first` and then the error), while zsh 5.9.2, both native and `--emulate sh`, printed only a parse error and ran nothing.
In the shell matrix images, ksh93u+m 1.0.10, mksh R59c, yash 2.58.1, BusyBox ash 1.37.0 and dash 0.5.12 also ran `echo first` before the error, while posh 0.14.1 and zsh ran nothing (measured by hand, as of 2026-11).
With one shell per line a syntax error on line N stops the build after N-1 successful lines in every shell; with `.ONESHELL` it depends on the shell.

The shell may also replace itself with the last command of a `-c` string.
The matrix measured that `sh -c 'cmd1; cmd2'` execs `cmd2` in place in bash 5.1 and later, zsh, ksh93, yash and BusyBox ash, and forks it in dash, mksh, posh and bash 4.4 and older.
That matters only for process trees and `$$` in the last command, and never for the status.

### Echo and logging

Make prints a recipe before running it.
Without `.ONESHELL` each line is printed just before it runs, so the log interleaves commands and their output; with it the entire recipe is printed first, with interior prefix characters already removed, and then the output follows.
The first line's `@` silences the whole recipe, and an `@` on a later line silences nothing.
When a long recipe fails, the log shows the whole text and a status, but not the line number.
`.SHELLFLAGS = -xec` restores per-command visibility through the shell's own trace (the lab counts the trace line).

### Other makes

- Apple's `/usr/bin/make` is GNU make 3.81.
  `.ONESHELL` is not an error there, it is just a target named `.ONESHELL`: measured here, the `.ONESHELL` makefile from the lab printed `second-line-sees-x=` (separate shells), `$(.SHELLFLAGS)` expanded to nothing, and `.FEATURES` lacked `oneshell`.
  GNU make's own NEWS places both features in 3.82.
- NetBSD make and FreeBSD make (`bmake`) document no `.ONESHELL` and no `.SHELLFLAGS` (neither word appears in either man page; no BSD make was run here).
  Their model is the other way round: "When make is run in jobs mode with -j max_jobs, the entire script for the target is fed to a single instance of the shell", and "in compatibility (non-jobs) mode, each command is run in a separate process", `-B` forces one shell per command, and a `.SHELL` special target describes the shell (`path`, `hasErrCtl`, `check`, `ignore`, `errFlag`, `echoFlag` and others) (NetBSD make(1) and FreeBSD make(1)).
  The man page tells makefile authors that "makefiles should be written so that the mode of make operation does not change their behavior", which is exactly the discipline `.ONESHELL` removes.
- A POSIX makefile (`.POSIX:` on the first line, one shell per line, continuation lines with `; \`) is the only form all of these agree on.

## Numbers and limits

| Quantity | Value | Source |
|----------|-------|--------|
| Lines per recipe without `.ONESHELL` | at most 65535 (`USHRT_MAX`); 65536 fails with "Recipe has too many lines (limit 65535)" from make 4.4; make 4.3 counts in an `unsigned short idx`, so 65536 lines wrap to none and make says the target "is up to date" | make-4.4.1 and make-4.3 `src/commands.c`, `chop_commands`; measured on Ubuntu 24.04's make 4.3; lab test "a recipe may have at most 65535 lines" |
| Stack needed by a long recipe | Debian's GNU make 4.4.1 (arm64) dies of `SIGSEGV` (status 139) from 65462 recipe lines under the default 8 MiB stack and runs 65535 with a 16 MiB one; Alpine's 4.4.1 runs 65535 at 8 MiB | measured in the matrix images with make added, 2026-12-03; the lab raises the soft stack limit to the hard limit before that test |
| Lines per recipe with `.ONESHELL` | no line limit; one 65536-line recipe ran | lab, same test |
| One `.ONESHELL` recipe, Linux | one `execve` argument, at most `MAX_ARG_STRLEN` = 32 pages = 131072 bytes with 4 KiB pages (as of 2026-11) | Linux `include/uapi/linux/binfmts.h`; the lab computes `32 * PAGESIZE` and expects "Argument list too long" above it (this Linux branch was not run in the 2026-11 pass; the macOS branch was) |
| One `.ONESHELL` recipe, macOS | bounded by `ARG_MAX` = 1048576 bytes for argv plus environment; measured here: 600 KiB ran, 1100 KiB failed with E2BIG | `getconf ARG_MAX`; lab test "a .ONESHELL recipe is one execve argument" |
| Shell basenames for stage 3 stripping | 7: `sh`, `bash`, `dash`, `ksh`, `rksh`, `zsh`, `ash` | make-4.4.1 `src/job.c`, `is_bourne_compatible_shell` |
| Fast-path metacharacters | 20 characters in `sh_chars` and 37 names in `sh_cmds` (Unix build) | make-4.4.1 `src/job.c`, `construct_command_argv_internal` |
| Default `.SHELLFLAGS` | `-c`; `-ec` after `.POSIX` | lab test ".POSIX changes the default .SHELLFLAGS" |
| Cost of one shell per line | 2000 `echo x >/dev/null` lines: 6.1, 6.5, 7.2 and 8.4 s in four runs without `.ONESHELL`, 0.034 to 0.042 s with it (Apple M3 Pro, macOS 27.3, GNU make 4.4.1, `/bin/sh` = bash 3.2.57); about 3 to 4 ms per spawned line | measured here by hand, outside the lab, as of 2026-11 |

The last row is a measurement of process-creation cost on one macOS host, where each spawn is dominated by exec and security checks; on Linux the per-line cost is lower and the ratio smaller, and that is not measured here.
The mechanism is the bottleneck named in the brief: `fork` plus `execve` plus shell startup per line, which `.ONESHELL` replaces by one.

## Portability

Make implementations:

| Implementation | `.ONESHELL` | `.SHELLFLAGS` | Evidence |
|----------------|-------------|---------------|----------|
| POSIX.1-2024 make | not specified, suggested as an extension | not specified | XCU make RATIONALE |
| GNU make 3.82 and later (4.4.1 and the 4.4.90 development tree read) | yes, global | yes, default `-c`, `-ec` after `.POSIX` | NEWS 3.82; lab |
| GNU make 3.81 (Apple `/usr/bin/make`) | ignored without error | ignored; `.SHELLFLAGS` expands to nothing | measured here |
| NetBSD and FreeBSD make | not documented; jobs mode is one shell per target script, `-B` is one shell per command | not documented; `.SHELL` target instead | man pages (not run) |

Shells as the recipe interpreter (all rows use the same make-side behavior, which the lab shows is independent of the shell):

| Shell | `-ec` stops at the first failure | `-o pipefail` accepted | Syntax error on a later line | Evidence |
|-------|----------------------------------|------------------------|------------------------------|----------|
| POSIX sh | required (`-e`, `-c`) | yes, POSIX.1-2024 | unspecified | XCU sh, XCU 2.15 |
| bash 5.3.15 and 5.3.20 | yes | yes | earlier lines already ran | measured here; lab (full suite under bash 5.3.15) |
| macOS bash 3.2.57 | yes | yes | earlier lines already ran | measured here with ad hoc probes |
| zsh 5.9.2 native | yes | yes | nothing ran | measured here with ad hoc probes |
| zsh `--emulate sh` | yes | yes | nothing ran | measured here with ad hoc probes |
| dash 0.5.13.5 (Homebrew) and Debian dash 0.5.12-12 | yes | yes | earlier lines already ran | measured here and in the Debian matrix image (Debian's 0.5.12 package has `pipefail`) |
| Alpine dash 0.5.12-r3 | yes | no: `Illegal option -o pipefail`, status 2, nothing runs | earlier lines already ran | measured in the Alpine matrix image |
| ksh93u+ 2012 (macOS `/bin/ksh`) | yes | accepted, but `-e` does not exit when only `pipefail` made the pipeline fail | earlier lines already ran | measured here with ad hoc probes; the lab's pipefail test branches on this shell and asserts status 0 and `reached` |
| ksh93u+m 1.0.10 (Debian) | yes | yes | earlier lines already ran | measured in the Debian matrix image |
| mksh R59c (Debian and Alpine) | yes | yes | earlier lines already ran | measured in both matrix images |
| yash 2.58.1 (Alpine) | yes | yes | earlier lines already ran | measured in the Alpine matrix image |
| posh 0.14.1 (Debian) | yes | no: `pipefail: bad option`, status 1, nothing runs | nothing ran | measured in the Debian matrix image |
| BusyBox ash 1.37.0 (Debian and Alpine) | yes | yes | earlier lines already ran | measured in both matrix images; the lab feature-detects pipefail with `set -o pipefail` |

Utilities used by the lab (`cat`, `touch`, `false`, `getconf`, `awk` for generating text) are POSIX utilities used only with portable options; the lab asserts no GNU, BSD, BusyBox or uutils difference, and `awk` only prints with `printf`.
The platform-specific rows of the numbers table (Linux versus macOS) are selected by `uname -s` because they are kernel facts, not shell facts.

## Worked example

The [lab](../labs/18-oneshell-and-shellflags/) runs GNU make through `bin/sh`, a three-line wrapper that re-executes make's `SHELL FLAGS RECIPE` under the shell being tested, so every recipe below runs in whichever shell the matrix selects.

The first makefile reports the pid, a variable and the directory from each of two recipe lines (`mk/state.mk`):

```make
# Two recipe lines that report which shell ran them, the shell variable they set, and the directory.
# Run with ONE=1 to add .ONESHELL.
SHELL = $(LABDIR)/bin/sh
.SILENT:
ifdef ONE
.ONESHELL:
endif
all:
	x=1; cd /; echo "A pid=$$$$ x=[$$x] cwd=$$(pwd -P)"
	echo "B pid=$$$$ x=[$$x] cwd=$$(pwd -P)"
```

Without `ONE=1` the lab expects two different pids, `x=[]` on line B and the starting directory on line B; with `ONE=1` it expects one pid, `x=[1]` and `cwd=/` on both lines:

```text
A pid=60193 x=[1] cwd=/
B pid=60195 x=[] cwd=/path/to/the/test/directory
A pid=60203 x=[1] cwd=/
B pid=60203 x=[1] cwd=/
```

The pids are example values captured with bash and the second directory is a placeholder for the test's temporary directory; the lab compares the pids to each other, not to numbers.
The second pair of lines is the same makefile with `ONE=1`.

The argument vector is the cleanest proof of the mechanism.
`mk/argv.mk` makes `SHELL` a program that only prints its arguments (`argvshell`):

```make
# SHELL is a program that only prints its argument vector, so the output is exactly what make built.
# Run with ONE=1 for .ONESHELL and FLAGS='...' for .SHELLFLAGS.
SHELL = $(LABDIR)/argvshell
.SILENT:
ifdef ONE
.ONESHELL:
endif
ifdef FLAGS
.SHELLFLAGS = $(FLAGS)
endif
all:
	echo one
	echo two
```

The lab asserts these exact outputs, where the embedded newline is real:

```text
2 args: <-c> <echo one>
2 args: <-c> <echo two>
2 args: <-c> <echo one
echo two>
4 args: <-o> <pipefail> <-ec> <echo one
echo two>
```

The first two lines are the default (two invocations), the next two are `ONE=1` (one invocation, one argument holding both lines), and the last two are `ONE=1 "FLAGS=-o pipefail -ec"`.

The error behavior uses `mk/failmid.mk`:

```make
# A failing command on the first line of a .ONESHELL recipe, followed by a second line.
# Run with POSIX=1 for .POSIX and FLAGS='...' for .SHELLFLAGS.
ifdef POSIX
.POSIX:
endif
SHELL = $(LABDIR)/bin/sh
.ONESHELL:
ifdef FLAGS
.SHELLFLAGS = $(FLAGS)
endif
all:
	@false
	@echo reached
```

Run plain it prints `reached` and make exits 0 (the `false` on line 1 is invisible); with `FLAGS=-ec` or `POSIX=1` make exits 2 with `Error 1` and `reached` is never printed.
The lab runs all of these through `run_lab "$RUN" "$MK/failmid.mk" FLAGS=-ec` and checks `status`, the absence of the line `reached`, and the make diagnostic.

## Pitfalls

> [!warning] The first non-final failure is invisible
> **Trigger:** `.ONESHELL:` with a plain `-c`, and a failing command that is not the last one.
> **Symptom:** make exits 0 and later lines run on top of the failure; the manual says "Under .ONESHELL a failure of any but the final recipe line will not be noticed by make".
> **Fix:** set `.SHELLFLAGS = -ec` (or `.POSIX:`, or put `set -e` first in the recipe), and add `-o pipefail` if the shell has it.
> Lab: "under .ONESHELL a failure before the last line is invisible".

> [!warning] `-e` is not "stop on any failure"
> **Trigger:** relying on `-ec` for `cmd1 && cmd2; cmd3`, a failing `if` condition, a function called in an AND-OR list, or a failing producer in a pipeline.
> **Symptom:** the script runs on after a failure that POSIX lists as an exception to `-e` (XCU 2.15, `set -e`).
> **Fix:** make the intent explicit with `|| exit 1` where it matters and use `-o pipefail` for pipelines; keep long logic out of the recipe (see [[errexit-Semantics-and-Exceptions]]).
> macOS `/bin/ksh` (ksh93u+ 2012) sets the `pipefail` status but does not let `-e` act on it, so test the shell you name in `SHELL`.

> [!warning] Only the first line's prefixes count, and interior ones may reach the shell
> **Trigger:** a `.ONESHELL` recipe with `@`, `-` or `+` on lines after the first, under a `SHELL` whose basename is not one of the seven names, or a recipe that must begin with `@` for a language such as Perl.
> **Symptom:** `@echo second: not found` and status 127 (lab, with a symlink named `notashell`); the manual's own example of a Perl recipe whose first `@` is eaten by make.
> **Fix:** use only the first line for prefixes, give `SHELL` a POSIX-shell basename, and put a comment line first when the language's syntax starts with `@`, `-` or `+`.

> [!warning] `make -n` runs the whole recipe
> **Trigger:** `$(MAKE)` or `${MAKE}` on any line of a `.ONESHELL` recipe, then `make -n`, `-q` or `-t`.
> **Symptom:** the dry run executes every line, including `touch`, `rm` and deploy steps, because `chop_commands` flags the single entry recursive if `strstr` finds `$(MAKE)` anywhere in it (the lab creates a marker file under `-n`).
> **Fix:** put the recursive make in its own target and call it with `+$(MAKE) ...`, and never use `make -n` as a safety review of a `.ONESHELL` makefile.

> [!warning] `SHELL` with arguments
> **Trigger:** `SHELL = /bin/bash -o pipefail` (a common idiom) combined with `.ONESHELL`.
> **Symptom:** `gmake: /bin/bash -o pipefail: No such file or directory`, status 127, because the `.ONESHELL` path uses the whole `SHELL` string as `argv[0]` (lab test "SHELL with an argument").
> **Fix:** `SHELL := /bin/bash` and `.SHELLFLAGS := -eu -o pipefail -c`.

> [!warning] `.SHELLFLAGS` that does not end in `-c`
> **Trigger:** `.SHELLFLAGS = -e`, meant as "add errexit" but written without `-c`.
> **Symptom:** the shell is asked to read a script named after the recipe text, fails, and nothing runs (lab: the file the recipe would have written is absent); under ksh93 the recipe runs anyway, because ksh93 executes an operand that names no file as a command string, so the mistake stays hidden until the makefile meets another shell.
> **Fix:** the last word must be the option that takes the recipe as its operand: `-c` for POSIX shells.

> [!warning] A global switch in a shared fragment
> **Trigger:** a vendored `rules.mk` or an included makefile mentions `.ONESHELL`, or someone passes `--eval=.ONESHELL:`.
> **Symptom:** every recipe in the whole make run, including ones written for one shell per line, now runs as one script (lab: `--eval` and `.ONESHELL: other` both switch it on).
> **Fix:** treat `.ONESHELL` as a property of the top-level makefile, document it, and add `ifeq ($(filter oneshell,$(.FEATURES)),) ... $(error ...)` so an old make fails loudly instead of ignoring it (measured: Apple make 3.81 prints the error, GNU make 4.4.1 does not).

> [!warning] Indentation vanishes inside here-documents and multi-line strings
> **Trigger:** `.ONESHELL` with a here-document or quoted multi-line string whose lines are indented.
> **Symptom:** with a POSIX-named `SHELL` make strips every leading blank of lines 2..n (stage 3), so a YAML, Python or Makefile body written to a file loses its indentation; with another `SHELL` name only one tab is lost.
> **Fix:** write such text with `$(file >name,...)` (GNU make 4.0 and later), with `printf`, or with a `define` plus `export`, and keep real scripts in files.

> [!warning] Recipes that exceed one `execve` argument
> **Trigger:** a generated recipe of more than about 128 KiB on Linux (32 pages), or more than ARG_MAX on macOS.
> **Symptom:** `Argument list too long`, make status 2 (lab test).
> **Fix:** write the script to a file with `$(file >script.sh,...)` and run `sh script.sh`; without `.ONESHELL` the opposite limit applies, 65535 lines.

> [!warning] `.POSIX` as a shortcut for `-e`
> **Trigger:** adding `.POSIX:` only to get `-ec`.
> **Symptom:** default values change as well (`CC=c99`, `CFLAGS=-O1`, `FC=fort77`, `FFLAGS=-O1`, `SCCSGETFLAGS=-s`, `ARFLAGS=-rv`) per `check_specials`, and the first-line `-` rule changes the flags again.
> **Fix:** set `.SHELLFLAGS` explicitly when `-e` is all you want.

## Security and robustness

- The recipe is one string that make has already expanded, so any variable value containing quotes, `;`, `$(`, backquote or a newline is shell syntax, not data.
  With one process per line a newline injected into a value was bounded by the line; under `.ONESHELL` it starts a new command in the same shell with the same working directory and variables.
  Quote expansions that carry file names (`"$(FILE)"` is not enough if the value contains a quote, so prefer passing values as environment variables with `export` and referring to them as shell variables).
- A `SHELL` environment variable never reaches make's variable (POSIX XCU make; manual "Choosing the Shell"), which prevents a user's login shell from changing a build; a `SHELL=` argument on the make command line does win, and so does `.SHELLFLAGS=` from the command line, so CI wrappers that pass untrusted values to make arguments are an injection point.
  The make `SHELL` is not exported to recipes unless the makefile says `export SHELL`, so recipe code that reads `$SHELL` sees the user's shell, not the build shell (lab test).
- `-x` in `.SHELLFLAGS` writes every expanded command, including secrets expanded from variables, to the build log; use it for diagnosis, not as a default in CI.
- `make -n` is not a safe preview for a makefile that uses `.ONESHELL` and `$(MAKE)`; reviewers and pre-merge bots that run it execute the recipe.
- `-e` and `-o pipefail` turn silent partial builds into failures, which is a robustness gain, but they inherit every exception listed under the errexit pitfall above.
- Availability: a generated recipe near the `MAX_ARG_STRLEN` or `ARG_MAX` limit fails only on the platforms where the limit is lower, usually the CI runner and not the developer's laptop, so test with the lab's size probe or generate scripts into files.

## The principal's view

`.ONESHELL` is a trade of precision for convenience.
It gives multi-line recipes the semantics people expect from a script (`cd`, variables, here-documents, loops without trailing backslashes) and removes a measured per-line process cost, at the price of a global switch, a changed failure model, and a recipe that grows into an untested program.
The decision is not "use it or not" but "where does the logic live":

- For a makefile that is mostly orchestration (compile, link, install, call tools), leave `.ONESHELL` off, keep each recipe line a single command, and join the few related commands with `&&` and `\`; this is the form every make understands and `make -n` and `-j` behave predictably.
- For a makefile whose recipes are small scripts (packaging, release, test harnesses), turn it on once in the top-level file with `SHELL := /bin/bash`, `.ONESHELL:` and `.SHELLFLAGS := -eu -o pipefail -c`, guard it with the `.FEATURES` check, and accept that macOS's stock make is not a supported build tool for that project (GNU make from Homebrew or Nix is one install away).
- For anything longer than a screenful, a script file with a shebang is better than either: ShellCheck, shfmt and bats can see it, it can be run without make, and it is not subject to make's expansion, prefix stripping, or the `execve` argument limit.
  See [[Make-and-Ninja-Mechanics]] for how a build tool without recipes-as-scripts draws that line.
- When portability to BSD make or to POSIX makes matters more than convenience, stay with `.POSIX:`, one command per line, and `; \` continuations; the POSIX rationale records that moving to one shell "has caused portability problems with many historical makefiles".

The downside to name explicitly is that `.ONESHELL` is a property of the make run, so it cannot be adopted gradually per target, and the first failure it hides is usually in a recipe nobody touched.

## Interview questions

> [!question] L5: What does `.ONESHELL` change about how GNU make runs a recipe?
>
> > [!success]- Answer
> > Without it make runs one `SHELL .SHELLFLAGS LINE` per recipe line, so each line is a separate process.
> > With it make passes the entire recipe, lines joined by newlines, to one shell as the single `-c` argument.
> > `cd` and variables persist across lines, the recipe has one exit status, and the shell is started once.
> >
> > Follow-up: Which lines' `@`, `-` and `+` prefixes does make honor under `.ONESHELL`?

> [!question] L5: Predict the output of `make` for `.ONESHELL:` then `all:` with recipe lines `x=1; cd /` and `echo $$x; pwd`.
>
> > [!success]- Answer
> > It prints `1` and then `/`, because both lines are one shell.
> > Without `.ONESHELL` it would print an empty line and the original directory.
> > The lab proves both with `mk/state.mk` and compares pids.
> >
> > Follow-up: What would the second line print if `SHELL` were a program that runs each line separately?

> [!question] L5: Why does a failing command in the middle of a `.ONESHELL` recipe not stop the build?
>
> > [!success]- Answer
> > Make only sees the exit status of the single shell process, which is the status of the last command.
> > A non-final failure is invisible unless the shell was started with `-e`.
> > Set `.SHELLFLAGS = -ec` or `.POSIX:`.
> >
> > Follow-up: Does `-e` stop the shell at `false && true` on line 2?

> [!question] L6: Debug this makefile: it fails with `/bin/bash -o pipefail: No such file or directory`.
>
> ```make
> .ONESHELL:
> SHELL = /bin/bash -o pipefail
> all:
> 	cd build
> 	./run.sh
> ```
>
> > [!success]- Answer
> > The `.ONESHELL` path copies the whole `SHELL` string into `argv[0]` instead of splitting it, so `execve` is asked to run a program with a space in its name.
> > Without `.ONESHELL` make recursively tokenizes `SHELL .SHELLFLAGS LINE`, which is why the same line works there.
> > Fix: `SHELL := /bin/bash` and `.SHELLFLAGS := -eu -o pipefail -c`.
> >
> > Follow-up: Why must `-c` stay the last word of `.SHELLFLAGS`?

> [!question] L6: Predict the output (the shell is argvshell, a program that prints its arguments): `.ONESHELL:`, `.SHELLFLAGS = -o pipefail -ec`, recipe `echo one` and `echo two`.
>
> > [!success]- Answer
> > It prints `4 args: <-o> <pipefail> <-ec> <echo one` then a real newline and `echo two>`.
> > The flags are split into words and the recipe is a single argument that keeps its newline.
> > The lab asserts exactly this string.
> >
> > Follow-up: What changes if `.ONESHELL` is removed?

> [!question] L6: A teammate runs `make -n deploy` to preview a `.ONESHELL` target and the artifact gets uploaded, so why did the preview run it?
>
> > [!success]- Answer
> > The recipe contained `$(MAKE)` on one line.
> > `chop_commands` marks an entry recursive when `$(MAKE)` appears anywhere in its text, and a `.ONESHELL` recipe is one entry, so `-n` runs all of it.
> > Move the recursive call into its own target, and call it with `+$(MAKE)`.
> >
> > Follow-up: Which other options (`-q`, `-t`) share this behavior?

> [!question] L6: What does the leading `-` do on the first line of a `.ONESHELL` recipe when `.SHELLFLAGS` is `-ec`?
>
> > [!success]- Answer
> > It makes make ignore the status of the whole recipe.
> > The shell still exits at the first failing command, so later lines do not run, and make prints "Error 1 (ignored)".
> > Under `.POSIX` with default flags, a `-` first line uses `-c`, so the shell does not stop either.
> >
> > Follow-up: How would you make one failing command non-fatal inside a `-e` script?

> [!question] L7+: Design the build-rule layer for 4,000 generated recipe lines per target on Linux and macOS. What limits apply and what do you do?
>
> > [!success]- Answer
> > Without `.ONESHELL` the limit is 65535 lines and each line costs a process.
> > With it the recipe is one `execve` argument, capped at 128 KiB per argument on Linux with 4 KiB pages and by `ARG_MAX` (1 MiB) on macOS, so a generated recipe passes on a laptop and fails on CI or the other way round.
> > Generate the commands into a script with `$(file >...)` (4.0 and later) and run `sh script`, so neither the line limit nor the argument limit applies, and ShellCheck can lint the script.
> >
> > Follow-up: What is `MAX_ARG_STRLEN` when the kernel page size is 64 KiB?

> [!question] L7+: Why does GNU make strip leading blanks inside a here-document under `.ONESHELL`, and when does it not?
>
> > [!success]- Answer
> > The `.ONESHELL` branch of `construct_command_argv_internal` tries to make existing recipes work by removing blanks and `@ - +` at the start of lines 2..n, but only if the basename of `SHELL` is one of seven POSIX-style names.
> > It cannot tell a recipe line from a here-document body, so the body is flattened too.
> > With another `SHELL` name only one tab is lost; the portable fix is a script file or a `$(file)` write.
> >
> > Follow-up: What does the same code do to a Python `SHELL`?

> [!question] L7+: What would you tell a team that wants to use `.ONESHELL` in a makefile that must also run under BSD make?
>
> > [!success]- Answer
> > BSD make has no `.ONESHELL` or `.SHELLFLAGS`; it runs one shell for the whole target script in jobs mode and one per command in compat mode (`-B`), so it is a different model, not a missing feature.
> > A makefile that must work in both has to be written so that the mode does not change the result: one command per line, or one continued line with `; \`, plus `.POSIX:`.
> > Otherwise declare GNU make a build requirement and check `.FEATURES` for `oneshell`.
> >
> > Follow-up: What does POSIX.1-2024 say about `.ONESHELL`?

## Related

Prerequisites: [[Make-Recipe-Execution]]

Next: [[Autoconf-and-configure]]

See also: [[Make-and-Ninja-Mechanics]], [[errexit-Semantics-and-Exceptions]], [[Pipelines-and-And-Or-Lists]], [[Program-Startup-argv-envp-and-ARG_MAX]], [[Here-Documents]], [[Portable-sh-for-configure]]

## Further reading

- POSIX.1-2024 XCU `make` (https://pubs.opengroup.org/onlinepubs/9799919799/utilities/make.html): the execution model, the `SHELL` macro rules, and the rationale that names `.ONESHELL` as an extension.
- POSIX.1-2024 XCU 2.15 `set` (https://pubs.opengroup.org/onlinepubs/9799919799/utilities/V3_chap02.html): the exact exceptions to `-e` and the definition of `-o pipefail`.
- POSIX.1-2024 XCU `sh` (https://pubs.opengroup.org/onlinepubs/9799919799/utilities/sh.html): what `-c` does with its operand.
- GNU make manual, "Recipe Execution" and "Using One Shell" (https://raw.githubusercontent.com/mirror/make/master/doc/make.texi): the documented behavior, including the Perl example and the `-e` warning.
- GNU make source, `src/job.c`, `src/commands.c`, `src/read.c` at tag 4.4.1 (https://raw.githubusercontent.com/mirror/make/4.4.1/src/job.c): the code every claim above about stripping, flags, and the fast path comes from.
- GNU make NEWS, version 3.82 (https://raw.githubusercontent.com/mirror/make/master/NEWS): the release that introduced `.ONESHELL` and `.SHELLFLAGS`, and the `.POSIX` and `-e` compatibility note.
- NetBSD make(1) (https://man.netbsd.org/make.1) and FreeBSD make(1) (https://man.freebsd.org/cgi/man.cgi?query=make&sektion=1): the opposite design, one shell per script in jobs mode and a `.SHELL` target.
- Linux `include/uapi/linux/binfmts.h` (https://raw.githubusercontent.com/torvalds/linux/master/include/uapi/linux/binfmts.h): the definition of `MAX_ARG_STRLEN`.
- dash `src/eval.c`, `evalstring` (https://git.kernel.org/pub/scm/utils/dash/dash.git/plain/src/eval.c): command-at-a-time evaluation of a `-c` string.
