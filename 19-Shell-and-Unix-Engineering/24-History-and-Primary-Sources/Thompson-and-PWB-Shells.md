---
type: paper
track: [sde, distinguished]
level:
status: solid
last_reviewed:
sources:
  - "https://www.tuhs.org/Archive/Distributions/Research/Dennis_v6/v6src.tar.gz"
  - "https://man.cat-v.org/unix-6th/1/sh"
  - "https://man.cat-v.org/unix-6th/1/if"
  - "https://man.cat-v.org/unix-6th/1/goto"
  - "https://man.cat-v.org/unix-6th/8/glob"
  - "https://man.cat-v.org/unix-6th/3/ttyn"
  - "https://man.cat-v.org/unix-1st/1/sh"
  - "https://man.cat-v.org/unix_7th/1/sh"
  - "https://www.tuhs.org/Archive/Distributions/USDL/spencer_pwb.tar.gz"
  - "https://www.tuhs.org/Archive/Distributions/USDL/README"
  - "https://www.tuhs.org/Archive/Distributions/RELEASE_DATES"
  - "https://grosskurth.ca/bib/1976/mashey-command.pdf"
  - "https://www.read.seas.harvard.edu/~kohler/class/aosref/ritchie84evolution.pdf"
  - "https://www.tuhs.org/Archive/Documentation/Papers/unix_cacm74.pdf"
  - "https://pubs.opengroup.org/onlinepubs/9799919799/utilities/sh.html"
  - "https://pubs.opengroup.org/onlinepubs/9799919799/utilities/V3_chap02.html"
  - "https://pkgsrc.se/shells/etsh"
  - "https://man.cat-v.org/unix-6th/2/open"
  - "https://pubs.opengroup.org/onlinepubs/9799919799/basedefs/V1_chap09.html"
  - "https://cdn.netbsd.org/pub/pkgsrc/current/pkgsrc/shells/etsh/index.html"
  - "https://www.tuhs.org/cgi-bin/utree.pl?file=V6/usr/sys/ken/sys2.c"
  - "https://www.tuhs.org/cgi-bin/utree.pl?file=PWB1/usr/man/man1/sh.1"
  - "https://bugs.debian.org/cgi-bin/bugreport.cgi?bug=862907"
  - "https://kernel.googlesource.com/pub/scm/utils/dash/dash/+/b1864ee9f2418f84d918ef101dab972ecf4f852f"
  - "https://pkgs.alpinelinux.org/package/v3.22/main/aarch64/dash"
  - "https://sources.debian.org/src/busybox/1:1.37.0-6/shell/ash.c"
---

# Thompson and PWB Shells

> [!summary] Claim
> The Sixth Edition Thompson shell ran `if`, `goto`, and `exit` as separate programs, with `goto` and `exit` steering the shell through the shared script offset on fd 0, and the PWB shell preserved that input contract while adding variables, conditional command lists, and built-in control flow.

Part of [History and Primary Sources](README.md) in [Shell and Unix Engineering](../README.md).

## TL;DR

- Mechanism: the shell reads its command file one line at a time from fd 0, a child that shares that open file description can `lseek` it, and so a separate program named `goto` or `exit` changes which line the shell reads next.
- When the shell reads commands from stdin, a child sharing stdin can consume the remaining script, and POSIX requires the offset to point immediately after the command when the child starts (POSIX.1-2024 XCU sh, STDIN).
- Unquoted `$1` substituted text before parsing, so `;` could introduce a command and `<` could introduce a redirection.
  PWB gave `&&` higher precedence than `||` and `shift 2` removed only the second argument, whereas POSIX gives the operators equal precedence and `shift 2` removes the first two arguments.
- Portability fact: bash, zsh, ksh93, mksh, yash, posh, and dash 0.5.13.5 still follow a child's `lseek` on a seekable stdin script, but Debian's dash 0.5.12 and BusyBox ash 1.37.0 read ahead and ignore it (measured in the shell matrix images, 2026-11-29); the V6 glob rules (`[!a]`, `[a-]`, `d*/f`, "No match") match no modern shell.
- When not to use it: never write new scripts in this style; the 1977 PWB manual itself treats its control commands as an implementation detail ("no guarantee is given that this will remain so"), and `if ... fi`, `case`, `while`, `trap`, and here-documents replaced every one of them.

## Mental model

```mermaid
flowchart LR
  F["command file<br/>= fd 0 of sh<br/>one open file description"] -->|"read(0, buf, 1)<br/>one byte per call"| SH["sh<br/>parse one line"]
  SH -->|"fork + execv"| CH["child program<br/>goto / exit / if"]
  CH -->|"seek(0, off, whence)<br/>moves the shared offset"| F
  SH -->|"pwait: wait(2)"| SH
  SH -->|"next read(0, ...)<br/>starts at the new offset"| F
```

Unless fd 0 is redirected, the child inherits a descriptor for the same open file description as the shell and both processes share its offset.
The V6 shell issues a one-byte `read` for each byte, so its own reads never put the offset past the text it has consumed.
When `SH` forks `CH`, the child inherits fd 0, and its `seek` (the V6 name for `lseek`) rewinds the file for `goto` or sends it to the end for `exit`.
After `wait` returns, the shell's next one-byte `read` starts wherever the child left the offset, so the "control structure" is nothing but a side effect on a file that two processes share.

## How it works

### Lineage and what is primary here

- The shell was a user-level program from the start, and Ritchie writes that this was "crucial to subsequent development"; on the PDP-7 the `exit` call "caused the system to read in a fresh copy of the shell over the terminated command" (Ritchie 1984, "The Evolution of the Unix Time-sharing System").
- Process control in its modern form (fork, exec, wait) arrived on the PDP-11; `chdir` then had to become an internal command, because a child cannot change its parent, and Ritchie adds that "several command-like functions have the same property, for example login" (Ritchie 1984).
- Command files exposed a second bug: the I/O pointer lived in the process, so `sh comfile >output` made `who` overwrite the output of `ls`; the fix was "a new system table to contain the IO pointers of open files independently of the process in which they were opened" (Ritchie 1984).
  That table is the open file description, and everything in this note depends on it.
- Ritchie and Thompson show the execution path in the 1974 paper, sections 6.4 and 6.5: invoke the shell recursively as `sh < tryout`, run the file's three commands, then return control to the outer shell when its `wait` sees the inner shell exit at EOF.
  For regular files, V6 kernel `rdwr` advances `fp->f_offset` by the bytes transferred and `seek` updates that same field, which is why reads and seeks in different processes can change the same position (V6 `usr/sys/ken/sys2.c`).
- The First Edition page archived at man.cat-v.org describes a shell with `;`, `&`, `<`/`>` redirection, and `*` and `?` expansion through `/etc/glob`, but no `[` class and no pipes (`man.cat-v.org/unix-1st/1/sh`).
- Pipes arrived in 1972 with a notation built from `<` and `>` that "survived only a couple of months" before "the present one that uses a unique operator to separate components of a pipeline" (Ritchie 1984); [[McIlroy-and-Pipes]] covers that history, so here it matters only that the V6 lexer still accepts `^` as a synonym for `|` (V6 s2/sh.c, `word` and `syn2`).
- Sixth Edition: May 1975; PWB/UNIX: June 1977 (in use); Seventh Edition, with the Bourne shell: January 1979 (TUHS `RELEASE_DATES`).
- The PWB shell is Thompson's shell extended for the Programmer's Workbench, as described by Mashey, who credits Haight and Glasser with implementing many of the additions (Mashey 1976, Acknowledgements).
- Sources used: the V6 `s2/sh.c`, `s1/glob.c`, `s1/if.c`, `s1/goto.c`, and `s1/exit.c` from `v6src.tar.gz`; the PWB distribution from Henry Spencer, whose `sh.c` header reads "2.44 of 5/26/77" and whose `sh.1` is dated 5/31/77 (the TUHS README says it is "roughly identical to PWB/1.0", unconfirmed, and warns that file dates may be wrong); and Mashey's ICSE paper, pages 169 to 176.

### The V6 shell, top to bottom

`s2/sh.c` is 898 lines (counted on the fetched tarball).
Everything below is read from that file unless another source is named.

**Startup (`main`).**

- The shell closes descriptors 2 through 14, then calls `dup(1)`.
  In the normal startup with fd 0 and fd 1 open, the duplicate lands on fd 2 and keeps the shell's original stdout even when a child redirects fd 1.
- That is the whole mechanism behind the manual's sentence "In commands called by the Shell, file descriptor 2 refers to the standard output of the Shell before any redirection", and behind the BUGS entry "There is no way to redirect the diagnostic output" (V6 sh(I)).
- With arguments, the prompt is turned off: `-c STRING` sets `arginp`, `-t` sets `onelflg` for a single line, and a file name does `close(0); open(v[1], 0)`, so the script becomes fd 0.
- A shell whose `argv[0]` starts with `-` (a login shell), or whose first argument is a `-` flag, sets `setintr` and ignores `INTR` and `QUIT`; the prompt is `% `, or `# ` when the low byte of `getuid()` is 0 (`(uid = getuid())&0377`).

**Reading and lexing (`getc`, `readc`, `word`).**

- `readc` does `read(0, &cc, 1)`: one system call per byte, with no buffering, so the shared offset always equals the bytes consumed.
  That is what lets V6 get away with no synchronization code at all; the PWB shell had to add some (below).
- `word` ends a word at any of `" '\"\t;&<>()|^\n"`; the metacharacters `& ; < > ( ) | ^` and newline each become a one-character word.
- A character inside single or double quotes, or after a backslash, gets bit 0200 (`QUOTE`) set, and `tglob` later tests only the unquoted characters for `[`, `?`, `*`.
  Quote status therefore travels in the eighth bit of each byte, even across the `exec` of `/etc/glob`, which strips the bit itself.
- `$` is handled in `getc`: `$0` to `$9` pull in `dolv[n]` when `n < dolc`, `$$` pulls in a five-digit process id, and a `$` followed by anything else is dropped, with the character after it returned as ordinary input.
- Characters from a substituted argument come back from `getc` without the `QUOTE` bit, so the lexer treats a `;`, `<`, `>`, `|`, or blank inside an argument as live syntax.
- The quoted-string branch of `word` calls `readc` directly, so nothing is substituted inside quotes: in V6 the text `"$1"` is the two characters `$1`.
  The PWB manual's "In particular, the argument `$1` can be passed unchanged to another command by using `"$1"`" is therefore a PWB addition (PWB sh(I)).
- Buffers are fixed: `line[1000]`, `args[50]`, `trebuf[100]`, with the limit checks at `linep > elinep` ("Too many characters"), `argp > eargp` ("Too many args"), and `tree()` ("Command line overflow").

**Parsing (`main1`, `syntax`, `syn1` to `syn3`).**

- `main1` collects every word of a line into `args[]` until the newline word, and only then parses, so a syntax error costs the whole line and a `$1` anywhere on the line is already substituted.
- `syn1` splits on `;`, `&`, newline outside parentheses (a list, node `TLST`); `syn2` splits on `|` or `^` (a pipeline, `TFIL`); `syn3` extracts `<`, `>`, `>>` operands and either a parenthesized list (`TPAR`) or a simple command (`TCOM`).
- In a simple command node, `DLEF` and `DRIT` hold the input and output names and `DCOM` starts the argument vector.
  In `TLST` and `TFIL` nodes the same `DLEF` and `DRIT` slots hold pointers to the left and right subtrees.
- V6 has no `&&` or `||`; those arrive with PWB.

**Execution (`execute`).**

- `chdir`, `shift`, `login`, `newgrp`, `wait`, and `:` are done in the shell; everything else falls into the fork path, so the V6 shell has exactly six builtins.
- `login` and `newgrp` `execv` in place and only when the shell is interactive; `:` returns immediately, which is what makes a label line a no-op.
- The child redirects by closing a descriptor and opening a file so that the lowest-numbered-descriptor rule puts it in place: `close(0); open(name, 0)` for `<`, and `close(1); dup(i); close(i)` for `>`.
- `>` is `creat(name, 0666)`; `>>` opens the file for writing and does `seek(i, 0, 2)` once, or creates it, so the position is fixed at open time and two concurrent appenders can overwrite each other; V6 open(II) offers only modes 0 (read), 1 (write), and 2 (read and write), with no append mode (`man.cat-v.org/unix-6th/2/open`).
- A background command (`&`) has `FINT`: the child skips the reset of `INTR` and `QUIT` to default, so it keeps the shell's dispositions (ignored in a login shell), reads `/dev/null` unless redirected, and its pid is printed (`prn(i)`); any other command in a login shell (`setintr`) resets those signals to default in the child.
- The parent waits only for the pipeline's last process: `pwait(i, t)` loops on `wait` until it sees pid `i`, reporting any other child that finishes meanwhile.

**Getting from a word to a program (`texec`, `/etc/glob`).**

- If any argument still contains an unquoted `[`, `?`, or `*` (`gflg`), the child execs `/etc/glob` with the whole argument vector, and glob finds the command itself; otherwise `trim` strips the quote bits and `texec` tries the name as given, then `/bin/NAME`, then `/usr/bin/NAME`.
- When `execv` fails with `ENOEXEC`, `texec` runs `/bin/sh` on the file; that is how a file with no `#!` line becomes a "shell procedure" (the manual: "a new Shell is created to execute it").
  POSIX keeps the behavior: on `[ENOEXEC]` "the shell shall execute a command equivalent to having a shell invoked with the pathname" (POSIX.1-2024 XCU 2.9.1.6).
- The default search order starts with the current directory (the name as given), then `/bin`, then `/usr/bin`; a command named with a `/` still gets the `/bin` and `/usr/bin` retries in V6, which the PWB manual later fixed ("If a command name contains a `/`, it is invoked as is, and no prepending ever occurs").

**Termination and errors (`pwait`, `err`).**

- `pwait` reads `e = s & 0177`, the terminating signal, and prints the table entry (`Bus error`, `Killed`, and so on) plus " -- Core dumped" when the core bit is set; it never reads the exit-status byte `s >> 8`.
  The V6 shell therefore has no `$?`; the only consumer of an exit code is `if {command}`, which waits for the child itself (V6 s1/if.c).
- Every shell-detected error calls `err`, which prints the message and, when the prompt is off (a script, `-c`, or `-t`), does `seek(0, 0, 2); exit()`.
  The abort rule in the manual, "Any Shell-detected error, or an interrupt signal, during the execution of a command file causes the Shell to cease execution of that file", is that one line.
- The child process that finds `NAME: not found` calls `err` too, so in a script the child itself seeks the shared fd 0 to the end of the file (unless that command's stdin was redirected or piped) and the parent shell then finds end of file.
  This is why a missing command in a V6 script ended the script, where the modern shells run here report 127 and continue (lab test 24); POSIX permits either, since its table of shell errors says a non-interactive shell "may exit" on "Command not found" (POSIX.1-2024 XCU 2.8.1).

### Control flow outside the shell

`exit`, `goto`, and `if` are ordinary a.out files in `/bin` (V6 `s1/exit.c`, `s1/goto.c`, `s1/if.c`); the six builtins above do not include them.

**Why a child can steer the parent.**

- `fork` duplicates the descriptor table, `execv` preserves it, and both descriptors point at one open file description with one offset, so a `seek` in the child is visible to the parent.
- Ritchie dates the need for that shared offset to command files (above); Mashey states it for users: "a child inherits the parent's open files, and can manipulate the associated read/write pointers thus shared with the parent" (Mashey 1976, section 2.2).
  He adds that this "permits processes to share the use of a common input stream in various useful ways".

**`exit`.**

- The whole program is `seek(0, 0, 2)`: offset 0 from the end of fd 0 (V6 s1/exit.c, 5 lines).
- The shell's next `read` returns 0, and `readc` calls `exit()` on a short read.
  On a pipe, the failed `seek` leaves the stream in place and the shell can continue reading it (V6 `usr/sys/ken/sys2.c`, `seek`).

**`goto LABEL`.**

- It seeks fd 0 to the start, scans line by line for one that begins with `:`, then spaces (only `' '`, not tabs), then the label, and seeks to the first byte after that line (V6 s1/goto.c, `getlin`, `compar`).
- `:` is the shell's own do-nothing command, which is why a label line is legal input for the shell and why the file has to be read twice, once by `goto` and once by the shell.
- With a missing argument or a terminal on fd 0, `goto` prints `goto error` and attempts to seek to EOF (V6 `s1/goto.c`, ttyn(III)).
  A pipe is not a terminal, so V6 `goto` passes the `ttyn` check and ignores the failed rewind (`ESPIPE` from V6 kernel `seek`), then scans forward through the remaining pipe data until a label or EOF.
  A matching label consumes input through the label line, but its final seek also fails, so a pipe cannot implement the backward jump.
  Lab test 6 asserts the modern helper's explicit error on non-seekable input for both `exit` and `goto` (the latter fails in `pread`).
- If the label is not found it prints `label not found` and returns, leaving the offset at the end of the scan, which is the end of the file, so the V6 script ends there (the lab's `seekctl` scans with `pread`, which leaves the offset alone, so lab test 3 shows its script continuing instead).

**`if EXPR COMMAND ARGS`.**

- `if` is a recursive-descent evaluator over its own `argv` (`exp`, `e1`, `e2`, `e3`): `-o` binds loosest, then `-a`, then `!`, then primaries `-r FILE`, `-w FILE`, `S1 = S2`, `S1 != S2`, parentheses, and `{ COMMAND }`.
- `-c` is a stub that always returns 1 (`tcreat` in `if.c`), even though the manual lists only `-r` and `-w` (V6 if(I)).
- `{ command }` forks, execs the command with `doex(1)`, and is true when the whole `wait` status word is zero, so death by signal is false.
  The `-a` and `-o` implementations combine operands with `&` and `|`, so the right expression is evaluated even when the left already determines the result.
- When true, `doex(0)` `execv`s the command, trying `NAME`, then `/bin/NAME`, then `/usr/bin/NAME`; if nothing runs it prints `no command` and seeks to the end of the file.
- Because `if` execs its command, the command cannot be a shell builtin; the PWB manual says its special commands "generally do not work when named as arguments to programs like time, if, or nohup".

**Costs and limits of the design.**

- Every `goto`, `if`, and `exit` is a fork and an exec of an a.out, and `goto` rereads the file from offset 0 every time, so a loop of n iterations over a script of s bytes scans O(n x s) bytes.
- Backward control flow and a seek to EOF require seekable script input.
  A forward conditional that just tests a file or an exit status still works on a stream, subject to what its child reads from fd 0.
- A label scan runs over raw text, so data lines meant for another program (the `ed` input Mashey describes) can contain a line that starts with `:` and capture a `goto` (PWB if(I), BUGS: "strange results if they are encountered while searching").
- Mashey's 1976 assessment already lists the fix as planned work: "Creation of a 'high-speed' shell that includes the bulk of the control structure code" and "Addition of while to the shell".

**Inline data.**

- Because the script is the standard input of every command in it, a program can read its own data from the following lines: Mashey's example is five lines of `ed` input after the `ed` command, and he warns that this is fine only for programs that "are careful in their method of reading, i.e., do not read beyond their own data" (Mashey 1976, section 4.8).
- This is the ancestor of the here-document; POSIX makes it explicit syntax: the `<<` operators "allow redirection of subsequent lines read by the shell to the input of a command" (POSIX.1-2024 XCU 2.7.4), and the shell no longer relies on the child to stop at the right byte.
  See [[Here-Documents]].
- PWB added a `pump` command for the same purpose: it reads its standard input until a line holding only `eofstr` (default `!`), substituting `$` references, with a `-` flag to suppress that and a `+` flag to drop leading tabs (PWB sh(I)).

### `/etc/glob`

- The shell does not expand patterns itself in V6; it execs `/etc/glob COMMAND ARG...` and glob does the expansion and then execs COMMAND (V6 s1/glob.c; the FILES section of V6 sh(I) lists `/etc/glob` as the interpreter of `*`, `?`, and `[`).
- `expand` finds the first `*`, `?`, or `[`, then walks back to the preceding `/`; the text before that slash is the directory (or `/` if the slash is first) and the text after it is the pattern; with no slash, the directory is `.`.
  Only one directory level can therefore hold a pattern: `d*/f` is read as the single pattern `d*/f` against the names in `.`, and no name contains a slash.
- It reads the directory as raw 16-byte records (a 2-byte i-number and 14 name bytes), skips i-number 0, and so cannot see a name longer than 14 bytes, which is the V6 limit anyway.
- `match` rejects any name beginning with `.` unless the pattern also begins with `.`; `amatch` implements `?`, `*`, and a bracket class by recursion.
- A class has no negation: in `[!a]` the `!` is an ordinary member.
  A `-` consumes the next pattern byte as the end of a range, so `[a-]` takes `]` as the range end and then runs off the end of the pattern, which returns "no match" for every name.
  A `[` with no closing `]` never matches either.
- Each argument's matches are sorted by byte value (`compar`), and the lists of different arguments are not merged.
- `ncoll` counts matches over all pattern arguments; if it is zero the command is not run and glob prints `No match`.
  A pattern that matches nothing contributes no argument at all, so with two patterns where only one matches the other simply disappears (the PWB manual states it: "a diagnostic is only printed if they all fail to match").
- Generated names live in a 522-byte string area (`STRSIZ`) and a 200-pointer array; overflow of the string area (in `cat`), or `E2BIG` from `execv`, prints `Arg list too long`, while `*av++` into the pointer array has no bound check at all.
  The check is `s2 > &ab[STRSIZ]`, which lets one byte past the end through; the lab port uses a larger buffer for that reason (source reading, not tested at the boundary).
- Quoted metacharacters arrive with bit 0200 set and never match as metacharacters; glob strips the bit with `& 0177` as it copies.
- The First Edition manual lists a glob bug: "If a `*` or `?` is used, the command must be in `/bin` (Not, for example, in the user's directory.)" (`man.cat-v.org/unix-1st/1/sh`).
- POSIX changed every one of these: slash is matched only by a literal slash and each path component is expanded on its own, `[!` negates, an unterminated `[` matches itself, a pattern with no match "shall be left unchanged", and results sort by the locale's collating sequence (POSIX.1-2024 XCU 2.14.1, 2.14.3, 2.6.6).
  A `-` first or last in a bracket expression is literal: it "shall be treated as itself if it occurs first (after an initial '^', if any) or last" (POSIX.1-2024 XBD 9.3.5), and the shells run here agree (lab test 12).
  See [[Pathname-Expansion]].

### What the PWB shell added

The sh(I) page dated 5/31/77 (PWB `usr/man/man1/sh.1`) and Mashey's paper describe the same system at two points in time.

| Feature | PWB form | Source |
|---|---|---|
| Variables | 26 single-letter strings `$a` to `$z`, set with `= a value` or `= a` (read a line from stdin); `$a` to `$m` start null | sh(I), Mashey 4.3 |
| Predefined | `$n` argument count, `$p` search path, `$r` last exit code, `$s` login directory, `$t` tty letter, `$w` file system name, `$z` shell for procedures, `$*` all arguments, `$$` pid | sh(I) |
| Command lists | `a && b` and `a \|\| b` using `$r`; "The `&&` operator has higher precedence" | sh(I), `execute` TAND and TOR |
| Conditionals | `if expr then ... else ... endif`, `test expr`, new primaries `-s -f -d -z -n` and `-eq -ne -gt -ge -lt -le` | if(I) |
| Multiway | `switch arg`, `: label` lines, `breaksw`, `: default`, `endsw`; the first matching label or `: default` at this nesting level wins | switch(I), `search`, `match` |
| Loops | `while expr`, `end`, `break`, `continue`; nested up to three deep | while(I), `WDEEP 3` |
| Interrupts | `onintr label`, `onintr` alone, `onintr -` to ignore | onintr(I) |
| Input switching | `next [file]` makes a file the standard input and never returns to the old one | next(I), Mashey 4.5.7 |
| Inline data | `pump [+] [-[subchar]] [eofstr]` | sh(I) |
| Tracing | `-v` on invocation; `opt -v` and `opt +v` toggle tracing, `opt -p prompt` changes the interactive prompt | sh(I), `ZOPT` |
| Filter scripts | `<--` redirects from the stdin that existed when the shell started, so a script can be a filter | sh(I) |
| Search path | `$p`, default `:/bin:/usr/bin` (current directory first); for the super-user `/bin:/etc:/`; `.path` file in the login directory sets it and optionally names the shell | sh(I) |
| Restricted shell | `rsh`: no `chdir`, no change of `$p`, no `/` in command names, no `next`, no `>` or `>>` | rsh(I) |
| Quoting | `"..."` substitutes `$` references (the substituted text is marked quoted) and treats `\` specially only before `"` and `$`; `'...'` is literal | sh(I), `word` and `getc` with `DOLREPQ` |
| Argument vectors | one glob error message only if every pattern fails; limit 5120 characters of arguments | sh(I), glob(VIII) |

- The internal-command table in the PWB source has 24 names: `chdir shift login newgrp wait : onintr = next if else endif goto test switch break endsw exit while end continue breaksw opt cd` (PWB s2/sh.c, `comint[]`).
- The manual says control structures "happen currently to be built into the Shell, although no guarantee is given that this will remain so", and Mashey's 1976 text, written when `if` and `goto` were still separate programs, shows the intermediate step.
- `= a "$1" default` selects `default` if the first argument is null or omitted, while `= a` reads one line and sets `$r` to 1 if a read encounters EOF (PWB sh(I), `ZEQUALS`, `rdval`).
  `getc` emits `$*` by walking the arguments and inserting spaces, and substitution runs only one level deep, so a dollar reference in an argument value is not expanded again (PWB sh(I), `getc`).
- `.path` supplies `$p` on its first line and can supply the procedure interpreter `$z` on its second line.
  A change to `$p` affects subsequent lookups in that shell, while a newly invoked shell can read `.path` again (PWB sh(I), `pexinit`, `texec`).
- The 1977 manual's `shift` takes an optional number: "shift alone and shift 1 are identical in effect", while a larger digit makes `shift` "leave shell arguments numbered lower than `$digit` alone on shifts" and discards the nth argument (PWB shift(I); Mashey 1976, 4.2; the loop `for(; i < dolc; i++) dolv[i] = dolv[i+1]` in `ZSHIFT`).
  Mashey's idiom `shift 2` keeps `$1`, the command, and drops `$2`, the file it was just applied to.
  POSIX `shift 2` discards the first two (lab test 20).
- The PWB `&&` and `||` are parsed right-recursively with `||` split first (`syn1a`) and `&&` second (`syn1b`), so `a || b && c` is `a || (b && c)`.
  POSIX gives them equal precedence and left associativity, and its own example `true || echo foo && echo bar` writes only `bar` (POSIX.1-2024 XCU 2.9.3; lab test 19).

### How the PWB shell kept the contract once it buffered input

- The PWB shell reads 512 bytes at a time from a script named on its command line (`BSIZFIL`), 64 bytes at a time from other standard input (`BSIZ`), and one byte at a time when `seek(0, 0, 1)` fails with `ESPIPE` or with `-c` and `-t` (PWB s2/sh.c, `main`, `readc`).
- Buffering breaks the V6 rule that the file offset equals the bytes consumed, so the shell tracks its own position (`BNOW`) and reconciles the real offset with `bsynch`.
  Before it forks a program it does `lseek(0, BNOW, 0)` so the child starts reading exactly after the command line (state 0 to 1); after the child it only records state 2, and the return to state 0, which calls `tell(0)` and `bseek`s its buffer to wherever the child left the offset, happens both at the next internal command (`if`, `goto`, `shift`, and the rest) and at the end of every command line, where `main1` calls `bsynch(0)` ("adjust internal to real") after `execute` (PWB s2/sh.c, `main1`, `bsynch`, `bseek`, with the state comments "pre-exec: 0->1; post-exec: 1->2; int cmd: 2->0").
  `bseek` keeps buffered bytes when the new offset falls inside the buffer and refills from the new offset otherwise.
  A second external command on the same line (`a; b`) gets the offset left by the preceding command because a state 2 to state 1 request makes no seek.
- That is the behavior the POSIX STDIN paragraph now mandates: the shell "shall ensure that the standard input file pointer points directly after the command it has read when the command begins execution", and "shall not read ahead in such a manner that any characters intended to be read by the invoked command are consumed by the shell ... or that characters that are not read by the invoked command are not seen by the shell" (POSIX.1-2024 XCU sh, STDIN).
- `if`, `else`, `goto`, `switch`, `breaksw`, `while`, `end` now run in the shell, which implements each by `search()`: it scans forward (or after `bseek(0)`, from the start) word by word with `getword`, counting nested `if` and `endif`, `switch` and `endsw`, `while` and `end`, until the target is found.
- The loop stack is `wstk[WDEEP]` with `sloc` and `eloc` byte offsets.
  `end` saves the end offset and seeks back to the condition line, `continue` seeks back directly, and `break` scans to the matching end on its first pass or uses the saved end offset once known (`ZEND`, `ZCONTINUE`, `toend`).
  `onintr` clears the stack and runs the same `goto` search.
- `pump` borrows the script's input in a separate process, copying through a delimiter line (`!` by default), with optional substitution and leading-tab removal (PWB pump(I), `dopump`).
  If the downstream reader closes an in-script pipeline early, `pump` catches `SIGPIPE`, stops writing, and keeps reading to the delimiter so the shell resumes at the next command.
  A Bourne-style here-document lets the parser consume the inline data before running the command, so the downstream application's reads have no effect on where parsing resumes (POSIX XCU 2.7.4).
- `next file` replaces fd 0, clears buffered input and loop state, and continues with the new file.
  Plain `next` restores the original fd 0 saved as `oldfil0`, which is typically the terminal at login, and `<--` lets a named procedure redirect a child from that saved input (PWB next(I), sh(I), `main`, `ZNEXT`, `execute`).
- `exit [n]` still does `seek(0, 0, 2)` (`bflush`) and sets `$r`; the manual's exit(I) says it "performs a seek to the end of its standard input file".
- A pipe or terminal as script input makes `bseek` return immediately (`promp || bnread == 1 || redirf`), so backward control flow still needs a seekable file.
- `pwait` extracts the child's exit byte with `(s >> 8) & 0377` and uses the status of the requested pid (the last stage for a pipeline) for `$r`.
  `&&` and `||` both branch on that value (`atoi(seta[R])` in `execute`), while the wait loop accounts for the other pipeline processes too.

### Evidence for why it was built this way

Mashey's survey covered "1,725 procedures" collected in March 1976 over "a user population of more than 500 people".

| Control-flow category | Procedures | Share |
|---|---|---|
| single line | 369 | 21 percent |
| straight-line | 935 | 54 percent |
| argument loop only | 83 | 5 percent |
| branching, no loops | 201 | 12 percent |
| more complex | 137 | 8 percent |

- Three quarters of procedures had no control logic at all (Mashey 1976, 5.2), which I read as the argument for keeping the shell small and putting the rest in separate programs.
- Mashey reads 30 percent of procedures as mixing shell and non-shell commands in one file (the inline-data pattern) and reports that "approximately 80%" of the 25,000 to 40,000 commands per day on a larger PWB machine ran inside shell procedures (Mashey 1976, 5.2 and 5.4).
- The same paper notes that no serious use of expr multiplication or division appeared, and concludes that "string manipulation is a necessity" and arithmetic "a helpful facility".

### Where each idea went

| Thompson or PWB | Later or POSIX form | Source for the later form |
|---|---|---|
| `$1` to `$9`, `$*`, `$$` | positional parameters, `$*`, `$$` | POSIX.1-2024 XCU 2.5.2 |
| `$n`, `$r` | `$#`, `$?` | V7 sh(1) parameter list; POSIX 2.5.2 |
| `= a value`, `= a` | `a=value`, `read a` | V7 sh(1) |
| `if expr then ... endif` | `if list; then ...; fi` with `test` | POSIX 2.9.4.4 |
| `switch`, `breaksw`, `endsw` | `case ... esac` | V7 sh(1), POSIX 2.9.4.3 |
| `while expr ... end` | `while list; do ...; done` | POSIX 2.9.4.5 |
| `onintr label` | `trap` | V7 sh(1) name list |
| `goto`, `next` | no equivalent: no special built-in transfers control by label or replaces the input file | POSIX.1-2024 XCU 2.15 (list of special built-ins) |
| `pump` | here-document `<<` | POSIX 2.7.4 |
| `:` label | `:` null utility, which still expands its arguments | POSIX.1-2024 XCU 2.15, colon |
| `/etc/glob` | pathname expansion inside the shell | POSIX 2.6.6 |
| `$p`, `.path` | `PATH` in the environment | POSIX 2.9.1.4 |

## Numbers and limits

| Quantity | Value | Source and date |
|---|---|---|
| V6 `s2/sh.c` length | 898 lines, 11594 bytes | counted on `v6src.tar.gz`, fetched 2026-11-28 |
| V6 command line | 1000 characters, 50 argument slots (checked at 45), tree of 100 words | V6 `s2/sh.c` `LINSIZ`, `ARGSIZ`, `TRESIZ`, `eargp = args+ARGSIZ-5` |
| V6 positional arguments | `$0` to `$9` (10) | V6 `getc`, manual synopsis `[ name [ arg1 ... [ arg9 ] ] ]` |
| V6 glob string area | 522 bytes, 200 pointers | V6 `s1/glob.c` `STRSIZ`, `ava[200]` |
| V6 glob in the lab | 40 names of 9 bytes (400 bytes) pass; 60 (600 bytes) give `Arg list too long` | lab test 17, run once on bash 5.3.15 |
| V6 file name length | 14 bytes (16-byte directory entry, 2 for the i-number) | V6 `s1/glob.c` `entry` |
| V6 descriptors kept | 0 and 1 from the parent, fd 2 a copy of stdout, 3 to 14 closed | V6 `main` loop `for(f=2; f<15; f++)` |
| V6 builtins | 6: `chdir shift login newgrp wait :` | V6 `execute` |
| V6 control programs | 3 separate programs: `exit` (5 lines), `goto` (67 lines), `if` (146 lines) | `wc -l` on the fetched sources |
| PWB `s2/sh.c` | 2532 lines, SCCS 2.44 of 5/26/77 | file header, fetched 2026-11-28 |
| PWB command line | 1000 characters, 50 arguments, about 20 operators | PWB sh(I) BUGS |
| PWB glob area | 5300 bytes and 500 pointers in `s8/glob.c`; the manual says 5120 characters | PWB `s8/glob.c` `STRSIZ`, glob(VIII); the two disagree |
| PWB `while` depth | 3 | PWB `WDEEP`, while(I) |
| PWB `pump` delimiter | at most 95 bytes | PWB pump(I), BUGS; `dopump` starts line storage at byte 96 |
| PWB input buffer | 512 bytes for a named script, 64 for other stdin, 1 for a pipe, `-c`, or `-t` | PWB `BSIZFIL`, `BSIZ`, `bnread` |
| PWB variables | 26 (`$a` to `$z`), 10 positional | PWB sh(I) |
| PWB internal commands | 24 names | PWB `comint[]` |
| Survey size | 1,725 procedures, 500+ users, March 1976 | Mashey 1976, 5.1 and 5.2 |
| Survey: no control logic | 75 percent (21 + 54) | Mashey 1976, Table 1 |
| Survey: via shell procedures | about 80 percent of 25,000 to 40,000 commands per day per large machine | Mashey 1976, 5.4 |
| Shell size in Mashey's paper | "about 20 pages of C code" | Mashey 1976, section 3 |
| Lab tests | 25 cases; the worked example was captured from `demo.sh` | bash 5.3.15, macOS arm64, 2026-11-29 (as of 2026-11) |

## Portability

NetBSD pkgsrc lists `shells/etsh` at version 5.4.0 (as of 2026-11).
It packages `etsh`, an enhanced V6 Thompson shell port, alongside `tsh` and `glob`, ports of the original shell and its glob utility. [NetBSD pkgsrc package entry](https://cdn.netbsd.org/pub/pkgsrc/current/pkgsrc/shells/etsh/index.html)
L denotes observations from the earlier Bash 5.3.15 lab run, M denotes observations from the macOS and Debian 13 or Alpine 3.22 probes on 2026-11-28 and 2026-11-29, and S denotes POSIX.1-2024.
The numbered tests encode these expectations for subsequent runs.

| Shell | Child `lseek` on a seekable stdin script moves the next read (tests 1, 2, 4) | Command reading stdin gets the rest of the script (test 5) | Pattern with no match (test 15) | `true \|\| false && echo X` prints `X` (test 19) | Executable file without `#!` runs (test 22) |
|---|---|---|---|---|---|
| POSIX sh | not required; only the offset at exec is (S, XCU sh STDIN) | required (S, XCU sh STDIN) | left unchanged (S, 2.14.3) | yes (S, 2.9.3) | yes (S, 2.9.1.6) |
| macOS bash 3.2.57 (`/bin/bash`) | yes (M) | yes (M) | unchanged (M) | yes (M) | yes (M) |
| bash 5.3.15 | yes (L) | yes (L) | unchanged (L) | yes (L) | yes (L) |
| zsh 5.9.2 native | yes (M) | yes (M) | error "no matches found", the whole command line aborted (M) | yes (M) | yes (M) |
| zsh 5.9.2 `--emulate sh` | yes (M) | yes (M) | unchanged (M) | yes (M) | yes (M) |
| dash 0.5.13.5 (Homebrew) | yes (M) | yes (M) | unchanged (M) | yes (M) | yes (M) |
| dash 0.5.12 (Debian `sh`) | no: it reads ahead, so after `seekctl exit` it still runs `echo two`, and `loopdump` prints `goto did not move the offset` (M) | no: `cat` gets nothing and the shell runs the following lines itself (M) | unchanged (M) | yes (M) | yes (M) |
| ksh93u+ 2012-08-01 (macOS `/bin/ksh`) | yes (M) | yes (M) | unchanged (M) | yes (M) | yes (M) |
| ksh93u+m 1.0.10 (Debian) | yes (M) | yes (M) | unchanged (M) | yes (M) | unreliable: 1.0.10 corrupts its heap on this path, and the symptom depends on how many variables the shell holds: an abort with `realloc(): invalid pointer` before the script runs (status 262, both under `-c` and in a script file), a `Memory fault` after it ran (status 267, under `env -i`), or a clean run with a large environment such as the one bats passes (M, re-measured 2026-12) |
| mksh R59 (Debian 59c, Alpine 2020/10/31) | yes (M) | yes (M) | unchanged (M) | yes (M) | yes (M) |
| yash (Alpine) | yes (M) | yes (M) | unchanged (M) | yes (M) | yes (M) |
| posh 0.14.1 (Debian, invoked as `posh < script`) | yes (M) | yes (M) | unchanged (M) | yes (M) | yes (M) |
| BusyBox ash 1.37.0 (Alpine `sh`, Debian `busybox sh`) | no: it runs the buffered line after a seek (M) | no, as dash 0.5.12 (M) | unchanged (M) | yes (M) | yes (M) |

- The seek column measures an extension to the POSIX input contract: whether the shell's next read honors an explicit child seek.
- The `cat` column measures a POSIX requirement for commands that use stdin.
  BusyBox ash 1.37.0 fills a block in `preadfd`, and `preadbuffer` continues consuming its own cached bytes, which explains why the measured `cat` received EOF while the shell still had commands to run.
  Debian bug #862907 tracks the same failure in dash: the [upstream seekable-stdin change](https://kernel.googlesource.com/pub/scm/utils/dash/dash/+/b1864ee9f2418f84d918ef101dab972ecf4f852f) flushes the parse buffer before external execution and seeks back over the unread bytes.
- Tests 1, 2, 4, and 5 assert the read-ahead behavior for packaged dash 0.5.12 and BusyBox ash, and the seek-following behavior for the other tested variants.
  Alpine 3.22 also packages dash 0.5.12, so the lab selects the same expectation there by package version. [Alpine package record](https://pkgs.alpinelinux.org/package/v3.22/main/aarch64/dash)
  The stdin fixtures use bare shell invocations and put any positional argument setup on the script's first line, so they exercise the same fd 0 mechanism in posh.
- Differences that matter to a port of V6 or PWB scripts are the glob rules (tests 8 to 16), the `&&` and `||` precedence, the `shift n` meaning, and `$n` substitution: none of the shells run here pastes a `$1` into the command line as text (bash 5.3.15 in lab test 21; bash 3.2, dash, `zsh --emulate sh`, and ksh93u+ in the probe).
- Test 5 invokes `/bin/cat` directly because Alpine's mksh can resolve `cat` to a builtin, while the observation here concerns the descriptor inherited by an external process.

## Worked example

The lab is [lab](../labs/24-thompson-and-pwb-shells/).
`seekctl.c` is a port of the V6 `exit.c` and `goto.c`; `v6glob.c` is a port of V6 `glob.c`; `loopdump.sh` is Mashey's argument loop from section 4.2 of his paper, translated to POSIX syntax so a modern shell can run it.

The script, verbatim from the lab:

```sh
#!/bin/sh
# loopdump: Mashey's argument loop (Using a Command Language as a High-Level Programming Language, 1976, 4.2),
# written for a POSIX shell.
# It must be read on standard input, `sh -s a b c < loopdump.sh` with SEEKCTL set, because `goto` and `exit`
# work only by moving the shared offset of the script file on fd 0 (the Sixth Edition design).
: loop
if [ "$#" -eq 0 ]; then "$SEEKCTL" exit; fi
printf '%s\n' "$*"
shift
"$SEEKCTL" goto loop
echo "goto did not move the offset"
exit 3
```

Feed the script on standard input, because the "goto" calls `lseek` on fd 0.
Use a shell with the seek-following behavior in the table, such as Bash 5.3.15.

```sh
SEEKCTL=./seekctl bash -s a b c < loopdump.sh
```

The `do_goto` function below is from `seekctl.c`.
Its `slurp` helper uses `pread` so scanning preserves the original position until a matching label is found.

```c
static int do_goto(const char *label)
{
  size_t len = 0, want = strlen(label);
  char *buf = slurp(&len);
  const char *p;
  if (buf == NULL) {
    return fail("goto");
  }
  for (p = buf; *p != '\0';) {
    const char *eol = strchr(p, '\n');
    const char *line_end = eol != NULL ? eol : p + strlen(p);
    if (*p == ':') {
      const char *q = p + 1;
      const char *word_end;
      while (q < line_end && *q == ' ') {
        q++;
      }
      word_end = q;
      while (word_end < line_end && *word_end != ' ') {
        word_end++;
      }
      if ((size_t)(word_end - q) == want && strncmp(q, label, want) == 0) {
        off_t target = (off_t)((eol != NULL ? eol + 1 : line_end) - buf);
        free(buf);
        if (lseek(0, target, SEEK_SET) < 0) {
          return fail("goto");
        }
        return 0;
      }
    }
    if (eol == NULL) {
      break;
    }
    p = eol + 1;
  }
  free(buf);
  fputs("seekctl: goto: label not found\n", stderr);
  return 1;
}
```

The demonstration script `demo.sh` also compares the V6 glob port to the shell on two patterns.
Test 25 asserts the following output, captured by running `demo.sh` on Bash 5.3.15 on 2026-11-29.

```text
== loopdump a b c, with the script on standard input
a b c
b c
c
== [!a] over the files !, a, b
v6glob: 2 args: <!> <a>
shell:  2 args: <!> <b>
== d*/f over d1/f and d2/f
v6glob: No match
shell:  2 args: <d1/f> <d2/f>
```

What the output proves:

- The lines `a b c`, `b c`, and `c` reproduce Mashey's `loopdump` result.
  Test 2 checks the backward jump and the final seek to EOF, and test 1 uses a no-seek control to isolate the effect of the seek.
- Test 4 checks that `seekctl tell` observes the offset immediately after its command line in a seek-following shell and the end of this short fixture in a read-ahead shell.
  Seeing the command boundary proves the offset was correct when the child started, even if the shell had buffered more data and then repositioned fd 0.
- Test 5 checks that `/bin/cat` consumes the remaining lines as data in a conforming shell, which is the single-reader use of the shared offset that made inline data work.
- The final `exit 3` is a guard for shells that read ahead: it stops the demo once it runs the buffered line after `goto` instead of silently reading from the rewound fd 0 again.
- The `[!a]` pair shows the V6 glob treating `!` as a class member (it returns `!` and `a`) while the shell negates.
- The `d*/f` pair shows the single-level directory rule (V6 prints `No match` and would not even run the command).

## Pitfalls

> [!warning] Running a goto script as a file instead of on standard input
> Trigger: `sh loop.sh` or `./loop.sh` where the script calls a seek-based `goto`, so fd 0 is the terminal or some unrelated file and the script is on a higher descriptor.
> Symptom: the label scan reads whichever file is on fd 0, or fails with `Illegal seek`, so `goto` either does nothing or repositions an input file the script never meant to touch.
> Fix: do not use this design; if you must run a V6 procedure, feed it as `sh < script`, because V6's own `sh name` did `close(0); open(name, 0)` to make the script the stdin (V6 s2/sh.c, `main`), whereas a modern `sh name` leaves fd 0 as the caller's stdin.

> [!warning] An unquoted `$1` is source text
> Trigger: porting a V6 or PWB procedure that does `echo $1` or `rm $1` where an argument holds `;`, `|`, `<`, or a blank.
> Symptom: in V6 the characters come back from `getc` without the quote bit and are lexed as syntax, so `a; echo injected` runs two commands; a V6 `"$1"` does not help, because quotes suppress substitution altogether.
> Fix: in a modern shell quote every expansion; the closest modern construct to the V6 behavior is `eval "echo $1"`, which the lab shows executing `echo injected` (test 21), so never use it on untrusted values (see [[The-eval-Builtin]]).

> [!warning] Mixing up `&&` and `||` precedence
> Trigger: a PWB command such as `a || b && c` written for the 1977 manual's rule that `&&` binds tighter.
> Symptom: PWB reads it as `a || (b && c)`, POSIX as `(a || b) && c`, so after a successful `a` the PWB shell skips `c` and a POSIX shell runs it.
> Fix: write the grouping out with braces: `a || { b && c; }`, which the lab uses to show the PWB meaning (test 19), and see [[Pipelines-and-And-Or-Lists]].

> [!warning] `shift 2` does not mean the same thing
> Trigger: Mashey's idiom `shift 2` in a loop whose first argument is a command to apply to each remaining argument.
> Symptom: PWB discards only `$2` and keeps `$1`; POSIX discards `$1` and `$2`, so the loop runs the wrong command on the wrong argument (the lab shows `shift 2` on `a b c` leaving only `c`, test 20).
> Fix: rewrite the loop with `cmd=$1; shift; for f do "$cmd" "$f"; done`.

> [!warning] A command that reads stdin eats the script
> Trigger: a script run as `sh < script` (or a `while read` loop fed from a file) that calls a program which reads standard input.
> Symptom: the program takes the rest of the script, which the lab shows with `/bin/cat` (test 5), so the following lines never run as commands.
> With the measured dash 0.5.12 and BusyBox ash 1.37.0, read-ahead instead leaves `cat` at EOF and the shell runs the already-buffered lines.
> In a `while read line` loop the same shared input makes a command inside the loop swallow the remaining data lines.
> Fix: give the inner command its own input (`</dev/null`, or a here-document); the sharing itself is by design (POSIX.1-2024 XCU sh, STDIN).

> [!warning] A label inside inline data
> Trigger: a data line that starts with `:` (an `ed` command line is the likely case) in a script that also uses `goto` or `switch`.
> Symptom: the label scan matches the data line and transfers control into the middle of the data; the PWB manual's BUGS entry says including these commands in a part of the file intended for another command "may cause strange results".
> Fix: keep labels and data in separate files; modern shells separate them with here-documents, which the shell parses, not the child.

> [!warning] Relying on the V6 No match rule
> Trigger: running a V6 procedure that relies on `No match` aborting the line, or a modern script written for the V6 behavior.
> Symptom: in V6 a command with a pattern that matches nothing is not run, and if another pattern matched, the dead pattern vanishes from the argument list (tests 15 and 16); a POSIX shell passes the pattern text, so `rm *.bak` becomes `rm '*.bak'` and fails with "No such file", and zsh aborts the line with `no matches found`.
> Fix: test for the existence of matches explicitly (`set -- *.bak; [ -e "$1" ]`), and see [[Pathname-Expansion]].

> [!warning] Console lockout by background processes
> Trigger: a beginner starts many `&` processes, each running a shell procedure that spawns more.
> Symptom: Mashey reports that on PWB systems "lockout of other users in this way occurs several times per year" (Mashey 1976, section 3.3, footnote 3).
> Each shell procedure is a separate shell that may spawn hundreds of processes.
> Fix: bound the number of concurrent background jobs in the script itself.

## Security and robustness

- Substitution as text: the V6 `$n` mechanism is macro expansion before parsing, with no quote bit on the substituted bytes, so every unquoted argument is an injection point; PWB's `"..."` substitution fixes this only inside double quotes (`DOLREPQ` sets the quote bit; PWB s2/sh.c, `getc`).
- The PWB manual states the rule precisely: "Outside quotes, substituted characters possess the same special meanings they have as if typed directly", and "All substitution on a command line occurs before the line is interpreted".
- Search path: V6's default search starts in the current directory (`texec(t[DCOM], t)` first), which is the classic `.` in `PATH` problem; the PWB manual gives `:/bin:/usr/bin` (null entry first) to ordinary users and `/bin:/etc:/` to the super-user, which leaves the current directory out for the one account where it matters most (PWB sh(I), `$p`).
- PWB `rsh` forbids `chdir`, changes to `$p`, `/` in command names, `next`, `>` and `>>` (PWB rsh(I)).
  The same manual specifies that permitted procedures run via ordinary `sh`, so the restrictions govern how the user starts a command and the selected commands retain their normal privileges.
- Predictable temporary files: the documented idiom is `$$`, "generating unique names for temporary files" (Mashey 1976, 4.3), which in a world-writable directory is guessable; use `mktemp`.
- Fixed buffers: 1000-character lines and 50 arguments in V6 and PWB, and glob's 522-byte or 5300-byte areas, are limits the shell reports (`Too many args`, `Arg list too long`) but that scripts cannot raise; the V6 glob check allows one byte past the array end (`s2 > &ab[STRSIZ]`).
- V6 `err` aborts a nonprompting shell and can end a command file through the child's inherited fd 0.
  POSIX distinguishes ordinary nonzero command status from errors such as a syntax error, and `set -e` applies only in specified contexts (see [[errexit-Semantics-and-Exceptions]]).
- `onintr`: the PWB mechanism for cleanup after an interrupt (Mashey's example removes `temp$$a` at `: cleanup`) is the ancestor of `trap ... INT` and `trap ... EXIT` (see [[Traps-and-EXIT]]).
- The shell records command timing through `enacct`, using `/usr/adm/sha` in V6 and `/etc/sha` in PWB.
  PWB `initacct` uses the log file's mode bits to control accounting for procedures and internal commands, and `enacct` skips uid 0.

## The principal's view

- Decision: do not build a command language whose control flow is a side effect of file offsets; the design was a good trade in 1975 (Mashey: the separation "allows the shell to remain a small program, efficient for on-line use") and a poor one by 1976, when the same paper lists "Creation of a 'high-speed' shell that includes the bulk of the control structure code" as work under way.
- Trade-off: the V6 split bought a tiny shell and independently replaceable control commands, and it cost a fork and exec per control statement, O(n x s) rescans for loops, no pipes or terminals as script sources, and a security model where text and syntax are not separated.
- What to keep: Mashey's list of qualities of a command language, which still describes a good shell: programs and procedures interchangeable (the `ENOEXEC` rule), cheap to create and maintain, "separation from operating system" so a command language is an ordinary program, and features added only "when they are shown necessary by actual user experience".
- What to avoid: parse-and-substitute-as-text; control flow that depends on how a script is launched; errors that silently stop or silently continue depending on the interpreter.
- When to use something else: for any logic beyond about 100 lines (my rule of thumb) or any untrusted input, write a program in a language with data types; the survey figure that 75 percent of procedures had no control logic is the argument for the shell as glue, and the 25 percent with branching or loops is where the maintenance cost went.
- When this knowledge pays: reading V7-era and earlier scripts, understanding why `:` is a command, why `while read` loops eat input, why a here-document is a separate construct, why `shift n` and `&&` precedence differ between historical documents and POSIX, and what the POSIX STDIN paragraph is protecting.

## Interview questions

> [!question] L5: Why were `exit` and `goto` separate programs in the V6 shell, and how could a child process change what the shell read next?
>
> > [!success]- Answer
> > The V6 shell had six builtins and nothing else, so control flow went into a.out files run as children.
> > The shell reads the script from fd 0, a child inherits fd 0, and parent and child share one open file description with one offset.
> > `exit` is `seek(0, 0, 2)`, so the shell's next read returns end of file, and `goto` seeks to the line after a `: label` line.
> >
> > Follow-up: What would break if the offset lived in the process instead of the open file description?

> [!question] L5: Predict the output of `sh < t.in` where `t.in` holds the four lines `echo one`, `/bin/cat`, `echo two`, `echo three`.
>
> > [!success]- Answer
> > It prints `one`, then the literal lines `echo two` and `echo three`.
> > The shell leaves the offset right after the `cat` line when it starts `cat`, `cat` reads the remaining two lines as data, and the shell then finds end of file.
> > POSIX requires this: the shell must not read ahead past a command that reads standard input (POSIX.1-2024 XCU sh, STDIN).
> > Debian dash 0.5.12 and BusyBox ash 1.37.0 read the file ahead, so `cat` gets nothing and the shell prints `one`, `two`, and `three` by running the buffered commands (test 5).
> >
> > Follow-up: What changes if the same text is fed through a pipe, and why does the shell read a pipe one byte at a time?

> [!question] L5: What is the V6 meaning of `echo "$1"` where `$1` is `a b`, and what does a POSIX shell print?
>
> > [!success]- Answer
> > In V6 the quoted branch of `word` calls `readc` and never substitutes, so it prints the two characters `$1`.
> > PWB added substitution inside double quotes, and POSIX prints `a b` as one word.
> >
> > Follow-up: Why does that make `"$1"` safe in PWB but `$1` not?

> [!question] L6: Debug this: a V6-style script with `: loop`, a `goto loop`, and `exit` uses `seekctl`; run as `sh script.sh` it neither loops nor exits, and on one machine it rewrote its own input file.
>
> > [!success]- Answer
> > A modern `sh script.sh` leaves fd 0 as the caller's stdin and reads the script some other way, so `seekctl` acts on fd 0, which is the terminal or whatever the caller redirected.
> > With a terminal the seek fails and the script falls through; with `< data` the label scan runs over `data` and seeks that file.
> > Fix it by feeding the script as `sh < script.sh` or, better, by replacing the seek pair with `while` and `break`.
> >
> > Follow-up: How does the V6 `goto` refuse to run when stdin is a terminal?

> [!question] L6: `true || false && echo X`: what does it print in POSIX, what did the PWB shell do, and why does it matter?
>
> > [!success]- Answer
> > POSIX gives `&&` and `||` equal precedence with left associativity, so it prints `X` (POSIX.1-2024 XCU 2.9.3).
> > The PWB shell parsed `||` first, so the line is `true || (false && echo X)` and prints nothing.
> > Scripts that depend on the rule silently change meaning when ported; write braces.
> >
> > Follow-up: Why does `false && echo foo || echo bar` print `bar` under both precedence rules?

> [!question] L6: Why does `d*/f` match nothing in V6 but two files in a POSIX shell, and what else differs in `[!a]`, `[a-]`, and an unmatched `*.bak`?
>
> > [!success]- Answer
> > V6 glob finds the slash before the first metacharacter, uses the text before it as the only directory, and matches the whole remaining pattern against names that contain no slash.
> > POSIX expands each component separately (2.14.3).
> > `[!a]` has no negation in V6, `[a-]` swallows the bracket and never matches, and an unmatched pattern stops the command with `No match`, where POSIX leaves it unchanged and native zsh aborts the line.
> >
> > Follow-up: Why does the lab set `LC_ALL=C` before comparing the sort order of the port and the shell?

> [!question] L6: Why is a `while read` loop whose body runs a command that reads stdin (for example `cat`) a bug, and what does it have to do with the Thompson shell?
>
> > [!success]- Answer
> > The loop's input and the inner command share one open file description, so the command reads the lines the loop meant to read.
> > It is the same mechanism the V6 shell used on purpose for `goto`, `exit`, and inline data for `ed`.
> > Give the inner command `</dev/null` or a different descriptor.
> >
> > Follow-up: Why does the PWB shell read a pipe one byte at a time but a file in blocks?

> [!question] L7+: The PWB shell buffers 512 bytes of the script, so what invariant must it restore before `fork` and `exec`, and where does POSIX state it?
>
> > [!success]- Answer
> > The kernel offset must equal the shell's logical position, directly after the command line, so the child's reads start at the right byte.
> > After the child exits the shell must learn the child's new offset, and a seek by the child must be visible to the next read.
> > PWB does `lseek(0, BNOW, 0)` before execution when unread bytes remain buffered and uses `tell(0)` before the next internal command or at the end of the command line, whichever comes first (`bsynch`, `main1`).
> > POSIX states the pre-execution requirement in the STDIN section of `sh`.
> > POSIX requires the shell to preserve input the command leaves unread, but it does not specify jumps in the script through an explicit seek by a child.
> > That is why a portable script cannot use a child's `lseek` as `goto`.
> >
> > Follow-up: What does the V6 shell's one-byte `read` buy that PWB's buffering had to rebuild by hand?

> [!question] L7+: Design review: why was moving `if`, `goto`, and `while` into the shell the right call, and what did it cost?
>
> > [!success]- Answer
> > It removed a fork and exec per control statement and a full rescan for every `goto`, and it let the shell give a diagnostic for a missing `endif` (`if: missing endif`).
> > It cost the property Mashey wanted to protect, that the shell stays small, and it required the shell to track its own input position, so buffering had to be reconciled with the shared offset.
> > It also made `if`, `else`, `endif`, `test`, `while`, and `end` commands that had to start their own line: the first four "must not be hidden behind semicolons on a command line" (PWB if(I), BUGS), and "Neither while nor end may be hidden behind semicolons" (PWB while(I), BUGS).
> > The Bourne shell's answer was a real grammar with `fi`, `done`, and `esac` (V7 sh(1)), which the next note covers.
> >
> > Follow-up: What parse-time errors does that grammar give you that the seek-based design cannot?

> [!question] L7+: If a colleague proposes keeping an old PWB `rsh`-style restriction as a sandbox, what do you say?
>
> > [!success]- Answer
> > The restricted shell controls how the user starts commands, and PWB rsh(I) explicitly says allowed shell procedures run via ordinary `sh`.
> > The command list and the permissions of those programs therefore determine which actions users can take.
> > Use kernel-enforced isolation (a separate user, a container, a seccomp or sandbox profile) and treat the shell restriction as defense in depth, if at all.
> >
> > Follow-up: What would you need to audit in `$p` for the restriction to mean anything?

## Related

Prerequisites: [[File-Descriptors-and-Open-File-Descriptions]], [[Pipes-and-FIFOs]]

Next: [[Bourne-Shell]]

See also: [[Unix-Time-Sharing-System-Paper]], [[McIlroy-and-Pipes]], [[C-Shell-and-Its-Critique]], [[Modern-Shell-Language-Design]], [[Pathname-Expansion]], [[Here-Documents]], [[Pipelines-and-And-Or-Lists]], [[Special-Parameters]], [[The-test-Builtin]], [[Traps-and-EXIT]], [[Command-Search-and-PATH]], [[The-eval-Builtin]], [[Quoting-Backslash-Single-and-Double]], [[Exit-Status-and-Wait-Status]]

## Further reading

- [Unix Sixth Edition sh(I)](https://man.cat-v.org/unix-6th/1/sh): the Thompson shell as documented, with the 1000-character and redirection rules and the statement that the shell reads files of commands.
- [Unix Sixth Edition source, `v6src.tar.gz`](https://www.tuhs.org/Archive/Distributions/Research/Dennis_v6/v6src.tar.gz): `s2/sh.c`, `s1/glob.c`, `s1/goto.c`, `s1/if.c`, `s1/exit.c` are the primary evidence for every V6 claim above.
- [Unix Sixth Edition if(I)](https://man.cat-v.org/unix-6th/1/if) and [goto(I)](https://man.cat-v.org/unix-6th/1/goto): the documented behavior of the two control programs, including the rule that goto works only on a command file.
- [PWB/UNIX distribution (Spencer)](https://www.tuhs.org/Archive/Distributions/USDL/spencer_pwb.tar.gz): `usr/man/man1/sh.1` (5/31/77), `sys/source/s2/sh.c`, and the control-structure pages show the Mashey shell in full.
- [Mashey, "Using a Command Language as a High-Level Programming Language", ICSE 1976](https://grosskurth.ca/bib/1976/mashey-command.pdf): the design rationale and the 1,725-procedure survey.
- [Ritchie, "The Evolution of the Unix Time-sharing System", 1984](https://www.read.seas.harvard.edu/~kohler/class/aosref/ritchie84evolution.pdf): the shell as a user program, the shared I/O pointer, and the notation history of pipes.
- [Ritchie and Thompson, "The UNIX Time-Sharing System", CACM 1974](https://www.tuhs.org/Archive/Documentation/Papers/unix_cacm74.pdf), sections 6.4 and 6.5 on recursive invocation, descriptor inheritance, redirection, and EOF.
- [POSIX.1-2024 sh](https://pubs.opengroup.org/onlinepubs/9799919799/utilities/sh.html): the STDIN paragraph is the modern statement of the Thompson contract.
- [POSIX.1-2024 Shell Command Language](https://pubs.opengroup.org/onlinepubs/9799919799/utilities/V3_chap02.html): 2.9.3 for `&&` and `||`, 2.9.1.6 for the `ENOEXEC` rule, 2.14.3 for filename expansion.
- [Unix Seventh Edition sh(1)](https://man.cat-v.org/unix_7th/1/sh): the Bourne shell's `for`, `case`, `if`, `while`, `trap`, and `$?`, which replaced the V6 and PWB control commands.
