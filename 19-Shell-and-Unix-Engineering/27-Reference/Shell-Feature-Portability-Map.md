---
type: concept
track: [sde, distinguished]
level:
status: solid
last_reviewed:
sources:
  - "https://pubs.opengroup.org/onlinepubs/9799919799/utilities/V3_chap02.html"
  - "https://pubs.opengroup.org/onlinepubs/9799919799/utilities/V3_chap01.html"
  - "https://pubs.opengroup.org/onlinepubs/9799919799/utilities/read.html"
  - "https://pubs.opengroup.org/onlinepubs/9799919799/utilities/echo.html"
  - "https://pubs.opengroup.org/onlinepubs/9799919799/xrat/V4_xcu_chap01.html"
  - "https://www.debian.org/doc/debian-policy/ch-files.html"
  - "https://mirrors.kernel.org/gnu/bash/bash-5.3.tar.gz"
  - "https://raw.githubusercontent.com/mirror/busybox/master/shell/ash.c"
  - "https://raw.githubusercontent.com/MirBSD/mksh/master/mksh.1"
  - "https://magicant.github.io/yash/doc/posix.html"
  - "https://magicant.github.io/yash/doc/syntax.html"
  - "https://magicant.github.io/yash/doc/expand.html"
  - "https://raw.githubusercontent.com/magicant/yash/trunk/NEWS"
  - "https://zsh.sourceforge.io/Doc/Release/Options.html"
  - "https://raw.githubusercontent.com/torvalds/linux/master/fs/binfmt_script.c"
  - "https://support.apple.com/en-us/102360"
  - "https://services.nvd.nist.gov/rest/json/cves/2.0?cveId=CVE-2014-6271"
  - "https://metadata.ftp-master.debian.org/changelogs/main/d/dash/dash_0.5.12-12_changelog"
  - "https://changelogs.ubuntu.com/changelogs/pool/main/d/dash/dash_0.5.12-6ubuntu5/changelog"
  - "https://git.kernel.org/pub/scm/utils/dash/dash.git/log/?h=v0.5.13"
  - "https://raw.githubusercontent.com/zsh-users/zsh/master/Src/subst.c"
  - "https://raw.githubusercontent.com/zsh-users/zsh/master/Src/params.c"
---

# Shell Feature Portability Map

> [!summary] Claim
> Portability is a property of one feature on one shell build, not of a script, so the way to ship a script is to rank every feature it uses into a tier, pin the shell for anything above the standard, and prove each such feature with a probe that runs on each shell family you target.

Part of [Reference](README.md) in [Shell and Unix Engineering](../README.md).

## TL;DR

- Mechanism: the kernel or the caller picks a shell by name (`#!` line, `sh script`, `sh -c`), and that shell implements the POSIX core plus its own extensions, gated by release, build options, invocation name, and mode.
- Rule: stay inside POSIX.1-2024 plus the five extras Debian Policy 10.4 lets `/bin/sh` scripts assume, name the shell in the shebang for anything more, and prove each extra feature by running a probe per shell family (the [lab](../labs/27-shell-feature-portability-map/) has 22 of them).
- Trap: the usual failure is silent, not loud; in Debian's dash `if [[ ... ]]` is "command not found", status 127, and `if` reads that as false, so the else branch runs and the script reports success.
- Portability fact: in the lab's own assertions none of the 22 probed features has the same value in all nine shell families, and the same bytes under `/bin/sh` mean bash 3.2.57 in POSIX mode on macOS (measured here), dash on Debian, and BusyBox ash on Alpine (shell matrix).
- When not to use it: a script that must run on arbitrary hosts and needs maps, JSON, or error handling beyond `set -e` belongs in a language with one implementation, or in a container or Nix closure that ships its own pinned bash.

## Mental model

```mermaid
flowchart TD
  A["Feature the script wants"] --> B{"In POSIX.1-2024<br/>and in every shell you ship to?"}
  B -->|"yes"| T0["Tier 0: write it once<br/>pipefail, dollar-single-quote and read -d<br/>still need a version probe"]
  B -->|"no"| C{"One of the five extras in<br/>Debian Policy 10.4?"}
  C -->|"yes"| T1["Tier 1: de facto baseline<br/>local, echo -n, test -a and -o,<br/>kill -signal, numeric trap"]
  C -->|"no"| D{"Can the shebang pin<br/>the shell and its version?"}
  D -->|"yes"| T2["Tier 2: name bash, zsh or ksh<br/>and test that shell and version"]
  D -->|"no"| T3["Tier 3: probe at run time<br/>or rewrite with Tier 0 and 1"]
  T0 --> V["One probe per feature<br/>per shell family in CI"]
  T1 --> V
  T2 --> V
  T3 --> V
  V --> W["Unsupported feature fails as<br/>syntax error, status 127,<br/>or a different value"]
```

The flowchart is the decision a reviewer runs for each construct in a script.
The first diamond asks whether the specification requires the feature, and even a required feature can sit in the "needs a probe" box because POSIX.1-2024 added `$'...'`, `pipefail`, and `read -d`, which shells shipped before 2024 do not all have.
The second diamond catches the small set of non-POSIX features that every shell a distribution calls `sh` must have, because Debian Policy says scripts may assume them.
The third diamond is the escape hatch: anything else is a property of a named shell, so the shebang must name it, and the version too when the feature arrived late (associative arrays need bash 4.0, `${x@Q}` needs bash 4.4).
Every tier ends in the same verification box, because the way a missing feature fails (parse error, status 127, or a silently different value) is decided by the shell, not by you.

## How it works

### Which shell runs your bytes

A script starts as an `execve(2)` of a file.
When the file begins with `#!`, the Linux kernel's `load_script` in `fs/binfmt_script.c` (torvalds/linux master, as of 2026-11) returns `-ENOEXEC` unless bytes 0 and 1 are `#` and `!`, finds the interpreter path as the first run of non-space characters, treats the rest of the line as at most one optional argument, rebuilds `argv` as interpreter, optional argument, script path, and restarts the exec with `open_exec(i_name)`.
POSIX does not specify that mechanism: "If the first line of a file of shell commands starts with the characters "#!", the results are unspecified" (POSIX.1-2024 XCU 2.1).
So three different callers pick the shell: the `#!` line when you run `./script`, the command you typed when you run `sh script`, and `system()` or `popen()`, whose command language POSIX defines as this same chapter (POSIX.1-2024 XCU 2.1).
The name `sh` is only a path, and the file behind it differs by system.
On this macOS 27.3 host `/bin/sh` is bash 3.2.57 and `set -o` lists `posix on`, because `/var/select/sh` is a symlink to `/bin/bash` (measured 2026-11-29).
Apple documents that link: "you can change /var/select/sh to /bin/bash, /bin/dash, or /bin/zsh" to test script compatibility (Apple Support 102360, as of 2026-11).
In the shell matrix Debian's `sh` is dash 0.5.12 and Alpine's is BusyBox ash 1.37.0.

### The invocation name and the mode

Several shells change behavior by the name they were started under.
bash started as `sh` runs in POSIX mode; the probe reports it as `posix_mode=yes` for `/bin/sh` on macOS and for `bash --posix`.
yash started with the name `sh` enables POSIXly-correct mode, in which "most yash-specific functionalities are disabled": the double-bracket command, the `function` keyword, `RANDOM`, here strings, process redirection, and array assignment are all rejected (yash manual, POSIXly-correct mode, as of 2026-11).
zsh invoked as `sh` or `ksh` sets the options its manual marks `<S>` or `<K>`, and `zsh --emulate sh` does the same on demand (Apple Support 102360; zsh manual 16.2 Description of Options).
Four of those options explain the lab's zsh columns.
`SH_WORD_SPLIT <K> <S>` splits unquoted parameter expansions, `BSD_ECHO <S>` "disables backslashed escape sequences in echo strings unless the -e option is specified", `IGNORE_BRACES <S>` turns off brace expansion, and `OCTAL_ZEROES <S>` reads a leading `0` as octal (all from the zsh manual's option list, as of 2026-11).
Native zsh has all four off, so the same four lines print different answers in `zsh` and in `zsh --emulate sh` (lab, measured: `unquoted_split` 1 versus 2, `echo_escape` interpreted versus literal, `brace_expansion` expanded versus literal, `arith_leading_zero` 11 versus 9).

### What the standard requires and what it leaves open

The standard is the Tier 0 floor, and it states where it stops.
Reserved words are 16 required words plus six that "may be recognized as reserved words, in which case the results are unspecified": `[[`, `]]`, `function`, `namespace`, `select`, and `time` (POSIX.1-2024 XCU 2.4).
So `[[` and the `function` keyword are not forbidden, they are reserved for the implementation.
`$'...'` is required: "A sequence of characters starting with a dollar-sign immediately followed by a single-quote shall preserve the literal value of all characters up to an unescaped terminating single-quote, with the exception of certain backslash-escape sequences" (POSIX.1-2024 XCU 2.2.4).
The rationale records that ksh93 "also consumes an arbitrary number of hexadecimal digits; bash consumes at most two" after `\x`, and the standard leaves more than two unspecified (POSIX.1-2024 XRAT C.2.2.4).
`pipefail` is specified, including that the shell samples the option when the pipeline starts, not when it sets the exit status (POSIX.1-2024 XCU 2.9.2; XCU 2.15 set).
`read` takes `-d delim` in the 2024 synopsis `read [-r] [-d delim] var...` (POSIX.1-2024 XCU read).
Arithmetic is narrow on purpose: "Only signed long integer arithmetic is required", only decimal, octal, and hexadecimal constants are required, and `++` and `--` are not required (POSIX.1-2024 XCU 2.6.4).
The operator table is the C one, the comma operator "need not be supported", and there is no exponentiation operator in it (POSIX.1-2024 XCU 1.1.2.1), which is why `$((2**3))` is a Tier 3 feature.
Because octal constants are required, `x=010; echo $((x + 1))` is 9 in a conforming shell; native zsh, ksh93, and mksh print 11 (lab, measured for zsh and ksh93).
The mksh manual says a leading zero is not octal "except in POSIX mode, as required by the standard", so the 11 holds for mksh outside POSIX mode (as of 2026-11).
A leading `((` is left to the implementation: shells "may treat the "((" as introducing as an arithmetic evaluation instead of a grouping command" (the doubled "as" is in the published text), and "a conforming application shall ensure that it separates the two leading '(' characters with white space" (POSIX.1-2024 XCU 2.9.4.1).
Brace expansion is "allowed but not required by this standard, but if supported must be performed before all of the standard word expansions" (POSIX.1-2024 XRAT C.2.6).
Arrays are not defined at all; the standard only notes that "shells that support array assignment as an extension" accept `export x=(1 2 3)` when the command word is literally `export` (POSIX.1-2024 XCU 2.15, export APPLICATION USAGE).
`echo` is the sharpest case: "if any of the operands contain a backslash character, the results are implementation-defined", and only XSI systems define the escape set (POSIX.1-2024 XCU echo).

### The de facto layer

Debian Policy 10.4 says "Scripts may assume that /bin/sh implements the POSIX.1-2017 Shell Command Language plus the following additional features not mandated by POSIX.1-2017" (Debian Policy ch-files, 10.4, as of 2026-11).
The list has five entries.
`echo -n` must not print a newline when `echo` is a built-in.
`test` must support `-a` and `-o` as binary operators.
`local` must work, including `local a b c=delta d`.
`kill -signal` must accept names and the XSI numbers 0, 1, 2, 3, 6, 9, 14, and 15.
`trap` must accept numeric signals, with 13 (`SIGPIPE`) added.
Anything beyond that, the policy says, needs the shell named in the first line "and the package must depend on the package providing the shell".
The one shell family in the lab that fails the policy's `local` entry is ksh93, where the command is absent (`local_builtin=absent`, measured on ksh93u+ 2012; the linked notes record the same for ksh93u+m 1.0.10).
ShellCheck 0.11.0 does not follow the policy: `-s sh` flags `local` as SC3043 (measured), so a clean `-s sh` run is stricter than Debian.

### Implementation switches you cannot see from the script

bash's NEWS is the version ledger: 4.0 added `mapfile`, associative arrays, `|&`, `&>>`, `;&`, `globstar`, and `coproc`; 4.4 added the `${parameter@spec}` family; 5.1 made process substitution available in POSIX mode (bash-5.3 NEWS, sections for bash-4.0, bash-4.4 and bash-5.1).
macOS ships 3.2.57, which has none of 4.0 and later, so `typeset -A` fails there (lab, `/bin/bash` printed `assoc_array=no`).
bash's POSIX mode changes more than parsing: Apple's 3.2.57 `echo` interprets `\t` in POSIX mode while bash 5.3.15 does not, and the 3.2 POSIX-mode shell rejects `<(...)` where 5.3 accepts it (lab, measured; the probe reads `[ -o posix ]` and the tests branch on it).
BusyBox ash is the extreme case: "So far, all bash compat is controlled by one config option" (`shell/ash.c`), and 15 separate `BASH_*` defines hang off `ASH_BASH_COMPAT`, which is `default y` in the source tree (BusyBox master, as of 2026-11-28).
The defines are named for the `function` keyword, `&>file`, `$'...'`, pattern substitution, substrings, `[[ ... ]]` (which also needs `ASH_TEST`), `source`, `pipefail`, the hostname, epoch, and `SHLVL` variables, `BASH_XTRACEFD`, `read -d`, `wait -n`, and `<(...)` (only when `/dev/fd` exists).
So "BusyBox ash supports `[[`" is a property of a build, not of a release number, and the same file documents what its `[[` is: "= is glob match operator, not equality operator" with a TODO list of quoting gaps.
yash gained the double-bracket command and `local` in 2.48 (2018-12-22) and `read -d` in 2.59 (2025-05-13), and `pipefail` in 2.42 (2016-08-27) (yash NEWS), so a "yash" column needs a version.
dash 0.5.13 added `$'...'` and `pipefail` upstream (commits "parser: Add dollar single quote", 2024-06-22, and "jobs: Implement pipefail option", 2024-04-05, both in tag v0.5.13), while Debian's 0.5.12-7 and later carry only a `pipefail` patch ("Implement pipefail option (Closes: #1071238)", Debian dash changelog); the Homebrew dash 0.5.13.5 on this host decodes `$'\t'` and has `pipefail`, and the macOS `/bin/dash` does not decode it (lab and spot check, 2026-11-29).
One more dash difference comes from the system around it, not from dash: Alpine's BusyBox installs `/usr/bin/[[` as an applet link, so dash 0.5.12 on Alpine runs `[[ abc = abc ]]` as an external command and the probe prints `yes`, while Debian and macOS dash print `no` (shell matrix, measured 2026-11-29).
ksh93 is two shells: 93u+ 2012-08-01 (macOS `/bin/ksh`) and 93u+m 1.0.10 (Debian), which differ in `read -d ''`, `test <`, subscript evaluation, and `cd -P -e` (see [[POSIX-2024-Changes]] and [[Arithmetic-Expansion]]).
mksh R59 has two builds in the matrix (Alpine 2020/10/31 and Debian 2025/04/26) that differ in `${x@^}` and in whether `${#x}` counts characters without `set -U` (see [[Bash-Parameter-Transformations]] and [[Parameter-Expansion]]).
posh is dash-like on purpose and lacks `$'...'`, `pipefail`, `alias`, `read -d`, `${v//a/b}`, and `trap ... ERR`.

### How an unsupported feature fails

There are three failure shapes, and the standard decides the first two.
A shell language syntax error "shall exit" a non-interactive shell, and so does an error in a special built-in utility (POSIX.1-2024 XCU 2.8.1).
Command not found is neither: the shell continues and `$?` is 127.
The third shape is no failure at all, because the feature exists and means something else.
This shell session shows all three, run on the host on 2026-11-29:

```text
$ dash -c 'if [[ -n x ]]; then echo then; else echo else; fi; echo "status after: $?"'
dash: 1: [[: not found
else
status after: 0
$ dash arr.sh        # line 1 echo before, line 3 a=(x y), line 4 echo after
before
arr.sh: 3: Syntax error: "(" unexpected
$ echo $?
2
$ zsh -c 'v="a b"; for w in $v; do echo "<$w>"; done'
<a b>
```

The first case is shape two: dash prints "not found" on stderr, `if` treats status 127 as false, and the script carries on down the else branch with a clean exit status.
The second is shape one, and it also shows that dash reads and executes incrementally: `before` was printed, then the parse error at line 3 ended the shell with status 2 and `after` never ran.
On the same file bash 5.3 and macOS `/bin/sh` printed `before` and `after` and returned 0, because both accept `a=(x y)`.
The third is shape three: native zsh does not field split `$v`, so the loop body ran once with `a b`, and no shell printed any error.

A fourth case sits between shapes one and two: a builtin that rejects an operator it does not know.
`[ log == log ]` under dash 0.5.13.5 prints `[: log: unexpected operator` and returns 2, so an `if` around it takes the else branch with the script's own status still 0 (measured 2026-11-29).
Bash, macOS `/bin/sh`, bash `--posix`, and ksh93u+ 2012 accept `==` in `[` and take the then branch; native zsh never reaches `[`, because a bare `==` word is an `=command` expansion and the line aborts with `= not found` (measured here).
The POSIX operator is `=`, so the portable spelling costs one character.

### Probing a feature without crashing the probe

The lab's `probe.sh` runs each feature's code as `( eval "$code" )` inside `$( ... )`, so a syntax error, a fatal special-built-in error, or a command-not-found ends only the throwaway subshell.
Per feature that is two `fork(2)` calls and one `execve(2)` of `cat` to read the code from a here-document, plus a `pipe(2)` and a `read(2)` to collect the output.
Measured on an Apple M3 Pro under macOS 27.3, one full run of all 23 probes takes about 84 ms in dash 0.5.13.5, 101 ms in zsh 5.9.2, 88 ms in ksh93u+ 2012, 118 ms in `/bin/bash` 3.2.57, and 122 ms in bash 5.3.15 (`/usr/bin/time -p` over 20 runs each; the per-run resolution is about 10 ms).
A second session on the same host measured 62 ms for dash and 85 ms for bash 5.3.15 (20 runs each, 2026-11-29), so read these as load-dependent figures in the 50 to 150 ms band, not as a benchmark.
That is fine for a one-time start-up check and wrong for a hot path.
Feature detection beats version sniffing because the version string is the wrong key: `$BASH_VERSION` is empty in `zsh --emulate sh`, which has `<(...)`, and non-empty in bash 3.2 POSIX mode, which does not.
The lab computes every value from the feature's own output and never prints a constant, so a probe that stops working turns into `no`, and the test for that feature fails in every family where `no` was not expected.

## Numbers and limits

| Quantity | Value | Source |
|---|---|---|
| Reserved words POSIX requires | 16 | POSIX.1-2024 XCU 2.4 |
| Words an implementation may reserve, results unspecified | 6: `[[`, `]]`, `function`, `namespace`, `select`, `time` | POSIX.1-2024 XCU 2.4 |
| Non-POSIX features Debian Policy lets `/bin/sh` scripts assume | 5 | Debian Policy 10.4, fetched 2026-11-29 |
| Required arithmetic width | signed long | POSIX.1-2024 XCU 2.6.4 |
| BusyBox ash bash-compat features behind one switch | 15 `BASH_*` defines, `ASH_BASH_COMPAT` default `y` | BusyBox master `shell/ash.c`, as of 2026-11-28 |
| bash 4.0 features missing on macOS `/bin/bash` | associative arrays, `mapfile`, `\|&`, `&>>`, `;&`, `globstar`, `coproc` | bash-5.3 NEWS, bash-4.0 section; lab for `typeset -A` |
| Feature releases of yash | `[[` and `local` 2.48 (2018-12-22), `read -d` 2.59 (2025-05-13) | yash NEWS |
| Features probed by the lab | 23 (22 features and the POSIX-mode flag) | lab, `probe.sh` |
| Lab tests | 24, all passing in each of nine shell invocations run here | lab, `bats portability.bats`, 2026-11-29 |
| Shell invocations run here | `bash` 5.3.15, `/bin/bash` 3.2.57, `/bin/sh` (3.2.57 POSIX mode), `bash --posix`, `/bin/bash --posix`, `zsh` 5.9.2, `zsh --emulate sh`, `dash` 0.5.13.5, `/bin/ksh` 93u+ 2012-08-01 | lab, macOS 27.3, arm64 |
| Time for one full probe run | dash 84 ms, ksh93u+ 88 ms, zsh 101 ms, bash 3.2 118 ms, bash 5.3 122 ms; a second session gave dash 62 ms, bash 5.3 85 ms | measured here, Apple M3 Pro, 20 runs each, load-dependent |
| `[ log == log ]` status in dash 0.5.13.5 | 2 (`unexpected operator`); ShellCheck 0.11.0 reports SC3014 | measured here, 2026-11-29 |
| Shells probed in the shell matrix images, not on the host | mksh R59 (2020/10/31 Alpine, 2025/04/26 Debian), yash 2.58.1 (Alpine), posh 0.14.1 (Debian), BusyBox ash 1.37.0 (both), ksh93u+m 1.0.10 (Debian), dash 0.5.12 (Alpine 0.5.12-r3, Debian 0.5.12-12), bash 5.2.37 (both) | `probe.sh` run once per shell in the Alpine 3.22 and Debian 13 images, 2026-11-29 |

## Portability

### Shell features

Legend: `Y` means the feature works and `N` means the probe printed `no` (parse error or missing command); other cells are the value the probe printed.
Columns bash 3.2, bash 5.3, zsh, zsh as sh, dash, and ksh93 were run for this note (versions in the Numbers table); columns marked `(src)` are the lab's per-family assertions, taken from the cited notes' matrix tables and the vendor sources named in How it works, not run on this host, and confirmed by running `probe.sh` once per shell in the shell matrix's Alpine 3.22 and Debian 13 images on 2026-11-29.
The ShellCheck column is `shellcheck -s sh` 0.11.0, measured on a file that used each construct once.

| Feature | POSIX.1-2024 | bash 3.2 | bash 5.3 | zsh | zsh as sh | dash | ksh93 | mksh (src) | yash (src) | posh (src) | BusyBox (src) | ShellCheck |
|---|---|---|---|---|---|---|---|---|---|---|---|---|
| `$'...'` | required (XCU 2.2.4) | Y | Y | Y | Y | Y in 0.5.13, N in 0.5.12 | Y | Y | Y | N | Y | SC3003 |
| `function f { :; }` | may be reserved, unspecified (XCU 2.4) | Y | Y | Y | Y | N | Y | Y | Y | N | Y | SC2113 |
| `local` | not defined | Y | Y | Y | Y | Y | N, command absent | Y | Y (2.48 and later) | Y | Y | SC3043 |
| `[[ a = a ]]` | may be reserved, unspecified (XCU 2.4) | Y | Y | Y | Y | N; Y on Alpine through BusyBox's `/usr/bin/[[` | Y | Y | Y (2.48 and later) | N | Y, with `ASH_BASH_COMPAT` | SC3010 |
| `a=(x y)` | extension noted, not defined (XCU 2.15) | Y | Y | Y | Y | N | Y | Y | Y | N | N | SC3030 |
| `typeset -A m` | not defined | N | Y | Y | Y | N | Y | N | N | N | N | SC3044 for `declare` |
| `cat <<< hi` | not defined | Y | Y | Y | Y | N | Y | Y | Y | N | N | SC3011 |
| `set -o pipefail` | required (XCU 2.9.2, 2.15) | Y | Y | Y | Y | Y in 0.5.13 and Debian 0.5.12-7 on, N in Alpine and macOS 0.5.12 | Y | Y | Y | N | Y | SC3040 |
| `alias` built-in | required utility; XCU 2.3.1 | Y | Y | Y | Y | Y | Y | Y | Y | N | Y | none |
| `read -d :` | required (read synopsis) | Y | Y | Y | Y | N | Y | Y | N in 2.58.1, Y from 2.59 | N | Y | SC3045 |
| `$((2**3))` | no such operator (XCU 1.1.2.1) | 8 | 8 | 8 | 8 | N | 8 | N | N | N | 8 | SC3019 |
| `x=010; $((x + 1))` | octal required, so 9 (XCU 2.6.4) | 9 | 9 | 11 | 9 | 9 | 11 | 11 | 9 | 9 | 9 | none |
| `echo 'a\tb'` | implementation-defined (XCU echo) | literal | literal | interpreted | literal | interpreted | literal | interpreted | interpreted | interpreted | literal | SC2028 (note) |
| `echo {a,b}` | allowed, not required (XRAT C.2.6) | a b | a b | a b | `{a,b}` | `{a,b}` | a b | a b | `{a,b}` | `{a,b}` | `{a,b}` | SC3009 |
| fields in `set -- $v`, `v='a b'` | split required (XCU 2.6.5) | 2 | 2 | 1 | 2 | 2 | 2 | 2 | 2 | 2 | 2 | SC2086 |
| `echo $10`, ten parameters | `$1` then `0` (XCU 2.5.1) | a0 | a0 | j | a0 | a0 | a0 | a0 | a0 | a0 | a0 | SC1037 |
| `trap : ERR` | not defined | Y | Y | Y | Y | N | Y | Y | N | N | Y | SC3047 |
| `(( 1 + 1 == 2 ))` | extension permitted (XCU 2.9.4.1) | Y | Y | Y | Y | N | Y | Y | N | N | N | SC3006 |
| `cat <(echo a) <(echo b)` | not defined | a b | a b | a b | a b | N | a b | N | `b` only | N | a b | SC3001 |
| `${x@Q}` round trip | not defined | N | Y | N | N | N | N | Y | N | N | N | no warning |
| `${v//a/b}` | not defined | Y | Y | Y | Y | N | Y | Y | Y | N | Y | SC3060 |

Footnotes for the table.
Under `/bin/sh` on macOS (bash 3.2.57, POSIX mode) the `echo` cell is interpreted and the `<(...)` cell is N; bash 5.3 in POSIX mode keeps `echo` literal and `<(...)` working, and the lab asserts both through `posix_mode`.
The yash `b` only cell is process redirection, not substitution: `<(cmd)` redirects the command's standard input and expands to nothing, so the first `cat` operand disappears (yash manual, POSIXly-correct mode lists "process redirection" as an extension; the lab's `process_subst` asserts `b`).
The dash `$'...'` and `pipefail` cells are the two places the lab accepts either value, because dash releases differ: it checks that a dash which decodes `$'...'` also has `pipefail` (0.5.13 added both), and that `set -o` lists `pipefail` exactly when the probe prints 1.
The zsh `a0` in the `zsh as sh` column comes from `KSH_ARRAYS <K> <S>`: without braces, zsh's `fetchvalue` in `Src/params.c` then reads a single digit, so `$10` is `$1` followed by `0` (zsh source, `Src/subst.c` passes the no-brackets mode when `KSH_ARRAYS` is set and the name has no braces, as of 2026-11; measured on zsh 5.9.2, where setting `ksharrays` alone in native zsh flips `$10` from `j` to `a0` and none of `shwordsplit`, `ignorebraces`, `octalzeroes`, `bsdecho`, `posixbuiltins`, `shglob`, `shfileexpansion`, `shnullcmd`, `shoptionletters`, or `kshoptionprint` does).
Cells in the `(src)` columns rest on the cited notes' measurements and on the vendor sources named above, not on a run on this host; one probe run per shell in the shell matrix images on 2026-11-29 printed the value in every such cell.
The yash `a=(x y)` cell is Y because the assignment parses, but yash's `${#a[@]}` applies `#` to each element and prints `1 1`; yash spells the element count `${a[#]}`, which prints 2 (shell matrix, yash 2.58.1).
The dash `[[` cell on Alpine is not a dash feature: dash finds BusyBox's `[[` applet through `PATH` and runs it as an external `test`, so the same script fails on Debian's dash.

### Utilities that stand in for a missing shell feature

The shell under test never changes which `seq`, `realpath`, or `echo` binary runs, so these rows follow the utility's implementation.

| Behavior | GNU coreutils | BSD and macOS | BusyBox | uutils | Source |
|---|---|---|---|---|---|
| `seq 3 1` (decreasing range with no step) | prints nothing, status 0 | prints `3 2 1` | prints nothing, status 0 | not measured | [[Brace-Expansion]] lab, GNU 9.7 on Debian 13, Alpine 3.22, macOS |
| `seq -w 8 10` | `08 09 10` | `08 09 10` | `08 09 10` | not measured | [[Brace-Expansion]], measured |
| `seq -f FORMAT` | yes | yes | no, "unrecognized option: f" | not measured | [[Brace-Expansion]], measured |
| `/bin/echo "-e"` (the flag as the only argument) | swallows the flag, prints a bare newline | prints `-e` | standalone binary not measured; the `ash` built-in swallows the flag and prints a bare newline | not measured | [[printf-versus-echo]] |
| `realpath -e` and `-E` (2024 options) | `-E` missing in coreutils 9.7 | both missing on macOS 27.2 | both missing | not measured | [[POSIX-2024-Changes]], run once per OS |
| `timeout -f -p` | present | `/usr/bin/timeout` present | missing both; exit status 143 | not measured | [[POSIX-2024-Changes]] |

uutils was not measured by any note this one links; treat its cells as unknown, not as equal to GNU.

## Worked example

The [lab](../labs/27-shell-feature-portability-map/) has two files: `probe.sh`, 22 features plus a POSIX-mode flag, and `portability.bats`, 24 tests that assert each feature's exact value per shell family.
The core of `probe.sh` is this function, quoted byte for byte from the lab file:

```sh
# feature NAME: read the feature's code from stdin, run it, and print NAME=OUTPUT.
# Print NAME=no when the code printed nothing: it failed to parse or a command was missing.
feature() {
  code=$(cat)
  [ -z "$want" ] || [ "$want" = "$1" ] || return 0
  seen=1
  out=$( (eval "$code") 2>/dev/null)
  printf '%s=%s\n' "$1" "${out:-no}"
}
```

Two of its features, also byte for byte:

```sh
# `local`: scoped when the function returns 0 and the caller's value survives; absent when it fails.
feature local_builtin <<'EOF'
v=g
f() { local v=l; }
f
st=$?
if [ "$st" = 0 ] && [ "$v" = g ]; then echo scoped; else echo absent; fi
EOF
```

```sh
# Process substitution: yash treats `<(...)` as a redirection, so it reads only the last one.
feature process_subst <<'EOF'
echo $(cat <(echo a) <(echo b))
EOF
```

Each test runs the probe through `run_lab` for one feature and compares the value with the entry for the shell family; the comparison helper is, byte for byte:

```bash
# expect FAMILY=VALUE...: compare $value with the entry for the shell family under test.
expect() {
  local family pair
  family=$(lab_shell_family)
  for pair in "$@"; do
    if [ "${pair%%=*}" = "$family" ]; then
      if [ "$value" != "${pair#*=}" ]; then
        echo "family $family: expected '${pair#*=}', probe printed '$value'" >&2
        return 1
      fi
      return 0
    fi
  done
  echo "no expectation for family $family" >&2
  return 1
}
```

A family with no entry fails the test, so an unexpected shell never passes silently.
Run it against any shell with `LAB_SHELL`:

```sh
LAB_SHELL=dash bats portability.bats
LAB_SHELL="zsh --emulate sh" bats portability.bats
```

Captured on the host (macOS 27.3, arm64) on 2026-11-29, `bats portability.bats` printed `1..24` and 24 `ok` lines, with no `not ok`, for each of `bash`, `/bin/bash`, `/bin/sh`, `bash --posix`, `/bin/bash --posix`, `zsh`, `zsh --emulate sh`, `dash`, and `/bin/ksh`.
The `read -d` test branches on the yash version, because 2.59 added the option, and the double-bracket test branches for dash on whether `command -v '[['` finds an external `[[`, because Alpine's BusyBox installs one; the other 22 tests are unchanged.
The probe's own output differs by shell; this is `dash` 0.5.13.5, captured:

```text
posix_mode=no
ansi_c_quote=yes
function_keyword=no
local_builtin=scoped
double_bracket=no
indexed_array=no
assoc_array=no
here_string=no
pipefail_status=1
pipefail_listed=yes
alias_builtin=yes
read_delimiter=no
arith_power=no
arith_leading_zero=9
echo_escape=interpreted
brace_expansion={a,b}
unquoted_split=2
positional_ten=a0
err_trap=no
arith_command=no
process_subst=no
transform_quote=no
pattern_substitution=no
```

And this is macOS `/bin/sh`, bash 3.2.57 in POSIX mode, captured:

```text
posix_mode=yes
ansi_c_quote=yes
function_keyword=yes
local_builtin=scoped
double_bracket=yes
indexed_array=2
assoc_array=no
here_string=hi
pipefail_status=1
pipefail_listed=yes
alias_builtin=yes
read_delimiter=a
arith_power=8
arith_leading_zero=9
echo_escape=interpreted
brace_expansion=a b
unquoted_split=2
positional_ten=a0
err_trap=yes
arith_command=yes
process_subst=no
transform_quote=no
pattern_substitution=bXb
```

Read the two outputs side by side and the map is concrete: 11 of the 23 lines differ (`diff` of the two captures), and a script written on the second shell fails on the first at `function`, `[[`, `a=(...)`, `<<<`, `read -d`, `**`, brace expansion, `trap : ERR`, `((`, and `${v//a/b}`.
Both shells print `no` for `<(...)` and both interpret the `echo` escape, so those two lines agree even though the shells are unrelated.
The sibling [[Userland-Differences-Map]] covers the utility side, which this probe deliberately leaves out.

## Pitfalls

> [!warning] Silent else branch from `[[` in a `#!/bin/sh` script
> Trigger: a script with `#!/bin/sh` and `if [[ $f == *.log ]]` runs fine on macOS, where `/bin/sh` is bash 3.2.57, and is deployed to Debian or Ubuntu, where `sh` is dash.
> Symptom: dash prints `[[: not found`, `$?` is 127, `if` treats that as false, and the else branch runs; with `set -e` nothing stops, because a failing `if` condition does not trigger errexit (captured above, status after: 0).
> Fix: use `case $f in *.log) ... ;; esac` or `[ ]`, or change the shebang to `#!/bin/bash` and depend on bash; run `shellcheck -s sh`, which reports SC3010; see [[Dash-and-Bashisms]] and [[Double-Bracket-Conditional]].

> [!warning] `==` inside `[ ]` is a bashism that fails closed in dash
> Trigger: `if [ "$x" == y ]`, which bash, ksh93, and macOS `/bin/sh` accept, in a script that runs under dash.
> Symptom: dash prints `unexpected operator` and returns 2, `if` takes the else branch, and the script exits 0 (measured with dash 0.5.13.5); native zsh aborts the line with `= not found`.
> Fix: write `[ "$x" = y ]`, or `case $x in y) ... ;; esac`; `shellcheck -s sh` reports SC3014 for it; see [[Dash-and-Bashisms]].

> [!warning] A parse error after the script has already acted
> Trigger: a bashism that is a syntax error in the target shell, such as `a=(x y)` on line 3 of a file that already deleted or wrote something on lines 1 and 2.
> Symptom: dash executes incrementally, so `before` ran, then `Syntax error: "(" unexpected` and status 2, leaving a half-finished job (captured above); bash and macOS `/bin/sh` accept the file, so the bug appears only on the stricter host.
> Fix: run `sh -n script` and `shellcheck -s sh` in CI on the shell that production uses, and put destructive work after a validation phase; see [[Shell-Grammar]] and [[Cross-Shell-CI-Matrices]].

> [!warning] Native zsh does not split unquoted parameters
> Trigger: a Bourne-style script run by zsh, for example `for w in $v`, or code pasted from a zsh login shell into a `#!/bin/zsh` file.
> Symptom: no error, one iteration with `a b` instead of two (captured above); `$10` is the tenth argument in native zsh and `$1` followed by `0` everywhere else; a leading zero is decimal in native zsh, so `$((08))` works there and aborts bash and dash.
> Fix: quote every expansion and loop over `"$@"` or `set --` lists; for code that must run under zsh as Bourne, start it with `emulate -L sh` or run `zsh --emulate sh`, which the lab shows changes splitting, `echo`, braces, and octal; see [[Zsh-versus-POSIX]] and [[Zsh-Emulation-Modes]].

> [!warning] Leading zeros are octal in the standard and decimal in some shells
> Trigger: `$((month + 1))` where `month` comes from `date +%m` and holds `08` or `09`.
> Symptom: bash prints `value too great for base (error token is "08")` and dash prints `arithmetic expression: expecting EOF: "08"`, while zsh, ksh93, and mksh accept it, so the failure shows up in August only on some hosts (captured above).
> Fix: strip the zeros with POSIX parameter expansion for a digit string such as `m=08`: `while [ "${m#0}" != "$m" ]; do m=${m#0}; done; m=${m:-0}`, which turns `000` into `0` and leaves `0` as `0`; do not use `10#08`, which is a bash and ksh extension; see [[Arithmetic-Expansion]].

> [!warning] `echo` with a backslash or a leading dash
> Trigger: `echo "$msg"` where `msg` contains `\t`, `\n`, or starts with `-n` or `-e`.
> Symptom: dash, posh, mksh, yash, and native zsh interpret the escape, while bash, ksh93, BusyBox, and `zsh --emulate sh` print it literally (lab); Apple's bash 3.2.57 interprets it in POSIX mode; the standard calls all of this implementation-defined (POSIX.1-2024 XCU echo).
> Fix: use `printf '%s\n' "$msg"`; see [[printf-versus-echo]].

> [!warning] Two shells called dash, two called ksh93, two called mksh
> Trigger: a test that passes on "dash" or "ksh93" in CI and fails in production.
> Symptom: dash 0.5.12 on Alpine, macOS `/bin/dash`, and Ubuntu 24.04 (whose 0.5.12-6ubuntu5 changelog has no `pipefail` entry) rejects `set -o pipefail` and aborts, Debian's 0.5.12-7 and later accept it, and 0.5.13 also decodes `$'...'` (lab, Homebrew 0.5.13.5; [[Pipelines-and-And-Or-Lists]]); ksh93u+ 2012 and 93u+m 1.0.10 disagree on `read -d ''` and `test <`.
> Fix: record the full version in the CI matrix and branch tests on it, and detect `pipefail` with `(set -o pipefail) 2>/dev/null`, which is safe because the error ends only the subshell (POSIX.1-2024 XCU 2.8.1); see [[Cross-Shell-CI-Matrices]].

> [!warning] A build option, not a version, decides the BusyBox features
> Trigger: relying on `[[`, `${v//a/b}`, `read -d`, or `<(...)` in a script that runs on an Alpine, router, or initramfs BusyBox.
> Symptom: works on the BusyBox you tested, fails on a build with `ASH_BASH_COMPAT` off, because one switch gates 15 features (`shell/ash.c`, as of 2026-11-28); BusyBox's `[[` also treats `=` as a glob match, which differs from bash's rules for quoting.
> Fix: probe at run time or write Tier 0 and 1 only for BusyBox targets; see [[BusyBox-ash]].

> [!warning] yash reads `<(cmd)` as a redirection
> Trigger: `diff <(a) <(b)` or `cat <(a) <(b)` under yash, or under yash started as `sh`, which forbids it.
> Symptom: no error under yash outside POSIX mode, but the process redirection consumes the command's standard input and expands to nothing, so only the last producer reaches `cat` (lab: `process_subst` is `b`).
> Fix: use named FIFOs or temporary files for portable code, or pin bash or zsh; see [[Process-Substitution]] and [[Strict-POSIX-Shells-posh-and-yash]].

> [!warning] A bash-only feature becomes an attack surface when the shebang resolves to bash
> Trigger: `export -f` exported functions, which only bash implements in the matrix, on a host where `sh` is bash and `CGI`, DHCP, or `sshd` ForceCommand pass attacker-controlled environment variables into it.
> Symptom: CVE-2014-6271 (Shellshock), published 2014-09-24, affected "GNU Bash through 4.3", which "processes trailing strings after function definitions in the values of environment variables" (NVD).
> Fix: keep attacker-controlled environment variables away from any shell, and treat the choice of the shell behind `sh` in a service as a security decision; see [[Shellshock]] and [[Variable-Contexts-and-Exported-Functions]].

## Security and robustness

- The probe `eval`s only literal code from its own here-documents; never extend `feature` to take a name or code from an argument, a file the user controls, or the environment.
- The probe finds `cat`, `grep`, and `printf` through `PATH`; a hostile `PATH` changes what it reports, so run it with a fixed `PATH` and never as root with an inherited one ([[PATH-Hijacking]]).
- Fail closed: no output means `no`, never `yes`; a probe that cannot decide must disable the feature, not enable it.
- Portability changes security properties, not just behavior.
  Arithmetic on an untrusted value runs `$(cmd)` found in an array subscript in bash 3.2 to 5.3, mksh R59, posh, and ksh93u+ 2012, and not in dash, BusyBox, zsh, yash, or ksh93u+m ([[Arithmetic-Expansion]]).
  `read` into an untrusted variable name is injectable through `arr[...]` in bash, zsh, mksh, and posh, and not in dash, BusyBox, or yash ([[The-read-Builtin]]).
  So validate with a `case` pattern before any arithmetic or `read`, which behaves the same everywhere ([[Command-Injection]], [[eval-and-sh-c]]).
- Do not treat `$BASH_VERSION`, `$ZSH_VERSION`, or `uname` as proof that a feature exists; they say which shell or kernel, not which build options or mode.
- Pin what you can: a container or Nix closure with one bash version removes the matrix, which is the strongest robustness measure; see [[Entrypoint-Script-Patterns]] and [[Portable-sh-for-configure]].
- A BusyBox, yash, or bash POSIX-mode `sh` that silently drops an extension is a feature of hardening, not a bug; a script that needs the extension should say so and refuse to start (`probe` first, `exit 2` with a message) instead of limping on.

## The principal's view

Decide the shell estate once, per class of script, and write the decision down.
Scripts that other people's machines run through `sh` get Tier 0 plus the Debian five and are checked with `shellcheck -s sh` and a four-shell matrix: dash, BusyBox ash, a bash in POSIX mode, and one strict shell such as posh or yash ([[Cross-Shell-CI-Matrices]]).
Scripts you deploy get a pinned bash 4.4 or later in the image, and the shebang names it; on macOS the stock `/bin/bash` is 3.2.57, so a developer laptop is the one place where Tier 2 bash fails (lab: `/bin/bash` printed `assoc_array=no`), and the answer is `#!/usr/bin/env bash` plus a Homebrew or Nix bash, not a downgrade of the script.
Interactive shells are not script targets: zsh as the macOS login shell since 10.15 (Apple Support 102360) is a reason to test under `zsh --emulate sh`, not to write zsh scripts for other hosts.
The trade-off is readability against reach: Tier 0 code has no arrays, no `[[`, and no `local` outside the Debian rule, so it is longer and harder to review, and a pinned bash costs a dependency and a supply-chain pin ([[Supply-Chain-Pinning-and-Verification]]).
Name the downside plainly in the style guide: every Tier 2 feature is a decision to depend on a specific shell binary, and the bill arrives as an incident on the one host that has a different `sh`.
Use a different tool when the script needs associative data, JSON, or structured errors across more than two shell families; at that point a Python, Go, or Rust program with a lockfile has fewer moving parts than a probe matrix ([[Migrating-Shell-to-Real-Languages]]).
Use the probe in this note only for start-up checks of scripts you cannot pin; do not put a 100 ms probe on a hot path.
The review rule that carries most weight is cheap: a pull request that adds a Tier 2 or Tier 3 construct must name the shell it requires in the shebang and add a test row for that shell family.

## Interview questions

> [!question] L5: Why does a script starting `#!/bin/sh` that works on a laptop print `[[: not found` on a Debian server, and what are two fixes?
>
> > [!success]- Answer
> > On the macOS host `/bin/sh` is bash 3.2.57 in POSIX mode, which implements `[[`.
> > On Debian `sh` is dash, which has no `[[`, so the command is not found and returns status 127.
> > Fix one is to rewrite the test with `case` or `[ ]`, which are POSIX.
> > Fix two is to change the shebang to bash and make the package depend on bash, as Debian Policy 10.4 requires for anything beyond its list.
> >
> > Follow-up: why did the script not stop, even with `set -e`?
> > Because `if` used the 127 as a false condition, and a failing `if` condition does not trigger errexit.

> [!question] L5: Predict the output: `x=010; echo $((x + 1))` under bash, dash, and native zsh.
>
> > [!success]- Answer
> > bash and dash print 9, because POSIX requires octal constants and `010` is eight.
> > Native zsh prints 11, because it reads the leading zero as decimal unless `OCTAL_ZEROES` is set; `zsh --emulate sh` prints 9.
> >
> > Follow-up: what does `$((08))` do in each?
> > bash and dash report an error, because 8 is not an octal digit; native zsh prints 8.

> [!question] L5: Which non-POSIX features may a Debian `/bin/sh` script rely on?
>
> > [!success]- Answer
> > Five: `echo -n` without a newline, `-a` and `-o` in `test`, `local` with several names and an initial value, `kill -signal` with names and the XSI numbers, and numeric `trap` signals including 13.
> > Anything else needs the shell named in the first line and a package dependency.
> >
> > Follow-up: which shell family in the lab lacks `local`?
> > ksh93; the probe prints `absent` there.

> [!question] L6: Debug this script, which deletes the log files on a Mac, deletes nothing on Debian, and aborts at once under an unpatched dash: what are all of its portability bugs?
>
> ```sh
> #!/bin/sh
> set -eu
> set -o pipefail
> files=$(ls)
> for f in $files; do
>   if [ "${f##*.}" == log ]; then rm -- "$f"; fi
> done
> ```
>
> > [!success]- Answer
> > `set -o pipefail` is a fatal error in dash builds without the patch (Alpine's 0.5.12 package, macOS `/bin/dash`, Ubuntu 24.04) and in posh, so the script stops before the loop; Debian's 0.5.12-12 accepts it.
> > Test the option with `(set -o pipefail) 2>/dev/null` first.
> > `==` inside `[ ]` is a bashism: dash's `test` prints `unexpected operator` and returns 2 (measured with dash 0.5.13.5), `if` reads that as false, and nothing is removed, with exit status 0.
> > Native zsh treats the bare word `==` as an `=command` expansion and aborts with `= not found` (measured with zsh 5.9.2), so the same line is a third behavior.
> > The POSIX operator is a single `=`, and `case` is the better tool for a suffix.
> > `for f in $files` splits on whitespace, so names with spaces break, and native zsh would not split at all.
> > `files=$(ls)` parses `ls` output, which cannot represent every file name.
> > The fix is `for f in ./*.log; do if [ -e "$f" ]; then rm -- "$f"; fi; done`, with a `case` if the pattern needs more than one suffix.
> >
> > Follow-up: why is the `./` prefix safe for this input?
> > The glob `./*.log` yields only names relative to the current directory, so the prefix cannot rewrite an absolute path; for names from any other source, check for a leading `/` or use `--` and no prefix.

> [!question] L6: How do you test for a feature in a script that must not die when the feature is missing?
>
> > [!success]- Answer
> > Run the code in a subshell with `eval`, for example `( eval 'set -o pipefail' ) 2>/dev/null`.
> > A syntax error or an error in a special built-in exits a non-interactive shell (POSIX.1-2024 XCU 2.8.1), but only the subshell, so the parent sees a non-zero status.
> > Compute a value from the code's own output instead of printing a constant, so a broken probe cannot report support.
> >
> > Follow-up: why is `$BASH_VERSION` a weaker test?
> > It is empty in `zsh --emulate sh` and set in bash 3.2 POSIX mode, and neither fact tells you whether `<(...)` works.

> [!question] L6: Predict the output of `echo $(cat <(echo a) <(echo b))` under bash 5.3, yash 2.58.1, and macOS `/bin/sh`.
>
> > [!success]- Answer
> > bash 5.3 prints `a b`, because both process substitutions become file names.
> > yash prints `b`: `<(cmd)` is a process redirection that feeds the command's standard input and expands to nothing, so `cat` has one redirection left, and the later one wins.
> > macOS `/bin/sh` is bash 3.2.57 in POSIX mode and reports a syntax error near `(`; bash 5.1 and later accept the syntax in POSIX mode.
> >
> > Follow-up: how would you write the same comparison portably?
> > Write each producer to a temporary file made with `mktemp` and clean up with a trap, or use named FIFOs with a guaranteed reader.

> [!question] L7+: Design a portability policy for 400 scripts that run on macOS laptops, Debian and Alpine containers, and a router with BusyBox.
>
> > [!success]- Answer
> > Classify each script by the weakest shell it must run on, then set one tier per class.
> > Router and `sh` scripts get Tier 0 plus the Debian five, linted by `shellcheck -s sh` and run in a dash, BusyBox, bash POSIX-mode, and posh or yash matrix.
> > Container-deployed scripts pin bash in the image and may use Tier 2, with the shebang naming it.
> > Laptop scripts that need arrays use `#!/usr/bin/env bash` with a managed bash, because `/bin/bash` is 3.2.57.
> > Add a test row per non-core feature, a start-up probe where pinning is impossible, and an owner who reviews new Tier 2 constructs.
> > Measure first: count constructs by ShellCheck code before choosing a tier, so the policy follows the estate.
> >
> > Follow-up: what number would make you rewrite a script in another language?
> > When it needs a feature that exists in only one shell family, for example associative arrays, and must also run on a host where that family is not guaranteed.

> [!question] L7+: Why does native zsh keep a different default from every other shell, and what does that mean for portable code?
>
> > [!success]- Answer
> > zsh made a different default choice for each of the four behaviors that its sh and ksh emulation reverses: field splitting, `echo` escapes, brace handling, and octal constants.
> > Its manual marks the emulation defaults `<S>` and `<K>`, and `zsh --emulate sh`, or `emulate -L sh` inside a function, switches them on.
> > Portable code therefore must not rely on native zsh behavior, and zsh users get Bourne behavior by asking for it.
> > The emulation is not complete: the lab still shows `typeset -A` and `<(...)` working under `zsh --emulate sh`, so it is not a conformance check for a strict shell.
> >
> > Follow-up: where do you run the strict check?
> > In dash and posh, which reject the extensions, plus `shellcheck -s sh`.

> [!question] L7+: Alpine's BusyBox `ash` accepts `[[`, so is it safe to use there?
>
> > [!success]- Answer
> > Only for that build.
> > BusyBox gates 15 bash-compat features, including `[[`, on one `ASH_BASH_COMPAT` switch that is on by default in the source tree, but any distribution or embedded image can turn it off.
> > Its `[[` is also a separate implementation whose source comment says `=` is a glob match and lists quoting gaps, so the semantics are not bash's.
> > Treat it as a build property: probe it at run time, pin the BusyBox, or write Tier 0.
> >
> > Follow-up: how would you find out which features a given BusyBox has?
> > Run the probe on the target image, because the build config is not exposed to the script.

## Related

Prerequisites: [[Shell-and-Unix-Glossary]]

Next: [[Userland-Differences-Map]]

See also: [[POSIX-sh-Bash-Zsh-and-Fish-Compared]], [[Signals-Exit-Codes-and-Limits]], [[ShellCheck-Warning-Index]], [[Expansion-and-Redirection-Cheat-Sheet]], [[Reading-the-POSIX-Standard]], [[POSIX-2024-Changes]], [[Dash-and-Bashisms]], [[Bash-3-2-on-macOS]], [[Bash-POSIX-Mode]], [[Zsh-versus-POSIX]], [[Zsh-Emulation-Modes]], [[BusyBox-ash]], [[Strict-POSIX-Shells-posh-and-yash]], [[Shell-Landscape-What-Runs-Where]], [[Choosing-a-Shell]], [[Four-Userlands-GNU-BSD-BusyBox-uutils]], [[Cross-Shell-CI-Matrices]], [[Dollar-Single-Quotes]], [[Arithmetic-Expansion]], [[printf-versus-echo]]

## Further reading

- POSIX.1-2024 XCU chapter 2, Shell Command Language (https://pubs.opengroup.org/onlinepubs/9799919799/utilities/V3_chap02.html): the Tier 0 floor, including 2.2.4, 2.4, 2.6.4, 2.8.1, 2.9.2, 2.9.4.1, and 2.15.
- POSIX.1-2024 XCU chapter 1, 1.1.2.1 (https://pubs.opengroup.org/onlinepubs/9799919799/utilities/V3_chap01.html): the arithmetic operator table that excludes exponentiation.
- POSIX.1-2024 XCU `read` and `echo` (https://pubs.opengroup.org/onlinepubs/9799919799/utilities/read.html, https://pubs.opengroup.org/onlinepubs/9799919799/utilities/echo.html): the `-d` option and the implementation-defined backslash behavior.
- POSIX.1-2024 Rationale for the Shell and Utilities (https://pubs.opengroup.org/onlinepubs/9799919799/xrat/V4_xcu_chap01.html): why brace expansion is optional and how `$'...'` was reconciled between ksh93 and bash.
- Debian Policy 10.4, Scripts (https://www.debian.org/doc/debian-policy/ch-files.html): the only written, maintained list of non-POSIX features a `sh` script may assume.
- bash-5.3 NEWS (https://mirrors.kernel.org/gnu/bash/bash-5.3.tar.gz, file `bash-5.3/NEWS`): the per-release feature ledger that dates each bash feature.
- BusyBox `shell/ash.c` (https://raw.githubusercontent.com/mirror/busybox/master/shell/ash.c): the single `ASH_BASH_COMPAT` switch and the comment on what its `[[` does.
- yash manual, POSIXly-correct mode (https://magicant.github.io/yash/doc/posix.html) and NEWS (https://raw.githubusercontent.com/magicant/yash/trunk/NEWS): the list of extensions a strict mode removes, with release dates.
- zsh manual, Description of Options (https://zsh.sourceforge.io/Doc/Release/Options.html): the `<S>` and `<K>` flags that define what emulation changes.
- Linux `fs/binfmt_script.c` (https://raw.githubusercontent.com/torvalds/linux/master/fs/binfmt_script.c): the code that turns a `#!` line into an interpreter exec.
- Apple Support, Use zsh as the default shell on Mac (https://support.apple.com/en-us/102360): the documented `/var/select/sh` switch and `zsh --emulate sh`.
- NVD CVE-2014-6271 (https://services.nvd.nist.gov/rest/json/cves/2.0?cveId=CVE-2014-6271): the Shellshock record, for what a bash-only feature costs when the shell is the wrong one.
