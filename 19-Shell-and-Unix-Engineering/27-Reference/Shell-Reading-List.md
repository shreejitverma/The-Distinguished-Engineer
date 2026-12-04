---
type: concept
track: [sde, distinguished]
level:
status: solid
last_reviewed:
sources:
  - "https://pubs.opengroup.org/onlinepubs/9799919799/utilities/V3_chap02.html"
  - "https://pubs.opengroup.org/onlinepubs/9799919799/utilities/read.html"
  - "https://pubs.opengroup.org/onlinepubs/9799919799/utilities/contents.html"
  - "https://pubs.opengroup.org/onlinepubs/9799919799/xrat/contents.html"
  - "https://pubs.opengroup.org/onlinepubs/9799919799/basedefs/V1_chap12.html"
  - "https://pubs.opengroup.org/onlinepubs/9799919799/basedefs/contents.html"
  - "https://pubs.opengroup.org/onlinepubs/9799919799/functions/contents.html"
  - "https://tiswww.case.edu/php/chet/bash/bashref.html"
  - "https://tiswww.case.edu/php/chet/bash/README"
  - "https://tiswww.case.edu/php/chet/bash/POSIX"
  - "https://git.kernel.org/pub/scm/utils/dash/dash.git/"
  - "https://raw.githubusercontent.com/tklauser/dash/master/src/dash.1"
  - "https://mbsd.evolvis.org/mksh.htm"
  - "https://github.com/ksh93/ksh"
  - "https://raw.githubusercontent.com/ksh93/ksh/dev/README.md"
  - "https://magicant.github.io/yash/doc/"
  - "https://zsh.sourceforge.io/Doc/Release/zsh_toc.html"
  - "https://busybox.net/downloads/BusyBox.html"
  - "https://man.freebsd.org/cgi/man.cgi?query=sh&sektion=1&format=html"
  - "https://oils.pub/release/latest/doc/ref/"
  - "https://github.com/uutils/coreutils"
  - "https://raw.githubusercontent.com/coreutils/coreutils/master/doc/coreutils.texi"
  - "https://man7.org/linux/man-pages/man7/pipe.7.html"
  - "https://man7.org/linux/man-pages/man7/signal.7.html"
  - "https://man7.org/linux/man-pages/man7/signal-safety.7.html"
  - "https://man7.org/linux/man-pages/man2/execve.2.html"
  - "https://man7.org/linux/man-pages/man7/glob.7.html"
  - "https://man7.org/linux/man-pages/man7/pty.7.html"
  - "https://man7.org/linux/man-pages/man5/proc.5.html"
  - "https://man7.org/tlpi/"
  - "https://mywiki.wooledge.org/BashPitfalls"
  - "https://mywiki.wooledge.org/BashFAQ"
  - "https://www.shellcheck.net/wiki/"
  - "https://github.com/koalaman/shellcheck"
  - "https://bats-core.readthedocs.io/en/stable/"
  - "https://github.com/mvdan/sh"
  - "https://www.brendangregg.com/linuxperf.html"
  - "https://www.brendangregg.com/systems-performance-2nd-edition-book.html"
  - "https://services.nvd.nist.gov/rest/json/cves/2.0?cveId=CVE-2014-6271"
  - "https://services.nvd.nist.gov/rest/json/cves/2.0?cveId=CVE-2024-3094"
  - "https://people.eecs.berkeley.edu/~brewer/cs262/unix.pdf"
  - "https://harmful.cat-v.org/cat-v/unix_prog_design.pdf"
  - "https://www.cs.dartmouth.edu/~doug/reader.pdf"
  - "https://www.read.seas.harvard.edu/~kohler/class/aosref/ritchie84evolution.pdf"
  - "https://archive.org/details/bstj57-6-1971"
  - "https://archive.org/download/bstj57-6-1971/bstj57-6-1971_djvu.txt"
  - "https://manpages.debian.org/trixie/posh/posh.1.en.html"
  - "https://www.shellcheck.net/wiki/SC2086"
---

# Shell Reading List

> [!summary] Claim
> The shortest reliable path to distinguished-level shell and Unix knowledge is a fixed reading order of primary text - design history, the POSIX shell chapter, each implementation's own manual, the kernel interface, then practice, measurement, and incident records - with every claim settled by running it, never by a summary.

Part of [Reference](README.md) in [Shell and Unix Engineering](../README.md).

## TL;DR

- Mechanism: a shell behavior is decided in layers (kernel interface, POSIX specification, one implementation's code), so read the layers top down in stage order 0 to 6 and check each claim against a running shell before you believe it.
- Rule: the list has 49 entries and 2585 planning minutes (43 h 5 min), each entry names one vault note that explains and proves it, and a stage is done when you can predict its lab output before running the lab.
- Trap: reading a secondary summary, a frozen document, or the wrong implementation's manual as if it were the standard; the Bash README says the FAQ is no longer updated and that the man page, not the info manual, is definitive when they conflict.
- Portability fact: every shell documents itself in a different artifact and at a different version (bash 5.3, zsh 5.9.2, mksh R59c, yash 2.61 as of 2026-11), and `/bin/sh` is a different program on macOS, Debian, and Alpine, so "the manual" always means "this version of this shell's manual".
- When not to use it: for a single lookup use the sibling cheat sheets (for example [[Expansion-and-Redirection-Cheat-Sheet]]); this list builds the mental model, it is not a lookup table.

## Mental model

```mermaid
flowchart TB
    S0["Stage 0<br/>Design history and intent<br/>Ritchie, Thompson, McIlroy, Bourne, Pike"]
    S1["Stage 1<br/>The standard<br/>POSIX.1-2024 XCU 2, XBD 12, rationale C.2"]
    S2["Stage 2<br/>Implementations<br/>bash, dash, zsh, ksh93, mksh, yash, BusyBox, FreeBSD sh"]
    S3["Stage 3<br/>Kernel interface<br/>man7 pages, TLPI"]
    S4["Stage 4<br/>Practice<br/>Wooledge, ShellCheck, bats-core, shfmt"]
    S5["Stage 5<br/>Measurement<br/>Gregg"]
    S6["Stage 6<br/>Incident records<br/>NVD: Shellshock, xz"]
    RUN["Run it<br/>lab, then the shell matrix"]
    S0 --> S1 --> S2 --> S3 --> S4 --> S5 --> S6
    S1 -- "claim" --> RUN
    S2 -- "claim" --> RUN
    S3 -- "claim" --> RUN
    RUN -- "contradiction:<br/>reread the primary text" --> S1
    RUN -- "contradiction:<br/>reread the manual" --> S2
```

Stage 0 supplies the intent (small programs joined by pipes), and stage 1 turns that intent into the contract every portable script targets.
Stage 2 shows how each real shell reads that contract, including where it deliberately departs, and stage 3 goes one layer down to the system calls and kernel limits the contract assumes (pipes, signals, `execve`, pseudo-terminals).
Stages 4 to 6 are about being right in production: the accumulated pitfall catalogues and linters, a measurement method for deciding whether a script is the bottleneck, and the two incident records where shell behavior was the attack surface.
The edges into "Run it" are the discipline that matters: any claim from stage 1, 2, or 3 becomes a small script run under at least two shells, and a contradiction sends you back to the text, not forward to the next stage.

## How it works

### Why the stages are in this order

Every observable shell behavior is the product of three layers, and each layer constrains the one above it.

1. The kernel decides what is possible: a pipe holds a fixed number of bytes, a signal is either caught or not, `execve` replaces an image.
   The Linux pages used here are from Linux man-pages 6.19, whose `pipe(7)` is dated 2026-07-10 (fetched 2026-11-29).
2. The POSIX specification decides what a portable script may rely on.
   The shell chapter is XCU chapter 2 of POSIX.1-2024, which has 15 numbered sections, 2.1 Shell Introduction to 2.15 Special Built-In Utilities (counted from the fetched chapter).
3. An implementation decides what actually happens, including extensions, bugs, and deliberate non-conformance.
   Each implementation documents itself in its own artifact, so there is no single "shell manual".

Reading bottom-up (kernel first) is also valid, but this list goes top-down from intent because intent explains why the contract has the shape it has: the standard's rationale volume mirrors chapter 2 section for section (C.2.1 Shell Introduction through C.2.15), so you can read what a rule says and why it says it side by side (POSIX.1-2024 XCU C.2).

### How to read one POSIX page

Every utility page in XCU has the same headings.
The `read` page, for example, has 21: NAME, SYNOPSIS, DESCRIPTION, OPTIONS, OPERANDS, STDIN, INPUT FILES, ENVIRONMENT VARIABLES, ASYNCHRONOUS EVENTS, STDOUT, STDERR, OUTPUT FILES, EXTENDED DESCRIPTION, EXIT STATUS, CONSEQUENCES OF ERRORS, APPLICATION USAGE, EXAMPLES, RATIONALE, FUTURE DIRECTIONS, SEE ALSO, and CHANGE HISTORY (POSIX.1-2024 XCU read).
The order of reading matters more than the order of the page: DESCRIPTION and EXTENDED DESCRIPTION for the rule, CONSEQUENCES OF ERRORS for what a failure does to the shell, APPLICATION USAGE and RATIONALE for the warnings, CHANGE HISTORY to see what Issue 8 altered.

The `read` page also shows why cross-references are the point.
Its DESCRIPTION says that when `IFS` is unset or non-empty "a modified version of the field splitting algorithm specified in 2.6.5 Field Splitting shall be applied" (POSIX.1-2024 XCU read).
Section 2.6.5 then defines "IFS white space" as the white-space bytes space, tab, and newline that are present in the value of `IFS`, says an unset `IFS` behaves as if it held space, tab, and newline, and says that if the result of splitting is that no fields are delimited, "the result shall be zero fields (rather than an empty field)" (POSIX.1-2024 XCU 2.6.5).
That chain is the whole explanation of the lab trap below: a tab is IFS white space, so adjacent tabs are one delimiter and an empty tab-separated field vanishes, while a colon is not IFS white space, so `a::c` keeps its empty field.
Reading one page without following its references gets the rule wrong in exactly the cases that bite.

### Reading protocol for each entry

1. Read the specification text or manual section named in the entry, and write down the one sentence you would bet on.
2. Read the matching rationale or `APPLICATION USAGE` text, which records the objections the committee considered.
3. Write the smallest script that distinguishes your reading from the nearest alternative reading.
4. Run it under two shells that you expect to disagree (a strict one such as dash and a feature-rich one such as bash), and under two awks if a utility is involved.
5. Record disagreements with the source, the version, and the date.
   A disagreement is either a bug in your reading, a documented extension, or a real divergence; only the third is new knowledge.

The vault's lab for this note automates the bookkeeping side of that protocol: the list is a tab-separated file, and a checker proves it is well formed, ordered, budgeted, and that every note it points to exists exactly once.

### The list

Minutes are planning estimates for a careful first read, not measurements; they exist so the budget table below can be computed and so a study plan can allocate time.
The `Note` column is the vault note that explains and proves the entry.
As of 2026-11-29, 17 of the 48 distinct notes named below are still seeds (the history notes of stage 0, most non-bash shells of stage 2, and a few in stages 4 and 5); for those the entry names the right source to read, but the vault note has not yet written the proof.

#### Stage 0: design history and intent

| Source | Read | Why it earns the time | Min | Note |
|---|---|---|---|---|
| [Ritchie and Thompson, The UNIX TimeSharing System (1974)](https://people.eecs.berkeley.edu/~brewer/cs262/unix.pdf) | 11 pages; section 6 "The Shell" with 6.4 command files and 6.5 "Implementation of the Shell" | The original description of the shell as an ordinary user program: section 6.5 walks through the read, `fork`, `execute`, wait loop, background processes by omitting the wait, and file-descriptor inheritance as the basis of redirection; the abstract lists "system command language selectable on a per-user basis" | 60 | [[Unix-Time-Sharing-System-Paper]] |
| [Pike and Kernighan, Program design in the UNIX environment](https://harmful.cat-v.org/cat-v/unix_prog_design.pdf) | 7 pages, all | Its thesis is that the power of Unix comes from programs that combine, and it criticizes the "encrusted" features that already compromised that in 1984; the standard for judging a CLI | 30 | [[Program-Design-in-the-UNIX-Environment]] |
| [Bourne, The UNIX Shell, BSTJ 57(6), July-August 1978](https://archive.org/details/bstj57-6-1971) | the article, pp. 1971-1990 (20 pages), sections I Introduction to IX Command Execution; read from the archive.org scan's [OCR text](https://archive.org/download/bstj57-6-1971/bstj57-6-1971_djvu.txt) | Bourne's own account of the shell as "both a programming language and a command language", based in part on the original Unix shell and the PWB/UNIX shell; its sections on shell procedures, shell variables, command substitution, file name generation, evaluation and quoting, and error and fault handling cover the same ground XCU chapter 2 standardizes | 60 | [[Bourne-Shell]] |
| [McIlroy, A Research UNIX Reader](https://www.cs.dartmouth.edu/~doug/reader.pdf) | 16 pages; the passages on pipes and the "pipeline revolution" | Annotated manual pages from the nine research editions, so you see the shell's features appear in the order they were added and the author's account of why filters replaced output-file arguments | 60 | [[McIlroy-and-Pipes]] |
| [Ritchie, The Evolution of the Unix Time-sharing System](https://www.read.seas.harvard.edu/~kohler/class/aosref/ritchie84evolution.pdf) | 13 pages; the process-control and "Pipes" sections | Concentrates on the file system, process control, and pipelined commands, and dates pipes to 1972, well after the PDP-11 system ran; the mechanism story behind stage 3 | 45 | [[Thompson-and-PWB-Shells]] |

#### Stage 1: the standard

All rows are in POSIX.1-2024 (Issue 8).
The chapter is [XCU chapter 2, Shell Command Language](https://pubs.opengroup.org/onlinepubs/9799919799/utilities/V3_chap02.html), and its rationale is [Appendix C](https://pubs.opengroup.org/onlinepubs/9799919799/xrat/contents.html) section C.2.

| Section | Read | Why it earns the time | Min | Note |
|---|---|---|---|---|
| XCU 2.1 Shell Introduction | the numbered overview of what the shell does with its input, with cross-references into the later sections | The one-page map that every later section fills in | 30 | [[Reading-the-POSIX-Standard]] |
| XCU 2.2 Quoting (2.2.1 to 2.2.4) | backslash, single quotes, double quotes, and dollar-single-quotes | Quoting decides which later expansions apply; the text of 2.2.3 says how `$` keeps its meaning inside double quotes except for dollar-single-quotes | 40 | [[Quoting-Backslash-Single-and-Double]] |
| XCU 2.3 Token Recognition (with 2.3.1 Alias Substitution) | input read as lines and parsed in two modes, ordinary token recognition and here-document bodies; 2.3.1 covers alias substitution | Token boundaries are decided before any expansion, so quoting, here-document, and alias questions start here | 40 | [[Token-Recognition]] |
| XCU 2.5 Parameters and Variables (2.5.1 to 2.5.3) | positional parameters, special parameters, shell variables such as `IFS` | The definition of `$@` versus `$*`, `$?`, `$!`, and the variables the shell itself reads | 30 | [[Special-Parameters]] |
| XCU 2.6 Word Expansions (2.6.1 to 2.6.7) | the order and every expansion | The most-misunderstood chapter; the order of expansion explains most "why did that word split" bugs | 90 | [[Expansion-Order]] |
| XCU 2.6.5 Field Splitting | `IFS` white space versus other delimiters | The section the lab's tab trap rests on, and the one `read` re-uses with modifications | 30 | [[Field-Splitting-and-IFS]] |
| XCU 2.7 Redirection (2.7.1 to 2.7.7) | left-to-right processing, here-documents, duplication | Redirection order is semantics, not syntax; `2>&1 >f` and `>f 2>&1` differ | 60 | [[Redirection-Order-and-Semantics]] |
| XCU 2.8 Exit Status and Errors (2.8.1, 2.8.2) | the table of errors that make a shell exit (non-interactive versus interactive), and the exit status rules: 127 not found, 126 found but not executable, above 128 for a signal | The contract behind "command not found" statuses, and the reason signal statuses are implementation-defined and may exceed 255 | 30 | [[Exit-Status-and-Wait-Status]] |
| XCU 2.9 Shell Commands (2.9.1 to 2.9.5) | simple commands, pipelines, lists, compound commands, functions | How each command form is built and what exit status it yields | 60 | [[Pipelines-and-And-Or-Lists]] |
| XCU 2.10 Shell Grammar (2.10.1, 2.10.2) | lexical conventions and the formal grammar | The grammar is what decides every "is this a syntax error" question | 60 | [[Shell-Grammar]] |
| XCU 2.12 Signals and Error Handling | signal actions inherited by commands, ignored `SIGINT` and `SIGQUIT` for asynchronous lists when job control is off, and when traps run | A trap does not run until a foreground command finishes, while `wait` returns at once with a status above 128; the order of several pending traps is unspecified | 30 | [[Traps-and-EXIT]] |
| XCU 2.13 Shell Execution Environment | what makes up an execution environment (open files, working directory, `umask`, file size limit, traps, shell parameters) | The vocabulary for why a change made in a subshell environment, such as a command substitution (2.6.3), does not reach the parent | 45 | [[Subshells-and-the-Execution-Environment]] |
| XCU 2.14 Pattern Matching Notation (2.14.1 to 2.14.3) | single-character patterns, multiple-character patterns, and patterns used for filename expansion | The one pattern language used by the shell and also by `find`, `pax`, optionally `make`, and the `fnmatch()`, `glob()`, and `wordexp()` interfaces | 30 | [[Pathname-Expansion]] |
| XCU 2.15 Special Built-In Utilities | the list of special built-in utilities and the rules that set them apart | An error in a special built-in may abort the shell where a regular built-in error may not, and its effects can change the current execution environment | 45 | [[Special-Built-ins-versus-Utilities]] |
| [XBD chapter 12 Utility Conventions](https://pubs.opengroup.org/onlinepubs/9799919799/basedefs/V1_chap12.html) | 12.1 Utility Argument Syntax and the guidelines | The rules `getopts` implements and that every portable CLI should follow | 30 | [[The-getopts-Builtin]] |
| XCU rationale C.1.1 Change History | what Issue 8 changed relative to earlier issues | Tells you which "portable" habits are now standard and which are still extensions | 45 | [[POSIX-2024-Changes]] |

The rest of XCU chapter 3 holds one page per utility; read a page when a script uses that utility, with the protocol above.
The index is [XCU contents](https://pubs.opengroup.org/onlinepubs/9799919799/utilities/contents.html), and the system-call pages are [XSH contents](https://pubs.opengroup.org/onlinepubs/9799919799/functions/contents.html).

#### Stage 2: implementations

Each row is the document the implementation's own maintainers publish.
The version column is the version of the document this note read, not necessarily the version in the shell matrix.

| Source | Version read (as of 2026-11-29) | What it adds beyond the standard | Min | Note |
|---|---|---|---|---|
| [Bash Reference Manual](https://tiswww.case.edu/php/chet/bash/bashref.html) | Edition 5.3, last updated 18 May 2025 | Arrays, `[[`, process substitution, `shopt`, startup files; the README says that where the info manual and the man page conflict, the man page is definitive | 180 | [[Bash-Startup-Files-and-Modes]] |
| [Bash and POSIX (the POSIX file)](https://tiswww.case.edu/php/chet/bash/POSIX) | the manual's section 6.11 "Bash and POSIX" | What `set -o posix` and `sh` invocation change; read it to know how far bash as `sh` really is from the standard | 30 | [[Bash-POSIX-Mode]] |
| [dash(1)](https://raw.githubusercontent.com/tklauser/dash/master/src/dash.1) (a GitHub mirror of the source tree; upstream is [dash.git](https://git.kernel.org/pub/scm/utils/dash/dash.git/)) | the page's copyright lists Herbert Xu and notes derivation from Kenneth Almquist's code | The strict Debian `sh`; the baseline for "no bashisms" | 60 | [[Dash-and-Bashisms]] |
| [mksh(1)](https://mbsd.evolvis.org/mksh.htm) | mksh R59c (page generated 2026-11-25) | A pdksh descendant with its own `$'...'` (C-style backslash expansion), `set -U` (UTF-8 mode), and signal behavior | 45 | [[mksh]] |
| [ksh93u+m](https://github.com/ksh93/ksh) ([README](https://raw.githubusercontent.com/ksh93/ksh/dev/README.md)) | forked from the last stable ksh93u+ 2012-08-01; the AST repository it came from is no longer active | The maintained KornShell 93; macOS still ships the 2012 build, so the two differ | 60 | [[ksh93-Features]] |
| [yash manual](https://magicant.github.io/yash/doc/) | yash 2.61 (the matrix tests 2.58.1) | A strictly POSIX-minded shell; useful as a conformance foil | 45 | [[Strict-POSIX-Shells-posh-and-yash]] |
| [zsh documentation](https://zsh.sourceforge.io/Doc/Release/zsh_toc.html) | zsh 5.9.2, "released on July 12, 2026" per the page | Emulation modes, expansion flags, glob qualifiers; native zsh does not split unquoted parameters | 60 | [[Zsh-versus-POSIX]] |
| [BusyBox command reference](https://busybox.net/downloads/BusyBox.html) | the page lists `ash` among its applets | The shell and the userland on Alpine and in many containers | 45 | [[BusyBox-ash]] |
| [FreeBSD sh(1)](https://man.freebsd.org/cgi/man.cgi?query=sh&sektion=1&format=html) | FreeBSD 15.1-RELEASE page | The BSD Almquist-lineage shell, a second strict baseline beside dash | 30 | [[Shell-Landscape-What-Runs-Where]] |
| [Oils reference](https://oils.pub/release/latest/doc/ref/) | the reference for Oils 0.38.0 per the page header | A modern language design that keeps the process model; for contrast, not as a target | 30 | [[Oils-and-YSH]] |

For the userland (as opposed to the shell), the GNU coreutils manual is the reference (read from its Texinfo source, see Further reading), and the [uutils coreutils repository](https://github.com/uutils/coreutils) describes itself as a "Cross-platform Rust rewrite of the GNU coreutils".
Compare them with [[Four-Userlands-GNU-BSD-BusyBox-uutils]] and [[Userland-Differences-Map]].

#### Stage 3: the kernel interface

The man pages below are from Linux man-pages 6.19; each states the kernel versions a behavior applies to, so read the version notes.

| Source | Page date | Why it earns the time | Min | Note |
|---|---|---|---|---|
| [pipe(7)](https://man7.org/linux/man-pages/man7/pipe.7.html) | 2026-07-10 | Pipe capacity, `PIPE_BUF` atomicity, and the `SIGPIPE` and `EPIPE` rules that govern every pipeline | 45 | [[Pipes-and-FIFOs]] |
| [signal(7)](https://man7.org/linux/man-pages/man7/signal.7.html) | 2026-02-08 | Dispositions, masks, standard and real-time signals, and what `execve` preserves | 60 | [[Signals-Dispositions-Masks-and-Delivery]] |
| [signal-safety(7)](https://man7.org/linux/man-pages/man7/signal-safety.7.html) | 2026-06-05 | The list of functions a handler may call; the reason shell trap handling is deferred | 30 | [[Async-Signal-Safety]] |
| [execve(2)](https://man7.org/linux/man-pages/man2/execve.2.html) | 2026-02-08 | What a new image inherits and discards, and how `#!` lines are processed | 45 | [[Processes-fork-exec-and-wait]] |
| [glob(7)](https://man7.org/linux/man-pages/man7/glob.7.html) | 2026-02-08 | The kernel-independent pattern syntax behind `fnmatch` and shell globbing | 30 | [[Pathname-Expansion]] |
| [pty(7)](https://man7.org/linux/man-pages/man7/pty.7.html) | 2026-07-02 | Pseudo-terminal masters and slaves, the substrate of terminals and `expect` | 30 | [[Pseudo-Terminals]] |
| [proc(5)](https://man7.org/linux/man-pages/man5/proc.5.html) | 2026-02-08 | The `/proc` files the vault's labs use to inspect signals, descriptors, and process state | 60 | [[The-proc-Filesystem]] |
| [The Linux Programming Interface](https://man7.org/tlpi/) | Kerrisk, 1552 pages, 115 diagrams, 88 tables, ISBN 978-1-59327-220-3 | The book-length treatment of processes, sessions, process groups, and terminals; budget the chapters on those topics, not the whole book | 240 | [[Sessions-Process-Groups-and-Controlling-Terminals]] |

#### Stage 4: practice

| Source | Why it earns the time | Min | Note |
|---|---|---|---|
| [Wooledge BashPitfalls](https://mywiki.wooledge.org/BashPitfalls) | A catalogue of concrete mistakes: entry 1 is `for f in $(ls *.mp3)`, entry 4 is an unquoted test `[ $foo = "bar" ]`, entry 13 is reading and writing the same file in one pipeline; each has the fix | 60 | [[ShellCheck-Warning-Families]] |
| [Wooledge BashFAQ](https://mywiki.wooledge.org/BashFAQ) | Question-driven answers; BashFAQ/001 (reading a file line by line) is the one most scripts need | 60 | [[The-read-Builtin]] |
| [ShellCheck wiki](https://www.shellcheck.net/wiki/) | One page per diagnostic; the index mentions 526 distinct SC codes (highest SC3426) as of 2026-11-29, and each page shows the bad and good form | 45 | [[ShellCheck-Warning-Index]] |
| [ShellCheck source](https://github.com/koalaman/shellcheck) | How the parser and checks are built, so you can tell a false positive from a real finding | 45 | [[ShellCheck-Internals]] |
| [bats-core documentation](https://bats-core.readthedocs.io/en/stable/) | The test framework the vault's labs use; its `run`, `setup`, and `load` semantics decide what a test can prove | 30 | [[bats-core]] |
| [shfmt (mvdan/sh)](https://github.com/mvdan/sh) | The formatter and parser the lab gate runs; read what it rewrites so probes survive it | 30 | [[shfmt]] |

#### Stage 5: measurement

| Source | Why it earns the time | Min | Note |
|---|---|---|---|
| [Brendan Gregg, Linux Performance](https://www.brendangregg.com/linuxperf.html) | The index of the USE method, flame graphs, and the Linux observability tool maps; the method comes before the tool | 60 | [[Sixty-Second-Linux-Analysis]] |
| [Gregg, Systems Performance, 2nd edition (Addison-Wesley, 2020)](https://www.brendangregg.com/systems-performance-2nd-edition-book.html) | The book behind the method; read the methodology chapters and the resource chapters relevant to the script you need to bound | 120 | [[Shell-Cost-Model]] |

#### Stage 6: incident records

| Source | Why it earns the time | Min | Note |
|---|---|---|---|
| [NVD CVE-2014-6271](https://services.nvd.nist.gov/rest/json/cves/2.0?cveId=CVE-2014-6271) (Shellshock) | Published 2014-09-24; NVD's primary weakness is CWE-78 (OS command injection) and its CVSS 3.1 base score is 9.8 CRITICAL; the reference list leads to vendor advisories, which are the real postmortem material | 30 | [[Shellshock]] |
| [NVD CVE-2024-3094](https://services.nvd.nist.gov/rest/json/cves/2.0?cveId=CVE-2024-3094) (xz) | Published 2024-03-29; the weakness is CWE-506 (embedded malicious code), recorded by Red Hat as a secondary source, and the CVSS 3.1 base score is 10.0 CRITICAL from both NVD (primary) and Red Hat (secondary) as of 2026-11; the record cites the `oss-security` disclosure | 30 | [[xz-Utils-Backdoor]] |

## Numbers and limits

| Quantity | Value | Source | As of |
|---|---|---|---|
| Reading list entries, stages | 49 entries in 7 stages (0 to 6) | the lab: `readlist.sh lint reading-list.tsv` printed `ok: 49 rows` | 2026-11-29, macOS host |
| Total planning time | 2585 min (43 h 5 min) | the lab: `readlist.sh hours reading-list.tsv` | 2026-11-29 |
| Minutes per stage 0, 1, 2, 3, 4, 5, 6 | 255, 695, 585, 540, 270, 180, 60 | the lab: `readlist.sh hours` | 2026-11-29 |
| Minutes by role path (derived from the stage totals) | script author, stages 1 and 4: 965 min (16 h 5 min); incident responder, stages 3, 5, 6: 780 min (13 h); shell implementer, stages 1, 2, 3: 1820 min (30 h 20 min) | arithmetic on the stage totals above | 2026-11-29 |
| Distinct vault notes the list points to | 48, each resolving to exactly one file; 31 are solid and 17 are seeds | the lab: `readlist.sh stems reading-list.tsv <vault root>` printed `ok: 48 stems resolve`; status counted from each note's frontmatter | 2026-11-29 |
| Notes in the shell knowledge base | 176 solid and 200 seed, 376 in all (READMEs and the folder's `STYLE.md` excluded) | counted from `status:` frontmatter in `19-Shell-and-Unix-Engineering` | 2026-11-29 |
| POSIX shell chapter | 15 top-level sections, 2.1 to 2.15 | fetched XCU chapter 2 | POSIX.1-2024 |
| Headings on a POSIX utility page | 21 (NAME to CHANGE HISTORY) on the `read` page | fetched XCU `read` page | POSIX.1-2024 |
| Linux pipe capacity | 65,536 bytes (16 pages of 4096 bytes), and `PIPE_BUF` is 4096 on Linux; POSIX requires at least 512 | pipe(7), Linux man-pages 6.19 | 2026-07-10 page date |
| Bash manual | Edition 5.3, last updated 18 May 2025 | `bashref.html` | fetched 2026-11-29 |
| zsh release | 5.9.2, released July 12, 2026 | zsh documentation index | fetched 2026-11-29 |
| mksh release | R59c | mksh page, generated 2026-11-25 | fetched 2026-11-29 |
| yash manual | version 2.61 | yash documentation | fetched 2026-11-29 |
| Source page counts | 11 (Ritchie and Thompson), 7 (Pike and Kernighan), 16 (McIlroy), 13 (Ritchie, Evolution), 20 (Bourne, BSTJ pp. 1971-1990) | `pdfinfo` on the fetched PDFs; the Bourne page range from the archive.org record | fetched 2026-11-29 |
| TLPI size | 1552 pages, 115 diagrams, 88 tables | the book's site | fetched 2026-11-29 |
| NVD scores | CVE-2014-6271: 9.8 CRITICAL (CVSS 3.1), 10.0 (CVSS 2.0); CVE-2024-3094: 10.0 CRITICAL (CVSS 3.1, from NVD as primary and Red Hat as secondary) | NVD API records | records last modified 2026-06-17 and 2026-11-23 |

The minute figures are an estimate of a first careful read; they were not timed.
The page counts are those of the particular PDFs fetched, which may differ from other printings.

## Portability

The "document" column is what this note actually fetched for that shell.
The "behavior" column is only what the lab asserts or what the shell matrix recorded; the lab's tab-read test asserts the same result for every family because POSIX.1-2024 XCU 2.6.5 and the `read` page require it, and the drafting session ran the full suite only under `sh` on the macOS host (bash 3.2.57 in POSIX mode, measured here).
Verification on 2026-11-29 then ran the test's two `read` lines alone, with `-c`, under every shell below on the macOS host and in the Debian and Alpine matrix images; every shell printed `<a><c><>` and `<a><><c>`.
The integrator's matrix is what extends the full suite to the other shells.

| Shell | Document fetched and version | Behavior relevant to the reading list |
|---|---|---|
| POSIX sh | POSIX.1-2024 XCU chapter 2 | the standard: tab is IFS white space, so `IFS=<tab> read -r x y z` on `a<tab><tab>c` gives `x=a`, `y=c`, `z` empty; `IFS=: read` on `a::c` keeps the empty field (lab asserts both) |
| macOS bash 3.2 (`/bin/sh`) | no separate manual; the 5.3 manual is the nearest | `/bin/sh --version` printed `3.2.57(1)-release` here; the lab passed 16 of 16 tests under it |
| bash, current | Bash Reference Manual Edition 5.3 | `bash --version` printed 5.3.15 here; the lab suite ran under bats, which is bash |
| zsh, native | zsh documentation 5.9.2 | the matrix confirmed that native zsh does not field split unquoted parameter expansions; its `read` still matches the lab's tab assertion (zsh 5.9 on the macOS host, Debian, and Alpine, verification probe only) |
| zsh, `--emulate sh` | same documentation, emulation chapter | the matrix confirmed that `zsh --emulate sh` does field split; the lab treats it as the family `zsh-sh`; the tab probe matched on the macOS host and Debian (full suite not run) |
| dash | dash(1) from a mirror of the source tree | Debian `sh` is dash 0.5.12 in the matrix; the tab probe matched there and under macOS `/bin/dash` (full suite not run) |
| ksh93 | ksh93u+m README | the matrix has ksh93u+m 1.0.10 on Debian and ksh93u+ 2012-08-01 on macOS, which differ; the tab probe matched under both (full suite not run) |
| mksh | mksh R59c page | the matrix has R59 2020/10/31 (Alpine) and R59 2025/04/26 (Debian); the tab probe matched under both (full suite not run) |
| yash | yash manual 2.61 | the matrix tests 2.58.1 (Alpine), older than the manual read; the tab probe matched (full suite not run) |
| posh | [posh(1) on manpages.debian.org](https://manpages.debian.org/trixie/posh/posh.1.en.html) (Debian trixie); it says posh is based on pdksh and treats deviations from Debian policy (SUSv3 with stated exceptions) as bugs | the matrix measured posh 0.14.1 inheriting `IFS` from the environment, which is why every lab command sets `IFS` explicitly in the command it runs; the tab probe matched on Debian (full suite not run) |
| BusyBox ash | BusyBox command reference lists `ash` | Alpine `sh` is BusyBox ash 1.37.0 in the matrix; the tab probe matched there and under Debian's `busybox sh` (full suite not run) |
| GNU utilities | GNU coreutils manual, read from `doc/coreutils.texi` in the coreutils source tree (as of 2026-11; gnu.org itself was unreachable) | the manual's common-options section says options and operands may be mixed unless `POSIXLY_CORRECT` is set, in which case options must precede operands; the lab ran GNU Awk 5.4.2 (`gawk`) here, which is not part of coreutils |
| BSD and macOS utilities | FreeBSD sh(1) 15.1-RELEASE (shell only) | macOS `awk` is the one true awk, version 20200816 (`awk --version` here); `sort --version` printed `2.3-Apple (201)` |
| BusyBox utilities | BusyBox command reference | not run here; the integrator's matrix has BusyBox awk |
| uutils | repository page describing a Rust rewrite of GNU coreutils | not run here and not in the matrix described for this note |

For utilities, branch on the implementation, not on the shell: the shell under test never changes which `awk` runs.
The lab's awk test loops over every awk installed (`lab_awks`), and on this host that was `awk` (one true awk 20200816) and `gawk` (5.4.2); both gave byte-identical output for every mode.
The matrix adds mawk, the original awk, and BusyBox awk.
A divergence the matrix already recorded and that this lab avoids: mawk does not treat newline as a field separator in paragraph mode (`RS` empty) when `FS` is not a single space, so the checker never uses paragraph mode.

## Worked example

The lab is at [lab](../labs/27-shell-reading-list/).
It ships the reading list as data, `reading-list.tsv` (49 rows, five tab-separated columns: stage, minutes, kind, stem, source), and a checker, `readlist.sh`, with four modes: `lint`, `order`, `hours`, and `stems`.

The first rows of the shipped list, verbatim (each tab character shown as `<TAB>`):

```text
0<TAB>60<TAB>paper<TAB>Unix-Time-Sharing-System-Paper<TAB>ritchie-thompson-1974
0<TAB>30<TAB>paper<TAB>Program-Design-in-the-UNIX-Environment<TAB>pike-kernighan-1984
1<TAB>30<TAB>standard<TAB>Reading-the-POSIX-Standard<TAB>posix-xcu-2-1
```

The checker's `lint` function, from `readlist.sh`, is the part that carries the lesson; the awk program inside it reads the file with a tab field separator so an empty field survives:

```sh
# lint FILE: print every problem, then "ok: N rows" when there is none; status 1 on any problem.
lint() {
  file=$1
  lint_status=0
  bytes=$(run_awk '/[^[:print:]\t]/ { printf "line %d: non-printable or non-ASCII byte\n", NR }' "$file") || return 1
  report=$(
    run_awk -F '\t' '
      NF != 5 {
        printf "line %d: expected 5 fields, got %d\n", NR, NF
        bad = 1
        next
      }
      ...
```

That is a simplified excerpt; the full function in the lab file also validates the stage, minutes, kind, empty fields, and duplicate sources.
The tab trap that explains why the checker uses awk and not `read`, taken from the lab's test (run under the shell under test with `run_lab_c`):

```sh
tab=$(printf "\t")
printf "a\t\tc\n" | { IFS=$tab read -r x y z; printf "<%s><%s><%s>\n" "$x" "$y" "$z"; }
printf "a::c\n" | { IFS=: read -r x y z; printf "<%s><%s><%s>\n" "$x" "$y" "$z"; }
```

The lab's test asserts this output, and it passed on 2026-11-29 on the macOS host through the lab's default `sh` (bash 3.2.57):

```text
<a><c><>
<a><><c>
```

The same list through the checker, captured in the same run:

```text
$ sh readlist.sh lint reading-list.tsv
ok: 49 rows
$ sh readlist.sh hours reading-list.tsv
stage 0: 255 min
stage 1: 695 min
stage 2: 585 min
stage 3: 540 min
stage 4: 270 min
stage 5: 180 min
stage 6: 60 min
total: 2585 min (43 h 5 min)
$ sh readlist.sh order reading-list.tsv | head -3   # <TAB> stands for one tab
0<TAB>Unix-Time-Sharing-System-Paper
0<TAB>Program-Design-in-the-UNIX-Environment
0<TAB>Bourne-Shell
$ sh readlist.sh stems reading-list.tsv 19-Shell-and-Unix-Engineering
ok: 48 stems resolve
```

The last command was run with the vault's `19-Shell-and-Unix-Engineering` directory as the root; the lab's own tests use a fake vault in `$BATS_TEST_TMPDIR` so they do not depend on the vault's contents.
The bats run printed `1..16` and 16 `ok` lines under `sh` (bash 3.2.57) with the two awks above.
That bats run is the only full run; the other shells in the matrix have not yet executed the suite, although verification ran the tab-read probe alone under each of them (see Portability).

What the 16 tests prove, and what each would fail on:

- `lint` clean on the shipped list with a row count taken independently by `wc -l`; fails if `lint` miscounts.
- `lint` names seven defective rows covering six defect classes (field count, empty field, stage, minutes, kind, duplicate source) with each line number in order; fails if any check is missing or reports the wrong line.
- `lint` flags a non-ASCII byte and a carriage return; fails if the byte check is dropped.
- `lint` on an empty file reports `no rows`; fails if an empty list is called valid.
- `order` keeps file order inside a stage and sorts stages numerically; fails if it is a plain `cat`.
- `order` and `hours` refuse an invalid list; fails if they print a partial answer.
- `hours` and an independent shell sum agree on the shipped list; fails if either arithmetic is off.
- Stage coverage 0 to 6 and a never-decreasing `order`; fails if a stage is missing or the sort breaks.
- `stems` reports one missing and one ambiguous stem, and counts distinct stems on success.
- Usage errors exit 2.
- Every installed awk gives byte-identical answers; fails on any awk-specific divergence.
- A missing awk is a failure, not an empty success.
- The shell `read` collapses an empty tab-separated field while a colon keeps it, and awk with a tab `FS` keeps it.

## Pitfalls

> [!warning] Treating one implementation's manual as the standard
> Trigger: a script with a `#!/bin/sh` line is written and tested only against bash because the Bash Reference Manual was the only document read.
> Symptom: it runs on the developer's machine and breaks where `sh` is another program; the matrix records that `sh` is dash 0.5.12 on Debian, BusyBox ash 1.37.0 on Alpine, and bash 3.2.57 in POSIX mode on macOS.
> Fix: read XCU chapter 2 (stage 1) for what `sh` may rely on, read the Bash POSIX section 6.11 for how far bash's `sh` mode really goes, and test the script under dash.

> [!warning] Citing a frozen or draft document as current
> Trigger: quoting the Bash FAQ for current behavior.
> Symptom: the answer was right once; the Bash README says of the FAQ that "That file is no longer updated", so it can describe only older releases.
> Fix: record the version and fetch date next to every claim (as the tables above do), prefer the manual that ships with the version you target, and date volatile facts as `(as of 2026-11)`.

> [!warning] Reading a tab-separated list with `read` and an `IFS` of tab
> Trigger: a loop such as `while IFS=$tab read -r a b c` over rows that can have an empty middle field.
> Symptom: the empty field vanishes and later fields shift left, because a tab is IFS white space and adjacent IFS white space is a single delimiter (POSIX.1-2024 XCU 2.6.5); the lab shows `<a><c><>` for `a<TAB><TAB>c`.
> Fix: split with `awk -F '\t'`, which keeps empty fields (the lab asserts three fields), or pick a delimiter that is not IFS white space such as a colon (the lab shows `<a><><c>`); when empty fields are legal, validate the field count first as `lint` does.

> [!warning] Counting unquoted word splitting as a style issue
> Trigger: copying the first entry of BashPitfalls, `for f in $(ls *.mp3)`, or the fourth, `[ $foo = "bar" ]`, because it works on tidy names.
> Symptom: names with spaces split into several words, and an empty value turns the test into a syntax error.
> Fix: use a glob (`for f in *.mp3`) and quote expansions (`[ "$foo" = bar ]`); the [ShellCheck wiki page for SC2086](https://www.shellcheck.net/wiki/SC2086) shows the same quoting fix.

> [!warning] Applying a Linux man page to a different kernel or userland
> Trigger: reading pipe(7) or signal(7) and assuming the numbers hold on macOS or on an older kernel.
> Symptom: the pipe page itself says behavior changed in Linux 2.6.11 and that capacity depends on settings; the matrix measured a macOS pipe growing from 16 KiB to 64 KiB and `getconf _POSIX_PIPE_BUF` printing 512 on macOS and musl.
> Fix: read the version notes in the page, state the kernel and libc you tested, and check the number on your own host before relying on it.

> [!warning] Using a CVE record as the postmortem
> Trigger: reading only the NVD entry for Shellshock (CVE-2014-6271) or xz (CVE-2024-3094) to learn what happened.
> Symptom: the record is a classification (CWE-78 for the first, CWE-506 for the second) plus a score and links; it says little about cause, detection, or lessons, and the xz record carries two 10.0 ratings, one from NVD and one from Red Hat (as of 2026-11).
> Fix: follow the record's references to the vendor and maintainer disclosures (the xz record cites the `oss-security` post of 2024-03-29) and then read the vault's [[Shellshock]] and [[xz-Utils-Backdoor]] notes.

> [!warning] Letting the list rot silently
> Trigger: a reading list kept as prose, edited by hand, with links to notes that were renamed.
> Symptom: a dead stem, a duplicated source, or a stray carriage return that breaks a downstream parser; none of it is visible by eye.
> Fix: keep the list as data and run the lab's `lint` and `stems` checks in CI, so a rename or an empty field fails loudly.

## Security and robustness

- Fetched documents are untrusted data: save them in a directory of their own, read them as text, and never execute a snippet from a wiki or a README without reading it first; see [[Piped-Installers]] and [[Supply-Chain-Pinning-and-Verification]].
- A reading list is a file humans and tools print, so control bytes in it are an injection vector: the lab's `lint` rejects every byte that is not printable ASCII or a tab, which also catches carriage returns and escape sequences (see [[Terminal-Escape-Injection]]).
- Pin what you read: a URL names a moving document, so record the version and the fetch date, as the tables here do, and prefer versioned or dated pages (the man7 pages carry the man-pages version and date, the Bash manual carries an edition).
- The checker never deletes anything; its only filesystem access is `find` and reading the list, and its `stems` mode refuses a root that is not a directory.
- A missing tool must fail the check, not pass it: the lab's test with an `awk` that does not exist proves `lint` and `hours` exit non-zero rather than printing an empty success.
- Use HTTPS sources only and prefer the maintainer's own host; where this note used a mirror (the dash man page from a GitHub mirror) it says so, and upstream is named beside it.

## The principal's view

The decision is not "what should people read" but "what is the minimum a team must have read to be safe on the code it owns".
My recommendation is to make stage 1 and a short slice of stage 3 mandatory for anyone who ships shell to production, to treat stage 2 as "read the manual of the shell you target and no other", and to keep stages 4 to 6 as habits rather than assignments.

| Role | Minimum path | Planning time |
|---|---|---|
| Script author for a mixed fleet | stage 1 and stage 4 | 965 min (16 h 5 min) |
| Incident responder | stage 3, stage 5, stage 6, plus [[Incident-One-Liner-Cookbook]] | 780 min (13 h) |
| Shell or tooling implementer | stages 1, 2, and 3, plus the project [[Project-POSIX-Subset-Shell-in-C]] | 1820 min (30 h 20 min) |
| Anyone preparing for a staff bar | all stages, then [[Staff-Bar-for-Shell-and-Unix]] | 2585 min (43 h 5 min) |

The trade-off is breadth against depth: 43 hours of primary reading is a large investment that pays off only if each entry is followed by running something, so the budget should be spent on fewer entries with labs rather than on all entries without them.
The downside of a fixed list is rot, since versions and URLs move; the mitigation is the data-and-lint approach above and a dated column for every version.

Use a different tool when the reading would only support a decision you should not make in shell at all: if the script needs structured data, concurrency control, or long-lived state, the right move is to stop writing shell (see [[When-to-Stop-Writing-Shell]] and [[Migrating-Shell-to-Real-Languages]]), and the useful reading is the target language's documentation instead.
Likewise, for a one-off lookup do not read a standard section at all; use the cheat sheets in this folder and read the section only if the cheat sheet is wrong for your shell.

## Interview questions

> [!question] L5: Where do you look, and in what order, to learn whether `read -r x y z` with `IFS` set to a tab keeps an empty middle field?
>
> > [!success]- Answer
> > First the POSIX `read` page, whose DESCRIPTION says it applies a modified version of the field splitting algorithm in XCU 2.6.5.
> > Then XCU 2.6.5, which defines IFS white space (space, tab, and newline present in `IFS`) and says adjacent IFS white space is a single delimiter.
> > The answer is that the empty field is dropped, and the way to confirm it is a two-line script under dash and bash, not a search engine.
> >
> > Follow-up: what would change if `IFS` were a colon?

> [!question] L5: Predict the output.
> ```sh
> tab=$(printf '\t')
> printf 'a\t\tc\n' | { IFS=$tab read -r x y z; printf '<%s><%s><%s>\n' "$x" "$y" "$z"; }
> printf 'a::c\n' | { IFS=: read -r x y z; printf '<%s><%s><%s>\n' "$x" "$y" "$z"; }
> ```
>
> > [!success]- Answer
> > The first line prints `<a><c><>` and the second prints `<a><><c>`.
> > A tab is IFS white space, so the two tabs are one delimiter, `y` receives `c`, and `z` is empty.
> > A colon is not IFS white space, so each colon delimits and the middle field is empty but present.
> >
> > Follow-up: how would you read the same row with all three fields preserved?

> [!question] L5: Debug this script, which should print each stem with its source but prints the source in the stem column for a row whose `kind` is empty.
> ```sh
> tab=$(printf '\t')
> printf '1\t30\t\tToken-Recognition\tposix-xcu-2-3\n' |
>   while IFS=$tab read -r stage minutes kind stem source; do
>     printf '%s %s\n' "$stem" "$source"
>   done
> ```
>
> > [!success]- Answer
> > The two adjacent tabs are one delimiter because a tab is IFS white space, so the empty `kind` field disappears and every later field shifts left.
> > The loop therefore sets `kind` to `Token-Recognition`, `stem` to `posix-xcu-2-3`, and `source` to the empty string, and it prints `posix-xcu-2-3` followed by a space.
> > The fix is to split with `awk -F '\t'`, which keeps the empty field, or to validate the list first as the lab's `lint` does (five fields, none empty) so the shell loop only sees well-formed rows.
> >
> > Follow-up: how would you make the loop correct for rows that may legitimately have an empty field?

> [!question] L6: Why read the POSIX chapter before the Bash manual?
>
> > [!success]- Answer
> > The standard defines what a portable script may rely on, and the Bash manual describes a superset plus a POSIX mode.
> > Reading bash first teaches extensions as if they were the language, and `/bin/sh` is dash on Debian and BusyBox ash on Alpine.
> > The Bash README itself points to a POSIX-mode description, which is the right bridge once you know the standard.
> >
> > Follow-up: which sections of the Bash manual would you read first after XCU 2?

> [!question] L6: A colleague cites the Bash FAQ for how bash 5.3 handles a construct, so what do you say?
>
> > [!success]- Answer
> > The Bash README says the FAQ file is no longer updated, so it can only be evidence for older versions.
> > The authority for 5.3 is the Reference Manual Edition 5.3 and the man page, which the README calls definitive if the manuals conflict, plus a test on a 5.3 binary.
> > I would ask for the section and the test, and I would record the version in the note that holds the claim.
> >
> > Follow-up: how would you detect that a cited page has gone stale before it misleads someone?

> [!question] L6: pipe(7) says a Linux pipe holds 65,536 bytes, so why is that not a fact about pipes in general?
>
> > [!success]- Answer
> > The page describes Linux, states the capacity as 16 pages of 4096 bytes, and notes behavior before Linux 2.6.11 and settings that lower it.
> > The shell matrix measured macOS pipes starting at 16 KiB and growing to 64 KiB, and POSIX only requires `PIPE_BUF` to be at least 512.
> > A portable program may rely on the `PIPE_BUF` atomicity rule, never on the capacity.
> >
> > Follow-up: how would you measure the capacity on a given host from the shell?

> [!question] L7: You must onboard ten engineers to shell in six weeks, so which entries do you cut and why?
>
> > [!success]- Answer
> > I would keep stage 1 whole because it is the contract (695 planning minutes) and a slice of stage 3 (pipes, signals, `execve`), and I would cut stage 0 to the two shortest papers and stage 2 to the one shell they target.
> > I would turn every kept entry into a lab they run, since the budget is spent on predicting output, not on reading.
> > I would measure success by whether they can predict the lab output before running it, and defer stages 5 and 6 to an on-call rotation where they apply.
> >
> > Follow-up: what evidence would tell you the cut was wrong?

> [!question] L7: How do you keep a reading list with 49 sources from rotting?
>
> > [!success]- Answer
> > Keep it as data with a column for source and a version and fetch date, lint it in CI (field count, no empty field, no duplicate source, printable ASCII only), and check that every note it names still exists exactly once.
> > Re-fetch the sources on a schedule and diff the version strings, since a manual edition or release changes quietly.
> > The lab implements the first and third of those and the awk and shell behavior they depend on.
> >
> > Follow-up: what would the check do if a note were renamed and the list were not updated?

> [!question] L7: Is an NVD record a primary source for an incident such as Shellshock?
>
> > [!success]- Answer
> > It is a primary source for the classification, score, dates, and the vendors' references, and not for the cause or the response.
> > For CVE-2014-6271 the record gives the publication date, CWE-78, and a 9.8 CRITICAL CVSS 3.1 score, and it links to vendor advisories where the technical account lives.
> > A principal treats the record as an index into the real primary sources and reads those.
> >
> > Follow-up: why might two scores for the same CVE differ, and which one would you use to prioritize patching?

## Related

Prerequisites: [[Incident-One-Liner-Cookbook]]

Next: [[Shell-Mastery-Study-Plan]]

See also: [[Shell-and-Unix-Glossary]], [[Shell-Feature-Portability-Map]], [[Userland-Differences-Map]], [[Signals-Exit-Codes-and-Limits]], [[ShellCheck-Warning-Index]], [[Expansion-and-Redirection-Cheat-Sheet]], [[sed-awk-and-jq-Quick-Reference]], [[Reading-the-POSIX-Standard]], [[Field-Splitting-and-IFS]], [[The-read-Builtin]], [[Choosing-a-Shell]], [[Four-Userlands-GNU-BSD-BusyBox-uutils]], [[Staff-Bar-for-Shell-and-Unix]]

## Further reading

- [POSIX.1-2024 XCU chapter 2, Shell Command Language](https://pubs.opengroup.org/onlinepubs/9799919799/utilities/V3_chap02.html) - the normative text for everything in stage 1.
- [POSIX.1-2024 `read` utility page](https://pubs.opengroup.org/onlinepubs/9799919799/utilities/read.html) - shows how a utility page defers to chapter 2 for field splitting.
- [POSIX.1-2024 Rationale, Appendix C](https://pubs.opengroup.org/onlinepubs/9799919799/xrat/contents.html) - the reasons behind the shell chapter, section for section.
- [POSIX.1-2024 XBD chapter 12, Utility Conventions](https://pubs.opengroup.org/onlinepubs/9799919799/basedefs/V1_chap12.html) - the argument syntax every portable tool should follow.
- [Bash Reference Manual, Edition 5.3](https://tiswww.case.edu/php/chet/bash/bashref.html) - the authoritative description of bash, with the POSIX-mode section.
- [Ritchie and Thompson, The UNIX TimeSharing System](https://people.eecs.berkeley.edu/~brewer/cs262/unix.pdf) - the first published description of the shell as a user program.
- [McIlroy, A Research UNIX Reader](https://www.cs.dartmouth.edu/~doug/reader.pdf) - the manual pages of the research editions with the author's commentary on pipes.
- [Ritchie, The Evolution of the Unix Time-sharing System](https://www.read.seas.harvard.edu/~kohler/class/aosref/ritchie84evolution.pdf) - the process-control and pipe history from the system's author.
- [Linux man-pages: pipe(7)](https://man7.org/linux/man-pages/man7/pipe.7.html) - capacity, `PIPE_BUF`, and the atomicity cases for pipes on Linux.
- [The Linux Programming Interface](https://man7.org/tlpi/) - the book-length reference for process, signal, and terminal interfaces.
- [Wooledge BashPitfalls](https://mywiki.wooledge.org/BashPitfalls) - concrete mistakes with fixes, the best single catalogue of shell errors.
- [ShellCheck wiki](https://www.shellcheck.net/wiki/) - one page per diagnostic code, with the correct form.
- [NVD record for CVE-2014-6271](https://services.nvd.nist.gov/rest/json/cves/2.0?cveId=CVE-2014-6271) and [for CVE-2024-3094](https://services.nvd.nist.gov/rest/json/cves/2.0?cveId=CVE-2024-3094) - the dated classification and reference lists for the two incidents in stage 6.
- [GNU coreutils manual source (doc/coreutils.texi)](https://raw.githubusercontent.com/coreutils/coreutils/master/doc/coreutils.texi) - the Texinfo source of the manual published at gnu.org, and the reference for the GNU userland; its chapters cover the file, text, and shell utilities and the common options.
