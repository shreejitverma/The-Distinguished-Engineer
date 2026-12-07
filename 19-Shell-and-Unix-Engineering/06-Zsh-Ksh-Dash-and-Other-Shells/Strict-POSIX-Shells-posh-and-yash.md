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
  - "https://pubs.opengroup.org/onlinepubs/9799919799/utilities/getopts.html"
  - "https://pubs.opengroup.org/onlinepubs/9799919799/utilities/sh.html"
  - "https://www.debian.org/doc/debian-policy/ch-files.html"
  - "https://tracker.debian.org/pkg/posh"
  - "https://ftp.debian.org/debian/pool/main/p/posh/posh_0.14.1.tar.xz"
  - "https://ftp.debian.org/debian/pool/main/p/posh/posh_0.14.6.tar.xz"
  - "https://github.com/magicant/yash/releases/download/2.61/yash-2.61.tar.xz"
  - "https://magicant.github.io/yash/"
  - "https://man7.org/linux/man-pages/man3/getopt.3.html"
  - "https://github.com/magicant/yash/releases/tag/2.61"
---

# Strict POSIX Shells: posh and yash

> [!summary] Claim
> posh and yash are the two shells you run a script under to find out what it assumes beyond POSIX, and they get there by opposite means: posh deletes ksh features at compile time and adds only what Debian Policy 10.4 requires, while yash keeps a full interactive feature set and switches its extensions off at run time in `posixly-correct` mode.

Part of [Zsh, Ksh, Dash, and Other Shells](README.md) in [Shell and Unix Engineering](../README.md).

## TL;DR

- Mechanism: posh is pdksh 5.2.14 (plus mksh 39.1 code) built with its `KSH` and `SILLY_FEATURES` macros undefined, so `[[`, `function`, `select`, arrays, `${x:1}`, `RANDOM`, and `SECONDS` do not exist in the binary; yash is a complete shell whose global `posixly_correct` flag turns every extension into a diagnostic (`yash-2.61 doc/posix.txt` lists 28 behavior changes).
- Rule: use posh to prove a `#!/bin/sh` script needs nothing beyond POSIX plus the Debian extras, use `yash -o posixly-correct` (or a binary named `sh`) to prove the script obeys POSIX.1-2024, and treat a pass in one as no proof for the other.
- Trap: both shells are stricter than the standard in places and looser in others, so they fail good scripts and pass bad ones: posh aborts on `"$@"` under `set -u` with no arguments, field-splits `export x=$v`, and runs `printf` as a separate process; yash prints `echo -n x` literally, loses `echo` and `printf` when `PATH` lacks them, and keeps `$RANDOM` when you enter the mode after startup.
- Portability fact: Debian stable and oldstable ship posh 0.14.1 while testing and unstable ship 0.14.6 (as of 2026-11), and yash 2.61 (2026-03-03) is current, so a result from a distribution package may not match the latest source.
- When not to use it: do not run production workloads under either, do not treat a posh pass as proof of POSIX conformance (posh keeps `++`, the comma operator, and `test -a`), and do not use yash's POSIX mode as a lint for portability to dash or BusyBox (it accepts `$'...'`, which Debian's dash 0.5.12 rejects, measured in the shell matrix).

## Mental model

```mermaid
flowchart LR
  S["script<br/>#!/bin/sh"] --> Q{"which question?"}
  Q -->|"does it need more<br/>than Debian's sh?"| P["posh<br/>ksh features compiled out"]
  Q -->|"does it obey<br/>POSIX.1-2024?"| Y["yash -o posixly-correct<br/>extensions gated at run time"]
  P --> PR["rejects: arrays, double brackets, function,<br/>substrings, replacement, ansi-c quoting, pipefail<br/>keeps: local, ++, comma, test -a"]
  Y --> YR["rejects: arrays, double brackets, function, local,<br/>++, non-POSIX built-ins<br/>keeps: ansi-c quoting, pipefail"]
  PR --> V["union of both verdicts<br/>plus dash and bash as controls"]
  YR --> V
  V --> D["decision: keep #!/bin/sh<br/>or declare #!/bin/bash"]
```

The script goes to one of two checkers depending on the question you are asking.
posh answers "would this survive a minimal Debian `/bin/sh`", because its grammar and builtin table were cut down to POSIX plus the five extras in Debian Policy 10.4.
yash answers "does this stay inside the standard", because its mode flag converts each place where the standard leaves behavior undefined into an error.
The two verdicts overlap but neither contains the other, which is why the last step is a union with dash and bash as controls.

## How it works

### What "strict" means for each shell

POSIX leaves many behaviors "unspecified" or "implementation-defined", and a shell can be strict in two different ways.
It can lack the feature entirely (a syntax error or `not found`), or it can have the feature and refuse it in a mode.
posh does the first and yash does the second.

### posh: subtraction at compile time

posh is "Policy-compliant Ordinary SHell" (the title line of `posh.1`).
Its Debian copyright file states that it contains code from pdksh 5.2.14 (public domain) and mksh 39.1 (MirOS licence), and its own files carry the copyright of Clint Adams (2002-2020 in posh-0.14.1 `debian/copyright`, 2003-2020 in the `src/builtins.c` header).
The project is maintained by Clint Adams inside Debian (repository `salsa.debian.org/clint/posh`, and every changelog entry in `debian/changelog` is a Debian upload).

The strictness comes from three mechanisms that are all visible in the 0.14.1 source tree (16,950 lines of C in the top directory and `src/`, counted here with `wc -l`).

1. Compile-time guards.
   The pdksh code is full of `#ifdef KSH` and `#ifdef SILLY_FEATURES` blocks, and posh builds with neither macro defined.
   The keyword table in `syn.c` (`tokentab[]`, consumed by `initkeywords()`) wraps `select`, `[[`, `((`, and `|&` in `#ifdef KSH`, and `function` and `time` in `#ifdef SILLY_FEATURES`.
   The special-variable table in `var.c` wraps `MAIL`, `MAILCHECK`, `MAILPATH`, `RANDOM`, `SECONDS`, and `TMOUT` in `#ifdef KSH`.
   The `[[` evaluator in `exec.c` (`case TDBRACKET`) and the `(( ))` lexer state in `lex.c` (`SLETPAREN`) are under the same guard.
   The consequence is that `[[ a = a ]]` is parsed as a command named `[[` and fails with `[[: not found` and status 127, `function f { :; }` is a syntax error at the `}`, and `$RANDOM` expands to nothing (measured here, 0.14.1).
2. A rewritten builtin layer.
   `src/builtins.c` defines `shbuiltins[]` with 29 active entries (the 30th, `kill`, is under `#if 0`, so `kill` is whatever `PATH` provides).
   The first block holds 21 entries, 20 POSIX special or regular utilities (`.`, `:`, `[`, `break`, `continue`, `eval`, `exec`, `exit`, `false`, `return`, `set`, `shift`, `times`, `trap`, `wait`, `read`, `test`, `true`, `umask`, `unset`) plus the non-POSIX `builtin`, and the second block holds `cd`, `command`, `echo`, `export`, `getopts`, `local`, `pwd`, `readonly`.
   Missing from the table are `alias`, `unalias`, `type`, `hash`, `ulimit`, `jobs`, `fg`, `bg`, `fc`, `printf`, and `kill`.
   Each missing name is either absent (`alias: not found` on Debian, measured in the shell matrix) or served by an external file if one exists.
3. A short option set.
   `misc.c` (`options[]`) lists 11 named options: `allexport`, `noclobber`, `errexit`, `noglob`, `ignoreeof`, `noexec`, `nounset`, `verbose`, and `xtrace` are settable with `set -o`, while `interactive` and `login` are flagged `OF_CMDLINE` (`set -o login` fails with `set: login: bad option`, measured here), as is the unnamed `-c`.
   There is no `monitor`, so there is no job control and no `-m` (`set: -m: unknown option` in the matrix), no `pipefail`, no `vi` or `emacs`, and `set -o pipefail` fails with `set: pipefail: bad option` (measured here).

What posh adds on top of POSIX is exactly the list in Debian Policy 10.4 (Debian Policy, "Scripts", section 10.4).
The policy lets scripts assume POSIX.1-2017 plus five extras: `echo -n` must not print a newline when `echo` is a builtin, `test` must support `-a` and `-o` as binary operators, `local` must work (including `local a b c=delta d`), `kill -signal` must accept XSI names and the numbers 0, 1, 2, 3, 6, 9, 14, and 15, and `trap` must accept those numbers plus 13.
The policy also names posh: "running your script with an alternate shell such as posh may help uncover violations of the above requirements".
posh implements each extra directly: `posh_builtin_echo` in `src/builtins.c` recognizes `-n` only when every character of the option cluster is `n` ("a compromise between SUSv3 and BSD echo commands" in its comment) and always expands backslash escapes; `posh_builtin_local` calls `typeset(argv[i], LOCAL, ...)` per argument; `test` accepts the `-a` and `-o` operators (`c_test.c` operator tables).

Two details of posh's `echo` are not in the policy and matter.
`\c` sets the no-newline flag and `continue`s, so `echo "a\cb"` prints `ab` with no newline, where the XSI rule is to drop everything after `\c` (the source comment on that case is "AT&T brain damage"; measured here: posh prints `abdone`, dash and yash print `adone`).
Options are recognized but `-e` is not, so `echo -e x` prints `-e x` in posh, dash, and yash alike (measured here).

The POSIX utilities that posh does not implement run as separate processes.
A loop of 2,000 `printf x >/dev/null` calls took 5.01 s and then 6.85 s under posh (two runs), 0.08 s under yash, and 0.02 to 0.03 s under dash on this macOS arm64 host (`time -p`, measured here; posh forks and execs `/usr/bin/printf` each time, the others use a builtin).
The same loop with `echo x` took 0.02 to 0.03 s under posh.
On a Debian image `/usr/bin/printf` is GNU coreutils; on macOS it is BSD `printf`, and the two differ in edge cases outside this note's scope.

### posh: where the cut is not clean

The subtraction left some ksh behavior in place because it lives in code posh keeps.
The arithmetic evaluator is the pdksh `expr.c`, so `$((x++))` works (`1 2` for `x=1; echo $((x++)) $x`) and the comma operator works (`$((1,2))` is `2`), while `**` is rejected with ``2**3: unexpected `*'``; all measured here.
`$((08))` fails with ``bad number `08'`` because the constant is octal (measured here), which matches POSIX 2.6.4 that only decimal, octal, and hexadecimal constants are required.
`[ a == a ]` and `[ a \< b ]` fail in posh 0.14.1 with `[: ==: unexpected operator/operand` and `[: <: unexpected operator/operand` (measured here), where dash accepts `\<` and yash accepts both.
`$LINENO` is `0` in `-c` strings (measured here) but correct in script files (`1`, `2`, `in 4` for a three-line probe).

Four defects of 0.14.1 are recorded in the vault's shell matrix and each has a stable workaround.
Under `set -u`, an empty `"$@"` aborts with `@: parameter not set` although POSIX exempts `@` and `*` from the unset error (POSIX.1-2024 XCU 2.15, `set -u`); use `${1+"$@"}`.
`export x=$v` and `readonly x=$v` are not declaration utilities, so a value with spaces splits and the second word becomes a separate variable; quote the value.
`$'...'` is not supported (the shell sees a literal `$` before a single-quoted word, so `printf '%s\n' $'a\tb'` prints `$a\tb`, measured here and on Debian's posh 0.14.1+b1 in the shell matrix).
A double-quoted segment inside a double-quoted `${x%pattern}` is parsed wrong after the first quoted character.

Version drift matters here.
The 0.14.2 to 0.14.6 releases (2025-08 to 2026-08, `debian/changelog` in 0.14.6) fix `export -p` quoting, overflow in arithmetic, leading whitespace after parameter expansions, decimal parsing for `test -eq`, and compound-command function bodies, so the matrix's 0.14.1 and a current Debian testing posh are different programs.

### posh and the C library: an `optind = 0` dependency

posh resets `getopt` state by assigning `optind = 0` in `exec.c` (before parsing `command`'s options) and in 13 places in `src/builtins.c` (counted in the unpatched 0.14.1 source).
That is a GNU extension: a program "must reinitialize getopt() by resetting optind to 0, rather than the traditional value of 1" to make glibc recheck its state (getopt(3), Linux man-pages).
On macOS the same assignment does not reinitialize, `ap += optind` adds zero, and the loop in `exec.c` that peels `command` and `builtin` prefixes spins on the same word forever.
Built unmodified for macOS arm64, posh 0.14.1 hangs on `command -v echo` (it had to be killed with `SIGKILL`; reproduced on a second fresh unpatched build, still running after 4 s; the cause is read from the source, not proven by a debugger).
Changing the assignments to `optind = 1; optreset = 1;` fixed it in the build used for this note's captured output.
The lesson is generic: a "strict POSIX" shell that is only ever built on one libc inherits that libc's quirks.

### yash: a flag that gates a full shell

yash (Yet another shell, by WATANABE Yuki, C99, GPL version 2 or later per its source headers) advertises itself as "intended to be the most POSIX-compliant shell in the world while supporting features for daily interactive and scripting use" and as fully supporting POSIX.1-2024 except the limits in its README (yash home page).
The 2.61 tarball has 28,475 lines of C in the top-level directory (`wc -l *.c`, excluding `builtins/` and `lineedit/`).

POSIXly-correct mode is one global boolean.
`posixly_correct` is defined in `option.c` and exposed as the shell option `posixlycorrect` (`-o posixly-correct`).
At startup `yash.c` takes the last path component of `argv[0]`, strips a leading `-` (login-shell marker), and sets `posixly_correct = true` if the result is `sh`.
Then the variable initialization code in `variable.c` runs, and it creates `RANDOM` only `if (!posixly_correct)`.
That ordering has a visible consequence that the lab proves: starting yash as `sh` (or with `--posix` on the command line, where `$RANDOM` is also empty, measured here) gives no `$RANDOM`, but running `set -o posixly-correct` later leaves the already-created `RANDOM` working.
`posixly_correct` is then read from the parser, the executor, expansion, arithmetic, job control, input, mail checking, and option code.
`doc/posix.txt` ("POSIXly-correct mode") is the authoritative list; here is what it changes, grouped by where the check lives.

| Phase | Effect in POSIXly-correct mode | Where |
|---|---|---|
| Startup | Different initialization scripts: a login shell skips the profile file, and an interactive shell without `--rcfile` reads the file named by `$ENV` instead of `~/.yashrc` (`doc/invoke.txt`) | `yash.c`, `execute_rcfile` |
| Parser | `[[ ]]`, the `function` keyword, array assignment, `;\|` and `;;&`, and empty compound bodies are syntax errors; global aliases are not substituted; function and `for` variable names must be portable ASCII | `parser.c` |
| Expansion | Tilde expands only `~` and `~user`; parameter expansion cannot be nested and has no index or modifier extensions | `expand.c` |
| Arithmetic | `++` and `--` are rejected (``arithmetic: operator `++' is not supported``), fractional numbers are rejected | `arith.c` |
| Redirection | Socket, pipe, process redirection (`<(cmd)`) and here strings are rejected | `parser.c` |
| Command search | Elective built-ins (`local`, `typeset`, `pushd`, `popd`, `dirs`, `disown`, `history`, `suspend`, `help`, `complete`, `bindkey`) stop working; the extension built-in `array` disappears; `COMMAND_NOT_FOUND_HANDLER` is ignored | `exec.c`, `builtin.c` |
| Errors | A non-interactive shell exits when a special built-in is syntactically misused or fails in assignment or redirection | `builtin.c` `special_builtin_error`, `exec.c` |
| Built-ins | Long options and extension options are refused; `test` loses binary `-a` and `-o`; `readonly` refuses `LINENO`, `OLDPWD`, `OPTARG`, `OPTIND`, `PWD` | `builtin.c`, `builtins/test.c` |

The built-in typing is where yash's design is most instructive.
Every built-in in `builtin.c` is declared with one of five types: `BI_SPECIAL` (15 entries), `BI_MANDATORY` (16), `BI_ELECTIVE` (11), `BI_EXTENSION` (1), and `BI_SUBSTITUTIVE` (7) in 2.61 (counted from the `DEFBUILTIN` and `DEFDECLUTIL` lines).
The `search_command` function in `exec.c` implements the rule per type.
Special built-ins are found first, before functions.
Functions come next, then mandatory built-ins, then elective ones (the dispatcher refuses them in POSIX mode with ``local: non-portable built-in is not supported in the POSIXly-correct mode`` and status 127, `Exit_NOTFOUND`).
An extension built-in is hidden entirely in POSIX mode (`bi = NULL`).
A substitutive built-in is used only if the external command of the same name is found on `PATH` (`get_command_path`), and the built-in then stands in for it.
That design choice makes `echo`, `printf`, `test`, `[`, `true`, `false`, and `pwd` (the last three since 2.59, NEWS) vanish when `PATH` does not contain the utility: `PATH=/nonexistent; echo hi` prints ``no such command `echo'`` and exits 127, and `command -v echo` prints nothing (measured here, 2.61, both modes).
It also explains why `command -v printf` prints `/usr/bin/printf` in yash and `type printf` says `a substitutive built-in for /usr/bin/printf`.

yash's `echo` is the XSI echo by default.
`doc/_echo.txt` says that with `ECHO_STYLE` unset it behaves as `SYSV`: no options are accepted and escape sequences are always on, so `echo -n x; echo y` prints `-n x` and `y` on two lines (measured here, both modes).
POSIX.1-2024 says that on XSI-conformant systems a first operand of `-` followed by `e`, `E`, or `n` is a string to write, and that implementations "shall not support any options" (POSIX.1-2024 XCU `echo`, OPTIONS and OPERANDS).
Debian Policy 10.4 requires the opposite for `/bin/sh` shells (`echo -n` must suppress the newline), so a script that is correct under policy is wrong under strict POSIX, and the portable form is `printf '%s'`.

Two yash behaviors are conformant but surprising.
`getopts` reports `OPTIND` as `1:2` after a bare option (`getopts ab: o` over `-a -b x file`), because yash encodes the position inside the argument as `index:subindex` (`%lu:%lu` in `variable.c`).
POSIX.1-2024 XCU `getopts` allows this: after a bare option "the value of OPTIND is unspecified, but shall encode the information needed for the next invocation", and it is an integer after an option with an argument and at the end of options.
`local x` with no assignment leaves `x` unset inside the function in yash and posh, where dash leaves the outer value visible (measured here: `[unset]`, `[unset]`, `[outer]`); Debian Policy says `local` "may or may not preserve the variable value from an outer scope".

### Entering the mode three ways

1. Name the binary `sh`: `ln -s yash sh; ./sh -c '[[ a = a ]]'` prints `sh -c:1: syntax error: The [[ ... ]] syntax is not supported in the POSIXly-correct mode` (measured here).
2. Pass `-o posixly-correct` on the command line.
   `--posix` also worked in this build, as an abbreviation of the long option name (measured here).
3. Run `set -o posixly-correct` inside a running shell, with the `RANDOM` caveat above.

Two spellings of the diagnostic show which mode you are in: a syntax error in `-c` code is prefixed `yash -c:1:` normally and `sh -c:1:` in POSIX mode (`yash.c` chooses `"sh -c"` or `"yash -c"` as the input name).

## Numbers and limits

| Quantity | Value | Source |
|---|---|---|
| posh in Debian stable and oldstable | 0.14.1 | Debian package tracker (as of 2026-11) |
| posh in Debian testing and unstable | 0.14.6, changelog dated 2026-08-10 | Debian package tracker and `debian/changelog` in the 0.14.6 source (as of 2026-11) |
| posh source size | 16,950 lines of C in the top directory and `src/` | `wc -l` on the 0.14.1 tarball, measured here |
| posh active builtins | 29 (30 table entries, `kill` under `#if 0`) | `src/builtins.c`, `shbuiltins[]` |
| posh named options | 11 (9 settable with `set -o`, `interactive` and `login` command-line only), plus command-line `-c` | `misc.c`, `options[]` |
| posh `printf` loop, 2,000 iterations | 5.01 s and 6.85 s real | `time -p`, macOS arm64, two runs, measured here |
| dash `printf` loop, same loop | 0.02 to 0.03 s real | same runs, Homebrew dash 0.5.13.x |
| yash `printf` loop, same loop | 0.08 s real | same runs, yash 2.61 |
| yash current release | 2.61, 2026-03-03 | `NEWS` in the 2.61 tarball (as of 2026-11) |
| yash release cadence | "once or twice a year" on the home page; 2.59 2025-05-13, 2.60 2025-09-15, 2.61 2026-03-03 | yash home page, `NEWS` |
| yash source size | 28,475 lines of C in the top directory | `wc -l *.c`, measured here |
| yash built-in types | 15 special, 16 mandatory, 11 elective, 1 extension, 7 substitutive | `builtin.c` `DEFBUILTIN` lines, counted here |
| yash POSIX-mode differences documented | 28 bullets | `doc/posix.txt`, counted here |
| yash `set -o` options | 45 listed in both modes | `set -o \| wc -l`, measured here |
| Exit status, command not found | 127 in posh, yash, dash | measured here |
| Exit status, syntax error | 1 in posh, 2 in yash and dash | measured here |
| Exit status after death by signal | 128 + N in most shells, 384 + N in yash | shell matrix |
| yash `OPTIND` mid-loop | `1:2` after a bare `-a` | measured here, lab test |

## Portability

All cells below were measured on the shells available on the build host (dash 0.5.13.x from Homebrew, bash 5 from nix and macOS bash 3.2.57, zsh 5.9, ksh93u+ 2012-08-01, posh 0.14.1 and yash 2.61 built from source) or are stated by the cited source.
`n/m` means not measured here; the integrator's matrix (dash 0.5.12 on Debian, BusyBox ash 1.37.0, mksh, ksh93u+m 1.0.10, yash 2.58.1) decides.
`strict` is yash after `set -o posixly-correct`.

| Construct | POSIX.1-2024 | dash | bash | zsh | zsh sh mode | ksh93u+ | yash | yash strict | posh |
|---|---|---|---|---|---|---|---|---|---|
| `a=(x y)` | no | no | yes | yes | yes | yes | yes | no | no |
| `[[ a = a ]]` | no | no | yes | yes | yes | yes | yes | no | no |
| `function f { :; }` | no | no | yes | yes | yes | yes | yes | no | no |
| `local v=1` | no | yes | yes | yes | yes | no | yes | no (127) | yes |
| `${x:1:1}` | no | no | yes | yes | yes | yes | no | no | no |
| `${x/b/X}` | no | no | yes | yes | yes | yes | yes | no | no |
| `$RANDOM` set | no | no | yes | yes | yes | yes | yes | yes (see caveat) | no |
| `$((2 ** 3))` | no | no | yes | yes | yes | yes | no | no | no |
| `$((x++))` | not required (2.6.4) | no | yes | yes | yes | yes | yes | no | yes |
| `read -r v <<< hi` | no | no | yes | yes | yes | yes | yes | no | no |
| two-source `cat <(a) <(b)` | no | no | yes | yes | yes | yes | no (process redirection) | no | no |
| `$'a\tb'` | yes (2.2.4) | 0.5.12 no, Homebrew 0.5.13.x yes | yes | yes | yes | yes | yes | yes | no |
| `set -o pipefail` | yes (2024, 2.9.2) | yes (Debian 0.5.12-12 and Homebrew 0.5.13.x) | yes | yes | yes | yes | yes | yes | no |

Rows of this table come from the lab's `ext` and `ext-strict` modes; the `$RANDOM` caveat is that yash decides at startup, so only a shell started as `sh` lacks it.
For `$'...'` the dash column is version-dependent: the vault matrix records dash 0.5.12 on Debian as lacking `$'...'`, while Debian's 0.5.12-12 package does accept `set -o pipefail` (`false | true` then exits 1, measured in the Debian matrix image), and the Homebrew dash used here accepted both.

Behavior across shells, from the lab and the cited sources:

| Behavior | dash | bash | zsh | zsh sh mode | ksh93u+ | yash | posh |
|---|---|---|---|---|---|---|---|
| `echo -n x; echo y` | `xy` | `xy` (macOS `/bin/sh` bash 3.2: `-n x` then `y`) | `xy` | `xy` | `xy` | `-n x` then `y` | `xy` |
| `command -v printf` | `printf` | `printf` | `printf` | `printf` | `printf` | `/usr/bin/printf` | `/usr/bin/printf` |
| `command -v echo` | `echo` | `echo` | `echo` | `echo` | `echo` | `/bin/echo` | `echo` |
| `PATH=/nonexistent; echo hi` | `hi` | `hi` | `hi` | `hi` | `hi` | 127 | `hi` |
| `PATH=/nonexistent; printf` | works | works | works | works | works | 127 | 127 |
| `export x=$v`, `v='a b'` | `a b` | `a b` | `a b` | `a b` | `a b` | `a b` | `a` |
| `(set -u; echo "$@")`, no args | blank line | blank line | blank line | blank line | blank line | blank line | aborts |
| `$((08))` | error | error | 8 | error | 8 | 8 | error |
| `. ./missing` in `-c` code | exits | continues (`bash --posix`: exits) | continues | exits | exits | exits | exits |
| `OPTIND` after bare `-a` | 2 | 2 | 1 | 1 | 2 | `1:2` | 2 |
| `local x` unset inside function | outer value | unset | empty | unset | `local: not found` | unset | unset |

BusyBox ash, mksh, and ksh93u+m are not measured here for these rows, with one exception from the shell matrix: mksh R59 (Alpine and Debian images) has no `printf` builtin either, so like posh it prints `/usr/bin/printf` for `command -v printf` and fails with 127 when `PATH=/nonexistent`, and the lab asserts that.
The vault matrix records that mksh and ksh93 accept `$'...'`, that BusyBox ash 1.37.0 accepts it without `\c`, `\e`, `\u`, and `\U`, and that BusyBox ash has no arrays; the lab asserts only `arrays` for them and records the rest.

Utility implementation matters for two rows.
posh's `printf` is whichever file `PATH` finds: GNU coreutils `printf` on Debian, BSD `printf` on macOS, a BusyBox applet on Alpine.
yash's `echo` and `printf` are builtins only while some `echo` and `printf` exists on `PATH`, so the implementation underneath is irrelevant for behavior but not for availability.
`uutils` coreutils is not measured here.

## Worked example

The lab ([lab](../labs/06-strict-posix-shells-posh-and-yash/)) has a probe script, `battery.sh`, that runs one snippet per construct in a subshell through `eval` and prints `name:yes` or `name:no`, and a bats file that asserts the per-family results.
This is a simplified excerpt of `battery.sh` (the real file adds a usage check, a `baseline` table, and the yash-only `set -o posixly-correct` for `ext-strict`):

```sh
#!/bin/sh
ext_table() {
  cat <<'TABLE'
arrays @@ a=(x y); [ "${a[*]}" = "x y" ]
dbracket @@ x=; [[ a = a && -z $x ]]
local @@ f() { local v=1; [ "$v" = 1 ]; }; f
substr @@ x=abc; [ "${x:1:1}" = b ]
ansi-c @@ [ "$(printf %s $'a\tb')" = "$(printf 'a\tb')" ]
pipefail @@ ( set -o pipefail; ! { false | true; } )
TABLE
}

ext_table | while IFS= read -r line; do
  name=${line%% @@ *}
  code=${line#* @@ }
  if (eval "$code") >/dev/null 2>&1 </dev/null; then
    printf '%s:yes\n' "$name"
  else
    printf '%s:no\n' "$name"
  fi
done
```

The `dbracket` snippet uses `&&` and an unquoted empty operand inside the brackets because both need the keyword: Alpine installs BusyBox's `[[` applet as `/usr/bin/[[`, so a plain `[[ a = a ]]` passes in dash there by running that command.

Expected output of `battery.sh ext` (the full 13-line form, as the lab asserts it):

```text
under posh 0.14.1:                      under yash 2.61:
arrays:no                               arrays:yes
dbracket:no                             dbracket:yes
function-kw:no                          function-kw:yes
local:yes                               local:yes
substr:no                               substr:no
replace:no                              replace:yes
random:no                               random:yes
pow:no                                  pow:no
incr:yes                                incr:yes
herestring:no                           herestring:yes
procsub:no                              procsub:no
ansi-c:no                               ansi-c:yes
pipefail:no                             pipefail:yes
```

Expected output of `battery.sh ext-strict` under yash 2.61 (only the changed lines differ from `ext`):

```text
arrays:no
dbracket:no
function-kw:no
local:no
substr:no
replace:no
random:yes
pow:no
incr:no
herestring:no
procsub:no
ansi-c:yes
pipefail:yes
```

`optind.sh` prints, under yash 2.61, `opt=a OPTIND=1:2`, `opt=b OPTIND=4`, `final OPTIND=4`, `rest=file`; under posh and dash the first line is `opt=a OPTIND=2`.
Run once each under posh 0.14.1 (patched for the macOS `optind` issue above) and yash 2.61, both built from source for this note, all 14 lab tests passed.
The lab was not run under the other shells for this draft.

## Pitfalls

> [!warning] A posh pass is not a POSIX pass
> Trigger: a script that runs under `posh` is declared portable.
> Symptom: it uses `$((x++))`, `test -a`, `echo -n`, or `local`, none of which POSIX.1-2024 requires (`-a` and `-o` were removed from `test` by Austin Group Defect 1330, and `echo -n` is a literal string on XSI systems), and it fails under yash POSIX mode, BusyBox, or macOS `/bin/sh`.
> Fix: run both checkers, and replace `[ a -a b ]` with `[ a ] && [ b ]`, `echo -n` with `printf '%s'`, and `$((x++))` with `x=$((x + 1))`.

> [!warning] `set -u` and `"$@"` under posh
> Trigger: `set -eu` at the top of a `#!/bin/sh` script, then `main "$@"` with no arguments.
> Symptom: `dbg.sh:8: @: parameter not set` and exit, on posh 0.14.1 only (measured here; dash and yash print `done`), although POSIX exempts `@` and `*` (POSIX.1-2024 XCU 2.15, `set -u`).
> Fix: pass `${1+"$@"}`, and in the same script keep any array-like use out of POSIX code.

> [!warning] `printf` is a fork in posh
> Trigger: a hot loop that calls `printf` in a shell where it is not a builtin.
> Symptom: 2,000 calls took 5 to 7 s under posh against 0.03 s or less under dash on the build host, because each call forks and execs `/usr/bin/printf`.
> Fix: accumulate with parameter expansion and print once, or accept that posh is a checker and never a runtime.

> [!warning] yash `echo -n` and Debian Policy disagree
> Trigger: `echo -n "prompt: "` in a `#!/bin/sh` script run by yash (for example when `/bin/sh` is a symlink to yash).
> Symptom: the output is `-n prompt: ` plus a newline, because yash's default `ECHO_STYLE` is `SYSV` (`doc/_echo.txt`).
> Fix: `printf '%s' 'prompt: '`, which is specified identically everywhere.

> [!warning] yash substitutive built-ins disappear with `PATH`
> Trigger: `PATH=` or a restricted `PATH` set before calling `echo`, `printf`, `test`, `[`, `true`, `false`, or `pwd`.
> Symptom: ``no such command `echo'`` and status 127, where dash, posh, bash, and zsh still run the builtin.
> Fix: leave the standard directories on `PATH` while the script runs, or use `command -p`, and test `command -v echo` when a script manipulates `PATH`.

> [!warning] Entering POSIX mode late leaves `$RANDOM`
> Trigger: `set -o posixly-correct` in the middle of a script to "turn on strictness".
> Symptom: `$RANDOM` still produces numbers and the lab's `ext-strict` line stays `random:yes`, because `variable.c` creates `RANDOM` once at initialization; a shell started as `sh` has none.
> Fix: start the shell as `sh` or with `-o posixly-correct` on the command line, and never use a late `set` as a conformance check.

> [!warning] Reading `OPTIND` inside a `getopts` loop
> Trigger: `shift $((OPTIND - 1))` inside the loop body, or logging `$OPTIND` per option.
> Symptom: under yash, `$((OPTIND - 1))` fails on `1:2` after a bare option (``arithmetic: `1:2' ...``), because POSIX leaves the value unspecified there.
> Fix: read `OPTIND` only after the loop ends, where it is an integer in every shell (the lab asserts `final OPTIND=4`).

> [!warning] A libc quirk becomes a shell bug
> Trigger: building posh from source on macOS or a BSD.
> Symptom: `command -v anything` never returns, because `optind = 0` is a glibc reset and the BSD `getopt` does not reinitialize (`exec.c` and `src/builtins.c` assign it; read from source, hang observed on macOS arm64 in two separate unpatched builds).
> Fix: use the Debian binary on Linux for the check, or patch to `optind = 1; optreset = 1;` on BSD.

> [!warning] macOS wrappers hide missing posh builtins
> Trigger: running posh on macOS and seeing `alias`, `type`, `hash`, `ulimit`, and `jobs` "work".
> Symptom: `/usr/bin/alias`, `/usr/bin/type`, `/usr/bin/hash`, `/usr/bin/jobs`, and `/usr/bin/ulimit` are 120-byte wrapper scripts on macOS, so `command -v alias` prints `/usr/bin/alias` under posh here, while on Debian posh reports `alias: not found`.
> Fix: do the posh check on Debian or in a container whose `/usr/bin` has no such wrappers, and detect the capability with `command -v alias` plus a no-alias branch.

> [!warning] The standard moved under the checker
> Trigger: relying on Debian Policy 10.4 (POSIX.1-2017 plus extras) as the portability definition.
> Symptom: POSIX.1-2024 added `$'...'` (2.2.4) and `pipefail`, and removed `test -a` and `-o`; yash 2.59 and later follows 2024 (`NEWS` 2.59 lists the `test` built-in refusing binary `-a` and `-o` in POSIX mode), while posh follows the policy.
> Fix: name the target standard in the repo (`POSIX.1-2017 plus Debian extras` or `POSIX.1-2024`) and run the matching checker.

## Security and robustness

- Strictness is a correctness property, not a sandbox.
  Neither shell restricts what a script may execute, and `set -o posixly-correct` does not change quoting rules that matter for injection.
- A shell that refuses unknown syntax limits one attack class: an attacker-influenced string passed to `eval` that relies on `[[`, arrays, or `<(...)` fails in posh and in yash POSIX mode instead of silently doing something.
  That is a side benefit, not a defense.
- Unsafe defaults are removed rather than hardened.
  posh has no `$RANDOM`, no `SECONDS`, no `MAIL*` handling, and no job control, so there is less state to leak.
- yash's wide-character design is a robustness limit: "Most part of the shell cannot handle bytes that do not represent valid characters" (yash README, Implementation Notes), a null byte in input truncates the rest, and `printf %c` prints a character, not a byte.
  A script that handles binary data should not run under yash.
- POSIX 2.8.1 says a non-interactive shell exits on a special-built-in error, a redirection error with a special built-in, a variable-assignment error, and an expansion error.
  The lab shows `. ./missing` aborting posh, yash, and dash, and yash's POSIX mode adds exit-on-error for special built-ins that its default mode does not have (the `special_builtin_error` rule).
  Scripts that depend on continuing after a failed `.` are not portable.
- posh's `export x=$v` splitting turns an unquoted variable into an injected second assignment: with `v='a b'` posh exports `x=a` and creates a separate variable `b`.
  The same line is inert in the other shells, so always quote.
- Treat the build as part of the trust story: the hang from `optind = 0` is benign, but it shows the code was exercised on one libc; Debian's packaging is the supported path.

## The principal's view

The decision is whether a repository's `#!/bin/sh` scripts are a contract with POSIX, with Debian's `/bin/sh`, or with nothing.
If the contract is Debian's `/bin/sh` (every Debian and Ubuntu host, dash by default), posh in CI is the cheap and correct gate, and `checkbashisms` (named in the same policy paragraph) is the static complement.
If the contract is the standard, yash POSIX mode is the closest executable oracle, and its project states full POSIX.1-2024 support (yash home page), including `$'...'`, `pipefail`, and `test` without `-a` and `-o` in POSIX mode.
The cost of both is blind spots: posh accepts `++` and `test -a`, and yash rejects things dash accepts, so a green result under one shell is a necessary condition, not a proof.

The trade-off against simply declaring `#!/bin/bash` is real.
Bash costs a dependency and a version spread (macOS ships 3.2), but it removes the whole class of portability bugs this note lists, and it makes `[[`, arrays, and `pipefail` legal.
Choose POSIX `sh` when the script runs where you do not control the shell (initramfs, container entrypoints on minimal images, package maintainer scripts), when startup time matters across thousands of invocations, or when a downstream distribution mandates it.
Choose a different language, not a different shell, once the script needs data structures, structured error handling, or more than a few hundred lines of logic.
See [[Choosing-a-Shell]] for the full decision and [[Shell-Landscape-What-Runs-Where]] for where each shell actually runs.

Operationally: run the lab-style battery in CI against the shells your users have, pin the checker version in the pipeline (posh 0.14.1 and 0.14.6 differ), and keep the repo's `.sh` files on a `shellcheck --shell=sh` rule so the cheap static pass catches most of what the dynamic pass would.

## Interview questions

> [!question] L5: Why does a script that runs fine under bash fail with `[[: not found` on a Debian server?
>
> > [!success]- Answer
> > Debian's `/bin/sh` is dash, which has no `[[`, and a `#!/bin/sh` script is run by `/bin/sh`, not by bash.
> > The shell parses `[[` as an ordinary command name and reports status 127.
> > posh behaves the same way and is a stricter test of the same assumption.
> >
> > Follow-up: How would you find every such construct in a repository before the first deploy fails?

> [!question] L5: What do posh and yash each give you that dash does not?
>
> > [!success]- Answer
> > posh is dash's complement: it rejects some things dash accepts (`local` only as an extra, no `$'...'`) and enforces exactly Debian Policy 10.4.
> > yash gives a mode that rejects every documented extension (`doc/posix.txt`) and follows POSIX.1-2024.
> > dash is the runtime; the other two are checkers.
> >
> > Follow-up: Which one would you add to CI first for a Debian-only fleet, and why?

> [!question] L5: Why is `printf '%s' x` safer than `echo -n x` in a portable script?
>
> > [!success]- Answer
> > POSIX.1-2024 says implementations shall not support `echo` options, and on XSI systems `-n` is a string to print.
> > yash prints `-n x` literally, while dash, bash, zsh, and posh treat `-n` as an option.
> > `printf` has one specification everywhere.
> >
> > Follow-up: What is the one place `printf` is slower, and which shell shows it?

> [!question] L6: Predict the output under yash 2.61 and under posh 0.14.1.
>
> ```sh
> echo -n a; echo b
> PATH=/nonexistent
> echo c
> ```
>
> > [!success]- Answer
> > yash prints `-n a` and `b` on separate lines, then `no such command` for `echo c` on stderr, exits 127, and prints nothing for `c`.
> > posh prints `ab` with no newline between them (`echo -n a` suppresses it), then `c`, because `echo` is a builtin in posh.
> > The difference is that yash's `echo` is a substitutive built-in found only through `PATH` and defaults to XSI style.
> >
> > Follow-up: How would you rewrite the script so both print `a`, `b`, `c` on three lines?

> [!question] L6: Debug this script: it passes under bash and dash but a Debian CI job that uses posh aborts at the last line with no output.
>
> ```sh
> #!/bin/sh
> set -eu
> log() { printf '%s\n' "$*" >&2; }
> main() {
>   for arg in "$@"; do log "arg=$arg"; done
>   log done
> }
> main "$@"
> ```
>
> > [!success]- Answer
> > posh 0.14.1 treats `"$@"` as an unset-parameter error under `set -u` when there are no positional parameters, printing `@: parameter not set` at line 8.
> > POSIX.1-2024 XCU 2.15 (`set -u`) exempts `@` and `*`, so the script is correct and posh is wrong, but the portable fix is cheap.
> > Change the call and the loop to use `${1+"$@"}`; the lab's guarded-form test passes in every shell.
> >
> > Follow-up: Why is it still worth fixing code that is right according to the standard?

> [!question] L6: What does yash's `command -v printf` print and why?
>
> > [!success]- Answer
> > It prints an absolute path such as `/usr/bin/printf`.
> > `printf` is a substitutive built-in in yash, so `search_command` in `exec.c` finds it through the external command on `PATH` and then uses the built-in body.
> > If `PATH` has no `printf`, `command -v printf` prints nothing and returns non-zero.
> >
> > Follow-up: What other names are substitutive in 2.61, and which of them became substitutive in 2.59?

> [!question] L6: Why does `set -o posixly-correct` inside a yash script leave `$RANDOM` working?
>
> > [!success]- Answer
> > yash creates `RANDOM` during variable initialization only when `posixly_correct` is false, and initialization runs once at startup.
> > Running `set -o posixly-correct` later flips the flag for the parser and executor but does not delete the variable.
> > Starting as `sh` or with `-o posixly-correct` on the command line sets the flag before initialization.
> >
> > Follow-up: What other behavior is decided at startup rather than per command, and how would you find it in the source?

> [!question] L7+: A team wants a "strict shell" CI gate that blocks bashisms. Design it.
>
> > [!success]- Answer
> > Define the contract first: Debian's `/bin/sh` (POSIX.1-2017 plus policy extras) or POSIX.1-2024.
> > Run each script under posh for the first, yash with `-o posixly-correct` for the second, and dash and bash as controls, with each shell's version pinned because posh 0.14.1 and 0.14.6 differ.
> > Add `shellcheck --shell=sh` as the cheap static layer, and assert on exit status plus an expected stdout, not only on "ran without error".
> > Record known false positives (posh's `set -u` and `"$@"`, yash's `echo -n`) as per-shell expectations instead of suppressing the gate.
> >
> > Follow-up: What do you do when the two checkers disagree about a construct?

> [!question] L7+: Why can a strict shell give a false pass, and give two concrete examples from this note.
>
> > [!success]- Answer
> > A shell is strict about what it was designed to reject, and permissive elsewhere.
> > posh keeps `$((x++))`, the comma operator, and `test -a`, so scripts using them pass although POSIX.1-2024 does not require them.
> > yash's POSIX mode accepts `$'...'`, which Debian's dash 0.5.12 rejects, so a pass under yash does not mean the script runs on Debian's `/bin/sh`.
> > The union of the two verdicts plus a real `/bin/sh` is the only gate that covers both directions.
> >
> > Follow-up: How would you measure how much of your repository's risk each checker covers?

> [!question] L7+: Why is the posh `optind = 0` hang on macOS a design lesson and not just a bug?
>
> > [!success]- Answer
> > The code resets `getopt` state through a glibc extension, so portability depended on the libc, not on the shell's own tests.
> > A reference implementation of "strict POSIX" that is built and tested on one platform encodes that platform's behavior.
> > The remedy is portable code (set `optind = 1` and `optreset = 1` where available, or avoid libc `getopt` in the shell) and a CI matrix over libc implementations.
> >
> > Follow-up: What other libc or kernel behaviors would you suspect in a shell implementation?

## Related

Prerequisites: [[Dash-and-Bashisms]]

Next: [[ksh93-Features]]

See also: [[Shell-Landscape-What-Runs-Where]], [[Choosing-a-Shell]], [[Zsh-versus-POSIX]], [[Zsh-Emulation-Modes]], [[mksh]], [[BusyBox-ash]], [[Oils-and-YSH]], [[Bash-POSIX-Mode]], [[Arithmetic-Expansion]], [[Aliases]], [[Background-Jobs-and-wait]]

## Further reading

- POSIX.1-2024 XCU 2, Shell Command Language (https://pubs.opengroup.org/onlinepubs/9799919799/utilities/V3_chap02.html): the normative text for 2.2.4 `$'...'`, 2.6.4 arithmetic, 2.8.1 consequences of shell errors, and 2.15 special built-ins.
- POSIX.1-2024 `echo`, `test`, and `getopts` pages (same site): the XSI echo rule, the removal of `-a` and `-o` from `test`, and the `OPTIND` encoding rule.
- Debian Policy, section 10.4 Scripts (https://www.debian.org/doc/debian-policy/ch-files.html): the exact list of extras a `/bin/sh` script may assume, and the sentence that names posh.
- Debian package tracker for posh (https://tracker.debian.org/pkg/posh): which posh version is in which suite today.
- posh source tarballs `posh_0.14.1.tar.xz` and `posh_0.14.6.tar.xz` (https://ftp.debian.org/debian/pool/main/p/posh/): `src/builtins.c`, `syn.c`, `var.c`, and `debian/changelog` are the ground truth for everything in the posh section.
- yash 2.61 source and manual (https://github.com/magicant/yash/releases/download/2.61/yash-2.61.tar.xz): `doc/posix.txt`, `doc/builtin.txt`, `exec.c`, `builtin.c`, and `NEWS` document the mode and its history.
- yash home page (https://magicant.github.io/yash/): the project's stated goal and its list of limitations.
- getopt(3), Linux man-pages (https://man7.org/linux/man-pages/man3/getopt.3.html): why `optind = 0` is a glibc idiom and not portable.
