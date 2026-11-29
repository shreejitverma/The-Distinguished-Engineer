---
type: paper
track: [sde, distinguished]
level:
status: solid
last_reviewed:
sources:
  - "https://pubs.opengroup.org/onlinepubs/9799919799/utilities/V3_chap02.html"
  - "https://doc.cat-v.org/plan_9/4th_edition/papers/rc"
  - "https://www.jsnover.com/Docs/MonadManifesto.pdf"
  - "https://learn.microsoft.com/en-us/powershell/module/microsoft.powershell.core/about/about_pipelines"
  - "https://learn.microsoft.com/en-us/powershell/module/microsoft.powershell.core/about/about_try_catch_finally"
  - "https://fishshell.com/docs/current/language.html"
  - "https://fishshell.com/docs/current/design.html"
  - "https://www.nushell.sh/book/pipelines.html"
  - "https://www.nushell.sh/book/thinking_in_nu.html"
  - "https://www.nushell.sh/book/types_of_data.html"
  - "https://elv.sh/ref/language.html"
  - "https://elv.sh/learn/effective-elvish.html"
  - "https://oils.pub/release/latest/doc/error-handling.html"
  - "https://oils.pub/release/latest/doc/ysh-tour.html"
  - "https://raw.githubusercontent.com/tklauser/dash/master/src/eval.c"
  - "https://services.nvd.nist.gov/rest/json/cves/2.0?cveId=CVE-2014-6271"
  - "https://api.github.com/repos/fish-shell/fish-shell/releases/latest"
  - "https://api.github.com/repos/PowerShell/PowerShell/releases/latest"
  - "https://api.github.com/repos/nushell/nushell/releases/latest"
  - "https://api.github.com/repos/elves/elvish/releases/latest"
  - "https://raw.githubusercontent.com/tklauser/dash/master/configure.ac"
  - "https://manpages.debian.org/trixie/mksh/mksh.1.en.html"
  - "https://manpages.debian.org/trixie/posh/posh.1.en.html"
  - "https://git.busybox.net/busybox/tree/shell/ash.c"
---

# Modern Shell Language Design

> [!summary] Claim
> Every modern shell language (rc, fish, PowerShell, Nushell, Elvish, YSH) is a different answer to the same four defects of the POSIX shell's string-only value and one-byte error model, and each answer buys correctness inside the language by giving up the universal text contract with the rest of Unix.

Part of [History and Primary Sources](README.md) in [Shell and Unix Engineering](../README.md).

## TL;DR

- Mechanism: POSIX sh has one data type, the byte string, and re-parses structure at every use (field splitting, `$@`, `$?`); modern shells move structure into the value (lists, records, objects) and move errors out of a one-byte status into exceptions or typed results.
- Rule: choose by what crosses the boundary; bytes between programs you do not control stay in POSIX sh or bash, values between commands you own can live in a typed shell, and logic past a screenful belongs in a real language.
- Trap: the fix in one shell is a different bug in the next; `set -e` is switched off in every condition and function called from one (POSIX.1-2024 XCU 2.15, `set`), and no modern shell can retrofit exceptions onto a script that other shells must also run.
- Portability fact: only POSIX sh is present everywhere; fish 4.9.3, PowerShell 7.7.0, Nushell 0.117.0, Elvish 0.21.0, and Oils 0.38.0 are separate installs with their own languages, and none of their scripts run under `sh` (as of 2026-11).
- When not to use one: boot and installer scripts, Dockerfile `RUN` lines, CI glue, and anything whose target guarantees only `/bin/sh`; and do not reach for a typed shell to avoid learning `jq` or `awk` when the data is a byte stream anyway.

## Mental model

```mermaid
flowchart LR
  P["POSIX sh<br/>value = byte string<br/>status = 1 byte"]
  D1["D1 re-splitting<br/>2.6.5 on every use"]
  D2["D2 lossy pipes<br/>bytes only, newline framing"]
  D3["D3 one-byte status<br/>set -e switched off in conditions"]
  D4["D4 no types<br/>the operator picks the type"]
  L["lists as values<br/>rc, fish, YSH, Elvish"]
  T["typed values<br/>PowerShell, Nushell, Elvish"]
  E["exceptions and typed results<br/>PowerShell, Elvish, YSH try"]
  C["compatibility path<br/>OSH strict options, YSH upgrade"]
  X["cost: scripts no longer run<br/>under sh; boundary to bytes"]
  P --> D1
  P --> D2
  P --> D3
  P --> D4
  D1 --> L
  D2 --> T
  D4 --> T
  D3 --> E
  D3 --> C
  L --> X
  T --> X
  E --> X
```

The POSIX shell stores every value as a byte string, so structure is rebuilt each time a value is used, and a command can only report success or failure through one byte (D1 to D4).
Lists as values (rc's `()`, fish's list variables, YSH's `@` splice, Elvish's `$@x`) answer D1 by making the number of words a property of the value rather than of an expansion.
Typed values (PowerShell objects, Nushell records and tables, Elvish value channels) answer D2 and D4 by changing what a pipe carries, and exceptions (PowerShell `try`, Elvish `try`, YSH `try` with `_error`) answer D3 by giving errors a channel that is not the exit status.
The last box is the price: every one of these shells still has to run external programs that only speak bytes, so each defines a conversion boundary, and none of the bytes-versus-values boundaries is the same.

## How it works

### The baseline contract, with the sources

POSIX.1-2024 fixes the baseline that every modern shell reacts to.

- Values: "Parameters can contain arbitrary byte sequences, except for the null byte" (POSIX.1-2024 XCU 2.5).
  A variable has no type and no length separate from its bytes.
- The only list: `"$@"` expands "to the positional parameters, starting from one, initially producing one field for each positional parameter that is set", and with no positional parameters "the expansion of '@' shall generate zero fields, even when '@' is within double-quotes" (POSIX.1-2024 XCU 2.5.2).
  `"$*"` joins the same fields into one with the first character of `IFS`.
- Re-splitting: after parameter, command, and arithmetic expansion, "the shell shall scan each field containing results of expansions and substitutions that did not occur in double-quotes for field splitting; zero, one or multiple fields can result" (POSIX.1-2024 XCU 2.6.5).
  An entirely empty unquoted expansion yields zero fields, a quoted one yields one empty field, and nothing in the value says which was meant.
- Pipes carry bytes: the shell connects standard output to standard input "as if by creating a pipe" and waits for the last command; the pipeline status is the last command's unless `pipefail` is on (POSIX.1-2024 XCU 2.9.2).
  `pipefail` entered the standard only in Issue 8: the `set` page says "Austin Group Defect 789 is applied, adding -o pipefail".
- Errors are a number: a command killed by a signal gets a status above 128, and otherwise the status is the `WEXITSTATUS` value, which "for C programs ... is equal to the result of performing a modulo 256 operation on the value passed to _Exit(), _exit(), or exit()" (POSIX.1-2024 XCU 2.8.2).
  Not found is 127 and found-but-not-executable is 126 (same section).

`set -e` is the only built-in way to turn that number into control flow, and the standard writes its exceptions into the option itself: it "shall be ignored when executing the compound list following the while, until, if, or elif reserved word, a pipeline beginning with the ! reserved word, or any command of an AND-OR list other than the last", and the failure of one command inside a multi-command pipeline does not count, only "the failure of the pipeline itself" (POSIX.1-2024 XCU 2.15, `set`, option `-e`).
The errexit mechanics are covered in [[errexit-Semantics-and-Exceptions]]; here they matter as the design defect.

### Why the exceptions cannot be fixed in place: dash

dash implements the exemption as a flag threaded through the evaluator (dash `src/eval.c`, `evaltree`, from the GitHub mirror at tklauser/dash as fetched 2026-11-28, whose `configure.ac` says 0.5.11; the `EV_TESTED` lines below are quoted from that file).

- `evaltree(n, flags)` sets `checkexit = ~flags & EV_TESTED` for a simple command, subshell, background, or pipeline node, and at the end runs `if (eflag && checkexit && status) goto exexit;`, so a failure exits only when the node was not evaluated under `EV_TESTED`.
- The `NIF` case evaluates the condition with `evaltree(n->nif.test, EV_TESTED)`, and `NNOT` evaluates its operand with `EV_TESTED`.
- For `NAND`, `NOR`, and `NSEMI` the left operand gets `(flags | ((isor >> 1) - 1)) & EV_TESTED`, which sets `EV_TESTED` for `&&` and `||` and keeps the incoming flag for `;`.
- `evalloop` evaluates a `while` or `until` condition with `EV_TESTED` and the body with `flags & EV_TESTED`.
- `evalfun` runs a function body with `evaltree(func->n.ndefun.body, flags & EV_TESTED)`, so the flag set by `if f; then` flows into every command in `f`.

That last line is the "disabled errexit quirk": the callee does not know it is being tested, so `set -e` inside it silently stops working, and no local edit to the function restores it.
The lab's `errexit` mode proves the observable result in every host shell it was run under (macOS `/bin/sh`, bash 5.3.15, dash 0.5.13.5, ksh93u+ 2012): `plain=[] cond=[reached yes after]`.
YSH's author gives it a section of its own, "Design Mistake: The Disabled errexit Quirk", and writes "We can't fix this decades-old bug in shell. Instead we disallow dangerous code with strict_errexit" (Oils `error-handling.html`).

### Axis 1: lists instead of strings (D1)

rc made lists the value type.
Its paper says rc "provides variables whose values are lists of arguments - that is, arrays of strings", and calls this "the principal difference between rc and traditional UNIX command interpreters" (Duff, "rc - The Plan 9 Shell", Variables).
rc also separates the empty list from the list of one empty string: `empty=()` "to a list containing no strings" and `null=''` "to a list containing a single string, but the string contains no characters" (same section).
That is exactly the distinction POSIX sh makes only through quoting, and the lab's `empty` mode shows it: `unquoted=0 quoted=1 at=0 star=1`.
The history of rc and es belongs to [[rc-and-es]]; this note only takes the design lesson.

fish keeps lists and removes the splitting step: "Unlike other shells, fish does not do 'word splitting' - elements in a list stay as they are, even if they contain spaces or tabs" (fish 4.9.3 docs, `language`, Lists).
An unquoted variable "will expand to as many arguments as they have elements", so an empty list expands to nothing, and an empty string is one empty argument (`set e ''` has `count` 1, `set u` has `count` 0; measured below).
fish also removes IFS from command substitution: output is split on newlines, "the value of `$IFS` is not used"; and setting `IFS` empty to disable even that is deprecated in favor of `string split` and `string split0` (fish 4.9.3 docs, Command substitution).
It keeps one hazard of the old model: a command substitution is still line framed, so a file name with a newline in it becomes two arguments; the docs show `string split0` for NUL-delimited data.

YSH splices a typed array into a command with `@`: `var myarray = :| ale bean |` then `write S @myarray E` prints four lines, and `@[split('ale bean')]` splices an expression (Oils `ysh-tour.html`, "Arrays of Strings").
Elvish makes a variable one value and makes the list explicit: `put $li` prints `[lorem ipsum foo bar]` while `put $@li` "evaluates to all the elements within the list", called exploding (Elvish 0.21.0 `language`, Variable use).

The common mechanism: the number of words is stored in the value, so no later expansion has to guess.
The cost: every list-to-external-command boundary is still an argv of strings, so the structure ends at `execve`.

### Axis 2: typed values and what a pipe carries (D2, D4)

Jeffrey Snover's Monad Manifesto (dated Aug 8, 2002, version 1.2; the design document that became PowerShell) states the objection precisely: in `a | b | c` the first command did not do what the admin wanted, because "the stand-alone executables tightly bind three operations together: 1) getting objects; 2) processing objects; 3) outputting results as text", and downstream stages "must use text manipulation utilities to try to get back to the original objects".
His term for the failure mode is "prayer based parsing": cut the first three lines, take columns 30 to 40, and hope that the spaces are not tabs.
The manifesto's answer: "Instead of piping unstructured text, we pipe .Net objects", with reflection supplying the properties, and legacy commands integrate because "text streams are merely one type of .Net Object stream" (Monad Manifesto, sections 3 and 4.2, and the pipeline overview).

PowerShell's pipeline, as documented today (about_Pipelines):

- Objects are sent "one at a time", and any `IEnumerable` is enumerated automatically.
  Exceptions: hash tables and `IDictionary` types need `GetEnumerator()`, and `String` is not enumerated even though it implements `IEnumerable`.
- A downstream cmdlet binds input to parameters by type (`ByValue`) or by property name (`ByPropertyName`); binding fails if no parameter accepts the object.
- Native commands are in the pipeline too, with a byte-versus-text boundary: before PowerShell 7.4, piping or redirecting raw byte output of a native program converted it to .NET strings, "caused corruption of the raw data output"; from 7.4 the `PSNativeCommandPreserveBytePipe` feature preserves bytes for redirection to a file and for piping to a native command.

Nushell makes tables and records native: "Internally, tables are simply lists of records", and the documented types include integers, floats, strings, booleans, dates, durations, file sizes, ranges, binary, lists, records, tables, closures, and cell-paths (Nushell book, Types of Data).
Its boundary rule is explicit (Nushell book, Pipelines, `external_command | internal_command`).
Data from an external command "will come in as bytes that Nushell will try to automatically convert to UTF-8 text".
If that succeeds, "a stream of text data will be sent to internal_command", and if not, "a stream of binary data will be sent".
`describe` calls the result a "byte stream".
The other direction is documented as a trap: piping `ls /usr/share/nvim/runtime/ | get name | ^grep tutor | ^ls -la $in` fails because the structured value is rendered to text with box-drawing borders before it reaches the external command; `to text` is the explicit conversion (same page).
On Linux and macOS a signal-killed external has no exit code, so Nushell reports the negated signal number: `SIGTERM` is `-15`, in `$env.LAST_EXIT_CODE` and in the `exit_code` from `complete` (same page).

Elvish splits the pipe in two: each IO port "combines a traditional file object, which conveys bytes, and a value channel, which conveys values", both connected by `a | b`, and value channels "only work inside the Elvish process, and are not accessible to external commands" (Elvish 0.21.0 `language`, IO ports and Pipeline).
Output capture `(cmd)` collects values and, for bytes, "strips the last newline (if any), and split them by newlines"; the docs warn that ordering between value output and byte output "might not agree with the order in which they happened", and that `(echo what)` and `(print what)` are indistinguishable, so `slurp` is needed to keep original bytes.

YSH keeps byte pipes and adds typed values beside them: pipelines "may contain (lines of) text, binary data, JSON, TSV, and more", and `json write (x)` and `json read` convert at the edge (Oils `ysh-tour.html`).

The common mechanism: a shell that wants values must say what a pipe stage may send, and then define a conversion at every edge to a program that only knows bytes.
The cost: that conversion is shell-specific and lossy in one direction (values to text), and nothing in it is standardized.

### Axis 3: errors as values or exceptions (D3)

POSIX gives a status in 0 to 255 and `set -e` with its exceptions, and Bourne-family shells then diverge by adding patches.
Bash adds `PIPESTATUS`, `pipefail`, and `inherit_errexit` (bash 4.4) but, in the YSH author's account, "there are still places where bash will lose an exit code", including `local x=$(false)` (two exit codes, one `$?`) and `diff <(sort left) <(sort right)` (three exit codes, one `$?`) (Oils `error-handling.html`, "Fundamental Problems").
That page also names the meaning problem: `grep`, `test`, and `diff` use a boolean paradigm (1 means false, 2 means error) while most utilities use a failure paradigm, so `if grep 'class\(' *.py; then ...; else echo 'not found is a lie'; fi` conflates grep status 2 with status 1.

The modern answers differ in kind:

- fish keeps statuses but makes them richer: `$status` is the last foreground job's status, `$pipestatus` "a list of exit statuses of all processes that made up the last executed pipe" (fish 4.9.3 docs, Special variables), and a wildcard that matches nothing fails the command with a nonzero `$status` and a warning, "like what bash does with `shopt -s failglob`".
  A command substitution that exceeds the 1 GiB read limit fails the whole outer command with `$status` 122 (fish 4.9.3 docs, Command substitution).
- PowerShell has a second channel: "statement-terminating" errors stop the statement and "script-terminating" errors unwind the call stack; both are caught by `try`/`catch`/`finally`; and `$ErrorActionPreference` set to `SilentlyContinue` or `Ignore` can suppress even `throw` (about_Try_Catch_Finally).
  The page scopes `try` to terminating errors, so an error that is not terminating is outside what it handles.
- Elvish throws exceptions: a failed external command is `Exception: ls exited with 2`; in a pipeline "the other commands will continue to execute as normal" and afterwards one exception, or a composite one, is thrown, but an exception from writing to a closed downstream pipe is suppressed, which is Elvish's built-in answer to the `SIGPIPE` problem (Elvish 0.21.0 `language`, 9.1 Pipeline exception).
  `?(cmd)` is an exception capture: it evaluates to the exception the chunk throws, and `$ok` is the success value.
- Nushell removes `&&` and `||` from command lists: its parser rejects `cmd1 && cmd2` with the error `nu::parser::shell_andand` and tells you to use `cmd1; cmd2`, "since a failing command stops the rest", and `try { cmd1 } catch { cmd2 }` for `||` (Nushell book, Thinking in Nu).
- YSH keeps `errexit` but turns it on by default and closes the gaps: "It never silently ignores an error, and it never loses an exit code."
  `try { ... }` is a builtin that takes a block and sets `_error` (its `_error.code` is different from `$?`), and the handler may also inspect `_pipeline_status` and `_process_sub_status`; `boolstatus` aborts unless the status is 0 or 1; expression errors such as `42 / 0` give status 3; and the options `strict_errexit`, `command_sub_errexit`, `process_sub_fail`, and `sigpipe_status_ok` (on by default in YSH, so `yes | head` is not an error) are separable, so `shopt --set strict:all` can lint scripts run under bash (Oils `error-handling.html`, 0.38.0).
  YSH has `try` but no `catch` by design: `try` must be a builtin so that it does not need a specially parsed keyword, and the handler needs to choose among `_error.code`, `_pipeline_status`, and `_process_sub_status`.

The common mechanism: errors need an identity that is not a number between 0 and 255.
The cost: external programs still only return that number, so every typed shell has a table that maps a status, or a signal, to an error value.

### Axis 4: parse model and orthogonality

fish's design document is the clearest statement of the "small orthogonal language" position (fish 4.9.3 docs, Design, the law of orthogonality and the law of user focus).
On substitutions it says "fish only supports command substitution, the others can be achieved either using a block or the psub shellscript function".
On the grammar it says "There should only be one type of input to the shell, lists of commands", with loops, conditionals, and variable assignments all "performed through regular commands".
Its `psub` "creates a temporary file, stores the output of the command in that file and prints the filename" (fish 4.9.3 docs, `language`, Command substitution).

Nushell and Elvish take the opposite step toward a compiled-language model: Nushell has "a single Parsing stage for each expression or file" before evaluation, so `source` needs a path that is a parse-time constant, and `source $"($my_path)/common.nu"` fails with `nu::shell::not_a_constant` (Nushell book, Thinking in Nu).
Elvish checks local variables statically: `echo $x` for a nonexistent `x` gives `Compilation error: variable $x not found` before anything runs (Elvish 0.21.0 `language`, Variable use), which is what `set -u` does in POSIX sh only at the moment of use.

YSH interleaves three sub-languages instead: "YSH has interleaved word, command, and expression languages", with typed arguments in parentheses (`json write (x)`) beside string arguments (Oils `ysh-tour.html`).

### Axis 5: compatibility strategy

Three strategies appear, and the choice decides who can adopt the shell.

1. Replace: fish, PowerShell, Nushell, and Elvish run no Bourne scripts.
   Nushell even maps bash operators to its own spelling in parser errors (`2>&1`, `&&`, `||`), so that migrating users get a pointer, not a silent misparse.
2. Superset with an upgrade path: Oils ships OSH as the compatible language and YSH as the new one, selected by option groups such as `ysh:upgrade` and `strict:all` (Oils `error-handling.html`); "Until 2023, YSH was called the 'Oil language'" (Oils `ysh-tour.html`).
3. Lint and run: because `strict_errexit` is "like a linter at runtime", it improves "your shell programs, even if you run them under another shell like bash" (Oils `error-handling.html`).

### What the lab measures

The lab runs only POSIX-family shells, so it can only prove the baseline, which the modern shells then differ from.
`design_probes.sh` has six modes, each asserted by a test: `list` (a list encoded as a string re-splits), `empty` (zero words versus one empty word), `records` (newline framing versus argv and NUL framing), `errexit` (the exemption in conditions), `pipe` (`pipefail`), and `types` (the operator chooses the type).
One more test checks the one-byte status through every installed `awk` (`exit 257` arrives as 1).

## Numbers and limits

| Quantity | Value | Source |
|---|---|---|
| Exit status range | 0 to 255; C `exit(n)` gives `n` modulo 256; a signal death is above 128 and may exceed 255 | POSIX.1-2024 XCU 2.8.2 |
| Not found, not executable | 127, 126 | POSIX.1-2024 XCU 2.8.2 |
| `awk 'BEGIN { exit 257 }'` | status 1 | measured on macOS 27.3 arm64 with awk 20200816 (one true awk) |
| POSIX `pipefail` | added in Issue 8 (2024) by Austin Group Defect 789 | POSIX.1-2024 `set` page |
| Fish command substitution limit | 1 GiB, then status 122 and the whole command fails | fish 4.9.3 docs, Command substitution (as of 2026-11) |
| PowerShell native byte pipe | preserved from 7.4 (`PSNativeCommandPreserveBytePipe`); before, converted to .NET strings | about_Pipelines (as of 2026-11) |
| Signal-killed external in Nushell | negated signal number on Linux and macOS, for example `-15` for `SIGTERM` | Nushell book, Pipelines (as of 2026-11) |
| YSH statuses | 2 syntax errors, 1 most runtime failures, 3 expression evaluation errors | Oils `error-handling.html` 0.38.0 |
| Current releases | fish 4.9.3 (2026-09-08), PowerShell 7.7.0 (2026-11-10), Nushell 0.117.0 (2026-11-10), Elvish 0.21.0 (2024-08-14), Oils 0.38.0 | GitHub release API for the first four, `oils.pub` doc banner for Oils, fetched 2026-11-28 |
| `list` probe | `list=3 string=4`, native zsh `string=1` | lab, bash 3.2.57, bash 5.3.15, dash 0.5.13.5, zsh 5.9.2, ksh93u+ 2012 |
| `records` probe | `argv=2 lines=3 nul=2` | lab, same shells |

No performance numbers appear here: the claims of this note are about semantics, and a typed shell's speed against a byte pipeline depends on the workload and was not measured.

## Portability

Rows are shells; cells for the six lab probes are what the lab printed on macOS 27.3 arm64 (2026-11-28, repeated on 2026-11-29) or a cited source; shells that were not run are not tabulated.
POSIX requires the result in the first row for the probes it specifies (2.5.2, 2.6.5, 2.15 `set`, and `test`); native zsh is the documented exception for splitting.

| Shell | `list` string vs list | `empty` | `records` | `errexit` in `if f` | `pipefail` | `types` |
|---|---|---|---|---|---|---|
| POSIX sh (spec) | splits (2.6.5) | `0 1 0 1` (2.5.2, 2.6.5) | n/a | exempt (`set -e`) | in Issue 8 | by operator (`test`) |
| macOS bash 3.2.57 (`/bin/sh`) | 3 vs 4 | `0 1 0 1` | `2 3 2` | exempt | supported (1) | `0 1` |
| bash 5.3.15 | 3 vs 4 | `0 1 0 1` | `2 3 2` | exempt | supported (1) | `0 1` |
| zsh 5.9.2 native | 3 vs 1 (no splitting) | `0 1 0 1` | `2 3 2` | exempt | supported (1) | `0 1` |
| zsh 5.9.2 `--emulate sh` | 3 vs 4 | `0 1 0 1` | `2 3 2` | exempt | supported (1) | `0 1` |
| dash 0.5.13.5 (Homebrew) | 3 vs 4 | `0 1 0 1` | `2 3 2` | exempt | supported (1) | `0 1` |
| ksh93u+ 2012 (`/bin/ksh`) | 3 vs 4 | `0 1 0 1` | `2 3 2` | exempt | supported (1) | `0 1` |
| fish 4.9.3 | list of 3, no splitting; `$status 0`, `$pipestatus 1 0` | `count` 1 for `''`, 0 for an unset list | `count d/*` 2, line count 3 | no `set -e`; n/a | n/a (`$pipestatus`) | `test 007 -eq 7` 0, `test 007 = 7` 1 |

The lab decides which shells have `pipefail` by feature detection (`(set -o pipefail)` in a subshell) and asserts `pipefail=unsupported` where it fails, so no shell name is assumed.
From sources: mksh documents `pipefail` in mksh(1), yash and ksh93u+m have it (measured in the shell matrix), posh 0.14 has none (its Debian man page lists no such option), and BusyBox ash has it when built with `ASH_BASH_COMPAT` (`BASH_PIPEFAIL` in `shell/ash.c`), so the lab expects `pipefail=unsupported` for posh and for a BusyBox build without that option.

Utility notes for the lab itself:

- `wc -c` and `wc -l` pad their output with spaces on macOS (measured: `       3`), so the probe strips spaces with `tr -d ' '` before comparing.
- `tr -cd '\0'` and `printf '%s\0'` work on macOS (measured).
- `awk 'BEGIN { exit 257 }'` is exercised against every awk that `lab_awks` finds on the host running the lab.

The modern shells compared with each other (as of 2026-11, from their documentation):

| Property | fish 4.9.3 | PowerShell 7.7 | Nushell 0.117 | Elvish 0.21 | YSH (Oils 0.38) |
|---|---|---|---|---|---|
| Word splitting of variables | none | none (values are objects) | none | none | none for typed values; OSH keeps POSIX |
| Core value | list of strings | .NET object | table, record, list, typed scalars | typed values, one value per variable | typed values plus strings |
| Pipe carries | bytes | objects, bytes to native commands from 7.4 | values; bytes from externals | bytes and values on separate channels | bytes (lines, JSON, TSV) |
| Error model | `$status`, `$pipestatus` | terminating and non-terminating errors, `try` | `try`/`catch`, no `&&` | exceptions | `errexit` on, `try`, `_error` |
| Runs POSIX scripts | no | no | no | no | OSH yes, YSH no |

## Worked example

The lab is [lab](../labs/24-modern-shell-language-design/).
It has `design_probes.sh` (six modes) and `design_probes.bats` (eight tests).
Simplified excerpt of two modes (the file has the full text, with ShellCheck directives):

```sh
case $mode in
  list)
    set -- 'a b' '' 'c d'
    real=$#
    encoded=$(printf '%s ' "$@")
    set -- $encoded
    printf 'list=%d string=%d\n' "$real" "$#"
    ;;
  records)
    d=$(mktemp -d "${TMPDIR:-.}/probe.XXXXXX") || exit 1
    : >"$d/plain"
    : >"$d/two${nl}lines"
    (
      cd "$d" || exit 1
      set -- ./*
      argv=$#
      lines=$(printf '%s\n' ./* | { n=0; while IFS= read -r _; do n=$((n + 1)); done; echo "$n"; })
      nul=$(printf '%s\0' ./* | tr -cd '\0' | wc -c | tr -d ' ')
      printf 'argv=%d lines=%s nul=%s\n' "$argv" "$lines" "$nul"
    )
    rm -rf "$d"
    ;;
esac
```

Output captured on 2026-11-28 by running `design_probes.sh MODE` under macOS `/bin/sh` (bash 3.2.57) with the six modes in order, and the identical lines under dash 0.5.13.5, bash 5.3.15, zsh 5.9.2 `--emulate sh`, and `/bin/ksh` (ksh93u+ 2012):

```text
list=3 string=4
unquoted=0 quoted=1 at=0 star=1
argv=2 lines=3 nul=2
plain=[] cond=[reached yes after]
plain=0 pipefail=1
numeric=0 string=1
```

Native zsh 5.9.2 printed `list=3 string=1` for the first line and the same five lines after it.
The bats file asserts the same strings, with an explicit `zsh` arm for the first test and a feature-detected branch for `pipefail`.
Bats run on the host (`bats design_probes.bats`, default `LAB_SHELL`): `1..8` and eight `ok` lines.

The same probes in fish 4.9.3, run once on the same machine as a one-off outside the lab (`fish --no-config probe.fish`, files in a scratch directory):

```text
list= 3
<a b>
<>
<c d>
empty-string= 1 empty-list= 0
argv= 2
lines= 3
status=0 pipestatus=1 0
numeric=0
string=1
```

The three-element list keeps its empty element and its element with a space, because the list is the value; the line count of `printf '%s\n' d/*` is still 3 for two files, because a pipe is still bytes; and `$pipestatus` is `1 0` where POSIX sh has only `0`.

## Pitfalls

> [!warning] errexit disabled inside a function called from a condition
> Trigger: `set -e` at the top, then `if check_config; then ...` where `check_config` runs several commands.
> Symptom: a failing command in the middle of the function is ignored, the function returns the status of its last command, and the script proceeds.
> Fix: make each step explicit with `|| return 1`, or keep the function to one command; YSH's `strict_errexit` refuses such code outright.
> Source: POSIX.1-2024 XCU 2.15 `set -e`; dash `evalfun`; Oils `error-handling.html`.

> [!warning] A status that is lost in a declaration
> Trigger: `local x=$(false)` in bash or another shell that supports `local`.
> Symptom: two exit codes but one `$?`, and the status of `local` replaces the status of the substitution, so `set -e` never fires.
> Fix: declare, then assign (`local x; x=$(cmd)`); YSH's `strict_errexit` disallows command substitution in assignment builtins.
> Source: Oils `error-handling.html`, "Rule to Prevent the `local x=$(false)` Pitfall".

> [!warning] Error or false: if grep
> Trigger: `if grep 'class\(' *.py; then` with a pattern that grep rejects.
> Symptom: grep exits 2 for the syntax error, `if` treats every nonzero status as false, and the script reports "not found is a lie".
> Fix: test the status with `case $?` for 0, 1, and other, or use YSH `boolstatus`.
> Source: Oils `error-handling.html`.

> [!warning] Piping structured data into a byte program
> Trigger: in Nushell, `ls /usr/share/nvim/runtime/ | get name | ^grep tutor | ^ls -la $in`.
> Symptom: `ls` receives the rendered table, border characters included, and fails with `No such file or directory`.
> Fix: convert at the edge on purpose (`to text`) or stay inside Nushell commands.
> Source: Nushell book, Pipelines.

> [!warning] Native command bytes through the PowerShell pipeline before 7.4
> Trigger: `curl -s -L $uri > powershell.tar.gz`, or `curl -s -L $uri | tar -xzvf - -C .`, in PowerShell older than 7.4 (the page's own examples).
> Symptom: the output of the native program was converted to .NET strings, "caused corruption of the raw data output".
> Fix: use 7.4 or later, which preserves bytes for redirection to a file and for piping to a native command, or let the tool write the file itself.
> Source: about_Pipelines, "Using native commands in the pipeline".

> [!warning] A PowerShell preference can hide throw
> Trigger: setting `$ErrorActionPreference` to `SilentlyContinue` or `Ignore` for a whole script that relies on `try` and `catch`.
> Symptom: the error "doesn't propagate and execution continues at the next statement", so the `catch` block never runs.
> Fix: scope any preference change to the call that needs it, and treat an error that is not terminating as outside `try`.
> Source: about_Try_Catch_Finally (the note on `$ErrorActionPreference`).

> [!warning] fish globs fail loudly
> Trigger: a `for` loop or command with `*.txt` where nothing matches.
> Symptom: in fish the command is not executed, `$status` is nonzero, and a warning prints; `set`, `path`, `count`, and `for` are exceptions that expand to nothing.
> Fix: guard with `count *.txt` or accept the exception for `for`; scripts ported from bash that relied on the literal pattern need a rewrite.
> Source: fish 4.9.3 docs, Wildcards.

> [!warning] Elvish byte and value outputs interleave in capture
> Trigger: an output capture `(...)` of a chunk that writes both values and bytes.
> Symptom: the order of the captured items does not match the order they were produced.
> Fix: capture bytes and values separately, or use `slurp` to keep bytes intact.
> Source: Elvish 0.21.0 `language`, Output capture.

> [!warning] Environment strings that are code: Shellshock
> Trigger: bash importing exported functions from the environment, with an attacker-controlled variable value (for example an HTTP header turned into a CGI variable).
> Symptom: GNU Bash through 4.3 "processes trailing strings after function definitions in the values of environment variables, which allows remote attackers to execute arbitrary code" (CVE-2014-6271, published 2014-09-24).
> Fix: patched bash; avoid putting untrusted data in environment variables that a shell will parse; prefer interpreters that do not serialize functions as strings.
> Source: NVD CVE-2014-6271.

## Security and robustness

- A string-only value model makes data and code share a type: every `eval`, every `$(...)` result used as a command, and every environment variable a shell parses (Shellshock above) is a place where data becomes syntax.
  Typed shells narrow the surface by keeping lists as lists, but they all still call `execve` with strings, so injection through an argument that starts with `-` and through a `sh -c` string survives; no shell removes it.
- Typed shells change what a missing quote does: in POSIX sh an unquoted `$f` is a splitting-and-globbing bug and a possible injection; in fish, Nushell, and Elvish the same text is one value.
  That moves the audit from "is it quoted" to "does this value cross into a byte or `sh -c` context unconverted".
- Error handling is a safety property: a script that continues after a failed `cd` or a failed download runs the next command in the wrong place.
  YSH's rule that it "never silently ignores an error, and it never loses an exit code" is the strongest stated guarantee among the shells surveyed; fish and plain POSIX sh rely on the author to check.
- Treat any claim that a modern shell is "safer" as a claim about one class of bug: word splitting, silent error loss, or unquoted globbing.
  None of the shells surveyed sandbox the commands they run, and each one adds its own parser and its own quoting rules at the byte boundary.

## The principal's view

The decision has two separate parts that teams often merge: the interactive shell and the scripting language.
Pick the interactive shell for ergonomics; pick the scripting language by the boundary its programs have to cross.

- Scripts that must run on stock hosts, containers, and CI images: POSIX sh, written to the constraints in [[Shell-Style-Guides]], with the failure modes of this note (re-splitting, one-byte status, disabled errexit) designed around rather than wished away.
  The portability win is real; the cost is the defect list above, paid in review time.
- Scripts that exceed one screen of logic, parse structured data, or need exceptions: Python or Go, not a more elaborate shell, because the typed shells do not run on the stock host either.
- Windows or mixed fleets where the managed object model is the interface (services, registry, Active Directory): PowerShell, because the objects are the API, as Snover's design argued.
- Interactive and data exploration work: Nushell, Elvish, or fish are reasonable choices, and none of them forces a decision about what your production scripts use.
- A large legacy shell estate you want to harden without a rewrite: OSH with `strict:all` as a runtime linter, or ShellCheck plus the practices in [[Error-Handling-Patterns]], is cheaper than a migration.
  YSH is the choice only when the scripts can change language.

The trade-off to name: correctness inside the language against reach outside it.
A typed shell makes the common bug (a list that contains a space) impossible and the common integration (a byte program that expects argv and text) a conversion you now own.
Another trade-off: Nushell, Oils, and Elvish are all pre-1.0 (0.117.0, 0.38.0, 0.21.0 as of 2026-11), so pin the version and expect syntax changes, in contrast to the POSIX baseline.
Use a different tool when the data is already text records, where [[Miller]], `jq` ([[jq-Language]]), or `awk` over the byte stream is simpler than any shell, and see [[When-to-Stop-Using-Text-Tools]] for the line.

## Interview questions

> [!question] L5: A bash script runs `for f in $(ls)` and fails on a file named `my report.txt`; why, and how do fish and POSIX sh each avoid it?
>
> > [!success]- Answer
> > In POSIX sh the unquoted command substitution result is field split (POSIX.1-2024 XCU 2.6.5), so `my report.txt` becomes two words.
> > The POSIX fix is a glob (`for f in ./*`) or `find ... -exec`, which never re-splits.
> > In fish the substitution splits on newlines only and the loop variable holds each element as-is, so the space survives, but a newline in a name still splits it.
> >
> > Follow-up: What does the file `two\nlines` do to each approach?

> [!question] L5: Predict the output of this script under dash, and under native zsh.
>
> ```sh
> set -- 'a b' '' 'c d'
> real=$#
> encoded=$(printf '%s ' "$@")
> set -- $encoded
> printf 'list=%d string=%d\n' "$real" "$#"
> ```
>
> > [!success]- Answer
> > dash and every POSIX-conforming shell print `list=3 string=4`: the unquoted `$encoded` is `a b  c d `, which splits into `a`, `b`, `c`, `d`.
> > Native zsh prints `list=3 string=1` because it does not field split unquoted parameters unless `SH_WORD_SPLIT` is set; `zsh --emulate sh` prints 4.
> >
> > Follow-up: How would you build the list so that the count stays 3?

> [!question] L5: What is the exit status of `false | true` with and without `pipefail`?
>
> > [!success]- Answer
> > Without `pipefail` the status is that of the last command, 0 (POSIX.1-2024 XCU 2.9.2).
> > With `pipefail` it is the last nonzero status, 1.
> > `pipefail` is in POSIX only since Issue 8, so older shells lack it: dash 0.5.11's `src/eval.c` has no `pipefail`, and posh 0.14 lists no such option in posh(1).
> >
> > Follow-up: Why does `pipefail` make `yes | head` look like a failure, and what do bash and YSH do about it?

> [!question] L6: Debug this script: it prints `ok` even when `cfg` has no `ready` line.
>
> ```sh
> set -e
> check() { grep -q ready "$1"; echo checked; }
> if check cfg; then echo ok; fi
> ```
>
> > [!success]- Answer
> > `check` is called as the condition of an `if`, so `set -e` is ignored in its body (POSIX.1-2024 XCU 2.15 `set`); `grep` fails but the function continues to `echo checked`, whose status 0 becomes the function's status.
> > In dash this is `evalfun` passing `flags & EV_TESTED` into the body.
> > Fix: make the function a single command (`check() { grep -q ready "$1"; }`) or write `grep -q ready "$1" || return 1`.
> >
> > Follow-up: What does YSH's `strict_errexit` do with this code?

> [!question] L6: Why can't a Bourne-family shell add exceptions without breaking existing scripts?
>
> > [!success]- Answer
> > The status is the only error channel and it is one byte (POSIX.1-2024 XCU 2.8.2), and scripts use `$?`, `if cmd`, and `||` for control flow with the exemptions that `set -e` defines.
> > Changing any of those changes the meaning of a script that already runs, so YSH adds new builtins and options (`try`, `boolstatus`, `strict_errexit`) behind option groups instead.
> > The Oils author's rule is that a semantic change needs a syntax change: `if boolstatus foo` is spelled differently from `if foo`.
> >
> > Follow-up: What does `try` set so that `$?` does not have to change meaning?

> [!question] L6: PowerShell pipes objects and Unix pipes bytes; what breaks at the boundary, and what did PowerShell 7.4 change?
>
> > [!success]- Answer
> > When a native command's output enters a cmdlet, it is text (strings); when objects reach a native command, they are rendered to text.
> > Before 7.4, binary output of a native command was converted to .NET strings and corrupted; from 7.4 `PSNativeCommandPreserveBytePipe` preserves bytes between native commands and for redirection (about_Pipelines).
> > Anything between two cmdlets stays objects, so `Where-Object` and `Sort-Object` work by property.
> >
> > Follow-up: Which objects does PowerShell not enumerate when piped, and what does that do to `Measure-Object`?

> [!question] L7: Your team owns 400 shell scripts in CI and proposes Nushell for new automation; what do you decide?
>
> > [!success]- Answer
> > Separate the interactive choice from the script choice; keep POSIX sh or bash for anything running on images you do not control, since Nushell and the other typed shells do not run there and are pre-1.0 and still changing syntax (Nushell 0.117.0, as of 2026-11).
> > Allow Nushell where the runtime is under your control and the work is structured data (JSON, tables), where its types remove a parse step.
> > Define the boundary rule up front: external commands exchange bytes, converted explicitly (for example with `to text` on the way out).
> > Measure migration cost as review time plus a second toolchain to patch, not as lines saved.
> >
> > Follow-up: What would make you choose YSH instead?

> [!question] L7: Design a pipe for a shell that wants typed values and still runs `grep`; what do you specify?
>
> > [!success]- Answer
> > Specify the conversion at each edge, because the external program only knows bytes.
> > Elvish keeps two channels per port and says value channels never reach external commands; Nushell keeps one stream and converts external bytes to UTF-8 text or binary and renders values to text on the way out; PowerShell converts both ways and preserves bytes natively since 7.4.
> > Decide framing explicitly (lines or NUL; the lab shows a newline-framed stream miscounts a name containing a newline), a rule for invalid UTF-8, and how a signal death maps to an error value (Nushell uses the negated signal number).
> >
> > Follow-up: What is lost when a value is rendered to text and parsed back?

> [!question] L6: Why is an exit status of 256 the same as 0, and what does that imply for a shell with exceptions?
>
> > [!success]- Answer
> > `wait` delivers the status in a byte, so the exit value is taken modulo 256 (POSIX.1-2024 XCU 2.8.2; the lab shows `awk 'BEGIN { exit 257 }'` returns 1).
> > Any richer error from a child program has to travel out of band (a message on stderr, a file, JSON), because the status cannot carry it.
> > A shell with exceptions can raise its own, but a failed external program is still a number that the shell must convert, as Elvish does with `ls exited with 2`.
> >
> > Follow-up: What does a shell report for a command killed by `SIGTERM`, and how do bash, ksh93, yash, and Nushell differ?

## Related

Prerequisites: [[Program-Design-in-the-UNIX-Environment]]
Next: [[Choosing-a-Shell]]
See also: [[rc-and-es]], [[Bourne-Shell]], [[KornShell-and-POSIX-Standardization]], [[McIlroy-and-Pipes]], [[C-Shell-and-Its-Critique]], [[Thompson-and-PWB-Shells]], [[Field-Splitting-and-IFS]], [[errexit-Semantics-and-Exceptions]], [[Pipelines-and-And-Or-Lists]], [[Fish]], [[Nushell]], [[Elvish]], [[Oils-and-YSH]], [[PowerShell-Pipelines]], [[Unofficial-Strict-Mode-Critique]], [[Error-Handling-Patterns]], [[When-to-Stop-Using-Text-Tools]]

## Further reading

- POSIX.1-2024 XCU chapter 2, https://pubs.opengroup.org/onlinepubs/9799919799/utilities/V3_chap02.html: the baseline every claim here is measured against (2.5, 2.6.5, 2.8.2, 2.9.2, 2.15 `set`).
- Tom Duff, "rc - The Plan 9 Shell", https://doc.cat-v.org/plan_9/4th_edition/papers/rc: the origin of lists as shell values and of the empty-list versus empty-string distinction.
- Jeffrey Snover, "Monad Manifesto" (2002), https://www.jsnover.com/Docs/MonadManifesto.pdf: the argument against text pipelines that became PowerShell.
- PowerShell `about_Pipelines` and `about_Try_Catch_Finally` (Microsoft Learn): the current object pipeline and error model.
- fish documentation, "The fish language" and "Design", https://fishshell.com/docs/current/: lists without word splitting and the orthogonality principle.
- The Nushell book, https://www.nushell.sh/book/: types, pipelines, and the external boundary.
- The Elvish reference, https://elv.sh/ref/language.html: value channels, exceptions, and static variable checking.
- Oils, "YSH Fixes Shell's Error Handling (errexit)", https://oils.pub/release/latest/doc/error-handling.html: the most precise inventory of POSIX and bash error-handling defects, with the fixes.
- dash `src/eval.c`, https://raw.githubusercontent.com/tklauser/dash/master/src/eval.c (mirror of the dash repository): how errexit is a flag in the evaluator.
- NVD, CVE-2014-6271, https://nvd.nist.gov/vuln/detail/CVE-2014-6271: what happens when a shell parses code out of an environment string.
