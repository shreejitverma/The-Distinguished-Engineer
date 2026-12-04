---
type: concept
track: [sde, distinguished]
level:
status: solid
last_reviewed:
sources:
  - "https://git.kernel.org/pub/scm/utils/dash/dash.git/snapshot/v0.5.12.tar.gz"
  - "https://git.kernel.org/pub/scm/utils/dash/dash.git/snapshot/dash-0.5.13.tar.gz"
  - "https://pubs.opengroup.org/onlinepubs/9799919799/utilities/V3_chap02.html"
  - "https://pubs.opengroup.org/onlinepubs/9799919799/utilities/printf.html"
  - "https://github.com/elves/elvish/archive/refs/tags/v0.21.0.tar.gz"
  - "https://api.github.com/repos/elves/elvish/releases"
  - "https://api.github.com/repos/elves/elvish/tags"
  - "https://api.github.com/repos/elves/elvish"
  - "https://services.nvd.nist.gov/rest/json/cves/2.0?keywordSearch=elvish%20shell"
  - "https://services.nvd.nist.gov/rest/json/cves/2.0?cveId=CVE-2021-41088"
  - "https://nvd.nist.gov/vuln/detail/CVE-2021-41088"
  - "https://github.com/elves/elvish/tree/v0.21.0"
  - "https://github.com/elves/elvish/releases/tag/v0.21.0"
---

# Elvish

> [!summary] Claim
> Elvish is not a dialect of `sh`: it is a small statically scoped language whose pipelines carry both bytes and typed values, whose failures are exceptions, and whose expansions never re-parse text, so you adopt it for its own scripts and interactive use and keep POSIX `sh` for anything that must be portable.

Part of [Zsh, Ksh, Dash, and Other Shells](README.md) in [Shell and Unix Engineering](../README.md).

## TL;DR

- Mechanism: a script is parsed and compiled as a whole (every variable and command head is resolved before line 1 runs), then each pipeline stage runs as a goroutine in one process, with an OS pipe for bytes and a Go channel for values (elvish-0.21.0 pkg/eval/compile_effect.go, `pipelineOp.exec`).
- Rule: a non-zero exit of an external command is an exception, an uncaught exception ends the script with status 2 whatever the child's status was, and `exit N` is the only way to choose another status (elvish-0.21.0 pkg/shell/script.go, `script`).
- Trap: nothing is split, re-parsed, or interpolated, so POSIX text pasted into Elvish fails in new ways: `echo "$HOME"` prints `$HOME`, `export X=1` looks for an executable named `export`, and `&&` is a parse error (measured here with Elvish 0.21.0).
- Portability: the language is its own thing and is pre-1.0; the latest release is 0.21.0 from 2024-08-14 (as of 2026-11), it ships as one static Go binary, and no matrix image or standard `/bin/sh` provides it.
- When not to use it: any script that other people's machines must run unmodified (use POSIX `sh`, see [[Dash-and-Bashisms]]), anything that needs `set -e` semantics identical to the rest of your fleet, and any role where a program assumes `$SHELL` is POSIX.

## Mental model

```mermaid
flowchart LR
  A["Script or -c text<br/>UTF-8 only"] --> B["Parse whole chunk"]
  B --> C["Compile<br/>resolve every variable<br/>and command head"]
  C -->|"unknown variable<br/>or bad syntax"| X["Diagnostic on stderr<br/>exit status 2<br/>nothing ran"]
  C --> D["Evaluate pipeline<br/>one goroutine per stage"]
  D --> E{"Stage kind"}
  E -->|"builtin or fn"| F["Same process<br/>byte pipe plus value channel"]
  E -->|"external command"| G["os.StartProcess<br/>bytes only"]
  F --> H["Pipeline collects<br/>exceptions"]
  G --> H
  H -->|"uncaught"| I["Trace on stderr<br/>exit status 2"]
  H -->|"try or capture"| J["Handled by the script"]
```

Source text is rejected as a whole at the parse and compile steps, so a typo in a variable name stops the run before any side effect, which is the opposite of `bash`, which runs the first line before it finds the syntax error on the second.
If the chunk compiles, each pipeline starts one goroutine per stage inside the single Elvish process; builtins and user functions share that process and its variables, while an external command is started with `os.StartProcess` and sees only the byte side of the connection.
Every stage reports success or an exception to the pipeline, which keeps running its other stages, then rethrows the single exception or a composite one.
An exception nobody catches prints a trace and ends the whole run with status 2, and `try`, `?()`, or `fail` are how a script takes control of that flow.

## How it works

### Invocation, script mode, and exit status

`elvish FILE ARGS` and `elvish -c CODE ARGS` run non-interactively: the first argument is the file or the code, the rest go into `$args`, and the RC file is not read (elvish-0.21.0 website/ref/command.md, "Running a script").
`script()` reads the file, rejects it if it is not valid UTF-8 (`errSourceNotUTF8`), parses and compiles it, then evaluates it; any parse error, compile error, or uncaught exception makes it return 2 (elvish-0.21.0 pkg/shell/script.go, `script`).
The shell increments `SHLVL` on start (`incSHLVL` in pkg/shell/shell.go) and the `exec` builtin decrements it before `syscall.Exec` so a replaced process keeps the same level (elvish-0.21.0 pkg/eval/builtin_fn_cmd_unix.go, `execFn`).
Measured with the local 0.21.0 build: `elvish -c 'exit 7'` exits 7, `elvish -c 'sh -c "exit 7"'` prints `sh exited with 7` on stderr and exits 2, and `elvish -c 'false; echo after'` exits 2 without printing `after`.
`-compileonly` parses and compiles without running and returns 2 on a diagnostic; with `-json` it prints the diagnostics as a JSON array of `fileName`, `start`, `end`, and `message` (elvish-0.21.0 pkg/shell/script.go, `errorsToJSON`), which makes it usable as a linter.
A script started through a `#!/usr/bin/env elvish` line gets its path from `(src)[name]` and its arguments in `$args`, measured here.
On `SIGHUP` the shell sends `SIGHUP` to its own process group and exits 0 (elvish-0.21.0 pkg/shell/signal_unix.go, `handleSignal`); while a chunk evaluates, `SIGINT` and `SIGQUIT` cancel a context that the evaluator polls (elvish-0.21.0 pkg/eval/interrupts.go, `ListenInterrupts`).

### Lexical syntax: what is and is not a metacharacter

Source must be UTF-8 (elvish-0.21.0 website/ref/language.md, "Source code encoding").
A single-quoted string doubles the quote to embed one (`'it''s'`), and a double-quoted string supports escapes but no interpolation, so `"$name"` is the four characters `$name`; you concatenate instead, as in `"my name is "$name`.
A bareword may contain letters, digits, and the symbols `!%+,-./:@\_`, which means the backslash is an ordinary character and cannot escape a metacharacter: `echo \*` is a wildcard pattern for names that start with a backslash, and it fails with `wildcard has no match` (measured here).
The metacharacters are `$ * ? ( ) [ ] { } < > ; | &`, plus `~` and `=` under conditions; there is no `&&`, `||`, backtick, `$(...)`, `${...}`, `$?`, or here-document, and each of those is a parse error (measured here).
`and`, `or`, and `coalesce` are special commands with short-circuit evaluation; `(cmd)` is output capture, `?(cmd)` is exception capture, and `{ ... }` with a space after the brace is a lambda while `{a b}` without one is a braced list.
Control structures take lambda-like blocks, so `if COND {` must keep its opening brace on the same line, because a newline ends the command (elvish-0.21.0 website/learn/effective-elvish.md).
A line continuation is a caret followed by a newline, and `#` starts a comment (elvish-0.21.0 website/ref/language.md, "Whitespace").

### Values: strings are bytes, everything else is typed

A string is a possibly empty sequence of bytes; numbers, lists, maps, booleans, `$nil`, exceptions, files, and functions are separate types (elvish-0.21.0 website/ref/language.md, "Value types").
Numbers have no literal syntax: you build one with `num`, integers and rationals are exact and limited only by memory, and floats are IEEE 754 doubles, so `+ 0.1 0.2` prints `0.30000000000000004` (measured here).
An integer with a leading zero is parsed as octal, so `num 010` is 8, and the reference marks that as subject to change (elvish-0.21.0 website/ref/language.md, "Number", issue 1372 as cited there, although the link itself points at `b.elv.sh/1371`).
Lists and maps are immutable persistent data structures: `set li[0] = x` is sugar for rebuilding `$li` with `assoc`, and the vector is a Go port of Clojure's 32-way persistent vector with `chunkBits = 5` (elvish-0.21.0 pkg/persistent/vector/vector.go).
Assignment therefore behaves like copying, and `var li2 = $li` followed by `set li[0] = lorem` leaves `$li2` unchanged (elvish-0.21.0 website/learn/unique-semantics.md, "Assignment Semantics").
Because a string is bytes, a value with an embedded NUL cannot be an argument to an external command: `sh -c 'echo hi' "a\x00b"` fails with `fork/exec ...: invalid argument` (measured here, Go's `os.StartProcess`).
Invalid UTF-8 survives in strings: `put (printf "\377\n")` shows `"\xff"` (measured here).

### Expansion: nothing is split and nothing is re-parsed

An unquoted variable use evaluates to exactly the values it holds, so `var f = "a b  c"` passed to `sh -c 'echo "argc=$#"' sh $f` gives `argc=1` (measured here); POSIX instead splits the unquoted result on `IFS` (POSIX.1-2024 XCU 2.6.5).
A list is passed as many arguments by exploding it with `$@li`, which is explicit, not implicit.
Compounding concatenates and, when an operand yields several values, produces the Cartesian product: `put {a b}-{1 2}` yields `a-1 a-2 b-1 b-2` (elvish-0.21.0 website/ref/language.md, "Compounding").
Tilde expansion applies only at the start of a compound expression, and wildcards come last, so the order is literals and captures, then indexing, then compounding, then tilde, then wildcard (elvish-0.21.0 website/ref/language.md, "Order of evaluation").
A wildcard that matches nothing throws an exception, where POSIX leaves the pattern unchanged (POSIX.1-2024 XCU 2.14.3); `*[nomatch-ok]` restores the lenient behavior, `*[match-hidden]` includes dotfiles, and `**` crosses directory boundaries.
Output capture splits the captured bytes on newlines after stripping one trailing newline, strips a trailing carriage return from each line (so `\r\n` also separates lines), and cannot distinguish `echo x` from `print x`; `slurp` returns the raw bytes when that distinction matters (elvish-0.21.0 website/ref/language.md, "Output capture").
Measured here: capturing `printf "a\n\n"` gives the two values `a` and the empty string, and capturing a command that prints nothing gives an empty list.

### Variables, scope, and the environment

Scoping is lexical and static: `var` declares, `set` assigns an existing variable, `tmp` assigns until the enclosing function returns (functions only), and `with` runs a lambda under temporary assignments (new in 0.21.0, per the release notes).
All variable references are resolved at compile time, so `echo pre-error; echo $nonexistent` prints nothing and fails with `variable $nonexistent not found` (elvish-0.21.0 website/ref/language.md, "Scoping rule"; measured here).
Environment variables live in the `E:` namespace, and a plain `$PATH` does not exist: `$E:PATH` is the variable, with no fallback from `$NAME` to the environment (elvish-0.21.0 website/ref/language.md, "Special namespaces").
`E:` variables are thin wrappers over `os.Setenv` and `os.LookupEnv` (elvish-0.21.0 pkg/eval/vars/env.go, `envVariable`), so reads cannot tell unset from empty; `has-env` and `get-env` can.
Measured here: `var FOO = y` is invisible to a child, `set E:FOO = x` is visible, and `with E:BAR = w { ... }` exports `BAR` only inside the lambda.
`$paths` is a list kept in sync with `$E:PATH`, and `$pwd` is a variable whose get calls `os.Getwd` and whose set calls `Chdir`, which is process-global (elvish-0.21.0 pkg/eval/pwd.go, `pwdVar`).

### Command resolution

The head of a command that is a single literal is resolved statically: first the variable `$head~` (builtins and `fn` definitions are variables with a `~` suffix), then, if the head contains a slash, an external path, then the `unknown-command` pragma decides (default `external`, searching `$E:PATH` at run time) (elvish-0.21.0 website/ref/language.md, "Ordinary command").
`pragma unknown-command = disallow` turns an unresolved head into a compile error, so a script can whitelist its externals with `var ls~ = $e:ls~`; measured here, with the pragma set and only `ls` listed, `ls -d /` runs while an unlisted `cat` is a compile error, `unknown command disallowed by current pragma`, before anything runs.
An external command receives all arguments coerced to strings, rejects Elvish options (`ls &a=b` throws `external commands don't accept elvish options`), and is looked up with `exec.LookPath` (elvish-0.21.0 pkg/eval/external_cmd.go, `externalCmd.Call`).
A directory name as a command was an implicit `cd` and is deprecated in 0.21.0 (the same function emits the deprecation).
A name with a colon whose module was never imported falls through to the external path: `str:join` without `use str` fails at run time with `exec: "str:join": executable file not found in $PATH` (measured here).
Several builtins shadow POSIX utilities, notably `echo` and `printf`, and `e:printf` reaches the external one.

### Byte and value ports

Every command has numbered ports, each combining a file for bytes and a channel for values; `put` writes the channel, `echo` writes the file, and at the top level the value channel is rendered with a `value-out-indicator` prefix (elvish-0.21.0 website/ref/language.md, "IO ports").
An external command receives only the file side, so values sent to it are dropped: `put foo | cat` prints nothing, while `put foo | to-lines | cat` prints `foo` (measured here).
Redirections apply in order, after the pipeline wiring, and a file redirection removes the value side: `put foo > file` throws `port does not support value output` (elvish-0.21.0 website/ref/language.md, "Redirection"; measured here with the 0.21.0 binary, although one transcript in that reference page still shows the older wording `port has no value output`).
Between pipeline stages the byte side is an `os.Pipe` (close-on-exec) and the value side is a Go channel with capacity 32 (`pipelineChanBufferSize` in elvish-0.21.0 pkg/eval/compile_effect.go).
The bridge to the byte world is explicit: `to-json` and `from-json`, `to-lines` and `from-lines`, `slurp`, and `str:split`; the reference's own interop example pipes a list through `to-json` into an external program and back with `from-json` (elvish-0.21.0 website/learn/unique-semantics.md).

### Pipelines and exceptions

A pipeline runs all stages in parallel and finishes when all have finished; the final stage runs on the caller's goroutine, earlier stages and background stages on their own (elvish-0.21.0 pkg/eval/compile_effect.go, `pipelineOp.exec`).
If one stage throws, that exception is rethrown; if several throw, a composite `pipeline` exception holds all of them (elvish-0.21.0 pkg/eval/exception.go, `MakePipelineError`).
A stage whose write failed only because the next stage had already finished is suppressed, and an external killed by `SIGPIPE` is suppressed only when the evaluator saw the reader go away first; so `yes | head -n1` succeeds in Elvish, measured here, with no `pipefail` setting involved.
This replaces `pipefail`: POSIX gives a pipeline the last command's status unless `pipefail` is on (POSIX.1-2024 XCU 2.9.2), while Elvish reports every failing stage; measured here, `sh -c 'exit 3'` into `cat` throws one `external-cmd/exited` exception with `exit-status` 3, and two failing externals throw a `pipeline` exception whose `exceptions` list has two entries.
An exception carries a `reason`; for externals the types are `external-cmd/exited` (with `exit-status`), `external-cmd/signaled` (with `signal-name`, `signal-number`, `core-dumped`), and `external-cmd/stopped`, and many other reasons are opaque (elvish-0.21.0 website/ref/language.md, "Exception").
Measured here: calling a lambda with the wrong arity and indexing the caught reason fails with `not indexable`, so a handler must not assume `$e[reason][type]` exists.
`$e[reason]` for `fail boom` is a `fail-error` map with `content`.
`return`, `break`, and `continue` are exceptions too; `fn` captures `return`, and `for`, `while`, and `each` capture the loop ones.

### Errexit semantics, replaced

The reference describes the default as `set -e` plus implicit `&&` between every command (elvish-0.21.0 website/learn/unique-semantics.md, "Exit Status and Exceptions"), and the difference from POSIX `set -e` is that there are no exempt contexts.
POSIX ignores `-e` in an `if` condition and in any non-final member of an AND-OR list (POSIX.1-2024 XCU 2.15, `set -e`), so a function called as `if f` runs past its first failure; in Elvish `if ?(f)` captures the exception that aborts `f` at its first failing command, and `f` does not run past it (measured here, see the worked example).
The price is that a predicate command is no longer a condition: `if (grep -q ERROR log)` aborts the script with `grep exited with 1` when there is no match, and `if ?(grep -q ERROR log)` turns every non-zero status into false, including the status 2 that means `grep` could not read the file (measured here).
The reference calls this out for `diff` and says a more precise mechanism is still being considered (elvish-0.21.0 website/learn/unique-semantics.md, "Predicates and `if`").

### Processes, jobs, and parallelism

A foreground external command is started without `Setpgid`, so it stays in Elvish's process group, while a background pipeline's external gets `Setpgid: true` (elvish-0.21.0 pkg/eval/process_unix.go, `makeSysProcAttr`); measured here with `ps -o pgid`, the foreground child shared Elvish's group and the background child's group id equalled its own pid.
A trailing `&` runs the pipeline in the background, its exceptions never reach the chunk, and a finished-job message is printed only when the shell is interactive (elvish-0.21.0 website/ref/language.md, "Background pipeline"); `$num-bg-jobs` counts them (measured here: 1 while a `sleep 0.2` ran, 0 after).
There is no `wait`, `jobs`, `bg`, or `disown` builtin (`resolve` reports each as an external command, measured here); parallelism comes from `peach` (parallel `each`, with `&num-workers`) and `run-parallel` (a fixed set of lambdas), and `fg` resumes a stopped process group (elvish-0.21.0 pkg/eval/builtin_fn_cmd_unix.go, `fg`).
Because stages and captures run in the same process there is no subshell: `{ set x = 2 } | nop` leaves `$x` as 2, and `set out = [(cd /)]` changes the working directory of the whole script (measured here).
`$pwd` and `cd` are process-global, so concurrent stages that change directory race with each other.

### Modules and code loading

`use` resolves a spec in this order in the code: a relative path, then pre-defined modules, then the module search directories (elvish-0.21.0 pkg/eval/builtin_special.go, `use`); the reference page lists user-defined before pre-defined, and the code wins (measured here: a user `str.elv` in `$XDG_CONFIG_HOME/elvish/lib` did not shadow the standard `str`).
The search directories come from `XDG_CONFIG_HOME`, `XDG_DATA_HOME`, `XDG_DATA_DIRS`, and fixed `/usr/local/share` and `/usr/share` paths (elvish-0.21.0 website/ref/command.md, "Module search directories"), and `useFromFile` stats `NAME.so` first and loads it as a Go plugin when it exists, before it reads `NAME.elv` (where plugin support is built).
Modules are cached by resolved path, evaluated in their own scope, and may be circular only if top-level code does not touch the other module's later variables (elvish-0.21.0 website/ref/language.md, "Circular dependencies").

### Embedding Elvish in a POSIX world

The documented rule for programs that assume a POSIX login shell is to force one for that program, for example `env SHELL=/bin/sh gdb`, because GDB and the vscode-neovim extension were reported to break (elvish-0.21.0 website/get/default-shell.md, issues 1795 and 1804 as cited there).
The recommended way to use it as a default shell is to configure the terminal to launch it rather than change the login shell; `chsh` is documented but secondary (the same page).
Elvish accepts `-i` and `-l` as no-ops for compatibility with `script(1)` and Termux (elvish-0.21.0 pkg/shell/shell.go, `RegisterFlags`).
Scripts that must call Elvish from POSIX preserve child statuses by catching the exception and re-exiting, for example `try { sh -c 'exit 7' } catch e { exit $e[reason][exit-status] }`, which exits 7 (measured here); guard with `has-key` because not every reason has an `exit-status`.

## Numbers and limits

| Item | Value | Source |
|---|---|---|
| Latest release | 0.21.0, published 2024-08-14 (as of 2026-11); previous 0.20.1 on 2024-02-14 | GitHub releases API, fetched 2026-11-28 |
| Development version | `v0.22.0-dev` tag exists; repository pushed 2026-03-31; created 2013-06-16 | GitHub tags and repository API, fetched 2026-11-28 |
| License | BSD 2-clause; `pkg/persistent` is EPL 1.0, `pkg/diff` and `pkg/rpc` BSD 3-clause, `pkg/md/spec` CC-BY-SA 4.0 | elvish-0.21.0 README.md, License; GitHub repository API reports `BSD-2-Clause` |
| Language stability | pre-1.0, breaking changes still happen | elvish-0.21.0 README.md |
| Minimum Go | `go 1.21` in `go.mod`; 8 direct requirements (pty, go-cmp, go-isatty, jsonrpc2, bbolt, x/sync, x/sys, go-lsp) | elvish-0.21.0 go.mod |
| Exit status of any uncaught exception, parse error, or compile error in a script | 2 | elvish-0.21.0 pkg/shell/script.go, `script`; measured here |
| `exit N` | exits N (measured 7) | measured here |
| Value channel capacity between pipeline stages | 32 values | elvish-0.21.0 pkg/eval/compile_effect.go, `pipelineChanBufferSize` |
| Persistent vector fan-out | 32 (`chunkBits = 5`) | elvish-0.21.0 pkg/persistent/vector/vector.go |
| Local binary size, `go build ./cmd/elvish`, go1.27.4, darwin/arm64, unstripped | 13,465,506 bytes | measured here (release builds differ) |
| Startup, `elvish -c nop`, mean of 200 runs, twice | 8.93 ms and 8.53 ms | measured here on a busy macOS 27.3 arm64 host |
| Startup, `/bin/sh -c :`, mean of 200 runs, twice | 8.09 ms and 5.63 ms | measured here, same session; the spread shows the noise |
| Float arithmetic | IEEE 754 double; `+ 0.1 0.2` is `0.30000000000000004` | measured here |
| Byte pipe capacity between stages | the OS pipe: 64 KiB default on Linux; macOS starts at 16 KiB and grows to 64 KiB | measured in the shell matrix |
| NUL in an argument | not representable; `fork/exec` fails with `invalid argument` | measured here |
| Diagnostics styling | SGR sequences are written even to a non-terminal stderr with `NO_COLOR=1` set | measured here; pkg/diag/show_error.go and pkg/diag/context.go hard-code them |

The startup comparison is within noise of `/bin/sh` for a one-shot `-c` run on this machine; it is not a benchmark of anything that matters, and the statement to carry is only that a static Go binary's start cost is the same order as a system shell's.

## Portability

Every cell is either an assertion in the lab (`contrast.bats` with `contrast.sh`) or a measurement of `demo.elv`.
"Measured here" means I ran the probe on this macOS 27.3 arm64 host; "asserted" means the lab asserts it from the specification and the integrator's matrix decides.
The probes unset `IFS` first, because posh 0.14.1 inherits `IFS` from the environment (measured in the shell matrix).

| Shell | Unquoted `$f` holding `a b  c` | Glob with no match | Pipeline status, last stage cat, first `exit 3`: plain / pipefail | `set -e` and `if f` | Assignment in first pipeline stage | Basis |
|---|---|---|---|---|---|---|
| POSIX sh | split into 3 fields | pattern unchanged | 0 / pipefail required by POSIX.1-2024 | `-e` ignored in the condition | lost (subshell environment) | POSIX.1-2024 XCU 2.6.5, 2.14.3, 2.9.2, 2.15, 2.13 |
| macOS bash 3.2.57 | 3 | literal | 0 / 3 | `f` runs to the end | lost | measured here |
| bash 5.3.15 | 3 | literal | 0 / 3 | `f` runs to the end | lost | measured here |
| zsh 5.9.2 native | 1 (no splitting) | error `no matches found`, status 1 | 0 / 3 | `f` runs to the end | lost | measured here |
| zsh 5.9.2 `--emulate sh` | 3 | literal | 0 / 3 | `f` runs to the end | lost | measured here |
| dash 0.5.13.5 (Homebrew) | 3 | literal | 0 / 3 | `f` runs to the end | lost | measured here |
| dash 0.5.12 (Debian) | 3 | literal | 0 / `unsupported` | `f` runs to the end | lost | asserted from the dash source: the `v0.5.12` tag has no `pipefail` entry in `src/options.c`, and `v0.5.13` adds one; the lab detects it by running `set -o pipefail` |
| ksh93u+ 2012-08-01 (macOS `/bin/ksh`) | 3 | literal | 0 / 3 | `f` runs to the end | lost | measured here |
| Elvish 0.21.0 | 1 (never splits) | exception `wildcard has no match` | per-stage exception, composite `pipeline` for two or more | the exception leaves `f` at `false`; nothing after it runs | kept (same process) | measured here, `demo.expected` |

Utility behavior does not enter these probes: `/bin/sh` and `cat` are only fixtures.
One utility fact does matter at the boundary: POSIX `printf` reuses its format for extra arguments (POSIX.1-2024 `printf`, "The format operand shall be reused as often as necessary"), `/usr/bin/printf '%s|' a b c` prints `a|b|c|` on this macOS host, and Elvish's builtin `printf` prints `a%!(EXTRA eval.formatter=b)` for `printf "%s" a b` (both measured here).
GNU, BusyBox, and uutils `printf` were not run for this note.

## Worked example

The [lab](../labs/06-elvish/) pairs a POSIX probe, `contrast.sh`, that the matrix runs under every shell, with `demo.elv`, the same six probes written in Elvish and recorded once in `demo.expected` because no matrix image has Elvish.
A simplified excerpt of the POSIX side (two of the six probes):

```sh
unset IFS

probe_split() {
  f='a b  c'
  set -- $f
  printf 'argc=%s\n' "$#"
}

probe_errexit() {
  set -e
  f() {
    false
    echo reached-in-if
  }
  if f; then :; fi
  echo after-if
  g() {
    false
    echo reached-bare
  }
  g
  echo not-reached
}
```

The Elvish side, verbatim from `demo.elv`:

```elvish
#!/usr/bin/env elvish
# demo.elv: the Elvish side of contrast.sh. Needs elvish 0.21.0 and LABIMPORTED in the environment.
# Run it through run-demo.sh; the matrix does not run it (no matrix image has elvish).

echo '== split'
var f = 'a b  c'
sh -c 'echo "argc=$#"' sh $f

echo '== glob'
try {
  put nomatch*
} catch e {
  echo 'exception='(to-string $e[reason])
}

echo '== pipestatus'
try {
  sh -c 'exit 3' | cat > /dev/null
} catch e {
  echo 'caught='$e[reason][type]' status='$e[reason][exit-status]
}
try {
  sh -c 'exit 3' | sh -c 'exit 4'
} catch e {
  echo 'caught='$e[reason][type]' count='(count $e[reason][exceptions])
}

echo '== subshell'
var x = 1
var out = [(set x = 2)]
echo 'cmdsub-x='$x
var before = $pwd
set out = [(cd /)]
if (eq $pwd $before) {
  echo 'cmdsub-cwd=kept'
} else {
  echo 'cmdsub-cwd=changed'
}
cd $before
{ set x = 3 } | nop
echo 'pipe-first-x='$x

echo '== env'
echo 'imported='$E:LABIMPORTED
try {
  eval 'echo $LABIMPORTED'
} catch e {
  echo 'bare-name='(to-string $e[reason])
}
set E:LABEXPORTED = first
set E:LABEXPORTED = second
var LABPLAIN = plain
sh -c 'printf "child-exported=%s child-plain=[%s]\n" "$LABEXPORTED" "$LABPLAIN"'

echo '== errexit'
fn f {
  false
  echo reached-in-if
}
if ?(f) { nop }
echo after-if
fn g {
  false
  echo reached-bare
}
g
echo not-reached
```

Run through `run-demo.sh` with Elvish 0.21.0 (a local `go build`), stdout plus the exit status, verbatim from `demo.expected` (re-run once by the verifier with a fresh 0.21.0 build; `diff` against `demo.expected` was empty):

```text
== split
argc=1
== glob
exception=<unknown wildcard has no match>
== pipestatus
caught=external-cmd/exited status=3
caught=pipeline count=2
== subshell
cmdsub-x=2
cmdsub-cwd=changed
pipe-first-x=3
== env
imported=from-env
bare-name=<unknown compilation error: [eval 1]:1:6-17: variable $LABIMPORTED not found>
child-exported=second child-plain=[]
== errexit
after-if
[exit=2]
```

The final `[exit=2]` comes from the uncaught exception that `g` raises at `false`; stderr carries `Exception: false exited with 1` with its traceback, wrapped in SGR codes although `run-demo.sh` sets `NO_COLOR=1` and redirects stderr to a file.

The POSIX probe printed this under bash 5.3.15 (measured here; zsh native differs on the first two lines, below):

```text
split:       argc=3
glob:        argc=1 first=nomatch*
pipestatus:  plain=0
             pipefail=3
errexit:     reached-in-if
             after-if            (then status 1: g stops at false)
subshell:    cmdsub-x=1
             cmdsub-cwd=kept
             pipe-first-x=1
env:         imported=from-env
             child-exported=second child-plain=[]
```

Native zsh 5.9.2 prints `argc=1` for `split`, and for `glob` it aborts with `no matches found: nomatch*` and status 1, which is the Elvish behavior.
The side-by-side reading: Elvish matches zsh on splitting, matches zsh's `nomatch` on globs, differs from every POSIX shell on `set -e` in conditions, and is the only one of the group where the first pipeline stage and a command substitution can change the caller's variables and working directory.
The `env` probe is the one place the outputs agree: both worlds export on `set E:` or `export`, and both keep an unexported variable private, but Elvish's `$LABIMPORTED` is a compile error and only `$E:LABIMPORTED` reads the environment.

## Pitfalls

> [!warning] Every failure becomes status 2
> Trigger: a wrapper or CI step inspects the exit status of an Elvish script that runs an external command which fails.
> Symptom: `sh -c 'exit 7'` as the last command makes the script exit 2, not 7, and the original status appears only in the message (`sh exited with 7`); a signal death also gives 2 (measured here, from `script()` returning 2).
> Fix: catch the exception and exit explicitly, for example `try { cmd } catch e { exit $e[reason][exit-status] }`, after checking `has-key $e[reason] exit-status`.

> [!warning] POSIX text pasted into Elvish fails open or in a new way
> Trigger: copying `echo "$HOME"`, `FOO=bar cmd`, `export X=1`, or `x=1; echo $x` from a bash script.
> Symptom: `echo "$HOME"` prints the literal `$HOME` with status 0; `FOO=bar env` fails at run time with `exec: "FOO=bar": executable file not found in $PATH`, because the legacy temporary-assignment syntax was removed in 0.21.0 (release notes, "Breaking changes"); `export X=1` fails with `executable file not found`; `x=1; echo $x` is a compile error; `$?`, `$(...)`, `${x:-d}`, `&&`, `||`, backticks, and `<<EOF` are parse errors (all measured here).
> Fix: translate by hand to `set E:X = 1`, `with E:FOO = bar { cmd }`, `var x = 1`, and `echo $x`; run the POSIX original under `sh`.
> The silent case is the dangerous one: a quoted `"$DIR/"` becomes the relative path `$DIR/`.

> [!warning] A predicate command aborts the script
> Trigger: `if (grep -q PATTERN file)` or `grep -q PATTERN file` followed by more commands.
> Symptom: when there is no match, `grep exited with 1` aborts the script with status 2 (measured here); when there is a match the capture yields zero values, which `if` treats as true.
> Fix: use `if ?(grep -q PATTERN file)`, and know that `?()` also turns exit status 2 (a missing file) into "false", so check the file first; the reference warns about exactly this for `diff` (elvish-0.21.0 website/learn/unique-semantics.md).

> [!warning] Values do not reach external commands
> Trigger: `put foo | cat`, or piping the output of a builtin that writes values into an external filter.
> Symptom: the external program sees an empty stream and the pipeline succeeds (measured here: no output).
> Fix: serialize explicitly with `to-lines`, `to-json`, or `echo`; read the reverse direction with `from-lines`, `from-json`, or `slurp`.

> [!warning] No subshell isolation
> Trigger: `(cd dir; cmd)`, a capture or pipeline stage that assigns or changes directory, or two `peach` workers that call `cd`.
> Symptom: the assignment or working directory change survives; measured here, `{ set x = 2 } | nop` leaves `$x` at 2 and `set out = [(cd /)]` moves the whole script.
> Fix: wrap in a function and use `tmp pwd = dir` (documented in builtin_ns.d.elv for `$pwd`) or `with pwd = dir { ... }`; for parallel work pass absolute paths.

> [!warning] A missing `use` becomes a run-time external lookup
> Trigger: calling `str:join` or `path:base` without importing the module.
> Symptom: not a compile error; the call runs, and fails only when reached with `executable file not found in $PATH` (measured here), possibly after earlier side effects.
> Fix: `use str` at the top, and `pragma unknown-command = disallow` so an unresolved head is a compile error.

> [!warning] Wildcards that match nothing throw
> Trigger: `rm *.tmp` or `ls *.bak` in a directory without matches, or `echo \*` expecting a literal star.
> Symptom: `wildcard has no match` and exit 2 (measured here); `\*` is a pattern for names starting with a backslash.
> Fix: `*.tmp[nomatch-ok]` where an empty result is acceptable, `'*'` for a literal star.

> [!warning] The builtin `printf` is not POSIX `printf`
> Trigger: `printf "%s\n" a b` or any use of format reuse.
> Symptom: Go's formatter answers: `printf "%s" a b` printed `a%!(EXTRA eval.formatter=b)` (measured here), where POSIX `printf` prints `ab`.
> Fix: `e:printf` for the external utility, or `echo` and string concatenation.

> [!warning] Diagnostics always carry color codes
> Trigger: capturing stderr of a failing script into a log or a CI annotation.
> Symptom: the lines contain SGR sequences such as `ESC[31;1m` even when stderr is a pipe and `NO_COLOR=1` is set (measured here; `diag/show_error.go` writes `\033[31;1m`, `diag/context.go` writes `\033[1;4m`).
> Fix: strip SGR in the collector, or use `elvish -compileonly -json` for static errors and catch exceptions yourself for run-time ones.

> [!warning] Elvish as the login shell breaks tools that assume POSIX
> Trigger: `chsh -s elvish`, then running GDB or an editor extension that executes `$SHELL -c 'posix syntax'`.
> Symptom: the program's command line fails to parse; the project lists GDB (issue 1795) and the vscode-neovim extension (issue 1804) as reported cases.
> Fix: launch Elvish from the terminal profile and keep `/bin/sh` or bash as the login shell, or run the program as `env SHELL=/bin/sh gdb`.

> [!warning] `tmp` at the top level
> Trigger: `tmp E:FOO = z` directly in a script body.
> Symptom: compile error `tmp may only be used inside a function` (measured here).
> Fix: use it inside a function or lambda, or use `with E:FOO = z { ... }`.

## Security and robustness

- The word-splitting and glob-injection class of bugs does not exist: a value is never re-split or re-globbed, so `rm $f` receives exactly one argument per value.
  Argument injection does exist, since `var x = '-l'` followed by `ls $x` still passes an option.
  End options with `--`, or prefix `./` only after checking that the value is not absolute (the same trap applies to every shell).
- `eval` takes a string of code and evaluates it, so its input must never be data.
  Measured here: `eval 'echo $LABIMPORTED'` raises the compile error as an exception, so a failed `eval` is catchable but a successful one runs anything.
- Static variable resolution is a stronger guard than `set -u`: a misspelled name is a compile error before any command runs.
  It does not cover external command names, which resolve at run time unless `pragma unknown-command = disallow` is set.
- `pragma unknown-command = disallow` plus `var ls~ = $e:ls~` for each allowed program is a per-script allowlist of externals (elvish-0.21.0 website/ref/language.md, "Language pragmas").
- CVE-2021-41088: in versions before 0.14.0, the web UI backend started by `elvish -web` accepted code from any origin, so a malicious page could execute code in the local server; the fix was to remove the web UI from releases (NVD, CVE-2021-41088).
  A search of NVD for the keyword `elvish shell` returned that one record when fetched on 2026-11-28; the absence of other records is not a security audit.
- Module search is environment-controlled: `use NAME` that is not a relative or pre-defined spec searches `XDG_CONFIG_HOME`, `XDG_DATA_HOME`, `XDG_DATA_DIRS`, and `/usr/local/share` and `/usr/share`, loading a `.so` first if one exists (elvish-0.21.0 pkg/eval/builtin_special.go, `useFromFile`).
  In a privileged context, sanitize those variables, as you would `LD_LIBRARY_PATH` or `PATH`.
- Scripts do not read the RC file (command.md), which keeps them hermetic from interactive configuration; the interactive database and RC paths come from `XDG_STATE_HOME` and `XDG_CONFIG_HOME`.
- Supply chain: one static Go binary built from a small `go.mod`; verify the checksum of what you download, pin the version, and rebuild from source when policy requires it (as I did to measure this note).
- Robustness: arguments cannot contain NUL, source must be UTF-8, `peach` has no ordering or early-termination guarantee, and SGR codes appear in diagnostics.

## The principal's view

The decision is not "Elvish versus bash" but "who runs this and what breaks if it is missing or changes".
Elvish pays back where a human or a small team owns the whole toolchain: structured pipelines remove the quoting and splitting bugs that dominate shell incident reports, static resolution and exceptions turn silent failures into loud ones, and the immutable data model makes helper functions safe to compose.
It costs you the common denominator: no standard image ships it, the language is pre-1.0 with a release cadence of months to years (0.21.0 is from 2024-08, as of 2026-11), `$SHELL`-trusting tools misbehave, and every teammate must learn a syntax that matches neither POSIX nor PowerShell.
My rule is to use Elvish as an interactive shell on machines I own, and to write scripts in it only when they are personal or ship with their own pinned binary; anything that other machines execute, any CI step, any container entrypoint, and any package maintainer script stays POSIX `sh` checked with ShellCheck (see [[Dash-and-Bashisms]] and [[Strict-POSIX-Shells-posh-and-yash]]).
When the job is data processing with real types, compare it with [[Nushell]] and [[PowerShell-Pipelines]], and when it grows past a page, move to Python, Go, or C++, because Elvish's own reference calls string indexing and several semantics unstable.
When the goal is to migrate away from bash while keeping a bridge, [[Oils-and-YSH]] is the compatibility-first alternative the Elvish FAQ itself recommends.
Operationally, treat the exit-status flattening as a design constraint: wrap entry points so that the statuses your orchestrator depends on are re-exported, and log with SGR stripped.

## Interview questions

> [!question] L5: Why does `echo "hello $name"` print `hello $name` in Elvish, and how do you write it?
>
> > [!success]- Answer
> > Double quotes support escapes but not interpolation.
> > A variable use must stand outside the quotes and is joined by compounding, so you write `echo "hello "$name`.
> > Single and double quotes denote the same kind of string; only the escape rules differ.
> >
> > Follow-up: What does `echo "hello "$list` do when `$list` is a list?
> > Follow-up answer: It throws `cannot concatenate string and list`; use `(repr $list)` or explode with `$@list`.

> [!question] L5: Given `var f = "a b  c"`, what does `sh -c 'echo "argc=$#"' sh $f` print in Elvish, and why does bash differ?
>
> > [!success]- Answer
> > It prints `argc=1`.
> > Elvish passes a variable's value as one argument and never performs `IFS` splitting.
> > bash splits an unquoted expansion on `IFS` (POSIX.1-2024 XCU 2.6.5) and would give 3.
> >
> > Follow-up: Which POSIX shell here gives 1 as well?
> > Follow-up answer: Native zsh, which does not split unquoted parameters unless `SH_WORD_SPLIT` is set.

> [!question] L5: How do you let a POSIX shell script run correctly when your login shell is Elvish?
>
> > [!success]- Answer
> > Give the script a `#!/bin/sh` or `#!/usr/bin/env bash` line; the kernel picks the interpreter, not `$SHELL`.
> > Programs that run `$SHELL -c` need `env SHELL=/bin/sh program`, or a terminal profile that starts Elvish while the login shell stays POSIX.
> > The default-shell page lists GDB and vscode-neovim as reported cases.
> >
> > Follow-up: Why is changing the terminal profile safer than `chsh`?
> > Follow-up answer: Only interactive terminals change; every program that reads `$SHELL` still sees a POSIX shell.

> [!question] L6: Predict the output.
>
> ```elvish
> var x = 1
> { set x = 2 } | nop
> echo $x
> echo "$x"
> ```
>
> > [!success]- Answer
> > It prints `2` and then `$x`.
> > Pipeline stages are goroutines in the same process, so the assignment in the first stage is visible, where a POSIX shell would lose it in a subshell environment (POSIX.1-2024 XCU 2.13).
> > The second `echo` prints the literal text because double quotes do not interpolate.
> >
> > Follow-up: How would the answer change in bash?
> > Follow-up answer: It prints `1`, because the first pipeline stage is a subshell environment.

> [!question] L6: Debug this script: it aborts with `grep exited with 1` when the log is clean.
>
> ```elvish
> if (grep -q ERROR $args[0]) { echo found } else { echo clean }
> echo end
> ```
>
> > [!success]- Answer
> > `(...)` is output capture, and a non-zero exit of the captured command is an exception, so the no-match status 1 aborts the script with status 2.
> > When there is a match, `grep -q` prints nothing, the capture yields zero values, and `if` treats zero values as true.
> > Use `if ?(grep -q ERROR $args[0])`, which turns the exception into a boolean.
> > That also turns a missing file (status 2) into "clean", so test the file with `path:is-regular` first, or catch the exception and look at `exit-status`.
> >
> > Follow-up: Why is `?()` here a weaker contract than `grep -q` in POSIX `if`?
> > Follow-up answer: POSIX `if` also treats status 2 as false; the difference is only that Elvish's default is to abort, so you must opt in to swallowing.

> [!question] L6: Explain how Elvish reports failures in a pipeline, and what happens to `yes | head -n1`.
>
> > [!success]- Answer
> > All stages run to completion, then one failing stage's exception is rethrown and several become a composite `pipeline` exception (`MakePipelineError`).
> > A write failure caused by the next stage having exited is suppressed, and an external killed by `SIGPIPE` after its reader finished is suppressed, so `yes | head -n1` prints `y` and succeeds.
> > There is no `pipefail` option, because every failing stage already counts.
> >
> > Follow-up: What would a `pipefail` pipeline report for the same command in bash?
> > Follow-up answer: `yes` dies of `SIGPIPE`, so the pipeline status is 141 under `set -o pipefail`; measured here with bash 5.3.15.

> [!question] L6: A teammate runs `(cd build; make)` to build in another directory, so what goes wrong?
>
> > [!success]- Answer
> > Elvish has no subshell: the output capture runs in the same process, so `cd` changes the working directory of the whole script.
> > Worse, parallel `peach` workers share that directory.
> > Wrap the code in a function with `tmp pwd = build` or use `with pwd = build { make }`, or call `make -C build`.
> >
> > Follow-up: Why does `$pwd` behave like a variable but act like process state?
> > Follow-up answer: Its set calls `Chdir`; it is a view of `os.Getwd`, see `pwdVar`.

> [!question] L7+: What do you recommend when a fleet team wants Elvish for all automation?
>
> > [!success]- Answer
> > Reject it as the fleet's default and accept it for owned, pinned, self-contained tools.
> > The costs are a pre-1.0 language whose last release is 2024-08 (as of 2026-11), no presence in standard images, status flattening to 2, and `$SHELL` friction.
> > The benefits are real: no splitting bugs, loud failures, static checks, structured data.
> > Set the boundary: entry points that orchestrators run stay POSIX `sh`; Elvish programs ship with their binary version and a wrapper that preserves statuses.
> >
> > Follow-up: What evidence would change your mind?
> > Follow-up answer: A 1.0 release with a compatibility promise, packaged by the base distros, and a defined exit-status contract.

> [!question] L7+: Design a wrapper so a CI system sees the true exit status of an Elvish script's last external command.
>
> > [!success]- Answer
> > Put the body in `fn main` and call it in a `try` block.
> > In `catch e`, test `has-key $e[reason] exit-status` and `exit $e[reason][exit-status]`; for a `pipeline` reason inspect `$e[reason][exceptions]` and choose the failing stage's status deliberately; for `external-cmd/signaled` compute `128 + signal-number`; for everything else write the exception to stderr and `exit 1`.
> > I measured the simple case: `try { sh -c 'exit 7' } catch e { exit $e[reason][exit-status] }` exits 7.
> > Strip SGR codes from stderr if the CI parser reads it.
> >
> > Follow-up: Why not rely on the default?
> > Follow-up answer: Every uncaught exception is status 2, so "test failed", "file missing", and "bug in the script" are indistinguishable.

> [!question] L7+: Compare what static resolution fixes and what it leaves open relative to `set -u` in bash.
>
> > [!success]- Answer
> > Misspelled variable names are compile errors before any side effect, whereas `set -u` fails only when the line executes, possibly after mutations.
> > Command heads are not covered unless `pragma unknown-command = disallow` is set: an unimported `str:join` or a mistyped program name is a run-time failure.
> > Unset environment variables read as the empty string through `$E:NAME`, so `has-env` or `get-env` is needed to see the difference.
> > Dynamic strings used as command heads must contain a slash, which blocks a class of "variable becomes the command" bugs.
> >
> > Follow-up: What does `eval` do to the guarantee?
> > Follow-up answer: It compiles at run time in a given namespace, so errors surface at that call and only variables already referenced are captured as upvalues.

## Related

Prerequisites: [[Oils-and-YSH]]

Next: [[Windows-Shells-WSL-MSYS2-and-Cygwin]]

See also: [[Nushell]], [[PowerShell-Pipelines]], [[Fish]], [[Choosing-a-Shell]], [[Shell-Landscape-What-Runs-Where]], [[Zsh-versus-POSIX]], [[Dash-and-Bashisms]], [[Strict-POSIX-Shells-posh-and-yash]], [[pipefail-and-PIPESTATUS]], [[errexit-Semantics-and-Exceptions]], [[Field-Splitting-and-IFS]], [[Subshells-and-the-Execution-Environment]], [[Environment-Variables-and-Inheritance]], [[Exit-Status-and-Wait-Status]]

## Further reading

- POSIX.1-2024 XCU chapter 2, Shell Command Language (https://pubs.opengroup.org/onlinepubs/9799919799/utilities/V3_chap02.html): the baseline that Elvish departs from; sections 2.6.5 field splitting, 2.9.2 pipelines, 2.13 execution environment, 2.14.3 filename patterns, and 2.15 `set`.
- POSIX.1-2024 `printf` (https://pubs.opengroup.org/onlinepubs/9799919799/utilities/printf.html): the format-reuse rule that Elvish's builtin does not follow.
- Elvish language reference (https://elv.sh/ref/language.html, read as `website/ref/language.md` in the v0.21.0 tarball): the normative description of values, expansion, pipelines, and exceptions.
- Elvish command reference (https://elv.sh/ref/command.html, `website/ref/command.md`): flags, RC and database paths, and module search order.
- Elvish "Unique semantics" tutorial (https://elv.sh/learn/unique-semantics.html, `website/learn/unique-semantics.md`): the author's account of structured IO, exceptions instead of exit status, and phases of evaluation.
- Elvish 0.21.0 release notes (`0.21.0-release-notes.md` in the tarball; https://github.com/elves/elvish/releases/tag/v0.21.0): the removal of legacy temporary assignment, the new `with`, and the implicit-cd deprecation.
- Elvish source, v0.21.0 (https://github.com/elves/elvish/tree/v0.21.0): `pkg/eval/compile_effect.go` (pipelines), `pkg/eval/exception.go` (pipeline errors), `pkg/eval/external_cmd.go` (externals), `pkg/shell/script.go` (exit status 2), `pkg/eval/builtin_special.go` (`use`).
- Default shell setup (https://elv.sh/get/default-shell.html, `website/get/default-shell.md`): the documented incompatibilities with tools that assume a POSIX login shell.
- NVD record CVE-2021-41088 (https://nvd.nist.gov/vuln/detail/CVE-2021-41088): the one published Elvish vulnerability found, and why the web UI was removed.
