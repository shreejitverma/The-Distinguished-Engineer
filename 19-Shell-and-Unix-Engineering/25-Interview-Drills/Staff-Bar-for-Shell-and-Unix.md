---
type: problem
track: [sde, distinguished]
level:
status: solid
last_reviewed:
sources:
  - "https://pubs.opengroup.org/onlinepubs/9799919799/utilities/V3_chap02.html"
  - "https://pubs.opengroup.org/onlinepubs/9799919799/functions/rename.html"
  - "https://pubs.opengroup.org/onlinepubs/9799919799/functions/open.html"
  - "https://pubs.opengroup.org/onlinepubs/9799919799/functions/mkdir.html"
  - "https://pubs.opengroup.org/onlinepubs/9799919799/functions/write.html"
  - "https://pubs.opengroup.org/onlinepubs/9799919799/functions/fsync.html"
  - "https://pubs.opengroup.org/onlinepubs/9799919799/functions/kill.html"
  - "https://pubs.opengroup.org/onlinepubs/9799919799/utilities/mv.html"
  - "https://pubs.opengroup.org/onlinepubs/9799919799/utilities/xargs.html"
  - "https://pubs.opengroup.org/onlinepubs/9799919799/utilities/kill.html"
  - "https://pubs.opengroup.org/onlinepubs/9799919799/basedefs/limits.h.html"
  - "https://pubs.opengroup.org/onlinepubs/9799919799/idx/utilities.html"
  - "https://man7.org/linux/man-pages/man2/rename.2.html"
  - "https://man7.org/linux/man-pages/man2/open.2.html"
  - "https://man7.org/linux/man-pages/man2/execve.2.html"
  - "https://man7.org/linux/man-pages/man2/flock.2.html"
  - "https://man7.org/linux/man-pages/man7/pipe.7.html"
  - "https://mirrors.kernel.org/gnu/bash/bash-5.3.tar.gz"
  - "https://git.kernel.org/pub/scm/utils/dash/dash.git/plain/src/eval.c"
  - "https://github.com/ValveSoftware/steam-for-linux/issues/3671"
  - "https://about.gitlab.com/blog/postmortem-of-database-outage-of-january-31/"
  - "https://services.nvd.nist.gov/rest/json/cves/2.0?cveId=CVE-2014-6271"
  - "https://pubs.opengroup.org/onlinepubs/9799919799/utilities/wait.html"
  - "https://zsh.sourceforge.io/Doc/Release/Parameters.html"
  - "https://man7.org/linux/man-pages/man5/proc.5.html"
  - "https://api.github.com/repos/ValveSoftware/steam-for-linux/issues/3671/comments"
---

# Staff Bar for Shell and Unix

> [!summary] Claim
> A staff-level answer about shell and Unix names the invariant at risk (status, visibility, exclusion, cleanup, bounds, trust), the one system call or specification rule that enforces it, the exact way it fails, and the point where the shell should stop.

Part of [Interview Drills](README.md) in [Shell and Unix Engineering](../README.md).

## TL;DR

- Mechanism: every production-shell failure is a broken invariant that the kernel or POSIX can enforce with one primitive - `rename(2)` for visibility, `open(2)` with `O_EXCL` for exclusion, `wait` for status, signal delivery rules for cleanup, `execve(2)` limits for size, quoting and `--` for trust.
- Rule: before writing or approving a script, state the six invariants it must hold and the primitive behind each, then prove each with a probe that fails when the claim is false.
- Trap: `set -e`, `pipefail`, and `trap ... EXIT` are not guarantees; POSIX.1-2024 exempts whole classes of commands from `-e`, defers traps while a foreground child runs, and only says the `EXIT` trap "may" run on a fatal signal.
- Portability fact: the POSIX.1-2024 utilities index lists `xargs`, `readlink`, and `realpath` but not `mktemp`, `flock`, or `sync`, and `zsh` treats the names `path` and `status` as special parameters, so a "portable" script fails on the tools and variable names it takes for granted.
- When not to use it: stop at shared mutable state across hosts, crash-durable writes, stale-lock takeover, structured data, or anything whose failure needs an exception with context; use a real language or a supervisor.

## Mental model

```mermaid
flowchart TD
  A["Script or one-liner under review"] --> B{"Which invariant can break?"}
  B --> C1["Status truth<br/>pipefail, set -e, wait"]
  B --> C2["Atomic visibility<br/>rename(2) on one filesystem"]
  B --> C3["Exclusion<br/>mkdir, O_EXCL, flock(2)"]
  B --> C4["Cleanup on every exit<br/>trap TERM, wait"]
  B --> C5["Bounded resources<br/>ARG_MAX, PIPE_BUF, xargs"]
  B --> C6["Input is data<br/>--, ./, the :? guard"]
  C1 --> D{"Does one POSIX or kernel<br/>primitive enforce it?"}
  C2 --> D
  C3 --> D
  C4 --> D
  C5 --> D
  C6 --> D
  D -- "yes" --> E["Keep the shell and add a probe<br/>that fails if the claim is false"]
  D -- "no" --> F["Stop: move to a real language,<br/>a supervisor, or a database lock"]
```

The review starts at the top: a script is not judged by whether it works once but by which invariant an adversarial schedule, a full disk, a signal, or an empty variable could break.
Each of the six branches is a place where the shell's default is weaker than the author assumes, and each has a named primitive underneath.
The decision diamond is the staff-level move: if a single primitive enforces the invariant (a rename, an exclusive create, a null-signal check, a `${var:?}` guard), the shell is the right tool and the answer is a probe; if none does (stale-lock takeover, crash durability, cross-host exclusion), the correct answer is to leave the shell, and saying so is part of the bar.

## How it works

### What the bar measures

The same prompt ("review this deploy script") is answered at three depths.
The interviewer listens for how far down the chain of mechanism the candidate goes before reaching for a tool.

| Invariant | L5 answer | L6 answer | L7+ answer |
| --- | --- | --- | --- |
| Status truth | Use `set -e` | Knows the `-e` exemptions and `pipefail`, and where each is missing | Designs so no failure depends on `-e`: explicit checks at the boundaries that matter, and a probe that the failure is observed |
| Atomic visibility | Write then move | Temp file in the same directory, because `rename(2)` cannot cross filesystems | Also says what rename does not give: durability, and the reader that already has the old file open |
| Exclusion | A lock file | `mkdir` or `set -C`, and why `[ -e f ] && touch f` is a race | Kernel-released locks (`flock(2)`), why stale-lock takeover from shell is racy, and when to use a supervisor |
| Cleanup | `trap ... EXIT` | Also traps `INT` and `TERM`, and knows a foreground child defers the trap | Knows `EXIT` on a fatal signal is only "may" in POSIX, re-raises the signal, and uses `wait` so traps run promptly |
| Bounds | Avoid huge loops | `E2BIG`, `xargs`, `find -exec ... {} +`, `-0` | Quotes the real limits for the target platform and derives batch sizes from them rather than guessing |
| Trust | Quote variables | `--`, `./` prefixes, `${var:?}`, no `eval` | Treats the environment, filenames, and argv as hostile inputs; cites the incidents; writes the probe |

### 1. Status truth: where a failure is lost

A pipeline is not a single process.
POSIX.1-2024 XCU 2.9.2 says the shell waits for the last command and "may also wait for all commands", and defines the status: with `pipefail` off it is the status of the rightmost command; with `pipefail` on it is zero if every command returned zero, otherwise the status of the rightmost command that returned non-zero.
It also fixes the timing: the shell uses the `pipefail` setting "at the time it begins execution of the pipeline", so `command1 | set -o pipefail` leaves the status of `command1` irrelevant (POSIX.1-2024 XCU 2.9.2).
`pipefail` is in POSIX.1-2024 (the change history in the `set` page records Austin Group Defect 789, "adding -o pipefail"), so older shells that lack it are not wrong, only older.

In bash-5.3 the mechanism is visible: `stop_pipeline` in `jobs.c` copies the option into the job (`if (pipefail_opt) newjob->flags |= J_PIPEFAIL`), and `raw_job_exit_status` walks every process of a `J_PIPEFAIL` job keeping the last non-success status, which is exactly the rightmost-failure rule (bash-5.3 jobs.c, `stop_pipeline`, `raw_job_exit_status`).
Without the flag it returns the status of the last process only.
Two details bound the guarantee: a stage killed by a signal has a status above 128 that differs by shell (see Portability), and a stage that fails after the pipeline's last reader has exited is invisible unless `pipefail` is on.

`set -e` is weaker than its reputation.
POSIX.1-2024 XCU 2.15 (the `set` utility, option `-e`) lists the exceptions: a failure inside a multi-command pipeline or a command substitution does not exit the shell, only "the failure of the pipeline itself"; and `-e` "shall be ignored" in the condition of `while`, `until`, `if`, `elif`, in a pipeline starting with `!`, and in "any command of an AND-OR list other than the last".
The standard's own example is the staff-level tell: `set -e; (false; echo one) | cat; echo two` prints `two`, because the subshell exits but the pipeline status is zero (POSIX.1-2024 XCU 2.15, `set`).
Its APPLICATION USAGE says writers "should avoid relying on set -e within functions": in `start || echo >&2 failed`, `-e` is ignored inside `start`, so a failing first command does not stop the function and its status becomes zero.
The lab's `errexit-function` probe reproduces exactly this, and `errexit-andlist` adds the reverse trap: a failed AND list at top level is exempt, and the same list as the last command of a function makes the call fail and ends the script in every matrix shell except posh 0.14.1, which exempts it there too.

The implementations show where the rule lives.
dash threads a context flag, `EV_TESTED`, down the evaluation tree: `evaltree` passes it to the operand of `!`, to an `if` condition, and to the left side of `&&` and `||`, and after a simple command, pipeline, or subshell it runs `if (eflag && (~flags & checkexit) && status) goto exexit;`, which raises `EXEND` only when the flag is absent (dash eval.c, `evaltree`; dash master as fetched 2026-11-28).
`evalfun` evaluates a function body with `flags & EV_TESTED`, so a function called from an `if` inherits the exemption, which is the standard's `start || echo` example in code (dash eval.c, `evalfun`).
bash-5.3 keeps a flag, `exit_immediately_on_error`, and consults it in `execute_command_internal` after each command, with extra care for `invert` (`!`) and `ignore_return` (bash-5.3 execute_cmd.c, `execute_command_internal`).

A different class of loss is the assignment that hides a status.
With a command name present, the status is the command's: `export w="$(false)"` runs `export`, which succeeds, so the status is 0, while the plain assignment `v=$(false)` carries the substitution's status 1 (the `mask` probe prints `plain:1` then `export:0`).
This is why staff reviews split `local`/`export` from the assignment that can fail.

The bar at L7+: the candidate does not defend `set -e`; they list the places a failure must be checked explicitly, and they ask what observes a silent failure.
The incident behind that instinct is the GitLab database outage of 2017-01-31: the backup job ran `pg_dump` 9.2 against a PostgreSQL 9.6 database, which "results in pg_dump producing an error, terminating the backup procedure", failure notifications went out by email that the receiver rejected because DMARC was not enabled for them, and "the S3 bucket was empty" when the backups were needed, after about 300 GB of the primary's data had been removed (GitLab, "Postmortem of database outage of January 31").
No exit-status feature fixes an alert that never arrives; the fix is to assert on the artifact (exists, non-empty, restores) and to alarm on its absence.

### 2. Atomic visibility: rename, and what it does not give

`rename(2)` is the one operation a shell can use to make a multi-step change appear at once.
POSIX.1-2024 `rename()` says that if the target exists "it shall be removed and old renamed to new", and that "a directory entry named new shall remain visible to other threads throughout the renaming operation and refer either to the file referred to by new or old before the operation began"; if rename fails for any reason other than `EIO`, "any file named by new shall be unaffected" (POSIX.1-2024 `rename`).
Linux says the same in operational terms: the new name is "atomically replaced, so that there is no point at which another process attempting to access newpath will find it missing", though "there will probably be a window in which both oldpath and newpath refer to the file" (rename(2), as of 2026-11).

The limits are as important as the guarantee.
The old and new names must be on the same mounted filesystem, otherwise `rename(2)` fails with `EXDEV` (rename(2), ERRORS).
POSIX `mv` is defined as `rename()` first, and on `EXDEV` it falls back to copy and remove, where "if the copying or removal of source_file is prematurely terminated by a signal or error, mv may leave a partial copy of source_file at the source or destination" (POSIX.1-2024 `mv`).
So a temp file in `/tmp` moved onto `/etc/app.conf` is atomic on a machine where both share a filesystem and a torn copy on one where they do not.
Create the temporary file in the destination directory.

The second limit is durability.
The POSIX `rename()` text I read specifies visibility atomicity and says nothing about surviving a crash; flushing is `fsync()`, which "shall not return until the system has completed that action or until an error is detected", with "the nature of the transfer" implementation-defined (POSIX.1-2024 `fsync`).
The POSIX.1-2024 utilities index that I fetched lists no `fsync` or `sync` utility, so a shell script cannot promise crash durability with POSIX tools alone; see [[Atomic-Rename-and-fsync]] for the C and coreutils options.

The third is the reader that already holds the old file.
An open file description keeps the old inode alive after the rename removes the last name, so a long-running reader sees a complete, consistent old version, while an in-place `>` rewrite truncates the same inode that the reader holds open and changes what it reads mid-stream.
The lab's `publish.sh` shows both: `inplace` prints `reader-saw=NEW inode-changed=no`, `atomic` prints `reader-saw=old-config-line inode-changed=yes`.
In-place `>` also creates a window between `O_TRUNC` and the first write in which a new reader sees an empty file; the probe does not race that window because it would be flaky, and the note states it as mechanism rather than measurement.

The temp-file name needs care.
`mktemp` is not in the POSIX.1-2024 utilities index that I fetched, so the portable alternatives are the shell's noclobber exclusive create in a retry loop, or the `mktemp` that GNU, BSD, macOS, and BusyBox all ship (the lab uses `mktemp "$dir/config.XXXXXX"` and the matrix asserts it).
See [[mktemp]] and [[Temporary-File-Attacks]] for the name-guessing attacks.

### 3. Exclusion: one winner, and what happens when the winner dies

Mutual exclusion in shell reduces to one atomic test-and-set from the kernel.
POSIX.1-2024 `open()` with `O_CREAT` and `O_EXCL` fails if the file exists, and "the check for the existence of the file and the creation of the file if it does not exist shall be atomic with respect to other threads executing open() naming the same filename in the same directory" (POSIX.1-2024 `open`).
The shell exposes that primitive through noclobber: XCU 2.7.2 says `>` "shall fail if the noclobber option is set" and the file exists, and that "the check for existence, file creation, and open operations shall be performed atomically as is done by the open() function ... when the O_CREAT and O_EXCL flags are set", adding that this "ensures that the creation of lock files and unique (often temporary) files is reliable, with important caveats" (POSIX.1-2024 XCU 2.7.2).
The other widely used primitive is `mkdir`: POSIX `mkdir` fails with `EEXIST` ("The named file exists"), and the POSIX.1-2024 `mkdir()` page does not contain the word "atomic" anywhere (checked 2026-11-29), so its use as a lock rests on the kernels that implement it rather than on a sentence in the specification (POSIX.1-2024 `mkdir`).

Both primitives have caveats the bar expects.
`>|` overrides noclobber, so it is never a lock (the lab's `force` mode shows it truncating a file that `create` refused to touch).
A failed redirection on a special built-in such as `:` makes a non-interactive shell exit (POSIX.1-2024 XCU 2.8.1), so the probe runs `: >"$target"` inside a subshell, as `lock.sh create` does.
On NFS, `O_EXCL` "is supported only when using NFSv3 or later on kernel 2.6 or later"; where it is not, "programs that rely on it for performing locking tasks will contain a race condition", and the documented portable alternative is a unique file plus `link(2)` and a link-count check (open(2), as of 2026-11).

A lock that outlives its holder is the real problem.
A `mkdir` or lock file is not released when the process dies.
The probe `check` classifies the directory as `free`, `held:PID`, or `stale:PID` using the null signal: `kill -0` sends the null signal, for which "error checking is performed but no signal is actually sent", and may be denied for processes owned by another user, so a live process of another user looks stale (POSIX.1-2024 `kill()`; the page says the system "may deny the existence of some or all of the processes specified").
The probe deliberately reports and never takes over, because automatic takeover is racy: two scripts both see `stale`, one removes the directory and creates its own, and the second removes the first one's live lock.
Pid reuse adds a second failure.
The fix is a lock the kernel releases, not a lock file the script tidies.

`flock(2)` is that lock: it is associated with an open file description, so duplicated descriptors share it, and it is released "either by an explicit LOCK_UN ... or when all such file descriptors have been closed" (flock(2)).
Two consequences matter: a child that inherits the descriptor keeps the lock alive after the parent exits, and over NFS "since Linux 2.6.12" `flock()` is emulated with byte-range locks, so an exclusive lock needs the file open for writing (flock(2), NFS details).
The `flock(1)` utility is not in the POSIX.1-2024 utilities index, and `command -v flock` finds nothing on this macOS host (it has `/usr/bin/lockf` instead), so a portable script chooses `mkdir` plus a detect-only stale check, or moves exclusion out of the shell.
Sibling notes cover the details: [[Locking-and-Stale-Locks]], [[flock]], [[File-Locking-Semantics]].

### 4. Cleanup on every exit path

The rules for traps are three sentences in POSIX.1-2024 XCU 2.12 and each one is a trap.
First: "When a signal for which a trap has been set is received while the shell is waiting for the completion of a utility executing a foreground command, the trap associated with that signal shall not be executed until after the foreground command has completed."
Second: when the shell is waiting with `wait`, "the reception of a signal for which a trap has been set shall cause the wait utility to return immediately with an exit status >128, immediately after which the trap associated with that signal shall be taken" (POSIX.1-2024 XCU 2.12).
Third, from the `trap` utility: the `EXIT` condition "shall occur when the shell terminates normally (exits), and may occur when the shell terminates abnormally as a result of delivery of a signal (other than SIGKILL) whose trap action is the default" (POSIX.1-2024 XCU 2.15, `trap`).

So a script that does `trap cleanup EXIT` and then runs `sleep 3600` in the foreground, when sent `TERM`, does not clean up promptly; and a script with only the `EXIT` trap is not portably cleaned up on a fatal signal at all.
The robust shape is a trap on each fatal signal that calls `exit` with `128+N`, an `EXIT` trap for the normal path, and background-plus-`wait` for long children.
The lab's `cleanup.sh` implements the two arms and `drive.sh` sends `TERM` once the child exists.
The `foreground` arm prints `trap-saw=child-gone status=143` because the child had to finish before the trap ran; the `wait` arm prints `trap-saw=child-alive status=143` because `wait` returned at once while the child was still running.

The implementations follow the text.
bash-5.3's `wait_builtin` computes `status = 128 + wait_signal_received` for an interrupted wait and carries a comment quoting the POSIX requirement (bash-5.3 builtins/wait.def, `wait_builtin`).
`trap_handler` in `trap.c` marks the trap pending (`set_trap_state`) and, when the running builtin is `wait`, stores `wait_signal_received` and `longjmp`s out of the wait; `run_pending_traps` then executes the action at a safe point; in a subshell that has not yet reset trapped signals, `trap_handler` restores the default and re-sends the signal to itself to honor "traps ... set to the default actions" on subshell entry (bash-5.3 trap.c, `trap_handler`, `run_pending_traps`).
`run_exit_trap` runs the action only if the exit trap is set and not already `SIG_INPROGRESS`, which is why an `exit` inside an `EXIT` trap does not recurse (bash-5.3 trap.c, `run_exit_trap`).
POSIX.1-2024 `exit` also says that a trap action on `EXIT` runs before the shell terminates, except when `exit` is called in that trap action itself.

Two edge facts matter for the bar.
`kill -TERM` of a script does not signal its children, so the trap must also stop them (job control and process groups: [[Sessions-Process-Groups-and-Controlling-Terminals]]).
And a child that dies of a signal reports a shell-specific status: 128+N in most shells, 256+N in ksh93, and 384+N in yash (measured in the shell matrix), so `[ "$?" -eq 143 ]` is not a portable test for `TERM`.
See [[Cleanup-Traps-and-Re-Raising-Signals]] and [[Deferred-Traps-and-Signal-Safety]] for the full treatment.

### 5. Bounded resources: argv, pipes, and the size you did not measure

The exec-time limit is the one a glob hits first.
POSIX.1-2024 guarantees only `_POSIX_ARG_MAX` of 4096 bytes for "argument to the exec functions including environment data" and `_POSIX_PIPE_BUF` of 512 (POSIX.1-2024 `limits.h`).
Real systems differ widely: Linux derives the limit from the stack, "limited to 1/4 of the allowed stack size" and at most 3/4 of `_STK_LIM` (8 MiB), with a floor of 32 pages since Linux 2.6.25 and a per-string cap of 32 pages (`MAX_ARG_STRLEN`, 128 KiB with 4 KiB pages) (execve(2), as of 2026-11).
macOS reports `getconf ARG_MAX` of 1048576 here, which is the number that a 4 MiB single argument exceeds.
The failure is `E2BIG` from `execve(2)`, which the shell reports as status 126 and a message such as `Argument list too long`; the lab's `e2big` probe shows the exec failing, and running the same `env true "$big"` directly printed `/usr/bin/env: Argument list too long` with status 126 under both bash 5.3.15 and macOS `/bin/bash` 3.2.57 (measured here, 2026-11-29); the probe also shows the same 4 MiB string passing through the builtin `echo` untouched (`printf` is an external utility in mksh and posh, so it hits the same `E2BIG` there), which is why the symptom looks inconsistent to someone who does not know that builtins do not `exec`.

The batching tools exist for this.
POSIX.1-2024 `xargs` limits the command line "to {ARG_MAX}-2048 bytes", and `-0` (null-delimited input) is in the standard, so `find ... -print0 | xargs -0` is the portable shape; the lab's `xargs` probe pushes 200000 arguments through `/bin/echo` and the output proves nothing was lost (`args=200000`) and more than one invocation was needed (`batched=yes`).
See [[xargs-and-Argument-Batching]], [[find-print0-and-exec-Plus]], and [[Program-Startup-argv-envp-and-ARG_MAX]].

Pipes have two separate numbers that candidates confuse.
Capacity is how much a writer can queue before blocking: 65,536 bytes by default on Linux since 2.6.11, adjustable with `F_SETPIPE_SZ` (pipe(7)); the shell matrix measured macOS pipes starting at 16 KiB and growing to 64 KiB.
`PIPE_BUF` is the atomicity bound: POSIX.1-2024 `write()` says writes of `PIPE_BUF` bytes or fewer "shall not be interleaved with data from other threads performing write operations on the same pipe or FIFO", and larger writes "may have data interleaved, on arbitrary boundaries" (POSIX.1-2024 `write`).
Linux sets it to 4096 and POSIX requires at least 512 (pipe(7)); `getconf PIPE_BUF /` printed 512 on this macOS host.
A log line longer than `PIPE_BUF` written by several processes to one pipe can therefore be torn; see [[PIPE_BUF-and-Write-Atomicity]] and [[Output-Interleaving-and-Append-Atomicity]].

### 6. Input is data, never code or options

A filename, a value of an environment variable, and an argument are attacker-influenced bytes.
Three shell-level rules cover most of the damage.
A leading `-` makes a name an option unless `--` ends option parsing or the glob is written `./*`; the lab's `option` probe creates a file named `-n` and shows `cat *` printing a numbered `1`, `line1` pair (the `-n` file consumed as an option) while `cat ./*` prints the file contents `x` then `line1`.
An empty variable in front of a glob changes its meaning: `"$dir"/*` with `dir` empty is `/*`, which the `empty-glob` probe expands to the root directory (`expands-to-root count-over-3=yes`) without deleting anything.
The guard is the POSIX `${parameter:?word}` form, which, for a non-interactive shell, writes the message and exits ("Indicate Error if Null or Unset", POSIX.1-2024 XCU 2.6.2); the `guarded` probe never reaches its `echo reached`.

The cost of skipping the guard is documented.
Steam for Linux issue 3671, filed 2015-01-14, is titled "Moved ~/.local/share/steam. Ran steam. It deleted everything on system owned by user."; a commenter traced it to `rm -rf "$STEAMROOT/"*` in the launcher, where `STEAMROOT` is set by `STEAMROOT="$(cd "${0%/*}" && echo $PWD)"` and an empty value makes the pattern `/*` (GitHub, ValveSoftware/steam-for-linux#3671, comments of 2015-01-15; the diagnosis is the commenters'; a Valve developer reproduced one case on 2015-01-16 by symlinking `~/.local/share/Steam` to an NTFS drive and wrote on 2015-01-21 "We shipped a one-line fix to avoid the one situation where we could reproduce the problem", so the root cause was never established in the thread).
The environment is input too: CVE-2014-6271 (Shellshock) is, in NVD's words, GNU Bash "through 4.3 processes trailing strings after function definitions in the values of environment variables, which allows remote attackers to execute arbitrary code via a crafted environment" (NVD, published 2014-09-24).
See [[Shellshock]], [[Argument-Injection-and-Double-Dash]], and [[Command-Injection]].

### 7. Where the shell stops

The shell is the right tool when the work is composing processes, files, and exit statuses, and each invariant above has a one-primitive answer.
It is the wrong tool when the work needs structured data beyond lines and fields, arithmetic beyond integers, concurrency beyond `wait`, error handling that carries context, durable writes, or stale-lock recovery.
The trade-off is not size but the number of invariants that depend on discipline instead of on a primitive; one pipeline that moves money deserves a typed language and one thirty-line `cp` wrapper does not.
[[Unofficial-Strict-Mode-Critique]] and [[Script-Design-Drills]] cover the design side of this decision.

## Numbers and limits

| Quantity | Value | Source or lab |
| --- | --- | --- |
| `_POSIX_ARG_MAX` | 4096 bytes minimum, environment included | POSIX.1-2024 `limits.h` |
| `_POSIX_PIPE_BUF` | 512 bytes minimum | POSIX.1-2024 `limits.h` |
| `xargs` command-line cap | `{ARG_MAX}-2048` bytes | POSIX.1-2024 `xargs` |
| Linux argv plus env, 2.6.23 and later | 1/4 of the stack limit, at most 3/4 of `_STK_LIM` (8 MiB), floor 32 pages since 2.6.25 | execve(2), as of 2026-11 |
| Linux single argv string | 32 pages (`MAX_ARG_STRLEN`), 128 KiB with 4 KiB pages | execve(2), as of 2026-11 |
| Linux `PIPE_BUF` | 4096 bytes | pipe(7), as of 2026-11 |
| Linux default pipe capacity | 65,536 bytes (16 pages) since 2.6.11 | pipe(7), as of 2026-11 |
| macOS `getconf PIPE_BUF /` | 512 | measured here, macOS 27.3 arm64, 2026-11-28 |
| macOS `getconf ARG_MAX` | 1048576 | measured here, macOS 27.3 arm64, 2026-11-28 |
| macOS soft stack limit | 8176 KiB | `ulimit -s`, measured here, 2026-11-28 |
| macOS pipe capacity | starts at 16 KiB, grows to 64 KiB (65536 bytes) | measured in the shell matrix, 2026-10 |
| One 4 MiB argument to an external command | fails, status 126, `Argument list too long` | lab `argmax.sh e2big` (failure); status and message measured here with `bash -c 'env true "$big"'`, bash 5.3.15 and bash 3.2.57, macOS, 2026-11-29 |
| Same 4 MiB string through builtin `echo` | 4194304 bytes pass | lab `argmax.sh e2big`, same run |
| 200000 arguments through `xargs /bin/echo` | all 200000 arrive, in more than one invocation | lab `argmax.sh xargs`, same run |
| Exit status, command not found / not executable | 127 / 126 | POSIX.1-2024 XCU 2.8.2 |
| Exit status after a fatal signal | above 128; 128+N most shells, 256+N ksh93, 384+N yash | POSIX.1-2024 XCU 2.8.2; shell matrix |
| GitLab data removed in the 2017 outage | about 300 GB | GitLab postmortem, 2017-01-31 |

## Portability

Shell behavior, with the evidence in each cell.
"Lab" means the lab asserts it per shell family and the integrator's matrix runs it; "here" means I ran it on this macOS host; "matrix" means the vault's shell matrix measured it.

| Shell | `set -o pipefail` | `path=` and `status=` as variables | Status of a child killed by `TERM` | Bare `wait` and the job table |
| --- | --- | --- | --- | --- |
| POSIX sh | required by POSIX.1-2024 XCU 2.9.2 | not specified | above 128 (XCU 2.8.2) | a process ID "successfully waited for" is removed from the known list, and an unknown pid later gives 127 (POSIX.1-2024 `wait`) |
| macOS bash 3.2.57 (`/bin/sh`) | supported (here, lab `pipefail`) | ordinary variables (lab) | 128+N (matrix) | forgets every job (matrix) |
| bash 5.3 | supported (here, lab) | ordinary variables (lab) | 128+N (matrix) | forgets every job (matrix) |
| zsh 5.9.2 native | supported (here, lab) | `path` is tied to `PATH` and `status` is the same as `?`: both break a script (zsh manual, Parameters; here, lab) | 128+N (matrix) | keeps every status (matrix) |
| zsh 5.9.2 `--emulate sh` | supported (lab) | ordinary variables in sh emulation (here, lab) | 128+N (matrix) | keeps every status (matrix) |
| dash | supported in the Homebrew 0.5.13.5 build used here and in Debian's 0.5.12-12 package; unsupported in the Alpine image's dash (matrix images, measured 2026-11-29); the lab feature-detects | ordinary variables (here, lab) | 128+N (matrix) | keeps every status (matrix) |
| ksh93 | supported in 93u+ 2012 (here, lab) | ordinary variables (here, lab) | 256+N (matrix) | keeps every status (matrix) |
| mksh | supported in the Debian and Alpine images (measured 2026-11-29); the lab feature-detects | ordinary variables (lab) | 128+N (matrix) | forgets only jobs the bare `wait` itself waited for (matrix) |
| yash | supported in yash 2.58.1, Alpine image (measured 2026-11-29); the lab feature-detects | ordinary variables (lab) | 384+N (matrix) | forgets every job (matrix) |
| posh | unsupported in the Debian image (measured 2026-11-29); the lab feature-detects | ordinary variables (lab) | 128+N (matrix) | forgets only jobs the bare `wait` itself waited for (matrix); aborts on an empty `"$@"` under `set -u` (matrix) |
| BusyBox ash | supported in the Debian and Alpine images (measured 2026-11-29); the lab feature-detects | ordinary variables (lab) | 128+N (matrix) | keeps every status (matrix) |

Behaviors the lab asserts for every shell because the standard requires them: a pipeline without `pipefail` reports the last command's status; `-e` is ignored in a function called from an `if`; `-e` does not fire for the left side of a pipe; `: >file` under `set -C` fails when the file exists; `${var:?}` ends a non-interactive shell; and a foreground child defers a `TERM` trap while `wait` does not.
I ran the whole lab here under bash 5.3.15, `bash --posix`, dash 0.5.13.5, zsh 5.9.2 native, `zsh --emulate sh`, and ksh93u+ 2012-08-01; all 22 tests pass under those six.
I did not run mksh, yash, posh, BusyBox, bash 4.x, or Debian's dash 0.5.12; those cells rely on the matrix and on the integrator's run.
The `pipefail` cells for those shells were measured directly in the matrix images on 2026-11-29 with `(set -o pipefail) && { set -o pipefail; false | true; echo $?; }`, which printed 1 wherever the cell says supported.

Utility behavior the probes depend on:

| Utility | GNU | BSD and macOS | BusyBox | uutils |
| --- | --- | --- | --- | --- |
| `cat -n` as the option a `-n` file becomes | supported | supported (here) | supported | not asserted |
| `ls -i` inode number in the first field | supported | supported (here) | supported | not asserted |
| `mktemp DIR/name.XXXXXX` | supported | supported (here) | supported | not asserted |
| `xargs` batching an oversized list | splits by its own limit | splits (here) | splits | not asserted |
| `head -c N /dev/zero \| tr '\0' a` payload | supported | supported (here) | supported | not asserted |

The GNU and BusyBox cells are asserted by the lab in the matrix images and I did not run them here; the uutils cells are not asserted anywhere.

## Worked example

The [lab](../labs/25-staff-bar-for-shell-and-unix/) has one probe per invariant and a bats suite that runs each under the shell under test.
This is `publish.sh`, verbatim: it answers "what does a reader that already has the file open see?" for the two publish methods.

```sh
#!/bin/sh
# publish.sh METHOD DIR: a reader holds FILE open, a writer replaces it, then the reader reads.
# METHOD inplace truncates and rewrites the same inode; METHOD atomic writes a temporary file in
# the same directory and rename(2)s it over FILE (POSIX.1-2024 rename: new stays visible throughout).
# Prints what the already-open reader saw and whether the inode changed.
# Usage: publish.sh inplace|atomic DIR
method=${1-} dir=${2-}
[ -d "$dir" ] || {
  echo "usage: publish.sh inplace|atomic DIR" >&2
  exit 2
}
file=$dir/config
printf 'old-config-line\n' >"$file"
exec 3<"$file"
# shellcheck disable=SC2012,SC2312 # ls -i is the POSIX way to read an inode number; file was just created
before=$(ls -i "$file" | awk '{ print $1 }')
case $method in
  inplace)
    printf 'NEW\n' >"$file"
    ;;
  atomic)
    tmp=$(mktemp "$dir/config.XXXXXX") || exit 1
    printf 'NEW\n' >"$tmp" && mv -f "$tmp" "$file"
    ;;
  *)
    echo "usage: publish.sh inplace|atomic DIR" >&2
    exit 2
    ;;
esac
# shellcheck disable=SC2012,SC2312 # same reason as above
after=$(ls -i "$file" | awk '{ print $1 }')
seen=$(cat <&3)
exec 3<&-
if [ "$before" = "$after" ]; then changed=no; else changed=yes; fi
final=$(cat "$file")
printf 'reader-saw=%s inode-changed=%s final=%s\n' "$seen" "$changed" "$final"
```

Captured output under bash 5.3.15 on macOS 27.3 arm64 (2026-11-28), each run in a fresh directory:

```text
$ bash publish.sh inplace DIR
reader-saw=NEW inode-changed=no final=NEW
$ bash publish.sh atomic DIR
reader-saw=old-config-line inode-changed=yes final=NEW
```

The in-place rewrite changed what the open reader sees, and a reader opening mid-write would see an empty file; the rename gave the reader a complete old copy and every later open the complete new one.

The cleanup pair is the second example.
`cleanup.sh` is the script with a `TERM` trap, verbatim:

```sh
#!/bin/sh
# cleanup.sh MODE WORKDIR: a script with a TERM trap that records whether its child was still alive.
#   foreground  the child runs in the foreground, so POSIX.1-2024 XCU 2.12 defers the trap until it exits.
#   wait        the child runs in the background and the script blocks in `wait`, which returns at once.
# Usage: cleanup.sh foreground|wait WORKDIR     (drive.sh sends the TERM)
mode=${1-} work=${2-}
on_term() {
  child=$(cat "$work/child.pid")
  if kill -0 "$child" 2>/dev/null; then
    echo child-alive >"$work/log"
  else
    echo child-gone >"$work/log"
  fi
  exit 143
}
trap on_term TERM
case $mode in
  foreground)
    # shellcheck disable=SC2016 # the expansions belong to the child shell
    sh -c 'echo $$ >"$1/child.pid"; exec /bin/sleep 2' sh "$work"
    ;;
  wait)
    /bin/sleep 30 &
    echo "$!" >"$work/child.pid"
    wait
    ;;
  *)
    echo "usage: cleanup.sh foreground|wait WORKDIR" >&2
    exit 2
    ;;
esac
```

`drive.sh` starts it under `$LAB_SHELL`, waits until the child exists, sends `TERM`, and reports what the trap saw, verbatim:

```sh
#!/bin/sh
# drive.sh MODE WORKDIR: start cleanup.sh under $LAB_SHELL, TERM it once its child exists, report.
# Usage: drive.sh foreground|wait WORKDIR
mode=${1-} work=${2-}
here=${0%/*}
: >"$work/child.pid"
# shellcheck disable=SC2086 # LAB_SHELL is a command plus optional arguments, split on purpose
${LAB_SHELL:-sh} "$here/cleanup.sh" "$mode" "$work" &
script=$!
i=0
while [ ! -s "$work/child.pid" ] && [ "$i" -lt 100 ]; do
  /bin/sleep 0.1
  i=$((i + 1))
done
if [ ! -s "$work/child.pid" ]; then
  kill "$script" 2>/dev/null
  echo "child never started" >&2
  exit 1
fi
kill -TERM "$script"
wait "$script"
rc=$?
if [ "$mode" = wait ]; then
  child=$(cat "$work/child.pid")
  kill "$child" 2>/dev/null
fi
saw=$(cat "$work/log")
printf 'trap-saw=%s status=%s\n' "$saw" "$rc"
```

Captured output, same host and shell:

```text
$ LAB_SHELL=bash bash drive.sh foreground DIR
trap-saw=child-gone status=143
$ LAB_SHELL=bash bash drive.sh wait DIR
trap-saw=child-alive status=143
```

The remaining probes, run once under bash 5.3.15 on the same host:

```text
$ bash status.sh pipeline           -> pipeline:0
$ bash status.sh pipefail           -> pipefail:1
$ bash status.sh errexit-function   -> reached, then f:ok
$ bash status.sh errexit-subshell   -> two
$ bash status.sh errexit-andlist    -> continued   (exit status 1; "survived" never prints)
$ bash status.sh mask               -> plain:1, then export:0
$ bash lock.sh acquire L.d          -> acquired    (second call: busy, exit 1)
$ bash lock.sh check L.d            -> stale:23580 (the acquiring script has exited)
$ bash lock.sh create F             -> created     (second call: exists, exit 1)
$ bash argmax.sh e2big              -> small=0 large-failed=yes builtin-bytes=4194304
$ bash argmax.sh xargs              -> args=200000 batched=yes
$ bash input.sh empty-glob          -> expands-to-root count-over-3=yes
$ bash input.sh guarded             -> dir is empty diagnostic, exit 1, no "reached"
```

## Pitfalls

> [!warning] A green exit status with nothing behind it
> Trigger: a backup or export job whose failure path is a notification, not a check of the artifact.
> Symptom: the job "runs" every night and the destination is empty; the GitLab 2017-01-31 postmortem records `pg_dump` 9.2 failing against PostgreSQL 9.6, failure email rejected for lack of DMARC, and an empty S3 bucket when the restore was needed.
> Fix: assert on the output (exists, size above zero, restores into a scratch instance), alarm on the absence of success rather than the presence of an error, and exercise a restore on a schedule.

> [!warning] `set -e` as a safety net
> Trigger: relying on `-e` inside functions, conditions, AND-OR lists, or pipelines.
> Symptom: `start || echo failed` runs the whole body after the first failure and reports success (POSIX.1-2024 XCU 2.15 `set`, APPLICATION USAGE); `(false; echo one) | cat; echo two` prints `two`; a failed `a && b` as the last line of a function ends the script.
> Fix: check the commands whose failure matters with `|| exit` or an `if`, enable `pipefail` where the shell supports it, and never design a script so correctness needs `-e` semantics; see [[errexit-Semantics-and-Exceptions]].

> [!warning] The empty variable before a glob
> Trigger: `rm -rf "$DIR/"*` where `DIR` can be empty or unset, as in Steam for Linux issue 3671.
> Symptom: the pattern becomes `/*`; the `empty-glob` probe shows it expands to the root directory.
> Fix: `${DIR:?}` in the expansion, a check that the directory is the expected one before removing, and `--`; never rely on `set -u` alone, which does not catch an empty-but-set value.

> [!warning] A foreground child defers the trap
> Trigger: `trap cleanup TERM` followed by a long foreground command.
> Symptom: `TERM` arrives and nothing happens until the command ends; the lab's `foreground` arm shows the child gone before the trap ran.
> Fix: run long children with `&` and `wait`, so `wait` returns at once with a status above 128 and the trap runs while the child is still alive, then stop the child inside the trap.

> [!warning] `EXIT` trap on a fatal signal
> Trigger: a script with only `trap cleanup EXIT`, killed by `TERM` or `INT`.
> Symptom: POSIX says the `EXIT` trap "may occur" on abnormal termination by a signal whose action is the default, so cleanup is not guaranteed to run.
> Fix: also trap `INT`, `TERM`, and `HUP`, call `exit` with the right status, and re-raise the signal if the caller must see it.

> [!warning] In-place rewrite and the cross-filesystem move
> Trigger: `cmd > config` while readers are active, or `mv /tmp/x /etc/x` across filesystems.
> Symptom: readers see an empty or half-written file; across filesystems `mv` falls back to copy and remove and can leave a partial copy (POSIX.1-2024 `mv`).
> Fix: `mktemp` in the destination directory, then `mv -f` onto the target on the same filesystem.

> [!warning] A lock the script has to clean up
> Trigger: a `mkdir` or lock file with a recorded PID and an automatic takeover.
> Symptom: two scripts both judge the lock stale, one steals the other's live lock; a live process of another user fails `kill -0` and looks dead; a PID is reused.
> Fix: use a kernel-released lock (`flock(2)`), a supervisor, or a database lock; if the shell must do it, detect and report staleness and let a human or a single owner take over.

> [!warning] `E2BIG` from a harmless glob
> Trigger: `rm *`, `cp * dest`, or `grep pat *` in a directory with hundreds of thousands of names.
> Symptom: `Argument list too long`, status 126, only for external commands; a builtin with the same argument works.
> Fix: `find ... -exec ... {} +`, or `find ... -print0 | xargs -0`, which batch under the real limit (POSIX.1-2024 `xargs`).

> [!warning] zsh special variable names
> Trigger: a script run by native zsh that assigns `path`, `status`, or similar lowercase names.
> Symptom: `path=/x` rewrites `PATH` so `command -v ls` fails, and `status=1` stops with `read-only variable: status`; both reproduced here under zsh 5.9.2 native, and neither happens under `zsh --emulate sh`.
> Fix: use distinct names (`target`, `rc`) in any script that might run under zsh, which is how this lab's `lock.sh` and `drive.sh` were corrected after the first zsh run.

> [!warning] The environment is code
> Trigger: a bash before the 2014 fixes that parses function definitions from environment values (CVE-2014-6271).
> Symptom: a crafted value in an environment variable, such as an HTTP header set by a CGI server, runs commands.
> Fix: patch the shell, do not pass untrusted data into the environment of shell programs, and prefer `/bin/sh` implementations with a smaller attack surface for network-facing glue; see [[Shellshock]].

## Security and robustness

- Treat filenames, argv, the environment, and `PATH` as hostile; use `--`, `./` for globs, `${var:?}` for must-be-set values, and a fixed `PATH` in privileged scripts.
- Create temporary files and directories with `mktemp` in a directory the caller controls; predictable names in a shared directory allow symlink and race attacks ([[Temporary-File-Attacks]]).
- Never build a command string from data; `eval` and `sh -c "$var"` turn data into code ([[Command-Injection]], [[The-eval-Builtin]]).
- Keep secrets out of argv: process listings expose arguments to other users on many systems (on this macOS host `ps -axo user,args` shows root's full command lines to an unprivileged user, measured 2026-11-29; on Linux, proc(5) says that without the `hidepid` mount option "Everybody may access all /proc/pid directories"); pass secrets on stdin or in a file with mode 0600.
- Make every destructive path bounded and reversible: name the directory it may touch, check it, and log what it removed.
- Prove failure paths, not just success: a probe that makes the disk full, the variable empty, or the signal arrive is what separates a script that is believed to be safe from one that is.

## The principal's view

The decision is not "bash or Python"; it is "which invariants does this program have to keep, and does the shell give me a primitive for each."
For atomic publish, exclusion by exclusive create, wait-based status, and argument batching the answer is yes, and a short shell script with a bats probe per invariant is the cheapest correct program.
For crash durability, stale-lock recovery, cross-host exclusion, retries with backoff and context, structured parsing, and anything that moves money or user data without an independent reconciliation, the answer is no, and the staff-plus move is to say so and name the replacement: a supervisor or a database lock for exclusion, a typed language for data, an artifact check for backups.

The trade-off is review cost.
Every discipline-dependent invariant is a line a reviewer must remember; every primitive-backed invariant is a probe that fails when it breaks.
Prefer the second even when it costs a few extra lines.
Pick the target shell deliberately: a `#!/bin/sh` script is a promise to stay inside POSIX.1-2024 and to feature-detect `pipefail`; a `#!/usr/bin/env bash` script is a promise about the bash version on every host that runs it, and macOS ships 3.2.57 ([[Bash-3-2-on-macOS]]).
Gate shell with ShellCheck and bats, run the probes under the shells you ship to, and treat a failing probe on any of them as a defect in the script, not in the shell.

## Interview questions

> [!question] L5: Why is `false | true` a success, and how do you make a pipeline fail when any stage fails?
>
> > [!success]- Answer
> > Without `pipefail` the pipeline's status is the rightmost command's, so `false | true` is 0 (POSIX.1-2024 XCU 2.9.2).
> > With `set -o pipefail` the status is the status of the rightmost command that failed.
> > It is in POSIX.1-2024, but older shells lack it, so a portable script feature-detects it in a subshell: `(set -o pipefail) 2>/dev/null`.
> >
> > Follow-up: What status does a stage killed by `SIGPIPE` give under `pipefail`, and is it the same in every shell?

> [!question] L5: Why must the temp file for an atomic update be in the destination directory?
>
> > [!success]- Answer
> > `rename(2)` is atomic only within one filesystem and fails with `EXDEV` across filesystems.
> > POSIX `mv` tries `rename()` first and falls back to copy and remove on `EXDEV`, which is not atomic and can leave a partial copy.
> > A temp file in the destination directory guarantees the same filesystem.
> >
> > Follow-up: The rename is atomic; is the new content durable after a power loss, and what would you add in C or with coreutils?

> [!question] L5: Predict the output.
>
> ```sh
> set -e
> f() { false; echo reached; }
> if f; then echo ok; fi
> ```
>
> > [!success]- Answer
> > It prints `reached` and then `ok`.
> > `-e` is ignored in the condition of an `if`, and that includes the commands of a function called there (POSIX.1-2024 XCU 2.15 `set`, APPLICATION USAGE).
> > The function's status is that of `echo`, which is 0.
> >
> > Follow-up: What changes if the call is `f` alone on a line, and what if it is `f || echo failed`?

> [!question] L6: Debug this deploy script.
>
> ```sh
> #!/bin/sh
> set -e
> DIR=$1
> pg_dump app | gzip > /tmp/app.sql.gz
> mv /tmp/app.sql.gz /backups/app.sql.gz
> rm -rf $DIR/*
> trap 'rm -f /tmp/app.sql.gz' EXIT
> sleep 3600
> ```
>
> > [!success]- Answer
> > The pipeline reports `gzip`'s status, so a failed `pg_dump` yields a valid empty archive and a zero status; enable `pipefail` where supported and check the artifact's size.
> > `/tmp` and `/backups` may be different filesystems, so the `mv` can copy and leave a partial file; create the temp file in `/backups` and rename.
> > `rm -rf $DIR/*` is unquoted and unguarded: an empty `DIR` makes it `/*`; use `rm -rf -- "${DIR:?}"/*` after checking the directory.
> > The trap is installed after the work and only covers `EXIT`; install it first, add `INT` and `TERM` handlers, and run the long wait as a background child with `wait` because a foreground `sleep` defers the trap.
> > There is no lock, so two runs overlap; use an exclusive create or a kernel lock.
> >
> > Follow-up: Which of these five would you fix first for a nightly backup, and how would you know the fix worked?

> [!question] L6: A script is killed with `TERM` while a foreground `sleep 3600` runs under a `TERM` trap. When does the trap run?
>
> > [!success]- Answer
> > After the `sleep` exits, up to an hour later, because POSIX.1-2024 XCU 2.12 defers a trap while a foreground command runs.
> > Run the child with `&` and block in `wait`: `wait` then returns immediately with a status above 128 and the trap runs while the child is alive.
> > The lab's `cleanup.sh` shows the two arms: `child-gone` for foreground and `child-alive` for `wait`.
> >
> > Follow-up: The trap runs and calls `exit 143`; what happens to the still-running child, and how do you stop it?

> [!question] L6: Why does `rm *` fail with "Argument list too long" in a big directory but `printf '%s\n' *` does not?
>
> > [!success]- Answer
> > `rm` is an external program, so the shell must `execve(2)` it with every name; the kernel rejects arguments plus environment above its limit with `E2BIG` and the shell reports status 126.
> > `printf` is a builtin, so no `exec` happens and the shell's own memory is the only limit.
> > Use `find . -type f -exec rm -- {} +` or `find ... -print0 | xargs -0 rm --`, which batch under the real limit; POSIX.1-2024 `xargs` caps the line at `{ARG_MAX}-2048`.
> >
> > Follow-up: What are the Linux and macOS limits, and why does Linux's depend on `ulimit -s`?

> [!question] L6: Why is `mkdir` a lock and `[ -e f ] || touch f` not?
>
> > [!success]- Answer
> > The test and the create are two system calls, so two processes can both see the file absent and both create it.
> > `mkdir` and an exclusive create (`set -C; : > f`, which POSIX.1-2024 XCU 2.7.2 defines as `open` with `O_CREAT` and `O_EXCL`) do both in one atomic operation, so exactly one caller wins.
> > The `mkdir` page I read does not use the word atomic, so say it is relied on in practice and `open(O_EXCL)` is the quoted guarantee.
> >
> > Follow-up: The winner is killed; how do you detect that, and why is automatic takeover racy?

> [!question] L7+: Design the exclusion for a cron job that must never run twice, across a fleet.
>
> > [!success]- Answer
> > A lock file or `mkdir` protects one host; it does not protect against a second host and it leaves a stale lock when the holder dies.
> > On one host use `flock(2)` through a wrapper, because the kernel releases the lock when the last descriptor closes, and keep the descriptor out of children.
> > Across hosts use something with a lease: a database advisory lock or row with a fencing token, or a scheduler that guarantees single execution.
> > State what the lock does not cover: a job that outlives its lease and keeps writing, which a fencing token on the writes must reject.
> >
> > Follow-up: How would you test it, and what would a failing test look like?

> [!question] L7+: What exactly does POSIX guarantee about `EXIT` traps and signals, and how do you design cleanup that survives a `TERM`?
>
> > [!success]- Answer
> > The `EXIT` condition "shall occur" on normal exit and "may occur" when a signal with default action terminates the shell, so portable cleanup cannot rely on it for `TERM`.
> > Trap `INT`, `TERM`, and `HUP` explicitly and have the handler call `exit` with `128+N`, which runs the `EXIT` trap in every shell.
> > Keep long work in background children with `wait`, so the handler runs promptly, and stop the children from the handler.
> > Re-raise the signal when the parent must see death by signal rather than an exit code.
> >
> > Follow-up: Why is `[ "$?" -eq 143 ]` not a portable check after a `TERM`?

> [!question] L7+: A backup script has run green for a year and the restore fails. What went wrong and what would you change in the design?
>
> > [!success]- Answer
> > The usual shape is the GitLab 2017-01-31 outage: the job failed in a way that never reached a human (the postmortem records `pg_dump` 9.2 against PostgreSQL 9.6, rejected failure email, and an empty bucket), so green meant nothing.
> > Check the artifact (size, a header, a checksum) at the end of the job, alarm on the absence of a fresh good backup, and run a scheduled restore into a scratch instance.
> > Treat every exit status as evidence of the process, not of the outcome.
> >
> > Follow-up: What is the cheapest probe that would have caught it before the outage?

## Related

Prerequisites: [[Unix-Systems-Questions]]

Next: [[Project-Production-CLI-in-Bash]]

See also: [[errexit-Semantics-and-Exceptions]], [[pipefail-and-PIPESTATUS]], [[Atomic-Rename-and-fsync]], [[Atomic-Writes]], [[Locking-and-Stale-Locks]], [[flock]], [[Cleanup-Traps-and-Re-Raising-Signals]], [[Deferred-Traps-and-Signal-Safety]], [[Traps-and-EXIT]], [[Background-Jobs-and-wait]], [[Program-Startup-argv-envp-and-ARG_MAX]], [[xargs-and-Argument-Batching]], [[PIPE_BUF-and-Write-Atomicity]], [[Argument-Injection-and-Double-Dash]], [[Shellshock]], [[Incident-Reviews-of-Script-Failures]], [[Idempotent-Scripts]], [[Zsh-Emulation-Modes]], [[Shell-Feature-Portability-Map]], [[Script-Design-Drills]], [[Debug-This-Script-Drills]], [[Predict-the-Output-Drills]]

## Further reading

- POSIX.1-2024 Shell Command Language, https://pubs.opengroup.org/onlinepubs/9799919799/utilities/V3_chap02.html - the normative text for pipelines (2.9.2), exit status (2.8.2), signals and traps (2.12), noclobber (2.7.2), and `set -e` and `trap` (2.15).
- POSIX.1-2024 `rename`, https://pubs.opengroup.org/onlinepubs/9799919799/functions/rename.html - the atomic-visibility guarantee and its `EXDEV` limit.
- POSIX.1-2024 `open`, https://pubs.opengroup.org/onlinepubs/9799919799/functions/open.html - `O_CREAT | O_EXCL` atomicity, the basis of every shell lock file.
- POSIX.1-2024 `write`, https://pubs.opengroup.org/onlinepubs/9799919799/functions/write.html - the `PIPE_BUF` non-interleaving rule.
- POSIX.1-2024 `mv`, https://pubs.opengroup.org/onlinepubs/9799919799/utilities/mv.html - why `mv` is atomic only when `rename()` succeeds.
- Linux `rename(2)`, `open(2)`, `execve(2)`, `flock(2)`, `pipe(7)` at https://man7.org/linux/man-pages/ - the Linux numbers and NFS caveats cited above.
- bash-5.3 source, https://mirrors.kernel.org/gnu/bash/bash-5.3.tar.gz - `jobs.c` (`stop_pipeline`, `raw_job_exit_status`), `trap.c` (`trap_handler`, `run_pending_traps`, `run_exit_trap`), `builtins/wait.def` (`wait_builtin`).
- dash `src/eval.c`, https://git.kernel.org/pub/scm/utils/dash/dash.git/plain/src/eval.c - `evaltree` and the `eflag` exit path.
- GitLab, "Postmortem of database outage of January 31", https://about.gitlab.com/blog/postmortem-of-database-outage-of-january-31/ - a primary account of silent backup failure.
- ValveSoftware/steam-for-linux issue 3671, https://github.com/ValveSoftware/steam-for-linux/issues/3671 - the empty-variable `rm -rf` report.
- NVD CVE-2014-6271, https://nvd.nist.gov/vuln/detail/CVE-2014-6271 - the Shellshock record.
