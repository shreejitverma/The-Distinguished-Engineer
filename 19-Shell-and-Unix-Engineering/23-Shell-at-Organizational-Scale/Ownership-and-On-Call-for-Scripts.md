---
type: playbook
track: [sde, distinguished]
level:
status: solid
last_reviewed:
sources:
  - "https://pubs.opengroup.org/onlinepubs/9799919799/utilities/crontab.html"
  - "https://pubs.opengroup.org/onlinepubs/9799919799/utilities/V3_chap02.html"
  - "https://pubs.opengroup.org/onlinepubs/9799919799/utilities/test.html"
  - "https://pubs.opengroup.org/onlinepubs/9799919799/utilities/date.html"
  - "https://pubs.opengroup.org/onlinepubs/9799919799/utilities/logger.html"
  - "https://pubs.opengroup.org/onlinepubs/9799919799/utilities/mkdir.html"
  - "https://pubs.opengroup.org/onlinepubs/9799919799/functions/mkdir.html"
  - "https://pubs.opengroup.org/onlinepubs/9799919799/functions/write.html"
  - "https://pubs.opengroup.org/onlinepubs/9799919799/functions/strftime.html"
  - "https://raw.githubusercontent.com/cronie-crond/cronie/master/man/crontab.5"
  - "https://raw.githubusercontent.com/cronie-crond/cronie/master/src/do_command.c"
  - "https://raw.githubusercontent.com/cronie-crond/cronie/master/src/entry.c"
  - "https://man.freebsd.org/cgi/man.cgi?query=crontab&sektion=5&format=html"
  - "https://www.freedesktop.org/software/systemd/man/latest/systemd.unit.html"
  - "https://man7.org/linux/man-pages/man1/timeout.1.html"
  - "https://about.gitlab.com/blog/2017/02/10/postmortem-of-database-outage-of-january-31/"
  - "https://sre.google/sre-book/being-on-call/"
  - "https://sre.google/sre-book/monitoring-distributed-systems/"
  - "https://docs.github.com/en/repositories/managing-your-repositorys-settings-and-features/customizing-your-repository/about-code-owners"
  - "https://healthchecks.io/docs/configuring_checks/"
  - "https://pubs.opengroup.org/onlinepubs/9799919799/utilities/tr.html"
  - "https://pubs.opengroup.org/onlinepubs/9799919799/utilities/mv.html"
  - "https://pubs.opengroup.org/onlinepubs/9799919799/functions/rename.html"
  - "https://pubs.opengroup.org/onlinepubs/9799919799/functions/wait.html"
  - "https://raw.githubusercontent.com/coreutils/coreutils/master/doc/coreutils.texi"
  - "https://busybox.net/downloads/BusyBox.html"
  - "https://raw.githubusercontent.com/mirror/busybox/master/coreutils/tr.c"
  - "https://raw.githubusercontent.com/mirror/busybox/master/coreutils/date.c"
  - "https://uutils.org/coreutils/docs/utils/date.html"
  - "https://uutils.org/coreutils/docs/utils/mkdir.html"
  - "https://uutils.org/coreutils/docs/utils/mv.html"
  - "https://raw.githubusercontent.com/uutils/coreutils/main/src/uu/tr/src/tr.rs"
  - "https://magicant.github.io/yash/doc/exec.html"
  - "https://raw.githubusercontent.com/ksh93/ksh/v1.0.10/src/cmd/ksh93/sh.1"
  - "https://raw.githubusercontent.com/ksh93/ksh/v1.0.10/src/cmd/ksh93/tests/signal.sh"
  - "https://sources.debian.org/data/main/p/posh/0.14.1/main.c"
  - "https://zsh.sourceforge.io/Doc/Release/Parameters.html"
  - "https://docs.pagerduty.com/incident-management/schedules/escalation-policies"
  - "https://prometheus.io/docs/practices/alerting/"
  - "https://sre.google/workbook/data-processing/"
  - "https://sre.google/workbook/on-call/"
  - "https://sre.google/workbook/incident-response/"
---

# Ownership and On Call for Scripts

> [!summary] Claim
> A script is owned when a machine can find its current team, actionable failures and missed successes reach a human who can respond, and the team has to renew that responsibility.

Part of [Shell at Organizational Scale](README.md) in [Shell and Unix Engineering](../README.md).

## TL;DR

- Mechanism: a header declares the owner id and run policy, a registry maps the id to a page target, a wrapper spools events, and an independent checker detects missing successes.
- Rule: resolve the owner when the wrapper starts, route unresolved ownership to a staffed fallback, and use `review-by` to require re-attestation.
- Trap: cronie and FreeBSD cron base mail on output, with `-n` suppressing mail on success, so a silent failure can go unnoticed just as GitLab's rejected backup failure emails did in 2017.
- Portability fact: POSIX allows shell signal status encodings above 128, including 256+N in ksh93 and 384+N in yash, and its `mkdir` primitive lets the wrapper lock without a `flock` command.
- When not to use it: a job with retries, a state machine, or an SLO that a team already carries belongs in a real scheduler or service, where the platform supplies ownership, alerting, and freshness.

## Mental model

```mermaid
flowchart LR
  H["Script header<br/>owner id, severity, runbook,<br/>max-age, page-after, review-by"] --> L["lint in CI"]
  R["Registry<br/>owner id to page target,<br/>status active or disbanded"] --> L
  H --> W["run wrapper<br/>lock, run, classify,<br/>count, dedupe"]
  R --> W
  W --> S["State directory<br/>last_success, failures,<br/>log, alerted flag"]
  W --> A["alerts.log spool<br/>PAGE, TICKET, RESOLVED"]
  W -. "owner missing, unknown<br/>or disbanded" .-> F["_fallback row<br/>always staffed"]
  F --> A
  A --> P["pager or ticket queue"]
  S --> C["check on another host<br/>age beyond max-age"]
  C --> P
```

The header and the registry meet in two places.
In CI, `lint` joins them and fails the change when a script names an owner that is unknown, disbanded, or whose `review-by` date has passed, which is where decay is caught before it matters.
At run time, the wrapper joins them again, because the registry changes faster than scripts do: the rotation behind a team id can change without touching any script.
The wrapper records each completed child run and normally produces one alert when the threshold is reached and one recovery event when the child succeeds again.
The dashed arrow is the safety net: a script nobody owns still produces an alert, and it lands on the team that owns the estate, which is the pressure that gets the script assigned or deleted.
The last arrow is the one that matters most: the checker lives outside the host that runs the job, because a dead scheduler or a dead host produces no failure at all, only a success that stops arriving.

## How it works

### What ownership has to mean in operational terms

Ownership is three answerable questions at 03:00: who is told, how soon, and what do they do first.
A header comment such as `# maintainer: dana` answers none of them, and it decays on a schedule set by staff turnover rather than by anything the script does.
GitHub's own CODEOWNERS shows the failure shape: if a line names a user or team that does not exist or lacks write access, "a code owner will not be assigned", and a line with invalid syntax "will be skipped"; the errors are highlighted only when someone opens the CODEOWNERS file or queries the API, not in the pull request that loses its reviewer (GitHub Docs, About code owners, as of 2026-11).
Ownership data therefore needs a validator that runs on every change and on a clock, not only at the time someone writes it.

The lab splits the data by how fast it changes.
The script carries the stable part, an owner id such as `payments`, because moving a script between teams is a deliberate edit that review should see.
A registry file carries the mutable part, the page target and ticket queue behind that id and whether the team is `active` or `disbanded`, so rotation and team changes need no edit to each script.
The registry needs its own owner because an edit can redirect every page (GitHub recommends putting an owner on the CODEOWNERS file itself).
The lab checks that an active row has both routing tokens and uses the first matching row, so publish a registry with unique ids and replace the file atomically to keep readers away from partial updates.
Validate the live escalation schedule as well as the registry syntax, since an `active` row can still point at a service with a coverage gap.

Use a stable deployment id for state and incidents, such as `prod-us-east-ledger-export` for one scheduled instance with one completion contract.
Two invocations of the same source file with different tenants, credentials, or deadlines may need separate stamps and response paths.
Validate uniqueness after sanitization because `a b` and `a?b` both become `a_b`, and carry the id across a shell-to-service migration so the alert history and downstream SLO keep their meaning.

The owner is accountable for the job's effects, credentials, and recovery procedure, while the on-call rotation supplies the current responder and a secondary escalation.
A page needs the deployment id, expected and observed outcome, last known good run, a log or trace reference, and a first action the receiver has permission to take.
The runbook should specify how to verify impact, whether replay is idempotent, which inputs or checkpoints a replay will use, and how to verify recovery from the consumer's side.
For a ledger export, that means checking the destination partition and its cutoff before rerunning, since the original attempt could have committed just before reporting failure.

### The header grammar and why it is parsed without a fork

`owned.sh` reads the comment block that directly follows the shebang and stops at the first line that is not a comment.
Only lines of the form `# key: value` with a lowercase key of letters and `-` count; a comment such as `# Note: this runs nightly` has an uppercase key and is prose.
A lowercase prefix that is not a known key, such as `# owener: payments`, is reported as `unknown-key`, because the alternative is silently dropping the owner.
A repeated key is `duplicate-key` rather than last-one-wins, because the two readers of the header (a human and the parser) must not disagree about which line counts.

The parser is a `while IFS= read -r rh_line || [ -n "$rh_line" ]` loop over one open file with `case` pattern matching and parameter expansion, so it forks nothing per line and never evaluates header text as code.
The `|| [ -n "$rh_line" ]` clause keeps a last line that has no trailing newline.
Carriage returns are stripped and reported once as `crlf`, because a CRLF shebang line names the interpreter `/bin/sh` followed by a carriage return, and `execve` cannot find that file (observed here under zsh 5.9.2 on macOS: `./dos.sh: bad interpreter: /bin/sh^M: no such file or directory`, status 127).
Key and owner characters are listed explicitly, `abcdefghijklmnopqrstuvwxyz-`, rather than written as the range `a-z`, so the lab does not depend on how any implementation orders a bracket range in a non-POSIX locale.

### What cron does with a failure

POSIX specifies one behavior: if the entry does not redirect standard output and standard error, "any generated output or errors shall be mailed, via an implementation-defined method, to the user" (POSIX.1-2024 XCU crontab).
Nothing in that text mentions exit status, `MAILTO`, or delivery failure.
cronie documents `MAILTO`: if defined and non-empty, mail goes to that address; if defined but empty (`MAILTO=""`), "no mail is sent"; otherwise mail goes to the owner of the crontab (cronie `man/crontab.5`, as of 2026-11).
The implementation shows how little cron looks at.
In `child_process()` the supervising process reads the job's combined output from a pipe with a single `getc(in)`, and only `if (ch != EOF)` does it resolve the recipient, open the mail command with `cron_popen`, and send anything (cronie `src/do_command.c`, `child_process`).
A job that exits non-zero without printing a byte therefore produces no mail at all.
The only status-dependent path in that function is the entry flag `MAIL_WHEN_ERR`, which waits for the job with `waitpid` and aborts the mail pipe when the job exited with `EXIT_SUCCESS`; the flag is set by a leading `-n` on the command field, which cronie parses in `load_entry()` (`src/entry.c`) although its `crontab(5)` does not document it, and FreeBSD documents the same syntax, as in `* * * * * -n ping -c 1 freebsd.org`, with "No mail is sent after a successful run" (FreeBSD `crontab(5)`, as of 2026-11).
Because cronie checks `MAIL_WHEN_ERR` only inside the `ch != EOF` branch, `-n` narrows mail to failures that printed something; a failure that prints nothing still sends no mail.
When the local mail command itself fails, cronie logs a `MAIL` line ("mailed %d byte%s of output but got status 0x%04x") and nothing else.
A rejection by the recipient's mail server happens after the local mail system accepted the message, so it never reaches cron at all.

This is the whole design failure that the wrapper inverts.
Cron's contract is "noise on stdout becomes mail", so a healthy job that prints a progress line mails every run and teaches its recipient to filter, while a broken job that prints nothing is invisible.
The wrapper's contract is the opposite: silent on success, one line on stderr on failure, and a durable spool record decided by status and policy, independent of whether any output exists.

A systemd unit can use `OnFailure=` to activate a handler when it enters the failed state (systemd.unit(5), as of 2026-11).
A missed timer or a job that exits successfully with empty output needs an independent check of the expected result (see [[systemd-Timers]]).

### The run wrapper, step by step

1. Require a readable registry, a state directory, and an active `_fallback` row with both routes configured.
   The lab tests "a missing, inactive or incomplete fallback refuses to run anything" and "lint checks the registry itself: a missing _fallback row and a malformed row" cover the runtime and lint paths.
2. Read the header and resolve the owner.
   A missing, unknown, or inactive owner routes failures to `_fallback` with `reason=no-owner`, `unknown-owner`, or `inactive-owner` respectively, while the script still runs.
   The test "an incomplete active owner routes to the staffed fallback" covers an active row with a missing destination, which produces `reason=invalid-owner-route`.
3. Refuse a script that is not an executable file with status 126 and alert `cannot-exec`; a bare name such as `job.sh` is rewritten to `./job.sh`, so `execve` never searches `PATH` for it (an absolute or relative path is used as given).
4. Take the lock with `mkdir "$STATE/$NAME.lock"`.
   `mkdir()` creates the directory atomically and reports `[EEXIST]` if the path is already taken (POSIX.1-2024 XSH mkdir), so two concurrent wrappers cannot both acquire the same local lock.
   [[Locking-and-Stale-Locks]] covers where that guarantee weakens and how to break a stale lock.
   When the directory exists, a recorded lock age at or below `max-age` causes a skip with status 125, while an older lock emits a `stuck-lock` alert through the resolved route.
   An unusable `max-age` also emits a `stuck-lock` alert.
   There is a race between creating the directory and writing `started`, so a contending wrapper skips when the timestamp is unavailable and a valid threshold exists.
   If the holder dies in that window, the independent freshness check covers the resulting permanent skip.
   A start stamp write failure in the holder exits 125 before the child starts, as asserted by "a start stamp write failure refuses the run and releases the lock".
5. Redirect standard input from `/dev/null`, standard output and error into `NAME.log`, and run the script by path.
   The shell waits for the child and reports 127 for a command it cannot find, 126 for one it cannot execute, or the low eight bits of a normal process exit under POSIX.1-2024 XCU 2.8.2.
   For signal death POSIX requires a shell status above 128 and permits values above 255, so the lab subtracts 128 until the value fits in eight bits.
   This maps `SIGKILL` to 137 for the lab's asserted shell encodings, including 265 in ksh93 and 393 in yash (yash manual, Command execution).
   The macOS ksh93u+ treats `exit 265` as a request to terminate by `SIGKILL`, matching POSIX.1-2024 XCU exit for a value above 256 that encodes a valid signal.
   ksh93u+m 1.0.10 retains 265 for a child's `SIGKILL` but truncates an explicit `exit 265` to 9, as its `exit` manual and `tests/signal.sh` attest.
6. On status 0, write the epoch to `NAME.last_success.tmp.PID` and replace the prior regular stamp with `mv -f` in the same directory.
   The same-filesystem `rename()` keeps an existing destination visible as either the old or new file (POSIX.1-2024 XCU mv and XSH rename, and [[Atomic-Writes]]).
   Delete the failure counter and, if an alert is open, append `RESOLVED` and clear the flag.
7. On a non-zero status, classify it as `signal` above 128 or `failed` otherwise, increment the decimal counter, print to stderr, and append an alert at `page-after`.
   The `NAME.alerted` flag suppresses repeat `PAGE` or `TICKET` events across completed wrapper runs until a successful run spools `RESOLVED`.
8. Release the lock in an `EXIT` trap.
   The trap never runs after `SIGKILL`, and after an untrapped `SIGTERM` it runs in bash 3.2.57, bash 5.3.15, and ksh93u+ but not in dash 0.5.13.5 or native zsh 5.9.2 (measured here with a script file holding `trap "echo ran" EXIT; kill -TERM $$`; bash 3.2.57 skips the trap when the same two commands are passed with `-c` and `kill` is the last command, so a probe must use the form the wrapper really runs), so a leaked lock is a normal event and the stuck-lock path in step 4 is what keeps it from becoming a permanent silent skip (see [[Cleanup-Traps-and-Re-Raising-Signals]]).

The spool append uses `printf` with `>>`, which opens the file with `O_APPEND`.
POSIX guarantees append positioning for each `write()`, and a shell `printf` can make multiple writes, so a production writer that needs complete records must preserve record boundaries explicitly (POSIX.1-2024 XSH write and [[Output-Interleaving-and-Append-Atomicity]]).
An append failure prints the alert and "the alert was NOT delivered" to stderr and returns 125.
A successful append still only records a local event, and a consumer must deliver it to the pager or ticket queue.
Appending and updating `NAME.alerted` are separate operations, so a crash between them can lead to a duplicate alert or recovery on the next run.
Use a persisted incident key for replay, cursor commits after downstream acceptance, and deduplication at the receiver.
Recovery should close the original incident by key, including after a route changes, while the lab's `RESOLVED` row carries only the route looked up for the current run.
Monitor the age of the oldest unsent event and periodically inject an event that proves receipt through the same delivery path, with test traffic routed to a test receiver (Prometheus alerting practices, Metamonitoring).
Receipt and acknowledgement are separate: set an acknowledgement deadline with enough time left for the secondary responder to mitigate, as in PagerDuty's escalation policy model (as of 2026-11).

The wrapper's own statuses follow the precedent of GNU `timeout`, which reserves 124 for a timeout, 125 for its own failure, 126 for "found but cannot be invoked", 127 for "cannot be found", and 137 for a KILL (`timeout(1)`, coreutils 9.11).
Using 125 and 126 for the wrapper means a script that wants to be distinguishable from its supervisor must keep its own codes at 1 to 123 (see [[Exit-Code-Contracts]]).

### The dead-man's switch

A failure policy only sees runs that happen.
The failures that cause real incidents are the runs that did not: the crontab line was deleted, the host was rebuilt without it, the scheduler stopped, the wrapper itself broke.
`check` compares the current time with the epoch in `NAME.last_success` and reports `OK` while the age is at most `max-age`, `STALE` one second later, `NEVER` when no stamp exists, and `SKEW` when the stamp is in the future, because a negative age would otherwise read as fresh.
Healthchecks.io models the same idea as a "Period" (the expected time between pings) plus a "Grace Time" (the additional time to wait before alerting), and `max-age` is their sum (Healthchecks.io docs, Configuring checks, as of 2026-11).

The lab stores the stamp as an epoch inside the file, not as the file's modification time.
POSIX.1-2024 can compare modification times (`test` has `-nt` and `-ot`, XCU test), but an mtime is changed by a restore from backup, a `touch`, or an `rsync`, so a stamp that is copied to another host can turn fresh or stale without a run having happened.
An epoch in the content survives copying and lets a test inject the clock.
The stamp uses `date +%s`, specified by POSIX.1-2024 XCU date and XSH strftime.
The lab's test "a successful run replaces the prior success stamp with an epoch from the real clock" exercises the real clock path and replacement of an existing stamp.

The checker must run in a different failure domain from the job.
If it reads a local file on the host that died, nothing is left to report the death, so production deployments either copy the stamp to a monitor or invert the direction and have the job push a heartbeat to an external service that alerts on its absence.
The receiving monitor can timestamp arrival on its own clock, while the job includes the completed data interval so the monitor can reject a replayed heartbeat for older work.
Start the expected schedule at deployment, and give a newly registered job its first deadline before treating `NEVER` as an incident.
For a job with downstream effects, send success after the output is committed and observable, and check output age or completeness independently if status zero can coexist with missing work (Google SRE Workbook, Data Processing Pipelines).
If both execution failure and freshness breach require the same responder to take the same action, correlate them on the deployment id and include both signals in one incident.

### Choosing the numbers that drive alerting

`max-age` measures time since the last success, and a starting estimate is the longest normal schedule gap plus a high-percentile runtime and the tolerated scheduling or transport delay.
The lab's `90000` is a 24-hour interval plus one hour, and that hour would have to cover the extra delay over the previous completion time.
For a customer cutoff, work backwards from the deadline by the time needed to diagnose and recover, then check the expected data interval at that time.
A daily job that last succeeded yesterday can still be inside its age budget at 08:00 while today's promised file is already late.
Set the consecutive-failure threshold `page-after` to 1 if the first failed attempt calls for immediate intervention, or higher if there is time for another attempt without risking the deadline.
For daily attempts, a threshold of 2 means the second failure arrives roughly 24 hours after the first, and there is no status-based alert at all if the second attempt never starts.
The lab reuses `max-age` for stuck locks, but production jobs generally need separate bounds for run duration, time since success, and acknowledgement or escalation.
The budget behind these choices is human, and Google's SRE book states it in numbers: no more than 25% of an SRE's time on call, a rotation that needs at least eight engineers for a single-site 24/7 primary-and-secondary schedule, and a ceiling of two incidents per 12-hour shift because an incident costs about six hours of analysis, remediation, and follow-up (SRE book, Being On-Call, as of 2026-11).
Its monitoring chapter adds the filter that decides whether something is a page at all: "Every page should be actionable", and "If a page merely merits a robotic response, it shouldn't be a page" (SRE book, Monitoring Distributed Systems).
A script that pages weekly is therefore not a monitoring problem; it is a defect to fix, automate away, or delete.

### Lifecycle: who owns it on day 1, day 400, and day of deprecation

- Creation requires a team that accepts the deployment, permissions to act, a tested runbook, and a page delivered through the configured route.
  Enforce the header and registry checks in required CI, and start the external monitor as part of scheduler deployment.
- Renewal requires a team to re-attest the route, dependencies, and replay procedure by `review-by`.
  Schedule lint centrally so dates expire even in repositories with no commits, and route overdue reviews as ownership work.
- Handoff moves the deployment and its open incidents, recent failure context, credentials, and recovery authority together.
  Keep the old route available until the receiver acknowledges a synthetic page on the new route and accepts any still-open incident (Google SRE Workbook, On-Call, for shift handoff practice).
- When a team is disbanded, flip its registry row to `disbanded` so lint identifies its deployments and future threshold alerts go to the staffed fallback.
  Give every fallback assignment a named coordinator and a decision deadline, because the platform rotation may lack the authority to repair the underlying data.
- Deprecation requires confirming downstream consumers, stopping the schedule and retiring the monitor together, closing open incidents, and revoking the job's credentials.
  Keep logs and run state for the retention period that applies to the job.
  The inventory and ranking are in [[Shell-Estate-Inventory-and-Risk-Ranking]], and the lint rollout is in [[Org-Shell-Standards-and-Lint-Rollout]].

Keep the deployment id, scheduled slot, attempt result, and acknowledgement and recovery times in an incident timeline so the review can reconstruct where detection or handoff failed (Google SRE Workbook, Incident Response).

CODEOWNERS answers a different question, who must review a change, and the two should agree: GitHub requests review from the last matching pattern, searches `.github/`, the root, then `docs/` and uses the first file it finds, ignores invalid lines, and refuses to load a file over 3 MB (GitHub Docs, About code owners).
The header answers who is paged when it runs, and a cross-check between the two is a natural extension that the lab does not implement.

## Numbers and limits

| Quantity | Value | Source or lab |
| --- | --- | --- |
| Exit status for "command not found" and "found but not executable" | 127 and 126 | POSIX.1-2024 XCU 2.8.2 |
| Exit status range a process can report | low 8 bits, 0 to 255 | POSIX.1-2024 XCU 2.8.2 (the note on `_Exit` values modulo 256) |
| Shell status for a process killed by `SIGKILL` | 137 in bash, dash and zsh, 265 in ksh93, and 393 in yash | Host observations for bash, dash, zsh and ksh93u+ (2026-11), ksh93u+m 1.0.10 and yash manuals |
| GNU `timeout` reserved statuses | 124 timed out, 125 own failure, 126 cannot invoke, 127 not found, 137 KILL | `timeout(1)`, GNU coreutils 9.11 (April 2026), man7.org rendering of 2026-09-09 |
| Prerequisite for cron mail | At least one output byte, with successful runs suppressed when the entry uses `-n` | cronie `src/do_command.c`, `child_process` (as of 2026-11) |
| Recipient when `MAILTO` is unset, set, and set but empty | crontab owner, that address, nobody | cronie `crontab(5)` (as of 2026-11) |
| Time on call per SRE, and incidents per 12-hour shift | at most 25%, at most 2 (about 6 hours each) | Google SRE book, Being On-Call (as of 2026-11) |
| Minimum single-site 24/7 rotation with primary and secondary | 8 engineers | Google SRE book, Being On-Call (as of 2026-11) |
| CODEOWNERS file size limit and lookup order | 3 MB; `.github/`, root, `docs/` | GitHub Docs, About code owners (as of 2026-11) |
| State files per script | 6: `.lock/`, `.log`, `.last_start`, `.last_success`, `.failures`, `.alerted` (plus the shared `alerts.log`) | lab `owned.sh` |
| Date validation | month 01 to 12 and day 01 to 31 only, so `2026-02-31` is accepted | lab `owned.sh` `date_num` |
| Lab coverage and captured run | 48 test cases, with the worked example captured under macOS `/bin/sh` | `owned.bats`, filtered run of "the ownership worked example" (2026-11) |

## Portability

The script targets POSIX `sh`, and the captured worked example uses macOS `/bin/sh`.
The table identifies source-backed differences and observations from the earlier host version of the lab.

| Shell or utility | Result | Evidence |
| --- | --- | --- |
| POSIX sh | A signal-derived status is above 128 and may exceed 255 | POSIX.1-2024 XCU 2.8.2 |
| macOS `/bin/sh` (bash 3.2.57) | Lint, three failures, recovery, and freshness output match the worked example | "the ownership worked example" (2026-11) |
| bash 5.3.15 and macOS `/bin/bash` 3.2.57 | The shell reports 137 for a child killed by `SIGKILL` | Earlier host measurements (2026-11) |
| zsh 5.9.2, native and `--emulate sh` | Both reported 137 for a child killed by `SIGKILL`, and the wrapper uses `child_rc` to avoid the native alias `status` | Earlier host measurements and zsh manual, Parameters |
| dash 0.5.13.5 | Arithmetic on `08` aborts, so the wrapper normalizes decimal counters before adding one | Earlier host observation (2026-11) and test "a failure counter that holds a leading-zero number does not abort the wrapper" |
| ksh93u+ 2012-08-01 and ksh93u+m 1.0.10 | Both encode a child killed by signal N as 256+N, but explicit `exit 265` differs as described above | macOS ksh93u+ observation and ksh93u+m manual and upstream test |
| yash | Encodes a child killed by signal N as 384+N | yash manual, Command execution |
| posh 0.14.1 | Imports `IFS` from the environment, so the wrapper resets it | posh `main.c` and test "an IFS inherited from the environment does not change how the registry is parsed" |
| mksh and BusyBox ash | The raw `SIGKILL` status asserted by the lab is 137 | Test "the shell reports a signal death as 128+N, 256+N or 384+N; this is why owned.sh normalises" |
| macOS base utilities | On the measured host `flock` was absent, `timeout` came from Homebrew, and `wc -l` padded its count before the test stripped spaces | Earlier host observations (2026-11) |
| `date +%s`, `tr -s`, `mkdir`, `mv -f` | The interfaces are specified by POSIX.1-2024 and documented by GNU and uutils, and BusyBox documents the applets and uses the platform `strftime()` for `+FORMAT` | POSIX XCU date, tr, mkdir and mv, XSH strftime, GNU Coreutils manual, BusyBox applet docs and `coreutils/date.c`, and uutils docs and `tr.rs` (as of 2026-11) |
| `tr -c 'A-Za-z0-9._-' '_'` | A one-character replacement relies on implementation padding, so the wrapper maps unsafe name characters to underscores using shell patterns | POSIX.1-2024 XCU tr leaves a short second set unspecified, and BusyBox `coreutils/tr.c` pads the short set but does not implement the POSIX repetition expression |
| cron implementations | POSIX specifies output-to-mail only; `MAILTO` and the leading `-n` command option are cronie and FreeBSD extensions with the same syntax | POSIX.1-2024 XCU crontab, cronie `crontab(5)` and `src/entry.c` `load_entry()`, FreeBSD `crontab(5)` |

## Worked example

Lab: [lab](../labs/23-ownership-and-on-call-for-scripts/)

The lab is `owned.sh`, a POSIX `sh` tool with four subcommands (`show`, `lint`, `run`, `check`), and `owned.bats` with 48 tests.
The tests build fixtures under `$BATS_TEST_TMPDIR` and default to a fixed clock of `OWNED_NOW=1700000000`, with real-clock tests using the wall time.

The contract a script carries, written directly after the shebang (this is the fixture used by the tests):

```sh
#!/bin/sh
# owner: payments
# severity: page
# runbook: https://runbooks.example.com/ledger-export
# max-age: 90000
# page-after: 2
# review-by: 2027-06-30

echo "exporting"; exit 3
```

The registry, one row per owner id:

```text
# team status page-target ticket-target
_fallback active platform-oncall platform-queue
payments active payments-oncall payments-queue
legacy disbanded - -
```

Simplified excerpt of the failure path in `owned.sh`:

```sh
child_rc=$?
while [ "$child_rc" -gt 255 ]; do        # ksh93 reports 256+N, yash 384+N
  child_rc=$((child_rc - 128))
done
...
to_dec "$prev" || DEC=0                   # "08" must not reach $(( ))
failures=$((DEC + 1))
printf '%s\n' "$failures" >"$STATE/$NAME.failures" || fatal "cannot record the failure counter"
printf 'owned: %s failed (status=%s class=%s failures=%s ...)\n' ... >&2
if [ "$failures" -ge "$PAGE_AFTER" ]; then
  emit_alert "$class" "$child_rc" "$failures" || exit 125   # one line appended to alerts.log
fi
exit "$child_rc"
```

Captured by "the ownership worked example" with `OWNED_NOW=1700000000` and macOS 27.3 `/bin/sh` (bash 3.2.57, arm64, 2026-11).
Lint of a good script and a sloppy one (the misspelled `owener` key, a bad severity, a non-HTTPS runbook, `max-age: 1h`, and an expired `review-by`):

```text
$ sh owned.sh lint --registry registry.txt --today 2026-11-29 ledger.sh sloppy.sh
sloppy.sh: unknown-key: owener is not a recognised key
sloppy.sh: missing-key: owner is absent or empty
sloppy.sh: bad-value: severity must be page or ticket, got urgent
sloppy.sh: bad-value: runbook must be an https:// URL, got http://wiki/ledger
sloppy.sh: bad-value: max-age must be a positive integer number of seconds, got 1h
sloppy.sh: expired-review: review-by 2026-01-01 is before 2026-11-29; the owner must re-attest
lint: files=2 findings=6
```

Three failing runs, then a success, then the freshness check:

```text
$ for i in 1 2 3; do sh owned.sh run --registry registry.txt --state state ledger.sh; echo "rc=$?"; done
owned: ledger.sh failed (status=3 class=failed failures=1 owner=payments route=payments-oncall) log=state/ledger.sh.log
rc=3
owned: ledger.sh failed (status=3 class=failed failures=2 owner=payments route=payments-oncall) log=state/ledger.sh.log
rc=3
owned: ledger.sh failed (status=3 class=failed failures=3 owner=payments route=payments-oncall) log=state/ledger.sh.log
rc=3
$ cat state/alerts.log
ts=1700000000 event=PAGE script=ledger.sh owner=payments route=payments-oncall class=failed status=3 failures=2 reason=- runbook=https://runbooks.example.com/ledger-export log=state/ledger.sh.log
```

The page appears at the second failure (`page-after: 2`) and not at the third.
After the script is fixed and runs once more, the spool gains the recovery line and `check` reads the stamp:

```text
ts=1700000000 event=RESOLVED script=ledger.sh owner=payments route=payments-oncall class=ok status=0
$ sh owned.sh check --state state --now 1700003600 ledger.sh
OK script=ledger.sh owner=payments age=3600 max-age=90000
$ sh owned.sh check --state state --now 1700090001 ledger.sh
STALE script=ledger.sh owner=payments age=90001 max-age=90000
```

The lab's tests assert these formats exactly, and the day-boundary test shows that `review-by: 2026-11-29` is still valid on `--today 2026-11-29` and expired on `2026-11-30`.

## Pitfalls

> [!warning] Success by silence: cron mails output, not failure
> Trigger: a cron job that fails without printing, or whose failure mail cannot be delivered.
> Symptom: cronie only considers mail after reading one byte of output, and it logs failures reported by the local mail command.
> Real incident: GitLab ran `pg_dump` 9.2 against PostgreSQL 9.6, left its S3 backup bucket empty, and missed the failures because the cron emails were rejected (GitLab, postmortem of the database outage of 2017-01-31).
> Fix: record success and failure on disk from the wrapper, page from a spool or a heartbeat, and add the freshness check; mail is a courtesy channel, never the only one.

> [!warning] Nobody owns the procedure
> Trigger: a recovery or backup script that works until the day it is needed, with no named owner and no scheduled test.
> Symptom: GitLab traced the lack of regular backup tests to the missing owner and listed "Assign an owner for data durability" as a follow-up (GitLab 2017 postmortem).
> Fix: an owner id that lint verifies, a `review-by` date, and a tested runbook ([[Runbooks-as-Tested-Scripts]]).

> [!warning] A person's name is not an owner
> Trigger: `# author: dana` in the header, or a CODEOWNERS line naming a user who has left.
> Symptom: GitHub assigns no code owner to a line whose user or team does not exist or lacks write access, and skips invalid lines, so review and paging rules fail open with no error in the pull request (the errors appear only on the CODEOWNERS file view and through the API).
> Fix: team ids, a registry with a `disbanded` state, lint that fails on it, and an owner for the registry itself.

> [!warning] A page for every failure
> Trigger: alerting on each non-zero exit of a job that flakes once a week and recovers.
> Symptom: the pager fires for a failure that the next attempt would clear before any deadline, consuming the rotation's limited response budget.
> Fix: `page-after` for known-flaky dependencies, an edge-triggered alert with a `RESOLVED` line, and a page only for conditions that need judgment.

> [!warning] Status above 128 is a heuristic, and above 255 is a shell artifact
> Trigger: a script that calls `exit 200`, or a supervisor that records the raw `$?` of ksh93 or yash and later passes it to `exit` or to another tool.
> Symptom: the wrapper heuristically classifies `exit 200` as `signal`, and passing 265 through `exit` either truncates it or, on ksh93u+, changes the wrapper's own termination to `SIGKILL`.
> Fix: normalize the known shell encodings before returning them, keep ordinary job exit codes in 1 to 123, and use a supervisor that can apply `WIFSIGNALED` to the original wait status when the distinction matters (POSIX.1-2024 XSH wait and [[Exit-Status-and-Wait-Status]]).

> [!warning] A leaked lock becomes a permanent silent skip
> Trigger: the wrapper receives `SIGKILL`, or a shell such as dash terminates on untrapped `SIGTERM` without executing its `EXIT` trap.
> Symptom: the remaining lock prevents later scheduled runs from starting the child.
> Fix: record the lock start time, alert as `stuck-lock` after `max-age`, and check freshness independently so a lock with no timestamp still surfaces.
> Apply [[Locking-and-Stale-Locks]] before breaking a lock, and supervise the child's runtime as described in [[Timeouts-in-Scripts]].

> [!warning] The monitor shares the failure domain with the job
> Trigger: `check` reads `last_success` on the same host and runs from the same cron.
> Symptom: when the host, the cron daemon, or the crontab disappears, so does the check; and a clock step makes a stamp appear fresh or stale.
> Fix: run `check` elsewhere or push an external heartbeat, treat a future stamp as `SKEW` instead of fresh, and size `max-age` with a grace time.

> [!warning] Leading zeros in counters
> Trigger: arithmetic on a number read from a file or a date, such as `$((n + 1))` with `n=08`.
> Symptom: `$((n + 1))` with `n=08` aborts dash ("Illegal number: 08") and bash ("value too great for base") but gives 9 in zsh and ksh93, and `m=010; $((m + 1))` is 9 in bash and dash but 11 in zsh and ksh93 (measured here, 2026-11).
> Fix: validate that the value is all digits and strip leading zeros before any arithmetic; the lab's `to_dec` does, and a test seeds the failure counter with `08`.

> [!warning] State keyed by basename, and bare names resolved through PATH
> Trigger: two scripts called `backup.sh` in different directories share `backup.sh.last_success`; a job is started as `backup.sh` and `PATH` holds another file of that name.
> Symptom: one script's success hides the other's staleness, or the wrong file runs.
> Fix: use an explicit, unique `--name` per job and a `./` prefix for a script path with no slash.
> The test "--name keeps two scripts with the same basename apart, and unsafe characters become underscores" asserts two distinct state files and an exact sanitized key.

> [!warning] CRLF in a script
> Trigger: a script saved with Windows line endings.
> Symptom: the shebang names `/bin/sh` plus a carriage return and `execve` fails; a header value gains a trailing carriage return and every comparison against it fails.
> Fix: lint reports `crlf` and the parser strips the carriage return so the other rules still run.

## Security and robustness

- The registry is the most sensitive file in the design: whoever can edit it can redirect every page to themselves or to nobody.
  Give it its own owner and review rule, as GitHub advises for the CODEOWNERS file, and keep it out of the writable state directory.
- `owned.sh` parses header text with `read`, `case`, and parameter expansion.
  Lint validates owner ids and requires an `https://` runbook without spaces or tabs, while the spool's `clean` function maps runs of spaces and tabs in selected fields to `_`.
  Use structured serialization for arbitrary fields, including paths with embedded newlines, and escape control characters before rendering records in a terminal (see [[Shell-Threat-Model]]).
- The wrapper and the script run as the same user, so a compromised script can write `last_success`, forge or delete alerts, and clear the `alerted` flag.
  The spool and stamps are evidence of honest runs, not a defense against a hostile script; for that, run the script under a different user or sandbox ([[Sandboxing-Scripts]]) and keep the heartbeat on a host the script cannot write to.
- `OWNED_NOW` overrides the clock for tests.
  Anyone who controls the wrapper's environment can therefore forge timestamps and stamps; do not export it in production, or remove the override from the production build.
- The script's output goes to `NAME.log`, which may contain secrets that a failing script printed.
  The alert carries only the log path; keep the state directory at mode 0700 and out of any world-readable collection.
- `unset IFS` makes registry reads use default field separators even when posh imports `IFS=:` from the environment.
- A child can return 125 or 126 too, so use reserved codes only under an explicit child contract and otherwise report the origin of the failure in a structured event.
- An invalid fallback blocks execution, so production needs independent monitoring of wrapper errors and registry availability.
- The POSIX.1-2024 `logger` utility supports `facility.level` priorities and can send the record to syslog (XCU logger).
  Durability and off-host delivery depend on the logging configuration.

## The principal's view

Rank the estate by risk (see [[Shell-Estate-Inventory-and-Risk-Ranking]]) and require the full contract for jobs that move data, money, or shared state, or that other systems depend on.
Use lighter ownership for local developer scripts with no production effects.

Prefer the platform's native contract over a home-grown wrapper when one exists.
For a systemd timer and service, route service failure through `OnFailure=` and monitor successful completion separately.
Whatever the scheduler, require a routable team, a staffed fallback, incident recovery, independent freshness monitoring, and periodic ownership renewal.
Build the wrapper only where cron plus shell is the platform you have, and then own it as a product (see [[Build-versus-Buy-for-Tooling]] and [[Golden-Paths-for-Automation]]).

Treat the page budget as the real constraint.
If a script consumes more than a small share of a rotation's two-incidents-per-shift ceiling, the right response is not a better alert but a change to the script: harden it, move it to a language with real error handling ([[Migrating-Shell-to-Real-Languages]]), or delete it.
Repeated fallback pages show that ownership is unresolved.
Decide whether to fund an owner, replace the job, or retire it after verifying its consumers.

Use a different tool when the job needs retries with backoff, a dependency graph, per-run metrics, or an SLO a team already owns.
The trade-off of the registry-plus-header design is a second source of truth and a lint that must run everywhere; its payoff is that ownership is checked by machines on every change and on a clock, which is the only form that survives staff turnover.
The next note takes the failures that still get through and turns them into learning ([[Incident-Reviews-of-Script-Failures]]).

## Interview questions

> [!question] L5: A nightly cron job fails with exit status 1 and prints nothing. Does anyone find out, and why?
>
> > [!success]- Answer
> > Not through cron by default.
> > POSIX only says output not redirected "shall be mailed, via an implementation-defined method".
> > In cronie the daemon reads one byte from the job's output pipe and mails only if that byte is not end-of-file, so a silent failure sends nothing.
> > A local mail command failure appears in cron's log, and a rejection downstream of that command can leave cron unaware, as with GitLab's failing backups.
> >
> > Follow-up: What does the `-n` option in FreeBSD cron change, and why is it not enough?

> [!question] L5: Predict what `echo $?` prints in bash, in ksh93, and in yash immediately after `sh -c 'kill -9 $$'`.
>
> > [!success]- Answer
> > bash prints 137, which is 128 plus signal 9.
> > ksh93 prints 265, which is 256 plus 9, and yash prints 393, which is 384 plus 9.
> > POSIX XCU 2.8.2 only requires "greater than 128" and allows more than 255 for a signal death.
> > The shell that waits sets `$?` (the lab's test "the shell reports a signal death as 128+N, 256+N or 384+N; this is why owned.sh normalises" asserts exactly these three values).
> > The wrapper subtracts 128 until the value fits in eight bits, mapping all three encodings to 137 for the alert and the wrapper exit.
> >
> > Follow-up: When can a normal exit and a signal death produce the same shell status, and how does a supervisor that calls `waitpid()` distinguish them?

> [!question] L6: Debug this wrapper. It is run from cron every minute and "sometimes the job just stops".
>
> ```sh
> #!/bin/sh
> lock=/var/run/job.lock
> [ -e $lock ] && exit 0
> touch $lock
> ./job.sh
> rm $lock
> ```
>
> > [!success]- Answer
> > The overlap case exits 0, so a skipped run is indistinguishable from a successful one.
> > The test and `touch` are two steps, so two instances can both pass the test; `mkdir` makes the check and the creation one call.
> > If the wrapper dies before `rm` runs, the lock stays and every later run silently exits 0, which is the "just stops" symptom.
> > `rm $lock` is the last command, so the wrapper's exit status is the status of `rm`, and a failing job reports success.
> > `./job.sh` is relative to cron's working directory, which is the home directory, and `$lock` is unquoted.
> >
> > Follow-up: What would you record so that a stuck lock pages instead of skipping silently?

> [!question] L6: Why does the script carry an owner id while the page target lives in a registry?
>
> > [!success]- Answer
> > The two change at different rates and under different review.
> > Moving a script to another team is a deliberate change that review should see, so the id is in the script.
> > On-call rotations and pager targets change independently of script code.
> > Resolving at the start of each run lets a `disbanded` row redirect an orphan's future alerts to the fallback.
> > The price is a second source of truth, so the registry needs its own owner and a CI check that joins the two.
> >
> > Follow-up: What happens if the registry is unreachable at run time, and what should the wrapper do?

> [!question] L6: How do you choose `max-age` and `page-after` for a daily export that sometimes fails on a flaky upstream?
>
> > [!success]- Answer
> > If one hour covers completion variance and delivery delay, a daily job can start with a 25-hour `max-age` as long as it leaves enough recovery time before the deadline.
> > `page-after` of 2 suppresses an immediate failure page after one flake.
> > The external freshness alarm still fires if the next success misses its deadline, including when the next run never starts.
> > Both numbers are bounded by the page budget, which the SRE book puts at two incidents per 12-hour shift.
> >
> > Follow-up: What changes if the export feeds a customer-facing report due at 08:00?

> [!question] L7+: Half of 5,000 scripts have no owner. Design the program.
>
> > [!success]- Answer
> > Inventory and rank by blast radius first, because the full contract is only worth its cost for scripts that touch data, money, or shared state.
> > Assign provisional owners from repository ownership and recent committers, and give every script the `_fallback` route so a failure always pages somebody.
> > Make lint fail for new unowned scripts and warn for existing ones, with a dated burn-down per team.
> > Add `review-by` so assignments expire and a disbanded team's scripts surface automatically.
> > After a fixed period, unowned scripts that keep paging the fallback are adopted or deleted, and the deletion count is reported.
> >
> > Follow-up: What metric tells you the program works, and what metric tells you it is being gamed?

> [!question] L7+: Where does a dead-man's switch fail, and how do you make it trustworthy?
>
> > [!success]- Answer
> > It fails when it shares a failure domain with the job: a dead host, cron daemon, or crontab takes the check with it.
> > It also fails on clock steps, restored backups that change file times, and a job that writes its stamp before its work is done.
> > Run the check on another host or push a heartbeat to an external service with a period and a grace time.
> > Write the stamp after the work succeeds, as an epoch in the content, treat a future stamp as an error, and alert on never-seen as well as stale.
> > Test the monitor itself by letting it fire on purpose, on a schedule.
> >
> > Follow-up: How do you alert on the monitor failing?

> [!question] L7+: When do you refuse to wrap a script and require a rewrite instead?
>
> > [!success]- Answer
> > When the script needs retries with state, a dependency graph, partial-failure semantics, or metrics that a status code cannot express.
> > When its failure modes are not recoverable by rerunning it, so a clean exit code carries no information.
> > When it pages more than a small share of a rotation's budget.
> > When no team will accept ownership, because a wrapper only routes the pain and does not reduce it.
> > The rewrite is justified by the incident count and the page budget, not by taste for another language.
> >
> > Follow-up: What do you do with a script that is critical, unowned, and unrewritable this quarter?

> [!question] L5: Why does the lab use `mkdir` for its lock, and why does the wrapper use 125 and 126 for its own failures?
>
> > [!success]- Answer
> > The lab needs only `mkdir()`, whose atomic creation yields `[EEXIST]` when the lock path is already taken.
> > The status values follow GNU `timeout`: 125 for the supervisor's own failure, 126 for a command that cannot be invoked, and the child's status otherwise.
> > The distinction holds when child codes are restricted to their part of the agreement or the caller also records failure origin.
> >
> > Follow-up: What breaks if the script itself returns 125?

## Related

Prerequisites: [[Migrating-Shell-to-Real-Languages]]

Next: [[Incident-Reviews-of-Script-Failures]]

See also: [[Shell-Estate-Inventory-and-Risk-Ranking]], [[Org-Shell-Standards-and-Lint-Rollout]], [[Golden-Paths-for-Automation]], [[Build-versus-Buy-for-Tooling]], [[Locking-and-Stale-Locks]], [[Overlap-Prevention-and-Missed-Runs]], [[cron]], [[systemd-Timers]], [[Exit-Code-Contracts]], [[Exit-Status-and-Wait-Status]], [[Logging-from-Scripts]], [[Runbooks-as-Tested-Scripts]], [[Atomic-Writes]], [[Timeouts-in-Scripts]], [[Cleanup-Traps-and-Re-Raising-Signals]], [[Output-Interleaving-and-Append-Atomicity]], [[Shell-Threat-Model]], [[Sandboxing-Scripts]], [[Reviewing-Shell-at-Staff-Level]]

## Further reading

- POSIX.1-2024 XCU crontab: https://pubs.opengroup.org/onlinepubs/9799919799/utilities/crontab.html - the one sentence POSIX gives about cron output, and what it leaves implementation-defined.
- POSIX.1-2024 XCU 2.8.2 Exit Status for Commands: https://pubs.opengroup.org/onlinepubs/9799919799/utilities/V3_chap02.html - 126, 127, and the "greater than 128" rule for signals.
- POSIX.1-2024 XSH mkdir and write: https://pubs.opengroup.org/onlinepubs/9799919799/functions/mkdir.html and https://pubs.opengroup.org/onlinepubs/9799919799/functions/write.html - `[EEXIST]` for the lock and `O_APPEND` for the spool.
- cronie `crontab(5)` and `do_command.c`: https://raw.githubusercontent.com/cronie-crond/cronie/master/man/crontab.5 and https://raw.githubusercontent.com/cronie-crond/cronie/master/src/do_command.c - `MAILTO` and the single-byte read that decides whether mail is sent.
- FreeBSD `crontab(5)`: https://man.freebsd.org/cgi/man.cgi?query=crontab&sektion=5&format=html - the `-n` option and the BSD and SysV differences in mail handling.
- systemd.unit(5): https://www.freedesktop.org/software/systemd/man/latest/systemd.unit.html - `OnFailure=` as the systemd failure hook.
- `timeout(1)`: https://man7.org/linux/man-pages/man1/timeout.1.html - the 124 to 127 and 137 status convention a supervisor should follow.
- GitLab's January 31, 2017 database outage postmortem records the missing backup owner and rejected failure emails. <https://about.gitlab.com/blog/2017/02/10/postmortem-of-database-outage-of-january-31/>
- Google SRE book, Being On-Call: https://sre.google/sre-book/being-on-call/ - the on-call budget in numbers.
- Google SRE book, Monitoring Distributed Systems: https://sre.google/sre-book/monitoring-distributed-systems/ - why every page must be actionable.
- GitHub Docs, About code owners: https://docs.github.com/en/repositories/managing-your-repositorys-settings-and-features/customizing-your-repository/about-code-owners - ownership files, their precedence, and how they fail silently.
- Healthchecks.io, Configuring checks: https://healthchecks.io/docs/configuring_checks/ - period and grace time for a dead-man's switch.
- The yash manual specifies the status returned when a child dies by signal. <https://magicant.github.io/yash/doc/exec.html>
- POSIX.1-2024 XCU tr specifies translation and explains the portability trap when the replacement set is shorter. <https://pubs.opengroup.org/onlinepubs/9799919799/utilities/tr.html>
- Prometheus alerting practices discuss batch freshness and exercising the alert delivery path end to end. <https://prometheus.io/docs/practices/alerting/>
- PagerDuty's escalation policy documentation follows a notification through acknowledgement and secondary escalation. <https://docs.pagerduty.com/incident-management/schedules/escalation-policies>
- The Google SRE Workbook discusses shift handoff, the incident timeline, and data freshness objectives. <https://sre.google/workbook/on-call/> <https://sre.google/workbook/incident-response/> <https://sre.google/workbook/data-processing/>
