---
type: concept
track: [sde, distinguished, cloud-ai]
level:
status: solid
last_reviewed:
sources:
  - "https://raw.githubusercontent.com/actions/runner/main/src/Runner.Worker/Handlers/ScriptHandler.cs"
  - "https://raw.githubusercontent.com/actions/runner/main/src/Runner.Worker/Handlers/ScriptHandlerHelpers.cs"
  - "https://raw.githubusercontent.com/actions/runner/main/src/Runner.Worker/Handlers/StepHost.cs"
  - "https://raw.githubusercontent.com/actions/runner/main/src/Runner.Worker/FileCommandManager.cs"
  - "https://raw.githubusercontent.com/actions/runner/main/src/Runner.Worker/ActionCommandManager.cs"
  - "https://raw.githubusercontent.com/actions/runner/main/src/Runner.Worker/Container/DockerCommandManager.cs"
  - "https://raw.githubusercontent.com/github/docs/main/content/actions/reference/workflows-and-actions/workflow-syntax.md"
  - "https://raw.githubusercontent.com/github/docs/main/data/reusables/actions/supported-shells.md"
  - "https://raw.githubusercontent.com/github/docs/main/data/reusables/actions/defaults-override.md"
  - "https://raw.githubusercontent.com/github/docs/main/content/actions/reference/workflows-and-actions/workflow-commands.md"
  - "https://raw.githubusercontent.com/github/docs/main/content/actions/reference/workflows-and-actions/metadata-syntax.md"
  - "https://raw.githubusercontent.com/github/docs/main/content/actions/how-tos/monitor-workflows/enable-debug-logging.md"
  - "https://pubs.opengroup.org/onlinepubs/9799919799/utilities/V3_chap02.html"
  - "https://ftpmirror.gnu.org/bash/bash-5.3.tar.gz"
  - "https://metadata.ftp-master.debian.org/changelogs/main/d/dash/dash_0.5.12-12_changelog"
  - "https://raw.githubusercontent.com/actions/runner-images/main/images/ubuntu/Ubuntu2404-Readme.md"
  - "https://raw.githubusercontent.com/actions/runner-images/main/images/macos/macos-15-arm64-Readme.md"
  - "https://securitylab.github.com/resources/github-actions-untrusted-input/"
  - "https://raw.githubusercontent.com/actions/runner/main/src/Runner.Worker/ExecutionContext.cs"
  - "https://raw.githubusercontent.com/dotnet/docs/main/docs/standard/base-types/composite-formatting.md"
  - "https://changelogs.ubuntu.com/changelogs/pool/main/d/dash/dash_0.5.12-6ubuntu5/changelog"
  - "https://raw.githubusercontent.com/ksh93/ksh/1.0/NEWS"
  - "https://docs.github.com/en/actions/how-tos/write-workflows/choose-where-workflows-run/run-jobs-in-a-container"
  - "https://raw.githubusercontent.com/actions/runner/main/src/Runner.Worker/ActionRunner.cs"
  - "https://raw.githubusercontent.com/actions/runner/main/src/Runner.Worker/StepsRunner.cs"
  - "https://raw.githubusercontent.com/actions/runner/main/src/Runner.Worker/Handlers/OutputManager.cs"
  - "https://raw.githubusercontent.com/actions/runner/main/src/Runner.Worker/Variables.cs"
  - "https://raw.githubusercontent.com/actions/runner/main/src/Runner.Common/HostContext.cs"
  - "https://raw.githubusercontent.com/actions/runner/main/src/Runner.Sdk/ProcessInvoker.cs"
  - "https://raw.githubusercontent.com/dotnet/runtime/v8.0.0/src/libraries/System.Diagnostics.Process/src/System/Diagnostics/Process.Unix.cs"
  - "https://raw.githubusercontent.com/dotnet/runtime/v8.0.0/src/native/libs/System.Native/pal_process.c"
  - "https://learn.microsoft.com/en-us/dotnet/api/system.string.format"
  - "https://packages.ubuntu.com/en/source/noble/dash"
  - "https://raw.githubusercontent.com/mirror/busybox/master/shell/ash.c"
  - "https://sources.debian.org/src/posh/0.14.1/posh.1"
  - "https://magicant.github.io/yash/doc/syntax.html"
  - "https://docs.github.com/en/actions/reference/workflows-and-actions/contexts"
  - "https://docs.github.com/en/actions/reference/workflows-and-actions/variables"
  - "https://raw.githubusercontent.com/actions/runner/main/src/Runner.Sdk/Util/WhichUtil.cs"
  - "https://github.com/actions/runner-images/issues/14748"
  - "https://raw.githubusercontent.com/actions/runner-images/main/images/ubuntu/Ubuntu2604-Readme.md"
  - "https://github.blog/changelog/2020-10-01-github-actions-deprecating-set-env-and-add-path-commands/"
---

# GitHub Actions Shells and Flags

> [!summary] Claim
> The runner writes each `run:` block to a script file and starts a fresh interpreter with a shell-specific argument format, so the same failing pipeline can pass under the implicit Linux or macOS default and fail under explicit `shell: bash`.

Part of [Containers, CI, and Cloud](README.md) in [Shell and Unix Engineering](../README.md).

## TL;DR

- Mechanism: the runner writes the step text to `_temp/<guid>.sh`, splits the `shell:` string at its first space into a command and an argument format, replaces `{0}` with the file path, and starts that process once per step (actions/runner `ScriptHandler.cs`, `ScriptHandlerHelpers.cs`).
- Set `defaults.run.shell: bash` for workflow steps that need `--noprofile --norc -e -o pipefail`, and deploy bash in any job container that uses that default.
- Trap: a custom `shell: bash -x {0}` replaces the built-in flags entirely, so it silently drops `-e` and `pipefail`, and `--norc` never stops `BASH_ENV` from running (bash-5.3 `shell.c`, `run_startup_files`).
- Ubuntu's dash, macOS's Bash 3.2.57 in POSIX mode, and Alpine's BusyBox ash expose different shell features through the name `sh` (as of 2026-11).
- Move logic that needs independent tests, structured data handling, or reusable error handling into a versioned script or action.

## Mental model

```mermaid
flowchart LR
  Y["Step YAML<br/>run text and shell value"] --> R["Shell resolution<br/>step, then job defaults,<br/>then workflow defaults,<br/>else unspecified"]
  R --> F["Argument format<br/>built-in table or custom string<br/>with the placeholder for the file"]
  Y --> W["Script file<br/>_temp GUID dot sh<br/>UTF-8 no BOM"]
  F --> P["One new process per step<br/>shell flags file<br/>host or docker exec"]
  W --> P
  P --> O["stdout and stderr scanned<br/>for :: workflow commands"]
  P --> X["Exit status<br/>nonzero fails the step"]
  P --> E["Env files written by the step<br/>GITHUB_ENV, PATH, OUTPUT, STATE"]
  X --> RSL["Step result"]
  E --> N["After the step<br/>runner parses the env files"]
  N --> RSL
  N --> S["Eligible later steps<br/>receive env, PATH, and outputs"]
```

The YAML supplies two inputs, the script text and an optional `shell:` string.
Shell resolution picks the most specific of the step, job and workflow values, and falls back to an unspecified rule that differs between a runner host and a container.
The resolved shell determines the command word, argument format, and temporary script file extension.
The runner starts a fresh process with the file path substituted into the format.
The job workspace can retain files across steps, while the runner handles environment variables, path additions, and outputs through per-step command files.

## How it works

### From YAML to a process

The sources are the runner's `ScriptHandler.RunAsync` and the `ScriptHandlerHelpers` tables (actions/runner main, fetched 2026-11-29; the runner is under active development, so read the file for the version you run).

1. For a bash or sh step on Linux or macOS, the handler writes the evaluated `script` input as UTF-8 without a byte-order mark (`ScriptHandler.cs`, `RunAsync`).
   Expression text such as `${{ github.event.issue.title }}` is already replaced by the time the handler holds the string; nothing in the handler re-expands or escapes it, which is the root of the injection class in [[Untrusted-Input-in-CI]].
2. The file name is `<GUID><extension>` in the runner's temp directory, where the extension comes from the command word alone: `.sh` for `bash` and `sh`, `.py` for `python`, `.ps1` for `pwsh` and `powershell`, `.cmd` for `cmd`, and none for anything else, so `shell: perl {0}` gets an extensionless file (`ScriptHandlerHelpers.GetScriptFileExtension`).
3. The shell comes from the step's `shell`, else from the job defaults map (`ExecutionContext.Global.JobDefaults["run"]["shell"]`), which holds the `defaults.run` values with the most specific winning (GitHub workflow syntax, `defaults.run`).
   The workflow syntax reference prohibits contexts and expressions in workflow-level `defaults.run`, while the contexts reference lists supported contexts for job-level `jobs.<job_id>.defaults.run`.
   The defaults lookup is guarded by `string.IsNullOrEmpty(ExecutionContext.ScopeName)`, with the comment "we won't check job.defaults if we are inside a template", so a `run` step inside a composite action does not see `defaults.run.shell`; the metadata syntax page makes `shell` required there (docs, `runs.steps[*].shell`).
4. On Linux and macOS, the implicit argument format is `-e {0}`.
   For a host step, `WhichUtil.Which` looks up `bash` and falls back to `sh`, searching paths added through `GITHUB_PATH` before the runner process PATH.
   For a Linux job container, `RunAsync` passes the literal command word `sh` to `ContainerStepHost` with the same `-e {0}` format, as documented in GitHub's container jobs guide.
   An explicit `shell: bash` uses the required-command lookup on the runner host and fails if that lookup cannot find bash (`ScriptHandler.RunAsync`, `WhichUtil.Which`).
5. If a shell is set, `ParseShellOptionString` does `shellOption.Split(" ", 2)`: the first space ends the command word and everything after it, left-trimmed, is the argument format.
   A bare keyword such as `bash` has an empty format and takes the built-in one.
   Any other format must contain `{0}` or the handler throws `Invalid shell option. Shell must be a valid built-in (bash, sh, cmd, powershell, pwsh) or a format string containing '{0}'`.
   The runner calls .NET `string.Format` with the script path as its sole value, so a stray brace or an index other than zero raises `FormatException` before the process starts.
   Use `{{` or `}}` for a literal brace in the argument format (.NET composite formatting docs, "Escaping braces", and the `String.Format(String, Object)` contract).
6. The runner sets the working directory to the workspace joined with `working-directory`, copies the context into the environment (`GITHUB_*` and the step `env`), prepends the `GITHUB_PATH` entries to `PATH`, and starts the process with `requireExitCodeZero: false`.
   The host process launcher sets `UseShellExecute = false`; on Unix, .NET splits the argument string into an argument vector and calls `execve` (`ProcessInvoker.cs`, .NET `Process.Unix.cs` and `pal_process.c`).
   A custom format such as `bash --noprofile --norc -e -o pipefail "{0}"` keeps a script path containing spaces together on a Unix host.
   Characters such as pipes and redirections in a custom format go to the invoked program as arguments unless that program explicitly interprets them.
   The runner normally closes the child's input pipe, so a command expecting interactive input sees EOF (`ProcessInvoker.cs`).
   Both stdout and stderr go through an `OutputManager` bound to the `ActionCommandManager`, so a `::error::` or `::add-mask::` line is honored from either stream.
7. A nonzero exit code logs "Process completed with exit code N." and sets the step result to failed (`ScriptHandler.cs`, end of `RunAsync`).
   A failed step with `continue-on-error: true` still has a failed `steps.<id>.outcome`, while `steps.<id>.conclusion` becomes `success` (`StepsRunner.cs`, `ExecutionContext.ApplyContinueOnError`).
   For a script step `PrintActionDetails` shows a template such as `shell: /usr/bin/bash -e {0}` on a host, or `shell: sh -e {0}` for an implicit Linux container shell.
   The subsequent debug line shows the launcher and expanded arguments, including the script path, when `Global.WriteDebug` is enabled.
   GitHub documents setting the repository secret or variable `ACTIONS_STEP_DEBUG` to `true` (`ScriptHandler.RunAsync`, `ExecutionContext.cs`, GitHub's debug logging guide).

### The command-line table

| `shell:` value | Host command | Container command | Source |
| --- | --- | --- | --- |
| unspecified | `bash -e {0}` (`sh -e {0}` if no bash) | `sh -e {0}` | `ScriptHandler.cs`; docs table says "runs a different command to when `bash` is specified explicitly" |
| `bash` | `bash --noprofile --norc -e -o pipefail {0}` | same, run as `docker exec` | `ScriptHandlerHelpers._defaultArguments` |
| `sh` | `sh -e {0}` | same | same |
| `python` | `python {0}` | same | same |
| `pwsh`, `powershell` | chosen command word with `-command ". '{0}'"` | same, if installed | same |
| `cmd` | `cmd /D /E:ON /V:OFF /S /C "CALL "{0}""` | not a Linux container shell | same |
| `bash -x {0}` | `bash -x {0}` | same | `ParseShellOptionString`; no built-in flags are added |

The docs page writes the explicit bash command as `bash --noprofile --norc -eo pipefail {0}` and the code stores `--noprofile --norc -e -o pipefail {0}`; the two spellings are the same options to every bash.
The `github-actions-shells.bats` tests exercise the model's table entries, the implicit host and container branches, and its rejection of a format without `{0}`.

### What each flag does, and does not do

`-e` (errexit) exits on an unhandled nonzero status (POSIX.1-2024 XCU 2.15, `set`).
Its exemptions include the condition lists of `while`, `until`, `if` and `elif`, a pipeline starting with `!`, and all but the final command of an AND-OR list.
The caller checks the pipeline's exit status as a whole, and a failed command substitution can be hidden by the command consuming its output.
Under default Bash behavior, command substitution also clears `-e` unless `inherit_errexit` is enabled or Bash is in POSIX mode (Bash 5.3 manual, "Command Execution Environment").
A function called as an `if` condition inherits the exemption throughout its body, as asserted by `github-actions-shells.bats`.
See [[errexit-Semantics-and-Exceptions]] and [[Unofficial-Strict-Mode-Critique]] for the compound-command and subshell cases.
On the runner `-e` has one more consequence: the step status is the status of the last command that ran, so without `-e` a script ending in `true` after a failure passes (lab test: `false` then `true` exits 0, `true` then `false` exits 1).

`-o pipefail` makes a pipeline's status come from the rightmost failing stage instead of the last stage (POSIX.1-2024 XCU 2.9.2, Pipelines, exit status table; XCU 2.15 `set -o pipefail`).
The shell reads the option when the pipeline begins, so `command1 | set -o pipefail` does not affect itself (XCU 2.9.2).
The default shell does not set it, so `false | cat` followed by another command passes under `-e` alone and fails under `-e -o pipefail` (lab tests: output `reached` and status 0 versus empty output and status 1 on bash 5.3.15).
Bash can also import `pipefail` through an inherited `SHELLOPTS` or acquire it from a startup file (Bash 5.3 manual, `SHELLOPTS`).
ksh93u+ 2012 is the exception that accepts the option and still ignores it under `-e`; ksh93u+m fixed it (ksh93u+m `NEWS`, 2020-09-30: "if both the 'errexit' and 'pipefail' options are active, ksh now correctly exits"; see also [[Unofficial-Strict-Mode-Critique]]), and ksh93u+m 1.0.10 stops with status 1 in the shell matrix.

`--noprofile` and `--norc` look like isolation flags and are mostly belt and braces for a script-file run.
In bash 5.3 `run_startup_files` (`shell.c`), a non-interactive shell started without `--login` takes one of two paths: the sshd/rshd special case, which needs `no_rc == 0`, `login_shell == 0`, `act_like_sh == 0`, a `-c` command string, `shell_level < 2`, and either a network-connected stdin or `SSH_CLIENT` or `SSH2_CLIENT` in builds that define `SSH_SOURCE_BASHRC`, or the generic branch that reads only `BASH_ENV`.
The runner passes a file, not `-c`, so the first path cannot apply, and the second path never tests `no_rc` or `no_profile`:

```c
  if (interactive_shell == 0 && !(su_shell && login_shell))
    {
      if (posixly_correct == 0 && act_like_sh == 0 && privileged_mode == 0 &&
        sourced_env++ == 0)
    execute_env_file (get_string_value ("BASH_ENV"));
      return;
    }
```

(bash-5.3 `shell.c`, `run_startup_files`)
For an ordinary non-interactive Bash script, `--noprofile --norc` leaves `BASH_ENV` active.
The guard skips the hook in POSIX mode, when invoked as `sh`, or in privileged mode (`-p`).
Earlier macOS probes found that plain and `--login` runs sourced the hook in Bash 5.3.15 and 3.2.57.
The startup assertions in `github-actions-shells.bats` cover `--posix` and `-p` alongside the step flags.
POSIX specifies `ENV` for interactive shells (XCU 2.5.3, `ENV`), and the lab asserts that the tested non-interactive invocations leave it unread.
See [[BASH_ENV-and-ENV]] and [[Bash-Startup-Files-and-Modes]].

The built-in bash and sh formats select a non-interactive, non-login shell by default.
A custom format can change that mode, so an explicit `--login` makes login startup relevant again (GitHub workflow syntax, `steps[*].run`, and Bash startup code).

### The script file, not `-c`

With the built-in Bash or sh format, the shell receives a file operand and opens it as shell source.
The file path becomes `$0`, `$#` is zero, and a first line such as `#!/usr/bin/env python3` is a shell comment because the runner starts the interpreter directly.
The lab checks the path and argument count with a deliberately nonexistent interpreter in the shebang.
The shebang therefore never selects the interpreter; only `shell:` does, and `shell: python` is the way to write a Python step.
A multiline `run:` block shares the state of one shell, while a subsequent step starts with a fresh shell and its own working directory.
The lab checks that a variable, an export, and a `cd` stay local to the first invocation.

### The channel between steps

The runner creates a fresh empty file per step for each command, named with a new GUID, exposes its path as `GITHUB_ENV`, `GITHUB_PATH`, `GITHUB_OUTPUT`, `GITHUB_STATE` and `GITHUB_STEP_SUMMARY`, and processes them after the step (`FileCommandManager.InitializeFiles`, `ProcessFiles`).
The writing step sees the contents on disk immediately and gets no automatic update to its process environment (docs, "Setting an environment variable").
`ActionRunner.RunAsync` processes the files in a `finally` block, so a failed command can leave file-command effects for later eligible steps.
`GITHUB_OUTPUT` exposes named values through `steps.<id>.outputs`, and `GITHUB_STATE` holds intra-action state for the same action's lifecycle hooks (docs, "Sending values to the pre and post actions").

The `GITHUB_ENV`, `GITHUB_OUTPUT` and `GITHUB_STATE` files share one parser, `EnvFileKeyValuePairs`:

- Blank lines are skipped.
- The earlier of the first `=` and the first `<<` on a line picks the form.
- `NAME=VALUE` is one pair, and the value is everything after the first `=`, so `A=x<<y` is a plain value.
- `NAME<<DELIM` collects the following lines until one equals `DELIM` exactly, and the value is the text between, without the last newline.
- In the `NAME<<DELIM` form an empty name or delimiter throws; in the `NAME=VALUE` form the emptiness check tests the whole line (`string.IsNullOrEmpty(line)`), not the name, so `=x` passes the parser with an empty name.
- A line with neither form throws an invalid-format error.
- Reaching EOF after a newline-terminated value line without a delimiter throws a missing-delimiter error.
- An unterminated final line that differs from the delimiter throws "EOF marker missing new line", while an exact delimiter at EOF closes the value even without a final newline.
- The runner reports "Unable to process file command 'env' successfully." and marks the step failed even if the shell exited zero.
  Parsing yields pairs lazily, so a malformed line leaves the earlier pairs applied.
- On Linux and macOS only LF ends a line; CRLF handling is compiled in for Windows only.

`SetEnvFileCommand` explicitly blocks `NODE_OPTIONS` with a case-insensitive comparison and will accept names such as `BASH_ENV`, `LD_PRELOAD`, `PATH`, and `ENV`.
GitHub documents `GITHUB_*` and `RUNNER_*` default variables as reserved, and the handler exports its runtime contexts into the child environment.
`GITHUB_PATH` takes one directory per line, removes an existing identical entry and appends, and the runner joins the list reversed, so the last directory written is first on the next steps' `PATH` (`AddPathFileCommand`, `ScriptHandler.RunAsync`).
`GITHUB_STEP_SUMMARY` is capped at 1 MiB per step (`AttachmentSizeLimit = 1024 * 1024`; docs, "Step isolation and limits", which add that at most 20 step summaries are displayed per job and that an oversized summary fails its upload without failing the step).
The older `::set-env::` command is refused unless `ACTIONS_ALLOW_UNSECURE_COMMANDS` is true, and `::set-output::` emits a deprecation warning when the server flag is on (`ActionCommandManager.cs`).
`::stop-commands::TOKEN` pauses command parsing until `::TOKEN::` appears, and the runner adds a token longer than six characters to the secret masker (`ActionCommandManager.cs`; docs, "Stopping and starting workflow commands").
The lab's `envfile-write.sh` keeps newlines inside one LF-format record by picking a delimiter absent from the value.
`envfile-parse.sh` models record parsing for completed LF files, including partial application and the two EOF cases.
Use UTF-8 with the real command files and use a separate data file for arbitrary byte content (docs, "Environment files" and "Multiline strings").

### Container jobs

With the Docker backend, `ContainerStepHost` runs the script step through `docker exec`:

```text
docker exec -i --workdir <dir> -e NAME ... -e PATH="<prepend>:<runtime path>" <container> sh -e <container path of the runner temp directory>/<guid>.sh
```

(`ContainerStepHost.ExecuteAsync`, `StepHost.cs`; the script file is written on the host and reached through the mounted temp directory.)
The ordinary step variables are passed as `-e NAME` and their values come from the Docker client environment.
The runner adds a separate `PATH` override when there are prepended paths.
The image supplies the implicit `sh` implementation, such as BusyBox ash in Alpine or dash in Debian.
An explicit `shell: bash` requires an executable named `bash` in the container.
When container hooks are enabled, `ContainerStepHost.ExecuteAsync` delegates execution to `RunScriptStepAsync` instead of building the Docker command.

### Windows, briefly

On Windows the unspecified shell is `pwsh`, falling back to `powershell` when `pwsh` is not on the PATH (`ScriptHandler.cs`, `OS_WINDOWS`).
For `pwsh` and `powershell` the runner prepends `$ErrorActionPreference = 'stop'` and appends `if ((Test-Path -LiteralPath variable:\LASTEXITCODE)) { exit $LASTEXITCODE }`; for `cmd` it prepends `@echo off` instead of passing `/Q`, which could not be turned back on (`FixUpScriptContents`).
Docs say that for `cmd` "There doesn't seem to be a way to fully opt into fail-fast behavior", and that `shell: bash` on Windows is the bash from Git for Windows (docs, supported shells).

## Numbers and limits

| Quantity | Value | Source |
| --- | --- | --- |
| Maximum `run` length | 21,000 characters | docs, `steps[*].run` (fetched 2026-11-29) |
| Built-in `bash` flags | `--noprofile --norc -e -o pipefail` | `ScriptHandlerHelpers.cs` (main, 2026-11-29) |
| Unspecified shell on a Linux or macOS host | `bash -e {0}`, or `sh -e {0}` when bash is absent | `ScriptHandler.cs`; docs table |
| Exit status of `false`, then `cat` as pipeline, under `-e -o pipefail` | 1 and no output (versus 0 and `reached` under `-e` alone) | lab test on bash 5.3.15, 2026-11-29 |
| Step summary size | 1 MiB per step; at most 20 step summaries displayed per job | `FileCommandManager.cs`; docs, "Step isolation and limits" |
| Names refused by `GITHUB_ENV` | `NODE_OPTIONS` only | `FileCommandManager.cs`, `_setEnvBlockList` |
| Ubuntu 24.04 image (20261122.23.1) | Bash 5.2.21, Dash 0.5.12-6ubuntu5 | runner-images Ubuntu2404-Readme, fetched 2026-11-29 |
| Ubuntu 26.04 image (20261122.9.1) | Bash 5.3.9, Dash 0.5.12-12ubuntu3 | runner-images Ubuntu2604-Readme (as of 2026-11) |
| macOS 15 arm64 image (20261123.0558.1) | Bash 3.2.57 | runner-images macos-15-arm64-Readme, fetched 2026-11-29 |
| `ubuntu-latest` image transition | Ubuntu 26.04 rollout announced for November 2026 | runner-images announcement #14748 (as of 2026-11) |
| Debian dash with `pipefail` | 0.5.12-7, uploaded 2024-05-17 | Debian changelog `dash_0.5.12-12_changelog` |
| Lab result | 22 of 22 on bash 5.3.15 (macOS 26 arm64), 2026-11-29, before the current 25-test revision | historical run of this note's lab |

## Portability

Cells marked "lab" are asserted by the lab, and cells marked "hand" were measured once outside the lab on macOS 26 arm64 on 2026-11-29 with one-line probes.
Cells marked "matrix" record one-line probes from Debian 13 and Alpine on 2026-11-29.
`github-actions-shells.bats` asserts pipeline status and output by shell family, using a separate option-support probe for dash builds with and without the backport.
Its double-bracket case tests each family with an empty executable search directory, and demonstrates external lookup on dash and posh.

| Shell | Accepts `-e -o pipefail` | Stops on `false` then `cat` under `-e -o pipefail` | Reads `BASH_ENV` as a step | `[[ a = a ]]` |
| --- | --- | --- | --- | --- |
| POSIX sh | yes since POSIX.1-2024 (XCU 2.15 `set`) | specified (XCU 2.9.2) | implementation extension (XCU 2.5.3 specifies only `ENV` as the interactive startup variable) | not specified |
| macOS bash 3.2.57 (`/bin/bash`) | yes (hand) | yes (hand: status 1, no output) | yes, also under `--noprofile --norc` (hand) | works (hand) |
| macOS `/bin/sh` (bash 3.2 as `sh`) | yes (hand) | yes (hand) | no, `act_like_sh` (hand; lab asserts it through the POSIX-mode check) | works (hand) |
| bash 5.3.15 | yes (lab) | yes (lab) | yes, outside POSIX mode, `--posix`, `-p` and the name `sh` skip it (lab, hand, `shell.c`) | works (hand) |
| zsh 5.9.2, native | yes (hand) | yes (hand) | no (lab asserts; hand) | works (hand) |
| zsh `--emulate sh` | yes (hand) | yes (hand: status 1) | no (hand) | works (hand) |
| dash 0.5.13.5 (Homebrew) | yes (hand) | yes (hand: status 1) | no (hand) | `not found`, status 127 (hand) |
| dash 0.5.12-6ubuntu5 (Ubuntu 24.04 image) | no (Ubuntu Noble source package: upstream option table and patch series) | refuses to start with `Illegal option -o pipefail` (upstream 0.5.12-r3 in Alpine: status 2, matrix) | no (lab asserts) | status 127 without a compatible external command (lab asserts) |
| dash 0.5.12-12 (Debian 13) | yes (matrix) | yes (matrix: status 1) | no (matrix) | `not found` (matrix) |
| ksh93u+ 2012 (macOS `/bin/ksh`) | yes (hand) | no: `-e` ignores the pipefail failure (hand: `reached`, status 0) | no (hand) | works (hand) |
| ksh93u+m 1.0.10 | yes (matrix) | yes (matrix: status 1) | no (matrix) | works (matrix) |
| mksh R59 | yes (matrix) | yes (matrix: status 1) | no (matrix) | works (matrix) |
| yash 2.58.1 | yes (matrix) | yes (matrix: status 1) | no (matrix) | works (matrix) |
| BusyBox ash 1.37.0 | yes (matrix) | yes (matrix: status 1) | no (matrix) | works on the measured build (matrix); builtin controlled by `BASH_TEST2` in `ash.c` |
| posh 0.14.1 | no: `posh: pipefail: bad option` (matrix) | refuses to start (status 1, matrix) | no (matrix) | `not found` (matrix) |

The pipeline probe needs only a failing `false` and a `cat` that reads empty stdin successfully.
The parser model uses POSIX `awk` and `tail -c 1` to distinguish a final LF from EOF without a newline.
The runner images differ in the shell that `sh` names, which matters more: dash on Ubuntu, bash 3.2.57 in POSIX mode on macOS images (the macOS image README lists Bash 3.2.57), and whatever the container image provides in `container:` jobs.
On the macOS bash 3.2.57, bash 4 features are absent (hand): `declare -A` is "invalid option" (status 2), `mapfile` is "command not found" (127), and `${v,,}` is "bad substitution".
Apple's 3.2.57 is also not upstream 3.2.57 for `-e`: `printf one; (exit 7); printf two` under `bash -e` stops after `one` with status 7 on the macOS host, while the upstream 3.2.57 in the Alpine matrix image (from the official `bash:3.2` image) prints both lines and exits 0, because upstream bash applied `-e` to a failing `(...)` subshell only from 4.0 (bash-4.0 CHANGES, "Changed behavior of shell when -e option is in effect to reflect consensus of Posix shell standardization working group"; measured 2026-12-04).
The lab's `-e` test therefore fails with a simple command, which stops every shell in the matrix.
The sibling note [[Unofficial-Strict-Mode-Critique]] records that posh 0.14.1 rejects `pipefail`, and the shell matrix confirms it (`posh: pipefail: bad option`).
The tested Alpine image exposes a BusyBox applet at `/usr/bin/[[`, so dash succeeds on `[[ a = a ]]` by looking up an external command.
A simple equality probe with the default PATH can therefore pass even in a shell that lacks double-bracket syntax.

## Worked example

The [lab](../labs/19-github-actions-shells-and-flags/) has three scripts under test and one `.bats` file: `step-command.sh` (the runner's command-line table, a simplified model), `envfile-write.sh` (a safe writer for `GITHUB_ENV`), `envfile-parse.sh` (a simplified model of the runner's parser), and `github-actions-shells.bats` (25 tests for the command-line model, shell behavior, and file protocol).

The resolution branch below is from `step-command.sh`.

```sh
if [ -z "$spec" ]; then
  # Unspecified: the arguments are always those of `sh`; only the command differs.
  word='sh'
  if [ "$host" = host ] && [ "$has_bash" = yes ]; then
    command_name=bash
  else
    command_name='sh'
  fi
  fmt=$(default_args sh)
else
  # ParseShellOptionString: split at the first space only.
  case $spec in
    *" "*)
      word=${spec%% *}
      rest=${spec#* }
      ;;
    *)
      word=$spec
      rest=
      ;;
  esac
  rest=${rest#"${rest%%[! ]*}"}
  command_name=$word
  fmt=$rest
  if [ -z "$fmt" ]; then
    fmt=$(default_args "$word")
  fi
fi
```

The output the lab asserts, run under bash 5.3.15 (captured 2026-11-29):

```text
$ step-command.sh host yes
exec=bash args=-e {0} ext=.sh
$ step-command.sh container yes
exec=sh args=-e {0} ext=.sh
$ step-command.sh host yes bash
exec=bash args=--noprofile --norc -e -o pipefail {0} ext=.sh
$ step-command.sh host yes "bash {0}"
exec=bash args={0} ext=.sh
$ step-command.sh host yes "perl {0}"
exec=perl args={0} ext=
$ step-command.sh host yes "bash -e"
step-command: invalid shell option: the shell must be a built-in or a format string containing '{0}'
```

The file protocol test writes the same multiline title as a plain assignment and as a delimited record.
The plain assignment yields two records, while the delimited form preserves the title as one value.

```bash
  title=$(printf 'hello\nINJECTED=yes')
  naive=$BATS_TEST_TMPDIR/naive
  safe=$BATS_TEST_TMPDIR/safe
  printf 'TITLE=%s\n' "$title" >"$naive"
  run_lab "$WRITE" "$safe" TITLE "$title"
```

```text
--- naive file
TITLE=hello
INJECTED=yes
--- naive parse
TITLE=<hello>
INJECTED=<yes>
--- safe file
TITLE<<GH_EOF_1
hello
INJECTED=yes
GH_EOF_1
--- safe parse
TITLE=<hello\nINJECTED=yes>
```

The last lab test chains the pieces: it writes the naive file, parses it, exports the planted `BASH_ENV`, and runs the next step with `bash --noprofile --norc -e -o pipefail`.
The expected output is `payload_ran` followed by `body` on non-POSIX Bash and just `body` on the other tested families or Bash invoked as `sh`.
Run it with `bats labs/19-github-actions-shells-and-flags/github-actions-shells.bats`; `LAB_SHELL=dash` (or any shell in the matrix) swaps the step shell.

## Pitfalls

> [!warning] The default shell is not `shell: bash`
> Trigger: a `run:` with no `shell:` that pipes a download into an extractor, for example `curl -fsSL URL | tar -xz`.
> Symptom: if the fetch fails but the extractor exits zero, the pipeline reports success under `bash -e {0}` with default shell options.
> Fix: set `defaults.run.shell: bash` once, or start the script with `set -o pipefail`; the lab shows `false | cat` passing under `-e` alone.

> [!warning] A custom `shell:` drops every built-in flag
> Trigger: `shell: bash -x {0}` added to see a trace, or `shell: bash {0}` copied from a blog.
> Symptom: failing commands no longer fail the step, because `-e` and `pipefail` were part of the replaced format (`ParseShellOptionString` uses the argument string verbatim); the step status becomes the last command's.
> Fix: write the full format, `bash --noprofile --norc -e -o pipefail -x {0}`, or put `set -x` inside the script.

> [!warning] `sh` is a different shell on every runner
> Trigger: `shell: sh`, or an unspecified shell in a `container:` job, running `[[ ... ]]`, arrays, or `set -o pipefail`.
> Symptom: dash reports `[[: not found` with status 127 when PATH contains no compatible executable.
> Ubuntu 24.04's dash lacks `pipefail` in its published source package, while macOS `sh` is Bash 3.2 in POSIX mode.
> Fix: write POSIX sh for `sh`, or say `shell: bash` and install bash in the container image; see [[Dash-and-Bashisms]] and [[Dockerfile-Shell-and-Exec-Form]].

> [!warning] macOS runners have bash 3.2.57
> Trigger: `declare -A`, `mapfile`, or `${var,,}` in a script that works on `ubuntu-latest`.
> Symptom: `declare: -A: invalid option`, `mapfile: command not found`, `bad substitution`, all measured on 3.2.57, the version the macos-15 image README lists.
> Fix: avoid bash 4 features in shared scripts, or call a newer bash by absolute path after installing it.

> [!warning] `--norc` does not neutralize `BASH_ENV`
> Trigger: an earlier step, a self-hosted runner service environment, or a job `env:` that sets `BASH_ENV`.
> Symptom: the named file runs before every later bash step, including under `--noprofile --norc`, and under `-e`, which is why a stray `BASH_ENV` can change a step's behavior without appearing in the script (measured on bash 5.3.15 and 3.2.57).
> Fix: control `BASH_ENV` before the interpreter starts.
> A step-level `env: { BASH_ENV: "" }` overrides the inherited value because `StepsRunner` applies the step environment after the job environment.
> An `unset BASH_ENV` inside the script runs after startup.

> [!warning] A newline in a value written with `echo` plants a variable
> Trigger: `echo "TITLE=${{ github.event.pull_request.title }}" >> "$GITHUB_ENV"` or any value taken from the event, a file, or a tool's output.
> Symptom: the plain assignment gives a newline-containing title a second record, which can alter the launch environment of a later eligible step.
> The runner's explicit `NODE_OPTIONS` block does not protect `BASH_ENV` or `PATH`.
> Fix: write values through a delimiter that cannot occur in them (`envfile-write.sh`; the docs' own example uses the fixed delimiter `EOF` and only warns that it must not occur on a line of its own in the value), keep untrusted text out of `GITHUB_ENV`, and never interpolate expressions into the script; see [[Untrusted-Input-in-CI]].
> GitHub introduced environment files after CVE-2020-15228 showed that logging untrusted text could change a workflow's environment or PATH through the old workflow commands.

> [!warning] A parse error fails a step that succeeded
> Trigger: a multi-line value written as `NAME=line1` followed by more lines, or a heredoc whose delimiter appears inside the value.
> Symptom: "Unable to process file command 'env' successfully." and a failed step after the script exited 0; with a delimiter inside the value the parse stops at the first matching line and the next line is "invalid format" (lab tests on the model).
> Fix: choose a delimiter that cannot occur as a whole line in the value, or keep the data in a regular file (GitHub workflow commands, "Multiline strings").

> [!warning] `defaults.run.shell` stops at a composite action
> Trigger: a composite action with `run:` steps, in a workflow that sets `defaults.run.shell: bash`.
> Symptom: the composite step requires its own `shell` (docs, metadata syntax) and the runner does not read job defaults inside the action scope (`ScopeName` check in `ScriptHandler.cs`).
> Fix: write `shell: bash` on each composite `run` step.

> [!warning] A trailing command hides the failure when `-e` is off
> Trigger: `shell: bash {0}` or `sh {0}` with a script that ends in `echo done` or `cleanup`.
> Symptom: the step status is the last command's, so an earlier failure passes (lab: `false` then `true` exits 0).
> Fix: keep `-e`, or check statuses explicitly with `|| exit` as in [[Error-Handling-Patterns]].

## Security and robustness

- Treat the script text as code that was assembled by string substitution: `${{ }}` expands before the shell sees anything, so quoting in the script cannot protect against it.
  The GitHub Security Lab remediation is to pass the value through an intermediate `env:` entry and use `"$TITLE"` in the script (Security Lab, "Keeping your GitHub Actions and workflows secure Part 2"), covered in [[Untrusted-Input-in-CI]].
- Environment files carry launch settings to later eligible steps.
  Review writes that affect Bash startup, dynamic loading, and executable lookup.
  On a host the runner selects the interpreter through the step's shell specification and its own lookup of prepended directories and PATH, independently of the child's `SHELL` variable.
  Keep `GITHUB_ENV` and `GITHUB_PATH` writes constant or validated, and write values with the heredoc form and a collision-free delimiter.
- Workflow commands are parsed from the process output of any tool the step runs, from stdout or stderr alike, so a tool that echoes attacker-controlled text can emit `::add-mask::`, `::error::`, `::group::` or a deprecated `::set-output::` line.
  When a step must print untrusted text, bracket it with `::stop-commands::` and a token the attacker cannot guess, as the docs show.
- Register sensitive values with `add-mask` before they reach logs (GitHub workflow commands).
  The runner also registers encoders for some representations, including Base64 variants (`HostContext.cs`).
  A trace can still disclose a substring or a transformation the masker lacks, so disable `set -x` around commands that handle secrets.
- Robustness: put `defaults.run.shell: bash` in the workflow, keep real logic in files that ShellCheck and tests cover (see [[Supply-Chain-Pinning-and-Verification]] for pinning what the scripts fetch), and read the `shell:` line in the step log before diagnosing anything else.

## The principal's view

The decision is how much behavior to hand to the unspecified default.
My position is: declare the shell once at the top of the workflow with `defaults.run.shell: bash`, so the flags are explicit, `pipefail` is on, and the same flags apply on Ubuntu, macOS and Windows runners (where bash means Git for Windows), and treat `-e -o pipefail` as a safety net under explicit checks rather than a contract.
This policy requires bash in each job container and a shared Bash version floor across hosts.
The macOS 15 image ships Bash 3.2.57 (as of 2026-11), so scripts that need newer features must provision and select a newer interpreter.
POSIX sh makes sense when the same script doubles as a minimal container entrypoint (see [[Entrypoint-Script-Patterns]]).
For older sh implementations, handle each pipeline stage's failure explicitly or use separate commands with checked statuses.

Below about 30 lines, and with no branching on data, inline `run:` is the right tool.
Past that, move the logic into a script in the repository, a composite action, or a program in Python, Go or TypeScript, because YAML-embedded shell has no unit tests, a 21,000-character limit, a per-step process model that loses state, and an injection surface at the template layer.
Use a different tool as soon as the step parses structured data, retries with backoff, or handles untrusted text; the shell remains the glue that calls it.
Review changes to `shell:`, `defaults.run`, `BASH_ENV` and anything writing to the environment files as security-relevant, because they change what every later step executes.

## Interview questions

> [!question] L5: What command does a `run:` step execute when no `shell:` is set, and how does it differ from `shell: bash`?
>
> > [!success]- Answer
> > On a host runner the unspecified shell is `bash -e {0}`, falling back to `sh -e {0}` if bash is not on the PATH.
> > `shell: bash` is `bash --noprofile --norc -e -o pipefail {0}`.
> > The real difference is `pipefail`, because `--noprofile` and `--norc` do not matter for a script file.
> > In a container job the unspecified shell is `sh -e {0}` inside the container, not bash.
> >
> > Follow-up: Where does the runner print the command it chose?

> [!question] L5: Predict the output and status of this step with no `shell:`, then with `shell: bash`.
>
> > [!success]- Answer
> > The script is `false | cat` on one line and `echo reached` on the next.
> > With no `shell:` the output is `reached` and the step passes, because `-e` sees only the status of `cat`.
> > With `shell: bash` there is no output and the step fails with status 1, because `pipefail` takes the status of `false`.
> > The lab asserts both (`-e` alone, then `-e -o pipefail`).
> >
> > Follow-up: What changes on macOS `/bin/ksh` 93u+ 2012, and why?

> [!question] L5: Why does a variable exported in one step not exist in the next?
>
> > [!success]- Answer
> > Each `run:` is one new process started from a script file, and a child cannot change its parent's environment.
> > The runner reads the `GITHUB_ENV` file after the step ends and starts the next process with those variables added.
> > The step that wrote the file does not see the new value itself.
> >
> > Follow-up: What happens to the variables written before a parse error in that file?

> [!question] L6: Debug this step: it prints "done" and passes, but the download failed.
>
> > [!success]- Answer
> > The step is `curl -fsSL "$URL" | tar -xz -C out` followed by `echo done`, with no `shell:`.
> > With `-e` alone, the pipeline status comes from `tar`, so whenever `tar` exits zero the failure from `curl` is hidden.
> > Set `shell: bash` or `defaults.run.shell: bash`, or add `set -o pipefail` as the first line.
> > A trailing `echo done` would also hide a failure if `-e` were off, because the step status is the last command's.
> >
> > Follow-up: Why does `shell: bash -x {0}` make the failure invisible again?

> [!question] L6: A teammate says `--norc` makes steps hermetic, so is that right?
>
> > [!success]- Answer
> > No: a non-interactive bash reads `BASH_ENV` regardless of `--norc` and `--noprofile`, because the `BASH_ENV` branch of `run_startup_files` never checks `no_rc` or `no_profile` (bash-5.3 `shell.c`).
> > For an ordinary script invocation, the guard skips `BASH_ENV` in POSIX mode, when started as `sh`, or with `-p`.
> > The flags matter for interactive and login shells, and for the rshd/sshd `-c` case, none of which a script-file step is.
> >
> > Follow-up: How can an attacker get `BASH_ENV` into a later step?

> [!question] L6: What does the runner do with `echo "TITLE=$TITLE" >> "$GITHUB_ENV"` when `TITLE` contains a newline?
>
> > [!success]- Answer
> > The file then has two lines, and the parser treats each line with an `=` as its own `NAME=VALUE` pair.
> > An attacker who controls the text after the newline defines any variable except `NODE_OPTIONS`, including `BASH_ENV`, `LD_PRELOAD` and `PATH`.
> > Write multi-line or untrusted values with `NAME<<DELIM` and a delimiter that cannot appear in the value, or avoid writing them at all.
> >
> > Follow-up: What does the parser do if the value contains a line equal to the delimiter?

> [!question] L6: Why can `[[ ... ]]` work in a hosted-runner step and fail in the same repository's container job?
>
> > [!success]- Answer
> > The typical Linux host uses `bash -e {0}`, but the container uses its own `sh -e {0}`.
> > Dash reports status 127 when no external `[[` command is installed, while BusyBox ash behavior depends on its build.
> > Declare `shell: bash` and ensure bash is in the image, or write POSIX `[ ... ]`.
> > An Alpine image without bash makes `shell: bash` fail at `docker exec`.
> >
> > Follow-up: What does the log line starting with `shell:` show for each case?

> [!question] L7: Design the shell policy for an organization with hundreds of workflows across Linux, macOS, Windows and container jobs.
>
> > [!success]- Answer
> > Standardize on `defaults.run.shell: bash` in a reusable workflow or template, and require bash in every container image used for `run:` steps.
> > Cap inline `run:` size and send anything with logic to repository scripts under ShellCheck and bats, or to actions written in a real language.
> > Ban `BASH_ENV` and writes to `GITHUB_ENV` and `GITHUB_PATH` from untrusted values, enforce it with a linter over workflow YAML, and require untrusted event fields to enter through `env:`.
> > Pin the macOS bash version expectation (3.2.57 on the macOS 15 image) in the style guide.
> > The trade-off is a bash dependency and a lowest-common-denominator dialect against consistent failure semantics.
> >
> > Follow-up: How would you detect a workflow that overrides `shell:` with a format lacking `-e`?

> [!question] L7: Why is the parser's `NAME<<DELIM` form safer than `NAME=VALUE`, and when is it still unsafe?
>
> > [!success]- Answer
> > In the `<<` form the value runs until a line equal to the delimiter, so newlines in the value cannot start a new pair.
> > It is unsafe when the delimiter can occur in the value as a whole line: the parse ends there and the remainder is read as further pairs or an error.
> > A fixed delimiter such as `EOF` is therefore as attackable as `NAME=VALUE` for arbitrary data; the writer must pick a delimiter that occurs nowhere in the value, as `envfile-write.sh` does.
> > The docs' own advice is that for a completely arbitrary value, write it to a file instead.
> >
> > Follow-up: What is the failure mode if the delimiter is missing?

## Related

Prerequisites: [[Probes-and-Init-Containers]]

Next: [[Untrusted-Input-in-CI]]

See also: [[Dockerfile-Shell-and-Exec-Form]], [[Entrypoint-Script-Patterns]], [[Unofficial-Strict-Mode-Critique]], [[errexit-Semantics-and-Exceptions]], [[The-set-Builtin-and-Shell-Options]], [[Bash-Startup-Files-and-Modes]], [[BASH_ENV-and-ENV]], [[Dash-and-Bashisms]], [[Environment-Variables-and-Inheritance]], [[Exit-Status-and-Wait-Status]]

## Further reading

- actions/runner `ScriptHandler.cs` and `ScriptHandlerHelpers.cs` describe shell resolution, argument formats, and script-file writing.
- actions/runner `ProcessInvoker.cs` and .NET `Process.Unix.cs` trace the launch from the argument string to the Unix argument vector.
- actions/runner `FileCommandManager.cs`: the env-file parser, the `NODE_OPTIONS` block list and the summary size limit.
- GitHub docs, workflow syntax (`jobs.<job_id>.steps[*].shell`): the supported shells table and the exit-code behavior of each.
- GitHub docs, workflow commands: environment files, multi-line values, `add-mask` and `stop-commands`.
- POSIX.1-2024 XCU 2.9.2 and 2.15 (`set`): the pipeline exit-status table, `-e` and `pipefail`.
- bash-5.3 `shell.c`, `run_startup_files`: why `BASH_ENV` ignores `--norc` and `--noprofile`.
- Debian `dash` changelog 0.5.12-7: when `pipefail` entered dash.
- actions/runner-images Ubuntu and macOS READMEs: the shell versions a hosted job really gets.
- GitHub Security Lab, "Keeping your GitHub Actions and workflows secure Part 2: Untrusted input": the intermediate-environment-variable remediation.
