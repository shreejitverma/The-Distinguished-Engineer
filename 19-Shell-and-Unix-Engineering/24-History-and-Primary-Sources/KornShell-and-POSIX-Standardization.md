---
type: paper
track: [sde, distinguished]
level:
status: solid
last_reviewed:
sources:
  - "https://pubs.opengroup.org/onlinepubs/9799919799/utilities/V3_chap02.html"
  - "https://pubs.opengroup.org/onlinepubs/9799919799/utilities/sh.html"
  - "https://pubs.opengroup.org/onlinepubs/9799919799/xrat/V4_xcu_chap01.html"
  - "https://pubs.opengroup.org/onlinepubs/9799919799/xrat/V4_xbd_chap01.html"
  - "https://pubs.opengroup.org/onlinepubs/9799919799/frontmatter/preface.html"
  - "https://pubs.opengroup.org/onlinepubs/9799919799/copyr.html"
  - "https://www.austingroupbugs.net/view.php?id=249"
  - "https://www.austingroupbugs.net/view.php?id=449"
  - "https://www.austingroupbugs.net/view.php?id=789"
  - "http://www.kornshell.com/doc/faq.html"
  - "http://www.kornshell.com/doc/ksh93.html"
  - "http://www.kornshell.com/doc/lj/index.html"
  - "https://www.usenix.org/conference/usenix-1994-very-high-level-languages-symposium/ksh-extensible-high-level-language"
  - "https://raw.githubusercontent.com/ksh93/ksh/dev/README.md"
  - "https://raw.githubusercontent.com/ksh93/ksh/dev/NEWS"
  - "https://raw.githubusercontent.com/ksh93/ksh/dev/src/cmd/ksh93/COMPATIBILITY"
  - "https://raw.githubusercontent.com/ksh93/ksh/dev/src/cmd/ksh93/sh.1"
  - "https://raw.githubusercontent.com/ksh93/ksh/dev/src/cmd/ksh93/sh/init.c"
  - "https://raw.githubusercontent.com/ksh93/ksh/dev/src/cmd/ksh93/sh/args.c"
  - "https://mirrors.kernel.org/gnu/bash/bash-5.3.tar.gz"
  - "https://raw.githubusercontent.com/MirBSD/mksh/master/mksh.1"
  - "https://git.kernel.org/pub/scm/utils/dash/dash.git/plain/src/dash.1"
  - "https://raw.githubusercontent.com/brgl/busybox/master/shell/ash.c"
  - "https://raw.githubusercontent.com/magicant/yash/trunk/NEWS"
  - "https://services.nvd.nist.gov/rest/json/cves/2.0?cveId=CVE-2014-6271"
  - "https://services.nvd.nist.gov/rest/json/cves/2.0?cveId=CVE-2014-7169"
  - "https://services.nvd.nist.gov/rest/json/cves/2.0?cveId=CVE-2019-14868"
  - "https://www.debian.org/doc/debian-policy/ch-files.html"
  - "https://wiki.debian.org/DashAsBinSh"
---

# KornShell and POSIX Standardization

> [!summary] Claim
> The POSIX shell is the System V shell with a chosen subset of ksh88 grafted on, so "POSIX sh" and "the KornShell" overlap heavily yet disagree in function scope, error handling, and arithmetic, and each real shell reaches POSIX only through an explicit mode that you must select and test.

Part of [History and Primary Sources](README.md) in [Shell and Unix Engineering](../README.md).

## TL;DR

- Mechanism: IEEE 1003.2 (1992) started from the System V shell, added the ksh88 constructs its authors judged portable (command substitution, arithmetic expansion, string trimming, `>|`, field splitting rules), and reserved or refused the rest; ksh93 then changed itself toward the standard, and the Austin Group (1998 on) kept pulling ksh-era practice in, ending with `pipefail`, `$'...'`, and `;&` in POSIX.1-2024.
- Rule: write `#!/bin/sh` scripts in the POSIX language (plus the five extras Debian Policy 10.4 adds), and when a script must run under a ksh-lineage shell, select its POSIX mode explicitly instead of trusting the default.
- Trap: the two languages share syntax but not semantics: a `typeset` in a `name()` function is global in ksh93 and local in bash, `x=010; echo $((x += 1))` prints 9 in POSIX and 11 in ksh93 and zsh, and a failed `.` ends a dash script but not a default bash one.
- Portability fact: compliance is a mode, not a property: bash enters it by `set -o posix` or by being named `sh`, ksh93u+m by `set -o posix` or the name `sh`, zsh by `emulate sh`, mksh by `set -o posix` (and by its name only when built for it), and ksh93u+ 2012 has no such mode at all.
- When not to use it: for arrays, associative arrays, floating point, or compound data use a shell you name in the shebang (ksh93, bash, zsh) or a real language, and do not lean on a ksh extension just because it works where you tested.

## Mental model

```mermaid
flowchart LR
  bourne["Bourne sh<br/>V7 and System V"]
  csh["csh<br/>history, job control"]
  ksh83["ksh 1983<br/>Korn, Bell Labs"]
  ksh88["ksh88<br/>System V Release 4"]
  ksh93["ksh93 1993<br/>rewrite, converges on POSIX.2"]
  posix2["POSIX.2 1992<br/>starting point: System V sh"]
  austin["Austin Group 1998<br/>merged 1003.1 and 1003.2"]
  issue8["POSIX.1-2024<br/>pipefail, dollar-single-quotes, case fall-through"]
  free["free reimplementations<br/>pdksh, mksh, bash, zsh, dash"]
  bourne --> ksh83
  csh -.-> ksh83
  ksh83 --> ksh88
  bourne --> posix2
  ksh88 -->|"command substitution, arithmetic,<br/>trim operators, noclobber override"| posix2
  ksh88 --> ksh93
  posix2 -->|"changes to conform"| ksh93
  posix2 --> austin
  austin --> issue8
  ksh93 -.->|"existing practice: defects 249, 449, 789"| issue8
  ksh88 -.-> free
  posix2 -.-> free
```

The solid arrows are the descent of code and text: the Bourne shell is both the parent of ksh and the base document of POSIX.2, ksh88 feeds a chosen set of constructs into POSIX.2, and POSIX.2 feeds back into ksh93, whose author says many of its changes were made to conform.
The Austin Group arrow shows the standard being maintained after 1998 by one joint body, which accepted three ksh-era features as defects against the 2008 text and published them in 2024.
The dotted arrows are influence without a shared code base: csh contributed interactive features to ksh, ksh93 practice informed the defect reports, and ksh88 plus the standard together defined the target that pdksh, mksh, bash, zsh, and dash each implement to a different degree.
The point of the picture is that there is no single "POSIX shell" binary on any arrow, so conformance is always a property of one implementation in one mode.

## How it works

### Provenance: three documents and one license

David Korn wrote ksh at Bell Labs; the maintainers' FAQ dates the first version to 1983, the multibyte-capable version to 1986, the 1988 version as the one "adopted by System V Release 4 UNIX" and "a source document for the IEEE POSIX and ISO shell standards", and the 1993 version as a rewrite aimed at scripting (kornshell.com FAQ, Q3, as of the page read 2026-11).
The 1988 language is defined by Bolsky and Korn, "The KornShell Command and Programming Language", and the 1993 language by "The New KornShell Command and Programming Language" (FAQ Q4).
Korn's 1994 USENIX abstract states that ksh-93 "is the first major revision of ksh in five years" and that "many of the changes for ksh-93 were made in order to conform to the IEEE POSIX and ISO shell standards"; it also records applications of "up to 25,000 lines" in production ksh.
The standard's own account is narrower than the folk version "POSIX sh is ksh88": the rationale says "The System V shell was selected as the starting point" and gives the exclusion of the BSD C shell as a decision made for three reasons (most portable scripts assume the V7 Bourne shell, tutorials assume the System V shell, and `#!` was left for implementations) (POSIX.1-2024 XRAT C.2.1).
So the correct statement is: base document System V `sh`, plus selected ksh88 behavior, plus later corrections.

The license history explains why the free shells exist.
The FAQ states that earlier versions were owned by both AT&T and Novell (Q9), that most vendors shipped ksh88 because ksh93 needed a separate license (Q14), and that ksh93 source became available starting in March 2000 (Q10).
The 1996 Linux Journal article by Korn, Northrup, and Korn says the shell "became very popular, but its distribution was restricted".
It adds that, as a result, "several freely available imitations such as pdksh and bash were created".
pdksh began as a public-domain clone whose first release was by Eric Gisin, and mksh is its maintained descendant (mksh.1, AUTHORS).
After the ksh2020 effort in AT&T's `ast` repository (2017 to 2020, a refactoring of the unstable 93v- beta, abandoned with "many critical bugs") the community fork ksh 93u+m restarted from the last stable release, ksh93u+ 2012-08-01, and shipped 1.0.0-beta.1 on 2021-05-10 (ksh93/ksh README, "Why?"; NEWS 2021-05-10).

### What POSIX took from ksh88, with the reason on record

Each row below is a construct whose standard text or rationale names the KornShell.

| Construct | What the rationale says | Standard text |
| --- | --- | --- |
| `$(...)` | `$()` "existed previously only in the KornShell"; the KornShell form `$(<file)` was omitted because `$(cat file)` substitutes, and a command substitution holding only redirections is left unspecified (C.2.6.3, C.2.6.4) | XCU 2.6.3 |
| `$((...))` | ksh88 already had `$(())`; the previous text had a command `((expression))`, which ISO/IEC 9945-2:1993 turned into the expansion `$((expression))`, a "simple subset" of the ksh arithmetic language (C.2.6.4) | XCU 2.6.4 |
| `${#x}`, trim operators | included "because of the demonstrated need... based on their usage in other shells, such as C shell and KornShell" (C.2.6.2) | XCU 2.6.2 |
| `>\|` with `set -C` | "adopted from the KornShell" as a safety feature against overwriting files (C.2.7) | XCU 2.7 |
| Non-whitespace `IFS` characters as separators | "based on the way the KornShell splits words"; unset or default `IFS` gives the System V behavior, other characters the KornShell behavior, which "was taken from the way the original awk handled field splitting" (C.2.6.5) | XCU 2.6.5 |
| Leading `(` in a `case` pattern | added "to allow numerous historical KornShell scripts to conform" (C.2.9.4) | XCU 2.9.4.3 |
| `;&` case terminator | "a feature first added in KornShell"; required only from Issue 8, on Austin Group defect 449 (C.2.9.4) | XCU 2.9.4.3 |
| `set -o vi` | standardized; the KornShell-derived `emacs` mode was omitted because the emacs author asked for it to be dropped or heavily qualified and the GNU and KornShell versions had diverged (sh RATIONALE) | XCU sh, set |
| `time` and `function`, `select`, `[[`, `]]`, `namespace` as reserved words | the list "is from the KornShell", so conforming scripts must not use them where a reserved word is recognized; results are unspecified (C.2.4) | XCU 2.4 |

The table is the evidence for the claim in the summary: POSIX grafted selected constructs onto a System V base, and in several rows (`$(())`, field splitting) it deliberately accepted two historical behaviors at once rather than choosing.

### What POSIX refused, reserved, or left unspecified

The standard also records what it did not take, and each refusal is a place where a ksh script stops being portable.

- The token pairs `((` and `|&` are KornShell control operators (arithmetic command and coprocess); POSIX leaves their use unspecified and tells scripts to write `( (` with a space for nested subshells (C.2.3).
- `!(` introduces a negated pattern in the Korn shell, so portable scripts must write `! (` with a blank (XCU 2.9.2, C.2.9.2).
- `~+` and `~-` are why the result of tilde expansion with an unknown login name is undefined (C.2.6.1).
- The variables `_`, `ERRNO`, `FCEDIT`, and `PS3` (used by `select`) were left out of the standard's variable list, each for a stated reason (C.2.5.3).
- Command names whose results are unspecified form a table of 55 entries in XCU 2.9.1.4 (as of Issue 8), among them `typeset`, `print`, `whence`, `let`, `local`, `source`, `autoload`, `hist`, `integer`, `float`, `compound`, `enum`, and `nameref`; Austin Group defect 465 added `compound`, `enum`, `float`, `integer`, and `nameref`, the ksh93 type names (C.2.9.1).
- Function-local variables were considered in "another early proposal (controlled by the special built-in `local`)" and removed; "Implementations should reserve the identifier `local` (as well as `typeset`, as used in the KornShell)" (C.2.9.5).
- Exported functions (`export -f`, with `name()=value` pairs in the environment) were "strongly opposed and was omitted" because of "numerous security problems associated with functions appearing in the environment of a user and overriding standard utilities" (C.2.9.5).
- Pathname expansion of a redirection target, which the Korn shell performed when the result was a single field, was kept as an interactive convenience and prohibited for scripts (C.2.7).

### Where ksh and POSIX still disagree in meaning

These are semantic differences, not missing features, so they cause silent wrong answers rather than syntax errors.

**Function scope.**
POSIX functions run in the caller's execution environment.
The rationale says "All historical shells that implemented functions, other than the KornShell, have implemented functions that operate in the current execution environment", and for that reason "traps and options have a global scope within a shell script" (C.2.9.5).
It adds that "earlier versions of the KornShell had two methods of defining functions" and that "the current edition of the KornShell aligns the latter syntax [`fname()`] with POSIX and keeps the former [`function fname`] as is" (C.2.9.5).
ksh93 therefore has two semantics behind two spellings: a `function name` body gets its own `typeset` scope and its own option state, a `name()` body shares both (ksh93 sh.1, "Functions"; Korn et al., Linux Journal 1996, "Functions").
The lab measures it: under ksh93u+ 2012-08-01 a `typeset x=6` inside `name()` changes the caller's `x` to 6, the same statement in `function name` leaves it at 5, and `set -f` is restored after the keyword form but leaks after the POSIX form; bash 5.3, bash 3.2, and zsh keep `typeset` local in both forms and leak options in both (lab test 9).
mksh differs again: its manual says ksh93 "uses static scoping (one global scope, one local scope per function) and allows local variables only on Korn style functions", whereas mksh "uses dynamic scoping" (mksh.1, Functions).
Its options follow the ksh93 split, not bash's: in a `function name` body "Shell options (`set -o`) except `-p` (`-o privileged`) have local scope", and the shell matrix measured `set -f` restored after the keyword form and leaked after `name()` in mksh R59 on Debian 13 and Alpine 3.22 (mksh.1, Functions; lab test 9).
ksh93u+m 1.0.10 on Debian 13 gives the same four answers as ksh93u+ 2012 (measured in the shell matrix, as of 2026-11).

**Errors in special built-ins.**
In a non-interactive POSIX shell a special built-in error, a redirection error on a special built-in, an expansion error, and a variable assignment error "shall exit" (XCU 2.8.1); "command not found" only "may exit", because "there is a historical difference in sh and ksh non-interactive error behavior" where "some implementations of sh exit immediately, but ksh continues" (C.2.8.2).
The fifteen special built-ins are `break`, `:`, `continue`, `.`, `eval`, `exec`, `exit`, `export`, `readonly`, `return`, `set`, `shift`, `times`, `trap`, and `unset` (XCU 2.15).
A shell that defaults to ksh-like leniency has to be switched: default bash keeps running after `. /missing`, `bash --posix` or `set -o posix` makes it exit, and the exit is implemented in two steps: `execute_simple_command` sets `special_builtin_failed` when a special built-in fails, and `execute_command_internal` then calls `jump_to_top_level (ERREXIT)` when `posixly_correct` is set in a non-interactive shell (bash-5.3 execute_cmd.c, `execute_simple_command`, `execute_command_internal`).
Wrapping the call in `command` removes the abort in modern shells: the table note says "If it is executed via the command utility, the shell shall not exit" (XCU 2.8.1, note 1), though bash 3.2 in POSIX mode (macOS `/bin/sh`) and posh 0.14.1 still exit on `command . /missing` (lab test 14).

**Assignments before special built-ins.**
"Variable assignments preceding the invocation of a special built-in utility affect the current execution environment" (XCU 2.15).
So `v=A :` leaves `v` set in dash, ksh93, mksh, and zsh in sh mode, but not in default bash or native zsh; bash implements the persistence as `merge_temporary_env` guarded by `posixly_correct && builtin_is_special` (bash-5.3 execute_cmd.c, `execute_simple_command`); mksh states the same rule as "parameter assignments that are specified before the command are kept after the command completes", extended to `source` and `typeset` (mksh.1, built-in commands; lab test 10).

**Leading zeros in arithmetic.**
The rationale pins the answer: for `x=010; echo $((x += 1))` "the output must be 9" (C.2.6.4), because the standard recognizes only C decimal, octal, and hexadecimal constants (XCU 2.6.4).
The default result is 11 in ksh93 and native zsh and 9 in bash, dash, and zsh in sh mode (lab test 12).
ksh93u+ 2012 is inconsistent inside one shell: on the lab host `m=010; echo $((m + 1))` printed 11 while `echo $((010 + 1))` printed 9, and ksh93u+m made leading zeros decimal "in any context" by default and restores octal under `set -o posix` (ksh93 COMPATIBILITY, item 28).
mksh's manual says a sole leading zero "does not cause interpretation as octal (except in POSIX mode, as required by the standard), as that's unsafe" (mksh.1, Arithmetic).

**Field splitting end conditions.**
The standard's algorithm ends with "the candidate shall become an output field if and only if it is not empty" (XCU 2.6.5), so `IFS=:` applied to `a::b:` yields three fields: `a`, empty, `b`.
bash, dash, and ksh93 produce three; zsh in `--emulate sh` mode produced a fourth, trailing empty field in the lab (zsh 5.9.2), and native zsh does not split unquoted parameters at all (lab test 2).

**Job control and the `time` word.**
When a compound foreground job is suspended "ksh93 retains all of the commands in the suspended job and executes them when `fg` is used" while other shells retain only the running command (C.2.11).
`time` is a reserved word in ksh, so `time utility 2> time.out` sends only the utility's stderr to the file while the timing goes to the shell's stderr.
Earlier versions of the standard required the timing to be written to the file, which is why Austin defect 267 added `time` to the list of words that may be reserved (C.2.4).

**Built-ins that shadow utilities.**
POSIX requires non-intrinsic built-ins to be found by a `PATH` search, so a user's `printf` earlier in `PATH` must win; ksh93's path-bound built-ins meet this, but the rationale notes that "some implementations that use ksh93 as their standard sh utility do not make use of this feature and install built-ins for standard utilities that are not associated with a PATH search" (POSIX.1-2024 XBD rationale A.8.3).

### Compliance is a mode: how each lineage selects it

The standard defines a language and utilities, and has no reference implementation, so each shell implements "POSIX" as a switch.

- bash: `set_shell_name` compares the invocation basename to the exact string `sh` and increments `act_like_sh`; `main` then binds `POSIXLY_CORRECT` and calls `sv_strict_posix`, which sets `posixly_correct` and calls `posix_initialize`, which turns on `interactive_comments`, alias expansion, `inherit_errexit`, `source_uses_path`, and `print_shift_error` and turns off `source_searches_cwd`; `set -o posix` reaches the same state through `set_posix_mode` (bash-5.3 shell.c, `set_shell_name`, `main`; variables.c, `sv_strict_posix`; general.c, `posix_initialize`; builtins/set.def, `set_posix_mode`).
  The manual lists 76 behavior changes under POSIX mode (bash-5.3 doc/bashref.texi, "Bash POSIX Mode"), among them the two above and "Non-interactive shells exit if filename in `.` filename is not found".
- ksh93u+m: `sh_type` sets `SH_TYPE_POSIX` when the basename of `argv[0]` is `sh` with no `k` prefix, and `sh_init` then calls `sh_onoption(SH_POSIX)` and `sh_onoption(SH_LETOCTAL)`; `sh_argopts` couples the same option to brace expansion and octal when the user toggles it (ksh93u+m dev sh/init.c, `sh_type`, `sh_init`; sh/args.c, `sh_argopts`).
  The project policy is explicit: "Changes required for compliance with the POSIX shell language standard are implemented for the `posix` mode only to avoid breaking legacy scripts" (README, Policy 3).
  The option was new in 93u+m ("A new `-o posix` shell option has been added... enabled by default if ksh is invoked as sh", COMPATIBILITY, 93u+m vs 93u+); the lab confirms that ksh93u+ 2012 rejects `set -o posix` (lab test 12) and that a symlink named `sh` flips it on in bash and ksh93u+m but not in 93u+ (lab test 13).
- mksh: `-o posix` ("behave closer to the standards"), `-o sh` ("kludge /bin/sh compatibility mode"), and an automatic switch by basename that exists only "if this autodetection feature is compiled in", which is "often used for the lksh binary" (mksh.1).
- zsh: it "tries to emulate sh or ksh when it is invoked as sh or ksh", looking at the first letter of the invoked name, and the manual adds that "zsh does not guarantee complete emulation of other shells, nor POSIX compliance" (zsh(1), COMPATIBILITY, zsh 5.9); the lab shows the residue: `--emulate sh` still gives the fourth field above and a different result for a null byte in `$'...'` than native zsh (lab tests 2 and 7).
- dash and BusyBox ash descend from the Almquist shell and have no mode: dash's manual says it "has many features which make it appear similar in some respects to the Korn shell, but it is not a Korn shell clone", with "only features designated by POSIX, plus a few Berkeley extensions" (dash.1); BusyBox gates its Korn and bash extras (`function`, `$'...'`, `pipefail`, substring and replace expansions, `[[`) behind one build option, `ASH_BASH_COMPAT`, default yes (busybox shell/ash.c).
- yash and posh are strict by design; yash 2.58 (2025-02-02) and 2.59 (2025-05-13) each list "Improved POSIX.1-2024 support", and 2.58 added `;&` and dollar-single-quotes (yash NEWS); see [[Strict-POSIX-Shells-posh-and-yash]].

### How ksh-era features reached the standard: the defect pipeline

After 1998 one body maintains the text: "The Austin Group arose out of discussions... starting in early 1998, leading to an initial meeting and formation of the group in September 1998" and develops "the POSIX 1003.1 (and former 1003.2) standards, ISO/IEC 9945, and the core of the Single UNIX Specification" (POSIX.1-2024 preface).
A change enters through a numbered defect against the current text, needs implementers to agree on one behavior, and ships in the next edition.
Three ksh-lineage features went through that pipeline.

| Defect | Feature | Submitted | Outcome | Interval to publication |
| --- | --- | --- | --- | --- |
| 249 | `$'...'` | 2010-04-30 | accepted as marked; XCU 2.2.4 | about 14.1 years |
| 449 | `;&` terminator | 2011-05-19 | accepted as marked; XCU 2.9.4.3 | about 13.1 years |
| 789 | `set -o pipefail` | 2013-11-08 | accepted as marked; XCU 2.9.2 and set | about 10.6 years |

The intervals are computed from the submission dates to the publication date, 14 June 2024 (POSIX.1-2024 copyright page).
The reports show why each took so long to settle.
Defect 249 quotes the ksh documentation's rationale for `$'...'` and then needed the standard to settle details where shells disagreed: how many hexadecimal digits `\x` consumes ("ksh93 implementation also consumes an arbitrary number of hexadecimal digits; bash consumes at most two", so the standard leaves more than two unspecified), what `\c` means, whether a null byte ends the word, and whether `\u` is required (C.2.2.4).
The null-byte rule has a worked example: `printf a$'b\0c\''d` "is required by this standard to produce `abd` while historic versions of ksh93 produced `ab`" (C.2.2.4).
Defect 789's reporter states that "the pipefail option was originally implemented in ksh93 back in 1998; has since been implemented in bash 3.0, busybox sh 1.16.0, and mksh R46" and notes its absence from dash and the BSD `sh`; a bug note by a committee member asks whether a filter that exits 0 after `SIGPIPE` is acceptable once pipelines can fail on any stage (Austin Group defect 789, bug note 0001976).
Defect 449's text says it standardizes "the ksh extension of the case statement fall-through delimiter `;&`".
Defects 249 and 789 both argue from existing multi-shell support: 249 says `$'...'` is "supported by ksh, zsh, bash, and the busybox \"sh\" command at *least*", and 789 lists ksh93, bash, busybox sh, and mksh.
Defect 449's text cites no other shell, so the pattern is not a rule of the process.
What the three intervals show is that a ksh feature took 10 to 14 years from request to publication.
The per-shell Issue 8 status is tracked in [[POSIX-2024-Changes]].

### The system-call level

Three places where ksh and POSIX meet the kernel interface are observable.

1. Pipelines.
   The standard says the shell connects commands "as if by creating a pipe and passing the write end of the pipe as the standard output" (XCU 2.9.2).
   ksh93u+m 1.0.10 builds pipeline stages from sockets (`socketpair(2)`), so `readlink /proc/self/fd/1` shows `socket:[...]` and a writer whose reader has gone can see `ECONNRESET` instead of `EPIPE` (measured in the shell matrix, as of 2026-11).
   The dev branch removed this on 2026-10-30: pipes are "now always created using the standard UNIX pipe(2) call, even with the posix option off... This fixes problems caused by programs detecting a socket instead of a pipe, such as not being able to open /dev/stdin on Linux, and spurious EPIPE and ECONNRESET errors" (ksh93u+m NEWS, 2026-10-30).
2. Exit status of a signaled child.
   POSIX says the status is "greater than 128" and may be "greater than 255" (XCU 2.8.2), and recommends values above 256 so a signal death cannot be confused with a normal exit (C.2.8.2); ksh93 uses 256 + N and yash 384 + N, where most shells use 128 + N (measured in the shell matrix).
3. Executing a file the kernel will not run.
   When `execl` fails with `ENOEXEC` the shell "shall execute a command equivalent to having a shell invoked with the command name as its first operand" (XCU 2.9.1.6), which is how `#!`-less scripts run, and why ksh93u+m documents that the `posix` state is inherited "when executing scripts without a `#!` path with this option active in the invoking shell" (sh.1, option `posix`).

## Numbers and limits

| Quantity | Value | Source and date |
| --- | --- | --- |
| First ksh version, first multibyte version, SVR4 and POSIX source version, ksh93 rewrite | 1983, 1986, 1988, 1993 | kornshell.com FAQ Q3 (page read 2026-11) |
| ksh93 source first released | March 2000 | FAQ Q10 |
| IEEE 1003.2 first edition | 1992 | bash-5.3 doc/bashref.texi, "Bash POSIX Mode"; POSIX.1-2024 preface ("the 1992 IEEE shell and utilities standard") |
| ISO/IEC 9945-2 | 1993 | ksh93 sh.1, SEE ALSO ("IEEE Std 1003.2-1992, ISO/IEC 9945-2, IEEE, 1993") |
| Austin Group formed | September 1998 | POSIX.1-2024 preface |
| POSIX.1-2024 published | 14 June 2024 | POSIX.1-2024 copyright page |
| Largest ksh application cited by Korn | 25,000 lines | Korn 1994, USENIX VHLL abstract |
| Standard reserved words; optional ones | 16; 6 (`[[`, `]]`, `function`, `namespace`, `select`, `time`) | POSIX.1-2024 XCU 2.4 |
| Special built-in utilities | 15 | POSIX.1-2024 XCU 2.15 |
| Command names with unspecified results | 55 | POSIX.1-2024 XCU 2.9.1.4 |
| `set -o` option names the standard defines | 14, and `emacs` is not one of them | POSIX.1-2024 XCU set |
| Behavior changes in bash POSIX mode | 76 | bash-5.3 doc/bashref.texi, "Bash POSIX Mode" (items counted 2026-11) |
| File descriptor numbers every shell must accept in redirections | at least 0 to 9; the largest is implementation-defined | POSIX.1-2024 XCU 2.7 |
| Latest ksh93u+ stable release | 2012-08-01 | ksh93u+m README |
| ksh93u+m first release in the 1.0 series | 1.0.0-beta.1, 2021-05-10 | ksh93u+m NEWS |
| `x=010; echo $((x += 1))` | 9 in bash 3.2.57, bash 5.3.20, dash 0.5.13.5, zsh in sh mode; 11 in ksh93u+ 2012-08-01 and native zsh | lab test 12, macOS 27.3 arm64, as of 2026-11 |
| `IFS=:` on `a::b:` | 3 fields in bash, dash, ksh93u+; 4 in zsh 5.9.2 `--emulate sh` | lab test 2, same host |
| `typeset x=6` in `name()`, then `echo $x` after `x=5` | 6 in ksh93u+ 2012-08-01; 5 in bash and zsh | lab test 9, same host |
| `a$'b\0c'd` | `abd` in bash, ksh93u+, zsh in sh mode; `ab@cd` in native zsh (the null byte kept, shown as `@`) | lab test 7, same host |
| Lab suite | 14 tests, all passing under bash 5.3.20 | lab run, same host |

The dates for the standard and for ksh come from the maintainers and the standard; the four measured rows come from the lab and are bounded to the host, shells, and date shown.

## Portability

The first table records how each shell reaches POSIX behavior and how it handles the two error rules; the second records the language features.
Basis letters: M = asserted by the lab and measured on the macOS host while writing (bash 3.2.57, bash 5.3.20, dash 0.5.13.5, ksh93u+ 2012-08-01, zsh 5.9 and 5.9.2); S = a cited source states it; D = measured in the shell matrix images (Debian 13: ksh93u+m 1.0.10, mksh R59 2025/04/26, posh 0.14.1, dash 0.5.12, BusyBox 1.37.0; Alpine 3.22: yash 2.58.1, mksh R59 2020/10/31, BusyBox 1.37.0) by direct runs, as of 2026-11.

| Shell | Reaching POSIX mode | A failed `.` ends the script (XCU 2.8.1, 2.15) | `v=A :` leaves `v` set (XCU 2.15) | `x=010; $((x += 1))` |
| --- | --- | --- | --- | --- |
| POSIX sh | the `sh` utility, no mode | yes | yes | 9 (XRAT C.2.6.4) |
| macOS bash 3.2 | `set -o posix`, or `/bin/sh` | default no, posix mode yes (M) | default no, posix mode yes (M) | 9 (M) |
| current bash 5.3 | `set -o posix`, `--posix`, or the name `sh` (S: shell.c) | default no, posix mode yes (M) | default no, posix mode yes (M) | 9 (M) |
| zsh native | `emulate sh` | no (M) | no (M) | 11 (M) |
| zsh `--emulate sh` | already in emulation | yes (M) | yes (M) | 9 (M) |
| dash | none needed | yes (M, D) | yes (M, D) | 9 (M, D) |
| ksh93u+ 2012 | none: `set -o posix` is a bad option (M) | yes (M) | yes (M) | 11 (M) |
| ksh93u+m 1.0.10 | `set -o posix`, or the name `sh` (S: init.c) | yes (D) | yes (D) | 11 default, 9 in posix mode (S: COMPATIBILITY; D) |
| mksh | `set -o posix`; basename switch only if compiled in (S: mksh.1) | yes (D) | yes (S: mksh.1; D) | 11 default, 9 in posix mode (S: mksh.1; D) |
| yash | POSIXly-correct mode (S: NEWS) | yes (D) | yes (D) | 9 (D) |
| posh | none: policy shell (S: Debian Policy 10.4) | yes (D) | yes (D) | 9 (D) |
| BusyBox ash | none; ash lineage | yes (D) | yes (D) | 9, and `set -o posix` is not an option (D) |

| Shell | `function f {}` and `typeset` | `;&` | `$'...'` | `set -o pipefail` |
| --- | --- | --- | --- | --- |
| POSIX sh (Issue 8) | `function`, `typeset` unspecified, names reserved | yes | yes | yes |
| macOS bash 3.2 | both; `typeset` local in both forms (M) | no (M) | yes (M) | yes (M) |
| current bash 5.3 | same as 3.2 (M) | yes (M) | yes (M) | yes (M) |
| zsh native and `--emulate sh` | both; `typeset` local in both forms (M) | yes (M) | yes (M) | yes (M) |
| dash | neither (M, D) | no (M, D) | 0.5.13.5 yes, macOS `/bin/dash` and 0.5.12 no (M, D, S: [[POSIX-2024-Changes]]) | 0.5.13.5 and Debian's 0.5.12 yes, macOS `/bin/dash` and Alpine's dash no (M, D) |
| ksh93u+ 2012 | both; `typeset` global in `name()`, local in `function`; options restored only in `function` (M) | yes (M) | yes (M) | yes (M) |
| ksh93u+m 1.0.10 | both; same scoping as 2012 (D) | yes (D) | yes (D) | yes (D) |
| mksh | both; `typeset` local in both forms, dynamic scoping; options restored only in `function` (S: mksh.1; D) | yes (S: mksh.1; D) | yes (D) | yes (S: mksh.1; D) |
| yash | both; `typeset` local in both forms, options leak in both (D, 2.58.1) | yes since 2.58 (S: NEWS; D) | yes since 2.58 (S: NEWS; D) | yes (D) |
| posh | neither: no `typeset`, and `function` is a syntax error (D) | no (D) | no (D, 0.14.1) | no (D) |
| BusyBox ash | `function` yes, `typeset` no (S: ash.c, `ASH_BASH_COMPAT`; D) | no (S: ash.c has no `;&`; D, 1.37.0) | yes (S: ash.c; D; null byte keeps the next character) | yes (S: ash.c, `getstatus`; D) |

No GNU, BSD, or uutils utility behavior is asserted here: the probes use only `mktemp -d`, `tr`, `cat`, and `readlink`-free shell code, and the lab never branches on an `awk` implementation.
The Debian baseline for `/bin/sh` is POSIX.1-2017 plus `echo -n`, `test -a` and `-o`, `local`, the XSI `kill -signal` form, and the XSI numeric `trap` signals with 13 (`SIGPIPE`) added (Debian Policy 10.4), so a script that stays inside that set runs under dash, mksh, and posh.

## Worked example

The [lab](../labs/24-kornshell-and-posix-standardization/) has three probe scripts and one `.bats` file.
`scope.sh` is the sharpest single demonstration that ksh and POSIX still differ in meaning: it reports what a function call changes in its caller, for both spellings of a function.
This is the lab file, byte for byte.

```sh
#!/bin/sh
# scope: what a function call may change in its caller, for the two ksh function forms.
# Usage: scope.sh STYLE ASPECT
#   STYLE   posix    name() { ...; }           the form POSIX.2 standardized
#           keyword  function name { ...; }    the KornShell form
#   ASPECT  var      does `typeset x=6` inside the function change the caller's x? prints x afterwards
#           opt      does `set -f` inside the function stay in effect? prints leaked or restored
# Prints a single word, or "unsupported" when the shell lacks the syntax (or typeset).
# The probe runs in a subshell and in an eval string, so a syntax error cannot kill the caller.

# shellcheck disable=SC2016 # the code strings belong to the shell under test, not to this one
style=${1-}
aspect=${2-}
case $style in
  posix) def='f() { BODY; }' ;;
  keyword) def='function f { BODY; }' ;;
  *)
    echo "usage: scope.sh posix|keyword var|opt" >&2
    exit 2
    ;;
esac
case $aspect in
  var)
    body='typeset x=6'
    prog='command -v typeset >/dev/null 2>&1 || exit 3; x=5; DEF; f; echo "$x"'
    ;;
  opt)
    body='set -f'
    prog='set +f; DEF; f; case $- in *f*) echo leaked ;; *) echo restored ;; esac'
    ;;
  *)
    echo "usage: scope.sh posix|keyword var|opt" >&2
    exit 2
    ;;
esac
def=${def%%BODY*}$body${def#*BODY}
prog=${prog%%DEF*}$def${prog#*DEF}
if out=$( (eval "$prog") 2>/dev/null); then
  printf '%s\n' "$out"
else
  echo unsupported
fi
```

The test that pins the per-family answers is this one, also verbatim.

```sh
@test "ksh93 gives function-keyword functions their own scope and name() functions the global one" {
  run_lab "$LAB_DIR/scope.sh" posix var
  posix_var=$output
  run_lab "$LAB_DIR/scope.sh" keyword var
  keyword_var=$output
  run_lab "$LAB_DIR/scope.sh" keyword opt
  keyword_opt=$output
  case $FAMILY in
    ksh93)
      # typeset in a name() function reaches the global variable; in function name it stays local
      [ "$posix_var" = 6 ]
      [ "$keyword_var" = 5 ]
      [ "$keyword_opt" = restored ]
      ;;
    bash | zsh | zsh-sh)
      # typeset is local in both forms; options leak in both
      [ "$posix_var" = 5 ]
      [ "$keyword_var" = 5 ]
      [ "$keyword_opt" = leaked ]
      ;;
    mksh)
      # typeset is local in both forms; set -o options are local only in function name (mksh.1, Functions)
      [ "$posix_var" = 5 ]
      [ "$keyword_var" = 5 ]
      [ "$keyword_opt" = restored ]
      ;;
    dash)
      [ "$posix_var" = unsupported ]
      [ "$keyword_var" = unsupported ]
      [ "$keyword_opt" = unsupported ]
      ;;
    busybox | yash | posh)
      # not measured here: assert only that the shell is not ksh93
      case $posix_var in 5 | unsupported) ;; *) false ;; esac
      case $keyword_var in 5 | unsupported) ;; *) false ;; esac
      case $keyword_opt in leaked | unsupported) ;; *) false ;; esac
      ;;
    *) false ;;
  esac
}
```

Run the probe under the two shells that disagree.
The loop is `bash` syntax because it word-splits the arguments of the probe.

```sh
cd labs/24-kornshell-and-posix-standardization
for sh in /bin/ksh /opt/homebrew/bin/bash; do
  echo "== $sh"
  for a in "posix var" "keyword var" "posix opt" "keyword opt"; do
    printf '%s: ' "$a"
    $sh ./scope.sh $a
  done
done
```

Captured output on macOS 27.3 arm64 (`/bin/ksh` is ksh93u+ 2012-08-01, `/opt/homebrew/bin/bash` is 5.3.20):

```text
== /bin/ksh
posix var: 6
keyword var: 5
posix opt: leaked
keyword opt: restored
== /opt/homebrew/bin/bash
posix var: 5
keyword var: 5
posix opt: leaked
keyword opt: leaked
```

The ksh93 column is the only one where the two function spellings differ, which is exactly the "keeps the former as is" sentence in the rationale.
The whole suite, captured under `LAB_SHELL=/opt/homebrew/bin/bash` with `bats kornshell-posix.bats`:

```text
1..14
ok 1 every construct POSIX took from ksh88 works in every shell
ok 2 non-whitespace IFS characters each delimit a field, the ksh rule POSIX 2.6.5 kept
ok 3 the KornShell constructs POSIX left out: dash has none, ksh93 has all, the rest sit between
ok 4 set -o pipefail (Issue 8, defect 789) takes the rightmost failing stage when the shell has it
ok 5 the case terminator ;& (Issue 8, defect 449) falls through to the next clause when the shell has it
ok 6 dollar-single-quotes (Issue 8, defect 249) decode escapes when the shell has them
ok 7 a null byte in dollar-single-quotes drops the rest of the quote but not the rest of the word
ok 8 a name() function shares the caller's options in every shell (POSIX rationale C.2.9.5)
ok 9 ksh93 gives function-keyword functions their own scope and name() functions the global one
ok 10 an assignment before a special built-in persists (POSIX 2.15), except in bash's default mode and native zsh
ok 11 an error in a special built-in ends a non-interactive shell (POSIX 2.8.1), but not in bash's default mode or native zsh
ok 12 a leading zero is octal in POSIX arithmetic, and ksh descendants keep decimal behind a switch
ok 13 the program name picks the personality: sh is POSIX mode for bash and ksh93u+m, sh emulation for zsh
ok 14 command in front of a special built-in keeps the shell alive when it fails (POSIX.1-2024 2.8.1, note 1), except in bash 3.2 POSIX mode and posh
```

## Pitfalls

> [!warning] Scoping that differs by function spelling
> Trigger: a script uses `typeset` (or relies on `set` options being restored) inside functions and moves between ksh93 and bash, or between the `function name` and `name()` spellings.
> Symptom: in ksh93u+ a `typeset x=6` inside `name()` rewrites the caller's `x` (the lab prints 6), the same body under `function name` does not (5), and bash prints 5 for both.
> Fix: never depend on `typeset` or on option scoping in POSIX code; use distinct variable names or run the body in a subshell `( ... )`, and test the script under the shell named in its shebang.

> [!warning] Zero-padded numbers in arithmetic
> Trigger: `h=$(date +%H); echo $((h + 1))` at 08:00 to 09:59 local time, or any padded date or time field.
> Symptom: dash reports `Illegal number: 08` and bash reports `08: value too great for base` because POSIX reads `08` as an invalid octal constant, while ksh93u+ and native zsh print 9 and never fail; the same script therefore fails on Debian only during two hours of the day.
> Fix: strip leading zeros before arithmetic: `h=${h#"${h%%[!0]*}"}; h=${h:-0}` (the quoting stops the inner expansion being used as a pattern, and the second line restores a bare `00`); `10#08` is a ksh and bash extension and is not portable.

> [!warning] A failed `.` is fatal in POSIX shells and survives in default bash
> Trigger: `. ./config` where `config` is missing, in a script that also runs under default bash.
> Symptom: dash, ksh93, and zsh in sh mode abort at that line (XCU 2.15 `.`: "If no readable file is found, a non-interactive shell shall abort"), while default bash and native zsh print an error and continue with the configuration unset (lab test 11).
> Fix: write `command . ./config || exit 1`; the `command` prefix stops special-built-in abort semantics (XCU 2.8.1, note 1), and the `|| exit 1` makes every shell end the same way (lab test 14).

> [!warning] Temporary assignments on special built-ins stick
> Trigger: `IFS=, eval "$cmd"`, `PATH=$p . ./file`, or any `name=value special-builtin` command, written with the habit that the assignment is temporary.
> Symptom: in dash, ksh93, mksh, and zsh in sh mode the assignment persists after the built-in returns (XCU 2.15), so `IFS` or `PATH` stays changed for the rest of the script; in default bash it does not persist, so the bug appears only when the script is moved off bash (lab test 10).
> Fix: scope the change explicitly: `( IFS=,; eval "$cmd" )`, or save and restore.

> [!warning] Reading ksh and POSIX as the same language
> Trigger: a `#!/bin/sh` script uses `[[ ... ]]`, `print`, `typeset`, or `function`, tested on a system where `sh` is bash, ksh, or zsh.
> Symptom: dash prints `[[: not found` (Debian has used dash as `sh` since Squeeze, Debian wiki, DashAsBinSh), and when the test sits in an `if` condition the unknown command is simply a false condition, so the script takes the else path and can still exit 0; the lab's census shows dash lacking all eleven probed constructs (lab test 3).
> Fix: lint with ShellCheck's POSIX dialect and test under dash; Debian Policy 10.4 defines the reference baseline for `/bin/sh` scripts.

> [!warning] Assuming Issue 8 features exist on the host
> Trigger: a script uses `set -o pipefail`, `$'...'`, or `;&` because POSIX.1-2024 lists them.
> Symptom: dash 0.5.12 style builds read `$'a\tb'` as a literal dollar sign and a quoted word, macOS `/bin/dash` rejects `set -o pipefail` with status 2, bash 3.2 rejects `;&`, and BusyBox ash lacks `;&` (lab tests 4, 5, 6, 7).
> Fix: detect the feature (`(set -o pipefail) 2>/dev/null`) and fall back, or pin the shell; see [[POSIX-2024-Changes]] for the per-shell matrix.

> [!warning] Pipeline stages that are sockets
> Trigger: ksh93u+m 1.0.10 as `sh`, with a program in a pipeline that opens `/dev/stdin` or distinguishes a pipe from a socket.
> Symptom: `/dev/stdin` cannot be opened on Linux, and writers see spurious `EPIPE` or `ECONNRESET`, because the stages are connected with `socketpair(2)` (ksh93u+m NEWS, 2026-10-30, which fixes this on the dev branch).
> Fix: use a ksh93u+m release that contains the 2026-10-30 change, or run the script under a shell that uses `pipe(2)`.

## Security and robustness

- The standard treats the environment as hostile input to startup: `sh` ignores `IFS` from the environment for security reasons and because importing it "prevents many optimizations" (XCU sh, RATIONALE), and the `ENV` file is read without any `PATH` search, which "is used as a guard against Trojan Horse security breaches" (XRAT C.2.5.3).
- POSIX rejected exported functions because they let the environment override standard utilities (C.2.9.5); bash implemented them anyway, and GNU Bash through 4.3 "processes trailing strings after function definitions in the values of environment variables, which allows remote attackers to execute arbitrary code" (CVE-2014-6271, "ShellShock", published 2014-09-24, CVSS 9.8 CRITICAL in NVD); the incomplete first fix was assigned CVE-2014-7169 (published 2014-09-25; NVD: "this vulnerability exists because of an incomplete fix for CVE-2014-6271", CVSS 9.8); see [[Shellshock]].
- ksh93 had its own environment-import flaw: NVD describes CVE-2019-14868 as "in ksh version 20120801, a flaw was found in the way it evaluates certain environment variables", allowing bypass of environment restrictions to execute commands; the 93u+m project patched it on 2020-05-21 so that "you can no longer use expressions in imported numeric environment variables; only integer literals are allowed", and on 2021-03-04 fixed "an arbitrary command execution vulnerability that occurred when parsing the subscripts of arrays within arithmetic commands and expansion" (ksh93u+m NEWS).
  The vault's shell matrix reproduces the same family of behavior: ksh93u+ 2012 executes a command substitution placed in an arithmetic array subscript taken from a variable, and ksh93u+m rejects it.
- Linking a set-user-ID script to the name `-i` was "a historical trapdoor", so the standard lets a lone `-` end option processing, and it notes that the KornShell instead requires real and effective user and group IDs to match for an interactive shell (XCU sh, RATIONALE).
- The `command` utility is intrinsic so that a hostile `PATH` cannot substitute it: "the 'secure' shell script example in the command utility... would not be possible if a PATH change retrieved an alien version of command" (XRAT C.1.8).
- For robustness, `set -o pipefail` exists in all current ksh lineage shells and is now standard, but it makes a pipeline that ends early (for example `... | head`) report the writer's `SIGPIPE` status; the defect discussion raised this exact concern, so guard such pipelines deliberately (Austin Group defect 789, bug note 0001976).
- Never treat a shell's POSIX mode as a sandbox: it changes parsing and error semantics, not privilege (the standard excluded the restricted shell for this reason: "the implied level of security could not be achieved", XCU sh, RATIONALE).

## The principal's view

The decision is which language your `#!/bin/sh` scripts are written in, and who guarantees it.
My recommendation is to write to the POSIX language, test under dash and one strict shell (yash or posh), and treat Debian Policy 10.4 as the working baseline: POSIX.1-2017 plus `echo -n`, `test -a` and `-o`, `local`, the XSI `kill -signal` form, and numeric `trap` signals.
That baseline is evidence that the standard alone is not enough: even the project that made dash its `/bin/sh` had to add `local`, which the POSIX rationale explicitly declined to standardize.
The trade-off is expressiveness: no arrays, no `[[`, no `${x:1:2}`, no associative data, so complex logic becomes awkward, and the awkwardness grows nonlinearly with script size.

Use ksh93 or bash by name when the data model needs it, and say so in the shebang: `#!/usr/bin/env bash` or the absolute ksh path.
Do not rely on "POSIX mode" as a portability strategy for scripts that use extensions: a shell in POSIX mode still accepts extensions that POSIX says have unspecified results, and the 55-name unspecified-command table and the may-be-reserved words are exactly where it will not stop you.
Bash's 76 POSIX-mode behavior changes and ksh93u+m's `posix` option are both opt-in precisely because they break legacy scripts (ksh93u+m README, Policy 3), which means a script that depends on the default is portable only to that shell.

Where the target set is closed (a fleet image, a container base), pick the shell the platform provides and pin its version: dash 0.5.12 has no `$'...'`, dash 0.5.13 does, BusyBox ash has `pipefail` and `$'...'` only if built with `ASH_BASH_COMPAT`, and ksh93u+m 1.0.x still uses sockets for pipelines.
Where the target set is open (software shipped to users), keep to the baseline and detect optional features at runtime.
Move to a different language when the script needs structured data, error propagation across many stages, or unit tests of its own logic; the shell's POSIX subset is deliberately small, and its error semantics (the special built-in rules, `set -e` exceptions) are subtle enough that a 500-line script is already beyond what review can verify.
Finally, treat the standard as a moving target with a slow clock: features reach it a decade after the first implementation, and the new text only helps you once the oldest shell you must run has adopted it.

## Interview questions

> [!question] L5: What was the POSIX shell based on, and what did it take from the KornShell?
>
> > [!success]- Answer
> > The rationale says the System V shell "was selected as the starting point", and the C shell was excluded.
> > POSIX then added selected ksh88 constructs: command substitution `$(...)`, arithmetic expansion `$((...))`, `${#x}` and the trim operators, `>|` with `set -C`, KornShell-style field splitting, the optional leading `(` in `case` patterns, and `set -o vi`.
> > It left out `emacs` mode, `select`, `typeset`, `print`, `[[`, and coprocesses.
> > The claim "POSIX sh is ksh88" is therefore wrong: base System V, plus a chosen subset of ksh88.
> >
> > Follow-up: Why was `emacs` editing mode dropped while `vi` mode stayed?

> [!question] L5: Predict the output of this script under ksh93 and under bash.
>
> ```sh
> typeset foo=5
> bar() { typeset foo=6; echo $foo; }
> bar
> echo $foo
> ```
>
> > [!success]- Answer
> > Both print 6 for the call.
> > ksh93 prints 6 again for the last line, because a `typeset` inside a `name()` function reaches the global variable in the POSIX-style form.
> > bash prints 5 for the last line, because its `typeset` is local in every function.
> > The lab measures exactly this pair (6 in ksh93u+ 2012-08-01, 5 in bash and zsh), and the Linux Journal article describes the POSIX form's variable as global.
> >
> > Follow-up: How does the behavior change if the function is written `function bar { ...; }`?

> [!question] L5: Why does a `#!/bin/sh` script with `[[ $x == a* ]]` work on a Mac but fail on Debian, and what do you change?
>
> > [!success]- Answer
> > macOS `/bin/sh` is bash 3.2 started as `sh`, which still accepts `[[`; Debian's `/bin/sh` is dash, which does not implement it.
> > POSIX only lists `[[` as a word an implementation may reserve, with unspecified results (XCU 2.4), so the script was never portable.
> > Replace it with `case $x in a*) ... ;; esac` or a `[ ]` test, and verify under dash.
> >
> > Follow-up: What does Debian Policy 10.4 guarantee about `/bin/sh` beyond POSIX?

> [!question] L6: This script fails on Debian only between 08:00 and 09:59 and never under ksh on a Mac; find the bug.
>
> ```sh
> #!/bin/sh
> h=$(date +%H)
> echo "next hour: $((h + 1))"
> ```
>
> > [!success]- Answer
> > `date +%H` yields `08` or `09`, and POSIX arithmetic reads a leading zero as octal, so `08` is not a valid constant (the rationale's own example is `x=010`, which must give 9 for `x += 1`).
> > dash reports `Illegal number: 08` and bash reports `value too great for base`.
> > ksh93u+ and native zsh read the variable's value as decimal, so they never fail.
> > Fix: strip leading zeros portably with `h=${h#"${h%%[!0]*}"}; h=${h:-0}`; do not use `10#08`, which is not POSIX.
> >
> > Follow-up: Why is `h=${h#0}` not enough for a value such as `008`?

> [!question] L6: Why does `. ./config` end a dash script when the file is missing, but not a default bash script, and how do you write it portably?
>
> > [!success]- Answer
> > `.` is a special built-in, and XCU 2.8.1 says an error in a special built-in makes a non-interactive shell exit; the `.` page says "If no readable file is found, a non-interactive shell shall abort".
> > Default bash deviates (it only exits in POSIX mode, via `special_builtin_failed` and `posixly_correct`), and native zsh deviates too.
> > Write `command . ./config || exit 1`: note 1 of the 2.8.1 table says a special built-in run through `command` does not make the shell exit, so every shell reaches the explicit `exit`.
> >
> > Follow-up: Which other POSIX special built-ins behave this way, and which of them take prefix assignments that persist?

> [!question] L6: How does a shell decide to run in POSIX mode when it is called `sh`, comparing bash, ksh93u+m, zsh, and mksh?
>
> > [!success]- Answer
> > bash compares the invocation basename to the exact string `sh` in `set_shell_name`, then `main` binds `POSIXLY_CORRECT` and calls `sv_strict_posix`.
> > ksh93u+m's `sh_type` sets `SH_TYPE_POSIX` for the basename `sh`, and `sh_init` turns on `SH_POSIX` and `SH_LETOCTAL`; ksh93u+ 2012 has no such option.
> > zsh looks at the first letter of the invoked name and emulates `sh` or `ksh` for `s` or `k` (and `b`), without claiming full POSIX compliance.
> > mksh enables it by basename only if that autodetection was compiled in, which is common for the `lksh` binary.
> >
> > Follow-up: What breaks if you copy a shell binary to a path whose basename is `sh` to get POSIX mode in a container?

> [!question] L7: Why did the POSIX committee reject exported functions, and what later incident proved the objection right?
>
> > [!success]- Answer
> > The rationale lists "numerous security problems associated with functions appearing in the environment of a user and overriding standard utilities or the utilities owned by the application", plus doubts about `make`, and the environment's size limit (C.2.9.5).
> > bash implemented function export anyway, and CVE-2014-6271 ("ShellShock") let a crafted environment value run code because bash executed trailing text after the function definition.
> > The standard's position is that data must not become code at startup, which is also why `sh` ignores `IFS` from the environment and why the `ENV` file is not searched on `PATH`.
> >
> > Follow-up: ksh93 had a different environment-evaluation bug; what did CVE-2019-14868 let an attacker do, and how did ksh93u+m fix it?

> [!question] L7: `$'...'`, `;&`, and `pipefail` were all implemented in ksh93 or bash long before POSIX.1-2024 adopted them, so explain the delay and what it implies for using new standard features.
>
> > [!success]- Answer
> > Each went through the Austin Group defect process: submitted in 2010, 2011, and 2013, published 14 June 2024, an interval of 10 to 14 years.
> > The standard needs implementers to converge on one behavior: for `$'...'` the committee had to settle the `\x` digit count (ksh93 consumed unlimited digits, bash two), the meaning of `\c`, and whether a null byte ends the word (`a$'b\0c'd` must give `abd`, where historic ksh93 gave `ab`).
> > `pipefail` also raised the `SIGPIPE` question, because a filter exiting 0 after its reader closes becomes a visible failure.
> > The practical consequence is that "in the standard" does not mean "on the machine": dash 0.5.12, macOS `/bin/dash`, BusyBox, and bash 3.2 each lack at least one of the three, so detect the feature or pin the shell.
> >
> > Follow-up: How would you write a pipeline guard that works whether or not `set -o pipefail` exists?

> [!question] L7: You must ship one installer script that runs on Debian 13, Alpine 3.22, macOS, and a RHEL image, so choose the language baseline and defend the trade-off.
>
> > [!success]- Answer
> > Write to POSIX sh plus the Debian Policy 10.4 extras (`echo -n`, `test -a` and `-o`, `local`, `kill -signal`, numeric `trap` signals), because that set is runnable by dash, mksh, posh, BusyBox ash, and bash in POSIX mode.
> > Do not depend on Issue 8 additions, and detect `pipefail` and `$'...'` at runtime where they would help.
> > Test under dash, BusyBox ash, macOS bash 3.2 as `sh`, and a strict shell such as yash or posh; lint with ShellCheck's POSIX dialect.
> > The cost is loss of arrays and `[[`, so any step needing structured data should move to a small program in a real language, shipped as a binary or run through `python3` only if you control its presence.
> > If the platform set were closed, pinning bash or ksh93u+m by absolute path would be a defensible alternative.
> >
> > Follow-up: What is your test matrix, and which two shells would you add first if you could only add two?

## Related

Prerequisites: [[C-Shell-and-Its-Critique]]

Next: [[rc-and-es]]

See also: [[Bourne-Shell]], [[Thompson-and-PWB-Shells]], [[Modern-Shell-Language-Design]], [[McIlroy-and-Pipes]], [[Program-Design-in-the-UNIX-Environment]], [[Unix-Time-Sharing-System-Paper]], [[Reading-the-POSIX-Standard]], [[POSIX-2024-Changes]], [[ksh93-Features]], [[mksh]], [[Zsh-Emulation-Modes]], [[Dash-and-Bashisms]], [[Strict-POSIX-Shells-posh-and-yash]], [[BusyBox-ash]], [[Special-Built-ins-versus-Utilities]], [[Functions-and-Scope]], [[Field-Splitting-and-IFS]], [[Arithmetic-Expansion]], [[Dollar-Single-Quotes]], [[Shellshock]], [[BASH_ENV-and-ENV]], [[Choosing-a-Shell]]

## Further reading

- POSIX.1-2024 XCU chapter 2, Shell Command Language (https://pubs.opengroup.org/onlinepubs/9799919799/utilities/V3_chap02.html): the normative text for every section cited above, including the error table in 2.8.1 and the special built-ins in 2.15.
- POSIX.1-2024 Rationale for Shell and Utilities, section C.2 (https://pubs.opengroup.org/onlinepubs/9799919799/xrat/V4_xcu_chap01.html): the only primary account of what the committee took from the KornShell and why it refused the rest.
- POSIX.1-2024 `sh` utility page (https://pubs.opengroup.org/onlinepubs/9799919799/utilities/sh.html): the `emacs` mode decision, the `IFS` and `ENV` security rationale, and the set-user-ID `-` trapdoor.
- Austin Group defects 249, 449, and 789 (https://www.austingroupbugs.net/view.php?id=249): the proposals, discussion, and dates for `$'...'`, `;&`, and `pipefail`.
- David Korn, "ksh: An Extensible High Level Language", USENIX VHLL Symposium, 1994 (https://www.usenix.org/conference/usenix-1994-very-high-level-languages-symposium/ksh-extensible-high-level-language): the author's statement that ksh93 changed to conform to POSIX.
- KornShell FAQ and KSH-93 information sheet (http://www.kornshell.com/doc/faq.html): the maintainers' dates, versions, licensing history, and statement that ksh88 was a source document for the standard.
- Korn, Northrup, and Korn, "The New KornShell - ksh93", Linux Journal, 1996 (http://www.kornshell.com/doc/lj/index.html): the two function forms and their scope difference.
- ksh93u+m repository README, NEWS, COMPATIBILITY, and manual (https://github.com/ksh93/ksh): the posix option, its policy, and the 2026-10-30 pipe(2) change.
- Bash manual, "Bash and POSIX" (in the bash-5.3 source, doc/bashref.texi): the 76-item list of what POSIX mode changes.
- mksh manual (https://raw.githubusercontent.com/MirBSD/mksh/master/mksh.1): the pdksh lineage, POSIX mode, SH mode, and dynamic scoping.
- Debian Policy 10.4, Scripts (https://www.debian.org/doc/debian-policy/ch-files.html): the working baseline for portable `/bin/sh` scripts.
- NVD CVE-2014-6271 and CVE-2019-14868 (https://services.nvd.nist.gov/): the exported-function and ksh environment-evaluation vulnerabilities cited above.
