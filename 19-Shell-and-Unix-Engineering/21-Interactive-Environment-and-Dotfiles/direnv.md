---
type: concept
track: [sde, distinguished]
level:
status: solid
last_reviewed:
sources:
  - "https://raw.githubusercontent.com/direnv/direnv/v2.37.1/internal/cmd/rc.go"
  - "https://raw.githubusercontent.com/direnv/direnv/v2.37.1/internal/cmd/cmd_export.go"
  - "https://raw.githubusercontent.com/direnv/direnv/v2.37.1/internal/cmd/env_diff.go"
  - "https://raw.githubusercontent.com/direnv/direnv/v2.37.1/internal/cmd/file_times.go"
  - "https://raw.githubusercontent.com/direnv/direnv/v2.37.1/internal/cmd/config.go"
  - "https://raw.githubusercontent.com/direnv/direnv/v2.37.1/internal/cmd/shell_bash.go"
  - "https://raw.githubusercontent.com/direnv/direnv/v2.37.1/internal/cmd/shell_zsh.go"
  - "https://raw.githubusercontent.com/direnv/direnv/v2.37.1/internal/cmd/shell.go"
  - "https://raw.githubusercontent.com/direnv/direnv/v2.37.1/internal/cmd/cmd_exec.go"
  - "https://raw.githubusercontent.com/direnv/direnv/v2.37.1/internal/cmd/cmd_allow.go"
  - "https://raw.githubusercontent.com/direnv/direnv/v2.37.1/internal/cmd/cmd_prune.go"
  - "https://raw.githubusercontent.com/direnv/direnv/v2.37.1/internal/cmd/cmd_edit.go"
  - "https://raw.githubusercontent.com/direnv/direnv/v2.37.1/internal/cmd/commands.go"
  - "https://raw.githubusercontent.com/direnv/direnv/v2.37.1/internal/cmd/stdlib.go"
  - "https://raw.githubusercontent.com/direnv/direnv/v2.37.1/stdlib.sh"
  - "https://raw.githubusercontent.com/direnv/direnv/v2.37.1/gzenv/gzenv.go"
  - "https://raw.githubusercontent.com/direnv/direnv/v2.37.1/man/direnv.1.md"
  - "https://raw.githubusercontent.com/direnv/direnv/v2.37.1/man/direnv.toml.1.md"
  - "https://raw.githubusercontent.com/direnv/direnv/v2.37.1/docs/hook.md"
  - "https://api.github.com/repos/direnv/direnv/releases?per_page=3"
  - "https://pubs.opengroup.org/onlinepubs/9799919799/utilities/V3_chap02.html"
  - "https://pubs.opengroup.org/onlinepubs/9799919799/basedefs/V1_chap08.html"
  - "https://tiswww.case.edu/php/chet/bash/bashref.html"
  - "https://zsh.sourceforge.io/Doc/Release/Functions.html"
  - "https://raw.githubusercontent.com/torvalds/linux/v6.12/include/uapi/linux/binfmts.h"
  - "https://services.nvd.nist.gov/rest/json/cves/2.0?keywordSearch=direnv"
  - "https://raw.githubusercontent.com/direnv/direnv/v2.37.1/internal/cmd/env.go"
  - "https://raw.githubusercontent.com/direnv/direnv/v2.37.1/internal/cmd/const.go"
  - "https://raw.githubusercontent.com/direnv/direnv/v2.37.1/internal/cmd/cmd_reload.go"
  - "https://api.github.com/repos/direnv/direnv/security-advisories"
  - "https://raw.githubusercontent.com/golang/go/go1.24.0/src/os/signal/doc.go"
  - "https://raw.githubusercontent.com/direnv/direnv/v2.37.1/internal/cmd/log.go"
---

# direnv

> [!summary] Claim
> direnv turns "which directory am I in" into an environment by running the nearest approved `.envrc` in a bash subprocess at each prompt, diffing the environment before and after, and printing that diff as `export` and `unset` statements for the host shell to `eval`, while recording the reverse diff in `DIRENV_DIFF` so leaving the tree restores the old values.

Part of [Interactive Environment and Dotfiles](README.md) in [Shell and Unix Engineering](../README.md).

## TL;DR

Mechanism: a prompt hook runs `eval "$(direnv export bash)"`; direnv finds the nearest `.envrc`, checks a per-file approval, evaluates it under bash with a stdlib, and prints the environment diff as shell text.
Rule: approval is keyed by the SHA-256 of the absolute path, a newline and the file content, so any edit needs `direnv allow` again, but everything the `.envrc` sources, calls or fetches is outside that approval.
Trap: the host shell must parse `$'...'`, because direnv quotes almost every value that way; a shell that does not (the dash on this macOS host, posh) corrupts the `DIRENV_` state, so leaving the tree unloads nothing and the next load fails in `Revert()`, and reload detection compares mtimes at one-second granularity, not content.
Portability: only bash, zsh, fish, tcsh, elvish, PowerShell and Murex have a `direnv hook` target; `eval "$(direnv export bash)"` works from any shell with `$'...'` (POSIX.1-2024 XCU 2.2.4), and `direnv exec` or `direnv export json` work from anywhere.
When not to use it: secrets that must not sit in a process environment, reproducible CI (use an explicit environment or `direnv exec` in one step), and directories whose contents you do not control and cannot review before the prompt.

## Mental model

```mermaid
flowchart TD
  H["prompt or chpwd hook<br/>eval of direnv export bash"] --> F["find .envrc or .env<br/>from cwd up to /"]
  F -->|none found and none loaded| N["print nothing"]
  F --> C{"same file and every<br/>watched mtime equals<br/>DIRENV_WATCHES?"}
  C -->|yes| N
  C -->|no| R["Revert: apply the reverse of<br/>DIRENV_DIFF to the current env"]
  R --> A{"allow file for sha256 of<br/>path, newline, content?"}
  A -->|no| B["record DIRENV_ state only<br/>stderr: is blocked, exit 1"]
  A -->|yes| X["bash -c: eval direnv stdlib<br/>then source_env .envrc<br/>stdout of .envrc goes to stderr"]
  X --> D["EXIT trap: direnv dump json<br/>on fd 3, whole environment"]
  D --> G["diff old and new env<br/>drop PWD, SHLVL, BASH_FUNC_ and others"]
  G --> O["stdout: export and unset statements<br/>values quoted as dollar-single-quotes"]
  B --> O
  O --> E["host shell evals the text<br/>shell state changes in place"]
```

The hook is the only trigger: nothing in the kernel or the shell watches the directory, so direnv runs, finds a file, compares timestamps, and exits within milliseconds when nothing changed (top arrows into "print nothing").
When something changed, direnv first rolls the current environment back to the pre-load state using the diff it stored in the environment itself, then decides whether the file may run, and runs it in a bash child whose only channel back is a JSON dump of its final environment on fd 3.
The diff against what the shell has now is rendered as shell text on stdout, and the final `eval` inside the host shell is the only step that mutates anything that outlives the command, because a child process cannot change its parent's environment (POSIX.1-2024 XBD 8.1 describes the environment as an array handed to a new process at `exec`).
A blocked or failing `.envrc` still emits the `DIRENV_` bookkeeping, so the next prompt sees "nothing changed" and does not retry.

## How it works

### 1. The hook: one command at each prompt

POSIX defines no per-prompt hook.
`PS1` is expanded each time an interactive shell is ready to read a command, but its command-substitution behavior is unspecified, and `ENV` is read once at interactive startup (POSIX.1-2024 XCU 2.5.3, `PS1` and `ENV`).
Neither `PROMPT_COMMAND` nor `precmd` appears anywhere in XCU chapter 2 (a search of the fetched page finds no match), so every hook is a shell extension.

The bash hook (direnv-2.37.1 internal/cmd/shell_bash.go, `bashHook`) defines `_direnv_hook`, which saves `$?`, runs `trap -- '' SIGINT`, evals `"<absolute path to direnv>" export bash`, restores the trap, and returns the saved status.
It then registers itself in `PROMPT_COMMAND`: as the first element when `PROMPT_COMMAND` is already an array, and as a `;`-joined prefix when it is a scalar.
The Bash Reference Manual 5.3 (Bash Variables, `PROMPT_COMMAND`) says that if the variable is an array each set element is executed before the primary prompt, and otherwise its value is the command.
Bash has no directory-change hook, so after `cd proj && make` on one line, `make` runs before the hook and sees the old environment.

The zsh hook (`zshHook` in shell_zsh.go) prepends `_direnv_hook` to both `precmd_functions` and `chpwd_functions`, guarded by `(I)` subscript tests so it is added once.
The zsh manual (Functions, Hook Functions) defines `precmd` as "Executed before each prompt" and `chpwd` as "Executed whenever the current working directory is changed", so zsh runs the hook on `cd` and again at the next prompt.
The bash guard is weaker than the zsh guard: it tests `";${PROMPT_COMMAND[*]:-};" != *";_direnv_hook;"*`, and `[*]` joins array elements with a space, so for an array of two or more elements the pattern never matches and each re-source of the hook prepends another copy; the lab shows 3 elements after the first eval and 4 after the second.

The install line goes at the end of `~/.bashrc` or `~/.zshrc` (direnv-2.37.1 docs/hook.md: "Make sure it appears even after rvm, git-prompt and other shell extensions that manipulate the prompt"), because anything later that overwrites `PROMPT_COMMAND` silently removes the hook; see [[Startup-File-Decision-Table]] for which file an interactive shell reads and [[Prompt-Design-and-Performance]] for what else runs at the prompt.

### 2. Finding the file

`FindRC` calls `findEnvUp`, which calls `findUp(wd, ".envrc")` or, with `load_dotenv = true`, `findUp(wd, ".envrc", ".env")` (internal/cmd/rc.go).
`eachDir` yields the working directory and then each parent up to `/`, and the first directory containing a candidate wins; `.envrc` beats `.env` in the same directory.
There is no merging of levels: the nearest file is the only file, and a child inherits a parent's settings only if its `.envrc` says `source_up`.
`fileExists` opens the file rather than trusting `stat`, with the source comment "Some broken filesystems like SSHFS return file information on stat() but then cannot open the file", and requires a regular file.

### 3. Change detection: watches are mtimes in whole seconds

`DIRENV_WATCHES` is a list of `{path, modtime, exists}` records (internal/cmd/file_times.go).
`RCFromPath` records the `.envrc`, the allow-file path and the deny-file path, and `watch_file` adds more.
`FileTime.Check` fails when a path that existed is gone, when a path that did not exist now does, or when `stat.ModTime().Unix()` differs from the recorded value.
`Unix()` is whole seconds, and there is no content hash anywhere in change detection, so an edit that restores the previous second is invisible (lab test "reload detection compares whole-second mtimes").
`getLatestStat` takes the newer of `Lstat` and `Stat`, so touching a symlink or its target both count.
Because the allow-file path is a watch, `direnv allow` and `direnv deny` change the file's existence or mtime and so trigger a reload on the next prompt without touching the `.envrc`.
`direnv reload` is just `touch` on the found file (`rc.Touch()`), so it does nothing when the touch lands in the same second as the recorded mtime.

`cmdWithWarnTimeout` wraps `export`: after `warn_timeout` (5 s by default) it logs a "taking a while to execute" warning that tells you to use CTRL-C to give up (internal/cmd/commands.go, config.go).

### 4. Approval: a file named by a hash

`RCFromPath` computes `allowPath = $XDG_DATA_HOME/direnv/allow/<sha256 of absolute-path + "\n" + file bytes>` and `denyPath = .../deny/<sha256 of absolute-path + "\n">` (`fileHash` and `pathHash`).
`direnv allow` writes the path into the allow file and removes any deny file; `direnv deny` writes a deny file and removes only the allow file for the current content.
`Allowed()` checks, in order: the deny file (denied), the allow file (allowed), `whitelist.exact`, then `whitelist.prefix` with `strings.HasPrefix(path, prefix)`.
The lab confirms the naming, that editing the file makes `export` print "is blocked" and exit 1, that a second `allow` leaves the old hash file in place (two entries, then one after `deny`), and that a denied file is silent with exit status 0.

What approval does not cover is the important part.
`source_env`, `source_up` and `source_env_if_exists` load other files with no check; the stdlib comment says so: `NOTE: the other ".envrc" is not checked by the security framework.` (stdlib.sh, above `source_env`, `source_up` and `source_up_if_exists`).
`$XDG_CONFIG_HOME/direnv/direnvrc`, `~/.direnvrc` and `lib/*.sh` are sourced before every `.envrc` without any approval (`__main__`), and anything the `.envrc` runs (`use flake`, `layout python`, a `./script`) runs with your privileges.

`direnv prune` deletes allow files whose recorded path no longer exists (cmd_prune.go); `direnv edit` opens `$EDITOR` through `bash -c` and allows the file again only if the watch times show it changed (cmd_edit.go).

### 5. Evaluation: a bash child and a stdlib

`RC.Load` builds one command (rc.go):

```text
bash -c 'eval "$("<direnv>" stdlib)" && __main__ source_env <escaped-path>'
```

with `set -euo pipefail && ` prepended when `strict_env` is true, `source_env` replaced by `dotenv` for a file named `.env`, the working directory set to the current directory, and the environment set to the pre-load environment.
The bash binary comes from `bash_path` in `direnv.toml`, else `DIRENV_BASH`, else a compile-time default, else `exec.LookPath("bash")` (config.go).
stdin is the terminal unless `disable_stdin` is set, in which case it is `/dev/null`.
`getStdlib` embeds `stdlib.sh` and replaces the first `$(command -v direnv)` with the real executable path (internal/cmd/stdlib.go); that text sits in the line `direnv="$(command -v direnv)"`, so in 2.37.1 the path lands inside double quotes without escaping, which survives a space (measured: a copy of 2.37.1 in a directory named `sp ace` loaded an `.envrc`) but not a `"`, `$`, backtick or `\` in the path; the 2.38.1 release notes list "escape the direnv path in bash code (#1626)".

`__main__` (stdlib.sh) does five things in order: `exec 3>&1; exec 1>&2`, so the `.envrc`'s stdout becomes stderr and fd 3 is the private channel to direnv; installs an EXIT trap that runs `direnv dump json "" >&3`; sources `$config/lib/*.sh`; sources `$config/direnvrc` or `~/.direnvrc`; and finally runs `source_env`, which `pushd`s to the file's directory and `.`-sources it.
The trap also fires on `exit 3` and `set -e` failures, but Go reads the child's stdout with `cmd.Output()` and keeps the result only when the exit status is zero (`if out, err = cmd.Output(); err == nil && len(out) > 0`), so a failing `.envrc` contributes nothing; the lab shows `FOO` unset after `export FOO=partial; exit 3`.
SIGINT during a load cancels the context and kills the child.

Because the dump is the whole final environment, the `.envrc` can change the environment in any way bash can: `export`, `unset`, `PATH_add`, `eval "$(some-tool env)"`, `source`.
Exported functions do not survive (`BASH_FUNC_` is ignored), arrays and unexported variables never leave the child, and neither do aliases, `cd`, or shell options, because only `environ` is dumped.

### 6. The diff and its reverse

`Load` computes `previousEnv.Diff(newEnv)` into `DIRENV_DIFF` (gzenv of `{"p": old values, "n": new values}`) in a deferred function, after setting `DIRENV_DIR` to `"-"` followed by the directory, `DIRENV_FILE` and `DIRENV_WATCHES` (rc.go, env_diff.go).
`BuildEnvDiff` skips `IgnoredEnv` keys: `DIRENV_CONFIG`, `DIRENV_BASH`, `DIRENV_IN_ENVRC`, `COMP_WORDBREAKS`, `PS1`, `OLDPWD`, `PWD`, `SHELL`, `SHELLOPTS`, `SHLVL`, `_`, and the prefixes `__fish` and `BASH_FUNC_`.
The `BASH_FUNC_` rule means direnv never carries Shellshock-style exported functions into your shell; see [[Variable-Contexts-and-Exported-Functions]].
`gzenv` is JSON, zlib, then base64url with padding (gzenv/gzenv.go), so `DIRENV_DIFF` and `DIRENV_WATCHES` start with `eJ` (zlib header `78 9c` in base64) and use only `A-Za-z0-9_-=`.

On the next prompt `config.Revert` applies `diff.Reverse().Patch(env)` to the live environment: keys that the load added are deleted, keys it changed or removed get their old values.
The patch is by key, not by delta, so a variable the `.envrc` touched is reset to its pre-load value even if something else changed it afterwards (lab test "unloading replays the recorded reverse diff").
`export` then loads the new `.envrc` on top of that reverted environment, or, when none is found, prints the reverse as an unload.
The statements printed are `currentEnv.Diff(newEnv)`, the difference from what the shell really has now, so a hook that finds nothing to do prints nothing.

### 7. The output format

`bash.Export` (shell_bash.go) iterates a Go map, so statement order is unspecified (it varied between runs here), and writes `export KEY=VALUE;` or `unset KEY;` with no newline.
Both keys and values go through `BashEscape`, which wraps the string in `$'...'` when any byte needs it.
Reading its character classes: digits, `A-Z`, `_`, `,`, `-`, `.`, `/` and `@` stay bare; every lowercase letter, space, `:`, `=`, `;`, `(`, `)`, `{`, `}`, `~` and the like force the wrapper, so almost every real value (any path with a lowercase letter) arrives as `$'...'`; tab, newline and carriage return become `\t`, `\n`, `\r`, other control and high bytes become `\xNN`, and `'` and `\` get a backslash; the empty string is `''`.
The lab asserts each class, including that `UP=ABC123.-,/` is bare and `LOW=abc` is `$'abc'`.
zsh uses the same escaper, which is correct because zsh parses `$'...'`.

`$'...'` is specified by POSIX.1-2024 (XCU 2.2.4 Dollar-Single-Quotes lists `\"`, `\'`, `\\`, `\a`, `\b`, `\e`, `\f`, `\n`, `\r`, `\t` and more); see [[Dollar-Single-Quotes]] for per-shell support.
direnv's choice makes the bash target a de facto "bash, zsh, ksh93, mksh, yash and recent POSIX shells" target; any other consumer needs `export json`, `export gzenv`, or `exec`.

### 8. Failure handling

If the load returns an error, `exportCommand` still prints the diff, and the source comment says the point is to deliver a diff anyway while still exiting with an error, so that direnv does not retry on every prompt.
A blocked file and a nonzero exit both exit with status 1 and a message on stderr (lab), and both print `DIRENV_*` state so the next prompt goes quiet (lab: the second export has empty stdout and stderr); a failed `Revert()` returns before anything is printed, so it reports again at every prompt.
A denied file is not an error at all: `Load` returns early with a nil error, so `deny` is silent.

### 9. The stdlib in one page

`direnv stdlib` prints `stdlib.sh` (1526 lines in v2.37.1).
`PATH_add dir...` prepends absolute paths (an `.envrc` that sets `PATH=bin:$PATH` would make the result relative to wherever the shell later is); `path_add VAR dir`, `PATH_rm`, `MANPATH_add`, `load_prefix` are the siblings; see [[PATH-Management-and-path_helper]] for how `PATH` is built before direnv touches it.
`watch_file`, `watch_dir`, `dotenv`, `dotenv_if_exists`, `source_env`, `source_up`, `env_vars_required`, `on_git_branch`, `strict_env`, `unstrict_env`, `has`, `expand_path`, `find_up`, `log_status`, `log_error`.
`layout python|python2|python3|node|go|ruby|perl|php|julia|opam|pipenv|pyenv|anaconda` create per-project state under `direnv_layout_dir`, default `$PWD/.direnv`, and drop a `CACHEDIR.TAG` there.
`use nix|flake|guix|node|nodenv|rbenv|julia|vim` import another tool's environment; `use_nix` runs `nix-shell --run "direnv dump"` through `direnv_load`, which makes a `mktemp -dt direnv.XXXXXX` directory, points `DIRENV_DUMP_FILE_PATH` at a file in it, and applies the dump with `direnv apply_dump`; see [[Nix-home-manager]] for the declarative side.
`fetchurl` and `source_url` download into a content-addressed store and require an integrity hash for `source_url`.
`use_nix` declares `local -A`, which the macOS `/bin/bash` 3.2.57 rejects ("local: -A: invalid option", observed), so `bash_path` should point at a bash 4 or newer on macOS.

### 10. Other entry points

`direnv exec DIR CMD ARGS...` reverts any loaded state, loads the first `.envrc` found from `DIR`, and `syscall.Exec`s the command, so direnv is replaced by the command and its exit status is the caller's (lab: status 7 passes through; a blocked file gives status 1 and the command does not run).
`direnv export json|gzenv|gha|systemd|vim|fish|tcsh|elvish|pwsh|murex` render the same diff for other consumers (`DetectShell` accepts these names and strips a leading `-` from `$0`).
`direnv status` prints the config, watches and `RC allowed` state; `DIRENV_DEBUG=1` turns on the debug log.

### 11. Versions

This note was written against v2.37.1 (published 2025-07-20, installed here); the latest release as of 2026-11 is v2.38.2 (published 2026-10-10).
The 2.38.1 release notes list changes that touch this mechanism: unloading when the `.envrc` is deleted (#1562), not blocking SIGINT while evaluating (#1479) and preserving existing SIGINT traps (#1621), running the zsh hook only from the top level (#1583), multi-line environment variable values (#1442), `DIRENV_DISABLE` (#1048), `require_allowed` (#1530), and `prune` removing outdated hashes (#1451).
The 2.38.2 release notes restore loading the `.envrc` in a new zsh shell and on `cd` from shell functions (#1633, #1634), which the top-level-only hook change had broken.
All of this 2.38 behavior comes from the GitHub release notes (read 2026-11-29); only the #1562 unload on delete was run here, with 2.38.2 built from its tag on 2026-12-04.
Behavior asserted by the lab is for 2.37.x and earlier unless a test branches on the version.

## Numbers and limits

| Quantity | Value | Source |
| --- | --- | --- |
| Reload granularity | 1 second (`ModTime().Unix()`) | direnv-2.37.1 file_times.go, `FileTime.Check`; lab test "reload detection compares whole-second mtimes" |
| Approval key | 64 hex characters, SHA-256 of absolute path, `\n`, file bytes | rc.go `fileHash`; lab test "approval is a file named by sha256" |
| `warn_timeout` default | 5 s; disabled when 0 or less | config.go, direnv.toml(1) |
| State variables | `DIRENV_DIR`, `DIRENV_FILE`, `DIRENV_DIFF`, `DIRENV_WATCHES` (+ `DIRENV_DUMP_FILE_PATH` during `dump`) | const.go, env.go `CleanContext` |
| `DIRENV_DIFF` size, one-variable `.envrc` | about 600 bytes; `DIRENV_WATCHES` about 350 bytes | two runs on the macOS host gave 600 and 352, then 624 and 368 bytes with a longer directory path; depends on path lengths, not in the lab |
| `direnv export bash`, no `.envrc` above | 5 to 15 ms per call | three runs of 50 calls in a loop, macOS arm64, direnv 2.37.1, not in the lab; noisy, the spread is the load of the host |
| `direnv export bash`, loaded and unchanged | 6 to 7 ms per call | same runs |
| `direnv export bash`, cold load of a one-line `.envrc` | 40 to 50 ms per call | same runs; includes spawning bash and sourcing the 1526-line stdlib (the 50 ms figure includes a `touch` per iteration) |
| `bash -c :` for comparison | 6 to 7 ms per call | same runs; a hook that forks `direnv` costs about one small process start |
| Per-string environment limit, Linux | `MAX_ARG_STRLEN` = `PAGE_SIZE * 32` = 131072 bytes at 4 KiB pages | linux v6.12 include/uapi/linux/binfmts.h |
| Total environment plus arguments | `{ARG_MAX}`; `kern.argmax` and `getconf ARG_MAX` print 1048576 on the draft host | POSIX.1-2024 XBD 8.1; measured |
| stdlib | 1526 lines | v2.37.1 `stdlib.sh` |
| Newest release | v2.38.2, 2026-10-10 (as of 2026-11) | GitHub releases API |
| Known CVEs | none: NVD keyword search "direnv" returned 0 results, and the repository's security-advisories API returned an empty list (both on 2026-11-29) | NVD API, GitHub API |

The state variables ride in the environment of every process you start, so a project with a large `PATH` or many changed variables pays twice: the old and new value of each changed key are both in `DIRENV_DIFF`, compressed.
On Linux one string may not exceed 128 KiB at the usual page size, so a diff that compresses to more than that would make `execve` fail with `E2BIG` for everything started from that shell (derived from `MAX_ARG_STRLEN`; not reproduced here).

## Portability

| Shell | `eval "$(direnv export bash)"` | `direnv hook NAME` | Basis |
| --- | --- | --- | --- |
| POSIX sh (the specification) | needs `$'...'`, specified by POSIX.1-2024 XCU 2.2.4; earlier shells need not have it | none | POSIX.1-2024 XCU 2.2.4; lab test "direnv hook rejects every POSIX shell name" |
| macOS bash 3.2.57 | works (`$'...'` is supported); hook is `PROMPT_COMMAND`, array form duplicates on re-source | `bash` | lab hook test (bash arm); run ad hoc here on 3.2.57 and 5.3.20 with the same output |
| current bash (5.3) | works; array `PROMPT_COMMAND` documented in the 5.3 manual | `bash` | lab; Bash Reference Manual 5.3 |
| zsh (native) | works; hook adds `precmd` and `chpwd` | `zsh` | lab hook test (zsh arm); its assertion and the session script run ad hoc under zsh 5.9 here |
| zsh `--emulate sh` | works (`$'...'` parses); no hook target named `sh` | none | lab session test (family arm, run ad hoc here) and hook-rejection test |
| dash | depends on the release: dash 0.5.12 does not parse `$'...'` (measured in the shell matrix), the dash on this macOS host keeps a literal `$`, Homebrew dash 0.5.13.5 parses it | none | lab session test branches on a feature probe, not the version |
| ksh93 | works (`$'...'`); no hook target | none | `$'...'` measured in the shell matrix (ksh93u+m 1.0.10); lab session test (family arm); ad hoc run on ksh93u+ 2012 here |
| mksh | works; no hook target | none | `$'...'` measured in the shell matrix; lab session test (family arm) |
| yash | works; no hook target | none | `$'...'` measured in the shell matrix; lab session test (family arm) |
| posh | `$'...'` not supported (posh 0.14.1 in the shell matrix): values arrive with a leading `$`, so the corruption of the `DIRENV_` state seen under the macOS `/bin/dash` follows (not run under posh) | none | lab session test (feature probe) |
| BusyBox ash | works for the escapes direnv emits (`\n`, `\t`, `\r`, `\\`, `\'`, `\xNN`); ash lacks `\c`, `\e`, `\E`, `\u`, `\U` in `$'...'` in 1.37.0 | none | lab session test (family arm); shell matrix |
| GNU, BSD and macOS, BusyBox, uutils utilities | direnv needs only `bash` on `PATH` (or `bash_path`); the stdlib calls `mktemp` and `man -w`; the lab uses `touch -t`, `grep -F`, and `sha256sum` or `shasum -a 256` | n/a | lab `lifecycle.bash`; stdlib.sh |

The non-bash rows are one claim seen from two sides.
The "works" cells rest on the lab's family arms (`bash`, `zsh`, `zsh-sh`, `yash`, `mksh`, `ksh93`, `busybox` must parse `$'...'`; `dash` and `posh` are decided by a feature probe) and on which shells parse `$'...'`, which the shell matrix has measured.
Neither matrix image installs direnv, so there the lab's first test asserts that `direnv` is absent (status 127) and the other 15 tests skip with that reason; the full lab ran only on the macOS host, where `run-matrix.sh 21-direnv` passed all 16 tests under `/bin/sh` and `/bin/bash` (bash 3.2.57), bash 5.3.15, zsh 5.9.2 native and `--emulate sh`, ksh93u+ 2012, and Homebrew dash 0.5.13.6 with direnv 2.37.1 (2026-12-03).
The posh, yash, mksh, and BusyBox ash arms therefore have no direnv run behind them yet; earlier ad hoc runs of the session script on the host also covered Homebrew dash 0.5.13.5 and `/bin/dash`.
Where `$'...'` is missing the failure is not a syntax error: `export FOO=$'foo'` assigns the five characters `$foo`.
The corrupted `DIRENV_FILE` names no file, so `RCFromEnv` returns nil and leaving the tree prints nothing (the values stay), and the corrupted `DIRENV_DIFF` makes the next load, even of the same `.envrc`, fail in `Revert()` (rc.go, cmd_export.go; measured under the macOS `/bin/dash`).

## Worked example

[lab](../labs/21-direnv/)

The lab drives direnv with every directory it uses (`HOME`, `XDG_CONFIG_HOME`, `XDG_DATA_HOME`, `XDG_CACHE_HOME`) pointed under the test directory.
`session.sh` plays the hook in whatever shell runs it: at each "prompt" it evaluates what `direnv export bash` prints, exactly what the bash hook evaluates.
Verbatim from `labs/21-direnv/session.sh`:

```sh
#!/bin/sh
# Plays an interactive shell with the direnv hook, in whatever shell runs this script.
# At each "prompt" it evaluates the output of `direnv export bash`, which is exactly what the
# bash hook evaluates, so the shell under test must parse direnv's output the way a real session would.
# usage: session.sh ROOT
# shellcheck source=SCRIPTDIR/isolate.sh
. "${0%/*}/isolate.sh"
root=$(cd "$1" && pwd -P) || exit 2
lab_isolate "$root"
mkdir -p "$root/proj" "$root/elsewhere"
printf 'export FOO=foo\nexport COLON=a:b\n' >"$root/proj/.envrc"

# prompt: one hook run; stderr of every run accumulates in stderr.txt.
: >"$root/stderr.txt"
prompt() {
  out=$(direnv export bash 2>>"$root/stderr.txt")
  eval "$out"
}

cd "$root/proj" || exit 2
direnv allow
prompt
echo "loaded: FOO=${FOO-unset} COLON=${COLON-unset}"
prompt # the next prompt in the same directory: nothing changed, so it prints nothing
cd "$root/elsewhere" || exit 2
prompt
echo "left: FOO=${FOO-unset} COLON=${COLON-unset}"
reverts=$(grep -c 'Revert() failed' "$root/stderr.txt")
echo "revert_failed=$reverts"
```

Output asserted for a shell that parses `$'...'` (captured: all 16 lab tests passed under every host shell of the matrix on the macOS host with direnv 2.37.1, 2026-12-03; the same three lines came out of ad hoc runs under bash 3.2.57, zsh, ksh93u+ 2012 and Homebrew dash 0.5.13.5):

```text
loaded: FOO=foo COLON=a:b
left: FOO=unset COLON=unset
revert_failed=0
```

Output asserted for a shell that does not (the lab selects the branch with a probe, `printf '%s' $'x'`, which prints `x` or `$x`; also seen ad hoc under the macOS `/bin/dash`, where the one `Revert()` failure comes from the second prompt in `proj` and the prompt in `elsewhere` prints nothing).
That count is 1 through 2.37; with 2.38.2 the prompt in `elsewhere` fails the same way, so the lab expects `revert_failed=2` there (measured under Debian trixie's dash 0.5.12 and posh):

```text
loaded: FOO=$foo COLON=$a:b
left: FOO=$foo COLON=$a:b
revert_failed=1
```

`lifecycle.bash` runs the direnv-only probes under bash.
Simplified excerpt of its `samesecond` mode, which shows the one-second blind spot:

```bash
printf 'export FOO=one\n' >.envrc
touch -t 202601010000.00 .envrc      # fix the mtime to a known second
direnv allow
apply                                 # eval "$(direnv export bash)"
printf 'export FOO=two\n' >.envrc     # different content ...
touch -t 202601010000.00 .envrc       # ... same second
run_export                            # no output at all, exit 0
touch -t 202601010000.01 .envrc       # one second later
run_export                            # stderr now says "is blocked"
```

Asserted output of that mode:

```text
loaded_FOO=one
same_mtime_export_status=0
same_mtime_stdout_empty=yes
same_mtime_stderr_empty=yes
mtime_plus_one_second_is_noticed=yes
```

The other modes assert, with exact output in `direnv.bats`: the allow-file naming and deny keying, the unload that discards a later `PATH` edit, the failing `.envrc`, an unapproved file loaded through `source_env`, the whitelist prefix match, the ignored keys and stdout redirection, the gzenv alphabet, and deletion of the `.envrc`.

## Pitfalls

> [!warning] The host shell does not parse `$'...'`
> Trigger: `eval "$(direnv export bash)"` in a `#!/bin/sh` CI script or in a login shell that is dash 0.5.12 or posh.
> Symptom: `FOO` becomes the string `$foo`, `PATH` becomes `$/work/bin:...` so commands vanish, the next hook run that finds an `.envrc` (even the same one) prints `direnv: error Revert() failed: unmarshal() base64 decoding: illegal base64 data at input byte 0` and exits 1, and leaving the tree prints nothing, so the corrupted values stay (seen here under the macOS `/bin/dash`).
> Fix: run the consumer under bash or zsh, or use `direnv exec DIR cmd`, or `direnv export json` and parse it; unset the `DIRENV_*` variables to recover.

> [!warning] An edit within the same second is not noticed
> Trigger: a script or an editor writes the `.envrc` twice in one second, or `direnv reload` runs in the same second as the last load.
> Symptom: the prompt keeps the old environment, even though the file on disk is different and is no longer approved (lab: no output at all until the mtime moves).
> Fix: change the mtime to a later second (`touch`), wait a second before `direnv reload`, or add a `watch_file` on a file whose mtime does move; 2.37.1 compares `Unix()` seconds only (file_times.go).

> [!warning] Leaving the directory discards later changes to the same variables
> Trigger: an `.envrc` that does `PATH_add bin`, then `nvm use`, `pyenv shell`, or a manual `export PATH=...:/more` in the same shell, then `cd ..`.
> Symptom: `PATH` returns to its exact pre-load value and the later addition is gone (lab: `later_path_edit_survives_unload=no`, `path_restored_to_value_before_load=yes`).
> Fix: do such edits inside the `.envrc` (it is the owner of that variable while loaded), or edit the variable only outside project trees; direnv records old and new values per key, not a delta.

> [!warning] Deleting the `.envrc` does not unload it from 2.33 through 2.37
> Trigger: `rm .envrc` or `git checkout` of a branch without the file, in a shell where it was loaded.
> Symptom: the variables stay set for the life of the shell, including after `cd ..`, because `RCFromEnv` hashes the file that no longer exists and returns nil, so `export` sees "nothing loaded and nothing to load" and returns (lab test "deleting the .envrc").
> Measured with each release built from its tag: 2.32.1 and 2.32.3 unload, 2.33.0, 2.34.0, 2.35.0, 2.36.0 and 2.37.1 keep the variables, and 2.38.2 unloads again (the 2.38.1 notes list #1562); Debian trixie packages 2.32.1, Alpine 3.22 packages 2.36.0.
> Fix: upgrade, or `cd` to a directory that has an approved file with the opposite settings, or start a new shell.

> [!warning] Whitelist prefix is a string prefix
> Trigger: `prefix = ["/home/me/code/proj"]` in `direnv.toml`.
> Symptom: `/home/me/code/proj-evil/.envrc` also runs with no approval, because the check is `strings.HasPrefix(path, prefix)` (rc.go, `Allowed`); lab: `sibling_with_same_text_prefix_loads=yes`, while an unrelated directory stays blocked.
> Fix: end every prefix with a slash (`"/home/me/code/proj/"`), or use `exact`; the man page itself warns the feature "should be used with great care".

> [!warning] `source_env` and `direnvrc` run without approval
> Trigger: a project `.envrc` approved once that says `source_env ../shared` or `source_up`, or a repository that ships `.envrc.private`.
> Symptom: editing the sourced file changes what runs at the next prompt with no `direnv allow` (lab: `FROM_OTHER_after_edit_of_sourced_file=changed` with one allow entry); `$config/direnvrc` and `lib/*.sh` are sourced before every file.
> Fix: treat the sourced files as part of the trust boundary, review them with the `.envrc`, and keep `direnvrc` under your own version control (see [[Dotfiles-Managers]]).

> [!warning] A hook that is overwritten or duplicated
> Trigger: `eval "$(direnv hook bash)"` before a framework that assigns `PROMPT_COMMAND`, or sourcing `~/.bashrc` twice when `PROMPT_COMMAND` is an array.
> Symptom: no reloads at all, or `_direnv_hook` listed twice so each prompt forks direnv twice (lab: array of 3 becomes 4 on the second source).
> Fix: put the hook last in the file and source rc files once; in bash prefer a scalar `PROMPT_COMMAND` unless a tool needs the array.

> [!warning] `direnv` on a path with shell metacharacters in 2.37.x
> Trigger: the binary lives in a directory whose name contains `"`, `$`, a backtick or `\`.
> Symptom: the stdlib (`direnv="..."`), the hook (`eval "$("..." export bash)"`) and `RC.Load` embed the path inside double quotes without escaping, so such a character ends the quote or expands; a plain space is fine (measured: 2.37.1 copied into a directory named `sp ace` loads an `.envrc` and its hook quotes the path); the 2.38.1 release notes list "escape the direnv path in bash code (#1626)" (reproduced: a copy of 2.37.1 in a directory named `dq$(echo INJECT>&2)x` ran the command substitution when the `.envrc` loaded, printed `INJECT`, then failed with `__main__: command not found` and `direnv: error exit status 127`).
> Fix: install under a path without those characters or upgrade.

## Security and robustness

The threat model is the one the man page states: "any git repo that you pull, or tar archive that you unpack, would be able to wipe your hard drive once you `cd` into it" without the approval step (direnv.1).
The approval hash binds path and content, which stops a changed file from running silently, but it does not stop an approved file from doing something unwise, and it says nothing about files the `.envrc` reads.

What to harden:
- Never `direnv allow` a file you have not read in full, and never in a loop; `direnv edit` approves exactly what you saved.
- Review `.envrc` changes in pull requests like any script: a `curl | sh`, a `source_url` without a pinned hash (`source_url` requires one and prints the command to find it), or a `use flake` of a floating input all run at the next prompt.
- Keep `whitelist.prefix` empty, or point it at directories only you can write, with a trailing slash.
- Do not put long-lived secrets in the `.envrc` or in the environment it exports: every child process inherits them and `/proc/PID/environ` exposes them (see [[Environment-Variables-and-Inheritance]]); read them through a command the `.envrc` calls only when needed, or keep them out of band.
- `disable_stdin = true` stops an `.envrc` from reading the terminal during a load; `strict_env = true` (it will be the default in future, per direnv.toml(1)) stops it from continuing after a failed command.
- Use `DIRENV_LOG_FORMAT` or `log_filter` (the man page marks `log_format` and `log_filter` as 2.36.0 and later) to shape status lines, and note that 2.38.1 lists `log_format = "-"` to disable status logging (#1476), although the 2.37.1 direnv.toml(1) already documents `"-"` while the 2.37.1 log.go has no case for it; do not use any of them to hide a `blocked` message.

Robustness: every prompt forks and execs direnv once, so a broken binary path or a slow filesystem shows up as a slow prompt; `warn_timeout` tells you when a load takes more than 5 s.
Status messages and errors go to stderr, and the statements for the shell go to stdout, so redirecting stderr in the hook is safe but hides the reason for a block.
The hook's `trap -- '' SIGINT` lets the shell ignore Ctrl-C during the hook while direnv, as a separate process, still sees it: direnv inherits SIGINT ignored across `exec`, and the Go `os/signal` documentation says that when a program "was started with SIGHUP or SIGINT ignored, and Notify is called for either signal, a signal handler will be installed for that signal and it will no longer be ignored", which `RC.Load` does with `signal.Notify(c, os.Interrupt)`.
There is no CVE for direnv in the NVD (as of 2026-11-29), and the nearest relevant history is shell-level: the exported-function import path that `BASH_FUNC_` filtering sidesteps is the Shellshock family (see [[Variable-Contexts-and-Exported-Functions]]).

## The principal's view

direnv optimizes for a single decision: per-project environment that follows the directory, with the approval step as the only security control.
It is the right tool when the environment is a set of variables and `PATH` entries a human wants in an interactive shell, when the team agrees on one `.envrc` convention, and when the heavy lifting (language runtimes, compilers) is delegated to something declarative such as Nix, with `use flake` as the bridge.

The trade-offs are explicit.
The cost is a process start per prompt (a few milliseconds here) plus a bash start on each real load (40 to 50 ms plus whatever the file does), which is invisible in a normal project and painful when `use nix` re-evaluates a flake on every watched-file change.
The risks are the unapproved include paths, the key-by-key revert, and second-granularity change detection.
The portability cost is that the bash output format makes direnv a bash, zsh, ksh93, mksh and yash feature in practice.

Use something else when:
- the environment must be identical in CI and on laptops: pin it with Nix, a container image, or an explicit `env -i` wrapper, and use `direnv exec` only as a thin adapter;
- you need per-directory behavior beyond variables (aliases, functions, completions): a shell-specific `chpwd` or `precmd` hook, or a task runner such as `mise` or `just`, is more honest than direnv's export-only model;
- the directory belongs to someone else: do not enable direnv in shared build trees or untrusted checkouts without `whitelist` discipline;
- secrets are involved: a secret manager invoked per command beats environment variables that every child inherits.

If you run direnv for a team, standardize on: one `.envrc` per repository root, `source_up_if_exists` only where intended, `strict_env`, `watch_file` for every input the file reads, and a `direnv exec`-based CI step so the same file is exercised outside interactive shells.
This pairs with [[zoxide]] and [[fzf]] in the interactive toolbox, but unlike them it changes the environment of every command, which is why it deserves the careful review the others do not.

## Interview questions

> [!question] L5: A child process cannot change its parent's environment, so how does direnv set variables in your shell?
>
> > [!success]- Answer
> > It does not set them; it prints shell statements and the shell evaluates them.
> > The prompt hook runs `eval "$(direnv export bash)"`, so the `export` and `unset` statements execute inside the interactive shell.
> > The kernel only hands an environment to a new process at `exec` (POSIX.1-2024 XBD 8.1), so any design that changes a live shell has to run code inside that shell.
> >
> > Follow-up: What else could the hook do instead of `eval`, and why is `eval` risky here?

> [!question] L5: Why does `cd proj && make` on one line run `make` without the project's variables in bash?
>
> > [!success]- Answer
> > Bash has no directory-change hook, and direnv's bash hook is in `PROMPT_COMMAND`, which runs before the next prompt.
> > The whole line is one command list, so it executes before any prompt.
> > zsh also registers `chpwd_functions`, so `cd` triggers the load immediately there.
> >
> > Follow-up: How would you get the same effect in bash for scripts, not interactive use?

> [!question] L5: Predict the output.
>
> ```bash
> unset PROMPT_COMMAND
> PROMPT_COMMAND=(first second)
> eval "$(direnv hook bash)"
> eval "$(direnv hook bash)"
> echo "${#PROMPT_COMMAND[@]} ${PROMPT_COMMAND[0]}"
> ```
>
> > [!success]- Answer
> > It prints `4 _direnv_hook`.
> > The guard builds `;${PROMPT_COMMAND[*]};`, and `[*]` joins with spaces, so the pattern `;_direnv_hook;` never matches an array of two or more elements and the hook is prepended on each eval: 2 elements, then 3, then 4.
> > With a scalar `PROMPT_COMMAND` the same two evals leave `_direnv_hook;first` once.
> >
> > Follow-up: What is the cost of the duplicate, and how does zsh avoid it?

> [!question] L6: A Debian CI job runs `eval "$(direnv export bash)"` in a `#!/bin/sh` script and every later command fails with "not found".
>
> > [!success]- Answer
> > `sh` there may be a dash without `$'...'`, so `export PATH=$'/work/bin:/usr/bin';` assigns the literal string `$/work/bin:/usr/bin`.
> > `DIRENV_FILE` and `DIRENV_DIFF` are corrupted the same way, so leaving the directory unloads nothing and the next load fails with `Revert() failed`.
> > Fix it by running the job under bash, or avoid the shell entirely with `direnv exec . cmd`, or parse `direnv export json`.
> >
> > Follow-up: How would you detect support for `$'...'` in a portable script?

> [!question] L6: Why does the prompt keep the old values after a script edits `.envrc` twice in one second?
>
> > [!success]- Answer
> > Change detection compares `ModTime().Unix()` of each watched path to the value in `DIRENV_WATCHES`, so only a different whole second counts.
> > A write that lands in the second of the previous mtime changes content but not the stamp, and direnv prints nothing.
> > The old environment stays loaded even though the file is no longer approved.
> > Make the next write land in a later second, or `touch` the file.
> >
> > Follow-up: What would a content-hash check cost, and why might the authors avoid it at every prompt?

> [!question] L6: Debug this claim: after the team added `source_env ../shared`, an engineer says `direnv allow` covers the whole tree, so is that right?
>
> > [!success]- Answer
> > No.
> > The allow file is keyed by the hash of one path and its bytes, and `source_env` does no check (stdlib.sh comment: `NOTE: the other ".envrc" is not checked by the security framework.`).
> > Editing `../shared/.envrc` changes what runs at the next prompt with no new approval, and the sourced file is only watched for reloads.
> > Review shared files with the project, or inline them.
> >
> > Follow-up: What does `direnvrc` add to this boundary?

> [!question] L7+: What do you say to a proposal that sets `whitelist.prefix = ["/work/team"]` so nobody has to run `direnv allow`?
>
> > [!success]- Answer
> > The match is `strings.HasPrefix(absolute-path, prefix)`, so `/work/team-sandbox/.envrc` and `/work/teammate/.envrc` are trusted too, and every collaborator with write access to a trusted tree gets code execution at the next prompt.
> > If a whitelist is unavoidable, use a trailing slash, restrict write access to the tree, and prefer `exact` for specific files.
> > Otherwise keep per-file approval, accept that an edit needs one command, and let `direnv edit` be the approval point.
> >
> > Follow-up: What review process makes per-file approval meaningful rather than a reflex?

> [!question] L7+: Why does leaving a directory reset `PATH` even to drop things you added yourself, and how would you fix it in the design?
>
> > [!success]- Answer
> > `DIRENV_DIFF` stores old and new values per changed key, and `Revert` deletes the keys the load added and writes the old value for each key the load changed.
> > It does not know about edits made after the load, so those are overwritten.
> > A delta-based design (for `PATH`, remove only the entries the load added) would preserve them, at the cost of per-variable merge rules and a format that has to understand every list-like variable.
> > direnv chose the generic per-key diff, which is simple and correct for scalar values and lossy for lists.
> >
> > Follow-up: How would you keep a tool such as `nvm use` from fighting with a project `.envrc`?

> [!question] L7+: Why is every `.envrc` evaluated by bash, even for zsh and fish users, and what does that cost?
>
> > [!success]- Answer
> > One stdlib and one `.envrc` language across all shells means a project file works for every teammate, and bash is available nearly everywhere.
> > The costs are a bash process start on each load, a dependency on a bash new enough for the stdlib (`use_nix` uses `local -A`, which macOS `/bin/bash` 3.2.57 rejects, so set `bash_path`), and no way to use the host shell's functions, aliases or completions.
> > The channel back is only the environment, dumped as JSON from an EXIT trap on fd 3 while the `.envrc`'s own stdout is redirected to stderr.
> >
> > Follow-up: What breaks if an `.envrc` writes to fd 3?

## Related

Prerequisites: [[fzf]]

Next: [[zoxide]]

See also: [[Startup-File-Decision-Table]], [[PATH-Management-and-path_helper]], [[Prompt-Design-and-Performance]], [[Nix-home-manager]], [[Dotfiles-Managers]], [[Dollar-Single-Quotes]], [[The-eval-Builtin]], [[Environment-Variables-and-Inheritance]], [[Variable-Contexts-and-Exported-Functions]]

Across the vault: [[Dotfiles-Nix-Direnv-Mise-and-Devcontainers]].

## Further reading

- direnv source, tag v2.37.1, `internal/cmd/rc.go`: `Load`, `Allowed`, `findUp`, the whole approval and evaluation path in one file.
- direnv source, tag v2.37.1, `internal/cmd/cmd_export.go` and `env_diff.go`: the decision table for load and unload and the key-by-key diff and revert.
- direnv source, tag v2.37.1, `stdlib.sh`: `__main__`, `source_env`, `direnv_load`, the `layout_` and `use_` functions.
- direnv man pages `direnv(1)` and `direnv.toml(1)` in the same tag: the documented threat model, the hook setup, the whitelist semantics.
- direnv release notes for v2.38.1 and v2.38.2 (GitHub releases): what changed after the version this note read.
- POSIX.1-2024 XCU 2.2.4 Dollar-Single-Quotes and XCU 2.5.3 Shell Variables: why the output format is only standard in 2024 and why no portable prompt hook exists.
- Bash Reference Manual 5.3, Bash Variables, `PROMPT_COMMAND`: the hook point for bash.
- zsh manual, Functions, Hook Functions: `precmd` and `chpwd`.
- Linux `include/uapi/linux/binfmts.h`: where the per-string environment limit comes from.
