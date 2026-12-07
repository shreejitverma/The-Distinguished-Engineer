---
type: playbook
track: [sde, distinguished]
level:
status: solid
last_reviewed:
sources:
  - "https://pubs.opengroup.org/onlinepubs/9799919799/utilities/V3_chap02.html"
  - "https://pubs.opengroup.org/onlinepubs/9799919799/utilities/rm.html"
  - "https://github.com/ValveSoftware/steam-for-linux/issues/3671"
  - "https://github.com/MrMEEE/bumblebee-Old-and-abbandoned/issues/123"
  - "https://about.gitlab.com/blog/postmortem-of-database-outage-of-january-31/"
  - "https://aws.amazon.com/message/41926/"
  - "https://www.atlassian.com/engineering/post-incident-review-april-2022-outage"
  - "https://sre.google/sre-book/postmortem-culture/"
  - "https://mywiki.wooledge.org/BashFAQ/105"
  - "https://raw.githubusercontent.com/coreutils/coreutils/master/src/rm.c"
  - "https://cgit.freebsd.org/src/plain/bin/rm/rm.c"
  - "https://pubs.opengroup.org/onlinepubs/9799919799/utilities/date.html"
  - "https://pubs.opengroup.org/onlinepubs/9799919799/functions/strftime.html"
  - "https://github.com/ValveSoftware/steam-for-linux/issues/3671#issuecomment-70021818"
  - "https://github.com/ValveSoftware/steam-for-linux/issues/3671#issuecomment-70307541"
  - "https://github.com/ValveSoftware/steam-for-linux/issues/3671#issuecomment-70311055"
  - "https://github.com/ValveSoftware/steam-for-linux/issues/3671#issuecomment-70933933"
  - "https://lists.gnu.org/archive/html/info-gnu/2016-09/msg00012.html"
  - "https://busybox.net/downloads/busybox-1.37.0.tar.bz2"
  - "https://raw.githubusercontent.com/herbertx/dash/v0.5.12/src/eval.c"
  - "https://raw.githubusercontent.com/herbertx/dash/v0.5.12/src/options.c"
  - "https://packages.debian.org/trixie/dash"
  - "https://sources.debian.org/patches/dash/0.5.12-12/"
  - "https://raw.githubusercontent.com/zsh-users/zsh/zsh-5.9/Src/options.c"
  - "https://zsh.sourceforge.io/Doc/Release/Options.html"
  - "https://raw.githubusercontent.com/ksh93/ksh/v1.0.10/src/cmd/ksh93/sh.1"
  - "https://raw.githubusercontent.com/ksh93/ksh/v1.0.10/src/cmd/ksh93/sh/macro.c"
  - "https://manpages.debian.org/trixie/mksh/mksh.1.en.html"
  - "https://raw.githubusercontent.com/magicant/yash/2.58.1/option.c"
  - "https://raw.githubusercontent.com/magicant/yash/2.58.1/doc/expand.txt"
  - "https://sources.debian.org/data/main/p/posh/0.14.1/misc.c"
  - "https://raw.githubusercontent.com/coreutils/coreutils/master/src/remove.c"
  - "https://sre.google/workbook/postmortem-culture/"
  - "https://pubs.opengroup.org/onlinepubs/9799919799/functions/rename.html"
---

# Incident Reviews of Script Failures

> [!summary] Claim
> A review of a script failure is worth what it changes across the estate: classify the failure by mechanism, reproduce it with the destructive step replaced by a recorder, and close it with controls that need no human vigilance, each backed by a test that fails without it.

Part of [Shell at Organizational Scale](README.md) in [Shell and Unix Engineering](../README.md).

## TL;DR

- Mechanism: shell failures come from a short list of mechanisms - an expansion builds a different command than the author read, an exit status is dropped before any decision sees it, a job reports success for nothing, the target or input data is wrong, or the recovery path was never exercised - and only the exit status, `argv`, and the inputs you captured can tell you which one happened.
- Rule: review the failure class, not the script; reproduce the incident by running the real script with its destructive command replaced by a logger, then ship a control that fails closed plus a test that fails without it, and reject action items that rest on people being more careful.
- Trap: "the script has `set -e`" and "it passed in staging" are not evidence, because POSIX exempts conditions, non-final `&&` operands, `!`, pipeline stages, and any function called from those contexts from `set -e`, and staging data rarely contains the production identifiers that did the damage (Atlassian, April 2022).
- Portability fact: default Bash and BusyBox ash 1.37.0 clear `-e` inside a command substitution, `pipefail` must be feature-detected on older shells, and signal exit codes vary by shell.
- When not to use it: do not write a full review for every script bug; below the trigger threshold, fix it and add a lint rule or test, and where the real control is recovery (soft delete, tested restores) do not let a command guard stand in for it.

## Mental model

```mermaid
flowchart TD
  I["Incident<br/>a script ran and the outcome was wrong"] --> E["Freeze evidence<br/>revision, argv, env, cwd, status, logs, versions"]
  E --> R["Reproduce<br/>real script, destructive step replaced by a logger"]
  R --> C{"Failure class"}
  C -->|"expansion built another command"| K1["Eliminate or guard<br/>checked expansion, marker file, safe wrapper"]
  C -->|"status dropped"| K2["Make the status reach a decision<br/>no masking pipeline, explicit check"]
  C -->|"success reported for nothing"| K3["Detect absence<br/>verify artifact, heartbeat, restore test"]
  C -->|"wrong target or input"| K4["Validate the kind of input<br/>read-only plan, caps, soft delete"]
  C -->|"recovery unproven"| K5["Mitigate<br/>exercise the restore, record its duration"]
  K1 --> T["Failing test first<br/>then the control"]
  K2 --> T
  K3 --> T
  K4 --> T
  K5 --> T
  T --> L["Ledger and estate<br/>lint rule, golden path, inventory rank"]
  L -.->|"fewer repeats of the class"| I
```

An incident enters at the top and the first move is to freeze evidence while it still exists, because a script's only structured outputs are its exit status and whatever it logged.
The reproduction step runs the real script with its destructive command swapped for a recorder, which turns "we think it expanded to `/*`" into an observed `argv`.
Reproduction also decides the class, and the class selects the control family: guard, make the status matter, detect absence, validate input, or exercise recovery.
Every branch converges on a failing test written before the control, so the control is proven to matter.
The last step feeds the estate: a lint rule, a golden-path change, and a re-ranking of scripts that share the pattern, which is what lowers the rate of the class and closes the loop back to the next incident.

## How it works

### What the review is for

The Google SRE book defines a postmortem as a written account of impact, mitigation, causes, and follow-up work.
The chapter recommends setting review triggers before an incident and includes data loss, on-call intervention, and monitoring failures among its examples.
For scripts, add three triggers of your own, because scripts fail below the threshold of a pager:

- a destructive run touched more than its input implied, even if nothing was lost;
- a job reported success while its output was missing, empty, or partial;
- nobody could name the owner of the script that was involved (see [[Ownership-and-On-Call-for-Scripts]]).

Two audiences read the result.
The team that owns the script wants the fix.
The organization wants the class: which lint rule would have caught it, which golden path should have made it impossible, and which other scripts share the shape (see [[Shell-Estate-Inventory-and-Risk-Ranking]], [[Org-Shell-Standards-and-Lint-Rollout]], [[Golden-Paths-for-Automation]]).
A review that only fixes the one script has bought one incident's worth of safety.

### Why shell failures have their own shape

Four properties of the language set the failure modes.

1. The shell is a macro processor first.
   Parameter expansion, field splitting, and pathname expansion run before the command exists (POSIX.1-2024 XCU 2.6), so the command that executes is the output of a text transformation, and the author reviews the input of that transformation.
2. Nearly everything is non-fatal by default.
   In the POSIX consequences table, a non-interactive shell continues after an ordinary utility error and may exit when it cannot find a command (POSIX.1-2024 XCU 2.8.1).
   Syntax, expansion, assignment, and special-builtin errors have stricter consequences under the same table.
3. The parent shell receives a process termination status at the wait boundary.
   For normal process exit, the shell reports the equivalent of `WEXITSTATUS` from `wait()`.
   The shell uses 127 for command not found, 126 for found but not executable, and a value greater than 128 for a signal, potentially above 255 (POSIX.1-2024 XCU 2.8.2).
   The status is separate from the program's output and cannot prove the expected state change occurred.
4. The script inherits the authority of its execution identity.
   A wrong argument can therefore reach every object that the account and other enforced boundaries permit the command to modify.

### The five failure classes

Each class has a primary-source incident, a mechanism, and a family of controls.
AWS and Atlassian describe operational tooling without naming the implementation language, and GitLab's deletion was an operator action on a database host.
The lab reproduces selected mechanisms using shell fixtures.

#### 1. An expansion builds a different command

Steam for Linux issue 3671 opened on 2015-01-14 after a user moved `~/.local/share/steam` to another drive and reported losing user-owned files, including files on a 3 TB backup drive mounted under `/media`.
A commenter who had also lost a home directory quoted line 468 of `steam.sh` on 2015-01-15. [Issue comment](https://github.com/ValveSoftware/steam-for-linux/issues/3671#issuecomment-70021818)
The problem line was `rm -rf "$STEAMROOT/"*`.
Commenters pointed at an earlier line that sets the variable: `STEAMROOT="$(cd "${0%/*}" && echo $PWD)"`, and proposed that it yielded an empty string.
On 2015-01-16, a Valve maintainer reproduced the empty-root path on Ubuntu 14.04 after moving Steam to an NTFS mount where its files lacked executable permission.
In his reproduction, launching `bash steam.sh` from the installation directory left `$0` without a slash, and a failed bootstrap entered the reset path. [Valve's reproduction](https://github.com/ValveSoftware/steam-for-linux/issues/3671#issuecomment-70307541)
The original reporter recalled launching `steam` without options from a customized shell and said the original configuration was gone. [Reporter's reply](https://github.com/ValveSoftware/steam-for-linux/issues/3671#issuecomment-70311055)
On 2015-01-21, Valve reported shipping a one-line fix for the reproduced path and asked for further reproduction steps. [Valve's fix update](https://github.com/ValveSoftware/steam-for-linux/issues/3671#issuecomment-70933933)
The reproduction exercises the following sequence.

1. `${0%/*}` removes the shortest suffix matching `/*`; when `$0` has no slash, nothing matches and the expansion is `$0` itself (POSIX.1-2024 XCU 2.6.2, Remove Smallest Suffix Pattern).
2. `cd` on a name that is a file fails; a failed `cd` is a utility error, so a non-interactive shell "shall not exit" (XCU 2.8.1), and the `&&` skips the `echo`.
3. The command substitution yields no stdout, leaving `STEAMROOT` empty.
   In this probe the assignment takes the failed `cd`'s status from the substitution, and execution continues with `-e` disabled (lab test 3).
   POSIX only says that status is non-zero: bash, zsh, ksh93 and posh return 1, while dash, BusyBox ash, mksh and yash return 2 (shell matrix, 2026-12), so a review should test for failure, not for 1.
4. The quoted `"$STEAMROOT/"` expands to `/`, and the unquoted `*` expands the whole word to matching entries directly under `/` (POSIX.1-2024 XCU 2.6.6).
5. `rm` receives each top-level directory as an ordinary operand and recurses (lab test 2 shows the recorded `argv`).

When a pattern matches nothing, POSIX leaves it unchanged (XCU 2.14.3).
If the resulting literal names no file, `rm -f` suppresses the missing-operand error (POSIX.1-2024 `rm` OPTIONS).
Native zsh defaults to `NOMATCH` and stops before invoking `rm`.
Why the usual guards stay silent: POSIX `rm` refuses an operand whose basename is dot or dot-dot, and in the 2024 text also an operand that "resolves to the root directory" (POSIX.1-2024 `rm` DESCRIPTION), GNU `rm` defaults to `--preserve-root` (coreutils `rm.c`: `bool preserve_root = true;`), and FreeBSD `rm` has `checkslash()` that drops an operand exactly equal to `/` (FreeBSD `bin/rm/rm.c`).
None of them fires, because after expansion no operand is `/`; the details and the BusyBox, uutils, and macOS differences are in [[Safe-rm-and-Destructive-Operations]].
`set -u` does not help either: `STEAMROOT` is set, to the empty string, and POSIX defines `-u` only for an unset parameter (XCU 2.15 set -u); `${STEAMROOT:?}` is the form that treats null as an error (XCU 2.6.2, Indicate Error if Null or Unset).
GNU `rm --one-file-system` treats each command-line operand as the root of its own traversal.
In `src/remove.c`, `rm()` enables `FTS_XDEV`, and `rm_fts()` checks a descendant directory's `st_dev` against the device of its traversal root.
A mount on a different device below `/media` can therefore be skipped when the glob passes `/media`, while a mount passed as its own operand is the traversal root.
GNU `--preserve-root=all` also checks a command-line directory against its parent's device. [GNU coreutils `remove.c`](https://raw.githubusercontent.com/coreutils/coreutils/master/src/remove.c)

Bumblebee, issue 123, 2011-05-24, is the same class with a typo instead of an empty variable: the reporter writes that an extra space at line 351, `rm -rf /usr /lib/nvidia-current/xorg/xorg`, deleted `/usr` for people installing on Ubuntu.
Nothing was expanded wrongly; the author's text was wrong, and the shell, `rm`, and the kernel all did what they were told.
ShellCheck 0.11.0 flags both Steam-shaped and Bumblebee-shaped lines (measured 2026-11-28): SC2115 (its message tells you to use `${var:?}` so the expansion never becomes `/*`) on the first and SC2114 ("deletes a system directory") on the second.
That makes the organizational action concrete: run those two codes as errors across the whole estate, not just in the repository that had the incident.

Build and review the operand list before passing it to deletion.
Check derived values with `${ROOT:?}` and require a marker file or another precondition tied to the managed directory.
A wrapper can enforce that every operand's physically resolved parent is inside an allowed root.
The check assumes a stable directory tree between validation and deletion, and the wrapper accepts a symlink as a final operand because recursive `rm` removes that link itself.

#### 2. An exit status is dropped

The failures here are all places where a nonzero status exists but no decision reads it.
POSIX.1-2024 XCU 2.15 `set -e` lists them:

- The shell uses the pipeline status for the exit decision, and failure inside a command substitution does not directly terminate the outer shell.
- Conditions in `while`, `until`, `if`, and `elif`, pipelines beginning with `!`, and non-final commands in an AND-OR list suppress the exit behavior.
  posh 0.14.1 goes further and also ignores a failing last command, so `set -e; true && false; echo c` prints `c` there (lab test 32, shell matrix, 2026-12).
- Each subshell applies `-e` to its own commands.
  In `set -e; (false; echo one) | cat; echo two`, the subshell exits before `echo one`, and the outer shell prints `two` (lab test 34).

Two consequences surface again and again in reviews.
First, a function called from an `if` or `||` context runs with `-e` ignored for its whole body; the POSIX application usage gives the example `start || echo >&2 some_server failed`, where a failing `some_server` falls through to the success message (lab test 31 reproduces the shape).
Second, assignment-like builtins mask: `export X=$(false)` returns the status of `export`, which is 0, and POSIX tells the application to write `X=$(false)` then `export X` to detect the failure (XCU 2.15 export, application usage; lab test 35).
The BashFAQ/105 page says the same of `declare`, `typeset`, and `local`, and warns that the rules "change from one Bash version to another".

Pipelines are the quiet one.
With `pipefail` disabled, a pipeline takes the final command's status.
With `pipefail` enabled, it takes the rightmost nonzero status, or zero if all stages succeeded (POSIX.1-2024 XCU 2.9.2 and lab tests 38 and 39).
`pipefail` was added by Austin Group Defect 789 in the 2024 revision, so a script targeting older shells must feature-detect it, and the lab does (`set -o pipefail` succeeding or failing decides which branch is asserted).
POSIX.1-2024 takes the `pipefail` setting at pipeline entry, so setting it in a stage cannot change the result of that pipeline (XCU 2.9.2).

POSIX.1-2024 applies `-e` within command substitutions, as its `echo $(false; echo one) two` example demonstrates.
Default Bash clears `-e` in the substitution, and Bash 4.4 added `shopt -s inherit_errexit` to preserve it.
Bash 4.4 also enables that option in POSIX mode. [GNU Bash 4.4 release announcement](https://lists.gnu.org/archive/html/info-gnu/2016-09/msg00012.html)
BusyBox ash 1.37.0 likewise clears `eflag` in `evalbackcmd()` (release `shell/ash.c`), while dash 0.5.12's `evalbackcmd()` leaves it set.
Lab test 36 checks the default behavior by shell and test 37 exercises Bash's POSIX mode and `inherit_errexit`.
For the full semantics see [[errexit-Semantics-and-Exceptions]], [[Pipelines-and-And-Or-Lists]], and [[Unofficial-Strict-Mode-Critique]]; for the review, the point is narrower: "it has `set -e`" tells you nothing until you replay the failing statement in its real context.

#### 3. Success is reported for nothing

GitLab.com, 2017-01-31.
During a repair intended for the secondary, an engineer removed the primary's data directory.
GitLab reports that about 300 GB had already been removed when the operation was stopped.
During recovery the team found no usable logical backup, no database-host disk snapshot, and no remaining replica to fail over to.
The `pg_dump` backup job ran from an application server, where Omnibus chose the PostgreSQL 9.2 binaries because it looks for `PG_VERSION` in a local data directory that does not exist there; `pg_dump` 9.2 refuses a 9.6 server and exits with an error.
The cron job sent an email on failure, but the receiver rejected it because of its DMARC policy.
The S3 bucket that should have held backups was empty.
GitLab identified the ownership gap in its recovery analysis.

The lab demonstrates another mechanism that can produce the same result.
In `pg_dump "$DB" | gzip -c >"$OUT"`, a compressor that succeeds can publish a valid gzip stream containing an empty or partial dump.
Lab tests 22 and 23 exercise the case where the last pipeline stage succeeds after the producer fails.
`backup.sh safe` checks the dump's own status, refuses an empty file, compresses to a temporary name, verifies with `gzip -t`, renames the archive, and writes the heartbeat last.
`backup.sh check` rejects missing, stale, malformed, and future-dated timestamps, and leaves the writer's working files alone (lab test 27).
`gzip -t` checks compression integrity, so a well-formed archive of a partial dump can pass (lab test 23).
Check that a separate run can restore the data and verify application-level invariants such as schema version, expected tables, and sentinel records.
Run the freshness check from an independent scheduler or monitor so that a crash or missed invocation shows up as an alert.
Choose the threshold from the schedule, normal runtime, and tolerated data loss.
GitLab's action list includes automated PostgreSQL recovery tests and backup monitoring with Prometheus.
See [[cron]], [[Atomic-Writes]], [[Logging-from-Scripts]], [[Overlap-Prevention-and-Missed-Runs]], and [[Runbooks-as-Tested-Scripts]].

#### 4. Right command, wrong target or input

AWS S3, 2017-02-28.
An authorized S3 operator following a playbook supplied an incorrect input, which selected more servers than intended and took down the index and placement subsystems.
AWS slowed removal, added a minimum-capacity guard for each subsystem, and audited other tools for the same check.

Atlassian, 2022-04-05.
The team ran an existing script to remove a legacy app.
The input file contained site IDs where app IDs were required, and the API accepted both kinds.
The script deleted 883 sites for 775 customers between 07:38 and 08:01 UTC.
Three details are worth keeping.
Peer review checked how the endpoint was called and missed the identifier type in the input file.
The production IDs did not exist in staging, so the staging test could not tell whether the production input was valid.
The first production run succeeded on 30 sites because its inputs had been collected before the miscommunication.
Treat each resolved batch as a separate input artifact and approve that exact artifact into apply.
A customer opened the first ticket at 07:46 UTC, eight minutes after deletions began.
Internal monitoring saw the deletion workflow as normal.
The major incident process started at 08:17, and responders linked the tickets to the script at 08:53, 75 minutes after it started.
Restoration took up to 14 days.
Atlassian's post-incident plan called for production customer-data deletions to go through a soft-delete process, with a retention period for recovery before final removal.

Controls: make the plan an artifact (a read-only resolution of every input to a typed, counted target list that a human or a check approves), reject inputs of the wrong kind before any write, cap the count and the rate, execute in stages whose inputs are re-validated, make the destructive operation reversible, and show the target in the operator's prompt (GitLab action item "Update PS1 across all hosts to more clearly differentiate between hosts and environments").
See [[Dry-Run-and-Apply]] and [[Idempotent-Scripts]].

#### 5. Recovery was never exercised

Recovery shaped the duration and impact of the GitLab, AWS, and Atlassian incidents.
GitLab used an LVM snapshot taken at about 17:20 UTC and loaded into staging around six hours before the deletion.
It copied the PostgreSQL data directory back to production in about 18 hours, limited by staging disks throttled to about 60 Mbps.
The data-loss section gives 17:20 to 23:30 UTC and estimates at least 5,000 projects, 5,000 comments, and about 700 users.
The opening summary gives a window ending at 00:00 UTC and estimates roughly 5,000 projects.
AWS says both subsystems needed a full restart at a scale the team had not exercised for years.
The index recovered first at 13:18 PST, restoring `GET`, `LIST`, and `DELETE` to normal operation, while `PUT` depended on placement recovery at 13:54 PST.
AWS prioritized further partitioning of the index to reduce the size of a recovery unit.
Atlassian had procedures for restoring small numbers of sites, and this incident exposed a gap in multi-product restoration at scale.
Record the actual recovery time and the newest state that could be recovered, with explicit start and validation timestamps.
Compare those measurements to the recovery time objective and recovery point objective, and record the owner, the capacity tested, and the first bottleneck.
Atlassian automated larger restore batches and added checks that sites worked after restoration.
Its second restore approach reused original site IDs, removing more than half of the prior ID-mapping steps.
For most customers it used a shared point five minutes before deletion to keep primary stores consistent.
An audit found that some databases for 57 customers restored earlier had been restored to older points.
Use that pattern to exercise the full recovery path, including access to keys and credentials, restore throughput, application checks, and the point at which service can reopen.

### Running the review

1. Freeze evidence before anyone retries.
   Capture the deployed script's content hash, resolved interpreter and version, invocation mode, actual `argv`, working directory, identity, target host, and an allowlisted environment.
   Preserve original timestamps and offsets, then normalize them to UTC for the timeline.
   Record scheduler and child-process statuses separately, along with the last known good artifact, first harmful effect, first signal, mitigation, and validated recovery.
   Attribute each timeline event to an artifact or witness and identify any gap where a causal claim depends on inference.
   A starting point (checked by hand under bash, dash, and zsh on 2026-11-28, not part of the lab):

   ```sh
   {
     date -u '+%Y-%m-%dT%H:%M:%SZ'
     id
     uname -a
     pwd
     for c in sh bash rm gzip; do command -v "$c"; done
     printf 'shell: %s\n' "${BASH_VERSION-${ZSH_VERSION-${KSH_VERSION-unknown}}}"
     cksum /path/to/script.sh
   } >evidence.txt 2>&1
   ```

2. Reproduce with a test double.
   The lab points `RM_CMD` at `shim-rm.sh`, which appends each argument to a log and deletes nothing.
   The line-based log is sufficient for the fixture names, including `b c`.
   Use a NUL-delimited recorder for general Unix pathnames so an embedded newline cannot appear to create a second argument.
   Starting the lab's `purge.sh` by bare name with the recorder installed exercises the same empty-root mechanism that Valve reproduced.
   Replace only the destructive leaf, keep the rest of the script and its recorded inputs, and see [[Mocking-Commands-via-PATH]] for the PATH-based variant.
3. Ask the same questions every time: what did the script believe, what did it check, which signal told us, what bounded the blast radius, what recovery existed and had it run, who owned it.
4. Document the trigger, enabling conditions, and control failures.
   In the Steam reproduction, bare-name invocation triggered the empty expansion, while the unchecked assignment and recursive glob converted it into broad deletion.
   For each proposed factor, record the evidence and the counterfactual a test can isolate.
   The Google SRE book treats blamelessness as a requirement and examines the information and constraints that shaped decisions.
   GitLab used the Five Whys for two questions: why the service went down and why it took so long to restore.
   `review-check.sh` flags wording that attributes the failure to human error.
5. Write action items as controls, with an owner, a due date, and a type.
   The lab's `review-check.sh` checks the shape `- TYPE | OWNER | YYYY-MM-DD | TEXT` with TYPE in `prevent`, `detect`, `mitigate`, and `process`.
   It requires a `prevent` item and flags phrases such as "be more careful".
Prefer controls that remove or constrain the hazard, then add independent detection and recovery for outcomes that can still occur.
   Give each item a priority, a tracker ID, and an observable completion criterion. [Google SRE Workbook, Postmortem Practices](https://sre.google/workbook/postmortem-culture/)
   A closure record can name the affected script family, supply the test or drill result, and show which scheduled entry points received the control.
6. Close with a failing test.
   Exercise the original failure input, assert the expected status and diagnostics, and assert the protected side effect did not occur.
   For the empty-root case, require a refusal and an absent recorder log, then use a valid-root case to show that the intended path still works (lab tests 4 and 5).
   For backup failures, check both the published artifact and heartbeat (lab tests 24 to 27).
7. Push the class into the estate: add the lint codes as errors, change the golden path so the wrapper is the default, sweep for the pattern (`shellcheck -i SC2115,SC2114 -f gcc` over the estate selects only those two codes), and record the incident in the ledger so recurrence per class is countable.

Review hygiene from the SRE chapter applies unchanged: criteria before the incident, blameless wording, "No Postmortem Left Unreviewed", and a repository of past reviews others can search.

### Measuring the program

Count by class rather than by script: incidents per class per quarter, time from first bad effect to detection (Atlassian: 8 minutes to the first ticket, 39 to the incident process), time to restore, share of detections made by monitoring rather than users, and the closure rate of `prevent` items.
Record exposure by class and compare recurrence against a denominator such as scheduled runs or destructive batches.
Separate time to first signal, time to ownership, and time to validated recovery so an improvement in one does not hide a regression in another.
On recurrence, check whether the failing entry point had received the control, whether the control ran, and whether the failure mechanism was in scope when the item closed.

## Numbers and limits

The lab rows use Bash 5.3.15 and bats-core 1.14.0 on macOS `arm64`, run once on 2026-11-29.

| Quantity | Value | Source |
|---|---|---|
| Exit status range | 8 bits (`WEXITSTATUS`); command not found 127, not executable 126, signal death greater than 128 and possibly greater than 255 | POSIX.1-2024 XCU 2.8.2 |
| Status of a command killed by a signal | 128+N in most shells, 256+N in ksh93, 384+N in yash | measured in the shell matrix, 2026-10 |
| Steam `steam.sh` defect | commenter quoted line 468; issue opened 2015-01-14 | Steam for Linux issue 3671 |
| Bumblebee `install.sh` defect | one extra space at reporter-stated line 351; issue opened 2011-05-24 | Bumblebee issue 123 |
| GitLab data removed before stop | about 300 GB | GitLab postmortem, 2017-02-10 |
| GitLab downtime and restore copy | about 18 hours down; about 18 hours to copy at about 60 Mbps | GitLab postmortem |
| GitLab data lost | window 17:20 to 23:30 UTC on 2017-01-31 (the opening summary says 17:20 to 00:00); at least 5,000 projects, 5,000 comments, about 700 users | GitLab postmortem, data-loss section |
| GitLab backup mechanisms | `pg_dump` 9.2 failed against a 9.6 server and its failure mail was rejected; database hosts lacked Azure snapshots; both replica and primary directories were wiped; the LVM copy used was about 6 hours old | GitLab postmortem |
| AWS S3 trigger and recovery | 09:37 PST trigger; 13:18 index recovered; 13:54 placement recovered, 2017-02-28 | AWS S3 summary |
| Atlassian blast radius | 883 sites, 775 customers, 23 minutes (07:38 to 08:01 UTC) | Atlassian PIR |
| Atlassian detection | first ticket at 8 minutes, incident process at 39 minutes, cause linked at 75 minutes | Atlassian PIR, differences computed here |
| Atlassian restoration | up to 14 days; backups kept 30 days; restore point 5 minutes before deletion for most customers | Atlassian PIR |
| ShellCheck on the incident lines | SC2115 on `rm -rf "$ROOT/"*`, SC2114 on `rm -rf /usr /lib/x` | measured with ShellCheck 0.11.0, 2026-11-28 |
| Lab result | 49 tests passed | Bash 5.3.15 lab run, 2026-11-29 |

## Portability

S = specification or implementation source.
L = the Bash 5.3.15 lab run on 2026-11-29.
H = macOS hand probe on 2026-11-28.
M = historical shell-matrix observation from 2026-10.
Test 36 checks command substitution, test 37 checks the Bash mode and option, test 39 probes `pipefail`, test 40 checks expansion failure, and test 41 checks unmatched globs.

| Shell | `y=$(false; echo x)` under `set -e` | `set -o pipefail` | `${v:?}` in a non-interactive shell | Unmatched `./*` |
|---|---|---|---|---|
| POSIX.1-2024 | exits (S, XCU 2.15) | specified (S, XCU 2.9.2 and 2.15) | exits the containing shell or subshell (S, XCU 2.6.2 and 2.8.1) | literal (S, XCU 2.14.3) |
| macOS Bash 3.2.57 | continues with `x` (H) | supported (H) | exits with 127 in the `-c` probe (H) | |
| macOS `/bin/sh` (Bash 3.2.57 in POSIX mode) | exits (H) | supported (H) | exits with 127 in the `-c` probe (H) | |
| Bash 5.3.15 | continues (L) | supported (L) | aborts the subshell (L) | literal (L) |
| Bash 5.3 with `inherit_errexit` or POSIX mode | exits (L) | | | |
| zsh 5.9 native | exits (H) | supported (H) | exits with 1 in the `-c` probe (H) | `NOMATCH` error, status 1 (H) |
| zsh 5.9 `--emulate sh` | | `PIPE_FAIL` option (S, zsh 5.9 `Src/options.c`) | | literal, status 0 (H) |
| dash 0.5.13.5 (Homebrew) | exits (H) | supported (H) | exits with 2 in the `-c` probe (H) | |
| dash 0.5.12 | exits (S, `src/eval.c`) | absent upstream (S, `src/options.c`), backported in Debian trixie's `0.5.12-12` (S, package patches, as of 2026-11) | | |
| ksh93u+ 2012-08-01 (macOS `/bin/ksh`) | exits (H) | supported (H) | exits with 1 in the `-c` probe (H) | |
| ksh93u+m 1.0.10 | | supported (S, `sh.1`) | status 1 (S, `sh/macro.c`) | |
| mksh | | supported (S, Debian trixie manual) | | literal (S, Debian trixie manual) |
| yash 2.58.1 | | supported (S, `option.c`) | | literal with `null-glob` disabled (S, `expand.txt`) |
| posh 0.14.1 | | absent (S, `misc.c` option table) | | |
| BusyBox ash 1.37.0 | continues (S, `shell/ash.c`) | compiled in with `ASH_BASH_COMPAT` (S, `shell/ash.c`) | | |

Bash 5.3.20 hand probes gave status 1 for a script file or subshell and 127 for the top-level `-c` form of the expansion error.
Record the invocation form before alerting on that status.

Other divergences that change how a review reads a script or its logs, all from the shell matrix (M):

- posh 0.14.1 inherits `IFS` from the environment and aborts on an empty `"$@"` under `set -u`, so a "strict mode" header can itself cause an outage on a minimal-shell host; pass `${1+"$@"}`.
- `export x=$v` field-splits in posh 0.14.1, which does not treat `export` as a declaration utility.
- `sh -c 'cmd1; cmd2'` replaces the shell with the last command in bash 5.1 and later, zsh, ksh93, yash, and BusyBox ash, but forks it in dash, mksh, posh, and bash 4.4 and older, which changes what `$$` and the process tree show in an evidence capture.
- zsh does not field split unquoted parameters natively, so a script pasted into a zsh session behaves differently from the same script under `sh`.

Utilities used by the lab:

| Utility | Behavior relied on | Where it is established |
|---|---|---|
| `rm` operand `/` | POSIX.1-2024 `rm` refuses an operand that resolves to root; GNU defaults to `--preserve-root`; FreeBSD compares the operand with the string `/` | S (`rm.html`, coreutils `rm.c`, FreeBSD `rm.c`); BusyBox, uutils, and macOS in [[Safe-rm-and-Destructive-Operations]] |
| `rm --one-file-system` | skips descendant directories on a device different from their traversal root | S, GNU coreutils `remove.c` |
| `gzip -c`, `-t`, `-dc` | used by `backup.sh` and its tests | L, macOS gzip only; GNU, BusyBox, and Debian builds not measured here |
| `date +%s` | epoch seconds in the heartbeat | POSIX.1-2024 `date` delegates formatting to `strftime()`, which specifies `%s` under CX; the main heartbeat tests inject their clock with `NOW` |
| `grep -Fx`, `tr '[:upper:]' '[:lower:]'` | exact-line match in tests; case folding in `review-check.sh` | POSIX utilities options; L on macOS only |

## Worked example

Lab: [lab](../labs/23-incident-reviews-of-script-failures/).
The lab reproduces empty expansions, dropped statuses, silent backup success, wrong operands, and review-lint findings.
The case studies supply evidence for the recovery failures.
The removal tests use an argument recorder through `RM_CMD`.
`purge.sh` refuses to run when the recorder is absent (lab test 49).

`purge.sh` (verbatim) recreates the empty-root expansion in `unsafe` mode and illustrates two preconditions.

```sh
#!/bin/sh
# Reproduces the shape of the Steam for Linux steam.sh defect and two fixes.
# usage: purge.sh unsafe|guarded|marker
# RM_CMD must name the lab recorder. There is no default delete command.
mode=${1:-}
[ -n "${RM_CMD:-}" ] || {
  echo "purge: RM_CMD must name the argument recorder" >&2
  exit 2
}
# From steam.sh: when $0 has no slash, "${0%/*}" is $0 itself, cd fails, and ROOT is empty.
ROOT="$(cd "${0%/*}" && echo "$PWD")"
case $mode in
  unsafe)
    # shellcheck disable=SC2115 # the defect under study: ROOT can be empty, so this is /*
    "$RM_CMD" -rf "$ROOT/"*
    ;;
  guarded)
    "$RM_CMD" -rf "${ROOT:?ROOT is empty, refusing to delete}/"*
    ;;
  marker)
    if [ ! -f "$ROOT/.managed-by-purge" ]; then
      echo "purge: $ROOT has no marker file, refusing" >&2
      exit 3
    fi
    "$RM_CMD" -rf "${ROOT:?ROOT is empty, refusing to delete}/"*
    ;;
  *)
    echo "usage: purge.sh unsafe|guarded|marker" >&2
    exit 2
    ;;
esac
```

`shim-rm.sh` (verbatim) is the recorder that replaces `rm`:

```sh
#!/bin/sh
# Test double for rm: append each argument to the file named by RM_LOG, one per line, and delete nothing.
# The lab points RM_CMD at this script so a destructive command can be observed safely.
: "${RM_LOG:?RM_LOG must name the log file}"
for arg in "$@"; do
  printf '%s\n' "$arg" >>"$RM_LOG"
done
```

These steps are a simplified excerpt of lab tests 1 and 2.
Test 1 compares the entire argument list in order.
Test 2 confirms `/etc` and `/usr` appear, the literal `/*` is absent, and no logged operand points into the application directory.

```sh
# started by absolute path: ROOT is the script's directory
run_lab "$T/app/purge.sh" unsafe
expect_log -rf "$T/app/a" "$T/app/b c" "$T/app/purge.sh"

# started by a bare name: "${0%/*}" is "purge.sh", cd fails, ROOT is empty, "$ROOT/"* is /*
cd "$T/app"
run_lab purge.sh unsafe
# the log now holds -rf followed by the entries of /, for example /etc and /usr
```

`safe-rm.sh` (verbatim) checks all operands before handing them to the removal command.

```sh
#!/bin/sh
# safe-rm.sh PATH...: remove PATH... only when every operand resolves inside SAFE_RM_ROOT.
# Environment:
#   SAFE_RM_ROOT  required; an absolute path to a directory at least two levels deep
#   SAFE_RM_MAX   maximum number of operands (default 20)
#   RM_CMD        the delete command (default rm; the lab substitutes a test double)
# Refusals exit 64 and delete nothing: the check runs over all operands before the first deletion.
die() {
  printf 'safe-rm: %s\n' "$*" >&2
  exit 64
}

root_in=${SAFE_RM_ROOT:-}
[ -n "$root_in" ] || die "SAFE_RM_ROOT is not set"
case $root_in in
  /*) ;;
  *) die "SAFE_RM_ROOT must be absolute: $root_in" ;;
esac
root=$(cd -P -- "$root_in" 2>/dev/null && pwd -P) || die "SAFE_RM_ROOT is not a directory: $root_in"
case ${root#/} in
  */*) ;;
  *) die "SAFE_RM_ROOT is too shallow: $root" ;;
esac

max=${SAFE_RM_MAX:-20}
[ "$#" -gt 0 ] || die "no operands"
[ "$#" -le "$max" ] || die "$# operands exceeds SAFE_RM_MAX=$max"

for p in "$@"; do
  [ -n "$p" ] || die "empty operand"
  case $p in
    /*) ;;
    *) die "operand must be absolute: $p" ;;
  esac
  case $p in
    */) die "operand ends with a slash: $p" ;;
    *) ;;
  esac
  case /$p/ in
    */../* | */./*) die "operand has a . or .. component: $p" ;;
    *) ;;
  esac
  parent=${p%/*}
  [ -n "$parent" ] || parent=/
  phys=$(cd -P -- "$parent" 2>/dev/null && pwd -P) || die "cannot resolve the parent of: $p"
  case $phys/ in
    "$root"/*) ;;
    *) die "outside SAFE_RM_ROOT: $p" ;;
  esac
done

exec "${RM_CMD:-rm}" -rf -- "$@"
```

The following simplified excerpts from `backup.sh` show the pipeline and the guarded publication path.
The safe path uses a single writer in a trusted output directory, and `check` observes only heartbeat freshness.

```sh
# unsafe: the pipeline status is gzip's, so a failing dump exits 0
"$DUMPER" | gzip -c >"$out"

# safe: each step is checked before the next one runs, the heartbeat comes last
"$DUMPER" >"$out.raw" || fail "dump command failed"
[ -s "$out.raw" ] || fail "dump is empty"
gzip -c "$out.raw" >"$out.tmp" || fail "gzip failed"
gzip -t "$out.tmp" || fail "compressed file does not verify"
stamp=$(now) || fail "cannot read clock"
valid_seconds "$stamp" || fail "invalid clock value"
mv "$out.tmp" "$out" || fail "rename failed"
```

For same-filesystem replacement, `rename()` keeps an existing destination visible as either the old file or the new file. [POSIX.1-2024 rename()](https://pubs.opengroup.org/onlinepubs/9799919799/functions/rename.html)
The archive rename and the heartbeat update are separate operations, so a crash between them can leave a valid new archive with an old heartbeat.
A production monitor can use an immutable generation and a manifest that binds its generation ID, checksum, and completion time.

Captured on 2026-11-29 using `LAB_SHELL=bash` with Bash 5.3.15 and bats-core 1.14.0 on macOS.

```text
1..49
ok 1 purge unsafe, started by absolute path, deletes only the script's own directory
ok 2 purge unsafe, started by a bare script name, expands to the entries of the filesystem root
ok 3 the empty ROOT comes from a failed cd inside the command substitution
ok 4 purge guarded refuses an empty ROOT and runs nothing
ok 5 purge guarded still works when ROOT is set
ok 6 purge marker refuses a directory without the marker file, even with a correct ROOT
ok 7 purge marker refuses when ROOT is empty because the filesystem root has no marker
ok 8 purge marker proceeds when the marker file exists
ok 9 purge rejects an unknown mode with status 2
ok 10 an unquoted path with a stray space reaches rm as two operands
ok 11 safe-rm accepts operands inside the root and passes them to rm after --
ok 12 safe-rm refuses the Bumblebee operands
ok 13 safe-rm refuses a shell-expanded glob of the filesystem root
ok 14 safe-rm refuses the whole call when only one operand is outside the root
ok 15 safe-rm refuses the root itself
ok 16 safe-rm refuses a sibling directory that shares the root's name as a prefix
ok 17 safe-rm refuses a dot-dot component that would escape the root
ok 18 safe-rm refuses a path that reaches outside through a symlink, and accepts the symlink itself
ok 19 safe-rm refuses empty, relative, and trailing-slash operands
ok 20 safe-rm caps the number of operands
ok 21 safe-rm needs a root that is set, absolute, existing, and not shallow
ok 22 backup unsafe exits 0 and leaves an empty archive when the dump fails at once
ok 23 backup unsafe exits 0 and keeps a truncated archive when the dump dies midway
ok 24 backup safe fails and leaves no archive, marker, or temp file when the dump fails
ok 25 backup safe publishes a verified archive and a marker when the dump succeeds
ok 26 backup safe refuses an empty dump
ok 27 backup check distinguishes valid markers from missing, stale, and invalid ones
ok 28 backup rejects a missing operand and an unknown mode with status 2
ok 29 fake-dump rejects an unknown mode
ok 30 set -e exits on a plain failing command
ok 31 set -e is ignored for an if condition, including inside a function the condition calls
ok 32 set -e is ignored for the left side of && but not for its last command
ok 33 set -e is ignored for a command negated with !
ok 34 set -e exits the subshell but not the shell when a subshell is a pipeline stage
ok 35 export X=$(false) masks the failure but a separate assignment does not
ok 36 command substitution inherits errexit according to the shell and mode
ok 37 bash POSIX mode and inherit_errexit preserve errexit inside substitutions
ok 38 without pipefail the pipeline status is the last command's
ok 39 pipefail selects the rightmost failure and can be feature-detected on older shells
ok 40 a null or unset parameter with the colon-question operator ends a non-interactive shell
ok 41 an unmatched glob stays literal in POSIX shells and is an error in native zsh
ok 42 a failed cd does not stop a script that is not running under set -e
ok 43 a missing command is status 127 and a non-executable file is status 126
ok 44 review-check accepts a complete review
ok 45 review-check reports a missing section and a missing prevent item
ok 46 review-check reports an item without an owner, a date, or a valid type
ok 47 review-check rejects action items that rely on vigilance and blame language
ok 48 review-check reports an unreadable file with status 2
ok 49 purge refuses to run without an explicit recorder
```

## Pitfalls

> [!warning] Stopping at "human error"
> Trigger: the review's last "why" is "an engineer typed the wrong thing".
> Symptom: the action item is "be more careful", the next engineer faces the same ambiguous prompt, and the class recurs.
> Fix: continue until the answer is a system property.
> GitLab's analysis ended at "there was no ownership" and its fix list changed the shell prompt, backups, and runbooks; the SRE chapter's rule is that you cannot "fix" people.
> `review-check.sh` flags `human error`, `operator error`, `careless`, and vigilance-worded action items (lab test 47).

> [!warning] Fixing one script instead of the class
> Trigger: a patch to the file named in the incident.
> Symptom: the same shape lives in other scripts; Steam (2015) and Bumblebee (2011) are four years apart and the same family of defect, and a commenter on the Steam issue links the Bumblebee one.
> Fix: derive a mechanical sweep from the mechanism (`shellcheck -i SC2115,SC2114 -f gcc` over the estate) and make those codes errors in CI; see [[ShellCheck-Warning-Families]].

> [!warning] Believing the canary
> Trigger: "the first production batch was fine".
> Symptom: Atlassian's first run on 30 sites succeeded and the second run, with a different input list, deleted 883 whole sites.
> Fix: a canary validates the tool, not the next input; re-validate the kind and count of every batch's input, and stop on the first element that fails the check.

> [!warning] A staging pass that cannot fail
> Trigger: a test environment that does not contain the production identifiers.
> Symptom: staging lacked the production IDs needed to expose the type error (Atlassian).
> Fix: add a read-only mode that resolves every input against production and prints kind, name, and count, and make approval of that output a precondition (see [[Dry-Run-and-Apply]]).

> [!warning] One notification channel
> Trigger: a cron job whose only failure signal is an email.
> Symptom: GitLab's backup job failed and its failure mail was rejected, delaying discovery until recovery.
> Fix: make the job write a success marker and alarm on its absence or age (`backup.sh check`), verify the artifact, and test restores on a schedule.

> [!warning] The pipeline that launders a failure
> Trigger: `producer | compressor > file` with no `pipefail` and a heartbeat on the next line.
> Symptom: exit 0, a valid empty archive, a green dashboard (lab tests 22 and 23).
> Fix: write the producer's output to a file, check its status, then compress; or enable `pipefail` where `set -o pipefail` succeeds and keep the artifact checks anyway.

> [!warning] Reviewing without reproducing
> Trigger: a theory the team agrees on without a run.
> Symptom: Valve's reproduced failure used a bare script name, while the reporter recalled launching `steam` from a customized shell.
> Fix: replay the real script with a recorder in place of the destructive command and recorded inputs; if it cannot be replayed, record that as the finding.

> [!warning] A guard mistaken for recovery
> Trigger: shipping `safe-rm.sh` and closing the review.
> Symptom: GitLab ran the right removal command on the wrong host.
> Operand checks alone cannot identify which host owns the data, and GitLab prioritized improving disaster recovery.
> Fix: ship both a guard for the known class and a tested recovery path, and say in the review which one bounds which scenario.

> [!warning] Reading exit codes in the wrong shell
> Trigger: an alert on exit status 143 for "killed by SIGTERM".
> Symptom: the same kill reports 143 in most shells, 271 in ksh93, and 399 in yash (128+15, 256+15, 384+15; measured in the shell matrix), so the alert misses hosts that use those shells.
> Fix: record the shell and version in the evidence bundle and decode statuses through a table keyed by shell, or run the job under one pinned shell.

> [!warning] Treating `set -e` as the control
> Trigger: "the script has `set -e`" offered as the reason a failure could not have gone unnoticed.
> Symptom: `-e` was suppressed by the surrounding `if`, `&&`, or pipeline context, or cleared inside a command substitution by the chosen shell (lab tests 31 to 37).
> Fix: replay the failing statement in its real context before accepting the claim, and prefer explicit checks at the points that matter.

## Security and robustness

- A guard is a safety net against mistakes, not a security boundary.
  `safe-rm.sh` resolves each operand's parent and then execs `rm`, so there is a window in which a path can change between the check and the use; against an adversary who controls the tree, use a privilege boundary instead (a dedicated user that cannot write outside the working area, or a sandbox).
- Least privilege bounds the blast radius more reliably than any command check.
  The Steam reporter lost "everything owned by my user" because the launcher ran as the account that owned the data; a cleanup that runs as a separate user owning only its cache cannot reach the rest.
- Evidence capture must not collect secrets.
  Prefer an allowlist of environment fields collected at the source, and capture traced commands only where the argument values are safe to store.
  Restrict and expire raw evidence separately from the redacted review.
- Public reviews need redaction decisions made up front.
  GitLab's working document first contained the engineer's name; the postmortem says names will be redacted in future cases.
  Customer names and contact details do not belong in a public review.
- Reproduction must never run the destructive command, even "just once" against a copy: use the recorder, a scratch directory created with `mktemp -d`, and inputs under your control.
- Review artifacts are inputs to tooling.
  If `review-check.sh` or a ledger is fed free text, treat the text as data: the lab script never uses an unquoted expansion on it and never evaluates it.

## The principal's view

Decide how much protection comes from preventing the class, detecting a bad outcome, and recovering after it.
GitLab, AWS, and Atlassian invested in recovery changes after their incidents.
Use the rehearsed recovery path to cover the wider set of failures that leave the underlying data and dependencies recoverable.
Guards are still worth their cost for a narrow, known, high-frequency class: they are cheap, they fail at the author's desk, and a lint code such as SC2115 costs nothing per script once enabled.
The friction is the trade-off, and so is false confidence: a wrapper that checks operands says nothing about the wrong host, the wrong environment, or a restore that has never run.

Operationally, a principal does five things.
They set the review trigger criteria in advance, including the script-specific ones, so a "nothing was lost" near miss still produces a review and a class entry.
They require an owner, a verification criterion, and a rollout target for each action item, then audit closure against those three fields.
They keep a ledger by class (expansion, status, silent success, target, recovery) and prioritize estate-wide controls by recurrence, exposure, and consequence.
They route the output: lint rules to [[Org-Shell-Standards-and-Lint-Rollout]], wrappers and defaults to [[Golden-Paths-for-Automation]], pattern counts to [[Shell-Estate-Inventory-and-Risk-Ranking]], and missing owners to [[Ownership-and-On-Call-for-Scripts]].
They watch for review fatigue: below the trigger threshold the right output is a lint rule or a test, not a document.

Use a different tool when the failure class is intrinsic to shell.
Atlassian's failure was a missing type distinction between a site ID and an app ID; shell has no types, so a script that handles identifiers of several kinds against a destructive API belongs in a language where the kind is part of the value, or behind a typed client that rejects the wrong kind (see [[Migrating-Shell-to-Real-Languages]]).
Likewise, for operations whose blast radius is a production system, prefer a plan-and-apply tool with a reviewable plan over a script that decides and acts in one step.
The next question for the organization is whether to build such tooling or buy it, which is [[Build-versus-Buy-for-Tooling]].

## Interview questions

> [!question] L5: What does this print, and why?
>
> ```sh
> set -e
> f() { false; echo reached; }
> if f; then echo then; fi
> ```
>
> > [!success]- Answer
> > It prints `reached` and then `then`.
> > POSIX.1-2024 XCU 2.15 says `-e` is ignored for the compound list after `if`, and the rule extends to a function called there, so `false` inside `f` does not exit the shell.
> > The POSIX application usage warns against relying on `set -e` within functions for this reason.
> > Lab test 31 asserts this output.
> >
> > Follow-up: how would you make a failure inside `f` matter? (Call `f` as a statement and not as a condition, or check `false || return` explicitly.)

> [!question] L5: Why does `set -e; export X=$(false); echo continued` print `continued`, while `X=$(false); export X` does not?
>
> > [!success]- Answer
> > The status of a simple command that is only an `export` is the status of `export`, which succeeded in setting `X` to the empty string.
> > The failed substitution is masked.
> > In the two-statement form the assignment `X=$(false)` takes the substitution's status, 1, and `set -e` exits.
> > POSIX.1-2024 XCU 2.15 export, application usage, recommends exactly the split form.
> > Lab test 35.
> >
> > Follow-up: which other builtins behave like `export` here? (`readonly`, and in some shells `local`, `declare`, and `typeset`; BashFAQ/105 lists them for bash.)

> [!question] L5: In `purge.sh`, what is `"${0%/*}"` when the script is started as `sh purge.sh`, and why does it matter?
>
> > [!success]- Answer
> > It is `purge.sh`: removing the shortest suffix that matches `/*` removes nothing when `$0` contains no slash.
> > `cd purge.sh` then fails, the `&&` skips the `echo`, and `ROOT` is empty.
> > The glob becomes `/*`, which expands to the matching entries directly under `/`.
> > Lab tests 2 and 3.
> >
> > Follow-up: which three independent guards stop it? (`${ROOT:?}`, a marker-file precondition, and a wrapper that refuses operands outside an allowed root.)

> [!question] L6: Debug this backup script: the dashboard is green, and the restore found an empty file.
>
> ```sh
> #!/bin/sh
> pg_dump "$DB" | gzip -c >"$OUT"
> curl -fsS "$HEARTBEAT_URL"
> ```
>
> > [!success]- Answer
> > The pipeline's status is `gzip`'s, so a failing `pg_dump` can yield zero and publish a valid gzip stream of an incomplete dump.
> > The following `curl` still runs and can set the script's final exit status.
> > POSIX.1-2024 XCU 2.9.2 defines the status without `pipefail` as that of the last command.
> > Dump to a file and check its status, refuse an empty file, compress and test with `gzip -t`, rename atomically, and send the heartbeat only after those steps.
> > Where `set -o pipefail` succeeds, explicitly check the pipeline's status before calling `curl`.
> > Test the archive and restore independently of that status.
> > Lab tests 22 to 25.
> >
> > Follow-up: why does `set -e` not rescue the original? (The pipeline status is 0, so there is no failure for `-e` to see.)

> [!question] L6: Walk Valve's Steam reproduction as a defense-in-depth review. Which layers could have stopped it?
>
> > [!success]- Answer
> > SC2115 can flag the dangerous expression, `${STEAMROOT:?}` can stop the empty expansion, and a managed-directory precondition can reject an unexpected root.
> > The launch identity's permissions bound what a bad invocation can reach, and tested backups bound what it can lose.
> > `rm` root protection does not fire, because after expansion no operand is `/`; `set -u` does not fire, because the variable is set to the empty string.
> > The review would rank the lint and the checked expansion as the cheap, org-wide controls and the separate account as the one that bounds the damage.
> >
> > Follow-up: which would you mandate estate-wide, and what would it cost? (The lint codes as errors; the cost is a one-time sweep and some suppressions with reasons.)

> [!question] L6: What separates an action item that will change something from one that will not, in a rule you could automate?
>
> > [!success]- Answer
> > It has a type that names a control (`prevent`, `detect`, `mitigate`), a named owner, a due date, and a verification that can fail, and it does not depend on people remembering.
> > A linter can check the structure and reject phrases such as "be more careful", which is what `review-check.sh` does (lab tests 44 to 47), and can require at least one `prevent` item per review.
> > It cannot judge whether the control actually covers the mechanism, so a human reviewer still checks that.
> >
> > Follow-up: how would you measure whether the program works? (Recurrence per class after a `prevent` item closes, time to detect, time to restore, and closure rate.)

> [!question] L6: Atlassian's first production run on 30 sites succeeded and staging passed, yet the second run deleted 883 sites, so what control would have stopped it?
>
> > [!success]- Answer
> > The failure was in the input, not the code: the list held site IDs where app IDs belonged, and the API accepted both kinds.
> > Require a read-only plan that resolves every ID to its kind, name, and count.
> > Reject the wrong kind, cap the number and rate of deletions, retain a recovery window, and include the input file in review.
> > Staging could not catch it because the IDs did not exist there, and the canary run had different, correct IDs.
> >
> > Follow-up: where would you put the type check? (In the API, which is the only place every caller passes through, and also in the script's plan step.)

> [!question] L7+: GitLab chose to improve recovery rather than block dangerous commands, so when is that right and when would you add guards anyway?
>
> > [!success]- Answer
> > Recovery is general: it covers disk corruption, the wrong host, and mistakes nobody anticipated, while a guard covers one imagined class and an alias on `rm` protects only that command.
> > Guards are cheap and fail early for a known, frequent, irreversible class, such as an empty variable in a recursive delete, and a lint code costs nothing per script.
> > Decide by reversibility and blast radius: for irreversible or cross-system actions require both a guard and a tested recovery; for local, reversible work a lint is enough.
> > Also say which scenario each one bounds in the review, so neither is mistaken for the other.
> >
> > Follow-up: what evidence would convince you a restore path is real? (A recorded, timed restore from the production backup into an isolated environment, repeated on a schedule.)

> [!question] L7+: Design the incident-learning loop for an estate of five thousand scripts across many teams.
>
> > [!success]- Answer
> > Triggers defined in advance, including script-specific ones (destructive run exceeded input, success reported for nothing, unowned script involved).
> > A short template that forces classification and requires typed action items, linted by a tool, with a blameless review step and a searchable archive.
> > A ledger keyed by failure class that feeds three consumers: lint rules and CI gates, golden-path defaults, and the estate inventory's risk ranking.
> > Metrics by class, not by script: recurrence after closure, time to detect, time to restore, share of detections by monitoring.
> > Guard against fatigue by routing small incidents to a lint or test instead of a document, and audit `prevent` item closure quarterly.
> >
> > Follow-up: how do you handle a team that has no on-call? (That is the ownership gap from [[Ownership-and-On-Call-for-Scripts]]; assign an owning team before the script is allowed to run in production.)

> [!question] L7+: A script has now caused two incidents in the same class, so do you patch it, add controls, or rewrite it?
>
> > [!success]- Answer
> > Ask whether the class is intrinsic to shell.
> > Missing types (site ID versus app ID), structured data, concurrency, and heavy parsing are intrinsic, and a rewrite or a typed client is justified (see [[Migrating-Shell-to-Real-Languages]]).
> > Empty-variable deletes, dropped statuses, and missing heartbeats are fixable in place with a wrapper, a lint, and a verification step, and a rewrite would reintroduce the same bugs in a new language.
> > Recurrence warrants a control that covers the exposed entry points.
> > Whether to migrate depends on the blast radius and whether the current interface can enforce the needed invariants.
> >
> > Follow-up: what would make you refuse a rewrite? (No tests to port, no owner, or the failure being in the environment and not the code.)

## Related

Prerequisites: [[Ownership-and-On-Call-for-Scripts]]

Next: [[Build-versus-Buy-for-Tooling]]

See also: [[Shell-Estate-Inventory-and-Risk-Ranking]], [[Org-Shell-Standards-and-Lint-Rollout]], [[Golden-Paths-for-Automation]], [[Migrating-Shell-to-Real-Languages]], [[Safe-rm-and-Destructive-Operations]], [[Error-Handling-Patterns]], [[Exit-Code-Contracts]], [[Unofficial-Strict-Mode-Critique]], [[errexit-Semantics-and-Exceptions]], [[Pipelines-and-And-Or-Lists]], [[Null-versus-Unset]], [[Pathname-Expansion]], [[Dry-Run-and-Apply]], [[Runbooks-as-Tested-Scripts]], [[Mocking-Commands-via-PATH]], [[ShellCheck-Warning-Families]], [[cron]]

## Further reading

- POSIX.1-2024 XCU 2, Shell Command Language (https://pubs.opengroup.org/onlinepubs/9799919799/utilities/V3_chap02.html): 2.6.2 parameter expansion, 2.8.1 consequences of errors, 2.8.2 exit status, 2.9.2 pipelines, 2.14.3 filename patterns, and 2.15 `set` and `export` are the text behind every mechanism above.
- POSIX.1-2024 `rm` (https://pubs.opengroup.org/onlinepubs/9799919799/utilities/rm.html): the operand rules for dot, dot-dot, and the root directory.
- Google SRE book, "Postmortem Culture: Learning from Failure" (https://sre.google/sre-book/postmortem-culture/): triggers, blamelessness, review criteria, and the "No Postmortem Left Unreviewed" practice.
- GitLab, "Postmortem of database outage of January 31" (https://about.gitlab.com/blog/postmortem-of-database-outage-of-january-31/): a complete example of silent backup failure, the Five Whys, and a recovery-first action list.
- AWS, "Summary of the Amazon S3 Service Disruption in the Northern Virginia (US-EAST-1) Region" (https://aws.amazon.com/message/41926/): a tool-level fix for a wrong-input command.
- Atlassian, "Post-Incident Review on the Atlassian April 2022 outage" (https://www.atlassian.com/engineering/post-incident-review-april-2022-outage): the script, the input data, the staging gap, and the restoration timeline.
- Steam for Linux issue 3671 (https://github.com/ValveSoftware/steam-for-linux/issues/3671): the report and the theories about `rm -rf "$STEAMROOT/"*`.
- Bumblebee issue 123 (https://github.com/MrMEEE/bumblebee-Old-and-abbandoned/issues/123): a single stray space in a recursive delete.
- GNU coreutils `rm.c` (https://raw.githubusercontent.com/coreutils/coreutils/master/src/rm.c): `--preserve-root` defaulting to true and the `--one-file-system` semantics.
- FreeBSD `bin/rm/rm.c` (https://cgit.freebsd.org/src/plain/bin/rm/rm.c): `checkdot()` and `checkslash()`, the exact scope of the BSD root check.
- [GNU Bash 4.4 release announcement](https://lists.gnu.org/archive/html/info-gnu/2016-09/msg00012.html) documents `inherit_errexit` and POSIX mode.
- [BusyBox 1.37.0 release source](https://busybox.net/downloads/busybox-1.37.0.tar.bz2) contains ash's `evalbackcmd()` and its conditional `pipefail` option.
- dash 0.5.12 preserves `-e` in its substitution evaluator, and Debian trixie ships a patch adding `pipefail`. [dash evaluator](https://raw.githubusercontent.com/herbertx/dash/v0.5.12/src/eval.c), [Debian dash patches](https://sources.debian.org/patches/dash/0.5.12-12/)
- The zsh option documentation and 5.9 source identify `PIPE_FAIL` and the emulation default for `NOMATCH`. [zsh options](https://zsh.sourceforge.io/Doc/Release/Options.html), [zsh 5.9 option table](https://raw.githubusercontent.com/zsh-users/zsh/zsh-5.9/Src/options.c)
- Release manuals and source document where `pipefail` is available. [ksh93u+m manual](https://raw.githubusercontent.com/ksh93/ksh/v1.0.10/src/cmd/ksh93/sh.1), [mksh manual](https://manpages.debian.org/trixie/mksh/mksh.1.en.html), [yash option table](https://raw.githubusercontent.com/magicant/yash/2.58.1/option.c), [posh option table](https://sources.debian.org/data/main/p/posh/0.14.1/misc.c)
- [The Google SRE Workbook](https://sre.google/workbook/postmortem-culture/) gives incident examples with tracked, prioritized actions that have observable completion criteria.
