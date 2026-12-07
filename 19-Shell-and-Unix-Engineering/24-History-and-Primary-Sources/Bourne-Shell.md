---
type: paper
track: [sde, distinguished]
level:
status: solid
last_reviewed:
sources:
  - "https://archive.org/download/bstj57-6-1971/bstj57-6-1971.pdf"
  - "https://archive.org/download/bstj57-6-1971/bstj57-6-1971_djvu.txt"
  - "https://github.com/dspinellis/unix-history-repo/tree/Research-V7/usr/src/cmd/sh"
  - "https://github.com/dspinellis/unix-history-repo/blob/Research-V7/usr/man/man1/sh.1"
  - "https://pubs.opengroup.org/onlinepubs/9799919799/utilities/V3_chap02.html"
  - "https://pubs.opengroup.org/onlinepubs/9799919799/utilities/V3_chap01.html"
  - "https://pubs.opengroup.org/onlinepubs/9799919799/utilities/read.html"
  - "https://ftpmirror.gnu.org/bash/bash-5.3.tar.gz"
  - "https://git.kernel.org/pub/scm/utils/dash/dash.git/plain/src/exec.c"
  - "https://heirloom.sourceforge.net/sh.html"
  - "https://www.in-ulm.de/~mascheck/bourne/"
  - "https://man7.org/linux/man-pages/man2/execve.2.html"
---

# Bourne Shell

> [!summary] Claim
> The Seventh Edition Bourne shell (1979) made the command interpreter a small programming language whose control flow, here-documents, parameter substitution, traps and exit status live inside the shell, and almost every line of POSIX `sh` since is a refinement or a repair of a choice you can read in its roughly 3,300 lines of C.

Part of [History and Primary Sources](README.md) in [Shell and Unix Engineering](../README.md).

## TL;DR

- Mechanism: the shell parses a line into a tree on a private stack, expands each word in a fixed order (parameters, command substitution, blank splitting, file name generation), then `fork`s and `execve`s; substituted text is never rescanned (Bourne 1978, section VII).
- Rule: if a construct appears in the 1978 paper (`if`, `case`, `for`, `while`, `<<`, `trap`, `${v-w}`, `$?`, `"$@"`), the lab's 28-line transcript of such constructs is identical across every shell in the matrix except posh 0.14.1, which rejects the 1978 `trap 0` reset form (`trap: no signals specified`) despite POSIX.1-2024 XCU `trap`.
- Trap: V7 semantics that POSIX later reversed are easy to carry in from old scripts: `"$@"` with no arguments, pipeline status, `set -e` inside conditions, `cd` failure aborting the script, status 1 for "not found", and 7-bit text.
- Portability: what differs today is at the edges, not the language: the status of a signal death (137, 265 or 393 for `SIGKILL`), which interpreter runs a file with no `#!` line, and whether a background job reads `/dev/null` (zsh does not).
- When not to use it: anything needing arrays, arithmetic, local variables, structured data or string operations; the paper itself says the shell offers no string processing "other than concatenation and pattern matching".

## Mental model

```mermaid
flowchart LR
  A["input<br/>terminal, file, -c string"] --> B["word(), nextc(), readc()<br/>lexer: quote = bit 0200"]
  B --> C["cmd(), list(), term(), item()<br/>recursive descent parser"]
  C --> D["parse tree on the stak<br/>freed by tdystak() per command"]
  D --> E["execute()<br/>TCOM TFORK TFIL TIF TSW TFOR TWH"]
  E --> F["macro(), split(), expand()<br/>substitute, split on IFS, glob"]
  F --> G{"builtin?"}
  G -- "yes" --> H["run inside the shell process"]
  G -- "no" --> I["fork, initio(), execve over PATH"]
  I -- "ENOEXEC" --> J["longjmp(subshell)<br/>read the file as shell input"]
  J --> B
  I -- "child ends" --> K["await()<br/>status, or 0200 + signal, into $?"]
  K --> E
```

The shell reads characters through `readc()` and `nextc()`, `word()` groups them into words and marks quoted characters with the eighth bit, and a small recursive descent parser (`cmd`, `list`, `term`, `item`) builds a tree of fork, list, if, case, for and while nodes on a private stack that is thrown away after each command.
`execute()` walks the tree; for a simple command it expands the words with `macro()` and `split()`, checks the builtin table, and otherwise forks a child that applies redirections with `initio()` and calls `execve` for each `PATH` prefix in turn.
If the kernel answers `ENOEXEC` the shell does not fail: it loops back to the lexer and reads the file itself, which is how a text file with no `#!` line becomes a "shell procedure".
When the child ends, `await()` turns the wait status into the number that `$?` shows, adding `0200` to the signal number for a signal death, and control returns to `execute()` for the next node (all source references: V7 `usr/src/cmd/sh`, as fetched 2026-11).

## How it works

### Provenance and the paper

Bourne's paper, "The UNIX Shell", Bell System Technical Journal 57(6), July-August 1978, pp. 1971-1990 (manuscript received January 30, 1978), says the design "is based in part on the original UNIX shell and the PWB/UNIX shell" and that it differs from them "in that the control-flow notations are more powerful and are understood by the shell itself" (section I).
Those predecessors are the subject of [[Thompson-and-PWB-Shells]]: the Thompson shell had no real control structures, and the PWB shell called an external `goto`.
The shell the paper describes shipped in Seventh Edition Unix (1979) (Mascheck, Bourne shell history page).
The sources of Seventh Edition and 32V were later released by SCO/Caldera under a BSD-like license (same page), which is why the C below can be read today.
The version string compiled into V7 `msg.c` is `VERSION sys137 DATE 1978 Nov 6 14:29:22`; it is never printed (it disappears at SVR2, per Mascheck).

The paper states the design stance directly.
Commands are issued so often that "it is therefore important that the notation be free from superfluous characters", so there are no parentheses around arguments and no commas between them (section II).
The shell is "a macro processor" (section VII).
String work is delegated to other programs: "The shell itself does not provide any built-in string processing other than concatenation and pattern matching", which is why command substitution exists (section V).

### Source layout and dialect

V7 `sh` is 20 `.c` files, 10 `.h` files and a `makefile` in the copy fetched here; the 20 `.c` files total 3,300 lines (`wc -l`, measured here and re-measured by the verifier, 2026-11).
`mac.h` redefines C into an Algol-68 flavored dialect: `IF` is `if(`, `THEN` is `){`, `ELSE` is `} else {`, `FI` is `;}`, `WHILE`/`DO`/`OD`, `SWITCH`/`IN`/`ENDSW`, `REP`/`PER`, `LOOP`/`POOL`, and `ANDF`/`ORF` for `&&` and `||` (V7 `mac.h`).
`mode.h` adds typedefs such as `STRING`, `BOOL` and `UFD`, and the parse tree node structs (`comnod`, `forknod`, `ifnod`, `whnod`, `fornod`, `swnod`, `lstnod`).
Mascheck's page notes that SVR2 "de-algol68ized" the source.

Text is 7-bit.
`mac.h` defines `QUOTE` as `0200` and `STRIP` as `0177`, and `word()` ORs `QUOTE` into every character inside single quotes; `trim()` strips the bit after expansion and sets `nosubst` when it saw a quoted character (V7 `word.c`, `service.c`).
A byte with its own high bit set therefore collides with the quote marker; Mascheck lists "8-bit clean" as an SVR3 change.

### Memory: a stack and a heap that grow on a segmentation fault

The shell has no `malloc` dependency.
`stak.c` keeps the parse tree and word buffers on a "stak" (`stakbot`, `staktop`, `getstak`, `locstak`, `endstak`), and `blok.c` is a circular first-fit allocator over the same arena (`alloc`, `addblok`, `free`); the main loop calls `tdystak(0)` before each command so the whole tree vanishes together (V7 `main.c`, `stak.c`, `blok.c`).
The arena grows lazily: `fault()` in `fault.c` is the handler for signal 11 (`MEMF` in `defs.h`), and on that signal it calls `setbrk(brkincr)`, which calls `sbrk`, and returns so the faulting instruction retries.
`locstak()` also grows the arena by `brkincr` when fewer than `BRKINCR` bytes remain, where `BRKINCR` is `01000` (512 bytes) and `brkincr` starts there and rises by 256 on each refill until it reaches `BRKMAX` (`04000`, 2048); `stakchk()` gives `BRKINCR` bytes back with `setbrk(-BRKINCR)` when the region from `stakbas` to the break exceeds `2*BRKINCR` bytes (V7 `stak.c`, `brkincr.h`).
Mascheck's page reports the consequence: you cannot link the old shell against libc because its memory management "crashes malloc", and Geoff Collyer rewrote it for later systems.

### Lexing and the grammar

`word()` reads one token.
Reserved words are recognized only when the parser has set `reserv` (`term()`, `skipnl()` and the end of `item()` set it), which is the same rule as POSIX.1-2024 XCU 2.4: a reserved word is recognized as the first word of a command, after another reserved word other than `case`, `for` or `in`, and so on (V7 `cmd.c`, `word.c`).
The V7 table in `msg.c` has 15 reserved words: `in esac case for done if while do then else elif fi until { }`; POSIX.1-2024 adds `!` and permits the double-bracket test words, `function`, `namespace`, `select` and `time` as extensions (POSIX.1-2024 XCU 2.4).
`word()` also recognizes a single digit followed by `<` or `>` as a file descriptor prefix, so only descriptors 0 to 9 can be named, and `;;`, `&&`, `||`, `>>` and `<<` are formed by repeating the character (`SYMREP`, `dipchar`).

The grammar in Appendix A of the paper is the ancestor of POSIX 2.10: `item`, `simple-command`, `command`, `pipeline`, `andor`, `command-list`, `input-output`, `case-part`, `else-part`.
The recursive functions in `cmd.c` mirror it one for one: `cmd` (a list of `;` and `&`), `list` (`&&` and `||` at equal precedence), `term` (pipelines), `item` (one command).
`term()` accepts `^` as well as `|` as a pipe, inherited from the Thompson shell; Mascheck gives it as "a simple check" for a traditional Bourne shell (V7 `cmd.c`, `term`).

The paper explains why every compound command is closed by a distinct word:

> "Since this construction is bracketed by if and fi, it may be used unambiguously in any position that a simple command may be used.
> This is true of all the control-flow constructions in the shell.
> Furthermore, in the case of if there is no dangling else ambiguity." (Bourne 1978, section II)

The same passage names the cost of the Algol 60 style: it "requires look-ahead to see whether the else part is present", so an interactive shell "would be unable to determine that the if construct was ended until the next command was read".
That is the reason `fi`, `esac` (the paper's `case` spelled backwards) and `done` exist, and the reason a Bourne shell can run a typed `if` as soon as `fi` is entered.

The `case` command has no default arm; the paper says "There is no special notation for the default case, since it may be written as `*)`" and admits "no check is made to ensure that only one pattern matches" (section II).
In `xec.c`, `TSW` compares the word against each pattern with `gmatch()`, or by plain string equality after quote removal, and stops at the first match.

### Expansion

`macro()` and `getch()` in `macro.c` implement parameter substitution and command substitution in a single pass over the characters; `split()` in `service.c` then breaks the result on `IFS` and `expand()` generates file names.
The paper fixes the order: parameter substitution, command substitution, blank interpretation, file name generation (section VII), and POSIX.1-2024 keeps the same order with tilde expansion and arithmetic expansion added.
The shell "does not rescan substituted strings": if `X` is `$x`, `echo $X` prints `$x`, and the built-in `eval` exists for the cases that need a second pass (section VII).
For the vault's treatment of today's rules see [[Expansion-Order]] and [[Field-Splitting-and-IFS]].

Parameter forms in V7 are `${name-word}`, `${name=word}`, `${name?word}` and `${name+word}`, with no colon forms (V7 `ctype.h`: the characters accepted after the name are `T_DEF`, which are `}`, `=`, `-`, `?` and `+`; `sh.1`).
A variable set to the null string counts as set, so `${n-x}` with `n=` yields the null string; the colon forms that test "unset or null" arrived later (Mascheck lists "colon parameter substitution" under System III, 1981), and POSIX.1-2024 XCU 2.6.2 defines both.
When the value is not needed, `getch()` calls `skipto('}')` and the word is not expanded at all, which is why, in the manual's example of a default that runs `pwd` in backquotes, `pwd` runs only when `d` is unset.
The special parameters `$#`, `$?`, `$-`, `$$`, `$!`, `$*`, `$@` and `$0` to `$9` are handled by explicit branches in `getch()`.

`$*` and `$@` differ only in what separates the words.
`getch()` pushes the positional parameters one after another and inserts a separating space between them; for `$*` that space is ORed with the current `quote` bit, so inside double quotes it is protected and the result stays one word, while for `$@` it is left unquoted so the later split makes separate words (V7 `macro.c`: `pushstak(SP|(*id=='*' ? quote : 0))`).
The V7 manual states the result: `"$*"` is `"$1 $2 ..."` and `"$@"` is `"$1" "$2" ...` (V7 `sh.1`, "Quoting").
There is one visible trap in this design: at the end of `macro()` the code does `IF quoted ANDF (stakbot==staktop) THEN pushstak(QUOTE) FI`, which turns any quoted expansion that came out empty into an explicit null argument.
Read literally, `"$@"` with no positional parameters therefore yields one empty argument in V7 (I read this code and did not run it; no V7 binary was built).
Mascheck lists V7 as having "old `$@`" and says "modern `$@`" arrived with SVR3, and the long-standing idiom `${1+"$@"}` exists to dodge it.
POSIX.1-2024 XCU 2.5.2 now requires zero fields for `@` with no positional parameters.

Command substitution is a pipe and a recursive `execute()`: `comsubst()` collects the text between backquotes, parses it, forks it with `FPOU`, reads its output through `initf(pv[INPIPE])`, calls `await(0)`, and then strips every trailing newline before returning (V7 `macro.c`).
The V7 manual states the same rule, "trailing newlines are removed" (V7 `sh.1`, "Command substitution").
Backquotes are the only form; the `$(...)` syntax is a later addition (see [[Command-Substitution]]).

### Execution

`execute()` in `xec.c` is a `switch` over node types: `TCOM` simple command, `TFORK` fork wrapper, `TFIL` pipeline, `TLST` list, `TAND`, `TORF`, `TIF`, `TFOR`, `TWH`, `TUN`, `TSW`, `TPAR` (subshell).

For `TCOM` the order is: expand the words (`getarg`, `scan`), look the first word up in `commands`, and, if it is a builtin, apply the assignment prefixes to the shell itself (`setlist(t->comset, 0)`); otherwise the assignments are applied in the child with `N_EXPORT` just before `execa()`.
So in V7, `VAR=x cd /` and `VAR=x read y` leave `VAR` set in the shell, which POSIX.1-2024 now reserves for special built-ins (XCU 2.9.1 and 2.15; see [[Simple-Commands-and-Assignment-Prefixes]] and [[Special-Built-ins-versus-Utilities]]).
The builtin table in `msg.c` has 20 active names: `cd read set : trap login wait eval . newgrp readonly export chdir break continue shift exit exec times umask`; a 21st entry, `[` mapped to `SYSTST`, is commented out, so `test` was a separate program in V7, and Mascheck adds that `[` did not exist even as an external command there.
The `umask` branch of the `switch` is written in plain C with braces instead of the Algol macros, so it reads as a later insertion; the source does not say so.

`TFORK` is where processes appear.
It retries a failed `fork` forever: `WHILE (parent=fork()) == -1 DO sigchk(); alarm(10); pause() OD`, sleeping up to ten seconds between attempts (V7 `xec.c`).
The child resets signals with `oldsigs()`, makes a background command ignore `INTR` and `QUIT` (`FINT`), redirects its standard input from `/dev/null` if no redirection set it (`IF treeflgs&FINT ANDF ioset==0 THEN rename(chkopen(devnull),0)`), wires the pipe ends, applies `initio()`, and then either recurses (`execute(t->forktre,1)`) or calls `execa(com)`.
The `1` in that recursion is `execflg`: when it is set and the node is not asynchronous or a pipe writer, `TFORK` does not fork again, so the last command of a subshell, pipeline stage or background job is executed in place.
The paper describes the background rule as protection against two processes reading the same input ("Chaos would ensue if this were not the case") and, for `INTR` and `QUIT`, as a way to use those keys at the terminal without killing background commands (section IX); POSIX.1-2024 XCU 2.9.3.1 and 2.12 now require both behaviors when job control is disabled.
The question of the exec-in-place optimization at the top level of `sh -c` is covered by [[The-Fork-Decision-and-Exec-Optimization]].

A pipeline (`TFIL`) creates a pipe with `chkpipe()`, forks the left side with `FPOU`, then runs the right side with the read end (`FPIN|FPCL`); `&&` and `||` run the right side only when the left status is zero or nonzero (`TAND`, `TORF`).
`TFOR` assigns each word to the loop variable; without `in` it iterates over `$@` (`args=dolv+1; argsav=useargs()`), as the paper's `tel` procedure does.
`break` and `continue` take a level count, kept in `execbrk`, `breakcnt` and `loopcnt`.
`TIF` runs the condition and takes `then` on zero; `elif` is a nested `TIF` built by the parser.

### Path search and the ENOEXEC fallback

`getpath()` returns the null string when the command name contains a `/`, the default `:/bin:/usr/bin` when `PATH` is unset, and a copy of `PATH` otherwise; `catpath()` splits it at colons and, for an empty component, produces the bare name, which means the current directory (V7 `service.c`, `msg.c`).
The default path therefore starts with an empty component: the current directory is searched first, exactly as the paper says ("the current directory, /bin, and /usr/bin are searched by default", section IV).

`execs()` calls `execve` and switches on `errno`:

- `ENOEXEC`: reset flags, open the file as the new shell input (`input=chkopen(p)`), call `setargs(t)` so `$1...` are the command arguments, and `longjmp(subshell,1)`; the same process now reads the file as a script.
- `ENOMEM`: "too big"; `E2BIG`: "arg list too long"; `ETXTBSY`: "text busy".
- `ENOENT` continues to the next `PATH` prefix; any other error sets the message to "cannot execute" and also continues.

In V7 this is how a script is run by name; the V7 manual says it directly: "If the file has execute permission but is not an a.out file, it is assumed to be a file containing shell commands.
A subshell (i.e., a separate process) is spawned to read it" (V7 `sh.1`, "Execution").
The `#!` line, which lets the kernel choose the interpreter, appears in neither the V7 sources nor the V7 manual page as I read them; the shell fallback is still required behavior.
POSIX.1-2024 XCU 2.9.1.6 now specifies the fallback: when `execl()` fails with an error equivalent to `ENOEXEC`, "the shell shall execute a command equivalent to having a shell invoked with the pathname resulting from the search as its first operand", and it lets the shell apply a heuristic and fail with status 126 when the file cannot be a script (its example heuristic is a NUL byte before the first newline in a fixed-length prefix).
The Linux `execve(2)` page describes `ENOEXEC` as "An executable is not in a recognized format, is for the wrong architecture, or has some other format error that means it cannot be executed".

Which shell then runs the file differs by implementation, and the difference is visible in the source:

- bash: `shell_execve()` in `execute_cmd.c` (bash-5.3) tests for `ENOEXEC`, rejects binary-looking files with "cannot execute binary file", and otherwise inserts its own name (`args[0]=shell_name`, `args[1]=command`) and runs the file itself.
- dash: `tryexec()` in `exec.c` (dash git master, as fetched 2026-11) re-executes `_PATH_BSHELL` with the file as its argument when `execve` fails with `ENOEXEC`.

On the macOS host used for this note, a no-`#!` file run from bash 5.3 reported `BASH_VERSION` 5.3.15, from `/bin/sh` reported 3.2.57, from dash reported the `/bin/sh` bash 3.2.57, from zsh 5.9.2 reported bash 3.2.57, and from macOS ksh93u+ 2012-08-01 reported its own `KSH_VERSION` (measured with an ad hoc probe that printed `BASH_VERSION` and `KSH_VERSION`, and reproduced by the verifier on the same host, 2026-11; the lab asserts the interpreter only for bash and dash and treats the others as observations).

### Redirection and here-documents

`inout()` in `cmd.c` parses `<`, `>`, `>>`, `<<`, `<&`, `>&` and also recognizes `<>` (`IORDW`), which the paper's grammar does not list.
`initio()` in `service.c` applies them in order: a here-document or file is opened, a duplication checks that the descriptor is below `USERIO` (10, else "bad file number"), a `>` calls `create(ion)`, which is `creat(ion, 0666)` (V7 `io.c`), and `>>` opens the file and seeks to the end with `lseek(fd, 0L, 2)` instead of using `O_APPEND`; `rename()` then moves the descriptor into place.
The shell keeps its own input on descriptor 10 and a saved copy of descriptor 2 on 11 (`INIO`, `OTIO` in `defs.h`, `Ldup` in `main.c`), which is why V7 cannot redirect descriptors 10 and above.

Here-documents are a deliberate response to a problem the paper names: "In earlier versions of the UNIX shell the text of the procedure itself was the standard input", so a procedure could not give a command in-line data without that command swallowing the script, and shell procedures could not act as filters (section III).
The paper gives the benefits: the number of lines consumed is "under the control of the procedure writer", and "since the shell is the first to see such input, parameter substitution can, optionally, be applied to the text of the document".
Mechanically, `copy()` in `io.c` runs when the parser reaches the newline after the command: it reads lines until the delimiter, writes them to a file named `/tmp/sh-<pid><serial>` created by `tmpfil()` (`creat(tmpout)`, mode 0666), and records it for later deletion.
At execution time, for an unquoted delimiter, `initio()` expands that text into a second temporary file with `subst()`, opens it, and `unlink`s it so only the descriptor remains; for a quoted delimiter `copy()` has cleared `IODOC`, so the first file is opened as it is (V7 `io.c`, `service.c`).
If any character of the delimiter word is quoted the text is copied without interpretation (`nosubst`), otherwise `$`, backquote and backslash are active inside it; the V7 manual lists exactly those and "the first character of word" as the characters a backslash can quote (V7 `sh.1`, "Input output").
POSIX.1-2024 XCU 2.7.4 keeps the semantics, adds `<<-`, and says it is unspecified whether the descriptor is a regular file, so portable code cannot assume the document is seekable.
See [[Here-Documents]] and [[The-Bash-Lexer-and-Here-Documents]].

### Exit status, signals and errors

`await()` in `service.c` reaps children and converts the wait status: if the low seven bits are nonzero the child died by a signal and the shell computes `sig|SIGFLG`, where `SIGFLG` is `0200`; otherwise it uses the high byte of the status.
The V7 manual states the same rule in octal: a simple command's value "is its exit status if it terminates normally or 200+status if it terminates abnormally" (V7 `sh.1`).
`0200` is 128, so this is the origin of the "128 + N" convention; POSIX.1-2024 XCU 2.8.2 requires only "an exit status greater than 128" and explicitly allows implementations to exceed 255.
For a signal death `await()` also prints the signal's message from `sysmsg[]` ("Killed", "Terminated", ...) followed by " - core dumped" when the core bit is set.
Missing or non-executable commands are not special: `execa()` ends in `failed(*t, xecmsg)`, which calls `exitsh(ERROR)`, and `ERROR` is `1` (V7 `defs.h`, `error.c`); the 126 and 127 values appear in the later standards (POSIX.1-2024 XCU 2.8.2).
A syntax error exits with `SYNBAD`, which is 2.

Errors split in two classes, as the paper says (section VIII): a failed redirection, a missing command, a command that dies by a signal or returns nonzero lets the shell "go on to execute the next command", while a syntax error, a terminal interrupt, or the failure of a builtin such as `cd` exits a non-interactive shell.
In `xec.c` the `cd` case ends `failed(a1,baddir)`, which exits; POSIX treats only special built-in errors this way (POSIX.1-2024 XCU 2.8.1).
`exitsh()` returns to the command loop with `longjmp(errshell,1)` when the shell is interactive and exits via `done()` otherwise.

The `-e` flag in V7 is implemented in `await()`: `IF wx ANDF flags&errflg THEN exitsh(rc)`.
`await()` has no idea whether the process it reaped was a condition of an `if` or the left side of `&&`, so as read, a nonzero external command exits the shell even in those positions, and only external commands are covered because builtins do not pass through `await()`.
Mascheck's page corroborates the reading from the other side: it lists "`set -e` is disabled while executing an if/while/until condition" as a bugfix in 4.3BSD Tahoe (1988).
POSIX.1-2024 XCU 2.15 (`set -e`) now ignores `-e` in the compound list following `while`, `until`, `if` or `elif`, in a `!` pipeline, and for any command of an AND-OR list other than the last; this is why `set -e` behaves differently in a 1979 script and a 2026 one (read from source, not run).
See [[errexit-Semantics-and-Exceptions]].

The pipeline rule changed too.
In `await()` the variable `rc` is assigned only while it is zero (`IF rc==0 THEN rc = (sig ? sig|SIGFLG : w_hi)`), so it ends up as the first nonzero status among the processes the call reaps, in the order `wait()` returns them rather than pipeline order, and the posted processes include the earlier pipeline stages.
Mascheck's page says the same in other words: in SVR2 "exit status of a pipeline is determined by the last command (formerly determined by both the first and the last command)".
POSIX.1-2024 XCU 2.9.2 now defines the status of a pipeline without `pipefail` as that of the last command, and the lab asserts `false | true` gives 0.

Signals use the pre-reliable `signal()` model.
`fault()` re-arms itself with `signal(sig,fault)`; apart from signal 11 (grow the arena) and the alarm (end a shell that timed out waiting for input), it sets `trapnote` and `trapflg[sig]` and does nothing else; the interpreter polls `sigchk()` and `chktrap()` between commands and after children return, so a trap never interrupts a running foreground command (V7 `fault.c`).
`trap` accepts a number first to reset (`IF (clear=digit(*a1))==0 THEN ++com`), and the table has `MAXTRAP` of 17 entries, signals 0 to 16, where signal 0 is the shell's own exit and is run by `done()` (V7 `xec.c`, `error.c`).
POSIX.1-2024 keeps this: if `-p` is not given and "the first operand is an unsigned decimal integer, the shell shall treat all operands as conditions, and shall reset each condition to the default value" (XCU 2.15, `trap`), and the lab asserts `trap 0` clears an EXIT trap (posh 0.14.1 is the lone exception in the matrix, rejecting `trap 0` with `trap: no signals specified` and requiring `trap - 0`).
The paper's advice survives unchanged: the trap action must end with `exit` or "the shell would resume executing the procedure at the place where it was interrupted" (section VIII); see [[Traps-and-EXIT]].

### Variables, environment and read

Variables live in a binary search tree of `namnod` nodes keyed by name (`lookup()` in `name.c`), which is why `set` with no arguments prints them in sorted order (an in-order walk, `namscan(printnam)`).
Names must be a letter followed by letters, digits and underscores (`chkid`); the shell imports the environment with `getenv()` at startup, and a variable reaches children only if `export` set `N_EXPORT`; `readonly` sets `N_RDONLY` and `assign()` refuses with "is read only".
There is no `unset`; Mascheck lists it as an SVR2 addition.
`-u` exists in V7: an unset parameter in `getch()` ends with `failed(id,badparam)` ("parameter not set") when `flags&setflg`.

`read` is a builtin that reads from descriptor 0 and splits on `IFS` for all names but the last (`readvar()` in `name.c`).
Its buffering shows a design that modern shells copy.
`readvar()` runs `push(f); initf(dup(0)); IF lseek(0,0L,1)==-1 THEN f->fsiz=1 FI`: on a seekable input it reads a block, and at the end it calls `lseek(0, (long)(f->fnxt-f->fend), 1)` to move the offset back over the bytes it did not use; on a pipe, where `lseek` fails, it reads one byte at a time.
bash-5.3 does the same: `read_builtin()` sets `unbuffered_read = 1` when the input is a pipe and otherwise calls `zsyncfd()` in `lib/sh/zread.c`, which does `lseek(fd, -off, SEEK_CUR)` for the unconsumed buffered bytes (`builtins/read.def`, `lib/sh/zread.c`).
POSIX.1-2024 XCU 1.4 (INPUT FILES) requires it for standard utilities: when one reads a seekable input and terminates before end of file, "the file offset ... is properly positioned just past the last byte processed", and says the offset is unspecified for non-seekable files.
The lab tests both cases with an 11,498-byte input, far larger than V7's 64-byte buffer or a 4 KiB block.

### The line from V7 to POSIX

| Feature | V7 (1979) | Where it came from or went |
|---|---|---|
| `#` comments | not a comment character | System III (1981) (Mascheck) |
| `[!...]` in patterns, colon forms `${v:-w}`, `set --` | absent | System III (Mascheck) |
| functions, `unset`, `type`, builtin `echo`, redirection on builtins | absent | SVR2 (1984) (Mascheck) |
| `"$@"` that yields no field when empty, `getopts`, 8-bit clean | absent | SVR3 (1986) (Mascheck) |
| job control, `read -r` | absent | SVR4 (1989) and SVR4.2 (1992) (Mascheck) |
| `!`, `pipefail`, `$(...)`, `time`, double-bracket test words | absent | POSIX.1-2024 XCU 2.4, 2.9.2, 2.6.3 and later shells |
| exit status 126 and 127 | `ERROR` is 1 | POSIX.1-2024 XCU 2.8.2 |

The ownership of POSIX standardization and the Korn shell's role in it belong to [[KornShell-and-POSIX-Standardization]]; the C shell's competing interactive design is in [[C-Shell-and-Its-Critique]]; the design lessons across all of them are in [[Modern-Shell-Language-Design]].

### Descendants you can still run

The Heirloom Bourne Shell is "derived from OpenSolaris code and thus implements the SVR4/SVID3 level of the shell", and its author says it "is not POSIX-conforming because the POSIX.2 standard introduced requirements for the shell that were incompatible with existing Bourne shell behavior" yet "is suitable for script portability testing" (Heirloom project page, 2010).
Jorg Schilling's schily tool box ships another port of the same code (Mascheck).
Mascheck also describes Geoff Collyer's port of the V7 source, which fixed the memory management and adds `set -a`, `#` comments, and does not inherit `IFS`; that last difference is why [[Strict-POSIX-Shells-posh-and-yash]] matters: posh 0.14.1 does inherit `IFS` from the environment (measured in the shell matrix).
On the three systems in the vault's matrix `/bin/sh` is a POSIX shell, not a Bourne shell: bash 3.2.57 in POSIX mode on macOS, dash 0.5.12 on Debian, BusyBox ash 1.37.0 on Alpine (measured in the shell matrix; see [[Shell-Landscape-What-Runs-Where]]).

## Numbers and limits

| Quantity | Value | Source |
|---|---|---|
| V7 `sh` C source | 20 `.c` files, 3,300 lines (plus 10 headers and a `makefile`) | measured with `wc -l` on the files fetched from unix-history-repo `Research-V7`, 2026-11 |
| Reserved words | 15 | V7 `msg.c`, table `reserved` |
| Builtins | 20 active names (`[` commented out) | V7 `msg.c`, table `commands` |
| Option letters | 10: `x n v t s i e r k u`, plus `-c` | V7 `args.c`, `flagchar` |
| Input buffer | 64 bytes (`BUFSIZ`), 1 byte for a terminal or `-t` | V7 `mode.h`, `io.c` `initf` |
| Arena growth | 512 bytes (`BRKINCR`), `+256` per refill, cap 2048 (`BRKMAX`) | V7 `brkincr.h`, `stak.c` |
| Trap table | 17 slots, signals 0 to 16 (`MAXTRAP`) | V7 `defs.h` |
| Pending-child list | 20 slots (`MAXP`); `post()` tracks at most 19 pids and then overwrites the newest | V7 `service.c` |
| Highest redirectable descriptor | 9 (`USERIO` is 10; shell input on 10, saved stderr on 11) | V7 `defs.h`, `service.c`, `main.c` |
| Signal death status | `0200 + signal`, so 137 for `SIGKILL` | V7 `defs.h` `SIGFLG`, `service.c` `await` |
| Status of a missing command | 1 (`ERROR`); syntax error 2 (`SYNBAD`) | V7 `defs.h`, `error.c` |
| Quote marker | bit `0200`, text is 7-bit | V7 `mac.h` |
| Default `PATH` | `:/bin:/usr/bin` (current directory first) | V7 `msg.c`, paper section IV |
| Prompts | `$ ` for users, `# ` for uid 0, `> ` for `PS2` | V7 `msg.c` |
| Fork retry | sleeps up to 10 s per attempt, forever | V7 `xec.c` (`alarm(10); pause()`) |
| Version string | `sys137`, 1978 Nov 6 14:29:22 | V7 `msg.c` |
| Lab: signal death of `kill -KILL $$` | 137 (most shells), 265 (ksh93), 393 (yash) | lab test; ksh93 and yash values from the shell matrix |
| Lab: read-pushback input | 201 lines, 11,498 bytes | lab (`awk` generated), measured here with `wc -c` |
| Lab: tests | 13 tests, all passing in bash 5.3.15, bash 3.2.57, dash, macOS ksh93u+ 2012-08-01, zsh 5.9.2, and `zsh --emulate sh` on the macOS host (2026-11) | lab run here; the container shells (ksh93u+m, mksh, yash, posh, BusyBox ash) were not run |

## Portability

The first block lists what the lab asserts or what was observed while writing it; the second lists what sources state.
A cell marked "not run" is covered by a lab test that has not been executed on that shell (as of 2026-11), so it states the test's expectation and not a measured result.
This applies to ksh93u+m, mksh, yash, posh and BusyBox ash.
The signal-status families (128+N, 256+N for ksh93, 384+N for yash) are independently recorded in the vault's shell matrix, and the `/dev/null` rule is the requirement of POSIX.1-2024 XCU 2.9.3.1, but neither is a run of this lab on those shells.
The dash arm of the `ENOEXEC` test discriminates only where `/bin/sh` is not dash (on the macOS host it is bash 3.2.57); on Debian, where `/bin/sh` is dash, it would pass whether dash re-execs `/bin/sh` or reads the file itself.

| Shell | `v1978.sh` transcript identical | `SIGKILL` of child, `$?` | No-`#!` file runs in | Background `cmd &` stdin with job control off |
|---|---|---|---|---|
| POSIX `sh` | the claim under test (the constructs are in XCU 2.4 to 2.9) | greater than 128 (XCU 2.8.2) | "a shell" (XCU 2.9.1.6) | `/dev/null` (XCU 2.9.3.1) |
| macOS bash 3.2.57 (as `/bin/sh`) | yes (lab, here) | 137 (lab, here) | itself, 3.2.57 (observed here) | `/dev/null` (lab runs it as bash family) |
| current bash (5.3.15 here) | yes (lab, here) | 137 (lab, here) | itself (source and lab) | `/dev/null` (lab, here) |
| zsh 5.9.2 native | yes (lab, here) | 137 (lab, here) | `/bin/sh`, bash 3.2.57 on this host (observed, not asserted) | keeps the shell's stdin (lab, here) |
| `zsh --emulate sh` | yes (lab, here) | 137 (lab, here) | `/bin/sh` on this host (observed, not asserted) | keeps the shell's stdin (lab, here) |
| dash | yes (lab, here) | 137 (lab, here) | the system `/bin/sh` (source and lab) | `/dev/null` (lab, here) |
| ksh93 | yes with 93u+ 2012 (lab, here); 93u+m not run | 265 (lab here for 93u+; shell matrix) | itself on 93u+ 2012 (observed here) | `/dev/null` (lab, here) |
| mksh | not run | 137 (lab asserts; shell matrix: 128+N) | not asserted | `/dev/null` (lab asserts, not run) |
| yash | not run | 393 (lab asserts; shell matrix: 384+N) | not asserted | `/dev/null` (lab asserts, not run) |
| posh | 27 of 28 lines match; `trap 0` fails with `trap: no signals specified` (lab, Debian 13) | 137 (lab, Debian 13) | not asserted | `/dev/null` (lab, Debian 13) |
| BusyBox ash | not run | 137 (lab asserts; shell matrix: 128+N) | not asserted | `/dev/null` (lab asserts, not run) |

Utilities used by the lab (`grep -c ''`, `sed -n 1p`, `cat`, `awk` to build input) are POSIX and are not asserted to differ among GNU, BSD and macOS, BusyBox and uutils versions; the lab avoids `wc` because the macOS `wc` pads its counts with spaces (observed here: `bg=       0`).

Other facts stated by sources, not by the lab:

| Fact | Shells | Source |
|---|---|---|
| `sh -c 'cmd1; cmd2'` execs the last command in place | bash 5.1+, zsh, ksh93, yash, BusyBox ash do; dash, mksh, posh and bash 4.4 and older fork | shell matrix |
| `$((x))` with `x=1+2` | dash 0.5.12 reports `Illegal number` and yash reports an error; posh, BusyBox ash and the others evaluate it to 3 | shell matrix |
| `"$@"` empty under `set -u` | posh 0.14.1 aborts with "@: parameter not set"; use `${1+"$@"}` | shell matrix |
| `IFS` from the environment | posh 0.14.1 inherits it | shell matrix |
| Interrupted `wait` | ksh93 returns 1, not 128+N | shell matrix |
| Inherited blocked signal mask | dash, ksh93, mksh unblock; bash, zsh, yash, posh, BusyBox ash pass it on | shell matrix |
| Traditional Bourne | `^` is a pipe; no functions; `$@` quirks | V7 `cmd.c`; Mascheck |

## Worked example

The lab is [lab](../labs/24-bourne-shell/).
It has four scripts and one bats file with 13 tests; all code below is the lab's own, byte for byte unless labelled a simplified excerpt.

`tel.sh` is the paper's own procedure (section III), adapted to read `$TELNOS` instead of `/usr/lib/telnos`:

```sh
#!/bin/sh
# tel: the "shell procedure" from Bourne, "The UNIX Shell", BSTJ 57(6), 1978, section III.
# Adapted: the paper reads /usr/lib/telnos; this copy reads the file named by $TELNOS.
# Usage: TELNOS=file tel.sh NAME...
# Prints the lines of $TELNOS that contain each NAME, one NAME at a time, in argument order.
for i; do
  grep "$i" <"$TELNOS"
done
```

With a file holding `bert mh0789` then `fred mh0123`, `tel.sh fred bert` prints (captured here):

```text
fred mh0123
bert mh0789
```

The output follows the argument order, not the file order, because the loop is over `$@` and one `grep` runs per word.

`atstar.sh` shows the `"$@"`, `"$*"` and `${1+"$@"}` forms:

```sh
#!/bin/sh
# atstar.sh: print how "$@", "$*", $* and ${1+"$@"} expand for the arguments given.
# Usage: atstar.sh [ARG...]
# Each line is the form, then the "<count> args: <a1> <a2> ..." that show() prints for it.
# The forms are the ones Bourne's 1978 paper defines: "$*" is "$1 $2 ..." and "$@" is "$1" "$2" ...
show() {
  printf '%s args:' "$#"
  if [ "$#" -gt 0 ]; then
    printf ' <%s>' "$@"
  fi
  printf '\n'
}

# shellcheck disable=SC2016 # the dollar signs are labels to print, not expansions
printf '"$@" '
show "$@"
# shellcheck disable=SC2016 # label
printf '"$*" '
show "$*"
# shellcheck disable=SC2016 # label
printf '${1+"$@"} '
# shellcheck disable=SC2086,SC2248 # the unquoted outer expansion is the idiom under test
show ${1+"$@"}
IFS=:
# shellcheck disable=SC2016 # label
printf 'IFS=: "$*" '
show "$*"
```

Run as `atstar.sh a "b c" ""` and then with no arguments, every local shell printed (captured here, bash 5.3.15 shown; bash 3.2.57, dash, zsh and ksh93u+ printed the same):

```text
"$@" 3 args: <a> <b c> <>
"$*" 1 args: <a b c >
${1+"$@"} 3 args: <a> <b c> <>
IFS=: "$*" 1 args: <a:b c:>
"$@" 0 args:
"$*" 1 args: <>
${1+"$@"} 0 args:
IFS=: "$*" 1 args: <>
```

`status.sh` computes the status in five situations; the killed mode is the interesting one:

```sh
#!/bin/sh
# status.sh MODE [FILE]: print the exit status `$?` the shell assigns in one situation.
# Modes: exit3 (child exits 3), notfound (no such command), notexec (FILE exists, no execute bit),
#        killed (child kills itself with SIGKILL, which no handler can intercept),
#        pipe (the status of `false | true`).
# POSIX.1-2024 XCU 2.8.2: 127 not found, 126 found but not executable, greater than 128 for a
# signal death, in an implementation-defined way; XCU 2.9.2: a pipeline without pipefail has the
# status of its last command.
# The stderr of every probe goes to /dev/null so shell diagnostics ("Killed", "not found") do not mix in.
# shellcheck disable=SC2016,SC2312 # killed passes literal $$ to child sh; pipe tests masked upstream failure
case $1 in
exit3) sh -c 'exit 3' 2>/dev/null ;;
notfound) /nonexistent-dir/no-such-command 2>/dev/null ;;
notexec) "$2" 2>/dev/null ;;
killed) { sh -c 'kill -KILL $$'; } 2>/dev/null ;;
pipe) false | true ;;
*)
  echo "usage: status.sh exit3|notfound|notexec FILE|killed|pipe" >&2
  exit 2
  ;;
esac
echo "$?"
```

Captured here: `exit3` printed 3, `notfound` 127, `notexec` 126, `pipe` 0 in all six local shells, and `killed` printed 137 in bash, dash, zsh and `zsh --emulate sh`, and 265 in macOS ksh93u+ 2012-08-01.

`v1978.sh` is a 28-line transcript of the 1978 language: defaults, null versus unset, the `?` form, no rescanning, `case` with alternatives, `break 2`, here-documents, `read`, `trap`, the environment prefix, positional parameters, backquotes, `readonly`, and the fact that `^` is no longer a pipe.
Excerpt, lines 10 to 24 of the 96-line script, byte for byte:

```sh
echo "1 default: ${d-A} ${d=B} ${d-C}"

n=
echo "2 null versus unset: [${n-unset}] [${n+set}] [${u-unset}] [${u+set}]"

if (: ${must?missing}) 2>/dev/null; then
  echo "3 question form: continued"
else
  echo "3 question form: abandoned"
fi

X='$x'
x=pqr
echo "4 no rescan:" $X
eval echo "4 eval:" $X
```

The full transcript (identical in bash 5.3.15, bash 3.2.57 as `sh`, dash, macOS ksh93u+ 2012-08-01, zsh 5.9.2, and `zsh --emulate sh`; captured here):

```text
1 default: A B B
2 null versus unset: [] [set] [unset] []
3 question form: abandoned
4 no rescan: $x
4 eval: pqr
5 x: alternative
5 y: alternative
5 z: default
5 a.c: c file
6 1a
6 1b
7 loop x
7 loop xx
8 here: fred $user
8 raw: $user \$user
9 read: one|two three
10 trap: hi
10 trap: bye
10 status: 3
11 trap reset
12 env: 450
12 after: unset
13 3 a b c b
13 2 b c
14 cmd: /usr/fred/bin
14 trailing: [x]
15 readonly: protected
16 caret: x ^ y
```

Simplified excerpt of the bats file: the read test and the background-stdin test, each of which fails if the claimed mechanism is absent (a shell that read a 4 KiB block without seeking back would leave far fewer than 200 lines for `cat`; a shell that left the shell's input on the background `cat` would put the file in `bg` instead of `fg`):

```bash
@test "read on a seekable file leaves the rest of the file for the next command" {
  run_lab_c '{ read -r a; printf "%s\n" "$a"; cat >"$2"; } <"$1"' sh "$IN" "$BATS_TEST_TMPDIR/rest"
  [ "$status" -eq 0 ]
  [ "$output" = first ]
  n=$(grep -c '' "$BATS_TEST_TMPDIR/rest")
  [ "$n" -eq 200 ]
}
```

```bash
  run_lab_c 'exec <"$1"; cat >"$2" & wait; cat >"$3"' sh "$IN" "$BATS_TEST_TMPDIR/bg" "$BATS_TEST_TMPDIR/fg"
  # bash dash busybox posh mksh ksh93 yash: bg is empty and fg has 201 lines
  # zsh and zsh-sh: bg has 201 lines and fg is empty
```

## Pitfalls

> [!warning] `"$@"` with no arguments on a traditional Bourne shell
> Trigger: a wrapper script that runs `exec prog "$@"` on a shell derived from V7 or System III, invoked with no arguments.
> Symptom: `prog` receives one empty argument, because `macro()` pushes a `QUOTE` marker for an empty quoted expansion (read from V7 `macro.c`, not run; Mascheck's table lists the "old `$@`" up to SVR2).
> Fix: write `${1+"$@"}` where such shells can matter; with POSIX shells, plain `"$@"` is correct (POSIX.1-2024 XCU 2.5.2) and the lab asserts zero arguments for both forms.
> Caveat: posh 0.14.1 aborts on an empty `"$@"` under `set -u`, and the `${1+"$@"}` form avoids that (shell matrix).

> [!warning] Reading `$?` of a pipeline from old scripts
> Trigger: a script that depended on V7 giving a nonzero status when any stage failed.
> Symptom: under POSIX, `false | true` is 0, because only the last command counts unless `pipefail` is on (POSIX.1-2024 XCU 2.9.2); the lab asserts 0.
> Fix: `set -o pipefail` where it exists, or capture each stage's status explicitly; see [[pipefail-and-PIPESTATUS]] and [[Pipelines-and-And-Or-Lists]].

> [!warning] `set -e` semantics changed under you
> Trigger: porting a 1979-style script that sets `-e` and runs commands in `if` conditions or `&&` lists.
> Symptom: the V7 code in `await()` exits on any nonzero reaped status with no exemption for conditions (read from source, not run; Mascheck lists the exemption as a 4.3BSD Tahoe bugfix); POSIX.1-2024 XCU 2.15 exempts the condition lists, `!` pipelines and non-final AND-OR commands, and leaves surprises of its own.
> Fix: handle errors explicitly; see [[errexit-Semantics-and-Exceptions]] and [[Unofficial-Strict-Mode-Critique]].

> [!warning] A failed `cd` kills a V7 script
> Trigger: `cd /no/such; do_work` in a non-interactive V7 Bourne shell (later Bourne shells were not checked).
> Symptom: `failed(a1,baddir)` leads to `exitsh(ERROR)`, so the script ends (V7 `xec.c`, paper section VIII (iii)); POSIX.1-2024 XCU 2.8.1 limits that to special built-ins, so most modern shells continue and run `do_work` in the wrong directory.
> Fix: `cd /dir || exit 1` everywhere.

> [!warning] An executable file with no `#!` line
> Trigger: a script created without a shebang and invoked by name.
> Symptom: the kernel returns `ENOEXEC`, and the calling shell decides the interpreter: bash runs the file with bash (bash-5.3 `shell_execve`), dash re-execs `/bin/sh` (dash `tryexec`), and on the macOS host zsh 5.9.2 ran it with `/bin/sh`, so the same file can see `BASH_VERSION` or not depending on who called it.
> Fix: always write a `#!` line; the lab asserts the file runs with its arguments and `$0` ends in the file name, and asserts which interpreter only for bash and dash.

> [!warning] Background jobs and standard input
> Trigger: `cmd &` in a script run by zsh, or with a group redirection in bash or ksh93.
> Symptom: POSIX.1-2024 XCU 2.9.3.1 says that "if, and only if, job control is disabled" the background job's standard input is initially `/dev/null`, unless an explicit redirection inside the AND-OR list overrides it; zsh 5.9.2 on macOS keeps the shell's input even though its manual says the default is `/dev/null` (`zshmisc(1)`, REDIRECTION: "the default standard input for the command is the empty file /dev/null"), so a background `cat` can steal the script's input (lab, here).
> Also measured here, not asserted by the lab: with `{ cat >bg & wait; cat >fg; } < in`, bash 5.3.15 and macOS ksh93u+ gave the file to the background `cat` (the group's redirection counts as explicit) and dash gave it to the foreground `cat`.
> Fix: redirect the job's input explicitly, `cmd </dev/null &`.

> [!warning] `read` without `-r`
> Trigger: `read line` on input that contains backslashes, such as Windows paths.
> Symptom: V7 `read` has no option letters at all and treats a backslash as an escape; `read -r` is listed under SVR4.2 (Mascheck) and POSIX.1-2024 `read` defines `-r`; without it the backslash is eaten, and ShellCheck flags it as SC2162.
> Fix: `IFS= read -r line`; see [[The-read-Builtin]].

> [!warning] Predictable here-document temp files
> Trigger: a V7-style shell that writes `/tmp/sh-<pid><serial>`.
> Symptom: `tmpfil()` calls `create(tmpout)`, which is `creat(tmpout, 0666)` and follows a planted symlink and truncates its target, and the name is guessable from the process id (V7 `io.c`); Mascheck notes that Nikola Vladov's port creates temporary files with `O_NOFOLLOW`, which is the same hazard seen from the fix side.
> Fix: in your own scripts create temp files with `mktemp`, and check how your shell implements here-documents before relying on it for anything sensitive (see [[The-Bash-Lexer-and-Here-Documents]]).

## Security and robustness

The V7 design is trusting by construction.
The default `PATH` begins with an empty component, so the current directory is searched before `/bin`, and running `ls` in a hostile directory runs the hostile `ls` (V7 `msg.c`, `catpath`; the paper documents the default).
Keep `.` and empty components out of `PATH` in scripts that run as another user.

The shell imports `IFS` and every exported variable from its caller.
Mascheck lists "doesn't inherit IFS" and "renounces set-id privileges at startup" as differences in Geoff Collyer's port of the V7 shell, and posh 0.14.1's inherited `IFS` is a divergence in the shell matrix; a script that runs privileged should set `IFS` and `PATH` itself and never trust the environment.
See [[Environment-Variables-and-Inheritance]].

Everything the shell expands is code.
Unquoted expansions split and glob, and `eval` rescans; none of that changed since 1978, which is why the paper's "shell does not rescan" rule is the safest one to preserve in new scripts (section VII).
Background jobs inherit the shell's input unless the shell redirects it, which can make the zsh behavior above a data-leak risk when a script's input contains secrets.
The paper's signal rules also matter for cleanup: a `trap` on `INT` must end with `exit` or the script resumes, and a cleanup that must run on every exit belongs on trap 0 (paper section VIII; POSIX.1-2024 XCU 2.15).
See [[Cleanup-Traps-and-Re-Raising-Signals]].

Robustness limits inherited from the design: the `fork` retry loop never gives up (V7 `xec.c`), and the 17-slot trap table and the 20-slot wait list are fixed (V7 `defs.h`, `service.c`).
Treat these as historical; POSIX.1-2024 says only that an implementation "need not retain more than the {CHILD_MAX} most recent entries" of known process ids (XCU 2.9.3.1).

## The principal's view

Write portable shell as the paper's language plus the small POSIX additions that every target shell has, and stop there.
The paper subset is the part of the language that does not move between implementations: the lab shows the same 28-line transcript in six shells, and the differences in the matrix are at the edges (status values for signal deaths, which interpreter runs an unmarked file, background stdin, a handful of quirks in posh and yash).
Test against the strictest shell you ship to: dash or BusyBox ash for Linux targets, bash 3.2 in POSIX mode for macOS, and, if the scripts must survive old Unix, the Heirloom Bourne shell, which its author recommends for "script portability testing" but which is not POSIX.

The trade-off is expressiveness against reach.
The Bourne language has no arrays, arithmetic, local variables or structured data; every feature added since (functions in SVR2, `getopts` in SVR3, arithmetic and arrays in ksh, `local` in most shells) is a place where shells diverge.
Choose a different tool as soon as the script needs data structures, error handling beyond exit codes, concurrency, or more than a screenful of logic: Python or another language for the program, shell for the glue that starts it.
Keep the `#!` line honest (`#!/bin/sh` means POSIX, `#!/usr/bin/env bash` means bash), put `"$@"` and quoting rules in a style guide, and make exit codes a contract (see [[Exit-Code-Contracts]]).

Finally, treat history as a source of defaults you can justify.
Here-documents, `trap`, `case` and `${v-w}` are in the language because Bourne wanted shell procedures that behave like programs, and they are still the right tools for that job; `set -e` and `cd` failure semantics are the ones to distrust because they changed.

## Interview questions

> [!question] L5: Predict the output of `n=; echo "[${n-unset}] [${n+set}] [${u-unset}] [${u+set}]"`, with `u` never set.
>
> > [!success]- Answer
> > It prints `[] [set] [unset] []`.
> > `n` is set to the null string, so `-` does not substitute and `+` does.
> > `u` is unset, so `-` substitutes and `+` does not.
> > The 1978 forms have no colon, so they test only for unset; the colon forms in POSIX.1-2024 XCU 2.6.2 treat null as unset.
> > The lab asserts this exact line in every shell.
> >
> > Follow-up: What do `${n:-x}` and `${u:+y}` give for the same variables?

> [!question] L5: What does `X='$x'; x=pqr; echo $X; eval echo $X` print, and why?
>
> > [!success]- Answer
> > It prints `$x` and then `pqr`.
> > The shell does not rescan substituted text, so the first `echo` gets the five characters `$x` (Bourne 1978, section VII).
> > `eval` joins its arguments and reads them as input again, so the second pass expands `$x`.
> > The lab asserts both lines.
> >
> > Follow-up: What is the injection risk of that second pass when `X` comes from user input?

> [!question] L5: Debug this script: it leaves a temporary file behind and sometimes keeps running after Ctrl-C.
>
> ```sh
> #!/bin/sh
> tmp=/tmp/work.$$
> trap 'rm -f $tmp' 2
> produce > $tmp
> consume < $tmp
> ```
>
> > [!success]- Answer
> > The trap handles only `INT`, and its action does not end with `exit`, so after the file is removed the script resumes where it was interrupted (Bourne 1978, section VIII).
> > A normal exit or another signal leaves `/tmp/work.$$` behind.
> > Fix: `trap 'rm -f "$tmp"' 0` for cleanup on every exit, and `trap 'exit 1' 1 2 15` so signals run the exit trap; quote `$tmp` and create the file with `mktemp`.
> > POSIX.1-2024 XCU 2.15 defines `0` as the EXIT condition.
> >
> > Follow-up: What exit status should the script leave after `INT`, and how does a parent tell?

> [!question] L6: A script runs `{ read first; process_rest; } < file` where `process_rest` is an external command.
> Why does it see the second line onward, and what changes if the input is a pipe?
>
> > [!success]- Answer
> > On a seekable file the shell reads a block, then seeks the offset back over the bytes it did not consume; V7 `readvar()` does `lseek(0, (long)(f->fnxt-f->fend), 1)`, and bash does it in `zsyncfd()` (`lib/sh/zread.c`).
> > On a pipe `lseek` fails, so the shell reads one byte at a time to avoid over-reading (V7 `fsiz=1`; bash `unbuffered_read = 1`).
> > POSIX.1-2024 XCU 1.4 requires the offset to be correct only for seekable input.
> > The lab tests both cases with an input of 11,498 bytes.
> >
> > Follow-up: What breaks if a shell reads 4096 bytes from a pipe and then runs `cat`?

> [!question] L6: Why is the status of `sh -c 'kill -KILL $$'` 137 in bash and 265 in ksh93?
>
> > [!success]- Answer
> > V7 `await()` computes `sig|SIGFLG` with `SIGFLG` equal to `0200`, which is 128 plus the signal number, and the V7 manual writes it as "200+status" in octal.
> > POSIX.1-2024 XCU 2.8.2 only requires a value greater than 128 and explicitly allows values above 255, so ksh93 uses 256 plus the signal (265) and yash 384 plus it (393), as measured in the shell matrix.
> > Portable code tests `> 128`, not equality, and never subtracts 128 blindly.
> >
> > Follow-up: What does a shell return for a command killed by a signal when the exit status must fit in eight bits?

> [!question] L6: A script with no `#!` line works when run from bash and misbehaves when run from dash.
> How can that happen?
>
> > [!success]- Answer
> > The kernel returns `ENOEXEC`, and the calling shell picks the interpreter.
> > bash `shell_execve()` runs the file with itself; dash `tryexec()` re-execs `_PATH_BSHELL`; on the macOS host zsh also ran the file with `/bin/sh`, which is bash 3.2.57 there.
> > POSIX.1-2024 XCU 2.9.1.6 says only "a shell", and lets the shell fail with 126 for a file that cannot be a script.
> > Always write the `#!` line.
> >
> > Follow-up: What changes if the file begins with a NUL byte?

> [!question] L6: A `cmd &` in a script reads from the script's own standard input under zsh but not under dash.
> Which is right?
>
> > [!success]- Answer
> > dash follows the specification: with job control disabled the background job's standard input is `/dev/null` (POSIX.1-2024 XCU 2.9.3.1; V7 `xec.c`, `rename(chkopen(devnull),0)` under `FINT`).
> > zsh 5.9.2 on macOS kept the shell's input for the job in the lab, despite the zsh manual's statement that the default is `/dev/null`.
> > Write `cmd </dev/null &` when the job must not read input.
> > The paper gives the rationale: without it "Chaos would ensue" with two processes reading the same input (section IX).
> >
> > Follow-up: Why does bash give the file to the background job in `{ cat & wait; cat; } < in` but not after `exec <in`?

> [!question] L7+: Why does the Bourne shell close `if` with `fi` and `case` with `esac`, and what did that cost the grammar and the user?
>
> > [!success]- Answer
> > Bourne wanted every compound command to be unambiguous "in any position that a simple command may be used" with no dangling else (section II).
> > Algol 60 style `if then else` needs look-ahead for the optional else, which would force an interactive shell to read the next command before running the `if`.
> > Distinct closing words let the parser stop on a single token: `item()` in `cmd.c` dispatches on a reserved word and each construct ends on its own closer.
> > The cost is a set of reserved words recognized only in command position (15 in V7, `reserv` flag), which POSIX.1-2024 XCU 2.4 keeps and extends with `!`.
> >
> > Follow-up: What problem does `reserv` solve for the word `done` as an argument?

> [!question] L7+: A new shell must run old scripts; list the V7 behaviors you would not reproduce and the ones you must keep, with evidence.
>
> > [!success]- Answer
> > Do not reproduce: `"$@"` giving an empty argument, pipeline status from the first nonzero status reaped, `-e` without condition exemptions, `cd` failure exiting the shell, status 1 for not found, 7-bit text and a trap table of 17 slots (V7 `macro.c`, `service.c`, `xec.c`, `defs.h`).
> > Keep: expansion order and no rescan, `case` and the closing words, here-document semantics and quoting rules, `trap` with a number first, `${v-w}` forms, the `ENOEXEC` fallback, and a background job reading `/dev/null`.
> > Each kept item is proven by the lab transcript or specified in POSIX.1-2024 XCU 2.
> >
> > Follow-up: Which of the changed behaviors can silently break a script that never uses the feature by name?

> [!question] L7+: V7's allocator grows by catching `SIGSEGV`.
> What does that design assume, and why did it stop working?
>
> > [!success]- Answer
> > `fault()` handles signal 11 by calling `setbrk(brkincr)` and returning, so a store past the break retries and succeeds (V7 `fault.c`, `setbrk.c`).
> > My reading of the mechanism: it assumes the shell is the only user of the data segment above `end`, that `sbrk` memory is contiguous, that the handler can safely return into the faulting instruction, and that no library calls `malloc`.
> > Mascheck's page says the shell's memory management "crashes malloc" and that later ports replaced it (Collyer's rewrite; the change log of the schily shell records an `sbrk` to `malloc` conversion on 2012-04-05).
> > A modern equivalent would be an arena with explicit growth, not signal-driven demand paging.
> >
> > Follow-up: What breaks if the faulting access happens inside a signal handler?

## Related

Prerequisites: [[Thompson-and-PWB-Shells]]

Next: [[C-Shell-and-Its-Critique]]

See also: [[KornShell-and-POSIX-Standardization]], [[Modern-Shell-Language-Design]], [[McIlroy-and-Pipes]], [[Unix-Time-Sharing-System-Paper]], [[Program-Design-in-the-UNIX-Environment]], [[Here-Documents]], [[Special-Parameters]], [[Null-versus-Unset]], [[Command-Search-and-PATH]], [[Exit-Status-and-Wait-Status]], [[Traps-and-EXIT]], [[The-read-Builtin]], [[Shell-Landscape-What-Runs-Where]]

## Further reading

- S. R. Bourne, "The UNIX Shell", Bell System Technical Journal 57(6), July-August 1978, pp. 1971-1990 (https://archive.org/download/bstj57-6-1971/bstj57-6-1971.pdf): the design statement, the grammar in Appendix A, and every example used above.
- Seventh Edition Unix `usr/src/cmd/sh` (https://github.com/dspinellis/unix-history-repo/tree/Research-V7/usr/src/cmd/sh): the 3,300 lines this note reads; start with `xec.c`, `macro.c`, `service.c`.
- Seventh Edition `sh(1)` (https://github.com/dspinellis/unix-history-repo/blob/Research-V7/usr/man/man1/sh.1): the reference manual, including "200+status" and the environment rules.
- POSIX.1-2024 XCU chapter 2 (https://pubs.opengroup.org/onlinepubs/9799919799/utilities/V3_chap02.html): the standardized descendant; sections 2.4, 2.5.2, 2.6.2, 2.7.4, 2.8.2, 2.9.1.6, 2.9.2, 2.9.3.1, 2.12 and 2.15 are the ones used here.
- POSIX.1-2024 XCU chapter 1, section 1.4 (https://pubs.opengroup.org/onlinepubs/9799919799/utilities/V3_chap01.html): the file-offset rule that makes `read` and `sed -n 1q` behave.
- GNU bash 5.3 source (https://ftpmirror.gnu.org/bash/bash-5.3.tar.gz): `execute_cmd.c` `shell_execve`, `builtins/read.def`, `lib/sh/zread.c`.
- dash source, `src/exec.c` (https://git.kernel.org/pub/scm/utils/dash/dash.git/plain/src/exec.c): the `tryexec` fallback.
- The Heirloom Bourne Shell page (https://heirloom.sourceforge.net/sh.html): a runnable SVR4 Bourne shell and why it is not POSIX.
- Sven Mascheck, "The Traditional Bourne Shell Family" (https://www.in-ulm.de/~mascheck/bourne/): a secondary source built on the TUHS archives; use it for the System III to SVR4 feature timeline, and check its claims against the source where possible.
