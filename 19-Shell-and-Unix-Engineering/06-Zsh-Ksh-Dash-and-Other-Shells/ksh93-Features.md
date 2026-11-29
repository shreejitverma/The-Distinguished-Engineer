---
type: concept
track: [sde, distinguished]
level:
status: solid
last_reviewed:
sources:
  - "https://raw.githubusercontent.com/ksh93/ksh/dev/README.md"
  - "https://raw.githubusercontent.com/ksh93/ksh/dev/NEWS"
  - "https://raw.githubusercontent.com/ksh93/ksh/1.0/NEWS"
  - "https://raw.githubusercontent.com/ksh93/ksh/dev/src/cmd/ksh93/sh.1"
  - "https://github.com/ksh93/ksh/archive/refs/tags/v1.0.10.tar.gz"
  - "https://api.github.com/repos/ksh93/ksh/releases"
  - "https://raw.githubusercontent.com/ksh93/ksh/1.0/src/cmd/ksh93/SHOPT.sh"
  - "https://pubs.opengroup.org/onlinepubs/9799919799/utilities/V3_chap02.html"
  - "https://services.nvd.nist.gov/rest/json/cves/2.0?cveId=CVE-2019-14868"
  - "https://nvd.nist.gov/vuln/detail/CVE-2019-14868"
  - "https://raw.githubusercontent.com/ksh93/ksh/1.0/src/cmd/ksh93/sh.1"
  - "https://raw.githubusercontent.com/ksh93/ksh/dev/src/cmd/ksh93/sh/xec.c"
  - "https://api.github.com/repos/ksh93/ksh/tags"
---

# ksh93 Features

> [!summary] Claim
> ksh93 is a shell whose variables are objects with attributes and hooks (compound variables, types, disciplines, namerefs), whose subshells are virtual and cost a function call instead of a `fork`, and whose extensions are wide enough that "ksh93 syntax" must be treated as a different language from POSIX `sh`, with a version split (93u+ 2012 on macOS, 93u+m on Debian) that matters in production.

Part of [Zsh, Ksh, Dash, and Other Shells](README.md) in [Shell and Unix Engineering](../README.md).

## TL;DR

- Mechanism: every ksh93 variable is a `Namval_t` node with an attribute word and a chain of `Namfun_t` discipline hooks, and that one structure carries integers, floats, arrays, namerefs, compound variables, user types, and `.get`/`.set`/`.unset` callbacks.
- Rule: write portable scripts as POSIX `sh`, and use ksh93 features only in files that are run by `ksh93` on purpose, with a startup guard that fails loudly under any other shell.
- Trap: "ksh" names at least four different programs (ksh93u+ 2012, ksh93u+m, mksh, pdksh), and macOS `/bin/ksh` is the 2012 release, so `printf -v`, `${.sh.pid}`, and the 2021 arithmetic fixes are missing there.
- Portability fact: nothing outside ksh93 has `redirect`, `enum`, `typeset -T`, `compound`, or the filescan loop `while <file`, while `${ list;}` also exists in mksh and in bash 5.3 or later.
- When not to use it: for a new code base that must run on Linux containers, macOS, and BusyBox without a pinned interpreter, because ksh93u+m is not installed by default on any of them.

## Mental model

```mermaid
flowchart TD
  src["source text"] --> form{"which form?"}
  form -->|"command substitution<br/>with braces"| share["subshare<br/>sh.subshare = 1<br/>current environment"]
  form -->|"parentheses or<br/>dollar-parenthesis"| virt["virtual subshell<br/>same process<br/>state saved first"]
  form -->|"trailing ampersand"| real["real fork"]
  virt --> need{"needs its own<br/>process?"}
  need -->|"no"| undo["run in place<br/>then undo variable,<br/>cwd, trap, option changes"]
  need -->|"async, ulimit set,<br/>job control, interactive"| subfork["sh_subfork<br/>fork; child continues,<br/>parent longjmps back"]
  share --> keep["no undo<br/>assignments survive"]
  share -.->|"inside a virtual subshell"| subfork
```

A ksh93 script is parsed into a tree and run by `sh_exec`, and the three subshell-like forms diverge there.
A `${ list;}` runs as a "subshare": `sh_subshell` sets `sh.subshare` for it, so no state is saved and every assignment survives, which is the one thing a `$( )` cannot do.
A parenthesized list or a `$( )` runs as a virtual subshell in the same process, with the variable table, working directory, traps, and options saved so that they can be put back, and only a trailing `&` (or one of a few conditions such as setting a limit with `ulimit`) forces `sh_subfork` to turn the virtual subshell into a real child.
The dotted arrow is the one place where the cheap forms stop being cheap: a subshare started inside a virtual subshell forks first.

## How it works

### What "ksh93" means (as of 2026-11)

- ksh88 is the 1988 KornShell; the POSIX rationale says the `set -o` option "was adopted from the KornShell", that the description of `set -e` "is intended to match the behavior of the 1988 version of the KornShell", and that the `ERR` trap is a KornShell extension that POSIX allows but does not require (POSIX.1-2024 XCU 2.15 `set` and `trap` RATIONALE).
- ksh93 is the 1993 rewrite described in the AT&T description that the maintainers keep in their README, which names "The KornShell Command and Programming Language" by Bolsky and Korn (ISBN 0-13-182700-6) as its definition and says the goal is upward compatibility with the Bourne shell and conformance with IEEE P1003.2.
- 93u+ 2012-08-01 is the last stable AT&T release; the README says the 93u+m project started from it.
- ksh2020 was an AT&T-era refactoring of the unstable 93v- beta between 2017 and 2020 that the README calls ultimately unsuccessful and abandoned, with many critical bugs.
- ksh93u+m is the maintained fork (EPL 2.0 licensed; the 1.0.10 file headers read "Copyright (c) 2020-2024 Contributors to ksh 93u+m" and the `dev` branch headers read 2020-2026).
  Release 1.0.0 shipped 2022-08-01 and 1.0.10, the latest tag as of 2026-11-28, shipped 2024-08-01 (GitHub releases API; the 1.0 `NEWS` says it came "exactly two years after 1.0.0 and twelve years after 93u+").
- Feature work for the next series lives on the `dev` branch; its `NEWS` tags those entries `[v1.1]`, so a feature in the current manual that carries a `[v1.1]` tag is not in 1.0.10.
- Debian and Slackware package 93u+m as their ksh93 (README, as of late 2021); the vault's shell matrix confirms Debian 13 ships 93u+m 1.0.10.
- macOS `/bin/ksh` reports `Version AJM 93u+ 2012-08-01`, measured here on macOS 27.3 (arm64).
- mksh and the older pdksh are separate programs; [[mksh]] covers the MirBSD fork and [[Zsh-versus-POSIX]] covers zsh.

The practical consequence is a version split.
Behavior in this note is marked 93u+ (2012), 93u+m 1.0.10, or dev, and the lab branches on `lab_shell_version` for the same reason.

### Variables are objects

Every variable is a `Namval_t` node; its behavior is a chain of `Namfun_t` function tables, which ksh calls disciplines.
`nv_setdisc` attaches a named action (`get`, `getn`, `set`, `append`, `unset`, or a type-defined one) to a node, and `assign` in `nvdisc.c` is the hook that runs the user's `set` or `append` function around the real store (ksh93u+m-1.0.10 `src/cmd/ksh93/sh/nvdisc.c`, `nv_setdisc`, `assign`, `block_info`).
Inside a discipline, `.sh.name`, `.sh.subscript`, and `.sh.value` describe the variable and the value in flight, and assigning `.sh.value` in a `set` discipline changes what is stored (manual, "Discipline Functions").
The recursion guard is the `block_info` record: a reference to the variable inside its own discipline reads or writes the underlying value instead of calling the discipline again, which the lab proves with a `get` function that reads its own variable (`read 50` for `x=5`).

The same chain carries attributes.
`typeset -i` (integer, optional output base), `-E`, `-F`, `-X` (double precision floating point in scientific, fixed, and `%a` hexadecimal form), `-l` and `-u` (case mapping), `-L`, `-R`, `-Z` (justification and zero fill), `-n` (nameref), `-A` (associative), `-a` (indexed), `-C` (compound), `-b` (binary, held base64 encoded), `-S` (static or shared), `-r`, `-x`, and `-T` (type) all live in the attribute word, and `typeset -p NAME` re-emits them as input (manual, `typeset`).
The `integer`, `float`, `nameref`, and `compound` commands are the same `typeset` options under another name; in 93u+ 2012 several of them are predefined aliases, so `command -v compound` fails there while `compound c=(x=1)` works (measured here: the lab's `gate` probe prints `compound=no` for 2012 and `compound=yes` for 1.0.10).

### Compound variables, types, and namerefs

A compound variable is a variable with named children: `compound c=(x=1 y=2 typeset -i n=3)` creates `c.x`, `c.y`, `c.n`, and `c.z=9` adds one later.
Assigning one compound variable to another copies it, which the lab shows (`d=c` then `d.x=changed` leaves `c.x` unchanged).
`print -C c` prints the compound on one line and `print -v c` prints it as a multi-line block (manual, `print`).

`typeset -T Counter_t=( integer n=0; function inc { (( _.n++ )); } )` defines a type.
The type name becomes a declaration builtin, instances copy the members (except `-S` members, which are shared), members marked `-r` with no default become required constructor arguments, and `_` inside a method is the instance (manual, "Type Variables").
`nv_mktype` in `nvtype.c` builds the type from the compound assignment and `nv_settype` attaches it to an instance (ksh93u+m-1.0.10 `src/cmd/ksh93/sh/nvtype.c`, `nv_mktype`, `nv_settype`).
Two instances do not share data: the lab calls `a.inc` twice and `b.inc` once and gets `2 1`.
`enum Color=(red green blue)` creates a type whose values are the listed words and whose arithmetic value is the index (manual, `enum`; measured: `Color c=green; print $((c))` gives `1` on 2012).

A nameref (`nameref r=$1`, the same as `typeset -n r=$1`) is a variable whose value names another variable.
It is also the sanctioned hole in static scoping: a function declared with the `function` keyword cannot see its caller's locals, but a nameref that is bound to a name passed as an argument can reach one.
The manual is explicit that the binding must happen in the declaring command (`typeset -n ref=$1`), because `typeset -n ref; ref=$1` or `typeset foo=$1; typeset -n ref=foo` do not cross the static scoping barrier.
The lab's `nameref` probe proves the effect: the callee changes the caller's local `v` to `changed` and the global `v` stays `global`.
See [[Namerefs-and-Dynamic-Scope]] for the bash comparison.

### Two kinds of function

POSIX defines only `fname ( ) compound-command` (POSIX.1-2024 XCU 2.9.5) and says an implementation may allow other characters in a function name as an extension, which is the permission that ksh93 uses for names such as `.sh.math.name` and `x.get`.
ksh93 has a second form, `function name { ...; }`, and the two differ (manual, "Functions"; xec.c `sh_funct`):

- A `function name` function has its own variable scope: `typeset` creates locals, they are not visible to functions it calls that were also declared with the `function` keyword (static scoping), changes to shell options are local to the call, `errexit` is turned off inside it, and traps set by the caller are reset to their defaults inside it.
- A `name()` function runs in the caller's environment: it shares variables, options, and traps, and an error in it aborts the script.
- A `function name` function can be called with `.` to get the `name()` behavior.

The lab's `scope` probe shows the asymmetry in one script: `a` (a `function`) sets a local `v` and calls `b` (a `function`) and `c` (a `name()`), and the output is `b:global` and `c:a_local`.
The `errexit` rule is observable too: under `set -o errexit`, a `false` inside `function f` does not exit the shell and the next line runs, while the same `false` inside `g() { ...; }` exits the shell at once (measured here on both 93u+ 2012 and 93u+m 1.0.10 with `set -o errexit; function f { false; print after_f; }; f; g() { false; print after_g; }; g; print end`, which prints only `after_f` and exits 1).

### Subshells: virtual, forked, and shared

The manual says a subshell of a non-interactive shell may share its parent's process, a "virtual subshell", and that subshells are virtual "unless or until something (such as asynchronous execution, or an attempt to set a process limit using the ulimit built-in command, or job control requiring the subshell to start a new process group, or other implementation- or system-defined requirements) makes it necessary to fork(2) it".
In `subshell.c`, `sh_subshell` saves the state it must restore (options, traps, working directory through a file descriptor, variable table changes) and runs the tree with `sh_exec`; `sh_subfork` is the escape hatch, and its header comment says it "creates a temp file if necessary, then forks a virtual subshell into a real subshell" where the parent longjmps back to `sh_subshell` and the child continues (ksh93u+m-1.0.10 `src/cmd/ksh93/sh/subshell.c`, `sh_subshell`, `sh_subfork`).
Two cases force a fork in the source: `b_ulimit` calls `sh_subfork` when a limit is being set inside a subshell (`src/cmd/ksh93/bltins/ulimit.c`, `b_ulimit`) (on Debian 13 with 1.0.10, a subshell running `ulimit -t unlimited` had `${.sh.pid}` different from `$$` and an external child whose `$PPID` was the subshell, so it forked), and an interactive shell forks any non-command-substitution subshell because virtual subshells are not safe to suspend.

`${ list;}` (a command substitution in braces) is the third form.
`comsubst` in `macro.c` documents its `type` argument as `1 for $(...) or 2 for ${ subshare; }`, `sh_subshell` sets `sh.subshare = comsub==2`, and a subshare runs without the save and restore, so `y=${ x=2; echo hi;}` leaves `x` at 2 and costs no fork (ksh93u+m-1.0.10 `src/cmd/ksh93/sh/macro.c`, `comsubst`; `subshell.c`, `sh_subshell`).
The lab proves the difference with `x=1`: `${ x=2; echo hi;}` gives `x=2 y=hi` and `$( x=2; echo hi )` gives `x=1 y=hi`.
The source carries one caveat: `comsubst` calls `sh_subfork` when a `type==2` expansion happens inside a virtual subshell ("subshares within virtual subshells are broken, so fork first"), so `${ ;}` inside `( )` loses the speed advantage.
bash 5.3 added a `${ list; }` form and mksh has one too; the lab shows bash 5.3.15 printing `funsub x=2 y=hi` and bash 3.2.57 and zsh reporting `UNSUPPORTED`.

`$(<file)` is the other special case: `comsubst` recognizes a command substitution whose command is only a redirection and reads the file without forking (manual: "The command substitution `$(cat file)` can be replaced by the equivalent but faster `$(<file)`"; macro.c comment "special case `$(<file)` and `$(<#file)`").
`${.sh.pid}` is the PID of the current process, unlike `$$`, which names the main shell (manual); it appeared in u+m on 2020-08-06 (NEWS), so it is absent from 2012.
Do not build logic on it: the manual itself says its value should not be counted on to remain the same from one command to the next (see Pitfalls).
The lab measures process identity from outside instead: an external child prints its `$PPID`, which equals `$$` in a virtual subshell and differs in an asynchronous one, on both ksh93 versions.

### The filescan loop

`while <file; do ...; done` is not a loop over a command; it is a ksh93 construct.
`sh_exec` in `xec.c` recognizes it when the `while` condition is one simple command with no name, no arguments, no assignments, exactly one redirection, and that redirection is not `>` or `>>`, and when the `posix` option is off (ksh93u+m-1.0.10 `src/cmd/ksh93/sh/xec.c`, `sh_exec`, comment "Recognize filescan loop for a lone input redirection following 'while'").
It then opens the stream and reads it with `sfgetr`, one line per iteration, sets `$REPLY` to the line and splits the fields into the positional parameters, and redirects the body's standard input from `/dev/null` (manual, "Commands").
The lab's `filescan` probe reads `one two three` and prints `[one two three] [one] [two] [3]`.
I also confirmed on 1.0.10 that a `/bin/cat` in the body reads nothing, because its stdin is `/dev/null`.
With `-o posix` the same text is a plain null command that always succeeds, so the loop never ends by itself; I measured 5 iterations before a `break` on 1.0.10 (`ksh -o posix -c 'n=0; while <f.txt; do n=$((n+1)); [ $n -ge 5 ] && break; done; print n=$n'` prints `n=5`).

### Parameter expansion and patterns

ksh93 has the POSIX operators (`${v:-w}`, `${v#p}`, `${v%p}`, `${#v}`) plus a set that bash later copied, and a few that only ksh93 has:

- `${v/pat/str}`, `${v//pat/str}`, `${v/#pat/str}`, `${v/%pat/str}` replace, and `\n` in `str` is the n-th subpattern match.
- `${v:off:len}` takes a substring and a negative offset needs a leading blank.
- `${!v}` is the name a nameref points at, `${!a[@]}` lists subscripts, and `${!prefix@}` lists variable names that start with `prefix`.
- `${#a[@]}` counts elements, and `${@v}` expands to the type name or attributes of `v` (ksh93 only).
- `${v^^}` and `${v,,}` case modification came in dev (`[v1.1]`, 2025-04) and are not in 1.0.10.
- `.sh.match` is an indexed array that `[[ ... == ... ]]`, `#`, `%`, and `/` expansions fill with the match and its sub-matches; for `//` it is two-dimensional.

Patterns are the extended patterns (`?(p)`, `*(p)`, `+(p)`, `@(p)`, `!(p)`, plus `{n}(p)` and `{m,n}(p)` repeats) with no `extglob` switch to turn on, `&` inside a pattern list for "and", a `-` before the `(` for the shortest match, `~(options:pattern)` prefixes that switch the dialect (`E` extended regular expression, `F` fixed string, `G` basic regular expression, `X` augmented regular expression, `P` a partial Perl dialect, `K` the default shell pattern, `i` case-insensitive, `N` an empty result when a glob matches nothing), and `%(..)` balanced-delimiter patterns (manual, "Pathname Expansion").
`[[ x =~ ere ]]` is the same as `[[ x == ~(E)ere ]]`, and the lab-adjacent check `[[ foo.tar.gz == ~(E)^foo\.(tar)\.(gz)$ ]]` filled `.sh.match` with `foo.tar.gz tar gz` (measured on 2012).
Field-split results are scanned only for `*`, `?`, and `[`, so a pattern with parentheses in a variable does not glob unless `-o globex` is on (the manual and the `[v1.1]` NEWS entry; `globex` is not in 1.0.10).
Extended patterns are ordinary pattern syntax in ksh93, which is why `case $x in @(abc|def)) ...` works with no option; compare [[Extended-Globbing]] for the bash switch.

### Arithmetic

The shell evaluates arithmetic in `double` or, where the platform has it, `long double`, but uses integer operations when a value fits a `long` (manual, "Arithmetic Evaluation").
It adds `**` (higher precedence than `*`, left associative), constants of the form `base#n` for bases 2 through 64, the `inf` and `nan` constants (off in `posix` mode), the C math library (`sqrt`, `pow`, `log2`, and the rest of the list in the manual), and user-defined arithmetic functions written as `function .sh.math.name x y { ...; }` with up to three arguments.
Hand-checked in the lab: `2**10` is 1024, `16#ff` is 255, `36#zz` is 1295, `7/2` is 3 and `7/2.0` is 3.5, so integer division survives and a float operand switches the whole operation to floating point.
`typeset -E3 e=3.14159` prints `3.14` and `typeset -i2 b=10` prints `2#1010` (measured on 2012).

Leading zeros are the version trap.
Before 2021-11-16 93u+ treated a leading zero as octal in some contexts and not others; since that NEWS entry 93u+m treats it as decimal everywhere unless `-o posix` is set.
The lab proves both: with `m=010`, `$(( m + 1 ))` is 11 on both versions, and the literal `$(( 010 + 1 ))` is 9 on 93u+ 2012 and 11 on 93u+m 1.0.10.
That split exists nowhere else in the matrix: in bash and dash `m=010; $((m + 1))` is 9, and zsh and ksh93 give 11 (measured in the shell matrix); mksh R59 also gives 11, and `zsh --emulate sh`, posh 0.14.1, yash 2.58.1, and BusyBox 1.37.0 ash give 9 (measured in the Debian 13 and Alpine 3.22 images).
Results that do not fit a 64-bit integer are not integers any more, and what you get depends on the width of the platform's `long double`: on macOS arm64, where `long double` is the same as `double`, both ksh93 builds print `9223372036854775807` for `$(( 9223372036854775807 + 1 ))` and `$(( 2**63 ))` and `1.84467440737096e+19` for `$(( 2**64 ))`, while 93u+m 1.0.10 on Debian 13 aarch64, whose `long double` is 128 bits wide, prints the exact `9223372036854775808`, `9223372036854775808`, and `18446744073709551616` (measured here on both).

### Input and output

- `print` is the native output command, with `-r`, `-n`, `-u FD`, `-p` (the coprocess), `-f FORMAT`, `-s` (history), `-v`, and `-C`; unlike `printf` it parses leading `-` arguments as options, so a negative number is an option (see Pitfalls).
- `printf` adds `%q` (shell quoting, which prints `$'it\'s'` for `it's` on both builds here), `%b`, `%H`, `%P`/`%R` (convert between regular expression and shell pattern), `%(date-format)T`, `%Z`, and number grouping flags; `printf -v NAME` assigns without a subshell and arrived in u+m on 2021-11-18, so 2012 rejects it (measured: "printf: -v: unknown option").
- `read` has `-A` (array), `-d DELIM` (an empty delimiter means NUL), `-n` and `-N` (byte counts), `-S` (CSV rules), `-t` (timeout), `-u FD`, and `-C` (compound); see [[The-read-Builtin]].
- Redirections: `{var}>file` allocates a file descriptor of 10 or more and stores the number in `var` (measured: fd 12 on 2012), `>;file` writes to a temporary file and renames it on success, `<>;file` truncates at the end offset, `<#((expr))` seeks by an arithmetic expression, `<#pattern` seeks to the next matching line, `<<<` is the here-string, and `&>file` and `&>>file` are shorthands that `posix` mode turns off.
- `/dev/tcp/HOST/PORT`, `/dev/udp/HOST/PORT`, and `/dev/sctp/HOST/PORT` are opened by the shell as sockets (manual, "Input/Output").
- File descriptors above 2 that `redirect` or `exec` open are close-on-exec by default and are inherited by commands only if explicitly redirected (`4>&4`) or when `posix` is on, which matches the safe default in [[Close-on-Exec-and-Descriptor-Inheritance]].
- `|&` starts a coprocess, `print -p` writes to it, `read -p` reads from it, and the only way to give it end of file is `redirect 3>&p 3>&-` (manual, "Co-processes"; see [[Coprocesses]]); the 2012 build ran `cat |&; print -p ping; read -p line` correctly.

### Execution, builtins, and signals

- Command lookup is special builtins, then functions, then regular builtins, then the `PATH` and `FPATH` search; a directory in `FPATH` autoloads a function from a file of the same name, and a `.paths` file in a `PATH` directory can add `FPATH` and plug-in libraries (manual, "Execution").
- Path-bound builtins make `/opt/ast/bin/cat` and similar paths resolve to builtins even though the directory does not exist.
  `builtin` with no arguments lists them: on 93u+ 2012 the set includes `/opt/ast/bin/chmod`, `cmp`, `head`, `mkdir`, `uname`, and `wc`, and on 1.0.10 it includes `/opt/ast/bin/cp`, `ln`, `mktemp`, and `mv`; both include `basename`, `cat`, `cut`, `dirname`, and `getconf`.
  With `/opt/ast/bin` first in `PATH`, `whence -v cat` printed "cat is a shell builtin version of /opt/ast/bin/cat" on 1.0.10 (measured).
  `SHOPT ALL_LIBCMD=0` in `SHOPT.sh` is the build switch that limits the set (ksh93u+m `SHOPT.sh`).
- Builtins document themselves: `--man`, `--help`, and `-?` print the command's own manual page, usage, or synopsis, on standard error.
- `getconf`, `sleep`, `kill`, `trap -l` (dev), and `ulimit` are builtins, and `ulimit` has options that other shells lack (`-k` kqueues, `-P` pseudo-terminals, `-R` real-time microseconds in the 1.0 series NEWS).
- A child killed by a signal reports `256 + signal` in `$?` (`SH_EXITSIG 0400` in `include/shell.h`), so `SIGTERM` is 271; the lab proves 271 with a background `/bin/sleep`, and the matrix lists the contrasting values (143 in most shells, 399 in yash, which reports 384 + N).
- `trap` handlers for `ERR` and `DEBUG` are supported, `KEYBD` is a ksh93 trap for the interactive line editor that sees `.sh.edchar` and `.sh.edtext` (manual, `.sh.edchar`), and a trap on `EXIT` set inside a `function` runs in the caller's environment when the function ends (manual, "Functions"; see [[Traps-and-EXIT]]).
- `JOBMAX` caps running background jobs, and `pipefail` makes a pipeline wait for every stage and return the status of the last stage that failed.
- In 1.0.10 pipeline stages are connected with `socketpair(2)` unless `-o posix` is on, and a writer whose reader is gone can fail with `ECONNRESET` instead of `EPIPE` (shell matrix measurement).
  The `dev` and `1.0` branches both replaced this with `pipe(2)` on 2026-10-30 and removed the `socketpair(2)` method (both `NEWS` files), but no release has that change as of 2026-11-28, so 1.0.10 does not; see [[SIGPIPE-and-EPIPE]].

### Invocation, startup, and POSIX mode

- A shell started as `sh` or `rsh`, with `-o posix`, or with `--posix` runs in POSIX mode; there it turns `braceexpand` off and `letoctal` on, disables `&>`, the filescan loop, `Inf` and `NaN`, and the special handling of repeated whitespace in `IFS`, and keeps `redirect`/`exec` descriptors open across `exec` (manual, `set -o posix`).
  The option does not exist in 93u+ 2012: `set -o posix` there fails with "bad option(s)", which the lab asserts.
- A login shell reads `/etc/profile` and `$HOME/.profile`; an interactive shell then reads the file named by `ENV`, default `$HOME/.kshrc` (manual, "Invocation"); the build-time option `SHOPT_SYSRC` controls whether `/etc/ksh.kshrc` is sourced, and 1.0.10's `SHOPT.sh` leaves it empty.
- A script that is found by `PATH` search must be executable, and its setuid and setgid bits are ignored (manual, "Invocation"); see [[setuid-and-Interpreted-Scripts]].
- `rksh`, or `ksh -r`, is the restricted shell; see [[Restricted-Shells]].
- `shcomp` is the companion tool that compiles a script to a binary form that `ksh` runs (README: `ksh` and `shcomp` are what `bin/package install` installs by default).

### What this note leaves to siblings

- Interactive line editing (emacs, vi, `KEYBD`), history (`hist`, `HISTFILE`), and prompts are interactive features that [[Shell-Landscape-What-Runs-Where]] and the vault's interactive-environment notes cover.
- Zsh, mksh, dash, posh, yash, BusyBox ash, and PowerShell have their own notes: [[Zsh-versus-POSIX]], [[mksh]], [[Dash-and-Bashisms]], [[Strict-POSIX-Shells-posh-and-yash]], [[Choosing-a-Shell]].
- `namespace` blocks exist (`SHOPT_NAMESPACE=1`) and prefix variable and function names with `.name.`; they are rare in practice and are not exercised by the lab.

## Numbers and limits

Measured rows come from two environments on arm64: the macOS 27.3 host (Apple M3 Pro) with ksh93u+ 2012 (`/bin/ksh`), bash 5.3.15, and Homebrew dash, and the `vault-shell-matrix:debian` container (Debian 13, 12 CPUs) with ksh93u+m 1.0.10, bash 5.2.37, and dash 0.5.12-12.
The two environments are not comparable with each other; compare shells only within one column.

| Quantity | Value | Source |
|---|---|---|
| Maximum indexed-array subscript, 93u+ 2012 and 93u+m 1.0.10 | 4,194,303 (`2^22 - 1`); `a[4194304]=1` fails with "subscript out of range" | measured here, and on Debian 13's 1.0.10; the `dev` and `1.0` branches raised it to 2,147,483,647 (`INT_MAX`) on 2026-11-21 (dev and 1.0 `NEWS`), not in a release as of 2026-11-28 |
| Arithmetic bases | 2 through 64, `base#n`; digits above 9 are lowercase letters, uppercase letters, `@`, `_` | manual, "Arithmetic Evaluation" |
| Integer overflow in `$(( ))` | macOS arm64: `9223372036854775807 + 1` and `2**63` print `9223372036854775807`, `2**64` prints `1.84467440737096e+19`; Debian 13 aarch64 (128-bit `long double`): `9223372036854775808`, `9223372036854775808`, `18446744073709551616` | measured here, both ksh93 builds on macOS and 1.0.10 on Debian |
| `RANDOM` range | 0 through 32767, never the same value twice in a row | manual, `RANDOM` |
| `SRANDOM` range | 0 through 4294967295 | manual; `[v1.1]`, not in 1.0.10 |
| Default `HISTSIZE` | 512 commands | manual, "Command Re-entry" |
| Default `MAILCHECK` | 600 seconds | manual, `MAILCHECK` |
| `TMOUT` grace period | 60 seconds after the warning in an interactive shell | manual, `TMOUT` |
| Exit status of a command killed by `SIGTERM` | 271 (256 + 15) | measured by the lab (`status` probe); `SH_EXITSIG 0400` in `include/shell.h` |
| 5,000 iterations of `( : )`, best of 3 (macOS host / Debian container) | ksh93u+ 2012 0.07 s, bash 4.07 s, dash 3.75 s / ksh93u+m 1.0.10 0.01 s, bash 1.64 s, dash 1.09 s | measured 2026-11-29, one machine, wall clock, noisy |
| 5,000 iterations of `x=$(:)`, best of 3 | ksh93u+ 2012 0.07 s, bash 4.28 s, dash 4.21 s / ksh93u+m 1.0.10 0.01 s, bash 1.72 s, dash 0.96 s | same |
| 5,000 iterations of `( : ) & wait`, best of 3 | ksh93u+ 2012 4.35 s, bash 4.33 s, dash 3.60 s / ksh93u+m 1.0.10 3.23 s, bash 2.36 s, dash 1.15 s | same: a real fork costs the same order of magnitude everywhere |
| 5,000 iterations of `/usr/bin/true`, best of 3 | ksh93u+ 2012 9.62 s, bash 10.65 s, dash 12.53 s / ksh93u+m 1.0.10 1.85 s, bash 2.55 s, dash 1.74 s | same: fork plus exec; the spread between shells is noise at this sample size |

The subshell rows are the number that justifies ksh93: a virtual subshell cost about 14 microseconds on the macOS host (0.07 s over 5,000 iterations) and about 2 microseconds on Debian (0.01 s), while bash and dash paid about 0.8 milliseconds per `fork` on the host and 0.2 to 0.3 milliseconds on Debian.
A single run on a laptop is an order-of-magnitude statement, not a benchmark; the lab does not assert any timing.

## Portability

Legend: M = measured by the lab or by a command run by hand, on the macOS host or, for mksh R59, yash 2.58.1, posh 0.14.1, BusyBox 1.37.0 ash, and Debian's 1.0.10, in the Debian 13 and Alpine 3.22 images; S = stated by a cited source; every cell is one or the other.

| Feature | POSIX sh | bash 3.2 (macOS) | bash 5.3 | zsh native | zsh as sh | dash | ksh93u+ 2012 | ksh93u+m 1.0.10 | mksh | yash | posh | BusyBox ash |
|---|---|---|---|---|---|---|---|---|---|---|---|---|
| `redirect` and `enum` builtins | not defined (S: XCU 2.15 lists the special built-ins) | no (M) | no (M) | no (M) | no (M) | no (M) | yes (M) | yes (M) | no (M) | no (M) | no (M) | no (M) |
| `compound` found by `command -v` | no | no (M) | no (M) | no (M) | no (M) | no (M) | no, only an alias (M) | yes (M) | no (M) | no (M) | no (M) | no (M) |
| `print` builtin | not defined | no (M) | no (M) | yes (M) | yes (M) | no (M) | yes (M) | yes (M) | yes (M) | no (M) | no (M) | no (M) |
| `${ list;}` runs in the current shell | no (S: XCU 2.6.3 defines only `$(` and backquotes) | no (M) | yes (M) | no (M) | no (M) | no (M) | yes (M) | yes (M) | yes (M) | no (M) | no (M) | no (M) |
| Arithmetic subscript read from a variable runs a command substitution | not defined | yes (M) | yes (M) | yes (M) | yes (M) | no arrays (M) | yes (M) | no, blocked (M) | yes (M) | no, blocked (M) | no arrays (M) | no arrays (M) |
| Status of a child killed by `SIGTERM` | convention 128+N | 128+N (S: shell matrix) | 128+N (S) | 128+N (S) | 128+N (S) | 128+N (S) | 271 (M) | 271 (M) | 128+N (S) | 384+N (S) | 128+N (S) | 128+N (S) |
| `m=010; $((m+1))` | not defined | 9 (S: shell matrix) | 9 (S) | 11 (S) | 9 (M) | 9 (S) | 11 (M) | 11 (M) | 11 (M) | 9 (M) | 9 (M) | 9 (M) |
| `printf -v NAME` | not defined | yes (M) | yes (M) | yes (M) | yes (M) | no (M) | no (M) | yes (M) | no, `printf` is not a builtin (M) | no (M) | no (M) | no (M) |
| Pipeline stages are connected by | a pipe (S: NEWS 2022-06-09 says the standard requires it) | a pipe (M) | a pipe (M) | a pipe (M) | a pipe (M) | a pipe (M) | a pipe on macOS (M) | `socketpair(2)` unless `-o posix` (M on Debian; NEWS) | a pipe (M) | a pipe (M) | a pipe (M) | a pipe (M) |

Facts that are version-bound or single-shell, so a table cell would mislead:

- Types, compound variables, disciplines, and the filescan loop exist only in ksh93: every probe that uses them stops with `UNSUPPORTED` and status 3 when `redirect` is not a command, which the lab asserts for bash, zsh, `zsh --emulate sh`, dash, yash, busybox, posh, and mksh (M: the `gate` probe reports `redirect=no` in each).
  The lab does not probe `typeset -T` itself in other shells, and zsh has a different `typeset -T`.
- `set -o posix` with ksh93's effects (brace expansion off, `letoctal` on) exists in 93u+m and is absent from 93u+ 2012, where `set -o posix` fails with "bad option(s)" (M).
  bash and yash have their own POSIX modes; see [[Bash-POSIX-Mode]].
- A literal `$((010 + 1))` is 9 on 93u+ 2012 and 11 on 93u+m 1.0.10 (M); the other shells were not probed.
- In `$'...'`, 93u+ and 1.0.10 read more than two hexadecimal digits after `\x` as one code point, while the dev manual limits `\xNN` to two digits (NEWS `[v1.1]`, 2024); the shell matrix measured the same split between ksh93 and bash, zsh, yash, and BusyBox, which stop at two.
- `function name { }` is statically scoped and `name()` shares the caller's environment in ksh93 only; POSIX defines only `fname ( ) compound-command` (XCU 2.9.5) and allows extra name characters as an extension.
- Features that the dev manual shows but 1.0.10 lacks (`NEWS` `[v1.1]`): `;;&` in `case`, `${v^^}` and `${v,,}` case modification, `SRANDOM`, `-o globex`, `grep` as a path-bound builtin, and `&>>`.
- A signalled foreground job is reported as `256 + N` by ksh93, `128 + N` by most shells, and `384 + N` by yash (shell matrix).

Utilities that ksh93 can override:

| Utility | GNU | BSD and macOS | BusyBox | uutils | ksh93u+m with `/opt/ast/bin` first in `PATH` |
|---|---|---|---|---|---|
| `cat`, `cut`, `mv`, `cp`, `getconf`, `basename`, `dirname` | the coreutils binary | the BSD binary | the applet | the Rust binary | a libcmd builtin; `whence -v cat` says "shell builtin version of /opt/ast/bin/cat" and `cat --version` names `(ksh 93u+m) 2022-08-30` (M, host build and Debian 13) |

Read the tables with three cautions.
First, the mksh, yash, posh, and BusyBox cells were measured in containers (Debian 13 and Alpine 3.22, aarch64), not on the macOS host, and the pipe cell for 1.0.10 comes from Linux, where `/proc/self/fd/1` in a pipeline stage reads `socket:[...]`.
Second, "no (M)" for bash and zsh means the `command -v` probe failed, not that the shell lacks an equivalent: bash has `typeset -n` and `declare -A`, and zsh has `print`, `float`, and `integer`.
Third, 1.0.10 is the last release as of 2026-11-28; the dev branch is ahead of it.

## Worked example

The lab is [lab](../labs/06-ksh93-features/).
`ksh93-demo.sh` is a portable launcher around ksh93 code in a quoted `eval` string, so the file parses in any shell and the guard stops every shell but ksh93.
Real code:

```sh
#!/bin/sh
# ksh93-demo: a type, a compound variable, a nameref, a discipline, ${ list;} and a filescan loop.
# The ksh93 code sits in a quoted eval string so that a shell without these features, and every
# formatter and linter, can still read this file; it prints UNSUPPORTED and exits 3 outside ksh93.
# Usage: ksh93 ksh93-demo.sh FILE      FILE holds "name quantity unit-price" lines.

if ! command -v redirect >/dev/null 2>&1; then
  echo UNSUPPORTED
  exit 3
fi
# shellcheck disable=SC2034 # read by the ksh93 code in the eval string below
file=$1

eval '
  # A type: data members, a method, and a set discipline that clamps negative quantities.
  typeset -T Item_t=(
    typeset name
    integer qty=0
    float price=0
    function total { print -- $((_.qty * _.price)); }
    function qty.set { ((.sh.value < 0)) && .sh.value=0; }
  )

  # A nameref: the caller passes the NAME of the variable that receives the result.
  function sum_into {
    nameref out=$1
    typeset -i n
    for n in "${@:2}"; do ((out += n)); done
  }

  # ${ list;} runs in the current shell, so it can update state without a fork.
  count=0
  last=${
    count=$((count + 1))
    print -- "set from funsub"
  }

  Item_t it
  compound report=(integer lines=0 float value=0)
  typeset -A seen
  while <"$file"; do
    # In the loop body $REPLY is the line and $1 $2 $3 are its fields.
    it.name=$1 it.qty=$2 it.price=$3
    ((report.lines++))
    ((report.value += $(it.total)))
    seen[${it.name}]=${it.qty}
    print -- "${it.name} qty=${it.qty} total=$(it.total)"
  done
  sum_into grand 1 2 3
  print -- "lines=${report.lines} value=${report.value} grand=$grand"
  print -- "distinct=${#seen[@]}"
  print -- "funsub: count=$count last=$last"
'
```

Run it on a three-line inventory (`widget 3 2.5`, `gadget -4 10`, `bolt 10 0.25`).
Output captured from real runs, identical on ksh93u+ 2012 and ksh93u+m 1.0.10:

```text
widget qty=3 total=7.5
gadget qty=0 total=0
bolt qty=10 total=2.5
lines=3 value=9 grand=6
distinct=3
funsub: count=1 last=set from funsub
```

The `gadget` line shows the `qty.set` discipline clamping `-4` to `0` before the method runs.
Under bash, zsh, and dash the same file prints `UNSUPPORTED` and exits 3.

`ksh93-probe.sh MODE` runs one feature per mode, and the bats file asserts each mode per shell family.
Captured probe output (identical on both ksh93 builds unless noted):

```text
compound:   1 2 3 9 / 1 changed 2
type:       2 1
nameref:    changed / global
scope:      b:global / c:a_local
discipline: set x=5 / read 50 / unset x
filescan:   [one two three] [one] [two] [3] / [four five] [four] [five] [2]
subshell:   x=1 / virtual=same / async=differ
arith:      1024 255 1295 3 3.5 / var=11 literal=9 (2012) or literal=11 (1.0.10)
status:     271
posix:      "set: posix: bad option(s)" (2012) or: a b / {a,b} / braceexpand=off / letoctal=on (1.0.10)
injection:  executed (2012, bash 3.2, bash 5.3, zsh, mksh) or blocked (1.0.10, yash) or NOARRAY (dash, posh, BusyBox)
funsub:     funsub x=2 y=hi / comsub x=1 y=hi (ksh93, mksh, bash 5.3) or UNSUPPORTED / comsub x=1 y=hi
```

The bats file passed all 14 tests under ksh93u+ 2012, ksh93u+m 1.0.10 (my build), bash 5.3.15, bash 3.2.57, zsh, `zsh --emulate sh`, and dash on this machine.
mksh, yash, posh, and BusyBox ash were not installed on the host; running the probe's `gate`, `funsub`, and `injection` modes under them in the Debian 13 and Alpine 3.22 images gave the outputs above, and Debian's 1.0.10 printed every ksh93 line above, so the full bats run under those shells is left to the shell matrix.

## Pitfalls

> [!warning] Assuming macOS `/bin/ksh` is the maintained ksh
> Trigger: a script that uses `printf -v`, `${.sh.pid}`, or relies on the 2021 arithmetic rules, run on a Mac.
> Symptom: `printf: -v: unknown option`, an empty `${.sh.pid}`, and `$((010 + 1))` printing 9 instead of 11 (all measured on 93u+ 2012).
> Fix: print `${.sh.version}` in a startup guard and refuse to run on a version older than the one you tested; install 93u+m and call it by absolute path.

> [!warning] Command injection through an arithmetic subscript (fixed 2021-03-04) or an imported numeric variable (CVE-2019-14868)
> Trigger: an attacker controls the value of a variable that ksh93u+ evaluates arithmetically, for example `i='a[$(cmd)]'` and then `$(( i ))`, or an exported environment variable that the shell imports as a number.
> Symptom: the lab's `injection` probe (the subscript form) creates its marker file on 93u+ 2012, bash 3.2, bash 5.3, zsh, `zsh --emulate sh`, and mksh, and does not on 93u+m 1.0.10 or yash; the u+m NEWS entry for 2021-03-04 says it "Fixed an arbitrary command execution vulnerability that occurred when parsing the subscripts of arrays within arithmetic commands and expansion".
> The environment form is the CVE: NVD describes CVE-2019-14868 as "In ksh version 20120801, a flaw was found in the way it evaluates certain environment variables" allowing "shell commands" to run, and the u+m NEWS entry for 2020-05-21 says imported numeric environment variables may no longer contain expressions.
> Fix: validate with `case $v in *[!0-9]*) exit 1;; esac` before any arithmetic; never `export` a value that came from a client into a shell that evaluates it; upgrade past both fixes (every 93u+m release from 1.0.0 has them).

> [!warning] `print` treats a negative number as an option
> Trigger: `print $((1<<63))`, or any `print` whose first argument starts with `-`.
> Symptom: one error per digit, "print: -9: unknown option" and a usage message (measured on both builds).
> Fix: `print -- "$n"`, or `printf '%s\n' "$n"`, which is also the portable spelling.

> [!warning] The filescan loop changes `$1`, stdin, and meaning under `posix`
> Trigger: reusing `$1` after `while <file` expecting your own arguments, calling a command that reads stdin inside the body, or setting `-o posix` (or running as `sh`).
> Symptom: positional parameters hold the line's fields in the body, a `/bin/cat` in the body reads nothing, and in `posix` mode the `<file` is an always-succeeding null command, so the loop never ends (5 iterations before `break` on 1.0.10).
> Fix: save arguments first (`file=$1`), pass stdin explicitly (`/bin/cat <&3`), and use `while IFS= read -r line` in code that must run under `posix` mode or other shells.

> [!warning] `name()` and `function name` are different languages
> Trigger: porting a ksh93 function between the two forms, or calling a `name()` function from a `function` and expecting isolation.
> Symptom: `typeset v=...` in a `name()` function changes the global `v`; a `false` inside a `function` does not trip `set -e`, and inside a `name()` function it exits the shell silently (measured on both builds).
> Fix: use `function name` when you want locals, use `name()` when the code must also run under POSIX `sh`, and never mix the two in one library.

> [!warning] Inside `( )`, `${ list;}` forks
> Trigger: using the brace form of command substitution in a loop inside a virtual subshell for speed.
> Symptom: the per-call cost jumps from microseconds to a fork, because `comsubst` forks first ("subshares within virtual subshells are broken, so fork first").
> Fix: measure; hoist the expansion out of the subshell or avoid the subshell.

> [!warning] `${.sh.pid}` is not a reliable identity
> Trigger: using `${.sh.pid}` to detect that a subshell has forked, as the manual suggests with `ulimit -t unlimited 2>/dev/null`.
> Symptom: the manual says the value should not be relied on to stay the same from one command to the next, and the fork it detects is an implementation detail; on Debian 13 with 1.0.10, `ulimit -t unlimited` inside a subshell did fork (`${.sh.pid}` differed from `$$`).
> Fix: observe identity from outside, for example an external child's `$PPID`, as the lab does.

> [!warning] Exit status above 255
> Trigger: `[ "$?" -eq 143 ]` after a killed job, written for bash.
> Symptom: ksh93 reports 271 for the same event, and yash reports 399 (384 + 15).
> Fix: test `[ "$?" -gt 128 ]` and map with `kill -l`, or use `trap` and `wait` structurally (see [[Exit-Status-and-Wait-Status]]).

> [!warning] Associative array order and `typeset -p` formats
> Trigger: printing `${!a[@]}` and diffing the output, or parsing `typeset -p`.
> Symptom: the order is unspecified (the manual says so for substring offsets; the measured order here was `bolt gadget widget` for keys inserted `widget gadget bolt`), and the declaration text differs between releases (`typeset -C c=(a=1)`, `typeset -l -i n=2` in a type on 2012).
> Fix: sort the keys explicitly and treat `typeset -p` as a same-version round trip only.

> [!warning] Shell bugs that live in one release
> Trigger: running a script on exactly 1.0.10.
> Symptom: `"$*"` with `IFS=` and an empty positional parameter inserts a backslash, for example `a\b\c` for `set -- a '' b '' c` (introduced 2022-07-28, fixed 2025-03-21 per `NEWS`, still in 1.0.10 per the shell matrix).
> Fix: use `"$@"` or join with an explicit separator; test on the exact version you ship.

## Security and robustness

- Treat ksh93 as an evaluator: it parses numeric values as arithmetic expressions, so any untrusted string that reaches `$(( ))`, `let`, `typeset -i`, or an array subscript is code on 93u+ 2012 (the lab shows it on 2012, bash, zsh, and mksh) and a syntax error on 93u+m 1.0.10, which has carried the subscript fix since 2021-03-04 (NEWS).
  Validate with a `case` pattern first.
- CVE-2019-14868 (NVD, published 2020-04-02, CVSS 3.1 7.4 in the Red Hat vector and 7.8 in NVD's own) is the environment-variable form of the same class of flaw in "ksh version 20120801", and the maintained fork patched it on 2020-05-21 by allowing only integer literals in imported numeric variables.
  Any service that passes client-controlled environment variables to a ksh93u+ is exposed; see [[Shellshock]] for the bash analogue.
- The shell opens `/dev/tcp`, `/dev/udp`, and `/dev/sctp` paths itself, so a script can talk to a network with no `nc`; audit for it where egress matters.
- Setuid and setgid bits on a script are ignored when `ksh` runs it (manual, "Invocation"), and `rksh` is a restricted shell that forbids `cd`, setting `PATH`, `SHELL`, `ENV`, or `FPATH`, names containing `/`, and output redirection; it is a convenience boundary and not a sandbox, because anything it can run can run a program (see [[Restricted-Shells]]).
- `SHOPT AUDIT=1` is on in 1.0.10's `SHOPT.sh` with `/etc/ksh_audit` as the file, and the `A` in a version string such as macOS's `AJM` shows it is compiled in; `/etc/ksh_audit` is a configuration file, not the log: `sh_checkaudit` in `edit/history.c` reads it only when the shell is interactive, takes the text before the first `;` or space as the log destination and the rest as user id ranges, and audits only users in those ranges (ksh93u+m-1.0.10 `src/cmd/ksh93/edit/history.c`, `sh_checkaudit`; `src/cmd/ksh93/README-AUDIT.md`); I read the source but did not run it.
- Path-bound builtins change which `cat` or `mv` runs if `/opt/ast/bin` is on `PATH`; do not put it there in a script that expects the system's options.
- Robustness: pin the interpreter by absolute path, check `${.sh.version}`, run under `set -o nounset -o errexit -o pipefail` only after learning the function-scope rules above, and keep `posix` mode for code that must behave like `sh`.

## The principal's view

The decision is whether ksh93 syntax is a language you adopt or a dialect you avoid, and it is almost always the second one.
ksh93 offers things that bash and zsh still do not: objects with methods (`typeset -T`), validated and observable variables (disciplines), cheap subshells (a virtual subshell at 14 microseconds against 0.8 milliseconds for a fork on the macOS host), a built-in file scanner, a namespace and name-reference system, and in-shell sockets.
The cost is a fork in the ecosystem: the interpreter you can count on is not installed by default on Linux or macOS in a usable version, the manual describes a branch (`dev`) that is ahead of what ships, and every non-ksh reader of your code (reviewers, linters, formatters) cannot parse it: `shfmt` rejects `${it.name}` and `$((_.qty * _.price))`, which is why this note's demo keeps its ksh93 code inside a quoted string.
Adopt ksh93 only in an environment where you control the install and the version (a commercial Unix estate that already runs it, a build farm with a pinned 93u+m), and encode that control as a guard in the file.
For anything that has to run in containers, on developer laptops, and in CI, write POSIX `sh` with `printf` and `case`, run it under `dash` or `posh` in CI to keep it honest, and reach for Python or a compiled language when you need real data structures.
The one ksh93 feature worth importing as a habit is the quoted-code discipline: put non-portable syntax behind a feature test, and test the feature, not the shell name.

## Interview questions

> [!question] L5: What is the difference between `( list )`, `$( list )`, and `${ list;}` in ksh93?
>
> > [!success]- Answer
> > `( list )` and `$( list )` run in a subshell, which ksh93 implements as a virtual subshell in the same process when it can.
> > Assignments made inside them are undone when they finish.
> > `${ list;}` runs as a subshare in the current shell, so assignments survive and no fork is needed.
> > In ksh93u+m 1.0.10 and in bash 5.3 or later, `x=1; y=${ x=2; echo hi;}` leaves `x=2` and `y=hi`, while `$( x=2; echo hi )` leaves `x=1`.
> >
> > Follow-up: Why is a `${ list;}` inside a parenthesized subshell not free?

> [!question] L5: Why does a Mac run a script differently under `/bin/ksh` than under Debian's `ksh93`?
>
> > [!success]- Answer
> > macOS ships ksh93u+ 2012-08-01 and Debian ships ksh93u+m 1.0.10, which has about a decade of fixes and some behavior changes.
> > `printf -v`, `${.sh.pid}`, and the rule that a leading zero is decimal are in u+m only, and the environment-variable injection of CVE-2019-14868 (fixed 2020-05-21) and the arithmetic-subscript injection (fixed 2021-03-04) are fixed only there.
> > Check `${.sh.version}` and test features instead of assuming the name.
> >
> > Follow-up: What would you put in a script header to fail loudly on the wrong interpreter?

> [!question] L5: Predict the output.
>
> ```sh
> v=global
> function a { typeset v=a_local; b; c; }
> function b { print "b:$v"; }
> c() { print "c:$v"; }
> a
> ```
>
> > [!success]- Answer
> > `b:global` then `c:a_local`.
> > `b` is declared with the `function` keyword, so it is statically scoped and cannot see `a`'s local.
> > `c` is declared with `name()`, so it runs in the caller's environment and sees the local.
> >
> > Follow-up: What changes if `a` is declared as `a()`?

> [!question] L6: What does `while <file; do ...; done` do in ksh93, and what happens in other shells?
>
> > [!success]- Answer
> > In ksh93 it is a filescan loop: the shell reads the file line by line, puts each line in `REPLY`, splits it into the positional parameters, and gives the body `/dev/null` as stdin.
> > In bash or dash it is a null command with a redirection that always succeeds, so the loop runs forever.
> > Under ksh93 with `-o posix` it is the same infinite loop, because the filescan recognition is disabled.
> >
> > Follow-up: How would you write the portable equivalent, and what do you lose?

> [!question] L6: Debug this script, which works under ksh93 and hangs under `sh`.
>
> ```sh
> #!/bin/sh
> while <input.txt; do
>   echo "$REPLY"
> done
> ```
>
> > [!success]- Answer
> > Under `sh` the loop condition is a redirection-only command that succeeds every time, and `$REPLY` is never set, so it prints empty lines forever.
> > The script was written for ksh93's filescan loop but declares `sh`.
> > Fix: `while IFS= read -r REPLY; do ...; done <input.txt`.
> >
> > Follow-up: Which `read` option do you need if the last line has no trailing newline?

> [!question] L6: How do you pass a variable by name to a function in ksh93, and what does the manual say you must not do?
>
> > [!success]- Answer
> > Declare the nameref in the same command that receives the argument: `nameref out=$1`, the same as `typeset -n out=$1`.
> > The manual says `typeset -n ref; ref=$1` and `typeset foo=$1; typeset -n ref=foo` do not cross the static scoping barrier of a `function name` function.
> > The lab proves it: the callee sets `v=changed` in the caller's local `v` and the global `v` stays `global`.
> >
> > Follow-up: What is the bash equivalent, and what is its scoping rule?

> [!question] L7+: What can go wrong when a service starts `ksh` with client-controlled environment variables, and what is the fix?
>
> > [!success]- Answer
> > On ksh93u+ 2012 an imported numeric variable could contain an expression with a command substitution, so the shell ran client-chosen commands while importing or evaluating it (CVE-2019-14868).
> > The maintained fork has accepted only integer literals in imported numeric variables since 2020-05-21.
> > The robust design is to not give untrusted data to an evaluator at all: clear the environment with `env -i` plus an allowlist, validate numbers with `case` before arithmetic, and run the pinned 93u+m.
> >
> > Follow-up: Why does the same class of bug exist in bash 5.3, and what does the lab show?

> [!question] L7+: Explain why 5,000 `( : )` iterations take 0.07 s in ksh93u+ 2012 and 4.1 s in bash on the same Mac, and when that advantage disappears.
>
> > [!success]- Answer
> > ksh93 runs a plain subshell as a virtual subshell in the same process: it saves variable, working-directory, trap, and option state, runs the list, and restores the state, so the cost is a function call.
> > bash forks a process for every `( )`.
> > The advantage disappears when ksh93 must fork anyway: asynchronous `&`, setting a limit with `ulimit` in the subshell, job control, an interactive shell, or a `${ list;}` subshare inside a virtual subshell.
> > A real fork costs the same order of magnitude in every shell (0.2 to 0.9 ms in the measurements above).
> >
> > Follow-up: How would you detect from outside whether a given subshell forked?

> [!question] L7+: Design a policy for a company whose scripts mix bash, ksh93, and `sh`.
>
> > [!success]- Answer
> > Make POSIX `sh` the default and run CI under `dash` and `posh`, put bash-only code behind a `#!/usr/bin/env bash` file that checks the version, and permit ksh93 only in a directory with a guard (`command -v redirect` or a `${.sh.version}` check) and a pinned absolute path to a 93u+m build.
> > Require that code which reads untrusted data validates it before arithmetic, and that CI runs the lab-style probes on every interpreter you ship.
> > The trade-off is giving up ksh93's types and cheap subshells in exchange for a code base that every engineer, linter, and formatter can read.
> >
> > Follow-up: Which single ksh93 feature, if you needed it, would push you to another language instead?

## Related

Prerequisites: [[Strict-POSIX-Shells-posh-and-yash]]

Next: [[mksh]]

See also: [[Zsh-versus-POSIX]], [[Dash-and-Bashisms]], [[Choosing-a-Shell]], [[Shell-Landscape-What-Runs-Where]], [[Subshells-and-the-Execution-Environment]], [[Functions-and-Scope]], [[Namerefs-and-Dynamic-Scope]], [[Associative-Arrays]], [[Arithmetic-Expansion]], [[Coprocesses]], [[Command-Substitution]], [[Process-Substitution]], [[Extended-Globbing]], [[printf-v-and-printf-q]], [[The-read-Builtin]], [[Exit-Status-and-Wait-Status]], [[Restricted-Shells]], [[Shellshock]], [[Bash-POSIX-Mode]], [[POSIX-2024-Changes]]

## Further reading

- ksh93u+m repository README (https://github.com/ksh93/ksh): the maintainers' policy, build instructions, the 1993 AT&T feature list, and why 93u+m exists.
- ksh93u+m `NEWS` on the `dev` and `1.0` branches: the dated, per-fix record of every behavior change after 2012, with `[v1.1]` marking what is not in 1.0.10.
- The ksh93u+m manual page `src/cmd/ksh93/sh.1`: the authoritative description of disciplines, types, namerefs, the filescan loop, and `posix` mode, for the `dev` branch.
- ksh93u+m 1.0.10 sources `sh/subshell.c`, `sh/macro.c`, `sh/xec.c`, `sh/nvdisc.c`, `sh/nvtype.c`: where virtual subshells, subshares, the filescan loop, disciplines, and types are implemented.
- POSIX.1-2024 Shell Command Language (https://pubs.opengroup.org/onlinepubs/9799919799/utilities/V3_chap02.html): sections 2.6.3, 2.9.2, 2.9.5, and the rationale that records what POSIX adopted from the KornShell.
- NVD record for CVE-2019-14868 (https://nvd.nist.gov/vuln/detail/CVE-2019-14868): the vulnerability in ksh 20120801 and its scoring.
- Morris Bolsky and David Korn, "The KornShell Command and Programming Language" (Prentice Hall, ISBN 0-13-182700-6; cited by the README as the definition of the language): the original reference.
