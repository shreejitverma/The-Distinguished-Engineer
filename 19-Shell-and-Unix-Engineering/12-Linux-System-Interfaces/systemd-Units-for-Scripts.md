---
type: concept
track: [sde, distinguished, low-latency, cloud-ai]
level:
status: solid
last_reviewed:
sources:
  - "https://www.freedesktop.org/software/systemd/man/latest/systemd.service.html"
  - "https://www.freedesktop.org/software/systemd/man/latest/systemd.exec.html"
  - "https://www.freedesktop.org/software/systemd/man/latest/systemd.unit.html"
  - "https://www.freedesktop.org/software/systemd/man/latest/systemd.kill.html"
  - "https://www.freedesktop.org/software/systemd/man/latest/systemd.timer.html"
  - "https://www.freedesktop.org/software/systemd/man/latest/systemd.time.html"
  - "https://www.freedesktop.org/software/systemd/man/latest/systemd.syntax.html"
  - "https://www.freedesktop.org/software/systemd/man/latest/systemd.special.html"
  - "https://www.freedesktop.org/software/systemd/man/latest/systemd.resource-control.html"
  - "https://www.freedesktop.org/software/systemd/man/latest/systemd-system.conf.html"
  - "https://www.freedesktop.org/software/systemd/man/latest/systemd-run.html"
  - "https://www.freedesktop.org/software/systemd/man/latest/systemd-analyze.html"
  - "https://www.freedesktop.org/software/systemd/man/latest/systemd-escape.html"
  - "https://www.freedesktop.org/software/systemd/man/latest/systemd-notify.html"
  - "https://www.freedesktop.org/software/systemd/man/latest/sd_notify.html"
  - "https://www.freedesktop.org/software/systemd/man/latest/sd_booted.html"
  - "https://www.freedesktop.org/software/systemd/man/latest/systemctl.html"
  - "https://raw.githubusercontent.com/systemd/systemd/main/src/core/load-fragment.c"
  - "https://raw.githubusercontent.com/systemd/systemd/main/src/basic/env-util.c"
  - "https://raw.githubusercontent.com/torvalds/linux/master/fs/inode.c"
  - "https://man7.org/linux/man-pages/man2/open.2.html"
  - "https://pubs.opengroup.org/onlinepubs/9799919799/utilities/V3_chap02.html"
  - "https://services.nvd.nist.gov/rest/json/cves/2.0?cveId=CVE-2023-26604"
  - "https://services.nvd.nist.gov/rest/json/cves/2.0?cveId=CVE-2021-33910"
  - "https://raw.githubusercontent.com/ksh93/ksh/v1.0.10/NEWS"
  - "https://raw.githubusercontent.com/ksh93/ksh/v1.0.10/src/cmd/ksh93/bltins/cflow.c"
  - "https://raw.githubusercontent.com/ksh93/ksh/v1.0.10/src/cmd/ksh93/sh/fault.c"
  - "https://man7.org/linux/man-pages/man7/cgroups.7.html"
---

# systemd Units for Scripts

> [!summary] Claim
> A systemd service is not a shell session: the manager builds an argv vector with its own quoting and substitution rules, execs it in a fresh environment (standard input on `/dev/null`, standard output on a socket, `SIGPIPE` ignored, a fixed `PATH`) inside a new control group, and judges your script only by how its main process ended, so a script that works from a terminal needs a unit that states its type, its exit codes, its stop behavior, and its sandbox explicitly.

Part of [Linux System Interfaces](README.md) in [Shell and Unix Engineering](../README.md).

## TL;DR

- Mechanism: PID 1 forks, the child applies the execution context (credentials, limits, namespaces, environment, standard descriptors) and calls `execve()` on an argv vector parsed from `ExecStart=`; the unit's result is derived from the main process's wait status or its `sd_notify` messages (`systemd.exec(5)` "Process Exit Codes", `systemd.service(5)` `Type=`).
- Rule: write each `Exec*=` line as an argv vector (no pipes, no redirections, `%%` for a percent sign, `$$` for a dollar sign), set `Type=exec` or `Type=oneshot` explicitly, make the script exit 0 on success and non-zero otherwise, and prove it with `systemd-analyze verify` and `systemd-run --pipe --wait` before it ships.
- Trap: under a unit, `echo x > /dev/stderr` fails on Linux (standard error is a socket), `read` sees end-of-file at once, `HOME` is unset without `User=`, a writer to a closed pipe gets `EPIPE` not death, and `"$VAR"` in `ExecStart=` still splits at whitespace.
- Portability: units, `systemctl`, `systemd-run` and `systemd-analyze` exist only on Linux systems running systemd (and a directive newer than the manager is ignored with only a log warning); the script itself should stay POSIX `sh` so it also runs on macOS, containers without systemd, and under `cron`.
- When not to use it: for a one-shot command on a machine you are already logged into, for portable tooling that must run on macOS, BSD or a container with no init, and for anything whose lifecycle is richer than "start, ready, stop" (write a real daemon that speaks `sd_notify` instead of a long shell script).

## Mental model

```mermaid
flowchart LR
  U["unit file and drop-ins<br/>Unit, Service, Install"] --> M["manager PID 1<br/>parse, order, queue a job"]
  T["timer, path or socket unit<br/>trigger"] --> M
  M --> F["fork<br/>child joins the unit cgroup"]
  F --> C["exec context<br/>User, rlimits, namespaces,<br/>environment, stdin stdout stderr"]
  C --> X["execve of the argv vector<br/>no shell unless you name one"]
  X --> S["your script<br/>stdin is /dev/null<br/>stdout is a socket"]
  S -->|"wait status or READY=1"| M
  M --> R["SERVICE_RESULT<br/>Restart= decision<br/>OnFailure= and OnSuccess="]
  M -->|"stop: KillSignal then SIGKILL"| K["every process in the cgroup"]
```

A unit file and its drop-ins are parsed by the manager, which queues a job for the unit and its ordered dependencies; a timer, path or socket unit can enqueue the same job.
For a service the manager forks, and the child sets up its control group and the rest of the exec context, which is why a step that fails there (a missing user, a read-only path) ends the child with a status in the 200 to 245 range before your binary ever runs.
The child then calls `execve()` on the parsed argv vector, so your script is the main process with a socket for output and `/dev/null` for input.
When the main process ends, or sends `READY=1`, or a timeout fires, the manager records a `$SERVICE_RESULT`, applies the `Restart=` table, and may start `OnFailure=` units; on stop it signals every process in the cgroup, not only the main one.

## How it works

### Unit files, names, and where they live

A unit is a file named `NAME.TYPE`; the types are `.service`, `.socket`, `.device`, `.mount`, `.automount`, `.swap`, `.target`, `.path`, `.timer`, `.slice` and `.scope` (`systemd.unit(5)`).
The prefix may contain ASCII letters, digits and the characters `:`, `-`, `_`, `.` and `\`, and the whole name must not exceed 255 characters (`systemd.unit(5)`).
System units are searched in `/etc/systemd/system`, then `/run/systemd/system`, then `/usr/lib/systemd/system`; per-user units live under `~/.config/systemd/user` (`systemd.unit(5)` load path tables).
A drop-in directory `foo.service.d/` holds `*.conf` files that add to or override settings without editing the vendor file, and `foo-.service.d/` applies to every `foo-*.service` (`systemd.unit(5)`).
The manager reads unit files at `daemon-reload`, not when you save them, so an edited file is ignored until `systemctl daemon-reload` runs (`systemctl(1)` `daemon-reload`, and the note under `status` about files changed on disk).
Unknown directives only log a warning and the unit still loads; a directive or section prefixed `X-` is ignored entirely (`systemd.unit(5)`), which is how a unit written for a newer systemd degrades silently on an older one.

A template unit has `@` before the suffix (`backup@.service`); the string between `@` and the suffix is the instance, available as `%i` (escaped form) and `%I` (unescaped form), and `%p`, `%n`, `%N`, `%t`, `%S`, `%%` and the rest of the specifier table are replaced when the unit is loaded (`systemd.unit(5)` "Specifiers").
Escaping maps any byte except NUL into the unit-name alphabet: `/` becomes `-`, every byte that is not an ASCII alphanumeric or `:`, `_`, `.` becomes a C-style `\xNN` escape, and a leading `.` is escaped too; for paths a leading, trailing or duplicate `/` is dropped first, and `/` alone is `-` (`systemd.unit(5)` "String Escaping for Inclusion in Unit Names", `systemd-escape(1)`).
`unit-escape.sh` in the lab models exactly that algorithm and is checked against the examples printed in those two pages, plus a round trip of every byte value from 1 to 255.
The test starts the shell under `LC_ALL=C` so yash preserves those bytes when decoding its arguments.

### Ordering is separate from requirement

`Wants=` and `Requires=` pull other units into the transaction, but "requirement dependencies do not influence the order in which services are started or stopped"; ordering needs `After=` or `Before=` (`systemd.unit(5)` `Wants=`).
Without `After=`, `foo.service` pulling in `bar.service` with `Wants=` starts both "simultaneously and without any delay between them" (`systemd.unit(5)`).
Service units get default dependencies unless `DefaultDependencies=no`: `Requires=` and `After=` on `sysinit.target`, `After=` on `basic.target`, and `Conflicts=` plus `Before=` on `shutdown.target` (`systemd.service(5)` "Default Dependencies").
For "after the network is up" the target to order against is `network-online.target`, pulled in with `Wants=`; `network.target` is passive and "usually does not delay execution much", and `network-online.target` is only meaningful during the original start-up, not as a connectivity monitor (`systemd.special(7)`).

### Service types decide when "started" is true

| `Type=` | The manager considers the unit started | What a script author must know (source: `systemd.service(5)` `Type=`) |
| --- | --- | --- |
| `simple` (default when `ExecStart=` is set) | right after `fork()`, before `execve()` | `systemctl start` succeeds even when the binary is missing or `User=` does not exist |
| `exec` | right after `execve()` succeeded | a missing binary or user makes `systemctl start` fail; recommended for long-running scripts |
| `oneshot` | when the main process exits | several `ExecStart=` lines allowed, run in order; the unit is `inactive` afterwards unless `RemainAfterExit=yes`; the start timeout is off by default |
| `forking` | when the process started by the manager exits | discouraged; give `PIDFile=` or the manager guesses the main PID (`GuessMainPID=`) |
| `notify`, `notify-reload` | when the service sends `READY=1` | needs `NotifyAccess=`; the manager forces `main` if it is `none` |
| `dbus`, `idle` | bus name acquired, or after other jobs (5 s cap) | rarely right for a script |

`systemd-run` creates a `simple` service by default, so a typo'd command still "starts"; pass `--property=Type=exec` or `--service-type=exec` to get the failure (`systemd-run(1)`).
When the setup in the child fails before `execve()`, the child exits with a systemd-specific status (`203` for a failed `execve()`, `217` for a user or group problem, `226` for namespace setup, `228` for the seccomp filter and so on, 66 named statuses in all) and `exec` or `oneshot` units report it (`systemd.exec(5)` "Process Exit Codes"); the lab's `service-result.sh name 203` prints `EXEC`.
The LSB suggests that codes 200 and above are reserved for implementations, and systemd uses them for exec-time failures, so a script of your own that calls `exit 203` looks exactly like an `execve()` failure in logs.

### How an `ExecStart=` line becomes an argv vector

There are two stages, and both differ from a shell.
At load time `config_parse_exec()` in `src/core/load-fragment.c` splits the line into words with `extract_first_word_and_warn()` using `EXTRACT_UNQUOTE|EXTRACT_CUNESCAPE`, so quotes are removed and C-style escapes are decoded once, before anything is substituted.
It strips the executable's prefix characters in a loop (`-` ignore failure, `:` no environment expansion, `|` run through the user's shell, `+` full privileges, `!` keep sandboxing but skip the user and group change, `@` separate `argv[0]`), and it treats an unquoted lone `;` as a separator between command lines and a literal `\;` as the one-character argument `;` (`config_parse_exec()` comments and the `\;` check; `systemd.service(5)` "Command lines" table of prefixes).
At exec time `replace_env_argv()` in `src/basic/env-util.c` walks the already-unquoted words:

- a word that starts with `$` but not `${` or `$$` is a whole-word reference; its value is split on whitespace with `EXTRACT_RELAX|EXTRACT_UNQUOTE` and spliced in as zero or more words, so an unset variable removes the word and a value with spaces becomes several arguments;
- any other word goes through `replace_env_full()` with flags 0, which replaces `${NAME}` with the exact value (one word, however many spaces it holds) and `$$` with one `$`, and leaves any other `$` alone because braceless names are only enabled by a flag that this call does not pass.

Consequences, each reproduced by `execstart-argv.sh` in the lab and traceable to those functions: there is no pipe, redirection, `&`, command substitution or globbing (`echo / >/dev/null & \; ls` is five arguments after `echo`, the example printed in `systemd.service(5)`); `"$VAR"` in double quotes still splits, because the quotes were removed before the substitution stage; `${VAR}` never splits; `x$HOME` is the literal text `x$HOME`; and a word that is just `$` disappears.
The executable itself must be an absolute path or a bare name searched in a fixed compiled-in list (`/usr/local/bin`, `/usr/bin` and the `sbin` counterparts on split-bin systems, queryable with `systemd-path search-binaries-default`), never a variable and never the script's own `PATH` (`systemd.service(5)` "Command lines").
A literal `%` in a command line is the start of a specifier (`systemd.service(5)`: the command line accepts `%` specifiers; `systemd.unit(5)`: `%%` is a single percent sign, and a specifier must be known and resolvable for the setting to be valid).
Because `%s` is a known specifier (the shell of the user running the manager), `date +%s` is not an error: it silently becomes `date +` followed by a shell path, and the portable spelling is `date +%%s`.
For a pipeline write the shell explicitly, as the man page does: `ExecStart=sh -c 'dmesg | tac'`; the `|` prefix instead asks for the user's default shell, "which isn't deterministic".

### The environment a script starts with

The block is assembled, later sources winning, from: manager defaults (`DefaultEnvironment=`, kernel `systemd.setenv=`, `systemctl set-environment`), variables the manager sets itself, the manager's own environment filtered by `PassEnvironment=` for system services, `Environment=`, `EnvironmentFile=`, and PAM variables when `PAMName=` is used; `UnsetEnvironment=` is applied last, after command-line expansion (`systemd.exec(5)` "Environment Variables in Spawned Processes").
Services of the system manager "generally do not inherit environment variables set for the service manager itself", and `systemd-run -P env` prints the effective block.
What is set (`systemd.exec(5)`): `PATH` to the fixed `/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin` for the system manager, `LANG` from `locale.conf`, `USER` always, `HOME`, `LOGNAME` and `SHELL` only for units with `User=` (and `SetLoginEnvironment=` unset or true), `INVOCATION_ID` (a fresh 128-bit id per activation), `NOTIFY_SOCKET`, `JOURNAL_STREAM` when output is on the journal, `TERM` only for units attached to a terminal, `MAINPID` for control commands such as `ExecReload=`, `CREDENTIALS_DIRECTORY` and the `RUNTIME_DIRECTORY` family when those settings are used.
For `ExecStop=` and `ExecStopPost=` the manager adds `SERVICE_RESULT`, `EXIT_CODE` and `EXIT_STATUS`; for units started through `OnFailure=` or `OnSuccess=` it adds `MONITOR_SERVICE_RESULT`, `MONITOR_EXIT_CODE`, `MONITOR_EXIT_STATUS`, `MONITOR_INVOCATION_ID` and `MONITOR_UNIT`, but not when several services share one handler (use a template handler such as `OnFailure=handler@%n.service`).
Timer-started and path-started units get best-effort `TRIGGER_UNIT` and related variables, which are lossy because coalesced triggers report only one of them, with no guarantee which (`systemd.exec(5)` `$TRIGGER_UNIT`, added in 252).

`Environment=` performs no variable expansion (`$` has no meaning inside it) but does expand specifiers; `EnvironmentFile=` reads `NAME=value` lines, ignores lines without `=` and lines starting with `#` or `;`, parses an unquoted value with POSIX-shell backslash rules but keeps interior whitespace and quotes that follow the first non-blank character, and fails the start if the file is missing unless the path is prefixed with `-` (`systemd.exec(5)`).
That is not what `. file` does: `FOO=a b` sets `FOO` to `a b` here and runs a command `b` with `FOO=a` in a shell.
Environment variables are also readable by unprivileged clients over D-Bus and inherited across setuid boundaries, so the man page tells you to pass secrets with `LoadCredential=` and the `$CREDENTIALS_DIRECTORY` files instead.

### Standard descriptors, signals, and the terminal

`StandardInput=` defaults to `null`, so descriptor 0 is `/dev/null` and a `read` returns end-of-file immediately; `StandardOutput=` and `StandardError=` default to `journal` via `DefaultStandardOutput=`, and there is no controlling terminal unless `tty` is selected (`systemd.exec(5)`).
When output goes to the journal or the kernel log, "stdout (or stderr, see below) will be an AF_UNIX stream socket, and not a pipe or FIFO that can be reopened", so `echo hello > /dev/stderr` "will not work" and `echo hello >&2` must be used (`systemd.exec(5)` `StandardOutput=`; `systemd-run(1)` repeats the warning for `--pipe`).
The kernel reason on Linux (inferred from the sources named here, not run against a unit): `/dev/stderr` leads through `/proc/self/fd/2` to the socket's inode, and `open(2)` lists `ENXIO` for "the file is a UNIX domain socket"; in `fs/inode.c`, `inode_init_always_gfp()` installs `no_open_fops` (whose `open` returns `-ENXIO`) and `init_special_inode()` leaves `S_IFSOCK` inodes with it ("leave it no_open_fops").
macOS behaves differently because `/dev/stderr` is `/dev/fd/2` there and opening it duplicates descriptor 2: the lab's `sockrun` helper (a socketpair for descriptors 1 and 2, `/dev/null` for 0) measured `echo lost > /dev/stderr` succeeding with status 0 on the macOS host, so the bug is invisible when you test on a Mac.
On Linux the lab asserts `ENXIO` from the shell-independent `fd-probe open /dev/stderr` and, for the shell redirection itself, only that the text is lost and the status is nonzero (ksh93 is recorded only, because it may open `/dev/stderr` itself); this author ran that arm only on the macOS host.

`IgnoreSIGPIPE=` defaults to true "since `SIGPIPE` is generally only useful in shell pipelines" (`systemd.exec(5)`), and an ignored signal stays ignored across `execve()`.
POSIX adds that signals "ignored on entry to a non-interactive shell cannot be trapped or reset" (POSIX.1-2024 XCU `trap`), so a script cannot restore the default and a writer to a closed pipe gets `EPIPE` from `write()` instead of being killed; what it then does is its own business (see [[SIGPIPE-and-EPIPE]]).
The lab's `fd-probe sigpipe` shows `default` outside `sockrun` and `ignored` inside it, through the shell under test.
POSIX XCU 2.12 also says commands inherit the shell's signal actions except that asynchronous lists without job control inherit `SIGINT` and `SIGQUIT` as ignored.

### How the end of the main process is classified

POSIX.1-2024 XCU 2.8.2 says a command terminated by a signal gets an exit status greater than 128 and that shells "are permitted to assign an exit status greater than 255", so a shell that reports a signalled child hides the signal from whatever waits on the shell.
systemd reads the real wait status of the main process: `$EXIT_CODE` is `exited`, `killed` or `dumped`, and `$EXIT_STATUS` is the number or the signal name (`systemd.exec(5)` Table 7 "Summary of possible service result variable values"; Table 6 lists the `$SERVICE_RESULT` values).
A clean exit is status 0, any status listed in `SuccessExitStatus=`, and, except for `Type=oneshot`, death by `SIGHUP`, `SIGINT`, `SIGTERM` or `SIGPIPE` (`systemd.service(5)` `Restart=`).
So a shell script that dies from an untrapped `SIGTERM` is a clean stop, while the same script with `trap 'exit 143' TERM` exits with status 143, an unclean exit code, and `Restart=on-failure` restarts it (when the exit was not the result of `systemctl stop`) unless `SuccessExitStatus=143` is set.
The lab's `service-result.bats` runs the shell under test as the main process behind a small `wait-status` helper and feeds the real result to the model: `exit 143` and the trap give `exited 143`, `kill -TERM $$` gives `killed TERM`, and the model then prints `result=exit-code restart=yes` for the first and `result=success restart=no` for the second under `Restart=on-failure`.
A nested shell adds another hop: an outer shell reports a signalled child as `143`, so the manager sees `exited 143` rather than `killed TERM`, except ksh93u+ 2012, where an exit status of 256 plus N makes the shell kill itself with signal N (measured on the macOS host with `/bin/ksh`, 2026-11).
ksh93u+m dropped that re-raise: its NEWS entry of 2020-06-08 says that when the last program run by a script exits with a signal "ksh itself now exits normally instead of repeating that same signal" and that "using 'exit x' for x > 256 no longer makes ksh issue a signal", and in 1.0.10 `b_return()` in `src/cmd/ksh93/bltins/cflow.c` keeps only the low 8 bits for `exit`, so an outer `exit $?` with `$?` at 271 exits with status 15, while a script that simply ends after the signalled child exits 143 (`sh_done()` in `sh/fault.c`) (source reading of the 1.0.10 tag: `n = (int)(l & SH_EXITMASK)` in `b_return()`, and `sh_done()` re-raises only when the status carries `SH_EXITSIG` for the last signal the shell itself received; not run here, because no ksh93u+m is installed on the host).
Signal exit statuses in shells are 128 plus N in most shells, 256 plus N in ksh93 and 384 plus N in yash, and a status above 255 is truncated by `exit` (shell matrix, 2026-10); see [[Exit-Status-and-Wait-Status]] and [[Cleanup-Traps-and-Re-Raising-Signals]].
Whether `sh -c 'a; b'` leaves your script as the main process or forks it depends on the shell (bash 5.1 and later, zsh, ksh93, yash and BusyBox ash exec the last command; dash, mksh, posh and bash 4.4 and older fork it, shell matrix), which decides which process `$MAINPID` names.

| `Restart=` | Restarts after | Does not restart after |
| --- | --- | --- |
| `no` (default) | nothing | everything |
| `on-success` | clean exit | unclean exit, unclean signal, timeout, watchdog, OOM kill |
| `on-failure` | unclean exit, unclean signal, timeout, watchdog, OOM kill | clean exit |
| `on-abnormal` | unclean signal, timeout, watchdog, OOM kill | any exit code, clean or not |
| `on-abort` | unclean signal only | exit codes, timeouts, watchdog, OOM kill |
| `on-watchdog` | watchdog only | everything else |
| `always` | everything | nothing (but `Type=oneshot` rejects `always` and `on-success`) |

That table is "Table 1" of `systemd.service(5)` and is the data the lab's `Table 1 of systemd.service(5)` test checks cell by cell.
`RestartPreventExitStatus=` blocks a restart for listed statuses and `RestartForceExitStatus=` forces one; a manual `systemctl stop` never restarts.

### Starting, stopping, and cleaning up

`ExecCondition=` runs before `ExecStartPre=`: exit 1 through 254 skips the unit without marking it failed, 255 or an abnormal end fails it (`systemd.service(5)`, added in 243).
`ExecStartPre=` may not start long-running processes because everything it forks "will be killed before the next service process is run".
If any `ExecStartPre=`, `ExecStart=` or `ExecStartPost=` fails or times out, `ExecStop=` is skipped and `ExecStopPost=` runs, so cleanup that must always happen belongs in `ExecStopPost=`, which receives `$SERVICE_RESULT`, `$EXIT_CODE` and `$EXIT_STATUS`.
`ExecStop=` should be synchronous because the manager kills the remainder as soon as it returns.
Stopping sends `KillSignal=` (default `SIGTERM`) followed immediately by `SIGCONT`, optionally `SIGHUP`, and after `TimeoutStopSec=` sends `SIGKILL` (`FinalKillSignal=`); the default timeouts are 90 seconds for start and stop in both managers (`systemd-system.conf(5)`, as of 2026-11).
`KillMode=control-group` (default) signals "all remaining processes in the control group", so `nohup`, `setsid` and `disown` do not let a background child outlive its unit, because none of them moves a process to another control group and "a child process created via fork(2) inherits its parent's cgroup" (`cgroups(7)`); `mixed` sends `SIGTERM` only to the main process and `SIGKILL` to the rest; `process` and `none` let children escape and are discouraged (`systemd.kill(5)`).
By default the unit ends when the main process exits (`ExitType=main`); `ExitType=cgroup` (added in 250) keeps it alive while any process remains, for services with no knowable main process.

### Restarting, rate limits, and watchdogs

`RestartSec=` defaults to 100 ms and `DefaultStartLimitIntervalSec=` and `DefaultStartLimitBurst=` default to 10 s and 5 (`systemd-system.conf(5)`), so a script that crashes at once is started five times in about half a second plus its own run time and the sixth start inside the interval is refused with `start-limit-hit`; the limit counts manual starts too, is checked after condition checks, and is cleared by `systemctl reset-failed` (`systemd.unit(5)` `StartLimitIntervalSec=`).
A backoff needs `RestartSteps=` and `RestartMaxDelaySec=` (254), for example `RestartSec=10s`, `RestartSteps=4`, `RestartMaxDelaySec=160s` gives 10, 20, 40, 80, 160, 160 seconds; `RestartRandomizedDelaySec=` (262) spreads simultaneous restarts.
`RestartMode=direct` (254) re-enters `activating` without passing through `failed`, so dependents are not told, and `OnFailure=` is skipped.
With `Type=notify` and `WatchdogSec=` the script must send `WATCHDOG=1` through `systemd-notify`; `WATCHDOG_USEC` tells it the interval (`systemd.service(5)`, `sd_notify(3)`).

### Timers

A timer unit activates a service of the same name; it does not start a second copy: "in case the unit to activate is already active at the time the timer elapses it is not restarted, but simply left running", so a slow job never overlaps itself, and a `RemainAfterExit=yes` service "will only be activated once" and then stay active forever (`systemd.timer(5)`).
`OnCalendar=` is wall-clock (`systemd.time(7)`: `daily` is `*-*-* 00:00:00`, `weekly` is `Mon *-*-* 00:00:00`, `minutely` is `*-*-* *:*:00`, and `systemd-analyze calendar` normalizes and prints the next elapse); `OnBootSec=`, `OnActiveSec=`, `OnUnitActiveSec=` and the others are monotonic and pause during suspend unless `WakeSystem=` selects `CLOCK_BOOTTIME`.
`Persistent=true` stores the last trigger time on disk and runs the service on activation if a calendar elapse was missed, once however many were missed, and only for `OnCalendar=` timers; `systemctl clean --what=state` removes the stamp.
`AccuracySec=` defaults to one minute, so a timer fires inside a window starting at the requested time to coalesce wakeups, and `RandomizedDelaySec=` does the opposite by stretching a fleet apart; for exact times set `AccuracySec=1us`.
Calendar timers are ordered after `time-sync.target`, so a machine without a battery-backed clock waits for time before the first elapse.
`DeferReactivation=` (257) schedules the next elapse from the end of the run rather than the last trigger, which stops a job longer than its period from firing again the instant it finishes.
The unit file for [[cron]]-style work is therefore a pair: `backup.service` (`Type=oneshot`, no `RemainAfterExit=`) and `backup.timer`.

### Sandboxing, identity, and resources

`User=`, `Group=`, `DynamicUser=yes` (a transient pair from UIDs 61184 to 65519, recycled after the unit stops, which implies `ProtectSystem=strict`, `ProtectHome=read-only`, `NoNewPrivileges=`, `RestrictSUIDSGID=`, `RemoveIPC=` and `PrivateTmp=disconnected` unless `PrivateTmp=` is set), `ProtectSystem=` (`true`, `full` or `strict`, where `strict` makes the whole file hierarchy read-only except `/dev`, `/proc` and `/sys`), `PrivateTmp=`, `ReadWritePaths=`, `StateDirectory=` and its siblings, `NoNewPrivileges=` (but it "has no effect on processes potentially invoked on request" through `at`, `crontab`, `systemd-run` or IPC services), `CapabilityBoundingSet=`, `SystemCallFilter=` and `RestrictAddressFamilies=` are all `systemd.exec(5)` settings that change what a script can write, read and call; the `+` prefix on a command line removes the user, capability and namespace restrictions for that one command.
`systemd-analyze security UNIT` assigns each missing restriction an exposure value and prints an overall exposure level between 0.0 and 10.0, a heuristic about what systemd itself applies and nothing more.
Resource limits (`MemoryMax=` as "the last line of defense" behind `MemoryHigh=`, `TasksMax=`, `CPUQuota=`) are cgroup attributes; the mechanism is in [[cgroups-v2-from-the-Shell]], the privilege bits in [[Linux-Capabilities]], and the syscall filter in [[seccomp]].
The man page's limits table marks `LimitNOFILE=` "Do not use", says the hard limit nowadays defaults to 524288, and warns that a soft limit above 1024 breaks `select(2)` users.

### Authoring and testing from the shell

- `systemd-analyze verify FILE` loads the unit and reports unknown sections and directives, missing dependencies, missing `Documentation=` man pages, and `Exec*=` commands that are not found or not executable.
- `systemd-run --pipe --wait --collect -p Type=exec -- COMMAND` runs a transient unit in the real service context with your descriptors, waits for it, returns its exit status (`0` for any status the manager counts as clean) and unloads it even on failure; `--on-calendar=` and `--on-active=` create a transient timer plus service.
- `systemd-run` performs the same `$` expansion as `ExecStart=`, so a dollar sign meant for the shell needs `$$` or `--expand-environment=no`.
- `systemd-run -P env` prints the environment of a service, and `systemd-run --scope` runs the command under your own terminal as a transient scope.
- `systemctl is-active --quiet UNIT` is a script-friendly test; the LSB-style exit codes of `systemctl` are 0 active, 1 not failed (for `is-failed`), 3 not active, 4 no such unit, and the man page itself says not to rely on them; pass `--no-pager` in scripts.
- `systemd-notify --booted` and the existence of `/run/systemd/system/` are the documented tests for "running under systemd" (`systemd-notify(1)`, `sd_booted(3)`); `systemd-notify --ready` from a shell needs the right `NotifyAccess=`, because it first tries to claim the shell's PID (only with enough privilege) and otherwise reports under its own PID, which `NotifyAccess=main` rejects.
- Logs go to the journal through standard output and error; reading them is [[journald]].

## Numbers and limits

| Quantity | Value | Source |
| --- | --- | --- |
| `DefaultTimeoutStartSec=`, `DefaultTimeoutStopSec=` | 90 s, system and user manager | `systemd-system.conf(5)`, systemd 262 man pages (as of 2026-11) |
| `DefaultRestartSec=` | 100 ms | `systemd-system.conf(5)` and `systemd.service(5)` `RestartSec=` |
| `DefaultStartLimitIntervalSec=`, `DefaultStartLimitBurst=` | 10 s, 5 | `systemd-system.conf(5)` |
| `TimeoutStartSec=` for `Type=oneshot` | disabled by default | `systemd.service(5)` |
| `Type=idle` delay cap | 5 s | `systemd.service(5)` |
| `AccuracySec=` default | 1 min (use `1us` for precision) | `systemd.timer(5)` |
| `Persistent=` catch-up | one run however many elapses were missed | `systemd.timer(5)` |
| Maximum unit name length | 255 characters including the suffix | `systemd.unit(5)` |
| Maximum configuration line length | currently 1 MB | `systemd.syntax(7)` |
| Dynamic user UID range | 61184 to 65519 (4336 values) | `systemd.exec(5)` `DynamicUser=` |
| Exit statuses named in the `systemd.exec(5)` tables | 66 (2 C library, 6 LSB, 43 systemd, 15 BSD) | produced by the lab (`service-result.sh selftest` prints `named=66`) |
| Statuses reserved by systemd for exec-time failures | 200 to 245 | `systemd.exec(5)` "Process Exit Codes" |
| `ExecCondition=` skip range | exit 1 to 254 skips, 255 fails | `systemd.service(5)` |
| `PATH` of the system manager | `/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin` | `systemd.exec(5)` |
| `UMask=` default for system units | `0022` | `systemd.exec(5)` |
| `LimitNOFILE=` hard limit default | 524288 ("nowadays") | `systemd.exec(5)` limits table |
| `INVOCATION_ID` | 128 bits as 32 hexadecimal characters | `systemd.exec(5)` |
| Backoff example | `RestartSec=10s`, `RestartSteps=4`, `RestartMaxDelaySec=160s` gives 10, 20, 40, 80, 160, 160 s | `systemd.service(5)` |
| Directive version floor | `ExecCondition=` 243, `OnSuccess=` 249, `ExitType=` 250, `ReloadSignal=` (for `Type=notify-reload`) 253, `RestartSteps=` and `RestartMode=` 254, `DeferReactivation=` 257, `RandomizedOffsetSec=` 258, `ExecReloadPost=` 259, `RestartRandomizedDelaySec=` 262 | "Added in version" lines in `systemd.service(5)`, `systemd.unit(5)`, `systemd.timer(5)` |
| Lab size | 4 `.bats` files, 41 tests | counted in the lab directory; all 41 passed on the macOS host with bash 5.3 as `sh` (as of 2026-11-29) |

## Portability

The unit-file layer has no portability across shells because no shell is involved; the shell matters for the script a unit runs.
The table lists what the lab asserts per family (`service-result.bats` and `service-env.bats`, branching on `lab_shell_family`); the "measured on the host" column marks the families this author executed here, so the cells of the other rows, and every Linux outcome, are assertions the lab makes and not results this author observed.
The host cells were re-measured for this review with `/bin/bash` 3.2, `dash`, `zsh` and `/bin/ksh` (ksh93u+ 2012): `kill -TERM $$` gives `killed TERM`, a nested `sh -c 'kill -TERM $$'; exit $?` gives `exited 143` (`killed TERM` under ksh93u+ 2012), and `trap "exit 143" TERM` gives `exited 143` (2026-11).

| Shell | `kill -TERM $$` as the main process, seen by systemd | Outer shell waits for a child that killed itself with TERM, then `exit $?` | `echo x > /dev/stderr` when stderr is a socket | Measured on the host |
| --- | --- | --- | --- | --- |
| POSIX `sh` (the standard requires only status above 128, XCU 2.8.2) | `killed TERM` where the shell has default `SIGTERM` | status above 128, implementation-defined | fails (open of a socket is `ENXIO`) | not applicable |
| macOS bash 3.2 (`/bin/bash`) | `killed TERM` | `exited 143` | succeeds on macOS; the lab asserts the text is lost on Linux | yes |
| current bash (5.3) | `killed TERM` | `exited 143` | succeeds on macOS; the lab asserts the text is lost on Linux | yes |
| zsh, native and `--emulate sh` | `killed TERM` | `exited 143` | succeeds on macOS; the lab asserts the text is lost on Linux | yes |
| dash | `killed TERM` | `exited 143` | succeeds on macOS; the lab asserts the text is lost on Linux | yes |
| ksh93 | `killed TERM` | ksh93u+ 2012: `killed TERM` (256 plus N re-raises); ksh93u+m 1.0.10: `exited 15` (271 masked to 8 bits, no re-raise since 2020-06-08 per its NEWS; source reading, not run) | recorded only (ksh93 may emulate `/dev/stderr` itself) | ksh93u+ 2012 only |
| mksh | `killed TERM` or `exited 143` (non-interactive mksh catches `SIGTERM`) | `exited 143` | the lab asserts the text is lost on Linux | no |
| yash | `killed TERM` | `exited 143` (384 plus N, truncated to 143 by `exit`) | the lab asserts the text is lost on Linux | no |
| posh | `killed TERM` | `exited 143` | the lab asserts the text is lost on Linux | no |
| BusyBox ash | `killed TERM` | `exited 143` | the lab asserts the text is lost on Linux | no |

| Tool | Where it exists | Evidence |
| --- | --- | --- |
| `systemctl`, `systemd-run`, `systemd-analyze`, `systemd-escape`, `systemd-notify` | Linux with systemd as PID 1 | `systemd-notify --booted` and `/run/systemd/system/` are the tests (`systemd-notify(1)`, `sd_booted(3)`); none of `systemctl`, `systemd-run` and `systemd-analyze` exists on the macOS host (measured by `command -v`) |
| `od`, `tr` (used by the lab's `unit-escape.sh` with `-An -v -tx1`) | the macOS host used BSD `od`; the Linux images use GNU or BusyBox `od` | the escape tests assert identical bytes on every host, so a difference fails the matrix |
| GNU, BSD and macOS, BusyBox and uutils utilities | not relevant to unit semantics; the model scripts use only the shell, `od` and `tr` | the lab |

## Worked example

The lab is [lab](../labs/12-systemd-units-for-scripts/).
It cannot start a unit on a macOS host, so each script models one documented rule and each test pins the model to an example printed in the man pages or to a real kernel and shell fact.
Source files: `unit-escape.sh`, `execstart-argv.sh`, `service-result.sh`, `under.sh`, and the C helpers `wait-status.c`, `sockrun.c` and `fd-probe.c`; tests: `unit-escape.bats`, `execstart-argv.bats`, `service-result.bats`, `service-env.bats`.

The unit this lab reasons about (illustrative, not run in the lab) is a nightly oneshot with a timer:

```ini
# /etc/systemd/system/backup.service
[Unit]
Description=Nightly backup
After=network-online.target
Wants=network-online.target

[Service]
Type=oneshot
ExecStart=/usr/local/bin/backup.sh
SuccessExitStatus=75
DynamicUser=yes
StateDirectory=backup
TimeoutStartSec=2h
```

```ini
# /etc/systemd/system/backup.timer
[Unit]
Description=Run the backup nightly

[Timer]
OnCalendar=*-*-* 02:30:00
Persistent=true
RandomizedDelaySec=15min

[Install]
WantedBy=timers.target
```

What the lab proves, with the commands as the tests run them (`sh` is the shell under test; outputs are what the tests assert).
First, how systemd splits an `ExecStart=` line, from `execstart-argv.sh`, whose environment block is `ONE=one` and `TWO=two two`:

```sh
sh execstart-argv.sh -e ONE=one -e 'TWO=two two' 'echo $ONE $TWO ${TWO}'
```

```text
[echo]
[one]
[two]
[two]
[two two]
```

and the quoting trap, where the same text is one word in a shell and two arguments in a unit:

```sh
sh execstart-argv.sh -e 'A=x y' 'echo "$A"'
sh -c 'A="x y"; printf "[%s]\n" "$A"'
```

```text
[echo]
[x]
[y]
[x y]
```

Second, how a unit name is built from a path (the `systemd-escape(1)` example):

```sh
sh unit-escape.sh -p --suffix=mount /tmp//waldi/foobar/
```

```text
tmp-waldi-foobar.mount
```

Third, the classification of two scripts that both mean "I was told to stop".
`wait-status` is a C helper that forks, execs the shell under test and prints `exited N` or `killed NAME`; the tests feed its output to `service-result.sh decide`.
Simplified excerpt of the decision core in `service-result.sh` (the file also handles the `-S`, `-P` and `-F` lists, `Type=oneshot`, timeouts, watchdog and OOM):

```sh
case $cause in
  exited)
    if [ "$detail" = 0 ] || listed "$succ" exited "$detail"; then
      result=success; category=clean
    else
      result=exit-code; category=exitcode
    fi
    ;;
  killed | dumped)
    case $detail in HUP | INT | TERM | PIPE) clean_signal=1 ;; *) clean_signal=0 ;; esac
    # clean when the signal is one of the four, or is listed in SuccessExitStatus=
    ;;
esac
```

```text
$ wait-status sh -c 'kill -TERM $$'                         -> killed TERM
$ service-result.sh decide on-failure killed TERM           -> result=success   restart=no
$ wait-status sh -c 'trap "exit 143" TERM; kill -TERM $$'   -> exited 143
$ service-result.sh decide on-failure exited 143            -> result=exit-code restart=yes
```

Fourth, the execution environment, from `sockrun` (descriptor 0 on `/dev/null`, descriptors 1 and 2 one `AF_UNIX` stream socket, `SIGPIPE` ignored).
Simplified excerpt of the child setup in `sockrun.c`:

```c
int null = open("/dev/null", O_RDONLY);
if (null < 0 || dup2(null, 0) < 0 || dup2(sv[1], 1) < 0 || dup2(sv[1], 2) < 0) {
  _exit(126);
}
signal(SIGPIPE, SIG_IGN);
execvp(argv[1], argv + 1);
```

```text
$ sockrun sh -c 'read x; echo "read=$?"; if [ -t 0 ]; then echo tty; else echo notty; fi'
read=1
notty
$ sockrun sh -c 'echo hello >&2'
hello
$ sockrun fd-probe open /dev/stderr        # Linux: ENXIO; macOS host: ok
$ sockrun sh -c 'echo lost > /dev/stderr; echo "rc=$?"'
```

On the macOS host the last command printed `lost` and `rc=0`, and the test asserts exactly that when `/proc/self/fd` does not exist; where it does (Linux) the test asserts that `lost` is absent and that the status is not 0.
The bats run on the macOS host, with bash 5.3 as `sh` and `CC=/usr/bin/cc`, printed `1..41` and 41 `ok` lines (as of 2026-11-29); earlier versions of the same tests also passed under `dash`, `zsh`, `zsh --emulate sh`, `/bin/bash` 3.2 and ksh93u+ 2012 during development, before the final ShellCheck and shfmt edits, and those shells were not re-run on the final files.
The Linux arms and the families that were not available here are the integrator's matrix to decide.

## Pitfalls

> [!warning] ExecStart is not a shell
> Trigger: `ExecStart=/usr/bin/dump | gzip > /var/backups/db.gz`, or `ExecStart=/bin/true && /bin/echo done`.
> Symptom: the pipe and redirection characters arrive as ordinary arguments (`/usr/bin/dump` gets `|`, `gzip`, `>` and a path), the command fails or does something else, and `systemd-analyze verify` does not warn.
> Fix: name the shell, `ExecStart=/bin/sh -c 'dump | gzip > /var/backups/db.gz'`, or better move the pipeline into a script with `set -eu` and `pipefail` where available; the lab test `a pipe is an argument` shows the argv.
> Source: `systemd.service(5)` "Command lines".

> [!warning] Quotes do not stop word splitting in ExecStart
> Trigger: `Environment="MSG=hello world"` and `ExecStart=/bin/echo "$MSG"`.
> Symptom: `echo` receives two arguments; a script that treats `$1` as the whole message sees only `hello`.
> Fix: write `${MSG}`, which never splits, or pass the value through an `EnvironmentFile=` and read the variable inside the script; `$FOO` as a separate word is split on whitespace with quotes honored, and the quotes around `"$MSG"` were already gone when the substitution ran.
> Source: `systemd.service(5)` "Command lines"; `replace_env_argv()` in `src/basic/env-util.c`; lab test `double quotes do not stop splitting`.

> [!warning] A percent sign or a dollar sign in a command line
> Trigger: `ExecStart=/bin/date +%s` or `ExecStart=/bin/sh -c 'echo $$'`.
> Symptom: `%s` is the specifier for the user shell, so `date` receives `+` followed by a shell path with no error; in the second line `$$` is collapsed to one `$` before the shell runs, so the shell prints a literal `$` instead of its PID.
> Fix: write `%%s`; for a `$$` that the shell must see, write `$$$$` (`sh -c 'echo $$$$'` reaches the shell as `echo $$`).
> Source: `systemd.unit(5)` "Specifiers" (`%s`, `%%`); `systemd-run(1)`, `systemd.service(5)` ("to pass a literal dollar sign, use `$$`"); lab test `$$ is one dollar sign`.

> [!warning] Type=simple reports success for a missing binary
> Trigger: a typo in the script path, or `User=` naming a user that does not exist, under the default `Type=simple`, including every `systemd-run` command.
> Symptom: `systemctl start` and `systemd-run` return 0 and the unit then goes `failed` with status `203/EXEC` (or `217/USER`) a moment later; a dependent unit has already been started.
> Fix: use `Type=exec` for long-running scripts and `Type=oneshot` for run-to-completion scripts, and `systemd-run -p Type=exec`.
> Source: `systemd.service(5)` `Type=`; `systemd-run(1)`; `systemd.exec(5)` exit codes 203 and 217.

> [!warning] echo to /dev/stderr fails when stderr is the journal
> Trigger: `echo "error: $msg" > /dev/stderr` in a script that works at a terminal and on a Mac.
> Symptom: under a unit on Linux the redirection fails (`ENXIO`), the message is lost, and the status of `echo` is non-zero, which under `set -e` kills the script at its first diagnostic.
> Fix: write `echo "error: $msg" >&2`; test with `sockrun`-style descriptors, not a terminal.
> Source: `systemd.exec(5)` `StandardOutput=`; `open(2)` `ENXIO`; `fs/inode.c` `no_open`; lab tests `opening /dev/stderr` and `echo text > /dev/stderr`.

> [!warning] The environment is not your login environment
> Trigger: a script that uses `$HOME`, `~`, `$TERM`, a `PATH` entry such as `/usr/local/go/bin`, or the locale from `.profile`, under a system unit without `User=`.
> Symptom: `set -u` aborts on `HOME`, `tput` fails for lack of `TERM`, a command is "not found" because the unit's `PATH` is the fixed four-directory list, and `date` prints in the wrong locale.
> Fix: export what the script needs in the unit (`Environment=PATH=...`, `WorkingDirectory=`), use `StateDirectory=` instead of `~`, and `systemd-run -P env` to see the real block.
> Source: `systemd.exec(5)` "Environment Variables Set or Propagated by the Service Manager".

> [!warning] Exit 143 is a failure, death by TERM is not
> Trigger: `trap 'cleanup; exit 143' TERM` in a script run with `Restart=on-failure`, or a JVM-like wrapper that exits 143 on `SIGTERM`.
> Symptom: `systemctl status` shows `Result: exit-code` and `status=143` for a stop the script handled correctly, `OnFailure=` handlers fire, and `Restart=on-failure` restarts it when something other than `systemctl stop` sent the signal.
> Fix: after cleanup re-raise the signal (`trap - TERM; kill -TERM $$`) so the manager sees a signal death, or declare `SuccessExitStatus=143`; see [[Cleanup-Traps-and-Re-Raising-Signals]].
> Source: `systemd.service(5)` `Restart=` and `SuccessExitStatus=`; lab test `a shell that exits 143 is a failure`.

> [!warning] Background children do not escape the unit
> Trigger: a script that ends with `long-job &`, `nohup long-job &` or `setsid long-job`, under `Type=oneshot` or `Type=simple`.
> Symptom: the job is killed as soon as the main process exits and the unit stops, or the unit stays `activating` while a stray child holds it; with `Type=forking` and no `PIDFile=` the manager guesses the main PID and may guess wrong.
> Fix: make the long job the main process (`exec long-job`), or run it as its own unit with `systemd-run`, and never rely on `disown` for survival.
> Source: `systemd.kill(5)` `KillMode=`; `systemd.service(5)` `ExitType=` and `GuessMainPID=`.

> [!warning] ExecStartPre cannot start a daemon
> Trigger: `ExecStartPre=/usr/local/bin/start-helper` where the helper forks and returns.
> Symptom: the helper is dead by the time `ExecStart=` runs, because everything forked by `ExecStartPre=` "will be killed before the next service process is run".
> Fix: make the helper its own service and order with `After=` and `Requires=`.
> Source: `systemd.service(5)` `ExecStartPre=`.

> [!warning] Crash loops hit the start limit within a second
> Trigger: a script that fails immediately under `Restart=always` with the default `RestartSec=100ms`.
> Symptom: five starts in about half a second, then the unit is `failed` with `Result: start-limit-hit` and nothing restarts it until the interval passes or `systemctl reset-failed` runs; the logs show five identical failures and then silence.
> Fix: set `RestartSec=` to something that matches the failure, add `RestartSteps=` and `RestartMaxDelaySec=` for backoff, and alert on `start-limit-hit` rather than relying on the retries.
> Source: `systemd-system.conf(5)` defaults; `systemd.unit(5)` `StartLimitIntervalSec=`; `systemd.service(5)` `RestartSteps=`.

> [!warning] A RemainAfterExit oneshot never fires again from its timer
> Trigger: `backup.service` with `Type=oneshot` and `RemainAfterExit=yes`, started by `backup.timer`.
> Symptom: the first run works; every later elapse finds the unit active, does nothing, and the backup silently stops.
> Fix: drop `RemainAfterExit=` for work that must repeat; keep it only for "turn something on" units that have an `ExecStop=`.
> Source: `systemd.timer(5)` ("services with `RemainAfterExit=yes` ... will only be activated once").

> [!warning] Ordering after network.target does not wait for the network
> Trigger: `After=network.target` on a script that downloads at start.
> Symptom: at boot the first request fails with "network is unreachable" or a DNS error, and the unit fails or retries.
> Fix: `Wants=network-online.target` plus `After=network-online.target` for boot-time work, and in the script retry with a bound; `network-online.target` does not track connectivity after boot, so a timer-driven job still needs its own retry.
> Source: `systemd.special(7)` `network-online.target`.

> [!warning] A newer directive on an older manager is ignored
> Trigger: a unit that uses `RestartSteps=` (254) or `RestartMode=direct` (254) deployed to a host with an older systemd.
> Symptom: the unit loads with a log warning, the backoff or the restart mode silently does not exist, and the failure shows up as a hot restart loop or a start timeout.
> Fix: run `systemd-analyze verify` on the oldest target distribution in CI, and gate on `systemctl --version`.
> Source: `systemd.unit(5)` (unknown options warn and the unit continues); "Added in version" lines.

## Security and robustness

- A script run by PID 1 on behalf of a unit is a privileged entry point; the default is root with no sandbox, and `systemd-analyze security` will report a high exposure level for it.
  Start from `User=` or `DynamicUser=yes`, `NoNewPrivileges=yes`, `ProtectSystem=strict`, `ProtectHome=yes`, `PrivateTmp=yes`, an explicit `ReadWritePaths=` or `StateDirectory=`, `CapabilityBoundingSet=`, `RestrictAddressFamilies=` and `SystemCallFilter=@system-service`, then loosen only what the script proves it needs.
- Recycled UIDs are a real boundary: `DynamicUser=` UIDs are reused after the unit stops, so files the script leaves owned by one are readable by the next unit that gets the number; keep output under `StateDirectory=` and the other managed directories.
- Never interpolate `%I` into a shell string.
  The instance name can be attacker-influenced when a template is started on demand, and `%I` is the unescaped form, which can hold any byte (a unit name may only contain `\x27` as an escape, but `%I` turns it back into a quote), so `sh -c 'backup %I'` is a command injection; pass it as a separate argument (`ExecStart=/usr/local/bin/backup.sh %I` gives the script one argument and no shell parses it) and validate it inside the script; the escaped `%i` contains only the unit-name alphabet and backslash sequences.
- Secrets do not belong in `Environment=`: they are visible to unprivileged D-Bus clients and inherited through setuid executables; use `LoadCredential=`, `LoadCredentialEncrypted=` or `SetCredentialEncrypted=` (the three `systemd.exec(5)` names for secrets) and read `$CREDENTIALS_DIRECTORY/NAME`.
  `EnvironmentFile=` must be mode 0600 and owned by root for the same reason.
- A script calling `systemctl` through `sudo` must not let `less` run as root: CVE-2023-26604 (published 2023-03-03) describes systemd before 247 not setting `LESSSECURE=1` (NVD's own configuration entry lists versions before 246.7), so `sudo systemctl status` could launch other programs from the pager; in scripts always pass `--no-pager`.
- Unit names derived from paths can be made long by whoever controls the path: CVE-2021-33910 (published 2021-07-20) describes a memory allocation of excessive size (`strdupa` and `alloca`) in `basic/unit-name.c` for a pathname controlled by a local attacker, resulting in an operating system crash, fixed in 246.15, 247.8, 248.5 and 249.1; keep systemd patched and never mint unit names from untrusted input without a length check.
- Robustness: make the script idempotent because `Restart=`, `Persistent=` catch-up and a manual `systemctl start` can all run it again; put cleanup in `ExecStopPost=` using `$SERVICE_RESULT`; bound every external call with a timeout shorter than `TimeoutStartSec=`; exit non-zero on every failure path; and use `ExecCondition=` for "skip tonight" decisions instead of exiting 0 from the middle of a script.
- The `-` prefix on an `Exec*=` line converts any failure into success; use it only on commands whose failure is truly irrelevant, never on the main command.

## The principal's view

The decision is whether the thing you are shipping is a script that happens to run on a Linux box or a service that the machine's init system should own.
Choose a unit when you need supervision, ordering against other units, resource limits, a sandbox, or logs that carry the unit name, because each of those is a one-line declarative setting and the alternative is a hand-written supervisor in shell.
Prefer `Type=exec` or `Type=oneshot` with a small script over a long shell service, and keep the unit as the specification: the unit states when the thing is up, which exit codes mean success, how it stops, what it may touch; the script only does the work and exits honestly.
The cost is coupling: unit semantics change between systemd versions (the version floors in the numbers table are real fleet hazards), the tooling does not exist on macOS, BSD or most container runtimes, and a reproduction of a production failure needs `systemd-run` rather than a terminal.
For a one-off command you are watching, use the terminal.
For a recurring job on one machine, a service and a timer are strictly better than a crontab line because they do not overlap, can catch up, and carry a result.
For a fleet, put the units in configuration management, run `systemd-analyze verify` on the oldest supported systemd, and keep the script portable POSIX `sh` so the same logic runs in CI, in a container, and on a Mac.
When the lifecycle is richer than "start, ready, stop", or when correctness depends on subtle signal handling, write the daemon in a language with a real `sd_notify` binding instead of growing a shell script into a state machine.

## Interview questions

> [!question] L5: A unit has `ExecStart=/usr/bin/tar -c /srv | gzip > /backup/srv.tgz`; what happens, and how do you fix it?
>
> > [!success]- Answer
> > systemd does not run a shell, so `|`, `gzip`, `>` and the path are four extra arguments passed to `tar`.
> > `tar` fails or archives the wrong things, and the unit goes to `failed`.
> > Either name the shell with `ExecStart=/bin/sh -c 'tar -c /srv | gzip > /backup/srv.tgz'`, or put the pipeline in a script with a shebang and `ExecStart=/usr/local/bin/backup.sh`.
> >
> > Follow-up: Which prefix asks systemd to use the user's shell, and why is it a poor choice? (`|`, because the default shell is not deterministic.)

> [!question] L5: Why does `echo "failed" > /dev/stderr` work at your terminal and fail under a unit on Linux?
>
> > [!success]- Answer
> > Under the default `StandardError=journal` descriptor 2 is an `AF_UNIX` stream socket, and `/dev/stderr` reaches it through `/proc/self/fd/2`.
> > `open(2)` returns `ENXIO` for a UNIX domain socket, because socket inodes keep the `no_open` file operations.
> > At a terminal descriptor 2 is a tty, which can be reopened.
> > Write `echo "failed" >&2`, which duplicates the descriptor instead of reopening it.
> >
> > Follow-up: Why would the same line appear to work when you test on a Mac? (macOS opens `/dev/fd/2` by duplicating the descriptor.)

> [!question] L5: What is the difference between `Type=simple` and `Type=exec`, and which would you choose for a shell script that runs for days?
>
> > [!success]- Answer
> > With `simple` the manager calls the unit started right after `fork()`, before `execve()`, so a missing script or a bad `User=` still reports success to `systemctl start`.
> > With `exec` the unit is started only after `execve()` succeeded, so those errors fail the start.
> > Choose `exec` for a long-running script, or `notify` if the script can call `systemd-notify --ready` at the right moment.
> >
> > Follow-up: What exit status does a failed `execve()` produce in the unit's log? (`203/EXEC`.)

> [!question] L6: Predict the output of `showargs` for `Environment="A=x y"` and `ExecStart=/usr/local/bin/showargs $A "$A" ${A}`, where `showargs` prints one `[arg]` line per argument.
>
> > [!success]- Answer
> > Five lines are printed: `[x]`, `[y]`, `[x]`, `[y]` and `[x y]`.
> > The quotes around `"$A"` are removed when the line is loaded, so the word is `$A` again and splits like the first one.
> > Only `${A}` is substituted as one word.
> > A shell given the same words would print `[x]`, `[y]`, `[x y]`, `[x]`, `[y]`, because it keeps the quoted word whole and splits the unbraced and braced unquoted ones.
> >
> > Follow-up: What would the output be with the `:` executable prefix on the command? (Three literal arguments, `[$A]`, `[$A]` and `[${A}]`: quotes are still removed but nothing is substituted.)

> [!question] L6: Debug this: `backup.service` is `Type=oneshot` with `RemainAfterExit=yes` and `ExecStart=/usr/local/bin/backup.sh`, `backup.timer` has `OnCalendar=daily` and `Persistent=true`, and the backup ran on the first night and never again; what is wrong?
>
> > [!success]- Answer
> > `RemainAfterExit=yes` keeps the service in the `active` state after the script exits, and a timer does not restart a unit that is already active, so every later elapse is a no-op.
> > Remove `RemainAfterExit=` for a job that must repeat.
> > `Persistent=true` cannot help because it only catches up elapses missed while the timer was inactive.
> > Verify with `systemctl list-timers` and `systemctl status backup.service`.
> >
> > Follow-up: How would you make two timers share the load of one backup server? (`RandomizedDelaySec=` with `FixedRandomDelay=`, or `RandomizedOffsetSec=` to keep the cadence across reboots.)

> [!question] L6: Debug this script, run under `Restart=on-failure`: `trap 'cleanup; exit 143' TERM; while :; do work; done`, which shows `status=143` after `systemctl stop` and is marked failed; why, and what are two fixes?
>
> > [!success]- Answer
> > The script traps `SIGTERM` and calls `exit 143`; that is an exit code, not a signal death, so it is unclean under the `Restart=` rules.
> > Fix one: add `SuccessExitStatus=143`.
> > Fix two: after cleanup remove the trap and re-raise the signal so the process dies from `SIGTERM`, which counts as a clean stop for a non-oneshot service.
> >
> > Follow-up: Why is `Type=oneshot` different? (Its clean-signal set is empty, so a `SIGTERM` death is an unclean signal there.)

> [!question] L6: The unit must wait for DNS to work at boot; what do you write, and what does it not guarantee?
>
> > [!success]- Answer
> > Write `Wants=network-online.target` and `After=network-online.target`; `After=network.target` alone does not wait.
> > The target is a one-time start-up concept and does not track connectivity afterward, so a script that runs hours later still needs its own retry.
> > What "online" means is decided by the network manager's wait service, so check that the right one is enabled.
> >
> > Follow-up: Why does `Wants=` without `After=` not order the units? (Requirement and ordering are separate; both start at once.)

> [!question] L7+: A fleet of 2,000 hosts runs the same nightly timer and overloads the backup server at 02:30; design the fix.
>
> > [!success]- Answer
> > Set `RandomizedOffsetSec=` for a stable per-host offset that preserves the nightly cadence across reboots, or `RandomizedDelaySec=` with `FixedRandomDelay=` for a stable delay; plain `RandomizedDelaySec=` reshuffles on every elapse.
> > Remember that `AccuracySec=` defaults to one minute and places each host at a stable host-specific position in that window, so it spreads hosts by at most a minute and `RandomizedDelaySec=` must provide the real spread.
> > Keep `Persistent=true` for hosts that were off, but note the catch-up run is also delayed by the random delay.
> > Add jitter and backoff in the script's own retries for the server side.
> >
> > Follow-up: When does `RandomizedDelaySec=` fail to produce a spread? (If hosts reboot more often than the delay, the delay restarts each boot, so the timer may never fire; `RandomizedOffsetSec=` avoids that.)

> [!question] L7+: Your shell script must signal readiness to systemd after it has warmed a cache; how do you do it safely?
>
> > [!success]- Answer
> > Use `Type=notify` and call `systemd-notify --ready` from the script when warm.
> > The manager only accepts messages from permitted senders, so set `NotifyAccess=main` only if the sender is the main process; `systemd-notify` first tries to send under the PID of its parent (needs privilege) and otherwise under its own PID, so with an unprivileged script use `NotifyAccess=all`, or `exec` the work so the shell is not the sender.
> > Set `TimeoutStartSec=` generously, or send `EXTEND_TIMEOUT_USEC=` while warming.
> > Move to a real daemon if the lifecycle gets more complicated.
> >
> > Follow-up: What race exists when an auxiliary process notifies and exits at once? (The manager may not attribute the message to the unit; `systemd-notify` waits for processing unless `--no-block` is given.)

> [!question] L7+: Review a unit that runs `ExecStart=/bin/sh -c 'restore-user-data %I'` as a template started by a web request; what is wrong and what do you change?
>
> > [!success]- Answer
> > `%I` is the unescaped instance name, and it is spliced into a shell string, so an instance name that decodes to shell metacharacters is command injection running as the unit's user, which is root by default.
> > Pass the instance as an argument, `ExecStart=/usr/local/bin/restore-user-data %I`, validate it inside the script against an allow-list, and run with `DynamicUser=yes`, `NoNewPrivileges=yes`, `ProtectSystem=strict`, `PrivateTmp=yes` and an explicit `StateDirectory=`.
> > Check the result with `systemd-analyze security`.
> >
> > Follow-up: Why is `DynamicUser=` still not a data-isolation boundary by itself? (UIDs are recycled, so files left outside managed directories are inherited by a later unit.)

## Related

Prerequisites: [[Init-Systems-SysV-and-systemd]]

Next: [[journald]]

See also: [[cgroups-v2-from-the-Shell]], [[Linux-Capabilities]], [[seccomp]], [[Namespaces-from-the-Shell-unshare-and-nsenter]], [[System-Calls-and-strace]], [[sysctl-and-proc-sys]], [[Exit-Status-and-Wait-Status]], [[Signals-Dispositions-Masks-and-Delivery]], [[SIGPIPE-and-EPIPE]], [[Cleanup-Traps-and-Re-Raising-Signals]], [[Environment-Variables-and-Inheritance]], [[Daemonization]], [[cron]]

## Further reading

- [systemd.service(5)](https://www.freedesktop.org/software/systemd/man/latest/systemd.service.html): `Type=`, `Restart=` with its exit-cause table, the "Command lines" section and the timeout semantics, the authoritative contract for a script's unit.
- [systemd.exec(5)](https://www.freedesktop.org/software/systemd/man/latest/systemd.exec.html): the environment, standard descriptors, sandboxing options and the full table of exit codes 200 to 245.
- [systemd.unit(5)](https://www.freedesktop.org/software/systemd/man/latest/systemd.unit.html): load path, drop-ins, specifiers, dependency semantics, `StartLimit*=` and the escaping algorithm.
- [systemd.kill(5)](https://www.freedesktop.org/software/systemd/man/latest/systemd.kill.html): `KillMode=` and the stop signal sequence that decides whether background children survive.
- [systemd.timer(5)](https://www.freedesktop.org/software/systemd/man/latest/systemd.timer.html) and [systemd.time(7)](https://www.freedesktop.org/software/systemd/man/latest/systemd.time.html): `OnCalendar=`, `Persistent=`, `AccuracySec=` and the calendar grammar.
- [systemd-run(1)](https://www.freedesktop.org/software/systemd/man/latest/systemd-run.html) and [systemd-analyze(1)](https://www.freedesktop.org/software/systemd/man/latest/systemd-analyze.html): the two tools that reproduce and lint a service context without writing a unit file.
- [sd_notify(3)](https://www.freedesktop.org/software/systemd/man/latest/sd_notify.html) and [systemd-notify(1)](https://www.freedesktop.org/software/systemd/man/latest/systemd-notify.html): the readiness, status and watchdog protocol a shell script can speak.
- [src/basic/env-util.c](https://raw.githubusercontent.com/systemd/systemd/main/src/basic/env-util.c) and [src/core/load-fragment.c](https://raw.githubusercontent.com/systemd/systemd/main/src/core/load-fragment.c): `replace_env_argv()` and `config_parse_exec()`, the code that turns an `ExecStart=` line into an argv vector.
- [open(2)](https://man7.org/linux/man-pages/man2/open.2.html) and [fs/inode.c](https://raw.githubusercontent.com/torvalds/linux/master/fs/inode.c): why opening a socket through `/dev/stderr` returns `ENXIO`.
- [POSIX.1-2024 Shell Command Language](https://pubs.opengroup.org/onlinepubs/9799919799/utilities/V3_chap02.html): XCU 2.8.2 exit status of signalled commands and 2.12 signal handling inside scripts.
- [CVE-2023-26604](https://services.nvd.nist.gov/rest/json/cves/2.0?cveId=CVE-2023-26604) and [CVE-2021-33910](https://services.nvd.nist.gov/rest/json/cves/2.0?cveId=CVE-2021-33910): the systemctl pager escalation and the unit-name `alloca()` crash, the two primary records behind the security advice above.
