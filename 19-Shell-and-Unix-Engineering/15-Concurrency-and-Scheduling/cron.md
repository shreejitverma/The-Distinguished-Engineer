---
type: concept
track: [sde, distinguished]
level:
status: solid
last_reviewed:
sources:
  - "https://pubs.opengroup.org/onlinepubs/9799919799/utilities/crontab.html"
  - "https://git.savannah.gnu.org/cgit/bash.git"
  - "https://github.com/cronie-crond/cronie"
  - "https://salsa.debian.org/debian/cron"
  - "https://man.openbsd.org/crontab.5"
  - "https://nvd.nist.gov/vuln/detail/CVE-2017-9525"
  - "https://nvd.nist.gov/vuln/detail/CVE-2019-9704"
  - "https://nvd.nist.gov/vuln/detail/CVE-2019-9705"
  - "https://nvd.nist.gov/vuln/detail/CVE-2019-9706"
  - "https://github.com/cronie-crond/cronie/blob/master/src/cron.c"
  - "https://github.com/cronie-crond/cronie/blob/master/src/do_command.c"
  - "https://github.com/cronie-crond/cronie/blob/master/src/entry.c"
  - "https://github.com/cronie-crond/cronie/blob/master/src/database.c"
  - "https://github.com/cronie-crond/cronie/blob/master/src/security.c"
  - "https://github.com/cronie-crond/cronie/blob/master/src/macros.h"
  - "https://github.com/cronie-crond/cronie/blob/master/src/pathnames.h"
  - "https://github.com/cronie-crond/cronie/blob/master/src/popen.c"
  - "https://github.com/cronie-crond/cronie/blob/master/NEWS"
  - "https://salsa.debian.org/debian/cron/-/blob/master/pathnames.h"
  - "https://salsa.debian.org/debian/cron/-/blob/master/debian/patches/fixes/Enforce-maximum-crontab-line-count.patch"
  - "https://salsa.debian.org/debian/cron/-/blob/master/debian/patches/fixes/cron-report-missing-newline-before-EOF.patch"
  - "https://manpages.debian.org/trixie/cron/crontab.5.en"
  - "https://manpages.debian.org/trixie/cron/cron.8.en"
  - "https://github.com/openbsd/src/blob/master/usr.sbin/cron/entry.c"
  - "https://github.com/mirror/busybox/blob/master/miscutils/crond.c"
  - "https://salsa.debian.org/debian/cron/-/blob/master/entry.c"
  - "https://salsa.debian.org/debian/cron/-/blob/master/debian/patches/fixes/Entry-time-range-check.patch"
  - "https://salsa.debian.org/debian/cron/-/blob/master/debian/patches/features/Make-crontab-SGID-crontab.patch"
  - "https://salsa.debian.org/debian/cron/-/blob/master/debian/cron.postinst"
  - "https://github.com/torvalds/linux/blob/master/drivers/tty/tty_io.c"
  - "https://man7.org/linux/man-pages/man2/TIOCSTI.2const.html"
---

# cron

> [!summary] Claim
> Unix cron is a table-driven polling daemon that evaluates calendar expressions once per wall-clock minute, spawning asynchronous session-leader jobs under a stripped environment and piping unredirected output to mail.

Part of [Concurrency and Scheduling](README.md) in [Shell and Unix Engineering](../README.md).

## TL;DR

- Mechanism: The daemon sleeps until the next minute boundary, evaluates five-field calendar bitmasks against local time, and executes matching jobs through a double-fork sequence that calls `setsid()` to establish a detached session leader.
- Rule: Always declare absolute binary paths, explicitly set needed environment variables at the top of the crontab, and guard non-reentrant tasks with an external file lock such as `flock`.
- Trap: An unescaped percent sign `%` truncates the command field and pipes all subsequent text to standard input, while step syntax like `*/35` triggers at minutes 0 and 35 of every hour rather than every 35 elapsed minutes.
- Portability: Basic five-field syntax, default environment variables (`HOME`, `LOGNAME`, `PATH`, `SHELL`), and percent-sign substitution are specified in `(POSIX.1-2024 XCU crontab)`, but step syntax `/`, nicknames like `@daily`, day-of-week 7, username fields in `/etc/cron.d/`, and `-n` mail filtering are non-standard extensions.
- When not to use it: Avoid cron when tasks require sub-minute granularity, missed-run catchup after machine sleep, execution dependency ordering, retry backoff, or centralized distributed telemetry.

## Mental model

```mermaid
flowchart TD
    Sleep["cron_sleep()<br/>Sleep until start of next wall-clock minute"] --> Wake["Wake up at second 00<br/>stat() spool directory and check mtime"]
    Wake --> Match{"find_jobs()<br/>bit_test() min, hour, month<br/>Check DOM and DOW logic"}
    Match -- "No match" --> Sleep
    Match -- "Match" --> Fork1["fork() child_process()<br/>Parent scheduler immediately resumes loop"]
    Fork1 --> Pipes["pipe(stdin_pipe) and pipe(stdout_pipe)<br/>Resolve MAILTO and MAILFROM"]
    Pipes --> Fork2["fork() grandchild<br/>Job process execution"]
    Fork2 --> Grandchild["setreuid() and chdir(HOME)<br/>setsid() session leader<br/>dup2(stdout_pipe, 1)<br/>dup2(1, 2)<br/>execle(SHELL, '-c', cmd, jobenv)"]
    Pipes --> FeederCheck{"Command contains<br/>unescaped %?"}
    FeederCheck -- "Yes" --> Fork3["fork() feeder child<br/>Write post-% text to stdin_pipe<br/>close(stdin_pipe) on EOF"]
    FeederCheck -- "No" --> CloseStdin["close(stdin_pipe)<br/>Deliver immediate EOF to job"]
    Pipes --> ReadOut["Read stdout_pipe[0]<br/>Capture combined stdout and stderr"]
    ReadOut --> MailStart{"First output byte<br/>received?"}
    MailStart -- "Yes" --> Popen["cron_popen(sendmail)<br/>Stream RFC 822 headers and body"]
    MailStart -- "No" --> NoMail["Do not spawn mailer"]
    Grandchild --> Wait["waitpid(jobpid, &status)<br/>Reap grandchild termination status"]
    Wait --> MailFinish{"Check -n flag and<br/>exit status code"}
    MailFinish -- "-n set and exit status == 0" --> AbortMail["cron_pabort()<br/>Kill mailer process and discard mail"]
    MailFinish -- "Normal exit or error" --> CloseMail["cron_pclose()<br/>Close pipe and deliver mail"]
```

The cron architecture isolates scheduled execution from daemon polling through a multi-stage fork pipeline.
At second zero of each minute, the main daemon loop awakens from `cron_sleep()` and compares the current wall-clock date against cached schedule bitmasks.
When an entry matches, cron executes an initial `fork()` to create a supervisor process, allowing the main daemon to immediately resume timekeeping without blocking on job execution.
In Cronie the supervisor first sets the job's group list and security context (`cron_set_job_security_context()` in `src/do_command.c`), then creates two unidirectional UNIX pipes for standard I/O and forks a grandchild worker.
This worker drops to the target user ID and changes into `$HOME`, calls `setsid()` to become an independent session leader, merges standard error into standard output via `dup2()`, and executes `$SHELL -c` (default `/bin/sh`) with the environment built when the crontab was loaded.
Simultaneously, if the crontab command line contains unescaped percent signs, the supervisor forks a feeder process that writes the trailing text line-by-line into the worker's standard input before closing the pipe.
The supervisor monitors the worker's output pipe and lazily spawns the mailer (`/usr/sbin/sendmail` by default) only after receiving the first byte of output.
Once the worker exits, the supervisor inspects the status code, determines whether to complete or abort mail delivery, and terminates.

## How it works

The cron daemon executes as an infinite event loop governed by the system clock.
In Cronie and classic Vixie cron, the scheduling loop centers on `cron_sleep()` in `src/cron.c`.
The daemon calculates the target timestamp for the upcoming minute boundary (`cron_sleep(timeRunning + 1, &database)`, converted to seconds with `SECONDS_PER_MINUTE`) and invokes `sleep()` for the remaining duration.
Upon waking, the daemon invokes `stat()` on `/var/spool/cron`, `/etc/crontab`, and `/etc/cron.d/` to inspect their modification timestamps (`st_mtime`).
If any timestamp has advanced since the previous cycle, `load_database()` in `src/database.c` re-parses modified crontab files into in-memory structures without requiring daemon restarts.
On Linux builds compiled with `WITH_INOTIFY`, Cronie monitors spool paths through the `inotify` subsystem instead of relying solely on periodic polling; it falls back to polling when run with `-i` or with clustering (`-c`), per `src/cron.c`.

```
+-----------------------------------------------------------------------------------+
| cron.c main loop (simplified model):                                              |
|   1. target = (time(NULL) / 60 + 1) * 60                                          |
|   2. sleep(target - time(NULL))                                                   |
|   3. stat(spool_dir) -> reload if st_mtime changed                                |
|   4. calculate timeDiff = timeRunning - virtualTime                               |
|   5. if timeDiff in [6, 180]: DST spring forward -> run wildcard then missed      |
|   6. if timeDiff <= 0: DST fall back -> run wildcard only, do not repeat fixed    |
|   7. if timeDiff == 1: find_jobs(virtualTime, &database, TRUE, TRUE, GMToff)      |
+-----------------------------------------------------------------------------------+
```

Schedule parsing operates through bitmasks defined in `src/entry.c`.
POSIX specifies five time fields: minute (`0-59`), hour (`0-23`), day of month (`1-31`), month (`1-12`), and day of week (`0-6`, where `0` is Sunday) `(POSIX.1-2024 XCU crontab)`.
Vixie cron and Cronie additionally accept `7` as Sunday in the day-of-week field; Cronie's `load_entry()` sets bits 0 and 7 together whenever either is set.
Each field pattern is converted into a fixed-width bit array via `bit_set()` and `bit_nset()`.
When parsing step values such as `*/step` or `range/step`, `get_range()` initializes a loop running `for (i = low; i <= high; i += step)` and marks corresponding bits.
If a step size exceeds the span of the field, `get_range()` in `entry.c` prints `Warning: Step size N higher than possible maximum` and populates only the lower bound; since Cronie 1.5.5 it also rejects an out-of-range upper bound such as `1-234/5678` (Cronie `NEWS`).

Day matching incorporates a historical syntactic divergence defined in POSIX.1-2024.
If both the day-of-month and day-of-week fields are constrained (neither field is an asterisk), the schedule evaluates them as a logical disjunction (`OR`).
The job fires if either the day of month matches or the day of week matches.
If one field is an asterisk, POSIX lets the other field alone select the days, which is equivalent to a logical conjunction (`AND`) with an all-days set; Vixie-derived parsers extend that rule to any field that merely begins with an asterisk `(POSIX.1-2024 XCU crontab)`.
In Cronie's `load_entry()`, encountering an asterisk sets the internal `DOM_STAR` or `DOW_STAR` flag.
Because the parser checks for a leading `*` before parsing step expressions, an expression such as `*/2` in the day-of-month field sets `DOM_STAR`.
This internal flag switches the matching logic in `find_jobs()` from `OR` to `AND`, requiring both day conditions to hold simultaneously; Debian's crontab(5) gives the same example, `0 0 */2 * sun`, as "every Sunday that's an uneven date".

Clock anomalies, including Daylight Saving Time (DST) shifts and NTP adjustments, are categorized in `cron.c` into the normal case plus four `wakeupKind` states (`small`, `medium`, `negative`, `large`), with the bounds `timeDiff > 5` and `3 * MINUTE_COUNT` (180):
- Normal (`timeDiff == 1`): The clock progressed by exactly one minute; cron checks all entries.
- Small (`timeDiff` between `2` and `5` minutes): Cron iterates through each missed virtual minute sequentially, triggering scheduled jobs until caught up.
- Medium (`timeDiff` between `6` and `180` minutes): Characteristic of a springtime forward DST shift; cron runs wildcard entries once for the current minute, then executes fixed-time jobs for each skipped minute to prevent missed runs.
- Negative (`timeDiff` from `0` down to `-180` minutes): Characteristic of an autumn backward DST shift; cron runs wildcard jobs but suppresses fixed-time jobs to prevent duplicate execution during the repeated hour.
- Large (`|timeDiff| > 180` minutes): The system clock jumped substantially; cron resets virtual time directly to wall-clock time without backfilling intermediate schedules.

Job dispatching occurs in `do_command()` and `child_process()` inside `src/do_command.c`.
The daemon forks a supervisor child, which calls `cron_set_job_security_context()`; in `src/security.c` that runs `cron_change_groups()` (`setgid()` then `initgroups()`), and the supervisor then configures standard I/O pipes.
Standard output and standard error share a single write-end pipe, so their writes reach the reader in the order the job made them.
The supervisor then forks the grandchild worker process.
In the grandchild:
1. `cron_change_user_permanently()` in `src/security.c` calls `setreuid()` to the target account and `chdir()` to the job's `HOME`, so a `HOME=` line in the crontab moves the working directory.
2. `setsid()` detaches the process from any controlling terminal and establishes a new session and process group.
3. `dup2()` binds `stdin_pipe[0]` to file descriptor 0, `stdout_pipe[1]` to file descriptor 1, and duplicates descriptor 1 to file descriptor 2.
4. Every descriptor above 2 is closed: Cronie walks `/proc/self/fd` when it is mounted, and otherwise loops from 3 up to `TMIN(sysconf(_SC_OPEN_MAX), MAX_CLOSE_FD)`, where `MAX_CLOSE_FD` is 10,000 (`macros.h`).
5. The environment array is not built here: `load_entry()` in `src/entry.c` already built it from scratch when the crontab was loaded, containing `SHELL`, `HOME`, `LOGNAME`, `USER`, `PATH`, and any inline assignments from the crontab.
6. The shell executes via `execle(shell, shell, "-c", e->cmd, (char *) 0, jobenv)`, with `shell` taken from the job's `SHELL`.

If the crontab command field contains an unescaped percent sign `%`, the supervisor splits the string.
The text preceding the first `%` forms the shell command argument.
The supervisor forks a third child process (the feeder, `if (*input_data && fork() == 0)`), which writes all text following the percent sign into `stdin_pipe[1]`, converting subsequent unescaped `%` characters into newlines.
The feeder closes the pipe upon completion, so the job reads end of file after the last fed byte; with no `%`, the write end is closed at once and standard input is at end of file from the start (lab test 14).
This asynchronous feeder fork prevents deadlocks that would otherwise occur if the job produced voluminous output before draining its standard input buffer.

Mailer management is handled lazily by the supervisor process.
The supervisor reads `stdout_pipe[0]` into a local buffer.
If the job produces zero output bytes, no mailer process is spawned.
When the first byte is received, the supervisor executes `cron_popen()` to invoke the configured mail command (`/usr/sbin/sendmail` by default) with recipients parsed from `MAILTO`.
The supervisor prepends RFC 822 mail headers (`From`, `To`, `Subject`, `Date`, `Auto-Submitted: auto-generated`, `Precedence: bulk`, one `X-Cron-Env` per variable) and streams the captured output directly into the mailer.
If the crontab command begins with the `-n` option (`MAIL_WHEN_ERR`, added in Cronie 1.7.0), the supervisor waits for the job's exit status (since Cronie 1.7.1, per `NEWS`).
If the command terminates with exit code 0, `cron_pabort()` in `src/popen.c` sends `SIGKILL` to the mailer and discards the message, ensuring emails are dispatched only upon job failure.

## Numbers and limits

The operational boundaries of cron implementations derive from header macros, kernel limits, and verified lab assertions (as of 2026-11).

| Parameter | Boundary / Limit | Scope / Implementation | Source |
| :--- | :--- | :--- | :--- |
| Polling interval | 60 seconds | Daemon sleep cycle | Cronie `macros.h` (`SECONDS_PER_MINUTE`), used by `cron_sleep()` in `cron.c` |
| Sub-minute scheduling | Unsupported | POSIX specification | `(POSIX.1-2024 XCU crontab)` |
| Command line length | 131,072 bytes (128 KiB) | Maximum crontab command buffer | Cronie `macros.h` (`MAX_COMMAND`) |
| Environment string length | 131,072 bytes (128 KiB) | Per-variable string limit | Cronie `macros.h` (`MAX_ENVSTR`) |
| Environment variable count | 64 entries | Lab model only; Cronie `macros.h` defines no such limit | Lab `cronexec.c` (`MAX_ENV`) |
| Username length | 256 bytes | Maximum account name length | Cronie `macros.h` (`MAX_UNAME`) |
| Short timejump catchup | 5 minutes | Sequential catchup loop limit | Cronie `cron.c` (`timeDiff > 5` ends `wakeupKind = small`) |
| DST timejump threshold | 180 minutes (3 hours) | Virtual clock resynchronization | Cronie `cron.c` (`3 * MINUTE_COUNT` bounds `medium` and `negative`) |
| BusyBox time disparity limit | 60 minutes (1 hour) | Clock jump resynchronization | BusyBox `crond.c` (`dt < -3600 \|\| dt > 3600`) |
| Crontab line limit | 10,000 lines | Denial-of-service memory ceiling | Debian patch `Enforce-maximum-crontab-line-count` (`MAX_TAB_LINES`, CVE-2019-9705); Cronie 1.6.0 also caps entries at 10,000 (`NEWS`) |
| Standard input pipe capacity | 65,536 bytes (Linux default with 4 KiB pages) | Grandchild standard input buffer | Linux pipe(7): 16 pages since Linux 2.6.11 |
| File descriptor close sweep | 10,000 descriptors | Fallback loop bound when `/proc/self/fd` is absent | Cronie `macros.h` (`MAX_CLOSE_FD`), `do_command.c` |
| Default `PATH` (Debian) | `/usr/bin:/bin` | Every user, unless the crontab sets `PATH` | Debian `pathnames.h` (`_PATH_DEFPATH`) |
| Default `PATH` (Cronie) | `/usr/bin:/bin:/usr/sbin:/sbin` | Every user, unless the crontab sets `PATH` or crond runs with `-P` | Cronie `pathnames.h` (`_PATH_STDPATH`), `entry.c` |
| Permitted file mode mask | `(mode & 07533) == 0400` | Crontab spool file permission check | Cronie `database.c` (`check_open()`) |
| Terminated signal status | `128 + N` (`SIGTERM = 143`) | Lab model's status report, following the shell `$?` convention | Verified in lab (`cron.bats` test 24) |

## Portability

Implementations diverge across POSIX standards, distribution forks, BSD variants, and shell interpreters.

| Feature / Behavior | POSIX.1-2024 | GNU / Cronie (Linux) | Debian Vixie Cron | OpenBSD Cron | BusyBox crond |
| :--- | :--- | :--- | :--- | :--- | :--- |
| Basic 5-field syntax | Supported `(POSIX.1-2024)` | Supported | Supported | Supported | Supported |
| Step intervals (`*/N`) | Unspecified (extension) | Supported | Supported (crontab(5)) | Supported (crontab(5)) | Supported (`ParseField()`) |
| Day-of-week 7 as Sunday | Unspecified (0-6 only) | Supported (bits 0 and 7 set together) | Supported (crontab(5): "0 or 7 is Sun") | Supported (crontab(5): "0 or 7 is Sunday") | Not supported: `ParseField()` walks 0-6 modulo 7, so a lone `7` never equals a value below 7, the 1024-step failsafe fires, and `ParseField()` logs a parse error (`crond.c`) |
| Weekday range wrap (`5-0`) | Unspecified (ascending ranges only) | Supported (`get_range()` maps a final 0 to 7) | Accepted but matches no weekday: Debian `get_range()` passes the bounds check (both numbers lie in 0-7), then `for (i = num1; i <= num2; ...)` runs zero times (`entry.c` plus patch `Entry-time-range-check`) | Rejected (`get_range()` returns `EOF` when `num1 > num2`) | Supported (`ParseField()` fills 5, 6, 0 modulo 7) |
| Textual names (`mon`, `jan`)| Unspecified (extension) | Supported (3-char names) | Supported (3-char names; no name ranges or lists, per crontab(5)) | Supported (3-char names; no name ranges or lists, per crontab(5)) | Supported (3-char names, always built in) |
| Nicknames (`@daily`, `@reboot`)| Unspecified (extension) | Supported | Supported | Supported | Optional feature (`FEATURE_CROND_SPECIAL_TIMES`) |
| Random interval operator `~` | Unspecified (extension) | Supported (1.6.0+, `NEWS`) | Rejected (`get_number()` collects no alphanumerics at `~`, so `len == 0` returns `EOF`) | Supported (crontab(5)) | Rejected |
| Variable assignment in table | Unspecified (extension) | Supported (`KEY=val`) | Supported (`KEY=val`, no expansion) | Supported (`KEY=val`) | Partial: only `MAILTO=`, `SHELL=`, `PATH=` |
| Target shell selection | Standard `sh` required | Respects `SHELL` setting | Respects `SHELL` setting | Respects `SHELL` setting | Respects `SHELL=`; default is crond's `$SHELL`, the user's shell, or `/bin/sh` |
| Spool naming in `/etc/cron.d/`| Unspecified | Ignores `#*`, `*~`, `.rpmsave`, `.rpmorig`, `.rpmnew` (`not_a_crontab()`) | Ignores names with dots `.` (cron(8)) | No `/etc/cron.d/` support | Flat spool only |
| Non-overlapping execution | Unspecified | External lock required | External lock required | Native `-s` flag | External lock required |
| Error-only mail delivery | Unspecified | Native `-n` option (1.7.0+) | External wrapper required | Native `-n` option | Unsupported |

Across shell interpreters executing crontab command strings, compatibility conforms to the vault's verified shell matrix:
- Debian `sh` invokes `dash 0.5.12`, which does not support bashisms such as `[[ ... ]]`, process substitution `<(...)`, or `$'...'` string expansions.
- Alpine Linux `sh` executes `BusyBox 1.37.0 ash`, which supports the POSIX parameter expansions plus a few bash-style ones but has no arrays.
- macOS `/bin/sh` executes `bash 3.2.57` in POSIX mode, which prints a `Terminated: 15` notice to standard error when `wait` reaps a signal-killed background job, even though `set -o` reports `monitor off` in a non-interactive `sh -c`; wrapping the commands in a compound block, `{ cmd; } 2>/dev/null`, suppresses it (observed on 3.2.57, as of 2026-11).
- Unquoted parameter expansions undergo field splitting in POSIX shells, whereas native `zsh` preserves unquoted variables unless executed under `emulate sh`.
- Command strings in crontabs execute via `$SHELL -c "command"`, which reads no interactive startup file, so aliases defined in `~/.bashrc` or `~/.zshrc` never exist; bash additionally disables alias expansion in non-interactive shells unless `shopt -s expand_aliases` is set.

## Worked example

The cron test lab models time-field parsing (`cronmatch.sh` and `cronspec.awk`) and job lifecycle isolation (`cronexec.c` and `probe.c`).
See the full test suite in [lab](../labs/15-cron/).

The lab's C test harness models the environment and I/O contract of Cronie's `child_process()` (it does not change user IDs and does not send mail); its command split is the same walk as `do_command.c`:

```c
/* Excerpt from labs/15-cron/cronexec.c (verbatim) */
/* Same walk as do_command.c: cut at the first unescaped %, turn \% into %, keep other backslashes. */
static char *split_command(char *cmd) {
  int escaped = 0;
  char *input_data;
  char *p;
  int ch;

  for (input_data = p = cmd; (ch = *input_data) != '\0'; input_data++, p++) {
    if (p != input_data) {
      *p = (char)ch;
    }
    if (escaped) {
      if (ch == '%') {
        *--p = (char)ch;
      }
      escaped = 0;
      continue;
    }
    if (ch == '\\') {
      escaped = 1;
      continue;
    }
    if (ch == '%') {
      *input_data++ = '\0';
      break;
    }
  }
  *p = '\0';
  return input_data;
}
```

When evaluated using `cronmatch.sh` to expand the field bitmasks for a modular step pattern, the model outputs the exact calculated firing schedule:

```console
$ labs/15-cron/cronmatch.sh expand '*/35 * * * *'
minute: 0 35
hour: 0 1 2 3 4 5 6 7 8 9 10 11 12 13 14 15 16 17 18 19 20 21 22 23
dom: 1 2 3 4 5 6 7 8 9 10 11 12 13 14 15 16 17 18 19 20 21 22 23 24 25 26 27 28 29 30 31
month: 1 2 3 4 5 6 7 8 9 10 11 12
dow: 0 1 2 3 4 5 6 7
stars: dom=1 dow=1

$ labs/15-cron/cronmatch.sh fires '*/35 * * * *' 1 1 4 | head -n 8
00:00
00:35
01:00
01:35
02:00
02:35
03:00
03:35
```

Running execution strings through `cronexec` (built from `cronexec.c`, run on the macOS host, as of 2026-11) verifies the percent-sign translation, standard input delivery, and mail filtering:

```console
$ labs/15-cron/cronexec -u lab 'cat%line one%line two'
line one
line two
[cronexec] status=0 bytes=18 mail=lab

$ labs/15-cron/cronexec -u lab -m ops@example.test 'echo "alert"'
alert
[cronexec] status=0 bytes=6 mail=ops@example.test

$ labs/15-cron/cronexec -u lab -n 'echo "silent on zero"'
silent on zero
[cronexec] status=0 bytes=15 mail=none
```

Running the Bats validation suite on the macOS host (as of 2026-11) passes all 24 assertions about the model:

```console
$ bats labs/15-cron/cron.bats
1..24
ok 1 a step after an asterisk restarts at the field minimum, so */35 fires at 0 and 35 only
ok 2 a step larger than the field is accepted with a warning and selects only the minimum
ok 3 day-of-month and day-of-week combine with OR when both are restricted
ok 4 a day field that starts with an asterisk switches the day rule to AND, even for */2
ok 5 day-of-week 0 and 7 are both Sunday, and a range may end at 0
ok 6 month and weekday names are case-insensitive three-letter names and may form ranges
ok 7 malformed specs are rejected with status 2 and a valid control is accepted
ok 8 nicknames are textual shortcuts for fixed five-field specs, and @reboot never matches a time
ok 9 every awk installed here gives the same answer for a spec that uses every feature
ok 10 wakeups are classified by how late the clock is, with thresholds at 5 and 180 minutes
ok 11 the job environment is built from scratch: defaults appear, the parent environment does not
ok 12 settings in the crontab override HOME and PATH and move the working directory, but not LOGNAME
ok 13 the job starts in the home directory
ok 14 the job has no terminal on stdin or stdout, and stdin is already at end of file
ok 15 stdout and stderr share one pipe, so their order is preserved
ok 16 the job is a session leader and process group leader, unlike a normal child of a shell
ok 17 the command is run as SHELL -c COMMAND, so a different SHELL sees the whole text as one argument
ok 18 an unescaped percent ends the command and the rest becomes standard input, one line per percent
ok 19 a backslash-escaped percent is a literal percent in the command
ok 20 date +%Y in a crontab breaks the command at the percent and the escaped form works
ok 21 output decides mail: silent success sends nothing, any output goes to the owner, MAILTO overrides
ok 22 a failing job with no output is silent: the exit status alone triggers nothing
ok 23 the -n option mails output only when the job fails
ok 24 a job killed by a signal is reported as 128 plus the signal number
```

## Pitfalls

> [!warning] The Percent Sign Standard Input Truncation
> Trigger: Using unescaped percent characters `%` inside the command field, such as `tar -czf backup-$(date +%Y%m%d).tar.gz /data`.
> Symptom: The shell receives only `tar -czf backup-$(date +`, an unterminated command substitution, and fails with a syntax error before anything runs; the rest of the line arrives on standard input and the error is mailed (lab test 20 shows the same break for `echo $(date +%Y)`).
> Fix: Escape every percent character with a backslash `\%` or encapsulate formatted dates inside an external shell script `(POSIX.1-2024 XCU crontab)`.

> [!warning] Modular Calendar Step vs Relative Interval Confusion
> Trigger: Writing `*/35 * * * *` under the assumption that the task will execute every 35 elapsed minutes.
> Symptom: The job triggers at minute 00 and minute 35 of every hour, leaving a 25-minute gap before repeating at the top of the subsequent hour.
> Fix: Use systemd timers for true interval scheduling (`OnUnitActiveSec=35m`), or implement stateful timestamp tracking in an external wrapper script.

> [!warning] Day-of-Month and Day-of-Week Disjunction
> Trigger: Specifying both a day-of-month and a day-of-week constraint, such as `0 2 15 * 5` expecting execution only when the 15th falls on Friday.
> Symptom: The task triggers on the 15th of the month AND on every Friday throughout the month.
> Fix: Check the calendar date explicitly inside the command string: `0 2 15 * * [ "$(date +\%u)" -eq 5 ] && /usr/local/bin/job.sh`.

> [!warning] Leading Asterisk Switches Step Day Matching to Conjunction
> Trigger: Writing `0 0 */2 * SUN` expecting jobs to run on alternate days of the month or on Sunday.
> Symptom: Because `*/2` starts with `*`, Cronie sets `DOM_STAR` and switches the evaluation rule to logical conjunction (`AND`), executing only on Sundays that fall on odd calendar days (`1, 3, 5, ...`).
> Fix: Write explicit numeric sequences `1,3,5,7,9,11,13,15,17,19,21,23,25,27,29,31` if disjunctive day evaluation is required.

> [!warning] Silent Job Dropping from Missing Trailing Newline
> Trigger: Appending a crontab entry via an automated script without terminating the final line with a newline character `\n`.
> Symptom: Vixie cron and Cronie fail to parse the final entry, ignoring the scheduled command while loading preceding entries; older builds do so silently, while Cronie 1.5.5+ (`NEWS`) and Debian (patch `cron-report-missing-newline-before-EOF`) log a missing-newline error to syslog.
> Fix: Always verify that crontab installation pipelines append a trailing newline: `printf '%s\n' "$entry" | crontab -`.

> [!warning] Silent Rejection of Dotted Files in /etc/cron.d/
> Trigger: Creating configuration files with extensions such as `/etc/cron.d/backup.cron` or `/etc/cron.d/app.sh` on Debian or Ubuntu.
> Symptom: Debian's cron daemon ignores the file because the filename violates the `run-parts` naming convention that Debian cron(8) applies to `/etc/cron.d/` ("any file containing dots will be ignored").
> Fix: Restrict filenames in `/etc/cron.d/` strictly to alphanumeric characters, underscores, and hyphens (`^[a-zA-Z0-9_-]+$`); with cron's `-l` option Debian applies the stricter LSB namespace instead.

> [!warning] Unbounded Overlapping Job Cascades
> Trigger: Scheduling a long-running batch job at an interval shorter than its worst-case execution time.
> Symptom: Concurrent instances pile up across successive ticks, exhausting system process limits, memory, and database connections.
> Fix: Wrap command execution in an atomic, non-blocking descriptor lock using `flock -n /var/lock/backup.lock /usr/local/bin/backup.sh` [[Overlap-Prevention-and-Missed-Runs]].

> [!warning] Environment Variable Expansion Fallacy
> Trigger: Defining concatenated paths in crontab headers, such as `PATH=$PATH:/opt/bin` or `DIR=~/data`.
> Symptom: Variables are interpreted as literal string constants (Debian crontab(5): the value "is not parsed for environmental substitutions or replacement of variables or tilde(~) expansion"); binaries fail to resolve because `PATH` literally contains the string `"$PATH:/opt/bin"`.
> Fix: Hardcode fully expanded absolute paths without variable substitutions or tildes at the top of the crontab file.

> [!warning] Daylight Saving Time Double Execution and Skips
> Trigger: Scheduling jobs between 02:00 and 03:00 in timezones observing seasonal Daylight Saving Time adjustments.
> Symptom: In spring, jobs scheduled in the skipped hour run unexpectedly during catchup; in autumn, jobs scheduled in the repeated hour risk double execution.
> Fix: Pin server system clocks and cron daemon execution environments to `UTC` (`timedatectl set-timezone UTC`).

> [!warning] Denial of Service via Spool Corruption (CVE-2019-9704, CVE-2019-9705)
> Trigger: Installing crontab files containing millions of entries or lines exceeding historical buffer boundaries.
> Symptom: Classic Vixie cron crashes due to unchecked `calloc()` allocations (CVE-2019-9704) or exhausts daemon memory (CVE-2019-9705), per NVD for Debian packages before `3.0pl1-133`.
> Fix: Upgrade to modern Cronie or Debian package `3.0pl1-133+`, which enforces `MAX_TAB_LINES` (10,000 lines, Debian patch `Enforce-maximum-crontab-line-count`) and validates memory returns.

## Security and robustness

The cron subsystem operates at the boundary between unprivileged users and root privileges.
Historically, `/usr/bin/crontab` was installed as a setuid root binary to allow unprivileged accounts to install files into `/var/spool/cron/crontabs`.
Debian-family distributions replace setuid root with a setgid binary belonging to the `crontab` group, restricting user write access strictly to their individual spool files (Debian `postinst` runs `dpkg-statoverride --add root crontab 2755 /usr/bin/crontab`, and the patch `Make-crontab-SGID-crontab` replaces the setuid design; this note makes no claim about other distributions).
To prevent local privilege escalation through directory manipulation, Cronie's `check_open()` in `src/database.c` enforces strict permission checks:
The crontab file must be a regular file (`S_ISREG`), hardlink counts must equal exactly one for user crontabs (`st_nlink == 1`), ownership must match the crontab's user or root, and file mode bits must satisfy `(statbuf.st_mode & 07533) == 0400`.
Any file possessing group or world write or execute bits, an owner execute bit, or setuid, setgid, or sticky attributes, is rejected immediately.
In Debian, the cron package's `postinst` maintainer script used `chown` and `chmod` unsafely, allowing group-crontab-to-root escalation via symlink attacks through 3.0pl1-128 (CVE-2017-9525, NVD), underscoring the necessity of strict spool permissions.

User authorization is governed by `/etc/cron.allow` and `/etc/cron.deny` `(POSIX.1-2024 XCU crontab)`.
If `cron.allow` exists, only users listed within it may install or edit crontabs.
If `cron.allow` is absent, `cron.deny` is evaluated; any user listed within `cron.deny` is refused access.
If neither file exists, system configuration determines access: POSIX mandates that only a process with appropriate privileges may submit jobs (and that an empty `cron.deny` alone permits everyone), whereas some Linux configurations permit general access.

Mailer invocation represents another critical security boundary.
Because `MAILTO` can be set arbitrarily inside a user's crontab, malicious configurations historically attempted command injection by embedding shell metacharacters into recipient addresses.
In Cronie's `do_command.c`, the static `safe_p()` validator inspects all recipient and sender strings: every character must be alphanumeric or, after the first position, one of `@!:%-.,_+`.
If `MAILTO` contains spaces, semicolons, shell control characters, or backticks, `safe_p()` logs `UNSAFE` and `child_process()` sends no mail at all, while an unsafe `MAILFROM` falls back to the crontab owner's name (lab test 21 shows `MAILTO='bad;rm'` producing `mail=none`).

To guarantee process isolation, cron strips all inherited environment variables from the launching context.
The child worker runs within a freshly minted session allocated by `setsid()`.
This leaves the child without a controlling terminal, so an unprivileged job cannot use `TIOCSTI` to inject input into a terminal: the Linux kernel's `tiocsti()` returns `EPERM` unless the target tty is the caller's controlling terminal (`current->signal->tty`) or the caller has `CAP_SYS_ADMIN`, and since Linux 6.2 it also needs `CAP_SYS_ADMIN` when `dev.tty.legacy_tiocsti` is false (kernel `drivers/tty/tty_io.c`, tty_ioctl(2) `TIOCSTI`).
Signals such as `SIGHUP` and `SIGTERM` sent to the cron daemon do not propagate to active worker process groups; workers must handle their own lifecycle termination [[Signal-Propagation-to-Children]].

## The principal's view

At staff-plus and principal level, cron represents a deliberate trade-off between zero-dependency ubiquity and operational opacity.
Cron is appropriate for simple, host-local housekeeping chores where failure does not imperil business continuity: rotating local scratch files, cleaning temporary directories, or running simple periodic health probes.
Its simplicity is its primary architectural feature; it requires no external database, executes without network overhead, and exists on virtually every Unix server since Version 7 Unix, whose crontab format Debian crontab(5) still calls "the V7 standard".

However, cron is an anti-pattern for modern production service architectures.
It provides no native mechanism for tracking execution history, no structured JSON telemetry, no dead-man alerting, and no automatic retry with exponential backoff.
When a cron job hangs, subsequent invocations pile up unless guarded by external locking, rapidly cascading into resource exhaustion outages.
Furthermore, because crontabs silently swallow exit codes when jobs produce no standard output, silent failures persist undetected for weeks.

For single-node Linux infrastructure, principal engineers mandate [[systemd-Timers]] over cron.
Systemd timers execute jobs in isolated cgroups with memory and CPU constraints, log stdout and stderr directly to `journald` with structured timestamps, support sub-second accuracy, provide `Persistent=true` to execute missed runs after downtime, and support `RandomizedDelaySec` to prevent thundering herds across server fleets.
On macOS systems, [[launchd]] is the mandated native scheduler, integrating directly with Darwin process management.
For multi-node distributed systems, scheduling must move entirely outside the operating system into distributed orchestrators such as Kubernetes CronJobs, Temporal, or Apache Airflow, where distributed state locks, execution history, and alerting are foundational primitives.

## Interview questions

> [!question] L5: Why does a shell command run successfully when executed interactively in a terminal, but fail with `command not found` when run via crontab?
>
> > [!success]- Answer
> > Cron executes commands within a non-interactive shell using a stripped environment where `PATH` defaults to `/usr/bin:/bin` on Debian (`_PATH_DEFPATH`) and `/usr/bin:/bin:/usr/sbin:/sbin` on Cronie (`_PATH_STDPATH`).
> > Interactive startup files such as `~/.bashrc`, `~/.zshrc`, or `/etc/profile` are never loaded, so custom path modifications are absent.
> > Utilities installed in `/usr/local/bin`, `/opt/bin`, or user directories cannot be resolved by the shell.
> > The fix requires defining an explicit `PATH` at the top of the crontab or specifying absolute paths for all executed binaries.
> >
> > Follow-up: If you set `PATH=$PATH:/opt/bin` in the crontab header, what will cron do?

> [!question] L6: Predict the output and explain the exact execution behavior of the following crontab command line: `* * * * * echo $(date +%Y%m%d) >> /tmp/cron.log`.
>
> > [!success]- Answer
> > The command fails or logs an error because cron interprets the first unescaped percent sign `%` as the end of the shell command.
> > Cron splits the line into two components: the command string `echo $(date +` and standard input data `Y%m%d) >> /tmp/cron.log`.
> > The shell receives `echo $(date +`, an unterminated command substitution, so it reports a syntax error and runs nothing; neither `date` nor the redirection ever executes.
> > Because the command failed and the redirection was severed, the shell's error output is captured and mailed to the crontab owner (lab test 20 asserts the nonzero status).
> > The fix requires escaping the percent character as `date +\%Y\%m\%d`.
> >
> > Follow-up: Why did Paul Vixie implement percent-sign translation into cron rather than passing the entire string to the shell?

> [!question] L6: You configure a crontab entry as `*/20 * * * * /usr/local/bin/sync.sh`.
> At what precise minutes past the hour will this job execute?
>
> > [!success]- Answer
> > The job executes at minutes 0, 20, and 40 past each hour.
> > The step operator `/` evaluates against the absolute numeric bounds of the minute field (`0-59`), stepping in increments of 20 starting from 0.
> > The schedule resets at the top of each hour, and because 20 divides 60 with no remainder, the gap from minute 40 to the next minute 0 is also 20 minutes.
> > The time interval between executions is therefore uniformly 20 minutes across hour boundaries.
> >
> > Follow-up: If the schedule were changed to `*/35 * * * *`, what would the execution intervals be?

> [!question] L6: Debug this crontab entry that failed to run during an incident: An engineer created `/etc/cron.d/db-backup.sh` on an Ubuntu production server with correct permissions (`0644`) and root ownership, but the job never executed.
>
> > [!success]- Answer
> > Debian and Ubuntu cron parse `/etc/cron.d/` files using `run-parts` naming conventions, which reject filenames containing dots `.`.
> > The extension `.sh` in `db-backup.sh` causes the cron daemon to skip the file (Debian cron(8): "any file containing dots will be ignored").
> > Furthermore, system crontab files in `/etc/cron.d/` require a sixth field specifying the username under which the command executes.
> > If the file omitted the user field and used standard five-field user syntax, it would fail to parse even if renamed.
> > The fix is to rename the file to `/etc/cron.d/db-backup` and ensure the line contains the username field.
> >
> > Follow-up: How can an administrator verify whether Debian cron is recognizing a file in `/etc/cron.d/`?

> [!question] L7: Explain how Vixie cron and Cronie handle system clock adjustments, specifically contrasting a 2-minute clock skew against a 2-hour Daylight Saving Time forward shift.
>
> > [!success]- Answer
> > Cron classifies clock discrepancies by comparing current wall-clock time against an internal virtual clock timestamp.
> > For small positive discrepancies between 2 and 5 minutes, cron iterates sequentially through each missed virtual minute, executing all matching jobs until the virtual clock catches up.
> > For medium positive discrepancies between 6 and 180 minutes, characteristic of a springtime DST shift, cron runs wildcard jobs once for the current minute, and then executes fixed-time jobs for each missed minute.
> > This ensures scheduled batch jobs that fell within the skipped hour are not permanently omitted.
> > Discrepancies exceeding 180 minutes are classified as large jumps, causing cron to synchronize virtual time directly to wall-clock time without backfilling.
> >
> > Follow-up: How does cron handle an autumn DST shift where the clock steps backward by one hour?

> [!question] L7: An engineer writes a cron job scheduled every minute that performs database compaction.
> Under high load, compaction takes 90 seconds.
> Explain the failure mode and design a production-grade mitigation using Unix primitives.
>
> > [!success]- Answer
> > Because cron spawns jobs asynchronously every 60 seconds without checking whether prior instances are running, jobs will overlap.
> > At second 60, instance two spawns while instance one is holding database locks, causing instance two to block or compete for resources.
> > Successive instances spawn every minute, leading to an arithmetic pileup of processes, connection exhaustion, and eventually the kernel OOM killer terminating processes.
> > The standard Unix remediation is to wrap the execution in a non-blocking flock: `* * * * * /usr/bin/flock -n /var/run/compact.lock /usr/local/bin/compact.sh`.
> > If an earlier instance holds the lock descriptor, subsequent invocations exit immediately with status 1 without queueing.
> >
> > Follow-up: What happens to the flock file descriptor if the compaction script crashes or is terminated by `SIGKILL`?

> [!question] L7: Walk through the exact system call sequence executed by the cron daemon between waking up on a minute boundary and the target application binary executing `main()`.
>
> > [!success]- Answer
> > The daemon awakens from `sleep()` or `nanosleep()` and calls `stat()` or reads `inotify` events to verify spool freshness.
> > When a schedule matches, the daemon calls `fork()` to create a supervisor process, allowing the parent to loop back to `sleep()`.
> > In Cronie the supervisor calls `setgid()` and `initgroups()` (via `cron_set_job_security_context()`), then calls `pipe()` twice to establish standard input and output channels.
> > The supervisor calls `fork()` a second time to spawn the worker process.
> > The worker calls `setreuid()` to drop to the target user and `chdir()` into the job's `HOME` (`cron_change_user_permanently()`).
> > The worker calls `setsid()` to create a new session, followed by `dup2()` to map pipes to descriptors 0, 1, and 2.
> > The worker closes every descriptor above 2, walking `/proc/self/fd` when available and otherwise looping up to `MAX_CLOSE_FD` (10,000).
> > Finally, the worker executes `execle()` to invoke `$SHELL -c "command"` (default `/bin/sh`), which parses the string and executes `execve()` for the target binary.
> >
> > Follow-up: Why does the supervisor process execute a third `fork()` if the command contains an unescaped percent sign?

> [!question] L7: How does cron's security model prevent unprivileged users from leveraging `/usr/bin/crontab` or spool files to achieve arbitrary root file writes or privilege escalation?
>
> > [!success]- Answer
> > On Debian-family systems the crontab binary is installed setgid `crontab` rather than setuid `root`, restricting process rights to the spool directory `/var/spool/cron/crontabs`.
> > The daemon verifies spool file integrity using `check_open()` before parsing, requiring that files are regular files (`S_ISREG`) and not symlinks or FIFOs.
> > The hardlink count is strictly verified as `st_nlink == 1` to prevent hardlink spoofing attacks across user boundaries.
> > File permissions must match the strict octal mask `(mode & 07533) == 0400`, rejecting any file with group/world write permissions or setuid bits.
> > File ownership (`st_uid`) must match the crontab user's UID or root.
> > When jobs execute, the supervisor sets the job's groups and the worker drops to the user via `setreuid()` before calling `execle()`, and the job environment is built from scratch rather than inherited, which keeps the daemon's variables (such as `LD_PRELOAD`) out of the job.
> >
> > Follow-up: What vulnerability pattern was exposed in Debian cron CVE-2017-9525 regarding maintainer scripts?

## Related

Prerequisites: [[Graceful-Shutdown]]

Next: [[systemd-Timers]]

See also: [[Background-Jobs-and-wait]], [[Bounded-Job-Pools]], [[Signal-Propagation-to-Children]], [[Overlap-Prevention-and-Missed-Runs]], [[launchd]], [[Output-Interleaving-and-Append-Atomicity]]

## Further reading

- IEEE Std 1003.1-2024 (POSIX.1-2024) XCU crontab: The formal specification of the crontab utility, environment expectations, and command syntax.
- Paul Vixie, Vixie Cron Original Implementation and Comments (1988-1994): Source commentary documenting the dual-fork architecture, mail piping, and percent-sign mechanics.
- Cronie Git Repository (Fedora / Red Hat): Modern upstream source maintaining Linux PAM integration, inotify spool tracking, and security auditing.
- Debian Cron Source Package (salsa.debian.org/debian/cron): Documentation of Debian-specific features including `/etc/cron.d/` run-parts naming rules and `MAX_TAB_LINES` DoS mitigations.
- OpenBSD Manual Page crontab(5): Documentation of BSD extensions including the `-n` error mailer flag, `-s` singleton execution lock, and random step operator `~`.
- National Vulnerability Database (CVE-2017-9525, CVE-2019-9704, CVE-2019-9705, CVE-2019-9706): Primary vulnerability analyses of spool permission symlink attacks, unchecked memory allocation crashes, and denial-of-service memory exhaustion.
