---
type: concept
track: [sde, distinguished, low-latency, cloud-ai]
level:
status: solid
last_reviewed:
sources:
  - "https://raw.githubusercontent.com/torvalds/linux/master/init/main.c"
  - "https://raw.githubusercontent.com/torvalds/linux/master/init/Kconfig"
  - "https://raw.githubusercontent.com/torvalds/linux/master/Documentation/admin-guide/init.rst"
  - "https://raw.githubusercontent.com/torvalds/linux/master/kernel/signal.c"
  - "https://raw.githubusercontent.com/torvalds/linux/master/kernel/exit.c"
  - "https://raw.githubusercontent.com/torvalds/linux/master/kernel/fork.c"
  - "https://raw.githubusercontent.com/mkerrisk/man-pages/master/man7/pid_namespaces.7"
  - "https://raw.githubusercontent.com/mkerrisk/man-pages/master/man2/reboot.2"
  - "https://raw.githubusercontent.com/mkerrisk/man-pages/master/man5/proc.5"
  - "https://raw.githubusercontent.com/mkerrisk/man-pages/master/man2/prctl.2"
  - "https://pubs.opengroup.org/onlinepubs/9799919799/utilities/V3_chap02.html"
  - "https://raw.githubusercontent.com/slicer69/sysvinit/master/src/init.c"
  - "https://raw.githubusercontent.com/slicer69/sysvinit/master/src/init.h"
  - "https://raw.githubusercontent.com/slicer69/sysvinit/master/src/initreq.h"
  - "https://raw.githubusercontent.com/slicer69/sysvinit/master/doc/Changelog"
  - "https://raw.githubusercontent.com/Distrotech/sysvinit/master/man/inittab.5"
  - "https://sources.debian.org/data/main/s/sysvinit/3.18-2/debian/src/sysv-rc/rc"
  - "https://www.debian.org/doc/debian-policy/ch-opersys.html"
  - "https://manpages.debian.org/trixie/insserv/insserv.8.en.html"
  - "https://refspecs.linuxfoundation.org/LSB_5.0.0/LSB-Core-generic/LSB-Core-generic/iniscrptact.html"
  - "https://refspecs.linuxfoundation.org/LSB_5.0.0/LSB-Core-generic/LSB-Core-generic/initscrcomconv.html"
  - "https://refspecs.linuxfoundation.org/LSB_5.0.0/LSB-Core-generic/LSB-Core-generic/facilname.html"
  - "https://raw.githubusercontent.com/mirror/busybox/master/init/init.c"
  - "https://raw.githubusercontent.com/systemd/systemd/v259/src/sysv-generator/sysv-generator.c"
  - "https://raw.githubusercontent.com/systemd/systemd/v259/man/systemd-sysv-generator.xml"
  - "https://raw.githubusercontent.com/systemd/systemd/v259/src/basic/special.h"
  - "https://raw.githubusercontent.com/systemd/systemd/v259/src/shared/exit-status.h"
  - "https://raw.githubusercontent.com/systemd/systemd/v259/src/basic/constants.h"
  - "https://raw.githubusercontent.com/systemd/systemd/v259/meson_options.txt"
  - "https://raw.githubusercontent.com/systemd/systemd/v259/man/systemd.kill.xml"
  - "https://raw.githubusercontent.com/systemd/systemd/v259/man/systemd-notify.xml"
  - "https://raw.githubusercontent.com/systemd/systemd/v259/man/systemd.exec.xml"
  - "https://raw.githubusercontent.com/systemd/systemd/v259/man/systemd-analyze.xml"
  - "https://raw.githubusercontent.com/systemd/systemd/main/NEWS"
  - "https://raw.githubusercontent.com/systemd/systemd/main/man/systemd.service.xml"
  - "https://raw.githubusercontent.com/systemd/systemd/main/man/systemd.xml"
  - "https://raw.githubusercontent.com/systemd/systemd/main/man/sd_notify.xml"
  - "https://raw.githubusercontent.com/systemd/systemd/main/man/daemon.xml"
  - "https://raw.githubusercontent.com/systemd/systemd/main/man/systemd-system.conf.xml"
  - "https://raw.githubusercontent.com/systemd/systemd/main/docs/INCOMPATIBILITIES.md"
  - "https://api.github.com/repos/systemd/systemd/issues/2402"
  - "https://services.nvd.nist.gov/rest/json/cves/2.0?cveId=CVE-2017-1000082"
  - "https://services.nvd.nist.gov/rest/json/cves/2.0?cveId=CVE-2021-33910"
  - "https://raw.githubusercontent.com/krallin/tini/master/README.md"
  - "https://raw.githubusercontent.com/OpenRC/openrc/master/man/openrc-run.8"
  - "https://wiki.alpinelinux.org/wiki/OpenRC"
---

# Init Systems SysV and systemd

> [!summary] Claim
> PID 1 is the one process the kernel will not let die, and sysvinit, BusyBox init, and systemd differ only in how they turn that role into services: respawned inittab lines plus ordered shell scripts, a flat inittab with no runlevels, or a supervised dependency graph of units.

Part of [Linux System Interfaces](README.md) in [Shell and Unix Engineering](../README.md).

## TL;DR

- Mechanism: `kernel_init()` execs the first program that works (initramfs `/init`, `init=`, `/sbin/init`, `/etc/init`, `/bin/init`, `/bin/sh`) and that process becomes PID 1, the reaper of orphans, which the kernel shields from `SIGKILL` and from signals it has no handler for.
- Rule: a SysV script must be idempotent, answer `start`, `stop`, `restart`, `force-reload`, and `status` with the LSB exit codes, and leave no inherited descriptor in the daemon; a new service should be a native unit with `Type=notify` or `Type=exec`.
- Trap: `start` returning 0 proves only that a `fork` happened, because SysV has no readiness protocol, and `kill -0 PID` proves only that some process has that number.
- Portability fact: systemd removed SysV script support in v260 (2026-03-17), BusyBox init has no runlevels at all, and `/bin/sh` is dash on Debian, BusyBox ash on Alpine, and bash 3.2 in POSIX mode on macOS (where PID 1 is `launchd`).
- When not to use it: do not write new `/etc/init.d` scripts, do not run a plain shell as PID 1 in a container without a reaper, and do not model service order with `S` numbers when a dependency graph exists.

## Mental model

```mermaid
flowchart TD
  K["kernel_init()<br/>init/main.c"] -->|"kernel_execve of the first<br/>init that exists"| P1["PID 1<br/>unkillable, adopts orphans"]
  P1 --> SV["sysvinit<br/>reads /etc/inittab"]
  P1 --> BB["BusyBox init<br/>inittab, no runlevels"]
  P1 --> SD["systemd<br/>units, targets, cgroups"]
  SV -->|"runlevel change"| RC["rc N<br/>K links stop, S links start"]
  RC --> SC["init.d script<br/>LSB actions, pid file"]
  SD -->|"Type=forking, pre-v260 wrapper"| SC
  SD -->|"Type=notify, READY=1"| ND["native daemon"]
  SC --> D["daemon process"]
  ND --> D
  D -->|"parent exits"| P1
```

The kernel execs one program and that program is PID 1.
sysvinit and BusyBox init read `/etc/inittab` and spawn entries; sysvinit additionally turns a runlevel change into one `rc N` run, which walks the `K` and `S` symlinks of `/etc/rcN.d` in name order and calls each target script with `stop` or `start`.
systemd replaces the walk with a dependency graph, and until v259 it wrapped each init script in a generated `Type=forking` unit so the two worlds could coexist.
Whichever path starts the daemon, its parent is a short-lived script or the manager itself, so when that parent exits the daemon is reparented to PID 1, which is why PID 1 must reap.

## How it works

### The kernel hands over to PID 1

`kernel_init()` in `init/main.c` finishes boot work (`kernel_init_freeable()`, `free_initmem()`, `mark_readonly()`), then looks for something to exec (Linux master, as of 2026-11).
The order, taken from that function, is:

1. `ramdisk_execute_command`, default `/init`, replaced by `rdinit=`; if it is not accessible it is silently set to NULL unless `rdinit=` was given, in which case `kernel_init_freeable()` prints a warning.
   The initramfs case belongs to [[initramfs-and-Boot-Scripts]].
2. `execute_command`, set by `init=`; if that exec fails the kernel panics with `Requested init %s failed (error %d).` and does not try the rest.
3. `CONFIG_DEFAULT_INIT` when it is non-empty; a failure only logs.
4. `try_to_run_init_process` on `/sbin/init`, `/etc/init`, `/bin/init`, `/bin/sh`, in that order.
5. `panic("No working init found.  Try passing init= option to kernel. See Linux Documentation/admin-guide/init.rst for guidance.")` (two spaces after the first full stop, as in the source).

`run_init_process()` sets `argv_init[0]` to the file name and calls `kernel_execve(init_filename, argv_init, envp_init)`.
The defaults are `argv_init = { "init", NULL }` and `envp_init = { "HOME=/", "TERM=linux", NULL }`.
Boot options the kernel does not recognise are handed to init by `unknown_bootoption()`: one with `=` becomes an environment string, one without becomes an argument, a name containing a dot is left to modules, and everything after `--` goes to init as arguments through `set_init_arg()`.
Each list is capped at `CONFIG_INIT_ENV_ARG_LIMIT`, default 32 (128 on UML), and an overflow makes the kernel panic later with the offending parameter named.
That cap is why `init=/bin/sh -- a b c` works but a 40-option kernel command line aimed at init does not.
`Documentation/admin-guide/init.rst` lists why the exec can fail: no root filesystem, no binary, a broken console, a missing dynamic loader, a wrong architecture, or a script whose interpreter is itself missing.

Rescue consequence: `init=/bin/sh` runs a shell as PID 1, which has none of the reaping or signal duties below, so use it only to repair a system you are about to reboot.

### What the kernel does differently for PID 1

- At fork time `copy_process()` in `kernel/fork.c` marks a new PID-namespace init as the namespace's `child_reaper` and sets `SIGNAL_UNKILLABLE` in its signal flags.
- `sig_task_ignored()` in `kernel/signal.c` drops `SIGKILL` and `SIGSTOP` sent to the global init (`is_global_init(t) && sig_kernel_only(sig)`), and drops any signal whose handler is `SIG_DFL` for a `SIGNAL_UNKILLABLE` task unless the signal was forced and is a kernel-only one.
  So `kill -TERM 1` does nothing unless PID 1 installed a handler for it, and that is a property of the kernel, not of any init program (see also `pid_namespaces(7)`).
- `force_sig_info_to_task()` clears `SIGNAL_UNKILLABLE` when the kernel itself forces a signal with `SIG_DFL` (for example a `SIGSEGV` from init's own bug), except for traced tasks, so a crash can still kill init.
- `do_exit()` in `kernel/exit.c` panics with `Attempted to kill init! exitcode=0x%08x` when the last thread of the global init exits.
  A crash of PID 1 is a crash of the machine.
- For a container's init the rule differs: `pid_namespaces(7)` says that when the init of a PID namespace terminates, the kernel kills every process in the namespace with `SIGKILL`, and later `fork` into that namespace fails with `ENOMEM`.
  Signals from an ancestor namespace reach it only if it has a handler, except `SIGKILL` and `SIGSTOP`, which are forced.
- Orphans: `forget_original_parent()` asks `find_child_reaper()` for the namespace's `child_reaper`, and `PR_SET_CHILD_SUBREAPER` lets another process volunteer.
  The lab's C probe shows both cases.
- Ctrl-Alt-Del: with CAD disabled (`LINUX_REBOOT_CMD_CAD_OFF`), `reboot(2)` says the key combination sends `SIGINT` to init, which is why every init program has a `ctrlaltdel` path.

See [[Namespaces-from-the-Shell-unshare-and-nsenter]] for creating a PID namespace from the shell and [[PID-1-and-Signal-Forwarding]] for the container-side consequences.

### sysvinit: inittab and runlevels

The sysvinit `init` binary is also `telinit`: `main()` in `src/init.c` computes `isinit = (getpid() == 1)`, lets `-i` or `--init` force it, and otherwise exits through `telinit()` (sysvinit 3.x, slicer69/sysvinit master, as of 2026-11).
An entry is `id:runlevels:action:process` (`inittab(5)`).
The `id` is 1 to 4 characters, runlevels are `0`-`6` plus `A`, `B`, `C` for `ondemand` entries, and the actions are `respawn`, `wait`, `once`, `boot`, `bootwait`, `off`, `ondemand`, `initdefault`, `sysinit`, `powerwait`, `powerfail`, `powerokwait`, `powerfailnow`, `ctrlaltdel`, and `kbrequest`.
`sysinit` entries run before `boot` and `bootwait` entries, and the `runlevels` field of all three is ignored (`inittab(5)`).
When the runlevel changes, running processes that are not listed for the new level get `SIGTERM` and then `SIGKILL`; `WAIT_BETWEEN_SIGNALS` is 3 seconds in `src/init.h`.
A leading `+` in the process field suppresses utmp and wtmp accounting.

Children get a built environment: `init_buildenv()` adds `SHELL`, `RUNLEVEL`, `PREVLEVEL`, `CONSOLE`, and `INIT_VERSION=sysvinit-<version>`.
That is how an `rc` script learns the previous level (`PREVLEVEL`, `N` on first boot).

The distribution wires runlevel changes to scripts through inittab lines that call `rc`; `inittab(5)` itself cites `/etc/init.d/rc` and `/etc/init.d/boot` as typical `process` fields.

Respawn throttling lives in `spawn()`:

```c
/* simplified from src/init.c spawn(); constants from src/init.h */
if (ch->tm + TESTTIME > t) ch->count++; else { ch->count = 0; ch->tm = t; }
if (ch->count >= MAXSPAWN) { /* "respawning too fast: disabled for 5 minutes" */ ... }
```

With `MAXSPAWN` 10, `TESTTIME` 120, and `SLEEPTIME` 300, an entry that dies at once is started ten times and the eleventh attempt is refused.
The window is fixed at the first spawn and does not slide, so a daemon crashing every 12 seconds is never throttled while one crashing every 11 seconds is; the lab's `respawn-throttle.sh` reproduces both boundaries.
`fail_check()` re-enables the entry when `tm + SLEEPTIME < t`, a strict comparison, so the first retry is at 301 seconds after the disable.

Control channel: `init` creates `/run/initctl` with `mkfifo(INIT_FIFO, 0600)` and opens it `O_RDWR|O_NONBLOCK`; requests carry the magic `0x03091969` and a command such as `INIT_CMD_RUNLVL`, and `INIT_CMD_SETENV` accepts only variables whose names start with `INIT_` (`initcmd_setenv()`).
`telinit` writes a request to that FIFO (`request.magic = INIT_MAGIC`).
Signals: `SIGHUP` re-reads inittab, `SIGUSR1` closes and reopens the FIFO, `SIGPWR` reads a power-status file and runs the `power*` entries, `SIGINT` runs `ctrlaltdel`, `SIGWINCH` runs `kbrequest`.
The `U` request (`telinit U`) makes init re-execute itself (`my_re_exec()`), handing its state over an inherited descriptor, `STATE_PIPE` (fd 11).

### The rc script and the K and S links

The runlevel directory convention is a distribution convention layered on inittab, not part of the kernel or of `init.c`.
Debian's `/etc/init.d/rc` (sysvinit 3.18-2, `debian/src/sysv-rc/rc`) shows it, and its sequential branch is what `rc.sh` in the lab models:

```sh
# simplified excerpt of the sequential branch of debian/src/sysv-rc/rc
case "$runlevel" in 0 | 6) ACTION=stop ;; *) ACTION=start ;; esac
# first the K links, only when there is a previous runlevel
for s in "/etc/rc$runlevel.d/K"*; do
  level=${s#/etc/rc$runlevel.d/K}; level=${level%%[a-zA-Z]*}
  [ "$level" = "$CURLEVEL" ] && continue
  CURLEVEL=$level
  SCRIPTS=""
  for i in "/etc/rc$runlevel.d/K$level"*; do [ -f "$i" ] && SCRIPTS="$SCRIPTS $i"; done
  startup stop $SCRIPTS
done
# then the S links with $ACTION, grouped by order number the same way
```

Facts visible in that file:

- It groups links by the leading order number and hands each group to `startup()`, but in this sequential branch `startup()` still runs the group's scripts one after another; parallelism comes only from the `makefile` branch, where `startpar` works from the `.depend.*` files instead of the groups.
- In runlevels `0` and `6` the `S` links are run with `stop`.
- `K` links run only when `PREVLEVEL` is not `N`.
- The loop never inspects an exit status, a failed script does not stop the run, and the script ends with `exit 0`; a `trap on_exit EXIT` prints an error only if the script dies outside its normal flow.
- Concurrency is `makefile` style through `startpar` only when `/etc/init.d/.depend.boot`, `.depend.start`, and `.depend.stop` exist and are non-empty (`[ -s ... ]`), `/etc/init.d/.legacy-bootordering` is absent, and `/proc/cmdline` does not contain `concurrency=none`; otherwise it falls back to the serial loop.
- A dangling link is skipped by `[ ! -f "$i" ] && continue`.
- Ordering comes from the shell's pathname expansion: `"/etc/rc$runlevel.d/S"*` expands sorted by the collating sequence of the current locale, with ties broken bytewise (POSIX.1-2024 XCU 2.14.3).
  That is why order numbers are written with two digits: `S9x` sorts after `S10x` in the C locale.

`insserv(8)` is the tool that writes those links: it reads the LSB header of every script, computes dependencies, and reorders the symlinks of the runlevel directories, and it reads `$facility` definitions from `/etc/insserv.conf`.
The lab's `lsb-order.sh` reproduces the ordering idea (levels of the dependency graph).

### The LSB init script contract

LSB 5.0 (System Initialization, "Init Script Actions") says an init script takes one argument: `start`, `stop`, `restart`, `try-restart`, `reload`, `force-reload`, or `status`.
`start`, `stop`, `restart`, `force-reload`, and `status` are mandatory; `reload` and `try-restart` are optional.
The script must behave sensibly when started twice or stopped twice, and must not kill similarly named user processes.

Exit codes for `status`: 0 running, 1 dead and a `/var/run` pid file exists, 2 dead and a `/var/lock` lock file exists, 3 not running, 4 unknown; 5-99 are reserved for LSB, 100-149 for distributions, 150-199 for applications.
For every other action 0 means success, and these are also success: `start` on a running service, `stop` on a stopped one, `restart` or `try-restart` on a stopped one, and `force-reload` that restarted instead.
Errors use 1 generic, 2 bad argument, 3 unimplemented, 4 insufficient privilege, 5 not installed, 6 not configured, 7 not running.

The header block (LSB "Comment Conventions") is delimited by `### BEGIN INIT INFO` and `### END INIT INFO`; every line starts with `#`, the form is `# keyword: args` with exactly one space after the `#`, and a continuation after `Description:` uses a tab or more than one space.
Keywords: `Provides`, `Required-Start`, `Required-Stop`, `Should-Start`, `Should-Stop`, `Default-Start`, `Default-Stop`, `Short-Description`, `Description`, and `X-vendor-` extensions.
`Required-Start` names facilities that must be available first; `Should-Start` is the weak form; the system facilities `$local_fs`, `$network`, `$named`, `$portmap`, `$remote_fs`, `$syslog`, `$time` belong to the platform (LSB 5.0, Facility Names: implementations "shall provide" these).
The specification leaves open whether the header is evaluated at install time, at run time, or both ("It is unspecified whether the information is evaluated only when install_initd runs, when the init scripts are executed, or both"); Debian's `insserv` reads it at install time to write the links, while `INCOMPATIBILITIES.md` says systemd followed the headers "at runtime (and not at installation time like some implementations)".

Debian Policy 9.3.2 adds the practical rules: the script must not start a second copy, `start-stop-daemon --oknodo` is "usually" the way to get that, `set -e` is dangerous ("common init.d function libraries are not safe to call with set -e in effect"), tunables belong in `/etc/default/NAME`, and the script is "usually a conffile", so it survives a remove without purge.
Policy 9.3.1 (as of the page fetched 2026-11) states that systemd is the default init system in Debian and that a package shipping both a unit and a script should give them the same name so systemd ignores the script.

The lab's `initscript.sh` is a working model: pid file, the zombie-aware and name-aware liveness check, SIGTERM then SIGKILL escalation, the `status` codes 0, 1, 3, and 4, and the action errors 1 (a pid that survives `SIGKILL`), 2, 3, 5, and 6; `status` 2 (no lock file), error 4 (no privilege check), and error 7 are not modelled.

### The daemon half of the contract

A script starts a daemon, so the daemon must be safe to start from a script, an ssh session, or `$(...)`.
`daemon(7)` lists the traditional "SysV daemon" steps: close all descriptors above 2, reset signal handlers to default, reset the signal mask, sanitise the environment, `fork`, `setsid`, `fork` again so a terminal can never be re-acquired, exit the first child so PID 1 adopts the daemon, connect `/dev/null` to stdin, stdout, and stderr, `umask(0)`, `chdir("/")`, write the PID file race-free, drop privileges, notify the original process, and only then `exit()` the original.
It says explicitly that BSD `daemon()` should not be used because it implements only a subset of those steps.
The full mechanics are in [[Daemonization]] and [[Sessions-Process-Groups-and-Controlling-Terminals]].

The step shell scripts get wrong most often is the first: a daemon that keeps the script's stdout open keeps every reader of that pipe waiting.
The lab proves it: with `SVC_LEAK=1` a `$(...)` around `initscript.sh start` returns only after the daemon exited, and with the default redirections it returns while the daemon runs.

### systemd as PID 1

systemd(1) documents the control surface PID 1 offers through signals (this is where a shell-based or runit-style mental model breaks):

| Signal to systemd | Effect |
| --- | --- |
| `SIGTERM` | system manager serialises state and re-executes itself (like `daemon-reexec`) |
| `SIGINT` | starts `ctrl-alt-del.target`; more than 7 per 2 seconds triggers an immediate reboot |
| `SIGWINCH` | starts `kbrequest.target` |
| `SIGPWR` | starts `sigpwr.target` |
| `SIGHUP` | reloads configuration (like `daemon-reload`) |
| `SIGUSR1` / `SIGUSR2` | reconnect to D-Bus / dump state |
| `SIGRTMIN+3`, `+4`, `+5` | start `halt.target`, `poweroff.target`, `reboot.target` |

Compare BusyBox init: `halt_reboot_pwoff()` maps `SIGTERM` to reboot, `SIGUSR2` to poweroff, and `SIGUSR1` (and `SIGPWR`) to halt, and `SIGINT` runs the `ctrlaltdel` action.
The same signal means "reboot" in one PID 1 and "re-exec" in another, so a container runtime or a `kill 1` habit cannot be portable across init programs.

How systemd decides a service has started is the `Type=` setting (`systemd.service(5)`):

| Type | Started when | Cost or risk |
| --- | --- | --- |
| `simple` | right after `fork()`, before `execve()` | `systemctl start` succeeds even if the binary is missing or `User=` does not exist |
| `exec` | after `execve()` of the main binary succeeded | catches missing binary and bad `User=`, says nothing about readiness |
| `forking` | when the process the manager forked exits | needs `PIDFile=` to find the main process; the manual discourages it |
| `oneshot` | when the process exits | the default when `ExecStart=` is absent; start timeout disabled by default |
| `notify`, `notify-reload` | when the service sends `READY=1` | the service must speak the sd_notify protocol |
| `dbus` | when the bus name appears | needs `BusName=` |
| `idle` | like `simple`, but the exec is delayed until active jobs are dispatched | avoids interleaving shell-service output with console status |

`Type=forking` is the compatibility type: it reproduces the SysV contract that the parent exits when initialisation is done, and the manager "will consider the unit started when the parent process exits".
The manual notes the manager never writes `PIDFile=`, removes it after shutdown if present, and applies extra checks when an unprivileged user owns it: it may not be a symlink to a file owned by a different user, and it must name a process already in the service.

The sd_notify protocol (`sd_notify(3)`) is a single `AF_UNIX` datagram to the socket named by `$NOTIFY_SOCKET` (a path, or an abstract socket when the name starts with `@`), accompanied by `SCM_CREDENTIALS`; `READY=1` is the only readiness value, `MAINPID=`, `STOPPING=1`, `WATCHDOG=1`, and `EXTEND_TIMEOUT_USEC=` extend it, and at most 253 descriptors can be passed in one message on Linux.
A shell script reports readiness with `systemd-notify --ready`, which `systemd-notify(1)` documents as equivalent to sending `READY=1`.

Defaults that matter: `DefaultTimeoutStartSec=` and `DefaultTimeoutStopSec=` are 90 seconds (the `default-timeout-sec` build option in `meson_options.txt` v259), `DefaultRestartSec=` is 100 ms, and `RemainAfterExit=` defaults to `no`.
`KillMode=control-group` kills every process left in the unit's cgroup after the stop command; see [[cgroups-v2-from-the-Shell]].

### How systemd ran SysV scripts (v259 and earlier)

Until v259 the `systemd-sysv-generator` (`src/sysv-generator/sysv-generator.c`, marked deprecated in its own header comment) ran at boot and on every `daemon-reload`, scanned `/etc/init.d`, and wrote one unit per script into the generator directory.
`load_sysv()` is a small state machine (`NORMAL`, `LSB`, `LSB_DESCRIPTION`, `DESCRIPTION`, `USAGE_CONTINUATION`) that reads the header, the Red Hat `pidfile:` and `description:` lines, and guesses reload support from any non-comment line that mentions `usage` and lists `reload` between `{` or `|` and `|`, `}`, or `"` (`usage_contains_reload()`).
`generate_unit_file()` then prints a fixed `[Service]` shape:

```ini
[Service]
Type=forking
Restart=no
TimeoutSec=5min
IgnoreSIGPIPE=no
KillMode=process
GuessMainPID=no
RemainAfterExit=yes   ; "no" plus PIDFile= when a pidfile: line named an absolute path
SuccessExitStatus=5 6 ; only when an LSB block was present
ExecStart=/etc/init.d/NAME start
ExecStop=/etc/init.d/NAME stop
ExecReload=/etc/init.d/NAME reload ; only when the usage line lists reload
```

`handle_provides()` and `handle_dependencies()` translate facilities through a table: `$local_fs` and `$syslog` map to nothing, `$network` to `network-online.target`, `$named` to `nss-lookup.target`, `$portmap` to `rpcbind.target`, `$remote_fs` to `remote-fs.target`, `$time` to `time-sync.target`; any other `$name` becomes `name.target`, and a bare name becomes `name.service` after stripping `.sh`.
Details that surprise people:

- `Required-Start` and `Should-Start` both become only `After=`; neither creates a `Requires=`, so a SysV service never pulls its dependency in (only `network-online.target` is also `Wants=`).
- `Provides:` target facilities become `Before=` plus `Wants=`, "strictly one-way": the targets do not pull in SysV services.
- `Default-Start` and `Default-Stop` are ignored; enablement comes from `S` links in `rc1.d` (`rescue.target`) through `rc5.d` (`graphical.target`), with `rc2.d`, `rc3.d`, and `rc4.d` all mapping to `multi-user.target`.
- `fix_order()` skips a pair of scripts when both have LSB headers, so `S` priorities order a pair only when at least one of the two is headerless.
- All wrapper units are ordered after `basic.target`: "systemd does not support SysV scripts as part of early boot".
- `KillMode=process` kills only the main process; the `systemd.kill(5)` manual marks it "not recommended!" because children escape the service manager's lifecycle.
- Every action has a 5 minute timeout, stdin is `/dev/null`, `restart` is always a `stop` plus a `start` implemented by systemd, and extra verbs and extra arguments are unsupported (`docs/INCOMPATIBILITIES.md`).
- Edits to a script take effect only after `systemctl daemon-reload`, by design.

The lab's `sysv-to-unit.sh` models `load_sysv()`, `handle_*()`, and `generate_unit_file()` closely enough to reproduce those rules from a header; it is a model, not the generator.

Removal timeline from `NEWS` (dates from the sign-off lines of each section, as of 2026-11):

| Release | Date | Change |
| --- | --- | --- |
| v258 | 2025-09-17 | `/dev/initctl`, `initctl`, `runlevel`, `telinit`, `init 3`-style commands, and `runlevel[0-6].target` removed; runlevel transitions no longer written to utmp and wtmp |
| v259 | 2025-12-17 | SysV script support deprecated, removal announced for v260 |
| v260 | 2026-03-17 | `systemd-sysv-generator`, `systemd-rc-local-generator` with `rc-local.service`, and `systemd-sysv-install` removed; `runlevel[0-6].target` restored only behind `-Dcompat-sysv-interfaces=yes` |

`docs/INCOMPATIBILITIES.md` now opens with "Since systemd v260, support for SysV functionality has been removed", and keeps the older text for history.
On a v260 or later system an unconverted `/etc/init.d/foo` is simply not a service.

### BusyBox init and OpenRC

BusyBox `init/init.c` documents in its usage text that BusyBox init "doesn't support multiple runlevels".
It says the runlevels field of `/etc/inittab` "is completely ignored" and tells the reader who wants runlevels to use sysvinit.
Without an inittab it behaves as if `::sysinit:/etc/init.d/rcS`, `::askfirst:/bin/sh`, `::ctrlaltdel:/sbin/reboot`, `::shutdown:/sbin/swapoff -a`, `::shutdown:/bin/umount -a -r`, and `::restart:/sbin/init` were present, plus `tty2` to `tty4` shells.
Its action classes are `SYSINIT`, `WAIT`, `ONCE`, `RESPAWN`, `ASKFIRST`, `CTRLALTDEL`, `SHUTDOWN`, and `RESTART`; `SIGHUP` re-reads inittab through a delayed handler "because modifying linked list of struct action's from a signal handler ... may be disastrous", `SIGTSTP` stops respawning until `SIGCONT`, and `SIGQUIT` re-execs the `restart` action.

Alpine Linux uses OpenRC: scripts live in `/etc/init.d`, configuration in `/etc/conf.d`, and the scripts are `openrc-run` scripts whose dependency information drives start and stop order; `supervise-daemon` is OpenRC's built-in light supervisor and the manual's recommended one, enabled with `supervisor=supervise-daemon` and fed a foreground daemon (`command_args_foreground`); `command_background` belongs to the default `start-stop-daemon` path, which does no supervision, and forces a pid file (`openrc-run(8)`).
macOS has none of these: PID 1 is `/sbin/launchd` (measured on this machine, 2026-11-28 with `ps -o pid=,comm= -p 1`).

## Numbers and limits

| Quantity | Value | Source or lab |
| --- | --- | --- |
| Kernel init search order | `/init` (initramfs), `init=`, `CONFIG_DEFAULT_INIT`, `/sbin/init`, `/etc/init`, `/bin/init`, `/bin/sh` | `init/main.c` `kernel_init()`, Linux master, as of 2026-11 |
| Default init argv and environment | `argv[0]` is the file name; env `HOME=/`, `TERM=linux` | `init/main.c` `argv_init`, `envp_init` |
| Init arguments and environment strings from the command line | 32 each (128 on UML) | `init/Kconfig` `INIT_ENV_ARG_LIMIT` |
| sysvinit respawn throttle | 10 spawns per 120 s window, then disabled 300 s | `src/init.h` `MAXSPAWN`, `TESTTIME`, `SLEEPTIME`; boundaries reproduced by the lab (11 s spacing trips, 12 s does not) |
| sysvinit TERM to KILL gap on runlevel change | 3 s | `src/init.h` `WAIT_BETWEEN_SIGNALS` |
| inittab id length | 1 to 4 characters | `inittab(5)` |
| inittab process field | up to 253 characters since sysvinit 3.14 (127 before) | `doc/Changelog` |
| `initctl` FIFO | `/run/initctl`, mode 0600, magic `0x03091969` | `src/initreq.h`, `src/init.c` |
| LSB `status` codes | 0, 1, 2, 3, 4; 5-99 LSB, 100-149 distro, 150-199 application, 200-254 reserved | LSB 5.0 "Init Script Actions" |
| LSB other-action error codes | 1 to 7; 8-99 LSB, 100-149 distro, 150-199 application | LSB 5.0 |
| systemd start and stop timeout | 90 s (build default) | `meson_options.txt` v259 `default-timeout-sec` |
| systemd restart delay | 100 ms | `systemd-system.conf(5)` |
| Generated SysV unit timeout | 5 min | `sysv-generator.c` `generate_unit_file()` |
| Ctrl-Alt-Del burst for forced reboot | more than 7 `SIGINT` in 2 s | `systemd(1)` |
| Descriptors per sd_notify message (Linux) | 253 | `sd_notify(3)` |
| `comm` length on Linux | 16 bytes including the NUL, so 15 visible characters | `proc(5)` `/proc/[pid]/comm` |
| `SysV` script support in systemd | removed in v260 (2026-03-17) | systemd `NEWS` |
| Lab: `initscript.sh` stop poll | 0.1 s ticks when `sleep 0.1` works, else 1 s | `initscript.sh` `do_stop` |
| Lab result on this machine | 38 of 38 tests pass under bash 5.3.15 on macOS (Darwin 27.3.0, arm64), 2026-11-28 | `bats --tap init-systems.bats`, `LAB_SHELL=bash` |

## Portability

Shell-side behavior that an init script or a shell supervisor depends on.
"Lab-asserted" means a test in `init-systems.bats` asserts the cell per family; the only shell run by the author is bash 5.3.15 on macOS, so every other cell is for the integrator's matrix to confirm.
The measured facts about the matrix images come from the shell matrix the vault already ran.

| Shell | `/bin/sh` of | `wait` status after `SIGTERM` death | Unquoted `$v` splits | Lab scripts as written |
| --- | --- | --- | --- | --- |
| POSIX sh | specification | `>128` (XCU 2.8.2 says a signal exit status is greater than 128) | yes | assumed by design |
| macOS bash 3.2.57 | macOS `/bin/sh` (POSIX mode) | 143, lab-asserted | yes | lab-asserted |
| bash 5.3 | none by default | 143, run here and asserted | yes | run here, 38 of 38 pass |
| zsh 5.9 native | none | 143, lab-asserted | no, one word | scripts call `emulate -R sh`; lab-asserted |
| zsh `--emulate sh` | none | 143, lab-asserted | yes | lab-asserted |
| dash 0.5.12 | Debian `sh` | 143, lab-asserted | yes | lab-asserted |
| ksh93 (93u+ 2012 on macOS, 93u+m 1.0.10 on Debian) | none | 271 (256 + 15), lab-asserted | yes | lab-asserted |
| mksh | none | 143 if the signal lands after `exec`, lab-asserted | yes | lab-asserted |
| yash 2.58.1 | none | 399 (384 + 15), lab-asserted | yes | lab-asserted |
| posh 0.14.1 | none | 143, lab-asserted | yes | lab-asserted |
| BusyBox ash 1.37.0 | Alpine `sh` | 143, lab-asserted | yes | lab-asserted |

The status numbers and the mksh timing caveat are recorded matrix results (`wait` reports 128 + N in most shells, 256 + N in ksh93, 384 + N in yash; non-interactive mksh catches `SIGTERM` until the child has exec'd).
The test waits until `/proc/PID/comm` (or `ps`) shows `sleep` before it sends the signal, so mksh cannot swallow it.
The splitting row is asserted by `native zsh does not split an unquoted expansion`.

Utilities and kernel interfaces the lab touches:

| Item | GNU or Linux | BSD or macOS | BusyBox | Basis |
| --- | --- | --- | --- | --- |
| Process name for the name check | `/proc/PID/comm`, 15 visible characters | `ps -o comm= -p PID` prints a path, the script strips the directory | `/proc/PID/comm` | `proc(5)`; macOS path form observed in the lab's use of `ps` |
| Process state for the zombie check | `State:` in `/proc/PID/status` | `ps -o stat=` first letter | `/proc/PID/status` | lab `proc_state` |
| `sleep 0.1` | not run here | accepted (observed: the lab ran on macOS) | not run here | the script tests `sleep 0.1` once and falls back to 1 s ticks when it fails |
| awk for `lsb-order.sh` | gawk, mawk | one-true-awk 20200816 on macOS | BusyBox awk | the test runs the script under every awk `lab_awks` finds and requires identical output |
| `prctl(PR_SET_CHILD_SUBREAPER)` | Linux 3.4 and later (tini README) | absent: the probe compiles and prints `unsupported` | same as the Linux kernel | the probe's `supported` mode; the macOS run is the proof |
| `false` | not run here | `/usr/bin/false` only (there is no `/bin/false` on this macOS) | not run here | the test searches `/usr/bin/false` then `/bin/false` |
| PID 1 | systemd, sysvinit, BusyBox init, OpenRC's init | `/sbin/launchd` | BusyBox init | `ps -p 1` on macOS; the sections above for Linux |

## Worked example

[lab](../labs/12-init-systems-sysv-and-systemd/)

The lab holds seven scripts and one C probe.
`initscript.sh` is the model init script; `rc.sh` models the sequential branch of Debian's `rc`; `lsb-order.sh` orders scripts by their LSB headers; `sysv-to-unit.sh` models the v259 generator; `respawn-throttle.sh` models `spawn()` and `fail_check()`; `supervise.sh` is a minimal shell supervisor; `naive-initscript.sh` is the anti-pattern; `reaper_probe.c` shows orphan adoption.

The core of the liveness check, as a simplified excerpt of `initscript.sh`:

```sh
# pid_is_service PID: alive (not a zombie) and running the service's binary
pid_is_service() {
  state=$(proc_state "$1")
  case $state in
    "" | Z | X) return 1 ;;
    *) ;;
  esac
  comm=$(proc_comm "$1")
  [ "$comm" = "$SVC_COMM" ]
}
```

and of `do_start`, the part that keeps the caller's descriptors out of the daemon:

```sh
(
  exec </dev/null 3>&-
  if [ "$SVC_LEAK" != 1 ]; then
    exec >/dev/null 2>&1
  fi
  svc_run
) &
pid=$!
printf '%s\n' "$pid" >"$pidfile.$$" && mv -f "$pidfile.$$" "$pidfile"
```

`svc_run` is `exec "$SVC_BIN" "$SVC_SECS"`, so the subshell's PID becomes the daemon's PID and `$!` is the right number to record.
Applying redirections inside the background subshell also avoids a yash job wrapper retaining the caller's stdout until the daemon exits.
Both the main and naive init scripts redirect this way, so their comparison isolates the effect of overwriting the PID file.
The pid file is written through a temporary name and `mv`, so a reader never sees a half-written file.

A session captured on macOS with bash 5.3 (the PID varies):

```text
$ initscript.sh status
labsvc is not running
exit=3
$ initscript.sh start
Starting labsvc: pid 13495
exit=0
$ initscript.sh status
labsvc is running (pid 13495)
exit=0
$ kill -KILL pid; initscript.sh status
labsvc is dead but its pid file exists
exit=1
$ initscript.sh stop
labsvc is not running
exit=0
```

The respawn model, captured from `respawn-throttle.sh s1000 ... s1011 c1310 c1311 s1312`:

```text
s1000 spawn
...
s1009 spawn
s1010 disabled
s1011 disabled
c1310 waiting
c1311 enabled
s1312 spawn
```

The `rc` model with links `S20a`, `S10b`, `K05c`, `K01d` in `rc2.d` and `PREVLEVEL` 3 logs, as asserted by the test:

```text
K01d stop
K05c stop
S10b start
S20a start
```

`lsb-order.sh` on scripts `a` (requires `$local_fs`), `b` (requires `a`), `c` (requires `b` and `a`), `d` (requires `$network`), and `e` (should-start `c`) prints:

```text
0 a
0 d
1 b
2 c
3 e
```

The generator model, fed a script with `Provides: foo foo-alias $time`, `Required-Start: $local_fs $network $remote_fs $syslog bar.sh`, `Should-Start: $named`, `X-Start-Before: baz`, a `# pidfile: /run/foo.pid` line, a `Usage:` line that lists `reload`, and `S20foo` links in `rc2.d`, `rc3.d`, and `rc5.d`, prints (the asserted text):

```text
[Unit]
Documentation=man:systemd-sysv-generator(8)
SourcePath=<root>/init.d/foo
Description=LSB: Foo daemon
Before=time-sync.target
Before=baz.service
Before=multi-user.target
Before=graphical.target
After=network-online.target
After=remote-fs.target
After=bar.service
After=nss-lookup.target
Wants=time-sync.target
Wants=network-online.target

[Service]
Type=forking
...
RemainAfterExit=no
PIDFile=/run/foo.pid
SuccessExitStatus=5 6
...
WantedBy=multi-user.target
WantedBy=graphical.target
```

The two `WantedBy=` lines are how the model prints enablement; the real generator writes no `[Install]` section and instead calls `generator_add_symlink()` to place the unit in `multi-user.target.wants/` and `graphical.target.wants/` (v259 `sysv-generator.c`).

`reaper_probe` prints `unsupported` on macOS (verified: the test passed there).
On Linux the tests assert `reparented-to-self=0On Linux the tests assert `reparented-to-self=0 reaped=0` for `plain` and `reparented-to-self=1 reaped=1 status=7` for `subreaper`.
Those values follow from `prctl(2)`: a subreaper "fulfills the role of init(1) for its descendant processes", an orphan is "reparented to the nearest still living ancestor subreaper", and the subreaper receives `SIGCHLD` and can `wait(2)` for it (`PR_SET_CHILD_SUBREAPER`, since Linux 3.4).
Only the macOS `unsupported` line was captured from a run (as of 2026-11); the Linux lines are the expected behavior, not recorded output.
ut the service is dead
> Trigger: the script backgrounds the daemon and exits; the daemon fails a moment later (bad config, port in use).
> Symptom: `start` exits 0, the pid file is left behind, and `status` later returns 1 ("dead but pid file exists").
> The lab reproduces it with `SVC_BIN=/usr/bin/false`.
> Fix: use a readiness protocol (`Type=notify` with `READY=1`, `systemd-notify`) or make the script poll the daemon's own readiness probe before returning; `Type=simple` has the same blind spot because "systemctl start command lines for simple services will report success even if the service's binary cannot be invoked successfully", so prefer `Type=exec` as a minimum.

> [!warning] `kill -0` is not a status check
> Trigger: a stale pid file whose number was reused, or a daemon that died and is a zombie waiting for its adopter.
> Symptom: `kill -0 "$(cat pidfile)"` succeeds, `status` says running, and a `stop` signals an unrelated process; LSB requires scripts not to "kill similarly-named user processes".
> Fix: check the process state is not `Z` and that `/proc/PID/comm` (15 characters on Linux) matches the daemon, as `pid_is_service` does; the lab's bystander test proves `stop` leaves an unrelated `tail` alone.
> A cgroup-based manager avoids the whole class by tracking membership instead of numbers.

> [!warning] The daemon holds the caller's stdout
> Trigger: `ssh host '/etc/init.d/foo start'`, `$(...)`, or a CI step that reads output until EOF, with a daemon started without redirections.
> Symptom: the command hangs until the daemon exits, even though the script already returned.
> The lab asserts that with `SVC_LEAK=1` the command substitution returns only after the daemon is gone.
> Fix: redirect stdin, stdout, and stderr of the daemon and close every other descriptor (`daemon(7)` step 1); in the lab `3>&-` also closes the test runner's descriptor so it does not wait either.
> See [[Close-on-Exec-and-Descriptor-Inheritance]].

> [!warning] `set -e` in an init script
> Trigger: `set -e` at the top, `kill "$(cat "$pidfile")"` in `stop`.
> Symptom: `stop` on a service that is not running fails with a non-zero status, which LSB defines as success, and `restart` aborts before it starts anything.
> The lab's `naive-initscript.sh` reproduces the failing `stop` (it has no `restart` action, so the abort is the interview question below), and starting it twice orphans the first daemon because only the second PID is recorded.
> Debian Policy 9.3.2 warns: "Be careful of using set -e in init.d scripts" because "Writing correct init.d scripts requires accepting various error exit statuses when daemons are already running or already stopped".
> Fix: no `set -e`, check each result, treat "already in the requested state" as success.
> See [[errexit-Semantics-and-Exceptions]].

> [!warning] Unpadded order numbers
> Trigger: link names such as `S9foo` and `S10bar`, or `S1foo` next to `S10bar`.
> Symptom: in the C locale `S10bar` runs before `S9foo`, because expansion sorts by collating sequence (POSIX.1-2024 XCU 2.14.3); and with the sequential branch of Debian's `rc`, group `S1` is the glob `S1*`, which also matches `S10bar`, so `S10bar` runs twice.
> The lab shows both with `rc.sh` (`S10b start`, `S10b start`, `S1a start`); that is a transcription of the loop, not a run of Debian's script.
> Fix: always two digits, which `update-rc.d` and `insserv` generate, and never hand-create links.

> [!warning] A shell as PID 1 in a container
> Trigger: `CMD ["sh", "-c", "..."]` or an application as PID 1 that has no `SIGTERM` handler and does not reap.
> Symptom: `SIGTERM` is silently dropped (the kernel ignores `SIG_DFL` signals for an unkillable init), the stop takes the runtime's full timeout, and abandoned grandchildren stay as zombies.
> `tini` documents exactly this: it exists to run as PID 1, forward signals, and reap, and `-s` registers it as a subreaper when it cannot be PID 1.
> Fix: run a reaper (`tini`, a runtime's `--init`) or a real init, and match the stop signal to the init (systemd treats `SIGTERM` as re-exec, BusyBox as reboot).
> See [[PID-1-and-Signal-Forwarding]] and [[Zombies-and-Orphans]].

> [!warning] Generated units that do not track the service
> Trigger: a pre-v260 SysV wrapper without a `pidfile:` line.
> Symptom: the unit is `RemainAfterExit=yes`, stays active forever, and "a service exiting on its own will not make systemd consider it stopped"; with `KillMode=process`, children survive `systemctl stop`.
> Fix: add the Red Hat `pidfile:` line as a stop-gap, but convert the script to a native unit; after v260 there is no generator to patch.

> [!warning] Mounting firmware variables writable
> Trigger: a boot or maintenance script that runs `rm -rf` over a tree with `efivarfs` mounted read-write.
> Symptom: systemd issue 2402 (opened 2016-01-21, "Mount efivarfs read-only") records an Arch Linux forum report that running `rm -rf` over a directory structure with a mounted `efivarfs` hard-bricked some MSI notebooks.
> Fix: mount `efivarfs` read-only by default and never recurse over pseudo-filesystems; see [[Safe-rm-and-Destructive-Operations]] and [[Kernel-Modules-and-dmesg]].

## Security and robustness

- PID 1 is root, in every namespace's trust root, and unkillable by design, so any memory error in it is both an escalation primitive and a denial of service.
  CVE-2021-33910 (NVD, published 2021-07-20) is a local crash in systemd's `basic/unit-name.c`: `strdupa` and `alloca` on an attacker-controlled path in versions before 246.15, 247.8, 248.5, and 249.1, "results in an operating system crash".
  That a PID 1 crash is a whole-machine crash is the `Attempted to kill init!` panic above.
- Parsing identity in a unit file is a privilege boundary: CVE-2017-1000082 (NVD, published 2017-07-07) says systemd v233 and earlier "fails to safely parse usernames starting with a numeric digit (e.g. "0day"), running the service in question with root privileges rather than the user intended."
  Prefer `DynamicUser=` or numeric-safe names and test that `systemctl show -p User` prints what you meant.
- A pid file is an instruction to signal an arbitrary PID as root.
  If its directory is writable by a service user, that user can name PID 1 or another service; the lab refuses 0 and 1 and anything non-numeric, and `PIDFile=` in systemd applies extra checks when an unprivileged user owns the file.
  Keep pid files under a root-owned `/run` subdirectory and re-verify the process name before every signal.
- `/etc/default/NAME` is sourced by the script, so it is code that runs as root; Debian Policy asks for "only variable settings and comments" but nothing enforces it.
  Treat the file mode as part of the script's trust.
- The classic context-inheritance problem: init scripts run with whatever the administrator's shell had, and `INCOMPATIBILITIES.md` records that "too much of the caller's execution context (environment block, umask, resource limits, audit trails, ...) ended up being inherited by the service".
  LSB says scripts "should not depend on the values of these environment variables"; the lab's script sets `PATH` itself and sources no environment.
- sysvinit's control FIFO is created with mode 0600 and its `SETENV` request is limited to names starting with `INIT_`, so a local user cannot inject `LD_PRELOAD` into the children `init` spawns.
- Hardening a service is a unit-file job (sandboxing, capabilities, syscall filters): [[Linux-Capabilities]], [[seccomp]], and [[systemd-Units-for-Scripts]].

## The principal's view

The decision is never "SysV or systemd" for a new service: it is native units where systemd is PID 1, and a deliberate minimal supervisor everywhere else.
SysV scripts survive in two places, embedded images that run BusyBox init or sysvinit (where the cost is hand-written ordering and no supervision), and legacy fleets mid-migration, where the date to plan around is v260 (2026-03-17): any distribution that ships systemd v260 or later will not run an `/etc/init.d` script at all.
The migration is mechanical and worth doing before the distribution upgrade forces it: read the LSB header, map `Required-Start` to `After=` (and `Requires=` or `Wants=` where you need a real dependency, which the generator never gave you), pick the right `Type=`, replace the pid file with `Type=notify` or `Type=exec`, and delete `set -e` and descriptor juggling because the manager already provides `/dev/null` stdio and a clean environment.

Trade-offs to name:

- A dependency graph removes ordering by luck, but it makes "what runs at boot" a computed answer, so test ordering with `systemd-analyze` rather than by reading files.
- A small init (BusyBox, `tini`, a runit-style supervisor) is easier to audit and has no dependency engine to fail, but you inherit every duty in the PID 1 section: reaping, signals, shutdown order, and respawn limits.
  sysvinit's throttle (10 per 120 s, then 5 minutes off) is an example of a policy you would otherwise forget.
- Shell is the right language for glue that runs once, wrapped by a unit; it is the wrong language for a supervisor, because `wait` status encoding differs by shell (143, 271, 399), `SIGCHLD` handling differs, and a shell is not a safe reaper.
  Use C, Go, or Rust for the supervisor and a shell script only as `ExecStart=` payload.
- In a container the question is almost always "do I need an init at all": one process that handles `SIGTERM` and has no children needs none; anything that forks needs a reaper, and anything that needs ordered shutdown of several processes needs a real supervisor, not a shell wrapper.

## Interview questions

> [!question] L5: What does the kernel do if `/sbin/init` does not exist and no `init=` is given?
>
> > [!success]- Answer
> > `kernel_init()` tries `/sbin/init`, then `/etc/init`, then `/bin/init`, then `/bin/sh`, each through `kernel_execve()`.
> > If all fail it panics with a "No working init found" message that suggests passing `init=`.
> > A failed `init=` is different: the kernel panics at once with "Requested init ... failed" and does not fall through to the list.
> >
> > Follow-up: Why does `init=/bin/sh` give you a shell that cannot reap or handle most signals, and what do you do before rebooting?

> [!question] L5: Why is `kill -0 "$(cat /run/foo.pid)"` an unreliable `status` check?
>
> > [!success]- Answer
> > `kill -0` succeeds for any process with that number, including a zombie and an unrelated process that reused the PID.
> > A correct check also requires a state other than `Z` and a matching `/proc/PID/comm` (15 visible characters on Linux).
> > LSB maps the outcomes to 0 running, 1 dead with a pid file, 3 not running, 4 unknown.
> >
> > Follow-up: What does systemd track instead of PIDs, and why does that fix PID reuse?

> [!question] L5: Predict the output of this runlevel run.
>
> `rc2.d` holds `S10a`, `S9b`, and `K05c`, the run is `rc.sh ROOT 2 3` in the C locale, and each script prints its link name and action.
>
> > [!success]- Answer
> > `K05c stop`, then `S10a start`, then `S9b start`.
> > `K` links run first because a previous runlevel (3) exists, and pathname expansion sorts bytewise in the C locale, so `S10a` sorts before `S9b` since `1` is less than `9`.
> > Rename to `S09b` to get the intended order.
> >
> > Follow-up: What happens with `S1a` and `S10b` in the sequential branch of Debian's `rc`, and why?

> [!question] L6: Why does `stop` fail on a stopped service, and why does `restart` never start it, in this script?
>
> ```sh
> #!/bin/sh
> set -e
> case $1 in
>   start) /usr/sbin/foo & echo $! >/run/foo.pid ;;
>   stop) kill "$(cat /run/foo.pid)"; rm -f /run/foo.pid ;;
>   restart) "$0" stop; "$0" start ;;
> esac
> ```
>
> > [!success]- Answer
> > On a stopped service `cat /run/foo.pid` fails, but a command substitution inside an argument does not trigger `set -e` by itself: `kill` still runs, with an empty operand, fails, and that failure makes `set -e` end the script, so `stop` exits non-zero (measured on macOS 2026-11-28: bash 3.2 and bash 5.3 reject the empty operand as "not a pid or valid job spec" and exit 1, zsh reports "illegal pid" and exits 1, dash reports "Illegal number" and exits 2); LSB requires 0 for "stop on a stopped service".
> > `restart` runs `"$0" stop`, which now aborts the whole script before `start`.
> > There is also no idempotence in `start` (a second call orphans the first daemon), no descriptor redirection, and no process-name check.
> > Remove `set -e`, treat a missing or stale pid file as "not running" and return 0, and record the PID only after verifying the process.
> >
> > Follow-up: Which of these defects does Debian Policy 9.3.2 call out by name?

> [!question] L6: Why does `ssh host '/etc/init.d/foo start'` hang after printing "Starting foo"?
>
> > [!success]- Answer
> > The daemon inherited the ssh session's stdout and stderr pipe, so the channel stays open until the daemon exits.
> > The script returned, but ssh waits for EOF, which needs every writer closed.
> > Redirect the daemon's stdin, stdout, and stderr to `/dev/null` (or a log) and close extra descriptors, as `daemon(7)` step 1 and step 9 require.
> >
> > Follow-up: How would you prove which process holds the descriptor, using only `/proc`?

> [!question] L6: How did systemd v259 translate a SysV `Required-Start: $network`, and what did the translation not guarantee?
>
> > [!success]- Answer
> > `$network` maps to `network-online.target`, and the generated unit got `After=network-online.target` and `Wants=network-online.target`.
> > Other `Required-Start` entries became only `After=`.
> > Nothing became `Requires=`, so a failed dependency did not stop the SysV service, and `Default-Start` was ignored entirely in favour of the `S` links in `rc2.d` to `rc5.d`.
> >
> > Follow-up: Why did all generated units order after `basic.target`, and what did that mean for early-boot scripts?

> [!question] L7+: Which `Type=` do you choose for a legacy self-forking daemon with a pid file, and which for a new Go service?
>
> > [!success]- Answer
> > The legacy daemon is `Type=forking` with `PIDFile=/run/foo.pid`: the manager considers it started when the forked parent exits and reads the main PID from the file; the manual discourages the type but it is the faithful translation of the SysV contract.
> > The Go service should be `Type=notify` (or `exec` if readiness is not observable), because `simple` reports success before `execve()` and `forking` needs a pid file and a double fork the language does not need.
> > Add `TimeoutStartSec=` and `EXTEND_TIMEOUT_USEC=` only if startup is slow; the 90 second default is a build option, not a law.
> >
> > Follow-up: What does `Type=notify` need from the service that `exec` does not, and how does a shell script supply it?

> [!question] L7+: What runs as PID 1 in a container image with three cooperating processes and ordered shutdown, and why not `sh -c`?
>
> > [!success]- Answer
> > Run a purpose-built init or supervisor as PID 1: it must install handlers for the stop signal (the kernel drops `SIG_DFL` signals to an unkillable init), forward it, reap orphans through `child_reaper`, and stop children in dependency order.
> > A shell loses on three counts: it does not forward signals by default, its `wait` status encodes signal deaths differently by implementation (143, 271, 399), and it does not run a shutdown policy.
> > If the init dies, the kernel kills the whole namespace with `SIGKILL`, so its failure mode must be "exit all" by design.
> > `tini` covers reaping and forwarding for a single child; three ordered processes call for a real supervisor or systemd in the container.
> >
> > Follow-up: What signal does your chosen init treat as "shut down", and how does the runtime know to send it?

> [!question] L7+: How do you migrate 400 hosts of custom `/etc/init.d` scripts before the distribution ships systemd v260?
>
> > [!success]- Answer
> > Inventory first: list every script, its LSB header, whether it has a `pidfile:` line, and which `S` links enable it, because v259 and earlier derived enablement from the links.
> > Generate each wrapper with `systemd-sysv-generator` on a v259 host, review the output, and turn it into a native unit with the right `Type=`, real `Requires=` where the old `After=` hid a hard dependency, and `KillMode=control-group` instead of the generator's `process`.
> > Replace pid files with `Type=notify` or `Type=exec`, delete descriptor juggling, and drop `/etc/default` sourcing in favour of `EnvironmentFile=`.
> > Roll out behind the old script for one release (a unit and a script with the same name make systemd prefer the unit), then remove the script before v260 lands, since after v260 it is silently inert.
> > Verify with `systemd-analyze verify` and a reboot test of ordering, not by reading files.
> >
> > Follow-up: Which of the generator's defaults (`TimeoutSec=5min`, `RemainAfterExit=yes`, `SuccessExitStatus=5 6`) would you deliberately not carry over?

## Related

Prerequisites: [[seccomp]]

Next: [[systemd-Units-for-Scripts]]

See also: [[Daemonization]], [[Zombies-and-Orphans]], [[Sessions-Process-Groups-and-Controlling-Terminals]], [[Close-on-Exec-and-Descriptor-Inheritance]], [[Signals-Dispositions-Masks-and-Delivery]], [[Exit-Status-and-Wait-Status]], [[Processes-fork-exec-and-wait]], [[PID-1-and-Signal-Forwarding]], [[Locking-and-Stale-Locks]], [[errexit-Semantics-and-Exceptions]], [[Pathname-Expansion]], [[initramfs-and-Boot-Scripts]], [[Namespaces-from-the-Shell-unshare-and-nsenter]], [[cgroups-v2-from-the-Shell]], [[Linux-Capabilities]], [[journald]], [[System-Calls-and-strace]], [[sysctl-and-proc-sys]], [[Kernel-Modules-and-dmesg]], [[The-proc-Filesystem]], [[Exit-Code-Contracts]], [[Idempotent-Scripts]]

## Further reading

- Linux `init/main.c`, function `kernel_init()`: the exact order in which the kernel looks for PID 1 and what each failure does.
- Linux `Documentation/admin-guide/init.rst`: the maintainers' list of why "No working init found" happens.
- Linux `kernel/signal.c` (`sig_task_ignored`), `kernel/exit.c` (`do_exit`, `find_child_reaper`), and `kernel/fork.c` (`SIGNAL_UNKILLABLE`): what makes PID 1 special.
- `pid_namespaces(7)` and `reboot(2)` (Linux man-pages): signals and termination rules for a namespace's init, and the Ctrl-Alt-Del contract.
- sysvinit `src/init.c`, `src/init.h`, `src/initreq.h`, and `inittab(5)`: respawn throttling, the control FIFO, and the action vocabulary.
- Debian `sysv-rc` `rc` script (sysvinit 3.18-2) and `insserv(8)`: the runlevel walk and how links are computed from headers.
- Debian Policy chapter 9 section 9.3: what a conforming init script and its `/etc/default` file look like, and the `set -e` warning.
- Linux Standard Base 5.0, System Initialization: the action names, exit codes, and `### BEGIN INIT INFO` header grammar.
- systemd `man/systemd.service.xml`, `man/systemd.xml`, `man/sd_notify.xml`, and `man/daemon.xml`: `Type=` semantics, PID 1 signals, the readiness protocol, and the traditional daemon steps.
- systemd v259 `src/sysv-generator/sysv-generator.c` and `docs/INCOMPATIBILITIES.md`: the exact translation rules and the documented gaps of the compatibility layer.
- systemd `NEWS` entries for v258, v259, and v260: the dated removal of runlevels and SysV script support.
- BusyBox `init/init.c`: a complete small init in one file, including the usage text on runlevels.
- OpenRC `openrc-run(8)` and the Alpine OpenRC page: the dependency-based script model used outside systemd.
- `tini` README: the shortest correct statement of what a container init must do.
- POSIX.1-2024 XCU 2.14.3: why `S9x` sorts after `S10x`.
- NVD records for CVE-2017-1000082 and CVE-2021-33910, and systemd issue 2402: three real failures of PID 1 and its configuration surface.
