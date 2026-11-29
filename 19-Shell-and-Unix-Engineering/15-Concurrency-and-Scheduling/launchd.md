---
type: concept
track: [sde, distinguished]
level:
status: solid
last_reviewed:
sources:
  - "https://developer.apple.com/library/archive/documentation/MacOSX/Conceptual/BPSystemStartup/Chapters/Introduction.html"
  - "https://developer.apple.com/library/archive/documentation/MacOSX/Conceptual/BPSystemStartup/Chapters/DesigningDaemons.html"
  - "https://developer.apple.com/library/archive/documentation/MacOSX/Conceptual/BPSystemStartup/Chapters/CreatingLaunchdJobs.html"
  - "https://developer.apple.com/library/archive/documentation/MacOSX/Conceptual/BPSystemStartup/Chapters/ScheduledJobs.html"
  - "https://developer.apple.com/library/archive/technotes/tn2083/_index.html"
  - "https://github.com/apple-oss-distributions/launchd"
  - "https://github.com/apple-oss-distributions/launchd/tags"
  - "https://pubs.opengroup.org/onlinepubs/9799919799/utilities/crontab.html"
  - "https://pubs.opengroup.org/onlinepubs/9799919799/utilities/at.html"
  - "https://api.github.com/repos/apple-oss-distributions/launchd/tags"
  - "https://github.com/apple-oss-distributions/launchd/blob/launchd-842.92.1/src/core.c"
---

# launchd

> [!summary] Claim
> `launchd` is macOS's process 1 and its only supported job manager: it replaces `cron`, `inetd`, `init` and a supervisor with one declarative plist per job, so a scheduled script is not "a line in a table" but a service whose environment, process group, restart throttle, stop timeout and missed-run behavior are all defined by launchd rather than by your script.

Part of [Concurrency and Scheduling](README.md) in [Shell and Unix Engineering](../README.md).

## TL;DR

- Mechanism: the kernel starts `launchd` as the first process, you register a job by `launchctl bootstrap` of a property list into a domain (`system`, `user/UID`, `gui/UID`), and launchd `fork`s, sets up the child's attributes, and `posix_spawn`s the program directly, with no shell, when a trigger fires.
- Rule: use `StartCalendarInterval` for wall-clock schedules (a missed one while asleep runs once at wake), `StartInterval` for "N seconds apart" (a missed one is lost), `KeepAlive` only for real daemons, and never let the job daemonize.
- Trap: the job gets a minimal environment (`PATH=/usr/bin:/bin:/usr/sbin:/sbin`, cwd `/`, no stdin), runs in its own process group that launchd signals when the job exits, and `ProgramArguments` is an argv array, so `"/bin/echo hi && true"` as one element fails with `EX_CONFIG` instead of running a pipeline.
- Portability fact: `launchd` and `launchctl` exist only on Darwin (the lab asserts `launchctl` is absent on Linux), `StartCalendarInterval` has no ranges, lists or steps, and the public source stops at launchd-842.92.1, whose defaults (for example the 20 second exit timeout) no longer match macOS 27.3 (5 seconds, measured).
- When not to use it: on any non-Darwin host, for a job that must behave identically on Linux and macOS (write a thin generator over `cron` or a systemd timer instead), and for anything needing dependency ordering or job-level retry policy, which launchd deliberately does not model.

## Mental model

```mermaid
flowchart TD
  K["kernel<br/>starts launchd as PID 1"] --> SD["system domain<br/>/Library/LaunchDaemons"]
  K --> UD["user/UID and gui/UID domains<br/>/Library/LaunchAgents<br/>~/Library/LaunchAgents"]
  PL["plist<br/>Label, ProgramArguments,<br/>triggers, limits"] -->|"launchctl bootstrap"| DOM["registered service<br/>no process yet"]
  UD --> DOM
  DOM --> TRG{"trigger?<br/>RunAtLoad, StartInterval,<br/>StartCalendarInterval,<br/>KeepAlive, path, socket"}
  TRG -->|"fires"| THR{"started less than<br/>ThrottleInterval ago?"}
  THR -->|"yes: EVFILT_TIMER delay"| THR
  THR -->|"no"| SP["fork, apply attributes<br/>posix_spawn the program"]
  SP --> RUN["job runs as group leader<br/>minimal environment"]
  RUN -->|"exits"| RP["wait4, record status,<br/>killpg SIGTERM unless<br/>AbandonProcessGroup"]
  RUN -->|"bootout or kill"| STP["SIGTERM, then SIGKILL<br/>after ExitTimeOut"]
  RP --> TRG
```

The kernel starts launchd, which owns a system domain and one or more per-user domains; a plist only becomes a service when `launchctl bootstrap` loads it into a domain, and at that point launchd holds the triggers (timers, sockets, paths) but runs nothing.
When a trigger fires, launchd checks the throttle, which compares the time since the previous start with `ThrottleInterval`, and if the job started too recently it parks the start on a timer instead of spawning.
Otherwise it forks, applies working directory, umask, stdio and environment in the child, and `posix_spawn`s the program, which becomes a process-group leader.
When the process exits, launchd reaps it, records the status, and kills whatever is left in the job's process group unless `AbandonProcessGroup` is set; the loop then waits for the next trigger.
A `bootout` or `launchctl kill` takes the other arrow: `SIGTERM`, then `SIGKILL` after `ExitTimeOut`.

## How it works

### What launchd is, and what a domain is

`launchd(8)` says it is invoked by the kernel as the first process on the system, manages processes for the system and for individual users, and cannot be invoked directly (launchd(8), macOS 27.3 page dated 2013-11-25).
`launchctl(1)` (page dated 2014-10-01) defines the vocabulary: a domain manages the execution policy for a collection of services, a service is a virtual process that is always available to be spawned in response to demand, and endpoints are the messages or events that cause the spawn.
The domain specifiers are `system/`, `user/<uid>/`, `login/<asid>/`, `gui/<uid>/` and `pid/<pid>/`; `gui/<uid>` is the form of the login domain keyed by user instead of audit session id, and a user domain "may exist independently of a logged-in user" (launchctl(1)).
The lab picks `gui/UID` when `launchctl print gui/UID` succeeds and `user/UID` otherwise (`labs/15-launchd/launchd_ctl.sh`, `pick_domain`), and a test asserts the result matches `^(gui|user)/[0-9]+$` on Darwin.

The man page vocabulary for the two kinds of job is: a daemon is a system-wide service with one instance for all clients, an agent is a per-user service, and daemons "should not attempt to display UI or interact directly with a user's login session" (launchd(8), NOTES).
The directory a plist sits in decides which it is: `/Library/LaunchDaemons` (administrator daemons), `/Library/LaunchAgents` (administrator agents for every user), `~/Library/LaunchAgents` (the user's own agents), and the two `/System/Library` counterparts that belong to Apple (launchd(8), FILES).
Making `setuid` and `setgid` calls "is not sufficient to completely assume the identity" of a user, because a user environment also has a Mach bootstrap subset and an audit session, so running as an agent (or as a per-user XPC service) is "the only way to run a process with a complete identity of that user" (launchd(8), NOTES).
Technical Note TN2083 (last updated 2007-11-05, written for Mac OS X 10.5) adds the session types an agent can be limited to: `Aqua` (GUI login, the default when `LimitLoadToSessionType` is absent), `StandardIO` (non-GUI logins such as SSH), `Background` (the parent context of all of a user's contexts) and `LoginWindow` (TN2083, Table 1).
The current `launchd.plist(5)` still lists `LimitLoadToSessionType` as applying only to agents.

### The job definition

A job is a property list whose top-level keys are the configuration (launchd.plist(5), macOS 27.3 page dated 2019-07-30).
The only required key is `Label`; a job also needs `Program` or `ProgramArguments` (or `BundleProgram`, an app-bundle relative path that only plists installed through `SMAppService` may use).
By convention the file is named `<Label>.plist`, and the lab's lint reports a mismatch as `L011` (a warning, because the convention is not enforced by the loader).
`Program` maps to the first argument of `execv(3)` and must be an absolute path (launchd.plist(5)).
`ProgramArguments` maps to the argv array, and "many people are confused by this key": its first element is `argv[0]`, and when `Program` is absent that first element is also the executable, which may be a relative name "resolved using `_PATH_STDPATH`" (launchd.plist(5)); the macOS SDK's `<paths.h>` defines `_PATH_STDPATH` as `/usr/bin:/bin:/usr/sbin:/sbin`, the same string the lab sees as the job's `PATH`.
In the 842 source the choice is made in one line of `job_start_child`: `psf = j->prog ? posix_spawn : posix_spawnp;` (launchd-842.92.1 `src/core.c`, `job_start_child`), so a job with `Program` is exec'd by path and a job without it is searched like `execvp`.
There is no shell in that path: `ProgramArguments` is a vector of strings, and glob expansion happens only with `EnableGlobbing`, which makes `job_start_child` call `glob(3)` on each element (same function).

`launchd.plist(5)` also states what a job must not do: it must not call `daemon(3)` or the equivalent `fork` followed by parent `exit`; it should not redirect stdio to `/dev/null`, because launchd "will always implicitly perform" that; and it need not set its user or group ID, working directory, `chroot`, `setsid`, close stray descriptors, or call `setrlimit` and `setpriority`, because launchd can do those on the process's behalf when the matching plist keys are set; a job should handle `SIGTERM` and unwind quickly (launchd.plist(5), EXPECTATIONS).
The Daemons and Services Programming Guide gives the consequence of daemonizing: "launchd thinks your process has died", and depending on the keys launchd keeps relaunching until it gives up with a "respawning too fast" error or cannot restart the real process at all (Apple guide, "Creating Launch Daemons and Agents").
The same guide says a daemon that exits too quickly after launch may be treated as crashed, and recommends not shutting down for at least 10 seconds after launch; that figure is the `ThrottleInterval` default seen below.

The ownership rule is stated twice, in slightly different strength.
The guide says globally installed daemons and agents must be owned by root, a user's agents by that user, and that none may be group or world writable, adding "they must have file mode set to 600 or 400" (Apple guide, "Behavior for Processes Managed by launchd").
`launchctl(1)` for the legacy `load` subcommand says the same in terms of "configuration files must disallow group and world writes", because writability "allows one to specify which executable will be launched".
The lab measured the loader on macOS 27.3: a world-writable (`0666`) plist is refused with exit status 5, but a group-writable (`0664`) plist owned by the user was accepted into the user domain, so the documented rule is stricter than the check the user domain enforces (as of 2026-11).

### Loading, enabling and inspecting

The modern subcommands are `bootstrap` and `bootout` (add or remove a service definition in a domain), `enable` and `disable` (persistent per-service state that "persists across boots" and lives outside the plist), `kickstart [-kp]` (run now, `-k` kills a running instance, `-p` prints the pid), `kill`, `blame` and `print` (launchctl(1)).
The legacy `load` and `unload` are kept, but "will only return a non-zero exit code due to improper usage", so a failed load returns 0 (launchctl(1), LEGACY SUBCOMMANDS, NOTE).
`bootstrap` does report failure: the lab asserts exit status 5 for a relative `Program`, a world-writable plist, and a label that is already loaded.
`launchctl list` prints three tab-separated columns, the pid (or `-`), the last exit status, and the label; "if the number in this column is negative, it represents the negative of the signal which stopped the job", so `-15` is `SIGTERM` (launchctl(1)).
`launchctl print` gives the full record, with the explicit warning that its output "is NOT API in any sense at all" and may change between releases; the lab greps a few of its lines (`last exit code`, `minimum runtime`, `exit timeout`, `runs`) because there is no other way to read them, and each such assertion is a macOS 27.3 fact, not a contract.

### What the job process sees

The lab's `job_probe.sh` is the job program: it records its own context to a file and exits.
A job started by `launchctl kickstart` on macOS 27.3 saw (asserted by the lab test "a job starts with a minimal environment, no terminal input, and its own process group"):

- `PATH=/usr/bin:/bin:/usr/sbin:/sbin`, current directory `/`, `umask` `0022`, `TERM=dumb`, zero bytes on stdin, and parent pid 1;
- `HOME` equal to the user's `HOME` and `USER` equal to `id -un`;
- the variables from the plist `EnvironmentVariables` dictionary, plus `XPC_SERVICE_NAME`;
- none of the variables of the process that ran `launchctl` (the test sets a marker variable, `LAB_SHELL` and `BATS_TEST_TMPDIR` in the client and asserts none appears in the job);
- its own process group: `pgid == pid`.

An earlier one-off probe on the same host (2026-11-21, not a lab assertion) listed the whole environment of such a job as `HOME LOGNAME OSLogRateLimit PATH PWD SHELL SHLVL SSH_AUTH_SOCK TMPDIR USER XPC_FLAGS XPC_SERVICE_NAME _`, with `SHELL=/bin/zsh`, so the environment is small but not empty.
`EnvironmentVariables` values that are not strings are ignored (launchd.plist(5)); the lab lint reports that as `L010`.
`launchctl config user path <value>` sets `PATH` for every service in a domain and needs a reboot to take effect, and a service's own `PATH` wins; the facility takes only `umask` and `path`, and the man page says it is "intentionally scoped to the PATH environment variable and nothing else for security reasons" for environment variables (launchctl(1), `config`).

In the 842 source the child's setup is one function, in a fixed order (launchd-842.92.1 `src/core.c`, `job_setup_attributes`): `setpriority` for `Nice`, `setrlimit` for each limit, `launchd_SessionCreate` if `SessionCreate`, I/O policy, `chroot` for `RootDirectory`, `job_postfork_become_user`, `chdir` for `WorkingDirectory`, `umask`, then the three standard descriptors, then `setenv` for each `EnvironmentVariables` entry, and finally the process-group call.
Two details matter for scripts:

- stdout and stderr paths are opened `O_WRONLY|O_CREAT|O_APPEND` and stdin `O_RDONLY|O_CREAT` through `job_setup_fd`, with `O_NOCTTY`, and a failed `open` is only logged, so in the 842 code a bad path does not stop the job (`job_setup_fd`).
  On macOS 27.3 the lab shows the opposite for one case: a `StandardOutPath` that starts with a literal `~` makes the job fail with `last exit code = 78: EX_CONFIG`, and no file appears in the home directory.
  The shipping launchd is stricter than the public source here, as of 2026-11.
- the last step is `if (getppid() != 1) setpgid(0, 0); else setsid();`, with a comment explaining that an unconditional `setsid()` was avoided because it "prevents launchd from being able to send signals to setuid children".
  Either way the job leads its own group, which the lab asserts (`group_leader=yes`).

Execution ends in `psf(NULL, file2exec, NULL, &spattr, argv, environ)` with `POSIX_SPAWN_SETEXEC`, so the forked child replaces itself with the program; if that fails, the child calls `_exit(errno)`, so the first-exec failure shows up as the job's exit status being an `errno` value (`job_start_child`).
`job_reap` later recognizes that case ("Job failed to exec(3)").
The modern launchd reports a configuration error as `EX_CONFIG` (78): the lab asserts that a single `ProgramArguments` element `/bin/echo hi && true` yields `last exit code = 78: EX_CONFIG`, because that string is the name of an executable that does not exist.

### Triggers

`launchd.plist(5)` defines these trigger keys, and the lab exercises the starred ones.

| Key | Behavior | Source |
|---|---|---|
| `RunAtLoad` * | start once when the job is loaded; "should be avoided" because speculative launches slow boot and login | launchd.plist(5) |
| `KeepAlive` true or a dictionary * | keep running; implies `RunAtLoad`; "jobs that exit quickly and frequently ... will be throttled"; with a dictionary the conditions are ORed | launchd.plist(5) |
| `KeepAlive.SuccessfulExit` | restart while the exit status is 0 (true) or nonzero (false) | launchd.plist(5) |
| `KeepAlive.Crashed` | restart after a signal "typically associated with a crash" | launchd.plist(5) |
| `KeepAlive.PathState` | alive while a path exists or not; "race-prone and lossy" | launchd.plist(5) |
| `StartInterval` * | start every N seconds | launchd.plist(5) |
| `StartCalendarInterval` * | start at calendar times; dictionaries of `Minute`, `Hour`, `Day`, `Weekday`, `Month` | launchd.plist(5) |
| `WatchPaths`, `QueueDirectories`, `StartOnMount` | file system and mount triggers; `WatchPaths` "highly discouraged" | launchd.plist(5) |
| `Sockets`, `MachServices`, `LaunchEvents` | demand-driven launch (the preferred model) | launchd.plist(5) |

The preferred model is demand: "where possible, it is preferable for jobs to launch on demand" (launchd(8)), and a plist has no ordering keys, because "launchd has no explicit dependency model.
Interdependencies are expected to be solved through the use of IPC" (launchd.plist(5), DEPENDENCIES).

#### StartInterval

`StartInterval` installs a periodic kernel timer: in the 842 source `job_import_integer` registers `kevent_mod((uintptr_t)&j->start_interval, EVFILT_TIMER, EV_ADD, NOTE_SECONDS, j->start_interval, j)` (a periodic timer, no `EV_ONESHOT`), and `job_callback_timer` answers it with `j->start_pending = true; job_dispatch(j, false);` (launchd-842.92.1 `src/core.c`).
The man page states the two loss rules: if the system is asleep at the next firing "that interval will be missed due to shortcomings in `kqueue(3)`", and "if the job is running during an interval firing, that interval firing will likewise be missed" (launchd.plist(5)).
So `StartInterval` is not a calendar and not a catch-up queue.
The lab measured the second rule on macOS 27.3: a 5 second job on `StartInterval 2` with `ThrottleInterval 1` never overlaps itself, and the second start comes 6 to 12 seconds after the first (asserted); the 2026-11-21 probe saw 7, 8 and 8 seconds.
That rules out two alternatives: a start 2 seconds after the first would be an overlap, and a start 5 seconds after (immediately on exit) would mean the missed firings were queued.
The lab stamps starts in whole seconds, so a queued restart about 5.1 seconds after the first start can still read as 6 and pass the lower bound; the bound reliably excludes the overlap, and the probe's 7 and 8 second gaps are the stronger evidence against queuing.
The 842 source would predict the queued behavior, because `start_pending` is a one-bit flag that `job_keepalive` treats as "pent-up non-IPC launch criteria" and `job_start` clears only when it spawns; the shipping launchd instead follows the man page.
Treat the open source as a description of the design, not of the binary.

#### StartCalendarInterval

A `StartCalendarInterval` dictionary is a partial date: "missing arguments are considered to be wildcard", `Weekday` 0 and 7 are both Sunday, and "if both `Day` and `Weekday` are specified, then the job will be started if either one matches the current date" (launchd.plist(5)).
That union rule is the same as the `crontab` rule in POSIX: when day-of-month and day-of-week are both restricted, "any day matching either the month and day of month, or the day of week, shall be matched" (POSIX.1-2024 XCU `crontab`, DESCRIPTION).
There are no lists, ranges or steps; an array of dictionaries is the way to say "9:00 on Monday to Friday" (five dictionaries).
`StartInterval` and `StartCalendarInterval` "are not aware of each other" and are evaluated independently (launchd.plist(5)).

The mechanism in the 842 source is a sorted global list of pending calendar events (launchd-842.92.1 `src/core.c`):

1. `calendarinterval_new_from_obj` walks one dictionary through `calendarinterval_new_from_obj_dict_walk`, validating each value (`Minute` 0 to 59, `Hour` 0 to 23, `Day` 1 to 31, `Weekday` 0 to 7, `Month` 0 to 12) and returning false for the whole dictionary on a value above the range or a non-integer, after logging a warning; a negative value is only logged and leaves that key a wildcard, and `Month` 0 passes the check and becomes `tm_mon = -1`, also a wildcard.
2. `calendarinterval_setalarm` calls `cronemu(mon, mday, hour, min)` to compute the next matching wall-clock time starting from the next minute (`workingtm.tm_min++`, seconds zero), and, if `Weekday` is set, `cronemu_wday` for the weekday; with `Day` also set it takes the earlier of the two, with `Day` unset it uses the weekday time alone.
3. It inserts the entry into `sorted_calendar_events` by `when_next`, and arms one absolute timer, `kevent_mod((uintptr_t)&sorted_calendar_events, EVFILT_TIMER, EV_ADD, NOTE_ABSOLUTE|NOTE_SECONDS, head_later, root_jobmgr)`, for the head of the list only.
4. `calendarinterval_callback` walks the list from the head, and for every entry with `when_next <= now` it removes the entry, calls `calendarinterval_setalarm` again (which computes the next match from now), sets `start_pending`, and calls `job_dispatch`.

Two consequences follow from steps 2 and 4, and both agree with the man page.
Coalescing: an entry that is overdue by many periods fires once, because the next time is computed from `now`, not from the missed time; "if multiple intervals transpire before the computer is woken, those events will be coalesced into one event upon wake from sleep" (launchd.plist(5)).
One start for many dictionaries: several due dictionaries each set the same one-bit `start_pending`, so they produce one start, not one per dictionary.
The Apple scheduling guide gives the sleep rule: a `StartCalendarInterval` job whose time passes while the Mac is asleep "will run when the computer wakes up", while a job whose time passes while the machine is off does not run until the next designated time, and "all other launchd jobs are skipped when the computer is turned off or asleep" (Apple guide, "Scheduling Timed Jobs", updated 2016-09-13).
The lab shows the registration side on macOS 27.3: after `bootstrap`, `launchctl print` lists the interval under a launch event stream `com.apple.launchd.calendarinterval`, shows `runs = 0`, and no run happens at load.

A detail in the source that the shipping launchd confirms: `cronemu_wday` takes no month argument, so a dictionary with `Weekday` and `Month` but no `Day` fires on that weekday in every month.
A hand probe on macOS 27.3 (build 26C5047e, as of 2026-11, run on Saturday 2026-11-28) loaded four throwaway jobs in `gui/501`, all set to the same minute, and read `launchctl print` `runs` afterwards.
`Month` 11 with `Weekday` 6 (both match today) fired; `Month` 1 with `Weekday` 6 (wrong month, right weekday) fired; `Month` 11 with `Weekday` 1 (right month, wrong weekday) did not fire; `Month` 1 with `Weekday` 1 (neither) did not fire.
So the weekday alone decides and the month is ignored, and a month-only match does not make the job fire on every day of that month.
POSIX `crontab` only half matches that shape: when month and day-of-week are both restricted it matches "any day matching either the month and day of month, or the day of week", so the weekday half also ignores the month, but the month half then matches every day of that month, which the probe shows launchd does not do; neither reading gives "Mondays in June".
The lab does not wait for a calendar firing, so this probe is not a lab test; to get "Mondays in June", have the job check `date` itself and exit early otherwise.

#### KeepAlive and the throttle

`KeepAlive true` means the job should always be running; the man page says it implicitly sets `RunAtLoad`, and that when launchd finds no reason to restart the job it falls back on demand-based invocation.
The throttle is in `job_start` of the 842 source:

```c
td = runtime_get_nanoseconds_since(j->start_time);
td /= NSEC_PER_SEC;
if (j->start_time && (td < j->min_run_time) && !j->legacy_mach_job && !j->inetcompat && !j->unthrottle) {
    time_t respawn_delta = j->min_run_time - (uint32_t)td;
    job_log(j, LOG_NOTICE, "Throttling respawn: Will start in %ld seconds", respawn_delta);
    (void)job_assumes_zero_p(j, kevent_mod((uintptr_t)j, EVFILT_TIMER, EV_ADD|EV_ONESHOT, NOTE_SECONDS, respawn_delta, j));
    job_ignore(j);
    return;
}
```

(launchd-842.92.1 `src/core.c`, `job_start`; `LAUNCHD_MIN_JOB_RUN_TIME` is defined as 10 and `ThrottleInterval` sets `min_run_time`.)
Three properties follow.
The delay is measured start to start, not exit to start: a job that ran 8 seconds is delayed 2 more, a job that ran 12 seconds is not delayed at all.
It applies to every start reason, not just `KeepAlive`: a `StartInterval` of 2 seconds with a 10 second throttle starts at most every 10 seconds (the 2026-11-21 probe saw starts exactly 10 seconds apart).
It uses an absolute clock; the source comment says "launchd must use an absolute clock instead of the wall clock wherever possible" because "some users adjust the wall-clock and then expect software to not notice".
The man page states the policy: "by default, jobs will not be spawned more than once every 10 seconds" (launchd.plist(5)).
The lab asserts the default (a `KeepAlive` job that exits at once restarts 9 to 13 seconds apart and `launchctl print` shows `minimum runtime = 10`) and the override (`ThrottleInterval 1` gives three starts within 6 seconds and `minimum runtime = 1`).

### Stopping a job

`job_stop` sends `SIGTERM` (through `proc_terminate`, falling back to `kill2`) and arms a one-shot timer for `exit_timeout` seconds; with `ExitTimeOut 0` it logs "This job has an infinite exit timeout" and arms nothing (launchd-842.92.1 `src/core.c`, `job_stop`).
When the timer fires, `job_callback_timer` logs that the exit timeout elapsed and calls `job_kill`, which sends `SIGKILL` and arms another timer of `LAUNCHD_SIGKILL_TIMER`, 4 seconds; if the process is still there after that, launchd logs that the job "has not died after being killed" and simulates the exit, because a process stuck in the kernel cannot be reaped (`job_callback_timer`, `job_kill`).
The man page says the default is "system-defined" and that 0 means infinity, which "should not be used, as it can stall system shutdown forever" (launchd.plist(5)).
The public source defines `LAUNCHD_DEFAULT_EXIT_TIMEOUT` as 20, but on macOS 27.3 `launchctl print` shows `exit timeout = 5` for a job that sets no key, and the lab asserts that a `SIGTERM`-ignoring job is gone 4.5 to 9 seconds after `bootout`; with `ExitTimeOut 2` it is gone 1.9 to 4.5 seconds after.
A job that needs more than 5 seconds to flush state must set `ExitTimeOut` explicitly.

### What dies with the job

When a job exits, `job_reap` calls `wait4` and, "while the PID/PGID is still known to be valid", `killpg2(j->p, SIGTERM)` on the job's process group unless `abandon_pg` is set (launchd-842.92.1 `src/core.c`, `job_reap`).
`AbandonProcessGroup` turns that off: "when a job dies, launchd kills any remaining processes with the same process group ID as the job" (launchd.plist(5)).
The lab starts a background `/bin/sleep 300` from a job whose script exits at once, and asserts the sleep is gone after the job's `last exit code = 0` (default), and still alive 2 seconds later with `AbandonProcessGroup`.
This is why `nohup cmd &` at the end of a launchd job does not leave a daemon behind, and why a launcher script that must outlive itself needs the key or, better, its own launchd job.
The sibling notes cover the generic mechanics: [[Signal-Propagation-to-Children]] for how a signal reaches descendants, and [[Background-Jobs-and-wait]] for why the shell's `&` does not change the group.

## Numbers and limits

| Quantity | Value | Source and date |
|---|---|---|
| `ThrottleInterval` default | 10 s, start to start | launchd.plist(5); `LAUNCHD_MIN_JOB_RUN_TIME 10` in launchd-842.92.1 `core.c`; lab `minimum runtime = 10` on macOS 27.3 (as of 2026-11) |
| Measured `KeepAlive` respawn gap, default throttle | 10 to 11 s (starts 11, 10, 10 s apart) | probe 2026-11-21 on macOS 27.3; the lab asserts 9 to 13 s |
| `ThrottleInterval 1` | three starts within 6 s | lab assertion on macOS 27.3 |
| `ExitTimeOut` default | man page: system-defined; 842 source: 20 s; macOS 27.3: 5 s | launchd.plist(5); `LAUNCHD_DEFAULT_EXIT_TIMEOUT` in `core.c`; lab `exit timeout = 5` |
| Kill of a `SIGTERM`-ignoring job, default | 4.5 to 9.0 s after `bootout` | lab assertion on macOS 27.3 |
| Kill with `ExitTimeOut 2` | 1.9 to 4.5 s after `bootout` | lab assertion on macOS 27.3 |
| Grace after `SIGKILL` before "simulating exit" | 4 s | `LAUNCHD_SIGKILL_TIMER` in launchd-842.92.1 `core.c` |
| `ExitTimeOut 0` | infinite | launchd.plist(5) |
| `StartInterval` 2 s, job 5 s, `ThrottleInterval` 1 | start-to-start 6 to 12 s, never overlapping | lab assertion; probe 2026-11-21 saw 7, 8, 8 s |
| `StartCalendarInterval` ranges | `Minute` 0-59, `Hour` 0-23, `Day` 1-31, `Weekday` 0-7 (0 and 7 Sunday), `Month` 1-12 | launchd.plist(5); validated in `calendarinterval_new_from_obj_dict_walk`, which also accepts `Month` 0 (a wildcard) |
| Dictionaries for `*/5 */2 * * *` | 144 (12 minutes x 12 hours) | `cron2launchd.sh -n`, lab assertion |
| Dictionaries for `*/7 1-3 1,2,3 1,6 0-3` | 378 (9 x 3 x 7 x 2), all distinct, plist passes the lint | lab assertion |
| Job environment `PATH` | `/usr/bin:/bin:/usr/sbin:/sbin` | lab assertion on macOS 27.3 |
| Job working directory, umask, stdin | `/`, `0022`, 0 bytes | lab assertion on macOS 27.3 |
| `launchctl list` status after `SIGTERM` | `-15`; `launchctl print` says `last terminating signal = Terminated: 15` | lab assertion; launchctl(1) |
| `bootstrap` failure exit status | 5 (relative `Program`, mode 0666 plist, label already loaded) | lab assertion on macOS 27.3 |
| Exit status for an unrunnable `ProgramArguments` or a `~` path | 78 (`EX_CONFIG`) | lab assertion on macOS 27.3 |
| Newest public source | tag `launchd-842.92.1` | `github.com/apple-oss-distributions/launchd` tag list, fetched 2026-11-21 and again 2026-11-28 (newest tags `launchd-842.90.1`, `launchd-842.92.1`) |

Every "lab assertion" row is a bound the test checks on this host (macOS 27.3, build 26C5047e, arm64), not a spec.
The "probe" rows come from a one-off session on the same host on 2026-11-21; the lab does not re-assert the point values.

## Portability

`launchd` is a Darwin component, so the portability question has two halves: which hosts have it at all, and which shell behaviors matter to the scripts it runs.
launchd runs no shell, so the shell enters only through a `#!` line, an explicit `/bin/sh -c`, or the lab's own helpers.

| Platform or shell | Fact | Source |
|---|---|---|
| Darwin (macOS 27.3) | `launchctl` exists, a `gui/UID` or `user/UID` domain exists, and all 30 lab tests pass under `sh` (macOS `/bin/sh`, bash 3.2.57 in POSIX mode) | lab run 2026-11-28 on this host |
| Linux, BusyBox hosts | no `launchctl`; the lab's `launchd_ctl.sh available` fails and `up` exits 1 there | lab test "launchctl exists exactly on Darwin ..."; `command -v launchctl` exits 127 in the Alpine and Debian matrix images (measured 2026-11-28); the lab suite itself was not run there |
| GNU, BSD, BusyBox, uutils utilities | none provides `launchctl`; the Linux counterpart is [[systemd-Timers]], the portable one is [[cron]] | launchd(8); sibling notes |
| POSIX sh | a job script needs a shebang; `ProgramArguments` is not parsed by any shell | launchd.plist(5); `job_start_child` |
| macOS bash 3.2 (`/bin/sh`) | `sh -c 'cmd1; cmd2'` forks the last command instead of exec'ing it, so a `SIGTERM` to the job's pid reaches the shell, not `cmd2` | shell matrix, measured; on macOS 27.3 `/bin/sh -c 'true; ps -o comm= -p $$'` prints `/bin/sh` |
| bash 5.1 and later | `sh -c 'cmd1; cmd2'` execs the last command, so the job's pid becomes `cmd2` | shell matrix, measured |
| zsh (native and `--emulate sh`), ksh93, yash, BusyBox ash | exec the last command of `sh -c 'cmd1; cmd2'` like bash 5.1 | shell matrix, measured |
| dash, mksh, posh, bash 4.4 and older | fork the last command of `sh -c 'cmd1; cmd2'` | shell matrix, measured |
| zsh, native vs `--emulate sh` | native zsh does not field split unquoted parameter expansions, `--emulate sh` does; a `#!/bin/zsh` job script gets the native behavior | shell matrix, measured |
| posh 0.14.1 | aborts on an empty `"$@"` under `set -u`; a job script with no arguments must use `${1+"$@"}` | shell matrix, measured |
| mksh | non-interactive mksh catches `SIGTERM`, so a kill that lands between `fork` and `exec` is swallowed | shell matrix, measured |
| Signal exit status inside a script | 128+N in most shells, 256+N in ksh93, 384+N in yash; launchd itself reports a signal death as a negative number in `launchctl list` | shell matrix, measured; launchctl(1) |
| awk used by the lab helpers | macOS awk is the one-true-awk 20200816 and passes every helper test; mawk, gawk and BusyBox awk are not run here and are left to the integrator's matrix | lab run on this host; shell matrix inventory |
| `plutil -lint` | macOS only; the lab uses it when present and asserts a broken plist is rejected | lab test "mkplist output is accepted by plutil ..." |

The practical rule from the exec rows: a job whose `ProgramArguments` is `/bin/sh -c 'prepare; run'` is signaled at the shell's pid, and only some shells hand that pid to `run`.
On macOS `/bin/sh` is a shell that forks, so `SIGTERM` from launchd reaches the shell, which may not pass it on; end such a command line with `exec run`, or point `ProgramArguments` at a script that does.

## Worked example

The lab is [lab](../labs/15-launchd/).
It has three portable pieces (`mkplist.sh` writes a plist, `plist_lint.sh` checks one, `cron2launchd.sh` translates a crontab schedule) and live tests that bootstrap real jobs into the invoking user's domain and boot them out again.
The live tests run only where `launchctl` and a user domain exist; elsewhere the same tests assert the wrapper refuses to bootstrap, so a non-Darwin host fails if it ever claims otherwise.

Translate a cron schedule into the dictionaries launchd needs, lint two plists, and check one with `plutil` (the lab scripts run directly under `sh`, output captured on macOS 27.3 on 2026-11-28):

```sh
L=labs/15-launchd
sh $L/cron2launchd.sh '*/15 * * * *'
sh $L/cron2launchd.sh '0 9 1,15 * 1'
sh $L/cron2launchd.sh -n '*/5 */2 * * *'
sh $L/cron2launchd.sh '* * * * *'; echo "status=$?"
sh $L/mkplist.sh -k -x 10 org.example.demo /usr/bin/true >org.example.demo.plist
sh $L/plist_lint.sh org.example.demo.plist; echo "status=$?"
sh $L/mkplist.sh -P bin/true -k -i 0 -o '~/x.log' other.label '/bin/echo hi && true' >bad.plist
sh $L/plist_lint.sh bad.plist; echo "status=$?"
plutil -lint org.example.demo.plist
```

```text
Minute=0
Minute=15
Minute=30
Minute=45
Minute=0 Hour=9 Day=1
Minute=0 Hour=9 Day=15
Minute=0 Hour=9 Weekday=1
144
cron2launchd: every minute; use StartInterval 60 instead
status=3
status=0
bad.plist L003 error Program bin/true is not an absolute path
bad.plist L004 warn ProgramArguments[0] holds shell syntax, but launchd runs no shell
bad.plist L005 error StartInterval must be a positive integer
bad.plist L007 warn KeepAlive true restarts the job after every exit, so the timer key gates nothing
bad.plist L008 warn StandardOutPath starts with ~, which launchd does not expand
bad.plist L011 warn file name bad.plist is not the Label other.label.plist
status=1
org.example.demo.plist: OK
```

The second command shows the union rule: `1,15 * 1` is three dictionaries (two days and one weekday), not a product, because launchd and cron both fire on either match.
The third shows the cost of "no steps": 12 minutes times 12 hours.
The fourth exits 3, the code for "launchd cannot express this as a calendar"; the lab asserts the substring `use StartInterval 60` and the status.
The lint prints nothing for the clean plist, and one `FILE CODE SEVERITY message` line per problem for the bad one, in the fixed order of the checks.

The core live test, as a simplified excerpt of `launchd.bats` (helpers `load_job`, `ctl`, `lab_poll`, `report_is` are in the file):

```bash
@test "a job starts with a minimal environment, no terminal input, and its own process group" {
  live_gate || return 0
  local out="$BATS_TEST_TMPDIR/ctx.txt"
  load_job -e LAB_JOB_VAR=from-the-plist "$LABEL" "$PROBE" "$out" 3
  run ctl kick "$LABEL"
  [ "$status" -eq 0 ]
  lab_poll 10 file_nonempty "$out"
  report_is "$out" group_leader yes
  report_is "$out" cwd /
  report_is "$out" path /usr/bin:/bin:/usr/sbin:/sbin
  report_is "$out" stdin_bytes 0
  report_is "$out" ppid 1
  # the job exited with 3 and launchd kept the status
  lab_poll 10 printed 'last exit code = 3'
}
```

Captured output of the whole suite (`bats --tap launchd.bats`, `LAB_SHELL=sh`, macOS 27.3, bats 1.14.0, 2026-11-28, exit 0):

```text
1..30
ok 1 mkplist writes one string element per argv entry and escapes XML
ok 2 mkplist output is accepted by plutil where plutil exists
ok 3 mkplist rejects a call without a program
ok 4 plist_lint accepts a clean job and refuses an unreadable file
ok 5 plist_lint reports each launchd mistake with its code and severity
ok 6 plist_lint reports a missing Label, a missing program, and a non-string environment value
ok 7 cron2launchd omits wildcards and maps a single time to one dictionary
ok 8 cron2launchd expands steps, ranges and lists into the cross product
ok 9 cron2launchd keeps day-of-month and day-of-week as separate dictionaries
ok 10 cron2launchd maps weekday 7 to Sunday and keeps a full weekday range literal
ok 11 cron2launchd refuses what launchd cannot express and what is not cron
ok 12 cron2launchd output feeds mkplist, and the lint accepts every dictionary it produces
ok 13 launchctl exists exactly on Darwin and names a user domain there
ok 14 a job starts with a minimal environment, no terminal input, and its own process group
ok 15 WorkingDirectory and StandardOutPath, StandardErrorPath are applied before the program runs
ok 16 RunAtLoad starts the job at bootstrap, with no kickstart
ok 17 a descendant left in the job's process group is killed when the job exits
ok 18 AbandonProcessGroup lets the same descendant outlive the job
ok 19 a KeepAlive job that exits at once is restarted no sooner than ThrottleInterval, default 10 seconds
ok 20 ThrottleInterval 1 restarts the same job about once a second
ok 21 StartInterval never overlaps a running job and the interval restarts after the job ends
ok 22 ExitTimeOut sets how long launchd waits between SIGTERM and SIGKILL
ok 23 the default exit timeout is 5 seconds
ok 24 bootstrap refuses a relative Program, a world-writable plist and a label that is already loaded
ok 25 a group-writable plist owned by the user is accepted in the user domain
ok 26 a relative program name in ProgramArguments is found on the standard path
ok 27 a whole command line in one ProgramArguments element is not run, and launchd reports EX_CONFIG
ok 28 a tilde in StandardOutPath is not expanded, so the job fails with EX_CONFIG
ok 29 a job killed by a signal is listed with a negative status and a terminating signal
ok 30 StartCalendarInterval is registered as a launch event and does not start the job at load
```

## Pitfalls

> [!warning] A shell command line in `ProgramArguments`
> Trigger: `<string>/usr/local/bin/backup.sh >> /var/log/backup.log 2>&1</string>` as the only element, copied from a crontab line.
> Symptom: the job never runs; `launchctl print` shows `last exit code = 78: EX_CONFIG` (the lab test asserts this for `/bin/echo hi && true`), because launchd looks for an executable with that whole name.
> Fix: use separate elements, `/bin/sh`, `-c`, and the command string, or better, a script with a shebang, and set `StandardOutPath` and `StandardErrorPath` for the redirection; the lab lint warns on shell syntax in an element (`L004`).

> [!warning] Daemonizing under launchd
> Trigger: a program that calls `daemon(3)` or forks and exits in the parent, started with `KeepAlive`.
> Symptom: launchd sees the original process exit and thinks the job died, then relaunches it in a loop until it logs "respawning too fast", or cannot restart it when the real one dies (Apple guide, "Behavior for Processes Managed by launchd"; launchd.plist(5), EXPECTATIONS).
> Fix: run in the foreground and let launchd supervise; if a legacy tool insists on forking, look for its foreground flag.

> [!warning] Background children are killed when the job exits
> Trigger: a job script that starts `long_task &` and exits.
> Symptom: the long task is gone within moments, because `job_reap` sends `SIGTERM` to the job's process group (lab test 17: a `/bin/sleep 300` child does not survive its parent).
> Fix: make the long task the job (`KeepAlive` or its own plist), or set `AbandonProcessGroup` (lab test 18) and accept that launchd no longer cleans up; `nohup` does not help, because it ignores `SIGHUP`, not `SIGTERM`.

> [!warning] The environment is not your login shell's
> Trigger: a script that uses `brew`, `python3` from a version manager, or anything outside `/usr/bin:/bin:/usr/sbin:/sbin`, run from a plist.
> Symptom: `command not found` that never happens at the terminal; the lab asserts the job `PATH`, and `cwd` is `/`, so relative paths also break.
> Fix: use absolute paths, set `PATH` in `EnvironmentVariables`, set `WorkingDirectory`, or set a domain-wide `PATH` with `launchctl config user path`, which needs a reboot (launchctl(1)).

> [!warning] A `StartInterval` run that lands on a sleep or a run in progress is gone
> Trigger: a "every 15 minutes" `StartInterval` job on a laptop, or a job whose run takes longer than its interval.
> Symptom: gaps in the log; no catch-up run (launchd.plist(5): "that interval will be missed due to shortcomings in `kqueue(3)`"; lab test 21 shows the in-progress firing is not queued).
> Fix: if a missed run must still happen, use `StartCalendarInterval` (one coalesced run at wake) or write the last-success time in the job and compute what is due; the sibling [[Overlap-Prevention-and-Missed-Runs]] covers the general design.

> [!warning] Exiting fast under `KeepAlive`
> Trigger: a `KeepAlive` job that fails at start, such as a missing config file, with the default throttle.
> Symptom: a restart every 10 seconds forever (the lab sees 9 to 13 seconds apart), with `launchctl list` showing a nonzero status; there is no retry cap, backoff or alert.
> Fix: use `KeepAlive` with `SuccessfulExit false` only for jobs that should run to completion and be retried on failure, have the job itself sleep and back off on config errors, and monitor from outside; do not shorten `ThrottleInterval` to "fix" a crash loop.

> [!warning] Legacy `launchctl load` hides failure
> Trigger: an install script that runs `launchctl load plist` and checks `$?`.
> Symptom: exit status 0 even when the plist is refused, because `load` "will only return a non-zero exit code due to improper usage" (launchctl(1)).
> Fix: use `launchctl bootstrap DOMAIN PLIST` and check its status (the lab sees 5 for a refused plist), then `launchctl print DOMAIN/LABEL` to confirm; run `bootout` first to make reinstalls idempotent, and bound the call with a timeout as `launchd_ctl.sh` does.

> [!warning] `ExitTimeOut` shorter than your cleanup
> Trigger: a job that needs 10 seconds to flush buffers on `SIGTERM`, started with no `ExitTimeOut`.
> Symptom: `SIGKILL` after about 5 seconds on macOS 27.3 (lab test 23), with truncated output; the public source says 20 seconds, so documentation or older notes mislead.
> Fix: set `ExitTimeOut` explicitly to the longest cleanup you will accept, and handle `SIGTERM`, which launchd.plist(5) lists as a SHOULD: respond by unwinding outstanding work quickly and then exiting.

> [!warning] Translating cron steps and day fields literally
> Trigger: copying `*/5 */2 * * *` or `0 9 1,15 * 1` into one dictionary.
> Symptom: a dictionary cannot hold a list, so the author writes one key and the schedule is wrong; with both `Day` and `Weekday` in one dictionary the job fires on either, which is what cron does but is rarely what the author meant.
> Fix: generate the dictionaries (the lab's `cron2launchd.sh` does the cross product, keeps `Day` and `Weekday` in separate dictionaries, and refuses a bare `* * * * *`, which should be `StartInterval 60`); for an entry that restricts both month and day-of-week, remember that launchd ignores `Month` when `Weekday` is set without `Day` (see "StartCalendarInterval"), so test the month inside the job.

> [!warning] Reading `launchctl print` as an API
> Trigger: a monitoring script that parses `launchctl print` text.
> Symptom: breaks silently after an OS update; the man page says the output "is NOT API in any sense at all".
> Fix: have the job write its own status and timestamp (the lab's probe writes `OUTFILE.tmp` then renames it so a reader never sees a partial file), and use `launchctl list` columns only for coarse liveness.

> [!warning] Privacy protections block a job that works in Terminal
> Trigger: a plist that points at files in a protected folder.
> Symptom: the job "may not have the desired effect, and may prevent the job from running" (launchd.plist(5), CAVEATS).
> Fix: keep job inputs and outputs in locations the job's identity may read; test the plist under launchd, not from a terminal.

No real incident or CVE was fetched for this note, so none is cited; the pitfalls above rest on the man pages, Apple's guide, the launchd 842 source, and measurements from the lab.

## Security and robustness

A plist is an executable definition: whoever can write it chooses what runs, as which user, at which trigger, so the loader's permission rules are the security boundary.
The man page requires daemons to be owned by root and denies group and world writes, because write access "allows one to specify which executable will be launched" (launchctl(1), legacy `load`).
On macOS 27.3 the user domain refuses a `0666` plist (status 5) but accepts a `0664` one owned by the user (lab), so do not rely on the loader to catch a group-writable file; set mode 0644 or stricter (Apple's guide asks for 600 or 400) and verify it in provisioning.
`UserName` and `GroupName` apply only to the privileged system domain, so a job that must run as a user belongs in that user's agent directory, not in a daemon plist with a `UserName` (launchd.plist(5)).
An agent is the supported way to get a complete user identity, because `setuid` does not carry the Mach bootstrap subset or audit session (launchd(8)).

Persistence is the other side of the same design: any process that can write `~/Library/LaunchAgents` can arrange to be started at every login with that user's rights, so treat that directory as code and monitor it.
`launchctl enable` and `disable` state is kept outside the plist, in a place "that may not be directly manipulated by any process other than launchd" (launchctl(1), `load -w`), so a plist's `Disabled` key is not the whole story when auditing what runs.

Robustness practices that follow from the measurements:

- Make installation idempotent: `bootout` (ignore failure), then `bootstrap`, then check the status and `launchctl print`; bound each `launchctl` call, because the lab's wrapper kills any call after 20 seconds.
- A job gets one process at a time per label, but nothing coordinates two labels or two hosts: use an in-job lock for exclusion (see [[Overlap-Prevention-and-Missed-Runs]]).
- Handle `SIGTERM` and finish inside `ExitTimeOut` ([[Graceful-Shutdown]]); the default is 5 seconds on macOS 27.3.
- Write results to a file by temp-and-rename, as the lab's `job_probe.sh` does, so a reader never sees a partial report.
- Never put secrets in a plist: `EnvironmentVariables` values sit in a property list that is mode 0644 (readable by every local user) in this lab, and `launchctl print` is a diagnostic dump; read secrets at run time from a store the job's identity can access.
- Plan for silence: launchd.plist(5) documents no key that mails or alerts on failure (the page lists none), so the job or an external monitor must report errors; `cron` users who relied on `MAILTO` lose that.

## The principal's view

The decision is rarely "launchd or not" on a Mac, because for background work there is nothing else supported: Apple deprecates the older mechanisms and calls `launchd` the canonical way to launch a daemon (launchd(8), NOTES), and describes `cron` as "not a recommended solution" that "has been deprecated in favor of launchd" (Apple guide, "Scheduling Timed Jobs").
The real decisions are which trigger, which domain, and how much to invest in portability.

- Wall-clock schedule: `StartCalendarInterval`, because it coalesces a missed run into one at wake; use `StartInterval` only for "roughly every N seconds while awake", and say so in the plist comment.
- Always-on service: `KeepAlive` (or better, on-demand `Sockets` and `MachServices`), but only for programs that stay in the foreground; budget for the 10 second respawn floor and write your own backoff.
- Domain: a system daemon for machine-level work that must run with nobody logged in; a user agent for anything touching the user's files, keychain or session (launchd(8): only an agent has the full identity).
- Fleet: ship plists as managed files with fixed ownership and mode, install them with `bootout` then `bootstrap`, and verify with a test like the lab's (`launchctl print` for the exit timeout and minimum runtime) after each OS release, because the public source is years behind the binary.
- Cost to name: the plist format has no lists, ranges, steps, dependencies, retry caps or failure notifications, so complex schedules become many dictionaries (144 for a mundane "every 5 minutes of every second hour") and policy moves into the job.

Use a different tool when the job must run the same on Linux and macOS (a systemd timer or `cron` driven by one generator, see [[systemd-Timers]] and [[cron]]), when it needs fan-in, retries or dependencies (a workflow engine, not a timer), or when it must survive the host being off (a central scheduler).
For anything over a few dozen lines, write the job in a language with real error handling and let launchd do only what it is good at: start it, bound it, and kill it.

## Interview questions

> [!question] L5: A cron entry `0 9 * * 1-5` must move to launchd on a Mac.
> What do you write, and what is different afterwards?
>
> > [!success]- Answer
> > Five `StartCalendarInterval` dictionaries in an array, each `Minute=0`, `Hour=9`, and one `Weekday` from 1 to 5, because the key accepts no ranges.
> > The program goes in `ProgramArguments` as an argv array, not a command string, and there is no shell, so redirection moves to `StandardOutPath` and `StandardErrorPath`.
> > The environment is minimal (`PATH=/usr/bin:/bin:/usr/sbin:/sbin`, cwd `/`), so paths must be absolute.
> > Behavior differs when the Mac is asleep at 09:00: launchd runs the job at wake, where cron skips it; if the Mac is off, both skip it.
> >
> > Follow-up: How many dictionaries does `*/5 */2 * * *` need, and what would you use instead?

> [!question] L5: `launchctl load` printed nothing and exited 0, but the job is not loaded.
> Why, and what do you run instead?
>
> > [!success]- Answer
> > The legacy `load` subcommand returns non-zero only for improper usage, so a refused plist still exits 0 (launchctl(1)).
> > Use `launchctl bootstrap gui/UID plist` (or `user/UID`), which returned status 5 in the lab for a relative `Program`, a world-writable plist and an already-loaded label.
> > Then confirm with `launchctl print DOMAIN/LABEL`.
> >
> > Follow-up: Why should the install script `bootout` first?

> [!question] L6: Predict the output.
> What does `cron2launchd.sh '0 9 1,15 * 1'` print, and why is it not a product of the field counts?
>
> > [!success]- Answer
> > Three lines: `Minute=0 Hour=9 Day=1`, `Minute=0 Hour=9 Day=15`, `Minute=0 Hour=9 Weekday=1`.
> > When day-of-month and day-of-week are both restricted, cron (POSIX `crontab`) and launchd both fire on either match, so the translation is a union of 2 + 1 dictionaries, not a product of 2 x 1 or an intersection.
> > Each dictionary holds one value per key, so `Day=1` and `Day=15` are separate dictionaries, and the weekday gets its own rather than being repeated in both, which would duplicate the Monday firing.
> >
> > Follow-up: What does the translator do for `0 0 */2 * 1`, and why?

> [!question] L6: Debug this script.
> A plist has `ProgramArguments` with the single string `/usr/local/bin/sync.sh >> /tmp/sync.log 2>&1`.
> `launchctl print` shows `last exit code = 78: EX_CONFIG`.
> What is wrong and how do you fix it?
>
> > [!success]- Answer
> > launchd runs no shell, so it tries to execute a file whose name is the whole string, which does not exist; the lab reproduces this with `/bin/echo hi && true` and gets the same `EX_CONFIG`.
> > Put each argument in its own `<string>`, drop the redirection, and set `StandardOutPath` and `StandardErrorPath`; if you need shell features, use `/bin/sh`, `-c`, and the command as three elements.
> > Use absolute paths, because the job's `PATH` is `/usr/bin:/bin:/usr/sbin:/sbin` and its cwd is `/`.
> >
> > Follow-up: What does a `~` in `StandardOutPath` do, and why is `$HOME` also not expanded?

> [!question] L6: A job starts a background worker and exits; the worker disappears.
> Explain the mechanism and give two fixes.
>
> > [!success]- Answer
> > The job is a process-group leader, and on exit launchd reaps it and sends `SIGTERM` to its process group (`job_reap` calls `killpg2` unless `abandon_pg`).
> > The worker is in that group, so it dies; the lab starts `/bin/sleep 300` from an exiting job and sees it killed.
> > Fix one: make the worker the job itself, with `KeepAlive` or its own plist.
> > Fix two: set `AbandonProcessGroup` true, which the lab shows lets the same child outlive the job, at the price of no cleanup.
> >
> > Follow-up: Why does `nohup` not help?

> [!question] L6: A `KeepAlive` job crashes on a bad config.
> How often does it restart, and why is that a problem?
>
> > [!success]- Answer
> > No more than once per `ThrottleInterval`, 10 seconds by default, measured from the previous start (`job_start` compares the time since `start_time` with `min_run_time`), so a crash loop restarts every 10 to 11 seconds in the probe.
> > There is no retry cap or backoff and no alert, so the loop runs forever, spamming logs and wasting resources.
> > Fix the job to back off or exit cleanly on a config error, do not lower the throttle, and monitor it outside launchd.
> >
> > Follow-up: A job runs 8 seconds then exits; how long until the next respawn?

> [!question] L7+: How does launchd treat a firing that arrives while the job is already running or the Mac is asleep, for `StartInterval` and for `StartCalendarInterval`?
>
> > [!success]- Answer
> > For `StartInterval` both are lost: the man page says a firing during sleep is missed because of `kqueue` shortcomings, and a firing during a run is missed too (the lab shows a 5 second job on a 2 second interval never overlaps and restarts only 6 to 12 seconds after the previous start).
> > For `StartCalendarInterval` a missed time during sleep produces one run at wake, because the next time is computed from `now` and several overdue events coalesce.
> > If the machine is off at the scheduled time, neither runs it.
> > The 842 source would queue the in-progress firing in its one-bit `start_pending`, so the open source and the shipping launchd differ here.
> >
> > Follow-up: How would you design a job that must run at least daily even if the laptop is often asleep or off at the scheduled hour?

> [!question] L7+: You maintain a fleet of Macs that run launchd jobs.
> What do you verify after each macOS release, and why not read the open source?
>
> > [!success]- Answer
> > The public repository stops at launchd-842.92.1, and the shipping launchd differs: the default exit timeout is 20 seconds in the source and 5 on macOS 27.3, a `~` path is logged and ignored in the source and makes the job fail with `EX_CONFIG` now, and the in-progress interval firing is queued in the source but dropped now.
> > So keep an executable specification like the lab: it bootstraps real jobs and asserts throttle, exit timeout, environment, process-group kill and status values, and you rerun it per release.
> > Treat `launchctl print` text as a diagnostic, since the man page says it is not API, and re-check each grepped line.
> >
> > Follow-up: Which of those assertions would you make a hard gate, and which a warning?

> [!question] L7+: Design the failure and observability story for a nightly backup run by launchd on a developer laptop.
>
> > [!success]- Answer
> > Use a user agent with `StartCalendarInterval` so a missed night runs once at wake, and set `ExitTimeOut` above the longest cleanup, because the default is 5 seconds.
> > Inside the job, take a lock to prevent overlap, write a status file by temp-and-rename, and exit nonzero on failure.
> > launchd offers no mail or retry policy, so an external check reads the status file's timestamp and alerts when it is stale; the check does not parse `launchctl print`.
> > Plist mode 0644, owned by the user, no secrets in `EnvironmentVariables`, absolute paths, and `WorkingDirectory` set.
> >
> > Follow-up: What changes if the backup must also run when nobody is logged in?

## Related

Prerequisites: [[systemd-Timers]]

Next: [[Overlap-Prevention-and-Missed-Runs]]

See also: [[cron]], [[Graceful-Shutdown]], [[Signal-Propagation-to-Children]], [[Background-Jobs-and-wait]]

## Further reading

- launchd.plist(5), macOS 27.3 (`man launchd.plist`, page dated 2019-07-30): the key reference; every default and loss rule above is stated there.
- launchctl(1), macOS 27.3 (`man launchctl`, page dated 2014-10-01): domain targets, the modern and legacy subcommands, and the warning that `print` output is not API.
- launchd(8), macOS 27.3 (`man launchd`, page dated 2013-11-25): daemons versus agents and why `setuid` is not a user identity.
- https://developer.apple.com/library/archive/documentation/MacOSX/Conceptual/BPSystemStartup/Chapters/CreatingLaunchdJobs.html - Apple's guide to writing a plist and the required behaviors (no daemonizing, ownership, `SIGTERM`).
- https://developer.apple.com/library/archive/documentation/MacOSX/Conceptual/BPSystemStartup/Chapters/ScheduledJobs.html - the sleep and power-off rules for `StartCalendarInterval` versus `cron`.
- https://developer.apple.com/library/archive/technotes/tn2083/_index.html - TN2083, the session types and the daemon versus agent distinction (2007, for Mac OS X 10.5; dated).
- https://github.com/apple-oss-distributions/launchd - the public launchd-842 source (`src/core.c`): the design, but not the shipping binary.
- https://pubs.opengroup.org/onlinepubs/9799919799/utilities/crontab.html - the POSIX day-of-month and day-of-week union rule that `StartCalendarInterval` mirrors.
