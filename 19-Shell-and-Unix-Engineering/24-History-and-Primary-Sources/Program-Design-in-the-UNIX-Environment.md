---
type: paper
track: [sde, distinguished]
level:
status: solid
last_reviewed:
sources:
  - "https://harmful.cat-v.org/cat-v/unix_prog_design.pdf"
  - "https://harmful.cat-v.org/cat-v/"
  - "https://archive.org/stream/bstj57-6-1899/bstj57-6-1899_djvu.txt"
  - "https://pubs.opengroup.org/onlinepubs/9799919799/utilities/cat.html"
  - "https://pubs.opengroup.org/onlinepubs/9799919799/utilities/ls.html"
  - "https://pubs.opengroup.org/onlinepubs/9799919799/utilities/more.html"
  - "https://pubs.opengroup.org/onlinepubs/9799919799/utilities/test.html"
  - "https://pubs.opengroup.org/onlinepubs/9799919799/utilities/V3_chap01.html"
  - "https://pubs.opengroup.org/onlinepubs/9799919799/utilities/V3_chap02.html"
  - "https://pubs.opengroup.org/onlinepubs/9799919799/basedefs/V1_chap12.html"
  - "https://pubs.opengroup.org/onlinepubs/9799919799/functions/isatty.html"
  - "https://pubs.opengroup.org/onlinepubs/9799919799/functions/write.html"
  - "https://raw.githubusercontent.com/coreutils/coreutils/master/src/cat.c"
  - "https://raw.githubusercontent.com/coreutils/coreutils/master/src/ls.c"
  - "https://raw.githubusercontent.com/coreutils/coreutils/master/NEWS"
  - "https://raw.githubusercontent.com/freebsd/freebsd-src/main/bin/cat/cat.c"
  - "https://raw.githubusercontent.com/freebsd/freebsd-src/main/bin/ls/ls.c"
  - "https://raw.githubusercontent.com/mirror/busybox/master/coreutils/cat.c"
  - "https://raw.githubusercontent.com/mirror/busybox/master/coreutils/ls.c"
  - "https://raw.githubusercontent.com/uutils/coreutils/main/src/uu/cat/src/cat.rs"
  - "https://raw.githubusercontent.com/9fans/plan9port/master/src/cmd/cat.c"
  - "https://raw.githubusercontent.com/9fans/plan9port/master/man/man1/cat.1"
  - "https://raw.githubusercontent.com/9fans/plan9port/master/man/man1/ls.1"
  - "https://raw.githubusercontent.com/9fans/plan9port/master/man/man1/mc.1"
  - "https://raw.githubusercontent.com/git/git/master/pager.c"
  - "https://raw.githubusercontent.com/git/git/master/Documentation/config/core.adoc"
  - "https://man7.org/linux/man-pages/man7/pipe.7.html"
  - "https://services.nvd.nist.gov/rest/json/cves/2.0?cveId=CVE-2003-0063"
  - "https://services.nvd.nist.gov/rest/json/cves/2.0?cveId=CVE-2008-2383"
  - "https://raw.githubusercontent.com/uutils/coreutils/main/src/uu/ls/src/config.rs"
  - "https://pubs.opengroup.org/onlinepubs/9799919799/basedefs/V1_chap11.html"
---

# Program Design in the UNIX Environment

> [!summary] Claim
> Pike and Kernighan's 1984 paper argues that a function belongs in exactly one place, either in a small program that does one job and composes through byte streams or in the environment (shell, terminal, pager) that serves every program, and that adding it as an option to a program that already does something else costs every user and every later program.

Part of [History and Primary Sources](README.md) in [Shell and Unix Engineering](../README.md).

## TL;DR

- Mechanism: a UNIX program is a process that reads descriptor 0, writes descriptor 1, and reports on descriptor 2 and in its exit status; the shell, not the program, expands patterns, performs redirection, and builds pipes, so every program inherits those features unchanged.
- Rule: when you need a new function, add an option only to a program that already has that function; otherwise write a new program that is general, defaults to the common case, and cooperates with others (paper section 3).
- Trap: output that changes with its destination (`ls` in columns on a terminal, one name per line in a pipe) is the specimen the paper calls "distasteful" and "unique", and a script that parses it breaks when a human runs it by hand.
- Portability fact: POSIX `cat` has one option, `-u` (POSIX.1-2024 `cat`); `-v`, `-n`, `-b`, `-s`, `-e`, `-t` exist in GNU, BSD, BusyBox, and uutils `cat` anyway, and BusyBox's own source comment cites this paper and concedes "this ship has sailed".
- When not to use it: when the job needs state across steps, typed data, or structured errors, a pipeline of text filters is the wrong shape; use a library or a language with data structures (see [[Modern-Shell-Language-Design]]).

## Mental model

```mermaid
flowchart LR
  user["User at a terminal<br/>or script"] --> shell["Shell: globbing,<br/>redirection, pipes,<br/>command substitution"]
  shell -->|"fd 0 / fd 1 / fd 2<br/>argv after expansion"| p1["filter 1<br/>one job"]
  p1 -->|"bytes, no header,<br/>no decoration"| p2["filter 2<br/>one job"]
  p2 -->|"bytes"| out["stdout: file,<br/>pipe, or terminal"]
  term["Terminal / pager:<br/>scrolling, editing,<br/>history"] --- out
  p1 -.->|"diagnostics"| err["stderr"]
  p2 -.->|"exit status"| shell
```

The shell reads the command line once, performs every expansion that is common to all programs, and starts each program with its three descriptors already attached to files, pipes, or a terminal and with an argument vector the program treats as plain strings.
Each filter does one job on a byte stream and passes the result to the next, so a new capability is either another filter on the left or right of a pipe or a change in the shell or terminal that all filters see at once.
Diagnostics leave on a separate descriptor and the verdict leaves as an exit status, so data stays clean.
The terminal and pager sit after the last filter because scrolling, editing, and history are properties of the display, not of any program that writes to it.

## How it works

### The paper in one pass (1984, AT&T Bell Laboratories Technical Journal 63(8) part 2)

Rob Pike and Brian Kernighan wrote it after Pike's USENIX Summer 1983 talk "UNIX Style, or cat -v Considered Harmful" (harmful.cat-v.org, which also records the October 1984 publication).
Its abstract states the thesis: the power of UNIX "comes from a style of program design that makes programs easy to use and, more important, easy to combine with other programs", a style that "depends more on how the programs fit into the programming environment" than on internal design, and that has "often been compromised" as UNIX spread commercially.
The argument has four moves, and each one maps to a mechanism you can still observe.

1. Section 2 uses `cat` as the specimen.
   The UNIX 1st Edition manual page (November 1971, reproduced as the paper's Figure 1) describes `cat` as "concatenate and print", with no options, and says it reads standard input when no file is given.
   The paper notes that the general case (concatenation, `cat file1 file2 >file3`) was the design intent and that printing a file on the terminal, "the special case is the main use of the program."
   A footnote observes that `cat file | program` "has to some degree superseded the shell's `<` operator", which "illustrates that general-purpose constructs - like cat and pipes - are often more natural than convenient special-purpose ones."
2. Section 3 follows the options as they accrete.
   The 7th Edition reported unreadable files instead of ignoring them and added `-u` (unbuffered output), which the paper says "has disappeared again in the 8th Edition".
   Berkeley then added `-s` (squeeze blank lines), `-n` (number lines), `-b` (number non-blank lines), and `-v` (make non-printing characters visible) with `-ve` (mark ends of lines) and `-vt` (change the representation of tab); System V had "similar options and even a clash of naming" because its `-s` means silent about missing files.
   The paper disposes of `-s`, `-n`, `-b` with existing tools (`awk '{ print NR "\t" $0 }' filenames`, packaged as `linenumber`, or `pr -n`).
   For `-v` it concedes that "making strange characters visible is a genuinely new function, for which no existing program is suitable" (`sed -n l` "aborts when given very long input lines" in that era), and still answers "No": cat's job is to collect data, "programs that collect data shouldn't change the data", so the function goes into a new program, `vis`, with its own options such as `-s` to strip.
3. Section 3 also states the decision rule and answers the efficiency objection.
   "Options are appropriately added to a program that already has the right functionality."
   "If there is no such program, then a new program is called for", and the new program should "be as general as possible, its default behavior should match the most common usage, and it should cooperate with other programs."
   On cost, `cat -n -v` is "probably more efficient" than `linenumber file | vis`, but cat "is usually used with no options, so it makes sense to have the common cases be the efficient ones": the research `cat` "is actually about five times faster than the Berkeley and System V versions because it can process data in large blocks instead of the byte-at-a-time processing that might be required if an option is enabled."
4. Section 4 moves from programs to environment, using fast terminals (9600 baud, no longer paper) as the problem.
   Berkeley `ls` ("`lsc`" in the paper) columnates "only if" its output is a terminal; the paper calls this "ad hoc adjustment of the output format depending on the destination" "not only distasteful, it is unique".
   No standard command had the property.
   The better design is a separate columnating program: `ls | 5`, where `2`, `3`, and so on are links to one file running `pr -$0 -t -l1 $*`, with `$0` the program name.
   Paging is likewise a separate program (`pg`, `more`).
   The residual problem is that the pager must be requested, so output that scrolls off the screen is lost; the same applies to command history, mail-reply editing, and any text editing of output.
   Their answer is to move these to the terminal: the Blit lets the user select, edit, and retransmit text "as though they had been typed on the keyboard", so "programs are oblivious to how the text was created".
5. Section 5 concludes: "The key to problem-solving on the UNIX system is to identify the right primitive operations and to put them at the right place."
   "One thing that UNIX does not need is more features."

The paper's own lineage matters for the claim.
The 1978 Bell System Technical Journal foreword by McIlroy, Pinson, and Tague (BSTJ 57(6), the "Style" section, archive.org scan) lists the maxims the paper applies.
The first maxim reads "Make each program do one thing well."
It continues "To do a new job, build afresh rather than complicate old programs by adding new 'features'."
The second maxim reads "Expect the output of every program to become the input to another, as yet unknown, program."
It continues "Don't clutter output with extraneous information."
The pipe mechanism behind the second maxim is the subject of [[McIlroy-and-Pipes]].
Pike and Kernighan's contribution is the worked counterexample: `cat` and `ls` as they had actually drifted, with the cost accounting.

### The contract a program signs

The paper treats the interface as a convention, and POSIX writes the convention down.
The pieces, bottom up:

- Descriptors.
  A new process starts with whatever descriptors its parent chose; the program calls `read(2)` on 0 and `write(2)` on 1.
  Plan 9's `cat` (plan9port `src/cmd/cat.c`, function `cat`) is the whole contract in a few lines: an 8192-byte buffer, a `read` loop on the descriptor, a `write` of exactly what was read, `sysfatal` on a short write or a read error.
  It has no options at all; its manual page (`man/man1/cat.1`) says "Output is buffered in blocks matching the input."
- Standard output is data, standard error is talk.
  POSIX.1-2024 `cat` (STDOUT) says "The standard output shall contain the sequence of bytes read from the input files."
  It continues "Nothing else shall be written to the standard output", and its STDERR section says standard error "shall be used only for diagnostic messages".
  Header lines, banners, color codes, and progress meters on standard output are what the 1978 foreword calls clutter.
- Standard input is the default, and `-` names it.
  POSIX `cat` (OPERANDS): with no operands standard input is used, and a `-` operand reads standard input at that point in the sequence, without closing and reopening it.
  XBD 12.2 Guideline 13 (Utility Syntax Guidelines) says `-` "should be used to mean only standard input (or standard output ...) or a file named -".
- Exit status is the verdict.
  POSIX `cat` (EXIT STATUS): 0 when all inputs were output, greater than 0 on any error.
  This is what makes `cat missing || handle` and `set -e` work, and why the 7th Edition change from ignoring unreadable files to reporting them (paper section 3) mattered.
- Option syntax is a convention enforced by a library.
  XBD 12.2 (Utility Syntax Guidelines) lists 14 guidelines: names of two to nine characters from lowercase letters and digits (Guidelines 1 and 2), single-character options introduced by `-` (3, 4), grouping (5), no optional option-arguments (7), options before operands (9), `--` ends options (10), and any order of options (11).
  `getopt()` and the `getopts` utility implement them.
  (The paper's `5` command is one character, so it would not satisfy Guideline 1, which asks for two to nine.)
- Seekability is part of the contract, not an accident.
  POSIX XCU 1.4 (Utility Description Defaults, INPUT FILES) requires that a standard utility which reads a seekable input file and stops before end-of-file "shall ensure that the file offset in the open file description is properly positioned just past the last byte processed", and for non-seekable files "the state of the file offset ... is unspecified."
  It then says an application "shall not assume that" `tail -n +2 file`, `(sed -n 1q; cat) < file`, and `cat file | (sed -n 1q; cat)` are equivalent.
  This is the precise sense of the paper's footnote: `cat file | prog` gives `prog` a pipe, so `lseek(2)` fails with `ESPIPE` and the program can neither rewind nor hand a file offset to a sibling process; `prog < file` gives it the file (the lab's `seekable` probe shows both).

### What the shell does so programs do not have to

The paper's strongest practical argument is that "the surrounding environment - the shell and the programs it can invoke - provides a uniform access to system facilities."
Each facility below is a section of the shell specification, performed before `execve(2)`:

| Facility | Where specified | What the program sees |
|---|---|---|
| Pathname expansion (`a*`) | POSIX.1-2024 XCU 2.6.6, after field splitting, using 2.14 | A list of matching names as separate `argv` entries; a pattern with no match stays literal (POSIX leaves the failure to the program) |
| Command substitution (`` `cmd` `` and `$(cmd)`) | XCU 2.6.3 | The command's output, trailing newlines removed, split into fields unless quoted |
| Redirection (`<`, `>`, `>>`) | XCU 2.7.1 to 2.7.3 | Descriptor 0 or 1 already open on a file; for `>` the file is already truncated |
| Pipelines (`\|`) | XCU 2.9.2 | Descriptors 0 and 1 connected "as if by creating a pipe", assigned "before any redirection" in the command |
| Quoting | XCU 2.2 | Strings; no program re-parses metacharacters |

The paper's example is the 7th Edition backquote: "No changes were made in any other program when this operator was invented; because the backquote is interpreted by the shell, all programs called by the shell acquire the feature transparently and uniformly."
The counterfactual it names is concrete: if each program interpreted special characters itself, "every program would require (at least) recompilation whenever someone had a new idea."
The same reasoning produced the `cat doc doc.end > doc` trap documented in POSIX `cat` (EXAMPLES): "Because of the shell language mechanism used to perform output redirection ... causes the original data in doc to be lost before cat even begins execution."
GNU `cat` detects only some of these cases after the fact (`input file is output file`, in `src/cat.c`, main loop, using `SAME_INODE` on the two `fstat` results and reporting only when the input offset is behind the output position, or behind end of file under `O_APPEND`).
For `cat doc doc.end > doc` both offsets are 0, so GNU `cat` copies the empty `doc`, then `doc.end`, and exits 0; `cat doc.end doc > doc` and `cat doc >> doc` are diagnosed with status 1 (GNU coreutils 9.7, measured in the shell matrix's Debian image, 2026-11-29).
POSIX permits either outcome: the original data is lost "whether the cat command fails with an error or silently succeeds (the specification allows both behaviors)."

### How the options came back anyway

The paper lost, in the sense that every major `cat` today has the options it argued against.
The details show what "one more option" costs in code.

GNU coreutils `src/cat.c` (master, as of 2026-11) has two completely different engines:

- With no formatting option (`number`, `show_ends`, `show_nonprinting`, `show_tabs`, `squeeze_blank` all false), `main` tries `simple_cat` for small files, then `copy_cat` (which calls `copy_file_range` when both ends are regular files), then `splice_cat` for larger inputs, and falls back to `simple_cat`, a `read` then `full_write` loop with a buffer of at least the output block size (`insize = MAX (insize, outsize)`).
  The file header says "Differences from the Unix cat: Always unbuffered, -u is ignored."
- With any formatting option, it calls the function `cat`, which scans every byte into an output buffer sized `OUTSIZE - 1 + INSIZE * 4 + LINE_COUNTER_BUF_LEN * 2` (the comment in `main` explains why), puts a newline sentinel at the end of the input buffer, and counts lines itself.

So the common case is the fast case, as the paper recommended, but the option code still lives in the same file and the same binary.

FreeBSD `bin/cat/cat.c` (main, as of 2026-11) has the same split: `main` calls `scanfiles(argv, 1)` when any of `bflag`, `Eflag`, `nflag`, `sflag`, `Tflag`, `vflag` is set (`-e`, `-t`, and `-A` set them), and `scanfiles` then runs `cook_cat` (a `getc` loop over a stdio `FILE`, with `fprintf` for line numbers).
Otherwise it runs `in_kernel_copy` and falls back to `raw_cat`, a `read`/`write` loop, when that fails with `EINVAL`, `EBADF`, or `EISDIR`.
The `raw_cat` buffer is the output's `st_blksize` (at least a page), or, for a regular-file output, `MIN(BUFSIZE_MAX, MAXPHYS * 8)` when physical memory exceeds `PHYSPAGES_THRESHOLD` (32 Ki pages) and `BUFSIZE_SMALL` (`MAXPHYS`) otherwise, with `BUFSIZE_MAX` defined as 2 MiB.
Its `SUPPORTED_FLAGS` is `"belnstuvAET"`, or `"lu"` when built as `BOOTSTRAP_CAT`.

I measured the macOS `cat` (`text_cmds-201` by the `what` string; the option string it prints is `-belnstuv`) on a 134,217,728-byte file of repeated text, output to `/dev/null`, three runs each (macOS 27.3, arm64, 2026-11-28):

| Invocation | Seconds (3 runs) |
|---|---|
| `cat file` | 0.015, 0.015, 0.014 |
| `cat -v file` | 3.795, 3.870, 3.795 |
| `cat -n file` | 3.960, 4.042, 3.975 |

That is a ratio above 250, against the paper's "about five times faster" for 1984 hardware; an independent re-run on the same host (2026-11-29, `/usr/bin/time -p`, 0.01 s resolution) gave 0.01 s for `cat` and `cat -u` against 4.00 and 4.47 s for `cat -v`.
The caveat is that `/dev/null` makes the plain case read-bound with no output copy, and I did not repeat it with output to a file or a terminal, so treat the ratio as an upper bound that shows the shape (block copy versus per-character path), not a general figure.

BusyBox `coreutils/cat.c` keeps `-v` but documents the reasoning in its source.
The comment above `catv` quotes the abstract of the USENIX Summer 1983 talk.
It then says "I agree with the argument."
It continues "Unfortunately, this ship has sailed (1983...)", and explains that every Linux distribution's `cat` supports `-v`, so a different way to get the effect would be a "gratuitous incompatibility" that annoys users.
That comment is the clearest primary-source statement of how the portability pressure beat the design rule.
Its `getopt32` string accepts `u` and ignores it, plus `etvA` and `nb` when `FEATURE_CATV` and `FEATURE_CATN` are on.

uutils `cat.rs` (main, as of 2026-11) registers `-A -b -e -E -n -s -t -T -u -v` (the `.short(...)` calls), matching GNU.
POSIX.1-2024 `cat` (RATIONALE) records why the standard stopped at `-u`: `-e`, `-t`, `-v` were omitted because "they provide too fine a degree of control over what is made visible", and "similar output can be obtained using a command such as `sed -n l pathname`", which "has the advantage that its output is unambiguous, whereas the output of historical cat -etv is not"; `-s` was omitted because it means different things in BSD and System V, the exact clash the paper reports.

### Destination-dependent output, then and now

The paper's `lsc` test is `isatty(STDOUT_FILENO)`, which POSIX.1-2024 `isatty` defines as testing "whether fildes, an open file descriptor, is associated with a terminal device"; the shell form is `[ -t 1 ]` (XCU `test`, `-t file_descriptor`).
Current implementations:

- GNU `ls` (`src/ls.c`, `decode_switches`): when no format option is given, `format = ls_mode == LS_LS ? (stdout_isatty () ? many_per_line : one_per_line)`, and `stdout_isatty` caches `isatty (STDOUT_FILENO)`.
  The same function chooses the quoting style: with no option and no `QUOTING_STYLE`, `LS_LS` mode uses `shell_escape_quoting_style` only `if stdout_isatty ()`.
  coreutils NEWS for release 8.25 (2016-01-20) says "ls now quotes file names unambiguously and appropriate for use in a shell, when outputting to a terminal."
- FreeBSD `bin/ls/ls.c` (`main`): the comment reads "Terminal defaults to -Cq, non-terminal defaults to -1", implemented as `if (isatty(STDOUT_FILENO)) { ... f_nonprint = 1; } else { f_singlecol = 1; ...}`.
- BusyBox `coreutils/ls.c`: `option_mask32 |= (isatty(STDOUT_FILENO) ? OPT_C : OPT_1)` when none of `-l -1 -x -C` is given.
  Alpine's BusyBox 1.37.0 build also colors a terminal by default (ESC `[0;0m` around each name) even with `LS_COLORS` unset (measured on a pseudo-terminal in the Alpine matrix image).
  GNU and BusyBox `ls` accept `--color=never`; BSD `ls` rejects it.
  The lab passes `--color=never` only when that probe succeeds, so the column check sees the names.
- POSIX.1-2024 `ls` blesses it.
  Its default-format text reads "The default format shall be to list one entry per line to standard output; the exceptions are to terminals or when one of the -C, -m, or -x options is specified."
  It adds that "If the output is to a terminal, the format is implementation-defined".
  For `-q` it says "Implementations may provide this option by default if the output is to a terminal device", and its rationale gives the reason: "to prevent trojan horse attacks on terminals with special escape sequences."
  POSIX also notes "Special behavior for terminals is not relevant to applications portability", so a script may rely on one entry per line only because its output is not a terminal.
- Plan 9 took the paper's answer literally: `ls` has no columnar mode and `lc` "is the same as ls, but sets the -p option and pipes the output through mc" (plan9port `man/man1/ls.1`); `mc` ("multicolumn print", `man/man1/mc.1`) splits its input into as many columns as fit in `N` print positions, with `N` defaulting to the window width in a `9term`, `xterm`, or `acme` window and 80 otherwise.

The paper's wish that paging "were always present without having to be requested" was met by auto-paging tools that apply the terminal test themselves.
Git's `git_pager(struct repository *r, int stdout_is_tty)` in `pager.c` returns `NULL` immediately `if (!stdout_is_tty)`, then picks `GIT_PAGER`, then `core.pager`, then `PAGER`, then the compile-time default, and treats an empty value or `cat` as no pager (the `core.pager` order is documented in `Documentation/config/core.adoc`).
POSIX standardized the pager itself with the property the paper would want from a destination-aware tool: `more` (POSIX.1-2024 `more`, DESCRIPTION) says "If standard output is not a terminal device, all input files shall be copied to standard output in their entirety, without modification, except as specified for the -s option."
The design lesson is the difference between the two kinds of destination awareness: `more` and `git log` are pass-through when not on a terminal, while `lsc` changes the data format.

### The terminal as part of the environment

Section 4's last argument is the least implemented.
The Blit let the terminal do history, selection, and editing for every program; today the same layer is split between the line discipline in the kernel (`tcsetattr` canonical mode, POSIX.1-2024 XBD 11.1.6 Canonical Mode Input Processing, which gives line-at-a-time ERASE and KILL editing to every program that reads a terminal), the terminal emulator (selection, scrollback, search), the shell's line editor (history and editing for shell input only, the limitation the paper complains about), and GUI terminals and multiplexers.
The paper's criterion survives the change of mechanism: if a feature is the same for every program, put it in the layer that sees every program.

## Numbers and limits

| Quantity | Value | Source and date |
|---|---|---|
| POSIX `cat` options | 1 (`-u`) | POSIX.1-2024 `cat`, SYNOPSIS `cat [-u] [file...]` |
| BSD `cat` options (macOS `usage:`) | 8: `belnstuv` | measured here, macOS 27.3, `/bin/cat` usage string (2026-11-28) |
| FreeBSD `cat` supported flags | 11: `belnstuvAET` (`lu` when bootstrapping) | `bin/cat/cat.c` `SUPPORTED_FLAGS`, main (as of 2026-11) |
| GNU `cat` input-size threshold for the small-file path | `INITIAL_READ_SIZE` 4096; `splice` skipped for inputs of 32768 bytes or less | `src/cat.c` (as of 2026-11) |
| FreeBSD `cat` maximum copy buffer | `BUFSIZE_MAX` 2 MiB (regular-file output, enough RAM) | `bin/cat/cat.c` (as of 2026-11) |
| Plan 9 `cat` buffer | 8192 bytes | plan9port `src/cmd/cat.c` (as of 2026-11) |
| Paper: research `cat` versus Berkeley and System V | about 5x faster | Pike and Kernighan 1984, section 3 |
| macOS `cat` plain versus `cat -v`, 128 MiB to `/dev/null` | 0.014 to 0.015 s versus 3.795 to 3.870 s | measured here, 3 runs, macOS 27.3 arm64 (2026-11-28) |
| Terminal speeds in the paper | 150 baud "fast" in early UNIX, 9600 baud typical in 1984 | paper section 4 |
| Linux pipe capacity | 16 pages since 2.6.11 (65,536 bytes with 4096-byte pages); `PIPE_BUF` is 4096 on Linux | `pipe(7)` (as of 2026-11); see [[McIlroy-and-Pipes]] |
| POSIX utility name length | 2 to 9 characters | XBD 12.2 Guideline 1 |
| coreutils release that quoted `ls` names on a terminal | 8.25, 2016-01-20 | coreutils `NEWS` |
| Lab tests | 30 tests; the final run under bash 5.3.15 invoked as `sh` (macOS 27.3) had no failures | produced by the lab, 2026-11-28 |

## Portability

The scripts in the lab use only POSIX constructs: `getopts`, `case`, `[ -t 1 ]`, pipes, `$(...)`, and `awk`, `od`, `cat`.
The lab avoids the constructs on which shells are known to diverge: no `$'...'`, no arrays, no `local`, no `set -u` with `"$@"`, no `read` remainders, no `export x=$v`.
The column below was first measured with one probe (`set -- $(cat list)` on a two-line file, then `[ -t 1 ]` with standard output captured).
The full lab (30 tests) then passed under every shell of the matrix on 2026-12-06: on the macOS host (bash 5.3.15 as `sh`, `/bin/sh` and `/bin/bash` 3.2.57, dash 0.5.13.6, ksh 93u+ 2012, zsh 5.9.2 native and `--emulate sh`), in the Alpine image (BusyBox ash, bash 3.2, 4.4, 5.1, 5.2, 5.3, dash, mksh, yash, zsh native and `--emulate sh`), and in the Debian image (dash, bash 5.2, posh, ksh93u+m, mksh, BusyBox ash, zsh native and `--emulate sh`).

| Shell | `[ -t 1 ]` and `$(cat list)` splitting by newline | Status |
|---|---|---|
| POSIX sh | required: `test -t` (POSIX.1-2024 `test`), command substitution then field splitting (XCU 2.6.3, 2.6.5) | cited |
| macOS bash 3.2 | probe printed `2 not-tty` | measured here, 2026-11-29; full lab passes (2026-12-06) |
| current bash (5.3.15 as `sh`) | lab: 30 of 30 pass | run here once, 2026-11-28 |
| zsh native | `$(...)` unquoted splits on newline: the probe printed `2 not-tty` under zsh 5.9.2; plain `$x` is not split in native zsh (measured in the shell matrix), which the lab avoids | measured here for the probe; full lab passes (2026-12-06) |
| zsh `--emulate sh` | probe printed `2 not-tty` (zsh 5.9.2) | measured here, 2026-11-29; full lab passes (2026-12-06) |
| dash, ksh93, mksh, yash, posh, BusyBox ash | probe printed `2 not-tty` in each (Debian: dash, ksh93, mksh, posh, BusyBox ash; Alpine: dash, mksh, yash, BusyBox ash); the lab uses no construct from the known-divergence list | measured in the shell matrix images, 2026-11-29; full lab passes in both images (2026-12-06) |

| Utility | `cat` options beyond POSIX | `ls` default format | Source |
|---|---|---|---|
| POSIX | none (`-u` only) | one per line, except terminals (implementation-defined) | POSIX.1-2024 `cat`, `ls` |
| GNU coreutils | `-A -b -e -E -n -s -t -T -u(ignored) -v` | many per line on a terminal, else one per line; names shell-escaped on a terminal since 8.25 | `src/cat.c` usage text and `NEWS`; `src/ls.c` `decode_switches` |
| BSD and macOS | `-b -e -l -n -s -t -u -v` (macOS prints `belnstuv`; FreeBSD main adds `-A -E -T`) | `-Cq` on a terminal, `-1` otherwise | `bin/cat/cat.c`, `bin/ls/ls.c`; macOS usage string measured here |
| BusyBox | `-n -b -v -t -e -A` (compile-time `FEATURE_CATN`, `FEATURE_CATV`), `-u` ignored | `-C` on a terminal, `-1` otherwise | `coreutils/cat.c`, `coreutils/ls.c` |
| uutils | `-A -b -e -E -n -s -t -T -u -v` | columns when `stdout().is_terminal()`, else one per line; shell-escape quoting on a terminal in `ls` mode | `src/uu/cat/src/cat.rs`; `src/uu/ls/src/config.rs` (main, as of 2026-11) |
| Plan 9 | none | no columns; `lc` pipes through `mc` | plan9port `cat.c`, `ls.1`, `mc.1` |

The lab's `cat` and `ls` tests state the facts above as assertions that hold for the `cat` and `ls` on the machine running them: `cat -v` shows byte 1 as `^A`, `cat` is byte-exact, `ls` is one name per line to a pipe and columnar on a pseudo-terminal.

## Worked example

The [lab](../labs/24-program-design-in-the-unix-environment/) rebuilds the paper's three replacement tools and measures the claims on the local `cat` and `ls`.

`linenumber.sh` is the paper's awk program as a command (simplified excerpt: the lab file adds comments):

```sh
#!/bin/sh
exec awk '{ print NR "\t" $0 }' "$@"
```

`vis.sh` is the separate program that does what `cat -v` does, but unambiguously; its core is this excerpt (simplified excerpt, option parsing omitted):

```sh
cat -- "$@" | od -A n -v -t u1 | awk '
  {
    for (i = 1; i <= NF; i++) {
      b = $i + 0
      if (b == 10) printf "\n"
      else if (b >= 32 && b <= 126 && b != 92) printf "%c", b
      else if (b == 92) printf "\\\\"
      else if (b == 9) printf "\\t"
      else printf "\\%03o", b
    }
  }'
```

`columns.sh N` is `ls | 5`: it reads lines and fills columns down first, as `ls` does.
`lsc.sh` is the specimen: it columnates only when `[ -t 1 ]`.
A C helper, `probe.c`, runs a command with its standard output on a pseudo-terminal so the terminal branch can be exercised without a person.

The expected behavior, each line asserted by a test in `program-design.bats`:

```text
# linenumber across two files
$ linenumber.sh f1 f2        (f1 = a,b; f2 = c)
1	a
2	b
3	c

# the paper's two-element pipeline: linenumber file | vis
$ printf 'a\001\nb\n' >in; linenumber.sh in | vis.sh
1\ta\001
2\tb

# unambiguous output where cat -v is not
$ printf '\001' | vis.sh        ->  \001
$ printf '\\001' | vis.sh       ->  \\001
$ printf '\001' | cat -v        ->  ^A
$ printf '^A' | cat -v          ->  ^A

# ls | 5 versus a cat that has no opinion about its destination
$ ls -1 dir | columns.sh 5     (dir = a b c d e)
a	b	c	d	e

# lsc.sh: different data to a pipe and to a terminal (three columns here)
$ lsc.sh dir | cat             -> a b c d e, one per line
$ probe pty sh lsc.sh dir      -> "a	c	e" then "b	d"
$ probe pty ls dir             -> one line holding a b c d e (macOS: tab-separated)

# seekability: prog < file versus cat file | prog
$ probe seekable < file        -> seekable
$ cat file | probe seekable    -> not-seekable ESPIPE
```

The `cat -v` ambiguity is the same one the POSIX rationale cites against `cat -etv`: two different inputs, a control-A byte and the two characters `^A`, produce identical output, so the output cannot be parsed back.
`vis.sh` doubles every backslash and writes every other non-printing byte as a backslash and three octal digits, so its output is reversible.

Captured while developing the probe (macOS 27.3, `COLUMNS=80`; `od -c` of what the command wrote to the pseudo-terminal):

```text
$ probe pty /bin/ls dir | od -c
0000000    a  \t   b  \t   c  \t   d  \t   e  \n
$ probe pty sh lsc.sh dir | od -c
0000000    a  \t   c  \t   e  \n   b  \t   d  \n
$ sh lsc.sh dir | cat
a
b
c
d
e
$ probe isatty 1 | cat
not-tty
$ echo hi | probe seekable
not-seekable ESPIPE
$ probe seekable < vis.sh
seekable
```

The test run (bats 1.14.0, bash 5.3.15 invoked as `sh`, macOS 27.3, 2026-11-28) printed the plan `1..30` and no `not ok` line.

## Pitfalls

> [!warning] Parsing output that changes with its destination
> Trigger: a script runs `ls` and reads the result, or a person tests it by hand, or a CI log shows it differently from a terminal.
> Symptom: the command prints columns, color, or quoted names on a terminal and one plain name per line in a pipe (GNU `ls.c` `decode_switches`, FreeBSD `ls.c` `main`), so a test run interactively passes and the same code fails in cron, or the reverse.
> Fix: force the format you parse (`ls -1`, or better a `find` or glob), keep your own tools destination-independent, and test them with standard output on a pipe.
> The lab's `lsc.sh` and `probe pty` show the divergence on demand.

> [!warning] Putting a function in the wrong program
> Trigger: you add `-n`, `-s`, or `-v` to `cat`, a format flag to a data-moving tool, or a pager to every program that prints.
> Symptom: the paper's cost accounting shows up as a second code path (GNU `cat.c` has two engines, FreeBSD `cat.c` has `cook_cat` and `raw_cat`), a 250x slower option path (measured above), and flags that collide between vendors (`cat -s` means "squeeze blank lines" in BSD and "silent" in System V, per the paper and the POSIX rationale).
> Fix: apply the decision rule from section 3 before writing the option; write the filter, give it a short name, and let the pipe compose it.

> [!warning] Redirecting onto an input
> Trigger: `cat doc doc.end > doc`, `sort file > file`, or `sed ... file > file`.
> Symptom: the shell opens and truncates the output file before the program runs (XCU 2.7.2 and the `cat` EXAMPLES), so the input is empty or the original contents are lost, "whether the cat command fails with an error or silently succeeds".
> Fix: write to a temporary file and rename, use the utility's own in-place option where it has one, or append with `>>`.
> The lab test `cat file2 file1 > file1 destroys file1 before cat starts` asserts that the old contents are gone.

> [!warning] Printing untrusted files to a terminal
> Trigger: `cat` on a file, or a listing of filenames, that you did not create.
> Symptom: terminal escape sequences are executed by the emulator.
> NVD records two xterm cases: CVE-2003-0063 (XFree86 4.2.0 and earlier: a character escape sequence modifies the window title and the title is then inserted back into the command line, "e.g. when the user views a file containing the malicious sequence") and CVE-2008-2383 (a CRLF injection through a DECRQSS sequence "in a text file" that lets user-assisted attackers run commands, "a related issue to CVE-2003-0063 and CVE-2003-0071").
> Fix: look at untrusted bytes through a visualizer (`vis`, `cat -v`, `sed -n l`) and quote names on output.
This is the reason POSIX `ls` allows `-q` by default on terminals and coreutils 8.25 made `ls` shell-escape names when writing to a terminal.

> [!warning] Assuming how a tool buffers its output
> Trigger: a pipeline of tools where one stage must show its output promptly (a FIFO feeder, a long-running producer).
> Symptom: the paper notes the 7th Edition added `cat -u` to force unbuffered output.
> POSIX `cat` says "It is unspecified whether standard output is or is not buffered in the default case", and that "The presence of the -u option guarantees that unbuffered I/O is available."
> GNU `cat` ignores `-u` because it is "Always unbuffered" (header comment of `src/cat.c`), while FreeBSD `cat` implements `-u` with `setbuf(stdout, NULL)`.
> Fix: ask for unbuffered behavior with the option the standard gives (`cat -u`), and do not infer interleaving between stdout and stderr from a terminal session.

> [!warning] Treating `cat file | prog` as identical to `prog < file`
> Trigger: a pipeline of the form `cat file | head -1 ; ...` followed by a second reader of the same descriptor, or a program that seeks or sizes its input.
> Symptom: the first reader consumes more than it prints, or the program cannot seek; POSIX XCU 1.4 says the offset after the pipe case is "unspecified", and the lab's `seekable` probe prints `not-seekable ESPIPE` for the pipe.
> Fix: pass the file by redirection when the program benefits from seeking, and use `cat file |` only for readability when the program reads sequentially.

## Security and robustness

- Treat filenames and data as hostile by default.
  The shell passes pattern matches as separate arguments, but a file named `-rf` or `-n` is still an option to the next program; use `--` (XBD 12.2 Guideline 10) or a `./` prefix on relative names, and see [[Argument-Injection-and-Double-Dash]].
- Never let a filter change the data it carries unless that is its one job.
  A `cat` that transforms is a corruption vector, which is the paper's integrity argument ("programs that collect data shouldn't change the data").
- Terminal output is an input channel to the emulator.
  The two xterm CVEs above are the concrete cases; destination-aware quoting in `ls` and a `vis` step before display are the mitigations.
- Handle early termination of the reader.
  Writing to a pipe whose reader has exited makes `write(2)` raise `SIGPIPE`, or fail with `EPIPE` when the signal is ignored (POSIX.1-2024 `write`, ERRORS; `pipe(7)`); a well-behaved filter dies quietly on it, and the exit status of a pipeline depends on `pipefail`, which is outside this note (see [[McIlroy-and-Pipes]]).
- Keep diagnostics off stdout.
  A message on standard output becomes data for the next stage and can be parsed as a record; the lab's `columns` and `vis` print usage on standard error with status 2 and nothing on standard output (the tests assert it for `columns`).
- Be explicit about locale and byte semantics.
  POSIX XCU 1.4 requires standard utilities to process input "using eight-bit transparency"; `vis.sh` works on bytes through `od -t u1`, not characters.

## The principal's view

The decision a staff-plus engineer makes is where a new capability lives, and the paper gives a checkable order of questions:

1. Is it the same for every program that produces or consumes this data (paging, columns, history, quoting, globbing, retry, timeouts)?
   Then it belongs in the environment: the shell, the terminal, a wrapper command, or the platform, not in each tool.
2. Is there already a program whose single job is this function?
   Then add the option there.
3. Otherwise write a new program, keep it general, make the default the common case, and make it read standard input and write clean data.

The trade-offs are real and the paper states one of them itself: "Separate programs are not always better than wider options; which is better depends on the problem."
Costs of the filter style are process startup per stage, the loss of structure (everything is bytes, so every stage re-parses), no shared error channel beyond one exit status, and discoverability, since the capability is "somewhere in the pipe" rather than a flag in `--help`.
Costs of the option style are what the measurements above show: two engines in one tool, a manual that grows (the paper: "it just makes the manual thicker"), and flag collisions between vendors that standardization then freezes out (`-s`).

Use a different tool or language when:

- stages must share structure or state (use typed data and a library; PowerShell-style object pipelines and `jq` are the usual alternatives, covered in [[Modern-Shell-Language-Design]]);
- the same output feeds both humans and programs, in which case follow `git`'s split, human format by default on a terminal and a stable machine format behind an explicit flag (`--porcelain`, `-z`, JSON), rather than silently changing the data format with the destination;
- you need a long-lived service, concurrency control, or strong error handling (a compiled language with proper types).

The standardization lesson matters for design reviews: when an option exists in every implementation but not in the standard (`cat -v`, `cat -n`), scripts that use it are portable in practice and nonportable by specification, and that gap is where "works on my machine" lives.
BusyBox's comment states the engineering reason the paper lost: users are more annoyed by incompatibility than helped by purity.
The principal's response is to adopt the paper's rule for new tools and to accept the legacy flags of old ones, rather than relitigating them.

## Interview questions

> [!question] L5: A teammate wants to add `-n` to your team's `cat`-like tool to number lines. What does the paper say and what do you do?
>
> > [!success]- Answer
> > The paper says line numbering is a different job, so it should not go into a data-moving tool.
> > It is already one awk command (`awk '{ print NR "\t" $0 }'`) that can be packaged as `linenumber`, or an option in `pr`, which is a formatter.
> > The check is the decision rule: does a program with this function exist (then add the option there), else write a small new program with a general default.
> > You also look at whether the tool is on a hot path, because option handling adds a slower code path (GNU `cat.c` has two engines for exactly this reason).
> >
> > Follow-up: When would you accept the option anyway?

> [!question] L5: Why does `ls` print columns at a terminal and one name per line when piped, and what do you do in a script?
>
> > [!success]- Answer
> > The implementation tests `isatty(1)` and picks the format: GNU `ls.c` chooses `many_per_line` or `one_per_line`, FreeBSD documents it as "-Cq" versus "-1".
> > POSIX allows it: the default is one entry per line except for terminals, where the format is implementation-defined.
> > In a script you either rely on standard output not being a terminal or force it with `ls -1`; for names with odd characters use a glob or `find`, not parsed `ls` output.
> >
> > Follow-up: Why did the paper call this behavior "unique" and "distasteful"?

> [!question] L6: Explain, down to the system calls, why `cat file | prog` and `prog < file` are not the same.
>
> > [!success]- Answer
> > In the redirect case the shell opens the file and `prog` gets descriptor 0 on a regular file, so `lseek`, `fstat` size, and mmap work, and POSIX XCU 1.4 requires standard utilities that stop early to leave the offset just past the last byte processed.
> > In the pipe case `cat` reads the file and writes a pipe, `prog` reads the pipe, `lseek` fails with `ESPIPE`, and the offset state is unspecified.
> > The cost is an extra process and copy and the loss of seekability; the benefit is that the same script works when the source is not a file.
> > The paper's footnote says the pipe form won because it is general.
> >
> > Follow-up: What does the POSIX example with `sed -n 1q` followed by `cat` show?

> [!question] L6: `cat doc doc.end > doc` loses data. Who truncates the file and when, and can `cat` prevent it?
>
> > [!success]- Answer
> > The shell does, while setting up redirection for the command (XCU 2.7.2), before `execve`, so `cat` starts with an empty `doc` open as standard output.
> > `cat` can only notice afterwards that an input is the same file as the output; GNU `cat.c` does this with `fstat` and `SAME_INODE` and prints `input file is output file`, but only when the input offset is behind the output position, so for `cat doc doc.end > doc` (both offsets 0) it silently succeeds with only `doc.end` in `doc` (GNU coreutils 9.7, measured in the shell matrix); POSIX allows either an error or silent success.
> > The robust fix is a temporary file plus `mv`, or `>>` when appending.
> >
> > Follow-up: Why does `cat doc.end >> doc` not have the problem?

> [!question] L6: Predict the output of these four commands with GNU, BSD, or BusyBox `cat` and the lab's `vis.sh`.
>
> ```sh
> printf '\001' | cat -v
> printf '^A' | cat -v
> printf '\001' | vis.sh
> printf '\\001' | vis.sh
> ```
>
> > [!success]- Answer
> > The first two commands both print `^A`, so `cat -v` output cannot be inverted.
> > The third prints `\001` and the fourth prints `\\001`, because `vis.sh` doubles backslashes and writes every other control byte as a backslash and three octal digits.
> > This is the ambiguity the POSIX `cat` rationale cites against `cat -etv` when it recommends `sed -n l`.
> >
> > Follow-up: Why does the lab compare against `cat -v` instead of assuming every `cat` has it?

> [!question] L6: Debug this script. It is meant to add a footer to every report, and every report ends up wrong.
>
> ```sh
> #!/bin/sh
> for f in report-*.txt; do
>   cat "$f" footer.txt > "$f"
> done
> ```
>
> > [!success]- Answer
> > The shell opens and truncates `"$f"` for the redirection before `cat` runs (XCU 2.7.2), so `cat` reads an empty file.
> > GNU `cat` does not diagnose this ordering: the truncated `"$f"` is read at offset 0, which equals the output position, so it copies nothing, then the footer, and exits 0, and each report ends up holding only the footer; it reports `input file is output file` only when the same file comes after output has been written (`cat footer.txt "$f" > "$f"`) or under `>>` (GNU coreutils 9.7, measured in the shell matrix); POSIX allows either an error or silent success.
> > If no file matches, the pattern stays literal (XCU 2.14.3), the loop runs once with `f` set to `report-*.txt`, and the redirection creates a file with that literal name.
> > The fix is `cat footer.txt >> "$f"`, guarded by `[ -e "$f" ]` for the no-match case, or a temporary file followed by `mv`.
> >
> > Follow-up: Why is `>>` safe here when `>` is not?

> [!question] L7+: BusyBox, GNU, uutils, and FreeBSD all ship `cat -v` against the paper. Is the paper wrong?
>
> > [!success]- Answer
> > The paper is right about the cost and wrong about the outcome: the options stayed because vendors shipped them first and users adopted them, and removing them became an incompatibility (BusyBox's source comment says this directly).
> > What the paper predicted shows up in the code: a second engine in `cat`, an option path hundreds of times slower than the block copy in my measurement, and flag collisions that POSIX resolved by omitting the options (`-s`).
> > A principal treats it as a decision rule for new interfaces and a warning about the price of compatibility, not as a law that legacy tools must obey.
> >
> > Follow-up: Which facts would you want before recommending that a team removes a legacy flag?

> [!question] L7+: Design the interface for a new log-inspection tool used both interactively and in scripts. Which of the paper's rules do you apply, and where do you deliberately break them?
>
> > [!success]- Answer
> > Apply: one job, standard input as the default input, clean data on standard output, diagnostics on standard error, a meaningful exit status, and Utility Syntax Guideline options so `getopts` and scripts can parse them.
> > Add pass-through destination awareness only in the harmless way `more` and `git` do (paging and color on a terminal, identical data otherwise) and give a stable machine format behind a flag, so the human view can change without breaking parsers.
> > Break the "text only" rule on purpose if records have structure: provide `-0` or JSON output so consumers do not re-parse human text.
> > Document the tool's relationship to `grep`, `awk`, and `sort` in the manual so no one builds a fifth overlapping mode.
> >
> > Follow-up: How do you test that the tool behaves the same on a pipe and a terminal?

> [!question] L7+: The paper wants editing and history to live in the terminal rather than in each program. Where does that layer live today and what does it still miss?
>
> > [!success]- Answer
> > The kernel line discipline provides canonical-mode editing for any program that reads a terminal, the shell's line editor gives history for shell input only, and terminal emulators and multiplexers provide selection, scrollback, and search for all output.
> > What is missing is the Blit's property that selected output text is retransmitted as input for every program uniformly; copy and paste approximates it but not as a first-class, program-independent loop.
> > The design criterion still helps: if a feature must be identical across programs, implement it in the layer that sees all of them, and treat per-program duplicates (a mail command's editor escape) as a smell.
> >
> > Follow-up: What is the cost of putting more interaction in the terminal for remote and headless use?

## Related

Prerequisites: [[McIlroy-and-Pipes]]

Next: [[Modern-Shell-Language-Design]]

See also: [[Unix-Time-Sharing-System-Paper]], [[Bourne-Shell]], [[Thompson-and-PWB-Shells]], [[Argument-Injection-and-Double-Dash]]

## Further reading

- Rob Pike and Brian W. Kernighan, "Program design in the UNIX environment", AT&T Bell Laboratories Technical Journal 63(8) part 2, October 1984 (https://harmful.cat-v.org/cat-v/unix_prog_design.pdf): the paper; read sections 3 and 4 for the decision rule and the `ls` critique.
- harmful.cat-v.org index page for the paper (https://harmful.cat-v.org/cat-v/): records the 1983 USENIX talk title and the 1984 publication details.
- M. D. McIlroy, E. N. Pinson, B. A. Tague, "UNIX Time-Sharing System: Foreword", Bell System Technical Journal 57(6), July-August 1978 (https://archive.org/stream/bstj57-6-1899/bstj57-6-1899_djvu.txt): the four maxims the paper applies.
- POSIX.1-2024 `cat`, `ls`, `more`, `test`, `isatty`, and XBD 12.2 Utility Syntax Guidelines (https://pubs.opengroup.org/onlinepubs/9799919799/): the standard's answer to each option and destination question.
- GNU coreutils `src/cat.c` and `src/ls.c` (https://raw.githubusercontent.com/coreutils/coreutils/master/src/cat.c): the two-engine `cat` and the `isatty`-driven `ls` format.
- BusyBox `coreutils/cat.c` (https://raw.githubusercontent.com/mirror/busybox/master/coreutils/cat.c): the maintainer's comment on why `cat -v` stays despite the paper.
- plan9port `man/man1/ls.1`, `mc.1`, `cat.1` (https://raw.githubusercontent.com/9fans/plan9port/master/man/man1/ls.1): the system by the paper's authors, where `lc` is `ls` piped through `mc`.
- Git `pager.c` (https://raw.githubusercontent.com/git/git/master/pager.c): `git_pager` shows the modern pass-through pager decision.
