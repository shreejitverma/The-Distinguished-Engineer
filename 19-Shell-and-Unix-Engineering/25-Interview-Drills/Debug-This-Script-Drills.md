---
type: problem
track: [sde, distinguished]
level:
status: solid
last_reviewed:
sources:
  - "https://pubs.opengroup.org/onlinepubs/9799919799/utilities/V3_chap02.html"
  - "https://pubs.opengroup.org/onlinepubs/9799919799/utilities/read.html"
  - "https://pubs.opengroup.org/onlinepubs/9799919799/utilities/test.html"
  - "https://pubs.opengroup.org/onlinepubs/9799919799/utilities/sh.html"
  - "https://man7.org/linux/man-pages/man1/bash.1.html"
  - "https://man7.org/linux/man-pages/man2/execve.2.html"
  - "https://man7.org/linux/man-pages/man1/strace.1.html"
  - "https://github.com/koalaman/shellcheck/wiki/SC2164"
  - "https://github.com/koalaman/shellcheck/wiki/SC2155"
  - "https://github.com/koalaman/shellcheck/wiki/SC2086"
  - "https://github.com/koalaman/shellcheck/wiki/SC2031"
  - "https://github.com/koalaman/shellcheck/wiki/SC2181"
  - "https://github.com/koalaman/shellcheck/wiki/SC2115"
  - "https://github.com/ValveSoftware/steam-for-linux/issues/3671"
  - "https://sources.debian.org/data/main/b/bash/5.2.37-2/execute_cmd.c"
  - "https://sources.debian.org/data/main/b/bash/5.3-4/execute_cmd.c"
---

# Debug This Script Drills

> [!summary] Claim
> A broken shell script is debugged by locating which of four layers lied (exec, parse, expansion, status) with the cheapest tool for that layer, and nearly every classic bug is one of a dozen mechanisms that the POSIX text predicts and the shells implement differently only at the edges.

Part of [Interview Drills](README.md) in [Shell and Unix Engineering](../README.md).

## TL;DR

- Mechanism: a script fails at the exec layer (shebang, mode, interpreter), the parse layer (`sh -n`), the expansion layer (`set -x` with a `PS4` that prints `LINENO`), or the status layer (`$?`, `-e`, pipelines), and each layer has a one-command probe.
- Rule: classify the layer first, shrink to a minimal repro, then fix the mechanism (quote, check, guard) and pin it with a test that fails on the old code.
- Trap: the tools that debug a script change it: `set -x` writes to standard error and prints expanded secrets, `sh -n` cannot be undone with `set +n`, and `set -e` is silently switched off inside any condition, `||` list, or function used as one.
- Portability: the same script gives different answers in `bash`, `dash`, `zsh`, and `ksh93` for the last pipeline stage, for `PS4`, for leading-zero arithmetic, for an unmatched glob, and for the exit status of an unrunnable script (126 versus 127), so reproduce under the shell that the shebang names.
- When not to use it: when the script needs structured data, real error handling, or concurrency, rewrite the part that fails in a language with types and a debugger instead of adding more traps and tracing.

## Mental model

```mermaid
flowchart TD
  S[Symptom: wrong output or wrong status] --> E{Does it start?<br/>status 126 or 127}
  E -- no --> X[Exec layer<br/>shebang, CRLF, mode bits, PATH]
  E -- yes --> P{Does it parse?<br/>run sh -n on the file}
  P -- no --> Y[Parse layer<br/>missing fi or done, quotes, here-doc]
  P -- yes --> T[Trace it<br/>PS4 with LINENO, set -x, to a file]
  T --> Q{Which layer lied?}
  Q -- expansion --> Z1[Quote, split, glob, empty or unset]
  Q -- status --> Z2[errexit, pipeline, assignment, cd]
  Q -- environment --> Z3[subshell, shell family, cwd, locale]
  Z1 --> R[Minimal repro, fix the mechanism]
  Z2 --> R
  Z3 --> R
  X --> R
  Y --> R
  R --> B[Regression test that fails on the old script]
```

The first diamond asks whether the kernel and the shell could even start the script, because a `126` or `127` status means no line of the script ran and tracing is useless.
The second diamond asks whether the shell can parse the whole file, which `sh -n` answers without running a command.
Only then is a trace worth reading, and the trace splits the remaining bugs into the three families at the bottom: what an expansion produced, what a status said, and which environment (subshell, shell, directory) the command ran in.
Every path ends in the same two boxes: a minimal reproduction and a test that goes red on the old script, so the fix is proven and cannot silently return.

## How it works

### The exec layer: the script never starts

When a script is run as a command, the shell calls `execve(2)`, and the kernel reads the `#!` line.
On Linux the text after the interpreter name is passed as one single argument, white space included, and the kernel ignores characters past a limit of 127 characters before Linux 5.1 and 255 since (execve(2), as of 2026-11).
If the interpreter, or the script itself, does not exist the call fails with `ENOENT` (execve(2) ERRORS), which is why a script saved with CRLF line endings fails with `bad interpreter`: the interpreter it names is `/bin/sh` followed by a carriage return, and no such file exists.
POSIX assigns the status: not found is 127, found but not executable is 126 (POSIX.1-2024 XCU 2.8.2).
The shells disagree on which of the two a missing interpreter earns.
Measured on the macOS host here (2026-11-28), bash 3.2.57 and 5.3.15 exit 126 and print `bad interpreter`, while dash, zsh 5.9.2 (which also prints `bad interpreter`), and ksh93u+ 2012-08-01 exit 127.
The kernels agree and the bash releases do not: `execve` fails with `ENOENT` on both Linux and macOS (measured with a C `execv` probe on this macOS host and in the Debian image, 2026-11-29), but bash 5.2.37 `shell_execve` tests `i == ENOENT` first, prints `cannot execute: required file not found`, and returns 127 (bash 5.2.37 `execute_cmd.c`, Debian sources), while bash 5.3 tests for a `#!` line first, prints `bad interpreter`, and returns `EX_NOEXEC`, which is 126 (bash 5.3 `execute_cmd.c`, Debian sources).
In the Debian and Alpine matrix images (measured 2026-11-29) bash 5.2.37 therefore exits 127, mksh exits 126, yash 2.58.1 and BusyBox 1.37.0 ash exit 127, and posh 0.14.1 exits 1.
The ENOENT-first test belongs to bash 5.2 alone: upstream bash 3.2.57, 4.4.23, 5.1.16, and 5.3.20 built in the Alpine image print `bad interpreter` and exit 126, like bash 3.2.57 and 5.3.15 on macOS (measured 2026-12-06), so the lab keys the expectation on the bash release, not on the operating system.
Running the same file as `sh script` bypasses the kernel's `#!` processing entirely, so the carriage return then rides along as the last byte of the last word of each line, and `echo hi` prints `hi` followed by a carriage return.
The two failures look unrelated and have the same cause, which is the reason to run both forms before concluding anything.

### The parse layer: `sh -n` and late syntax errors

A shell reads a script one complete command at a time and runs each before reading the next.
A syntax error in the last line therefore does not prevent the first lines from running.
Measured here, a file whose first line is `: >"$1"` and whose last command is an `if` with no `fi` creates the marker file and then fails, in bash, dash, zsh (native and `--emulate sh`), and ksh93u+.
mksh R59, yash 2.58.1, posh 0.14.1, and BusyBox 1.37.0 ash also run the first line and create the marker (measured in the Debian and Alpine shell matrix images, 2026-11-29).
The status of the syntax failure also differs: 2 in bash, dash, yash, and BusyBox ash, 1 in zsh, mksh, and posh, 3 in ksh93u+ and ksh93u+m (measured here and in the matrix images).
POSIX requires a non-interactive shell to exit on a syntax error (POSIX.1-2024 XCU 2.8.1).
`set -n` reads commands without executing them, and an interactive shell may ignore it (POSIX.1-2024 XCU 2.15 `set`).
Because the shell stops executing, `set +n` cannot undo it, so POSIX recommends `sh -n script_name` for syntax checking (POSIX.1-2024 XCU 2.15 `set`, APPLICATION USAGE).
`-v` is the companion: it writes input to standard error as it is read, before expansion.

### The expansion layer: `set -x` and `PS4`

`set -x` writes a trace for each command after the shell expands it and before it executes it, and POSIX leaves it unspecified whether the command that turns tracing off is traced (POSIX.1-2024 XCU 2.15 `set`).
Each trace line is prefixed with the value of `PS4`, which the shell subjects to parameter expansion at that moment, with a default of `+ ` (POSIX.1-2024 XCU 2.5.3, `PS4`).
Whether command substitution and arithmetic expansion also run inside `PS4` is unspecified, so the portable, useful prefix is the parameter `LINENO`: `PS4='+ ${LINENO}: '`.
Measured here, the lab script `d08-xtrace-ps4.sh` prints `+ 8: x=1`, `+ 9: y=2`, `+ 10: echo 2` in bash 3.2 and 5.3, Homebrew dash 0.5.13.5, and ksh93u+, and the same in bash 5.2.37, ksh93u+m 1.0.10, yash 2.58.1, and BusyBox 1.37.0 ash in the matrix images.
Debian's dash 0.5.12 leaves `LINENO` empty and prints `+ : x=1`, mksh adds a space after each assignment trace, and posh 0.14.1 prints `${LINENO}` literally (measured in the matrix images, 2026-11-29).
Native zsh differs in two ways.
It does not expand parameters in `PS4` unless `PROMPT_SUBST` is on, so it prints the text `${LINENO}` literally, and it adds a space after each assignment trace.
`zsh --emulate sh` expands the line number but keeps the trailing space (measured here).
Native zsh has its own default `PS4`, which printed `+zsh:1> echo hi` for `zsh -c` (measured here).
bash adds three things (bash(1), as of the 5.3 manual page).
It replicates the first character of the expanded `PS4` once per level of indirection, so nested `source` and command substitution show as `++` and `+++`.
`BASH_XTRACEFD` redirects the trace to a chosen file descriptor and closes it when the variable is unset or reassigned, and unsetting it sends the trace back to standard error.
`LINENO`, `FUNCNAME`, `BASH_SOURCE`, `BASH_LINENO`, and `BASH_COMMAND` describe the position and the command being run, which a `PS4` or an `ERR` trap can print.
The lab shows `BASH_XTRACEFD` working in bash 5.3.15 and having no effect in bash 3.2.57, dash, zsh, and ksh93u+, where the trace stays on standard error (measured here).
BusyBox 1.37.0 ash also honours it, and bash 5.2.37 does; mksh, yash, posh, and ksh93u+m do not (measured in the matrix images, 2026-11-29).

### The status layer: what `$?` and `-e` mean

Every command has an exit status, and `$?` is the status of the most recent pipeline run from the current shell environment (POSIX.1-2024 XCU 2.5.2).
A subtle consequence is in the same section: in `var=$(some_command); echo $?` the number is the status of `some_command`, because a simple command with no command word takes the status of its last command substitution.
Put a command word in front and the rule changes: `export V=$(false)` reports the status of `export`, which is 0 (measured here in all the shells above and in the matrix images, and the reason ShellCheck's SC2155 warns, which says this "may prevent conditionals, set -e and traps from working correctly").
For a pipeline, the status is that of the last command unless `pipefail` is on, in which case it is the status of the rightmost command that failed (POSIX.1-2024 XCU 2.9.2, with `pipefail` added in Issue 8 by Austin Group Defect 789).
`set -e` makes the shell exit when a command fails, with exceptions that POSIX spells out: a command in a multi-command pipeline other than the pipeline as a whole, a command substitution's subshell, the compound list after `while`, `until`, `if`, or `elif`, and any command of an AND-OR list except the last (POSIX.1-2024 XCU 2.15 `set`).
The POSIX application usage text warns that `set -e` is ignored in a function that is itself called from an AND-OR list, with `start || echo failed` as the example (POSIX.1-2024 XCU 2.15 `set`, APPLICATION USAGE).
bash adds a twist in command substitutions: it unsets `-e` there unless the `inherit_errexit` option is on, and that option is on in POSIX mode (bash(1)).
The effect is measured here: `set -e; echo $(false; echo one) two` prints `one two` in bash outside POSIX mode and `two` in bash in POSIX mode, dash, zsh, zsh `--emulate sh`, and ksh93u+.
In the matrix images mksh, yash, posh, and ksh93u+m print `two`, and BusyBox 1.37.0 ash prints `one two` like bash (measured, 2026-11-29).
Which errors end a non-interactive shell is a table, not folklore (POSIX.1-2024 XCU 2.8.1).
A syntax error, a special built-in error, a redirection error with a special built-in, a variable assignment error, and an expansion error all exit; an error in a regular utility does not.
`cd` is a regular utility, not a special built-in, so a failed `cd` in a script lets the next command run in the old directory (measured here, bash 5.3, dash, zsh, zsh `--emulate sh`, and ksh93u+).
The same table is why `${BUILD_DR:?}` is a fatal guard: an expansion error exits a non-interactive shell, and in the lab every measured shell exited with a non-zero status (2 in dash and BusyBox ash, 1 in the others, when run as a script).
The number is not stable across invocation forms: the same failure under `bash -c` exits 127 in bash 3.2.57, 5.2.37, and 5.3.15 (measured here and in the matrix images), so assert non-zero rather than a value.

### Tracing the system boundary

When the shell's own view is not enough, trace the process boundary.
On Linux `strace -f` follows forks, `-o file` writes the trace to a file, `-e trace=execve` limits it to program starts, and `-s N` raises the string length from its default of 32 (strace(1), as of 2026-11).
That shows which binary actually ran, with which arguments and environment, after PATH search and any `#!` indirection, and it is the quickest way to prove which `awk` or `sed` a script found.
macOS ships `/usr/bin/dtruss`, and this note does not claim its output.

## Numbers and limits

| Quantity | Value | Source |
| --- | --- | --- |
| Status for command not found | 127 | POSIX.1-2024 XCU 2.8.2 |
| Status for found but not executable | 126 | POSIX.1-2024 XCU 2.8.2 |
| Status after death by a signal | greater than 128, may exceed 255 | POSIX.1-2024 XCU 2.8.2 |
| Exit status of a normal exit | low 8 bits of the value (modulo 256) | POSIX.1-2024 XCU 2.8.2 |
| Signal exit status offsets | 128 + N in most shells, 256 + N in ksh93, 384 + N in yash | measured in the shell matrix |
| Shebang text limit on Linux | 127 characters before Linux 5.1, 255 since 5.1 | execve(2), as of 2026-11 |
| Shebang optional argument on Linux | the whole rest of the line, one argument | execve(2), as of 2026-11 |
| Default `PS4` | `+ ` | POSIX.1-2024 XCU 2.5.3 |
| Default string length printed by `strace` | 32 | strace(1), as of 2026-11 |
| `test` arguments with defined meaning | 0 to 4; more is unspecified | POSIX.1-2024 `test` |
| Status of a one-argument `test` | true when the argument is not null, including the text `-n` | POSIX.1-2024 `test` |
| Syntax-error status of a script run here | bash 2, dash 2, zsh 1, ksh93u+ 3 | lab drill 9 and a direct probe, macOS host, 2026-11-28 |
| Missing-interpreter status of a script run here | bash 126 (3.2, 4.4, 5.1, 5.3), dash 127, zsh 127, ksh93u+ 127; bash 5.2 127 | lab drill 7, macOS host, 2026-11-28; matrix images, 2026-11-29 and 2026-12-06 |
| Status of a failed `${var:?}` here | dash 2, bash 1, zsh 1, ksh93u+ 1 (script); bash 127 under `bash -c` | lab drill 15 and a direct probe, 2026-11-28 and 2026-11-29 |
| Trace lines the lab expects from `d08-xtrace-ps4.sh` | `+ 8: x=1`, `+ 9: y=2`, `+ 10: echo 2` | lab drill 8, 2026-11-28 |

The shell versions behind "measured here" are bash 3.2.57 (`/bin/bash` and `/bin/sh`), bash 5.3.15, Homebrew dash 0.5.13.5, zsh 5.9.2, and ksh93u+ 2012-08-01, on an Apple silicon macOS host.

## Portability

Every cell below was measured on the macOS host; the families outside the table were measured by hand in the Debian and Alpine shell matrix images, and the paragraph after the table lists where they differ.

| Behavior (lab drill) | bash 3.2.57 | bash 5.3.15 | zsh 5.9.2 native | zsh `--emulate sh` | dash | ksh93u+ 2012 |
| --- | --- | --- | --- | --- | --- | --- |
| Last pipeline stage runs in the current shell (2) | no, prints 0 | no, prints 0 | yes, prints 3 | no, prints 0 | no, prints 0 | yes, prints 3 |
| `set -e; echo $(false; echo one) two` (6) | `one two`; in POSIX mode `two` | `one two` | `two` | `two` | `two` | `two` |
| `[ a == a ]` (16) | status 0 | status 0 | status 1 (equals expansion) | status 0 | status 2 | status 0 |
| `[[ a = a ]]` (16) | status 0 | status 0 | status 0 | status 0 | status 127 (0 on Alpine, where BusyBox installs a `[[` applet in `/usr/bin`) | status 0 |
| Script with CRLF shebang (7) | 126 | 126 | 127 | 127 | 127 | 127 |
| `PS4='+ ${LINENO}: '` with `set -x` (8) | `+ 8: x=1` | `+ 8: x=1` | literal `${LINENO}` | `+ 8: x=1 ` with trailing space | `+ 8: x=1` (Debian 0.5.12: `+ : x=1`) | `+ 8: x=1` |
| `BASH_XTRACEFD=3` honoured (8) | no | yes | no | no | no | no |
| Early commands run before a late syntax error (9) | yes | yes | yes | yes | yes | yes |
| `m=010` and `m=08` in `$((m + 1))` (11) | 9, error | 9, error | 11, 9 | 9, error | 9, error | 11, 9 |
| `for f in *.log` with no match (12) | literal `*.log` | literal | aborts: no matches found | literal | literal | literal |
| `set -o pipefail` accepted (14) | yes | yes | yes | yes | yes in Homebrew 0.5.13.5 and Debian 0.5.12, no in Alpine 0.5.12 | yes |
| `cd` failure stops the script (10) | no | no | no | no | no | no |

mksh R59, yash 2.58.1, posh 0.14.1, BusyBox 1.37.0 ash, ksh93u+m 1.0.10, and bash 5.2.37 were measured by hand in the Debian 13 and Alpine 3.22 matrix images on 2026-11-29 (yash only in Alpine, posh only in Debian).
Where they differ from the table: ksh93u+m prints 3 for the pipeline counter like ksh93u+, and mksh, yash, posh, and BusyBox ash print 0 (POSIX.1-2024 XCU 2.13 lets any or all stages run in the current environment but does not require it).
BusyBox ash prints `one two` for drill 6 and honours `BASH_XTRACEFD`; mksh prints the trailing space after assignment traces; posh prints `${LINENO}` literally and rejects `set -o pipefail` with `bad option`.
For the CRLF script mksh exits 126, yash, BusyBox ash, and Linux bash 5.2.37 exit 127, and posh exits 1; every one of them runs the commands before a late syntax error.
In arithmetic mksh gives 11 and 9 like ksh93, yash gives 9 and 9, and posh and BusyBox ash give 9 and an error; ksh93u+ 2012 reads a literal `010` written inside `$((...))` as octal (9), while ksh93u+m gives 11 for it.
`[ a == a ]` is status 0 in mksh, yash, and BusyBox ash and 2 in posh, and among them `[[` is `not found` (127) only in posh.
Utilities used by the lab (`tr`, `cat`, `chmod`, `printf`, `rm`) are POSIX utilities exercised with POSIX options only; no GNU, BSD, BusyBox, or uutils divergence is claimed or needed.
Homebrew and Debian dash accept `set -o pipefail`, Alpine's upstream 0.5.12 and posh do not; the lab takes the expectation from each shell's known support (for dash, the shared `lab_dash_pipefail` helper, which reads the package version), not from asking the shell under test.

## Worked example

The lab is at [lab](../labs/25-debug-this-script-drills/).
It holds thirteen broken scripts, each with a `broken` mode and a `fixed` (or `guarded`) mode, and one bats file with nineteen tests that run them under whichever shell the matrix sets.

| Drill | Symptom | Mechanism | Fix |
| --- | --- | --- | --- |
| 1 `d01-empty-test.sh` | `[ -n $v ]` says set for an empty value | a one-argument `test` is true when the argument is non-null, and the empty operand vanished | quote the expansion |
| 2 `d02-pipeline-counter.sh` | counter prints 0 | the loop ran in a subshell of the pipeline | feed the loop with a redirection or here-document |
| 3 `d03-errexit-function.sh` | "started" printed after a failure | `-e` is ignored inside a function used as the left side of `||` | `false \|\| return 1` inside the function |
| 4 `d04-masked-status.sh` | status 0 after a failed substitution | `export V=$(cmd)` reports the status of `export` | assign, read `$?`, then export |
| 5 `d05-read-backslash.sh` | backslashes and blanks vanish | `read` without `-r` treats backslash as an escape and trims IFS white space | `IFS= read -r` |
| 6 `d06-errexit-substitution.sh` | `one two` instead of `two` | bash outside POSIX mode unsets `-e` in command substitutions | chain with `&&` inside the substitution |
| 8 `d08-xtrace-ps4.sh` | trace has no line numbers | default `PS4` is `+ ` | `PS4` with `LINENO` |
| 10 `d10-cd-failure.sh` | wrong directory cleaned | failed `cd` does not exit a non-interactive shell | `cd "$dir" \|\| exit 1` |
| 11 `d11-leading-zero.sh` | `08` aborts, `010` is 9 or 11 | constants with a leading zero are octal in ISO C and in POSIX arithmetic | strip the zeros first |
| 12 `d12-glob-nomatch.sh` | loop runs once on the pattern | an unmatched glob stays literal; native zsh aborts instead | test `-e` in the loop, and use `nonomatch` or a qualifier in zsh |
| 13 `d13-last-line.sh` | last line lost | `read` returns 1 on EOF before a newline, though it filled the variable | `while read -r l \|\| [ -n "$l" ]` |
| 14 `d14-pipefail.sh` | failing producer unnoticed | pipeline status is the last stage's | guarded `set -o pipefail` |
| 15 `d15-unset-variable.sh` | path becomes `/obj` | a misspelled name expands to nothing | `${NAME:?}` makes it fatal |

Drills 7 (CRLF) and 9 (`sh -n`) need malformed files, so the test file builds them at run time with `printf` instead of keeping files that ShellCheck would reject, and drill 16 (bashisms) runs inline code.

The whole of `d08-xtrace-ps4.sh`:

```sh
#!/bin/sh
# Drill 8: an execution trace that names the script line of every command.
# Usage: d08-xtrace-ps4.sh
# The trace goes to standard error, the program's own output to standard output.
# shellcheck disable=SC2016 # PS4 is expanded by the shell at trace time, not now
PS4='+ ${LINENO}: '
set -x
x=1
y=$((x + 1))
echo "$y"
```

A simplified excerpt of `d10-cd-failure.sh`, the drill with the largest blast radius:

```sh
broken() {
  cd "$dir"
  rm -f ./*.tmp
}

fixed() {
  cd "$dir" || exit 1
  rm -f ./*.tmp
}
```

The test builds a `cwd` directory holding `b.tmp`, runs `broken` with a directory that does not exist, and asserts that the script exits 0 and that `b.tmp` is gone, which is the bug in one assertion.
Then it asserts that `fixed` exits 1 and leaves `b.tmp` alone.

The tests that need per-family branches use `case $fam in` with every family named and a `*) false ;;` default.
Running `LAB_SHELL=bash bats debug-this-script-drills.bats` (bash 5.3.15, macOS host, 2026-11-28) printed:

```text
1..19
ok 1 drill 1: an unquoted empty operand makes [ -n ] a one-argument test that is true
ok 2 drill 2: a counter changed in the last pipeline stage is lost unless the shell runs that stage in place
ok 3 drill 3: set -e is ignored in a function that is the left side of ||
ok 4 drill 4: export V=$(cmd) reports the status of export, not of cmd
ok 5 drill 5: read without -r eats backslashes and read without IFS= trims blanks
ok 6 drill 6: -e does not reach a command substitution in bash outside POSIX mode
ok 7 drill 7: a CRLF script fails at exec because the interpreter is named /bin/sh plus CR
ok 8 drill 7: run as an argument, the CR rides along as the last byte of the last word
ok 9 drill 8: PS4 with LINENO names the script line of each traced command
ok 10 drill 8: the trace goes to standard error, so standard output stays clean
ok 11 drill 8: BASH_XTRACEFD sends the trace to a file descriptor in current bash but not in bash 3.2
ok 12 drill 9: a syntax error at the end of a file still lets the earlier commands run, and -n runs nothing
ok 13 drill 10: an unchecked cd that fails makes the next command act on the current directory
ok 14 drill 11: a zero-padded number is octal in POSIX arithmetic, decimal in zsh and ksh93
ok 15 drill 12: a glob that matches nothing stays literal, except in native zsh where it aborts
ok 16 drill 13: a last line without a newline is dropped by while read
ok 17 drill 14: a pipeline reports its last stage unless pipefail is on and the shell has it
ok 18 drill 15: a misspelled variable expands to nothing, and ${var:?} turns that into a fatal error
ok 19 drill 16: a bashism in a sh script is an error in some shells and silent success in others
```

The other shells' arms were checked by running each drill script directly under dash, zsh, `zsh --emulate sh`, bash 3.2, and ksh93u+, not by running the bats file under them.
The arms for mksh, yash, posh, BusyBox ash, Debian's dash, and Linux bash were then set from direct runs of the same scripts in the matrix images (2026-11-29), which corrected the drill 6, 7, 8, and 9 arms; the bats file has not yet been run under those shells.

## Pitfalls

> [!warning] Unquoted expansion inside a test
> Trigger: `[ -n $v ]` or `[ $a = $b ]` where a value is empty or contains blanks.
> Symptom: `[ -n ]` has one argument, and a one-argument `test` is true when the argument is not null, so an empty value reads as set (POSIX.1-2024 `test`, 1 argument).
> A value with a blank gives three arguments and a syntax or "unexpected operator" error instead of a false result.
> Fix: `[ -n "$v" ]`, always quote, and let ShellCheck's SC2086 find the rest.

> [!warning] A counter updated in a pipeline
> Trigger: `cmd | while read -r l; do n=$((n+1)); done; echo "$n"`.
> Symptom: 0 in bash, dash, zsh `--emulate sh`; 3 in native zsh and ksh93u+, which is why the bug hides on one developer's machine (POSIX.1-2024 XCU 2.13 permits both; measured here).
> ShellCheck reports the lost assignment as SC2031.
> Fix: read from a redirection or here-document (`done <<EOF`), or write the result to standard output and capture it, instead of relying on bash's `lastpipe` option, which runs the last stage in the current shell only when job control is not active (bash(1)).

> [!warning] `set -e` that does not fire
> Trigger: a function called as `f || handle`, a command inside `if f`, or a command substitution under bash outside POSIX mode.
> Symptom: the function runs past its failing command and returns the status of its last command (POSIX.1-2024 XCU 2.15 `set`, APPLICATION USAGE), and `echo $(false; echo one) two` prints `one two` in bash.
> Fix: put explicit `|| return` or `|| exit` on each command whose failure matters, chain with `&&` inside a substitution, and do not treat `set -e` as error handling.
> The critique of the "unofficial strict mode" is in [[Unofficial-Strict-Mode-Critique]].

> [!warning] `export V=$(cmd)` hides the status
> Trigger: `export V=$(mycmd)` under `set -e` or before an `if`.
> Symptom: the status is that of `export`, 0, so a failed `mycmd` is not noticed (measured here; ShellCheck SC2155 says this "may prevent conditionals, set -e and traps from working correctly").
> Fix: `V=$(mycmd)` on one line, then `export V`, or `V=$(mycmd) || exit`.

> [!warning] An unchecked `cd` followed by a destructive command
> Trigger: `cd "$dir"; rm -rf *` in a script where `$dir` is missing or unreadable.
> Symptom: `cd` fails, the non-interactive shell continues (POSIX.1-2024 XCU 2.8.1: other utility errors do not exit), and `rm` acts on the current directory; ShellCheck SC2164 flags the line.
> The sibling failure is an empty variable: ShellCheck's SC2115 entry shows `rm -rf "$STEAMROOT/"*` becoming a deletion of the root directory's contents when the variable is empty, and the Steam for Linux issue 3671, opened on 2015-01-14, quotes that same line of `steam.sh` (as of the page fetched 2026-11-28).
> Fix: `cd "$dir" || exit 1`, `rm -rf -- "${dir:?}/"*`, and a test with a missing directory.

> [!warning] `read` without `-r` and the last line without a newline
> Trigger: `while read line; do ...; done < file` with a file that has backslashes, leading blanks, or no final newline.
> Symptom: backslashes disappear, leading and trailing IFS white space is trimmed, and the final unterminated line is silently dropped, because `read` returns 1 at end-of-file before a newline although it filled the variable (POSIX.1-2024 `read`).
> Fix: `while IFS= read -r line || [ -n "$line" ]; do`.

> [!warning] A script saved with CRLF line endings
> Trigger: an editor or a Windows checkout writes `\r\n`.
> Symptom: `bad interpreter: /bin/sh^M` and status 126 in bash on macOS, `cannot execute: required file not found` and 127 in bash 5.2.37 on Linux, `bad interpreter` and 127 in zsh, or `not found` and 127 in dash and ksh93u+ (measured here and in the matrix images); run as `sh script`, every line ends in a carriage return that becomes part of the last word.
> Fix: `tr -d '\r' < in > out` or `.gitattributes` with `eol=lf` for shell files; detect with `od -c | head`.

> [!warning] A zero-padded number in arithmetic
> Trigger: `$(date +%m)` fed to `$((m + 1))`.
> Symptom: `08` and `09` are errors in bash and dash (`value too great for base`, `Illegal number`), `010` held in a variable is 9 in bash and dash and 11 in zsh and ksh93u+ (measured here), because ISO C octal constants are what POSIX arithmetic requires (POSIX.1-2024 XCU 2.6.4).
ksh93u+ 2012 is not even self-consistent: a literal `$((010 + 1))` is 9 there, while `m=010; $((m + 1))` is 11 (measured here).
> Fix: strip leading zeros before the arithmetic, as `d11-leading-zero.sh` does.

> [!warning] An unmatched glob
> Trigger: `for f in *.log` in a directory with no logs.
> Symptom: most shells run the loop once with the literal text `*.log`; native zsh aborts the command with `no matches found` before the loop starts, so a `[ -e "$f" ] || continue` guard never runs there (measured here).
> Fix: guard with `[ -e "$f" ] || continue` for sh and bash, and use `setopt nonomatch` or the `(N)` qualifier in zsh.

> [!warning] A bashism under `#!/bin/sh`
> Trigger: `[ a == a ]`, `[[ ... ]]`, process substitution, or `local`, in a file that says `#!/bin/sh`.
> Symptom: it works where `sh` is bash and fails where `sh` is dash; measured here, `[ a == a ]` returns 2 in dash (`unexpected operator`) and `[[` is `not found` with status 127, while POSIX `test` defines `=` and `!=` only.
> Fix: write the portable form, or change the shebang to name bash and test with it.

## Security and robustness

- `set -x` prints values after expansion, so a token in a variable or a URL with a password appears in CI logs; trace only the section under test, switch it off with `set +x` before secrets are used, or send the trace to a private descriptor with `BASH_XTRACEFD` where the shell has it.
- Treat a debug flag as input: a script that runs `set -x` when `DEBUG` is set must not also echo environment variables into the log, and `PS4` is expanded at trace time and POSIX leaves command substitution in it unspecified (POSIX.1-2024 XCU 2.5.3), so set `PS4` inside the script instead of inheriting it: with `PS4='$(echo CS)+ '` in the environment, bash 3.2.57, 5.2.37, and 5.3.15, ksh93u+ and ksh93u+m, mksh, and `zsh --emulate sh` ran the command substitution, while dash, BusyBox ash, posh, and native zsh printed it literally (measured here and in the matrix images as a non-root user, 2026-11-29).
- Guard every destructive command with a check that fails closed: `${var:?}`, `cd ... || exit`, and a path that is rejected when it is empty or `/`.
- Make failure observable: do not rely on `set -e`, and check the status of commands that matter.
- Keep fake credentials in examples obviously invalid, for instance `sk_live_EXAMPLE-NOT-A-REAL-KEY`, so that no scanner or push protection is triggered.
- Run a bounded reproduction: wrap a suspect script in `timeout` and give a trace file a fixed path, so a hanging debug session cannot fill a disk or block a terminal.

## The principal's view

A staff-plus engineer treats a broken script as a missing test, not as a mystery.
The first decision is the layer, which is cheap to answer and prevents a day of tracing a script that never started.
The second decision is the minimal reproduction under the exact shell the shebang names, because the same bytes give different answers in bash, dash, zsh, and ksh93 for the last pipeline stage, `PS4`, an unmatched glob, and leading-zero arithmetic, and "works on my machine" is usually a shell-family difference.
The third decision is where the fix lives: a one-line guard (`|| exit`, `${var:?}`, quoting) is right for a small script; a structural fix (stop using `set -e` as the error-handling strategy, read with a redirection instead of a pipeline) is right when the same bug can recur.
The trade-off of every debugging aid is that it perturbs the program: `set -x` changes what standard error contains, reveals secrets, and costs output volume on a hot loop, so enable it narrowly and capture it to a file.
Past a point the better tool is another language: when a script parses structured data, needs real exceptions, retries with state, or runs concurrent work, a Python or Go program with a debugger and unit tests costs less than another round of traps and tracing, and the shell part shrinks to glue.
The durable investments are ShellCheck in CI ([[ShellCheck-Internals]]), characterization tests before touching a legacy script ([[Characterization-Tests-for-Legacy-Scripts]]), and a matrix that runs the tests under every shell the script claims to support ([[Cross-Shell-CI-Matrices]]).

## Interview questions

> [!question] L5: Debug this script: `if [ -n $name ]; then echo "hello $name"; fi` prints `hello ` when `name` is empty, so why, and what is the fix?
>
> > [!success]- Answer
> > With `name` empty and unquoted, the shell removes the empty field, so `test` receives the single argument `-n`.
> > A one-argument `test` is true when the argument is not null, and `-n` is not null (POSIX.1-2024 `test`).
> > Quote the expansion: `[ -n "$name" ]`, which always passes two arguments.
> >
> > Follow-up: What happens with `[ $name = admin ]` when `name` is empty, and why does `[ "x$name" = xadmin ]` appear in old scripts?

> [!question] L5: Predict the output of `n=0; printf 'a\nb\nc\n' | while read -r l; do n=$((n+1)); done; echo "$n"` in bash, dash, native zsh, and ksh93, and say why.
>
> > [!success]- Answer
> > bash and dash print 0, native zsh and ksh93 print 3, and zsh in `--emulate sh` mode prints 0 (measured on the macOS host, 2026-11-28).
> > POSIX says each command of a multi-command pipeline is in a subshell environment, and as an extension any or all may run in the current environment (POSIX.1-2024 XCU 2.13).
> > zsh and ksh93 use the extension for the last stage, so the loop's assignment survives there.
> > The portable fix is to feed the loop with a here-document or a redirection from a file.
> >
> > Follow-up: What does `shopt -s lastpipe` change in bash, and when is it ineffective?

> [!question] L5: Debug this script: `cd "$builddir"; rm -rf *` ran in the home directory in production, so what went wrong?
>
> > [!success]- Answer
> > `cd` is a regular utility, so a failure does not exit a non-interactive shell (POSIX.1-2024 XCU 2.8.1), and `rm` ran in the old directory.
> > The fix is `cd "$builddir" || exit 1`, and a destructive command should not use a bare `*` after a `cd`.
> > Use `rm -rf -- "${builddir:?}/"*` so an empty variable is a fatal error, as ShellCheck's SC2115 entry recommends.
> >
> > Follow-up: Which special built-in failures would have ended the script, and why is `cd` not among them?

> [!question] L6: Debug this script: `set -e; start() { false; echo started; }; start || echo failed` prints `started`, so explain why.
>
> > [!success]- Answer
> > `-e` is ignored for any command of an AND-OR list other than the last, and that suppression covers the body of a function called on the left of `||` (POSIX.1-2024 XCU 2.15 `set`, APPLICATION USAGE).
> > The function therefore runs past `false`, and its status is that of `echo`, which is 0, so `failed` is never printed.
> > Measured, it prints `started` in every shell tried.
> > Put `|| return 1` after each command that matters, or call the function in a way that does not put it in an AND-OR list.
> >
> > Follow-up: Does `if start; then ...` behave the same, and what does bash's `ERR` trap do in the same position?

> [!question] L6: Predict the output of `set -e; echo $(false; echo one) two` in bash, bash in POSIX mode, and dash.
>
> > [!success]- Answer
> > POSIX describes the subshell exiting at `false`, so the substitution is empty and the output is `two` (POSIX.1-2024 XCU 2.15 `set`).
> > bash outside POSIX mode prints `one two`, because command substitutions do not inherit `-e` unless `inherit_errexit` is on, which POSIX mode turns on (bash(1)).
> > bash in POSIX mode and dash print `two`, and so do zsh and ksh93u+ (measured here).
> > Chain the commands with `&&` inside the substitution if the failure must propagate.
> >
> > Follow-up: How would you detect that bash is in POSIX mode from inside a script?

> [!question] L6: Debug this script: a teammate's script fails with `bad interpreter: /bin/sh^M: no such file or directory` on Linux but works when run as `sh script`, so diagnose it.
>
> > [!success]- Answer
> > The file has CRLF line endings, so the `#!` line names `/bin/sh` plus a carriage return, and `execve` fails with `ENOENT` (execve(2)).
> > Running `sh script` skips the kernel's `#!` handling, so the shell reads the file and the carriage return becomes part of the last word of each line.
> > Confirm with `od -c script | head`, fix with `tr -d '\r'` or a `.gitattributes` line forcing LF, and note that the status depends on the shell and on the bash release (5.2 reports `ENOENT` first, 5.3 reports the bad interpreter first): bash 5.2.37 on Linux says `cannot execute: required file not found` and exits 127, bash on macOS says `bad interpreter` and exits 126, and dash exits 127 (measured), while the exact `bad interpreter: /bin/sh^M: no such file or directory` text is what zsh prints.
> >
> > Follow-up: How does Linux treat `#!/usr/bin/env bash -x`, and why does it matter that the kernel passes the rest of the line as one argument?

> [!question] L6: `export TOKEN=$(fetch_token)` keeps going when `fetch_token` fails, even under `set -e`. Why?
>
> > [!success]- Answer
> > The status of a simple command with a command word is the status of the command, here `export`, which succeeds, so the failed substitution is masked (measured here; ShellCheck SC2155).
> > A bare assignment `TOKEN=$(fetch_token)` takes the status of the substitution (POSIX.1-2024 XCU 2.5.2, note on `$?`).
> > Assign on one line, then `export TOKEN`, or add `|| exit 1`.
> >
> > Follow-up: Does `local v=$(cmd)` have the same problem, and in which shells does `local` exist at all?

> [!question] L6: Debug this script: a report generator drops its last row whenever the input file lacks a trailing newline, so find the bug.
>
> > [!success]- Answer
> > `while read -r line; do ...; done < file` stops when `read` returns 1 at end-of-file before a newline, even though it assigned the partial line to `line` (POSIX.1-2024 `read`).
> > The loop body never sees that last line.
> > Use `while IFS= read -r line || [ -n "$line" ]; do`.
> > The lab's drill 13 asserts both the dropped line and the fix.
> >
> > Follow-up: What other `read` behaviors would you fix in the same loop (backslashes, IFS trimming)?

> [!question] L7+: How do you debug a 2000-line deploy script that fails only in CI and only sometimes, and what do you change so it does not happen again?
>
> > [!success]- Answer
> > First classify the layer: exit status 126 or 127 means exec, a parse error means `sh -n` would have caught it, otherwise trace.
> > Reproduce under the CI shell and image (`sh` is dash on Debian and bash on macOS, and zsh, ksh93, and BusyBox differ at the edges), with the same environment and working directory.
> > Capture a trace with `PS4` that prints `LINENO`, to a file or a private descriptor, and bisect on the first line whose output differs from the passing run.
> > Intermittent means a race, an unordered glob or `ls`, an unset variable, a `set -e` blind spot, or a lost pipeline status, and each has its own probe above.
> > Prevent recurrence with a regression test that fails on the old behavior, ShellCheck and a shell matrix in CI, and a rewrite of the stateful parts in a language with a debugger.
> >
> > Follow-up: What would make you decide to stop patching the script and rewrite it?

> [!question] L7+: Design the debugging affordances every script in a fleet should have, and the risks they carry.
>
> > [!success]- Answer
> > A single opt-in switch (for example a `DEBUG` variable) that enables `set -x` with a `PS4` carrying `LINENO` and function name, writes the trace to a file or a descriptor chosen by the caller, and never to the same stream as program output.
> > A guarded error path (`die` with a message, a status, and the failing line) instead of silent continuation, and a `trap` on exit that prints the status.
> > A dry-run mode, a `${var:?}` guard on every path used with `rm`, and a test with a missing directory.
> > The risks are leaking secrets through the trace, changing behavior (standard error is no longer clean), and an expandable `PS4` taken from the environment, so the script sets its own `PS4` and traces only named sections.
> >
> > Follow-up: How would you prove in CI that no secret reaches the trace log?

> [!question] L7+: Why is `sh -n` not a substitute for running the script, and what would you add on top of it?
>
> > [!success]- Answer
> > `sh -n` only parses, so it cannot see an expansion that produces the wrong words, a failing command, or a shell-specific feature that parses fine in one shell and not in another (POSIX.1-2024 XCU 2.15 `set`, `-n`).
> > It catches syntax errors early because a shell otherwise runs the earlier commands before reaching a late syntax error, as the lab shows.
> > Add ShellCheck for the semantic classes (quoting, masked status, subshell scope), a test of the script under each shell the shebang may resolve to, and a characterization test of the real output.
> >
> > Follow-up: Which bugs in this note would ShellCheck find, and which would it miss?

## Related

Prerequisites: [[Predict-the-Output-Drills]]

Next: [[One-Liner-Drills]]

See also: [[Script-Design-Drills]], [[What-Happens-When-You-Press-Enter]], [[errexit-Semantics-and-Exceptions]], [[Pipelines-and-And-Or-Lists]], [[The-read-Builtin]], [[Traps-and-EXIT]], [[Exit-Code-Contracts]], [[Safe-rm-and-Destructive-Operations]], [[ShellCheck-Warning-Families]], [[Reviewing-Shell-at-Staff-Level]], [[Subshells-and-the-Execution-Environment]]

## Further reading

- POSIX.1-2024 XCU 2, Shell Command Language (https://pubs.opengroup.org/onlinepubs/9799919799/utilities/V3_chap02.html): the normative text for exit statuses, shell errors, `set -e`, `set -x`, `PS4`, pipelines, and the execution environment that every drill rests on.
- POSIX.1-2024 `read` (https://pubs.opengroup.org/onlinepubs/9799919799/utilities/read.html): the backslash, IFS, and end-of-file rules behind the `while read` bugs.
- POSIX.1-2024 `test` (https://pubs.opengroup.org/onlinepubs/9799919799/utilities/test.html): the argument-count algorithm that makes `[ -n $x ]` true.
- bash(1) manual page (https://man7.org/linux/man-pages/man1/bash.1.html): `BASH_XTRACEFD`, `PS4`, `LINENO`, `BASH_COMMAND`, `inherit_errexit`, and the `ERR` trap conditions.
- execve(2) (https://man7.org/linux/man-pages/man2/execve.2.html): interpreter scripts, the shebang length limit, and the `ENOENT` for a missing interpreter.
- strace(1) (https://man7.org/linux/man-pages/man1/strace.1.html): `-f`, `-o`, `-e trace=`, and `-s` for tracing the process boundary.
- ShellCheck wiki, SC2164, SC2155, SC2086, SC2031, SC2181, and SC2115 (https://github.com/koalaman/shellcheck/wiki): the maintainers' explanation of each bug class, with the corrected code.
- Steam for Linux issue 3671 (https://github.com/ValveSoftware/steam-for-linux/issues/3671): the public report of `rm -rf "$STEAMROOT/"*` in a shipped script.
