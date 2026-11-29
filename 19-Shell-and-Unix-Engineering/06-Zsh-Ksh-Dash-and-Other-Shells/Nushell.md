---
type: concept
track: [sde, distinguished]
level:
status: solid
last_reviewed:
sources:
  - "https://pubs.opengroup.org/onlinepubs/9799919799/utilities/V3_chap02.html"
  - "https://github.com/nushell/nushell/tree/0.117.0"
  - "https://github.com/nushell/nushell/releases/tag/0.117.0"
  - "https://api.github.com/repos/nushell/nushell/releases/latest"
  - "https://raw.githubusercontent.com/nushell/nushell.github.io/main/book/thinking_in_nu.md"
  - "https://raw.githubusercontent.com/nushell/nushell.github.io/main/book/stdout_stderr_exit_codes.md"
  - "https://raw.githubusercontent.com/nushell/nushell.github.io/main/book/configuration.md"
  - "https://raw.githubusercontent.com/nushell/nushell.github.io/main/book/scripts.md"
  - "https://raw.githubusercontent.com/nushell/nushell.github.io/main/book/environment.md"
  - "https://raw.githubusercontent.com/nushell/nushell.github.io/main/book/background_jobs.md"
  - "https://github.com/nushell/nushell/issues/19484"
  - "https://github.com/nushell/nushell/pull/19486"
  - "https://github.com/nushell/nushell/blob/0.117.0/SECURITY.md"
  - "https://services.nvd.nist.gov/rest/json/cves/2.0?keywordSearch=nushell"
  - "https://services.nvd.nist.gov/rest/json/cves/2.0?cveId=CVE-2024-24576"
  - "https://api.github.com/repos/nushell/nushell/issues/19484"
  - "https://api.github.com/repos/nushell/nushell/pulls/19486/files"
  - "https://api.github.com/repos/nushell/nushell/releases/tags/0.117.0"
  - "https://github.com/nushell/nushell/releases/download/0.117.0/nu-0.117.0-aarch64-apple-darwin.tar.gz"
  - "https://github.com/nushell/nushell/blob/0.117.0/src/command.rs"
  - "https://github.com/nushell/nushell/blob/0.117.0/crates/nu-parser/src/deparse.rs"
  - "https://github.com/nushell/nushell/blob/0.117.0/crates/nu-cli/src/eval_cmds.rs"
---

# Nushell

> [!summary] Claim
> Nushell is a statically parsed, typed shell whose pipelines carry values instead of bytes, which removes word splitting, globbing of variables, and text re-parsing between its own commands, and makes every POSIX boundary (argv, environment, stdin, exit status) an explicit conversion that you have to understand to use it safely.

Part of [Zsh, Ksh, Dash, and Other Shells](README.md) in [Shell and Unix Engineering](../README.md).
Everything about Nushell itself was measured on release 0.117.0 (macOS aarch64 binary from the GitHub release, published 2026-11-10) and read from the 0.117.0 source tree (as of 2026-11).
Nushell is pre-1.0 and changes behavior between releases, so treat each Nushell claim as true of that release only.

## TL;DR

- Mechanism: `nu` parses the whole source text first, compiles it to a register IR, then evaluates it, and pipeline stages exchange `PipelineData` (a value, a lazy list stream, or a byte stream), not bytes.
- Rule: an external command receives only strings, so lists need `...` spread, structured values are rendered through the `table` command when piped in, and a non-zero exit status is an error that stops the script.
- Trap: the POSIX habits that fail silently are the dangerous ones (`>` is a comparison, an unmatched glob is passed through literally, a list in the environment vanishes), and re-parsing text as Nushell source (`nu -c` with interpolation, and script or `-c` arguments after `--` on 0.117.0) is the injection surface.
- Portability: Nushell is not POSIX and is not installed by default anywhere in the matrix; a `#!/usr/bin/env nu` script needs the binary, a pinned version, and no reliance on `env.nu` or `config.nu` (neither loads for `-c` or a script file).
- When not to use it: portable bootstrap, CI glue that must run on any base image, and anything that must behave identically across Nushell releases; use POSIX `sh` there and call `nu` from it only for the data-shaped step.

## Mental model

```mermaid
flowchart TD
  SRC["source text<br/>(nu -c, script file, REPL line)"] --> PARSE["Stage 1: parse everything<br/>nu-parser, types, parse-time consts"]
  PARSE -->|"parse error<br/>exit 1, nothing ran"| DIE["abort"]
  PARSE --> IR["register IR<br/>nu-protocol ir::Instruction"]
  IR --> EVAL["Stage 2: eval_ir<br/>nu-engine"]
  EVAL --> INT["internal command<br/>Value or ListStream"]
  EVAL --> EXT["run-external<br/>argv strings, env strings"]
  INT -->|"structured value piped to ^cmd<br/>rendered by table, no color"| EXT
  EXT -->|"fork/exec, stdin pipe or worker thread"| CHILD["child process"]
  CHILD -->|"ByteStream (Child)"| EVAL
  CHILD -->|"exit status future"| CHK["check_exit_status_future<br/>pipefail on by default"]
  CHK -->|"non-zero"| ERR["ShellError::NonZeroExitCode<br/>script stops, LAST_EXIT_CODE set"]
  CHK -->|"zero or SIGPIPE"| OK["continue"]
```

Source text is parsed in full before anything runs, so a syntax error, an unknown flag, or a type mismatch in a custom command call exits with status 1 with no side effects.
The parsed block is compiled to a register IR and run by `eval_ir`, where internal commands pass `Value` or lazy `ListStream` data to each other without serializing to text.
An external command is the one place where values become bytes: `run-external` evaluates arguments to strings, converts the environment to strings, and feeds stdin either directly from another child's pipe or through a `table` rendering.
The child's stdout comes back as a `ByteStream` backed by the child process, and its exit status is a future that the engine checks at the end of the statement, turning any non-zero status (except one caused by `SIGPIPE`) into an error that unwinds the script.

## How it works

### Two stages, no eval

`nu -c CODE` calls `evaluate_commands` in `nu-cli/src/eval_cmds.rs` (0.117.0): it runs `parse(&mut working_set, None, commands.item.as_bytes(), false)` over the whole string, and on the first parse or compile error it calls `kill_jobs_and_exit(working_set.permanent_state, 1)` before any evaluation.
Only then does it `merge_delta` into the engine state and call `eval_block`.
The book states the consequence: "all of the code that will be evaluated in Stage 2 must be known and available during the parsing stage", so Nushell has no `eval` (Thinking in Nu, "Think of Nushell as a Compiled Language").
`source`, `use`, `overlay use`, `hide`, `source-env` and `run` are parser keywords, which means their path argument has to be a parse-time constant: `source $"($my_path)/common.nu"` fails with `nu::shell::not_a_constant` (wrapped in `nu::parser::error`, measured on 0.117.0), and generating a file and sourcing it in the same script fails with `nu::parser::sourced_file_not_found`.
A `const` binding is the escape hatch, because it is evaluated at parse time.
Compare `eval` in a POSIX shell, which is a plain builtin that re-tokenizes a string at run time ([[The-eval-Builtin]]).

The compiled form is a register machine.
`nu-protocol/src/ir/mod.rs` defines the `Instruction` enum (`LoadLiteral`, `PushPositional`, `PushFlag`, `RedirectOut`, `RedirectErr`, `Call { decl_id, src_dst }`, `Collect`, `TryCollect`, `Drain`, `OnError`, `FinallyInto`, `Iterate`, `BranchIf`, and others), and `nu-engine/src/eval_ir.rs` interprets it.
The book lists saving the compiled IR for faster execution as a future feature.

### Values and pipeline data

`nu-protocol/src/value/mod.rs` defines `Value` with the variants `Bool`, `Int`, `Float`, `String`, `Glob`, `Filesize`, `Duration`, `Date`, `Range`, `Record`, `List`, and further variants for closures, binary data, cell paths, `Nothing` and `Error`.
What flows between stages is `PipelineData` (`nu-protocol/src/pipeline/pipeline_data.rs`):

```text
pub enum PipelineData {
    Empty,
    Value(Value, Option<PipelineMetadata>),
    ListStream(ListStream, Option<PipelineMetadata>),
    ByteStream(ByteStream, Option<PipelineMetadata>),
}
```

The doc comment above the enum records the design history: always-a-stream could not tell a string from a list of one string, and putting streams inside `Value` made clones observe each other's draining.
A `ListStream` is lazy and pull-based: measured on 0.117.0, `1.. | each {|x| print $"saw ($x)"; $x } | first 2` prints `saw 1` and `saw 2` and stops, so an infinite range is safe upstream of `first`.
A `ByteStream` has a `ByteStreamSource` of `Read`, `File`, or `Child`, and a `ByteStreamType` of `Binary`, `String`, or unknown, where unknown is what an external produces.
The book says Nushell tries to turn a raw stream into text as UTF-8 and, if conversion fails at any point, treats the rest of the stream as bytes (Stdout, Stderr, and Exit Codes, "Raw Streams").
`describe` shows the split: `ls | describe` is `table<name: string, type: string, size: filesize, modified: datetime> (stream)` and `^printf abc | describe` is `byte stream`.

### Calling an external command

Every external goes through the `run-external` command (`nu-command/src/system/run_external.rs`, `External::run`), whether written `^cmd`, bare `cmd`, or `run-external`.
The steps, in source order:

1. Resolve the name with `which` against the `PATH` taken from `$env` (`nu_engine::env::path_str`), after tilde and `...` ndots expansion of a bare-word name; a missing name raises `command_not_found`.
2. Build a `std::process::Command`, set `current_dir` to Nushell's own idea of the working directory, call `env_clear()`, then `envs(env_to_strings(...))`.
   `env_to_strings` (`nu-engine/src/env.rs`) applies each variable's `to_string` conversion and silently skips any variable whose conversion fails with `EnvVarNotAString`.
   Measured: with `$env.PROBE_LIST = [1 2]` and `$env.PROBE_INT = 5`, a child `env` sees `PROBE_INT=5` and no `PROBE_LIST`.
3. Evaluate arguments with `eval_external_arguments`.
   A `Value::Glob` that is not marked `no_expand` goes through `expand_glob`, which returns the pattern itself when nothing matches, and a source comment says this "matches the default behavior of Bash, but is known to be error-prone".
   A `Value::List` argument is rejected with `CannotPassListToExternal`; `...$list` spreads it.
   Everything else becomes one `OsString`, so a variable containing spaces is exactly one argument and nothing is ever re-split.
4. Choose stdout and stderr: when both are `OutDest::Pipe` it creates one `os_pipe` and points both descriptors at the writer (the merged stream behind `o+e>|`), otherwise it uses `Stdio::try_from` on each destination; a background job gets `Stdio::null()` instead of an inherited terminal.
5. Choose stdin: a `ByteStream` input is handed over with `into_stdio()` when possible (child-to-child pipes without copying); other input gets `Stdio::piped()` and a thread named `external stdin worker` runs `write_pipeline_data`.
   For a non-binary `Value` or list stream, `write_pipeline_data` turns off ANSI color in a cloned config and runs the `table` command over the data, writing the rendered text.
   Measured: `ls | ^cat | lines | first 3` prints the box-drawn table rows, not file names.
6. Spawn through `ForegroundChild::spawn(command, interactive, background, ...)` (`nu-system/src/foreground.rs`).
   Only when the shell is interactive and `io::stdin().is_terminal()`, or the job is a background job, does it use a dedicated process group: `pre_exec` calls `setpgid` and, for foreground jobs, `tcsetpgrp(stdin, pgrp)`, and resets `SIGQUIT`, `SIGTSTP`, and `SIGTERM` to default in the child.
   Scripts and `nu -c` runs with a non-terminal stdin skip all of that and use a plain `Command::spawn`.
7. Wrap the child in `ChildProcess` and return `ByteStream::child(child, call.head)`.

The result is the opposite of a POSIX shell on every axis that matters for injection: argv construction never re-tokenizes, and the only text-to-argv step is the glob in step 3 ([[Field-Splitting-and-IFS]], [[Pathname-Expansion]]).

### Exit status as an error

`nu-protocol/src/process/child.rs` defines `check_ok(status, ignore_error, span)`.
`ExitStatus::Exited(code)` with a non-zero code becomes `ShellError::NonZeroExitCode`; a signal becomes `TerminatedBySignal` or `CoreDumped`, except `SIGPIPE`, which is never an error because "processes often exit with SIGPIPE".
`check_exit_status_future` walks the pipeline's exit statuses from the right, so the rightmost failure wins, which the book describes as being "similar to `set -o pipefail` in Bash" with `$env.LAST_EXIT_CODE` set to the rightmost failing code.
The behavior is gated by an experimental option, `PIPE_FAIL` in `nu-experimental/src/options/pipefail.rs`: identifier `pipefail`, `Status::OptOut` (on unless disabled), `SINCE (0, 107, 1)`, tracked in issue 16760.
`nu --experimental-options '[pipefail=false]'` turns it off; measured, `^sh -c "exit 3" | cat; print after` then prints `after` and exits 0, and with the default it prints nothing and exits 3.

Two settings control only the message, not the failure.
`DisplayErrors` in `nu-protocol/src/config/display_errors.rs` defaults to `exit_code: false` and `termination_signal: true`, which is why `^false; print "after"` in a script stops silently with status 1 (measured).
Setting `$env.config.display_errors.exit_code = true` adds the `nu::shell::non_zero_exit_code` diagnostic.

Nushell's own exit status follows the book: 1 for an error raised by Nushell itself, the external's code when an external stopped the script, and `256 - N` for an external killed by signal `N`, so `SIGTERM` becomes 241 after the kernel keeps the low 8 bits.
Measured on 0.117.0: a script that stops at `^sh -c 'echo hi; kill -TERM $$'` exits 241, while `try { ... } catch {|e| $e.exit_code }` reports `-15`.
A POSIX shell reports 143 for the same child (shells differ; see Portability), and POSIX.1-2024 only requires "greater than 128" (POSIX.1-2024 XCU 2.8.2).

Ways to handle a failure on purpose: `try { } catch {|e| $e.exit_code }` (with `finally`), `| complete` (record with `stdout`, `stderr`, `exit_code`), `| ignore` (also ignores the exit code unless `--show-errors`), and `do -i`.
The book warns that `do -i` does not make every failing external harmless once its output goes to `let` or into a pipe.
`&&` and `||` are parse errors (`nu::parser::shell_andand`, `nu::parser::shell_oror`) that name the replacement: `;` works because a failing command already stops the rest, and `try { a } catch { b }` replaces `||`.
This inverts the POSIX default, where a script continues after a failing command unless `set -e` is on and `set -e` itself has long-documented exceptions ([[errexit-Semantics-and-Exceptions]], [[Pipelines-and-And-Or-Lists]]).

### Environment

`$env` is a record of typed values.
Variables are inherited from the parent as strings, `PATH` is converted to a list at startup, and `$env.ENV_CONVERSIONS` maps variable names to `from_string` and `to_string` closures so a list can round-trip to a colon-separated string for children (configuration chapter, "ENV_CONVERSIONS"; step 9 of the launch table).
Scoping is lexical: an assignment inside a closure or a custom command is gone when it returns unless the command is defined with `def --env`, while the blocks of `if`, `for`, `while`, `loop` and `match` are not closures, so their changes persist (Environment chapter, "Scoping").
Measured: `def f [] { $env.ZZ = 1 }; f; $env.ZZ?` yields `null`, and `def --env cd2 [d] { cd $d }; cd2 /tmp; pwd` prints `/tmp`.
`PWD`, `FILE_PWD` and `CURRENT_FILE` are managed by Nushell, and any attempt to set them is rejected.

### Scripts, `-c`, and startup

A script is `nu script.nu ARGS`; if it defines `main`, the arguments are parsed against its signature, so a type mismatch is a parse error with exit 1 (measured: `def main [a: int ...]` given `abc` prints `parse_mismatch: expected int` and exits 1).
`--` makes every later argument positional.
Standard input reaches `-c` code or a script only with `--stdin`, and a shebang that wants it is `#!/usr/bin/env -S nu --stdin` (Scripts chapter, "Shebangs").
The startup table in the configuration chapter has 30 steps; for a command string or a script file it runs the standard library and `default_env.nu` stages but skips the user's `env.nu`, `config.nu`, autoload directories and the REPL, and `-n` skips every config-file stage.
So functions and aliases defined in `config.nu` do not exist in `nu -c` or a script, which is the correct default for reproducibility and the reason a script must not depend on them.

Script arguments are not passed to `main` as values.
The command-line parser in `src/command.rs` (`parse_cli_args_with_command_line`) passes every argument after the script name, or after `-c CODE`, through `escape_for_script_arg` in `nu-parser/src/deparse.rs`, and `nu-cli/src/eval_file.rs` and `eval_cmds.rs` join the results into the source text `main <args>` and parse that text (0.117.0 source).
The function quotes an argument only if `string_should_be_quoted` finds whitespace or one of `( [ { } ' ` " \ ; | #` or a leading `$`; an argument starting with `--` and containing no `=` is passed through unquoted, and for one with `=` it checks only the part after the first `=`.
Because `eval_cmds.rs` builds the same `main <args>` text, `nu -c CODE -- ARGS` is exposed exactly like `nu script.nu ARGS` (measured on 0.117.0 with `callnu.sh args`, see the pitfalls).
That design is the root of the 0.117.0 argument-injection bug described under Security and robustness.

### Jobs, plugins, and Windows

`job spawn` runs a closure in a background thread inside the same process, with `job kill`, `job send` and `job recv` for messaging, and on Unix `Ctrl+Z` freezes an external into a background job (Background Jobs chapter, "experimental support for thread-based background jobs").
This is not the POSIX job model of process groups owned by one controlling terminal ([[fg-bg-jobs-and-the-Foreground-Process-Group]]); the process-group logic in step 6 above is only used for interactive foreground externals.
Plugins are separate executables; `nu-plugin-core/src/serializers` contains `json.rs` and `msgpack.rs`, the two wire encodings, and a plugin runs with your privileges.
On Windows `run_external.rs` special-cases `cmd.exe` internals and `.bat` style launches: `escape_cmd_argument` returns the error "Arguments to CMD internal commands cannot contain embedded double quotes" with help "this case currently cannot be securely handled" rather than guess, the same hazard class as Rust's CVE-2024-24576 (see [[Windows-Shells-WSL-MSYS2-and-Cygwin]]).

### Syntax that differs from every POSIX family

| Construct | POSIX family | Nushell 0.117.0 |
| --- | --- | --- |
| `echo hi > f` | write `hi` to `f` | no redirect: `echo` returns the list `[hi, >, f]`; `^echo hi > f` passes three words to the external (Thinking in Nu) |
| `cmd 2> f`, `cmd 2>&1` | redirection | parse errors `nu::parser::shell_err`, `nu::parser::shell_outerr`; use `e> f`, `o+e> f` |
| `a && b`, `a \|\| b` | and-or list | parse errors; use `;`, `try`/`catch`, or `and`, `or` on booleans |
| `$(cmd)` | command substitution | `(cmd)` is a subexpression (measured in `probe.nu`); a backtick-quoted word is a bare string that still globs (measured) |
| `'a\nb'` | literal backslash-n | single quotes are raw, only double quotes interpret `\n`; `r#'...'#` is a raw string |
| `x=1` | assignment | `let x = 1` (immutable) or `mut x = 1`; a `mut` variable cannot be captured by a closure (parse error `expected_keyword`, "Capture of mutable variable", measured) |
| `ls`, `find`, `sort`, `date`, `kill`, `echo` | external utilities | built-ins that shadow the externals (measured with `which`); `^ls` runs the utility |

The last row is the portability trap for people who paste GNU `find` or `sort` flags: `find` in Nushell is its own text-filter command, not `find(1)`.

## Numbers and limits

| Quantity | Value | Source |
| --- | --- | --- |
| Latest release | 0.117.0, published 2026-11-10 (as of 2026-11) | GitHub releases API, fetched 2026-11-28 |
| Security-supported versions | only the most recent release | `SECURITY.md` in the 0.117.0 tree |
| `pipefail` default | on since the option was introduced as `OptOut` in 0.107.1 | `nu-experimental/src/options/pipefail.rs` |
| `nu` binary size, macOS aarch64 release asset | 79,778,304 bytes | `ls -l` of the extracted release binary, measured here |
| Largest bundled plugin binary (`nu_plugin_polars`) | 153,748,096 bytes | same, measured here |
| Built-in command count | 544 from `help commands \| length` under `nu -n` | measured here, 0.117.0 |
| Startup, `nu -n -c 1` | about 15.2 ms per run (mean of 50) | measured here, one sample, Darwin arm64 |
| Startup, `nu --no-config-file --no-std-lib -c 1` | about 12.2 ms per run (mean of 50) | measured here, one sample |
| Startup, `/bin/bash -c :` (3.2.57) and `zsh -fc :` | about 5.7 ms and 7.4 ms (mean of 50) | measured here, one sample; `/bin/sh -c :` read 9.3 ms in the same run, so ordering is indicative only |
| Launch stages in the startup table | 30 steps | configuration chapter, "Launch Stages" |
| Exit status for an external killed by signal `N` | `256 - N` from `nu` itself, `-N` inside `complete` and `catch` | Stdout, Stderr, and Exit Codes chapter; `-15` and 241 measured here |
| `exit 300`, `exit -1` on Unix | 44, 255 (low 8 bits) | same chapter |
| NVD records matching keyword "nushell" | 1 (CVE-2026-124992, status Deferred, versions up to 0.116.1) | NVD API, fetched 2026-11-28 |
| Script-argument injection issue to fix | reported 2026-11-10, fixed by merged PR 2026-11-12 | issue 19484, PR 19486 |

The startup numbers come from one run of a 50-iteration loop per command and were not repeated; the lab does not reproduce them, so do not quote them as a benchmark.
The cost model that matters is per process: a POSIX shell script that calls `nu` per iteration pays about 15 ms and an 80 MB binary load each time, so call `nu` once and loop inside it.

## Portability

Nushell is not a POSIX shell and has no compatibility mode, so the table records how each POSIX family behaves on the boundary behaviors that Nushell changes.
The lab `nushell.bats` asserts these cells; cells marked "measured here" were also run by hand in this session, and the full matrix run is the integrator's.

| Behavior | POSIX sh | macOS bash 3.2 | current bash | zsh native | zsh `--emulate sh` | dash | ksh93 | mksh | yash | posh | BusyBox ash | Nushell 0.117.0 |
| --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- |
| Unquoted `$v` holding `*.txt` globs | yes (XCU 2.6.6) | yes (measured here) | yes (measured here) | no, one word | yes (measured here) | yes (measured here) | yes (measured here, ksh93u+) | lab asserts yes | lab asserts yes | lab asserts yes | lab asserts yes | never; only a bare word globs |
| Unquoted `$v` holding `a b.txt` splits | yes (XCU 2.6.5) | yes | yes | no | yes | yes | yes | lab asserts yes | lab asserts yes | lab asserts yes | lab asserts yes | never |
| Unmatched glob | left unchanged (XCU 2.14.3) | lab asserts a literal word in every family | lab asserts | literal via `$v` (lab); a bare unmatched glob is an error, "no matches found" (`NOMATCH`, measured here) | lab asserts | lab asserts | lab asserts | lab asserts | lab asserts | lab asserts | lab asserts | literal for externals (`expand_glob`) |
| Pipeline status without `pipefail` | last command | 0 for `sh -c 'exit 3' \| cat` (measured here) | 0 (measured here) | 0 (measured here) | lab asserts 0 | 0 (measured here) | 0 (measured here) | lab asserts 0 | lab asserts 0 | lab asserts 0 | lab asserts 0 | 3, because pipefail is on |
| `set -o pipefail` available | required by POSIX.1-2024 | yes (measured here) | yes (measured here) | yes (measured here) | lab feature-detects | yes in Homebrew dash 0.5.13.5 and Debian dash 0.5.12-12 (measured); no in macOS `/bin/dash` ("Illegal option -o pipefail", measured) | yes (measured here) | yes (measured, Debian mksh 59c) | yes (measured, Alpine yash) | no, "pipefail: bad option" (measured, posh 0.14.1) | yes (measured, Alpine and Debian BusyBox) | not an option; experimental `pipefail`, default on |
| Status of a child killed by `SIGTERM` | greater than 128 (XCU 2.8.2) | 143 (measured here) | 143 (measured here) | 143 (measured here) | 143 | 143 (measured here) | 271 (measured here, ksh93u+; matrix confirms 256 + N) | 143 | 399 (384 + N, matrix) | 143 | 143 | script exits 241, `catch` and `complete` say -15 |
| Continues after a failing command | yes unless `set -e` | yes | yes | yes | yes | yes | yes | yes | yes | yes | yes | no, stops (measured) |

The yash, ksh93 and `128 + N` rows come from the vault's shell matrix measurements recorded on 2026-10-25 and 2026-10-26, which found 128 + N in most shells, 256 + N in ksh93, and 384 + N in yash.
Utility differences that affect any script that mixes the two worlds: Nushell's `ls`, `find`, `sort`, `date`, `kill` and `echo` are built-ins (measured with `which`), `cp`, `mkdir`, `mktemp`, `mv`, `touch`, `whoami` and `uname` are implemented on the uutils crates `uu_cp`, `uu_mkdir`, `uu_mktemp`, `uu_mv`, `uu_touch`, `uu_whoami` and `uu_uname` at version 0.12.0 (workspace `Cargo.toml`), and anything called with `^` is whatever GNU, BSD, macOS or BusyBox utility is first on `PATH`.

## Worked example

The lab is [lab](../labs/06-nushell/).
It has two parts, deliberately separated because the shell matrix does not ship `nu`.
The bats suite proves the POSIX side of the boundary using a stand-in `nu` that records its argv and environment, and `probe.nu` records what real Nushell 0.117.0 does and was run by hand once.

The call-site patterns, from `callnu.sh` (byte-identical to the lab file):

```sh
#!/bin/sh
# callnu.sh MODE PAYLOAD
# Calls the Nushell binary named by $NU (default: nu) with an untrusted PAYLOAD in one of three ways:
#   interp  the shell splices PAYLOAD into the Nushell source (the unsafe pattern)
#   env     PAYLOAD travels in the environment and the code reads $env.PAYLOAD
#   args    PAYLOAD travels as an argument after "--" to a `main` command defined in the code
set -eu
mode=$1
payload=$2
nu=${NU:-nu}
case $mode in
  interp)
    "$nu" -n -c "print \"hello $payload\""
    ;;
  env)
    # shellcheck disable=SC2016 # the dollar signs belong to Nushell source, not to this shell
    PAYLOAD=$payload "$nu" -n -c 'print $"hello ($env.PAYLOAD)"'
    ;;
  args)
    # shellcheck disable=SC2016 # the dollar signs belong to Nushell source, not to this shell
    "$nu" -n -c 'def main [who: string] { print $"hello ($who)" }' -- "$payload"
    ;;
  *)
    echo "usage: callnu.sh interp|env|args PAYLOAD" >&2
    exit 2
    ;;
esac
```

Run against real Nushell 0.117.0 with the payload `x"; print pwned; "`, captured here (not part of the matrix):

```text
== interp
hello x
pwned

== env
hello x"; print pwned; "
== args
hello x"; print pwned; "
```

The bats suite asserts the same property against `fake-nu.sh`: in `interp` mode the `-c` word is `print "hello x"; print pwned; ""` (the payload became code), while in `env` and `args` modes the `-c` word is identical for two different payloads and the payload arrives only as an environment value or as the argument after `--`.
That proves the POSIX side of the boundary only: what `nu` then does with an argument after `--` is a separate question, and on 0.117.0 it re-parses it (see the script-argument pitfall).
Output of `LAB_SHELL=bash bats nushell.bats` as captured here (bash 5.3.15, macOS):

```text
1..12
ok 1 interp mode splices the payload into the -c code word, so it can end the string literal
ok 2 env mode keeps the code word constant and delivers the payload only through PAYLOAD
ok 3 args mode keeps the code word constant and delivers the payload byte for byte after --
ok 4 callnu.sh rejects an unknown mode with status 2
ok 5 a pipeline's status is the last command's, so an upstream failure is invisible
ok 6 pipefail, where the shell has it, surfaces the upstream status; otherwise it is absent
ok 7 a child killed by SIGTERM gets a shell-specific status above 128
ok 8 a script goes on after a failing command unless errexit is set
ok 9 an unquoted variable holding a glob expands to the matching files, except in native zsh
ok 10 a glob that matches nothing is passed through literally
ok 11 an unquoted variable holding a space is split into two words, except in native zsh
ok 12 newline-separated text turns three files into four records; the glob keeps three
```

`probe.nu` (not in the matrix) builds on the same awkward directory as `records.sh`: files `a b`, `c`, and one name containing a newline.
Excerpt of its captured output on 0.117.0, with the absolute path prefix elided:

```text
--- records versus text
records: 3
basenames: ["a b", c, d<NL>e]
text round trip: 4
ls name for the newline file exists: false
glob path for the newline file exists: true
--- arguments to an external
variable holding a glob: 1 args: <*>
quoted glob: 1 args: <*>
no match: 1 args: <*.none>
--- environment handed to a child
children see: ["PROBE_INT=5"]
--- exit status
catch exit_code: 3
mid-pipeline failure: 3
signal: -15
types: table<name: string, type: string, size: filesize, modified: datetime> (stream) / byte stream
--- the parser refuses && before running anything
stdout="" stderr=Error: The '&&' operator is not supported in Nushell: instead of '&&', use ';' or 'and' (use ';' instead of the shell '&&', or 'and' instead of the boolean '&&') exit_code=1
```

The "text round trip: 4" line is the same failure that `records.sh lines` shows in POSIX shells: serializing three names as newline-separated text yields four records, and a list of records keeps three.
The line "ls name for the newline file exists: false" is a Nushell-specific wrinkle covered in the first pitfall below.

## Pitfalls

> [!warning] `ls` names are escaped, so they do not round-trip
> Trigger: take a file name from `ls | get name` and use it as a path, where the name contains a control character (a newline, `ESC`).
> Symptom: `ls` returns `d\u{a}e` (a literal backslash-u sequence) for the file `d<newline>e`; `path exists` on it is `false` (measured on 0.117.0), and passing it to an external names a file that does not exist.
> Cause: `escape_filename_control_chars` in `nu-command/src/filesystem/ls.rs` is applied to the `name` field "so they are displayed visibly rather than being interpreted by the terminal".
> Fix: take real paths from `glob`, which returned a path that exists in the same probe.
> See [[Hostile-Filenames]] and [[Terminal-Escape-Injection]].

> [!warning] A POSIX redirect becomes arguments, not an error
> Trigger: `echo "hello" > output.txt` or `^echo hello > output.txt` typed from muscle memory.
> Symptom: no file is written; the first form returns the list `hello > output.txt` and the second prints `hello > output.txt` (Thinking in Nu).
> Fix: `"hello" | save output.txt`, or `^echo hello o> output.txt`, and `e>`, `o+e>` for stderr and both.
> The same chapter notes `>` is the greater-than operator, so only some Bashisms are parse errors.

> [!warning] A failing external stops the script with no message
> Trigger: a script runs `^grep pattern file` that matches nothing (exit 1) and has further lines.
> Symptom: the script ends right there with status 1 and prints nothing, because `display_errors.exit_code` defaults to `false` (measured: `^false; print "after"` prints nothing and exits 1).
> Fix: handle expected non-zero statuses with `try`, `complete`, or `| ignore`, and set `$env.config.display_errors.exit_code = true` while debugging.
> A grep-style "no match" is the usual case; do not wrap everything in `do -i`, because the book notes it does not neutralize failures once the output feeds `let` or a pipe.

> [!warning] A variable holding a glob does not expand, a bare word does
> Trigger: `let g = "*.txt"; ^cmd $g` versus `^cmd *.txt`.
> Symptom: the first passes the literal `*.txt` (measured: `1 args: <*.txt>`), the second expands to the matching files; an unmatched bare glob is passed through unchanged, so `^rm *.none` runs `rm` on a file literally named `*.none`.
> Fix: for an external that should receive matches, call `glob` and spread the list with `...(glob *.txt)`; for a literal, quote it.
> The source comment calls the pass-through "error-prone".

> [!warning] Non-string environment values vanish from children
> Trigger: `$env.MY_LIST = [a b]` followed by an external that reads `MY_LIST`.
> Symptom: the child does not see the variable at all (measured); no error, because `env_to_strings` ignores `EnvVarNotAString`.
> Fix: define a `to_string` conversion in `$env.ENV_CONVERSIONS`, or assign a string.
> An integer is stringified (`PROBE_INT=5` was visible), so only structured values are lost.

> [!warning] Structured data piped into an external is rendered as a table
> Trigger: `ls | ^cat`, `$record | ^some-tool`.
> Symptom: the external reads the box-drawing table text, not names or JSON (measured; `write_pipeline_data` runs the `table` command).
> Fix: convert explicitly first: `to json`, `to text`, `to csv`, or `get name | to text`.

> [!warning] Script arguments are re-parsed as Nushell source
> Trigger: a wrapper forwards untrusted strings to `nu script.nu ARGS` on 0.117.0.
> Symptom: `nu c.nu '--x;print INJECTED'` ran `print INJECTED`, `nu c.nu 'o>' out.txt` created `out.txt` by redirecting the script's output, and `nu c.nu -- '--k=(print INJ2)'` ran `print INJ2` (all measured on 0.117.0, `def main [--x, ...args] { $args | to json --raw }`).
> Incident: issue 19484, "Script arguments run as code: `escape_for_script_arg` leaves flag names, redirections, and spreads unquoted", opened 2026-11-10 against the 0.117.0 commit, fixed by PR 19486 "Stop script arguments from running as code", merged 2026-11-12 (after the 0.117.0 release of 2026-11-10; GitHub API).
> The same shapes reach `nu -c CODE -- ARGS`: measured on 0.117.0, `callnu.sh args '--x;print pwned'` printed `hello --x` and then `pwned`.
> PR 19486 changes only `crates/nu-parser/src/deparse.rs` (and a shell test); under its rule that `--name=value` with a plain name quotes only the value, `--k=(print INJ2)` still becomes `--k="(print INJ2)"`, the same text 0.117.0 produced, and its regression cases do not include that shape after `--` (PR diff, 2026-11-28).
> So the `-- '--k=(...)'` variant is not closed by PR 19486: the merged `escape_for_script_arg` emits the same bytes as 0.117.0 for it, and the PR changes nothing downstream of the escaper (merged `deparse.rs` doc comment and diff; no release after 0.117.0 existed on 2026-11-28, so this is derived from the source, not run against a post-fix binary).
> Fix: upgrade past the fix, and until then never pass untrusted strings as arguments to a Nushell script; pass them through stdin with `--stdin` or through the environment.

> [!warning] Interpolating into `nu -c` from a POSIX shell is `eval`
> Trigger: `nu -c "print \"hello $user\""` with an attacker-influenced `user`.
> Symptom: payload `x"; print pwned; "` printed `pwned` (measured, `interp` mode above).
> Fix: keep the code a constant single-quoted string and pass data through the environment (`env` mode) or as `main` arguments after `--` (`args` mode); both were measured to print this payload as data.
> The `args` form is not safe on 0.117.0: measured with `callnu.sh args`, the payload `--x;print pwned` printed `pwned`, and `--k=(print pwned)` printed `pwned` before `hello --k=""`, because `nu -c CODE -- ARGS` re-parses its arguments as `main <args>`; only the `env` form kept every probe payload as data, see the script-argument pitfall.
> See [[Command-Injection]] and [[eval-and-sh-c]].

> [!warning] Dynamic `source` and closures capturing `mut`
> Trigger: `source $path` with a runtime path, or `mut n = 0; ... each {|x| $n += $x }`.
> Symptom: parse errors `nu::shell::not_a_constant` and `nu::parser::expected_keyword` ("Capture of mutable variable"), before anything runs.
> Fix: use a `const` path or a literal; accumulate with `reduce` or a `for` loop (a loop body is not a closure) instead of mutating inside `each`.

> [!warning] Config-defined helpers are absent in scripts and `-c`
> Trigger: a cron job, CI step or `ssh host 'nu -c ...'` calls a function or alias that lives in `config.nu`.
> Symptom: "command not found" or a parse error, because the user's `env.nu` and `config.nu` are not loaded for `-c` or a script file (configuration chapter, "Flag Behavior"; `--login`/`-l` adds the `env.nu`, `config.nu` and login steps back for a command string).
> Fix: put shared code in a module on `NU_LIB_DIRS` or in the script itself, and test with `nu -n`.

## Security and robustness

What Nushell removes: word splitting and globbing of variable values, `IFS` manipulation, and the `$(...)` text-substitution class of bug, because arguments to an external are built as a vector of `OsString`s, not a string ([[IFS-Attacks]], [[Field-Splitting-and-IFS]]).
What it adds: every place where text is re-parsed as Nushell source.
Those are `nu -c` with interpolated code, `source`/`use` of attacker-writable files, and, as of 0.117.0, the script-argument path described above, which covers both `nu script.nu ARGS` and `nu -c CODE -- ARGS`.

Specific facts and controls:

- Script arguments: issue 19484 and PR 19486 above; treat any version before the fix as unsafe for untrusted arguments (as of 2026-11).
- NVD: one record matches the keyword "nushell" on 2026-11-28, CVE-2026-124992, "Deferred", for versions up to 0.116.1, in `escape_bytes` of `crates/nu-json/src/ser.rs`, "improper neutralization of escape, meta, or control sequences", local attack, with the fix pull request (19443) awaiting acceptance at the time of the record.
  The record is thin and NVD has not analyzed it; use it as a pointer to the pull request, not as a severity statement.
- Support policy: `SECURITY.md` says Nushell is "under very active pre-stable development" and only the latest release is prioritized for security fixes, so pin and update rather than staying on an old release.
- Terminal escapes: `ls` escapes control characters in names (`ls.rs`, `escape_filename_control_chars`), which blocks the classic hostile-file-name escape-sequence injection into a terminal but breaks round-tripping, as the first pitfall shows.
- Startup code: an interactive `nu` runs `env.nu`, `config.nu`, and every `.nu` file in the vendor and user autoload directories before the prompt (launch steps 20 to 25), so anyone who can write those directories controls your shell.
  `nu -n` skips them and is the right flag for hostile or reproducible environments.
- Windows: arguments for `cmd.exe` internals containing embedded double quotes are refused, matching the lesson of CVE-2024-24576, where Rust's standard library before 1.77.2 mis-escaped arguments for `.bat` and `.cmd` files.
- MCP server: `nu --mcp` starts a Model Context Protocol server; the help text says HTTP transport binds `127.0.0.1` by default and offers `--mcp-allowed-hosts` against DNS rebinding, and `--mcp-allowed-origins` defaults to none, which "disables Origin validation for backward compatibility".
  Do not expose it beyond loopback without those flags.
- Robustness: pipefail is on, `try`/`catch`/`finally` exists, type errors in `main` are caught at parse time, and a parse error aborts before any side effect.
  The downside is that a bug that your POSIX code would survive (a failed `grep` in the middle) now stops the run, so audit each external's exit-code contract ([[Exit-Code-Contracts]]).

## The principal's view

The decision is about where the structured-data boundary should sit in your estate, not about whether Nushell is "better".
Use Nushell as an interactive shell and for scripts that are fundamentally table or JSON manipulation on machines you control, where `ls`, `ps`, `open`, `from json`, `where` and `sort-by` remove a fragile `awk`, `cut`, `jq` chain and the quoting bugs that come with it ([[When-to-Stop-Using-Text-Tools]], [[jq-Language]]).
Do not use it as the language of record for bootstrap, container entrypoints, CI steps or anything that runs on hosts you do not provision, for four reasons that cost real money: it is not in base images, the binary is about 80 MB (79,778,304 bytes here), the language is pre-1.0 and has changed defaults between releases (`pipefail` became opt-out in 0.107.1), and only the latest release gets security fixes, so you inherit an upgrade treadmill.

The trade-off against the alternatives:

- POSIX `sh` ([[Dash-and-Bashisms]]): runs everywhere and has the weakest data model; right for glue that must be portable.
- Bash 5.x or zsh: richer interactive use, still byte pipelines; right when text tools are the point.
- PowerShell ([[PowerShell-Pipelines]]), Elvish ([[Elvish]]) and YSH ([[Oils-and-YSH]]): other answers to the same question; PowerShell passes .NET objects and is the default on Windows, while Oils keeps a POSIX-compatible path.
- Python or Go: when the script needs tests, packaging, libraries, or has to be maintained by people who do not use Nushell, which is the usual end state of a script that grows past about a hundred lines.

A defensible policy: a POSIX `sh` entry point owns process, environment, and error policy; it calls one pinned `nu` invocation for the data-shaped step, passes data by environment (or by `main` arguments after `--` only on a release whose argument escaping has been fixed and re-probed), never by interpolation, and treats the exit status as the contract.
Pin the Nushell version in the same place you pin other toolchain versions, re-run the probe when upgrading, and never let `nu` be the login shell of a service account whose tooling expects `$SHELL -c` to accept POSIX syntax.
Choosing among all of them is the subject of [[Choosing-a-Shell]].

## Interview questions

> [!question] L5: What is wrong with `nu -c "print $name"` in a shell script, and what do you change it to?
>
> > [!success]- Answer
> > Besides being expanded by the POSIX shell first, the double-quoted string splices `$name` into Nushell source, so the data is parsed as code.
> > A value like `x"; print pwned; "` ends the string literal and runs `print pwned`, which was measured on 0.117.0.
> > Use a constant single-quoted program and pass the data separately: `NAME=$name nu -c 'print $env.NAME'`, or define `def main [name: string]` and call `nu -c '...' -- "$name"`, which on 0.117.0 is still re-parsed (a `name` of `--x;print pwned` ran code, measured), so prefer the environment form there.
> >
> > Follow-up: Why does the `args` form still carry risk on 0.117.0, and how do you avoid it?

> [!question] L5: Why does `^false; print "after"` in a Nushell script print nothing, and how does that differ from bash?
>
> > [!success]- Answer
> > A non-zero exit status from an external is a `ShellError::NonZeroExitCode`, so the script stops at that statement, and `display_errors.exit_code` defaults to `false`, so no message is printed.
> > Bash continues after a failing command unless `set -e` is on, and `set -e` has exceptions in conditions and and-or lists.
> > Handle expected failures with `try`, `complete`, or `| ignore`.
> >
> > Follow-up: What status does the Nushell process itself exit with, and what changes if the external was killed by `SIGTERM`?

> [!question] L5: Why does `echo hello > out.txt` not create a file in Nushell?
>
> > [!success]- Answer
> > `>` is the greater-than operator, and in an argument position it is an ordinary word, so `echo` receives three words and returns them as a list.
> > Use `save`, or the redirections `o>`, `e>`, and `o+e>`.
> > `&&`, `||`, `2>`, and `2>&1` are different: they are parse errors with named replacements.
> >
> > Follow-up: What does `^echo hello > out.txt` do?

> [!question] L6: Predict the output of these four lines on Nushell 0.117.0, given `a.txt` and `b.txt` in the current directory and a `showargs` that prints a count and each argument.
>
> ```nu
> let g = "*.txt"
> ^showargs $g
> ^showargs *.txt
> ^showargs "*.txt"
> ^showargs *.none
> ```
>
> > [!success]- Answer
> > `1 args: <*.txt>`, then `2 args: <a.txt> <b.txt>`, then `1 args: <*.txt>`, then `1 args: <*.none>`.
> > Only a bare word is a glob; a variable and a quoted string are strings, and an unmatched glob is passed through unchanged, as in POSIX shells.
> > The lab measured the variable, quoted and unmatched cases (`1 args: <*>`, `<*>`, `<*.none>`) and the source shows the bare-word path through `expand_glob`.
> >
> > Follow-up: How would you pass the matches of a pattern held in a variable?

> [!question] L6: Debug a Nushell script that worked on your laptop but fails in cron with "command not found" for a helper.
>
> > [!success]- Answer
> > The helper is defined in `config.nu` or `env.nu`; `nu -c` and `nu script.nu` skip those files (configuration chapter, flag behavior table), as do non-interactive launches.
> > Reproduce with `nu -n script.nu`, move the helper into a module on `NU_LIB_DIRS` or into the script, and use `use`, which is resolved at parse time.
> > Also check that `PATH` in cron's environment contains the `nu` binary, because Nushell only converts the inherited `PATH` string to a list.
> >
> > Follow-up: Why can't you compute the module path at run time?

> [!question] L6: Why does one of three names from `ls | get name` fail `path exists`?
>
> > [!success]- Answer
> > The file name contains a control character; `ls` escapes control characters in the `name` column with `escape_filename_control_chars`, so the returned string is not the real file name.
> > `glob` returns the real path; in the probe, the `glob` path existed and the `ls` name did not.
> > This is a deliberate terminal-safety choice that trades round-tripping for display safety.
> >
> > Follow-up: What would you check before using a Nushell-listed name as input to a destructive command?

> [!question] L6: Explain why a pipeline `^sh -c 'exit 3' | cat` has status 0 in bash and fails in Nushell.
>
> > [!success]- Answer
> > POSIX defines the pipeline status as that of the last command unless `pipefail` is enabled (POSIX.1-2024 XCU 2.9.2), so bash returns the status of `cat`, 0.
> > Nushell's `pipefail` experimental option is on by default since 0.107.1, and `check_exit_status_future` checks every external's status from the right, so the pipeline fails with code 3 and sets `$env.LAST_EXIT_CODE`.
> > `SIGPIPE` is excluded, so `^yes | head -n 1` still succeeds.
> >
> > Follow-up: How do you restore the POSIX behavior for one run?

> [!question] L7+: How do you decide whether to rewrite every automation script in Nushell because it is "safer"?
>
> > [!success]- Answer
> > The safety gain is real for the class of bugs that come from byte pipelines: no word splitting, no variable globbing, typed `main` arguments, errors by default.
> > The costs are a pre-1.0 language with changing defaults and security fixes only on the latest release, an 80 MB binary that is absent from base images, startup around 15 ms per process, and a new injection surface wherever text is re-parsed as Nushell source (script arguments on 0.117.0, `nu -c` interpolation).
> > Migrate the data-shaped scripts that live on managed developer machines, keep bootstrap and container glue in POSIX `sh`, require a pinned version, and test the exit-code contract of every external.
> > Quantify with a count of scripts that parse tool output with `awk` or `jq` and the incidents they caused, not with preference.
> >
> > Follow-up: What would make you change the answer once Nushell reaches 1.0?

> [!question] L7+: What is wrong with this wrapper that forwards a user-supplied title to a Nushell report script on 0.117.0?
>
> ```sh
> #!/bin/sh
> title=$1
> exec nu report.nu "$title"
> ```
>
> > [!success]- Answer
> > `nu` builds `main <args>` and re-parses it, so a title such as `--x;print INJECTED` or `o>` is not data (issue 19484, fixed by PR 19486 after 0.117.0).
> > Pass the data out of band: `TITLE=$title exec nu --stdin ...` reading `$env.TITLE`, or write it to stdin, and reject arguments that start with `-`.
> > Upgrade past the fix and re-test with the three shapes from the issue plus the `-- '--k=(...)'` variant, which the PR 19486 code still passes through as `--k="(...)"` exactly as 0.117.0 did.
> >
> > Follow-up: Why does `"$title"` quoting in the shell not help?

> [!question] L7+: Design a conformance check that detects when a new Nushell release changes the behavior your scripts rely on.
>
> > [!success]- Answer
> > Keep a probe script like `probe.nu` that prints the behaviors you depend on (exit status after a mid-pipeline failure, glob pass-through, which environment values reach a child, `ls` escaping, parse-error exit code), run it against each candidate release with `nu -n`, and diff against the stored output.
> > Add the exit status of `nu` itself in each scenario (1 for Nushell errors, the external's code, `256 - N` for signals).
> > Gate the pinned-version bump on a clean diff or a reviewed one, since defaults such as `pipefail` have changed between releases.
> >
> > Follow-up: Which of these behaviors can you also test from a POSIX shell without Nushell installed, and which cannot?

## Related

Prerequisites: [[PowerShell-Pipelines]]

Next: [[Oils-and-YSH]]

See also: [[Shell-Landscape-What-Runs-Where]], [[Choosing-a-Shell]], [[Elvish]], [[Fish]], [[Zsh-versus-POSIX]], [[Dash-and-Bashisms]], [[Windows-Shells-WSL-MSYS2-and-Cygwin]], [[Field-Splitting-and-IFS]], [[Pathname-Expansion]], [[Pipelines-and-And-Or-Lists]], [[errexit-Semantics-and-Exceptions]], [[Exit-Code-Contracts]], [[Command-Injection]], [[Hostile-Filenames]], [[When-to-Stop-Using-Text-Tools]]

## Further reading

- POSIX.1-2024, Shell Command Language (https://pubs.opengroup.org/onlinepubs/9799919799/utilities/V3_chap02.html): the exit-status, pipeline, field-splitting, and pathname-expansion rules that Nushell departs from.
- Nushell source, tag 0.117.0 (https://github.com/nushell/nushell/tree/0.117.0): `run_external.rs`, `pipeline_data.rs`, `process/child.rs`, `eval_ir.rs`, and `deparse.rs` are the mechanisms described here.
- Nushell book, "Thinking in Nu" (https://github.com/nushell/nushell.github.io/blob/main/book/thinking_in_nu.md): the two-stage model and the Bash differences.
- Nushell book, "Stdout, Stderr, and Exit Codes" (https://github.com/nushell/nushell.github.io/blob/main/book/stdout_stderr_exit_codes.md): the authoritative statement of pipefail, `display_errors`, and Nushell's own exit status.
- Nushell book, "Configuration", launch stages (https://github.com/nushell/nushell.github.io/blob/main/book/configuration.md): which startup files each invocation mode loads.
- Nushell issue 19484 (https://github.com/nushell/nushell/issues/19484) and PR 19486 (https://github.com/nushell/nushell/pull/19486): the primary record of the script-argument injection and its fix.
- Nushell `SECURITY.md` (https://github.com/nushell/nushell/blob/0.117.0/SECURITY.md): the supported-versions and reporting policy.
- NVD CVE-2024-24576 (https://services.nvd.nist.gov/rest/json/cves/2.0?cveId=CVE-2024-24576): why argument escaping for `cmd.exe` is refused rather than guessed.
