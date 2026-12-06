---
type: concept
track: [sde, distinguished]
level:
status: solid
last_reviewed:
sources:
  - "https://fishshell.com/docs/current/language.html"
  - "https://fishshell.com/docs/current/fish_for_bash_users.html"
  - "https://fishshell.com/docs/current/design.html"
  - "https://fishshell.com/docs/current/faq.html"
  - "https://fishshell.com/docs/current/relnotes.html"
  - "https://fishshell.com/docs/current/cmds/fish.html"
  - "https://fishshell.com/docs/current/cmds/set.html"
  - "https://fishshell.com/docs/current/cmds/math.html"
  - "https://github.com/fish-shell/fish-shell/blob/4.9.3/src/exec.rs"
  - "https://github.com/fish-shell/fish-shell/blob/4.9.3/src/expand.rs"
  - "https://github.com/fish-shell/fish-shell/blob/4.9.3/src/operation_context.rs"
  - "https://github.com/fish-shell/fish-shell/blob/4.9.3/src/env/mod.rs"
  - "https://github.com/fish-shell/fish-shell/blob/4.9.3/src/env_dispatch.rs"
  - "https://github.com/fish-shell/fish-shell/blob/4.9.3/src/env_universal_common.rs"
  - "https://github.com/fish-shell/fish-shell/blob/4.9.3/src/fs.rs"
  - "https://github.com/fish-shell/fish-shell/blob/4.9.3/src/universal_notifier/mod.rs"
  - "https://github.com/fish-shell/fish-shell/blob/4.9.3/src/builtins/shared/misc.rs"
  - "https://github.com/fish-shell/fish-shell/blob/4.9.3/src/builtins/math.rs"
  - "https://github.com/fish-shell/fish-shell/blob/4.9.3/src/builtins/exit.rs"
  - "https://github.com/fish-shell/fish-shell/blob/4.9.3/src/parse_execution.rs"
  - "https://github.com/fish-shell/fish-shell/blob/4.9.3/src/signal.rs"
  - "https://github.com/fish-shell/fish-shell/blob/4.9.3/src/fork_exec/postfork.rs"
  - "https://github.com/fish-shell/fish-shell/blob/4.9.3/src/fork_exec/mod.rs"
  - "https://github.com/fish-shell/fish-shell/blob/4.9.3/src/fork_exec/spawn.rs"
  - "https://github.com/fish-shell/fish-shell/blob/4.9.3/src/tokenizer.rs"
  - "https://github.com/fish-shell/fish-shell/blob/4.0.2/src/exec.rs"
  - "https://github.com/fish-shell/fish-shell/blob/3.7.1/src/exec.cpp"
  - "https://pubs.opengroup.org/onlinepubs/9799919799/utilities/V3_chap02.html"
  - "https://pubs.opengroup.org/onlinepubs/9799919799/functions/write.html"
  - "https://nvd.nist.gov/vuln/detail/CVE-2023-49284"
  - "https://nvd.nist.gov/vuln/detail/CVE-2014-2905"
  - "https://nvd.nist.gov/vuln/detail/CVE-2014-2906"
  - "https://nvd.nist.gov/vuln/detail/CVE-2014-2914"
  - "https://nvd.nist.gov/vuln/detail/CVE-2014-3856"
  - "https://man.openbsd.org/sshd.8"
  - "https://zsh.sourceforge.io/Doc/Release/Options.html"
---

# Fish

> [!summary] Claim
> fish is a deliberately non-POSIX shell whose parser rejects most sh syntax, whose lists replace word splitting, and whose single-process execution model (no subshells, internal commands run in the shell itself) is the root of nearly every difference a scripter hits.

Part of [Zsh, Ksh, Dash, and Other Shells](README.md) in [Shell and Unix Engineering](../README.md).

## TL;DR

- Mechanism: fish parses the whole input into an AST, expands each word in stages (command substitution, variables, braces, tilde, wildcards) into lists that are never re-split, and runs functions, builtins, blocks and command substitutions inside its own process, forking only for external commands `(fish 4.9.3 src/expand.rs, Expander::expand_string; src/exec.rs, exec_process_in_job)`.
- Rule: write fish for interactive use and fish-only tools, write portable automation in POSIX `sh`, and never feed one shell's syntax to the other, because a fish parse error replaces the whole script with status 127 and runs nothing (lab, "a parse error makes fish exit with status 127").
- Trap: nothing in fish is a subshell, so `exit` inside a pipeline stage or command substitution ends the whole shell, an infinite fish loop piped to `head` never stops, and `set -e` is "erase", not errexit (lab, "exit inside a pipeline stage", "set -e is errexit in POSIX shells").
- Portability fact: a file without a `#!` line that fails with `ENOEXEC` is re-run by `/bin/sh` (since fish 3.3.0), except names ending in `.fish` and files that fail a 256-byte text check, which exit 126 (POSIX.1-2024 XCU 2.9.1.4; lab, "a script with no shebang line is re-run by /bin/sh").
- When not to use it: as `/bin/sh`, as a login shell for accounts that automation reaches over `ssh host cmd`, or for any script that must run unchanged on dash, BusyBox ash, or macOS `/bin/sh`.

## Mental model

```mermaid
flowchart TD
  Src["Input<br/>fish -c, a script file, config.fish"] --> Parse["tokenizer.rs and ast.rs<br/>whole input parsed first<br/>syntax error -> status 127, nothing runs"]
  Parse --> Walk["parse_execution.rs<br/>tree walk inside the fish process"]
  Walk --> Expand["expand_string stages<br/>cmdsubst, variables, braces, tilde, wildcards<br/>cap 524288 results, error status 121"]
  Expand --> Kind{"process type"}
  Kind -->|"function, builtin, block"| Internal["runs inside fish<br/>same variables, no fork<br/>output buffered unless the next stage is external"]
  Kind -->|"external command"| Spawn["posix_spawn or fork + execve<br/>SIGPIPE back to default"]
  Spawn -->|"ENOEXEC and looks like text"| Sh["/bin/sh runs the file"]
  Spawn --> Status["status: exit code, or 128 + signal<br/>pipestatus: one entry per stage"]
  Internal --> Status
  Sh --> Status
```

Input is parsed completely before anything runs, so a syntax error anywhere cancels the whole script with status 127.
The tree walk expands every word in five fixed stages into a list, and the list is passed on as separate arguments with no later splitting.
Each simple command then picks a process type: a function, a builtin, or an external program; functions and builtins execute inside the fish process, so they share its variables and can change its state.
External programs go through `posix_spawn` or `fork` plus `execve` with `SIGPIPE` restored to its default action, and `ENOEXEC` on a text-looking file hands the file to `/bin/sh`.
Every path ends in a `status` value and, for pipelines, a `pipestatus` list with one entry per stage.

## How it works

### Lineage and the single-process rule

The fish design page states three goals: everything other shells can do should be possible, it should be user-friendly without losing expressiveness, and "Whenever possible without breaking the above goals, fish should follow POSIX" `(fish design page, as of 2026-11)`.
The same page lists what it chose to drop: here documents ("too similar to using echo inside of a pipeline"), subshells and process substitution (only command substitution and the `psub` function remain), aliases as a separate concept, and "the many Posix quoting styles", singling out `$'...'`.
It also states the consequence that matters for scripting: "Instead of forking when performing command substitution to provide a fake variable scope, all fish commands are performed from the same process, and fish instead supports true scoping."
The core was ported from C++ to Rust in fish 4.0.0 (2025-02-27) with no intended user-visible change `(fish release notes 4.0.0)`; the current release is 4.9.3, published 2026-09-08 (as of 2026-11).

### Parsing: one pass, then run

`fish -c CODE` and a script file are both parsed in full before execution.
`echo before; if true` prints nothing and exits 127, because the missing `end` is found first (lab, "a parse error makes fish exit with status 127 before running any statement").
`fish -n FILE` (`--no-execute`) performs only this parse and exits 127 on error `(fish cmds/fish page)`.
The tokenizer treats a backtick as an ordinary character in 4.0.2 and 4.9.3 (the only backticks in `src/tokenizer.rs` of both releases are in comments), so `` echo `echo hi` `` prints the literal text instead of failing (lab, "fish treats a backtick as an ordinary character").
Four feature flags record syntax that was changed in stages `(fish language page, "Future feature flags")`:

- `stderr-nocaret`: `^` no longer redirects stderr; on since 3.0 and read-only since 3.5.
- `qmark-noglob`: `?` is not a wildcard; default since 4.0.0.
- `regex-easyesc`: `string replace -r` needs fewer backslashes; default since 3.5.
- `ampersand-nobg-in-token`: `&` backgrounds only when followed by a separator, so `echo a&b` prints `a&b`.

Two further flags are off by default in 4.9.3: `remove-percent-self` and `test-require-arg`.
`&&`, `||` and `!` arrived in fish 3.0; `VAR=value command` overrides in 3.1; `$(command)`, usable inside double quotes, in 3.4.0; and brace groups `{ cmd; cmd }` as a compound command in 4.1.0 (2025-09-27), where fish before 4.1 used `begin; ...; end` only `(fish release notes)`.
The lab asserts the 4.1 boundary by version (lab, "braces as a compound command exist from fish 4.1").

### Expansion: five stages, lists, no splitting

`Expander::expand_string` runs the stages `stage_cmdsubst`, `stage_variables`, `stage_braces`, `stage_home_and_self` and `stage_wildcards` in that order, and each stage turns every incoming string into zero or more strings for the next `(fish 4.9.3 src/expand.rs, expand_string)`.
The language page adds that expansions go right to left within a word, and nested ones from the inside out.
The consequence people trip over is that a command substitution in the same word as `$status` runs first and replaces it: after `set -l n; set -q n`, `echo "q=$status c="(count $n)` prints `q=1 c=0`, where a separate `echo "q=$status"` printed `q=0` (lab, "a command substitution in the same word runs first").

Every variable is a list.
An unquoted `$var` expands to one argument per element, an empty list expands to nothing, and a word that mixes a list with other text becomes the Cartesian product of the two: `echo 1$foo` over `x y z` gives `1x 1y 1z`, and `echo [$x[5]]` over a two-element list prints an empty line because an out-of-range index is "no value" and the whole word vanishes (lab, "an index past the end of a list expands to no argument").
Inside double quotes a variable always becomes exactly one argument, joined with spaces, or with `:` for a path variable `(fish language page, "Quoting variables")`.
There is no word splitting: `set foo "bar baz"; printf '<%s>' $foo` prints one element (lab, "an unquoted variable is one argument in fish").
In a shell that splits, the same text is two arguments, except native zsh, where `SH_WORD_SPLIT` is off by default `(zsh Options, SH_WORD_SPLIT)`.

A command substitution splits its output on newlines only, never on `IFS` (`IFS` set empty disables line splitting and is deprecated); `string split0` or `string collect` as the last command changes that.
In `populate_subshell_output` an element that is not explicitly separated is split on `\n`, which is always the case for a substitution inside a word, because `exec_subshell_for_expand` passes `split` as true; the branch that trims only one final newline serves other callers `(fish 4.9.3 src/exec.rs, populate_subshell_output, exec_subshell_for_expand)`.
For a double-quoted substitution, `expand_cmdsubst` joins the lines again with `\n` and then strips every trailing newline, "to mimic POSIX shells" `(fish 4.9.3 src/expand.rs, expand_cmdsubst)`.
The lab's quoted `"$(printf 'a\nb\n\n\n')"` has length 3, so all trailing newlines went (lab, "a command substitution splits on newlines only").
The substitution runs in the same process through `exec_subshell_internal`, which pushes a `BlockType::Subst` block and captures stdout into an `IoBufferfill` `(fish 4.9.3 src/exec.rs, exec_subshell_internal)`.

Wildcards behave like bash `failglob` with exceptions.
If no wildcard in a command matches, the command does not run and `$status` is 124; `set`, `count`, `for`, `path` and environment overrides instead expand an unmatched wildcard to nothing `(fish language page, "Wildcards")`.
Within a single word that expands to several strings, `echo $dirs/*.txt` fails only if every pattern fails `(fish 4.9.3 src/expand.rs, expand_string, the WildcardNoMatch swallow)`.
Results sort case-insensitively and naturally, so `a1 a2 a10 B1 b2` is already in order, and dotfiles need a literal dot (lab, "wildcard results sort naturally").
Two guards bound the work: an expansion may produce at most `EXPANSION_LIMIT_DEFAULT = 512 * 1024 = 524288` results, and a command substitution may emit at most `DEFAULT_READ_BYTE_LIMIT = 1024 * 1024 * 1024` bytes (1 GiB), overridden by `fish_read_limit` `(fish 4.9.3 src/operation_context.rs; src/env/mod.rs)`.
Exceeding the first gives status 121 (`STATUS_EXPAND_ERROR`); exceeding the second discards the data, fails the whole outer command and sets 122 (`STATUS_READ_TOO_MUCH`) `(fish 4.9.3 src/builtins/shared/misc.rs; src/exec.rs, exec_subshell_internal)`.
The lab brackets the first limit exactly (724 squared passes, 725 squared fails) and exercises the second with a 10-byte override (lab, "the expansion limit is 524288 results", "a command substitution larger than fish_read_limit").

### Variables, scopes, and the environment

`set` creates variables in one of four scopes: local to a block, function, global, or universal.
A variable assigned with no scope flag goes to the smallest existing scope that holds that name, or to function scope inside a function and global scope outside one `(fish language page, "Variable Scope")`.
`if`, `for`, `while`, `begin`, `function` and `switch` blocks open a local scope, so `set -l` inside an `if` is gone after `end`, while an unscoped `set` at top level is global (lab, "set -l in an if block is gone after end").
Export is a separate attribute, not a scope.
An exported list reaches a child joined with spaces, and a path variable (name ending in `PATH`, or marked with `--path`) is joined with colons; the lab sees `LAB_LIST=a b` and `LAB_PATH=x:y` in the child's environment (lab, "an exported list is joined with spaces").

`VAR=value command` sets the variable first and expands the rest of the line afterward, the opposite of POSIX `sh`, where `foo=banana; foo=gagaga echo $foo` expands `$foo` before the assignment applies `(POSIX.1-2024 XCU 2.9.1.1)`.
In fish the assignment is installed as a `LOCAL_EXPORTED` variable in a block that wraps the command `(fish 4.9.3 src/exec.rs, exec_process_in_job)`, so `-l` options of a builtin run under an override are local to that wrapper and vanish: `IFS=, read -l p q r` leaves all three empty, while `-g` keeps them (checked by hand on fish 4.9.3, 2026-11-28, not a lab test).

Universal variables live in `$XDG_CONFIG_HOME/fish/fish_variables` and are shared by every session of the user.
The file starts with `# This file contains fish universal variable definitions.` and `# VERSION: 3.0`, then one `SETUVAR [--export] [--path] name:value` line per variable, with list elements separated by the escape text `\x1e` and a space written as `\x20` `(fish 4.9.3 src/env_universal_common.rs, SAVE_MSG, UVARS_VERSION_3_0)`.
Writers take `flock` on the containing directory, write a temporary file, `fsync` it, and rename it over the original; a remote filesystem disables the lock `(fish 4.9.3 src/fs.rs, LockedFile::new, rewrite_via_temporary_file)`.
Other sessions learn of a change through a notifier that carries no data, only "the file changed": `notifyd` on macOS, `inotify` on Linux, `kqueue` on BSD, and a null notifier elsewhere `(fish 4.9.3 src/universal_notifier/mod.rs, create_notifier)`.
Under `--no-config`, a `set -U` silently becomes a global and nothing is saved (lab, "with --no-config a universal set lands in the global scope").

### Command lookup and execution

Without a slash, a name resolves as a function (autoloading `NAME.fish` from `$fish_function_path` on first use), then a builtin, then an executable on `PATH`; the decorators `command`, `builtin` and `exec` bypass the earlier steps `(fish 4.9.3 src/parse_execution.rs, process_type_for_command)`.
If nothing matches, fish calls `fish_command_not_found` when it exists and sets 127.
`type -t` reports which kind won; `echo` is a builtin, `uname` is a file, and a user-defined function shadows both (lab, "command lookup finds a function").

External commands use `posix_spawn` when available, with two exceptions: a job that will be put in the foreground (fish must call `tcsetpgrp` between fork and exec to avoid a race) and a redirection of an fd onto itself such as `cmd 6< file`, which needs `FD_CLOEXEC` cleared in a forked child `(fish 4.9.3 src/exec.rs, can_use_posix_spawn_for_job)`.
`fork` is retried `FORK_LAPS = 5` times, 1 ms apart, on `EAGAIN` `(fish 4.9.3 src/fork_exec/postfork.rs, execute_fork)`.
The `fish_use_posix_spawn` variable switches the fast path off `(src/env_dispatch.rs, handle_fish_use_posix_spawn_change)`.

fish ignores `SIGPIPE` and `SIGQUIT` for itself and installs its own handlers for `SIGINT` and `SIGCHLD` `(fish 4.9.3 src/signal.rs, signal_set_handlers)`.
Children get default dispositions back, in the forked path through `signal_reset_handlers` and in the `posix_spawn` path through `posix_spawnattr_setsigdefault`; an inherited ignored `SIGHUP` is the one exception, preserved for `nohup` `(fish 4.9.3 src/signal.rs, signal_reset_handlers; src/fork_exec/spawn.rs)`.
So an external `yes` piped into `head` dies of `SIGPIPE` and shows 141 in `$pipestatus`, while a fish function in the same position does not (see Pipelines).

When `execve` fails with `ENOEXEC`, fish applies the heuristic POSIX permits `(POSIX.1-2024 XCU 2.9.1.4)`.
`is_thompson_shell_script` returns false for paths ending in `.fish`, opens the file, reads up to 256 bytes, and `is_thompson_shell_payload` accepts them if there is no NUL byte, or if a lowercase letter, `$` or a backtick is followed later by a newline anywhere in those bytes; the doc comment says "before the first NUL byte", but the loop never stops at a NUL, so `\177ELF\0abc` plus a newline is handed on (lab, "a NUL before the first lowercase letter does not stop the hand-off"); it then re-runs `execve("/bin/sh", [/bin/sh, file, args...])`, which supports at most 128 arguments because the code runs after `fork` and may not allocate `(fish 4.9.3 src/exec.rs, is_thompson_shell_script, signal_safe_launch_process)`.
The `.fish` exclusion is present in 3.7.1 and 4.0.2 as well `(fish 3.7.1 src/exec.cpp; 4.0.2 src/exec.rs)`.
POSIX's own note suggests "a NUL byte prior to a newline byte" as the usual heuristic `(POSIX.1-2024 XCU 2.9.1.4, Note)`; fish's rule instead keys on lowercase letters, which rejects an all-uppercase prefix such as `\177ELF\0\001 FOO` that the POSIX rule would also reject, but accepts some files with an early NUL that the POSIX rule would refuse, and the source comment explains that binary magic numbers (PNG, JFIF, MZ) are usually uppercase and that the looser rule admits scripts with concatenated binary content such as Actually Portable Executable.
Otherwise the exit code comes from `exit_code_from_exec_error`: `ENOENT` and `ENOTDIR` give 127, `EACCES` and `ENOEXEC` give 126 `(fish 4.9.3 src/exec.rs, exit_code_from_exec_error)`, matching POSIX XCU 2.8.2.

### Pipelines: internal stages are not concurrent

`exec_process_in_job` decides, per stage, whether `piped_output_needs_buffering`, which is true for every stage that is not last, unless it is the "deferred" stage `(fish 4.9.3 src/exec.rs, exec_process_in_job)`.
A function, block or builtin that feeds another internal stage cannot run concurrently, because both would live in one process; fish therefore runs the producer to completion, captures its output in an `IoBufferfill`, and writes it afterward through a dedicated thread pool created as `ThreadPool::new(1, usize::MAX)`, one thread with an unbounded queue `(fish 4.9.3 src/exec.rs, exec_block_or_func_process, exec_thread_pool, run_internal_process)`.
The comment in the source gives the reason: `echo $big | string match ...` would deadlock a pipe buffer if one process tried to feed itself.

When an internal stage feeds an external one, `get_deferred_process` marks it, fish launches the external process first, and then runs the internal producer writing straight into the pipe `(fish 4.9.3 src/exec.rs, get_deferred_process)`.
So `for i in (seq 1 5); sleep 1; echo $i; end | cat` streams, which is the case the source comment cites.
The lab shows both regimes with a producer that creates a flag file one second before it writes its second line: in an internal-to-internal pipeline the consumer's first `read` sees the flag already present (`producer-finished`), and with an external producer it does not (`producer-running`) (lab, the two `pipeline.fish` tests).

Two behaviors follow directly.
`read` in the last stage runs in the main shell, so `echo x | read -l v; echo $v` sets `v`, where bash and dash discard it (lab, "read at the end of a pipeline sets a variable").
Native zsh 5.9.2 and ksh93u+ 2012 also keep the value, while `zsh --emulate sh` discards it (host run 2026-11-28, not a lab test), so "pipeline stage equals subshell" is a bash habit and not a rule of Unix shells.
And a deferred internal producer writes to a pipe whose reader may be gone: with `SIGPIPE` ignored, `echo` gets `EPIPE`, the failure does not stop the loop, and the function runs on.
The lab's producer keeps writing after `head -n 1` exits and still creates its flag file, where the same function in a POSIX shell is killed by `SIGPIPE` (lab, "a fish function keeps running after the reader of its pipe has exited", "a POSIX shell function is killed by SIGPIPE").
POSIX XSH `write` requires `SIGPIPE` for a pipe with no reader `(POSIX.1-2024 XSH write, EPIPE)`; fish opts out in its own process by design.

Status reporting is per stage.
`$pipestatus` holds one entry per stage, `not` negates `$status` but not `$pipestatus` (`not true | true` gives status 1 and pipestatus `0 0`), and there is no `pipefail`: the language page argues that it is unreliable because an early stage may or may not see `SIGPIPE` depending on timing (lab, "pipestatus lists every stage and ignores not").
`exit` inside a stage or a command substitution ends the whole shell, because it only sets `exit_current_script` in the parser; the source carries a TODO that this will not stop a concurrent pipeline `(fish 4.9.3 src/builtins/exit.rs)` (lab, "exit inside a pipeline stage", "exit inside a command substitution").

### Exit statuses

fish reuses the usual 0, 1, 126 and 127, and adds a band just below them for errors found before a command runs.
The constants in `src/builtins/shared/misc.rs` are `STATUS_CMD_ERROR` 1, `STATUS_INVALID_ARGS` 2, `STATUS_EXPAND_ERROR` 121, `STATUS_READ_TOO_MUCH` 122, `STATUS_ILLEGAL_CMD` 123, `STATUS_UNMATCHED_WILDCARD` 124, `STATUS_NOT_EXECUTABLE` 126, `STATUS_CMD_UNKNOWN` 127 and `STATUS_NO_VARIABLES_GIVEN` 255.
A process killed by a signal reports 128 plus the signal number, and `$fish_kill_signal` holds the number `(fish language page, "The status variable")`.
A builtin's code above 255 is saturated to 255 rather than wrapped, so `exit 300` exits 255 where a C `exit(300)` would give 44 (lab, "exit saturates at 255"; `src/builtins/shared/misc.rs, builtin_run`).
A parse error in `-c` text exits 127.

### Startup and configuration

On every start, interactive or not, fish sources `conf.d/*.fish` snippets from the user's config directory, the system config directory, and the `vendor_conf.d` directories of every `$XDG_DATA_DIRS` entry, then the system `config.fish`, then the user's `config.fish` `(fish language page, "Configuration files")`.
Within `conf.d`, files are ordered naturally, so `2-b.fish` and `3-c.fish` run before `10-a.fish` (lab, "conf.d snippets run in natural order").
`fish -N` or `--no-config` skips all of it, and scripts that care about start-up time or hermetic behavior should use it; guards such as `status is-interactive` keep interactive-only setup out of `fish -c`.
The cost is real: see the measurement in the next section.

## Numbers and limits

| Limit or fact | Value | Source and date |
|---|---|---|
| Results one expansion may produce | 524288 (512 * 1024); 724 x 724 = 524176 passes, 725 x 725 = 525625 fails | `EXPANSION_LIMIT_DEFAULT`, fish 4.9.3 `src/operation_context.rs`; boundary by lab, as of 2026-11 |
| Bytes a command substitution may emit | 1 GiB by default, `fish_read_limit` overrides, overflow sets status 122 | fish 4.9.3 `src/env/mod.rs`, `src/exec.rs`; override by lab (10 bytes) |
| Largest exit code of a builtin | 255 (larger values saturate) | fish 4.9.3 `src/builtins/shared/misc.rs`, `builtin_run`; lab |
| `math` result magnitude | error at 2^53 = 9007199254740992 and above; default scale 6 | `MAX_CONTIGUOUS_INTEGER`, fish 4.9.3 `src/builtins/math.rs`; lab |
| Status codes below 127 | 121 expand error, 122 read too much, 123 illegal command name, 124 unmatched wildcard, 126 not executable | fish 4.9.3 `src/builtins/shared/misc.rs`; 121, 122, 124, 126 by lab |
| No-shebang fallback | first 256 bytes inspected, at most 128 arguments, `.fish` names excluded | fish 4.9.3 `src/exec.rs`, `is_thompson_shell_script`; lab for exclusion and 126 |
| `fork` retries | 5 attempts, 1 ms apart | fish 4.9.3 `src/fork_exec/postfork.rs` |
| Writer threads for buffered internal output | 1, unbounded queue | fish 4.9.3 `src/exec.rs`, `exec_thread_pool` |
| Universal variable file format | `VERSION: 3.0`, `\x1e` between list elements | fish 4.9.3 `src/env_universal_common.rs`; lab |
| Releases | 4.0.0 on 2025-02-27 (Rust), 4.1.0 on 2025-09-27 (`{ }` groups), 4.9.3 on 2026-09-08 (latest) | fish release notes and GitHub release list, as of 2026-11 |
| Start-up, `fish --no-config -c :` | median 10.6 ms, p90 22.3 ms, n = 200 | measured here 2026-11-29 (macOS 27.3, arm64, load average about 17), not by the lab |
| Start-up, other shells on the same run | bash 3.2.57 `--norc --noprofile` 7.7 ms, dash 3.2 ms, `zsh -f` 6.8 ms, `/usr/bin/true` 2.0 ms | same run, medians of 200 |

The start-up rows are single-host measurements of process wall time with `perl` `Time::HiRes` around `system`; they show the order of magnitude, not a general ranking, and the host was heavily loaded, which inflates every row.
How much `conf.d` adds depends entirely on what the host's snippets do, so measure with `fish --profile-startup`; on this host, with load average about 17, a plain `fish -c :` took over a second in one timed run, so its median is not tabulated.

## Portability

fish is not a POSIX shell, so the useful axis is what each construct does in fish versus in the sh family.
The sh-family columns follow the specification where it is mandatory (the lab asserts the same output from whichever shell `LAB_SHELL` names, and the integrator's matrix covers dash, ksh93, mksh, yash, posh and BusyBox ash); the macOS host column was run by hand on 2026-11-28 with bash 3.2.57, bash 5.3.15, dash 0.5.13.5 (Homebrew), zsh 5.9.2 and ksh93u+ 2012-08-01, and the `read`, `$'...'` and pipe-writer rows were re-run the same day with Homebrew bash 5.3.20, which gave the same answers.

| Construct | POSIX sh and every conforming shell | fish 4.9.3 | Evidence |
|---|---|---|---|
| `$((1 + 2))` | arithmetic expansion, required `(POSIX.1-2024 XCU 2.6.4)` | parse error, status 127, nothing runs | lab "fish rejects arithmetic expansion" |
| backtick substitution | required `(XCU 2.6.3)` | literal characters, no error | lab "fish treats a backtick" |
| `for x in ...; do ...; done` | required `(XCU 2.9.4.2)` | parse error, 127 | lab "fish has no do and done" |
| `${x}` | required `(XCU 2.6.2)` | parse error, 127 | lab "fish rejects a braced variable name" |
| `$?` and `$$` | required `(XCU 2.5.2)` | parse error; use `$status` and `$fish_pid` | lab "fish has no dollar-question-mark", "dollar-dollar" |
| `f() { ...; }` | required `(XCU 2.9.5)` | parse error; `function f ... end` | lab "fish rejects the name() function syntax" |
| unquoted `a\nb` | `anb` `(XCU 2.2.1)` | `a`, newline, `b` | lab "an unquoted backslash-n" |
| `set -e` | errexit `(XCU 2.15, set)` | error "--erase: option requires an argument", status 2; script continues | lab "set -e is errexit" |
| `foo=x cmd $foo` | `$foo` expanded before the assignment applies `(XCU 2.9.1.1)` | assignment applies first, new value seen | lab "a variable assignment in front of a command" |
| here documents | required `(XCU 2.7.4)` | none | fish for bash users |
| `set -o pipefail` | specified `(XCU 2.9.2)` | none; `$pipestatus` list | fish language page |
| no-`#!` file after `ENOEXEC` | shell shall run it as a shell script, unless an optional heuristic rejects it with 126 `(XCU 2.9.1.4)` | retried with `/bin/sh` after a text check, never for `*.fish` | lab "a script with no shebang line", ".fish", "refused by fish itself", "a NUL before the first lowercase letter" |
| `exit` in a pipeline stage | leaves only the stage that ran in a subshell | ends the whole shell | lab "exit inside a pipeline stage" |

Shells differ among themselves on four rows that matter when comparing against fish.

| Behavior | bash 3.2.57 and 5.3.15 | dash | zsh 5.9.2 native \| `--emulate sh` | ksh93u+ 2012 | fish 4.9.3 | Evidence |
|---|---|---|---|---|---|---|
| unquoted `$x` holding `a b` is | 2 words | 2 words | 1 word \| 2 words | 2 words | 1 word | lab "an unquoted variable is one argument" (all families asserted); zsh Options, `SH_WORD_SPLIT` |
| `echo x \| read v; echo $v` | empty | empty | `x` \| empty | `x` | `x` | host run 2026-11-28; fish lab "read at the end of a pipeline" |
| writer to a pipe with no reader | killed | killed | killed | killed (93u+ 2012 host run 2026-11-28; not run on ksh93u+m, whose pipelines use sockets, so `ECONNRESET` is possible there per the shell matrix) | survives, `echo` gets `EPIPE` | lab "a POSIX shell function is killed by SIGPIPE"; `(POSIX.1-2024 XSH write, EPIPE)` |
| `$'a\nb'` | newline | 0.5.12: literal `$` before the word (shell matrix); 0.5.13.5 (Homebrew, host run): newline | newline | newline | not supported; unquoted `\n` is already a newline | shell matrix; fish for bash users |

POSIX.1-2024 added dollar-single-quotes as XCU 2.2.4, but the vault's matrix measured dash 0.5.12 and posh 0.14.1 as not supporting it, while dash 0.5.13.5 on the host accepts it, so dash's answer depends on the release.
The remaining matrix shells are covered by what the matrix already found: `<(cmd)` is process redirection, not substitution, in yash, and the signal-killed status is 128 + N in most shells, 256 + N in ksh93 and 384 + N in yash, against fish's 128 + N `(fish language page, "The status variable")`.
Utilities do not change with the shell: fish runs whatever `grep`, `sed`, `awk` or `sort` is on `PATH` (GNU, BSD and macOS, BusyBox or uutils), and adds its own `string`, `math`, `count` and `path` builtins in place of them, so a fish script that uses `string` is portable only across fish releases that have the subcommand.
Run `fish --version` and check the release notes before depending on a recent builtin option.

## Worked example

The lab is [lab](../labs/06-fish/).
Every script is started by the shell under test, which then launches fish; `fishrun.sh` is `exec fish --no-config "$@"`.

`pipeline.fish` shows that internal-to-internal pipelines serialize (verbatim from the lab):

```fish
#!/usr/bin/env fish
# pipeline.fish MODE FLAGFILE: does the consumer of a pipeline start before its producer finishes?
# MODE internal: both stages are fish functions.
# MODE external: the producer is a /bin/sh child and the consumer is a fish function.
# The producer writes "first", waits one second in an external sleep, creates FLAGFILE, writes "second".
# The consumer reads "first" and reports whether FLAGFILE exists at that moment.
function consumer
    read -l line
    if test -e $argv[1]
        echo producer-finished
    else
        echo producer-running
    end
    cat >/dev/null
end

function producer
    echo first
    /bin/sleep 1
    touch $argv[1]
    echo second
end

switch $argv[1]
    case internal
        producer $argv[2] | consumer $argv[2]
    case external
        sh -c 'echo first; /bin/sleep 1; : > "$1"; echo second' sh $argv[2] | consumer $argv[2]
    case '*'
        echo "pipeline.fish: unknown mode: $argv[1]" >&2
        exit 2
end
```

`sigpipe.fish` and `sigpipe.sh` run the same probe in fish and in the shell under test (verbatim):

```fish
#!/usr/bin/env fish
# sigpipe.fish FLAGFILE: the same probe as sigpipe.sh, written in fish.
# fish ignores SIGPIPE in its own process, so a function writing to a pipe that has no reader
# gets an error from echo and keeps running.
# Prints "killed" if FLAGFILE was never created and "survived" if it was.
function producer
    echo first
    /bin/sleep 1
    echo second
    touch $argv[1]
end

producer $argv[1] | head -n 1 >/dev/null
if test -e $argv[1]
    echo survived
else
    echo killed
end
```

```sh
#!/bin/sh
# sigpipe: does a shell function keep running after the reader of its pipe has exited?
# Usage: sigpipe.sh FLAGFILE
# The function writes "first", waits one second in an external sleep, writes "second", then creates FLAGFILE.
# head exits after the first line, so the second write meets a pipe with no reader and SIGPIPE ends the writer.
# Prints "killed" if FLAGFILE was never created and "survived" if it was.
flag=$1
producer() {
  echo first
  /bin/sleep 1
  echo second
  : >"$flag"
}
# shellcheck disable=SC2312 # the producer dying of SIGPIPE is the behavior under test, observed through FLAGFILE
producer | head -n 1 >/dev/null
if [ -e "$flag" ]; then
  echo survived
else
  echo killed
fi
```

`syntax.sh` runs one snippet in the shell under test (through `eval` in a command substitution, which is a subshell, so `set -e` stays contained) and in `fish -c`, then prints both results.
This is a simplified excerpt; the lab file also holds the `errexit`, `override`, and error branches:

```sh
case $1 in
  arith) code='echo $((1 + 2))' ;;
  backtick) code='echo `echo hi`' ;;
  for) code='for i in 1 2; do echo $i; done' ;;
  func) code='f() { echo hi; }; f' ;;
  escape) code="printf '%s' a\\nb" ;;
esac
sh_raw=$(eval "$code" 2>/dev/null)
fish_raw=$("${LAB_FISH:-fish}" --no-config -c "$code" 2>/dev/null)
fish_rc=$?
```

Output captured on 2026-11-28 (macOS 27.3 arm64, fish 4.9.3, bats 1.14.0, `sh` is macOS `/bin/sh`, bash 3.2.57 in POSIX mode) from one `bats --tap fish.bats` run of 56 tests, all `ok`, with the first lines:

```
1..56
ok 1 fish is installed and is a 3.x or 4.x release
ok 2 an unquoted variable is one argument in fish and two in POSIX shells, except native zsh
ok 3 fish rejects arithmetic expansion at parse time with status 127 and runs nothing
...
ok 29 a fish function piped into a fish function runs to completion before the consumer sees any data
ok 30 an external producer piped into a fish function runs concurrently with the consumer
...
ok 33 a fish function keeps running after the reader of its pipe has exited, because fish ignores SIGPIPE
...
ok 56 with --no-config a universal set lands in the global scope and is not saved
```

The lab file now holds 58 tests: one more (`test -n` with an unset variable) was added after that run and its two commands were checked by hand, printing `0` then `1` by default and `1` then `1` with `--features test-require-arg`.
The NUL test was later split into two that read fish's own "Failed to execute process" message, because on a host whose `/bin/sh` is bash both fish and bash refuse a binary with 126; both new tests ran once on 2026-11-28 and were `ok`.
The probes' own output, run directly under bash 3.2.57, bash 5.3.15, dash and zsh 5.9.2 (and `zsh --emulate sh` for the syntax lines), with `fish 4.9.3`:

```
$ syntax.sh arith      sh=[3] fish=[127:]
$ syntax.sh backtick   sh=[hi] fish=[0:`echo hi`]
$ syntax.sh for        sh=[1/2] fish=[127:]
$ syntax.sh escape     sh=[anb] fish=[0:a/b]
$ syntax.sh errexit    sh=[] fish=[0:survived]
$ syntax.sh override   sh=[banana] fish=[0:gagaga]
$ split.sh             sh=2 fish=1      (bash, dash, zsh --emulate sh)
$ split.sh             sh=1 fish=1      (zsh)
$ sigpipe.sh FLAG      killed           (bash, dash, zsh)
$ fishrun.sh sigpipe.fish FLAG          survived
$ fishrun.sh pipeline.fish internal FLAG   producer-finished
$ fishrun.sh pipeline.fish external FLAG   producer-running
$ echo x | read v; echo "[$v]"     bash 3.2.57, bash 5.3.15, dash 0.5.13.5, zsh --emulate sh: []
                                   zsh 5.9.2 native, ksh93u+ 2012: [x]
```

The `syntax.sh` lines were identical under bash 5.3.15, dash, zsh and `zsh --emulate sh`; the `sh=[...]` field follows each shell's POSIX behavior.

## Pitfalls

> [!warning] An infinite fish loop piped into a reader never stops
> Trigger: `while true; echo x; end | head -1`, or any fish function that loops forever and writes to a pipe whose reader exits.
> Symptom: `head` prints one line and exits, then the pipeline hangs with the loop spinning, because `SIGPIPE` is ignored in fish and `echo` only reports `EPIPE`; a measured run was still spinning when a 15-second alarm killed it (re-run 2026-11-29, status 142).
> Fix: use an external producer (`yes`, `seq`) that dies of `SIGPIPE`, bound the loop, or test `$status` of the write and `break`; the lab's `sigpipe.fish` isolates the mechanism with a bounded loop.
> Source: fish 4.9.3 `src/signal.rs`, `signal_set_handlers`; measured here 2026-11-28.

> [!warning] `exit` and `cd` do not stay inside a pipeline or substitution
> Trigger: `true | exit 3; echo after` or `set x (echo a; exit 4)`, written by someone who expects a subshell.
> Symptom: the whole shell exits with 3 or 4 and `after` never prints; the converse also bites, a `cd` inside `begin ... end | cat` changes the directory of the main shell.
> Fix: put isolation in a function with `set -l`, or run `fish -c '...'` when a separate process is needed.
> Source: fish `src/builtins/exit.rs`; fish for bash users, "Subshells"; lab, "exit inside a pipeline stage".

> [!warning] `set -e` is not errexit, and fish has no errexit
> Trigger: a script begins `set -e` and then `cd /nonexistent; rm -f ./*`.
> Symptom: `set -e` prints "option requires an argument" and returns 2, the script keeps going, `cd` fails, and `rm -f ./*` deletes the current directory's contents (reproduced on a scratch directory: the script file itself was removed).
> Fix: check each status, `cd $dir; or exit 1`, and keep dangerous commands behind an explicit guard.
> Source: fish `cmds/set` page ("set -e" erases); lab, "set -e is errexit in POSIX shells and an erase".

> [!warning] `test -n $v` is true when `$v` is empty or unset
> Trigger: `if test -n $v` where `$v` is an empty list.
> Symptom: the expansion vanishes, `test -n` is called with one argument, fish applies the POSIX one-argument rule (a non-empty string is true), and the branch runs (status 0); quoting gives 1.
> Fix: write `test -n "$v"`, or turn the feature flag on with `fish --features test-require-arg`, where the bare form returns 1.
> Source: fish language page, "Quoting variables" and "Future feature flags"; lab, "test -n with an unset variable is true unless the variable is quoted".

> [!warning] An unmatched wildcard aborts the command that a POSIX shell would pass through
> Trigger: `scp host:*.txt .`, `apt install ncurses-*`, `git log -- *.zz`, anywhere the remote tool should see the glob.
> Symptom: `fish: No matches for wildcard`, status 124, the command never starts, while bash passes the literal pattern on.
> Fix: quote the pattern, `apt install "ncurses-*"`; use `set`, `count` or `for` when an empty result is acceptable.
> Source: fish FAQ, "My command prints No matches for wildcard but works in bash"; lab, "a wildcard with no match gives status 124".

> [!warning] Every `fish -c` runs `conf.d`, including vendor snippets
> Trigger: tools that start `fish -c` for each action (editor integrations, `$SHELL -c` wrappers, prompts), on a host with heavy `conf.d` or `vendor_conf.d` snippets.
> Symptom: each `fish -c` pays for every snippet in `conf.d` and `vendor_conf.d`, so the cost is whatever those snippets run; `--no-config` skips them (about 10.6 ms median on the measured host, 2026-11-29).
> Fix: `fish --no-config` for scripts, `status is-interactive` guards around interactive-only setup, and `fish --profile-startup FILE -c exit` to find the offender.
> Source: fish language page, "Configuration files"; measured here 2026-11-29.

> [!warning] `eval` of an interpolated string is command injection
> Trigger: `set f "a; echo INJECTED"; eval "echo $f"`.
> Symptom: the injected command runs; fish evaluates the string as code exactly as `sh -c` would.
> Fix: pass data as separate arguments, or `eval echo (string escape -- $f)`, which prints `a; echo INJECTED` as one word.
> Source: lab, "eval of an interpolated string runs injected commands"; vault note [[eval-and-sh-c]].

> [!warning] A universal variable grows each time `config.fish` appends to it
> Trigger: `set -U fish_user_paths $fish_user_paths /opt/bin` in `config.fish`, or `set -Ua`.
> Symptom: `fish_variables` gains the element on every shell start, and the file is shared by all sessions.
> Fix: set universal variables once at the prompt, and use `set -g` or `fish_add_path` inside `config.fish`.
> Source: fish language page, "Universal Variables" ("Do not append to universal variables in config.fish").

> [!warning] `$status` shares a word with a command substitution
> Trigger: `echo "q=$status c="(count $n)` after a successful `set -q n` on an empty list.
> Symptom: the substitution runs first and its status 1 replaces the status you meant to print (`q=1 c=0`).
> Fix: assign `set -l s $status` on its own line before building the word.
> Source: fish language page, "Combining different expansions"; lab, "a command substitution in the same word runs first".

## Security and robustness

- No subshells and no errexit mean that failure handling is explicit: use `; or return` and `; or exit N` after every command that matters, and read `$pipestatus` for pipelines, since there is no `pipefail`.
- `eval`, `source`, and `fish -c` evaluate strings as code, so the same injection rules as `sh -c` apply; `string escape` is the quoting primitive, and the lab proves it neutralizes `;` (lab, "eval of an interpolated string").
- A fish parse error cancels the whole script, which is safer than a half-run POSIX script, but a failing `cd` followed by `rm` still runs because there is no errexit.
- CVE-2023-49284: fish used Unicode non-characters internally as markers for wildcards and expansions and accepted them in command substitution output instead of converting them to a safe internal form; NVD's example is that `echo \UFDD2HOME` printed the same as `echo $HOME`, and the same marker arriving from an external program's output could trigger a variable or brace expansion (information disclosure or denial of service, no code execution found); CVSS v3.1 scores of 3.9 and 6.6 appear in the NVD record; fixed in fish 3.6.2 `(NVD CVE-2023-49284)`.
  The lab checks that the bytes survive literally on 4.9.3 (lab, "a Unicode non-character in command substitution output").
- The 2014 batch fixed in fish 2.1.1: CVE-2014-2905 (no proper credential check on the universal-variable socket `/tmp/fishd.socket.USER`, a local privilege gain), CVE-2014-2906 (`psub` temporary file with a predictable name), CVE-2014-2914 (`fish_config` configuration service without access restriction, remote code execution through vectors such as `set_prompt`), and CVE-2014-3856 (`funced` predictable temporary file) `(NVD records)`.
  Current `psub` uses `mktemp` and `mkfifo` helpers and cleans up with an `--on-job-exit` handler (`functions psub` on 4.9.3), and today's universal variables live in a file under the user's config directory, not in a `/tmp` socket (fish 4.9.3 `src/env_universal_common.rs`).
- The two limits in the Numbers table (524288 results, 1 GiB) exist as denial-of-service guards, and `fish_read_limit` can only lower or raise them per process.
- `ssh host command` runs the command through the account's login shell with `-c` `(sshd(8), "Runs user's shell or command")`, so a fish login shell receives whatever syntax the caller wrote; tools that build POSIX command lines (`rsync`, `scp` remote globs, `git` over ssh with quoting) then break or, worse, change meaning; keep a POSIX login shell for service and automation accounts.
- Keep the quoting rules in mind when generating fish from other tools: inside fish single quotes `\\` and `\'` are escapes, so POSIX `'a\\b'` changes bytes (see [[Quote-Removal]] and [[eval-and-sh-c]]).

## The principal's view

The decision is where fish may appear and where it must not.
fish is a strong interactive shell, because of syntax highlighting, autosuggestions and a sane default completion setup, all designed to do disk I/O asynchronously `(fish design page, "The law of responsiveness")`, and it is a reasonable language for personal tools that nobody else runs.
It is the wrong choice for anything that crosses a machine or an organization boundary: install scripts, CI steps, Dockerfile `RUN` lines, cron jobs, `ssh` command strings, `Makefile` recipes, and anything run under `/bin/sh`.
Those consumers speak POSIX `sh` (or bash with a stated minimum version), and the vault's other notes give the rules for that world: [[Dash-and-Bashisms]] for what Debian's `/bin/sh` accepts, [[BusyBox-ash]] for Alpine, [[Zsh-versus-POSIX]] for macOS.

The trade-off is a second language to maintain.
A team that standardizes on fish scripts gets lists, real scoping, `string`, `math` and `argparse`, which remove whole classes of word-splitting and `IFS` bugs.
It pays with no portability, a shell that is rarely preinstalled on servers, no subshells and no errexit, serialized internal pipelines, and startup cost that depends on whatever packages drop files into `vendor_conf.d`.
The usual compromise is to keep the login shell POSIX (`/bin/bash` or `/bin/zsh`), start fish from the terminal emulator or with a guarded `exec fish` in an interactive-only startup file, and keep every shared script `#!/bin/sh` or `#!/usr/bin/env bash`.
If an `sh` script and a fish script must share logic, a small tool with a real argument parser, written in one language and called from both, beats maintaining two dialects.

Switch to a different tool when the task outgrows a shell: use Python or a compiled language for data transformation and anything that needs concurrency, and compare [[PowerShell-Pipelines]] and [[Nushell]] if structured data in pipelines is the reason for reaching for fish.
[[Choosing-a-Shell]] gives the full decision table, [[Oils-and-YSH]] and [[Elvish]] cover other non-POSIX designs, and [[Shell-Landscape-What-Runs-Where]] shows which shell each platform runs by default.

## Interview questions

> [!question] L5: In fish, `set x "a b"` then `printf '<%s>' $x`. How many arguments does printf get, and why is that different from bash?
>
> > [!success]- Answer
> > One argument, so the output is `<a b>`.
> > Every fish variable is a list, `set x "a b"` stores a list with one element, and an unquoted expansion yields one argument per element.
> > fish performs no word splitting after expansion, while bash splits an unquoted `$x` on `IFS` into two words (POSIX.1-2024 XCU 2.6.5).
> >
> > Follow-up: what does `set x a b` change about the same printf call?

> [!question] L5: A teammate's script starts `#!/usr/bin/env fish` and uses `set -e` at the top to stop on errors. What happens?
>
> > [!success]- Answer
> > `set -e` is "erase" in fish and needs a variable name, so it prints an error and returns status 2.
> > The script continues, because fish has no errexit.
> > Each critical command needs an explicit `; or exit 1` or `; or return`.
> >
> > Follow-up: what does `set -e FOO` do?

> [!question] L5: `echo $((1 + 2))` works in dash and fails in fish. What status does fish give, and does anything before the error line run?
>
> > [!success]- Answer
> > fish exits 127 with a parse error.
> > It parses the whole input before executing, so no earlier command runs either.
> > fish has no arithmetic expansion; `math 1 + 2` is the replacement.
> >
> > Follow-up: how would you check a fish file's syntax without running it?

> [!question] L6: Predict the output of `set x "a b"; set y a b; printf '<%s>' $x $y "$y"`.
>
> > [!success]- Answer
> > `<a b><a><b><a b>`.
> > `$x` is one element, `$y` is two elements and becomes two arguments, and `"$y"` joins the list with a space into one argument.
> > The lab's `split.sh` shows the same one-versus-two contrast against the shell under test.
> >
> > Follow-up: what does `echo prefix$empty` print when `$empty` is an empty list, and when it is `""`?

> [!question] L6: Why does `while true; echo x; end | head -1` hang in fish but finish in bash?
>
> > [!success]- Answer
> > fish ignores `SIGPIPE` in its own process, so after `head` exits the loop's `echo` only gets `EPIPE` and the loop keeps running.
> > bash's builtin `echo` is killed by `SIGPIPE`, which ends the pipeline stage.
> > External children get `SIGPIPE` back at its default action, so `yes | head -1` terminates and shows 141 in `$pipestatus`.
> >
> > Follow-up: how would you make a fish generator stop when its reader goes away?

> [!question] L6: A script has no `#!` line, is executable, and uses `$(( ))`. You run it from fish. Does it work, and what decides it?
>
> > [!success]- Answer
> > It runs, under `/bin/sh`.
> > `execve` fails with `ENOEXEC`, fish checks the first 256 bytes for text, and re-runs the file with `/bin/sh` (POSIX.1-2024 XCU 2.9.1.4, fish 3.3.0 and later).
> > A file named `*.fish`, or one whose first 256 bytes hold a NUL and no lowercase letter, `$` or backtick followed by a newline, is refused by fish itself with status 126.
> >
> > Follow-up: how does the answer change if the file is `run.fish`?

> [!question] L6: Debug this script. It is meant to clean `build/` but deleted files elsewhere.
> ```fish
> #!/usr/bin/env fish
> set -e
> cd $argv[1]/build
> rm -rf ./*
> ```
>
> > [!success]- Answer
> > `set -e` does not stop on failure, so a failing `cd` (wrong or missing argument) leaves the script in the original directory and `rm -rf ./*` runs there.
> > A second hole sits in the same line: with no argument, `$argv[1]` is an out-of-range index, so the word `$argv[1]/build` expands to nothing, `cd` runs with no operand, and it succeeds by going to `$HOME`; `rm -rf ./*` then wipes the home directory.
> > Fix: `test (count $argv) -eq 1; or exit 2`, then `cd -- $argv[1]/build; or exit 1`, and prefer `rm -rf -- $argv[1]/build/*` without any `cd`.
> > The lab's `set -e` test and its index-past-the-end test show the two mechanisms.
> >
> > Follow-up: what does `"$argv[1]/build"` (quoted) expand to when no argument was given?

> [!question] L7+: Explain why `echo x | read v` leaves `v` set in fish but not in bash, and what that implies for process-model assumptions in scripts.
>
> > [!success]- Answer
> > In fish a builtin in a pipeline runs inside the main process, so `read` sets the real variable.
> > POSIX permits either: "each command of a multi-command pipeline is in a subshell environment; as an extension, however, any or all commands in a pipeline may be executed in the current environment" (XCU 2.13); bash and dash use a subshell, so the assignment is lost, while native zsh and ksh93 keep it.
> > The same model means `exit`, `cd` and `set -g` inside a stage affect the shell, and that internal-to-internal stages are serialized, not concurrent (`exec_process_in_job`).
> >
> > Follow-up: what breaks if a script relies on a producer and consumer both being fish functions and expects streaming?

> [!question] L7+: Where would you forbid fish in an engineering organization, and what do you do for developers who want it?
>
> > [!success]- Answer
> > Forbid it as `/bin/sh`, as the login shell of any account reached by `ssh host cmd` or other `-c` callers, in CI and container images, and in any shared script.
> > Let developers run fish interactively from the terminal emulator or a guarded `exec fish`, and ship shared tooling as POSIX `sh` or a real program.
> > Evidence for the policy: `sshd` runs commands through the login shell with `-c`, and fish rejects POSIX syntax at parse time with 127.
> >
> > Follow-up: what start-up cost does fish add to a tool that spawns it once per file, and how do you remove it?

> [!question] L7+: A security review flags `eval` in a fish deployment script. Argue for or against, and name the specific mitigation fish gives you.
>
> > [!success]- Answer
> > `eval` re-parses its arguments, so any interpolated user data can inject commands: `eval "echo $f"` runs `echo INJECTED` when `f` contains `; echo INJECTED`.
> > The mitigation is to avoid `eval`, or to pass each value through `string escape`, which turns the value into one safely quoted word.
> > fish itself had a related parsing weakness (CVE-2023-49284), where private marker characters in command substitution output were treated as expansions; it was fixed in 3.6.2 and the lab confirms literal bytes on 4.9.3.
> >
> > Follow-up: what does `string escape` do to a value containing a newline, and does `eval` then see one word?

## Related

Prerequisites: [[BusyBox-ash]]

Next: [[PowerShell-Pipelines]]

See also: [[Shell-Landscape-What-Runs-Where]], [[Choosing-a-Shell]], [[Zsh-versus-POSIX]], [[Zsh-Emulation-Modes]], [[Dash-and-Bashisms]], [[Strict-POSIX-Shells-posh-and-yash]], [[Nushell]], [[Oils-and-YSH]], [[Elvish]], [[Windows-Shells-WSL-MSYS2-and-Cygwin]], [[Field-Splitting-and-IFS]], [[Command-Substitution]], [[Subshells-and-the-Execution-Environment]], [[Pipelines-and-And-Or-Lists]], [[pipefail-and-PIPESTATUS]], [[SIGPIPE-and-EPIPE]], [[Exit-Status-and-Wait-Status]], [[Command-Search-and-PATH]], [[eval-and-sh-c]], [[Command-Injection]], [[Process-Substitution]], [[Here-Documents]], [[Arithmetic-Expansion]], [[Quote-Removal]], [[Shell-Feature-Portability-Map]], [[Startup-File-Decision-Table]]

## Further reading

- [fish language reference](https://fishshell.com/docs/current/language.html): the authoritative description of expansion, scopes, status codes, command lookup, configuration order and feature flags.
- [fish for bash users](https://fishshell.com/docs/current/fish_for_bash_users.html): the maintainers' own mapping from bash idioms, including the "no subshells" explanation.
- [fish design page](https://fishshell.com/docs/current/design.html): the stated laws (orthogonality, responsiveness, configurability, user focus, discoverability) behind every omission.
- [fish release notes](https://fishshell.com/docs/current/relnotes.html): version of each syntax change, from `&&` in 3.0 to `{ }` groups in 4.1.0 and the Rust port in 4.0.0.
- [fish `src/exec.rs` at 4.9.3](https://github.com/fish-shell/fish-shell/blob/4.9.3/src/exec.rs): the process model, buffering, deferred stages, the `ENOEXEC` fallback, and command-substitution limits in one file.
- [fish `src/expand.rs` at 4.9.3](https://github.com/fish-shell/fish-shell/blob/4.9.3/src/expand.rs): the five expansion stages and the wildcard failure rule.
- [POSIX.1-2024 XCU chapter 2](https://pubs.opengroup.org/onlinepubs/9799919799/utilities/V3_chap02.html): sections 2.9.1.4 (`ENOEXEC` and exit 126), 2.9.2 (pipelines), 2.13 (execution environments) are the specification fish departs from.
- [POSIX.1-2024 `write`](https://pubs.opengroup.org/onlinepubs/9799919799/functions/write.html): the `EPIPE` and `SIGPIPE` rule that fish chooses to ignore in its own process.
- [NVD CVE-2023-49284](https://nvd.nist.gov/vuln/detail/CVE-2023-49284): the non-character marker flaw and its fix in 3.6.2.
- [sshd(8)](https://man.openbsd.org/sshd.8): the statement that commands run under the user's login shell, which is why a fish login shell is risky.
