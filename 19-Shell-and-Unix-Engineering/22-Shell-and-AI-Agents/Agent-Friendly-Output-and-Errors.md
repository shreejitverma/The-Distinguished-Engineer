---
type: concept
track: [sde, distinguished, ai-eng]
level:
status: solid
last_reviewed:
sources:
  - "https://pubs.opengroup.org/onlinepubs/9799919799/utilities/V3_chap01.html"
  - "https://pubs.opengroup.org/onlinepubs/9799919799/utilities/V3_chap02.html"
  - "https://pubs.opengroup.org/onlinepubs/9799919799/utilities/ls.html"
  - "https://pubs.opengroup.org/onlinepubs/9799919799/utilities/grep.html"
  - "https://pubs.opengroup.org/onlinepubs/9799919799/utilities/diff.html"
  - "https://pubs.opengroup.org/onlinepubs/9799919799/utilities/test.html"
  - "https://pubs.opengroup.org/onlinepubs/9799919799/utilities/stty.html"
  - "https://pubs.opengroup.org/onlinepubs/9799919799/functions/V2_chap02.html"
  - "https://pubs.opengroup.org/onlinepubs/9799919799/functions/isatty.html"
  - "https://pubs.opengroup.org/onlinepubs/9799919799/basedefs/V1_chap11.html"
  - "https://code.claude.com/docs/en/tools-reference"
  - "https://code.claude.com/docs/en/env-vars"
  - "https://raw.githubusercontent.com/kunchenguid/axi/main/.agents/skills/axi/SKILL.md"
  - "https://no-color.org/"
  - "https://raw.githubusercontent.com/git/git/master/Documentation/git.adoc"
  - "https://raw.githubusercontent.com/git/git/master/Documentation/git-status.adoc"
  - "https://raw.githubusercontent.com/git/git/master/Documentation/config/color.adoc"
  - "https://raw.githubusercontent.com/curl/curl/master/docs/cmdline-opts/fail.md"
  - "https://raw.githubusercontent.com/curl/curl/master/docs/cmdline-opts/silent.md"
  - "https://man.openbsd.org/ssh_config"
  - "https://man.freebsd.org/cgi/man.cgi?query=sysexits&sektion=3&format=ascii"
  - "https://man7.org/linux/man-pages/man3/setbuf.3.html"
  - "https://man7.org/linux/man-pages/man3/isatty.3.html"
  - "https://sourceware.org/git/?p=glibc.git;a=blob_plain;f=libio/filedoalloc.c;hb=refs/heads/release/2.40/master"
  - "https://raw.githubusercontent.com/bminor/glibc/release/2.40/master/libio/filedoalloc.c"
  - "https://git.musl-libc.org/cgit/musl/plain/src/stdio/__stdout_write.c"
  - "https://raw.githubusercontent.com/coreutils/coreutils/master/src/ls.c"
  - "https://raw.githubusercontent.com/gnu-mirror-unofficial/grep/master/NEWS"
  - "https://docs.python.org/3/using/cmdline.html"
---

# Agent Friendly Output and Errors

> [!summary] Claim
> A command is agent friendly when its verdict is in the exit status, its evidence is on the right stream in bounded, escape-free bytes that do not depend on a terminal, and every failure says what failed, why, and what to run next.

Part of [Shell and AI Agents](README.md) in [Shell and Unix Engineering](../README.md).

## TL;DR

- Mechanism: an agent sees only the bytes a command wrote to two descriptors plus one exit status, usually through pipes, after a harness has bounded them, so output is the whole user interface.
- Rule: put the verdict in the exit status, data on stdout, diagnostics on stderr, keep every result bounded and deterministic, make an empty result a successful answer, and make every error name the cause and the next command.
- Trap: `cmd | tail -n 20` replaces the command's status with `tail`'s, stdout that is a pipe is block buffered so merged stderr overtakes it, and a harness may treat exit 1 from a custom tool as a failure and keep only a head-and-tail excerpt of its output.
- Portability: POSIX fixes the streams, the 0 and greater-than-0 split, 126 and 127, the one-per-line `ls` default and `pipefail` (2024); error text, utility exit codes, buffer sizes and the status of a signalled child vary by implementation.
- When not to use it: a human-first interactive tool should keep its terminal affordances, so branch on `isatty` for presentation only, and bulk data belongs in a file that a query tool reads, not in the transcript.

## Mental model

```mermaid
flowchart LR
  C["Command<br/>checks isatty, NO_COLOR, TERM"] -->|"stdout: data"| P["Capture<br/>pipe or pty"]
  C -->|"stderr: diagnostics"| P
  C -->|"exit status 0 to 255"| W["Wait status"]
  P --> H["Harness limits<br/>excerpt or spool to file"]
  W --> H
  H --> A["Agent context<br/>billed as input"]
  A -->|"next command"| C
```

The command first decides how to present itself by testing whether its descriptors are terminals and whether `NO_COLOR` or `TERM=dumb` is set, then writes data to stdout and diagnostics to stderr.
The capture layer is a pipe pair or a pseudo-terminal, and it merges or separates the two streams as the harness chooses.
The wait status carries the verdict separately from the bytes.
The harness bounds what it keeps, either by cutting an excerpt or by spooling to a file and returning a path, and the result enters the agent's context where every byte costs tokens and every ambiguity costs another turn.
The agent's next command closes the loop, so a command that wastes bytes, hides its verdict, or lies about success is paid for again on every later turn.

## How it works

### What a harness actually receives

A command has three channels back to its caller: standard output, standard error, and its exit status.
POSIX defines each utility's output in the STDOUT section, its diagnostics in the STDERR section, and its verdict in the EXIT STATUS section (POSIX.1-2024 XCU 1.4).
The default for STDERR is that the stream is used only for diagnostic messages, and "A diagnostic message shall be written to standard error whenever an error condition occurs" (POSIX.1-2024 XCU 1.4, CONSEQUENCES OF ERRORS).
The same section says the format of diagnostics is unspecified and that its language should follow `LC_MESSAGES`, so error text is a human interface, not a contract (POSIX.1-2024 XCU 1.4, STDERR).

What the caller does with the two streams is the harness's choice, and the sibling note [[How-Agents-Execute-Shell]] owns that mechanism.
This note assumes the worst useful case: both streams may be merged into one byte sequence, there may be no terminal, and the verdict is read from the wait status only.

### Exit status: one byte of verdict

The shell derives a command's exit status as follows (POSIX.1-2024 XCU 2.8.2).
A command that is not found has status 127.
A command that is found but not executable has status 126.
A command terminated by a signal has a status greater than 128 that identifies the signal in an implementation-defined manner, and shells may assign a value above 255 for it.
Otherwise the status is the `WEXITSTATUS` of the wait status, which for a C program is the value passed to `exit` modulo 256.

The signal encoding is where shells differ.
In the shell matrix a child killed by `SIGKILL` reads 137 (128 plus 9) in most shells, 265 (256 plus 9) in ksh93, and 393 (384 plus 9) in yash.
In this session `/bin/sh` (bash 3.2.57), bash 5.3.20, zsh 5.9.2 and dash 0.5.13.5 gave 137 and macOS ksh93u+ 2012-08-01 gave 265 for `/bin/sh -c 'kill -9 $$'`.
`exit` with a value above 255 is mostly not specified: for an `n` that is not an unsigned decimal integer, is 256, or is above 256 without matching a status the shell assigns to a signalled command, "the wait status of the shell or subshell is unspecified", and a value above 256 that does match such a status makes the shell terminate by that signal (POSIX.1-2024 XCU 2.15 Special Built-In Utilities, exit).
Every shell run here reduced `(exit 300)` to 44, but that is behavior, not a guarantee, so a tool must never encode information above 255.

Standard utilities define their own numbers, and the common pattern is three-valued.
`grep` returns 0 when a line was selected, 1 when no line was selected, and greater than 1 on error (POSIX.1-2024 XCU grep, EXIT STATUS).
`diff` returns 0 for no differences, 1 for differences, and greater than 1 on error (POSIX.1-2024 XCU diff, EXIT STATUS).
POSIX tells applications to test for success rather than for one specific failure value, because a utility may list `>1` and return 2 or 3 or others (POSIX.1-2024 XCU 1.4, EXIT STATUS).
GNU `ls` uses 0, 1 for a minor problem such as an entry that disappeared mid-listing, and 2 for serious trouble such as a failure to stat a command-line argument (coreutils master `src/ls.c`, enum values `LS_MINOR_PROBLEM` and `LS_FAILURE`, function `set_exit_status`, as of 2026-11).
The BSD `sysexits.h` family (64 for usage, 65 for bad data, 66 for a missing input, 69 for an unavailable service, 70 for an internal error, up to 78) exists, but its own manual page calls the interface deprecated and discourages its use (FreeBSD sysexits(3), as of 2026-11).

The agent-specific wrinkle is that a harness classifies the status for you.
In Claude Code, a Bash command that exits 1 counts as a normal result only when the tool recognizes 1 as benign for that command: `grep`, `rg`, `egrep`, `fgrep`, `find`, `diff`, `test`, `[`, `git diff` and `git grep`.
Every other command that exits 1 is a failure, "even when exit 1 is a benign informational outcome", with `pgrep`, `jq -e` and `cmp` named as examples (Claude Code tools reference, Bash tool behavior, Output limits, as of 2026-11).
A custom query tool that copies `grep`'s "1 means no match" therefore looks like a failure to that harness, and the failure path keeps less of the output.

### Streams and ordering: why merged output lies

C and POSIX define stdout as fully buffered when it is not an interactive device and stderr as not fully buffered (POSIX.1-2024 XSH 2.5, Standard I/O Streams).
The Linux manual says the same in different words: unbuffered streams appear "as soon as written", block-buffered streams save up characters and write them as a block, and line-buffered streams flush at a newline or when input is read from a terminal (setbuf(3)).
glibc allocates the buffer lazily, marks it line buffered only if the descriptor is a character device that is a terminal, and otherwise sizes it as `BUFSIZ` reduced to `st_blksize` when that is smaller (glibc release/2.40 `libio/filedoalloc.c`, `_IO_file_doallocate`).
musl's first write to stdout clears line buffering when `ioctl(TIOCGWINSZ)` fails, which is its terminal test (musl `src/stdio/__stdout_write.c`, `__stdout_write`).
Because musl's stdout starts line buffered, that first write already carries the first complete line, so on Alpine the first stdout line still appears in program order and only the later ones are held back (lab `bufprobe order` and `bufprobe crash`, measured in the Alpine 3.22 matrix image, 2026-12).
Python's `-u` and `PYTHONUNBUFFERED` make stdout and stderr unbuffered, so interpreters need an explicit switch (Python command line reference).

Three consequences matter to an agent.
First, when a harness merges stderr into stdout through one pipe, a program that interleaves `printf` and `fprintf(stderr, ...)` is reordered: all stderr lines arrive before any stdout line, because stdout is flushed only at exit or when its buffer fills.
Second, a process killed by the harness on a timeout loses whatever sat in its stdio buffer, so the agent sees an empty result for a command that had been making progress.
Third, the flush point is not portable: the lab's `bufprobe fill` measured 16384 bytes before the first flush on macOS 27.3 arm64, 4096 bytes with glibc on Debian 13 (the glibc rule above, `BUFSIZ` reduced to the pipe's `st_blksize`), and 1024 bytes with musl on Alpine 3.22 (measured in the shell matrix images, 2026-11).
The cure is in the tool: flush at record boundaries, or write each progress record with one `write`, and never rely on the buffer being large or small.
The mechanism is covered in depth in [[stdio-Buffering-and-stdbuf]] and the pipe atomicity bound that makes whole-line writes safe is in [[PIPE_BUF-and-Write-Atomicity]].

### Terminal detection: presentation may change, content may not

A program asks whether a descriptor is a terminal with `isatty`, which returns 1 for a terminal and 0 otherwise (POSIX.1-2024 XSH isatty; isatty(3)).
The shell exposes it as `test -t fd`, true "if file descriptor number file_descriptor is open and is associated with a terminal" (POSIX.1-2024 XCU test).
Standard utilities already branch on it.
`ls` defaults to one entry per line on a non-terminal and to an implementation-defined format on a terminal (POSIX.1-2024 XCU ls, STDOUT), and GNU `ls` caches `isatty(STDOUT_FILENO)` in `stdout_isatty` and picks `many_per_line` on a terminal and `one_per_line` otherwise (coreutils master `src/ls.c`, `stdout_isatty` and `decode_switches`).
Git colors only output written to a terminal when `color.ui` is `auto`, which "is the default since Git 1.8.4", and the per-command keys say the same ("colors are used only when the output is to a terminal", `color.branch`); it starts a pager only "if standard output is a terminal" (git config color documentation; git(1) `--paginate`).
`NO_COLOR` is a convention, not a standard: software that adds ANSI color by default "should check for a NO_COLOR environment variable that, when present and not an empty string (regardless of its value), prevents the addition of ANSI color" (no-color.org).

Harnesses split on whether they provide a terminal, so a tool has to be right on both.
On a pseudo-terminal the line discipline rewrites output: with `ONLCR` set, each newline is transmitted as a carriage return and newline (POSIX.1-2024 XBD 11.2.3, Output Modes, an XSI feature; `stty onlcr`).
The lab measured `printf 'a\n'` as `61 0d 0a` through a pty and `61 0a` through a pipe.
`ttyrun.c` compiled with `-O2 -Wall -Wextra -Werror -D_FORTIFY_SOURCE=2` on Debian 13 (glibc) and Alpine 3.22 (musl), and on Debian it gave the same `61 0d 0a` (matrix images, 2026-11).
Progress meters are the costly case: a meter that rewrites one line with `\r` is invisible on a terminal and a flood in a capture, because nothing interprets the carriage returns.
The lab's meter produced 5001 bytes for 1000 updates in carriage-return mode and 141 bytes in one-line-per-10-percent mode.
The rule that keeps this safe is that terminal detection may change presentation (color, columns, a pager, a live meter) and never data or the verdict.
The AXI specification states the channel half of that rule directly: "Never mix progress messages into stdout" (AXI SKILL.md, section 6, Output channels).

Interactive features need the same treatment because they hang instead of failing.
A prompt on a captured descriptor blocks until the harness timeout, which in Claude Code defaults to 120000 ms and caps at 600000 ms (as of 2026-11).
Tools expose switches for it: `GIT_TERMINAL_PROMPT=0` stops Git prompting on the terminal for HTTP authentication (git(1)), `GIT_PAGER=cat` or an empty value stops it launching a pager (git(1)), and `BatchMode yes` in ssh disables password prompts and host key confirmation (ssh_config(5)).
A tool you write should do the same by default when stdin is not a terminal, and the design rules for that live in [[Designing-Commands-for-Agents]].

### Bounding output: budgets, excerpts, and spooling

Every harness bounds what it returns, so a tool should bound it first and decide what survives.
Claude Code streams a command's output to a working file, kills a command whose output passes 5 GB, and reads back up to a window of 30000 characters by default (`BASH_MAX_OUTPUT_LENGTH`, ceiling 150000, or the `bashOutputMaxChars` setting up to 128000) (Claude Code tools reference and environment variables, as of 2026-11).
A valid result over about 30000 characters arrives as the path of a saved file plus a preview of up to the first 2000 characters.
A failure over about 10000 characters arrives as a head-and-tail excerpt "with no file path".
The asymmetry is the design lesson: the harness helps most on success and least on the failure the agent most needs to understand, so a tool that can fail with long output must make the useful part survive an excerpt.

Three habits follow.
Put the verdict and the summary where an excerpt keeps them, which is the first and last lines, and never only in the middle.
Say when output was cut and where the rest is, with the size, so the agent can decide whether to read it.
Never shorten a pipeline with `| tail` or `| head` without handling the status: the pipeline's status is the last command's unless `pipefail` is on (POSIX.1-2024 XCU 2.9.2, Pipelines), and `pipefail` itself is a POSIX.1-2024 addition (POSIX.1-2024 XCU 2.15, set).
`head` can also close the pipe early, which sends the upstream writer `SIGPIPE`, see [[SIGPIPE-and-EPIPE]].
The robust pattern is the lab's `agent-wrap.sh`: send the merged output to a file, keep `$?`, print a bounded view, and exit with the saved status.

Bytes are a proxy for tokens, and the cheap wins are structural.
Default lists to a few fields, give the total count so the agent need not paginate, and truncate large fields with a size hint and an escape hatch (AXI SKILL.md sections 2 to 4).
In the lab, 200 tasks cost 4954 characters as tab-separated rows and 10751 as a single JSON document, a ratio of about 2.2.
The AXI project reports "~40% token savings over equivalent JSON" for its TOON format (AXI SKILL.md section 1, Token-efficient output), which is the upstream's figure and was not re-measured here.

### Machine-readable output is a versioned contract

Human output changes between releases, locales and configurations, so an agent that parses it is parsing a moving target.
Git states the contrast precisely for `git status --porcelain`: the output "will remain stable across Git versions and regardless of user configuration", and color is always off in it (git-status documentation).
`-z` terminates entries with NUL instead of LF, which removes the ambiguity when a name contains a newline (git-status documentation).
POSIX itself flags the problem for pathnames: when a requested action writes pathnames with a newline terminator and a name contains a newline, that "should be treated as an action that cannot be performed", and a future version may require an error (POSIX.1-2024 XCU 1.4, CONSEQUENCES OF ERRORS, note).

Rules for a tool's structured mode: emit one self-contained document or one record per line, escape strings by the format's rules, put nothing else on stdout, and keep field names and meanings stable under a version.
The lab's `--json` mode returns one object with `count`, `total` and `tasks`, so an empty result is `{"count":0,"total":1,"tasks":[]}` and not silence.
Escaping must handle backslash before quote, which is why the lab's `sed` doubles backslashes first.

### Error messages that let an agent recover in one turn

A good error answers what failed, why, and what to run next, in a form that names real values and nothing else.
Compare "error" with `taskq: error: cannot read the task file /work/missing.tsv` followed by `taskq: help: check that the path exists and is readable`.
The lab's rules, each backed by a test:

- Errors go to stderr, one `error:` line and zero or more `help:` lines, and stdout stays empty on failure so a consumer never mistakes diagnostics for data (POSIX.1-2024 XCU 1.4).
- Exit 2 for a usage error and 1 for a runtime failure, so a retry decision needs one comparison.
- Fail on an unknown flag instead of ignoring it: "A dropped flag is worse than an error: the agent gets plausible-looking output it believes is scoped or filtered" (AXI SKILL.md section 6, Fail loud on unrecognized input).
- Say "nothing matched" as a successful answer: `count: 0 of 1 total` and `no tasks match state=closed`, exit 0 (AXI SKILL.md section 5, Definitive empty states).
- Make mutations idempotent: closing a closed task prints `already closed (no-op)` and exits 0 (AXI SKILL.md section 6, Idempotent mutations).
- Echo input only after stripping control characters and cutting it to a bound, because the value may come from an attacker.

One AXI rule conflicts with POSIX and deserves a decision.
The AXI specification sends structured errors to stdout and calls stderr the place for "debug logging, progress indicators, diagnostics (agents don't read this)" (AXI SKILL.md section 6, Output channels).
That is a statement about particular harnesses, not about Unix: harness behavior is owned by [[How-Agents-Execute-Shell]], and the safe design for an unknown harness is stderr plus a non-zero status, with stdout empty.
Where you control the harness and know it returns only stdout on success, emitting the same `error:` line to stdout is a defensible, documented exception, at the cost of mixing diagnostics into data for any pipeline consumer.

## Numbers and limits

| Quantity | Value | Source and date |
| --- | --- | --- |
| Exit status range for a normal exit | 0 to 255 (value modulo 256) | POSIX.1-2024 XCU 2.8.2 |
| Reserved shell statuses | 127 not found, 126 not executable, above 128 for a signal | POSIX.1-2024 XCU 2.8.2 |
| Status of a child killed by `SIGKILL` | 137 in most shells, 265 in ksh93, 393 in yash | shell matrix, 2026-10; 137 and 265 re-measured here, 2026-11 |
| `exit 300` in a subshell | 44 in bash 3.2, bash 5.3, zsh, dash 0.5.13.5 and ksh93u+; unspecified by POSIX | measured here, macOS 27.3 arm64, 2026-11; POSIX.1-2024 XCU 2.15 |
| Claude Code inline limit, valid result | about 30000 characters, then a file path and a 2000-character preview | Claude Code tools reference, as of 2026-11 |
| Claude Code excerpt, failed result | about 10000 characters, head and tail, no file path | Claude Code tools reference, as of 2026-11 |
| Claude Code read-back window | `BASH_MAX_OUTPUT_LENGTH` default 30000, ceiling 150000; `bashOutputMaxChars` up to 128000 | Claude Code env-vars and tools reference, as of 2026-11 |
| Claude Code output kill and spool limits | command killed past 5 GB; saved file truncated past 64 MiB | Claude Code tools reference, as of 2026-11 |
| Claude Code foreground timeout | default 120000 ms, ceiling 600000 ms | Claude Code env-vars, as of 2026-11 |
| stdio buffer before first flush, stdout to a pipe | 16384 bytes on macOS; 4096 with glibc (Debian 13); 1024 with musl (Alpine 3.22) | lab (`bufprobe fill`), macOS 27.3 arm64, Apple clang 21; Linux values measured in the shell matrix images, 2026-11 |
| Default stdio buffer size for a non-terminal stream, glibc | `BUFSIZ`, reduced to `st_blksize` if smaller | glibc release/2.40 `libio/filedoalloc.c`, `_IO_file_doallocate` |
| Carriage-return meter, 1000 updates | 5001 bytes | lab (`progress.sh --force-cr 1000`), `sh` = bash 3.2.57 |
| Line meter, 1000 updates | 141 bytes | lab (`progress.sh --force-lines 1000`), same machine |
| 200 tasks as tab-separated rows and as JSON | 4954 and 10751 characters | lab (taskq test), same machine |
| 101 lines of output through `agent-wrap.sh -b 3 -e 3` | 7 lines plus a marker; 95 lines and 812 bytes omitted | lab, same machine |
| `PIPE_BUF` at `/` | 512 on macOS, 4096 on Linux | shell matrix, 2026-10 |
| Pseudo-terminal size used by the lab | 24 rows by 80 columns | `ttyrun.c` |

## Portability

Rows marked "measured here" were run on the macOS host; rows marked "matrix images" were run with `/bin/sh -c 'kill -9 $$'`, `set -o pipefail` and `[ -t 1 ] | cat` in the Debian 13 and Alpine 3.22 shell matrix images (2026-11); the uutils column is uutils 0.2.2 from the Alpine 3.22 package, run through `uutils <utility>` in the same image, and the terminal rows use the lab's `ttyrun.c` pseudo-terminal runner (2026-11).

| Shell | `set -o pipefail` accepted | Status of a child killed by `SIGKILL` | `[ -t 1 ]` on a pipe | Source |
| --- | --- | --- | --- | --- |
| POSIX sh (2024) | required | greater than 128, implementation-defined | false | POSIX.1-2024 XCU 2.15 set, 2.8.2, test |
| macOS bash 3.2.57 | yes | 137 | false | measured here |
| bash 5.3.20 | yes | 137 | false | measured here |
| zsh 5.9.2 native | yes | 137 | false | measured here |
| zsh 5.9.2 `--emulate sh` | yes | 137 | false | measured here |
| dash 0.5.13.5 | yes | 137 | false | measured here; in the matrix images Debian's dash 0.5.12-12 accepts it while Alpine's dash 0.5.12-r3 rejects it (`Illegal option -o pipefail`), so the lab feature-detects |
| ksh93u+ 2012-08-01 (macOS) | yes | 265 | false | measured here |
| ksh93u+m 1.0.10 | yes | 265 (256 plus N) | false | matrix images (Debian) |
| mksh R59c | yes | 137 (128 plus N) | false | matrix images (Debian and Alpine) |
| yash 2.58.1 | yes | 393 (384 plus N) | false | matrix images (Alpine) |
| posh 0.14.1 | no (`set: pipefail: bad option`) | 137 (128 plus N) | false | matrix images (Debian) |
| BusyBox ash 1.37.0 | yes | 137 (128 plus N) | false | matrix images (Debian and Alpine) |

The lab's scripts are POSIX `sh` and use only `getopts`, `[ -t ]`, `printf` with octal escapes and `$(( ))`.
They also avoid parameter names that native zsh reserves: `agent-wrap.sh` keeps the command's status in `rc`, because zsh makes `status` a read-only alias of `?` and the assignment `status=$?` aborts the script there (shell matrix, zsh 5.9, 2026-12).
The one shell-dependent assertion is the `pipefail` test, which feature-detects with `set -o pipefail` and asserts the masked status where it is unsupported.

| Utility behavior | GNU | BSD and macOS | BusyBox | uutils | Source |
| --- | --- | --- | --- | --- | --- |
| `ls` on a missing operand, status | 2 | 1 | 1 | 2 | GNU `src/ls.c` `set_exit_status`; measured here with macOS `ls` and GNU `gls` 9.12, and in the matrix images with GNU `ls` 9.7 (Debian), BusyBox 1.37.0 and uutils 0.2.2 (Alpine) |
| `ls` on a missing operand, message in the C locale | `cannot access '/x': No such file or directory` | `/x: No such file or directory` | `/x: No such file or directory` | `cannot access '/x': No such file or directory` | measured here and in the matrix images; lab asserts it per implementation; uutils measured in the Alpine image |
| `ls` default format on a pipe | one per line | one per line | one per line | one per line | POSIX.1-2024 XCU ls; measured here for macOS `ls`, in the matrix images for GNU, BusyBox and uutils |
| `ls` on a terminal | columns | columns, tab separated | columns, with color escapes by default in Alpine's build | columns | measured here for macOS `ls`; GNU `ls` 9.7 (Debian), BusyBox 1.37.0 and uutils 0.2.2 (Alpine) through `ttyrun` in the matrix images; GNU per `src/ls.c` |
| `grep` no match status | 1 | 1 | 1 | not provided | POSIX.1-2024 XCU grep; measured here for macOS `grep`, in the matrix images for GNU grep 3.11 and BusyBox; `uutils --list` in the Alpine image names no `grep` |
| `grep` binary-file message | stderr since 3.5, `grep: FOO: binary file matches` | stdout, `Binary file (standard input) matches` | none, the matching line is printed | not provided | GNU grep NEWS 3.5 and GNU grep 3.11 in the matrix images; measured here for macOS `grep` 2.6.0-FreeBSD; BusyBox 1.37.0 in the matrix images; no `grep` in uutils 0.2.2 |
| `wc -c` output on stdin | no padding | padded with leading spaces | no padding | no padding | measured here for macOS `wc`, in the matrix images for GNU `wc` 9.7, BusyBox and uutils 0.2.2; the lab normalizes with `$(( ))` |

## Worked example

The [lab](../labs/22-agent-friendly-output-and-errors/) holds `taskq.sh` (a small query CLI that follows the rules above), `agent-wrap.sh` (bounded output with the status kept), `progress.sh` (a meter that behaves by terminal), `emit.sh` (a noisy command), and two C probes: `ttyrun.c` runs a command on a pseudo-terminal and `bufprobe.c` shows stdio buffering on a pipe.
The bats file has 28 tests, and every test that runs a script does so through `run_lab` or `run_lab_c` so the matrix can swap the shell.

The first excerpt is a simplified excerpt of `agent-wrap.sh`: option parsing and the usage and directory checks are omitted.

```sh
"$@" >"$out" 2>&1 </dev/null
rc=$? # not "status": zsh makes status a read-only alias of ?

total=$(awk 'END { print NR }' "$out")
bytes=$(wc -c <"$out")
bytes=$((bytes + 0))
printf 'exit: %d\n' "$rc"
if [ "$total" -le $((begin + end)) ]; then
  cat "$out"
else
  head -n "$begin" "$out"
  printf '... %d lines omitted (%d bytes total); full output: %s\n' "$((total - begin - end))" "$bytes" "$out"
  tail -n "$end" "$out"
fi
exit "$rc"
```

Run on `emit.sh 100 3`, a command that prints 100 lines, warns on stderr, and fails with status 3, with a three-line head and tail (output captured here, `sh` = bash 3.2.57, with the scratch directory shortened):

```text
exit: 3
line 1
line 2
line 3
... 95 lines omitted (812 bytes total); full output: DIR/output.txt
line 99
line 100
warn: emit finished
```

The wrapper's own exit status was 3, and the test asserts that line for line.
The verdict is the first line, the stderr warning survives in the tail, and the marker names the file and the size.
Stdin is `/dev/null`, so a command that reads instead of failing gets end-of-file.

The second example is `taskq.sh` on one data file, first on a pipe and then on a pseudo-terminal through `ttyrun` (captured here and shown through `cat -v`; `<CR>` stands for the carriage return and `<ESC>` for the escape byte that `cat -v` prints with a caret).

```text
$ taskq.sh list --state open | cat -v
count: 3 of 5 total
id	state	title
1	open	Fix auth bug
3	open	Title with "quotes" and back\slash
4	open	Plain

$ ttyrun taskq.sh list --state open | cat -v
count: 3 of 5 total<CR>
id	state	title<CR>
1	<ESC>[1mopen<ESC>[0m	Fix auth bug<CR>
3	<ESC>[1mopen<ESC>[0m	Title with "quotes" and back\slash<CR>
4	<ESC>[1mopen<ESC>[0m	Plain<CR>
```

Only presentation changed: bold on the state word and a carriage return per line.
The rows, the count and the exit status are identical, which is the rule the test enforces.
The error contract is exercised the same way:

```text
$ taskq.sh list --stat closed          # stdout empty, exit 2
taskq: error: unknown flag --stat for list
taskq: help: valid flags: --state open|closed, --json
$ taskq.sh close 1 ; taskq.sh close 1  # both exit 0
task 1: closed
task 1: already closed (no-op)
$ taskq.sh close 9                     # exit 1
taskq: error: no task with id 9
taskq: help: run `taskq list` to see the ids
```

The buffering probe shows why merged streams need care.
`bufprobe order default 2>&1 | cat` printed `ERR 1`, `ERR 2`, `ERR 3`, `OUT 1`, `OUT 2`, `OUT 3`, and the `line` and `none` modes printed the program order `OUT 1`, `ERR 1`, `OUT 2`, and so on.
`bufprobe crash default`, which prints `started` and `before crash` and then sends itself `SIGKILL`, printed nothing, and `bufprobe crash line` printed both lines.
With musl (Alpine 3.22 matrix image) `order default` printed `OUT 1` first and then `ERR 1`, `ERR 2`, `ERR 3`, `OUT 2`, `OUT 3`, and `crash default` printed `started` only, so the lab branches on `bufprobe libc`, the C library the probe was compiled against.
The full bats run (macOS 27.3 arm64, bats 1.14.0, `sh` = bash 3.2.57) passed 27 of 28 tests on its first run; the failing test exposed a real defect in `taskq.sh` (it cut echoed values to 60 bytes, which truncated the file path in its own error message), the bound was raised to 200 and the changed tests were rerun and passed.

## Pitfalls

> [!warning] A pipeline into `tail` or `head` erases the verdict
> Trigger: an agent shortens noisy output with `build 2>&1 | tail -n 20`.
> Symptom: the command's status is `tail`'s, 0, so a failed build looks like a success; the lab shows `emit.sh 10 3 | tail -n 1` reporting 0 (POSIX.1-2024 XCU 2.9.2).
> Fix: write to a file and keep the status (`agent-wrap.sh`), or run under `set -o pipefail` where it is supported, and print the verdict first.

> [!warning] Merged stderr overtakes block-buffered stdout
> Trigger: a harness sends both streams into one pipe and the program prints to both through stdio.
> Symptom: the error appears before the output that led to it, and a timeout kill loses unflushed lines; the lab reproduces both with `bufprobe`.
> Fix: flush at record boundaries or set line buffering (`setvbuf`, `stdbuf`, `python -u`); keep narrative on one stream.

> [!warning] "No match" as exit 1 reads as failure
> Trigger: a custom query tool returns 1 for an empty result, as `grep` does.
> Symptom: Claude Code treats the call as a failure, because it recognizes 1 as benign only for `grep`, `rg`, `egrep`, `fgrep`, `find`, `diff`, `test`, `[`, `git diff` and `git grep`, and then returns at most about 10000 characters with no file path (as of 2026-11).
> Fix: return 0 and print an explicit empty state, and offer an opt-in flag such as `--exit-status` for scripts that want the three-valued form.

> [!warning] Progress meters flood a capture
> Trigger: a tool rewrites one line with carriage returns without testing for a terminal.
> Symptom: the lab's meter wrote 5001 bytes for 1000 updates where a line per 10 percent wrote 141; and the usual cure, `curl --silent`, hides error messages as well unless `--show-error` is added (curl `--silent` documentation).
> Fix: test `isatty(2)` for live meters, print sparse lines otherwise, and keep `--fail` caveats in mind, since curl warns that it "is not fail-safe", especially for 401 and 407 (curl `--fail` documentation).

> [!warning] A prompt blocks until the harness timeout
> Trigger: `git` asks for credentials, `ssh` asks for a password or a host key, or a pager opens.
> Symptom: the call returns only after the harness timeout, 120000 ms by default in Claude Code, with no output (as of 2026-11).
> Fix: set `GIT_TERMINAL_PROMPT=0`, `GIT_PAGER=cat` and `ssh -o BatchMode=yes`, and read stdin from `/dev/null` for anything that should not ask.

> [!warning] Parsing diagnostic text
> Trigger: a script or agent matches on an error message.
> Symptom: the same failure reads `cannot access '/x': No such file or directory` with status 2 from GNU `ls` and `/x: No such file or directory` with status 1 from macOS `ls`, and `LC_MESSAGES` can translate either (lab; POSIX.1-2024 XCU 1.4, STDERR).
> A concrete upstream change: GNU grep 3.5 moved the binary-file notice to stderr and reworded it from `Binary file FOO matches` to `grep: FOO: binary file matches`, so that `grep PATTERN FILE | wc` stopped counting it as a matching line (GNU grep NEWS, 3.5, 2020-09-27).
> Fix: branch on the exit status and on structured output; pin `LC_ALL=C` when you must read text.

> [!warning] Echoing untrusted bytes
> Trigger: a tool prints a filename, a task title, a flag value or a web response verbatim.
> Symptom: terminal escape sequences reach a terminal, and instruction-like text reaches the model as if it were data from the user; the lab's `taskq.sh` strips control characters from task text and from echoed input, and bounds echoed values to 200 bytes.
> Fix: strip or escape control characters, bound lengths, and delimit untrusted text; see [[Terminal-Escape-Injection]].

> [!warning] The failure the agent needs is the one the harness cuts hardest
> Trigger: a test run fails with 40 MB of log.
> Symptom: only a head-and-tail excerpt of about 10000 characters returns, with no path to the rest, so the first failing test may be in the missing middle (Claude Code tools reference, as of 2026-11).
> Fix: have the runner print failing test names at the end, or spool to a file and print the verdict, the last lines and the path, as `agent-wrap.sh` does.

## Security and robustness

Tool output is an input channel into the model, and anything an attacker can write into a file, a filename, a commit message, a web page or an error body can arrive in it.
The defenses are layered: strip control characters from echoed data (the lab uses `tr -d` over the C0 range and DEL), bound every echoed length, keep untrusted text in clearly delimited data fields, and never concatenate it into a `help:` line that suggests a command.
Stripping is lossy by design: it removes the ESC byte and leaves `[31m` visible, which is safe and slightly ugly, and a tool that must preserve bytes should escape them (`cat -v` style) instead.

Do not let diagnostics leak secrets.
Error paths often print a URL with a token, a header, an environment dump or a command line, and traces under `set -x` print expanded values.
Redact at the source and keep the verbose cause behind an explicit `--debug` or a log file; see [[Secrets-in-argv-env-and-History]].

Bound resources, not only text.
A runaway producer fills the disk when output is spooled, and Claude Code itself kills a command at 5 GB of output (as of 2026-11), so a tool should have its own cap or a `timeout` (see [[Timeouts-in-Scripts]]).
`agent-wrap.sh` creates its scratch directory with `mktemp -d`, never removes anything, and never lets an argument pick a directory that it later deletes.
Idempotent commands and clear exit codes are also a safety property: an agent that retries after an ambiguous failure must not repeat a side effect, which is the point of `already closed (no-op)` returning 0 (see [[Idempotent-Scripts]]).

## The principal's view

The decision is whether the output contract is an interface you own or an accident you inherit.
For tools you author, treat stdout, stderr, the exit codes and the structured format as a versioned API with golden tests, the way the lab pins every line of `taskq.sh`, and review changes to them like API changes.
For tools you only wrap, put one thin adapter between the tool and the agent that fixes the verdict, bounds the output and spools the rest, because rewriting a dozen upstream CLIs is not an option and the adapter is where the harness's limits are known.
`agent-wrap.sh` is that adapter in miniature.

Place bounding in the tool when the tool knows what matters, and in the harness when it does not.
A tool can print "3 failed" at the end and name the failing tests; a harness can only cut at fixed offsets.
Do both: the tool for semantics, the harness for the hard ceiling.

The trade-offs are real.
Terse structured output saves tokens and costs debuggability, so keep the raw cause one flag or one file away instead of deleting it.
Hiding dependency names from error text, as AXI recommends, makes recovery one turn shorter and makes human triage slower.
Exit 0 for an empty result suits an agent and surprises a script written for `grep` semantics, so offer both with a flag and document the default.
Whether errors go to stdout or stderr should be decided per known harness and documented, with stderr plus a non-zero status as the safe default.

Use a different tool when the shape of the problem changes.
When the result is large or needs filtering, write it to a file and query it with `jq` or a database from the shell (see [[When-to-Stop-Using-Text-Tools]] and [[jq-Language]]).
When the interface needs typed arguments, schema validation or a permission model that a shell cannot give, a typed tool interface is the better surface than a text protocol over a pipe.
When the work is interactive by nature, keep the interactive tool for humans and give agents a separate non-interactive entry point, not one binary that guesses.

## Interview questions

> [!question] L5: Why is `make 2>&1 | tail -n 20` a poor way to limit output for an automated caller?
>
> > [!success]- Answer
> > The status of a pipeline is the status of its last command unless `pipefail` is set (POSIX.1-2024 XCU 2.9.2).
> > So the caller sees `tail`'s 0 even when `make` failed.
> > Capture to a file, save `$?`, print a bounded view, and exit with the saved status, or enable `pipefail` where it exists.
> >
> > Follow-up: What does `pipefail` do if the writer is killed by `SIGPIPE` because `head` closed the pipe?

> [!question] L5: What do the exit statuses 0, 1 and 2 mean for `grep`, and why must a caller not treat 1 as an error?
>
> > [!success]- Answer
> > 0 means a line was selected, 1 means no line was selected, and greater than 1 means an error (POSIX.1-2024 XCU grep).
> > Status 1 is an answer, not a failure, so a caller that treats every non-zero status as an error will misread an empty search.
> > Test for 0 and for greater than 1 separately.
> >
> > Follow-up: How does a harness that classifies exit 1 as failure for unknown commands change how you design a query tool?

> [!question] L5: Predict the output of `prog 2>&1 | cat`.
>
> The program prints `OUT n` with `printf` and `ERR n` with `fprintf(stderr, ...)` alternately for n from 1 to 3.
> In what order do the six lines appear?
>
> > [!success]- Answer
> > `ERR 1`, `ERR 2`, `ERR 3`, `OUT 1`, `OUT 2`, `OUT 3`.
> > Stdout is block buffered because it is a pipe, stderr is not buffered, and stdout is flushed at exit (POSIX.1-2024 XSH 2.5).
> > With line buffering or no buffering the order is `OUT 1`, `ERR 1`, `OUT 2`, and so on, which the lab asserts.
> >
> > Follow-up: What happens to the `OUT` lines if the process is killed with `SIGKILL` before it exits?

> [!question] L6: Debug this script.
>
> It is meant to print the last 20 lines of a build and fail when the build fails, yet it exits 0 on a failed build.
>
> ```sh
> out=$(make 2>&1 | tail -n 20)
> echo "$out"
> exit $?
> ```
>
> > [!success]- Answer
> > Two bugs stack.
> > The substitution's pipeline reports `tail`'s status, so `make`'s failure is lost, and `$?` after `echo` is `echo`'s 0, not the build's.
> > Fix: `make >build.log 2>&1; rc=$?; tail -n 20 build.log; exit "$rc"`, which keeps the full log and the real status.
> >
> > Follow-up: How would you also tell the agent that the output was cut and where the full log is?

> [!question] L6: A tool must report that a config file is missing.
>
> Specify the message, the stream and the status.
>
> > [!success]- Answer
> > Write one line to stderr that names the real value: `tool: error: cannot read config /path/x`, plus a `help:` line with the next step, and nothing on stdout.
> > Exit with a usage code if the path came from a bad argument and with the runtime failure code if the path is valid but unreadable.
> > Strip control characters and bound the echoed path, because the value may be untrusted.
> >
> > Follow-up: Why should the message not be the only way a program learns the failure kind?

> [!question] L6: Why do tools check `isatty`, and what must a tool not change when it does?
>
> > [!success]- Answer
> > Presentation features such as color, columns, pagers and live progress meters assume a person at a terminal, so tools enable them only when the descriptor is a terminal (POSIX.1-2024 XSH isatty).
> > A tool must not change the data or the exit status, or the same command gives different answers under a pipe and a pty.
> > Honor `NO_COLOR` and `TERM=dumb` as well.
> >
> > Follow-up: What new bytes does a pty add even when the tool prints nothing special?

> [!question] L7: How do you make a 40 MB test log diagnosable when the harness keeps only about 10000 characters, head and tail, with no path, for a failed command?
>
> > [!success]- Answer
> > Make the useful part survive an excerpt: have the runner print the verdict first, the failing test names and their first error lines last, and write the full log to a file whose path is printed.
> > Wrap commands you do not control with a spooling adapter like `agent-wrap.sh`.
> > Raise the read-back window only as a stopgap: `BASH_MAX_OUTPUT_LENGTH` widens the window the excerpt is cut from but "doesn't raise the inline ceilings", so the failed result is still about 10000 characters and still has no path (Claude Code environment variables, as of 2026-11).
> >
> > Follow-up: What would you measure to decide the right head and tail sizes?

> [!question] L7: Design the output contract for fifty internal CLIs that agents will call.
>
> What do you standardize and how do you keep it from drifting?
>
> > [!success]- Answer
> > Standardize the channels (data on stdout, diagnostics on stderr), exit codes (0, 1, 2 with a documented fourth for partial results if needed), a stable `--json` document with counts and an explicit empty state, no prompts when stdin is not a terminal, honoring `NO_COLOR`, and a bounded default size with a way to ask for more.
> > Enforce it with a shared library and a conformance suite that runs each tool under a pipe and a pty with golden outputs, as this lab does for one tool.
> > Version the structured format and treat changes as API changes.
> >
> > Follow-up: Which of these rules would you relax for a tool whose only users are humans?

> [!question] L7: Tool output can carry text that tries to instruct the model.
>
> What is your defense design, and where does it stop working?
>
> > [!success]- Answer
> > Treat all tool output as data: strip control characters, bound lengths, keep untrusted text in delimited fields, and never place it in a suggested command or a `help:` line.
> > Prefer escaping over deletion when bytes must survive.
> > This reduces terminal-escape and format-confusion attacks but cannot stop a model from being persuaded by plain, well-formed text, so the real boundary is permissions and the guards in [[Command-Safety-Guards]], not the output filter.
> >
> > Follow-up: Which parts of the filter would you test, and how?

## Related

Prerequisites: [[Designing-Commands-for-Agents]]

Next: [[Exit-Code-Contracts]]

See also: [[How-Agents-Execute-Shell]], [[Quoting-Across-Tool-Boundaries]], [[Command-Safety-Guards]], [[Agent-Shell-Sandboxing-Seatbelt-and-Landlock]], [[stdio-Buffering-and-stdbuf]], [[Pseudo-Terminals]], [[Terminal-Escape-Injection]], [[pipefail-and-PIPESTATUS]], [[SIGPIPE-and-EPIPE]], [[Exit-Status-and-Wait-Status]], [[Argument-Parsing-and-CLI-Design]], [[Logging-from-Scripts]], [[Four-Userlands-GNU-BSD-BusyBox-uutils]], [[13-Agentic-AI/Agentic-Harness/components/axi|AXI principles]]

Across the vault: [[CLI-Design-and-Agent-Friendly-Interfaces-AXI]], [[Designing-Agent-Friendly-APIs-AXI-Principles-Token-Efficiency-and-Next-Step-Hints]].

## Further reading

- [POSIX.1-2024 XCU 1.4 Utility Description Defaults](https://pubs.opengroup.org/onlinepubs/9799919799/utilities/V3_chap01.html): the STDERR, EXIT STATUS and CONSEQUENCES OF ERRORS defaults that every standard utility follows.
- [POSIX.1-2024 XCU 2.8.2 and 2.9.2](https://pubs.opengroup.org/onlinepubs/9799919799/utilities/V3_chap02.html): exit status of commands, signal statuses, and the pipeline status table with `pipefail`.
- [POSIX.1-2024 XSH 2.5 Standard I/O Streams](https://pubs.opengroup.org/onlinepubs/9799919799/functions/V2_chap02.html): the rule that stdout is fully buffered unless it is an interactive device.
- [Claude Code tools reference](https://code.claude.com/docs/en/tools-reference): the timeout and output limits, and the exit-1 classification that shape what an agent receives.
- [AXI specification](https://raw.githubusercontent.com/kunchenguid/axi/main/.agents/skills/axi/SKILL.md): a concrete rule set for agent-facing CLIs, including its stdout-for-errors choice.
- [NO_COLOR](https://no-color.org/): the one-paragraph convention for disabling color.
- [git-status documentation](https://raw.githubusercontent.com/git/git/master/Documentation/git-status.adoc): the porcelain format as an example of a stable machine contract.
- [glibc `_IO_file_doallocate`](https://sourceware.org/git/?p=glibc.git;a=blob_plain;f=libio/filedoalloc.c;hb=refs/heads/release/2.40/master): where stdio chooses line or full buffering and the buffer size.
- [GNU grep NEWS](https://raw.githubusercontent.com/gnu-mirror-unofficial/grep/master/NEWS): a real change to a diagnostic's stream and wording and its stated reason.
