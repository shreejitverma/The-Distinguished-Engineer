---
type: paper
track: [sde, distinguished]
level:
status: solid
last_reviewed:
sources:
  - "https://docs-archive.freebsd.org/44doc/usd/04.csh/paper.html"
  - "https://docs-archive.freebsd.org/44doc/usd/04.csh/paper-1.html"
  - "https://docs-archive.freebsd.org/44doc/usd/04.csh/paper-2.html"
  - "https://docs-archive.freebsd.org/44doc/usd/04.csh/paper-3.html"
  - "https://www.faqs.org/faqs/unix-faq/shell/csh-whynot/"
  - "https://pubs.opengroup.org/onlinepubs/9799919799/utilities/V3_chap02.html"
  - "https://pubs.opengroup.org/onlinepubs/9799919799/xrat/V4_xcu_chap01.html"
  - "https://pubs.opengroup.org/onlinepubs/9799919799/utilities/tr.html"
  - "https://www.oreilly.com/openbook/opensources/book/kirkmck.html"
  - "https://www.in-ulm.de/~mascheck/various/shebang/"
  - "https://man.freebsd.org/cgi/man.cgi?query=csh&sektion=1&format=html"
  - "https://github.com/tcsh-org/tcsh"
  - "https://git.kernel.org/pub/scm/utils/dash/dash.git/plain/src/exec.c"
  - "https://man7.org/linux/man-pages/man2/execve.2.html"
  - "https://www.freebsd.org/security/advisories/FreeBSD-SA-00:76.tcsh-csh.asc"
  - "https://services.nvd.nist.gov/rest/json/cves/2.0?keywordSearch=tcsh"
  - "https://zsh.sourceforge.io/Doc/Release/Shell-Grammar.html"
  - "https://zsh.sourceforge.io/Doc/Release/Parameters.html"
  - "https://raw.githubusercontent.com/tcsh-org/tcsh/master/Fixes"
  - "https://www.tuhs.org/Archive/Distributions/UCB/2BSD/2bsd.tar.gz"
  - "https://www.tuhs.org/Archive/Distributions/UCB/3BSD/3bsd.tar.gz"
  - "https://services.nvd.nist.gov/rest/json/cves/2.0?cveId=CVE-2000-1134"
  - "https://services.nvd.nist.gov/rest/json/cves/2.0?cveId=CVE-1999-1383"
---

# C Shell and Its Critique

> [!summary] Claim
> The C shell (Bill Joy, 1978-1980) was a better interactive shell than the Bourne shell and a worse programming language, because it reads, expands, and executes one line at a time with control flow implemented as builtins that seek back through the input text, and every item in the 1996 critique follows from that design rather than from isolated bugs.

Part of [History and Primary Sources](README.md) in [Shell and Unix Engineering](../README.md).

## TL;DR

- Mechanism: `csh` lexes one line, applies history and alias substitution, parses only that line, expands `$` over the whole word vector, then executes; `if`, `foreach`, `while`, `goto` are builtins that skip or re-read raw input text (`sh.func.c`, `doforeach`, `search`).
- Rule: write every script as `#!/bin/csh -f` if you must write one, because without `-f` a non-interactive `csh` still reads `~/.cshrc` (Joy, section 2.1), and prefer POSIX `sh` for anything that is not interactive.
- Trap: `$` is expanded before the expression is evaluated, so `if ($?X && $X == foo)` dies with `X: Undefined variable.`, `>&2` creates a file named `2`, and `foreach ... end | cmd` does not pipe a loop (all measured on tcsh 6.21.00, as of 2026-11).
- Portability: POSIX excluded the C shell as its base (POSIX.1-2024 XCU rationale C.2.1) and standardized only job control, tilde expansion, and the `noclobber` idea (as `>|`), so a csh script runs on no POSIX shell and a POSIX script runs on no csh.
- When not to use it: any script, any `cron` or CI job, anything run by another user or by `root`, and anything that needs functions, `trap`, file-descriptor plumbing, or a lint pass that actually parses the whole file.

## Mental model

```mermaid
flowchart LR
  A["input line<br/>tty, script, or source"] --> B["lex<br/>split words, history substitution"]
  B --> C["alias<br/>alias substitution"]
  C --> D["syntax<br/>parse ONE line into a tree"]
  D --> E["execute<br/>variable substitution on the whole word vector"]
  E --> F{"control builtin?<br/>if foreach while end goto"}
  F -->|"no"| H["fork and exec, or run builtin"]
  F -->|"yes"| G["record or seek input position<br/>skip words until else, endif, or end"]
  G --> A
  H --> A
```

Each line takes one trip around the loop: `lex()` splits it into words and applies history substitution, `alias()` rewrites the first word, `syntax()` builds a tree for just that line, and `execute()` expands `$` and quotes over every word of the command before running it.
A control builtin such as `foreach` does not hand the shell a parse tree for its body; it records a position in the input (`btell`), and `end` seeks back to it (`bseek`), so the loop body is lexed and parsed again from raw text on every iteration, and an untaken `if` branch is skipped by scanning words until a matching `else` or `endif`.
Because the arrows always return to "read the next line", there is no point at which the whole script exists as a checked tree, which is why syntax errors in untaken code are invisible, why a loop cannot be a pipeline stage, and why a guard on the same line cannot stop `$X` from being expanded.

## How it works

### Lineage and dates

- Bill Joy wrote `csh` at Berkeley; the tcsh source header credits "Bill Joy, UC Berkeley ... October 1978, May 1980", Jim Kulp (IIASA) for April 1980, and Ken Greer for filename recognition in October 1983 (tcsh `sh.c`, header comment).
- The paper "An Introduction to the C shell" (revised for 4.3BSD by Mark Seiden) says `csh` "incorporates good features of other shells and a history mechanism similar to the redo of INTERLISP" (Joy, abstract), and credits Michael Ubell with the observation that history "could be done well over the word structure of input text", Mike O'Brien with pathname hashing, and Jim Kulp with "the job control and directory stack primitives" (Joy, Acknowledgements).
- Joy ported the 2BSD software, including "the C shell", to the VAX for 3BSD, shipped in December 1979, and in 4BSD (October 1980) "incorporated Jim Kulp's job control" (McKusick, "Twenty Years of Berkeley Unix").
- Sven Mascheck dates the first appearance of the leading-`#` rule in `csh` to 2BSD in May 1979 and its appearance in the BSD Bourne shell to 3BSD (03/1980, `usr/src/cmd/sh/service.c`) (secondary source, [mascheck](https://www.in-ulm.de/~mascheck/various/shebang/)).
- The two source trees confirm the mechanism, not the dates: in the TUHS `2bsd.tar.gz` tree, `src/csh/sh.exec.c` (file dated 9 May 1979) runs an `ENOEXEC` file with the Bourne shell when `OTHERSH` is defined and its first byte is not `#`; in the TUHS `3bsd.tar.gz` tree, `usr/src/cmd/sh/service.c` reads the first byte of a non-terminal script after `ENOEXEC` and calls `gocsh` when it is `#` (read directly, [TUHS UCB archive](https://www.tuhs.org/Archive/Distributions/UCB/)); the archive's file times are not used for the 3BSD date, which stays Mascheck's.
- `tcsh` is the maintained descendant: its manual calls it "an enhanced but completely compatible version of the Berkeley UNIX C shell", labels features absent from "the 4.4BSD csh" with `(+)`, and the FreeBSD 15.1 `csh(1)` page documents tcsh 6.22.04 (Astron) 2021-04-26 (FreeBSD `csh(1)`, NAME, DESCRIPTION, VERSION).
- The newest tagged release in the `Fixes` file of the tcsh repository is V6.24.16 dated 2025-07-09, and macOS `/bin/csh` reports `tcsh 6.21.00 (Astron) 2019-05-08` (measured here, `echo $version`, as of 2026-11).
- Throughout this note, "measured" means run on that macOS tcsh 6.21.00 as `csh -f FILE`, while "source" means the tcsh repository at its current master, which is newer, so a source citation explains a mechanism and the measurement shows the old behavior.

### The read-eval cycle

`process()` in `sh.c` is the whole interpreter loop.
For each iteration it calls `lex(&paraml)` to read one line into a word list, `alias(&paraml)`, `t = syntax(paraml.next, &paraml, 0)` to parse that list into a tree, and `execute(t, ...)` to run it (tcsh `sh.c`, `process`).
`lex()` reads words until it reads the newline word, and history substitution (`gethent`, `getsub`, `dosub`) lives in the same file (tcsh `sh.lex.c`, `lex`).
The manual lists the transformations "in the order in which they occur": history, alias, variable, then command, filename, and directory-stack substitution (FreeBSD `csh(1)`, Substitutions).

Variable substitution is not part of `lex` or `syntax`.
It happens in `execute()`: for a simple command, `Dfix(t)` walks every word of the command and expands `$`, `\`, quotes, and backquotes (tcsh `sh.sem.c`, `execute`, `case NODE_COMMAND`; `sh.dol.c`, `Dfix`).
An unset variable reaches `udvar()`, which raises "Undefined variable" (tcsh `sh.misc.c`, `udvar`).
Joy states the same order in prose.
First: "After each input line is broken into words and history substitutions are done on it, the input line is parsed into distinct commands".
Then: "Before each command is executed a mechanism know [sic] as variable substitution is done on these words" (Joy, section 3.4).

### Control flow as seekable text

- `foreach` validates the variable name and the parenthesized word list, globs the list, allocates a `whyle` record, and calls `btell(&nwp->w_start)` to remember where in the input the body begins (tcsh `sh.func.c`, `doforeach`).
- `end` calls `doend`, which records the end position with `btell` and calls `doagain`; `doagain` pops the next word of the list into the loop variable with `setv` and calls `bseek(&whyles->w_start)`, which makes the shell re-read the body text from the saved position (tcsh `sh.func.c`, `doend`, `doagain`).
- `while` does the same without a word list; it re-evaluates its expression each time the loop text is re-read (tcsh `sh.func.c`, `dowhile`).
- `if (expr) then` evaluates `expr` through `expr(&v)`; when it is false, `search(TC_IF, 0, NULL)` scans raw words, tracking a nesting level for inner `then` and `endif`, until the matching `else` or `endif` (tcsh `sh.func.c`, `doif`, `search`).
- `goto label` calls `gotolab`, whose own comment calls its loop-end search "obscure code" and "the WORST result of the fact that we don't really parse" (tcsh `sh.func.c`, `gotolab`).
- Under `-n` (`noexec`), `execute()` does nothing for a command unless it is one of `break`, `continue`, `else`, `end`, `foreach`, `goto`, `if`, `repeat`, the `switch` pieces, `while`, or `dozip`, so the arguments of every other command, such as `exit (i)`, are never checked (tcsh `sh.sem.c`, `execute`, `if (noexec)`).
- The manual's BUGS section concedes the design.
- It says "Control structures should be parsed rather than being recognized as built-in commands".
- It adds that parsing "would allow control commands to be placed anywhere, to be combined with '|', and to be used with '&' and ';' metasyntax" (FreeBSD `csh(1)`, BUGS).
- The same section lists "foreach doesn't ignore here documents when looking for its end".
- It also says "Alias substitution is most often used to clumsily simulate shell procedures; shell procedures should be provided rather than aliases".

The pipeline consequence is mechanical.
`execute()` forks a builtin whenever its output is piped (`F_PIPEOUT`) or it is backgrounded, and the manual states that "If any component of a pipeline except the last is a builtin command, the pipeline is executed in a subshell" (tcsh `sh.sem.c`, `execute`; FreeBSD `csh(1)`, Builtin and non-builtin command execution).
So in `foreach ... end | sort -r` the builtin `end` runs in a forked child; its `bseek` moves the child's input position, not the parent's, and the parent carries on after one iteration (tcsh `sh.sem.c`, `execute`, forks a builtin when `F_PIPEOUT` is set; `sh.func.c`, `doend`, calls `doagain`, which seeks the input back to the loop body; consistent with the measurement: tcsh 6.21.00 printed only `a` for the list `a b c`).

### Redirection and descriptors

- `csh` has `<`, `<<`, `>`, `>!`, `>>`, `>&`, `>&!`, `>>&`, and `|&`; the `&` forms send standard output and diagnostic output together (Joy, section 2.5; FreeBSD `csh(1)`, Input/output).
- There are no descriptor numbers, so `2>file`, `2>&1`, `3>&-`, and `exec 3<file` have no equivalent; for "throw away stderr and leave stdout alone" Christiansen can offer only the "pitiful attempt" "(cmd > /dev/tty) >& /dev/null", which is wrong when stdout is not a terminal, so the operation "CANNOT BE DONE" in csh (Christiansen, section 1a).
- `echo oops >&2` is parsed as `>&` with the filename `2`, so it writes both streams to a file named `2` (measured: after the script, `ls` showed `2` containing `oops`; the Bourne probe in the lab proves the file is absent under POSIX shells).
- A builtin at the end of a pipe is forked too, to avoid "major misbehaviour" (comment in tcsh `sh.sem.c`, `execute`, in the branch compiled without `BACKPIPE`).
- POSIX XCU 2.7 defines `[n]>word`, `[n]>|word`, and descriptor duplication for every descriptor, and requires the `noclobber` existence check, creation, and open to be atomic like `open()` with `O_CREAT|O_EXCL` (POSIX.1-2024 XCU 2.7.2).
See [[Redirection-Order-and-Semantics]] for the left-to-right rules that make `2>&1 1>&3` work.

### Here-documents

- `<< word` stores the body in "an anonymous temporary file" and gives it to the command as standard input (FreeBSD `csh(1)`, Input/output).
- Current tcsh builds the file with `mkstemp` and unlinks it at once ("0 0 inode!") (tcsh `sh.dol.c`, `heredoc`); before the 2000 fixes the name was "predictable ... based on the process ID of the shell" (FreeBSD-SA-00:76, section II), tracked as CVE-2000-1134.
- If any part of `word` is quoted, the body gets no variable or command substitution (FreeBSD `csh(1)`; Joy, section 3.8).
- A quoted delimiter must be repeated with its quotes on the closing line: Joy's example closes with `'EOF'` for `<< 'EOF'`, and tcsh 6.21.00 measured the same, so `<< 'EOF'` closed by a bare `EOF` swallowed the rest of the script, while closing with `'EOF'` ran `echo after` as expected.
- POSIX does the opposite: the delimiter is the word after quote removal, so `<<'EOF'` ends at a line containing exactly `EOF`, and a line `'EOF'` is body text (POSIX.1-2024 XCU 2.7.4; the lab proves it in every shell).
See [[Here-Documents]] for the POSIX rules.

### Startup files and script dispatch

- Every `csh` reads `~/.cshrc`: "All shells which you may start during your terminal session will read from this file", and a login shell then reads `.login` (Joy, section 2.1).
- The tcsh manual: non-login shells "read only /etc/csh.cshrc and ~/.tcshrc or ~/.cshrc on startup", and `-f` "does not load any resource or startup files, or perform any command hashing, and thus starts faster" (FreeBSD `csh(1)`, Startup and shutdown, Argument list processing).
- Measured: with `HOME` pointing at a directory whose `.cshrc` echoes a marker, `csh s.csh` and `csh -c 'echo cmd'` both ran the marker first, and `csh -f s.csh` did not.
- Joy warned about the cost in 1980: 10 or 15 aliases is "reasonable", 50 or 60 "will cause a noticeable delay in starting up shells" (Joy, section 2.4).
- POSIX reads the `ENV` file only "when and only when an interactive shell is invoked" and ignores it when real and effective IDs differ (POSIX.1-2024 XCU 2.5.3, `ENV`); the lab proves a non-interactive shell skips it in every family.
See [[BASH_ENV-and-ENV]] and [[Startup-File-Decision-Table]].

How `csh` decides who runs a file is older than `#!`.
- Joy: a script whose first character is `#` is run by `csh`, otherwise by `/bin/sh`, and "csh will not execute shell scripts which do not begin with the character `#`" (Joy, sections 3.3 and 3.10); the tcsh manual repeats the rule.
- In `texec()`, on `ENOEXEC` tcsh opens the file, refuses unprintable leading bytes, treats a leading `#` as csh, and otherwise sets the interpreter to the Bourne shell path (tcsh `sh.exec.c`, `texec`, `case ENOEXEC`).
- dash's equivalent is `tryexec()`: when `execve` fails with `ENOEXEC` it re-executes the command with `_PATH_BSHELL` as the interpreter (dash `exec.c`, `tryexec`).
- POSIX: when `execl()` fails with `ENOEXEC` the shell "shall execute a command equivalent to having a shell invoked with the pathname", and it may first apply a heuristic check that the file can be a script, in which case a rejected file makes the command fail with status 126 (POSIX.1-2024 XCU 2.9.1.6, Non-built-in Utility Execution); the first line `#!` gives "unspecified" results (XCU 2.1) and a strictly conforming application must not start a script with it (XCU rationale C.2.1).
- The kernel `#!` mechanism came from Dennis Ritchie at Bell Labs between Version 7 and Version 8, was in 4.0BSD (about 10/1980) but not active by default, and became default in 4.2BSD (about 09/1983), with line limits of 16 bytes in Research Unix and 32 in BSD (Mascheck, secondary source).
- Linux ignores characters after 127 characters of the `#!` line before 5.1 and after 255 since 5.1, and passes everything after the interpreter name as one argument, which is why `#!/bin/csh -f` works (execve(2), Interpreter scripts).

### Expressions, `@`, and status

- `if`, `while`, and `exit` share one C-like expression syntax with string comparison (`==`, `!=`), glob match (`=~`, `!~`), and file tests; `@` has its own arithmetic syntax (FreeBSD `csh(1)`, Expressions).
- "No two components of an expression can appear in the same word", so operators need surrounding spaces; measured: `@ c = 4 / 2` gave 2 and `@ c = 4/2` gave `@: Badly formed number.`
- A command inside an expression is written `{ cmd }` and evaluates to true (the value 1) when the command exits with status 0 and to false (0) otherwise, which inverts the Bourne convention; for the real status use `$status` outside an expression (FreeBSD `csh(1)`, Command exit status).
- `$?name` is the set test and `$#name` the count; "All other forms of reference to undefined variables cause errors" (Joy, section 3.4), which is the fatal-error behavior behind the short-circuit complaint.
- Measured on 6.21.00: `if (0)` written without a space (`if(0) then`) works, and Christiansen's nested `if(0) then` / `if(1) then` ... `else` ... `endif` example (section 2c) printed nothing from inside the outer branch, so the whitespace bug he reported for 1996 vendor shells is gone there.

### Signals and job control

- Scripts get `onintr label` for interrupts (Joy, section 3.9), and in tcsh also `hup` and `nohup`; "the shell's handling of interrupt and terminate signals can be controlled with onintr" (FreeBSD `csh(1)`, Signal handling).
- Measured: a script with `onintr handler`, `kill -INT $$`, then the label `handler:` printed `intr-handler-ran` and never reached the next line.
- Job control in the C shell came from Jim Kulp (Joy, Acknowledgements), and for 4BSD, polished by October 1980, "Joy incorporated Jim Kulp's job control" (McKusick).
- POSIX specifies it in XCU 2.11 enabled by `set -m`, and its rationale notes "The set -m option was added to apply only to the UPE because it applies primarily to interactive use, not shell script applications" and discusses the C shell `notify` variable and builtin before choosing `set -b` as "a compromise" (POSIX.1-2024 XCU 2.15, `set`, RATIONALE).
See [[Job-Control-Signals]] and [[Traps-and-EXIT]].

### What POSIX took and what it refused

| Item | csh behavior | POSIX.1-2024 outcome |
|---|---|---|
| Base language | C shell syntax | Excluded: "The BSD C shell was excluded from consideration" because historically portable scripts assume the V7 Bourne shell and most tutorials assume the System V shell (XCU rationale C.2.1) |
| Tilde | `~user`, `~` documented by Joy, section 1.6 | Standardized as tilde expansion (XCU 2.6.1) |
| Clobber guard | `noclobber`, override `>!` | `set -C` and `>\|`, the latter "adopted from the KornShell" (XCU 2.7.2 and rationale C.2.7) |
| Parameter length | `$#name` counts words, and tcsh adds `$%name` for characters (FreeBSD `csh(1)`, Variable substitution) | `${#parameter}`, whose rationale says string length was included "based on their usage in other shells, such as C shell and KornShell" (XCU rationale 2.6.2) |
| Job control | `jobs`, `fg`, `bg`, `%1` | XCU 2.11, `set -m`, interactive only |
| History bang | `!!`, `!$` | Not adopted; the rationale for function names says that using functions to imitate the C shell `!!` and `%` synonyms is disallowed to conforming applications but acceptable as an extension (XCU rationale 2.9.5) |
| `#` dispatch and `#!` | first-character `#` | `#!` reserved, results unspecified (XCU 2.1) |

## Numbers and limits

| Quantity | Value | Source and date |
|---|---|---|
| Newest tagged tcsh release | V6.24.16, 2025-07-09 | `Fixes` file in the tcsh repository, as of 2026-11 |
| macOS `/bin/csh` | tcsh 6.21.00 (Astron) 2019-05-08 | measured here with `echo $version`, 2026-11-28 |
| tcsh version documented by FreeBSD 15.1 `csh(1)` | 6.22.04 (Astron) 2021-04-26 | FreeBSD `csh(1)`, VERSION, as of 2026-11 |
| Release that honors a redirect inside `{ }` in an `if` condition | V6.24.14, 2024-11-26 | `Fixes` entry 39 "Handle redirections in bracketed expressions if { foo > /dev/null }" |
| Redirect inside `{ }` on macOS tcsh 6.21.00 | ignored: `inner-output` still printed | measured, case 08 in `csh-side` |
| Lines printed by `foreach i (a b c)` with `end` piped to `sort -r` | 1 of 3 (`a`) | measured, case 05 |
| Exit status of `csh -f -n` on a file whose untaken branch has `exit (i)` | 0, no output | measured, case 03 |
| Exit status of the same file without `-n` when the branch is taken | 1 (`exit: Expression Syntax.`) | measured on 6.21.00 with `if (1)` |
| Startup files read by a non-login non-interactive csh without `-f` | 2 (`/etc/csh.cshrc` and `~/.tcshrc` or `~/.cshrc`) | FreeBSD `csh(1)`, Startup and shutdown |
| Trappable events in a csh script | `onintr` (interrupt and terminate), `hup`, `nohup` | FreeBSD `csh(1)`, Signal handling |
| Linux `#!` line limit | 127 characters before 5.1, 255 since 5.1 | execve(2), Interpreter scripts, as of 2026-11 |
| `#!` line limit in early kernels | 16 bytes (Research), 32 bytes (BSD) | Mascheck, secondary source |
| Joy's alias budget for `.cshrc` | 10 or 15 reasonable, 50 or 60 noticeable delay | Joy, section 2.4, 1980 text revised for 4.3BSD |
| Exit status when the `ENOEXEC` fallback is refused | 126 | POSIX.1-2024 XCU 2.9.1.6 |
| Lab tests | 16 `.bats` tests, all passing on bash 5.3.15, bash 3.2.57, dash 0.5.13.5, zsh 5.9.2, zsh `--emulate sh`, ksh93u+ 2012-08-01 | produced by the lab on 2026-11-28 |

## Portability

The lab cannot run `csh` (the matrix images ship none), so csh cells are measured by hand on tcsh 6.21.00 and are not asserted by the matrix.
Shell cells are asserted by `csh-critique.bats` and were run once on each of the six configurations below.
The lab's case arms also name ksh93u+m, mksh, yash, posh, and BusyBox ash, which were not run for this note and so have no row.

| Shell | `foreach x (a b); ...; end` | `$status` and `path` special | `2>&1 1>&3 3>&- \| cmd` carries only stderr | Everything else in the lab (`set -C`, `>\|`, functions, `trap`, quoting, here-docs, `&&` guard, `ENV`, no-`#!` script, `-n`, tilde) |
|---|---|---|---|---|
| POSIX sh (specification) | not in the grammar, syntax error | not defined | yes (XCU 2.7) | required by XCU 2.5.3, 2.6.1, 2.7.2, 2.9.1.6, 2.9.3 |
| macOS bash 3.2.57 | syntax error, run | no, run | yes, run | passes, run |
| bash 5.3.15 | syntax error, run | no, run | yes, run | passes, run |
| zsh 5.9.2 native | runs the loop, run | `$status` is 1 and `path` is the PATH array, run | no: stdout is also teed into the pipe (MULTIOS), run | passes, run |
| zsh `--emulate sh` | runs the loop, run | not special, run | yes, run | passes, run |
| dash 0.5.13.5 | syntax error, run | no, run | yes, run | passes, run |
| ksh93u+ 2012-08-01 | syntax error, run | no, run | yes, run | passes, run |
| tcsh 6.21.00 as `csh` | its native syntax | `$status` yes | no descriptor numbers, the idiom does not exist | none of the Bourne constructs exist |

Notes that keep the table honest:
- The zsh divergence in the third column is the `MULTIOS` option, which zsh enables natively and disables under `--emulate sh`; in native zsh `{ ...; } 2>&1 1>&3 3>&- | tr` sends the group's stdout to both descriptor 3 and the pipe, so the pipe saw both `ERR` and `OUT` (the order of the two lines is not fixed, and the test accepts either).
- zsh keeps csh heritage natively: `foreach name ... ( word ... ) list end` is documented grammar, `status` is "Same as `?`", and `path` is "An array ... of directories to search for commands" tied to `PATH` (zsh manual, Shell Grammar and Parameters); under `--emulate sh` the parameters are plain unset names while the `foreach` reserved word still works (run here).
- Tilde expansion is asserted from an exported `HOME`, not from an in-script assignment, because bash 5.3.15 from Nix on this host expanded `~/z` from the `HOME` it started with (the passwd home when `HOME` was unset, `/x` when started with `HOME=/x`) and ignored `HOME=/x/y` assigned later in the same `-c` string or script file, while bash 3.2.57 used `/x/y` (measured here; an earlier `env -i bash` comparison used `/bin/bash` 3.2.57 because `PATH` was empty, so it proved nothing about 5.3.15; the cause inside bash was not traced).
- Utilities: the probe uses only `cat`, `sort`, `grep -q`, `tr` with POSIX character classes (POSIX.1-2024 `tr`, `[:lower:]` and `[:upper:]` conversion), `kill -s`, and `mktemp -d`; `mktemp` has no page in POSIX.1-2024 (the URL returned 404), so it is the one tool here that is outside the standard, and it ran on macOS, and `mktemp -d` ran under the probe on uutils coreutils 0.13.0 (Alpine edge `uutils-coreutils` package, where `/bin/mktemp` is the uutils multicall binary); GNU and BusyBox are expected to work.
- `set -m` and history expansion cannot be tested because the suite has no controlling terminal; history substitution is interactive-only in bash, and the lab proves that non-interactive `!` inside double quotes is literal in every shell run locally.

## Worked example

The [lab](../labs/24-c-shell-and-its-critique/) has two halves: a Bourne-side probe that the matrix runs under every shell, and nine csh-side snippets that are run by hand because no csh is installed in the matrix images.
Run the first half with `LAB_SHELL=dash bats csh-critique.bats`.

Bourne side, verbatim from `csh-critique-probe.sh` (three of the nine modes):

```sh
case $mode in
  stderr-split)
    # POSIX XCU 2.7: any descriptor can be redirected on its own; csh only has >& (both at once).
    emit >"$d/out" 2>"$d/err"
    got_out=$(cat "$d/out")
    got_err=$(cat "$d/err")
    printf 'stdout=<%s> stderr=<%s>\n' "$got_out" "$got_err"
    # In csh, `echo x >&2` means "stdout and stderr to a file named 2".
    (
      cd "$d" || exit 1
      {
        echo x >&2
      } 2>/dev/null
      if [ -e 2 ]; then
        printf 'file-named-2=created\n'
      else
        printf 'file-named-2=absent\n'
      fi
    )
    ;;
  short-circuit)
    # POSIX XCU 2.9.3: && does not evaluate its right side when the left side fails.
    # Under set -u, evaluating "$X" while X is unset would abort the shell; csh aborts here.
    unset X
    set -u
    if [ -n "${X+set}" ] && [ "$X" = foo ]; then
      printf 'guard=taken\n'
    else
      printf 'guard=skipped\n'
    fi
    printf 'default=%s\n' "${X-fallback}"
    ;;
  heredoc)
    v=X
    quoted=$(
      cat <<'EOF'
v=$v
EOF
    )
    unquoted=$(
      cat <<EOF
v=$v
EOF
    )
    inner=$(
      cat <<'EOF'
a
'EOF'
b
EOF
    )
    expect="a${nl}'EOF'${nl}b"
    kept=no
    if [ "$inner" = "$expect" ]; then
      kept=yes
    fi
    printf 'quoted-delimiter=<%s>\n' "$quoted"
    printf 'unquoted-delimiter=<%s>\n' "$unquoted"
    printf 'quoted-terminator-line-is-body=%s\n' "$kept"
    ;;
esac
```

Output captured by running `csh-critique-probe.sh stderr-split`, `short-circuit`, and `heredoc` under bash 5.3.15 on 2026-11-28 (the test asserts exactly these lines in every shell family):

```text
stdout=<out> stderr=<err>
file-named-2=absent
guard=skipped
default=fallback
quoted-delimiter=<v=$v>
unquoted-delimiter=<v=X>
quoted-terminator-line-is-body=yes
```

The other modes are `stderr-pipe`, `compound-pipe`, `function`, `trap`, `quoting`, and `noclobber`; each prints computed lines and each has a test.

csh side, run by hand with `csh -f FILE` on macOS tcsh 6.21.00 (not asserted by the bats suite); the sources are `csh-side/*.csh` and the transcript is `csh-side/captured-tcsh-6.21.00-macos.txt`.
The first case, `01-short-circuit.csh`:

```csh
# csh side, case 1: variable substitution runs before the expression is evaluated, so && cannot guard.
unset X
if ($?X && $X == foo) echo guard-taken
echo after-if
```

Captured output, exit status 1, and `after-if` is never reached:

```text
X: Undefined variable.
```

Case 2, `02-stderr-redirect.csh`, writes to "stderr" and then lists the directory:

```csh
# csh side, case 2: >&2 names a file called 2, so a script cannot write to its own stderr.
set d = `mktemp -d`
cd $d
echo oops >&2
echo "files: `ls`"
echo "content of 2: `cat 2`"
cd /
rm -rf $d
```

Captured output, exit status 0:

```text
files: 2
content of 2: oops
```

Cases 3 to 9 reproduce, with the same capture format: an untaken `exit (i)` that `-n` and execution both ignore, the closing-quote rule for here-documents, `end | sort -r` printing `a`, `\$5` inside double quotes leaving a backslash and expanding `$5` (`cost is \ and home is ` followed by the value of `$HOME`), `@ c = 4/2` failing, the redirect inside `{ }` being ignored, and `onintr` catching `kill -INT $$`.

## Pitfalls

> [!warning] .cshrc runs inside your script
> Trigger: a script starting `#!/bin/csh` (no `-f`) or run as `csh script`, started by a user, `cron`, or `sudo` with a different `HOME`.
> Symptom: aliases, `set` options, `cd`, `echo`, or a `prompt` from the user's `~/.cshrc` change the script's behavior or output, and it differs by account (measured: a `.cshrc` marker printed before `hello-script`; `-f` removed it).
> Fix: write `#!/bin/csh -f`, or better, use `sh` where `ENV` is read only by interactive shells (POSIX.1-2024 XCU 2.5.3).

> [!warning] Variables are expanded before the guard runs
> Trigger: `if ($?X && $X == foo) echo ok` or `if ($?M) setenv P $M` with the variable unset.
> Symptom: `X: Undefined variable.` and exit status 1, exactly Christiansen's section 6 (measured on 6.21.00); the expansion is `Dfix` over the whole word vector before `doif` sees the expression.
> Fix: nest `if ($?X) then` ... `if ($X == foo) then` ... `endif` ... `endif`, or move the logic to `sh`, where `[ -n "${X+set}" ] && [ "$X" = foo ]` short-circuits.

> [!warning] >&2 is a file named 2
> Trigger: porting `echo "msg" 1>&2` as `echo "msg" >&2` inside csh.
> Symptom: the message vanishes from the terminal and a regular file `2` appears in the current directory (measured), which can later be committed or deleted by a cleanup `rm`.
> Fix: call `sh -c 'echo "msg" 1>&2'` as Christiansen did in section 1a, or keep diagnostics in a Bourne script.

> [!warning] A loop is not a pipeline stage
> Trigger: `foreach ... end | tee log` or `| sort`.
> Symptom: only the first iteration runs in the parent (measured: `a` only), the rest of the pipeline sees an empty stream, and the exit status is 0.
> Fix: put the loop in a separate script or in `sh -c 'for ...; done | cmd'`; in POSIX shells `for ... done | cmd` is ordinary.

> [!warning] The untaken branch is never checked
> Trigger: an `if` branch with `exit (i)` or any bad expression that runs only on a rare path, and `csh -n` as the lint step.
> Symptom: `csh -f -n` exits 0 silently (measured), and the script fails in production when the branch is first taken with `exit: Expression Syntax.`; `execute()` under `-n` runs only the scripting builtins (tcsh `sh.sem.c`).
> Fix: use `sh -n` plus ShellCheck on a POSIX script, where the whole compound command is parsed before it runs (POSIX.1-2024 XCU 2.3: once a `complete_command` has been recognized by the grammar it is executed, so it is parsed whole before it runs; the lab shows the else-branch error stops the `then` branch).

> [!warning] Here-document delimiter with quotes
> Trigger: `cat << 'EOF'` followed by a closing line `EOF`.
> Symptom: no error; the closing line and the rest of the script become the body (measured), and `foreach` "doesn't ignore here documents when looking for its end" (FreeBSD `csh(1)`, BUGS).
> Fix: close with the quoted word exactly (`'EOF'`) as Joy's example does, or write the here-document in `sh`.

> [!warning] Predictable here-document temp files (CVE-2000-1134)
> Trigger: `csh` or `tcsh` before the November 2000 fixes running any script that uses `<<`, with a local attacker able to write in `/tmp`.
> Symptom: the shell opened a "predictable filename based on the process ID" and overwrote a file the attacker symlinked to, with the here-document text as content (FreeBSD-SA-00:76, announced 2000-11-20; NVD, published 2001-01-09, which also lists sh and bash).
> Fix: current tcsh uses `mkstemp` (tcsh `sh.dol.c`, `heredoc`); on any shell, set `TMPDIR` to a private directory and avoid `<<` in privileged scripts.

> [!warning] Backquotes in prompts and imported variables (CVE-1999-1383)
> Trigger: tcsh 6.05 or bash before 1.14.7 expanding a directory name that contains a backquote through `\w` in `PS1`, or Christiansen's `setenv TERM '...backquote...'` then `csh -f`.
> Symptom: the commands enclosed in the directory name were executed when the shell expanded `\w`, letting a local user gain privileges (NVD CVE-1999-1383, published 1996-09-13), and Christiansen's `setenv TERM` example shows the same re-scanning of an imported value (section 5).
> Fix: never reflect untrusted strings through a second round of substitution; in POSIX shells quote every expansion and use `printf '%s'`.

> [!warning] Expression spacing
> Trigger: `@ c = 4/2` or `if ($a==$b)`.
> Symptom: `@: Badly formed number.` and exit status 1 (measured); the manual says "no two components of an expression can appear in the same word".
> Fix: surround every operator with spaces, or use `expr` or POSIX `$((...))` in `sh`.

## Security and robustness

- Treat `.cshrc` as code run in every script: the manual's `-m` flag "loads ~/.tcshrc even if it does not belong to the effective user", which implies that tcsh normally refuses such a file, so a privileged csh script run with an attacker-influenced `HOME` is a startup-file injection point (FreeBSD `csh(1)`, `-m`); POSIX closes the same hole for `ENV` by ignoring it when real and effective IDs differ (XCU 2.5.3).
- Linux ignores the set-user-ID and set-group-ID bits on scripts, so a "setuid csh script" is not a mechanism there (execve(2), Interpreter scripts).
- `csh -e` exits when any command fails, the nearest thing to `set -e`; the lab does not test it, and the same caveats as [[errexit-Semantics-and-Exceptions]] apply to the Bourne version.
- The fatal "Undefined variable" error is a robustness feature, equivalent to `set -u`, but it cannot be conditionally avoided on the same line, which turns a safety net into the short-circuit trap above.
- Temporary files: here-documents were a symlink-overwrite vector (CVE-2000-1134); in any shell create scratch space with `mktemp -d`, as the lab does, and clean up with `trap ... EXIT`, which csh cannot express.
- A csh `-n` pass proves almost nothing (see the pitfall); a POSIX script gets `sh -n` plus ShellCheck, and ShellCheck does not accept csh at all.
- Emitting csh syntax from a Bourne or compiled tool remains legitimate: OpenSSH `ssh-agent -c` will "Generate C-shell commands on standard output" and is the default when `SHELL` looks like a csh-style shell (local `man ssh-agent` on macOS, not a fetched URL), so users of csh can `eval` it without anyone writing csh logic.

## The principal's view

- Decision: do not write new csh scripts, and do not accept them in a shared repository, because the critique is structural: no functions (aliases only), per-line parsing, builtin control flow, one trappable signal, and no descriptor plumbing cannot be patched without becoming a different language.
- Evidence that the structure, not the bugs, is the problem: tcsh has fixed many individual defects (the here-document temp file, `if(` whitespace on 6.21.00 per measurement, `{ }` redirection in 6.24.14) and still documents "Control structures should be parsed rather than being recognized as built-in commands" as a known bug.
- Trade-off of banning it: users and vendors still have `.cshrc`, environment-module scripts, and EDA flows that must be sourced by csh; the downside is a thin csh shim you must keep correct, so keep it to `setenv` and `set path` lines generated by a Bourne or compiled program (the `ssh-agent -c` pattern) and keep logic out of it.
- Interactive use is a taste question: history substitution, `~`, job control, and `noclobber` all migrated into ksh, bash, and zsh, and tcsh is still maintained (V6.24.16, 2025-07-09), so there is no technical case to forbid it as someone's login shell, only to forbid it as a scripting language.
- Use a different tool when: it is portable and small, use POSIX `sh` checked in the matrix; it is bigger than a Makefile-sized glue script, use Python or another real language, which is Christiansen's own rule of thumb ("if it's the size that fits in a Makefile, it gets written in the Bourne shell, but anything bigger gets written in Perl").
- Migration policy for a legacy fleet: inventory scripts by shebang and by `#!/bin/csh` without `-f`, fix the `-f` omission first because it is a one-line change that removes account-dependent behavior, then port by risk, because a faithful port must replace `$?x` tests, `>&` idioms, `$<`, and `@` arithmetic one by one.

## Interview questions

> [!question] L5: Why does `echo oops >&2` not write to standard error in csh, and what does the Bourne shell do instead?
>
> > [!success]- Answer
> > `csh` has no descriptor numbers, so it parses `>&` as the operator that sends both stdout and stderr to a file, and `2` becomes the filename.
> > The result is a regular file named `2` containing `oops`, which was measured on tcsh 6.21.00.
> > In POSIX `sh`, `>&2` is a duplication of descriptor 2 onto descriptor 1 (POSIX.1-2024 XCU 2.7), so the message reaches the real stderr and no file is created, which the lab asserts for every shell.
> >
> > Follow-up: How would you send only stderr through a pipe in the Bourne shell, and which zsh option changes the answer?

> [!question] L5: What does a non-interactive csh read before it runs your script, and how do you stop it?
>
> > [!success]- Answer
> > It reads `/etc/csh.cshrc` and `~/.tcshrc` or `~/.cshrc` even though it is not a login shell (FreeBSD `csh(1)`, Startup and shutdown).
> > Joy's 1980 paper says all shells started during a session read `.cshrc`.
> > The fix is `-f`, as in `#!/bin/csh -f`, which skips startup files and command hashing.
> > A POSIX shell reads `ENV` only when interactive, so `sh -c` is unaffected.
> >
> > Follow-up: Why does Linux treat `-f` on the `#!` line as one argument, and what happens if you write two options?

> [!question] L6: Predict the output (csh, tcsh 6.21.00): `foreach i (a b c)` then `echo $i` then `end | sort -r`.
>
> > [!success]- Answer
> > It prints the single line `a` and exits 0, not `c b a`.
> > `execute()` forks a builtin whose output is piped, so `end` runs in a child and its `bseek` back to the loop start never reaches the parent shell (tcsh `sh.sem.c`).
> > The parent carries on after the first iteration, and `sort -r` reads nothing from `end`.
> > In `sh`, `for i in a b c; do echo "$i"; done | sort -r` prints `c`, `b`, `a`, because `for` is a compound command in a pipeline.
> >
> > Follow-up: What would you change in the csh script to get the loop output sorted, without leaving csh?

> [!question] L6: Debug this script, a port of a csh idiom that always takes the `then` branch and then aborts.
>
> ```sh
> #!/bin/sh
> set -u
> if [ $?MANPAGER ]; then PAGER=$MANPAGER; fi
> echo reached
> ```
>
> > [!success]- Answer
> > In `sh`, `$?` is the previous exit status, so `$?MANPAGER` expands to `0MANPAGER`, a non-empty string, and `[ 0MANPAGER ]` is always true.
> > The branch then reads `$MANPAGER` under `set -u`, and dash reports `SCRIPT: 3: MANPAGER: parameter not set` (the script path, then line 3) and exits 2 (measured on dash 0.5.13.5 here and dash 0.5.12 in the Debian image).
> > `$?name` is csh's "is this variable set" test (Joy, section 3.4), and the Bourne spelling is `[ -n "${MANPAGER+x}" ]`, or simply `PAGER=${MANPAGER:-$PAGER}`.
> >
> > Follow-up: Why does csh itself fail on `if ($?MANPAGER) setenv PAGER $MANPAGER` when `MANPAGER` is unset?

> [!question] L6: How did POSIX treat the C shell, and which csh ideas ended up in the standard?
>
> > [!success]- Answer
> > The rationale says the System V shell was chosen as the starting point and "the BSD C shell was excluded from consideration" (XCU rationale C.2.1), citing the Bourne-shell base of historical scripts and tutorials.
> > Tilde expansion (XCU 2.6.1), job control (XCU 2.11, `set -m`), `set -C` with `>|` (the `>|` spelling is credited to the KornShell), and `${#parameter}` all have csh antecedents, while `!!` history was not adopted.
> > `#!` stayed unspecified.
> >
> > Follow-up: Why did the committee reserve `#!` instead of banning or requiring it?

> [!question] L6: Explain how csh decides which interpreter runs a script with no `#!` line, and how POSIX differs.
>
> > [!success]- Answer
> > On `ENOEXEC`, tcsh's `texec()` checks the first bytes: unprintable data is refused, a leading `#` selects csh, anything else selects the Bourne shell path (tcsh `sh.exec.c`).
> > That convention predates kernel `#!`, which appeared in Research Unix and 4.2BSD as default.
> > POSIX says the shell executes "a shell invoked with the pathname", may apply a binary heuristic, and returns 126 when it refuses (XCU 2.9.1.6); dash re-executes through `_PATH_BSHELL` (`tryexec`).
> > The lab proves that a no-`#!` executable runs as a shell script in every family.
> >
> > Follow-up: What breaks when a script begins with `:` or a blank line under the csh rule?

> [!question] L7+: What would have to change in the design for csh to gain `trap`, functions, and `foreach | sort`?
>
> > [!success]- Answer
> > The problems are consequences of reading one line, parsing only that line, and implementing control flow by seeking the input (tcsh `process`, `doforeach`, `gotolab`).
> > Functions need a parsed body with its own positional parameters, pipelines need a compound command that can be forked as a whole, and a whole-file syntax check needs a tree for untaken code.
> > That is a rewrite to a different language, which is what the tcsh manual's BUGS entry on parsing control structures describes, and what ksh and POSIX sh already were.
> > Alias-based workarounds hit the same wall: aliases are expanded before parsing and take arguments only through history references like the `\!^` in Joy's `whois` example (Joy, section 2.4).
> >
> > Follow-up: Which parts of the critique did tcsh fix anyway, and what evidence do you have?

> [!question] L7+: Give a migration plan with a risk ranking for 400 inherited csh scripts in a production fleet.
>
> > [!success]- Answer
> > First, grep for shebangs lacking `-f` and fix those, because account-dependent `.cshrc` loading is the highest-probability, lowest-cost fix.
> > Second, rank scripts by blast radius and by use of `$<`, `>&`, `@`, `$?var`, and `foreach | cmd`, since each has a measurable behavior difference in a port.
> > Third, port with a characterization harness: capture stdout, stderr, files, and exit status from the csh original, then assert the same from the POSIX version under the shell matrix.
> > Leave csh only where it is sourced by users' interactive shells, and generate that fragment from a program, as `ssh-agent -c` does.
> >
> > Follow-up: How would you detect scripts that only ever fail in a rarely taken branch?

> [!question] L7+: What is the general design lesson of CVE-2000-1134, which hit the here-documents of csh, tcsh, sh, and bash?
>
> > [!success]- Answer
> > Any shell that implements `<<` by writing a temp file must create it with an unpredictable name and exclusive open (`mkstemp`, as tcsh now does in `heredoc`), not a name derived from the process ID (FreeBSD-SA-00:76).
> > The impact was an arbitrary overwrite of a file writable by the victim, usually a denial of service, because the attacker does not control the content.
> > The same atomic-create reasoning is why POSIX specifies `noclobber` through `O_CREAT|O_EXCL` semantics (XCU 2.7.2) and why scripts use `mktemp -d`.
> >
> > Follow-up: How would you verify that a shell you ship does not leave a here-document file in `TMPDIR`?

## Related

Prerequisites: [[Bourne-Shell]]

Next: [[KornShell-and-POSIX-Standardization]]

See also: [[Thompson-and-PWB-Shells]], [[rc-and-es]], [[Modern-Shell-Language-Design]], [[McIlroy-and-Pipes]], [[Program-Design-in-the-UNIX-Environment]], [[Here-Documents]], [[Redirection-Order-and-Semantics]], [[Startup-File-Decision-Table]], [[BASH_ENV-and-ENV]], [[Job-Control-Signals]], [[Traps-and-EXIT]], [[Tilde-Expansion]], [[History-Design]]

## Further reading

- [Joy, "An Introduction to the C shell" (4.3BSD USD 4)](https://docs-archive.freebsd.org/44doc/usd/04.csh/paper.html): the author's own description of history, aliases, `.cshrc`, here-documents, and `onintr`.
- [Christiansen, "Csh Programming Considered Harmful" (comp.unix.shell, 6 October 1996)](https://www.faqs.org/faqs/unix-faq/shell/csh-whynot/): the critique this note tests item by item.
- [FreeBSD `csh(1)` (tcsh)](https://man.freebsd.org/cgi/man.cgi?query=csh&sektion=1&format=html): the maintained manual, including the BUGS section that concedes the parsing design.
- [tcsh source repository](https://github.com/tcsh-org/tcsh): `sh.c`, `sh.func.c`, `sh.sem.c`, `sh.dol.c`, `sh.exec.c`, and the `Fixes` file, for the mechanisms and the release history.
- [POSIX.1-2024 XCU chapter 2, Shell Command Language](https://pubs.opengroup.org/onlinepubs/9799919799/utilities/V3_chap02.html): the standard the C shell was excluded from, and the sections cited above.
- [POSIX.1-2024 XCU rationale, C.2](https://pubs.opengroup.org/onlinepubs/9799919799/xrat/V4_xcu_chap01.html): why the System V shell was chosen and what was borrowed.
- [McKusick, "Twenty Years of Berkeley Unix"](https://www.oreilly.com/openbook/opensources/book/kirkmck.html): dates for 2BSD, 3BSD, and the 4BSD job control.
- [FreeBSD-SA-00:76, tcsh/csh creates insecure temporary file](https://www.freebsd.org/security/advisories/FreeBSD-SA-00:76.tcsh-csh.asc): the here-document incident write-up.
- [execve(2), Linux man-pages](https://man7.org/linux/man-pages/man2/execve.2.html): the interpreter-script limits and argument rules.
