---
type: problem
track: [sde, distinguished]
level:
status: solid
last_reviewed:
sources:
  - "https://pubs.opengroup.org/onlinepubs/9799919799/utilities/V3_chap02.html"
  - "https://pubs.opengroup.org/onlinepubs/9799919799/utilities/echo.html"
  - "https://git.kernel.org/pub/scm/utils/dash/dash.git/plain/src/expand.c"
  - "https://git.kernel.org/pub/scm/utils/dash/dash.git/plain/src/eval.c"
  - "https://github.com/ValveSoftware/steam-for-linux/issues/3671"
---

# Predict the Output Drills

> [!summary] Claim
> Predicting what a shell snippet prints is a mechanical procedure, not a feel: tokenize, expand in the fixed POSIX order, decide which process runs each piece, then follow the exit status, and the few places where shells disagree are a short, learnable list.

Part of [Interview Drills](README.md) in [Shell and Unix Engineering](../README.md).

## TL;DR

- Mechanism: a shell reads a command, expands each word in four fixed stages (tilde/parameter/command/arithmetic, field splitting, pathname expansion, quote removal), then runs it in the current shell or a subshell and records one exit status (POSIX.1-2024 XCU 2.6).
- Rule: ask the same five questions every time - what does quoting protect, which fields come out, which process runs it, what is the status, and which shell is it - and write the answer in that order.
- Trap: the output depends on things the snippet never shows, such as `IFS`, the files in the current directory, `set -e` context, and whether the last pipeline stage runs in the current shell.
- Portability: the divergences that decide real drills are native zsh (no splitting or globbing of unquoted parameters), bash outside POSIX mode (`set -e` and special built-in assignments), `echo` escapes, and which pipeline stage keeps its assignments.
- When not to use it: a drill answers "what does this shell do", not "is this script correct"; to ship, quote, use `printf`, and test under the shells you target instead of predicting.

## Mental model

```mermaid
flowchart TD
  A["Source text"] --> B["Tokenize and parse<br/>quoting is decided here"]
  B --> C["Expand each word<br/>1 tilde, parameter, command, arithmetic<br/>2 field splitting<br/>3 pathname expansion<br/>4 quote removal"]
  C --> D["Assignments and redirections"]
  D --> E{"What is the command word?"}
  E -->|"special built-in"| F["Runs in the current shell<br/>prefix assignments persist"]
  E -->|"function"| G["Runs in the current shell<br/>new positional parameters"]
  E -->|"external utility"| H["fork and exec<br/>prefix assignments only in the child"]
  C -.->|"command substitution<br/>subshell, pipeline stage, group in a pipe"| I["Subshell copy of the environment<br/>changes are lost on exit"]
  F --> J["Exit status"]
  G --> J
  H --> J
  I --> J
  J --> K{"set -e and context"}
  K -->|"tested or non-last in AND-OR list"| L["Status is data, shell continues"]
  K -->|"untested failure"| M["Shell exits"]
```

The first arrow is the one candidates skip: quoting is decided when the word is tokenized, so a quoted character can never be split or globbed later, whatever the value holds.
Expansion then runs its four stages in order on each word, and only field splitting, pathname expansion, and `"$@"` or `"$*"` can change the number of fields.
The command word picks where the work happens: a special built-in or function acts on the current environment, an external utility gets a child process that only sees temporary prefix assignments, and a dotted edge shows that command substitutions, pipeline stages, and `( )` all work on a copy.
The last two arrows turn the single status into a decision: `set -e` ignores the failure in tested positions and exits on an untested one, which is where most "why did it stop" and "why did it not stop" drills live.

## How it works

### The five-question method

Answer these in order, and write each answer down before the next.

1. What does quoting protect?
   Quote removal runs last, but which characters are quoted is fixed at tokenization (POSIX.1-2024 XCU 2.2, 2.6.7).
   POSIX notes that after quote removal "the shell still remembers which characters were quoted", which is why a quoted `*` in a `case` pattern stays literal (POSIX.1-2024 XCU 2.6.7).
2. Which fields come out?
   Apply the four stages to each word; count fields, not words.
3. Which process runs each piece?
   Command substitution, `( )`, and asynchronous lists are subshells; each stage of a multi-command pipeline is in a subshell environment, though "as an extension, however, any or all commands in a pipeline may be executed in the current environment" (POSIX.1-2024 XCU 2.13).
4. What is the status, and does `set -e` act on it?
   The status of a pipeline is that of its last command unless `pipefail` is on, `!` negates it, and a signal death is a status greater than 128 (POSIX.1-2024 XCU 2.9.2, 2.8.2).
5. Which shell?
   Name it in the answer; a drill that says "prints 2" without a shell is incomplete.

### Stage 1 to 4 in detail

POSIX fixes the order for each word: tilde expansion, parameter expansion, command substitution, and arithmetic expansion "beginning to end"; then field splitting on "the portions of the fields generated by step 1"; then pathname expansion unless `set -f` is on; then quote removal, which "if performed, shall always be performed last" (POSIX.1-2024 XCU 2.6).
Three consequences decide most drills.

- Only unquoted results of expansion are split.
  Pathname expansion is wider: it runs on every field that still contains an unquoted special character, whether it was typed or produced, so `v='*.txt'; $v` globs because the `*` came out of step 1 unquoted (POSIX.1-2024 XCU 2.6.5, 2.6.6).
- A word yields one field unless field splitting, pathname expansion, or `"$@"`/`"$*"`-style expansion intervenes (POSIX.1-2024 XCU 2.6).
  An unquoted empty expansion is removed entirely: "if an input field which contained the results of an expansion is entirely empty, it shall be removed", while a quoted empty string keeps the field because quoting characters mean the field "can never be empty at this point" (POSIX.1-2024 XCU 2.6.5).
- An assignment word `x=*.txt` and the word after `case` get tilde, parameter, command, and arithmetic expansion and quote removal, but no splitting and no pathname expansion (POSIX.1-2024 XCU 2.9.1.1 step 4 for the assignment, XCU 2.9.4.3 for the `case` word).

dash implements this as a pipeline over one buffer: `expandarg` runs `argstr` to expand into a string while `recordregion` notes which byte ranges came from unquoted expansions, then, when `EXP_FULL` is set, `ifsbreakup` splits only those recorded regions and `expandmeta` globs the result (dash expand.c, `expandarg`, `ifsbreakup`).
The comment on `ifsbreakup` states the design: "The regions of the string to be searched for IFS characters have been stored by recordregion" (dash expand.c, `ifsbreakup`).
That is the POSIX rule "fields which contain no results from expansions shall not be affected by field splitting" implemented as bookkeeping rather than re-parsing (POSIX.1-2024 XCU 2.6.5).

### Field splitting, exactly

The algorithm in POSIX.1-2024 XCU 2.6.5 is a byte scan over each field that contains expansion results.
IFS white space (space, tab, newline when they appear in `IFS`) is skipped and never yields an empty field; an `IFS` character that is not white space ends a field even when the field is empty.
A wholly empty or all-white-space field produces zero fields, not one empty field.
If `IFS` is unset it behaves as space, tab, newline; if `IFS` is set and null, no splitting occurs, but an entirely empty expansion result is still removed (POSIX.1-2024 XCU 2.6.5).
A delimiter terminates a field and does not start the next one: `:a::b:` with `IFS=:` is the four fields empty, `a`, empty, `b`, because the trailing colon ends `b` and creates no fifth field (drill 2, measured; the specification says "these delimiters terminate a field; they do not, of themselves, cause a new field to start").

### Special parameters

`"$@"` produces one field per positional parameter and zero fields when there are none; embedded in a word it glues its first field to the text before it and its last field to the text after it, so `"x$@y"` with parameters `a` and `b` is `xa` and `by` (POSIX.1-2024 XCU 2.5.2).
`"$*"` joins the parameters with the first character of `IFS`, with a space if `IFS` is unset, and with nothing if `IFS` is null (POSIX.1-2024 XCU 2.5.2).
Unquoted `$*` and `$@` are split like any other unquoted expansion.

### Where a subshell begins

A subshell is "a duplicate of the shell environment" and "changes made to the subshell environment shall not affect the shell environment" (POSIX.1-2024 XCU 2.13).
POSIX lists command substitution, `( )`, and asynchronous AND-OR lists, and then adds each command of a multi-command pipeline, with the escape hatch for the last stage (POSIX.1-2024 XCU 2.13).
`$$` is deliberately the same in a subshell, so it identifies the original shell, not the subshell (POSIX.1-2024 XCU 2.5.2); the lab's `pid` probe confirms it in every shell tried.
dash takes the strict reading: `evalpipe` calls `forkshell` for every command in the list, including the last, and runs each with `EV_EXIT` set so it never returns to the parent (dash eval.c, `evalpipe`).
ksh93 and native zsh use the extension and run the last stage in the current shell, which is why `printf 'a\nb\n' | while read l; do n=$l; done; echo $n` prints `b` there and nothing elsewhere (drill 3, measured).

### Exit status and errexit

The status of a command is 127 if not found, 126 if found but not executable, greater than 128 if a signal killed it, and otherwise the low 8 bits of the exit value (POSIX.1-2024 XCU 2.8.2).
"Greater than 128" is all POSIX promises: a signal death is 128+N in most shells, 256+N in ksh93, and 384+N in yash (shell matrix measurement; drill 5 prints 271 for ksh93u+ 2012 and 143 for bash, dash, and zsh).
An assignment with no command word takes the status of the last command substitution performed, otherwise 0 (POSIX.1-2024 XCU 2.9.1.3).
`export x=$(exit 3)` has a command word, so its status is `export`'s, which is 0, and the 3 is lost.

The `set -e` text lists what it ignores: the compound list after `while`, `until`, `if`, or `elif`, a pipeline beginning with `!`, and "any command of an AND-OR list other than the last" (POSIX.1-2024 XCU 2.15, `set`, `-e`).
The same text gives two examples, which drill 4 reproduces: `set -e; (false; echo one) | cat; echo two` prints `two`, because the pipeline status is `cat`'s and the subshell exits at `false`; and `set -e; echo $(false; echo one) two` prints `two`, because the substitution's subshell exits at `false` and its status is ignored (POSIX.1-2024 XCU 2.15, `set`, `-e`).
The application-usage note warns that the `-e` setting "is ignored within the function body" when the function is called as `start || echo failed`, so the function "carries on" past the failing command (POSIX.1-2024 XCU 2.15, `set`, application usage).
See [[errexit-Semantics-and-Exceptions]] for the full rule set and [[inherit_errexit-and-errtrace]] for bash's switch.

### Assignment prefixes

POSIX 2.9.1.2 gives three cases for `x=1 cmd`.
For a special built-in, the assignment "shall affect the current execution environment before the utility is executed and remain in effect when the command completes".
For a function, it affects the current environment during the call, and whether it persists afterwards is unspecified.
For anything else it is exported to the command only and does not affect the current environment (POSIX.1-2024 XCU 2.9.1.2).
The expansion order matters too: words are expanded before the prefix assignments are performed, so `x=1; x=2 echo $x` prints `1` (POSIX.1-2024 XCU 2.9.1.1 step 2 before step 4).

### The drill catalogue

Each drill is a `try` line in the lab's `drills.sh`; the label is the probe name, and the answer shown is what the lab asserts.
Where a shell differs, the answer names it.
The author ran bash 5.3, bash 3.2 (as `bash` and as `sh`), `bash --posix`, dash, zsh 5.9.2 (native and `--emulate sh`), and ksh93u+ 2012; mksh R59, yash 2.58.1, posh 0.14.1, BusyBox ash 1.37.0, and ksh93u+m 1.0.10 were measured in the shell matrix's Debian 13 and Alpine 3.22 images for the probes the Portability table shows (as of 2026-11), and the lab's assertions cover the rest.

#### Drill 1: split, then glob

Given a directory containing `a.txt` and `b.txt`, and `v='*.txt'`, predict `show $v`, `show "$v"`, `x=*.txt; echo "$x"`, `e=; show $e`, and `e=; show "$e"`.

- `show $v` prints `2 args: <a.txt> <b.txt>` in bash, dash, ksh93, and `zsh --emulate sh`; native zsh prints `1 args: <*.txt>` (measured with zsh 5.9.2).
- `show "$v"` prints `1 args: <*.txt>` everywhere: quoting suppresses both stages.
- The assignment prints `*.txt`: step 4 of POSIX 2.9.1.1 does no pathname expansion.
- `show $e` prints `0 args:` and `show "$e"` prints `1 args: <>`.
- Follow-up: what if nothing matches?
  "The pattern string shall be left unchanged", so `show $v` prints `1 args: <*.txt>` in an empty directory, and the answer to any glob drill depends on the directory (POSIX.1-2024 XCU 2.14.3).

#### Drill 2: `IFS` and the two stars

Predict, with `IFS=:`, `x=":a::b:"; show $x`; with `IFS=": "`, `x="a : b"; show $x`; and `x="   "; show $x` with default `IFS`.
Then with `set -- "a b" c` and `IFS=:`, predict `show "$*"`, `show "$@"`, and `show $*`.

- `4 args: <> <a> <> <b>`, `2 args: <a> <b>`, `0 args:` (the colon-lead line is where `zsh --emulate sh` printed five fields with a trailing empty one in the lab, a measured divergence from the POSIX algorithm).
- `1 args: <a b:c>`, `2 args: <a b> <c>`, `2 args: <a b> <c>`.
- Why the middle case is 2: `" : "` is one non-white-space delimiter with adjacent IFS white space folded into it, so it ends `a` once and starts `b`.
- Follow-up: now `IFS=` (null) and `set -- a b c`; what does `"$*"` give?
  `abc`, per POSIX, and the lab's `star-unset` probe shows the unset case, `a b c`.
  ksh93u+m 1.0.10 inserts a literal backslash into `"$*"` under a null `IFS` when a positional parameter is empty (shell matrix measurement; fixed upstream after 1.0.10).

#### Drill 3: who keeps the assignment

Predict `printf 'a\nb\n' | while read l; do n=$l; done; echo "${n-unset}"`, then `echo hi | { read x; echo "in:$x"; }; echo "out:${x-unset}"`, `x=0; (x=1); echo $x`, and `x=0; y=$(x=5; echo $x); echo "$x $y"`.

- `unset` and `in:hi/out:unset` in bash, dash, and `zsh --emulate sh` (measured); `b` and `in:hi/out:hi` in native zsh and ksh93u+ 2012 (measured).
  In the shell matrix images, BusyBox ash, mksh, yash, and posh print `unset` and ksh93u+m 1.0.10 prints `b` for the first probe (shell matrix measurement); the lab asserts `unset` for BusyBox ash, mksh, yash, and posh and `b` for ksh93u+m, although POSIX leaves it open.
- `0`, then `0 5`: the subshell and the substitution both worked on copies.
- Follow-up: how do you make the first one portable?
  Feed the loop from a here-document or a file, `while read l; do n=$l; done <<EOF` or `done <file`, so the loop is not a pipeline stage; avoid a pipeline into a loop whose side effects you need.
  See [[Subshells-and-the-Execution-Environment]] and [[The-read-Builtin]].

#### Drill 4: errexit

Predict, each in its own `set -e` subshell: `false && true; echo reached`; `f() { false; echo in-f; }; f || echo failed`; `(false; echo one) | cat; echo two`; `echo $(false; echo one) two`; `x=$(false); echo reached`; `! true; echo after-bang`; `true && false; echo reached`.

- `reached`, `in-f`, `two`, then the one that differs.
- `echo $(false; echo one) two` prints `two` in dash, zsh, ksh93, mksh, yash, posh, and bash in POSIX mode, but `one two` in bash outside POSIX mode (bash 5.3 and 3.2 measured) and in BusyBox ash 1.37.0 (shell matrix measurement), because bash clears `-e` inside the substitution unless it is in POSIX mode (bash's `inherit_errexit` option also controls it: `shopt -s inherit_errexit` makes bash 5.3 print `two`, and bash 3.2 rejects the option name, both measured; the lab does not exercise that option).
- `x=$(false); echo reached` prints nothing and exits 1: the assignment's status is the substitution's, and it is a failing simple command in an untested position.
- `! true; echo after-bang` prints `after-bang`, and `true && false; echo reached` prints nothing and exits 1 in every shell in the matrix except posh 0.14.1 (which exempts the entire `&&` list and prints `reached`), because `false` is the last command of the AND-OR list.
- Follow-up: why does `f || echo failed` defeat `set -e` inside `f`?
  POSIX applies the "other than the last" exemption to the function call as a command in the list, and the exemption covers everything the function runs (POSIX.1-2024 XCU 2.15, `set`, application usage).

#### Drill 5: statuses

Predict `x=$(exit 3); echo $?`, `x=$(exit 3) y=$(exit 4); echo $?`, `export x=$(exit 3); echo $?`, `! true; echo $?`, `false | true; echo $?`, `true | false; echo $?`, and the status of `sh -c 'kill -TERM $$'`.

- `3`, `4`, `0`, `1`, `0`, `1`.
- The signal case prints `143` in bash, dash, and zsh, `271` in ksh93u+ 2012 (measured), and `399` in yash 2.58.1 (shell matrix measurement).
- With `pipefail` on, `false | true` prints `1` (the lab's `pipefail` probe, on the shells that have the option; where `pipefail` is absent, `set` is a special built-in so `set -o pipefail` aborts the subshell before the pipeline runs, exiting 1 in posh 0.14.1 and 2 in dash builds without `pipefail`); the POSIX text adds that the setting used is the one "at the time it begins execution of the pipeline", so `command1 | set -o pipefail` does not change `command1`'s effect (POSIX.1-2024 XCU 2.9.2).
- Follow-up: why `143`?
  128 plus signal 15 (`SIGTERM`); POSIX only guarantees "greater than 128" and notes values over 255 are permitted (POSIX.1-2024 XCU 2.8.2). See [[Exit-Status-and-Wait-Status]].

#### Drill 6: `echo` against `printf`

Predict `echo "a\tb"`, `echo -n x; echo y`, `printf '%s\n' 'a\tb'`, `printf 'a\tb\n'`, `printf '<%s>' a b c`, and `printf '<%s>'`.

- `echo` is where shells disagree: bash 5.3 prints `a\tb` and `xy`; dash and native zsh print a tab and `xy`; `zsh --emulate sh` prints `a\tb`; macOS `/bin/sh` (bash 3.2 as `sh`) prints a tab and `-n x` followed by `y` on the next line (all measured).
  In the shell matrix images, mksh, yash, and posh print a tab, BusyBox ash and ksh93u+m 1.0.10 print `a\tb`, and yash alone prints `-n x` for `echo -n x` (shell matrix measurement).
  POSIX says if the first operand is `-n`-like or any operand contains a backslash, "the results are implementation-defined", and that implementations "shall not support any options" (POSIX.1-2024 XCU `echo`, OPTIONS).
- `printf` is specified: `%s` does not interpret backslashes in its argument, the format string does, so the second and third lines differ, `<a><b><c>` shows format recycling, and a `%s` with no argument prints `<>`.
- Follow-up: what do you use instead of `echo -n` or `echo -e`?
  `printf`; see [[printf-versus-echo]].

#### Drill 7: prefix assignments

Predict `x=1 :; echo "${x-unset}"`, `x=1 true; echo ...`, `f() { :; }; x=1 f; echo ...`, `x=1 sh -c 'echo $x'`, `x=1; x=2 sh -c 'echo $x'; echo $x`, `x=1; x=2 echo $x`, and `x=1 y=$x; echo "$y"`.

- `1` in dash, ksh93, `zsh --emulate sh`, and bash in POSIX mode; `unset` in bash outside POSIX mode and in native zsh.
  POSIX requires persistence for a special built-in such as `:`, so bash's default is the deviation.
- `unset` for the external `true` everywhere.
- Function: bash, dash, and native zsh print `unset`; `zsh --emulate sh` and ksh93u+ print `1`; in the shell matrix images mksh, yash, posh, and BusyBox ash print `unset` and ksh93u+m 1.0.10 prints `1` (shell matrix measurement); POSIX says unspecified (POSIX.1-2024 XCU 2.9.1.2).
- `1`, then `2` and `1`, then `1`, then `1`: the child sees the prefix value, the parent keeps its value, the command word's arguments expand before the prefix is applied, and with no command word the assignments happen left to right.
- Follow-up: why does `x=2 echo $x` print the old value?
  Because POSIX 2.9.1.1 expands the arguments (step 2) before it performs the assignments (step 4).
  See [[Simple-Commands-and-Assignment-Prefixes]] and [[Special-Built-ins-versus-Utilities]].

#### Drill 8: arithmetic

Predict `echo $((7 / 2)) $((-7 / 2)) $((-7 % 3)) $((7 % -3))`, `echo $((1 << 3)) $((-8 >> 1))`, `echo $((3 && 0)) $((0 || 5)) $((!7))`, and `m=010; echo $((m + 1))`.

- `3 -3 -1 1`: division truncates toward zero and the remainder takes the sign of the dividend, as in C (measured in every shell the author ran; POSIX.1-2024 XCU 2.6.4 defers the operator rules to XCU 1.1.2.1, which this note did not fetch).
- `8 -4`: the right shift of a negative value was arithmetic in every shell the author ran.
- `0 1 0`.
- `m=010` gives `9` in bash, dash, `zsh --emulate sh`, yash, posh, and BusyBox ash, but `11` in native zsh, ksh93, and mksh, because POSIX requires octal constants and those shells default to decimal (measured on the host; yash, posh, BusyBox ash, mksh, and ksh93u+m by shell matrix measurement; POSIX.1-2024 XCU 2.6.4 lists "octal-constant" as required).
- Follow-up: what does `08` do?
  It aborts bash and dash with an arithmetic error (shell matrix measurement): bash 5.3 reports "value too great for base" with status 1 and dash reports "expecting EOF" with status 2 (measured).

#### Drill 9: `case` and quoting

Predict `p="a*"; case abc in $p) echo glob;; *) echo none;; esac`, the same with `"$p"`, and `case "a*" in "$p") echo literal;; esac`.

- `glob`, `none`, `literal`.
- Native zsh prints `none` for the first, because it does not glob the result of an unquoted parameter by default; every other shell treats the unquoted expansion as a pattern (measured).
- POSIX: patterns get tilde, parameter, command, and arithmetic expansion, then are matched, and quoting a pattern character removes its special meaning (POSIX.1-2024 XCU 2.9.4.3, 2.14).
- Follow-up: which wins with two matching clauses?
  The first; "after the first match, no more patterns in the case statement shall be expanded".

#### Drill 10: here-documents

Predict, with `x=1`, a here-document `v=$x \$x $((1 + 1))` under `<<EOF`, under `<<"EOF"`, and a `<<-EOF` body indented with a tab.

- Unquoted delimiter: `v=1 $x 2`.
- Quoted delimiter: `v=$x \$x $((1 + 1))` unchanged.
- Tab-stripped with `<<-`: `indented` (all shells the author ran).
- POSIX: if any part of the delimiter is quoted the lines are not expanded; otherwise the body is expanded for parameters, command substitution, and arithmetic, with backslash behaving as inside double quotes (POSIX.1-2024 XCU 2.7.4).
- Follow-up: does `<<-` strip spaces?
  No, only leading tab characters, and only as the document is read, so tabs produced by an expansion survive.

#### Drill 11: traps in subshells

Predict `trap "echo T" EXIT; (echo sub)`, `trap "echo T" EXIT; exit 4`, and `trap "exit 9" EXIT; exit 4`.

- `sub` then `T` with status 0, `T` with status 4, and no output with status 9.
- A subshell resets caught traps to the default (POSIX.1-2024 XCU 2.13), so `T` prints once, from the parent.
- Follow-up: what status does the shell exit with in the second case?
  4, because the trap action does not change it unless it calls `exit`, as the third probe does.
  See [[Traps-and-EXIT]].

#### Drill 12: functions and scope

Predict `f() { x=2; }; x=1; f; echo $x`, `f() { echo "$1"; }; set -- outer; f inner; echo "$1"`, `f() { return 3; }; f; echo $?`, and the recursion `f() { n=$1; [ "$n" -gt 0 ] && f $((n - 1)); echo "$n"; }; f 2`.

- `2`, then `inner` and `outer`, then `3`, then `0`, `0`, `0`.
- POSIX has no `local`: variables are global, positional parameters are restored on return (POSIX.1-2024 XCU 2.9.5), and in the recursion every frame sees the one global `n`, which the deepest call left at `0`.
- Follow-up: how do you get a local in POSIX sh?
  Run the body in a subshell `( )`, or prefix every name and clean up; `local` exists in bash, dash, and others but is not in POSIX. See [[Functions-and-Scope]].

## Numbers and limits

| Quantity | Value | Source |
| --- | --- | --- |
| Word-expansion stages, in order | 4 (tilde, parameter, command, arithmetic; field splitting; pathname expansion; quote removal), with the first as one left-to-right step | POSIX.1-2024 XCU 2.6 |
| Exit status for not found, found but not executable | 127, 126 | POSIX.1-2024 XCU 2.8.2 |
| Status after SIGTERM, bash, dash, zsh | 143 | measured by the lab (`status` drill) |
| Status after SIGTERM, ksh93u+ 2012 | 271 | measured by the lab (`status` drill) |
| Status after SIGTERM, yash 2.58.1 | 399 | shell matrix measurement (2026-10) |
| Fields from `IFS=:`, `:a::b:` | 4 by the algorithm; 5 in `zsh --emulate sh` 5.9.2 | POSIX.1-2024 XCU 2.6.5; measured by the lab (`ifs` drill) |
| Fields from an unquoted empty or blank-only expansion | 0 | POSIX.1-2024 XCU 2.6.5; lab (`glob`, `ifs` drills) |
| Fields from `"$@"` with no parameters | 0 | POSIX.1-2024 XCU 2.5.2; lab (`ifs` drill) |
| Integer results of `7/2`, `-7/2`, `-7%3`, `7%-3` | 3, -3, -1, 1 | measured by the lab (`arith` drill) in every shell run |
| Processes forked for an N-stage pipeline in dash | N (every stage, including the last) | dash eval.c, `evalpipe` |
| Probes in this lab | 74 `try` lines across 12 drills | counted from `drills.sh` |

The probe count is a build fact of this note's lab, not a limit of any shell.

## Portability

Cells marked "matrix" were measured in the shell matrix's Debian 13 and Alpine 3.22 images with the same probes (as of 2026-11); the bats file asserts the measured value for each shell, except `echo -n` in ksh93, mksh, BusyBox ash, and posh, which was not measured there, so it accepts either answer.
Every other cell was measured by the author with the lab's `drills.sh`.

| Shell | Unquoted `$v` of `*.txt` globs | Last pipeline stage keeps assignments | `x=1 :` persists | `x=1 f` persists | `m=010; $((m+1))` | `echo "a\tb"` |
| --- | --- | --- | --- | --- | --- | --- |
| POSIX | yes | unspecified (2.13) | yes (2.9.1.2) | unspecified (2.9.1.2) | 9 (octal required, 2.6.4) | implementation-defined |
| macOS bash 3.2 as `sh` | yes | no | yes | no | 9 | tab (and `echo -n x` prints `-n x`) |
| bash 5.3 default | yes | no | no | no | 9 | `a\tb` |
| bash 5.3 `--posix` | yes | no | yes | no | 9 | `a\tb` |
| zsh 5.9.2 native | no (1 arg) | yes | no | no | 11 | tab |
| `zsh --emulate sh` | yes | no | yes | yes | 9 | `a\tb` |
| dash | yes | no | yes | no | 9 | tab |
| ksh93u+ 2012 | yes | yes | yes | yes | 11 | `a\tb` |
| ksh93u+m 1.0.10 | yes (matrix) | yes (matrix) | yes (matrix) | yes (matrix) | 11 (matrix) | `a\tb` (matrix) |
| mksh R59, yash 2.58.1, posh 0.14.1 | yes (matrix) | no in all three (matrix) | yes (matrix) | no in all three (matrix) | 11 in mksh, 9 in yash and posh (matrix) | tab in all three, and yash prints `-n x` for `echo -n x` (matrix) |
| BusyBox ash 1.37.0 | yes (matrix) | no (matrix) | yes (matrix) | no (matrix) | 9 (matrix) | `a\tb` (matrix) |

The status after SIGTERM is 143 in all rows except ksh93 (256+15) and yash (384+15).
The `echo -n` and `echo` escape behavior also depends on the build; the lab branches on whether bash is 3.2 in POSIX mode instead of on the OS.
The drills use only the shell, `tr`, `cat`, and `mktemp -d TEMPLATE`, so no GNU, BSD, BusyBox, or uutils difference is asserted; the lab's `glob` drill is the only user of `mktemp`.

## Worked example

The lab is [lab](../labs/25-predict-the-output-drills/), one script and one bats file.
Simplified excerpt of `drills.sh` (the real file has twelve drills and a dispatcher):

```sh
show() {
  printf '%d args:' "$#"
  if [ "$#" -gt 0 ]; then
    printf ' <%s>' "$@"
  fi
  printf '\n'
}

try() {
  out=$({
    eval "$2"
    exit "$?"
  } 2>/dev/null)
  st=$?
  out=$(printf "%s" "$out" | tr "\n" "/")
  printf '%s: %s [%d]\n' "$1" "$out" "$st"
}

drill_errexit() {
  try and-list 'set -e; false && true; echo reached'
  try func-or 'set -e; f() { false; echo in-f; }; f || echo failed'
  try pipe-sub 'set -e; (false; echo one) | cat; echo two'
  try cmdsub-arg 'set -e; echo $(false; echo one) two'
  try assign-cmdsub 'set -e; x=$(false); echo reached'
}
```

Run it with each shell: `dash ./drills.sh errexit`.
The output captured from dash on the author's machine (the lab's `errexit` drill, measured):

```text
and-list: reached [0]
func-or: in-f [0]
pipe-sub: two [0]
cmdsub-arg: two [0]
assign-cmdsub:  [1]
bang: after-bang [0]
if-cond: after-if [0]
last-and:  [1]
```

The same drill under bash 5.3 outside POSIX mode differs on one line only: `cmdsub-arg: one two [0]` (measured).
The `scope` drill under bash and under ksh93u+ 2012 shows the pipeline difference:

```text
bash:   pipe-read: unset [0]    pipe-read-brace: in:hi/out:unset [0]
ksh93:  pipe-read: b [0]        pipe-read-brace: in:hi/out:hi [0]
```

Run the test suite with `bats drills.bats`, or `LAB_SHELL=dash bats drills.bats` for another shell.
Each test asserts the exact line per shell family; a shell that behaves differently fails the test instead of being skipped.

## Pitfalls

> [!warning] An unset variable in a glob
> Trigger: `rm -rf "$STEAMROOT/"*` with `STEAMROOT` empty.
> Symptom: `"$STEAMROOT/"` becomes `/`, the unquoted `*` follows it, and the word globs to everything under `/`.
> A 2015 report to Valve's Steam for Linux tracker, "Moved ~/.local/share/steam. Ran steam. It deleted everything on system owned by user", has commenters tracing it to that line (ValveSoftware/steam-for-linux issue 3671, created 2015-01-14; the diagnosis is the commenters', not an official postmortem).
> Fix: `${STEAMROOT:?}` aborts on empty or unset, and `set -u` catches the unset case; test the path before deleting.

> [!warning] Reading `$?` after a decorated command
> Trigger: `export x=$(cmd); echo $?`, or `local x=$(cmd)` in shells that have `local`.
> Symptom: the status is that of `export` or `local`, which is 0, so a failing `cmd` is invisible to the check and to `set -e`.
> Fix: assign first, then export: `x=$(cmd) || exit; export x`.

> [!warning] A loop at the end of a pipeline
> Trigger: `cmd | while read l; do total=$((total + 1)); done; echo "$total"`.
> Symptom: the total is empty in bash, dash, BusyBox ash, mksh, yash, and posh, and correct in ksh93 and native zsh, so a script passes on a developer's zsh and breaks in CI under dash.
> Fix: read from a file or here-document so the loop runs in the current shell, or accept the subshell and print the result inside it.

> [!warning] `set -e` and the function that is tested
> Trigger: `f || handle`, `if f`, or `f && g` with `set -e` in effect, where `f` runs several commands.
> Symptom: failures inside `f` are ignored and the function keeps going, so a failed step is followed by "success" output; POSIX gives this exact example (POSIX.1-2024 XCU 2.15, `set`, application usage).
> Fix: do not rely on `set -e` inside functions; check each step with `|| return`.

> [!warning] `echo` with backslashes or `-n`
> Trigger: `echo "a\tb"`, `echo -n x`, `echo -e`.
> Symptom: a tab on dash, native zsh, and macOS `/bin/sh`, a literal `\t` on bash 5.3, and on macOS `/bin/sh` the text `-n x` instead of a suppressed newline (all measured).
> Fix: `printf '%s\n' "$value"` for data and `printf 'a\tb\n'` for a format.

> [!warning] Predicting without the environment
> Trigger: answering a drill without naming the shell, `IFS`, the current directory contents, or whether `-e` is on.
> Symptom: the answer is "right" in one shell and wrong in another; in the lab, native zsh and `zsh --emulate sh` differ on four probes across the `glob` and `ifs` drills.
> Fix: state the assumptions first: shell and version, mode, `IFS`, `set` flags, and the files present.

## Security and robustness

Prediction is a security skill because most shell injection and data-loss bugs are an expansion that produced more or fewer fields than the author predicted.
An unquoted expansion of untrusted data is both a split and a glob, so one filename with a space or an `*` can change which files an `rm`, `chmod`, or `cp` touches.
Quote every expansion, put `--` before untrusted operands, and prefix paths with `./` when they may start with `-`, but do not apply the `./` rewrite to absolute paths.
Never `eval` a string you built from data; the lab's own `try` uses `eval` only on constant probes, and the one untrusted-looking input, `TMPDIR`, goes to `mktemp -d` and is never used for `rm -rf` except on the directory `mktemp` returned.
A drill harness that runs unknown snippets should bound them with a timeout, run them in a scratch directory, and never print the environment, since drill output can leak variables.
The robust habit that makes drills irrelevant in production code: quote, use `printf`, avoid pipelines into loops that must mutate state, and stay within the POSIX subset or declare `#!/usr/bin/env bash` and test there.

## The principal's view

The decision is how much shell semantics a team must hold in its head, and the answer is a deliberately small portable subset plus one named shell for everything else.
Drills measure whether an engineer can reason about that subset reliably, so use them to calibrate reviews and incident triage, and not as trivia: the useful outcome is a review comment such as "this splits on a space in the path" caught before merge.
The trade-off is realism against portability: a principal who allows bash features gains arrays, the double-bracket test, and `pipefail` and loses the ability to claim the script runs on dash and BusyBox, so the shebang must say bash and CI must run that bash.
Switch away from shell when the program needs structured data, non-trivial error handling, concurrency, or more than a few hundred lines; the cost of a wrong prediction is then larger than the cost of Python or a compiled tool.
Keep the drills as a regression suite for the team's own scripts: a lab like this one pins the observed behavior per shell, so a platform change such as a new `/bin/sh` shows up as a failing line, not as a production surprise.

## Interview questions

> [!question] L5: What does `v='*.txt'; set -- $v; echo $#` print in a directory with `a.txt` and `b.txt`, and what changes if you quote `$v`?
>
> > [!success]- Answer
> > It prints 2 in bash, dash, and ksh93, because the unquoted result of the parameter expansion is split on `IFS` and then pathname expansion replaces the pattern with the two names.
> > Native zsh prints 1 because it does not split or glob unquoted parameter results by default.
> > Quoted as `"$v"` it prints 1 everywhere, and the one argument is the literal `*.txt`.
> >
> > Follow-up: what does it print when no file matches?
> > Answer to the follow-up: The pattern is left unchanged in POSIX shells, so 1.

> [!question] L5: Predict the output: `set -- "a b" c; IFS=:; printf '<%s>' "$*"; printf '<%s>' "$@"`.
>
> > [!success]- Answer
> > It prints `<a b:c>` and then `<a b><c>`.
> > `"$*"` is one field joined with the first character of `IFS`, and `"$@"` is one field per positional parameter.
> >
> > Follow-up: what does `"$*"` give when `IFS` is unset?
> > Answer to the follow-up: The parameters joined with spaces; when `IFS` is null they are joined with nothing.

> [!question] L5: What is the exit status of `export x=$(exit 3)`, and of `x=$(exit 3)`?
>
> > [!success]- Answer
> > `export x=$(exit 3)` returns 0, the status of `export`, so the failure is lost.
> > `x=$(exit 3)` has no command word, so its status is the status of the last command substitution, 3.
> >
> > Follow-up: how do you keep the check and still export?
> > Answer to the follow-up: Assign on one line and export on the next: `x=$(cmd) || exit; export x`.

> [!question] L6: Predict the output and explain: `printf 'a\nb\n' | while read l; do n=$l; done; echo "${n-unset}"`.
>
> > [!success]- Answer
> > In bash, dash, and BusyBox it prints `unset`, in ksh93 and native zsh it prints `b`, and `zsh --emulate sh` prints `unset`.
> > POSIX makes every pipeline stage a subshell but allows any stage to run in the current shell as an extension (POSIX.1-2024 XCU 2.13), and ksh93 and native zsh use that for the last stage.
> > The assignment to `n` happens in a copy in the other shells and is discarded when the loop ends.
> >
> > Follow-up: how do you write it so every shell agrees?
> > Answer to the follow-up: Redirect from a file or here-document into the loop instead of piping.

> [!question] L6: Debug this script: it should stop on the first failure, but it prints "all done" after `copy_all` fails.
>
> ```sh
> set -e
> copy_all() {
>   cp a /dst
>   cp b /dst
>   echo copied
> }
> copy_all || echo "copy failed" >&2
> echo "all done"
> ```
>
> > [!success]- Answer
> > The function is called in an AND-OR list as a non-last command, so `-e` is ignored inside it (POSIX.1-2024 XCU 2.15, `set`).
> > If `cp a` fails, the shell carries on, runs `cp b`, prints `copied`, and returns 0, so `copy failed` is never printed.
> > Fix it by checking each step: `cp a /dst || return`, `cp b /dst || return`, and return a nonzero status explicitly.
> >
> > Follow-up: what does `if copy_all; then ...` do?
> > Answer to the follow-up: The same ignoring applies in the `if` condition.

> [!question] L6: Why does `x=1; x=2 echo $x` print 1, and why does `x=1 :; echo $x` print 1 in dash but nothing in default bash?
>
> > [!success]- Answer
> > The shell expands the command word and its arguments first and only then performs prefix assignments, so `$x` is still `1` when `echo` is called (POSIX.1-2024 XCU 2.9.1.1).
> > For `x=1 :`, `:` is a special built-in, so POSIX says the assignment remains in effect after the command; dash follows that, while bash outside POSIX mode makes it temporary.
> >
> > Follow-up: how do you make bash follow POSIX here?
> > Answer to the follow-up: Run it with `--posix` or `set -o posix`.

> [!question] L7+: Predict the output on dash, default bash, and `bash --posix`: `set -e; echo $(false; echo one) two`.
>
> > [!success]- Answer
> > dash and `bash --posix` print `two`, because the subshell of the substitution inherits `-e`, exits at `false`, and its status is ignored by the outer `echo`, as the POSIX example says (POSIX.1-2024 XCU 2.15, `set`).
> > Default bash 5.3 and 3.2 print `one two`, because bash clears `-e` inside a command substitution unless POSIX mode or `inherit_errexit` applies (bash 3.2 has no `inherit_errexit`, measured).
> > The practical lesson is that `set -e` does not make `$(cmd)` failures safe in either shell, so check them: `v=$(cmd) || exit`.
> >
> > Follow-up: which bash option changes this in a script?
> > Answer to the follow-up: `shopt -s inherit_errexit`; see [[inherit_errexit-and-errtrace]].

> [!question] L7+: A script behaves differently when run as `sh script`, `bash script`, and `zsh script`. Give a systematic way to find the first divergence.
>
> > [!success]- Answer
> > Run each with `set -x` and diff the traces, then reduce to the first differing line, as the drill harness does with one probe per line.
> > Check the known divergence list in order: unquoted parameter handling (native zsh), `echo` escapes, last pipeline stage scope, special built-in prefix assignments, `$((010))`, and the status of signal deaths.
> > Then pin the shell with a shebang, or rewrite the construct in the portable form: `printf`, quoted expansions, redirection instead of pipeline-into-loop.
> >
> > Follow-up: how do you keep it fixed?
> > Answer to the follow-up: Add the probe to a per-shell test, as this note's lab does with `LAB_SHELL`.

> [!question] L7+: Design a hiring drill that cannot be answered by memorizing the table above.
>
> > [!success]- Answer
> > Give a snippet whose answer needs two or more stages at once and ask for the output and the changed line that would make it portable.
> > For example, `set -- "a b" "c"; IFS=:; for i in $*; do echo "$i"; done` needs field splitting on the joined expansion, `IFS` semantics, and `$*` versus `$@`.
> > Grade the method (which stage, which process, which shell) over the final string, and ask for the assumption the answer depends on.
> >
> > Follow-up: what is the failure mode of the drill?
> > Answer to the follow-up: A candidate who has memorized bash's output and cannot say what changes in dash.

> [!question] L7+: Predict the output: `trap 'echo T' EXIT; (exit 3); echo $?; (echo sub)`.
>
> > [!success]- Answer
> > It prints `3`, then `sub`, then `T` when the shell exits, with status 0.
> > `(exit 3)` sets `$?` to 3 and the subshell does not run the parent's EXIT trap, since caught traps reset to default in a subshell (POSIX.1-2024 XCU 2.13).
> > The EXIT trap runs once, in the parent, at the end.
> >
> > Follow-up: what changes if the script ends with `exit 4`?
> > Answer to the follow-up: The trap still runs, and the status stays 4 unless the trap itself calls `exit`.

## Related

Prerequisites: [[What-Happens-When-You-Press-Enter]]

Next: [[Debug-This-Script-Drills]]

See also: [[Expansion-Order]], [[Field-Splitting-and-IFS]], [[Subshells-and-the-Execution-Environment]], [[errexit-Semantics-and-Exceptions]], [[printf-versus-echo]], [[Simple-Commands-and-Assignment-Prefixes]], [[Special-Parameters]], [[The-read-Builtin]], [[Bash-POSIX-Mode]], [[Zsh-versus-POSIX]], [[One-Liner-Drills]], [[Script-Design-Drills]], [[Staff-Bar-for-Shell-and-Unix]]

## Further reading

- POSIX.1-2024 XCU 2, Shell Command Language, https://pubs.opengroup.org/onlinepubs/9799919799/utilities/V3_chap02.html - the normative text for every stage, status, and `set -e` rule used here.
- POSIX.1-2024 XCU `echo`, https://pubs.opengroup.org/onlinepubs/9799919799/utilities/echo.html - why `echo` with a backslash or a leading `-n` is implementation-defined.
- dash `src/expand.c`, https://git.kernel.org/pub/scm/utils/dash/dash.git/plain/src/expand.c - `expandarg`, `ifsbreakup`, and `expandmeta` show the four stages as code.
- dash `src/eval.c`, https://git.kernel.org/pub/scm/utils/dash/dash.git/plain/src/eval.c - `evalpipe` forks every pipeline stage, the strict reading of the subshell rule.
- Steam for Linux issue 3671, https://github.com/ValveSoftware/steam-for-linux/issues/3671 - the primary report behind the empty-variable glob pitfall; read the comments for the diagnosis, and treat it as community analysis.
