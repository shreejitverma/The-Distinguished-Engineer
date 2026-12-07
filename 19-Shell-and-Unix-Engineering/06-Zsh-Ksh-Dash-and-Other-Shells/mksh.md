---
type: concept
track: [sde, distinguished]
level:
status: solid
last_reviewed:
sources:
  - "https://github.com/MirBSD/mksh/archive/refs/heads/master.tar.gz"
  - "https://pubs.opengroup.org/onlinepubs/9799919799/utilities/V3_chap02.html"
  - "https://services.nvd.nist.gov/rest/json/cves/2.0?keywordSearch=mksh"
  - "https://services.nvd.nist.gov/rest/json/cves/2.0?keywordSearch=MirBSD%20Korn"
  - "https://services.nvd.nist.gov/rest/json/cves/2.0?cveId=CVE-2008-1845"
  - "https://nvd.nist.gov/vuln/detail/CVE-2008-1845"
---

# mksh

> [!summary] Claim
> mksh is the MirBSD Korn shell, a small, fast-starting, pdksh-descended interpreter that is the system shell on Android and a common `/bin/ksh` elsewhere, whose deliberate departures from POSIX and bash (32-bit wraparound arithmetic, no associative arrays, no `=~`, `|&` as a coprocess, no `{1..3}`) make it a portability target that must be tested and not assumed.

Part of [Zsh, Ksh, Dash, and Other Shells](README.md) in [Shell and Unix Engineering](../README.md).

Versions in this note: mksh master snapshot reporting `R59 2025/12/23` (built and probed for this note, as of 2026-11); Debian 13 ships `R59 2025/04/26` and Alpine 3.22 ships `R59 2020/10/31` (as measured in the shell matrix, 2026-10).

## TL;DR

- Mechanism: one C program with its own stdio (`shf`), a hand-written lexer and parser that compiles one top-level command at a time into an arena-allocated tree, then executes it and frees the arena before reading the next command.
- Rule: write to POSIX plus the small Korn subset (`typeset`, `print`, `[[ ]]` without `=~`, indexed arrays, `function` with local scope), run `lksh` or `set -o posix` when you need POSIX arithmetic and echo, and never rely on bash-isms.
- Trap: arithmetic is exactly 32-bit signed with silent wraparound, so `$((2147483647 + 1))` is `-2147483648` and an epoch-millisecond value silently wraps; `h[key]=v` on an undeclared array silently uses index 0 because `key` is evaluated as arithmetic.
- Portability: mksh runs the same C source on Android, BSD, Linux, macOS, OS/2 and others, but versions differ (Alpine R59 2020 still had builtin `cat` and `sleep`, removed upstream after R59c), and `mksh` as `/bin/sh` is only POSIX-ish when built as `lksh` with `MKSH_BINSHPOSIX`.
- When not to use it: when you need associative arrays, regex matching, `{1..N}`, `mapfile`, `local -n` semantics from bash, 64-bit arithmetic without `lksh`, or a team that only tests under bash; use bash, or move the logic out of shell.

## Mental model

```mermaid
flowchart TD
  A["exec: argv0 and flags<br/>mksh, lksh, sh, rmksh, builtin name"] --> B["main_init<br/>builtin table, inittraps, import environment"]
  B --> C["typeset IFS reset after import<br/>imported integers untrusted"]
  C --> D["shell loop<br/>compile one command list"]
  D --> E["execute tree<br/>XFORK or XEXEC flags"]
  E -->|"external command"| F["exchild: fork<br/>cleartraps, then execve"]
  E -->|"builtin or function"| G["run in the shell process<br/>funsub and valsub share state"]
  E -->|"single plain command in sh -c"| H["DOTCOMEXEC: execve in place<br/>no fork"]
  F --> I["reclaim: free the command's Area<br/>and temp files"]
  G --> I
  H --> I
  I --> D
```

The kernel starts the binary and `main_init` decides what it is from `argv[0]`: a builtin name (the shell can be a symlink to itself under a builtin's name), a restricted shell if the name starts with `r`, and, only in builds with `MKSH_BINSHPOSIX` or `MKSH_BINSHREDUCED`, an `sh` that turns on `posix` or `sh` mode.
It then builds the builtin hash table, installs handlers for `SIGINT`, `SIGQUIT`, `SIGTERM` and `SIGHUP`, imports the environment, and immediately resets `IFS`.
The loop in `shell()` calls `compile()` to turn the next command list into a tree, `execute()` runs it (forking in `exchild` for external commands or running in-process for builtins, functions, and function substitutions), and `reclaim()` frees the tree and temporary files before the loop reads the next command.
The one optimisation that skips the fork is `-c` with a single plain command containing no shell-syntax characters, which sets `DOTCOMEXEC` so the shell `execve`s the command in place.

## How it works

### Lineage and variants

mksh is the continuation of the Public Domain Korn Shell (pdksh), which began as a public-domain Bourne shell in the mid-1980s and gained ksh88-compatible extensions; pdksh development ended in 1999 (mksh FAQ, "How does this relate to ksh or the Korn Shell?").
MirBSD's shell started in 2002, took over OpenBSD's 2003-era cleanup of pdksh, and after 2004 diverged with a reorganised parser and many new features (same FAQ entry).
OpenBSD, NetBSD and QNX still ship their own pdksh descendants, which are not mksh (mksh FAQ, "Why do other BSDs and QNX still use pdksh instead of mksh?"), and the same FAQ calls posh "a pdksh derivative" (see [[Strict-POSIX-Shells-posh-and-yash]]).
The FAQ also claims, on the maintainer's authority, that mksh "has replaced pdksh in all contemporary systems except QNX, NetBSD and OpenBSD" and became the Android system shell; MidnightBSD adopted it as its system shell.

The same source builds two binaries (mksh R59 2025/12/23 `sh.h`, `mksh_ari_t`; `Build.sh` option `-L`):

| Binary | `KSH_VERSION` | `mksh_ari_t` | Intended use |
| --- | --- | --- | --- |
| `mksh` | `@(#)MIRBSD KSH R59 2025/12/23` | `signed int`, exactly 32 bit | interactive and scripts, consistent arithmetic everywhere |
| `lksh` | `@(#)LEGACY KSH R59 2025/12/23` | C `long` | `/bin/sh` replacement, POSIX arithmetic width (POSIX.1-2024 XCU 2.6.4 requires at least signed `long`) |

Both version strings were printed by the binaries built for this note; `sh.h` comments say the 32-bit types guarantee "signed and unsigned integer wraparound, even across division and modulo".
With `-DMKSH_BINSHPOSIX` a binary invoked as `sh` or `-sh` calls `change_flag(FPOSIX, ...)` during `main_init`; with `MKSH_BINSHREDUCED` it enables `sh` mode instead (mksh R59 2025/12/23 `main.c`, `main_init`).
The mksh FAQ packaging entry recommends installing `build-lksh/lksh` as `/bin/lksh` with `/bin/sh` linked to it, built with `-DMKSH_BINSHPOSIX`.

### Building

There is no portable `Makefile`: the tree's own `Makefile` (header `$MirOS: src/bin/mksh/Makefile`) is the BSD make file for MirBSD's base system, while the portable build is `Build.sh`, a shell script that probes the compiler like autoconf (mirtoconf) and compiles directly; `-M` writes a `Makefrag.inc` for people who want make (mksh FAQ, "Why doesn't this use a Makefile to build?").
`sh Build.sh -r` skips formatting the manual page and builds `mksh`; run `./test.sh` after, which needs `/bin/ed` and `perl` (mksh FAQ, packaging footnote).
Cross builds export `CC` and `TARGET_OS`.
The compile-time switches that change behavior are listed at the end of `Build.sh`: `MKSH_SMALL` (smaller, slower, no Vi mode by default), `MKSH_NO_CMDLINE_EDITING`, `MKSH_UNEMPLOYED` (no job control), `MKSH_NOPROSPECTOFWORK` (no jobs or coprocesses), `MKSH_ASSUME_UTF8`, `MKSH_EARLY_LOCALE_TRACKING` (for SuSE), `MKSH_PRINTF_BUILTIN` (`funcs.c` registers `printf` only under it), and `MKSH_BINSHPOSIX` / `MKSH_BINSHREDUCED`.
Consequence: two binaries both reporting `R59` can differ in builtins and options, so feature-detect, do not version-sniff.
Building the snapshot for this note with `CC=clang sh Build.sh -r` on macOS arm64 produced a 349160-byte `mksh` (measured here, 2026-11-28); the `-L` build produced a binary of the same size.

### Startup and the environment

`main_init` (mksh R59 2025/12/23 `main.c`) runs in a fixed order:

1. Create the builtin table with `ktinit(APERM, &builtins, 7)`, a comment there noting "currently up to 50 builtins: 75% of 128 = 2^7".
2. Parse options early for `-T`, then apply the `r` and `sh` argv0 rules.
3. `initvar()`, `inittraps()`, `coproc_init()`, keyword table, history vector.
4. `init_environ()`, which imports variables with the `IMPORT | EXPORT` flags, accepting only valid names (`var.c`, `vtypeset`: an environment string with an invalid name or no `=` returns NULL).
5. `typeset(TinitIFS, 0, 0, 0, 0)` under the comment "for security": `IFS` is reset after the import, so an `IFS` in the environment never reaches the script.
   POSIX.1-2024 requires this: "The shell shall set IFS to <space><tab><newline> when it is invoked" (XCU 2.5.3).
   The mksh manual says the same for `IFS`: "This parameter is not imported from the environment when the shell is started."
6. Set `PS1`; if the shell runs as root and `PS1` has no `#`, the default is used even if exported.
7. Mark `BASHPID`, `PGRP`, `PPID`, `USER_ID`, `KSHUID`, `KSHEGID`, `KSHGID` as unsigned integers.

Startup files (mksh manual "Startup files", mksh FAQ "How does mksh load configuration files?"):

- A login shell reads `/etc/profile`, then `~/.profile`.
- An interactive shell then expands `ENV`; if it is unset or empty it reads `~/.mkshrc` (Android: `/system/etc/mkshrc`; OpenWrt and FreeWRT: `/etc/mkshrc`).
- A privileged shell (real and effective IDs differ, or `-p`) reads only `/etc/suid_profile` and then drops privileges unless `-p` was given explicitly.
- Non-interactive scripts read nothing, which is why `ENV` and `BASH_ENV` games do not apply (see [[BASH_ENV-and-ENV]]).

### One command at a time: lexer, parser, arena

`shell()` (`main.c`) is the whole interpreter loop: `compile(s, Ja)` returns the next tree, `execute(t, 0, NULL)` runs it, and the label `source_no_tree` runs `reclaim()`, whose comment reads "remove temp files and free ATEMP Area".
All parse-tree memory comes from arenas (`Area`, `lalloc.c`), so the cost of a command is bounded by that command's size and nothing accumulates across a long script.

Two visible consequences, both measured by hand with the binary built for this note:

- A syntax error is found when its line is reached, not before the script starts: `mksh -c 'echo before` newline `echo after $('` prints `before` and then `syntax error: unmatched '('` with status 1.
- Per POSIX.1-2024 XCU 2.8.1 a non-interactive shell "shall exit" on a shell-language syntax error, so one unsupported construct kills the script at its line, after earlier lines already ran.
  An error inside `eval` of an unsupported construct (for example `=~`) exits the shell or subshell that ran the `eval`, which the lab probe catches by running `eval` in a subshell.

A construct that opens a quote the lexer never closes behaves differently: the shell matrix saw that `$'\c\\'` is a parse error in mksh (its `\c\` consumes only one backslash), and the unterminated quote swallows the rest of the file, so every test that ran that script failed.
Keep shell-specific syntax behind `eval` or in its own file.

### Substitution forms

`comsub()`, `funsub()` and `valsub()` in `eval.c` implement three substitutions (mksh manual "Substitution"):

| Form | Runs in | Result | `exit` |
| --- | --- | --- | --- |
| `$(list)` | a subshell | stdout, trailing newlines stripped | ends the subshell |
| `${ list;}` (funsub) | the current environment, in a new function-like scope | stdout captured through a temporary file | does not end the parent, for ksh93 compatibility |
| `${\| list;}` (valsub) | the current environment | the value of `REPLY` set inside | affects the parent "like in a function call" |

`valsub()` creates a block, `local(TREPLY, ...)`, executes the list, and copies out `REPLY`; `funsub()` runs the list with `XXCOM | XERROK` and `maketemp(ATEMP, TT_FUNSUB, ...)` backs the captured output.
The lab asserts that mksh, and bash 5.3, give `F=inner V=v`, while ksh93 gives `F=inner V=ERR` (it has funsub but not valsub) and dash, zsh, and bash before 5.3 reject both.
`$(<file)` is special-cased to read the file without a fork (`comsub`, the branch commented `$(<file)`).

### Arithmetic

Expressions use `mksh_ari_t` (32-bit signed) unless they begin with a sole `#`, which switches to `mksh_uari_t` (32-bit unsigned); overflow wraps silently (mksh manual "Arithmetic expressions", "CAVEATS").
Operators beyond C: `^<` and `^>` rotate; `base#number` supports bases up to 36 and base 1 means a character code (`1#a` is 97; `'x'` is the ksh93 spelling).
A leading `0` is not octal ("as that's unsafe") except in `posix` mode; `10#` forces decimal.
An unset or empty parameter is 0.
The shift count is taken modulo 32, which is why `1 << 32` is 1 and `1 << 40` is 256 (measured by hand with the build for this note; the lab asserts `1 << 32`).
The remainder takes the sign of the dividend, so `5 % -3` is 2; for a mathematical modulus the manual gives `(a % b + b) % b`.

Arithmetic evaluates subscripts: `array_index_calc()` in `var.c` runs `substitute()` on the text between `[` and `]` and then `evaluate()`.
That is why `h[k]=v` with an undeclared `h` is not a dictionary store: `k` is an arithmetic variable name, unset, so the index is 0.
Environment protection is narrow: `vtypeset` refuses to coerce an imported value into an integer, replacing a value that `getnum()` rejects with `0` under the comment "Do not permit content from the environment to e.g. execute commands", but plain `$((x))` on an imported string still evaluates `a[$(cmd)]` and runs `cmd`.
The guard is newer than Alpine's R59 2020/10/31: there `typeset -i foo` on an imported `foo=1+1` gives `2`, where Debian's R59 2025/04/26 gives `0` (lab `envint`, shell matrix).
The lab proves that for mksh, bash, and ksh93u+; dash and zsh do not run it.
In the shell matrix images posh 0.14.1 runs it too, while BusyBox ash 1.37.0, yash 2.58.1 and ksh93u+m 1.0.10 (hardened in 2021) do not (measured in the shell matrix, 2026-11).

### Execution: fork, exec, and the `-c` shortcut

`execute()` (`exec.c`) takes flags such as `XFORK`, `XEXEC` ("if XEXEC don't fork"), `XPIPEI`, `XPIPEO`, `XBGND`, `XCOPROC`.
For an external command in the foreground, `exchild()` (`jobs.c`) forks; in the child it calls `cleartraps()` and then `execute(t, ... | XEXEC, NULL)`, which ends in `execve`.
`main_init` sets `SF_MAYEXEC` on the `-c` string when no character of the string is in `C_QUOTE` (the comment in `sh.h` describes it as the characters "requiring quoting, minus space"); `shell()` then sets `DOTCOMEXEC` on a `TCOM` tree, and `comexec()` turns that into `XEXEC`.
The effect, asserted in the lab across families: `mksh -c '/bin/sh script'` is replaced by `/bin/sh` (the pid `$!` equals the pid the script reports), `mksh -c '/bin/sh "script"'` forks because the string has quotes, and `mksh -c ':; /bin/sh script'` forks because the tree is a list.
`trap` clears `DOTCOMEXEC` (`comexec`, the `c_trap` branch) so an `EXIT` trap can still run.
In bash, dash, zsh, ksh93u+, yash, posh and BusyBox ash the quoted and unquoted forms behave alike (measured here for bash 3.2, bash 5.3, dash, zsh, zsh `--emulate sh`, ksh93u+, and in the shell matrix images for yash 2.58.1, posh 0.14.1 and BusyBox ash 1.37.0, as of 2026-11).

### Signals

`inittraps()` (`histrap.c`) always installs `trapsig` for `SIGINT`, `SIGQUIT`, `SIGTERM` and `SIGHUP` ("these are always caught so we can clean up any temporary files"), marks `SIGTERM` as not fatal for interactive use (`TF_DFL_INTR`), and marks `SIGHUP` as fatal.
So a non-interactive mksh catches `SIGTERM`, records it in `trapsig`, and exits at the next check.
The shell matrix observed the consequence: a `kill` that lands in a freshly forked child before the `cleartraps()` call in `exchild` is swallowed.
The handler `trapsig()` only records the signal (`trap = p->set = 1`, plus `intrsig` and `fatal_trap` for a fatal signal), and `cleartraps()` (`histrap.c`) then zeroes `trap`, `intrsig`, `fatal_trap` and every `set` flag, discarding the pending signal before the child reaches `execute(t, ... | XEXEC, NULL)` and `execve` (`exchild` in `jobs.c`, read in the source snapshot).
Wait for the child to `exec` (poll the process name) before killing it, and background `/bin/sleep`, not `sleep`, when a lab needs a distinct name.
Asynchronous lists without job control ignore `SIGINT` and `SIGQUIT` in Debian's R59 2025/04/26, as POSIX.1-2024 XCU 2.12 requires, whereas Alpine's R59 2020/10/31 leaves them at their default (shell matrix).

### Builtins, and the ones that came and went

The builtin table (`funcs.c`, `mkshbuiltins[]`) includes `print`, `let`, `typeset`, `whence`, `bind`, `mknod`, `realpath`, `rename`, `echo`, `pwd`, `read`, `test`, `kill`, `ulimit`, `wait` and the POSIX special builtins.
`printf` exists only when built with `MKSH_PRINTF_BUILTIN`, and then "defers always" to an external `printf` unless called through `builtin`.
`rename` is a thin wrapper around `rename(2)` that "defers always" to an external `rename` when one exists (mksh manual), so the probe calls `builtin rename`, which succeeded here and replaced the target (lab).
The deferral was measured here too: with a stub `rename` first on `PATH`, plain `rename a b` ran the stub while `whence -v rename` still said "shell builtin" (the FAQ entry "rename doesn't work as expected!" predates this rule and still suggests an alias to reach the external tool).
Through R59c mksh shipped builtin `cat` and a sub-second `sleep`, and both are gone after it: the FAQ says `cat` was removed in 2021 because "correct signal handling is hard to get right", and that for `sleep` getting signal handling right portably "isn't feasible" (mksh FAQ, "Didn't there used to be a cat(1) builtin?" and the `sleep` entry).
Alpine's R59 2020/10/31 still has the `cat` builtin and Debian's does not (shell matrix), so scripts that call `cat` where the process identity matters should write `/bin/cat`.
There is no `disown` and no associative array; `nameref` is an alias for `typeset -n`, `integer` for `typeset -i`, `local` for `typeset` (measured with `whence -v`).

### Language features that differ from bash

- Indexed arrays only, index range 0 to 4294967295 (mksh manual "Parameters"); `set -A name a b c`, `name=(a b c)`, `name+=(d)`, `${!name[@]}`, `${#name[@]}`; no `declare -A`, `mapfile`, `readarray`.
- `[[ ... ]]` with `=`, `==`, `!=`, `<`, `>`, and the integer tests, but no `=~`; the FAQ's advice is an extglob: `[[ foo = *@(foo|bar)*baz* ]]`.
- Brace alternation `{a,b}` is on by default (`braceexpand`), numeric ranges are not (`echo {1..3}` prints `{1..3}`, lab); `set -o posix` turns alternation off.
- Parameter operators: `${x@Q}` (quoted for re-entry), `${x@#}` (hash, BAFH1-0), `${x@^}`, `${x:pos:len}`, `${x//pat/rep}`, `${x@/pat/rep}` (re-expanded each iteration), `${!name}` (name of a nameref), `${%name}` (display width).
- `print` (with `-r`, `-n`, `-u`, `-R`), `read -p` and `|&` coprocesses, `whence -v`, `typeset` flags, `$KSH_VERSION`, `EPOCHREALTIME` (`seconds.microseconds`, six digits), `RANDOM` (0 to 32767 from a linear congruential generator), `SECONDS`, `PIPESTATUS`.
- `+=` is string concatenation even on an integer variable: `typeset -i n=5; n+=2; echo $n` prints `52` (measured by hand; FAQ "+= behaves differently from other shells" says the same); use `(( n += 2 ))`.
- `|&` starts a coprocess (`cmd |&` then `read -p`), it does not mean "pipe stderr too"; `echo a |& cat` prints nothing (measured by hand).
- `&>file` redirects both streams unless `posix` or `sh` mode is on, where the manual says it "is not supported" (mksh manual "POSIX mode" and "SH mode").
- Korn-style functions (`function f { ...; }`) have their own option scope and set `$0` to the function name; POSIX-style `f() { ...; }` keep `$0` (measured by hand: `f` printed `f`, `g()` printed the `-c` name argument).
  In both, `typeset x` creates a local that does not inherit the outer value, and `unset x` of that local uncovers the outer `x` again (mksh FAQ, "What differences in function-local scopes are there?"; lab: bash, dash, zsh and ksh93u+ print `[unset]`, and yash 2.58.1 prints `[outer]` like mksh in the shell matrix).
- In a pipeline every stage is a subshell: `echo "a b" | read x y` leaves `x` and `y` empty (measured by hand; FAQ "Something is going wrong with my while...read loop" recommends a coprocess or a here-document).

### UTF-8

`utf8-mode` is `set -U`; non-interactive shells start with it off, interactive shells turn it on from the locale.
Until it is on, `${#x}` counts octets: the lab prints `2 1 2` for the two-octet `a-umlaut` before `set -U`, after it, and after `set +U`.
Builds differ here: Debian's R59 2025/04/26 turns `utf8-mode` on when a UTF-8 locale is in the environment at startup or when the script exports `LC_ALL=C.UTF-8`, and off again when it exports `LC_ALL=C`, so the same lab prints `1 1 2` there, while Alpine's R59 2020/10/31 ignores the locale in both cases (shell matrix).
Internally mksh R59 uses OPTU-16, which is UTF-8 and CESU-8 limited to the Basic Multilingual Plane, with raw octets mapped to U+EF80 to U+EFFF; the manual's CAVEATS section says R60 will use full 21-bit UTF-8 and map raw octets to U-001BBB80 to U-001BBBFF.
POSIX mode requires `utf8-mode` to stay off (FAQ "How POSIX compliant is mksh?"); it was forced off by `set -o posix` in R56 to R59c and decoupled again in R59d.

## Numbers and limits

| Quantity | Value | Source |
| --- | --- | --- |
| Arithmetic width in `mksh` | 32 bit signed, or unsigned after a leading `#`, silent wraparound | mksh manual "Arithmetic expressions" and "CAVEATS"; `sh.h`; lab (`arith`, `unsigned`) |
| Arithmetic width in `lksh` | C `long` (64 bit on LP64 hosts) | `sh.h` `MKSH_LEGACY_MODE`; measured by hand: `lksh -c 'echo $((2147483647+1))'` printed `2147483648` |
| `$((2147483647 + 1))` and `$((1 << 32))` in mksh | `-2147483648` and `1` | lab (`arith`), output below |
| `1 << 40` in mksh | `256` (shift count modulo 32) | measured by hand with R59 2025/12/23 |
| Epoch milliseconds `1795910970504 / 1000` in mksh | `614640` instead of `1795910970` | measured by hand with R59 2025/12/23 |
| Array index range | 0 to 4294967295 | mksh manual "Parameters" |
| Highest numeric base | 36 | mksh manual "Arithmetic expressions" |
| `RANDOM` range | 0 to 32767 | mksh manual `RANDOM` |
| `HISTSIZE` default and maximum | 2047 and 65535 | mksh manual `HISTSIZE` |
| Consecutive EOFs before `ignoreeof` exits | 13 | mksh manual `ignoreeof`; `main.c` `shell()` `attempts = 13` |
| Builtin hash table | 2^7 = 128 slots, about 50 builtins | `main.c` comment at `ktinit(APERM, &builtins, 7)` |
| Binary size of the `-r` build | 349160 bytes | measured here: Apple clang, macOS arm64, 2026-11-28 |
| Exit status for a missing script file | 127 | mksh manual "Invocation" |
| Exit status after a fatal signal | 128 plus the signal number, at most 255 | mksh manual `$?` |
| Signal exit status in other shells | 256 + N in ksh93, 384 + N in yash | shell matrix, 2026-10 |
| Latest versions shipped by distributions | Debian 13: `R59 2025/04/26`; Alpine 3.22: `R59 2020/10/31` | shell matrix, 2026-10 |

The only timing taken was one run of 300 `-c :` starts on this host (1.06 s for mksh, 1.04 s for Homebrew dash, 0.78 s for macOS bash 3.2, 2.2 s for bash 5.3), which is dominated by process creation and inside noise, so this note makes no speed claim.

## Portability

Cells marked `*` were measured by running the same constructs once in the shell matrix images on 2026-11-28 (Debian 13: ksh93u+m 1.0.10, posh 0.14.1, BusyBox ash 1.37.0, mksh R59 2025/04/26; Alpine 3.22: yash 2.58.1, BusyBox ash 1.37.0, mksh R59 2020/10/31); both distribution builds of mksh gave the same answers as the R59 2025/12/23 row in every column.
Every other cell was printed by a probe run on this host (bash 3.2.57, bash 5.3.15, dash from Homebrew, zsh 5.9, macOS ksh93u+ 2012-08-01, the mksh build above), or comes from a cited source.

| Shell | `2147483647 + 1` | `${ cmd;}` and `${\| cmd;}` | `[[ x =~ y ]]` | `typeset -A` | `{1..3}` | `IFS` from environment |
| --- | --- | --- | --- | --- | --- | --- |
| POSIX sh | signed `long` required (XCU 2.6.4) | not specified | `[[` may be a reserved word, unspecified (XCU 2.4) | not specified | not in XCU 2.6 | reset to space, tab, newline (XCU 2.5.3) |
| macOS bash 3.2 | 2147483648 | both rejected | works | invalid option | expands | ignored |
| current bash (5.3) | 2147483648 | both work | works | works | expands | ignored |
| zsh native | 2147483648 | both rejected | works | works | expands | ignored |
| zsh `--emulate sh` | 2147483648 | both rejected | works | works | literal | ignored |
| dash | 2147483648 | both rejected | `[[` not found, 127 | `typeset` not found, 127 | literal | ignored |
| ksh93u+ (2012) | 2147483648 | funsub works, valsub rejected | works | works | expands | ignored |
| ksh93u+m 1.0.10 | 2147483648 * | funsub works, valsub rejected * | works * | works * | expands * | ignored * |
| mksh R59 2025/12/23 | -2147483648 | both work | syntax error | unknown option | alternation only | ignored |
| yash 2.58.1 | 2147483648 * | both rejected * | works * | rejected, status 2 * | literal * | ignored * |
| posh 0.14.1 | 2147483648 * | both rejected * | `[[` not found, 127 * | `typeset` not found, 127 * | literal * | inherited * |
| BusyBox ash 1.37.0 | 2147483648 * | both rejected * | works * | `typeset` not found, 127 * | literal * | ignored * |

The lab asserts that no family other than mksh prints mksh's result for `typeset -A` and `=~` (the diagnostic text is mksh's own), which covers every row in those two columns for the shells the matrix runs.

Further facts, each measured in the vault's shell matrix on 2026-10-25 and 2026-10-26 or stated by a cited source:

- Octal: in mksh `010` is decimal 10, so `m=010; echo $((m + 1))` is 11 (as in zsh and ksh93, unlike bash and dash where it is 9); `set -o posix` makes it octal (mksh manual "POSIX mode"; lab, `posixmode`).
- `echo`: mksh `echo` interprets backslash escapes by default (like `print`), and under `set -o posix` or `set -o sh` it treats only the exact option `-n` and does not interpret backslashes (mksh manual; lab prints `echo=3` then `echo=4` for `a\tb`).
- `sh -c 'cmd1; cmd2'` forks the last command in mksh, dash and posh; bash 5.1 and later, zsh, ksh93, yash and BusyBox ash execute it in place (shell matrix).
- `wait` with no operands: mksh and posh forget only the jobs that bare `wait` itself waited for; bash and yash forget all; dash, BusyBox ash, ksh93 and zsh keep every status (shell matrix).
- `$'...'`: mksh reads more than two hex digits after `\x` as one code point (`$'\x4142'` is three octets `e4 85 82`), discards from `\0` to the next character, and its `\c\` consumes one backslash so `$'\c\\'` is a parse error; inside `"${v:-$'a\nb'}"` mksh expands the `$'...'` where dash, BusyBox, yash, zsh and ksh93 keep it literal (shell matrix).
- Tilde with `HOME` unset: bash and ksh93u+m fall back to the passwd entry; mksh keeps a literal `~`; in `export PATH=~/bin:~root/bin` mksh expands only the first tilde (shell matrix).
- `alias NAME` for an unknown name prints `NAME alias not found` on stdout in mksh and exits 1; mksh starts with builtin aliases that `unalias -a` clears; mksh has no `disown` (shell matrix).
- An inherited blocked signal mask is cleared at startup in dash, ksh93 and mksh, but passed to children in bash, zsh, yash, posh and BusyBox ash (shell matrix).
- `$((x))` with `x="1+2"` evaluates recursively to 3 in mksh as in most shells; dash reports `Illegal number` and yash errors (shell matrix).
- `${#x}` on a multibyte string counts octets in Alpine's mksh R59 2020 until `set -U` (shell matrix); the lab shows the same for the R59 2025/12/23 build when `LC_ALL=C.UTF-8` is exported, while Debian's R59 2025/04/26 switches to UTF-8 mode on that export and counts one character.
- Utilities: the shell does not choose `awk`, `sed`, `grep` or `sort`.
  mksh R59 2025/12/23 has no builtin `cat` or `sleep`, so `cat` and `sleep` are the platform's GNU, BSD, BusyBox or uutils binaries; the builtins that do exist (`print`, `rename`, `realpath`, `mknod`) have the external-deferral rule above, so a GNU or BSD `rename` or `realpath` on `PATH` wins over the builtin unless the script calls `builtin`.

## Worked example

The lab lives at [lab](../labs/06-mksh/).
`mksh-probe.sh` has one mode per behavior; `mksh.bats` runs each mode under the shell under test and asserts exact output for mksh and the matching behavior for every other family.

Simplified excerpt of the probe (comments and the other modes are trimmed; the lab file `mksh-probe.sh` is the authority):

```sh
case $mode in
  arith)
    printf '%s %s\n' "$((2147483647 + 1))" "$((1 << 32))"
    ;;
  unsigned)
    (eval 'printf "%s %s\n" "$(( #-1 ))" "$(( #1 ^> 1 ))"') 2>&1
    ;;
  brace)
    echo {a,b}c {1..3}
    ;;
  arithsub)
    scratch=$1
    shift
    x="a[\$(: >$scratch/ran)]" "$@" -c 'echo $((x))' >/dev/null 2>&1
    if [ -e "$scratch/ran" ]; then echo executed; else echo inert; fi
    ;;
esac
```

Output captured from the lab's probe under the mksh built for this note (R59 2025/12/23):

```text
arith:     -2147483648 1
unsigned:  4294967295 2147483648
brace:     ac bc {1..3}
subst:     F=inner V=v
regex:     E: .../mksh-probe.sh: syntax error: unexpected operator/operand '=~'
           rc=1
assoc:     E: .../mksh-probe.sh: typeset: -A: unknown option
           rc=1
posixmode: oct=11 echo=3 brace=a b
           oct=9 echo=4 brace={a,b}
fscope:    [outer]
utf8:      2 1 2
lastexec:  unquoted=exec quoted=fork list=fork
arithsub:  executed
envint:    [0] [2]
```

The bats run under the same shell printed `1..16` with all 16 tests `ok`; the same file also passed under dash, bash 3.2, bash 5.3, zsh, zsh `--emulate sh`, and ksh93u+ (`LAB_SHELL` set to each in turn, run once each).

## Pitfalls

> [!warning] 32-bit arithmetic wraps silently
> Trigger: `$((ms / 1000))` with an epoch-millisecond value, a byte count over 2 GiB, or a nanosecond timestamp.
> Symptom: no error, wrong number; measured by hand, `ms=1795910970504; echo $((ms / 1000))` prints `614640` (re-run and confirmed in verification) and `$(( $(date +%s) * 1000 ))` printed `615316272` at the second it was run (the value changes with the clock, but is wrong at every second).
> Fix: use `lksh` when POSIX `long` width is needed, do the arithmetic in `awk` or `bc`, or split the value; POSIX.1-2024 XCU 2.6.4 only requires signed `long`, so a script that needs more than 32 bits must not assume mksh.

> [!warning] An undeclared array is a silent arithmetic array
> Trigger: bash-style `declare -A count; count[$w]=...` or `typeset -A` in a script that also runs under mksh.
> Symptom: `typeset -A` fails with `unknown option` but the script continues (it is not a special builtin), then every `count[$w]` evaluates the word `$w` as an arithmetic variable name, which is unset, so every key lands on index 0; measured by hand, counting `apple pear apple` printed `3 3 n=1`.
> Fix: guard with `case ${KSH_VERSION-} in *MIRBSD*|*LEGACY*) ... esac`, or emulate a map with indexed arrays and a linear search, or use `awk` for the counting.

> [!warning] A command in an imported variable runs inside arithmetic
> Trigger: `$((x))`, `let x`, `[ "$x" -eq 1 ]` or `[[ $x -eq 1 ]]` on a variable that holds attacker-controlled text such as `a[$(cmd)]`, including one imported from the environment.
> Symptom: `cmd` executes; the lab shows `executed` for mksh, bash and ksh93u+, and the shell matrix shows the same for posh 0.14.1.
> Fix: validate with `case $x in ''|*[!0-9]*) exit 1 ;; esac` before any arithmetic; the mksh manual says "Never use unchecked user input, e.g. from the environment ... in arithmetic context!" and `typeset -i` coercion of imported strings is guarded but plain `$((x))` is not.

> [!warning] `|&` is a coprocess, not a stderr pipe
> Trigger: bash-style `cmd1 |& cmd2`.
> Symptom: in mksh `cmd1 |&` starts a coprocess and `cmd2` runs with the terminal as input; measured by hand, `echo a |& cat </dev/null` prints nothing and exits 0.
> Fix: write `cmd1 2>&1 | cmd2`; the FAQ ("Are there any extensions to avoid?") makes the same recommendation for `&>file`, which mksh accepts outside `posix` mode.

> [!warning] `for i in {1..3}` iterates once with the literal text
> Trigger: numeric brace ranges.
> Symptom: the lab prints `{1..3}`; a loop body runs once with `i={1..3}` (measured by hand).
> Fix: `i=1; while [ "$i" -le 3 ]; do ...; i=$((i + 1)); done`, or `seq`; the FAQ ("How can I do C-style for loops?") says to use `while`.

> [!warning] `+=` on an integer concatenates
> Trigger: `typeset -i n=5; n+=2`.
> Symptom: `n` becomes `52`, not `7` (measured by hand); bash and ksh93 add.
> Fix: `(( n += 2 ))`, which adds in every shell (mksh FAQ, "+= behaves differently from other shells").

> [!warning] A pipeline into `read` loses the variables
> Trigger: `cmd | while read x; do total=$x; done; echo "$total"`.
> Symptom: empty; every stage is a subshell (measured by hand: `echo "a b" | read x y` leaves both empty).
> Fix: a here-document, a temporary file, or a coprocess (`cmd |&` then `while read -p x`), as the FAQ entry "Something is going wrong with my while...read loop" shows; write `IFS= read -r` for faithful lines.

> [!warning] A `kill` right after starting a job is swallowed
> Trigger: `cmd & kill $!` in a non-interactive mksh script, immediately.
> Symptom: `wait` returns 0 instead of 143 and the job runs on, because the child has `trapsig` installed until `cleartraps()` runs in `exchild` before `execve` (shell matrix; the interleaving is inferred from `inittraps` and `exchild`).
> Fix: wait for the child to `exec` (poll `/proc/PID/comm` or `ps -o comm=`) before signalling it, and background `/bin/sleep`, not the builtin-capable `sleep`, in tests.

> [!warning] Builtins differ by build and version
> Trigger: scripts that rely on `cat` or `sleep 0.2` as builtins, or on `rename` meaning the external tool.
> Symptom: Alpine's R59 2020/10/31 has builtin `cat`, so `cat` there never forks and `/proc/PID/comm` never reads `cat`; builds after R59c have neither builtin, so `sleep 0.2` needs a `sleep` that accepts fractions; `rename a b` calls the external `rename` when one is installed, even when mksh has its own.
> Fix: name `/bin/cat` or `/bin/sleep` when the process matters, use `builtin rename` for the syscall wrapper, and test `whence -v NAME`.

> [!warning] `set -e` and `&&` as a function's last command
> Trigger: `istwo() { for i in "$@"; do test x"$i" = x2 && echo two; done; }` under `set -e`.
> Symptom: the function returns the status of the failed `test`, so `istwo 1` aborts the script (mksh FAQ, "I use set -e and my code unexpectedly errors out").
> Fix: `test x"$i" != x2 || echo two`, or end with an explicit `:` or `return 0`; with `pipefail` the same shape fails in `for ...; done | cat` (FAQ "I use set -eo pipefail ...").

> [!warning] Environment-sensitive UTF-8
> Trigger: `${#x}`, `${x:0:1}` or `printf %5s` on UTF-8 text in a script.
> Symptom: octets are counted until `set -U`; the lab prints `2` for one two-octet character.
> Fix: `case ${KSH_VERSION-} in *MIRBSD*|*LEGACY*) set -U ;; esac` as the FAQ does (needed only before R60, "which will track locales"), and never rely on it under `set -o posix`.

## Security and robustness

- Privileged mode: if real and effective IDs differ, the shell reads only `/etc/suid_profile` (Android: `/system/etc/suid_profile`) and then drops privileges unless `-p` was set explicitly; `set -p` and `set +p` change the IDs and reset the supplementary groups (mksh manual "Invocation", `set`).
  A setuid shell script is still a bad design; mksh's rule only limits what the shell does at startup.
- The environment is untrusted by design: invalid names are not imported, `IFS` is reset, and imported values are refused as integers (above); but plain arithmetic evaluates subscripts including command substitutions, so every number from outside must be validated first (lab `arithsub`).
- Restricted shell (`-r`, or a name starting with `r`): no pathnames as command names, no `cd`, no creating redirections, `ENV`, `PATH`, `SHELL` and `HISTFILE` frozen after the profiles run (mksh manual "Invocation").
  It restricts the shell, not the programs it runs; an `awk` or an editor on `PATH` can still escape, so never treat it as a sandbox.
- `set -C` (`noclobber`) is documented as not safe for temporary files or lock files because of a time-of-check-to-time-of-use window that lets a redirection reach `/dev/null` and other device files; use `mktemp`.
  The manual says to use `mktemp` instead of `$$` for temporary names.
- History: CVE-2008-1845 (NVD, as of 2026-11-28, the only record the NVD keyword search for "mksh" and for "MirBSD Korn" returns): before R33d on MirOS the shell did not flush a tty's I/O when invoked on a new terminal with `-T`, so a local attacker could leave command sequences for another user's shell to read; CVSS vector `AV:L/AC:L/Au:N/C:C/I:C/A:C`.
  The absence of newer CVEs reflects a small codebase and few distributors, not an audit; the arithmetic subscript behavior above is documented and common to bash and ksh93u+, which is why it is a hazard and not a CVE.
- Failure modes to design for: 32-bit wrap (no diagnostic), `typeset -A` failing non-fatally, a syntax error killing the script at a late line, and `kill` races on fresh children.
  Use `set -u` and explicit validation, run `mksh -n script` for a syntax check (the manual describes `-n` as ignored when reading from a tty), and test every script under the shell it will run under.

## The principal's view

The decision is rarely "should we adopt mksh"; it is "which shells must our shell code run under, and who tests them".
mksh matters in three places: Android (the system shell; scripts under `/system/bin/sh` and init-adjacent code), embedded and router images that picked a small Korn shell (OpenWrt and FreeWRT use `/etc/mkshrc`), and Debian and Alpine users who install it as `/bin/ksh`.
For those, write POSIX shell, avoid bash-isms, and keep the Korn subset above.
The trade-off is clear: mksh is a good small shell with excellent POSIX-conformance work and a careful maintainer, but its 32-bit arithmetic, absent associative arrays and `=~`, and coprocess `|&` mean that code ported from bash fails silently rather than loudly, and the three failure modes (wrap, index 0, literal `{1..3}`) are exactly the ones a smoke test will not catch.
Pick `lksh` or `set -o posix` when compliance matters, and use the lab's feature-detection pattern (`KSH_VERSION` containing `MIRBSD` or `LEGACY`) for the few places that need a workaround.
Use a different tool when you need maps, regex, JSON, or 64-bit math: that is `awk`, Python, or a compiled language, not a more elaborate shell; and when the target is "any Linux", ship a script that is checked under dash and bash (see [[Dash-and-Bashisms]] and [[Choosing-a-Shell]]).

## Interview questions

> [!question] L5: What do `mksh -c 'echo $((2147483647 + 1)) $((1 << 32))'` and the same command under dash print?
>
> > [!success]- Answer
> > mksh prints `-2147483648 1`.
> > dash on a 64-bit host prints `2147483648 4294967296`.
> > mksh uses a 32-bit signed type with defined wraparound (`mksh_ari_t` is `signed int`), and takes the shift count modulo 32, so `1 << 32` is `1 << 0`.
> > dash uses the C `intmax_t` or `long` width, which POSIX.1-2024 XCU 2.6.4 requires to be at least signed `long`.
> >
> > Follow-up: Which binary built from the same source gives dash's answers, and what does the manual say about it?

> [!question] L5: Why does a script that counts words with `typeset -A count; count[$w]=...` print the total for every word under mksh?
>
> > [!success]- Answer
> > mksh has no associative arrays, so `typeset -A` fails with `unknown option` but does not stop the script.
> > A subscript is an arithmetic expression, `apple` and `pear` are unset variables that evaluate to 0, and so every key is index 0.
> > Measured by hand, counting `apple pear apple` prints `3 3 n=1`.
> > The fix is an indexed array with a lookup loop, `awk`, or a guard that fails loudly.
> >
> > Follow-up: How would you make the script fail at the first `typeset -A` instead of at the end?

> [!question] L5: Debug this script: `for i in {1..3}; do echo "i=$i"; done` prints one line under mksh.
>
> > [!success]- Answer
> > mksh supports brace alternation such as `{a,b}` but not numeric ranges, so the word is left as the literal `{1..3}` and the loop runs once with `i={1..3}`.
> > Replace it with `i=1; while [ "$i" -le 3 ]; do echo "i=$i"; i=$((i + 1)); done`.
> > The mksh FAQ gives the same advice for C-style loops.
> >
> > Follow-up: What happens to `{a,b}` after `set -o posix`, and why?

> [!question] L6: `IFS=: mksh -c 'x=a:b; set -- $x; echo $#'` prints 1.
> What does POSIX say, and which shell in the vault's matrix prints 2?
>
> > [!success]- Answer
> > POSIX.1-2024 XCU 2.5.3 says the shell shall set `IFS` to space, tab, newline when it is invoked, so an `IFS` in the environment must not reach the script; mksh resets it with `typeset(TinitIFS, ...)` right after importing the environment.
> > posh 0.14.1 inherits `IFS` from the environment and prints 2 (shell matrix).
> > Scripts that depend on the environment's `IFS` are broken under every conforming shell.
> >
> > Follow-up: Where in `main_init` does the reset happen relative to the import, and why does the order matter?

> [!question] L6: `mksh -c '/bin/sh child.sh'` and `mksh -c '/bin/sh "child.sh"'` differ in a way that shows up in `$!`.
> What differs and why?
>
> > [!success]- Answer
> > In the first, `main_init` sees no character from `C_QUOTE` in the string, sets `SF_MAYEXEC`, `shell()` sets `DOTCOMEXEC` on the single `TCOM` tree, and `comexec()` sets `XEXEC`, so mksh `execve`s `/bin/sh` in place and `$!` equals the child's `$$`.
> > In the second the quotes disable the shortcut, so mksh forks and the pids differ; a list such as `:; /bin/sh child.sh` forks too.
> > The lab asserts `unquoted=exec quoted=fork list=fork` for mksh and equal behavior for the others.
> >
> > Follow-up: Why does `trap` clear `DOTCOMEXEC`?

> [!question] L6: Is an environment variable containing `a[$(touch pwned)]` dangerous in mksh arithmetic?
>
> > [!success]- Answer
> > Yes in plain arithmetic: `array_index_calc()` runs `substitute()` on the subscript and then `evaluate()`, so `$((x))` executes the substitution; the lab shows `executed` for mksh, bash, and ksh93u+ and `inert` for dash and zsh, and the shell matrix adds posh 0.14.1 to the executing shells and BusyBox ash, yash and ksh93u+m to the inert ones.
> > `typeset -i` coercion of an imported value is guarded: `vtypeset` replaces a value `getnum()` rejects with `0` ("Do not permit content from the environment to e.g. execute commands").
> > Validate input with a `case` pattern before any arithmetic.
> >
> > Follow-up: Why does that protection not cover `$((x))`?

> [!question] L6: Predict the output.
> ```sh
> typeset -i n=5
> n+=2
> echo "$n"
> echo "$(( n + 2 ))"
> ```
>
> > [!success]- Answer
> > mksh prints `52` and `54`: `+=` is string concatenation, so `n` becomes the string `52` which converts to the integer 52, and `n + 2` is 54.
> > bash and ksh93 print `7` and `9`.
> > Use `(( n += 2 ))` for portable addition.
> >
> > Follow-up: What does the mksh FAQ recommend instead of relying on `+=` semantics?

> [!question] L7: A shell job-runner kills a freshly started background job and sometimes sees status 0 under mksh.
> Explain the mechanism and the fix.
>
> > [!success]- Answer
> > `inittraps()` installs `trapsig` for `SIGTERM`, `SIGINT`, `SIGQUIT` and `SIGHUP` even in a non-interactive shell, so a forked child has a handler until `exchild` calls `cleartraps()` and then `execve`.
> > A `SIGTERM` that arrives in that window only sets flags and is lost when the child execs, so the job continues and `wait` later reports 0 (observed in the shell matrix; the interleaving is inferred from the source).
> > The fix is to poll the child's process name until it is the target program before signalling, or to start the job so it is already `exec`ed, and never to assume a `kill` right after `&` lands.
> >
> > Follow-up: Why does the same race not exist in the status of a job killed after it has exec'd?

> [!question] L7: You maintain scripts that run on Android (mksh), Debian (dash as `/bin/sh`), and macOS (bash 3.2 as `/bin/sh`).
> How do you keep them correct, and what do you refuse to write?
>
> > [!success]- Answer
> > Write POSIX shell, run `shellcheck -s sh`, and test under dash, bash 3.2, mksh, and busybox ash in CI, because each fails differently: mksh wraps at 32 bits, indexes arrays at 0, and does not brace-expand ranges; dash has no `[[` or arrays; bash 3.2 lacks associative arrays and `${ cmd;}`.
> > Refuse `[[ =~ ]]`, `declare -A`, `{1..N}`, `|&`, `&>`, `local -n`, `mapfile`, and arithmetic above 31 bits in shell; move such logic to `awk`, Python, or a compiled helper.
> > Feature-detect with `${KSH_VERSION-}` for the few mksh-specific workarounds, and treat the lab's per-family assertions as the compatibility contract.
> >
> > Follow-up: Which of the matrix shells would silently pass a test that only checks `$((2147483647 + 1))` against 2147483648?

> [!question] L7: Why does mksh free the parse tree after every top-level command, and what does that imply for a script with a syntax error on its last line?
>
> > [!success]- Answer
> > `shell()` calls `compile()` for one command list, `execute()` runs it, and `reclaim()` frees the `ATEMP` arena and temporary files, so memory is bounded by the largest command and the shell never holds the whole program in memory.
> > The cost is that a syntax error is reported only when its line is reached: the earlier lines have already run and their side effects stand, then the shell exits (POSIX.1-2024 XCU 2.8.1 for a non-interactive shell).
> > Use `mksh -n script` in CI to catch it before running.
> >
> > Follow-up: What does `-n` do when the input comes from a tty?

## Related

Prerequisites: [[ksh93-Features]]

Next: [[BusyBox-ash]]

See also: [[Shell-Landscape-What-Runs-Where]], [[Strict-POSIX-Shells-posh-and-yash]], [[Dash-and-Bashisms]], [[Zsh-versus-POSIX]], [[Choosing-a-Shell]], [[BASH_ENV-and-ENV]], [[Aliases]], [[Associative-Arrays]], [[Arithmetic-Expansion]], [[Background-Jobs-and-wait]]

## Further reading

- mksh manual page `mksh.1` (in the source tree, GitHub MirBSD/mksh): the authoritative description of every builtin, option, and the POSIX and SH mode differences; read "Arithmetic expressions", "Startup files", "POSIX mode", and "CAVEATS".
- mksh FAQ `mksh.faq` (same tree, rendered at mirbsd.org/mksh-faq.htm): lineage from pdksh, packaging `lksh` as `/bin/sh`, the removed `cat` and `sleep` builtins, function-local scopes, `set -e` traps.
- `Build.sh` (same tree): the full list of build-time switches that change shell behavior.
- `sh.h`, `main.c` (`main_init`, `shell`), `exec.c` (`execute`, `comexec`), `jobs.c` (`exchild`), `histrap.c` (`inittraps`, `trapsig`), `eval.c` (`comsub`, `funsub`, `valsub`), `var.c` (`vtypeset`, `array_index_calc`): the implementation behind each claim above.
- POSIX.1-2024 Shell Command Language, XCU chapter 2 (`pubs.opengroup.org/onlinepubs/9799919799/utilities/V3_chap02.html`): 2.4 reserved words, 2.5.3 shell variables including `IFS`, 2.6.4 arithmetic expansion, 2.8.1 consequences of shell errors, 2.12 signals and error handling.
- NVD record CVE-2008-1845: the only CVE a keyword search returns for mksh.
