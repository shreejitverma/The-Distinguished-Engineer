---
type: concept
track: [sde, distinguished, low-latency]
level:
status: solid
last_reviewed:
sources:
  - "https://pubs.opengroup.org/onlinepubs/9799919799/utilities/V3_chap02.html"
  - "https://ftp.gnu.org/gnu/bash/bash-5.3.tar.gz"
  - "https://git.kernel.org/pub/scm/utils/dash/dash.git/plain/src/arith_yacc.h"
  - "https://raw.githubusercontent.com/MirBSD/mksh/master/mksh.1"
  - "https://magicant.github.io/yash/doc/params.html"
  - "https://google.github.io/styleguide/shellguide.html"
  - "https://mywiki.wooledge.org/BashFAQ/105"
  - "https://github.com/ValveSoftware/steam-for-linux/issues/3671"
  - "https://services.nvd.nist.gov/rest/json/cves/2.0?cveId=CVE-2014-6271"
  - "https://mirrors.kernel.org/gnu/bash/bash-5.3.tar.gz"
  - "https://magicant.github.io/yash/doc/expand.html"
  - "https://api.github.com/repos/ValveSoftware/steam-for-linux/issues/3671/comments"
---

# When to Stop Writing Shell

> [!summary] Claim
> Shell is the right language for connecting programs and the wrong one the moment a script needs a data type the shell does not have, an error model it cannot give, or a process per input record - and each of those is a measurable tripwire, not a matter of taste.

Part of [Performance of Shell Programs](README.md) in [Shell and Unix Engineering](../README.md).

## TL;DR

- Mechanism: a shell has one data type (a string without NUL), integer-only arithmetic of unspecified width, and a process boundary behind every external command, so every limit below is structural, not a tuning problem.
- Rule: stay in shell while the script only orchestrates programs and its cost does not grow with input size; replace one stage when a tripwire fires inside it; rewrite the program when several fire or when it processes untrusted input.
- Trap: rewriting too much or too early, because a Python start costs about 17 ms against about 1.2 ms for a tiny program (measured here, as of 2026-11), and a rewrite that still starts one process per record keeps the whole cost it was meant to remove.
- Portability fact: the limits are not even the same everywhere - a NUL survives a variable in zsh only among the shells measured, `$((2147483647 + 1))` is negative in mksh only, and decimals work only in zsh, ksh93, and yash outside its POSIXly-correct mode (all measured or documented below).
- When not to use it: do not move a short, linear script that calls other programs to a "real" language; Google's own guide still calls shell acceptable there (as of 2026-11).

## Mental model

```mermaid
flowchart TD
  A["Script works,<br/>mostly calls programs"] --> B{"Structural tripwire<br/>in one stage?<br/>NUL, decimals, nesting,<br/>quoted formats, error model"}
  B -- yes --> R["Replace that stage with a<br/>parser or program called once<br/>(awk, jq, helper binary)"]
  B -- no --> C{"Process count<br/>grows with input?"}
  C -- yes --> D["Move the loop into one<br/>single-pass tool"]
  C -- no --> E{"Over about 100 lines,<br/>or untrusted input,<br/>or needs unit tests?"}
  D --> E
  R --> E
  E -- yes --> F["Rewrite the program;<br/>keep a thin shell launcher"]
  E -- no --> G["Stay in shell"]
```

The decision is a ladder, not a switch.
A tripwire in one stage (the left branch) is fixed by replacing only that stage with a program that runs once, which also removes the per-record process cost when the stage was a loop.
A process count that grows with input (the middle branch) is fixed the same way, by pushing the loop into one tool, and both fixes flow into the last test, which looks at the whole script.
Only when the script as a whole is large, handles untrusted input, or must be unit-tested does the answer become a rewrite, and even then the shell survives as the launcher that sets up the environment and `exec`s the real program.

## How it works

### What a shell is built to do

A POSIX shell is a command interpreter: it expands words, then forks and execs programs wired together with descriptors (POSIX.1-2024 XCU 2.9.1 Simple Commands, 2.9.2 Pipelines).
The language has strings, a small set of special parameters, and one exit status per command.
Everything else in the language is a convenience built on those: arithmetic is an expansion (XCU 2.6.4), not a type, and a "variable" is an entry in the shell execution environment (XCU 2.13).
The execution environment is copied into every subshell and every `$(...)`, and changes made in the copy do not return to the parent (XCU 2.6.3 says command substitution runs "in a subshell environment").
That design is why shell is superb at gluing existing programs and why the limits below are fixed: they come from the data model, not from a missing feature.
The cost model that makes process creation the dominant expense is in [[Shell-Cost-Model]], and the avoidance techniques are in [[Fork-Avoidance]]; this note starts where those end and asks when to stop.

### Structural tripwires (correctness)

A structural tripwire means the shell cannot represent the data or the failure, so no amount of care makes the script correct.
Each item is proven by the [lab](../labs/16-when-to-stop-writing-shell/).

1. **A string cannot hold NUL.**
   POSIX says "If the output contains any null bytes, the behavior is unspecified" for command substitution (POSIX.1-2024 XCU 2.6.3).
   In bash 5.3 `read_comsub` in `subst.c` skips each zero byte and prints "command substitution: ignored null byte in input" once (bash-5.3 subst.c, `read_comsub`).
   Measured: bash 5.3.15 and macOS bash 3.2 and dash keep 2 of the 3 bytes of `a NUL b`, macOS ksh93u+ keeps 1, zsh keeps 3.
   The same 3 bytes pass through a pipe intact in every shell, so the fix is to keep binary data in files and pipes and let a program process it.
2. **Command substitution strips every trailing newline.**
   POSIX: "if the output ends with one or more bytes that have the encoded value of a <newline> character, they shall not be included" (XCU 2.6.3).
   A 4-byte payload `a` plus three newlines becomes 1 byte in every shell measured, so `x=$(cat file)` cannot round-trip a file.
3. **Arithmetic is integer, of unspecified width, with no overflow check.**
   POSIX requires only signed long arithmetic and lets an implementation use a wider integer or a floating type (XCU 2.6.4).
   bash documents "All arithmetic is done as intmax_t integers with no checking for overflow" (bash-5.3 expr.c, header comment), dash's evaluator value is an `intmax_t` (dash `arith_yacc.h`, `union yystype`), and mksh documents 32-bit `mksh_ari_t` arithmetic "defying POSIX" on 64-bit systems (mksh.1, "Arithmetic expressions" and "CAVEATS").
   Measured: `9223372036854775807 + 1` wraps to `-9223372036854775808` in bash, dash, and zsh, and saturates to `9223372036854775807` in macOS ksh93u+; only ksh93u+m 1.0.10 (Debian matrix image) prints the true `9223372036854775808`, because it carries an integer overflow into its long double arithmetic.
   Decimals are rejected in bash and dash (`3 / 2.0` is a syntax error) and accepted in zsh and ksh93u+ (1.5).
   yash also accepts them: its manual says an expression may be "a floating-point number (of the double type in C)", and "In the POSIXly-correct mode, you can use integers only" (yash manual, "Arithmetic expansion").
4. **Arrays are flat, and POSIX has none.**
   Chapter 2 of XCU defines no array variable beyond the positional parameters, and treats array assignment as a shell extension (the `export` and `readonly` rationale in XCU 2.15).
   bash, zsh, ksh93, mksh (`set -A` and `foo=(a b c)`, mksh.1), and yash (yash params documentation, "Arrays") have indexed arrays; dash does not (measured: `a=(1 2 3)` is a syntax error), and none of them nests.
   A map of lists, a record, or a graph has to be encoded in strings, which is where quoting bugs begin.
5. **There is no parser for quoted formats.**
   `IFS=, read -r a b c` on the line `1,"x,y",3` yields `a=<1> b=<"x> c=<y",3>` in every shell measured, because field splitting knows delimiters but not quotes (see [[Field-Splitting-and-IFS]] and [[The-read-Builtin]]).
   CSV with quotes, JSON, XML, and YAML need a real parser, which means a program such as `jq`, Miller, or a library, called once.
6. **`set -e` is not an error model.**
   POSIX lists the exceptions: failure of a pipeline stage or of a command substitution does not exit, `-e` is ignored in an `if`, `while`, `until`, or `elif` condition, in a `!` pipeline, and in any non-last command of an AND-OR list (POSIX.1-2024 XCU 2.15, `set -e`).
   The lab shows `false` inside a function called from `if` continuing past the failure, `false && true` continuing, and `false | cat` continuing in all six shells run here.
   The failing `( false; ... )` subshell at the end of the probe does stop the script everywhere except upstream bash 3.2.57 built on Linux, where the subshell stops at `false` but the parent ignores its status and continues (measured in the Alpine matrix image, 2026-12-06; Apple's bash 3.2.57 exits like every later bash).
   The Wooledge wiki's BashFAQ/105 catalogs how the same script changes behavior when a function is moved into a condition; [[errexit-Semantics-and-Exceptions]] covers the mechanism and [[Error-Handling-Patterns]] the workarounds.
   When the script's correctness depends on a precise failure policy, a language with exceptions or typed results states that policy in the code instead of in an option.
7. **State lives in the process tree.**
   A variable set in `$(...)` is gone when the substitution ends, and so is one set in a pipeline stage that runs in a subshell (XCU 2.13).
   POSIX lets "any or all commands in a pipeline" run in the current environment as an extension (XCU 2.13), and the shells differ: measured here, `echo x | read v` leaves `v` set to `x` in zsh and macOS ksh93u+, which run the last stage in the current shell, and empty in bash.
   Accumulating results across a pipeline portably therefore needs a temporary file or a redesign; see [[Subshells-and-the-Execution-Environment]].

### Economic tripwires (cost)

An economic tripwire means the script is correct but its cost scales with a quantity that should not matter.
The one that decides most cases is the number of processes started per input record, because each external command costs a fork and an exec that the same work in a single process does not pay.
The lab counts it exactly instead of timing it: wrappers for `expr` and `awk` log one line per run and then `exec` the real program, and `count_execs.sh` sums the integers 1 to N three ways.

| Strategy | Source shape | Processes for N = 200 |
|---|---|---|
| One `expr` per record | `s=$("$dir/expr" "$s" + "$v")` | 200 |
| Shell arithmetic | `s=$((s + v))` | 0 |
| One `awk` for the file | `awk '{ s += $1 } END { print s }'` | 1 |

All three print `sum=20100`, so the only difference is the process count, and the first grows linearly with the input while the others do not.
Whether the loop is worth fixing is a measurement question: [[Measuring-with-hyperfine]] covers how to measure it and [[while-read-Loops-versus-Single-Pass-Tools]] covers the replacement.
A principal engineer turns that into a rule: a loop whose body starts a process and whose trip count is bounded only by the input is a bug waiting for a large input.

### Size and complexity tripwires (maintainability)

The Google Shell Style Guide states the rule most often quoted:
"If you are writing a script that is more than 100 lines long, or that uses non-straightforward control flow logic, you should rewrite it in a more structured language now."
The guide adds "Bear in mind that scripts grow", and it also says "If performance matters, use something other than shell" and "If you're mostly calling other utilities and are doing relatively little data manipulation, shell is an acceptable choice for the task" (as of 2026-11).
The 100-line figure is a vendor's heuristic, not a measurement, so treat it as the point where review should ask the question, not as a law.
The number that matters more is how many people can safely change the script, which the guide expresses as whether "the code is easily maintainable by people other than its author".

### Security tripwires

A shell treats data as code at three points: word splitting and globbing of unquoted expansions, `eval` and `sh -c`, and the environment.
The environment was the entry point of CVE-2014-6271: "GNU Bash through 4.3 processes trailing strings after function definitions in the values of environment variables, which allows remote attackers to execute arbitrary code" (NVD, published 2014-09-24; see [[Shellshock]]).
A program that must handle untrusted input should not interpret it through a shell at all, which is the argument for a language with an argument-vector API; the shell-specific attack classes are in [[Command-Injection]] and [[Hostile-Filenames]].

### The replacement ladder

1. Fix the shell: use builtins and parameter expansion instead of a process per operation ([[Fork-Avoidance]]).
2. Replace the stage: one `awk`, `sort`, `jq`, or `join` for the whole input ([[Big-Data-Pipelines]]).
3. Add a helper: a small program in Python, Go, Rust, or C that the script calls once, keeping the shell as glue.
4. Rewrite the program, and keep a thin launcher that sets the environment and `exec`s it.

Move down the ladder only when the step above cannot remove the tripwire.
Before step 3 or 4, freeze the current behavior as golden outputs for representative inputs, because a rewrite without a characterization suite quietly changes behavior the callers relied on.
The numbers that bound steps 3 and 4 are in [[Shell-versus-Python-versus-Compiled-Benchmarks]], and whether the remaining time is spent computing or waiting is in [[IO-Bound-versus-CPU-Bound-Stages]].

## Numbers and limits

| Quantity | Value | Source or lab |
|---|---|---|
| Arithmetic POSIX requires | signed long | POSIX.1-2024 XCU 2.6.4 |
| bash arithmetic type | `intmax_t`, no overflow check | bash-5.3 `expr.c` header comment |
| dash evaluator value type | `intmax_t` | dash `arith_yacc.h`, `union yystype` |
| mksh arithmetic width | 32 bits signed (mksh, not lksh) | mksh.1 (rev 1.551 2026/02/02), fetched 2026-11 |
| `2147483647 + 1` | 2147483648 in bash, dash, zsh, ksh93u+; -2147483648 in mksh | lab test 3 (mksh from its manual; bash, dash, zsh, ksh93u+ measured here) |
| `9223372036854775807 + 1` | -9223372036854775808 in bash, dash, zsh; 9223372036854775807 in macOS ksh93u+ | lab test 4, measured here |
| Bytes kept from `a NUL b` in a variable | 2 (bash, dash), 3 (zsh), 1 (macOS ksh93u+) | lab test 1, measured here |
| Bytes kept from `a` plus 3 newlines in `$(...)` | 1 of 4, every shell run | lab test 2, measured here |
| Processes for 200 records, `expr` per record | 200 | lab test 11 |
| Processes for 200 records, one `awk` | 1 | lab test 13 |
| 2000 records, `expr` per record, bash 5.3.15 | 13.056 s wall, 2000 wrapper runs | one run of `count_execs.sh`, M3 Pro, macOS 27.3; each call starts a wrapper `sh` and then `expr`, so this is not a per-fork cost |
| 2000 records, shell arithmetic | 0.077 s wall, 0 processes | same run |
| 2000 records, one `awk` | 0.087 s wall, 1 process | same run |
| Start `/usr/bin/true` | 1.2 ms mean | hyperfine 2.0.0, `-N`, 100 runs, same host |
| Start `awk 'BEGIN{}'` (awk 20200816) | 1.5 ms mean | same |
| Start `python3 -c pass` (3.15.2) | 17.1 ms mean | same |
| Start `python3 -I -S -c pass` | 15.4 ms mean | same |
| Entries in `/*` on the macOS host | 19 | lab test 9, host specific; any value above 1 passes |
| Google Shell Style Guide threshold | about 100 lines or non-straightforward control flow | style guide, as of 2026-11 |

The timing rows are single measurements on one machine, taken to size the argument and not to rank implementations; [[Measuring-with-hyperfine]] explains what a defensible benchmark needs.
The 13 s figure is dominated by process creation and is inflated by the wrapper, which is why the exact process counts, not the seconds, are the lab's assertion.
A second single run on the same host on 2026-11-28, under background load, gave 19.6 s, 0.13 s, and 0.13 s for the three strategies with the same process counts, and hyperfine minimums of 1.1 ms (`/usr/bin/true`), 1.7 ms (`awk`), 17.2 ms (`python3 -c pass`), and 14.1 ms (`python3 -I -S -c pass`), so the ratios hold while the absolute seconds move with load.

## Portability

"Measured" means the lab or a one-line probe ran here (macOS 27.3, arm64); "documented" cites the named source; "not claimed" means no source or run here settles the cell, so the note says nothing about it (as of 2026-11).

| Shell | NUL kept by `$(...)` | Indexed arrays | Decimals in `$((...))` | `2147483647 + 1` |
|---|---|---|---|---|
| POSIX sh (spec) | unspecified (XCU 2.6.3) | none defined | allowed only as an extension (XCU 2.6.4) | signed long required, so 2147483648 where long is 64 bits (LP64) |
| macOS bash 3.2.57 | 2 of 3 bytes, measured | yes, measured | error, measured | 2147483648, measured |
| bash 5.3.15 | 2 of 3 bytes plus a warning, measured | yes, measured | error, measured | 2147483648, measured |
| zsh 5.9.2, native | 3 of 3, measured | yes, measured | 1.5, measured | 2147483648, measured |
| zsh `--emulate sh` | 3 of 3, measured | yes, measured | 1.5, measured | 2147483648, measured |
| dash (Homebrew, this host) | 2 of 3, measured | syntax error, measured | error, measured | 2147483648, measured |
| ksh93u+ 2012 (macOS `/bin/ksh`) | 1 of 3, measured | yes, measured | 1.5, measured | 2147483648, measured |
| mksh | not claimed | documented: `set -A`, `foo=(a b c)` | documented: integer only | documented: -2147483648 (32 bit) |
| yash | not claimed | documented (yash params, "Arrays") | documented: double outside POSIXly-correct mode (yash manual, "Arithmetic expansion") | documented: C `long` (yash manual, "Arithmetic expansion"), so 2147483648 on LP64 |

| Utility | Relevant fact |
|---|---|
| `expr` (GNU, BSD and macOS, BusyBox, uutils) | One process per call under every implementation; the lab calls the wrapper by absolute path so that a shell with a builtin `expr` cannot skip the exec |
| `awk` (gawk, mawk, one true awk, BusyBox) | Starts once for the whole file; the process count is 1 regardless of implementation, which is what the lab asserts |

Two portability consequences follow.
A script that must run under `/bin/sh` on Debian, Alpine, and macOS cannot use arrays or decimals at all, so it hits the "stop" threshold earlier than a bash-only script.
A script that moves between mksh and bash on integer arithmetic near 2 to the 31st power changes results silently, so integer-heavy logic should not live in portable shell.

## Worked example

The [lab](../labs/16-when-to-stop-writing-shell/) has two scripts and one bats file.
`probe.sh` prints one structural limit per mode, and `count_execs.sh` counts processes.
This is a simplified excerpt of `count_execs.sh` (the lab file also checks arguments and rejects unknown modes) showing the wrapper that makes the count possible and the three strategies:

```sh
make_wrapper() {
  real=$(command -v "$1") || exit 1
  printf '#!/bin/sh\nprintf "%%s\\n" "$0" >>"$EXEC_LOG"\nexec '\''%s'\'' "$@"\n' "$real" >"$dir/$1"
  chmod +x "$dir/$1"
}

case $mode in
  sum-expr)
    while read -r v; do
      s=$("$dir/expr" "$s" + "$v")
    done <"$input"
    ;;
  sum-arith)
    while read -r v; do
      s=$((s + v))
    done <"$input"
    ;;
  sum-awk)
    s=$("$dir/awk" '{ s += $1 } END { print s }' "$input")
    ;;
esac
```

Run under bash 5.3.15 with `N = 200`, the real output is:

```text
$ bash count_execs.sh sum-expr 200 DIR
sum=20100 execs=200
$ bash count_execs.sh sum-arith 200 DIR
sum=20100 execs=0
$ bash count_execs.sh sum-awk 200 DIR
sum=20100 execs=1
```

The structural probes, run the same way, print what each limit looks like (the `errexit` and `csv` blocks are byte-identical excerpts of `probe.sh`):

```sh
  errexit)
    set -e
    f() {
      false
      echo in-if-continued
    }
    # shellcheck disable=SC2310 # the point of this mode: set -e is off inside an if condition
    if f; then echo if-true; fi
    false && true
    echo and-or-continued
    # shellcheck disable=SC2312 # the masked status of false is what this line demonstrates
    false | cat
    echo pipe-continued
    (
      false
      echo subshell-continued
    )
    echo after-subshell
    ;;
  csv)
    line='1,"x,y",3'
    IFS=, read -r a b c <<EOF
$line
EOF
    echo "a=<$a> b=<$b> c=<$c>"
    ;;
```

```text
$ bash probe.sh csv
a=<1> b=<"x> c=<y",3>
$ bash probe.sh errexit; echo "status=$?"
in-if-continued
if-true
and-or-continued
pipe-continued
status=1
$ bash probe.sh nul
var=2 pipe=3
$ bash probe.sh trailing
var=1 pipe=4
$ bash probe.sh add64
-9223372036854775808
```

The `errexit` output stops at `pipe-continued` because the failing `false` inside the subshell is not exempt, so the script exits with status 1 before `subshell-continued` and `after-subshell`.
The lab's `float` and `array` modes print the shell's own syntax error under bash and dash and a value or `accepted` under zsh and ksh93; the tests branch on `lab_shell_family` for them.
On this host all 15 tests passed under bash 5.3.15, macOS bash 3.2.57, dash, zsh, `zsh --emulate sh`, and macOS ksh93u+; mksh, yash, ksh93u+m, posh, and BusyBox ash were not run for this note.

## Pitfalls

> [!warning] An empty variable inside a destructive glob
> Trigger: `rm -rf "$STEAMROOT/"*` where the variable is empty because an earlier `STEAMROOT="$(cd "${0%/*}" && echo $PWD)"` failed.
> Symptom: the glob is `/*`, and the user's files are deleted; the lab shows `"$X/"*` with `X` empty expanding to 19 names on the macOS host.
> This is the pattern reported in ValveSoftware/steam-for-linux issue 3671, opened 2015-01-14.
> Its title is "Moved ~/.local/share/steam. Ran steam. It deleted everything on system owned by user".
> Commenters quote line 468 of `steam.sh` and propose a `${STEAMROOT:?}` guard.
> Which exact path made the value empty in the reporter's case is not established in the thread: a commenter points at line 19, `STEAMROOT="$(cd "${0%/*}" && echo $PWD)"`, and another proposes an NTFS-symlink reproduction, but the reporter wrote on 2015-01-16 "I do not know what caused it" (issue 3671 comments).
> Fix: write `"${X:?}/"*`, which aborts non-interactive shells before the glob (POSIX.1-2024 XCU 2.6.2, "Indicate Error if Null or Unset"), and see [[Safe-rm-and-Destructive-Operations]].

> [!warning] The script that grew
> Trigger: a 20-line wrapper acquires option parsing, a retry loop, three functions, and a temporary-file protocol.
> Symptom: nobody but the author can change it safely, and its tests are other scripts.
> Fix: apply the Google guide's rule early ("Rewrite your script early to avoid a more time-consuming rewrite at a later date"), starting with a characterization suite; see [[Shell-Style-Guides]].

> [!warning] set -e treated as a try block
> Trigger: relying on `set -e` to abort on failure in code that is also called from an `if` or a `||` list.
> Symptom: a failure is ignored and the script continues with half-initialized state; the lab shows `in-if-continued`, `and-or-continued`, and `pipe-continued` all printed.
> Fix: check status explicitly where it matters, or move the logic to a language with exceptions (POSIX.1-2024 XCU 2.15 `set -e`, BashFAQ/105; see [[Unofficial-Strict-Mode-Critique]]).

> [!warning] Binary or exact-text data through a variable
> Trigger: `x=$(cat file)` or `x=$(some-binary)` followed by `printf '%s' "$x"`.
> Symptom: trailing newlines vanish in every shell, and NUL bytes vanish in bash and dash, are truncated at the NUL in macOS ksh93u+, and survive only in zsh; bash 5.3 warns once.
> Fix: copy through files or pipes, or compare with `cmp`, and process binary data in a program (POSIX.1-2024 XCU 2.6.3, bash-5.3 `read_comsub`).

> [!warning] Parsing a quoted format with IFS
> Trigger: `IFS=, read -r a b c` on CSV, or `cut -d,` on a field that contains a quoted comma.
> Symptom: `b` is `"x` and `c` is `y",3`; the data is silently misparsed, not rejected.
> Fix: use a CSV-aware tool (Miller, `csvkit`, or a library) for the whole parse, once.

> [!warning] A rewrite that keeps the per-record process
> Trigger: porting a shell loop to Python that runs `subprocess.run` once per line.
> Symptom: the process count is unchanged, and each iteration now also pays interpreter start-up for any helper script (17.1 ms for `python3 -c pass` against 1.2 ms for `/usr/bin/true`, measured here).
> Fix: do the per-record work inside one process, in the new language or in a single `awk` or `jq` call, and measure before and after ([[Measuring-with-hyperfine]]).

> [!warning] Integer assumptions across shells
> Trigger: arithmetic near 2 to the 31st or 63rd power, or a division expecting a decimal.
> Symptom: mksh wraps at 32 bits (documented), bash and dash wrap at 64 bits, ksh93u+ saturates, bash and dash reject `2.0` while zsh, ksh93u+, and yash accept it, so one script has four behaviors.
> Fix: do exact or large-number arithmetic in `awk` (with its own limits) or a real language, and keep shell integers to counters and indices ([[Arithmetic-Expansion]]).

## Security and robustness

- Untrusted input and a shell do not mix: the shell interprets its input as code in three places, so a hostile file name, argument, or environment variable can change what runs ([[Shell-Threat-Model]], [[Command-Injection]], [[Hostile-Filenames]]).
- CVE-2014-6271 is the reference case for the environment as an attack surface: a network-facing program that passed request data into the environment of a bash it started gave remote code execution (NVD, published 2014-09-24; [[Shellshock]]).
- A rewrite does not remove the injection class by itself: it removes it only if the new code passes an argument vector and never builds a command line from untrusted text.
- Destructive operations need a guard that fails closed: `${var:?}`, an explicit `[ -n "$var" ]` check, an absolute path check, and `set -u` when the whole script can tolerate it ([[Safe-rm-and-Destructive-Operations]]).
- Robustness improves when the shell does the least it can: the more logic that moves into one tested program, the less of it depends on quoting and expansion order ([[Expansion-Order]]).
- Keep a shell launcher small and audited: `exec` the program, pass arguments with `"$@"`, and do not rebuild them as a string ([[The-exec-Builtin]]).

## The principal's view

The decision is made per stage, not per language.
The first question is whether the script's cost or correctness depends on a quantity that grows: input size, number of records, number of concurrent runs, or the number of people changing it.
If none does, shell is the cheapest, most portable, most reviewable choice, and a rewrite adds a runtime, a dependency set, and a start-up cost for nothing.
If one does, replace the smallest unit that removes it: a single-pass tool for a loop, a parser for a format, a helper binary for numerics, a full rewrite only when the script as a whole has become a program.

The trade-offs are explicit.
Staying in shell keeps zero dependencies, universal availability in containers, CI, and bootstrap scripts, and a 1.2 ms-class start; the price is the structural limits above and weak tooling for types, tests, and refactoring.
Leaving shell buys data structures, exceptions, unit tests, and libraries; the price is a runtime to ship (Python 3.15.2 here starts in 17.1 ms against 1.2 ms for a trivial program, as of 2026-11), a dependency or packaging story, and a new class of version drift.
The strangler approach lowers that price: wrap the existing script's interface in golden-output tests, replace one stage at a time, and keep the shell as the launcher until the last stage moves.

Use a different tool when a stage fits one of these:

- Tabular text of any size: `awk`, Miller, or `sort` and `join` ([[Big-Data-Pipelines]]).
- JSON, YAML, XML: a dedicated query tool or a library, never `sed`.
- Concurrency with shared state or a work queue: a language with threads or an event loop; see [[Bounded-Job-Pools]] for what shell can do and where it stops.
- Anything long-running, stateful, or exposed to untrusted input: a service in a language with a type system.
- Latency-critical or numerically exact code: compiled code, with shell only as the launcher.

Keep shell for the bootstrap, the CI glue, environment setup, `exec` wrappers, and pipelines of existing tools.
The staff-level habit is to write down which tripwire fired when a script is replaced, so the next engineer can tell a justified rewrite from a fashionable one; [[Staff-Bar-for-Shell-and-Unix]] frames the interview version of the same judgment.

## Interview questions

> [!question] L5: Name four limits of shell that no amount of tuning removes.
>
> > [!success]- Answer
> > Strings cannot hold NUL, so binary data does not survive a variable.
> > Command substitution strips trailing newlines, so a file does not round-trip.
> > Arithmetic is integer-only and of unspecified width, with no overflow check.
> > There are no nested data structures, and `set -e` has documented exceptions that make it unreliable as an error model.
> >
> > Follow-up: Which of these does a pipe avoid?

> [!question] L5: A teammate's script loops over 50,000 lines and calls `expr` on each.
> What do you tell them?
>
> > [!success]- Answer
> > Each `expr` is a fork and an exec, so the process count is 50,000 and grows with the input.
> > Replace the loop with shell arithmetic if the work is a counter, or with one `awk` call if it is per-line computation.
> > The lab shows the same sum with 200 processes, 0 processes, or 1 process, so the choice is a design decision, not a micro-optimization.
> >
> > Follow-up: How would you count the processes without timing anything?

> [!question] L5: Predict the output.
> `sh -c 'set -e; f() { false; echo reached; }; if f; then echo ok; fi; echo done'`
>
> > [!success]- Answer
> > It prints `reached`, `ok`, and `done`, in that order.
> > `set -e` is ignored while the function runs as the condition of an `if` (POSIX.1-2024 XCU 2.15, `set -e`), so `false` does not stop it.
> > The lab's `errexit` mode shows the same behavior in six shells.
> >
> > Follow-up: How would you make the function abort on `false` while still being callable from an `if`?

> [!question] L6: When is a 150-line shell script still the right choice?
>
> > [!success]- Answer
> > When it only orchestrates other programs, has linear control flow, handles trusted input, and its cost does not grow with the data.
> > The Google guide's 100-line mark is a prompt to ask the question, not a prohibition.
> > A bootstrap or CI script that must run before any runtime is installed has no better alternative.
> >
> > Follow-up: What would make you change your mind about it?

> [!question] L6: Debug this script, which sometimes deletes the wrong files.
> ```sh
> DIR=$(cd "${0%/*}" && pwd)
> rm -rf "$DIR/"*
> ```
>
> > [!success]- Answer
> > If the `cd` fails, the substitution is empty, so `DIR` is empty and the glob is `/*`, the pattern behind the Steam issue 3671 report.
> > Fix it with `"${DIR:?}/"*`, or check the `cd` and the result explicitly, and prefer deleting a named temporary directory created with `mktemp -d`.
> > The lab's `rootglob` mode shows 19 names on the macOS host and `rootglob-guarded` aborting before the glob.
> >
> > Follow-up: Does `set -e` save you here, and why or why not?

> [!question] L6: Why is your Python rewrite of a shell script slower?
>
> > [!success]- Answer
> > The usual cause is that the per-record process stayed: the new code still starts a subprocess per line, and every call that starts the interpreter pays about 17 ms (measured here) against about 1.2 ms for a small program.
> > Count processes first, then move the per-record work inside one process.
> > Measure both versions with the same harness, not by feel.
> >
> > Follow-up: How would you decide between a Python helper and a compiled helper?

> [!question] L6: A script must work on mksh and on bash.
> What arithmetic hazard do you check for?
>
> > [!success]- Answer
> > mksh uses 32-bit signed arithmetic and wraps, while bash and dash use 64-bit `intmax_t`, so `2147483647 + 1` is `-2147483648` in one and `2147483648` in the other.
> > Neither reports an overflow, and bash's own source says there is no overflow checking.
> > Keep shell integers to small counters, or do the arithmetic in `awk` or a real language.
> >
> > Follow-up: Which POSIX section governs what a conforming shell must provide?

> [!question] L7+: Write the decision rule your team uses to replace a shell script, and defend it.
>
> > [!success]- Answer
> > Replace a stage when a structural tripwire fires inside it: NUL or exact bytes, decimals or wide integers, nesting, a quoted format, or an error policy `set -e` cannot express.
> > Replace the loop when the process count grows with input, and rewrite the program when it is large, handles untrusted input, or needs unit tests.
> > Each trigger is observable (a probe, a process count, a line and review count), which keeps the policy from becoming taste.
> > The cost of the rule is an occasional early rewrite, which the Google guide argues is cheaper than a late one.
> >
> > Follow-up: What evidence would show the rule is too aggressive?

> [!question] L7+: You inherit a 3,000-line deploy script that works.
> Do you rewrite it?
>
> > [!success]- Answer
> > Not at once: first freeze its behavior with golden-output tests on real inputs and record which tripwires it actually trips.
> > Then replace stages that trip structural limits or scale with input, one at a time, behind the same command-line interface, and keep a thin shell launcher until the last stage moves.
> > A big-bang rewrite risks changing behavior that callers silently rely on, and the working script is the only specification.
> >
> > Follow-up: What do you do about the parts that are untested and nobody understands?

> [!question] L7+: Argue that a company should keep shell for its bootstrap path even if everything else moves to Go.
>
> > [!success]- Answer
> > The bootstrap runs before any language runtime exists on a fresh container, runner, or host, and a POSIX shell is present on essentially all of them.
> > Its job is orchestration, which is the shell's design center, and its inputs are trusted and small.
> > Keep it short, `exec` into the real program as early as possible, and pin its behavior with tests under the shells it must support.
> >
> > Follow-up: At what size or content would you move even the bootstrap?

## Related

Prerequisites: [[Shell-versus-Python-versus-Compiled-Benchmarks]]

Next: [[Shell-Style-Guides]], [[Modern-Shell-Language-Design]]

See also: [[Shell-Cost-Model]], [[Measuring-with-hyperfine]], [[Fork-Avoidance]], [[while-read-Loops-versus-Single-Pass-Tools]], [[Big-Data-Pipelines]], [[IO-Bound-versus-CPU-Bound-Stages]], [[errexit-Semantics-and-Exceptions]], [[Command-Substitution]], [[Arithmetic-Expansion]], [[Field-Splitting-and-IFS]], [[Error-Handling-Patterns]], [[Safe-rm-and-Destructive-Operations]], [[Shellshock]], [[Staff-Bar-for-Shell-and-Unix]]

## Further reading

- POSIX.1-2024 Shell Command Language, chapter 2 (https://pubs.opengroup.org/onlinepubs/9799919799/utilities/V3_chap02.html): sections 2.6.2 to 2.6.4, 2.9.2, 2.13, and `set -e` under 2.15 define exactly what a conforming shell must and need not do.
- GNU bash 5.3 source, `subst.c` and `expr.c` (https://ftp.gnu.org/gnu/bash/bash-5.3.tar.gz): `read_comsub` shows how a NUL is dropped, and the `expr.c` header states the arithmetic type and the missing overflow check.
- dash `arith_yacc.h` (https://git.kernel.org/pub/scm/utils/dash/dash.git/plain/src/arith_yacc.h): the evaluator's value type.
- mksh manual (https://raw.githubusercontent.com/MirBSD/mksh/master/mksh.1): documents the 32-bit arithmetic, arrays, and where it departs from POSIX.
- yash manual, parameters (https://magicant.github.io/yash/doc/params.html): documents arrays in yash; its expansion page (https://magicant.github.io/yash/doc/expand.html) documents `long` and `double` arithmetic.
- Google Shell Style Guide (https://google.github.io/styleguide/shellguide.html): the best-known written rule for when shell is acceptable.
- BashFAQ/105 (https://mywiki.wooledge.org/BashFAQ/105): the definitive catalog of `set -e` surprises.
- ValveSoftware/steam-for-linux issue 3671 (https://github.com/ValveSoftware/steam-for-linux/issues/3671): a primary report and discussion of an empty-variable `rm -rf` glob.
- NVD record for CVE-2014-6271 (https://nvd.nist.gov/vuln/detail/CVE-2014-6271): the authoritative description of the bash environment-variable vulnerability.
