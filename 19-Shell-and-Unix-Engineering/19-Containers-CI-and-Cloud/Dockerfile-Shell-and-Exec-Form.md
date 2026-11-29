---
type: concept
track: [sde, distinguished, cloud-ai]
level:
status: solid
last_reviewed:
sources:
  - "https://docs.docker.com/reference/dockerfile/"
  - "https://docs.docker.com/reference/build-checks/json-args-recommended/"
  - "https://docs.docker.com/reference/cli/docker/container/stop/"
  - "https://raw.githubusercontent.com/docker/cli/master/docs/reference/run.md"
  - "https://raw.githubusercontent.com/moby/buildkit/master/frontend/dockerfile/parser/parser.go"
  - "https://raw.githubusercontent.com/moby/buildkit/master/frontend/dockerfile/parser/line_parsers.go"
  - "https://raw.githubusercontent.com/moby/buildkit/master/frontend/dockerfile/instructions/parse.go"
  - "https://raw.githubusercontent.com/moby/buildkit/master/frontend/dockerfile/dockerfile2llb/convert.go"
  - "https://raw.githubusercontent.com/opencontainers/runc/main/libcontainer/standard_init_linux.go"
  - "https://raw.githubusercontent.com/opencontainers/image-spec/main/config.md"
  - "https://raw.githubusercontent.com/kubernetes/website/main/content/en/docs/tasks/inject-data-application/define-command-argument-container.md"
  - "https://raw.githubusercontent.com/wiki/hadolint/hadolint/DL4006.md"
  - "https://pubs.opengroup.org/onlinepubs/9799919799/utilities/sh.html"
  - "https://pubs.opengroup.org/onlinepubs/9799919799/utilities/V3_chap02.html"
  - "https://man7.org/linux/man-pages/man2/execve.2.html"
  - "https://man7.org/linux/man-pages/man7/pid_namespaces.7.html"
  - "https://raw.githubusercontent.com/moby/buildkit/master/frontend/dockerfile/docs/reference.md"
  - "https://raw.githubusercontent.com/docker/cli/master/docs/reference/commandline/container_stop.md"
  - "https://git.kernel.org/pub/scm/utils/dash/dash.git/log/?qt=grep&q=pipefail"
  - "https://raw.githubusercontent.com/moby/moby/master/daemon/errors.go"
---

# Dockerfile Shell and Exec Form

> [!summary] Claim
> A Dockerfile instruction in shell form is exec form with `/bin/sh -c` silently prepended, so every difference between the two forms (signals, arguments, expansion, failure modes) is a consequence of whether one extra shell process sits between the container runtime and your program.

Part of [Containers, CI, and Cloud](README.md) in [Shell and Unix Engineering](../README.md).

## TL;DR

- Mechanism: the builder keeps an instruction as an argv array only if its text is a valid JSON array of strings (exec form); anything else becomes one string, and the builder prepends the stage's `SHELL` (default `["/bin/sh", "-c"]`), so the shell form `CMD echo hi` is stored in the image as `["/bin/sh","-c","echo hi"]`.
- Rule: use exec form for `ENTRYPOINT` and `CMD` so the program is PID 1 and receives `docker stop`'s `SIGTERM`; use shell form for `RUN`, where you want `&&`, pipes, and variables; if a shell form must run a long-lived program, end it with `exec`.
- Trap: a single-quoted array such as `CMD ['node', 'app.js']` is not JSON, so it silently becomes shell form and the shell then fails with "not found" (status 127) on a word starting with `[`; a shell-form `ENTRYPOINT` also swallows every `CMD` and `docker run` argument as `$0`, `$1`, ... of `sh -c`.
- Portability fact: the image config stores only argv arrays (OCI `Entrypoint` and `Cmd`), so "shell form" exists only in the Dockerfile; whether the shell runs your command in place or forks it depends on the shell and its version (BusyBox ash, zsh, ksh93, yash, and bash 5.1+ run the last command of a `-c` list in place; Debian's dash 0.5.12 and mksh fork it), so a base-image change can change signal behavior.
- When not to use it: exec form cannot expand `$VAR`, chain commands, or glob; when you need that at runtime, put the logic in an entrypoint script that ends in `exec "$@"` (see [[Entrypoint-Script-Patterns]]) instead of falling back to shell form, and never use shell form on an image with no `/bin/sh`.

## Mental model

```mermaid
flowchart TD
  A["Dockerfile text after the keyword"] --> B{"Valid JSON array<br/>of strings?"}
  B -->|"yes: exec form"| C["argv = the array, unchanged"]
  B -->|"no: shell form"| D["argv = SHELL + one string<br/>default: /bin/sh, -c, text"]
  C --> E["RUN: builder runs argv in a container<br/>CMD/ENTRYPOINT: stored in image config"]
  D --> E
  E --> F["docker run: argv = Entrypoint + Cmd<br/>(run arguments replace Cmd)"]
  F --> G["runc init: LookPath(argv0), then execve(2)"]
  G --> H{"argv0 is a shell?"}
  H -->|"no"| I["your program is PID 1<br/>docker stop SIGTERM reaches it"]
  H -->|"yes, runs it in place"| I
  H -->|"yes, forks it"| J["shell is PID 1, program is a child<br/>SIGTERM stops at the shell"]
```

The text after the keyword is classified once, at build time, by the JSON test (arrow `B`): a valid array is the argv, anything else gets the shell words prepended (`D`).
For `RUN` the builder executes the argv immediately; for `CMD` and `ENTRYPOINT` it only records the array in the image config (`E`), and nothing runs until `docker run` concatenates `Entrypoint` and `Cmd` (`F`).
At start-up the runtime resolves `argv[0]` and calls `execve(2)` with no shell of its own (`G`), so the only shell that ever exists is the one the shell form put there.
If that shell runs your command in place, the process tree is identical to exec form (`I`); if it forks, the shell stays as PID 1 and your program is its child, which is the situation `docker stop` handles badly (`J`).

## How it works

### Classification: the JSON test

BuildKit's Dockerfile parser maps each instruction to a line parser; `RUN`, `CMD`, `ENTRYPOINT`, and `SHELL` use `parseMaybeJSON`, and `HEALTHCHECK` reaches it through `parseHealthConfig` (moby/buildkit master `frontend/dockerfile/parser/parser.go`, the `dispatch` map, and `line_parsers.go`).
`parseMaybeJSON` calls `parseJSON`, which trims leading whitespace, requires the text to start with `[`, and runs `json.Unmarshal` into a `[]any` (moby/buildkit master `frontend/dockerfile/parser/line_parsers.go`, `parseJSON`).
Three outcomes follow.

| Input after the keyword | Outcome | Source |
|---|---|---|
| Valid JSON array of strings | exec form; the node carries the attribute `json: true` | `parseJSON` |
| JSON array with a non-string element, for example `[1, 2]` | hard parse error ("arrays must be comprised of strings only") | `parseMaybeJSON` returns `errDockerfileNotStringArray` |
| Anything else: single quotes, trailing comma, unclosed bracket, an unescaped backslash in a string, plain words | shell form; the whole text is kept as one string | `parseMaybeJSON` falls through to `node.Value = rest` |

The third row is the dangerous one, because it is silent: the Dockerfile reference warns that `RUN ["c:\windows\system32\tasklist.exe"]` "would otherwise be treated as shell form due to not being valid JSON, and fail in an unexpected way" (Dockerfile reference, "Shell and exec form", Backslashes).
`SHELL` is stricter: `parseShell` rejects a non-JSON argument with an error instead of falling back (moby/buildkit master `frontend/dockerfile/instructions/parse.go`, `parseShell`).
`ADD`, `COPY`, and `VOLUME` use a different function, `parseMaybeJSONToList`, which falls back to a whitespace-split list, not to a shell; the words "shell form" do not apply to them.

### Shell prefix

When the attribute `json` is absent, `parseShellDependentCommand` sets `PrependShell: !req.attributes["json"]` (`instructions/parse.go`).
At dispatch, `withShell` builds the final argv from the stage's image config: it clones `Config.Shell` if set, otherwise uses the OS default, and appends `strings.Join(args, " ")` as one element (moby/buildkit master `frontend/dockerfile/dockerfile2llb/convert.go`, `withShell`).
The default is `["/bin/sh", "-c"]` on Linux and `["cmd", "/S", "/C"]` on Windows (Dockerfile reference, `SHELL`).
`SHELL` therefore changes only the shell forms of `RUN`, `CMD`, and `ENTRYPOINT`; an exec form is never touched by it.
Because the stage's image config starts as the base image's config (`d.image = *img` when the stage's `FROM` is resolved), a `SHELL` set in a base image is inherited (moby/buildkit master `frontend/dockerfile/dockerfile2llb/convert.go`, as of 2026-11; read from source, not from a separate build).

`dispatchCmd` and `dispatchEntrypoint` store the result in `Config.Cmd` and `Config.Entrypoint`; `dispatchEntrypoint` also sets `Config.Cmd = nil` unless this stage set a `CMD` itself, which is the documented rule that "setting ENTRYPOINT will reset CMD" inherited from a base (Dockerfile reference, "Understand how CMD and ENTRYPOINT interact").
Both functions raise the lint `JSONArgsRecommended` for shell form only while `Config.Shell` is empty, so any `SHELL` instruction (or a base image that sets one) silences the warning without changing the behavior.

Measured on 2026-11-28 with Docker Engine 29.8.2 and BuildKit v0.33.1 (`docker build --output type=oci`, a `FROM scratch` image with only metadata instructions, so no container ran), the image configs were:

| Dockerfile | `Entrypoint` | `Cmd` |
|---|---|---|
| `ENTRYPOINT my-program start` and `CMD echo hello` | `["/bin/sh","-c","my-program start"]` | `["/bin/sh","-c","echo hello"]` |
| `ENTRYPOINT ["my-program", "start"]` and `CMD ["--flag", "x"]` | `["my-program","start"]` | `["--flag","x"]` |
| `CMD ['echo', 'hi']` | absent | `["/bin/sh","-c","['echo', 'hi']"]` |

Every config also carried `PATH=/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin` in `Env` although `FROM scratch` has none, which is the builder's default PATH and the reason bare names resolve in a `scratch` image.
The OCI image specification confirms the shape: `Entrypoint` and `Cmd` are "array of strings", and "if an `Entrypoint` value is not specified, then the first entry of the `Cmd` array SHOULD be interpreted as the executable to run" (OCI image-spec `config.md`, Config).
There is no field for "shell form", so Podman, Kubernetes, containerd, and every other consumer of the image see only argv arrays.

On Windows the default shell is `cmd /S /C`, and an exec form must double its backslashes because the array is JSON (Dockerfile reference, "Backslashes").
BuildKit also sets `ArgsEscaped = true` on `CMD` (a field the OCI image specification describes as used by Docker for Windows images to mark a pre-escaped single-element `Entrypoint` or `Cmd`), with a code comment calling it deprecated but kept for backward compatibility (BuildKit `convert.go`, `dispatchCmd`; OCI image-spec `config.md`).

### Dockerfile-level text processing

Two layers of text processing exist and the form decides which one you get.
The builder itself substitutes `ENV` and `ARG` variables only in a fixed instruction list (`ADD`, `COPY`, `ENV`, `EXPOSE`, `FROM`, `LABEL`, `STOPSIGNAL`, `USER`, `VOLUME`, `WORKDIR`, and `ONBUILD` combined with them); for `RUN`, `CMD`, and `ENTRYPOINT` "the variable substitution is handled by the command shell, not the builder", and "instructions using the exec form don't invoke a command shell automatically" (Dockerfile reference, "Environment replacement").
So `RUN ["echo", "$HOME"]` prints the five characters `$HOME`, and the documented workaround is to run a shell explicitly, `RUN ["sh", "-c", "echo $HOME"]`, at which point "it's the shell that's doing the environment variable substitution, not the builder" (Dockerfile reference, "Variable substitution").
The builder also joins lines before any shell sees them: a trailing escape character (backslash by default) continues an instruction, comment lines inside a continuation are removed ("The comment in the following example is removed before the shell executes the echo command"), and "escaping is not performed in a RUN command, except at the end of a line" (Dockerfile reference, "Format" and the `escape` directive).
The shell therefore receives one long line, so `set -e` semantics, `#` comments, and quoting across lines behave as they would in a single-line `sh -c` string.
A `RUN <<EOF` heredoc is the exception: its text is kept with newlines, evaluated by the default shell, and may start with a `#!` line to pick another interpreter (Dockerfile reference, "Here-Documents").

### From config to process: the runtime step

`docker run` composes the final argv as `Entrypoint` followed by `Cmd`; arguments given after the image name replace `Cmd` and are appended to `Entrypoint` (Docker run reference: "If the image also specifies an ENTRYPOINT then the CMD or COMMAND get appended as arguments to the ENTRYPOINT").
The Dockerfile reference tabulates the combinations; the cells below are its table with the parsed config from the measurement above.

| | No `ENTRYPOINT` | `ENTRYPOINT exec_entry p1_entry` (shell) | `ENTRYPOINT ["exec_entry", "p1_entry"]` (exec) |
|---|---|---|---|
| No `CMD` | error, not allowed | `/bin/sh -c exec_entry p1_entry` | `exec_entry p1_entry` |
| `CMD ["exec_cmd", "p1_cmd"]` | `exec_cmd p1_cmd` | `/bin/sh -c exec_entry p1_entry` | `exec_entry p1_entry exec_cmd p1_cmd` |
| `CMD exec_cmd p1_cmd` (shell) | `/bin/sh -c exec_cmd p1_cmd` | `/bin/sh -c exec_entry p1_entry` | `exec_entry p1_entry /bin/sh -c exec_cmd p1_cmd` |

The middle column does not "drop" `CMD` in the engine: the engine appends it, and `sh -c STRING a b c` assigns `a` to `$0` and `b`, `c` to `$1`, `$2` (POSIX.1-2024 XCU `sh`, option `-c`: the shell sets special parameter 0 from the command_name operand and the positional parameters in sequence from the remaining argument operands), and the string never mentions them.
The Dockerfile reference states the observable result: "The shell form of ENTRYPOINT ignores any CMD or docker run command line arguments."
The bottom-right cell is the other half of the trap: an exec-form `ENTRYPOINT` receives a shell-form `CMD` as the three arguments `/bin/sh`, `-c`, `exec_cmd p1_cmd`.
Kubernetes maps onto the same two arrays: its `command` field "corresponds to ENTRYPOINT, and the `args` field corresponds to CMD in some container runtimes", and it has no shell form at all (Kubernetes docs, "Define a Command and Arguments for a Container").

`docker run --entrypoint` replaces the array, and the Dockerfile reference notes that this "can only set the binary to exec (no sh -c will be used)", so an override is always exec form.
The runtime then starts the process.
In runc's container init, the function `Init` of `linuxStandardInit` calls `exec.LookPath(l.config.Args[0])` once the container's namespaces, mounts, and parent check are done and before it waits for the start signal, with the comment "Check for the arg before waiting to make sure it exists and it is returned as a create time error", and ends with `linux.Exec(name, l.config.Args, l.config.Env)`, a plain `execve(2)` with the image's environment (opencontainers/runc main `libcontainer/standard_init_linux.go`, `Init`).
No shell is involved at this step, which has three consequences that the lab reproduces with a small C stand-in (`rt exec`):

- A missing program is a create-time error, not a shell "not found": `docker run` reports exit status 127 for "contained command can't be found" and 126 for "can't be invoked" (Docker run reference, "Exit status").
- `execve(2)` fails with `ENOEXEC` when "an executable is not in a recognized format" (`execve(2)`, ERRORS), so an exec-form `ENTRYPOINT ["./start.sh"]` whose script has no `#!` line fails, while the shell form works, because POSIX requires the shell to retry: "If the execl() function fails due to an error equivalent to the [ENOEXEC] error ..., the shell shall execute a command equivalent to having a shell invoked with the command name as its first operand" (POSIX.1-2024 XCU 2.9.1.6, Non-built-in Utility Execution).
- A script whose `#!` line ends in a carriage return names the interpreter `/bin/sh\r`, which does not exist, so `execve` returns `ENOENT` for a file that plainly exists ("ENOENT: path or a script or ELF interpreter does not exist", `execve(2)`); the message "no such file or directory" then points at the script, not the interpreter.

### Where the signal goes

`docker stop` "will receive SIGTERM, and after a grace period, SIGKILL", with the first signal set by `STOPSIGNAL` and the grace period 10 seconds for Linux containers and 30 for Windows containers when nothing else is configured (docker container stop reference, as of 2026-11).
The signal goes to the container's main process, which is whatever `execve` started in the previous step.
Exec form makes that your program.
Shell form makes it `/bin/sh`, and the Dockerfile reference says so for `ENTRYPOINT`.
It "starts your ENTRYPOINT as a subcommand of /bin/sh -c, which does not pass signals".
It adds that "the executable will not be the container's PID 1, and will not receive Unix signals"

Whether the shell is really a separate parent depends on whether it runs the last command in place.
A shell that does so replaces itself through `execve(2)`, the same system call the runtime used, so the process the runtime started becomes your program and nothing is left in between; one that does not leaves itself waiting on a forked child.
POSIX does not require either behavior; it only says the string is interpreted "as if the string were the argument to the system() function" (POSIX.1-2024 XCU `sh`, command_string).
The lab's `sigprobe.sh` measures it from the outside: it starts `rt idle` through `SHELL -c`, sends `SIGTERM` to the pid it started, and asks `rt idle` whether it caught the signal and what its own pid and parent pid were.
Measured on 2026-11-28 on a macOS host (the lab's shells are the macOS and Homebrew builds listed):

| Shell | `-c 'app'` (one command) | `-c 'true-ish; app'` (two commands) |
|---|---|---|
| bash 3.2.57 (`/bin/bash`) | in place | forks, app never sees `SIGTERM` |
| bash 5.3.20 (Homebrew) | in place | in place |
| zsh 5.9 | in place | in place |
| ksh93u+ 2012-08-01 (`/bin/ksh`) | in place | in place |
| dash on macOS (`/bin/dash`, version not printed) | in place | in place |
| dash 0.5.13.5 (Homebrew) | in place | in place |

The shell matrix of this vault measured the two-command form on 2026-10: BusyBox ash 1.37.0, zsh, ksh93, yash, and bash 5.1 and later run the last command in place; Debian's dash 0.5.12, mksh, posh, and bash 4.4 and older fork it.
The Dockerfile reference's own example, an Ubuntu image running `ENTRYPOINT top -b`, shows `/bin/sh -c top -b --ignored-param2` as PID 1 (the run argument is there only as the shell's `$0`) with `top -b` as PID 6 and a `docker stop` that takes 10.19 s (as printed in the reference; not reproduced here), so at least some `sh` builds fork even a single command.
The consequence is operational: the same Dockerfile can pass signals on an Alpine base and swallow them on a Debian base, so do not rely on the shell's optimization; write `exec` yourself.

What a forked shell does with the signal is a separate question that belongs to the kernel and to [[PID-1-and-Signal-Forwarding]].
In short, a process that is PID 1 of its namespace only receives signals for which it has a handler: "Only signals for which the 'init' process has established a signal handler can be sent to the 'init' process by other members of the PID namespace", and from an ancestor namespace likewise, except that `SIGKILL` and `SIGSTOP` "are forcibly delivered" (`pid_namespaces(7)`).
`docker stop` runs from the daemon in an ancestor namespace, so a shell as PID 1 with no `SIGTERM` handler drops the signal, and the daemon waits out the grace period and then sends `SIGKILL`.
The lab runs outside a PID namespace, where a forking shell dies from the default action instead; the part it measures, that the application never receives the signal, is the same in both cases.

### Failure of the build step

A shell form string is run with `sh -c STRING` and nothing else, so it has no `errexit` and no `pipefail`.
`RUN false; echo ok` succeeds because the last command's status is the shell's status ("The exit status of a sequential AND-OR list shall be the exit status of the last pipeline in the AND-OR list that is executed", POSIX.1-2024 XCU 2.9.3.2, Sequential AND-OR Lists), and `RUN curl -f $URL | tar x` succeeds when `curl` fails because a pipeline's status is the last command's unless `pipefail` is on (POSIX.1-2024 XCU 2.9.2, Pipelines, Exit Status, which now specifies the `pipefail` option).
The fix is a `SHELL` line that changes the arguments of the shell, `SHELL ["/bin/bash", "-o", "pipefail", "-c"]`, or on BusyBox `SHELL ["/bin/ash", "-eo", "pipefail", "-c"]` (Hadolint wiki DL4006, which cites Docker's pipe guidance).
A shell without the option fails the build at that point instead of silently ignoring the request: the lab measured macOS `/bin/dash` answering `Illegal option -o pipefail` with status 2, while Homebrew's dash 0.5.13.5 accepts it and returns 1 for `false | cat`.

## Numbers and limits

| Quantity | Value | Source and date |
|---|---|---|
| Default shell for shell form, Linux / Windows | `["/bin/sh", "-c"]` / `["cmd", "/S", "/C"]` | Dockerfile reference, `SHELL` (as of 2026-11) |
| `docker stop` grace period before `SIGKILL`, Linux / Windows | 10 s / 30 s | docker container stop reference (as of 2026-11) |
| `docker stop` time with shell-form `ENTRYPOINT top -b` | 10.19 s, versus 0.20 s with `exec top -b` | Dockerfile reference, ENTRYPOINT examples; printed there, not reproduced here |
| `docker run` exit status: engine error / cannot invoke / not found | 125 / 126 / 127 | Docker run reference, "Exit status" (as of 2026-11) |
| Shell exit status: not found / found but not executable | 127 / 126 | POSIX.1-2024 XCU 2.8.2 |
| Largest single argv string on Linux | 32 pages = 131072 bytes with 4 KiB pages (`MAX_ARG_STRLEN`) | `execve(2)`; arithmetic mine, not exercised here; one shell-form string is one such argument |
| Default `PATH` the builder adds to an image config | `/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin` | measured 2026-11-28, Docker Engine 29.8.2, BuildKit v0.33.1; added by `system.DefaultPathEnv` in BuildKit `convert.go` |
| `sh -c` words after the script | first is `$0`, rest are `$1`, `$2`, ... | POSIX.1-2024 XCU `sh`; lab test "shell form ENTRYPOINT ignores CMD" |
| Process-tree shape per launch mode | exec form and `exec` prefix: app pid equals launched pid; shell form: shell-dependent | lab `sigprobe.sh`, table above, 2026-11-28 |
| Image config fields that hold the command | `Entrypoint`, `Cmd` (both arrays of strings); `Shell` set by `SHELL` | OCI image-spec `config.md`; BuildKit `convert.go` |

## Portability

The lab's `LAB_SHELL` plays `/bin/sh` for the shell form, so these rows describe the shell a base image ships as `sh`.
Cells marked "lab" are asserted by the lab on the shell named; cells marked "matrix" come from the vault's earlier matrix measurements; "spec" cells are what POSIX.1-2024 requires.
A dash means this job could not run that shell and does not guess.
The lab cells were run on bash 3.2.57, bash 5.3.20, zsh 5.9, and ksh93u+ 2012 in the first full run; later edits were re-run under bash 5.3.20 and macOS `/bin/dash` only.

| Shell | Runs last command of `-c 'a; b'` in place | `-c 'cmd' x y`: x is `$0` | Retries a no-`#!` script as a shell script (ENOEXEC) | `set -o pipefail` |
|---|---|---|---|---|
| POSIX `sh` | unspecified (spec, `sh` command_string) | yes (spec) | yes (spec, 2.9.1.6) | specified (spec, 2.9.2) |
| macOS bash 3.2.57 (`/bin/sh`, POSIX mode) | no (lab on `/bin/bash`; hand run of `sigprobe.sh` with `/bin/sh`, 2026-11) | yes (lab) | yes (lab) | yes (hand run: `false \| cat` is 1) |
| bash 5.3.20 | yes (lab) | yes (lab) | yes (lab) | yes (hand run) |
| bash 5.1 and later / 4.4 and earlier | yes / no (matrix) | yes (spec) | yes (spec) | - |
| zsh 5.9, native | yes (lab) | yes (lab) | yes (lab) | yes (hand run) |
| zsh `--emulate sh` | yes (matrix) | yes (spec) | yes (spec) | accepts the option; `false \| cat` is 1 (hand run, not in lab) |
| dash 0.5.12 (Debian) | no (matrix) | yes (spec) | yes (spec) | no (dash git log: "jobs: Implement pipefail option" is dated 2024-04-05, after the 0.5.12 release, and first shipped in 0.5.13; macOS `/bin/dash` likewise answers `Illegal option` in a hand run) |
| dash 0.5.13.5 (Homebrew) | yes (hand run of `sigprobe.sh`; the lab accepts either answer for dash) | yes (spec) | yes (spec) | yes (hand run) |
| ksh93u+ 2012 (macOS `/bin/ksh`) | yes (lab) | yes (lab) | yes (lab) | yes (hand run) |
| ksh93u+m 1.0.10 | yes (matrix) | yes (spec) | yes (spec) | - |
| mksh | no (matrix) | yes (spec) | yes (spec) | - |
| yash | yes (matrix) | yes (spec) | yes (spec) | - |
| posh | no (matrix) | yes (spec) | yes (spec) | - |
| BusyBox ash 1.37.0 | yes (matrix) | yes (spec) | yes (spec) | - (the Hadolint wiki recommends `ash -eo pipefail`) |

Utilities (GNU, BSD and macOS, BusyBox, uutils) do not matter for this note: the lab's probes are a C program and the shell itself, and no `awk`, `sed`, `grep`, or `sort` behavior is asserted.
Across container engines the form is not portable at all, only the argv arrays are: Docker and BuildKit decide shell versus exec at build time, and every later consumer, from the engine to Kubernetes `command` and `args`, receives only arrays.

## Worked example

The [lab](../labs/19-dockerfile-shell-and-exec-form/) reproduces both forms without a container engine: shell form is `SHELL -c STRING` (what `run_lab_c` is), exec form is `rt exec ARGV...` (a C stand-in for runc's `LookPath` plus `execve`).
Simplified excerpt of the exec step in `rt.c`:

```c
static int do_exec(char **argv) {
  char path[4096];
  int err = lookpath(argv[0], path, sizeof path);
  if (err == 0) {
    execve(path, argv, environ);
    err = errno;
  }
  printf("exec failed: %s\n", errname(err));
  return err == ENOENT ? 127 : 126;
}
```

Simplified excerpt of `sigprobe.sh`, which launches the app in each mode, sends `SIGTERM` to the pid it started, and prints what `rt idle` reports:

```sh
case $mode in
  exec) "$rt" idle "$out" & ;;
  shell) "$@" -c "'$rt' idle '$out'" & ;;
  shell-list) "$@" -c "'$rt' argv warmup >/dev/null; '$rt' idle '$out'" & ;;
  shell-exec) "$@" -c "exec '$rt' idle '$out'" & ;;
esac
launched=$!
# ... wait for rt idle to publish "PID PPID", then:
kill -TERM "$launched"
sleep 1
```

Argument handling, from the first two tests (a directory holding `a.txt`, `HOME=/home/lab` for the shell form):

```text
exec form   ["rt","argv","a  b","$HOME","*",""]    ->  4 args: <a  b> <$HOME> <*> <>
shell form  rt argv 'a  b' $HOME * ''              ->  4 args: <a  b> </home/lab> <a.txt> <>
```

The same command text means different things: the shell form was re-parsed (variable, glob), the exec form was not.
Failure modes of the exec step, from the lab's third group of tests:

```text
rt exec no-such-program-xyz        ->  exec failed: ENOENT      (status 127; shell form: status 127)
rt exec ./plain  (mode 644)        ->  exec failed: EACCES      (status 126; shell form: status 126)
rt exec ./noshebang (mode 755)     ->  exec failed: ENOEXEC     (status 126; shell form runs it: ran-as-script)
rt exec ./crlf  ("#!/bin/sh\r")    ->  exec failed: ENOENT      (status 127; shell form: nonzero)
```

`sigprobe.sh` output, measured with bash 5.3.20 as the shell (a macOS host; the integrator's matrix replaces this with each shell's own result):

```text
mode exec        app_is_launched_pid=yes  app_parent_is_launched_pid=no   app_got_term=yes
mode shell-exec  app_is_launched_pid=yes  app_parent_is_launched_pid=no   app_got_term=yes
mode shell       app_is_launched_pid=yes  app_parent_is_launched_pid=no   app_got_term=yes
mode shell-list  app_is_launched_pid=yes  app_parent_is_launched_pid=no   app_got_term=yes
```

With `/bin/bash` (3.2.57) the `shell-list` line instead reads `app_is_launched_pid=no`, `app_parent_is_launched_pid=yes`, `app_got_term=no`: the shell forked the app and the signal stopped at the shell.
Lab results (`bats --tap`, two shells, 2026-11-28):

```text
1..16
ok 1 exec form hands the program exactly the JSON array, with no expansion
ok 2 shell form is re-parsed by the shell: quotes, variables, and globs are processed
ok 3 shell form with an unquoted multi-word variable is field split, exec form is not
ok 4 a single-quoted array is not JSON, so the builder keeps it as shell text and sh cannot run it
ok 5 exec form of a missing program fails with ENOENT, shell form with status 127
ok 6 exec form of a file without the execute bit fails with EACCES, shell form with status 126
ok 7 exec form of a script with no shebang fails with ENOEXEC, shell form falls back to running it
ok 8 a shebang line ending in CR makes an existing script fail with ENOENT in exec form
ok 9 shell form ENTRYPOINT ignores CMD and run arguments: they become $0, $1, and $2 of sh -c
ok 10 the exec idiom exec "$@" passes run arguments through with no re-parsing
ok 11 shell form has no errexit: an early failure is masked by a later command
ok 12 a pipeline in shell form reports only the last command unless pipefail is on
ok 13 exec form: the app is the launched process and receives SIGTERM
ok 14 shell form with the exec prefix: the app replaces the shell and receives SIGTERM
ok 15 shell form, one command: the app gets SIGTERM exactly when the shell ran it in place
ok 16 shell form, two commands: whether the last runs in place depends on the shell and its version
```

All 16 tests passed under Homebrew bash 5.3.20 and macOS `/bin/dash` in the capture above, and in an earlier run under `/bin/bash` 3.2.57, `/bin/zsh` 5.9, and `/bin/ksh` (dash then failed only the two-command test, which was rewritten to accept dash's version-dependent behavior).
After that, test 9 was reworded and re-run together with test 10 under bash 5.3.20 only; the other shells were not re-run on the final file.

## Pitfalls

> [!warning] Shell-form ENTRYPOINT or CMD: the signal stops at the shell
> Trigger: `ENTRYPOINT my-server --port 80` or `CMD ./run.sh && ./app` on a base whose `sh` forks the last command.
> Symptom: `docker stop` takes the full 10 s and ends with `SIGKILL`, no graceful shutdown, and exit status 137 (128 plus signal 9); the Dockerfile reference shows 10.19 s for this case and 0.20 s with `exec`.
> Fix: exec form (`ENTRYPOINT ["my-server", "--port", "80"]`), or in shell form `ENTRYPOINT exec my-server --port 80` and `CMD ./run.sh && exec ./app`; BuildKit flags the unsafe forms as `JSONArgsRecommended`.

> [!warning] A single-quoted array is not JSON
> Trigger: `CMD ['node', 'server.js']`, a trailing comma, a missing quote, or `RUN ["c:\windows\tool.exe"]`.
> Symptom: no error at build time (only the `JSONArgsRecommended` warning); the image config holds `["/bin/sh","-c","['node', 'server.js']"]` (measured), and at run time the shell reports a not-found error on a word starting with `[` and the container exits 127.
> Fix: double quotes, no trailing comma, doubled backslashes; set `# check=error=true` at the top of the Dockerfile so the lint warning fails the build (Dockerfile reference, `check` directive) and the fallback cannot go unnoticed.

> [!warning] Shell-form ENTRYPOINT swallows CMD and run arguments
> Trigger: `ENTRYPOINT my-tool` with `CMD ["--help"]`, or `docker run image --verbose`.
> Symptom: the arguments are ignored without any message because they arrive as `$0`, `$1` of `sh -c 'my-tool'` (lab test 9).
> Fix: exec form for `ENTRYPOINT`; if a shell is needed, `ENTRYPOINT ["sh", "-c", "exec my-tool \"$@\"", "--"]`, where the trailing `--` becomes `$0` and the run arguments become `"$@"`.

> [!warning] Exec-form ENTRYPOINT with shell-form CMD
> Trigger: `ENTRYPOINT ["echo", "a"]` with `CMD echo b`.
> Symptom: the program receives `/bin/sh`, `-c`, `echo b` as three arguments and prints `a /bin/sh -c echo b` (Dockerfile reference table, bottom-right cell).
> Fix: use exec form for both, or make `CMD` carry only the arguments.

> [!warning] Expecting expansion in exec form
> Trigger: `CMD ["echo", "$HOME"]`, `RUN ["mkdir", "-p", "$DIR"]`, or `CMD ["app", "--port=$PORT"]`.
> Symptom: the program receives the literal text `$HOME`, creates a directory named `$DIR`, or fails to parse `--port=$PORT` (lab test 1).
> Fix: do the expansion in an entrypoint script (`exec app --port="$PORT"`, see [[Entrypoint-Script-Patterns]]) or wrap explicitly, `["sh", "-c", "exec app --port=\"$PORT\""]`.

> [!warning] Pipelines and lists hide build failures
> Trigger: `RUN wget -O - https://example.invalid/pkg | tar x` or `RUN step1; step2`.
> Symptom: the layer is created although `wget` or `step1` failed, because the status is the last command's (POSIX.1-2024 XCU 2.9.3.2, 2.9.2; lab tests 11 and 12); Hadolint reports it as DL4006.
> Fix: `SHELL ["/bin/bash", "-o", "pipefail", "-c"]` plus `&&` chains or a `RUN <<EOF` heredoc whose first line is `set -e`; on dash-based images install bash first, because a shell without the option fails the build with an illegal-option error.

> [!warning] A script without a valid shebang, or with CRLF line endings
> Trigger: `ENTRYPOINT ["./entrypoint.sh"]` where the script lacks `#!`, or was checked out on Windows with `\r\n` endings.
> Symptom: `exec format error` for the first case (the same script works in shell form, which is why it "worked before"), and "no such file or directory" for a file that exists in the second, because the interpreter is `/bin/sh\r` (lab tests 7 and 8; `execve(2)`).
> Fix: a `#!/bin/sh` first line, LF endings enforced by `.gitattributes` or `dos2unix` at build time, and the exec bit set before `COPY`.

> [!warning] Shell form on an image with no shell
> Trigger: `FROM scratch` or a distroless base with `CMD ./app` or `RUN mkdir /data`.
> Symptom: the config says `/bin/sh -c ...` (measured on a `scratch` image), and the runtime's lookup of `/bin/sh` fails, so `docker run` exits 127 before your program starts: runc's `exec.LookPath("/bin/sh")` fails with a "no such file or directory" or "executable file not found" error, and the Docker daemon's `isInvalidCommand` maps both texts to exit status 127 in `setExitCodeFromError` (moby/moby master `daemon/errors.go`, as of 2026-11); the exact message differs by runtime and was not captured here, and no container was run.
> Fix: exec form with the absolute path of a static binary, and do build-time shell work in an earlier stage.

> [!warning] SHELL silences the lint, not the behavior
> Trigger: a `SHELL ["/bin/bash", "-c"]` line near the top of the Dockerfile, then `ENTRYPOINT ./start`.
> Symptom: `JSONArgsRecommended` stops firing for the whole stage (`convert.go` checks `len(d.image.Config.Shell) == 0`), yet `ENTRYPOINT ./start` is still `/bin/bash -c ./start`, with the same signal problem.
> Fix: treat the lint as an error and fix shell-form `ENTRYPOINT` and `CMD` explicitly, independent of `SHELL`.

## Security and robustness

- The shell form needs `/bin/sh` (or your `SHELL`) in the final image; shipping a shell in a production image gives an attacker who gets code execution a ready interpreter, which is a reason to prefer exec form on minimal bases and to run build-time shell work in a builder stage.
- Expansion in shell form is shell expansion at run time, with word splitting and globbing: `CMD curl $URL` with `URL="http://x -o /etc/passwd"` becomes extra arguments, not extra commands (see [[Argument-Injection-and-Double-Dash]]); quote every expansion and prefer an entrypoint script you can review.
- A shell form string is one argv element of the shell process and is stored in the image config in clear text (the measured configs above contain the command text); never put credentials in `RUN`, `CMD`, or `ENTRYPOINT` text, and use `RUN --mount=type=secret` for build-time secrets (Dockerfile reference, `RUN --mount`; see [[Secrets-in-argv-env-and-History]]).
- The execve step is a security boundary of the runtime itself: runc closes every descriptor it does not pass on before the final `Exec` call because "the execve target could use internal runc fds as the execve path, potentially giving access to binary files from the host", citing CVE-2024-21626 in the source comment (runc `standard_init_linux.go`); this is another reason to keep exec form as short a path as possible and to keep the runtime patched.
- Failure handling should be explicit: end a shell-form `ENTRYPOINT` with `exec`, set `pipefail` through `SHELL`, treat `JSONArgsRecommended` as an error, and keep health checks in the form you can reason about (`HEALTHCHECK CMD` also has both forms, and its exit codes are 0 healthy, 1 unhealthy, and 2 reserved; Dockerfile reference).
- Validate that the program is PID 1 in CI: start the image, `docker exec` into it, and assert that PID 1's command is your program, then run `docker stop` with a timeout and assert it exits well under the grace period; this catches the base-image change that moves a shell from "in place" to "forks".

## The principal's view

The decision is not "which form is nicer" but "who is PID 1 and who owns signal handling and argument parsing".
Default to exec form for every `ENTRYPOINT` and `CMD`, because it makes the process tree equal to what the Dockerfile says and removes a shell whose behavior depends on the base image and its version.
Put every piece of logic that needs a shell (environment defaults, waiting, migrations, argument rewriting) into one reviewed entrypoint script that ends in `exec "$@"`, which keeps exec form at the boundary and shell power inside a file that can be linted and tested ([[Entrypoint-Script-Patterns]], [[Waiting-for-Dependencies]]); the cost is one more file and the discipline that the script is itself a PID 1 candidate, so `exec` must be the last word.
Keep shell form for `RUN`, where there is no signal problem and `&&` chains, heredocs, and `pipefail` through `SHELL` are the right tools; the cost is that `RUN` bodies grow into scripts, and past roughly a screen of shell the right move is a script copied in and run in exec form, or a build tool, not a longer string.
When the program does not handle `SIGTERM` as PID 1 (no handler means the kernel ignores it) or leaks zombies, the form is not the problem: add an init such as `docker run --init` or tini ([[tini-and-dumb-init]]) rather than a shell wrapper.
Enforce the policy mechanically: fail the build on `JSONArgsRecommended`, run Hadolint, and add the "PID 1 is my program and `docker stop` is fast" check from the previous section.
Use another tool when the orchestrator owns the command: Kubernetes `command` and `args` have no shell form, so put `["sh", "-c", ...]` there only deliberately, and reach for a compiled launcher or an init system when you need supervision, not a clever `sh -c`.

## Interview questions

> [!question] L5: What is the difference between `CMD ["nginx", "-g", "daemon off;"]` and `CMD nginx -g "daemon off;"`?
>
> > [!success]- Answer
> > The first is exec form: the JSON array becomes the image's `Cmd` unchanged, and the runtime executes `nginx` directly.
> > The second is shell form: the builder stores `["/bin/sh","-c","nginx -g \"daemon off;\""]`, so a shell is PID 1 unless it runs `nginx` in place.
> > The shell parses the quotes, which exec form never does.
> >
> > Follow-up: Which one receives `SIGTERM` from `docker stop` on a base whose `sh` forks the command, as in the Dockerfile reference's Ubuntu `top -b` example?
> > Only the first.

> [!question] L5: Why does `RUN ["echo", "$HOME"]` print `$HOME`?
>
> > [!success]- Answer
> > Exec form invokes no shell, and the builder substitutes variables only in a fixed list of instructions that excludes `RUN`.
> > Variable substitution for `RUN`, `CMD`, and `ENTRYPOINT` is done by the shell, and there is none.
> > Use `RUN ["sh", "-c", "echo $HOME"]` or shell form.
> >
> > Follow-up: With `ENV X=1` set, does `RUN ["sh", "-c", "echo $X"]` print 1?
> > Yes, because `ENV` values are in the process environment and the explicit shell expands them.

> [!question] L5: Predict the output: for `ENTRYPOINT ["echo", "a"]` followed by `CMD echo b`, what does `docker run img` print?
>
> > [!success]- Answer
> > The config is `Entrypoint ["echo","a"]` and `Cmd ["/bin/sh","-c","echo b"]`, so the argv is `echo a /bin/sh -c "echo b"`.
> > It prints `a /bin/sh -c echo b`, matching the bottom-right cell of the Dockerfile reference table.
> >
> > Follow-up: How do you make it print `b` after `a`?
> > Use `CMD ["b"]` so that `Cmd` holds only arguments.

> [!question] L6: Debug this script: `CMD ['python', 'app.py']` builds fine but the container exits at once with status 127, so why?
>
> > [!success]- Answer
> > Single quotes are not valid JSON, so the builder's `parseMaybeJSON` falls back to shell form and stores `["/bin/sh","-c","['python', 'app.py']"]` (measured).
> > The shell sees a command word starting with `[` that is not a command, and reports not found with status 127.
> > Only the `JSONArgsRecommended` warning appeared at build time.
> >
> > Follow-up: Which other mistakes cause the same silent fallback?
> > A trailing comma, an unclosed bracket, a leading non-`[` character, and unescaped backslashes inside a string; a non-string element is a hard error instead.

> [!question] L6: Explain why a shell-form `ENTRYPOINT` ignores `docker run image --verbose`.
>
> > [!success]- Answer
> > The engine appends `--verbose` to `Entrypoint`, giving `/bin/sh -c "my-tool" --verbose`.
> > POSIX `sh -c STRING a b` treats the first operand after the string as `$0` and the rest as positional parameters, and the string never references them.
> > So the argument is delivered to the shell but not to the program.
> >
> > Follow-up: Show an exec-form `ENTRYPOINT` that still runs a shell snippet and forwards arguments.
> > `ENTRYPOINT ["sh", "-c", "exec my-tool \"$@\"", "--"]`.

> [!question] L6: Why did the line `RUN gen-manifest | tee /out/manifest.json` commit a truncated manifest although `gen-manifest` failed, and what is the minimal fix?
>
> > [!success]- Answer
> > A pipeline's exit status is the status of its last command unless `pipefail` is set (POSIX.1-2024 XCU 2.9.2), and `RUN` shell form uses `sh -c` without it.
> > `tee` exited 0 after copying whatever `gen-manifest` wrote before it failed, so the layer was committed.
> > The minimal fix is `SHELL ["/bin/bash", "-o", "pipefail", "-c"]` before the line (Hadolint DL4006), or write to a file and test the first command's status in a separate step joined by `&&`.
> >
> > Follow-up: What breaks if the base image's `sh` is dash?
> > Some dash builds reject `-o pipefail` (macOS `/bin/dash` printed `Illegal option -o pipefail`), so install bash or use a base whose shell supports it.

> [!question] L6: Why can an exec-form `ENTRYPOINT ["./start.sh"]` fail with "exec format error" when `ENTRYPOINT ./start.sh` works?
>
> > [!success]- Answer
> > The runtime calls `execve(2)` directly, which fails with `ENOEXEC` for a file with no `#!` line and no recognized binary format.
> > POSIX requires a shell that gets `ENOEXEC` from `execl` to run the file as a shell script, so shell form masks the missing shebang.
> > The fix is a first line `#!/bin/sh` (and LF line endings, since `#!/bin/sh\r` fails with `ENOENT` instead).
> >
> > Follow-up: Which exit status does `docker run` report for these?
> > 126 for "cannot be invoked" and 127 for "not found", per the run reference; the exact mapping of `ENOEXEC` was not captured here.

> [!question] L7+: how do you diagnose a service that handles `SIGTERM` correctly by hand but makes `docker stop` take 10 seconds?
>
> > [!success]- Answer
> > First check PID 1 with `docker exec CONTAINER ps -o pid,args`: if it is `/bin/sh -c ...` the form is the cause.
> > A shell that forked the app receives `SIGTERM` as PID 1 and, with no handler, the kernel discards signals sent from outside the namespace (`pid_namespaces(7)`), so the app never hears it and the daemon sends `SIGKILL` after the grace period.
> > Fix with exec form or `exec` in the shell string, then rerun `docker stop` and confirm it returns in well under the grace period.
> > If PID 1 is the app and it still ignores `SIGTERM`, it has no handler and PID 1 gets no default action, so the fix is a handler or an init (`--init`, tini), see [[PID-1-and-Signal-Forwarding]].
> >
> > Follow-up: Why might the problem appear only after a base image upgrade?
> > Because whether the shell runs the last command in place is shell and version specific (Debian dash 0.5.12 forks it, BusyBox ash and bash 5.1+ do not), so a bump from Alpine to Debian or from bash 4 to 5 changes the process tree.

> [!question] L7+: Design the policy for a company with 400 Dockerfiles: when is shell form allowed?
>
> > [!success]- Answer
> > `RUN` may use shell form, with a `SHELL` line that sets `pipefail` (and `-e` where the base supports it) so failures cannot hide, enforced by Hadolint DL4006.
> > `CMD` and `ENTRYPOINT` must be exec form, enforced by failing the build on `JSONArgsRecommended`, because the lint also catches the single-quote fallback and is silenced by `SHELL`, so run it as a build check, not only by eye.
> > Logic that needs a shell lives in one tested entrypoint script ending in `exec "$@"`, and CI asserts "PID 1 is the intended program" and a bounded `docker stop` time.
> > Exceptions need a reviewed reason such as a deliberately interpreted pipeline with `exec` at the end.
> >
> > Follow-up: What do you do about base images that ship no shell?
> > Use exec form with absolute paths and move all shell work into builder stages.

> [!question] L7+: Why do Kubernetes manifests not have a shell form, and what is the closest equivalent of `CMD` and `ENTRYPOINT`?
>
> > [!success]- Answer
> > The pod spec is an API object whose `command` and `args` are string arrays, and the OCI image config likewise stores arrays; shell form is purely a Dockerfile builder convenience.
> > `command` replaces `Entrypoint` and `args` replaces `Cmd` ("corresponds to ... in some container runtimes", Kubernetes docs).
> > A shell is used only when the manifest says so explicitly, `command: ["sh", "-c", "..."]`, with the same signal consequences.
> >
> > Follow-up: What happens if a manifest sets `args` but not `command`?
> > The image's `Entrypoint` is kept and the new arguments replace `Cmd` ("If you define args, but do not define a command, the default command is used with your new arguments").

## Related

Prerequisites: [[Processes-fork-exec-and-wait]], [[Exit-Status-and-Wait-Status]], [[Quoting-Backslash-Single-and-Double]], [[Program-Startup-argv-envp-and-ARG_MAX]]

Next: [[PID-1-and-Signal-Forwarding]]

See also: [[Entrypoint-Script-Patterns]], [[tini-and-dumb-init]], [[Waiting-for-Dependencies]], [[Probes-and-Init-Containers]], [[pipefail-and-PIPESTATUS]], [[errexit-Semantics-and-Exceptions]], [[eval-and-sh-c]], [[env-and-Shebang-Tricks]], [[Secrets-in-argv-env-and-History]], [[Argument-Injection-and-Double-Dash]]

## Further reading

- Dockerfile reference, "Shell and exec form", `ENTRYPOINT`, `SHELL`, `HEALTHCHECK` (https://docs.docker.com/reference/dockerfile/): the normative text for forms, the CMD and ENTRYPOINT table, and the `docker stop` examples.
- Build check `JSONArgsRecommended` (https://docs.docker.com/reference/build-checks/json-args-recommended/): the lint that flags shell-form `ENTRYPOINT` and `CMD`.
- `docker container stop` reference (https://docs.docker.com/reference/cli/docker/container/stop/): signal and grace period defaults.
- BuildKit `frontend/dockerfile/parser/line_parsers.go` (`parseMaybeJSON`) and `dockerfile2llb/convert.go` (`withShell`) (https://github.com/moby/buildkit/tree/master/frontend/dockerfile): the exact JSON test and shell prefix.
- runc `libcontainer/standard_init_linux.go` (https://github.com/opencontainers/runc/blob/main/libcontainer/standard_init_linux.go): where `LookPath` and the final `execve` happen.
- OCI image-spec `config.md` (https://github.com/opencontainers/image-spec/blob/main/config.md): the `Entrypoint` and `Cmd` array definitions that make shell form a build-time convention.
- POSIX.1-2024 `sh` and XCU 2.8.2, 2.9.1.6, 2.9.2, 2.9.3.2 (https://pubs.opengroup.org/onlinepubs/9799919799/): `-c` operand rules, exit status 126 and 127, the ENOEXEC retry, `pipefail`, and the exit status of a sequential list.
- `execve(2)` and `pid_namespaces(7)` (https://man7.org/linux/man-pages/man2/execve.2.html, https://man7.org/linux/man-pages/man7/pid_namespaces.7.html): error codes, argument limits, and why PID 1 drops signals.
- Hadolint DL4006 (https://github.com/hadolint/hadolint/wiki/DL4006): the `pipefail` `SHELL` recipe for `RUN`.
