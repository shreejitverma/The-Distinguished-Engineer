---
type: concept
track: [sde, distinguished, cloud-ai]
level:
status: solid
last_reviewed:
sources:
  - "https://pubs.opengroup.org/onlinepubs/9799919799/utilities/V3_chap02.html"
  - "https://pubs.opengroup.org/onlinepubs/9799919799/utilities/wait.html"
  - "https://raw.githubusercontent.com/moby/buildkit/master/frontend/dockerfile/docs/reference.md"
  - "https://raw.githubusercontent.com/docker/cli/master/docs/reference/commandline/container_stop.md"
  - "https://raw.githubusercontent.com/kubernetes/website/main/content/en/docs/tasks/inject-data-application/define-command-argument-container.md"
  - "https://raw.githubusercontent.com/kubernetes/website/main/content/en/docs/concepts/workloads/pods/pod-lifecycle.md"
  - "https://raw.githubusercontent.com/docker-library/postgres/master/docker-entrypoint.sh"
  - "https://raw.githubusercontent.com/redis/docker-library-redis/master/docker-entrypoint.sh"
  - "https://raw.githubusercontent.com/nginx/docker-nginx/master/entrypoint/docker-entrypoint.sh"
  - "https://raw.githubusercontent.com/nginx/docker-nginx/master/entrypoint/20-envsubst-on-templates.sh"
  - "https://raw.githubusercontent.com/tianon/gosu/master/README.md"
  - "https://raw.githubusercontent.com/opencontainers/runc/main/libcontainer/standard_init_linux.go"
  - "https://raw.githubusercontent.com/torvalds/linux/master/fs/binfmt_script.c"
  - "https://raw.githubusercontent.com/torvalds/linux/master/include/uapi/linux/binfmts.h"
  - "https://man7.org/linux/man-pages/man2/execve.2.html"
  - "https://man7.org/linux/man-pages/man1/setpriv.1.html"
  - "https://man7.org/linux/man-pages/man5/proc_pid_environ.5.html"
  - "https://mirrors.kernel.org/gnu/bash/bash-5.3.tar.gz"
  - "https://git.kernel.org/pub/scm/utils/dash/dash.git/plain/src/exec.c"
  - "https://git.kernel.org/pub/scm/utils/dash/dash.git/plain/src/eval.c"
  - "https://magicant.github.io/yash/doc/_exec.html"
  - "https://services.nvd.nist.gov/rest/json/cves/2.0?cveId=CVE-2016-2779"
  - "https://services.nvd.nist.gov/rest/json/cves/2.0?cveId=CVE-2024-21626"
---

# Entrypoint Script Patterns

> [!summary] Claim
> A container entrypoint script should normalize its arguments, resolve configuration, do idempotent first-start work, and then `exec "$@"`, so that the service rather than the shell is the process that receives signals and owns the exit status; keep a shell alive around the service only when something must run after it, and then forward signals by hand.

Part of [Containers, CI, and Cloud](README.md) in [Shell and Unix Engineering](../README.md).

## TL;DR

- Mechanism: the runtime calls `execve(2)` on the entrypoint script with `ENTRYPOINT` plus `CMD` (or the `docker run` arguments), the shell does its setup, and its last act is the `exec` special built-in, which replaces the shell image with the service in the same process (POSIX.1-2024 XCU 2.15, `exec`; XCU 2.9.1.6).
- Rule: end with `exec "$@"`, put the service first in `"$@"` by prepending a default when the arguments are empty or start with a dash, and make everything before the `exec` idempotent and quick.
- Trap: a script that runs the service without `exec` is a parent process that signals do not pass through, so `docker stop` waits out its grace period and then sends `SIGKILL`.
- Portability: write it in POSIX `sh`; `exec` options, the stdin of a background job, the last stage of a pipeline, and the status of a missing path all differ between bash, dash, zsh, and ksh93 (measured, see Portability).
- When not to use it: when the container runs several processes, must clean up after the service, or needs retries, templating, or parsing beyond a few lines, use a real init (`tini`, `s6`), an init container, or a small program instead of a growing shell script.

## Mental model

```mermaid
flowchart TD
  A["docker run IMAGE ARGS<br/>or Kubernetes command and args"] --> B["runtime builds argv:<br/>ENTRYPOINT + (ARGS or CMD)"]
  B --> C["execve entrypoint.sh<br/>kernel reads the shebang line"]
  C --> D["shell starts as PID 1<br/>set -eu"]
  D --> E{"argv empty or<br/>first word starts with a dash?"}
  E -- yes --> F["set -- DEFAULT_CMD ARGS"]
  E -- no --> G["argv unchanged"]
  F --> H["VAR_FILE to VAR,<br/>defaults"]
  G --> H
  H --> I{"state marker<br/>present?"}
  I -- no --> J["run init files,<br/>then write marker"]
  I -- yes --> K["exec argv"]
  J --> K
  K --> L["same PID, new image:<br/>service gets signals<br/>and owns the exit status"]
```

The runtime concatenates the image's `ENTRYPOINT` with either the image's `CMD` or whatever the user typed after the image name, and asks the kernel to execute the script, which starts a shell as the container's first process.
The script decides whether the user meant "run the service with these flags" (empty or dash-leading arguments get the default command prepended) or "run this other command" (left alone).
It then does the work that must precede the service: settings that arrive as files become environment variables, and first-start initialization runs once, guarded by a marker.
The final arrow is the point of the whole pattern: `exec` does not start a child, it replaces the shell, so the process the runtime signals and waits on is now the service.

## How it works

### How the arguments arrive

The Dockerfile `ENTRYPOINT` in exec form is a fixed argv prefix.
Command-line arguments to `docker run IMAGE` are appended after it and override every element of `CMD` (Dockerfile reference, `ENTRYPOINT`).
The shell form wraps the command in `/bin/sh -c`, ignores `CMD` and the `docker run` arguments, and leaves the executable as a child of the shell, so it is not PID 1 and does not receive `SIGTERM` from `docker stop` (Dockerfile reference, `ENTRYPOINT`); the siblings [[Dockerfile-Shell-and-Exec-Form]] and [[PID-1-and-Signal-Forwarding]] own that mechanism.
Setting an `ENTRYPOINT` in a derived image resets a `CMD` inherited from the base image to empty (Dockerfile reference, "Understand how CMD and ENTRYPOINT interact").
`docker run --entrypoint` replaces the entrypoint with a binary to exec, with no `sh -c` wrapper (Dockerfile reference, the note under the `ENTRYPOINT` signal example).
Kubernetes names the same two slots differently: `command` corresponds to `ENTRYPOINT` and `args` to `CMD`; setting only `args` keeps the image's entrypoint, and `$(VAR)` in them is expanded by Kubernetes, not by a shell (Kubernetes task "Define a Command and Arguments for a Container").

### What the kernel does with a script

`execve(2)` on a file that starts with `#!` makes the kernel run the interpreter with the script path as an argument.
The parser is `load_script()` in `fs/binfmt_script.c`: it reads the first `BINPRM_BUF_SIZE` bytes (256, `include/uapi/linux/binfmts.h`), finds the newline, trims trailing spaces and tabs, takes the first word as the interpreter and the rest as one optional argument, and refuses with `ENOEXEC` when there is no `#!` or no interpreter name.
A carriage return before the newline is simply part of the interpreter's name, so `#!/bin/sh` followed by CR LF asks for an interpreter literally named `/bin/sh` plus a CR byte, which does not exist: `execve` fails with `ENOENT`, and execve(2) lists a missing script interpreter under `ENOENT`.
The man page gives the limits: the text after `#!` is cut at 127 characters before Linux 5.1 and 255 since, the interpreter may itself be a script up to four levels deep, and Linux passes everything after the interpreter name as a single argument (execve(2), "Interpreter scripts").
A file with no `#!` that is not a binary the kernel recognizes fails with `ENOEXEC`.
A container runtime does not recover from that: runc resolves `Args[0]` with `exec.LookPath` and then calls `linux.Exec` (a direct `execve`) in `libcontainer/standard_init_linux.go`, so an entrypoint script with no shebang fails at container start with the kernel's "exec format error" even though an interactive shell would have run it.
A shell, by contrast, is required to fall back: when `execl()` fails with `ENOEXEC` the shell runs the file as `sh` would (POSIX.1-2024 XCU 2.9.1.6), implemented by dash's `tryexec()` in `src/exec.c` (it re-execs through `_PATH_BSHELL`) and bash's `shell_execve()` in `execute_cmd.c`.
The lab proves the fallback in the shell and shows the CR case.

### `exec` in the shell

`exec` is a special built-in (POSIX.1-2024 XCU 2.15).
With a utility operand, the shell executes a non-built-in utility with that name and does not create a separate utility environment: "the new process image shall replace the current shell execution environment" (XCU 2.9.1.6).
That is why the process ID survives; the lab compares the pid the shell started with the pid the service reports.
The consequences that matter in an entrypoint:

- With no operands, `exec` only applies its redirections to the current shell (XCU 2.15, `exec`; bash `exec_builtin` returns success when its operand list is empty after option parsing, `builtins/exec.def`).
  So `exec "$@"` with an empty argument list is a successful no-op, the script falls through, and the container exits 0 at once.
  This is why the default-command branch exists.
- If the exec fails, a non-interactive shell exits (XCU 2.15, `exec`; XCU 2.8.1 "Special built-in utility error"); bash exits unless `execfail` is set (`interactive == 0 && no_exit_on_failed_exec == 0` in `exec_builtin`).
  The status is 127 for a command that is not found and 126 for one that is found but not executable (XCU 2.8.2); dash maps `ELOOP`, `ENAMETOOLONG`, `ENOENT`, and `ENOTDIR` to 127 and everything else to 126 in `shellexec()`.
- The operand is searched as a non-built-in utility: a shell function of that name is skipped, and an assignment word such as `FOO=bar` is just a command name that is not found (127).
  mksh, posh 0.14.1, and native zsh run the function anyway (status 0), while `zsh --emulate sh` gives 127 (measured in the shell matrix, 2026-11-29).
  POSIX's rationale notes that historical shells did not pass `foo` to `cmd` in `foo=bar exec cmd`, which the standard now requires.
- `exec` has no options in POSIX, but it must support the utility syntax guidelines (XCU 2.15, `exec`).
  bash parses `-c`, `-l`, and `-a name` with `internal_getopt (list, "cla:")`; mksh R59 also takes `-a` and `-c`; yash accepts `-a`, `-c`, and `-f`, requires options to precede operands, and accepts no options at all in the POSIXly-correct mode (yash manual, "Exec built-in"); BusyBox 1.37.0 ash takes `-a` but rejects `-c` as an illegal option with status 2 (shell matrix); dash's `execcmd()` in `src/eval.c` does no option parsing at all and passes `argv + 1` to `shellexec()`.
  A first word like `-c` therefore means "clear the environment" in one shell, "command not found" in another, and a usage error in a third, which is the second reason for the leading-dash rule below.
- Signals that were being caught are reset to the default across `execve`, and ignored or default ones are unchanged (execve(2)); open descriptors above 2 may stay open in the service because POSIX leaves it unspecified whether descriptors opened by `exec` redirections are inherited (XCU 2.15, `exec`), so close them explicitly (`3<&-`).

### Normalizing the arguments

The idiom shared by the official Redis and PostgreSQL entrypoints is "if the first word is an option, the user wants the service":

```sh
if [ "${1#-}" != "$1" ]; then
  set -- redis-server "$@"
fi
```

`${1#-}` removes one leading dash, so the test is true exactly when the first word started with a dash (POSIX.1-2024 XCU 2.6.2, remove smallest prefix pattern).
PostgreSQL's script is bash and writes `[ "${1:0:1}" = '-' ]`, which is not POSIX; Redis writes the POSIX form and adds `[ "${1%.conf}" != "$1" ]` so that a bare configuration file name also means "run the server".
An empty first word is not caught by that test (`${1#-}` equals `$1` for an empty `$1`), so the lab script handles `$# -eq 0` in a separate branch; it also avoids `set -- cmd "$@"` on an empty list under `set -u`, which aborts in posh 0.14.1 (shell matrix).
After normalization a leading dash can never reach `exec`, which closes the option-parsing hazard above.

The other half of the contract is "do not interfere with other commands": PostgreSQL does its setup only when `$1` is `postgres`, and the nginx entrypoint only when `$1` is `nginx` or `nginx-debug`, so `docker run IMAGE psql` or `docker run IMAGE sh` still works and does not initialize a database.

### Settings that arrive as files

Docker and Kubernetes secrets are mounted as files, and the official images accept `VAR_FILE` as an alternative to `VAR`.
The reference implementation is PostgreSQL's `file_env` (header comment: "especially for Docker's secrets feature"); the lab's is the POSIX version.
Both refuse to proceed when both forms are set, apply a default when neither is, export the result, and unset the `_FILE` variable.
Bash has indirect expansion (`${!var}`); POSIX does not, so the portable version builds the name with `eval` from a name that the script itself chose, never from user input.
Reading with `$(cat file)` removes every trailing newline, because command substitution drops all trailing newline bytes (POSIX.1-2024 XCU 2.6.3); the lab shows a secret file ending in two newlines yielding a 14-byte value.

### First-start initialization

Official images initialize only when the data is absent.
PostgreSQL treats a non-empty `PG_VERSION` in the data directory as "already initialized" and then skips `initdb` and the files in `/docker-entrypoint-initdb.d`, which therefore run once per data directory.
Its `docker_process_init_files` runs a `*.sh` file when it is executable and sources it when it is not (the script's comment points at docker-library/postgres issue 450 and pull 452), and handles `*.sql`, `*.sql.gz`, `*.sql.xz`, and `*.sql.zst` through `psql`.
The lab reproduces the shape with a marker file written last: a failing init file stops the start with its own status and leaves no marker, so the next start retries from the beginning, which makes every init step responsible for being safe to repeat.

Two shell facts decide what init files can do.
A file that is executed is a separate process, so its exports are gone when it exits; a file that is sourced runs in the entrypoint's shell and can export variables for the service (the lab shows `FROM_EXEC` unset and `FROM_SOURCE` set).
But sourced exports belong to that one start: on the second start the init is skipped, so configuration the service needs on every start must be computed on every start, outside the init branch.

The nginx entrypoint shows a trap in the same area.
It runs `find ... -print | sort -V | while read -r f; do ... . "$f" ...; done` and sources `*.envsh` files inside that loop.
Each command of a multi-command pipeline is in a subshell environment, and only "as an extension" may any or all of them run in the current shell (POSIX.1-2024 XCU 2.13).
In shells that fork the last stage (bash, dash, BusyBox ash, mksh, yash, posh, and `zsh --emulate sh`, measured in the shell matrix), variables exported by a sourced `.envsh` never reach the later `exec "$@"`; in ksh93 and native zsh they do.
Redirecting the loop's input from a file (`done < list`) keeps it in the current shell in every shell.

### Dropping privileges

Many images start as root to fix ownership of volumes and then continue unprivileged.
`su` and `sudo` are poor at this because they stay resident as a parent and have their own TTY and signal behavior; the gosu README shows `su -c 'exec ps aux'` leaving `su` as PID 1 with the command as PID 6, while `gosu root ps aux` runs the command as PID 1.
`gosu` switches user and group, then `exec`s, so it is "no longer resident or involved in the process lifecycle" (gosu README).
`setpriv` from util-linux does the same job and is described as "a simple, non-set-user-ID wrapper around execve(2)" with `--reuid`, `--regid`, `--init-groups`, `--inh-caps`, `--bounding-set`, and `--no-new-privs` (setpriv(1)); `chroot --userspec` is a third option listed by the gosu README.
The re-exec idiom is that the script runs itself again as the target user: PostgreSQL's `exec gosu postgres "$BASH_SOURCE" "$@"` and Redis's `exec gosu redis "$0" "$@"`, both guarded by `[ "$(id -u)" = '0' ]` so the second pass, already unprivileged, skips the branch and reaches the final `exec`.
The lab does not run this branch because it needs root.

Running with an arbitrary UID (for example `docker run --user`, or Kubernetes `runAsUser`) can leave no `/etc/passwd` entry; PostgreSQL's `docker_init_database_dir` checks `getent passwd "$uid"` and falls back to `libnss_wrapper` through `LD_PRELOAD` and temporary passwd and group files, because `initdb` insists on a passwd entry.

### When the shell must stay

If something has to run after the service (cleanup, a deregistration call), or the container runs several processes, `exec` cannot be used and the shell becomes a supervisor.
The signal does not reach the service by itself: the shell is PID 1 and a signal sent to it is not passed on.
The Dockerfile reference's own example installs a `trap` for `HUP INT QUIT TERM` and starts the service in the background.
The required pieces, all in `supervise.sh`:

1. Trap the signals and forward them with `kill -s SIG "$child"`; a signal that arrives before `child=$!` is stored and replayed, otherwise it is lost in a small window.
2. Start the child with `&`, and wait with `wait "$child"`.
   POSIX.1-2024 XCU 2.12 says that when a trapped signal arrives during `wait`, `wait` returns at once with a status above 128 and the trap runs after it, so a single `wait` can return while the child still runs.
3. Loop: after each `wait`, check `kill -0 "$child"` and wait again while the child is alive.
   Do not wait a second time blindly: once a pid has been successfully waited for it is removed from the known list, and waiting for an unknown pid returns 127 (`wait` page).
4. Exit with the child's status (`exit "$rc"`).
5. Remember what the shell does to asynchronous jobs when job control is off: their stdin is `/dev/null` unless saved first (XCU 2.9.3.1), and `SIGINT` and `SIGQUIT` are ignored (XCU 2.12), so forwarding `SIGINT` only reaches a service that installs its own handler.

An asynchronous job whose input must be preserved needs the descriptor saved before the job starts (`exec 3<&0` and `<&3 3<&-`); the lab measures the three spellings.
Zombie reaping and the other PID 1 duties of a supervising shell are the subject of [[PID-1-and-Signal-Forwarding]] and [[tini-and-dumb-init]].

## Numbers and limits

| Quantity | Value | Source |
|---|---|---|
| Kernel `#!` buffer | 256 bytes (`BINPRM_BUF_SIZE`), so at most 255 characters after `#!` on Linux 5.1 and later (127 before) | `include/uapi/linux/binfmts.h`; execve(2) (as of 2026-11) |
| Nested interpreter scripts | 4 levels | execve(2) |
| Single argv or env string | `MAX_ARG_STRLEN` = 32 pages = 131072 bytes with 4 KiB pages | `include/uapi/linux/binfmts.h`; execve(2) |
| Total argv plus env | one quarter of `RLIMIT_STACK`, at most 3/4 of 8 MiB, floor 32 pages | execve(2) |
| `getconf ARG_MAX` | 1048576 on macOS 27.3 arm64 | measured 2026-11-28 on the author's Mac |
| Exit status, not found | 127 | POSIX.1-2024 XCU 2.8.2 |
| Exit status, found but not executable | 126 | POSIX.1-2024 XCU 2.8.2 |
| Exit status after a fatal signal | above 128, value implementation-defined; seen in the lab: 143 (bash, zsh), 271 (ksh93u+ 2012) | XCU 2.8.2; measured 2026-11-28 with `drive.sh signal` |
| Same, other shells | 128 + N in most shells, 256 + N in ksh93, 384 + N in yash | shell matrix, 2026-10 |
| Grace period after `docker stop` | 10 s for Linux containers unless configured; the first signal is `SIGTERM` or `STOPSIGNAL` | Docker CLI `container stop` documentation (as of 2026-11) |
| Grace period for a deleted Pod | 30 s by default | Kubernetes Pod lifecycle documentation (as of 2026-11) |
| `docker stop` default signal | `SIGTERM` unless the image sets `STOPSIGNAL` | Dockerfile reference, `STOPSIGNAL` |
| PID after `exec "$@"` | unchanged | lab, `exec makes the app the very process the shell started` |

## Portability

Measured on 2026-11-28 on macOS 27.3 (arm64) with the shells that ship there or are installed on the author's Mac: bash 3.2.57 (`/bin/bash`), bash 5.3.15 and 5.3.20, dash (`/bin/dash`), ksh93u+ 2012-08-01 (`/bin/ksh`), zsh 5.9.
The rows for `zsh --emulate sh`, mksh, yash, posh, and BusyBox ash were measured on 2026-11-29 in the shell matrix containers (Debian 13: zsh 5.9, mksh R59 2025/04/26, posh 0.14.1; Alpine 3.22: BusyBox 1.37.0 ash, mksh R59 2020/10/31, yash 2.58.1), where ksh93u+m 1.0.10, dash 0.5.12, and zsh 5.9 also matched their macOS rows; bash 5.2.37 matched the bash 5.3 row except for the CR case.

| Shell | `exec "$@"` when the first word is `-c` | `cmd &` stdin | `cmd <&0 &` stdin | Last pipeline stage | `exec` of a missing path | Script with CR after the shebang | `exec f` for a function `f` |
|---|---|---|---|---|---|---|---|
| POSIX sh | no options; guideline syntax must work (XCU 2.15) | `/dev/null` (XCU 2.9.3.1) | an explicit redirection overrides the `/dev/null` default (XCU 2.9.3.1), but `<&0` duplicates a descriptor 0 that already holds `/dev/null`, so either result can be read as conforming | a subshell, but may run in the current shell (XCU 2.13) | 127 (XCU 2.8.2) | 126 or 127 | skips functions (XCU 2.15, `exec`; XCU 2.9.1.6) |
| macOS bash 3.2.57 | option (clears env) | `/dev/null` | keeps stdin | subshell | 126 | status 1, message "bad interpreter" | 127 |
| bash 5.3 | option (clears env) | `/dev/null` | keeps stdin | subshell | 127 | 126, message "bad interpreter" with `^M` (5.3 on macOS); 127, "cannot execute: required file not found" (5.2.37 on Debian and Alpine) | 127 |
| zsh 5.9 (native) | option (clears env) | keeps stdin | keeps stdin | current shell | 127 | 127, message "bad interpreter" | runs the function |
| zsh `--emulate sh` | option (clears env) | keeps stdin | keeps stdin | subshell | 127 | 127, message "bad interpreter" | 127 |
| dash | not found, 127 | `/dev/null` | `/dev/null` (the redirection does not restore stdin) | subshell | 127 | 127 | 127 |
| ksh93u+ 2012 | option (`exec -c`) | `/dev/null` | `/dev/null` | current shell | 127 | 127 | 127 |
| mksh R59 | option (clears env) | `/dev/null` | `/dev/null` | subshell | 127 | 126 | runs the function |
| yash 2.58.1 | option (`-a`, `-c`, `-f`; yash manual); status 2 under `-o posixly-correct` | `/dev/null` | `/dev/null` | subshell | 127 | 127 | 127 |
| posh 0.14.1 | not found, 127 | `/dev/null` | `/dev/null` | subshell | 127 | status 1, message "No such file or directory" | runs the function |
| BusyBox 1.37.0 ash | usage error "illegal option -c", status 2 | `/dev/null` | `/dev/null` | subshell | 127 | 127 | 127 |

Other shell facts the patterns lean on, from the shell matrix of 2026-10 (not re-measured here):

- posh 0.14.1 aborts on an empty `"$@"` under `set -u` and does not treat `export` as a declaration utility, so `export x=$v` field-splits; the lab script uses quoted `export "$var=$val"` and a separate branch for an empty argument list.
- yash supports `exec -a NAME`; dash and posh reject it.
- A background job ignores `SIGINT` and `SIGQUIT` in dash, bash, ksh93, zsh, yash, BusyBox ash, and mksh R59 2025/04/26; posh 0.14.1 and Alpine's mksh R59 2020/10/31 leave them at their default.
- Non-interactive mksh and posh 0.14.1 catch `SIGTERM` internally: a `kill` that lands between a child's `fork` and its `execve` can be swallowed (so the lab signals only after the child reports ready), and a `SIGTERM` sent to the wrapper while it waits for a foreground child is held until the child finishes on its own (measured with `strace` in the Debian 13 matrix image, 2026-12: posh then re-raises `SIGTERM` and mksh exits 143).
- Native zsh does not field split unquoted expansions, and an unmatched glob is a fatal "no matches found" error there (lab), so an init loop over `"$dir"/*` needs `zsh --emulate sh` or a `NOMATCH`-safe form.

Utilities used by these patterns:

| Utility | Notes |
|---|---|
| `id -u` | POSIX; the test `[ "$(id -u)" = 0 ]` is what the official entrypoints use |
| `getent passwd UID` | glibc and musl tool, not POSIX; PostgreSQL's script relies on it |
| `gosu`, `setpriv`, `chroot --userspec` | not POSIX; the gosu README points to `setpriv` in Debian's util-linux 2.32.1-0.2 and later; `gosu` is a static Go binary installed by the image |
| `envsubst` | GNU gettext; given a list such as `'${a}'` it replaces only those names (measured here: `$a $b` becomes `1 $b`), and with no list it replaces every `$name`, an unset one by the empty string; the nginx image builds the list from the defined environment variables |
| `/bin/sleep 0.1` | fractional arguments worked with the macOS `sleep` here and are used by the lab driver; POSIX only requires integers |
| `kill -s NAME` and `kill -0` | POSIX; the supervisor uses both |

## Worked example

The [lab](../labs/19-entrypoint-script-patterns/) holds the scripts below and 27 tests in `entrypoint.bats`.

`entrypoint.sh` is the lab's entrypoint, byte for byte:

```sh
#!/bin/sh
# entrypoint.sh: the canonical container entrypoint, in POSIX sh.
# Order: normalize argv, resolve VAR_FILE secrets, run first-start init once, then exec.
# Environment (all optional except ENTRY_DEFAULT_CMD):
#   ENTRY_DEFAULT_CMD  command run when argv is empty or starts with a dash
#   ENTRY_INIT_DIR     directory of *.sh init files, run once per ENTRY_STATE_DIR
#   ENTRY_STATE_DIR    where the "initialized" marker lives
#   APP_USER, APP_PASSWORD  settings that may also be given as APP_USER_FILE, APP_PASSWORD_FILE
set -eu

usage_error() {
  printf 'entrypoint: %s\n' "$*" >&2
  exit 64
}

# file_env VAR [DEFAULT]: VAR from the environment, from the file named by VAR_FILE, or DEFAULT.
file_env() {
  fe_var=$1
  fe_default=${2-}
  eval "fe_val=\${$fe_var-}"
  eval "fe_file=\${${fe_var}_FILE-}"
  if [ -n "$fe_val" ] && [ -n "$fe_file" ]; then
    usage_error "both $fe_var and ${fe_var}_FILE are set"
  fi
  if [ -n "$fe_file" ]; then
    [ -r "$fe_file" ] || usage_error "${fe_var}_FILE is not a readable file: $fe_file"
    fe_val=$(cat "$fe_file")
  elif [ -z "$fe_val" ]; then
    fe_val=$fe_default
  fi
  export "$fe_var=$fe_val"
  unset "${fe_var}_FILE"
}

# run_init: run each *.sh in ENTRY_INIT_DIR once; executable files run, the others are sourced.
run_init() {
  [ -n "${ENTRY_INIT_DIR-}" ] || return 0
  [ -n "${ENTRY_STATE_DIR-}" ] || usage_error "ENTRY_INIT_DIR needs ENTRY_STATE_DIR"
  [ ! -e "$ENTRY_STATE_DIR/initialized" ] || return 0
  for f in "$ENTRY_INIT_DIR"/*; do
    [ -f "$f" ] || continue
    case $f in
      *.sh)
        if [ -x "$f" ]; then
          "$f"
        else
          # shellcheck disable=SC1090 # the init file is chosen at run time
          . "$f"
        fi
        ;;
      *) printf 'entrypoint: ignoring %s\n' "$f" >&2 ;;
    esac
  done
  : >"$ENTRY_STATE_DIR/initialized"
}

[ -n "${ENTRY_DEFAULT_CMD-}" ] || usage_error "ENTRY_DEFAULT_CMD is not set"

# 1. An empty argv or a leading dash means "run the default command with these arguments".
if [ "$#" -eq 0 ]; then
  set -- "$ENTRY_DEFAULT_CMD"
elif [ "${1#-}" != "$1" ]; then
  set -- "$ENTRY_DEFAULT_CMD" "$@"
fi

# 2. Settings that may arrive as files (Docker and Kubernetes secrets).
file_env APP_USER app
file_env APP_PASSWORD

# 3. First-start initialization.
run_init

# 4. Replace this shell with the service, so it is the process that receives signals.
exec "$@"
```

`supervise.sh` is the shape to use only when the shell must outlive the service:

```sh
#!/bin/sh
# supervise.sh CMD [ARG...]: run CMD as a child, forward TERM and INT to it, exit with its status.
# Use this shape only when the shell must outlive the service (cleanup, several processes);
# otherwise exec. A signal that arrives before the child exists is remembered and replayed.
set -u
child=
pending=

# shellcheck disable=SC2329 # invoked from the trap strings below
forward() {
  if [ -n "$child" ]; then
    kill -s "$1" "$child" 2>/dev/null || :
  else
    pending=$1
  fi
}

trap 'forward TERM' TERM
trap 'forward INT' INT

"$@" &
child=$!
if [ -n "$pending" ]; then
  kill -s "$pending" "$child" 2>/dev/null || :
fi

# wait returns early with a status above 128 when a trapped signal arrives, and the child may
# still be running; a second wait on a reaped pid is 127, so loop on liveness instead.
rc=0
while :; do
  if wait "$child"; then rc=0; else rc=$?; fi
  kill -0 "$child" 2>/dev/null || break
done
trap - TERM INT
exit "$rc"
```

`drive.sh` (not shown) starts either wrapper under the shell being tested, waits until `child.sh` reports that its `TERM` trap is installed, sends `SIGTERM` to the wrapper, and prints one report line.

Arguments, as a user would see them (`ENTRY_DEFAULT_CMD` names `app.sh`; pids vary):

```text
$ ./entrypoint.sh -v --flag 'x y'
app: 3 args: <-v> <--flag> <x y>
pid: 43431
user: app
password-length: 0
password-file-var: unset
init-exec: unset
init-source: unset

$ APP_PASSWORD_FILE=$PWD/pw ./entrypoint.sh ./app.sh     # pw holds "s3cret-EXAMPLE" and a newline
app: 0 args:
pid: 43433
user: app
password-length: 14
password-file-var: unset
init-exec: unset
init-source: unset

$ APP_PASSWORD=x APP_PASSWORD_FILE=$PWD/pw ./entrypoint.sh
entrypoint: both APP_PASSWORD and APP_PASSWORD_FILE are set
$ echo $?
64
```

Process identity and signals, captured on 2026-11-28 with `/bin/bash` 3.2.57 as the shell under test (`drive.sh MODE WRAPPER ARGS`):

```text
pid     entrypoint.sh ./app.sh a   spawned=33352 app=33352 status=0
pid     supervise.sh  ./app.sh a   spawned=33358 app=33359 status=0
signal  entrypoint.sh ./child.sh   wrapper=33363 child=33363 status=42 child-alive=no term-seen=yes
signal  supervise.sh  ./child.sh   wrapper=33382 child=33385 status=42 child-alive=no term-seen=yes
signal  naive-wrapper.sh ./child.sh wrapper=33427 child=33429 status=143 child-alive=yes term-seen=no
```

Read the five lines in order: `exec` keeps the pid (33352 twice); a supervisor has its own pid and the service another (33358 and 33359); with `exec` the `SIGTERM` lands in the service itself (wrapper and child are 33363) and its trap sets the exit status 42; the supervisor forwards the signal and returns the child's 42; the naive wrapper dies from the signal (143 here, 271 under ksh93) without the child ever seeing it, leaving the child alive.
Under zsh 5.9 the pid lines and the signal lines have the same shape; under dash, bash 5.3.20, and ksh93u+ 2012 the signal lines do too, with the naive wrapper's status 271 in ksh93 (measured 2026-11-28, pids differ), whereas mksh R59 and posh 0.14.1 hold the `SIGTERM` until `child.sh` finishes its own run undisturbed (`term-seen=no`, `child-alive=no`, `status=143`).

Test run, 2026-11-29, `bats 1.14.0`, with `sh` resolving to bash 5.3.15 on macOS 27.3 (one run, TAP output abbreviated to the titles):

```text
1..27
ok 1 an empty argv runs the default command with no arguments
ok 2 a leading dash hands every argument to the default command
...
ok 12 exec makes the app the very process the shell started
ok 13 a wrapper that does not exec is the parent of the app, a different process
ok 14 a signal sent to an exec'd entrypoint is delivered to the app itself
ok 15 a supervisor forwards TERM to its child and exits with the child's status
ok 16 a wrapper with no exec and no trap never forwards TERM, and the child runs undisturbed
...
ok 27 an unmatched glob stays literal, except in native zsh where it is an error
```

All 27 tests passed in that run.
Only that one shell was run through bats; the per-family arms for the other shells rest on the probes behind the Portability table, which were run by hand on the macOS host and in the shell matrix containers, and the integrator's matrix is the check.

## Pitfalls

> [!warning] The shell form of `ENTRYPOINT`, or a script that forgot `exec`
> Trigger: `ENTRYPOINT ./start.sh` where the script ends with `/usr/local/bin/server "$@"`, or `ENTRYPOINT top -b` (shell form).
> Symptom: the service is a child of `/bin/sh`, `docker stop` sends `SIGTERM` to the shell, and the container is killed after the stop timeout (10 s on Linux by default) with status 137; the Dockerfile reference shows `top` not being PID 1 for exactly this reason.
> Fix: exec form for the `ENTRYPOINT`, and `exec` as the last command of every script.

> [!warning] `exec "$@"` with an empty argument list
> Trigger: `ENTRYPOINT ["entrypoint.sh"]` with no `CMD` and `docker run IMAGE`.
> Symptom: the container exits immediately with status 0 and logs nothing, because `exec` with no operands only applies redirections (POSIX.1-2024 XCU 2.15).
> Fix: set a default command when `$#` is zero, as the lab does.

> [!warning] A first word that `exec` reads as an option
> Trigger: `docker run IMAGE -c` or `-l` where `exec "$@"` is reached with that word first.
> Symptom: in bash, zsh, ksh93, mksh, and native yash `-c` is an `exec` option (environment cleared) and `-l` or `-a` change `argv[0]`; BusyBox ash rejects `-c` as an illegal option (status 2); in dash and posh it is a command that is not found, status 127 (shell matrix).
> Fix: prepend the default command whenever the first word starts with a dash, so `exec` never sees it.

> [!warning] CR LF line endings or a missing shebang
> Trigger: the script was checked out or edited with Windows line endings, or has no `#!` line.
> Symptom: `bad interpreter: No such file or directory` with `^M` after the interpreter in bash 5.3 (`shell_execve()` rewrites the carriage return into `^M` in the message, status 126), `cannot execute: required file not found` with status 127 from bash 5.2.37 on Linux (shell matrix), or "exec format error" from the runtime for a missing shebang, because runc calls `execve` directly with no shell fallback.
> Fix: store the script with LF endings (check with `head -n 1 entrypoint.sh | od -c`), keep the shebang, and keep the executable bit; a file without it fails with `EACCES` (execve(2)), status 126 from a shell.

> [!warning] Starting the service with `&` and losing stdin
> Trigger: a supervisor that runs `"$@" &` in a non-interactive shell, started with `docker run -i`.
> Symptom: the service reads end-of-file at once, because the standard input of an asynchronous list is `/dev/null` when job control is off (POSIX.1-2024 XCU 2.9.3.1).
> Fix: save the descriptor first, `exec 3<&0` then `"$@" <&3 3<&- &`; the shorter `<&0 &` works in bash and zsh and does not in dash, ksh93, mksh, yash, posh, or BusyBox ash (lab, shell matrix).

> [!warning] Waiting twice, or waiting once
> Trigger: a supervisor that calls `wait "$child"` once, or twice.
> Symptom: once: a trapped `SIGTERM` makes `wait` return above 128 and the supervisor exits while the child runs on; twice: the second `wait` on an already-reaped pid returns 127.
> Fix: loop on `kill -0 "$child"` as in `supervise.sh`; POSIX.1-2024 `wait` removes a successfully waited pid from the known list.

> [!warning] Sourced init files that "export" for later starts, and pipelines that source
> Trigger: an init file that sets a variable the service needs, or a loop written as `list | while read f; do . "$f"; done`.
> Symptom: the variable exists on the first start only, because init is skipped on the second; or it never exists, because the pipeline's last stage ran in a subshell (bash, dash, BusyBox ash, mksh, yash, posh; the nginx entrypoint's `.envsh` loop has this shape).
> Fix: compute per-start configuration outside the init branch; feed loops from a redirected file, not a pipe.

> [!warning] A secret read from a file and put back into the environment
> Trigger: `file_env` exports `DB_PASSWORD` and then `exec`s the service.
> Symptom: the value is now in the service's initial environment, readable through `/proc/PID/environ` by anyone passing the `PTRACE_MODE_READ_FSCREDS` check (proc_pid_environ(5)), inherited by every child the service spawns, and printed by any crash dump of the environment.
> Fix: have the service read the file itself, or `unset` what it does not need before the `exec`; PostgreSQL's entrypoint runs `unset "${!POSTGRES_@}"` before `exec "$@"` for this reason.

> [!warning] Using `gosu` or `su` as a general `sudo`
> Trigger: running `gosu` repeatedly from application code, or `su` in the entrypoint.
> Symptom: `su` stays resident as PID 1 and holds the signals (gosu README); `gosu` outside the startup step inherits the class of problems in CVE-2016-2779, where util-linux `runuser` let a local user escape to the parent session through a crafted `TIOCSTI` ioctl (NVD, published 2017-02-07), which the gosu README names as the reason to use it only to step down at container start.
> Fix: step down once, in the entrypoint, or avoid root entirely with `USER` or `--user`.

> [!warning] An unmatched glob in native zsh
> Trigger: `for f in "$dir"/*` with an empty directory under `zsh script.sh`.
> Symptom: `no matches found` and a failed script, where every other shell leaves the pattern literal (POSIX.1-2024 XCU 2.14.3: "the pattern string shall be left unchanged") and the loop runs once with a literal name.
> Fix: write entrypoints for `/bin/sh`, guard the loop with `[ -e "$f" ] || continue`, and do not run them under native zsh.

## Security and robustness

- The entrypoint runs first, usually as root, with attacker-influenced input: the arguments and the environment come from whoever starts the container.
  Never pass them to `eval`, `sh -c`, or an unquoted expansion; `file_env` uses `eval` only on variable names the script itself supplies.
- `set -eu` makes an unset variable or a failed command stop the start instead of limping on, but `set -e` is disabled inside conditions and `&&` lists, so test for failure explicitly where it matters.
- Do not echo secrets and do not `set -x` in an entrypoint that handles them.
- Treat the init directory as code that runs as root: it should be owned by root and not writable by the service user, and files sourced into the entrypoint's shell can change anything about it.
- Descriptors opened by `exec N<file` can leak into the service (POSIX leaves it unspecified); close them before the final `exec`.
  The runtime side of the same problem is real: runc closes everything above the descriptors it intentionally passes before `execve`, and its source cites CVE-2024-21626, in which an internal file descriptor leak could give a container process a working directory in the host filesystem (NVD, runc 1.1.11 and earlier, published 2024-01-31).
- Use `umask 0077` for files the entrypoint creates; Redis's script lowers a `0022` umask to `0077` for this reason.
- Drop privileges once, as late as possible and before the service parses any untrusted input; prefer `USER` or `--user` over a root entrypoint when ownership allows, and add `--no-new-privs` through `setpriv` or the runtime when the service never needs privilege gain.
- `exec` makes the service PID 1.
  A PID 1 service that forks children and does not reap them leaks zombies and receives no default signal actions (see [[PID-1-and-Signal-Forwarding]]); put `tini` in front of the entrypoint when that is the case ([[tini-and-dumb-init]]).
- Keep the exit code contract: `exec` preserves the service's status exactly, and a supervisor must `exit "$rc"` with the child's status, not 0.

## The principal's view

The decision is how much behavior the image's first process should own.
My default is a short entrypoint (tens of lines) that does only argument normalization, file-to-environment settings, and idempotent first-start steps, ending in `exec`, with one contract shared by every image the organization builds: same environment names, same `_FILE` convention, same exit codes, and a test that starts the image with no arguments, with flags, and with another command.

The trade-off is that `exec` gives up the shell's afterlife: nothing can run after the service, and a crash of the service is a crash of the container with no chance to report it.
Where something must run after the service, the right answer is rarely a fatter shell script; it is a pre-stop hook, a sidecar, or a supervisor written in a language with real process control, with `tini` or `s6` for reaping.
Where first-start work is heavy (database migrations, certificate issuance, waiting on dependencies), it belongs in an init container or a job so that a restart of the service does not repeat it, which is the territory of [[Probes-and-Init-Containers]] and [[Waiting-for-Dependencies]].

Move to another tool when the script needs structured data (JSON, YAML) parsing, retries with backoff, concurrency, or more than a few hundred lines; at that point a small Go or Python program, tested like code, costs less than the shell's quoting and portability risks.
Do not let the entrypoint become the application's configuration layer: templating with `envsubst` is acceptable for a handful of fields, and the nginx image's choice to pass `envsubst` an explicit list of defined variable names is the pattern to copy, because it keeps `$host` and friends intact.

## Interview questions

> [!question] L5: What does the last line `exec "$@"` do in an entrypoint script, and why is it there?
>
> > [!success]- Answer
> > `exec` replaces the shell process image with the command in `"$@"`, with the same process ID and no child.
> > The service becomes PID 1 of the container, so it receives `SIGTERM` from `docker stop` directly and its exit status is the container's exit status.
> > Without it the shell stays as PID 1, the service is a child, and the shell does not forward the signal.
> >
> > Follow-up: What would you see in `ps` for each case, and what does `docker stop` do to the second one?

> [!question] L5: Predict the output: `sh -c 'exec "$@"; echo survived' sh`
>
> > [!success]- Answer
> > It prints `survived` and exits 0.
> > `"$@"` expands to nothing, so `exec` has no operands and only applies its redirections to the current shell (POSIX.1-2024 XCU 2.15).
> > The lab test `exec with no operands does nothing, so an empty argv falls through` asserts it.
> >
> > Follow-up: What does `sh -c 'exec "$@"' sh FOO=1 env` print, and which status does it return?

> [!question] L5: Debug this entrypoint: `docker stop` takes ten seconds and the container exits 137.
>
> ```sh
> #!/bin/sh
> set -e
> ./migrate.sh
> /usr/local/bin/server "$@"
> ```
>
> > [!success]- Answer
> > The last line starts `server` as a child, so the shell stays as PID 1 and does not forward `SIGTERM`; Docker waits out its timeout and sends `SIGKILL`, which is 137.
> > Fix: `exec /usr/local/bin/server "$@"`.
> > With no arguments it should also fall back to a default.
> >
> > Follow-up: If `server` must be followed by a cleanup step, what do you write instead?

> [!question] L6: Why does the Redis entrypoint test `[ "${1#-}" != "$1" ]`, and what does it not catch?
>
> > [!success]- Answer
> > `${1#-}` strips one leading dash, so the test is true exactly when the first word starts with a dash; the script then prepends the server command so `docker run IMAGE --port 7777` works.
> > It does not catch an empty `$1`, because stripping nothing leaves the value unchanged, so empty argument lists need a separate `$# -eq 0` branch.
> > It also keeps `exec` from reading the word as an option, which bash, zsh, ksh93, mksh, and yash do, BusyBox ash turns into a usage error, and dash does not.
> >
> > Follow-up: Why is the PostgreSQL form `${1:0:1}` a portability problem?

> [!question] L6: Design the first-start initialization so that a crash halfway through is safe.
>
> > [!success]- Answer
> > Write the marker last, after every step succeeds, so a failed start leaves no marker and the next start retries from the beginning.
> > Therefore every step must be safe to repeat: create-if-missing, upsert, or detect-and-skip.
> > PostgreSQL uses the data itself (a non-empty `PG_VERSION`) as the marker and warns about half-initialized data directories, which is the failure mode of the alternative.
> > A step that cannot be made repeatable belongs in a job or init container with its own state.
> >
> > Follow-up: Why is a variable exported by a sourced init file missing on the second start?

> [!question] L6: When is `exec` the wrong choice, and what must a supervising entrypoint do?
>
> > [!success]- Answer
> > When the container runs more than one process, or something must run after the service, so the shell has to outlive it.
> > It must trap the signals it is sent and forward them to the child with `kill -s`, handle a signal that arrives before the child exists, start the child with its stdin saved (an asynchronous job gets `/dev/null`), loop on `wait` plus `kill -0` because `wait` returns early above 128 when a trap fires, and exit with the child's status.
> > It must also reap orphans if it is PID 1, which is why `tini` exists.
> >
> > Follow-up: Why does forwarding `SIGINT` to a background child often do nothing?

> [!question] L6: Why is `VAR_FILE` handling written with `eval`, and how do you keep it safe?
>
> > [!success]- Answer
> > POSIX has no indirect expansion, so the names `VAR` and `VAR_FILE` must be built into a string and expanded with `eval`.
> > It is safe only when the variable names come from the script's own code, never from the environment or arguments.
> > Reading the file with `$(cat file)` strips every trailing newline (POSIX.1-2024 XCU 2.6.3), so a secret file written with `echo` works, and setting both forms must be an error rather than a silent preference.
> >
> > Follow-up: What is the downside of exporting the value into the service's environment, and what does PostgreSQL do about it?

> [!question] L7: Your entrypoint sources `*.envsh` files inside `find | while read`, and the variables never reach the service.
>
> > [!success]- Answer
> > Each command of a multi-command pipeline is in a subshell environment, and running any or all of them in the current shell is only an allowed extension (POSIX.1-2024 XCU 2.13).
> > Bash, dash, BusyBox ash, and mksh fork the loop, so the sourced exports die with the subshell; ksh93 and native zsh run it in the current shell, which is why this works on some developers' machines and not in the image.
> > Feed the loop from a file or a here-document, or collect the names and source them in the main shell after the pipeline.
> >
> > Follow-up: Which test in the lab pins this difference, and why does it list zsh and ksh93 separately?

> [!question] L7: You own 200 images, so what entrypoint contract do you design and how do you enforce it?
>
> > [!success]- Answer
> > One small shared library or template: argument normalization, `_FILE` settings, marker-based init, privilege drop, final `exec`, with fixed environment names and exit codes (64 for usage errors).
> > Enforcement is a test per image that starts it with no arguments, with flags, with another command (`sh`), checks that PID 1 is the service, and sends `SIGTERM` to measure shutdown time and status.
> > Lint with ShellCheck, require LF endings and the executable bit in CI, and forbid shell-form `ENTRYPOINT`.
> > Anything needing retries, parsing, or several processes moves out of the script into an init container, a sidecar, or a binary.
> >
> > Follow-up: How do you roll out a change to the contract without restarting every image at once?

> [!question] L7: After `exec` your service is PID 1 and leaks zombies, so how do you fix that without giving up the entrypoint?
>
> > [!success]- Answer
> > The kernel gives PID 1 no default signal actions and makes it the reaper of orphans, so a service that is not written for that role must not be PID 1.
> > Make `tini` or `dumb-init` the real `ENTRYPOINT` and have it start the entrypoint script, which still ends with `exec`, so the service is a child of the init; signals reach it through the init's forwarding.
> > Kubernetes can instead share a process namespace or use an init in the runtime; the choice depends on how the signals and the exit status must flow.
> >
> > Follow-up: What changes about signal delivery when the init forwards to a process group instead of a single child?

## Related

Prerequisites: [[tini-and-dumb-init]]

Next: [[Waiting-for-Dependencies]]

See also: [[Dockerfile-Shell-and-Exec-Form]], [[PID-1-and-Signal-Forwarding]], [[Probes-and-Init-Containers]], [[The-exec-Builtin]], [[Traps-and-EXIT]], [[Background-Jobs-and-wait]], [[Cleanup-Traps-and-Re-Raising-Signals]], [[Environment-Variables-and-Inheritance]], [[Exit-Status-and-Wait-Status]], [[Idempotent-Scripts]], [[env-and-Shebang-Tricks]], [[Subshells-and-the-Execution-Environment]], [[Ephemeral-Cloud-Development-Environments]]

## Further reading

- POSIX.1-2024, XCU 2 Shell Command Language (https://pubs.opengroup.org/onlinepubs/9799919799/utilities/V3_chap02.html): the `exec` special built-in, command search and non-built-in execution (2.9.1.4 and 2.9.1.6), exit statuses (2.8.2), asynchronous lists (2.9.3.1), signals (2.12), and the execution environment (2.13).
- POSIX.1-2024, `wait` (https://pubs.opengroup.org/onlinepubs/9799919799/utilities/wait.html): why a second `wait` on a reaped pid returns 127.
- Dockerfile reference, `ENTRYPOINT` and "Understand how CMD and ENTRYPOINT interact" (https://raw.githubusercontent.com/moby/buildkit/master/frontend/dockerfile/docs/reference.md): the authoritative combination table and the shell-form warning.
- Docker CLI, `docker container stop` (https://raw.githubusercontent.com/docker/cli/master/docs/reference/commandline/container_stop.md): the signal, the grace period, and the 10 second default.
- Kubernetes, "Define a Command and Arguments for a Container" (https://raw.githubusercontent.com/kubernetes/website/main/content/en/docs/tasks/inject-data-application/define-command-argument-container.md): how `command` and `args` map to `ENTRYPOINT` and `CMD`.
- docker-library PostgreSQL `docker-entrypoint.sh` (https://raw.githubusercontent.com/docker-library/postgres/master/docker-entrypoint.sh): the reference `file_env`, init-file, `gosu` re-exec, and `unset` before `exec` patterns.
- docker-library Redis `docker-entrypoint.sh` (https://raw.githubusercontent.com/redis/docker-library-redis/master/docker-entrypoint.sh): the shortest correct POSIX entrypoint.
- nginx `docker-entrypoint.sh` and `20-envsubst-on-templates.sh` (https://raw.githubusercontent.com/nginx/docker-nginx/master/entrypoint/docker-entrypoint.sh): the drop-in directory and `envsubst` patterns, and the pipeline-subshell shape discussed above.
- gosu README (https://raw.githubusercontent.com/tianon/gosu/master/README.md): why `su` and `sudo` fork and what stepping down with `exec` buys.
- setpriv(1) (https://man7.org/linux/man-pages/man1/setpriv.1.html): privilege dropping without a set-user-ID wrapper.
- execve(2) (https://man7.org/linux/man-pages/man2/execve.2.html) and `fs/binfmt_script.c` (https://raw.githubusercontent.com/torvalds/linux/master/fs/binfmt_script.c): the shebang rules, limits, and error codes.
- runc `libcontainer/standard_init_linux.go` (https://raw.githubusercontent.com/opencontainers/runc/main/libcontainer/standard_init_linux.go): where the runtime calls `execve` with no shell fallback.
- proc_pid_environ(5) (https://man7.org/linux/man-pages/man5/proc_pid_environ.5.html): who can read a process's initial environment.
- GNU bash 5.3 `builtins/exec.def` and `execute_cmd.c` (https://mirrors.kernel.org/gnu/bash/bash-5.3.tar.gz) and dash `src/exec.c` and `src/eval.c` (https://git.kernel.org/pub/scm/utils/dash/dash.git/): the two implementations of `exec` compared above.
- yash manual, "Exec built-in" (https://magicant.github.io/yash/doc/_exec.html): a third `exec` option set.
- NVD CVE-2016-2779 and CVE-2024-21626 (https://services.nvd.nist.gov/rest/json/cves/2.0?cveId=CVE-2016-2779): the two vulnerabilities cited under Security.
