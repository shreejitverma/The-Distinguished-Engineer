---
type: playbook
track: [sde, distinguished]
level:
status: solid
last_reviewed:
sources:
  - "https://pubs.opengroup.org/onlinepubs/9799919799/basedefs/V1_chap12.html"
  - "https://pubs.opengroup.org/onlinepubs/9799919799/utilities/V3_chap01.html"
  - "https://pubs.opengroup.org/onlinepubs/9799919799/utilities/V3_chap02.html"
  - "https://pubs.opengroup.org/onlinepubs/9799919799/utilities/getopts.html"
  - "https://pubs.opengroup.org/onlinepubs/9799919799/utilities/mkdir.html"
  - "https://pubs.opengroup.org/onlinepubs/9799919799/utilities/ln.html"
  - "https://pubs.opengroup.org/onlinepubs/9799919799/utilities/mv.html"
  - "https://pubs.opengroup.org/onlinepubs/9799919799/utilities/kill.html"
  - "https://pubs.opengroup.org/onlinepubs/9799919799/utilities/wait.html"
  - "https://pubs.opengroup.org/onlinepubs/9799919799/idx/utilities.html"
  - "https://pubs.opengroup.org/onlinepubs/9799919799/functions/rename.html"
  - "https://pubs.opengroup.org/onlinepubs/9799919799/functions/mkdir.html"
  - "https://pubs.opengroup.org/onlinepubs/9799919799/functions/link.html"
  - "https://ftpmirror.gnu.org/bash/bash-5.3.tar.gz"
  - "https://man7.org/linux/man-pages/man2/rename.2.html"
  - "https://man7.org/linux/man-pages/man2/kill.2.html"
  - "https://raw.githubusercontent.com/coreutils/coreutils/master/doc/coreutils.texi"
  - "https://busybox.net/downloads/busybox-1.37.0.tar.bz2"
  - "https://specifications.freedesktop.org/basedir/latest/"
  - "https://no-color.org/"
  - "https://clig.dev/"
  - "https://google.github.io/styleguide/shellguide.html"
  - "https://raw.githubusercontent.com/freebsd/freebsd-src/main/include/sysexits.h"
  - "https://services.nvd.nist.gov/rest/json/cves/2.0?cveId=CVE-2014-6271"
  - "https://api.github.com/repos/ValveSoftware/steam-for-linux/issues/3671"
  - "https://api.github.com/repos/ValveSoftware/steam-for-linux/issues/3671/comments?per_page=100"
  - "https://www.shellcheck.net/wiki/SC2314"
  - "https://bats-core.readthedocs.io/en/stable/writing-tests.html"
  - "https://pubs.opengroup.org/onlinepubs/9799919799/utilities/readlink.html"
  - "https://pubs.opengroup.org/onlinepubs/9799919799/utilities/realpath.html"
  - "https://pubs.opengroup.org/onlinepubs/9799919799/utilities/printf.html"
  - "https://raw.githubusercontent.com/uutils/coreutils/main/src/uu/kill/src/kill.rs"
  - "https://raw.githubusercontent.com/uutils/coreutils/main/src/uucore/src/lib/features/signals.rs"
---

# Project: A Production CLI in Bash

> [!summary] Claim
> A production Bash CLI is a contract first (grammar, streams, exit statuses, settings precedence, on-disk atomicity, lock and signal behavior) and a program second, and the contract is real only when a test suite that runs on the oldest bash you support defends every line of it.

Part of [Projects](README.md) in [Shell and Unix Engineering](../README.md).

## TL;DR

- Mechanism: a thin launcher checks `BASH_VERSION` before any bash-only syntax is parsed and then sources the core; writes go to a staging file on the same filesystem and are published by `rename(2)` (replace) or `link(2)` (create if absent); a lock is a `mkdir`; long children run in the background under `wait` so that traps run at once.
- Rule: write down the exit status table, the stdout/stderr split, and the settings precedence before writing code, then make each line of that contract a test that fails when the line is broken.
- Trap: a trap does not run while the shell waits for a foreground command (POSIX.1-2024 XCU 2.12), a background child of a script without job control starts with `SIGINT` ignored, and `! cmd` inside a bats test never fails the test.
- Portability fact: macOS `/bin/bash` is 3.2.57 (as of 2026-11, measured on macOS 27.3), so the dialect stops short of associative arrays, `mapfile`, `${v,,}`, `wait -n`, and empty-array expansion under `set -u`; every other shell is refused with status 2.
- When not to use it: when the program passes about 100 lines (Google Shell Style Guide), needs typed data, concurrency beyond one lock, or sub-millisecond startup, write it in Go, Rust, or Python; the 590-line `stash` core here is a teaching exercise that already sits past that line.

## Mental model

```mermaid
flowchart TD
    A["argv + environment + stdin"] --> B{"Launcher guard:<br/>BASH_VERSION set?"}
    B -->|"no: dash, zsh, ksh, ..."| X["exit 2<br/>before any bash syntax is parsed"]
    B -->|yes| C["Resolve symlinks, source core,<br/>install traps: EXIT, HUP, INT, TERM"]
    C --> D["Parse global options<br/>then command"]
    D -->|"bad usage"| U["stderr diagnostic<br/>exit 2"]
    D --> E["Settings, lowest to highest:<br/>default, config file, env, option"]
    E --> F{"Command"}
    F -->|"set, del, get, ls"| G["Staging file in store/tmp<br/>publish: mv (replace) or ln (create)"]
    F -->|"run"| H["mkdir store/lock + pid file<br/>child in background, wait"]
    G --> Z["EXIT trap: remove staging file,<br/>release lock"]
    H --> Z
    H -->|"HUP INT TERM"| S["forward TERM to child,<br/>cleanup, re-raise signal"]
    S --> Z
    Z --> R["Exit status:<br/>0 1 2 3 4 5 6, or 128+N"]
```

An invocation first meets the guard, which exists because only bash may parse the core: a bash-only construct that a stricter shell rejects at parse time would otherwise kill the run before any diagnostic.
Past the guard the launcher resolves its own symlinks, sources the core, and installs the traps, so that every later exit path (success, `die`, signal) funnels through one cleanup function.
Option parsing and settings resolution are pure: they touch no file under the store, which is why a usage error never creates the store.
The two write paths differ only in the last step, `mv` for a replace and `ln` for a create-if-absent, and both publish a complete file in a single directory operation.
The `run` path holds a directory lock and keeps the child in the background, so a signal reaches the trap immediately, is forwarded, and the program dies of the same signal after cleaning up.

## How it works

### The contract

The project is `stash`, a key-value store in a directory, built as a production-grade bash program.
The specification is the table below, and the test suite (`stash.bats`, `dialect.bats`) is the definition of done.

| Command | Behavior | Exit statuses |
|---|---|---|
| `set [-n] KEY VALUE` | store `VALUE` (`-` reads stdin, byte exact); `-n` creates only if absent | 0, 2, 1, 6 with `-n` |
| `get KEY` | write the value to stdout, no added newline | 0, 3, 2, 1 |
| `del [-e] KEY` | remove; absent is success unless `-e` | 0, 3 with `-e`, 2, 1 |
| `ls [-0] [--format=plain\|json]` | keys, bytewise sorted | 0, 2 |
| `run [--] CMD...` | run `CMD` holding the lock, propagate its status | its status, 4, 127, or 128+N |
| `config` | effective settings and the source of each | 0, 2, 5 |

Statuses: 0 success, 1 runtime failure, 2 usage error, 3 not found, 4 lock timeout, 5 bad configuration, 6 key exists, 128+N death by signal N.
POSIX fixes only a few of these: a command that is not found is 127, one that is found but not executable is 126, and death by a signal is a value above 128 whose exact form is implementation-defined, with shells allowed to exceed 255 (POSIX.1-2024 XCU 2.8.2).
For utilities, 0 means success and values above 0 mean errors, and a conforming application should test for zero rather than for one specific error value (POSIX.1-2024 XCU 1.4, EXIT STATUS).
The choice of 2 for usage errors follows bash builtins and GNU tools; BSD `sysexits.h` defines `EX_USAGE` as 64 (the header fetched from FreeBSD main), and either is defensible as long as it is documented and tested.
Streams follow the clig.dev guidance: data on stdout, messages on stderr, zero on success (clig.dev, "The Basics").

### Launcher, guard, and symlinks

The launcher is written in the POSIX sh subset up to the guard, so that dash, zsh, ksh, mksh, yash, posh, and BusyBox ash can all execute it as far as the guard and print one line.
It cannot be one file, because a shell parses a construct before running it and a shell that does not know `local -n` or a bash-specific expansion may reject the whole compound command that contains it.
So the guard lives in a file whose syntax every shell understands, and the bash syntax lives in `stash-core.bash`, which only bash sources.
The parameter expansion `${BASH_VERSION-}` is POSIX (POSIX.1-2024 XCU 2.6.2), so every shell can evaluate the guard.

Installing the program as a symlink in `PATH` means `$0` names the link, not the file that sits next to the core.
`readlink -f` is not in POSIX (the POSIX.1-2024 `readlink` synopsis is `readlink [-n] file`, and `realpath` entered POSIX only in that edition), so the launcher follows links with plain `readlink` in a loop.
The loop needs no hop counter: the kernel already followed the whole chain to open the file, and refuses a chain longer than its limit before the shell starts.
On this host the macOS SDK header defines `MAXSYMLINKS` as 32 (`sys/param.h`, line 197), and a chain of 16 links failed here with "Too many levels of symbolic links" because the temporary directory sits under `/var`, itself a symlink to `private/var`, which doubled the count of resolutions.

```bash
#!/usr/bin/env bash
# stash: launcher (excerpt: header comments trimmed)
if [ -z "${BASH_VERSION-}" ]; then
  printf '%s\n' 'stash: error: this program requires bash 3.2 or newer' >&2
  exit 2
fi
stash_self=$0
while [ -L "$stash_self" ]; do
  stash_link=$(readlink "$stash_self") || exit 1
  case $stash_link in
    /*) stash_self=$stash_link ;;
    *)
      case $stash_self in
        */*) stash_self=${stash_self%/*}/$stash_link ;;
        *) stash_self=$stash_link ;;
      esac
      ;;
  esac
done
# ... derive stash_dir from stash_self, then:
. "$stash_dir/stash-core.bash" || exit 1
stash_main "$@"
```

### Grammar

Global options precede the command, each command has its own few options, and `--` ends options at either level.
That follows the Utility Syntax Guidelines: options precede operands (guideline 9), `--` ends options (guideline 10), and an option-argument is never optional (guideline 7) (POSIX.1-2024 XBD 12.2).
An option-argument is taken unconditionally, so `--store -x` names a directory called `-x`; the program makes the value absolute (`$PWD/-x`) so that no later tool can read it as an option.
The parser is a hand-written `case` loop instead of `getopts` because `getopts` has no long options; the sibling note [[Argument-Parsing-and-CLI-Design]] covers that trade-off, including GNU permutation and `POSIXLY_CORRECT`.
The cost of a hand-written loop is that grouped short options (`-vq`) are not supported, and only the three spellings `-v`, `-vv`, `-vvv` are.

### Settings: default, config file, environment, option

Each setting resolves in one function, from the highest source down: option, environment variable, config file, built-in default, with empty meaning unset.
`resolve_setting` assigns through `printf -v` and reads through indirect expansion `${!name-}`, both available in bash 3.2, so no `eval` is needed.
The effective value and its source are printable with `stash config`, which turns "why is it using that directory" into one command.

The config file is data, never code.
It is parsed with `read -r`, trimmed with parameter expansions, and only three keys are accepted; an unknown key, a line without `=`, or a bad value is status 5 with the file and line number.
A line such as `store=/x/$HOME/$(touch pwned)/y` yields that literal string and creates no file; the lab proves it by checking the file does not appear.
Sourcing a config file would hand its author the user's privileges, and the environment is no safer: CVE-2014-6271 (Shellshock) is the record of bash through 4.3 processing "trailing strings after function definitions in the values of environment variables" (NVD description).

Directory defaults follow the XDG Base Directory Specification: `$XDG_CONFIG_HOME` and `$XDG_DATA_HOME` when set and non-empty, otherwise `$HOME/.config` and `$HOME/.local/share`, and a relative value is invalid and must be ignored (freedesktop.org basedir spec, section 3 and the paragraph on absolute paths).
Color follows the `NO_COLOR` convention: when the variable is present and not empty, color is off, and the program also requires a terminal on stderr (no-color.org, clig.dev).
The lab proves the explicit `--color` option and `STASH_COLOR` ordering; it cannot prove the terminal check, because the suites run with no controlling terminal.

### Atomic publication

`set` never writes the destination.
It creates a staging file with `mktemp "$store/tmp/set.XXXXXX"` in a directory on the same filesystem as `data/`, writes the whole value there, and publishes it with one directory operation.
The staging directory must share a filesystem with the destination because `rename(2)` cannot cross one; POSIX requires the replace to be atomic (POSIX.1-2024 XSH `rename`, RATIONALE: "That specification requires that the action of the function be atomic"), and its description says a directory entry named `new` "shall remain visible to other threads throughout the renaming operation and refer either to the file referred to by new or old before the operation began".
Linux says the same in plainer words: the new path is "atomically replaced, so that there is no point at which another process attempting to access newpath will find it missing" (rename(2), man7.org).

Create-if-absent needs a different primitive, because `rename` replaces.
`ln` without `-f` is a hard link, and `link(2)` fails with `EEXIST` when the name exists (POSIX.1-2024 XSH `link`, ERRORS); POSIX `ln` without `-f` writes a diagnostic and does nothing more when the destination exists (POSIX.1-2024 XCU `ln`, DESCRIPTION).
So `set -n` publishes with `ln "$tmp" "$target"` and the kernel arbitrates racing creators: exactly one `link` succeeds, and the loser gets status 6 because the target exists.
If the filesystem cannot make hard links, `ln` fails and the target does not exist, and the program reports status 1 ("cannot create") rather than claiming the key exists.

```bash
# set (excerpt: argument parsing trimmed)
  tmp_file=$(mktemp "$store/tmp/set.XXXXXX") || die "$E_FAIL" 'cannot create a temporary file'
  if [ "$value" = - ]; then
    run_child ingest "$tmp_file" || die "$E_FAIL" 'cannot read standard input'
  else
    printf '%s' "$value" >"$tmp_file" || die "$E_FAIL" 'cannot write the temporary file'
  fi
  if [ "$if_absent" -eq 1 ]; then
    if ln -- "$tmp_file" "$target" 2>/dev/null; then
      log 2 info "created $key"
    elif [ -e "$target" ]; then
      die "$E_EXISTS" "key exists: $key"
    else
      die "$E_FAIL" "cannot create $key"
    fi
  else
    mv -f -- "$tmp_file" "$target" || die "$E_FAIL" "cannot store $key"
    tmp_file=''
    log 2 info "stored $key"
  fi
```

What atomicity does not buy: durability.
The shell has no per-file `fsync`, so after power loss the rename may be visible while the data is not; [[Atomic-Rename-and-fsync]] covers that gap, and the honest statement of `stash` is "readers never see a torn value", not "a value survives a crash".
A key that is a directory would make `mv` move the staging file inside it (the second form of POSIX `mv`: when the final operand names an existing directory the source is moved into it), so `set` refuses with status 1 before staging.

Values are bytes.
They travel through `cat` and `printf '%s'`, never through `read` or a command substitution, which would drop NUL bytes, a missing final newline, and trailing newlines respectively; the lab round-trips `a\0b\nc\0\377` (7 bytes) and compares with `cmp`.
The keys are a lowercase alphabet on purpose: on a case-insensitive filesystem (the macOS default) `B` and `b` would be one file, and this lab found that the hard way when its first sorting test lost a key.

### The lock

`run` is the one command that needs mutual exclusion over time, and its lock is `mkdir "$store/lock"`.
`mkdir` fails with `EEXIST` if the name exists (POSIX.1-2024 XSH `mkdir`, ERRORS) and creation is a single system call, which is what makes it a lock where `[ -e f ] || touch f` is not.
The owner writes its pid into `lock/pid`; a contender reads it and, if `kill -0` says the process is gone, renames the lock directory to `lock.stale.PID` (only one contender's `mv` succeeds), deletes it, warns, and retries.
Otherwise it waits in whole seconds (`sleep 1`, because POSIX `sleep` takes integers and fractional values depend on the implementation and, in BusyBox, on both `FEATURE_FANCY_SLEEP` and `FLOAT_DURATION`) until `--lock-timeout` (default 10, 0 means try once), then exits 4 and names the holder.

The protocol has a residual race that every pid-file lock shares: between reading the pid and the `mv`, the lock may be released and re-acquired by a live owner, and the steal then takes a live lock.
`lock_release` narrows the damage by deleting the lock only when `lock/pid` still names the releasing process.
`kill -0` also fails with `EPERM` for a live process owned by another user (kill(2), man7.org, ERRORS), which this code would misread as dead; the store is created 0700 under `umask 077`, so every legitimate contender has the store owner's uid, and that assumption is the reason the code is acceptable and the reason it must not be reused for a shared directory.
For the full treatment, including `flock(1)` (absent on macOS) and fencing, see [[Locking-and-Stale-Locks]] and [[flock]].

Single-key `set`, `get`, and `del` take no lock, deliberately: each is one atomic directory operation, so a lock would only add a failure mode.

### Signals and children

POSIX 2.12 says two things that shape the program.
First, "When a signal for which a trap has been set is received while the shell is waiting for the completion of a utility executing a foreground command, the trap associated with that signal shall not be executed until after the foreground command has completed", and a trapped signal during `wait` "shall cause the wait utility to return immediately with an exit status >128, immediately after which the trap associated with that signal shall be taken" (POSIX.1-2024 XCU 2.12).
Second, when job control is disabled, an asynchronous AND-OR list inherits `SIG_IGN` for `SIGINT` and `SIGQUIT` (same section), and its standard input is `/dev/null` unless an explicit redirection overrides it (POSIX.1-2024 XCU 2.9.3.1).

bash implements both.
`setup_async_signals` in `execute_cmd.c` sets `SIGINT` to `SIG_IGN` when `job_control == 0` (bash-5.3 `execute_cmd.c`, `setup_async_signals`), `async_redirect_stdin` opens `/dev/null` and `dup2`s it onto descriptor 0 (bash-5.3 `execute_cmd.c`, `async_redirect_stdin`), and `wait_builtin` sets `status = 128 + wait_signal_received` when a trapped signal interrupts it (bash-5.3 `builtins/wait.def`, `wait_builtin`).
The bash manual states the same foreground rule in its own words: "If Bash is waiting for a command to complete and receives a signal for which a trap has been set, it will not execute the trap until the command completes" (bash-5.3 `doc/bashref.texi`, Signals).

The consequences, each tested:

1. A script that runs a long child in the foreground cannot be stopped cleanly by `kill PID`: the trap waits for the child.
   `stash` therefore runs every long child (`run CMD` and the `cat` that reads stdin for `set KEY -`) with `"$@" <&0 &` and `wait`.
2. The explicit `<&0` is needed because the background child would otherwise read `/dev/null`; the lab pipes text into `run -- /bin/cat` and expects it back.
3. `SIGINT` forwarded to a background child is a no-op, because the child started with it ignored.
   The handler forwards `TERM` instead of `INT` and then dies of `INT` itself (status 130).
4. After cleanup the program re-raises: `trap - EXIT SIG; kill -s SIG $$`, so the caller's `wait` sees a death by signal (143, 130, 129) instead of an ordinary exit.
   If the signal was ignored on entry, the kill does nothing and the fallback `exit 128+N` keeps the conventional status.
5. `exec cat` inside `ingest` makes the background process cat itself; without `exec` the background process would be a subshell that dies on `TERM` and leaves `cat` reading the pipe.
6. `run` hands `exec -- CMD` to `run_child` for the same reason: the background process becomes the command, so the forwarded signal reaches it.
   The earlier `command -- CMD` worked on bash 5.1 and later, but bash 3.2.57 and 4.4.23 fork once more for `command` in the background, so the `TERM` killed that intermediate shell and orphaned the command; the Alpine matrix caught it (2026-12-03).

```bash
# on_signal and run_child (verbatim from stash-core.bash)
on_signal() {
  local fwd=$1
  if [ -n "$child_pid" ]; then
    got_sig=$1
    [ "$fwd" != INT ] || fwd=TERM
    kill -s "$fwd" "$child_pid" 2>/dev/null || :
  else
    die_by_signal "$1"
  fi
}
run_child() {
  local rc=0
  "$@" <&0 &
  child_pid=$!
  wait "$child_pid" || rc=$?
  if [ -n "$got_sig" ]; then
    wait "$child_pid" 2>/dev/null || :
    child_pid=''
    die_by_signal "$got_sig"
  fi
  child_pid=''
  return "$rc"
}
```

Not covered: `SIGKILL` and power loss run no trap, so a killed `set` leaves a file in `tmp/` that no reader can see and a killed `run` leaves a lock that the next contender recovers as stale.
A signal landing between the `fork` and the assignment to `child_pid` cleans up without signaling the child; the window is one statement wide and documented in the source.
`SIGPIPE` kills a writer silently and runs no cleanup, which is acceptable here because the commands that write to stdout (`get`, `ls`) own nothing to clean up.

### Diagnostics

Every message goes through `log`, which prints `PROG: tag: message` on stderr when the verbosity allows it (errors always; `-q` keeps only errors; `-v`, `-vv`, `-vvv` add info and debug).
`log` replaces every control byte in the message with `?` using the POSIX `cntrl` character class in a pattern substitution, so a hostile key such as an escape sequence followed by a newline and a forged "error:" line prints as one harmless line; see [[Terminal-Escape-Injection]].
Doing it at the sink, not at each call site, is the design point: one place to audit instead of every call site.
Errors and diagnostics are on stderr and data on stdout, so `stash get k >out` never mixes a warning into the value.

### Testing architecture

The tests are the specification in executable form: 40 in `stash.bats` and 5 in `dialect.bats`.
Each functional test calls `bash_family`, which sets `IS_BASH`; under any other shell family the helper itself asserts that the launcher refuses with status 2 and the exact message, and the test returns.
The tests that matter most are the discriminating ones:

- Atomic replace: record the inode, hold the old file open on a spare descriptor, run `set`, then require a new inode and require that the open descriptor still reads the old value; an in-place `>` would keep the inode and show the new value through the descriptor.
- Create-if-absent: eight racing `set -n` processes, exactly one exits 0, seven exit 6, and the stored value is the winner's.
- Lock: a holder that runs `exec /bin/sleep 30`, a contender with `-t 1` that must take at least one second and exit 4 naming the holder's pid, a dead pid that is stolen, a live pid and an empty owner file that are not.
- Signals: `TERM`, `INT`, and `HUP` to `run` must reach the child (the child pid must disappear), remove the lock, and end stash with 143, 130, and 129; `TERM` to a `set` blocked on a FIFO must leave no staging file and no key.
- Dialect: a table of probes with the release that introduced each feature, expecting failure below that release and success from it.

Process hygiene is part of the design.
Background processes close descriptor 3 because bats keeps its result channel there and hangs waiting for a holder (bats-core documentation, "File descriptor 3 (read this if Bats hangs)"), every started pid goes into a kill list for teardown, and the `INT` test starts the program under `set -m` because without job control the test's own background job would start with `SIGINT` ignored and the signal could not be tested at all.
ShellCheck found one real test bug during development: `! grep ...` in a bats test never fails the test unless it is the last command (SC2314), so three "must not contain" assertions had been asserting nothing until they were rewritten as `if grep -q ...; then false; fi`.

### Definition of done and review checklist

Definition of done: both bats files pass under every bash from 3.2 to the current release and under every other shell family (as a refusal), `shellcheck` with the lab configuration reports nothing, and `shfmt` leaves the files unchanged.

Review checklist for a production CLI in bash:

- [ ] The exit status table, stream split, and settings precedence are written down and each row has a test.
- [ ] `--help` and `--version` go to stdout with status 0; a usage error goes to stderr with status 2 and creates nothing.
- [ ] `--` is honored, an option-argument is taken unconditionally, and a path from a user is made absolute before any tool sees it.
- [ ] No `eval`, no sourcing of config or environment data, and no unquoted expansion outside a documented splitting site.
- [ ] Every user-controlled string is neutralized before it reaches a terminal, a log, or a command line.
- [ ] Writes stage on the same filesystem and publish by `rename` or `link`; nothing is edited in place; the durability gap is stated.
- [ ] Every temporary file and lock is released on success, error, and trapped signal, and a killed run is recoverable.
- [ ] A long child runs in the background under `wait`; signals are forwarded and re-raised; stdin is passed on explicitly.
- [ ] Destructive paths use `${var:?}` and `--`, and refuse a value that is empty, root, or a directory where a file belongs.
- [ ] The dialect floor is stated and enforced by a test; every feature newer than the floor is absent.
- [ ] Each test fails when the behavior it names is removed (inode, held descriptor, race, FIFO, exact statuses).

## Numbers and limits

| Quantity | Value | Source |
|---|---|---|
| Exit status of a signal death | above 128; bash, dash, and most shells use 128+N, ksh93 uses 256+N, yash 384+N | POSIX.1-2024 XCU 2.8.2; ksh93 and yash values measured in the shell matrix (2026-10) |
| Symlink resolutions per open | 32 on this macOS host | `MAXSYMLINKS` in the macOS SDK `sys/param.h`, line 197 (as of 2026-11) |
| Symlink chain that failed here | 16 links, because `/var` is itself a symlink (2 resolutions per hop) | measured here, macOS 27.3, `/bin/bash` 3.2.57 |
| `mktemp` names for 6 `X` | 56800235584 (62 to the 6th); 2176782336 (36 to the 6th) on a case-insensitive filesystem | macOS `mktemp(1)` manual page on this host; GNU coreutils: at least 3 `X` required |
| Key length | 1 to 128 characters of a-z, 0-9, `.`, `_`, `-` | design choice of `stash`, enforced by `valid_key` and tested at 128 and 129 |
| Lock timeout | default 10 s, maximum 9999 s, polling every 1 s | design choice of `stash` |
| Store permissions | 0700 directories, 0600 values | lab: `stash.bats` mode test under `umask 000` |
| Core size | 590 lines in `stash-core.bash` (`wc -l`) | measured; the Google guide says to rewrite scripts "more than 100 lines long" |
| Test suite | 45 tests; 10.9 s wall clock under `/bin/bash` 3.2.57 | measured here, one run, macOS 27.3 arm64, bats 1.14.0 |
| Process start, bash 3.2.57 | 2.6 ms for `bash -c true`, 4.1 ms for `stash --version`, 8.9 ms for `get`, 18 ms for `set` | measured here, 200 calls each, one run, not a benchmark (as of 2026-11) |
| Process start, bash 5.3.15 | 7.1 ms for `bash -c true`, 7.7 ms for `stash --version`, 12.4 ms for `get`, 20 ms for `set` | same method; the 5.3 binary is a Homebrew build (since updated to 5.3.20 on this host), so the gap says nothing about bash versions |

The two timing rows are the cost model for the decision in the principal's view: a bash CLI pays one interpreter start (2.6 ms bare under 3.2.57) plus about 1.5 ms to parse the launcher and core even for `--version`, and every `$(...)` or pipe stage it runs adds a `fork`.

## Portability

| Shell | Launcher guard | Dialect and behavior | Status |
|---|---|---|---|
| POSIX sh | the guard text uses only POSIX syntax: `[ ]`, `${v-}`, `printf`, `exit` | `pipefail` is in POSIX.1-2024 (`set -o pipefail`); `local` is not in the utility index and `printf` has no `-v` (synopsis: `printf format [argument...]`); `+=` and `${!name}` appear in no POSIX text read here | spec (POSIX.1-2024 XCU 2.6.2, `set`, `printf`, utility index) |
| macOS `/bin/bash` 3.2.57 | passes | all 45 tests pass; `printf -v`, `+=`, `${!n-}`, `=~`, `pipefail` work; `declare -A`, `mapfile`, `${v,,}`, `;&`, `wait -n`, and empty-array expansion under `set -u` fail | measured here |
| macOS `/bin/sh` (bash 3.2.57 in POSIX mode) and `bash --posix` | passes (`--version` prints and exits 0) | other commands in POSIX mode not run | measured here for `--version` only; the suite was not run with `LAB_SHELL=sh` or `bash --posix`, so behavior beyond `--version` in POSIX mode is not claimed |
| bash 5.3.15 | passes | `dialect.bats` 5 of 5 pass; the signal and lock paths were exercised by hand | measured here; `stash.bats` not run under 5.3 |
| zsh (native) and `zsh --emulate sh` | refuses, status 2, exact message | n/a | measured here (zsh 5.9.2 on this host) |
| dash | refuses, status 2 | n/a | measured here |
| ksh93u+ 2012-08-01 (`/bin/ksh`) | refuses, status 2 | n/a | measured here |
| ksh93u+m, mksh, yash, posh, BusyBox ash | `stash.bats` test 1 asserts the refusal for each family | n/a | asserted by the lab, not run here: none is installed on this host, so refusal under these shells is a lab assertion and not a measurement |

Bash-specific rows of the dialect table, with the release that introduced the feature (bash-5.3 `NEWS` and `CHANGES`):

| Feature | First bash release | Used by stash |
|---|---|---|
| `declare -A`, `mapfile`, `;&`, `${v,,}` | 4.0 (`NEWS`, sections for 4.0) | no |
| `wait -n` | 4.3 (`NEWS`, "The `wait` builtin has a new `-n` option") | no |
| `"${a[@]}"` of an empty array under `set -u` without an error | 4.4 (`CHANGES`, bash-4.4-rc2 section) | no: one scalar `tmp_file`, never an array |
| `printf -v`, `+=`, `${!n-}`, `=~`, `set -o pipefail` | present in 3.2 (probed here) | yes |

Utilities the program calls, and what differs by implementation:

| Utility | Use | Difference |
|---|---|---|
| `mktemp` | `mktemp "$store/tmp/set.XXXXXX"` | not in POSIX.1-2024: the utility index has no entry and `utilities/mktemp.html` returns 404; GNU requires at least three `X` in the last component (coreutils manual); BusyBox says the template must end with `XXXXXX` (`mktemp.c` usage text, 1.37.0); macOS `mktemp` creates the file with mode 0600 (macOS manual page on this host); the six-`X` template is accepted by all three |
| `ln` | hard link `ln -- "$tmp" "$target"` | POSIX: without `-f` an existing destination is a diagnostic and no replacement; GNU's `-T` (treat destination as a file) is not used because it is not portable |
| `mv` | `mv -f -- "$tmp" "$target"` | POSIX: a final operand that is an existing directory receives the source, hence the explicit directory check |
| `sleep` | `sleep 1` | POSIX takes integer seconds; GNU accepts floating point (coreutils manual); BusyBox 1.37.0 documents that the small build takes one integer and the fancy build, `FEATURE_FANCY_SLEEP` (default y), allows fractional numbers (`sleep.c` config text), but the fraction is parsed only when `FLOAT_DURATION` (default y, `libbb/duration.c`) is also enabled; the program uses integers |
| `ls -l` | mode string in tests (first 10 characters) | on this macOS host `ls -la` prints an `@` after the mode for files with extended attributes; only the first 10 characters are compared |
| `sort`, `cat`, `kill` | `LC_ALL=C sort`, `cat --`, `kill -0 PID`, `kill -s SIG PID` | POSIX `kill` has `-s signal_name` and recognizes the name `0` (`kill -s 0`); `kill -0 PID` is the XSI `-signal_number` form; uutils (Rust coreutils) `kill` parses a numeric signal with the same table that lists `EXIT` at index 0, so `kill -s 0` and `kill -0` are both accepted (uutils `kill.rs` and `uucore` `signals.rs` on the main branch, as of 2026-11; source read, not run) |

## Worked example

The lab is [lab](../labs/26-project-production-cli-in-bash/): `stash` and `stash-core.bash` (the program), `helpers.bash`, `stash.bats`, and `dialect.bats`.
The listing above shows excerpts; the files are the authority.

A session against a throwaway store (captured from the lab code under `/bin/bash` 3.2.57, 2026-11-29):

```console
$ stash -s "$D/store" set greeting hello
$ stash -s "$D/store" get greeting
hello
$ stash -s "$D/store" set -n greeting again
stash: error: key exists: greeting
[exit 6]
$ stash -s "$D/store" set 'Bad Key' x
stash: error: invalid key: Bad Key
Try 'stash --help' for usage.
[exit 2]
$ stash -s "$D/store" get missing
stash: error: no such key: missing
[exit 3]
$ stash -s "$D/store" ls --format=json
["greeting"]
$ stash --format=json ls
stash: error: unknown option: --format=json
Try 'stash --help' for usage.
```

Settings precedence with `STASH_CONFIG` pointing at a file that holds `store=$D/cfg-store` and `lock_timeout = 3` (tab separated in the real output, aligned here):

```console
$ stash config
store           $D/cfg-store    config
lock_timeout    3               config
color           auto            default
config_file     $D/config       env
$ STASH_STORE=$D/env-store stash config | head -1
store           $D/env-store    env
$ STASH_STORE=$D/env-store stash -s "$D/flag" -t 1 config | head -2
store           $D/flag         flag
lock_timeout    1               flag
```

Lock contention, with a holder running `stash run -- /bin/sleep 5` in the background:

```console
$ stash -s "$D/store" -t 1 run -- true
stash: error: lock held by pid HOLDER after 1s
[exit 4]
$ kill -TERM HOLDER; wait HOLDER; echo $?
143
$ ls "$D/store"
data  tmp
```

The `lock` directory is gone after the `TERM`: the handler forwarded the signal to the sleeping child, removed the lock, and re-raised.
`HOLDER` stands for the background holder's pid, which varies per run.

The test run, as printed by `LAB_SHELL=/bin/bash bats --tap stash.bats dialect.bats`, abbreviated:

```text
1..45
ok 1 the launcher prints the version under bash and refuses with status 2 under every other shell
ok 16 set replaces a value by rename: a new inode, and a reader holding the old file still sees the old value
ok 21 of 8 racing set -n calls exactly one wins and the stored value is the winner's
ok 36 a second run times out with status 4 after the timeout, naming the holder, while the first keeps the lock
ok 37 TERM, INT, and HUP to run reach the command, release the lock, and end stash by that signal
ok 40 TERM while set is blocked reading standard input removes the staging file and publishes nothing
ok 43 features newer than 3.2 are absent from old bash and present from the release that added them
ok 45 a trap waits for a foreground command, but a background child plus wait returns at once
```

All 45 passed in 10.9 s.
After the `exec --` change in `run` (2026-12-03) the same command again passed all 45 (about 11 s wall time), and the shell matrix passed all 45 under every shell of both images, bash 3.2.57 through 5.3.20 included.
bats 1.14.0 also printed warning BW01 for the tests that expect status 127 (`run -- nosuchcommand-xyz`, and `mapfile` under bash 3.2): it suggests `run -127`, and the warnings do not affect the result.

## Pitfalls

> [!warning] A trap waits behind a foreground command, and an EXIT trap alone leaves the child running
> Trigger: a script installs `trap cleanup TERM` (or relies on `trap cleanup EXIT`) and runs a long command in the foreground.
> Symptom with a `TERM` trap: `kill PID` (to the script only) does nothing until the command ends, so a supervisor times out and sends `SIGKILL`, and no cleanup runs (POSIX.1-2024 XCU 2.12; the bash manual states the same rule in its Signals section).
> Symptom with `EXIT` only: bash dies at once on `TERM` and runs the `EXIT` trap, and dash dies without running it (both measured here with a foreground `/bin/sleep 3` and a `TERM` after 1 second); in both the child keeps running, so a lock is released or leaked while the work it guarded continues.
> POSIX says the `EXIT` condition "may occur" when a signal kills the shell with the default action, so the behavior is implementation-defined (POSIX.1-2024 XCU `trap`).
> Fix: run the child in the background and `wait` for it, forward the signal, and re-raise after cleanup; `dialect.bats` measures both behaviors (the deferred trap fires at 3 seconds or later, the `wait` returns about 1 second in with status 143).

> [!warning] A background child ignores Ctrl-C and reads /dev/null
> Trigger: moving a child into the background to make the trap prompt, without job control.
> Symptom: `SIGINT` forwarded to the child is ignored, so the `wait` never returns; and the child sees an empty standard input.
> Fix: forward `TERM` for `INT`, and pass `<&0` explicitly (POSIX.1-2024 XCU 2.12 and 2.9.3.1; bash-5.3 `execute_cmd.c`, `setup_async_signals` and `async_redirect_stdin`).
> A probe on this host showed the effect: a child started with `set -m` took `INT` and one started without it ignored the signal.

> [!warning] Deleting a path built from an empty variable
> Trigger: `rm -rf "$ROOT/"*` where `ROOT` is empty because a path computation failed.
> Symptom: the glob becomes `/*`.
> The Steam client incident (ValveSoftware/steam-for-linux issue 3671, opened 2015-01-14, 266 comments as of 2026-11) reports a user whose files owned by their account were deleted after moving the Steam directory; commenters in the issue quote line 468 of `steam.sh` as `rm -rf "$STEAMROOT/"*` and trace an empty `STEAMROOT` to the line that computes it with `cd "${0%/*}" && echo $PWD`.
> The issue itself does not state a confirmed cause, so the attribution to that line is the commenters'.
> Fix: `${var:?}` on every destructive expansion (the lock steal uses `rm -rf -- "${store:?}/lock.stale.$$"`), `--` before operands, and a refusal of values that are empty or the root directory (`stash` rejects a store that normalizes to `/`).

> [!warning] Config or environment treated as code
> Trigger: `. "$config"` or `eval` on a file or variable the user does not fully control.
> Symptom: the file's author runs commands as the user; CVE-2014-6271 is the standing example for the environment (bash through 4.3 executed trailing code after a function definition in a variable's value, per the NVD record).
> Fix: parse `key=value` as data with `read -r`, allow a fixed key set, and reject the rest with a line number, as `load_config` does.
> Also remember that a non-interactive bash reads the file named by `BASH_ENV` before running a script (bash manual, `BASH_ENV`); see [[BASH_ENV-and-ENV]] for why that matters in privileged contexts.

> [!warning] Keys that differ only by case
> Trigger: a key namespace of mixed case stored as file names on a case-insensitive filesystem.
> Symptom: `set B` and `set b` write one file; this lab's first `ls` test printed four keys of five on macOS.
> Fix: restrict keys to lowercase (`valid_key`), or encode keys before using them as names.

> [!warning] `! command` in a bats test
> Trigger: `! grep -q pattern file` as a negative assertion.
> Symptom: the test passes even when `grep` succeeds, because bash does not trigger `errexit` for a negated command (ShellCheck SC2314).
> Fix: `run ! grep ...` on bats 1.5.0 or later, or `if grep ...; then false; fi`.

> [!warning] A command substitution strips what you stored
> Trigger: `v=$(stash get k)` for a value that ends in newlines or contains NUL.
> Symptom: trailing newlines are dropped (POSIX.1-2024 XCU 2.6.3), and a NUL byte cannot be held in a shell variable at all.
> Fix: have `get` write bytes exactly (it does) and have scripts redirect to a file, or use `-0` and a reader that handles it; never document `$(...)` as the way to read binary values.

> [!warning] An empty array under `set -u` on bash before 4.4
> Trigger: `"${tmp_files[@]}"` where the array has no elements, in a cleanup trap.
> Symptom: "unbound variable" aborts the trap on macOS bash 3.2.57 (measured here) and on any bash before 4.4 (`CHANGES`, bash-4.4-rc2: "no longer throws an unbound variable error"), so the cleanup that was meant to run never finishes.
> Fix: keep a scalar, or write `${a[@]+"${a[@]}"}`; `stash` holds at most one staging file in a scalar for exactly this reason.

> [!warning] `kill -0` as a liveness test
> Trigger: stealing a lock when `kill -0 "$pid"` fails.
> Symptom: `kill(2)` fails with `EPERM` for a live process owned by another user, so a live lock looks stale; also a reused pid makes a dead owner look alive.
> Fix: keep the lock directory private to one uid, or use `flock(1)` where it exists; do not widen the store's permissions without redoing this logic.

> [!warning] `mv` onto a directory moves into it
> Trigger: `mv -f tmp target` where `target` is an existing directory.
> Symptom: the value lands at `target/tmp-name` and the key never changes, with status 0 (POSIX.1-2024 XCU `mv`).
> Fix: test for a directory first, as `cmd_set` does, or use `mv -T` where it exists (GNU only).

## Security and robustness

Threat model: every input is untrusted data, namely arguments, standard input, the config file, and the environment; the store is private to one uid; a hostile process of the same uid is out of scope.

- Terminal and log safety: control bytes in diagnostics are replaced at the single output function; keys are validated against a fixed alphabet before they become file names, so there is no `..`, no leading `-`, no NUL, and no slash.
- Secrets: `set KEY VALUE` puts the value in `argv`, which other users can read in the process table on many systems; use `set KEY -` and stdin for secrets (see [[Secrets-in-argv-env-and-History]]).
  The store is created 0700 under `umask 077`, and each value is created 0600 by `mktemp`, so the files are private even when the caller's umask is `000` (tested).
- Temporary files: names come from `mktemp` in a private directory, not from `$$`, which GNU's manual calls predictable and "suffers from a race condition" (see [[Temporary-File-Attacks]]).
- Command resolution: `run` uses `exec --`, which runs only external programs, so a user command that happens to share a name with an internal function (or a shell builtin) runs the external program, but `PATH` is the caller's; do not run `stash` with an untrusted `PATH` or `BASH_ENV`.
- Failure containment: no `errexit`; every failure has an explicit status, and the strict-mode alternatives and their holes are in [[Unofficial-Strict-Mode-Critique]] and [[errexit-Semantics-and-Exceptions]].
- Crash safety: readers never see a torn value, and a killed writer leaves invisible staging files; there is no durability claim (no `fsync` from the shell), and a killed lock holder is recoverable by the stale-lock path.
- Output errors: a write to a closed standard output makes `get` fail with status 1, not 0 (tested with `>&-`).

## The principal's view

The decision is whether this program should be bash at all, and the answer is a threshold, not a taste.
Google's shell guide gives one: use shell for small utilities and wrappers, "if performance matters, use something other than shell", and a script "more than 100 lines long, or that uses non-straightforward control flow logic" should be rewritten in a more structured language "now" because "scripts grow".
By that rule `stash` should not be bash: the core is 590 lines and implements a lock, a signal protocol, a config parser, and an output sanitizer, all of which a Go or Python standard library provides.
It is bash here because the exercise is to prove mastery of what the shell actually does.

Use bash for a production CLI when the program mostly orchestrates other programs, must run where only a POSIX userland is guaranteed (CI steps, installers, bootstrap scripts, hooks), and has a small, stable interface.
Move to another language when you need typed structured data, a real argument parser with generated completion, concurrency beyond one lock, Windows, startup time that must not include an interpreter and its forks, or a team that cannot review shell.
The costs of staying in bash that this project made visible:

- The dialect floor is a policy decision: macOS ships 3.2.57, so every feature from 4.0 on (associative arrays, `mapfile`, case modification, `wait -n`) is off the table unless the product says "requires Homebrew bash".
  Dropping the floor trades portability for 100 lines of simpler code; write the decision into the README and keep the dialect test that enforces it.
- Output formats and exit statuses are an API that scripts depend on; version them like one (the table in this note is the specification, and a change to it is a breaking change).
- Distribution: a launcher plus a core file needs an install layout and symlink resolution; a single file is easier to ship by `curl` but cannot carry the guard, because the whole file is parsed by the shell that runs it.
- Testing: bash code is only as good as the oldest bash and the least-tested path; budget for a matrix and for tests that kill processes, race them, and hold files open, because those are the paths that fail in production.

When the design needs a service rather than a command (many concurrent writers, durability, remote access), stop: the right tool is a database or a purpose-built daemon, and the shell stays as the thin client.

## Interview questions

> [!question] L5: Why does `stash` stage a write in `store/tmp` instead of `/tmp`?
>
> > [!success]- Answer
> > The publish step is `rename(2)`, and `rename` cannot move a file across filesystems.
> > A staging file in `/tmp` (often a separate tmpfs) would make `mv` fall back to copy and delete, which is not atomic.
> > Staging inside the store also keeps the half-written file invisible to readers, because readers only look in `data/`.
> >
> > Follow-up: What does the program promise about a power failure right after the rename?

> [!question] L5: Why is the exit status for a usage error 2 and for "key not found" 3, not both 1?
>
> > [!success]- Answer
> > A caller needs to tell its own mistake (fix the command line), an expected absence (branch on it), and a runtime failure (retry or alert) without parsing stderr.
> > POSIX only fixes 126, 127, and the above-128 signal range, so the remaining values are a documented contract.
> > The table is published in `--help` and every row has a test, which is what makes it an API.
> >
> > Follow-up: What would you change if the CLI were used by a Kubernetes liveness probe?

> [!question] L5: Predict the output.
>
> ```bash
> trap 'echo trapped' TERM
> (sleep 1; kill -TERM $$) &
> sleep 3
> echo done
> ```
>
> > [!success]- Answer
> > It prints `trapped` and then `done`, both after about 3 seconds.
> > The shell is waiting for the foreground `sleep 3`, and a trap does not run until the foreground command completes (POSIX.1-2024 XCU 2.12).
> > If the `sleep 3` were `sleep 3 & wait`, the `wait` would return at about 1 second with status 143 and the trap would run right after.
> >
> > Follow-up: Which line of `run_child` is the fix, and why must the second `wait` exist?

> [!question] L6: Debug this script: a supervisor sends `TERM` to it, and the guarded job and the lock behave wrongly.
>
> ```bash
> #!/bin/bash
> lock=/var/run/job.lock
> trap 'rm -f "$lock"' EXIT
> [ -e "$lock" ] && exit 1
> touch "$lock"
> ./long_job
> ```
>
> > [!success]- Answer
> > There are three bugs.
> > First, only `EXIT` is trapped and `./long_job` runs in the foreground: under bash a `TERM` kills the shell and runs the trap, so the lock is removed while `long_job` keeps running, and under dash the trap does not run at all and the lock stays.
> > Second, `[ -e ] && exit` followed by `touch` is a check-then-create race; two copies can both pass the check, and `mkdir` is the atomic primitive.
> > Third, `SIGKILL` runs nothing, so a killed run needs a stale-lock rule such as a recorded pid that the next run tests.
> > The fix is `mkdir "$lock.d"`, `./long_job & wait`, handlers for `HUP INT TERM` that forward the signal to the job, clean up, and re-raise with `kill -s TERM $$` after `trap - TERM`.
> >
> > Follow-up: How does the next run decide the lock is stale, and what race remains?

> [!question] L6: Why does the handler forward `TERM` when it receives `INT`?
>
> > [!success]- Answer
> > The child runs as an asynchronous command of a script without job control, so it starts with `SIGINT` and `SIGQUIT` ignored (POSIX.1-2024 XCU 2.12; bash sets this in `setup_async_signals`).
> > An `INT` forwarded to it is discarded, and the parent's `wait` would never return.
> > `TERM` has its default action in the child, so it stops.
> > The parent still dies of `INT` after cleanup so its own caller sees status 130.
> >
> > Follow-up: What happens to a child that installs its own `SIGINT` handler?

> [!question] L6: How do you prove that `set` replaces a value atomically without relying on luck?
>
> > [!success]- Answer
> > A race test that hopes to catch a torn read is probabilistic and can pass on a broken implementation.
> > Assert the mechanism instead: record the inode, open the old file on a spare descriptor, run `set`, and require both a different inode and that the open descriptor still reads the complete old value.
> > An in-place write keeps the inode and changes what the descriptor sees, so it fails the test deterministically.
> >
> > Follow-up: What does this test not prove about crash safety?

> [!question] L7: Design the stale-lock protocol for a lock directory, and name its residual race and how you would remove it.
>
> > [!success]- Answer
> > The directory is created by `mkdir`, the owner writes its pid, and a contender that finds the owner dead renames the directory to a unique name (only one rename succeeds) and retries.
> > The race is that between reading the pid and the rename, the lock can be released and taken by a live owner, so the contender steals a live lock.
> > Narrowing it needs the owner to verify on release (done here) and a second check after the rename that the moved directory still names the dead pid, with a restore on mismatch, which is itself not atomic.
> > Removing it needs a kernel-held lock that dies with the process, so `flock(2)` on an open file, with the pid file demoted to a hint; a lock with side effects on shared storage also needs a fencing token that the resource checks.
> >
> > Follow-up: Why is `kill -0` unreliable as the liveness test, and what would you use on a shared directory?

> [!question] L7: The product owner wants `declare -A` and `mapfile` to cut 80 lines, so do you allow them?
>
> > [!success]- Answer
> > The deciding fact is who runs it: macOS `/bin/bash` is 3.2.57 (as of 2026-11), which has neither feature, so using them either breaks every Mac without a second bash or forces an install requirement.
> > If the audience is Linux CI only, bash 4.0 and later is a safe floor and the 80 lines are worth saving.
> > If the audience includes developer laptops, keep the floor at 3.2 and enforce it with the dialect test, which fails the build when a newer feature appears.
> > Whichever floor is chosen, write it in the README and make the launcher fail with one clear line below it.
> >
> > Follow-up: What would make you rewrite the tool in Go instead?

> [!question] L7: A CI job runs `stash run -- make test` and sometimes leaves a lock after a timeout kill, so what happened?
>
> > [!success]- Answer
> > A timeout wrapper that escalates to `SIGKILL` gives `stash` no chance to run its trap, so the lock directory stays; the next run recovers it only if the recorded pid is dead and not reused.
> > First check what signal the wrapper sends and to whom: a `TERM` to the process group reaches `make` and `stash` together, while a `TERM` to only `stash` is forwarded by `run_child`.
> > Then fix the escalation: send `TERM`, wait longer than the child's shutdown time, and only then `KILL`.
> > Finally verify the stale path with a dead pid and a pid held by an unrelated live process, because the second case never goes stale.
> >
> > Follow-up: How would you detect pid reuse?

> [!question] L5: Under bash 3.2.57, what does this script print?
>
> ```bash
> set -u
> a=()
> printf '[%s]\n' "${a[@]}"
> echo "status $?"
> ```
>
> > [!success]- Answer
> > The `printf` line fails with "a[@]: unbound variable" and the non-interactive shell exits, so `echo` never runs.
> > bash 4.4 and later accept the empty expansion, and the program would print `[]` and `status 0`.
> > This is why `stash` keeps its single staging file in a scalar and `dialect.bats` asserts the failure below 4.4.
> >
> > Follow-up: Write the form that works on every bash.

## Related

Prerequisites: [[Project-POSIX-Subset-Shell-in-C]]

Next: [[Project-Legacy-Script-Rescue]]

See also: [[Argument-Parsing-and-CLI-Design]], [[Configuration-Precedence]], [[Logging-from-Scripts]], [[Cleanup-Traps-and-Re-Raising-Signals]], [[Deferred-Traps-and-Signal-Safety]], [[Background-Jobs-and-wait]], [[Locking-and-Stale-Locks]], [[flock]], [[Atomic-Rename-and-fsync]], [[Atomic-Writes]], [[mktemp]], [[Temporary-File-Attacks]], [[Terminal-Escape-Injection]], [[Exit-Status-and-Wait-Status]], [[Idempotent-Scripts]], [[bats-core]], [[ShellCheck-Warning-Families]], [[shfmt]], [[Unofficial-Strict-Mode-Critique]], [[Shell-Feature-Portability-Map]], [[Secrets-in-argv-env-and-History]], [[BASH_ENV-and-ENV]]

## Further reading

- POSIX.1-2024 XCU 2.12 Signals and Error Handling (https://pubs.opengroup.org/onlinepubs/9799919799/utilities/V3_chap02.html): the deferred-trap and `wait` rules that decide the signal design.
- POSIX.1-2024 XBD 12.2 Utility Syntax Guidelines (https://pubs.opengroup.org/onlinepubs/9799919799/basedefs/V1_chap12.html): the grammar a CLI should keep.
- POSIX.1-2024 XSH `rename`, `link`, and `mkdir` (https://pubs.opengroup.org/onlinepubs/9799919799/functions/rename.html): the atomic primitives under every publish and lock.
- bash 5.3 source: `execute_cmd.c` (`setup_async_signals`, `async_redirect_stdin`), `builtins/wait.def`, `trap.c` (https://ftpmirror.gnu.org/bash/bash-5.3.tar.gz): how asynchronous children and trapped signals work.
- bash 5.3 `NEWS` and `CHANGES` (same tarball): the release in which each dialect feature appeared.
- rename(2) and kill(2) (https://man7.org/linux/man-pages/man2/rename.2.html): the Linux statement of atomic replacement and of `EPERM` for signal 0.
- XDG Base Directory Specification (https://specifications.freedesktop.org/basedir/latest/): the default directories and the absolute-path rule.
- Command Line Interface Guidelines (https://clig.dev/): stdout, stderr, exit status, and color conventions.
- Google Shell Style Guide (https://google.github.io/styleguide/shellguide.html): the 100-line threshold for leaving shell.
- NVD CVE-2014-6271 (https://services.nvd.nist.gov/rest/json/cves/2.0?cveId=CVE-2014-6271): the record for treating the environment as data.
- ValveSoftware/steam-for-linux issue 3671 (https://github.com/ValveSoftware/steam-for-linux/issues/3671): the primary account of an `rm -rf` on an empty variable.
- bats-core writing tests (https://bats-core.readthedocs.io/en/stable/writing-tests.html): `run`, `$BATS_TEST_TMPDIR`, and the descriptor 3 hang.
- ShellCheck SC2314 (https://www.shellcheck.net/wiki/SC2314): why negation does not fail a bats test.
