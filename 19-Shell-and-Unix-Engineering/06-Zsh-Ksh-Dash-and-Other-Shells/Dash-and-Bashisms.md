---
type: concept
track: [sde, distinguished]
level:
status: solid
last_reviewed:
sources:
  - "https://pubs.opengroup.org/onlinepubs/9799919799/utilities/V3_chap02.html"
  - "https://pubs.opengroup.org/onlinepubs/9799919799/utilities/echo.html"
  - "https://pubs.opengroup.org/onlinepubs/9799919799/utilities/test.html"
  - "https://pubs.opengroup.org/onlinepubs/9799919799/utilities/printf.html"
  - "https://pubs.opengroup.org/onlinepubs/9799919799/functions/system.html"
  - "https://git.kernel.org/pub/scm/utils/dash/dash.git/plain/src/parser.c?h=v0.5.12"
  - "https://git.kernel.org/pub/scm/utils/dash/dash.git/plain/src/expand.c?h=v0.5.12"
  - "https://git.kernel.org/pub/scm/utils/dash/dash.git/plain/src/var.c?h=v0.5.12"
  - "https://git.kernel.org/pub/scm/utils/dash/dash.git/plain/src/arith_yylex.c?h=v0.5.12"
  - "https://git.kernel.org/pub/scm/utils/dash/dash.git/plain/src/bltin/test.c?h=v0.5.12"
  - "https://git.kernel.org/pub/scm/utils/dash/dash.git/plain/src/bltin/test.c?h=v0.5.13"
  - "https://git.kernel.org/pub/scm/utils/dash/dash.git/plain/src/bltin/printf.c?h=v0.5.12"
  - "https://git.kernel.org/pub/scm/utils/dash/dash.git/plain/src/miscbltin.c?h=v0.5.12"
  - "https://git.kernel.org/pub/scm/utils/dash/dash.git/plain/src/options.c?h=v0.5.12"
  - "https://git.kernel.org/pub/scm/utils/dash/dash.git/plain/src/exec.c?h=v0.5.12"
  - "https://git.kernel.org/pub/scm/utils/dash/dash.git/plain/src/builtins.def.in"
  - "https://git.kernel.org/pub/scm/utils/dash/dash.git/plain/src/parser.c"
  - "https://git.kernel.org/pub/scm/utils/dash/dash.git/plain/src/expand.c"
  - "https://git.kernel.org/pub/scm/utils/dash/dash.git/plain/src/bltin/test.c"
  - "https://git.kernel.org/pub/scm/utils/dash/dash.git/refs/tags"
  - "http://gondor.apana.org.au/~herbert/dash/files/dash-0.5.12.tar.gz"
  - "https://manpages.debian.org/unstable/dash/dash.1.en.html"
  - "https://manpages.debian.org/unstable/devscripts/checkbashisms.1.en.html"
  - "https://www.debian.org/doc/debian-policy/ch-files.html"
  - "https://raw.githubusercontent.com/ubuntu/wiki-archives/main/UbuntuWiki/D/DashAsBinSh.wiki"
  - "https://services.nvd.nist.gov/rest/json/cves/2.0?cveId=CVE-2014-6271"
  - "https://docs.github.com/en/actions/reference/workflows-and-actions/workflow-syntax"
  - "https://docs.docker.com/reference/dockerfile/"
  - "https://docs.npmjs.com/cli/v10/using-npm/config"
  - "https://docs.python.org/3/library/subprocess.html"
  - "https://raw.githubusercontent.com/mirror/busybox/master/shell/ash.c"
  - "https://raw.githubusercontent.com/MirBSD/mksh/master/mksh.1"
  - "https://magicant.github.io/yash/doc/posix.html"
  - "https://magicant.github.io/yash/doc/_set.html"
  - "https://magicant.github.io/yash/doc/expand.html"
  - "https://magicant.github.io/yash/doc/redir.html"
  - "https://magicant.github.io/yash/doc/index.html"
  - "https://manpages.debian.org/trixie/posh/posh.1.en.html"
  - "https://sources.debian.org/src/dash/0.5.12-12/debian/patches/series"
  - "https://sources.debian.org/src/dash/0.5.12-12/debian/rules"
  - "https://sources.debian.org/src/dash/0.5.12-12/debian/changelog"
  - "https://sources.debian.org/api/src/dash/"
  - "https://git.kernel.org/pub/scm/utils/dash/dash.git/commit/?h=v0.5.13"
---

# Dash and Bashisms

> [!summary] Claim
> `dash` implements little beyond POSIX, so every bash extension in a `#!/bin/sh` script fails in one of three ways - a loud syntax error, a runtime `Bad substitution`, or (the dangerous way) a silent reinterpretation such as `cmd &> file` becoming "background `cmd`, then truncate `file`" - and only running the real `dash` plus a linter finds them all.

Part of [Zsh, Ksh, Dash, and Other Shells](README.md) in [Shell and Unix Engineering](../README.md).

## TL;DR

- Mechanism: dash's tokenizer and expander know only the POSIX grammar plus a few extensions (`local`, `echo -n`, `test -a`), so an unknown construct is rejected at parse time, rejected when its expansion runs, or parsed as a different valid program.
- Rule: a script whose shebang says `sh` may use POSIX.1-2024 plus the five extensions Debian Policy 10.4 allows; anything else needs a `bash` (or other) shebang and a declared dependency on that shell.
- Trap: the silent class is worse than the loud class - `&>`, `echo -e`, a two-digit file descriptor, `{a,b}`, `source`, and (before dash 0.5.13) `$'...'` all run and do the wrong thing, usually with status 0 or 127 and the script continuing.
- Portability fact: Debian and Ubuntu run `/bin/sh` as dash (Debian 13 ships package 0.5.12-12, which backports `pipefail` and the POSIX `-nt` rule and is built without `LINENO`, so the version string alone does not predict behavior), Alpine as BusyBox ash, macOS as bash 3.2.57 in POSIX mode - and bash in POSIX mode still accepts nearly every bashism, so testing under `bash --posix` or macOS `sh` proves nothing about dash.
- When not to use it: when the script needs arrays, associative arrays, `[[` with regex, process substitution, or `PIPESTATUS`, contorting it into POSIX costs more than declaring bash (or switching to Python); keep dash-clean code for boot paths, maintainer scripts, `Dockerfile` `RUN` lines, and anything that runs thousands of times.

## Mental model

```mermaid
flowchart TD
  A["Script text<br/>#!/bin/sh"] --> B["Tokenizer and parser<br/>parser.c: xxreadtoken, readtoken1"]
  B -->|"no grammar rule:<br/>a=(1 2), cat <<< x, a |& b"| C["Syntax error<br/>exit 2, nothing in that unit runs"]
  B -->|"valid POSIX tokens<br/>with a different meaning"| D["Silent reinterpretation<br/>cmd &> f, echo hi 10>&1,<br/>echo {a,b}, ((x=5))"]
  B -->|"simple command"| E["Command search<br/>function, builtin, PATH"]
  E -->|"not a dash builtin:<br/>source, let, [[, declare"| F["status 127<br/>script continues"]
  B -->|"parameter expansion<br/>with an unknown modifier"| G["Expansion time<br/>expand.c varvalue:<br/>Bad substitution, exit 2"]
  E -->|"POSIX builtin or<br/>Policy 10.4 extension"| H["Runs as specified"]
```

The parser is the first filter: constructs with no grammar rule (array assignment, here-string, `|&`) stop the unit with `Syntax error` and exit status 2.
Constructs that are legal POSIX tokens with a different meaning (`&>`, a two-digit file descriptor, `{a,b}`, `((x=5))`) sail through and mean something else.
Words that dash does not know as commands (`source`, `let`, `[[`, `declare`) are looked up like any other command, fail with 127, and the script goes on.
A `${name/pat/rep}` is accepted by the parser as a parameter expansion with no valid modifier, and fails only when that expansion actually runs, so an unexecuted branch survives and an executed one kills the shell with 2 after earlier side effects have already happened.

## How it works

### Where `/bin/sh` comes from

A shebang line `#!/bin/sh` hands the file to whatever `/bin/sh` is on the machine, so the interpreter is a property of the host, not of the script.
The library calls do the same: POSIX.1-2024 says `system()` behaves as if a child ran `execl(<shell path>, "sh", "-c", "--", command, (char *)0)` (POSIX.1-2024 XSH system).
Tools that wrap that call inherit the host's `sh`:

| Caller | Shell it runs | Source |
|---|---|---|
| `system()`, `popen()` | `sh -c` | (POSIX.1-2024 XSH system) |
| Python `subprocess` with `shell=True` | `/bin/sh` on POSIX | Python 3 `subprocess` documentation |
| npm lifecycle and `npm run` scripts | `script-shell`, default `/bin/sh` on POSIX | npm 10.9 config documentation |
| Dockerfile `RUN` (shell form) | `["/bin/sh", "-c"]` on Linux | Dockerfile reference, `SHELL` |
| GitHub Actions `run:` with no `shell:` | `bash -e {0}`, falling back to `sh -e {0}` when bash is not on `PATH` | GitHub workflow syntax reference |
| GitHub Actions `shell: bash` | `bash --noprofile --norc -eo pipefail {0}` | GitHub workflow syntax reference |

What `/bin/sh` is varies (as of 2026-11): Debian and Ubuntu use dash (Ubuntu since 6.10, per the archived Ubuntu wiki page DashAsBinSh), Alpine uses BusyBox ash (see [[BusyBox-ash]]), and macOS ships bash 3.2.57 as `/bin/sh` in POSIX mode (measured here: `/bin/sh -c 'echo $BASH_VERSION'` prints `3.2.57(1)-release`; see [[Bash-3-2-on-macOS]]).
The Debian 13 image of the vault's shell matrix has dash 0.5.12; the Alpine image has BusyBox ash 1.37.0.
Debian's dash is not upstream 0.5.12: trixie's package 0.5.12-12 (bookworm has 0.5.12-2) applies `0021-jobs-Implement-pipefail-option.patch` (changelog 0.5.12-7, 2024-05-17), `0022-builtin-Align-test-nt-and-ot-with-POSIX.1-2024.patch` (0.5.12-10, 2025-01-03), `0008-Support-e-in-echo-and-printf-builtins.diff` (the `\e` escape, not `echo -e`) and `9001-Add-privmode.diff`, and `debian/rules` configures with `--disable-lineno` (sources.debian.org, dash 0.5.12-12).
Measured on the Debian 13 matrix image: `set -o` lists 19 options including `privileged` and `pipefail`, `false | true` under `set -o pipefail` gives 1, `[ f -nt missing ]` is true, and `$LINENO` expands empty.
bash invoked as `sh` "enters posix mode after reading the startup files" (bash(1) man page for 5.3.15, INVOCATION), which changes a few behaviors (see [[Bash-POSIX-Mode]]) but leaves extensions such as `[[` and `${x/a/b}` in place; that is why bash-as-sh cannot validate dash compatibility.

### Lineage and the design goal

The dash manual describes itself as "a POSIX-compliant implementation of /bin/sh that aims to be as small as possible", "a direct descendant of the NetBSD version of ash (the Almquist SHell), ported to Linux in early 1997" and "renamed to dash in 2002" (dash(1), HISTORY).
Ubuntu moved `/bin/sh` to dash for efficiency, because bash is "rather large and slow to start up and operate by comparison with dash" (archived Ubuntu wiki, DashAsBinSh).
The same page says "A large number of shell instances are started as part of the Ubuntu boot process" and that the 6.10 boot speed-up was "largely due to the changed `/bin/sh`".
My own measurement agrees on direction (see Numbers and limits): a dash start costs roughly 40 to 60 percent of a bash 5.3 start on this Mac (measured 2.0 to 4.1 ms against 6.5 to 7.2 ms, a noisy sample).

Debian Policy 10.4 is the contract that makes this safe: scripts "may assume that /bin/sh implements the POSIX.1-2017 Shell Command Language plus" five additions - `echo -n` without a newline, `test -a` and `-o`, `local` (including `local a b c=delta d`), the XSI `kill -signal` forms, and numeric signals for `trap` (Debian Policy 10.4).
Anything beyond that requires a different shebang and a package dependency on that shell.
The policy points at two checkers: `checkbashisms` from devscripts and running the script under `posh` (see [[Strict-POSIX-Shells-posh-and-yash]]).

### Parsing: what dash can and cannot tokenize

`xxreadtoken()` in `src/parser.c` recognizes only the operators `&&`, `||`, `;;`, `&`, `|`, `;`, `(`, `)` and newline; every other character run goes to `readtoken1()` (dash-0.5.12 parser.c, `xxreadtoken`).
The consequences are mechanical:

- `|&` reads as `|` then `&`, and after `|` the grammar needs a command but finds `&`, so dash reports `Syntax error: "&" unexpected` (measured, dash 0.5.12 and 0.5.13.5).
- `&>` reads as `&` (TBACKGND) and then a plain `>` redirection.
  `cmd &> file` is therefore "run `cmd` in the background" followed by a command with no name whose only content is `> file`.
  POSIX.1-2024 XCU 2.9.1.3 says redirections of a command with no command name are performed, so `file` is created or truncated, and `cmd`'s output is not redirected at all.
  The lab shows `out` appearing on the terminal and `file` empty.
- `<<<` is `<<` (here-document) followed by a `<` where the delimiter word must be; dash stops with `Syntax error: redirection unexpected`.
- `((x=5))` is two `(` tokens, that is a subshell inside a subshell running the assignment `x=5`; the parent's `x` is unchanged and `((i++))` runs a command named `i++` (measured: `[]` and `i++: not found`, status 127).
- `a=(1 2 3)` has a `(` after a word, which has no grammar rule: `Syntax error: "(" unexpected`.
- `function f { ...; }` is not a keyword: `function` is an ordinary word, `f` and `{` are its arguments, and the closing `}` then appears at command position and is a syntax error.

The reserved words are exactly POSIX's: `!`, `{`, `}`, `case`, `do`, `done`, `elif`, `else`, `esac`, `fi`, `for`, `if`, `in`, `then`, `until`, `while` (the generated `parsekwd` table, 16 entries, in the 0.5.12 release tarball's `src/token_vars.h`).
POSIX.1-2024 XCU 2.4 lets an implementation also recognize `[[`, `]]`, `function`, `namespace`, `select` and `time` as reserved words; dash recognizes none of them.
So `time` runs the external `time` utility if one exists, and `[[` is looked up as a command name.
On Alpine that lookup succeeds: BusyBox installs a `[[` applet as `/usr/bin/[[`, which pattern-matches `==`, so in the Alpine matrix image dash runs `[[ abc == a* ]]` with status 0 and no error (lab), while on Debian and macOS it fails with 127.

File descriptor numbers are decided by the tokenizer too: at the end of `readtoken1()`, a word followed by `<` or `>` is taken as a descriptor only when it is empty or a single digit (`len <= 2 && (*out == '\0' || is_digit(*out))`, dash-0.5.12 parser.c, `readtoken1`).
`exec 200>lock` therefore parses as `exec 200` (a command named `200`) with `>lock` applied, and `echo hi 10>&1` prints `hi 10`.
bash accepts any number, which is how the `flock -n 200` idiom spread.

`$'...'` is parsed only in 0.5.13 and later: in the 0.5.13 tag the parser tests `c == '\'' && newsyn['&']` after a `$` and routes the body through `dollarsq_escape()`/`conv_escape()` (dash v0.5.13 parser.c); dash 0.5.12 has no such branch, so `$'a\tb'` is the literal `$` followed by the single-quoted `a\tb`.
POSIX.1-2024 made the construct standard (XCU 2.2.4); the full mechanics are in [[Dollar-Single-Quotes]].

### Expansion: parameter modifiers and arithmetic

Inside `${...}`, `parsesub` in `readtoken1` accepts the modifiers `-`, `+`, `?`, `=` (with optional `:`), `#`, `##`, `%`, `%%` and the length form `${#name}` (dash-0.5.12 parser.c, label `parsesub`, `static const char types[] = "}-+?="`).
For any other character after the name (`/`, `^`, `,`, `@`, `!`, `:` followed by a digit) the subtype stays 0.
The parser does not complain; `varvalue()` in `src/expand.c` does, when the expansion runs: `if (!subtype) { if (discard) return -1; sh_error("Bad substitution"); }` (dash-0.5.12 expand.c, `varvalue`).
The `discard` case is why `if false; then echo "${x/a/b}"; fi` survives: an expansion that is never evaluated is never examined.
POSIX.1-2024 XCU 2.8.1 explicitly allows this split: "An expansion error is one that occurs when the shell expansions defined in 2.6 Word Expansions are carried out (for example, `${x!y}`, because '!' is not a valid operator); an implementation may treat these as syntax errors if it is able to detect them during tokenization, rather than during expansion."
The same section's table lists an expansion error as "shall exit" for a non-interactive shell, and dash exits with status 2.
`dash -n` therefore cannot find these errors (measured: a file with `echo "${x/an/AN}"`, `[[ ... ]]`, `echo -e`, `&>` and `source` passes `dash -n` with status 0, while `a=(1 2)` is caught).

Arithmetic expansion is `src/arith_yacc.c` plus the lexer in `src/arith_yylex.c`.
The lexer reads numbers with `strtoimax(buf, &end, 0)`, so base 0 gives C rules: `010` is 8, `0x10` is 16, and `08` is an error (`expecting EOF: "08"`, measured).
Values are `intmax_t`.
It recognizes the comparison, shift, bitwise, logical, ternary and compound-assignment operators (measured: `$((x+=2))`, `$((x>1?5:6))`, `$((~0))` all work), but not `++`, `--`, `**` or the comma operator (measured: `expecting primary: "i++"`, `"x**2"`, `expecting EOF: "1,2"`).
POSIX.1-2024 XCU 2.6.4 says "The sizeof() operator and the prefix and postfix `++` and `--` operators are not required", so dash is conforming here; the Ubuntu wiki's rewrite is `foo=$n; n=$((n+1))`.
See [[Arithmetic-Expansion]].

Brace expansion does not exist in dash: `echo {a,b}` prints `{a,b}`.
POSIX.1-2024 XCU 2.6 now carves out room for it: a word with an unquoted `{` not preceded by an unquoted `$`, then one or more unquoted commas or two adjacent periods surrounded by other characters, then an unquoted `}`, "may be subject to an additional implementation-defined form of expansion that can create multiple fields from a single word", applied "before all the other word expansions" (in the text I fetched the three conditions and the "may" clause are split across two list items by the page's formatting).
Nothing is required, so a conforming shell may leave `{a,b}` alone, as dash does.

Pattern matching changed in 0.5.13: `[^b]` is a literal bracket expression in 0.5.12 and a negation in 0.5.13 (0.5.12 `_rmescapes()` in `expand.c` (reached through `preglob()`) escapes a `^` when `FNMATCH_IS_ENABLED` is set, which makes it literal, while the v0.5.13 `pmatch` tests `*p == '!' || *p == '^'`; measured on both).
POSIX.1-2024 XCU 2.14.1 says a bracket expression "starting with an unquoted circumflex produces unspecified results" and that `!` is the portable negator, so write `[!b]`.
The same release made `expand.c` multibyte aware (`mbnext()`): measured with `LC_ALL=en_US.UTF-8` on a two-byte character, dash 0.5.12 reports `${#x}` as 2 and `${x#?}` strips one byte, while 0.5.13.5 reports 1 and strips the whole character.

### Builtins: what exists, what does not

`src/builtins.def.in` lists the builtins with flags `-s` (POSIX special), `-u` (standard utility) and `-a` (assignment builtin) (dash builtins.def.in).
The 0.5.12 default build (`SMALL` defined because `--with-libedit` is off) has 39 names:
`:`, `.`, `[`, `alias`, `bg`, `break`, `cd`, `chdir`, `command`, `continue`, `echo`, `eval`, `exec`, `exit`, `export`, `false`, `fg`, `getopts`, `hash`, `jobs`, `kill`, `local`, `printf`, `pwd`, `read`, `readonly`, `return`, `set`, `shift`, `test`, `times`, `trap`, `true`, `type`, `ulimit`, `umask`, `unalias`, `unset`, `wait` (counted from the built tree).
`fc` exists only in a build with libedit.
Absent, and therefore commands that fail with 127: `source`, `let`, `declare`, `typeset`, `shopt`, `pushd`, `popd`, `dirs`, `disown`, `mapfile`, `readarray`, `compgen`, `complete`, `builtin`, `enable`, `help`, `history`, `bind`, `caller`, `select`.

`echo` is `echocmd()` in `src/bltin/printf.c`: it treats only an exact first argument `-n` as an option, then pushes every argument through `print_escape_str()`, which runs the System V escape converter (`conv_escape_str`, including `\c` to stop output) (dash-0.5.12 printf.c, `echocmd`).
So `echo -e 'a\tb'` prints `-e a<TAB>b`, `echo -ne x` prints `-ne x`, and `echo 'a\tb'` always expands the escape.
POSIX.1-2024 makes the first operand `-e`, `-E` or `-n` implementation-defined (and, on XSI systems, a plain string) and backslashes implementation-defined (echo, OPERANDS and RATIONALE); dash's `-n` is exactly why Debian Policy 10.4 lists `echo -n` as an allowed extension.
`printf` in the same file supports `%b` (backslash expansion), so `printf '%b' 'a\tb'` works, but not `%q`: `printf: %q: invalid directive` (measured).
See [[printf-versus-echo]].

`test`/`[` is `src/bltin/test.c` with this operator table (dash `ops[]`): unary `-r -w -x -e -f -d -c -b -p -u -g -k -s -t -z -n -h -O -G -L -S`, binary `= != < > -eq -ne -ge -gt -le -lt -nt -ot -ef`, and `!`, `-a`, `-o`, `(`, `)`.
There is no `==`, no `=~`, no `-v`, no `-R`, no `-N`: `[ a == a ]` prints `[: a: unexpected operator` and returns 2.
POSIX.1-2024 removed `-a`, `-o`, `(` and `)` from `test` as "the obsolescent (and optional)" forms (Austin Group Defect 1330) but added `-nt`, `-ot`, `-ef`, `s1 > s2` and `s1 < s2` (defect 375), so Debian Policy's requirement of `-a`/`-o` now runs against the newest standard.
Two behaviors changed in 0.5.13 to match POSIX.1-2024: `-nt` is true when the second file does not exist (0.5.12 returned false, see the diff of `newerf()`), and `<`/`>` use `strcoll()` instead of `strcmp()`.
Debian backported the `-nt`/`-ot` change into its 0.5.12-10 package, so `[ f -nt missing ]` is already true in Debian 13's `sh` (measured on the matrix image).

`read` accepts only `-p prompt` and `-r` (`nextopt("p:r")` in `readcmd`, dash-0.5.12 miscbltin.c); the prompt is printed only `if (prompt && isatty(0))`, so `read -p` on a piped stdin prints nothing.
`read -n 1`, `-s`, `-t`, `-d` and `-a` fail with `Illegal option` and status 2; `read` with no variable name is `sh_error("arg count")`, not `REPLY`.

`local` is `localcmd()`/`mklocal()` in `src/var.c`: variables are dynamically scoped and restored when the function returns; `local -` saves and restores the `set` option flags (measured: `set -u` inside the function is gone afterwards in dash, as in bash 5.3); outside a function `local` fails with `not in a function`.
`local a=1 b=2` makes both local in dash 0.5.12 and 0.5.13.5 (the lab asserts it), which is the Policy 10.4 requirement; the Ubuntu wiki's warning that `b` becomes global describes older dash.

`trap` takes signal names without the `SIG` prefix and numbers; there is no `ERR`, `DEBUG` or `RETURN` pseudo-signal (`trap: ERR: bad trap`, measured) and `trap -p` is `Illegal option -p` in 0.5.12 and 0.5.13.5.
`type` takes no options in 0.5.12 (`typecmd()` loops over its arguments), so `type -t cd` prints `-t: not found` and then `cd is a shell builtin`; 0.5.13.5 rejects `-t` as an illegal option.
Use `command -v name`, which POSIX requires.

### Variables that are not there

dash's own variable table (`varinit[]` in `src/var.c`) holds `IFS`, `MAIL`, `MAILPATH`, `PATH`, `PS1`, `PS2`, `PS4`, `OPTIND`, `LINENO` (compiled in unless `--disable-lineno`), and, outside `SMALL` builds, `TERM` and `HISTSIZE`.
There is no `RANDOM`, `SECONDS`, `BASH_*`, `EUID`, `UID`, `HOSTNAME`, `OSTYPE`, `PIPESTATUS`, `FUNCNAME` or `REPLY` (measured: each expands empty).
`LINENO` works in an upstream 0.5.12 build, and the lab's `LINENO` test (`true` then `echo "$LINENO"` in a `-c` string) asserts `2` there and an empty line on a Debian-packaged dash, because Debian configures its package with `--disable-lineno` (`debian/rules`; the changelog re-enabled it in 0.5.11+git20210903-2 and reverted that in -3), so on Debian 13 `$LINENO` expands empty (measured) and the Ubuntu wiki's remark that dash lacks it still holds for Debian-packaged dash.
Ubuntu 24.04's package 0.5.12-6ubuntu5 is built the same way and also expands `$LINENO` empty (measured in the CI-host replica, 2026-12), although it predates the `pipefail` backport and so behaves like upstream 0.5.12 everywhere else; the lab therefore decides the `LINENO` cell from the packaging lineage (`lab_dash_lineage` reports `debian-patch` for any `0.5.12-N` package version), not from its pinned column.
The other shells disagree about the same line: zsh, ksh93, yash and bash 5.1 and later print `2`, bash 3.2 and 4.4 and BusyBox ash number a `-c` string from 0 and print `1`, and in mksh and posh `LINENO` stays `0` (lab, every shell of the matrix).
The startup files are `/etc/profile` and `.profile` for a login shell and `$ENV` for an interactive shell; there is no `BASH_ENV` analogue for non-interactive scripts (dash(1)).

### Why this fails closed or open

Because an unknown command is status 127 and not a parse error, a bashism that is a command (`[[`, `source`, `let`) changes control flow instead of stopping it.
`if [[ $x == a* ]]; then A; else B; fi` runs `B` in dash (127 is false); `[[ $1 == -* ]] && exit 2` never exits.
Only `set -e` turns the 127 into a stop, and only for the top-level statement.

## Numbers and limits

| Quantity | Value | Source or measurement |
|---|---|---|
| dash 0.5.12 release | 2022-12-11 | commit date of the v0.5.12 tag, git.kernel.org, fetched 2026-11-28 |
| dash 0.5.13 release (adds `pipefail`, `$'...'`, multibyte, POSIX `-nt`) | 2025-09-21 | commit date of the v0.5.13 tag; features read from the tagged source |
| dash 0.5.13.6 release | 2026-11-11 | commit date of the v0.5.13.6 tag |
| Debian 13 matrix image `sh` | dash package 0.5.12-12 (backported `pipefail` and `-nt`, `LINENO` disabled) | vault shell matrix, 2026-10; `dpkg -l dash` and sources.debian.org (as of 2026-11) |
| Reserved words | 16 | generated `parsekwd` in the 0.5.12 tarball |
| Builtin names, default 0.5.12 build | 39 | counted from the build tree made here |
| `set -o` option names | 17 in 0.5.12, 18 in 0.5.13 (adds `pipefail`), 19 in Debian's 0.5.12-12 (adds `privileged` and `pipefail`) | `optnames[]` in `src/options.c` at both tags; `set -o` on the Debian 13 matrix image |
| Redirection descriptor digits | 1 (0 to 9) | `readtoken1`, `len <= 2` test |
| `read` options | 2 (`-p`, `-r`) | `nextopt("p:r")` |
| Arithmetic width | `intmax_t` | `strtoimax` in `arith_yylex.c` |
| Debian Policy 10.4 `/bin/sh` extensions | 5 | Debian Policy 10.4 |
| Binary size, default 0.5.12 build | 179,416 bytes | `ls -l` here, unstripped, macOS arm64 |
| Binary size, bash 5.3.15 | 1,010,080 bytes | `ls -lL` of the installed binary; flags unknown, indicative only |

Startup cost, measured here: 1000 sequential `"$sh" -c :` spawns timed with `perl` `Time::HiRes`, two runs, milliseconds per start including loop overhead, macOS 26 on Apple silicon (Darwin 27.3.0), 2026-11-28.
This is macOS fork and exec cost, taken on a machine shared with other jobs (the dash built here moved from 2.46 to 4.10 between runs), so read the ratio as a range; the Linux ratio is not measured here.

| Shell | Run 1 | Run 2 |
|---|---|---|
| Apple `/bin/dash` | 1.97 | 2.50 |
| dash 0.5.12 (built here) | 2.46 | 4.10 |
| dash 0.5.13.5 (Homebrew) | 3.24 | 3.07 |
| ksh93u+ 2012-08-01 (`/bin/ksh`) | 2.88 | 2.80 |
| bash 3.2.57 (`/bin/sh`) | 4.26 | 4.07 |
| zsh 5.9.2 | 6.26 | 6.31 |
| bash 5.3.15 | 6.51 | 7.15 |

## Portability

POSIX.1-2024 column cites the section; the other columns are asserted by the lab's pinned table (`bashism-probe.bats`) and were measured while writing it.
The dash 0.5.12 column is an upstream build from the release tarball.
Debian 13's patched 0.5.12-12 has its own pinned column in the lab (`dash12deb`): it differs from upstream in two rows (`set -o pipefail` is `ok`, `[ f -nt missing ]` is true), and its other cells repeat the upstream ones, which was measured by hand on the Debian matrix image for `$'a\tb'`, `echo -e`, `&>`, `{a,b}`, `10>&1`, `[^b]` and `local a=1 b=2` and not run through the lab there.
`ok` means the same result as bash 5.3, `reject` means non-zero status and empty stdout, and anything else is the silent different result.

| Construct | POSIX.1-2024 | bash 3.2 | bash 5.3 | zsh | zsh `--emulate sh` | dash 0.5.12 (upstream) | dash 0.5.13 | ksh93u+ |
|---|---|---|---|---|---|---|---|---|
| `[[ abc == a* ]]` | may be reserved (XCU 2.4), unspecified | ok | ok | ok | ok | reject (127) | reject (127) | ok |
| `${x/an/AN}` | not in XCU 2.6.2 | ok | ok | ok | ok | reject (2) | reject (2) | ok |
| `${x:1:3}` | not in XCU 2.6.2 | ok | ok | ok | ok | reject (2) | reject (2) | ok |
| `${x^^}` | not in XCU 2.6.2 | reject | ok | reject | reject | reject | reject | reject |
| `a=(x y z)`, `${a[1]}` | no arrays | `y` | `y` | `x` (1-based) | `y` | reject | reject | `y` |
| `$'a\tb'` length | required (XCU 2.2.4) | 3 | 3 | 3 | 3 | 5 (literal `$`) | 3 | 3 |
| `echo {a,b}` | permitted, not required (XCU 2.6) | `a b` | `a b` | `a b` | `{a,b}` | `{a,b}` | `{a,b}` | `a b` |
| `cat <(echo hi)` | no | ok (not in POSIX mode) | ok | ok | ok | reject | reject | ok |
| `cat <<< hi` | no | ok | ok | ok | ok | reject | reject | ok |
| `{ echo out; } &> f` | no | `f` gets `out` | `f` gets `out` | `f` gets `out` | `f` gets `out` | `out` on terminal, `f` empty | same | `out` on terminal, `f` empty |
| `source f` | no (use `.`) | ok | ok | ok | ok | 127, continues | 127, continues | ok |
| `function fn { ...; }` | may be reserved | ok | ok | ok | ok | reject | reject | ok |
| `set -o pipefail` | required (XCU 2.15 `set`, XCU 2.9.2) | ok | ok | ok | ok | reject (2) | ok | ok |
| `echo -e 'a\tb'` length | implementation-defined (echo) | 3 (`sh` mode on macOS: 6) | 3 | 3 | 3 | 6 | 6 | 3 |
| `$((i++))` | not required (XCU 2.6.4) | ok | ok | ok | ok | reject | reject | ok |
| `$((2**3))` | not required | ok | ok | ok | ok | reject | reject | ok |
| `[ a == a ]` | `=` only (test) | ok | ok | reject | ok | reject (2) | reject (2) | ok |
| `${RANDOM+set}` | not defined | `set` | `set` | `set` | `set` | empty | empty | `set` |
| `${PIPESTATUS+set}` | not defined | `set` | `set` | empty | empty | empty | empty | empty |
| `${!n}` | not in XCU 2.6.2 | `val` | `val` | reject | reject | reject | reject | `n` (the name) |
| `echo hi 10>&1` | descriptor is one digit | `hi` | `hi` | `hi 10` | `hi 10` | `hi 10` | `hi 10` | `hi 10` |
| `type -t cd` | `type` has no options | `builtin` | `builtin` | empty | empty | `-t: not found` and `cd is a shell builtin` | empty | empty |
| `let x=1+2` | no | `3` | `3` | `3` | `3` | empty (127) | empty (127) | `3` |
| `local a=1 b=2` | no (Policy 10.4 requires) | both local | both local | both local | both local | both local | both local | no `local` builtin |
| `[ f -nt missing ]` | true (test, defect 375) | true | true | false | false | false | true | true |
| `case a in [^b])` | unspecified (XCU 2.14.1) | negates | negates | negates | negates | literal | negates | negates |
| `printf %q 'a b'` | no `%q` (printf) | `a\ b` | `a\ b` | `a\ b` | `a\ b` | empty | empty | `'a b'` |

macOS `/bin/sh` (bash 3.2.57 in POSIX mode) differs from `bash` in exactly two probed rows: it does not expand `<(...)` and `echo -e` prints `-e` (length 6); both are in the table's bash 3.2 cells and the lab accepts either outcome for bash 3.x.

The lab also pins every other shell of the matrix, measured by running the probe under `ksh93`, `busybox ash`, `yash`, `mksh` and `posh` by name in the Alpine and Debian matrix images (2026-12-02); BusyBox and mksh gave the same cells in both images except `printf %q` under mksh, which has no `printf` builtin and so prints whatever the `printf` on `PATH` does (GNU coreutils quotes, BusyBox rejects `%q`):

| Construct | ksh93u+m 1.0.10 | BusyBox ash 1.37.0 | yash 2.58.1 | mksh R59 | posh 0.14.1 |
|---|---|---|---|---|---|
| `[[ abc == a* ]]` | ok | ok | ok | ok | reject |
| `${x/an/AN}` | ok | ok | ok | ok | reject |
| `${x:1:3}` | ok | ok | reject | ok | reject |
| `${x^^}` | reject | reject | reject | reject | reject |
| `a=(x y z)`, `${a[1]}` | `y` | reject | `x` | `y` | reject |
| `$'a\tb'` length | 3 | 3 | 3 | 3 | 5 |
| `echo {a,b}` | `a b` | `{a,b}` | `{a,b}` | `a b` | `{a,b}` |
| `cat <(echo hi)` | ok | ok | ok | reject | reject |
| `cat <<< hi` | ok | reject | ok | ok | reject |
| `{ echo out; } &> f` | `f` gets `out` | `f` gets `out` | `out` on terminal, `f` empty | `f` gets `out` | `out` on terminal, `f` empty |
| `source f` | ok | ok | 127, continues | ok | 127, continues |
| `function fn { ...; }` | ok | ok | ok | ok | reject |
| `set -o pipefail` | ok | ok | ok | ok | reject |
| `echo -e 'a\tb'` length | 3 | 3 | 6 | 3 | 6 |
| `$((i++))` | ok | ok | ok | ok | ok |
| `$((2**3))` | ok | ok | reject | reject | reject |
| `[ a == a ]` | ok | ok | ok | ok | reject |
| `${RANDOM+set}` | `set` | `set` | `set` | `set` | empty |
| `${PIPESTATUS+set}` | empty | empty | empty | `set` | empty |
| `${!n}` | `n` (the name) | reject | reject | `n` (the name) | reject |
| `echo hi 10>&1` | `hi 10` | `hi` | `hi` | `hi 10` | `hi 10` |
| `type -t cd` | `builtin` | `cd` | empty | empty | empty |
| `let x=1+2` | `3` | `3` | empty (127) | `3` | empty (127) |
| `local a=1 b=2` | no `local` builtin | both local | both local | both local | both local |
| `[ f -nt missing ]` | true | false | true | true | false |
| `case a in [^b])` | negates | negates | negates | literal | literal |
| `printf %q 'a b'` | `'a b'` | empty | empty | external `printf` | external `printf` |

ksh93u+m differs from ksh93u+ 2012 in two rows: it accepts `&>` and implements `type -t`, so the lab gives it its own column.
The yash column is `yash` started by that name; the cells below that cite yash's POSIXly-correct mode describe `yash` started as `sh`, which disables most of these extensions.

The cells below give each shell's documentation or source background, from the shell matrix findings, or from a single run on the matrix images (BusyBox as Alpine's `sh`, `mksh` and `posh` by name on the Debian image, 2026-11-28), and say which:

| Construct | BusyBox ash (`ash.c`, master) | mksh (mksh.1) | yash (POSIXly-correct mode page) | posh |
|---|---|---|---|---|
| `[[` | `BASH_TEST2` is `ENABLE_ASH_BASH_COMPAT * ENABLE_ASH_TEST`, so it needs both options; works in Alpine 1.37.0 (measured) | documented reserved word | "The double-bracket command cannot be used" | status 127, not a command (measured, 0.14.1) |
| `${x/a/b}`, `${x:1:3}` | `BASH_PATTERN_SUBST` and `BASH_SUBSTR` both follow `ENABLE_ASH_BASH_COMPAT`; both work in Alpine 1.37.0 (measured) | both work (measured, Debian mksh R59 2025/04/26) | "Parameter expansion cannot be nested. No indexes or modifiers with word2 are allowed" | rejected, status 1 (measured, 0.14.1) |
| `function f` | `BASH_FUNCTION` follows `ENABLE_ASH_BASH_COMPAT` | `function name` documented | "The function keyword cannot be used for function definition" | rejected, status 1 (measured, 0.14.1) |
| `&>file` | `BASH_REDIR_OUTPUT` follows `ENABLE_ASH_BASH_COMPAT`; redirects both streams in Alpine 1.37.0 (measured) | redirects both streams (measured, R59 2025/04/26) | not among the redirection operators on yash's redirection page (yash documentation, Redirection) | same as dash: output on the terminal, file empty (measured, 0.14.1) |
| `source` | `BASH_SOURCE` follows `ENABLE_ASH_BASH_COMPAT` | `source` documented, marked a GNU bash extension | not in yash's built-in list, which has `.` only (yash documentation, Built-ins) | status 127 (measured, 0.14.1) |
| `pipefail` | `BASH_PIPEFAIL` follows `ENABLE_ASH_BASH_COMPAT`; accepted in Alpine 1.37.0 (measured) | `-o pipefail` documented | supported: the `set` page lists `-o pipefail` among the POSIX options and names only `nolog` as unsupported (yash documentation, set built-in) | rejected, status 1 (measured, 0.14.1) |
| array assignment | rejected, status 2 (measured, Alpine 1.37.0); no array code seen while searching `ash.c` | arrays documented (ksh style) | "Simple commands cannot assign to arrays" | rejected, status 1 (measured, 0.14.1) |
| `<<<` | rejected, status 2 (measured, Alpine 1.37.0); no `<<<` seen in `ash.c` | "here string" documented | "here strings" and "process redirection" "cannot be used" | rejected, status 1 (measured, 0.14.1) |
| `<(cmd)` | `BASH_PROCESS_SUBST` follows `ENABLE_ASH_BASH_COMPAT` only when `HAVE_DEV_FD` is set | not documented in `mksh.1` (no `<(` and no process substitution in the manual) | process redirection, rejected in POSIX mode (shell matrix) | not documented in posh(1) 0.14.1, which describes a SUSv3-compliant shell (Debian manpages) |
| brace expansion | none: `echo {a,b}` prints `{a,b}` (measured, Alpine 1.37.0) | `-o braceexpand` documented; `echo {a,b}` prints `a b` as `mksh` (measured) | off unless the `brace-expand` option is set; the option is not marked enabled by default (yash documentation, set built-in and Expansion) | none: prints `{a,b}` (measured, 0.14.1) |
| `RANDOM` | build option `ASH_RANDOM_SUPPORT` ("Pseudorandom generator and $RANDOM variable"); set in Alpine 1.37.0 (measured) | documented variable | "The RANDOM variable cannot be used" | unset (measured, 0.14.1) |
| `$'...'` | supported except `\c`, `\e`, `\E`, `\u`, `\U` (shell matrix, 1.37.0) | supported (shell matrix) | supported, but no `\u` or `\U` (shell matrix, 2.58.1) | not supported (shell matrix, 0.14.1) |
| `alias` builtin | present (measured, Alpine 1.37.0) | present, with builtin aliases (shell matrix) | present, listed as a mandatory built-in (yash documentation, Built-ins) | absent: status 127 (shell matrix, 0.14.1) |
| `$((i++))` | supported (measured, Alpine 1.37.0) | supported (measured, R59 2025/04/26) | "++ and -- operators cannot be used" | supported (measured, 0.14.1) |

`ASH_BASH_COMPAT` is `default y` in the BusyBox Kconfig text inside `ash.c`, so a distribution can build with it off and a BusyBox cell describes a build, not the project.
Alpine's 1.37.0 and Debian's `busybox` differ in at least one respect (the environment-name filter, see [[BusyBox-ash]]), which is why the lab branches on behavior and not on a distribution file.
yash started as `sh` enables its POSIXly-correct mode, in which "most yash-specific functionalities are disabled" (yash documentation, POSIXly-correct mode), so a yash cell in this table is the `sh` invocation, not `yash` proper.

Utilities used by the lab's rewrites: `tr '[:lower:]' '[:upper:]'` is POSIX and was run here against macOS BSD `tr`; GNU `tr` and BusyBox `tr` are covered by the matrix.
The other utilities in the lab (`cat`, `chmod`, `mkdir`, `touch`) are used only with POSIX options.

## Worked example

[lab](../labs/06-dash-and-bashisms/) contains `bashism-probe.sh` (one construct per process), `portable-rewrites.sh` (POSIX replacements), and two bats files.
Simplified excerpt of the probe, showing the mechanism - each snippet runs through `eval` so a parse error cannot hide the other constructs:

```sh
exec 2>/dev/null
feature=${1:?feature name required}
d=${2:?scratch directory required}
case $feature in
  subst) snippet='x=banana; echo "result=${x/an/AN}"' ;;
  array) snippet='a=(x y z); echo "result=${a[1]}"' ;;
  brace) snippet='echo "result=$(echo {a,b})"' ;;
  amp-redir) snippet='{ echo out; } &> "$d/amp"; wait; echo "result=$(cat "$d/amp")"' ;;
  fd10) snippet='x=$(echo hi 10>&1); echo "result=$x"' ;;
  # ... one line per construct
esac
eval "$snippet"
```

Driver (not in the lab; it prints the probe's status and stdout for one shell):

```sh
for f in subst array pipefail brace amp-redir source fd10 echo-e; do
  out=$("$sh_under_test" "$probe" "$f" "$dir")
  st=$?
  printf '%-10s status=%-3s out=<%s>\n' "$f" "$st" "$(printf '%s' "$out" | tr '\n' '/')"
done
```

Captured output (macOS arm64, 2026-11-28; every row below is a pinned cell of the lab's table, asserted by `bashism-probe.bats`):

```text
--- dash 0.5.12
subst      status=2   out=<>
array      status=2   out=<>
pipefail   status=2   out=<>
brace      status=0   out=<result={a,b}>
amp-redir  status=0   out=<out/result=>
source     status=0   out=<result=>
fd10       status=0   out=<result=hi 10>
echo-e     status=0   out=<result=6>
--- dash 0.5.13.5
subst      status=2   out=<>
array      status=2   out=<>
pipefail   status=0   out=<result=1>
brace      status=0   out=<result={a,b}>
amp-redir  status=0   out=<out/result=>
source     status=0   out=<result=>
fd10       status=0   out=<result=hi 10>
echo-e     status=0   out=<result=6>
--- bash 5.3.15
subst      status=0   out=<result=bANana>
array      status=0   out=<result=y>
pipefail   status=0   out=<result=1>
brace      status=0   out=<result=a b>
amp-redir  status=0   out=<result=out>
source     status=0   out=<result=1>
fd10       status=0   out=<result=hi>
echo-e     status=0   out=<result=3>
```

Read `amp-redir` under dash: `out` was printed by the backgrounded group on the real stdout, and `result=` is empty because `> "$d/amp"` truncated a file nothing wrote to.

The rewrites are the other half of the lab.
`portable-rewrites.sh replace-all banana an AN` prints `bANANa`, `substr banana 1 3` prints `ana`, `nth 1 x 'y z' w` prints `y z`, and `first-status` recovers the left side of a pipeline without `PIPESTATUS`:

```sh
first_status() {
  exec 3>&1
  st=$(
    {
      {
        # shellcheck disable=SC2312 # the next line sends this status around the pipe, the technique under test
        "$1"
        echo "$?" >&4
      } | "$2" >&3
      wait
    } 4>&1
  )
  exec 3>&-
  printf '%s\n' "$st"
}
```

The `wait` matters in ksh93: POSIX requires a shell to wait only for the last command of a pipeline, and ksh93 (both 93u+ 2012 and 93u+m 1.0.10) returns as soon as `"$2"` exits, so when `"$2"` does not read its input the substitution could end before the left side wrote its status; without `wait`, the same construct with `/bin/echo hi` on the right lost the status in 22 of 30 runs under ksh93u+m on the Debian image, and with `wait` all 30 runs reported it (measured here, 2026-12-02).

Lab result under dash 0.5.12 (one run on 2026-11-28, `LAB_SHELL` set to the 0.5.12 binary built from the upstream tarball, bats-core 1.14.0 on macOS arm64):

```text
1..24
ok 1 constructs dash rejects with a non-zero status and no output
ok 2 constructs dash accepts but turns into something else, without an error status
ok 3 local with several names is local in every name
ok 4 behavior that changed between dash 0.5.12 and 0.5.13
ok 5 the probe refuses an unknown feature name
ok 6 a bad substitution is raised when the expansion runs, not when the line is parsed
ok 7 echo processes backslash escapes in dash and the standard calls that behavior implementation-defined
ok 8 printf %b and printf %s behave the same in every shell
ok 9 a numeric trap and kill -s work for the XSI signal numbers Debian Policy requires
ok 10 LINENO is the line of the command in the script
ok 11 a tilde inside PATH is expanded at command search by bash but not by dash
ok 12 bash keeps its extensions when it runs in POSIX mode
ok 13 replace-all replaces every literal occurrence and treats glob characters literally
ok 14 replace-all keeps backslashes and ampersands in the replacement
ok 15 replace-all refuses an empty search string
ok 16 substr returns characters from a zero-based offset and clamps at the end
ok 17 substr rejects a leading-zero number that an arithmetic context would read as octal
ok 18 upper and lower change ASCII case
ok 19 indirect reads the variable named by its argument
ok 20 indirect refuses a name that is not an identifier and never evaluates it
ok 21 nth picks an element by index and reports a range error
ok 22 contains matches a literal substring, not a pattern
ok 23 first-status reports the left side of a pipeline without PIPESTATUS
ok 24 an unknown subcommand and a wrong argument count print usage and exit 64
```

bats also printed two BW01 warnings that a `run` command exited 127: the `[[` probe and the `hello-tilde` lookup, which is the behavior under test (dash has no `[[` and does not expand `~` in `PATH`).
The run above used an upstream 0.5.12 build, before the lab gained its Debian column.
The lab now tells 0.5.13 from the 0.5.12 family by whether `$'a\tb'` has length 3, and Debian's package from upstream by whether `set -o pipefail` succeeds; the Debian column pins `pipefail` and `-nt` as accepted.
The empty `$LINENO` is not a column property: Ubuntu 24.04's dash lacks `pipefail`, so it lands in the upstream column, yet it is built without `LINENO`, so that one test asks `lab_dash_lineage` instead.
After that change the 24 tests were run once, under dash 0.5.13.5 (Homebrew), and all passed; the Debian column itself was not run on the Debian 13 image, so its cells rest on the hand measurements listed in the Portability section.
The lab has since gained pinned columns for ksh93u+m, BusyBox ash, yash, mksh and posh (the second table in the Portability section), and the whole suite passes under every shell of both matrix images.

## Pitfalls

> [!warning] The silent `&>`
> Trigger: `cmd &> /dev/null` or `cmd &> log` in a `#!/bin/sh` script run by dash.
> Symptom: `cmd` is started in the background, its output still reaches the terminal or the caller's pipe, and the file is created or truncated and stays empty; the script moves on without waiting.
> Fix: write `cmd >file 2>&1` (order matters; see [[Redirection-Order-and-Semantics]]).
> Source: dash's tokenizer returns `&` as TBACKGND (`xxreadtoken`), and POSIX.1-2024 XCU 2.9.1.3 performs the leftover `> file` as a no-name command.

> [!warning] `echo -e`, `echo "\n"` and `echo -n` in one script
> Trigger: `echo -e "a\tb"` under dash.
> Symptom: the output is `-e a<TAB>b`, because dash always expands backslashes and treats only an exact first argument `-n` as an option; under bash the same line expands only because of `-e`, and `echo "a\tb"` prints the backslash-t unexpanded.
> Fix: `printf '%s\n' "$msg"` for text and `printf '%b\n' "$msg"` when escapes are intended (POSIX.1-2024 printf, `%b`).
> Source: POSIX.1-2024 echo, "implementation-defined"; dash `echocmd`.

> [!warning] `set -o pipefail` in a Debian 12 (or upstream dash 0.5.12) `#!/bin/sh` script
> Trigger: `#!/bin/sh` followed by `set -euo pipefail` on a host whose `sh` is dash 0.5.12 without Debian's backport (upstream 0.5.12, or Debian 12's package 0.5.12-2).
> Symptom: `set: Illegal option -o pipefail` and exit status 2 on that line, before any work is done; the same script works on macOS (bash), Alpine (BusyBox ash with `ASH_BASH_COMPAT`), Debian 13 (package 0.5.12-12, which backports `pipefail`) and dash 0.5.13 or later, so it passes CI on a Debian 13 image and still fails on an older host.
> Fix: use `set -eu` and check pipeline stages explicitly, or declare bash; do not probe by running under bash.
> Source: POSIX.1-2024 added `-o pipefail` (Austin Group Defect 789); dash added it in 0.5.13 (the 0.5.12 `optnames[]` has 17 entries, the 0.5.13 one has `pipefail`); Debian applied it as `0021-jobs-Implement-pipefail-option.patch` in 0.5.12-7 (Debian changelog, Closes: #1071238).

> [!warning] Validating with the wrong shell
> Trigger: running `bash --posix script.sh`, `sh script.sh` on macOS, or `dash -n script.sh` and calling the script portable.
> Symptom: bash POSIX mode accepted every probed bashism (bash 5.3 `--posix` and bash 3.2.57 as `/bin/sh`), and `dash -n` passes scripts containing `[[`, `${x/a/b}`, `echo -e`, `&>` and `source` because those are not parse errors (measured).
> Fix: run the real dash in CI (a `debian` or `ubuntu` container, `sh script.sh`), lint with `shellcheck -s dash` (ShellCheck 0.11.0 here flags SC3010 for `[[`, SC3014 for `==`, SC3020 for `&>`, SC3036 for `echo -e`, SC3039 for `let`, SC3046 for `source`, SC3060 for `${x/a/b}`, SC3030 and SC3054 for arrays, SC3018 for `++`, SC3011 for `<<<`, SC3003 for `$'...'`, SC3028 for `RANDOM` and `PIPESTATUS`, SC3050 for `printf %q`, SC3045 for `type -t`, SC3047 for trapping `ERR`, SC3053 for `${!x}`) and run `checkbashisms`.
> Source: measured here; checkbashisms(1) describes itself as "basic checks"; see [[ShellCheck-Warning-Families]].

> [!warning] A two-digit file descriptor becomes a command name
> Trigger: `exec 200>"$lock"` or `flock -n 200` in a dash script.
> Symptom: `exec: 200: not found` (status 127) and, because `exec` is a special built-in, the non-interactive shell exits; or `echo hi 10>&1` prints `hi 10`.
> Fix: use descriptors 3 to 9 (`exec 9>"$lock"`), or move the locking into a helper run under bash.
> Source: dash `readtoken1`, single-digit test; POSIX.1-2024 XCU 2.8.1 (special built-in error exits a non-interactive shell); the archived Ubuntu wiki has the same advice for `flock`.

> [!warning] `Bad substitution` after side effects
> Trigger: `${var/old/new}`, `${var:off:len}`, `${var^^}`, `${!name}` in a dash script, on a path that executes.
> Symptom: the shell prints `Bad substitution` and exits with 2 at that expansion, after everything before it has already run (files moved, services stopped); on a path that does not execute, nothing happens at all, so tests that miss the branch pass.
> Fix: replace with `case`, `${x#pat}`/`${x%pat}`, `tr`, `sed`, or `eval` with a validated name (see `portable-rewrites.sh`); remember dash 0.5.12 counts bytes, not characters, so the `substr` rewrite is ASCII-only there.
> Source: dash `varvalue`; POSIX.1-2024 XCU 2.8.1.

> [!warning] `local x=$(cmd)` hides the exit status
> Trigger: `local out=$(might_fail)` under `set -e`.
> Symptom: the status of `local` (0) replaces the status of the substitution, so the failure is silent; this is shell-independent but is the first bug people hit when they adopt `local` because Debian Policy allows it.
> Fix: `local out; out=$(might_fail)`.
> Source: the archived Ubuntu wiki (local section) gives the same split form; ShellCheck SC2155.

> [!warning] `~` inside `PATH`
> Trigger: `PATH="~/bin:$PATH"` (double quotes keep the tilde literal).
> Symptom: bash resolves `~/bin` at command search and finds the program; dash reports `not found` (status 127); bash 5.3 in POSIX mode also does not find it, while bash 3.2.57 does even in POSIX mode (measured; the lab asserts the per-shell result).
> Fix: `PATH="$HOME/bin:$PATH"`; the Ubuntu wiki traces a Python `Popen(shell=True)` failure to this.
> Source: archived Ubuntu wiki, DashAsBinSh, "dash doesn't expand ~ on path search".

> [!warning] `test -a`/`-o` and `[ ... == ... ]`
> Trigger: `[ "$a" = x -a "$b" = y ]` or `[ "$x" == y ]`.
> Symptom: `-a`/`-o` work in dash but are ambiguous when an operand looks like an operator (POSIX.1-2024 removed them), and `==` fails with `unexpected operator` and status 2.
> Fix: `[ "$a" = x ] && [ "$b" = y ]` and `=`.
> Source: dash `ops[]`; POSIX.1-2024 test, RATIONALE and defect 1330.

> [!warning] Leading zeros in arithmetic
> Trigger: `$((month + 1))` with `month=08` read from a date.
> Symptom: dash and bash read `08` as invalid octal (`expecting EOF: "08"`) while zsh and ksh93 evaluate it (matrix finding: `010` is 9 in bash and dash after `+1`, 11 in zsh and ksh93).
> Fix: strip zeros first (`month=${month#0}`) or use `printf '%d' "$((10#$month))"` only in bash; the lab's `is_uint` rejects a leading zero.
> Source: dash `arith_yylex.c` (`strtoimax(..., 0)`).

The only real postmortem-class incident in this topic that has a primary source is the Ubuntu 6.10 switch: the Ubuntu documentation itself says scripts "incorrectly stated that they could run with /bin/sh when in fact they required /bin/bash, and these scripts will have broken due to this change" (archived Ubuntu wiki, DashAsBinSh).

## Security and robustness

- Fail-open guards.
  A validation written as `[[ $1 == -* ]] && { echo "bad option" >&2; exit 2; }` never fires under dash.
  `[[` is a command-not-found (127) there, so `&&` short-circuits and the argument flows on; the same script is safe under bash.
  Write guards with `case $1 in -*) ... ;; esac`, which is POSIX and fails closed in every shell.
- Fail-open on a missing builtin generally.
  Any bashism that is a command word (`[[`, `source`, `let`) yields status 127, and only `set -e` plus a top-level position turns that into a stop.
  POSIX says `-e` "shall be ignored" for the compound list after `while`, `until`, `if` or `elif`, for a pipeline beginning with `!`, and for "any command of an AND-OR list other than the last" (POSIX.1-2024 XCU 2.15, `set -e`).
  A `[[ ... ]] && cmd` guard is therefore exactly the position where the 127 is read as "false" and nothing stops.
- Function import from the environment.
  bash imports functions from variables named `BASH_FUNC_name%%`, and dash does not.
  Measured here (2026-11-28): `env 'BASH_FUNC_f%%=() { echo imported; }' SH -c f` prints `imported` for bash 5.3.15, macOS `/bin/bash` 3.2.57 and macOS `/bin/sh`, and `f: not found` for dash 0.5.12.
  Shellshock (CVE-2014-6271, NVD published 2014-09-24) lived in that import path: "GNU Bash through 4.3 processes trailing strings after function definitions in the values of environment variables, which allows remote attackers to execute arbitrary code via a crafted environment".
  A `/bin/sh` that never imports functions has no such surface, which is a mechanism, not a measured outcome.
- `system()` and `popen()` always run `sh -c`.
  A string built from untrusted data is parsed by whatever `/bin/sh` the host has.
  dash's smaller grammar removes some bash-only vectors (process substitution, `$'...'` in 0.5.12) and none of the POSIX ones (`;`, `|`, `$()`, backticks, newlines).
  Pass an argv through an `exec`-style API and keep `--` before data (see [[Argument-Injection-and-Double-Dash]]).
- `eval` in the rewrites.
  `portable-rewrites.sh indirect NAME` runs `eval` only after rejecting anything that is not a shell identifier.
  A lab test passes `x;touch FILE` and asserts that the file is not created.
- Startup files.
  dash reads `$ENV` only for an interactive shell (dash(1)), so `ENV` cannot alter a non-interactive script.
  bash invoked as `sh` does not read `BASH_ENV`, and a non-interactive `sh` reads no other startup file (bash(1) man page for 5.3.15, INVOCATION).
- Fail loudly.
  `set -eu` is POSIX and works in dash.
  `-o pipefail` needs dash 0.5.13, a distribution backport such as Debian's 0.5.12-7 and later, or a feature probe.
  The probe `(set -o pipefail) 2>/dev/null` is safe in 0.5.12 because `set` is a special built-in and its error ends only the subshell.
- `read` without `-r` mangles backslashes in every shell; use `read -r`.
- Locale.
  dash 0.5.12 is byte oriented, so slicing UTF-8 text with `${x#?}` can split a character.
  0.5.13 is multibyte aware.
  Do not rely on either for security checks on non-ASCII input.

## The principal's view

The decision is not "dash or bash"; it is "which interpreter does this file declare, and who enforces it".
A `#!/bin/sh` script is a promise to run on every `/bin/sh` the fleet has: dash on Debian and Ubuntu, BusyBox ash on Alpine, bash in POSIX mode on macOS.
Keep that promise only where it pays: boot and maintainer scripts, container `RUN` lines, `configure`-style probes, and anything spawned in volume, where dash's roughly 2 to 4 ms start against bash 5.3's roughly 6.5 to 7 ms (macOS, measured here, noisy) multiplies.
Everywhere else write `#!/usr/bin/env bash` (or `bash` by path where `env` is not guaranteed), state the minimum version (macOS still ships 3.2.57; see [[Bash-3-2-on-macOS]]), and put the dependency in the package metadata, as Debian Policy 10.4 requires.
The trade-off of the POSIX route is expressiveness: no arrays means positional-parameter tricks and `eval`, no `PIPESTATUS` means the fd-3/fd-4 dance in `first_status`, no `[[` means more quoting discipline; each rewrite is a place for a bug that a language with real data structures would not have.
Past about a hundred lines of non-trivial logic, or any data structure beyond a list, choose a different tool: bash with ShellCheck and tests (see [[Project-Production-CLI-in-Bash]]), or Python, and keep the POSIX shell for glue.
Enforcement belongs in CI: a job that runs every `sh` script through the real dash (and BusyBox on the Alpine path), `shellcheck -s sh`, and `checkbashisms`, because no single one catches the silent class.
When a team insists on `sh` but wants `pipefail`, `$'...'`, or `-nt` semantics, the honest statement is "dash 0.5.13 or later, or nothing", and an inventory of which images carry which version is the only way to know (Debian 13 carries 0.5.12 in this vault's matrix, but its package backports `pipefail` and `-nt` and not `$'...'`, so the inventory has to record features, not version strings).

## Interview questions

> [!question] L5: A teammate's script starts with `#!/bin/sh` and uses `[[ -f "$f" ]]`, works on their Mac, and fails in the Debian container - why?
>
> > [!success]- Answer
> > macOS `/bin/sh` is bash 3.2.57 in POSIX mode, which keeps `[[`.
> > Debian's `/bin/sh` is dash, which has no `[[` builtin or keyword, so it looks up a command named `[[`, gets status 127 and prints `[[: not found`.
> > The fix is `[ -f "$f" ]` for a POSIX script, or a `#!/usr/bin/env bash` shebang if the script needs bash.
> >
> > Follow-up: Why does the `if` branch not exit the script when `[[` is not found?

> [!question] L5: What does `echo -e "a\tb"` print under dash, and what should the script use instead?
>
> > [!success]- Answer
> > It prints `-e a`, a tab, then `b`.
> > dash treats only an exact first argument `-n` as an option and always expands backslash escapes.
> > Use `printf '%b\n' 'a\tb'` or `printf 'a\tb\n'`, which POSIX defines.
> >
> > Follow-up: Why does Debian Policy list `echo -n` as allowed when POSIX does not?

> [!question] L6: Predict the output of `sh -c 'echo hi &> /dev/null; echo done'` under dash.
>
> > [!success]- Answer
> > It prints `hi` and then `done`.
> > dash tokenizes `&>` as `&` followed by `>`: `echo hi` runs in the background with its output still on the terminal, and the lone `> /dev/null` is a command with no name that merely opens the file.
> > Under bash the output is only `done`.
> > Which line prints first can vary because the background job races the next command; the lab uses `wait` to fix the order.
> >
> > Follow-up: What would you change so the output of `echo` really goes to `/dev/null` in both shells?

> [!question] L6: Debug this script, which prints `set: Illegal option -o pipefail` and exits 2 on Debian 12 but worked on the developer laptop.
>
> > ```sh
> > #!/bin/sh
> > set -euo pipefail
> > count=$(grep -c ERROR "$1" | tr -d ' ')
> > echo "errors: $count"
> > ```
> >
> > [!success]- Answer
> > Debian 12's dash (package 0.5.12-2) has no `pipefail` option, and `set` is a special built-in, so the bad option ends the shell with status 2; Debian 13's 0.5.12-12 backports the option, so the same script passes there.
> > The laptop's `/bin/sh` is bash (POSIX mode on macOS), which has had `pipefail` for years.
> > Either declare `#!/usr/bin/env bash` or write `set -eu` and check the status of `grep` explicitly (note `grep -c` exits 1 on zero matches, so `|| true` or an explicit test is also needed).
> > Upstream dash added `pipefail` in 0.5.13 (Debian backported it in 0.5.12-7), so a feature test `(set -o pipefail) 2>/dev/null` is also a legitimate guard.
> >
> > Follow-up: Why is `dash -n script.sh` not enough to catch this one?

> [!question] L6: `if false; then echo "${x/a/b}"; fi; echo ok` prints `ok` in dash, but `echo "${x/a/b}"; echo ok` does not - explain.
>
> > [!success]- Answer
> > dash's parser accepts any `${name<char>...}` and records "no valid modifier"; the error `Bad substitution` is raised by `varvalue` in `expand.c` only when that expansion is evaluated.
> > The first command never evaluates it, so the shell survives.
> > The second evaluates it, prints the error, and a non-interactive shell exits with 2 because POSIX.1-2024 XCU 2.8.1 says an expansion error shall exit.
> > This is why untested branches hide bashisms and why `dash -n` cannot find them.
> >
> > Follow-up: Which POSIX sentence explicitly allows dash to defer this check?

> [!question] L6: What does `exec 200>"$lockfile"` do in dash, and why does the `flock` idiom use fd 9 in portable scripts?
>
> > [!success]- Answer
> > The tokenizer accepts a redirection descriptor only when the word before `>` is a single digit, so `200` becomes the command name.
> > `exec` then tries to run a command called `200`, fails with 127, and because `exec` is a special built-in the non-interactive shell exits.
> > Descriptors 3 to 9 are portable; bash accepts larger numbers, which is why the idiom spread.
> >
> > Follow-up: How would you hold a lock for a block of a POSIX script without a numbered descriptor?

> [!question] L7: A fleet mixes Debian 13 (dash package 0.5.12-12), Ubuntu with a newer dash, Alpine (BusyBox ash) and macOS developer laptops, so design the policy and CI for shell scripts.
>
> > [!success]- Answer
> > Classify scripts by shebang: `sh` scripts must stay in POSIX.1-2024 plus Debian Policy 10.4's five extensions, and everything else declares bash and its minimum version.
> > CI runs each `sh` script under real dash (a Debian image) and BusyBox ash (an Alpine image), with `shellcheck -s dash` and `checkbashisms`, because bash POSIX mode accepts bashisms and `dash -n` only finds parse errors.
> > Record dash versions per image: `pipefail`, `$'...'`, multibyte handling, `-nt` with a missing file and `[^` change at 0.5.13 upstream, and distributions backport some of them (Debian 13's 0.5.12-12 has `pipefail` and the `-nt` rule but not `$'...'`), so record features per image, not just versions, because behavior differs across the fleet.
> > Add a feature probe where a newer feature is optional, and ban features that only some shells have.
> > The trade-off is more CI and a smaller language; the alternative is relying on laptop behavior.
> >
> > Follow-up: When would you rewrite a 300-line `sh` script instead of keeping it dash-clean?

> [!question] L7: Why can a bashism cause a security check to fail open under dash but not under bash, and what is the fix?
>
> > [!success]- Answer
> > A guard such as `[[ $1 == -* ]] && exit 2` depends on `[[`; dash has no such command, so the shell reports status 127 and `&&` short-circuits, the guard never triggers, and the option-like argument flows on.
> > Under bash `[[` is a keyword and the guard fires.
> > Replace guards with `case $1 in -*) exit 2 ;; esac`, which is POSIX, and add `set -e` plus a CI run under dash so the bug cannot return unnoticed.
> >
> > Follow-up: What other bashism changes control flow instead of stopping the script?

> [!question] L7: A colleague says "dash is just a faster bash; I will use `/bin/sh` for speed" - what do you check before agreeing?
>
> > [!success]- Answer
> > Measure: on this Mac a dash start costs about 2 to 4 ms against about 6.5 to 7 ms for bash 5.3, so it matters for thousands of spawns (boot, `configure`, per-file hooks) and not for long-running work.
> > Check what the script needs: dash has no arrays, `[[`, `PIPESTATUS`, `RANDOM`, process substitution or brace expansion, and upstream 0.5.12 and Debian 12's package 0.5.12-2 have no `pipefail`.
> > Also check where `/bin/sh` points on every target, since Alpine and macOS do not run dash.
> > The speed case is real; the portability and maintenance cost is paid by whoever rewrites the bashisms.
> >
> > Follow-up: What would you measure on Linux that this macOS measurement cannot tell you?

## Related

Prerequisites: [[Zsh-Emulation-Modes]]

Next: [[Strict-POSIX-Shells-posh-and-yash]]

See also: [[Shell-Landscape-What-Runs-Where]], [[Choosing-a-Shell]], [[BusyBox-ash]], [[Zsh-versus-POSIX]], [[Bash-POSIX-Mode]], [[Bash-3-2-on-macOS]], [[POSIX-2024-Changes]], [[Shell-Feature-Portability-Map]], [[Portable-sh-for-configure]], [[Debian-Maintainer-Scripts]], [[Dollar-Single-Quotes]], [[printf-versus-echo]], [[Process-Substitution]], [[Arithmetic-Expansion]], [[ShellCheck-Warning-Families]], [[pipefail-and-PIPESTATUS]]

## Further reading

- POSIX.1-2024 Shell Command Language, https://pubs.opengroup.org/onlinepubs/9799919799/utilities/V3_chap02.html - the contract dash is measured against; 2.2.4, 2.4, 2.6.4, 2.8.1, 2.9.1.3 and 2.14.1 are the sections used here.
- POSIX.1-2024 `echo`, `test`, `printf` pages, and the `set` entry in XCU 2.15 - the rationale for why `echo -e`, `test -a`, and `%q` are not portable.
- dash source, https://git.kernel.org/pub/scm/utils/dash/dash.git - `src/parser.c`, `src/expand.c`, `src/bltin/test.c`, `src/bltin/printf.c`, `src/var.c`; compare tags v0.5.12 and v0.5.13 to see exactly what moved.
- dash(1), https://manpages.debian.org/unstable/dash/dash.1.en.html - the maintainers' description of the builtins, startup files, and history.
- Debian Policy 10.4 Scripts, https://www.debian.org/doc/debian-policy/ch-files.html - the five extensions a `/bin/sh` script may assume.
- Archived Ubuntu wiki DashAsBinSh, https://raw.githubusercontent.com/ubuntu/wiki-archives/main/UbuntuWiki/D/DashAsBinSh.wiki - why Ubuntu switched and a long catalogue of bashisms with rewrites (parts are dated, see the `LINENO` and `local` remarks above).
- checkbashisms(1), https://manpages.debian.org/unstable/devscripts/checkbashisms.1.en.html - what the Debian checker does and does not claim.
- NVD CVE-2014-6271, https://services.nvd.nist.gov/rest/json/cves/2.0?cveId=CVE-2014-6271 - the bash function-import bug that dash's design does not share.
- BusyBox `shell/ash.c`, https://raw.githubusercontent.com/mirror/busybox/master/shell/ash.c - the `ASH_BASH_COMPAT` feature list for the Alpine shell.
