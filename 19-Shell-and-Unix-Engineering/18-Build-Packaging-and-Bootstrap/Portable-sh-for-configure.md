---
type: concept
track: [sde, distinguished]
level:
status: solid
last_reviewed:
sources:
  - "https://pubs.opengroup.org/onlinepubs/9799919799/utilities/V3_chap02.html"
  - "https://pubs.opengroup.org/onlinepubs/9799919799/utilities/test.html"
  - "https://pubs.opengroup.org/onlinepubs/9799919799/utilities/echo.html"
  - "https://pubs.opengroup.org/onlinepubs/9799919799/utilities/cd.html"
  - "https://pubs.opengroup.org/onlinepubs/9799919799/utilities/sh.html"
  - "https://raw.githubusercontent.com/autotools-mirror/autoconf/master/lib/m4sugar/m4sh.m4"
  - "https://raw.githubusercontent.com/autotools-mirror/autoconf/master/doc/autoconf.texi"
  - "https://raw.githubusercontent.com/autotools-mirror/autoconf/master/NEWS"
  - "https://raw.githubusercontent.com/autotools-mirror/autoconf/master/lib/autoconf/general.m4"
  - "https://raw.githubusercontent.com/autotools-mirror/autoconf/master/lib/autoconf/status.m4"
  - "https://sources.debian.org/data/main/b/bash/5.3-4/shell.c"
  - "https://sources.debian.org/data/main/b/bash/5.3-4/variables.c"
  - "https://sources.debian.org/data/main/b/bash/5.3-4/doc/bashref.texi"
  - "https://sources.debian.org/data/main/d/dash/0.5.12-12/src/var.c"
  - "https://zsh.sourceforge.io/Doc/Release/Invocation.html"
  - "https://zsh.sourceforge.io/Doc/Release/Shell-Builtin-Commands.html"
  - "https://www.debian.org/doc/debian-policy/ch-files.html"
  - "https://services.nvd.nist.gov/rest/json/cves/2.0?cveId=CVE-2024-3094"
  - "https://services.nvd.nist.gov/rest/json/cves/2.0?cveId=CVE-2014-6271"
  - "https://www.openwall.com/lists/oss-security/2024/03/29/4"
---

# Portable sh for configure

> [!summary] Claim
> A `configure` script is a generated shell program that cannot trust the shell it starts under, so it normalizes that shell, re-executes itself under a better one when the first fails a feature probe, and then writes the rest of itself in a small, measured subset of the language.

Part of [Build, Packaging, and Bootstrap](README.md) in [Shell and Unix Engineering](../README.md).

## TL;DR

- Mechanism: the script starts under `#! /bin/sh`, runs a sanitizing prologue (enter POSIX mode, reset `IFS`, scrub the environment), probes the running shell for functions, `$(...)` command substitution, and `test -x`, and if a probe fails it searches for a better shell and `exec`s itself under it with `CONFIG_SHELL` exported.
- Rule: write the body in the subset the Autoconf manual documents (`printf '%s\n'` instead of `echo`, `case` instead of `[[`, `.` with a slash, no `local`, which POSIX omits), and treat the prologue, not the body, as the place where per-shell differences are absorbed.
- Trap: the sanitizing steps are themselves shell-dependent and change behavior (macOS `/bin/bash` 3.2 in POSIX mode turns `echo` into the XSI form, native zsh needs `emulate sh` before `$x` splits, and `CDPATH` makes `cd` print), so a script that skips them works on the author's shell and fails on someone else's.
- Portability fact: as of Autoconf 2.70 (2020-12-08) the floor is "functions, `$(...)`, and `printf`", not 1977 Bourne; the 2026 manual still refuses `source`, `echo` options, brace expansion, and two-digit file descriptors, and the lab shows dash rejecting `==` in `test`.
- When not to use it: when the script needs data structures, parsing, or more than a few hundred lines of logic, or when every target runs a known `bash`; then write Python or a compiled tool, or ship a fixed interpreter, instead of hand-polishing a lowest common denominator.

## Mental model

```mermaid
flowchart TD
  A["kernel exec of configure<br/>shebang names /bin/sh<br/>unknown shell, unknown environment"] --> B["Bourne-compat shims<br/>DUALCASE, emulate sh in zsh,<br/>set -o posix in bash"]
  B --> C["scrub state<br/>IFS, PS4, LC_ALL, LANGUAGE,<br/>unset CDPATH ENV BASH_ENV MAIL MAILPATH"]
  C --> D{"required probes pass?<br/>functions, command substitution,<br/>test -x"}
  D -- yes --> H["run the body<br/>in the documented subset"]
  D -- no --> E["search /bin, /usr/bin, PATH<br/>for sh, bash, ksh, sh5"]
  E --> F{"a candidate passes<br/>the same probes?"}
  F -- yes --> G["export CONFIG_SHELL<br/>BASH_ENV=/dev/null<br/>exec shell script args"]
  G --> B
  F -- no --> I["print diagnostic<br/>exit 1"]
  H --> J["config.status<br/>generated, same prologue"]
```

The kernel starts whatever the shebang names, and from that point the script knows nothing about its interpreter, so the first block only makes that interpreter behave as much like POSIX `sh` as it can be talked into.
The second block resets the state that inherited environment variables would otherwise bend, because the same variables that make an interactive shell pleasant (`CDPATH`, `LC_ALL`, `GREP_OPTIONS`) change the output of commands that `configure` parses.
The diamond is the honest part: some shells cannot be repaired, so the script tests for the three features it cannot live without and, when a test fails, walks the usual shell locations and replaces itself with the first candidate that passes.
The arrow from the `exec` back to the shims is the loop: the new image runs the prologue again from the top, and a guard carried in the environment is what stops that loop from repeating forever.

## How it works

### The generated skeleton

Autoconf builds `configure` from M4sh, a layer of macros over shell, in numbered output sections.
`AS_INIT` diverts the shebang `#! /bin/sh` into the first section, the sanitizing code into `M4SH-SANITIZE`, the helper functions into `M4SH-INIT-FN`, and the user's checks into the body (autoconf master, `lib/m4sugar/m4sh.m4`, `AS_INIT`).
It registers three required probes for every generated script: `_AS_SHELL_FN_WORK`, `_AS_MODERN_CMDSUBST_WORKS`, and `_AS_TEST_X_WORKS` (autoconf master, `m4sh.m4`, `AS_INIT`).
The first runs five small functions and checks that `return`, `(exit N)`, and positional-parameter restoration behave.
The second evaluates `blah=$(echo $(echo blah))`.
The third runs `test -x /`.

### The sanitizing prologue

`_AS_SHELL_SANITIZE` is emitted before any function definition, and it does these things in order (autoconf master, `m4sh.m4`, `_AS_SHELL_SANITIZE` and `_AS_BOURNE_COMPATIBLE`):

1. `DUALCASE=1` exported, because the MKS shell treats `case` and globbing as case-insensitive without it.
2. If `ZSH_VERSION` is set and `(emulate sh)` works, run `emulate sh`, set `NULLCMD=:`, and install a global alias that rewrites the old `${1+"$@"}` idiom to `"$@"` for zsh before 4.2; otherwise, if `set -o` lists `posix`, run `set -o posix`.
3. Set `IFS` to space, tab, newline in that order, because the first character joins `"$*"` and `_AS_PATH_WALK` depends on a sane starting value.
4. Set `PS1`, `PS2`, `PS4`, and export `LC_ALL=C` and `LANGUAGE=C`.
5. For each of `BASH_ENV`, `ENV`, `MAIL`, `MAILPATH`, `CDPATH`, unset it only if it is set and only if `unset` of that name works in a subshell first, which sidesteps shells that fail to unset an unset name and bash 2.01, which "mishandles `unset MAIL` and `unset MAILPATH` in some cases and dumps core" (Autoconf manual, Limitations of Shell Builtins, `unset`).
6. Make sure descriptors 0, 1, and 2 are open (`_AS_ENSURE_STANDARD_FDS`).
7. Compute `PATH_SEPARATOR` (`:` or `;`), then find the script's own path as `as_myself`, searching `PATH` when `$0` has no slash and aborting with "cannot find myself" when that fails.

Two further resets happen after the shell search: `SHELL=${CONFIG_SHELL-/bin/sh}` is exported, and `CLICOLOR_FORCE` and `GREP_OPTIONS` are unset because some `ls` and `grep` builds add color escapes when they are set (autoconf master, `m4sh.m4`, `_AS_DETECT_BETTER_SHELL`).

Why each line exists is a statement about the shells that read it, not about the language.
POSIX already says the shell sets `IFS` to space, tab, newline when it is invoked `(POSIX.1-2024 XCU 2.5.3)`.
dash and bash comply by overwriting the imported value: dash imports the environment and then calls `setvareq(defifsvar, VTEXTFIXED)` `(dash-0.5.12 src/var.c, INIT)`, and bash binds `IFS` to `" \t\n"` under the comment "Don't allow IFS to be imported from the environment" `(bash-5.3 variables.c, initialize_shell_variables)`.
posh does not comply (measured in the shell matrix), so the prologue reset is not redundant on every shell.

### Choosing the shell: `_AS_DETECT_BETTER_SHELL`

The probe list is data, not code: `as_required` and `as_suggested` are built from the registered tests, then `_AS_RUN` evaluates them either in the current shell with `(eval ...)` or, for a candidate, with `as_run=a CANDIDATE -c "$as_bourne_compatible"TESTS`, so a candidate is first put through the same Bourne-compat shims (autoconf master, `m4sh.m4`, `_AS_RUN`).
The logic, simplified from `_AS_DETECT_BETTER_SHELL`:

1. If `CONFIG_SHELL` is already set, skip the search.
2. If the current shell passes `as_required` and `as_suggested`, run the body here.
3. Otherwise walk `/bin`, `/usr/bin`, then every `PATH` entry, keeping only absolute directories, and for each try the names `sh`, `bash`, `ksh`, `sh5`; a candidate must exist as a file (or `.exe`) and pass `as_required`; prefer one that also passes `as_suggested`.
4. If the walk ends without a candidate that passes both lists, try `$SHELL` against `as_required`; `CONFIG_SHELL` then holds the last candidate that passed `as_required` (with `$SHELL` overriding the walk), and the current shell keeps running the body only when no candidate at all passed `as_required` (autoconf master, `m4sh.m4`, `_AS_DETECT_BETTER_SHELL`).
5. On success, export `CONFIG_SHELL` and re-execute.
6. On failure, print "This script requires a shell more modern than all the shells that I found on your system" and exit 1; for zsh it adds a hint to upgrade to 4.3.4 or later.

The re-exec itself is `_AS_REEXEC_WITH_SHELL`:

```sh
BASH_ENV=/dev/null
ENV=/dev/null
(unset BASH_ENV) >/dev/null 2>&1 && unset BASH_ENV ENV
case $- in # ((((
  *v*x* | *x*v* ) as_opts=-vx ;;
  *v* ) as_opts=-v ;;
  *x* ) as_opts=-x ;;
  * ) as_opts= ;;
esac
case $# in # ((
  0) exec $1 $as_opts "$as_myself" ;;
  *) exec $1 $as_opts "$as_myself" "$@" ;;
esac
exit 255
```

(Simplified excerpt of `_AS_REEXEC_WITH_SHELL` with the M4 quoting removed; `$1` stands for the shell argument of the macro.)
Four design decisions are visible in it.
`exec` replaces the process image and keeps the pid, so the caller, a build farm watchdog, or a parent `make` sees one process throughout.
The `BASH_ENV=/dev/null` line exists because a non-interactive bash that is not in POSIX mode and not named `sh` sources `BASH_ENV` at startup `(bash-5.3 shell.c, run_startup_files)`, and the replacement shell must not run that hook a second time.
`-v` and `-x` are carried over so that `sh -x ./configure` traces the shell that actually runs the checks.
The `$1` is unquoted on purpose: `CONFIG_SHELL` may be a command with arguments, and the lab's re-exec test passes the whole `LAB_SHELL` words through it.

The loop guard is the environment variable `_as_can_reexec`: when a client sets `_AS_FORCE_REEXEC_WITH_CONFIG_SHELL` to `yes`, the prologue refuses to re-exec once it is `no`, sets it to `no` before the `exec`, and unsets it afterwards "so it does not propagate to other subprocesses" (autoconf master, `m4sh.m4`, `_AS_DETECT_BETTER_SHELL`).
The environment is the only state that survives `execve(2)`, so a guard that must survive an `exec` has to live there.

### `LINENO`, `unset`, `exit`, and the other repaired builtins

After the shell is chosen, the `M4SH-INIT-FN` section defines helpers whose bodies exist because a builtin cannot be trusted:

- `as_fn_set_status` and `as_fn_exit` set `$?` without forking and then exit, because "some shells (zsh and Solaris sh) will not set `$?` to N while running the code set by `trap 0`", some fork even for `(exit N)`, and some do not pass `$?` into a function (autoconf master, `m4sh.m4`, `_AS_EXIT_PREPARE`).
- `AS_UNSET` expands to `{ VAR=; unset VAR;}` because older shells fail when `unset` names an unset variable.
- `as_fn_append` defines itself as `eval $1+=\$2` if a probe of `var+=` works and as `eval $1=\$$1\$2` otherwise, because `+=` avoids quadratic growth over repeated appends.
- `as_fn_arith` uses `$(( $* ))` if a probe of `$(( 1 + 1 ))` works and `expr "$@" || test $? -eq 1` otherwise; the `test` absorbs `expr` exiting 1 for a zero result.
- `_AS_PATH_WALK` splits `PATH` with `IFS=$PATH_SEPARATOR` and rewrites an empty field to `./`.
- `AS_MKDIR_P` is a loop of `mkdir` calls when `mkdir -p` is not usable, quoting directory names that contain a single quote with `sed`.
- `_AS_LN_S_PREPARE` decides among `ln -s`, `ln`, and `cp -pR` by trying each on scratch files named with `$$` (so concurrent `config.status` runs do not collide) and handles MSYS and DJGPP quirks.
- `AS_ECHO` is `printf '%s\n' WORD`; since Autoconf 2.70 it no longer tries `echo` at all (autoconf master, `NEWS`, release 2.70).
- `_AS_LINENO_PREPARE`, when a probe of `LINENO` fails, builds `$as_me.lineno` by passing the script through two `sed` programs that replace each `$LINENO` with the real line number, then sources that copy; the `.` is used instead of `exec` because `exec` would change `$0` (autoconf master, `m4sh.m4`, `_AS_LINENO_PREPARE`).

The detection pattern is always the same: write the best form, probe it in a subshell with its output discarded, and install a function body chosen by the result.
The probe runs inside `( ... )` with its output discarded, so a shell that aborts on a construct it does not know aborts only the subshell.

### Traps and logging in the generated script

`configure` installs `trap 'ac_exit_trap $?' 0` and, for signals 1, 2, 13, and 15, a trap that records the signal and calls `AS_EXIT(1)` (autoconf master, `lib/autoconf/general.m4`).
`ac_exit_trap` resets `IFS`, dumps debugging state into `config.log`, removes `conftest*`, `confdefs*`, and `conf$$*`, and exits with the saved status.
The comment above that trap is a rule worth stealing: "To minimize quoting issues, put as little code as possible in traps" and never start trap code with a newline, "due to a FreeBSD 4.0 bug".
The manual's own explanation of the `$?` problem is that bash treats `exit` as the last command run before the trap, while zsh and Solaris 10 `/bin/sh` treat the shell as still inside `exit`, so a script that wants status 42 in both runs `(exit 42); exit 42` (Autoconf manual, Limitations of Shell Builtins, `trap`).

`_AC_DO_ECHO` logs each command before `eval`ing it, and it shows how Autoconf handles one more shell hazard: if the command text contains a double quote (the macro's comment spells it `\"`), a backtick, or a backslash, it is echoed as is, otherwise `$CC`-style substrings are expanded for the log (autoconf master, `general.m4`, `_AC_DO_ECHO`).

### config.status

`config.status` is itself a shell script that `configure` writes, and it repeats the prologue through `AS_INIT_GENERATED`.
It substitutes `@VAR@` into templates with `awk`, not `sed`: "config.status now uses awk instead of sed for most substitutions, for speed" (autoconf master, `NEWS`, Autoconf 2.61a, 2006-12-11), and as of the 2.72.90 beta it fails with a diagnostic if no `awk` is found.
It needs a carriage return and builds it with `tr X '\015'`; only if that returns nothing does it fall back to the bashism `eval ac_cr=\$\'\\r\'`, with the comment that Cygwin bash with `igncr` can eat the `\r` and that no other shell is known to leave `ac_cr` empty (autoconf master, `lib/autoconf/status.m4`).

### Which language subset

The manual's rule for code outside M4sh is blunt: do not use features added after Unix version 7 (circa 1977), "you should not use aliases, negated character classes, or even `unset`" (Autoconf manual, Portable Shell Programming); inside M4sh the floor is SVR2 (circa 1984): functions, `return`, `unset`, and redirection of builtins.
In practice the two Autoconf releases that matter moved that floor:

- Autoconf 2.70 (2020-12-08) says generated scripts are expected to work with a "minimally compliant" Unix95 shell, with shell functions and the `printf` builtin required, and that configure scripts require `$(...)` and will re-exec to find a shell that has it (autoconf master, `NEWS`, release 2.70).
- The 2.72.90 beta (2026-02-03), whose changes ship in 2.73 (2026-03-20), stopped generating `${1+"$@"}` to work around a bug in AIX 7.2 ksh93 (autoconf master, `NEWS`, 2.72.90).

The manual records dozens of single-shell bugs, and most of them reduce to a short rule list.
The table groups the rules that a script author can apply without Autoconf; the evidence column names the primary source or the lab.

| Do not write | Write | Why (evidence) |
| :--- | :--- | :--- |
| `echo "$x"`, `echo -n`, `echo -e` | `printf '%s\n' "$x"`, `printf %s "$x"` | POSIX says `echo` cannot be used portably if it has escapes or a first argument of `-` plus `e`, `E`, or `n` `(POSIX.1-2024 XCU echo, Application Usage)`; the lab's `echo-class` mode shows three different (escape, option) pairs across five shells |
| `test A -a B -o C`, parentheses in `test` | `test A && test B`, with `{ ...; }` for grouping | POSIX.1-2024 removed `-a`, `-o`, `(`, `)` (Austin Group Defect 1330) `(POSIX.1-2024 XCU test, Change History)`; Debian Policy 10.4 still lets scripts assume `test -a` and `-o` work (as of 2026-11) |
| `test "$a" = "$b"` with untrusted values | `test "X$a" = "X$b"` | POSIX defines `test` only up to four arguments `(POSIX.1-2024 XCU test)`; operator-looking operands such as `!` and `-n` confused Solaris 10 `/bin/sh` (Autoconf manual, `test` (strings)) |
| `[ a == b ]`, `[[ ... ]]` | `[ a = b ]`, `case` | lab: `dbleq=2` in dash and `dbleq=1` in native zsh |
| `source file` | `. ./file` | lab: `source=127` in dash; the leading `./` is required because bash outside POSIX mode and bash 3.2 search the current directory for a bare name (bash-5.3 `doc/bashref.texi`, `.`; Autoconf manual, `.`) |
| `case x in (x) ...` | `case x in x) ...` | the leading parenthesis is POSIX but "not portable to a few obsolescent Bourne shell implementations" (Autoconf manual, `case`) |
| `${var:-a b}` unquoted, `"${var-"a b"}"` | assign the default to a temporary and expand `"${var-$t}"` | quoting inside `${...}` inside double quotes is unspecified (Autoconf manual, Shell Substitutions) |
| `"$@"` guarded as `${1+"$@"}` | plain `"$@"` | the guard existed because Unix v7 treated an empty `"$@"` as `""`; AIX 7.2 ksh93 now drops a trailing empty argument from `${1+"$@"}`; POSIX says an empty `"@"` expands to zero fields `(POSIX.1-2024 XCU 2.5.2)` (Autoconf manual, Shell Substitutions) |
| `$10` | `${10}` | POSIX requires braces for more than one digit `(POSIX.1-2024 XCU 2.5.1)`; lab: native zsh reads `$10` as the tenth parameter and every other shell as `${1}0` |
| `a{b,c}d`, `[^a]`, `{` unquoted in patterns | spell it out; `[!a]` | POSIX allows but does not require brace expansion (Autoconf manual, Shell Pattern Matching); lab: bash, zsh, and ksh93 expand it, dash does not; the shell matrix shows mksh expanding it and yash, posh, and BusyBox ash leaving it literal |
| `exec 10>&-` | stay at descriptors 0 through 9 | lab: dash, zsh, and ksh93u+ run a command named `10` (status 127); bash accepts it; the shell matrix shows 127 in mksh, posh, and ksh93u+m 1.0.10 and acceptance in yash and BusyBox ash |
| `export x=$v`, `local x=1` | `x=$v; export x` | Solaris 10 `/bin/sh` rejects `export x=y` (Autoconf manual, `export`); `local` is absent from POSIX, though Debian Policy 10.4 requires it of `/bin/sh` |
| `${var//a/b}`, arrays, `${!v}`, `let`, `select`, `<(...)` | `sed`, `case`, `eval` with care, `expr` | ShellCheck 0.11.0 `-s sh` flags each (SC3060, SC3030, SC3053, SC3039, SC3008, SC3001), measured here (as of 2026-11) |
| `s/AB/\n/` in `sed` | a backslash followed by a real newline | OpenBSD and Solaris `sed` read `\n` there as the letter `n` (Autoconf manual, `sed`); lab: macOS `sed` gives a newline either way, and so did GNU `sed` measured ad hoc with Homebrew `gsed` |
| `set -e` as the only error handling | check statuses explicitly | the manual lists shells where `set -e` exits on `&&` or ignores command-substitution failure; see [[errexit-Semantics-and-Exceptions]] |

Beyond the table, five rules recur in the manual's builtin catalogue:

1. Use `printf '%s\n'` with the format as a literal; a format that starts with `-` is read as an option by bash, and the NetBSD Almquist shell 0.4.6 takes `--` literally (Autoconf manual, `printf`).
2. Do not redirect the standard error of a command substitution from the outside: in either form of command substitution, `: $(cd /zorglub) 2>/dev/null` lets the message escape, while `: $(cd /zorglub 2>/dev/null)` does not (Autoconf manual, File Descriptors, which shows the backquote form).
3. To silence a missing program on shells that complain before the redirection happens, redirect a brace group or a subshell: `{ nosuch; } 2>/dev/null` (Autoconf manual, File Descriptors).
4. Do not rely on `$LINENO` inside `eval`, functions, here-documents, or continued lines; bash 3.2, zsh 4.3.4, and pdksh 5.2.14 gave three different answers for the manual's 19-line probe (Autoconf manual, Special Shell Variables).
5. Treat `PATH`, `IFS`, `CDPATH`, `ENV`, `BASH_ENV`, `LC_ALL`, `POSIXLY_CORRECT`, `PWD`, `RANDOM`, and `status` as shell-owned names; the manual says a name with any lower-case letter is safe, with `status` as the exception because it aliases `$?` in zsh (Autoconf manual, Special Shell Variables).

## Numbers and limits

| Quantity | Value | Source |
| :--- | :--- | :--- |
| Autoconf releases that moved the shell floor | 2.70 on 2020-12-08, 2.72 on 2023-12-22, 2.73 on 2026-03-20 (as of 2026-11) | autoconf master `NEWS` |
| Required probes before the body runs | 3 (functions, `$(...)`, `test -x /`) | `m4sh.m4`, `AS_INIT` |
| Probes that prefer but do not require a shell | `LINENO` and `$(( ))`, registered only when the script uses them | `m4sh.m4`, `_AS_LINENO_PREPARE`, `AS_VAR_ARITH` |
| Shell names tried per directory | 4 (`sh`, `bash`, `ksh`, `sh5`), in `/bin`, `/usr/bin`, then each absolute `PATH` entry | `m4sh.m4`, `_AS_DETECT_BETTER_SHELL` |
| Re-exec depth | 1; exit status 255 if `exec` returns; diagnostic exit status 1 when no shell qualifies | `m4sh.m4`, `_AS_REEXEC_WITH_SHELL` |
| Re-exec in the lab | 2 stages, the same pid in both, the guard reads `unset` then `no` | lab `reexec.sh`, measured here, 2026-11-29 |
| Variables unset or fixed by the prologue | unset: `BASH_ENV`, `ENV`, `MAIL`, `MAILPATH`, `CDPATH`, `CLICOLOR_FORCE`, `GREP_OPTIONS`; set and exported: `LC_ALL`, `LANGUAGE`, `DUALCASE` | `m4sh.m4`, `_AS_SHELL_SANITIZE` |
| Signals and conditions trapped by `configure` | 0 (exit), 1, 2, 13, 15 | `lib/autoconf/general.m4` |
| `test` argument count with defined behavior | 0 through 4; 5 or more unspecified | `(POSIX.1-2024 XCU test)` |
| Fields in the `PATH` walk of `a::b:` | 3 in bash 5.3, bash 3.2, dash 0.5.13.5, ksh93u+ 2012-08-01, and (shell matrix) mksh, yash, posh 0.14.1, BusyBox ash 1.37.0, ksh93u+m 1.0.10; 4 in zsh 5.9.2 native and `--emulate sh` | lab `path-walk`, measured here; shell matrix (as of 2026-11) |
| `echo '\n'` and `echo -n x` after the prologue (escape, option) | (literal, honored) in bash 5.3, zsh, and ksh93u+, and (matrix) upstream bash 3.2.57, mksh, BusyBox ash 1.37.0, and ksh93u+m 1.0.10; (interpreted, honored) in dash 0.5.13.5 and (matrix) posh 0.14.1; (interpreted, printed) in macOS `/bin/bash` 3.2.57 and (matrix) yash 2.58.1 | lab `echo-class`, measured here and in the shell matrix (2026-12-03) |
| Highest portable file descriptor | 9 | lab `exec 10>&-`; Autoconf manual, File Descriptors |
| Here-document buffer boundary that broke `${var}` in ksh93 M-12/28/93d descendants | 1024 or 4096 bytes; fixed in ksh93g (1998-04-30) | Autoconf manual, Here-Documents |
| `sed` limits recorded in the manual | some 4000-byte buffers; HP-UX 99 commands and 48 labels; Solaris 10 `/usr/ucb/sed` about 6000 bytes of commands | Autoconf manual, `sed` (legacy systems, undated) |
| Lab size | 23 bats tests, run here under 7 shell configurations on one host, 2026-11-29 | `portable.bats` |

## Portability

The first table holds behaviors the prologue has to absorb.
"Lab" means `portable.bats` proves it on the host named in the heading; "matrix" means measured in the shell matrix; "spec" means a cited requirement; a dash means no claim is made.
Host for "lab" cells: macOS 27.3 arm64 with bash 5.3.15, macOS `/bin/bash` 3.2.57, dash 0.5.13.5 (Homebrew), zsh 5.9.2, and `/bin/ksh` AJM 93u+ 2012-08-01.

| Shell | `IFS=x` in the environment | Empty `"$@"` under `set -u` | PATH walk of `a::b:` after the prologue | Bare `. file` finds a file in the current directory |
| :--- | :--- | :--- | :--- | :--- |
| POSIX sh | reset (spec: XCU 2.5.3) | exempt (spec: `set -u`, XCU 2.15) | 3 fields (spec: XCU 2.6.5) | no, `PATH` only (spec: `.`, XCU 2.15) |
| macOS bash 3.2 | reset (lab) | ok (lab) | 3 (lab) | yes, even in POSIX mode (lab; Autoconf manual, `.`) |
| bash 5.3 | reset (lab; `variables.c`) | ok (lab) | 3 (lab) | no in POSIX mode (lab), yes outside it (bash manual, `.`) |
| zsh native | reset (lab) | ok (lab) | 4 (lab) | no (lab) |
| zsh `--emulate sh` | reset (lab) | ok (lab) | 4 (lab) | no (lab) |
| dash | reset (lab; `var.c`) | ok (lab) | 3 (lab) | no, status 2 (lab) |
| ksh93 | reset (lab, 93u+) | ok (lab, 93u+) | 3 (lab, 93u+) | no (lab, 93u+) |
| mksh | reset (matrix) | ok (matrix) | 3 (matrix) | no (matrix) |
| yash | reset (matrix) | ok (matrix) | 3 (matrix) | no (matrix) |
| posh | inherited (matrix) | aborts the expanding shell (matrix) | 3 (matrix) | no (matrix) |
| BusyBox ash | reset (matrix) | ok (matrix) | 3 (matrix) | yes in the Alpine build, no in the Debian build, both 1.37.0 (matrix) |

The second table holds language constructs the manual warns about; each row is a lab test with per-family arms.
For mksh, yash, posh, and BusyBox ash the lab arms assert the values in that column, which were measured in the shell matrix (Alpine mksh, yash, and BusyBox ash 1.37.0; Debian posh 0.14.1 and mksh) (as of 2026-11).
The `echo-class` mode and the bare `.` lookup were measured for those four in the shell matrix on 2026-12-03, and the lab arms assert exactly those values.
Upstream bash 3.2.57 (the Alpine image's `bash-3.2`) keeps the bash `echo` in POSIX mode; the XSI `echo` is a property of Apple's `/bin/bash` build, so the bash 3.2.57 arm branches on `uname -s`.
The two BusyBox ash 1.37.0 builds differ on the bare `.`: Alpine's falls back to the current directory after `PATH`, as bash 3.2 does, and Debian's fails, so that arm branches on `/etc/alpine-release`.

| Construct | bash 5.3 | macOS bash 3.2 | zsh native | zsh `--emulate sh` | dash | ksh93u+ | mksh, yash, posh, BusyBox ash |
| :--- | :--- | :--- | :--- | :--- | :--- | :--- | :--- |
| `[ a == a ]` status | 0 | 0 | 1 | 0 | 2 | 0 | 0 in mksh, yash, BusyBox; 2 in posh (matrix) |
| `source /dev/null` status | 0 | 0 | 0 | 0 | 127 | 0 | 0 in mksh, BusyBox; 127 in yash, posh (matrix) |
| `$10` after ten `set` arguments | `a0` | `a0` | `j` | `a0` | `a0` | `a0` | `a0` (spec; matrix) |
| `echo a{b,c}d` | `abd acd` | `abd acd` | `abd acd` | literal | literal | `abd acd` | `abd acd` in mksh; literal in yash, posh, BusyBox (matrix) |
| `( exec 10>&- )` status | 0 | 0 | 127 | 127 | 127 | 127 | 0 in yash, BusyBox; 127 in mksh, posh (matrix) |
| append mechanism picked by the prologue | `+=` | `+=` | `+=` | `+=` | `eval` | `+=` | `+=` in mksh; `eval` in yash, posh, BusyBox (matrix) |
| `cd sub` with `CDPATH` holding `sub` | prints dir | prints dir | ignores `CDPATH` (current directory first) | prints dir in `~` form under `HOME` | prints dir | prints dir | prints dir (spec, XCU cd) |
| `cd ./sub` with the same `CDPATH` | stays in cwd | stays in cwd | stays in cwd | stays in cwd | stays in cwd | searches `CDPATH` anyway | stays in cwd (spec) |

The third table holds the utilities that vary by implementation rather than by shell; the shell under test never changes which one runs.

| Behavior | GNU | BSD and macOS | BusyBox | mawk, uutils |
| :--- | :--- | :--- | :--- | :--- |
| `sed 's/AB/\n/'` | newline (lab arm; ad hoc with `gsed`) | newline (lab, macOS 27.3 `sed`) | either accepted (lab) | not examined |
| `sed 's/AB/\<newline>/'` | newline (lab arm) | newline (lab) | newline (lab arm) | not examined |
| `awk` with `RS=""` and a non-space `FS` | gawk follows POSIX (matrix) | the one true awk follows POSIX (matrix) | BusyBox awk follows POSIX (matrix) | mawk does not treat newline as a field separator (matrix); uutils has no `awk` |
| `test A -nt B` with sub-second stamps | - | ignores the sub-second part through at least macOS Sequoia 15.1.1 (2024) (Autoconf manual, `test` (files)) | - | - |

## Worked example

The [lab](../labs/18-portable-sh-for-configure/) builds a small version of the prologue and probes it.
`prologue.sh` is a simplified excerpt of `_AS_SHELL_SANITIZE`, `probe.sh` sources it and exposes one mode per claim, and `reexec.sh` is a simplified excerpt of the re-exec logic.

Simplified excerpt of `prologue.sh` (the sanitizing core; the helper functions follow it in the file):

```sh
DUALCASE=1
export DUALCASE

if test ${ZSH_VERSION+y} && (emulate sh) >/dev/null 2>&1; then
  emulate sh
  NULLCMD=:
else
  case $( (set -o) 2>/dev/null) in
    *posix*) set -o posix ;;
    *) ;;
  esac
fi

as_nl='
'
as_tab=$(printf '\t')
IFS=" $as_tab$as_nl"

LC_ALL=C
export LC_ALL
LANGUAGE=C
export LANGUAGE

for as_var in BASH_ENV ENV MAIL MAILPATH CDPATH; do
  if eval "test \${$as_var+y}"; then
    if ( (unset "$as_var") || exit 1) >/dev/null 2>&1; then
      unset "$as_var"
    fi
  fi
done
```

Simplified excerpt of the re-exec in `reexec.sh`:

```sh
if test "${_lab_can_reexec-}" != no && test -n "${CONFIG_SHELL-}"; then
  _lab_can_reexec=no
  export _lab_can_reexec
  BASH_ENV=/dev/null
  ENV=/dev/null
  exec $CONFIG_SHELL "$0" ${1+"$@"}
  exit 255
fi
unset _lab_can_reexec
```

Run `probe.sh state` with a poisoned environment under the shell under test (here bash 5.3.15, started as `bash`, so the prologue entered POSIX mode itself):

```text
$ env IFS=x CDPATH=/tmp MAIL=/m bash probe.sh state
ifs=default
lc_all=C language=C dualcase=1
cdpath=unset mail=unset mailpath=unset grep_options=unset clicolor_force=unset
nullcmd=unset posix=on
```

The line that reaches a script without the prologue is `/tmp /m ...` for the same variables; the test `the prologue neutralizes variables that change shell and tool behavior` asserts both halves.
Under zsh, native or `--emulate sh`, the last line reads `nullcmd=: posix=n/a` because `NULLCMD=:` follows `emulate sh`.

Run the PATH walk, which is the loop `_AS_PATH_WALK` uses:

```text
$ bash probe.sh path-walk 'a::b:'
a/
./
b/
$ zsh probe.sh path-walk 'a::b:'
a/
./
b/
./
```

The trailing colon is a current-directory entry for the shell's own `PATH` search, but POSIX field splitting drops the empty field after a final delimiter `(POSIX.1-2024 XCU 2.6.5)`, so bash, dash, and ksh93u+ never see it while zsh keeps it, even after `emulate sh`.

Run the re-exec with `CONFIG_SHELL=/bin/sh` (the pid differs on every run, so it is shown as `P`):

```text
$ env CONFIG_SHELL=/bin/sh bash reexec.sh
stage=1 pid=P ident=bash guard=unset
stage=2 pid=P ident=bash guard=no
```

On macOS `/bin/sh` is bash 3.2.57 in POSIX mode, so both idents read `bash`; on a Debian host stage 2 would print `ident=other` because dash sets no version variable.
The test `the re-exec keeps the pid, changes the shell, and the guard stops the loop` asserts the shared pid, the two stage lines, the guard values, and that the second ident equals what `/bin/sh reexec.sh --ident` prints.

Run the three unportable `echo` and `printf` probes, which show why the prologue cannot make `echo` safe even after it picks a mode:

```text
$ bash probe.sh echo-class        # bash 5.3 in POSIX mode
echo-backslash-n=literal echo-n=honored
$ /bin/bash probe.sh echo-class   # macOS bash 3.2.57 in POSIX mode
echo-backslash-n=interpreted echo-n=printed
$ dash probe.sh echo-class        # dash 0.5.13.5
echo-backslash-n=interpreted echo-n=honored
$ bash probe.sh printf-exact      # every shell prints nine lines like this
s=<-n> exact=yes
s=<-e> exact=yes
...
```

Verification state: the author ran the 23 tests under bash 5.3.15, `/bin/bash` 3.2.57, `/bin/sh` (bash 3.2.57), dash 0.5.13.5, zsh 5.9.2 native, zsh `--emulate sh`, and `/bin/ksh` (ksh93u+ 2012-08-01); all passed.
On 2026-12-03 all 23 passed under every shell of both matrix images: Alpine BusyBox ash, bash 3.2.57, 4.4.23, 5.1.16, 5.2.37, and 5.3.20, dash, mksh, yash, zsh native and `--emulate sh`; Debian dash, bash 5.2.37, posh, ksh93u+m 1.0.10, mksh, BusyBox ash, zsh native and `--emulate sh`.
That run also pinned the ksh93u+m arms: `source=0`, (literal, honored) for `echo`, and `cd sub` taking and printing the `CDPATH` directory while `cd ./sub` stays local.

## Pitfalls

> [!warning] Trusting the shebang
> Trigger: a script that begins `#!/bin/sh` and uses `$(...)`, functions, or `printf` is run on a system whose `/bin/sh` predates them.
> Symptom: a syntax error on the first `$(`; Autoconf documents Solaris 10 `/bin/sh` as `syntax error: `(' unexpected` and says generated scripts therefore search for another shell and re-exec (Autoconf manual, Shell Substitutions; autoconf master `NEWS`, 2.70).
> Fix: if you cannot assume a POSIX `sh`, probe in a subshell and re-exec as `_AS_DETECT_BETTER_SHELL` does; if you can, say so in the documentation and stop supporting the museum.

> [!warning] An inherited `CDPATH` changes `cd`
> Trigger: `dir=$(cd "$1" && pwd)` in a script run by a user who exports `CDPATH`.
> Symptom: `cd` prints the directory when `CDPATH` supplied it, so `dir` holds two lines; the lab shows `[BASE/sub` then `BASE/sub]` in bash, dash, and zsh `--emulate sh`.
> The shells also disagree about when `CDPATH` applies: native zsh tries the current directory first and never prints, and ksh93u+ 2012-08-01 searched `CDPATH` even for `./sub`, although POSIX.1-2024 says a first component of dot or dot-dot skips it `(POSIX.1-2024 XCU cd)`.
> Fix: `unset CDPATH` once at the top, as the prologue does, rather than prefixing `./` (a prefix rule would rewrite absolute paths).

> [!warning] `echo` after the prologue still varies
> Trigger: `echo "$x"`, `echo -n`, or `echo -e`, with the prologue assumed to have fixed it.
> Symptom: macOS `/bin/bash` 3.2.57 in POSIX mode prints `-n x` for `echo -n x` and interprets `\n`, while bash 5.3 in POSIX mode does neither; dash interprets `\n` but honors `-n`; the lab prints all three combinations.
> Worse, `set -o posix` is what turned Apple's bash 3.2 into the XSI-echo build, so the shim has a side effect; upstream bash 3.2.57 keeps the bash `echo` in POSIX mode (matrix).
> Fix: never call `echo` on data; use `printf '%s\n'`, which the lab shows exact for nine tricky words in every shell run here.

> [!warning] `emulate sh` is not scoped
> Trigger: `emulate sh` at the top of a script or a sourced file without `-L` in a function.
> Symptom: it persists for the rest of the shell, including `echo` semantics (the lab's zsh probes see the literal-backslash form) and `NULLCMD`; native zsh before it does not split an unquoted `$x` at all (the lab's control prints 1 field where every other shell prints 2).
> Fix: do it once, first, in the top-level script, as M4sh does, and add `-L` and a function if you need to bound it (zsh manual, `emulate`).

> [!warning] `${1+"$@"}` is both obsolete and still needed
> Trigger: copying the guard from an old script, or deleting it from a script that must run under posh with `set -u`.
> Symptom: AIX 7.2 ksh93 drops a trailing empty argument from `${1+"$@"}`, so Autoconf stopped generating it in the 2.72.90 beta; posh 0.14.1 aborts on an empty `"$@"` under `set -u` although POSIX exempts `@` and `*`: it prints `@: parameter not set` and the shell doing the expansion exits, which in the lab's `plain=$(lab_count "$@")` is only the command substitution, so the script goes on with an empty `plain=` (matrix; lab: `args-nounset`).
> Fix: pick the target.
> Plain `"$@"` for POSIX shells and AIX ksh93, the guarded form for posh with `set -u`, and a unit test for both.

> [!warning] `trap` code that reads `$?`
> Trigger: a cleanup trap that propagates the exit status, written with plain `exit 42`.
> Symptom: bash sees 42 in the trap, zsh and Solaris 10 `/bin/sh` see the status of the command before `exit` (Autoconf manual, `trap`); a trap defined in a subshell may not run when the last command is not a builtin.
> Fix: `lab_fn_exit` (M4sh's `as_fn_exit`) sets `$?` first, then exits; the lab asserts `trap-sees=42` and status 42.

> [!warning] A bare name after `.` finds the wrong file
> Trigger: `. helpers.sh` run from a directory an attacker or a stale checkout controls.
> Symptom: bash 3.2 sources the current directory's file even in POSIX mode (lab, 3.2.57), as does Alpine's BusyBox ash 1.37.0 (matrix), and bash outside POSIX mode does too after `PATH` fails (bash manual, `.`); dash, zsh, ksh93, mksh, yash, posh, and Debian's BusyBox ash abort (lab and matrix).
> Fix: always `. ./helpers.sh` or an absolute path; see [[Command-Search-and-PATH]].

> [!warning] The `PATH` walk that loses the current directory
> Trigger: `IFS=:; for d in $PATH` over a `PATH` with a trailing colon.
> Symptom: bash, dash, and ksh93u+ yield no field for the trailing empty entry while zsh yields one, so the same configure check can find a program in the current directory on one shell and not on another (lab: 3 versus 4 fields).
> Fix: normalize an empty `PATH` entry before the walk, or refuse empty entries, as a policy rather than leaving it to the shell; compare [[PATH-Hijacking]].

> [!warning] `sh -n` and the linter are not a portability test
> Trigger: running `sh -n script` or `shellcheck -s sh` and shipping.
> Symptom: ksh93 "tries to be helpful" and warns that backticks are obsolete, so quieting it would make the script less portable; `sh -n` only parses, so it cannot see that `source` is missing from dash (lab: status 127) (Autoconf manual, `set` (`-n`)).
> ShellCheck 0.11.0 still flags `$'...'` as SC3003 even though POSIX.1-2024 added it, so a warning is not proof of non-portability either.
> Fix: run the script under the shells you claim, in CI, as in [[Cross-Shell-CI-Matrices]], and use the linter as a filter.

> [!warning] A trap in the generated file, not the source
> Trigger: reviewing `configure.ac` and trusting the generated `configure` to match.
> Symptom: the xz 5.6.0 and 5.6.1 release tarballs carried a modified `build-to-host.m4` that is not in the repository and injected an obfuscated script to run at the end of `configure` (Andres Freund, oss-security, 2024-03-29; CVE-2024-3094, NVD).
> Fix: build release artifacts from tagged source with a pinned Autoconf, diff the regenerated `configure` against the shipped one, and see [[xz-Utils-Backdoor]].

## Security and robustness

- The prologue is a trust boundary: everything it resets (`IFS`, `PATH`-adjacent variables, `BASH_ENV`, `ENV`, `CDPATH`, `LC_ALL`) is a way for the caller's environment to change what the script does, so the reset belongs before the first command that expands a variable.
- `BASH_ENV` is code execution by design: a non-interactive bash that is not in POSIX mode and not named `sh` runs it at startup `(bash-5.3 shell.c, run_startup_files)`, and the lab shows it running exactly once across a re-exec because the guard points it at `/dev/null`; see [[BASH_ENV-and-ENV]].
- Exported functions were the Shellshock hole: bash up to 4.3 executed code after a function definition in an environment value, so a `configure` that re-execs bash with an attacker-controlled environment inherits the risk (CVE-2014-6271, NVD; Autoconf manual, `export`); see [[Shellshock]].
- Treat `CONFIG_SHELL` as a command line, not a path: the unquoted `exec $CONFIG_SHELL` splits it, so an attacker-controlled value runs an attacker-chosen program with the script's privileges.
- Check the temporary-file rules before copying the idioms: the generated script uses names with `$$` for scratch files (`conf$$.file`), which is not an atomic create; Debian Policy 10.4 requires "a mechanism which will fail atomically if a file with the same name already exists" in world-writable directories, and `mktemp` is the usual answer; see [[Temporary-File-Attacks]].
- Fail closed on exotic input: file names with a leading `-` or `~`, spaces, or a colon in the directory break the `PATH` walk and `eval`-based helpers, and the manual states they are not supported in source, build, or install directories (Autoconf manual, File System Conventions).
- A generated build script is a supply-chain surface by itself: the Autoconf manual calls `eval` on text from an untrustworthy source "obviously unwise", and CVE-2024-3094 shows the same risk one level up, in `.m4` files that M4 expands into the shell.

## The principal's view

The decision is not "bash or POSIX sh" but "who owns the interpreter".
If you control the runtime, pin it: ship a script that begins with `#!/usr/bin/env bash` plus a version check, or a single static binary, and stop paying for portability that no customer uses.
If you do not control it (a source tarball, an installer, a Debian maintainer script, a Nix builder), then portability is a feature you must test, and the cheapest way to test it is the matrix, not the manual: bash 3.2 and a current bash, dash, BusyBox ash, zsh in `--emulate sh`, and one strict shell such as posh, as in [[Cross-Shell-CI-Matrices]] and [[Dash-and-Bashisms]].

The trade-off is a ceiling on expressiveness.
No arrays, no `local`, no `[[`, no process substitution, one-digit descriptors, and `printf` for everything means code that is longer, harder to read, and slower, because every `$(...)` is a fork on shells that cannot avoid it and `as_fn_arith` is only fast when `$(( ))` exists.
The cost is acceptable for a few hundred lines of environment probing and unacceptable for a parser, a dependency solver, or anything with a data structure; that is when to choose a real language, as Meson and CMake did for the build description itself.

Use Autoconf when you must probe a C toolchain on systems you cannot enumerate; do not use it to write general shell, and do not hand-edit `configure`.
When you adopt the subset, adopt the mechanism too: sanitize first, probe the features you use, re-exec or fail with a diagnostic, and test each claimed shell.
Prefer to shrink the shell surface: [[Installer-Script-Design]] covers when the installer should be a tiny `sh` that downloads a real program, and [[Debian-Maintainer-Scripts]] and [[Homebrew-Formulas]] show the same trade-offs under a package manager that pins `/bin/sh` for you.
For cross-builds the probes themselves must not run target code, which is the subject of [[Cross-Compilation-and-Sysroots]].

## Interview questions

> [!question] L5: Why does a generated `configure` reset `IFS` when POSIX already says the shell sets it?
>
> > [!success]- Answer
> > POSIX requires the shell to set `IFS` to space, tab, newline when it is invoked `(POSIX.1-2024 XCU 2.5.3)`.
> > dash and bash obey by overwriting the imported value, but the shell matrix shows posh inheriting `IFS` from the environment.
> > The reset costs one line and removes a class of "works on my shell" failures, and the first character of `IFS` also joins `"$*"`.
> >
> > Follow-up: Why must the first character be a space?

> [!question] L5: Predict the output.
>
> ```sh
> IFS=:
> list='a::b:'
> for d in $list; do printf '[%s]' "$d"; done
> printf '\n'
> ```
>
> > [!success]- Answer
> > bash, dash, and ksh93u+ print `[a][][b]`.
> > zsh, even after `emulate sh`, prints `[a][][b][]`.
> > Native zsh without `emulate sh` does not split an unquoted expansion at all and prints `[a::b:]`.
> > POSIX field splitting drops the empty field after a final delimiter `(POSIX.1-2024 XCU 2.6.5)`, which is also why a trailing colon in `PATH` is invisible to this loop.
> >
> > Follow-up: How would you make the loop treat a trailing colon as the current directory?

> [!question] L5: Why is `printf '%s\n' "$x"` portable when `echo "$x"` is not?
>
> > [!success]- Answer
> > POSIX says `echo` cannot be used portably if an argument has a backslash or the first argument is `-` followed by `e`, `E`, or `n`, and it leaves the output unspecified `(POSIX.1-2024 XCU echo)`.
> > The lab shows three different results from the same `echo '\n'` and `echo -n x`.
> > `printf` with a fixed `%s\n` format never interprets its data.
> >
> > Follow-up: What breaks when the format string itself starts with `-`?

> [!question] L6: Debug this script, which works on Linux with bash and fails on a Debian host and in a minimal container.
>
> ```sh
> #!/bin/sh
> dir=$(cd "$1" && pwd)
> if [ "$2" == "yes" ]; then
>   source ./helpers.sh
>   echo -e "building in $dir\n"
> fi
> ```
>
> > [!success]- Answer
> > Four separate bugs, each measured in the lab.
> > `==` inside `[ ]` fails in dash with status 2 and in native zsh with status 1; use `=`.
> > `source` is status 127 in dash; use `. ./helpers.sh`, keeping the `./` because bash 3.2 and bash outside POSIX mode search the current directory for a bare name.
> > `echo -e` prints `-e` in dash; use `printf`.
> > `dir=$(cd "$1" && pwd)` captures two lines when `CDPATH` is exported and used, so unset `CDPATH` first.
> >
> > Follow-up: Which of these four would `shellcheck -s sh` flag, and which not?

> [!question] L6: Explain what `exec $CONFIG_SHELL "$0" "$@"` does and why configure needs a guard variable.
>
> > [!success]- Answer
> > `exec` replaces the process image under the better shell and keeps the pid.
> > The new image starts from the top of the script, so without a guard it would probe, fail the probe again, and re-exec forever.
> > The guard is an environment variable because the environment is the only state `execve(2)` preserves.
> > M4sh sets it to `no` before the `exec`, tests it on entry, and unsets it afterwards so it does not leak into children; the lab bounds the experiment with a depth counter and asserts exactly two stages.
> >
> > Follow-up: Why does it also set `BASH_ENV=/dev/null`?

> [!question] L6: Why did Autoconf stop generating `${1+"$@"}`, and when would you still write it?
>
> > [!success]- Answer
> > The guard worked around Unix v7 and later shells treating an empty `"$@"` as `""`.
> > It now misbehaves on AIX 7.2 ksh93, which drops a trailing empty argument, so the 2.72.90 beta removed it (shipped in 2.73).
> > POSIX says an empty `"@"` expands to zero fields `(POSIX.1-2024 XCU 2.5.2)`.
> > You would still write it for posh under `set -u`, where plain `"$@"` with no arguments aborts, according to the shell matrix.
> >
> > Follow-up: How would you test both forms across the shells you support?

> [!question] L6: Why is plain `exit` not enough for a cleanup `trap` that must exit with the status of the failing command?
>
> > [!success]- Answer
> > Shells disagree about the value of `$?` inside the trap: bash treats `exit` as the last command run, while zsh and Solaris 10 `/bin/sh` treat the shell as still inside `exit`, so they see the status before it.
> > M4sh's `as_fn_exit` sets `$?` with a `return`-based helper and then calls `exit`, so both see the same status; the lab asserts `trap-sees=42` and exit status 42.
> > POSIX.1-2024 `exit` also says that with no argument the status is the one before the trap `(POSIX.1-2024 XCU 2.15, exit)`, but that is newer than most deployed shells.
> >
> > Follow-up: Why does the trap installation have to stay outside any function?

> [!question] L7+: Design the bootstrap for an installer that must run on any Linux or macOS machine, with no package manager, and must not break when `/bin/sh` is dash, bash 3.2, or BusyBox.
>
> > [!success]- Answer
> > Make the shell script as small as possible and let it only detect the platform, fetch a verified binary, and `exec` it, as in [[Installer-Script-Design]].
> > Start with a sanitizing prologue (reset `IFS`, `CDPATH`, `LC_ALL`, `BASH_ENV`), restrict to the POSIX subset with `printf` and `case`, and use `command -v` rather than `which`.
> > If you need bash features, probe for the shell and `exec` it with a guard, rather than assuming `/bin/bash`.
> > Test the same file under dash, BusyBox ash, bash 3.2, and zsh `--emulate sh` in CI, and verify checksums before running anything.
> >
> > Follow-up: What would make you give up the shell and ship a static binary instead?

> [!question] L7+: How was `configure` used as the delivery vehicle in the xz backdoor, and what controls would have caught it?
>
> > [!success]- Answer
> > The release tarballs for 5.6.0 and 5.6.1 contained a modified `build-to-host.m4` that is not in the repository; it injected an obfuscated script that runs at the end of `configure` and edits the `liblzma` Makefile (oss-security, 2024-03-29; CVE-2024-3094).
> > Review of the source repository could not see it, because the malicious part existed only in the generated and bundled files.
> > Controls: build from the tagged repository with a pinned Autoconf, regenerate `configure` in CI and diff it against the shipped one, treat `.m4` files in tarballs as code, and consider [[xz-Utils-Backdoor]] and [[Supply-Chain-Pinning-and-Verification]].
> >
> > Follow-up: Which part of this is a shell-portability problem and which is not?

> [!question] L7+: When is hand-written portable `sh` the wrong tool, and what replaces it?
>
> > [!success]- Answer
> > When the logic needs data structures, parsing, a dependency graph, or more than a few hundred lines of control flow, the subset makes the code longer and harder to review than the language that would replace it.
> > When every target runs a known bash or a pinned image, portability is not buying anything.
> > Replace it with Python or a compiled tool where an interpreter can be assumed, or with Meson or CMake when the problem is probing a C toolchain, and keep `sh` for the thin bootstrap that starts them.
> >
> > Follow-up: What is the smallest `sh` you would still keep, and what tests would you attach to it?

## Related

Prerequisites: [[Autoconf-and-configure]]

Next: [[Nix-Builders-and-stdenv-Phases]]

See also: [[Cross-Compilation-and-Sysroots]], [[Make-Recipe-Execution]], [[ONESHELL-and-SHELLFLAGS]], [[Installer-Script-Design]], [[Debian-Maintainer-Scripts]], [[Dash-and-Bashisms]], [[Zsh-Emulation-Modes]], [[Field-Splitting-and-IFS]], [[printf-versus-echo]], [[Traps-and-EXIT]], [[BASH_ENV-and-ENV]], [[xz-Utils-Backdoor]]

## Further reading

- Autoconf manual, "Portable Shell Programming" (`doc/autoconf.texi` in the Autoconf repository): the catalogue of shell and utility bugs this note summarizes.
  Every manual citation here is to the text on the repository's master branch (as of 2026-11), not to the 2.72 release manual.
- Autoconf `lib/m4sugar/m4sh.m4`: the sanitizing prologue, the shell search, and the re-exec, in about 2,200 lines.
- Autoconf `lib/autoconf/general.m4` and `status.m4`: the exit trap, the command logging, and the `awk` based `config.status`.
- Autoconf `NEWS`: the release dates and the decisions to require `$(...)`, to use `printf`, and to drop `${1+"$@"}`.
- POSIX.1-2024 XCU, "Shell Command Language" (`V3_chap02.html`): the specification the subset approximates, including 2.5.2, 2.5.3, 2.6.5, and the special built-ins.
- POSIX.1-2024 XCU `test`, `echo`, `cd`: the three utilities whose rules the prologue works around.
- Debian Policy 10.4, "Scripts": the de facto floor for `/bin/sh` on Debian, with `echo -n`, `test -a`, `local`, and numeric `trap` signals.
- bash source `shell.c` and `variables.c` (5.3): how bash chooses POSIX mode, reads `BASH_ENV`, and refuses an imported `IFS`.
- dash source `src/var.c` (0.5.12): where dash resets `IFS` after importing the environment.
- zsh manual, "Invocation" and `emulate`: what `emulate sh` changes and what it does not.
- Andres Freund, oss-security, 2024-03-29, "backdoor in upstream xz/liblzma leading to ssh server compromise": the primary report on a build-time attack through `configure`.
- NVD records CVE-2024-3094 and CVE-2014-6271: the authoritative descriptions of the two incidents this note cites.
