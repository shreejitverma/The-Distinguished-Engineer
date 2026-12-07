---
type: concept
track: [sde, distinguished]
level:
status: solid
last_reviewed:
sources:
  - "https://github.com/koalaman/shellcheck/blob/master/shellcheck.1.md"
  - "https://github.com/koalaman/shellcheck/blob/master/CHANGELOG.md"
  - "https://github.com/koalaman/shellcheck/blob/master/src/ShellCheck/Analytics.hs"
  - "https://github.com/koalaman/shellcheck/blob/master/src/ShellCheck/Interface.hs"
  - "https://github.com/koalaman/shellcheck/blob/master/src/ShellCheck/Checks/ShellSupport.hs"
  - "https://github.com/koalaman/shellcheck/wiki/Optional"
  - "https://github.com/koalaman/shellcheck/wiki/SC2031"
  - "https://github.com/koalaman/shellcheck/wiki/SC2039"
  - "https://github.com/koalaman/shellcheck/wiki/SC2115"
  - "https://github.com/koalaman/shellcheck/wiki/SC2012"
  - "https://github.com/koalaman/shellcheck/wiki/SC2166"
  - "https://github.com/koalaman/shellcheck/wiki/SC2024"
  - "https://github.com/koalaman/shellcheck/wiki/SC2094"
  - "https://github.com/koalaman/shellcheck/wiki/SC3043"
  - "https://github.com/koalaman/shellcheck/wiki/SC3014"
  - "https://pubs.opengroup.org/onlinepubs/9799919799/utilities/V3_chap02.html"
  - "https://pubs.opengroup.org/onlinepubs/9799919799/utilities/printf.html"
  - "https://pubs.opengroup.org/onlinepubs/9799919799/utilities/test.html"
  - "https://pubs.opengroup.org/onlinepubs/9799919799/utilities/ls.html"
  - "https://pubs.opengroup.org/onlinepubs/9799919799/utilities/find.html"
  - "https://github.com/ValveSoftware/steam-for-linux/issues/3671"
  - "https://github.com/koalaman/shellcheck/wiki/SC2329"
  - "https://github.com/mirror/busybox/blob/master/coreutils/ls.c"
  - "https://github.com/uutils/coreutils/blob/main/src/uu/ls/src/config.rs"
  - "https://github.com/uutils/findutils/blob/main/src/find/matchers/mod.rs"
---

# ShellCheck Warning Index

> [!summary] Claim
> A ShellCheck code is a stable address for one runtime divergence, and the number range, the severity label and the family together tell you what the shell will really do, how likely the warning is to be right, and how to repair it, so an index of 83 measured codes is a faster triage tool than the wiki page of any one code.

Part of [Reference](README.md) in [Shell and Unix Engineering](../README.md).

## TL;DR

- Mechanism: a finding is `SCnnnn`, a severity (`error`, `warning`, `info`, `style`), and a message; the range says where it came from (SC1xxx parser, SC2xxx analysis, SC3xxx dialect gap) and the family says which shell rule it guards.
- Rule: go from code to family to the runtime fact to the root repair (quote, split the assignment from the export, check the status, declare the real dialect), and suppress only with `# shellcheck disable=SCnnnn # reason` on the narrowest command.
- Trap: severity is a literal written at the call site by the check's author, not a ranking of damage, so `SC2086` is `info` and `SC2181` is `style` in 0.11.0, and a gate at `-S warning` never sees either (as of 2026-11).
- Portability fact: SC3xxx codes are produced only when the dialect is `sh`, `dash` or `busybox` (`checkBashisms` is declared `ForShell [Sh, Dash, BusyboxSh]`), never for `bash` or `ksh`, and the shells themselves disagree at runtime: a pipeline's last stage keeps its variables in zsh and ksh93, and loses them in bash, dash and BusyBox ash.
- When not to use it: this index is a triage map, not proof; it covers 83 codes, ShellCheck cannot see through `eval`, dynamic `source`, other processes or runtime data, and a script big enough to need a type system belongs in another language.

## Mental model

```mermaid
flowchart LR
  A["finding<br/>SC2086 info"] --> B{"code range"}
  B -->|"SC1xxx"| C["parser note<br/>syntax, source following"]
  B -->|"SC2xxx"| D["analysis<br/>quoting, status, dataflow,<br/>evaluation time, reachability"]
  B -->|"SC3xxx"| E["dialect gap<br/>only for sh, dash, busybox"]
  C --> F["family<br/>names the runtime rule"]
  D --> F
  E --> F
  F --> G{"repair at the root?"}
  G -->|"yes"| H["quote, assign then export,<br/>check status, declare dialect"]
  G -->|"no"| I["disable=SCnnnn with a reason<br/>on the narrowest command"]
  S["severity filter<br/>-S error, warning, info, style"] -.-> A
  O["optional checks<br/>-o NAME"] -.-> D
```

A finding enters at the top with its code and severity, and the first decision is the range, because the range tells you who produced it: the parser (SC1xxx), the analyzer (SC2xxx) or the dialect table (SC3xxx).
All three routes end at a family, which is the useful unit: a family is one shell rule, such as field splitting or the status of a command substitution, and every code in it is a different way to break that rule.
From the family you reach the repair, which is the root fix when the shell really does what the warning says, and a narrowly scoped, reasoned `disable` when you know the shell does something else on purpose.
The dotted arrows are the two filters that decide whether you ever see the finding: the severity floor, and the optional checks that exist only when named.

## How it works

### Anatomy of a finding

A finding has a code, a severity, a position and a message.
The four severities are the constructors `ErrorC | WarningC | InfoC | StyleC` of `Severity` in `src/ShellCheck/Interface.hs` (master, fetched 2026-11), and the man page orders them `error`, `warning`, `info`, `style` with `style` as the default floor (`-S`, shellcheck.1.md).
The severity is not computed.
It is a literal at the call site: `style id 2181` in the SC2181 check and `infoWithFix id 2086` in the SC2086 check, both in `src/ShellCheck/Analytics.hs` (master, fetched 2026-11).
So the label records how often the author expects the pattern to be wrong, and says nothing about how large the damage is when it is right.
The index below shows the consequence: `SC2155` is a `warning`, while the unquoted expansion behind many real deletions, `SC2086`, is `info`.

The `gcc` formatter does not show the difference between `info` and `style`: both print as `note`.
Read the level from `-f json1` (the `level` field) or by raising `-S`; the lab does the first, and measured `SC2181` as `style` in 0.11.0, where an older note of this vault says `info`.

SC2039 shows how codes are retired.
It was the catch-all "in POSIX sh, something is undefined", and the wiki records that it was removed in v0.7.2 (2021-04-19) in favor of one SC3xxx code per construct (wiki SC2039).
The man page documents the range form of a directive, `disable=SC3000-SC4000`, and states that the end of the range is exclusive, so that example covers SC3000 through SC3999 (shellcheck.1.md, DIRECTIVES).
The exit codes are 0 (no issues), 1 (issues), 2 (files not processed), 3 (bad syntax of the invocation) and 4 (bad options), which is why a gate must distinguish 1 from 2 (shellcheck.1.md, RETURN VALUES).

### The three ranges

- SC1xxx is the parser: syntax it rejects, a `source` it cannot follow, a carriage return, a missing shebang.
- SC2xxx is the analyzer: everything that needs the tree, and, for some checks, the data-flow analysis.
- SC3xxx is the dialect table: `checkBashisms` in `src/ShellCheck/Checks/ShellSupport.hs` is declared `ForShell [Sh, Dash, BusyboxSh]` (master, fetched 2026-11), so under `-s bash` or `-s ksh` the whole range is silent, which the lab measures for all 16 SC3xxx rows.

Inside that table two special cases explain the dash and BusyBox columns of the dialect matrix further down.
`isDash` is defined as `shellType params == Dash || isBusyboxSh`, so BusyBox gets every dash allowance plus its own (`ShellSupport.hs`, master, fetched 2026-11).
`local` is a hand-written special case with the comment "This is so commonly accepted that we'll make it a special case", and it warns only when `not isDash`, which is why `SC3043` fires for `sh` and never for `dash` or `busybox` (`ShellSupport.hs`, master, fetched 2026-11; wiki SC3043).

### Reading a row

Every row below was produced by the lab: the bad fixture drew the code, the repaired fixture did not, and the severity column is the `level` ShellCheck reported for the bad fixture (ShellCheck 0.11.0, macOS arm64, as of 2026-11).
"Repair" is the repaired fixture, which is the root fix and not a suppression.
The last column links the note that explains the runtime rule; the lab section further down says which rows also have a runtime probe.

### Family 1: quoting and expansion (21 codes)

The rule is POSIX field splitting and pathname expansion.
After parameter expansion, command substitution and arithmetic expansion, fields that were not quoted are split (POSIX.1-2024 XCU 2.6.5), and each resulting field is then a pattern unless `set -f` is on (POSIX.1-2024 XCU 2.6.6).
An embedded `"$@"` follows its own rule: the first field joins the text before it and the last field joins the text after it (POSIX.1-2024 XCU 2.5.2), which the lab measures as two fields with the first one `x a`.

| Code | Sev | Fires on | Repair | Explained in |
|---|---|---|---|---|
| `SC2086` | info | `echo $1` | `echo "$1"` | [[Field-Splitting-and-IFS]] |
| `SC2046` | warning | `ls $(date)` | `ls "$(date)"` | [[Command-Substitution]] |
| `SC2048` | warning | `for a in $*` | `for a in "$@"` | [[Special-Parameters]] |
| `SC2068` | error | `ls $@` | `ls "$@"` | [[Special-Parameters]] |
| `SC2145` | error | `echo "args: $@"` | `echo "args: $*"` | [[Special-Parameters]] |
| `SC2035` | info | `cat *.txt` | `cat ./*.txt` | [[Pathname-Expansion]] |
| `SC2045` | error | `for f in $(ls)` | `for f in ./*` | [[Hostile-Filenames]] |
| `SC2012` | info | `ls -t \| head -1` | `find . -maxdepth 1 -type f` or a glob loop | [[Hostile-Filenames]] |
| `SC2010` | warning | `ls \| grep foo` | `printf "%s\n" ./*foo*` | [[Hostile-Filenames]] |
| `SC2013` | info | `for w in $(cat list)` | `while IFS= read -r w; do ...; done <list` | [[The-read-Builtin]] |
| `SC2206` | warning | `arr=($v)` | `read -r -a arr <<<"$v"` | [[Indexed-Arrays]] |
| `SC2207` | warning | `arr=($(date))` | `mapfile -t arr < <(date)` | [[mapfile-and-readarray]] |
| `SC2294` | warning | `eval "$@"` | `"$@"` | [[eval-and-sh-c]] |
| `SC2295` | info | `${x#$p}` | `${x#"$p"}` | [[Parameter-Expansion]] |
| `SC2140` | warning | `"a"b"c"` | `"abc"` | [[Quoting-Backslash-Single-and-Double]] |
| `SC2089` | warning | `v="'a b'"; ls $v` | `v=('a b'); ls "${v[@]}"` | [[Quote-Removal]] |
| `SC2124` | warning | `v=$@` | `v=("$@")` | [[Indexed-Arrays]] |
| `SC2125` | warning | `v={a,b}` | `v=(a b)` | [[Brace-Expansion]] |
| `SC2070` | error | `[ -n $x ]` | `[ -n "$x" ]` | [[The-test-Builtin]] |
| `SC2157` | error | `[ -z "abc" ]` | `[ -z "$x" ]` | [[The-test-Builtin]] |
| `SC2166` | warning | `[ "$a" = 1 -a "$b" = 2 ]` | `[ "$a" = 1 ] && [ "$b" = 2 ]` | [[The-test-Builtin]] |

Three rows have a runtime probe in the lab.
`SC2070`: with `x` empty, `[ -n $x ]` becomes `[ -n ]`, a one-operand test whose operand `-n` is a non-null string, so it is true (status 0), while `[ -n "$x" ]` is false (status 1).
`SC2012`: a file named `a`, newline, `b` next to a file `c` gives `ls` output of 3 lines and a glob of 2 names with macOS `ls` and GNU coreutils 9.7 `ls`.
BusyBox 1.37.0 `ls` is the exception: it passes every name through `printable_string2` (`coreutils/ls.c`), so even into a pipe it prints `a?b` and gives 2 lines, which the lab asserts on Alpine; the name is still unrecoverable, only differently.
`SC2166`: POSIX.1-2024 removed the `-a` and `-o` binary primaries, recording Austin Group Defect 1330 in the CHANGE HISTORY of the test page, so the operators this code warns about are no longer in the standard.

`SC2012` and `SC2045` are one hazard seen from two sides: `ls` is for people, and its output is lines of text while a name is a byte string that may contain a newline.
POSIX lets `ls` replace non-printable characters with `?` through `-q`, and says implementations may make `-q` the default for terminals (POSIX.1-2024, ls, `-q` and RATIONALE), so the shape of the output also depends on whether it goes to a terminal.
The SC2012 repair fixture uses `find -maxdepth`, which does not appear on the POSIX.1-2024 `find` page (fetched, no occurrence); for a portable script use the glob loop.

### Family 2: exit status and control flow (10 codes)

The rule is that a status is observable at one place, and a surrounding construct can replace it, move it, or never run the handler.
POSIX gives the status of a command with no command name as that of the last command substitution (POSIX.1-2024 XCU 2.9.1.3), and a redirection on such a command is performed in a subshell (same section).
A command that is not found has status 127, and one found but not executable has 126 (POSIX.1-2024 XCU 2.8.2).

| Code | Sev | Fires on | Repair | Explained in |
|---|---|---|---|---|
| `SC2155` | warning | `export x=$(date)` | `x=$(date)` then `export x` | [[Exit-Status-and-Wait-Status]] |
| `SC2181` | style | `date` then `[ $? -ne 0 ]` | `if ! date; then ...` | [[errexit-Semantics-and-Exceptions]] |
| `SC2164` | warning | `cd /tmp` alone | `cd /tmp \|\| exit 1` | [[Error-Handling-Patterns]] |
| `SC2015` | info | `grep -q x f && cp a b \|\| rm c` | `if grep -q x f; then ...; else ...; fi` | [[Pipelines-and-And-Or-Lists]] |
| `SC2005` | style | `echo "$(date)"` | `date` | [[Command-Substitution]] |
| `SC2091` | warning | `$(echo ls)` | capture then use: `out=$(echo ls)` | [[Command-Substitution]] |
| `SC2216` | warning | `find . \| rm -f` | `find . -type f -exec rm -f {} +` | [[find-print0-and-exec-Plus]] |
| `SC2217` | warning | `echo hi < date` | `cat < date` | [[Redirection-Order-and-Semantics]] |
| `SC2024` | warning | `sudo echo hi > /etc/x` | `echo hi \| sudo tee /etc/x >/dev/null` | [[sudo-and-sudoers]] |
| `SC2094` | info | `tr a b < f > f` | write `f.new`, then `mv` | [[Redirection-Order-and-Semantics]] |

The lab proves three mechanisms here.
`SC2094`: the shell opens and truncates `f` for the redirection before `tr` reads it, so the file ends at 0 bytes; the temporary-file form leaves 4 bytes holding `bbc`.
`SC2024`: the redirection target is created by the calling shell before the command runs, so a command that never writes (`env true`) still leaves an empty target; that is why `sudo` cannot give the redirection its privileges.
`SC2155` and `SC2181` are measured in [[ShellCheck-Warning-Families]], which owns the status-masking lab; this index only adds the severity and the repair.

`SC2181` is the one code where the check's own conditions matter: the call site requires `isOnlyTestInCommand token` and `not isFirstCommandInFunction` (Analytics.hs, master, fetched 2026-11), and the changelog records "SC2181 now only triggers on single condition tests like `[ $? = 0 ]`" and "now tries to avoid triggering for error handling functions" (CHANGELOG.md, v0.8.0, fetched 2026-11).

### Family 3: dataflow and variable lifecycle (9 codes)

The rule is that a variable assignment has a scope, and several constructs create a scope you did not intend: a pipeline stage, parentheses, a command substitution, a function.
POSIX states it exactly: command substitution, parenthesized groups and asynchronous lists run in a subshell environment, and "each command of a multi-command pipeline is in a subshell environment; as an extension, however, any or all commands in a pipeline may be executed in the current environment" (POSIX.1-2024 XCU 2.13).
That extension clause is why `SC2030` and `SC2031` are warnings about the shell and not about your script.

| Code | Sev | Fires on | Repair | Explained in |
|---|---|---|---|---|
| `SC2034` | warning | `unused=1` | use the variable, or export it | [[Functions-and-Scope]] |
| `SC2154` | warning | `echo "$undefined_var"` | assign it, or `${v:?}` | [[Null-versus-Unset]] |
| `SC2153` | info | `MYVAR=1` then `$MY_VAR` | fix the spelling | [[Null-versus-Unset]] |
| `SC2128` | warning | `a=(x y); echo $a` | `"${a[@]}"` | [[Indexed-Arrays]] |
| `SC2178` | warning | `a=(x y); a=z` | `a=(z)` | [[Indexed-Arrays]] |
| `SC2030` | info | `echo x \| read -r v`, then `$v` | `read -r v <<<x`, or a redirection | [[Subshells-and-the-Execution-Environment]] |
| `SC2031` | info | `v=1; (v=2); echo "$v"` | assign in the current shell | [[Subshells-and-the-Execution-Environment]] |
| `SC2119` | info | `f() { echo "$1"; }; f` | `f x` | [[Functions-and-Scope]] |
| `SC2120` | warning | the same definition | pass an argument at the call | [[Functions-and-Scope]] |

The lab's `pipeline` probe is the runtime half of `SC2030`, and it is the clearest shell-by-shell divergence in this index.
Running `printf 'x\n' | read -r v` and then printing `v`, plus a pipeline into a `while read` loop that sums 1, 2, 3, the host measurements are:

| Shell | `v` after the pipeline | loop sum through a pipe | loop sum through a redirection |
|---|---|---|---|
| bash 5.3.15 and 3.2.57 | unset | 0 | 6 |
| dash 0.5.13.5 | unset | 0 | 6 |
| zsh 5.9.2 native | `x` | 6 | 6 |
| `zsh --emulate sh` | unset | 0 | 6 |
| ksh93u+ 2012-08-01 | `x` | 6 | 6 |

The redirection form is 6 everywhere because a redirected loop is not a pipeline stage, which is the repair the SC2031 wiki gives for `sh` (a here-document or a file); for bash 4.2+ the same page names `shopt -s lastpipe`, which acts "as long as job control is not active", and it lists Ksh, Zsh and lastpipe-bash as the shells that run the last stage in the current environment and Dash, Ash and default bash as the ones that do not (wiki SC2031).

### Family 4: evaluation time (5 codes)

The rule is that quoting decides when an expansion happens, and a string passed to a command that parses it again (`trap`, `eval`, `ssh`, `printf`'s format) is parsed twice.

| Code | Sev | Fires on | Repair | Explained in |
|---|---|---|---|---|
| `SC2064` | warning | `trap "rm -r $d" EXIT` | `trap 'rm -r "$d"' EXIT` | [[Traps-and-EXIT]] |
| `SC2016` | info | `echo '$HOME'` | `echo "$HOME"` | [[Quoting-Backslash-Single-and-Double]] |
| `SC2029` | info | `ssh host "echo $HOME"` | `ssh host 'echo $HOME'` | [[Command-Injection]] |
| `SC2115` | warning | `rm -r "$d/"*` | `rm -r "${d:?}/"*` | [[Safe-rm-and-Destructive-Operations]] |
| `SC2059` | info | `printf "hello $n\n"` | `printf 'hello %s\n' "$n"` | [[printf-versus-echo]] |

Two probes in the lab pin the runtime rule.
`SC2059`: with `x%sy` as the format and no argument, `%s` is evaluated as a null string (POSIX.1-2024 printf, "any extra b, c, or s conversion specifiers shall be evaluated as if a null string argument were supplied"), so the output has 2 characters where `printf '%s' "x%sy"` has 4, and a literal backslash-t in a format becomes one tab, 3 characters instead of 4.
POSIX also says that a `%` sequence that is not a valid conversion gives unspecified behavior, and [[ShellCheck-Warning-Families]] measured the consequence: a format ending in a bare `%` exits 1 in bash and 2 in dash.
`SC2115`: with `d` empty, `"$d/"*` is the pattern `/*`, the glob expands against the real root, and the `${d:?}` form exits the subshell with a non-zero status and an empty output before the pattern is used.

### Family 5: reachability (2 codes)

| Code | Sev | Fires on | Repair | Explained in |
|---|---|---|---|---|
| `SC2317` | info | a command after `exit 0` | remove it, or move the `exit` | [[Cleanup-Traps-and-Re-Raising-Signals]] |
| `SC2329` | info | a function never called, then `exit 0` | call it, or disable on the function | [[Traps-and-EXIT]] |

Both codes are `info`, and both are false positives for any function reached only through a trap or a dispatch table, a limit [[ShellCheck-Warning-Families]] measures and the SC2329 wiki admits.

### Family 6: parser notes, source following and shebangs (8 codes)

| Code | Sev | Fires on | Repair | Explained in |
|---|---|---|---|---|
| `SC1090` | warning | `. "$1"` | `# shellcheck source=/dev/null` or a real path | [[ShellCheck-Internals]] |
| `SC1091` | info | `. ./nonexistent.sh` | give the path, `-x`, or `source-path` | [[ShellCheck-Internals]] |
| `SC1017` | error | a CR before each newline | strip the CRs | [[Token-Recognition]] |
| `SC1007` | warning | `a= echo hi` | `a='' echo hi` | [[Simple-Commands-and-Assignment-Prefixes]] |
| `SC1035` | error | `[-f x ]` | `[ -f x ]` | [[Shell-Grammar]] |
| `SC2148` | error | no shebang | `#!/bin/sh` or a `shell=` directive | [[ShellCheck-Internals]] |
| `SC2283` | error | `a = 1` | `a=1` | [[Simple-Commands-and-Assignment-Prefixes]] |
| `SC2113` | warning | `function g { :; }` under `sh` | `g() { :; }` | [[Dash-and-Bashisms]] |

`SC2283` replaces what older notes call SC1068 for `a = 1`: in 0.11.0 the lab's `a = 1` draws SC2283 and not SC1068.
The man page explains the default of `-x`: source following "defaults to `false` only due to ShellCheck's origin as a remote service for checking untrusted scripts" (shellcheck.1.md, `external-sources`).

### Family 7: dialect gaps, SC3xxx (16 codes)

The rule is POSIX's: a construct the standard does not define may work in your shell and fail in another.
All 16 are `warning`, all fire for `-s sh`, and the lab measured how many fire for each other dialect on the same bad fixture (ShellCheck 0.11.0):

| Code | Construct | sh | dash | busybox | ksh | bash |
|---|---|---|---|---|---|---|
| `SC3003` | `$'..'` | yes | yes | no | no | no |
| `SC3009` | `{a,b}` brace expansion | yes | yes | yes | no | no |
| `SC3010` | `[[ ]]` | yes | yes | no | no | no |
| `SC3011` | `<<<` here-string | yes | yes | yes | no | no |
| `SC3014` | `==` in `[ ]` | yes | yes | no | no | no |
| `SC3018` | `i++` in arithmetic | yes | yes | yes | no | no |
| `SC3020` | `&>` | yes | yes | no | no | no |
| `SC3024` | `+=` | yes | yes | yes | no | no |
| `SC3028` | `RANDOM` | yes | yes | yes | no | no |
| `SC3030` | arrays | yes | yes | yes | no | no |
| `SC3037` | `echo -n` | yes | no | no | no | no |
| `SC3043` | `local` | yes | no | no | no | no |
| `SC3045` | `read -n` | yes | yes | yes | no | no |
| `SC3054` | `${a[@]}` | yes | yes | yes | no | no |
| `SC3057` | `${x:1:1}` | yes | yes | no | no | no |
| `SC3060` | `${x/a/b}` | yes | yes | no | no | no |

That makes 16 for `sh`, 14 for `dash`, 8 for `busybox`, and 0 for `ksh` and `bash`.
The repairs are the repaired fixtures: `[ a = a ]`, `printf '%s' hi`, `set -- x y`, `echo hi >/dev/null 2>&1`, a name prefix instead of `local`, and `cut`, `sed` or `awk` for string slicing and replacement.
`SC3014` is the textbook case of "the shell accepts it, the standard does not": the wiki says "`sh` and `dash` only supports `=` for equality comparison" (wiki SC3014), and the lab's `dialect` probe shows the same split at runtime.
A file-wide `# shellcheck disable=SC3000-SC4000` is the sanctioned way to say "I target shells that have these" (wiki SC3014, SC3043).

### Family 8: legacy style and read semantics (3 codes)

| Code | Sev | Fires on | Repair | Explained in |
|---|---|---|---|---|
| `SC2006` | style | `` x=`date` `` | `x=$(date)` | [[Command-Substitution]] |
| `SC2162` | info | `read line` | `read -r line` | [[The-read-Builtin]] |
| `SC2009` | info | `ps aux \| grep foo` | `pgrep foo` | [[Four-Userlands-GNU-BSD-BusyBox-uutils]] |

### Optional checks (9 codes)

Optional checks are off by default and exist only when named with `-o NAME`, an `enable=NAME` line in `.shellcheckrc`, or an `enable` directive (wiki Optional, "Enabling an optional check").
The wiki calls them "generally subjective or stylistic".
The lab measures both halves: each of these 9 codes is absent from a default run of its bad fixture, and present with its check enabled.

| Code | Sev | Check name | Fires on | Repair |
|---|---|---|---|---|
| `SC2002` | style | `useless-use-of-cat` | `cat f \| wc -l` | `wc -l < f` |
| `SC2248` | style | `quote-safe-variables` | `x=1; echo $x` | `echo "$x"` |
| `SC2249` | info | `add-default-case` | `case` with no `*)` | add `*) ... ;;` |
| `SC2250` | style | `require-variable-braces` | `"$x"` | `"${x}"` |
| `SC2292` | style | `require-double-brackets` | `[ -f x ]` | `[[ -f x ]]` |
| `SC2230` | info | `deprecate-which` | `which ls` | `command -v ls` |
| `SC2310` | info | `check-set-e-suppressed` | `if f; then` under `set -e` | call `f` on its own line |
| `SC2311` | info | `check-set-e-suppressed` | `x=$(f)` under `set -e` | `shopt -s inherit_errexit` |
| `SC2312` | info | `check-extra-masked-returns` | `x=$(false)$(true)` | assign each substitution on its own line |

The vault's lab configuration enables `add-default-case`, `check-extra-masked-returns`, `check-set-e-suppressed`, `quote-safe-variables` and others, which is why the labs carry `disable=SC2086,SC2248` pairs for deliberate unquoted expansions.
SC2002 stopped being on by default in 0.11.0: the v0.11.0 changelog entry says "SC2002 about Useless Use Of Cat is now disabled by default" (CHANGELOG.md; [[ShellCheck-Warning-Families]] cites the wiki for the same fact).
Master carries changes that 0.11.0 does not: the CHANGELOG "Git" section lists, for example, "SC2312: `cmd || echo ..` is now considered handling failure" and a new optional SC2338, so a pinned version decides what an index row means (CHANGELOG.md, fetched 2026-11).

### How to use the index in a review

1. Take the code from the finding and find its family; that names the shell rule.
2. Check the severity, then ask the family's question: what would the shell do with the worst value this variable can hold?
3. Reproduce the runtime half when the rule differs by shell (the probes below), because ShellCheck models five dialects (`-s` takes `sh`, `bash`, `dash`, `ksh` and `busybox`, shellcheck.1.md) and the machine that runs your script may be a sixth.
4. Repair at the root; if you suppress, scope it to the command and write why.
5. Gate on the whole range (`-S style`, the default) for new code, and baseline old code rather than raising the floor.

## Numbers and limits

| Quantity | Value | Source |
|---|---|---|
| Codes in this index | 83 rows, 9 families | lab, `index.tsv` (test 2) |
| Severity split of the 83 | error 9, warning 43, info 24, style 7 | lab, measured with ShellCheck 0.11.0 (test 12) |
| Families spanning several severities | quoting spans error, warning, info; status spans warning, info, style | lab (test 12) |
| SC3xxx rows | 16, all `warning` | lab (tests 9 and 13) |
| SC3xxx findings by dialect on the 16 fixtures | sh 16, dash 14, busybox 8, ksh 0, bash 0 | lab, `-s DIALECT`, 0.11.0 (test 13) |
| Optional rows | 9, all absent from a default run | lab (test 11) |
| Severity levels | 4, default floor `style` | man page, `-S` |
| Exit codes | 0 clean, 1 findings, 2 unprocessed, 3 bad syntax, 4 bad options | man page, RETURN VALUES |
| `disable=` range end | exclusive: `SC3000-SC4000` covers SC3000 to SC3999 | man page, DIRECTIVES |
| SC2039 retirement | removed in v0.7.2, 2021-04-19 | wiki SC2039 |
| Last pipeline stage keeps its variable | zsh native, ksh93u+ and ksh93u+m yes; bash, dash, `zsh --emulate sh`, mksh, yash, posh and BusyBox ash no | lab, macOS arm64 and the Debian and Alpine matrix images (test 15) |
| `x%sy` as a printf format | 2 characters, against 4 with `%s` | lab, measured in bash, dash, zsh, ksh93u+ (test 16) |
| Backslash-t in a printf format | 3 characters (a tab), against 4 | lab (test 16) |
| `"$d/"*` with empty `d` | a pattern rooted at `/`, with matches | lab (test 17) |
| `ls` on a name containing a newline | 3 lines, against 2 glob names; BusyBox `ls` 2 lines (`a?b`) | lab, macOS and GNU coreutils 9.7 `ls`, BusyBox 1.37.0 `ls` (test 19) |
| `tr a b <f >f` | 0 bytes left, against 4 with a temporary file | lab (test 20) |
| Lab size and time | 23 bats tests, 14 to 15 s on the authoring host (bash 5.3.15, macOS arm64) | two runs, as of 2026-11 |

Everything marked lab was measured on macOS (Darwin 27.3.0, arm64) with ShellCheck 0.11.0, and the 9 runtime probe tests were also run under every shell of the Debian 13 and Alpine 3.22 matrix images (as of 2026-11).

## Portability

The ShellCheck rows of this index are shell-independent: the tool judges the text, so the same findings appear wherever ShellCheck 0.11.0 runs.
The runtime rows are what differ, and the table shows what the lab asserts per shell.
"Lab" means a per-shell arm of the lab asserts the cell and it passed on the authoring host; "matrix" means a per-shell arm asserts it and it passed under that shell in the Debian 13 or Alpine 3.22 shell-matrix image (as of 2026-11).
For mksh, yash and posh the lab accepts either pipeline result, because XCU 2.13 allows both, as long as the variable and the loop sum agree; the cell gives the result measured.

| Shell | Last pipeline stage keeps variables (SC2030) | `[[ ]]` (SC3010) | `local` (SC3043) | `==` in `[` (SC3014) | `${x:1:1}` (SC3057) | `<<<` (SC3011) | `echo -n` (SC3037) |
|---|---|---|---|---|---|---|---|
| POSIX sh | no, any stage may or may not (XCU 2.13) | undefined | undefined | undefined | undefined | undefined | undefined (XCU echo) |
| macOS bash 3.2.57 | no (lab) | yes (lab) | yes (lab) | yes (lab) | yes (lab) | yes (lab) | yes (lab) |
| bash 5.3.15 | no (lab) | yes (lab) | yes (lab) | yes (lab) | yes (lab) | yes (lab) | yes (lab) |
| zsh 5.9.2 native | yes (lab) | yes (lab) | yes (lab) | no (lab) | yes (lab) | yes (lab) | yes (lab) |
| `zsh --emulate sh` | no (lab) | yes (lab) | yes (lab) | yes (lab) | yes (lab) | yes (lab) | yes (lab) |
| dash 0.5.13.5 and 0.5.12 | no (lab, matrix) | no (lab, matrix; see below for Alpine) | yes (lab, matrix) | no (lab, matrix) | no (lab, matrix) | no (lab, matrix) | yes (lab, matrix) |
| ksh93u+ 2012 | yes (lab) | yes (lab) | no (lab) | yes (lab) | yes (lab) | yes (lab) | yes (lab) |
| ksh93u+m 1.0.10 | yes (matrix) | yes (matrix) | no (matrix) | yes (matrix) | yes (matrix) | yes (matrix) | yes (matrix) |
| mksh R59 | no (measured, matrix) | yes (matrix) | yes (matrix) | yes (matrix) | yes (matrix) | yes (matrix) | yes (matrix) |
| yash 2.58.1 | no (measured, matrix) | yes (matrix) | yes (matrix) | yes (matrix) | no (matrix) | yes (matrix) | no, prints `-n` (matrix) |
| posh 0.14.1 | no (measured, matrix) | no (matrix) | yes (matrix) | no (matrix) | no (matrix) | no (matrix) | yes (matrix) |
| BusyBox ash 1.37.0 | no (matrix, wiki SC2031 lists Ash) | yes (matrix) | yes (matrix) | yes (matrix) | yes (matrix) | no (matrix) | yes (matrix) |

dash 0.5.13.5 is the Homebrew build on the authoring host; the shell matrix uses dash 0.5.12, and the one construct known to differ between them is `$'...'`, which 0.5.13.5 accepts and 0.5.12 does not (the matrix records that dash 0.5.12 and posh lack it), so the lab asserts `ansi-c` for dash via `lab_dash_lineage`.
On Alpine, `[[ a = a ]]` succeeds in dash, because BusyBox installs a `[[` applet as `/usr/bin/[[` and dash runs it as an external `test`; a dash script that uses `[[ ]]` therefore runs on Alpine and fails on Debian, and the lab asserts dash's `[[` failure only when no external `[[` is on `PATH`.
Native zsh rejects `==` in `[`, and `zsh --emulate sh` accepts it; both are lab measurements and neither is a documented guarantee.
Neither ksh93u+ 2012 nor ksh93u+m 1.0.10 has `local` (ksh93 spells it `typeset`), while dash, posh, mksh, yash and BusyBox ash all accept it.
yash 2.58.1 printed `-n hi` for `echo -n hi` with `ECHO_STYLE` unset.
The BusyBox column of ShellCheck's dialect matrix agrees with the runtime: SC3010, SC3014 and SC3057 are silent for `busybox` and BusyBox ash accepts those constructs, while SC3011, SC3024 and SC3009 fire for `busybox` and BusyBox ash rejects `<<<`, `+=` and brace expansion (test 23, matrix).

Utilities used by the probes, and what is known about each implementation:

| Utility | Behavior the index relies on | Implementations |
|---|---|---|
| `ls` | writes a newline in a name as a newline when its output is not a terminal (SC2012), except BusyBox | macOS `ls` (lab) and GNU coreutils 9.7 `ls` (matrix): 3 lines; BusyBox 1.37.0 `ls` (matrix): `a?b`, 2 lines, because every name goes through `printable_string2` and there is no `-q` option at all; POSIX allows `-q` as the default for terminals (ls, RATIONALE); uutils `ls` (source reading, as of 2026-11): `show_control` is true and the quoting style is `Literal` when stdout is not a terminal, so a newline in a name is written as a newline (`config.rs` in `src/uu/ls`) |
| `find` | `-maxdepth` is used by the SC2012 repair fixture | not on the POSIX.1-2024 `find` page; macOS `find`, GNU findutils 4.10.0 and BusyBox 1.37.0 `find` accept it (run once by hand); uutils findutils (source reading, as of 2026-11): `-maxdepth` is in the predicate table (`src/find/matchers/mod.rs`) |
| `tr`, `wc`, `mv` | the truncation probe uses only POSIX options | macOS (lab), GNU coreutils and BusyBox (matrix) |
| `printf` (builtin) | the SC2059 probe uses `%s` and a backslash-t only | bash, dash, zsh, ksh93u+ (lab); ksh93u+m, mksh, yash, posh, BusyBox ash (matrix) |
| ShellCheck | 0.11.0 pinned by the gate and CI | `brew install shellcheck`; both the Debian 13 and Alpine 3.22 matrix images carry their packaged 0.10.0, and the lab fails loudly if ShellCheck is missing |

## Worked example

The lab is [lab](../labs/27-shellcheck-warning-index/).
The index is data: `index.tsv` has one row per code (code, family, optional check, severity), `fixtures.sh` prints the bad and the repaired script for a code, and `scan.sh` asks the real ShellCheck about a row.

Simplified excerpt of the fixtures, three of the 166 case arms:

```sh
SC2155.bad) emit '#!/bin/bash' 'export x=$(date)' ;;
SC2155.fix) emit '#!/bin/bash' 'x=$(date)' 'export x' ;;
SC2030.bad) emit '#!/bin/bash' 'echo x | read -r v' 'echo "$v"' ;;
```

Simplified excerpt of how `scan.sh` turns a row into numbers: it writes both fixtures, runs `shellcheck --norc -f json1` on each (adding `-o NAME` for an optional row), and counts the findings whose `"code":N,` matches.

```sh
bad=$(check "$optional" - "$dir/bad.sh")
fix=$(check "$optional" - "$dir/fix.sh")
nbad=$(hits "$bad" "$code")
sev=$(level "$bad" "$code")
```

Expected output, captured from the lab on the authoring host (ShellCheck 0.11.0, macOS arm64):

```console
$ scan.sh row SC2155
code=SC2155
family=status
bad=1
fix=0
severity=warning
$ scan.sh row SC2181
code=SC2181
family=status
bad=1
fix=0
severity=style
$ scan.sh default SC2002
code=SC2002
bad=0
$ scan.sh as SC3043 sh
code=SC3043
dialect=sh
bad=1
$ scan.sh as SC3043 dash
code=SC3043
dialect=dash
bad=0
```

The runtime half runs under the shell under test.
This is `probe.sh pipeline` as bash 5.3.15 printed it, followed by the two lines that differ in ksh93u+ 2012:

```console
$ bash probe.sh pipeline
pipe-var=unset
pipe-loop-sum=0
redirect-loop-sum=6
subshell-var=1
cmdsubst-var=1
$ ksh probe.sh pipeline | head -2
pipe-var=x
pipe-loop-sum=6
```

The bats file runs 23 tests: the version check, 9 family scans (one per family, 83 rows in all), the dialect matrix, the optional-check default, the severity split, the error paths, and 9 runtime probes (`pipeline`, `printfmt`, `emptyglob`, `embedded`, `lsnewline`, `truncate`, `testargs`, `redirect`, `dialect`).
On the authoring host all 23 passed under `LAB_SHELL=bash` (bash 5.3.15) in about 15 seconds.
The 9 runtime probe tests also passed under bash 3.2.57, dash 0.5.13.5, native zsh, `zsh --emulate sh` and ksh93u+ on the host, and under every shell of the Debian 13 and Alpine 3.22 matrix images (bash, dash, ksh93u+m, mksh, yash, posh, BusyBox ash) (as of 2026-11).
The first test asserts which ShellCheck is installed: the pinned 0.11.0, the 0.10.0 that Debian 13 packages, or none, as in the Alpine image, where the 10 tests that run ShellCheck skip with that reason and the matrix counts them as skipped; any other version fails, because nobody has measured its findings.
Under Debian's 0.10.0 all 23 pass with three measured differences, each asserted as such (matrix, 2026-12-03):
`SC2329` does not exist yet, and the never-called function of its bad fixture draws `SC2317` instead;
`SC2002` is still on by default, as the 0.11.0 changelog line quoted above implies;
and `SC3003` fires for `-s busybox`, with the dash message `In dash, $'..' is not supported`, so the busybox column of the dialect matrix counts 9, not 8.

## Pitfalls

> [!warning] A severity floor hides the common bugs
> Trigger: a CI step runs `shellcheck -S warning`.
> Symptom: `SC2086` (info), `SC2012` (info), `SC2162` (info), `SC2181` (style) and `SC2006` (style) never print, and the unquoted-expansion class that deletes the wrong files passes the gate.
> Fix: gate at the default floor for new code and keep a baseline for old code (shellcheck.1.md, `-S`; lab severity column).

> [!warning] Scanning as the wrong dialect silences the whole SC3xxx range
> Trigger: a script runs under `/bin/sh` but starts with `#!/bin/bash`, or CI passes `-s bash`.
> Symptom: not one of the 16 SC3xxx codes appears, because `checkBashisms` runs only for `sh`, `dash` and `busybox` (ShellSupport.hs, master, fetched 2026-11), and the script fails on Debian or Alpine, where `sh` is dash or BusyBox ash.
> Fix: make the shebang name the shell that runs the file, and test it under that shell ([[Cross-Shell-CI-Matrices]]).

> [!warning] A directive scoped too wide hides real findings
> Trigger: `# shellcheck disable=SC2329` at the top of a file because one function is called only from a trap.
> Symptom: a genuinely dead function elsewhere in the file is never reported.
> Fix: put the directive on the one function, with the reason; the man page states that a directive applies to the following command, and only file-wide when it precedes the first command (shellcheck.1.md, DIRECTIVES).

> [!warning] An empty variable in front of a glob in a delete
> Trigger: `rm -rf "$STEAMROOT/"*` with `STEAMROOT` unset or empty, which is `SC2115`.
> Symptom: the pattern becomes `/*`; the SC2115 wiki links the report titled `Moved ~/.local/share/steam. Ran steam. It deleted everything on system owned by user` (ValveSoftware/steam-for-linux issue 3671, opened 2015-01-14) as the case where this ended in deleting everything the user owned.
> Fix: `rm -rf "${STEAMROOT:?}/"*`; POSIX says the `:?` expansion writes a message and "the shell exits with a non-zero exit status", but "an interactive shell need not exit" (POSIX.1-2024 XCU 2.6.2), so in an interactive session confirm the guard in a subshell first ([[Safe-rm-and-Destructive-Operations]]).

> [!warning] A repair that changes behavior
> Trigger: rewriting `A && B || C` as `if A; then B; else C; fi` to clear `SC2015`.
> Symptom: `C` used to run when `B` failed, and now it does not; the warning exists because the old form was not if-then-else, and the new form is.
> Fix: decide which behavior you wanted before you rewrite; the lab's `SC2015` row repairs it to the explicit `if`.

> [!warning] Quoting a value that was meant to split
> Trigger: `ls $v` where `v` holds `-l -a`, silenced by quoting.
> Symptom: `SC2089` and `SC2090` say the quotes inside the variable are literal; quoting `"$v"` passes one argument `-l -a` and `ls` fails.
> Fix: keep the words in an array, `v=(-l -a)`, and expand `"${v[@]}"`; in POSIX sh use `set --` and `"$@"`.

> [!warning] Trusting the last-stage rule across shells
> Trigger: `cmd | read -r v` works in a developer's zsh or ksh93 and is shipped as `#!/bin/sh`.
> Symptom: dash and bash run the `read` in a subshell, so `v` is unset afterwards (lab: `pipe-var=unset`), and `SC2030` is the only warning.
> Fix: read from a redirection or a here-document, which keeps the loop in the current shell in every shell the lab ran (`redirect-loop-sum=6`).

> [!warning] Rewriting a find to a non-portable option
> Trigger: following `SC2012` to `find . -maxdepth 1`.
> Symptom: the option is absent from the POSIX.1-2024 `find` page, so a strict userland may reject it.
> Fix: use `for f in ./*` with a test for the name you want; the `./` keeps a leading `-` from becoming an option ([[Argument-Injection-and-Double-Dash]]).

## Security and robustness

Several families are injection classes with a static signature.
`SC2086`, `SC2046`, `SC2048`, `SC2068` and `SC2145` are the argument-splitting forms of [[Command-Injection]] and [[Argument-Injection-and-Double-Dash]]; `SC2035` is the one where a file named like an option becomes an option.
`SC2294` and `SC2091` are `eval`-shaped: ShellCheck cannot know what a string holds, so it flags the construct ([[eval-and-sh-c]]).
`SC2029` is a client-side expansion in a command whose text the remote shell parses again, and `SC2064` is the same double parse in a `trap`.
`SC2024` is a privilege confusion: the redirection runs with the caller's rights, so the common failure is a permission error, and the dangerous "fix" is `sudo sh -c "... $var ..."`, which reintroduces `SC2029`'s double parse ([[sudo-and-sudoers]]).

ShellCheck also reads untrusted input.
The man page says following `source` is off by default because of "ShellCheck's origin as a remote service for checking untrusted scripts", so enabling `-x` or `external-sources=true` on a checkout you did not write lets that checkout choose which files the tool opens (shellcheck.1.md, `external-sources`).
Pin the version in CI: a finding set is a function of the release (the lab asserts 0.11.0, and master already differs), and a green gate on a newer or older release says something different.
A clean run is evidence about the checks that exist for the dialect you named, and nothing more.

## The principal's view

The decision is where ShellCheck sits in the pipeline and what it is allowed to block.
The staff-plus answer is: run it at the default floor on every change, treat each code as a family question and not a style point, require a reason on every suppression, pin the version, and keep the dialect honest with a test that runs the script under the shell it ships on.
The trade-off is cost against signal: the default floor produces `info` and `style` findings that some teams call noise, and the only defense is a baseline file and a short review rule, because raising the floor removes the unquoted-expansion class first.

Use a different tool when the finding is about behavior, not text.
A pipeline that must be proven correct across shells needs a matrix ([[Cross-Shell-CI-Matrices]]), a function with branching business logic needs a test ([[Reviewing-Shell-at-Staff-Level]]), and a script that parses structured data or needs a type system belongs in a language that has one.
ShellCheck covers 5 dialects, and the lab's runtime rows show how much of the remaining distance a shell like zsh or posh can add: it is a lint for the common bugs, not a model of the machine.

## Interview questions

> [!question] L5: What do the three ranges SC1xxx, SC2xxx and SC3xxx tell you?
>
> > [!success]- Answer
> > SC1xxx comes from the parser: syntax it rejects, source following, carriage returns, shebangs.
> > SC2xxx comes from the analyzer, including the dataflow checks.
> > SC3xxx comes from the dialect table and exists only for `sh`, `dash` and `busybox`.
> >
> > Follow-up: why is a script scanned with `-s bash` never given an SC3xxx code?

> [!question] L5: Why is `[ -n $x ]` true when `x` is empty?
>
> > [!success]- Answer
> > The unquoted empty expansion vanishes, leaving `[ -n ]`.
> > A one-operand test is true when the operand is a non-null string, and `-n` is one.
> > The lab measures status 0 for the unquoted form and 1 for `[ -n "$x" ]`, and ShellCheck reports it as `SC2070` at `error`.
> >
> > Follow-up: what does native zsh do with the same line, and why?

> [!question] L5: Predict the output of this script under bash, dash and ksh93.
>
> ```sh
> printf 'x\n' | read -r v
> echo "${v-unset}"
> ```
>
> > [!success]- Answer
> > bash and dash print `unset`, and ksh93 prints `x`.
> > POSIX.1-2024 XCU 2.13 says each pipeline command is in a subshell environment but allows any or all to run in the current one.
> > ksh93 and native zsh run the last stage in the current shell; bash, dash and `zsh --emulate sh` do not.
> >
> > Follow-up: which ShellCheck codes does this draw, and what is the portable repair?

> [!question] L6: ShellCheck says `SC2181` is `style` and your colleague says `info`.
>
> > [!success]- Answer
> > In 0.11.0 the json1 `level` is `style`, the call site is `style id 2181`, and `-S info` hides it.
> > The `gcc` formatter prints both `info` and `style` as `note`, which makes the two look alike.
> > Read the level from json1, or raise `-S` one step at a time.
> >
> > Follow-up: what does that do to a gate set to `-S warning`?

> [!question] L6: Why does a plain `export x=$(false)` not stop a `set -e` script, and what does ShellCheck call it?
>
> > [!success]- Answer
> > With a command name, `export`, the status is the command's, and the command substitution's status is dropped.
> > ShellCheck reports it as `SC2155` at `warning`.
> > The repair is `x=$(false)` on one line and `export x` on the next, so the assignment keeps the substitution's status.
> >
> > Follow-up: what status does `x="$(true)/$(false)"` have, and what does `SC2312` add?

> [!question] L6: Debug this script and name the codes.
>
> ```sh
> #!/bin/sh
> cd "$1"
> rm -rf "$2"/*
> printf "removed $3\n"
> for f in $(ls); do echo $f; done
> ```
>
> > [!success]- Answer
> > `SC2164`: a failed `cd` leaves the script in the wrong directory, so write `cd "$1" || exit 1`.
> > `SC2115`: an empty `$2` makes the pattern `/*`, so write `"${2:?}"/*`.
> > `SC2059`: `$3` becomes the format, so write `printf 'removed %s\n' "$3"`.
> > `SC2045` and `SC2086`: `ls` output is split and globbed, so write `for f in ./*` and `echo "$f"`.
> >
> > Follow-up: which of these are `error`, and which are `info` or `style`?

> [!question] L6: How would you prove that `SC2094` is a real bug and not a style point?
>
> > [!success]- Answer
> > Run `tr a b <f >f` on a four-byte file and read the size afterwards.
> > The shell opens and truncates `f` for the redirection before `tr` runs, so the lab measures 0 bytes.
> > The repair writes `f.new` and then `mv`s it over `f`, which leaves 4 bytes holding `bbc`.
> >
> > Follow-up: what does the same ordering do to `sudo cmd > file` (`SC2024`)?

> [!question] L7+: Design the ShellCheck policy for a repository of 400 scripts that ship on Debian, Alpine and macOS.
>
> > [!success]- Answer
> > Pin the ShellCheck release, because findings change between releases and master already differs from 0.11.0.
> > Require a shebang that names the shipped shell, and scan under that dialect; scan portable scripts as `sh`, since `sh` is POSIX and not the system's.
> > Gate on the default floor for changed files, baseline the rest, and require a reason on every `disable`.
> > Run a shell matrix for the families ShellCheck cannot model, such as the last-stage rule and posh or yash behavior.
> >
> > Follow-up: what would make you enable an optional check such as `SC2312` across the repository?

> [!question] L7+: A `disable=SC3043` is proposed for a whole repository because every real `sh` has `local`. Argue both sides.
>
> > [!success]- Answer
> > For: dash and BusyBox ash accept `local`, and ShellCheck itself exempts them as a special case "so commonly accepted".
> > Against: POSIX does not define `local`, the lab found both ksh93u+ 2012 and ksh93u+m 1.0.10 without it (posh, mksh and yash do have it), and the target list is a promise that the next port to a ksh93 will break.
> > The decision is the target list: write it down, and let the directive scope follow it.
> >
> > Follow-up: how would you test the claim "every shell we ship on has `local`"?

## Related

Prerequisites: [[Signals-Exit-Codes-and-Limits]]

Next: [[Expansion-and-Redirection-Cheat-Sheet]]

See also: [[ShellCheck-Warning-Families]], [[ShellCheck-Internals]], [[Shell-Feature-Portability-Map]], [[Userland-Differences-Map]], [[Shell-and-Unix-Glossary]], [[Incident-One-Liner-Cookbook]], [[Shell-Reading-List]], [[Shell-Mastery-Study-Plan]], [[sed-awk-and-jq-Quick-Reference]], [[Field-Splitting-and-IFS]], [[errexit-Semantics-and-Exceptions]], [[Dash-and-Bashisms]], [[Cross-Shell-CI-Matrices]], [[Reviewing-Shell-at-Staff-Level]], [[shfmt]]

## Further reading

- ShellCheck manual page (shellcheck.1.md): the authority for severities, `-s`, `-S`, directives, exit codes and `external-sources`.
- ShellCheck CHANGELOG.md: the release-by-release record of which codes changed, which is how to date a finding.
- `src/ShellCheck/Analytics.hs` and `src/ShellCheck/Checks/ShellSupport.hs`: where the severity literal and the `ForShell [Sh, Dash, BusyboxSh]` gate live.
- ShellCheck wiki, "Optional": the list and the rationale for checks that are off by default.
- ShellCheck wiki pages SC2031, SC2115, SC2012, SC2166, SC2024, SC2094, SC3014 and SC3043: the per-code rationale, with the pipeline-shell table on SC2031.
- POSIX.1-2024 XCU chapter 2 (Shell Command Language): 2.5.2 special parameters, 2.6.2 parameter expansion, 2.6.5 field splitting, 2.6.6 pathname expansion, 2.9.1.3 and 2.9.1.4 simple commands, 2.13 execution environment.
- POSIX.1-2024 `printf`, `test`, `ls` and `find` utility pages: the format-reuse and null-argument rules, the removed `-a` and `-o` primaries (Defect 1330), `-q`, and the absence of `-maxdepth`.
- ValveSoftware/steam-for-linux issue 3671: the original report behind the `SC2115` wiki page.
