---
type: concept
track: [sde, distinguished, ai-eng]
level:
status: solid
last_reviewed:
sources:
  - "https://pubs.opengroup.org/onlinepubs/9799919799/basedefs/V1_chap12.html"
  - "https://pubs.opengroup.org/onlinepubs/9799919799/utilities/getopts.html"
  - "https://pubs.opengroup.org/onlinepubs/9799919799/utilities/V3_chap02.html"
  - "https://pubs.opengroup.org/onlinepubs/9799919799/utilities/read.html"
  - "https://pubs.opengroup.org/onlinepubs/9799919799/utilities/test.html"
  - "https://pubs.opengroup.org/onlinepubs/9799919799/utilities/rm.html"
  - "https://pubs.opengroup.org/onlinepubs/9799919799/utilities/mv.html"
  - "https://pubs.opengroup.org/onlinepubs/9799919799/functions/isatty.html"
  - "https://pubs.opengroup.org/onlinepubs/9799919799/functions/rename.html"
  - "https://man7.org/linux/man-pages/man2/rename.2.html"
  - "https://man7.org/linux/man-pages/man2/open.2.html"
  - "https://man7.org/linux/man-pages/man3/isatty.3.html"
  - "https://man7.org/linux/man-pages/man3/getopt.3.html"
  - "https://man7.org/linux/man-pages/man1/mktemp.1.html"
  - "https://man7.org/linux/man-pages/man1/rm.1.html"
  - "https://man7.org/linux/man-pages/man1/less.1.html"
  - "https://man7.org/linux/man-pages/man5/ssh_config.5.html"
  - "https://www.sudo.ws/docs/man/sudo.man/"
  - "https://git-scm.com/docs/git"
  - "https://manpages.debian.org/bookworm/apt/apt-get.8.en.html"
  - "https://manpages.debian.org/bookworm/debconf-doc/debconf.7.en.html"
  - "https://raw.githubusercontent.com/coreutils/coreutils/master/src/rm.c"
  - "https://raw.githubusercontent.com/torvalds/linux/master/fs/namei.c"
  - "https://code.claude.com/docs/en/tools-reference"
  - "https://www.anthropic.com/engineering/writing-tools-for-agents"
  - "https://raw.githubusercontent.com/kunchenguid/axi/main/.agents/skills/axi/SKILL.md"
  - "https://clig.dev/"
  - "https://no-color.org/"
  - "https://github.com/ValveSoftware/steam-for-linux/issues/3671"
  - "https://github.com/MrMEEE/bumblebee-Old-and-abbandoned/issues/123"
  - "https://services.nvd.nist.gov/rest/json/cves/2.0?cveId=CVE-2017-1000117"
  - "https://pubs.opengroup.org/onlinepubs/9799919799/idx/utilities.html"
  - "https://raw.githubusercontent.com/git/git/master/Documentation/RelNotes/2.7.6.adoc"
  - "https://raw.githubusercontent.com/git/git/master/Documentation/RelNotes/2.14.1.adoc"
---

# Designing Commands for Agents

> [!summary] Claim
> A command is safe and cheap for an agent to drive when its argument contract is explicit and fully validated before any side effect, it never prompts or blocks on a terminal it does not have, repeating it reaches the same end state, it can print its plan without acting, and it replaces files by rename so a failure leaves the old state intact.

Part of [Shell and AI Agents](README.md) in [Shell and Unix Engineering](../README.md).

## TL;DR

- Mechanism: an agent's shell has no human on the other end, so `isatty(3)` is false on stdin and a prompt either blocks until the harness timeout or reads end of file; design for that case first and prompt only when stdin and stderr are both terminals.
- Rule: validate every operand and the target root before the first side effect, take no ambient state (explicit root, explicit `--`), make mutations idempotent, offer `-n`, and fail closed with a distinct exit status (0 done, 2 usage, 3 refused, 4 timeout).
- Trap: the "helpful" default - an empty answer meaning yes, `"$dir/"*` with `dir` unset expanding to `/*`, `cmd > file` truncating before `cmd` has produced anything - turns one agent mistake into data loss.
- Portability: the argument grammar (`getopts`, `--`, options before operands) is POSIX.1-2024 XBD 12.2 and runs unchanged in every matrix shell except posh, whose `getopts` permutes the parameters like GNU `getopt(3)`; `mktemp` is the one non-POSIX utility the atomic-write pattern needs (it is absent from the POSIX.1-2024 XCU utility index, as of 2026-11), and `-t 0` only proves a terminal, never a human.
- When not to use it: when the input is structured or the state machine has more than a few transitions, write a typed tool (an MCP tool or a program with a real parser); a flag-driven shell script is the right size only for glue of roughly a page.

## Mental model

```mermaid
flowchart LR
  H["Agent harness<br/>stdin: /dev/null or a pipe<br/>stdout, stderr: pipes"] --> A["argv<br/>options, --, operands"]
  A --> V{"Validate ALL operands<br/>and the root"}
  V -- "bad" --> U["exit 2<br/>no side effect"]
  V -- "ok" --> M{"Mode"}
  M -- "-n dry run" --> P["print the plan<br/>exit 0, nothing written"]
  M -- "real run" --> D{"Destructive<br/>and no -y?"}
  D -- "yes" --> T{"stdin and stderr<br/>both terminals?"}
  T -- "no" --> R["exit 3 refused<br/>no side effect"]
  T -- "yes" --> Q["prompt, default no"]
  Q -- "not y" --> R
  Q -- "y" --> W
  D -- "no, or -y" --> W["temp file in the root<br/>check it, then rename(2)"]
  W --> E["exit 0 done or unchanged<br/>exit 1 I/O error<br/>exit 4 timeout"]
```

The harness hands the command an argument vector and descriptors that are not terminals, so the first gate is purely syntactic: every option, operand, and the root are checked, and any defect ends the run with status 2 before anything changed.
A dry run stops at the plan; a real run of a destructive action then needs either `-y` or a genuine terminal, and without both it ends with status 3, which means "understood, refused, nothing happened".
The write path never touches the destination until the new content exists in full in a temporary file on the same filesystem, and the final `rename(2)` is the only step observers can see, so a crash or a kill before it leaves the old entry exactly as it was.

## How it works

### What the command is run with

A coding agent calls a shell through a tool, and the command inherits whatever the harness gave the shell.
The mechanics (which shell, how arguments are quoted into a string, how the process is spawned) belong to [[How-Agents-Execute-Shell]] and [[Quoting-Across-Tool-Boundaries]].
This note only needs three facts, all of which a command designer must assume:

- stdin is not a terminal: it may be `/dev/null`, a pipe that is open and silent, or a pipe that carries bytes meant for something else.
- Context does not carry over between calls: Claude Code's documentation says an `export` in one Bash call is not available in the next, and a `cd` carries over only from a foreground command that exits 0 and ends inside the project (code.claude.com tools reference, Bash tool behavior, as of 2026-11).
- Every call runs under a deadline: the default is two minutes and the ceiling ten minutes, and a foreground command that reaches its timeout is moved to the background rather than stopped, except when it starts with `sleep` (same page, as of 2026-11).

Each fact turns into a design rule below: no prompts (rule 2), no ambient state (rule 1), bounded waits (rule 7).

### Rule 1: an explicit argument grammar, parsed by the standard machinery

POSIX.1-2024 XBD 12.2 lists 14 utility syntax guidelines; `getopts` supports guidelines 3 to 10 (POSIX.1-2024 XCU `getopts`).
The ones that matter for agents are:

- Guideline 3 and 4: options are a single alphanumeric character preceded by `-`; `-W` is reserved for vendors.
- Guideline 9: all options precede operands.
- Guideline 10: the first `--` that is not an option-argument ends the options, and the arguments after it "should be treated as operands, even if they begin with the '-' character".
- Guideline 11: the order of different options relative to each other should not matter.

`getopts optstring name` returns exit status 0 for each option found and 1 at the end of options (POSIX.1-2024 XCU `getopts`).
A leading `:` in `optstring` selects silent mode: an unknown option sets `name` to `?` and `OPTARG` to the offending character, a missing option-argument sets `name` to `:`, and in both cases `getopts` itself still exits 0, so the script must test `name` and decide the exit status; the standard says this is "an error detected in the way arguments were presented to the invoking application, but shall not be an error in getopts processing".
The end of options is the first `--`, the first element that does not begin with `-`, or an error, and `OPTIND` then names the first operand.
Calling `getopts` again with a new parameter list requires setting `OPTIND` to 1 first: "If the application sets OPTIND to the value 1, a new set of parameters can be used", and an `OPTIND` set to any other value produces unspecified results (same section).

The lab's two-pass option loop relies on that sentence to accept options both before and after the command word, which is what an agent does after pressing the equivalent of the up arrow and appending a flag (CLIG: "If possible, make arguments, flags and subcommands order-independent", citing exactly that up-arrow habit, `clig.dev`, as of 2026-11).
The edge is guideline 9: a flag after the first operand is an operand, not an option.
That is the standard behaviour and the lab keeps it: `rm a -y` treats `-y` as a second name, and because the real `-y` is missing the run is refused with status 3 and nothing is removed (fail closed).
GNU `getopt(3)` behaves differently: it permutes `argv` so that non-options move to the end unless `optstring` starts with `+` or `POSIXLY_CORRECT` is set (getopt(3), Linux man-pages), so the same trailing flag works in a GNU tool and is an operand in a POSIX one; an agent that learned one habit will be wrong on the other.
posh 0.14 brings that GNU behaviour into the shell itself: its `getopts` builtin calls libc `getopt(3)` on the positional parameters (`posh_builtin_getopts` in posh's `src/builtins.c`), so on glibc the parameters are reordered in place, `-r R rm -y x` becomes `-r R -y rm x` with `OPTIND=4`, and only a `POSIXLY_CORRECT` already in posh's environment at startup turns it off (measured in the Debian matrix image, 2026-12-04; exporting it from inside the script has no effect).
Two consequences show in the lab: a trailing `-y` after an operand becomes an option, so `rm a -y` removes `a` under posh, and a `--` written after the command is consumed by the first pass, so a name such as `-x` needs `put -- -- -x` there.
The permutation also explains why the option loop runs at the top level of `agentctl.sh` and not in a helper function: a helper's `getopts` reorders the helper's own copy of the arguments while the caller shifts the unreordered originals, which made every posh run of an earlier version fail with `unknown command -y`.

Unknown options must be errors.
AXI states the rule as "A dropped flag is worse than an error: the agent gets plausible-looking output it believes is scoped or filtered, then proceeds confidently on wrong data" and fixes usage errors at exit status 2 (AXI skill, principle 6, as of 2026-11).
The `--` terminator is the agent-side defence for hostile or accidental operands: a name such as `-x` is parsed as an option unless `--` precedes it (the lab proves both halves), so the command's documentation must tell the agent to write `--` before operands it did not generate itself.
Option injection through operands is a real exploit class: NVD describes CVE-2017-1000117 as a crafted `ssh://` URL that makes git run an arbitrary program (published 2017-10-05); git's own release notes give the mechanism: an `ssh://` URL "can result in a "ssh" command line with a hostname that begins with a dash "-", which would cause the "ssh" command to instead (mis)treat it as an option", fixed by forbidding such host names and repository names (git v2.7.6 release notes, forward-ported in v2.14.1).

Operand grammar is a second validation layer.
The lab's `valid_name` accepts one path component of `[A-Za-z0-9._-]` that does not start with a dot, under `LC_ALL=C` so that the ranges mean ASCII in every locale.
That one rule removes `/`, `..`, empty strings, whitespace, newlines, and non-ASCII bytes in one `case` pattern, and the lab asserts each is a status-2 usage error with the directory unchanged.
Validation covers the whole operand list before the first removal: `rm -y a 'x/y'` must not remove `a` (lab test "every operand is validated before the first side effect").

### Rule 2: never prompt unless a human can answer

`isatty(fd)` returns 1 if the descriptor refers to a terminal; otherwise 0, with `errno` set to `ENOTTY` for a non-terminal and `EBADF` for a bad descriptor (isatty(3), Linux man-pages; POSIX.1-2024 XSH `isatty`).
The shell exposes it as `test -t fd`: "True if file descriptor number file_descriptor is open and is associated with a terminal" (POSIX.1-2024 XCU `test`).
POSIX warns in the APPLICATION USAGE of `isatty` that it "does not necessarily indicate that a human being is available", so `-t 0` is a necessary condition for prompting, not a sufficient one.
A terminal under `tmux`, `expect`, or a pty-based agent harness is a terminal with no person at it; that is why a destructive command still wants `-y` or an explicit confirmation token from the caller, and why the lab gives the prompt a default of no.

What a prompt does without a terminal depends on the descriptor:

| stdin is | `read -r answer` does | Consequence for a naive script |
| --- | --- | --- |
| `/dev/null` or an exhausted pipe | returns status 1, variable empty (POSIX.1-2024 XCU `read`: EOF "exit status shall be 1", variables set as described) | `${answer:-y}` decides: the default is applied silently |
| an open pipe nobody writes | blocks until the harness timeout | a hang, then a timeout or a backgrounded process |
| a pipe that carries other data | consumes it | the prompt eats bytes meant for a later reader, or the data is taken as the answer |
| a terminal | waits for a person | correct, but only if a person is there |

The lab's `naive-rm.sh` is the first row: with stdin from `/dev/null` it prints `deleted` because an empty answer means yes.
`agentctl.sh` is the fix: `confirm` returns success for `-y`, prompts only when `[ -t 0 ] && [ -t 2 ]`, defaults to no, and in every other case refuses with status 3 without reading stdin, which the lab proves by feeding `y` on a pipe and seeing the entry survive.
POSIX `rm` itself has the same structure for its one prompt: without `-f`, a file whose permissions forbid writing triggers a prompt only when the standard input is a terminal (POSIX.1-2024 XCU `rm`, DESCRIPTION step 3 for a non-directory, and the same wording in step 2b for a directory).
CLIG states the general rule: "Only use prompts or interactive elements if stdin is an interactive terminal", offer `--no-input`, and for severe actions let the caller confirm with a flag carrying the thing's name (`clig.dev`, Interactivity, as of 2026-11).

`put` has the mirror-image hazard: a command that reads its payload from stdin hangs when stdin is a terminal.
The lab refuses (`put reads stdin and stdin is a terminal`, status 3) and proves the alternative by running a bare `/bin/cat` on a pty, which blocks until the probe's timeout kills it.

#### Silencing the prompts of wrapped tools

A command that wraps other tools inherits their prompts, so the wrapper must disable each one explicitly:

| Tool | Setting | What the documentation says (as of 2026-11) |
| --- | --- | --- |
| git | `GIT_TERMINAL_PROMPT=0` | "If this Boolean environment variable is set to false, git will not prompt on the terminal (e.g., when asking for HTTP authentication)." |
| git | `GIT_ASKPASS` | named program is called with the prompt and its stdout is read as the password |
| git | `GIT_EDITOR`, `GIT_PAGER` | `GIT_PAGER` set to an empty string or `cat` means "Git will not launch a pager" |
| ssh | `-o BatchMode=yes` | "user interaction such as password prompts and host key confirmation requests will be disabled" (ssh_config(5)) |
| sudo | `-n`, `--non-interactive` | "Avoid prompting the user for input of any kind. If a password is required ... sudo will display an error message and exit." |
| apt-get | `-y` plus `DEBIAN_FRONTEND=noninteractive` | `-y` assumes yes but aborts on undesirable situations such as removing an essential package; the `noninteractive` debconf frontend "never interacts with you at all, and makes the default answers be used" |
| less | `-F` | exits "if the entire file can be displayed on the first screen"; it does not by itself prevent paging of longer output |
| any | `NO_COLOR` set and non-empty | an informal standard: software that adds ANSI color by default "should check for a NO_COLOR environment variable that, when present and not an empty string (regardless of its value), prevents the addition of ANSI color" (no-color.org) |

The `apt-get` row is the one that surprises people: `-y` is deliberately not "force"; it answers prompts but still aborts on dangerous states, so an agent that sees an abort must not reach for a stronger flag without asking.

### Rule 3: idempotent mutations and a definitive state word

If the desired end state already holds, succeed and say so.
AXI states it:
"Don't error when the desired state already exists" (AXI skill, section 6).
It adds: "Reserve non-zero exit codes for situations where the agent's intent genuinely cannot be satisfied".
The reason is retry behaviour: an agent that gets a timeout, a truncated output, or a harness restart will run the command again, and a command that fails on "already exists" or "not found" forces it to inspect state before every retry.
The lab prints one state word per operand: `written`, `unchanged`, `removed`, `absent`, `present`, `timeout`; a second `rm -y a b` prints `absent a` and `absent b` and exits 0, and a second identical `put` prints `unchanged` and, by comparing with `cmp -s` first, does not even change the inode.
POSIX has the same shape in `rm -f`, which ignores nonexistent operands and does not modify the exit status for them (POSIX.1-2024 XCU `rm`, `-f`).
The format of these lines, and what else belongs on stdout versus stderr, is [[Agent-Friendly-Output-and-Errors]].

### Rule 4: a dry run that shares the code path

`-n` must run the same validation and the same existence checks as the real run and stop before the first write.
In the lab, `put -n` and `rm -n` return after validation with `would write` and `would remove` lines, and a snapshot of the root's names and contents before and after is identical.
Two design points matter more than the flag itself.
First, the plan must be computed by the code the real run uses, otherwise "dry run succeeded" says nothing about the real run; the lab puts the dry-run branch after validation and before the first mutation inside each command.
Second, a dry run on a destructive command is what lets the agent (or the harness's approval layer) show a human the exact effect before granting `-y` (CLIG: "Doing a dry-run of a complex operation before running it for real", `clig.dev`).

### Rule 5: replace by rename, never truncate in place

`cmd > file` opens `file` with `O_TRUNC` before `cmd` has produced a byte: "If the file does not exist, it shall be created as an empty file; otherwise, it shall be opened as if the open() function was called with the O_TRUNC flag set" (POSIX.1-2024 XCU 2.7.2).
So a producer that fails after the shell opened the file leaves an empty file where the old content was; the lab shows `: | cat >"$1"` truncating an entry that `put` refuses to touch.
`set -C` (noclobber) makes `>` fail on an existing regular file using an atomic create-exclusive open, and `>|` overrides it (same section), but noclobber only prevents replacement, it does not make replacement safe.

The atomic pattern is: create a temporary file in the destination directory, write and check it, then `rename(2)` it over the destination.
POSIX.1-2024 XSH `rename` gives the two guarantees the pattern needs: "a directory entry named new shall remain visible to other threads throughout the renaming operation and refer either to the file referred to by new or old before the operation began", and "If the rename() function fails for any reason other than [EIO], any file named by new shall be unaffected."
Linux's rename(2) states it from the other side: an existing `newpath` "will be atomically replaced, so that there is no point at which another process attempting to access newpath will find it missing", with a possible window in which both names refer to the file being renamed.
In the Linux source the call path for `rename` is `SYSCALL_DEFINE2(rename, ...)` calling `filename_renameat2()`, which calls `vfs_rename()` (linux fs/namei.c, master as of 2026-11).

Four consequences shape the code:

- The temporary file must be on the same filesystem as the destination, or `rename(2)` fails with `EXDEV` (rename(2)); that is why `put` runs `mktemp "$ROOT/.put.XXXXXX"` and not `mktemp` with its default `/tmp` (GNU mktemp(1): with no template, "use tmp.XXXXXXXXXX, and --tmpdir is implied").
  POSIX `mv` is the same primitive with a fallback: it tries `rename()` and, when that fails with `EXDEV`, duplicates the hierarchy and removes the source (POSIX.1-2024 XCU `mv`), which is not atomic; `mv` into an existing directory moves the file inside it, which is why `put` refuses a destination that is a directory.
- The destination becomes a new inode.
  A hard link to the old entry keeps the old content, and the lab shows it: after `put a`, `h` (a link to `a`) still reads `old`, the inode number of `a` changes while `h` keeps the old one, and a `cat >` into a second linked pair (`c` and `d`) updates both names.
  Ownership, mode, ACLs, and extended attributes of the old file are not carried over; `mktemp` creates files "u+rw ... minus umask restrictions" (GNU man page), so a replaced 0644 file typically comes back as 0600 (GNU behaviour per its man page; macOS `mktemp` also created a 0600 file under umask 022 when measured on this host, 2026-11).
  If you need to preserve them you must copy them onto the temporary file first, and that is where the simple pattern stops being simple.
- A symbolic link at the destination is replaced, not followed: "If the new argument points to a pathname of a symbolic link, the symbolic link shall be removed" (POSIX.1-2024 XSH `rename`).
  The lab links `root/link` to a file outside the root: `put link` turns it into a regular file and the outside file is unchanged, whereas `printf new > link` writes through the link and changes the outside file.
  For an agent that is a real safety property, because a poisoned directory entry cannot redirect a write elsewhere.
- Atomicity here is about what concurrent observers see, not about what survives power loss.
  The standard text I read says nothing about durability, and the lab does not test it; a command that needs it must flush the file and its directory with the platform's `fsync` family, which is outside shell scripting.

Two concurrent `put`s of the same name each complete a rename, and the last one wins with no partial file visible; there is no compare-and-swap, so a command that needs "write only if unchanged since I read it" needs a lock or version check that this lab does not provide.

### Rule 6: bound the blast radius before it matters

The lab's tool can only reach `ROOT/NAME` where `NAME` passed `valid_name`; the root is explicit (`-r ROOT` or `AGENTCTL_ROOT`), must be an existing directory, and `/` is refused.
`rm` here removes files and symlinks, never directories; a directory operand is refused with status 3, and `rm` of a symlink to a directory removes only the link (lab test "a directory in the way is refused").

The classic way a command exceeds its blast radius is an empty variable in front of a glob:

```sh
rm -rf "$STEAMROOT/"*      # STEAMROOT empty: the operands are "/" followed by "*"
```

When `STEAMROOT` is empty the word is `/*`, which pathname expansion turns into every top-level directory, and `rm -r` then sees those children, not `/`.
That is why GNU `rm --preserve-root` (the default, `bool preserve_root = true;` in coreutils `src/rm.c`) does not save you, and why the POSIX.1-2024 sentence "if an operand resolves to the root directory, rm shall write a diagnostic message to standard error and do nothing more with such operands" (XCU `rm`) is no help either.
The lab proves the expansion without ever running `rm`: `set -- "$d/"*` with `d` unset gives more than one argument and the first one starts with `/`.
The fix is `${d:?}`: "If parameter is unset or null, the expansion of word ... shall be written to standard error and the shell exits with a non-zero exit status" (POSIX.1-2024 XCU 2.6.2), and an expansion error makes a non-interactive shell exit (2.8.1); the lab asserts the `echo reached` after it never runs.
Two incidents show the cost, both from their own issue trackers:

- Bumblebee, 2011-05-24: an install script line `rm -rf /usr /lib/nvidia-current/xorg/xorg`, "An extra space at line 351", deleted `/usr` for Ubuntu users; the reporter had to reinstall the system (MrMEEE bumblebee issue 123).
- Steam for Linux, 2015-01-14: a user moved `~/.local/share/steam`, started Steam, and reported that it "deleted everything owned by my user recursively from the root directory", including a mounted backup drive (steam-for-linux issue 3671).
  A commenter on 2015-01-15 pointed at line 468 of `steam.sh`, `rm -rf "$STEAMROOT/"*`, which is `rm -rf "/"*` when the variable is empty, and a Valve account replied the same day offering to add an empty-value check; the thread is a community diagnosis, not a vendor postmortem, and I did not verify the shipped fix.

An agent writes commands with variables just as humans do, so a command designed for agents refuses an empty root or operand itself (exit 2) instead of trusting its caller's shell.
The checks use `-d` and `-L` before acting, so they are not race-free against another writer in the same root; the guarantee is against mistakes by one agent, and a hostile local process needs the sandbox of [[Agent-Shell-Sandboxing-Seatbelt-and-Landlock]] and the policy layer of [[Command-Safety-Guards]].

### Rule 7: every wait has a deadline and its own status

`await NAME SECS` polls once per second and exits 4 with `timeout NAME` when the budget is spent.
The lab asserts three things a single check would fail: an existing entry returns at once, a missing one with `SECS=1` takes at least one second and under twenty, and an entry created one second later by a background `sleep` is found with status 0.
`SECS` is validated as 0 to 3600 digits with no leading zero, because `08` aborts arithmetic in bash and dash (shell matrix, 2026-10); rejecting it is cheaper than defending every shell.
The distinct status matters because Claude Code decides whether the exit status is a failure: "A command that exits 1 counts as a valid result for the Bash tool only when Claude Code recognizes exit code 1 as a benign outcome for that command: grep, rg, egrep, fgrep, find, diff, test, and [, plus git diff and git grep" (tools reference, as of 2026-11).
Any other command that exits 1 for "no match" is shown to the model as a failure with a 10,000-character excerpt limit instead of the 30,000 for a valid result, so the designer should return 0 with an explicit empty state, and keep 1 for real errors.

A long job should not block the call: start it, print a handle, and offer `status` and `await` so that the agent polls with bounded calls.
Claude Code can also run a command in the background; in an unattended session (a `-p` run, an Agent SDK application, CI, or a cloud session) a background command gets 30 minutes by default and 2 hours at most (10 minutes by default in a `-p` run given a text prompt), while a local interactive session has no background time limit (tools reference, Claude Code v2.1.285 or later, as of 2026-11), but a command that forks a daemon which inherits stdout keeps the harness's pipe open, so the design rule is to redirect or close the descriptors of anything left running.

### Rule 8: exit statuses are a small closed vocabulary

POSIX.1-2024 XCU 2.8.2 fixes 127 for "command not found", 126 for "found but not executable", and "greater than 128" for signal deaths, with implementation-defined values and a note that "shell implementations are permitted to assign an exit status greater than 255".
The shell matrix measured 128 + N in most shells, 256 + N in ksh93, and 384 + N in yash for a signal, and a C `exit(256)` is `exit(0)` after the modulo-256 in `WEXITSTATUS` (same section).
So a command's own statuses should stay in 0 to 125: the lab uses 0, 1, 2, 3, 4, matching AXI's 0 success including no-ops, 1 error, 2 usage error (AXI skill, section 6) plus two extra values with one meaning each.
Reserving 3 for "I understood you and refuse, nothing changed" matters to an agent: it is the only status after which retrying with the same arguments is pointless and asking the user is the right next step.

## Numbers and limits

| Quantity | Value | Source and date |
| --- | --- | --- |
| Claude Code Bash default timeout | 2 minutes; ceiling 10 minutes | tools reference, `BASH_DEFAULT_TIMEOUT_MS`, `BASH_MAX_TIMEOUT_MS`, as of 2026-11 |
| On timeout of a foreground command | moved to the background, not killed, unless it starts with `sleep` | tools reference, as of 2026-11 |
| Background command limit | unattended sessions only: 30 minutes default, 2 hours maximum (10 minutes default in a `-p` run with a text prompt); none in a local interactive session | tools reference, as of 2026-11 |
| Inline output of a valid result | about 30,000 characters; beyond that a file path plus a preview of up to 2,000 characters | tools reference, as of 2026-11 |
| Inline output of a failing result | about 10,000 characters, head and tail excerpt | tools reference, as of 2026-11 |
| Output kill threshold | a command whose output passes 5 GB is killed | tools reference, as of 2026-11 |
| Default tool-response cap in Claude Code | 25,000 tokens | Anthropic engineering, "Writing effective tools for agents", as of 2026-11 |
| Exit 1 treated as benign | `grep`, `rg`, `egrep`, `fgrep`, `find`, `diff`, `test`, `[`, `git diff`, `git grep` | tools reference, as of 2026-11 |
| Numeric operand range recognized | 0 to 2147483647 at minimum | POSIX.1-2024 XBD 12.1 |
| Exit status width | 8 bits (`WEXITSTATUS`); 126, 127, greater than 128 reserved | POSIX.1-2024 XCU 2.8.2 |
| Signal exit status | 128 + N most shells, 256 + N ksh93, 384 + N yash | shell matrix, 2026-10 |
| AXI exit-code contract | 0 success including no-op, 1 error, 2 usage error | AXI skill section 6, as of 2026-11 |
| `await` SECS accepted | 0 to 3600, no leading zero | the lab's own choice (`agentctl.sh`) |
| `await` with SECS=1 on a missing entry | at least 1 s, under 20 s | asserted by the lab; not a performance figure |
| Lab size | 23 bats tests, passing on 9 shell invocations on this Mac (`sh`, `/bin/sh`, `/bin/bash`, bash 5.3.15 with and without `--posix`, dash, zsh with and without `--emulate sh`, ksh) and every shell of both matrix images | run on this Mac and with `run-matrix.sh`, 2026-12-04 |
| Lab wall time, bash 5.3.15, whole file | 7.96 s and 6.48 s | two separate `time` runs on this Mac; not a benchmark |

## Portability

The lab ran on this macOS host with the shells below; every cell in the first four columns is a passing test, not an expectation.
Shells outside the table were not run for this lab, so no cell is claimed for them.
The shell matrix measured these divergences in other labs: Alpine's mksh has a `cat` builtin, so the lab names `/bin/cat`; yash reports signal statuses as 384 + N; posh 0.14.1 aborts on an empty `"$@"` under `set -u`, so the script avoids `set -u`.
In this lab's own matrix run (2026-12-04) all 23 tests pass under every shell of the Debian 13 and Alpine 3.22 images (bash 3.2.57 to 5.3.20, dash 0.5.12, ksh93u+m, mksh R59, yash 2.58.1, posh 0.14.1, BusyBox ash, zsh native and `--emulate sh`); for posh three of them assert the permuting `getopts` described above instead of the POSIX outcome.

| Shell | Options after the command (`OPTIND=1` reuse) | `-t 0` and `-t 1` and `-t 2` true on a pty | `${d:?}` stops the subshell | All 23 tests |
| --- | --- | --- | --- | --- |
| POSIX sh | specified: setting `OPTIND` to 1 permits a new parameter set (XCU `getopts`) | specified: `test -t` (XCU `test`) | specified (XCU 2.6.2, 2.8.1) | n/a |
| macOS bash 3.2.57 | pass | pass | pass | pass |
| bash 5.3.15 | pass | pass | pass | pass |
| bash 5.3.15 `--posix` | pass | pass | pass | pass |
| zsh 5.9.2 native | pass | pass | pass | pass |
| zsh 5.9.2 `--emulate sh` | pass | pass | pass | pass |
| dash 0.5.13.5 (Homebrew dash-shell) | pass | pass | pass | pass |
| ksh93u+ 2012-08-01 (macOS `/bin/ksh`) | pass | pass | pass | pass |

Utilities the pattern uses:

| Utility | Fact | Source |
| --- | --- | --- |
| `mktemp` | takes a template with at least 3 `X`s in the last component, creates the file `u+rw` minus umask | GNU mktemp(1), Linux man-pages |
| `mktemp` | not a POSIX.1-2024 utility: the XCU utility index lists `readlink`, `realpath`, and `timeout` (new in this edition) but no `mktemp`, and its page URL returns 404; `mktemp "$ROOT/.put.XXXXXX"` works in the lab on macOS | POSIX.1-2024 XCU index, as of 2026-11; lab run, 2026-11 |
| `mktemp` on macOS | a template in a named directory creates a 0600 file | measured on this host, 2026-11 |
| `rm` | POSIX.1-2024 requires a diagnostic for an operand that resolves to the root directory; GNU `--preserve-root` is the default and applies to recursive removal | XCU `rm`; rm(1) and `src/rm.c` |
| `getopts` | POSIX utility, no long options; GNU `getopt(3)` permutes arguments, `getopts` does not, except in posh, whose builtin is `getopt(3)` | XCU `getopts`; getopt(3); posh `src/builtins.c`; lab, Debian matrix image |
| `mv` | `rename()` first, copy and unlink on `EXDEV` | XCU `mv` |
| `isatty`/`test -t` | true for a terminal only; says nothing about a human | XSH `isatty`, XCU `test` |

## Worked example

The lab is [lab](../labs/22-designing-commands-for-agents/).
It has `agentctl.sh` (the designed command), `naive-rm.sh` (the anti-pattern), `ptyrun.c` (runs a command with a real pty as stdin, stdout, stderr and controlling terminal), and `agentctl.bats` (23 tests).

Simplified excerpt of `agentctl.sh`, the confirmation gate and the atomic `put`:

```sh
confirm() {
  if [ "$YES" = 1 ]; then
    return 0
  fi
  if [ -t 0 ] && [ -t 2 ]; then
    printf '%s? [y/N] ' "$1" >&2
    answer=
    IFS= read -r answer || answer=
    case $answer in
      y | Y | yes) return 0 ;;
      *) refuse "not confirmed" ;;
    esac
  fi
  refuse "cannot confirm: $1, no terminal, pass -y"
}

cmd_put() {
  # ... validate NAME, refuse a directory, honour -n, refuse a terminal on stdin ...
  TMP=$(mktemp "$ROOT/.put.XXXXXX") || exit 1
  trap cleanup EXIT
  cat >"$TMP" || exit 1
  [ -s "$TMP" ] || refuse "empty input, $name left untouched"
  if [ -f "$dest" ] && cmp -s "$TMP" "$dest"; then
    printf 'unchanged %s\n' "$name"
    return 0
  fi
  mv -f -- "$TMP" "$dest" || exit 1
  TMP=
  printf 'written %s\n' "$name"
}
```

Output captured from a session on this machine (bash 5.3.15, the entry `-x` and the root `root`, stdin from `/dev/null` unless noted, paths shortened):

```text
$ agentctl.sh -r root rm a
agentctl: refused: cannot confirm: remove 1 entries from root, no terminal, pass -y
[exit 3]
$ agentctl.sh -n -r root rm a b
would remove a
absent b
[exit 0]
$ agentctl.sh -r root rm -y a b
removed a
absent b
[exit 0]
$ agentctl.sh -r root put -x
agentctl: usage error: unknown option -x
agentctl: run "agentctl help" for the syntax
[exit 2]
$ printf 'hello\n' | agentctl.sh -r root put -- -x
written -x
[exit 0]
$ : | agentctl.sh -r root put -- -x
agentctl: refused: empty input, -x left untouched
[exit 3]
$ agentctl.sh -r root await late 1
timeout late
[exit 4]
```

On a pty (through `ptyrun`), the same `rm` asks and honours only an explicit `y`; the terminal echoes the typed input and ends lines with `\r\n`, shown here without the `\r`:

```text
$ ptyrun 10 'y\n' agentctl.sh -r root rm -- -x
y
remove 1 entries from root? [y/N] removed -x
ptyrun-status: 0
$ ptyrun 10 '\n' agentctl.sh -r root rm -- -x

remove 1 entries from root? [y/N] agentctl: refused: not confirmed
ptyrun-status: 3
```

The bats run prints `1..23` and 23 `ok` lines under each of the macOS shells marked pass in the Portability table; the test titles are the lab's own list of claims (idempotent `rm`, dry run writes nothing, failed `put` keeps the old entry, hard link and symlink behaviour, bounded `await`, the `"$d/"*` expansion, pty prompts).
The `ptyrun` outputs above are from a manual run of the probe; the bats tests assert the `remove 1 entries from ROOT? [y/N]`, `removed a`, `refused: not confirmed`, and `ptyrun-status` lines they depend on.

## Pitfalls

> [!warning] A prompt whose default is yes
> Trigger: `read -r answer; case ${answer:-y} in y) rm ...` run with stdin at end of file.
> Symptom: the command deletes without anyone answering; the lab's `naive-rm.sh` prints `deleted` with stdin from `/dev/null`, and on a pty an empty answer also deletes.
> Fix: default to no, and when `-t 0` is false refuse and name the flag that grants permission instead of reading.

> [!warning] An empty variable in front of a glob
> Trigger: `rm -rf "$DIR/"*` or `rm -rf $DIR/build/*` with `DIR` unset or computed to empty.
> Symptom: the operands are root's children; this is the mechanism described in the Steam for Linux issue (2015) and the extra-space `rm -rf /usr ...` in the Bumblebee installer (2011).
> Fix: `${DIR:?}` in scripts, and in a designed command a required, validated root that rejects empty and `/` before any work.

> [!warning] Truncate-then-write
> Trigger: `producer > config` where `producer` fails, or `put` implemented as `cat > file`.
> Symptom: the old file is already empty when the failure happens (POSIX.1-2024 XCU 2.7.2: `O_TRUNC`); the lab's `: | cat > b` leaves `b` empty while `put a` with empty input refuses and keeps `a`.
> Fix: temporary file in the same directory, check it, then `mv -f`; a temp in `/tmp` fails with `EXDEV` or silently degrades to a non-atomic copy when it goes through `mv`.

> [!warning] A trailing flag taken as an operand
> Trigger: an agent learned GNU habits (flags anywhere) and writes `tool rm a -y` against a POSIX-style parser.
> Symptom: `-y` is the second name; here the run is refused (status 3), but a tool that treats it as a harmless extra name would remove the wrong thing.
> Fix: validate the operand grammar so a stray `-y` is invalid (the lab allows names starting with `-` only after `--`, which the documentation must say), and print the parsed operand list in the dry run.

> [!warning] Aliases and shell options leak into the command
> Trigger: the harness sources the user's rc file and captures aliases, functions, and options for the commands it runs (Claude Code tools reference, Bash tool behavior: it "applies the aliases, functions, and shell options it captures", as of 2026-11).
> Symptom: an alias such as `rm='rm -i'` turns a non-interactive `rm` into a prompting one; this is a consequence of the documented behaviour, not a reported incident.
> Fix: call tools by absolute path or `command -p`/`\rm` when the behaviour matters, and keep rc files free of behaviour-changing aliases for the account the agent uses.

> [!warning] Exit 1 for "nothing found"
> Trigger: a custom search command that exits 1 when there are no matches.
> Symptom: Claude Code shows it as a failure with a 10,000-character excerpt, because only `grep`, `rg`, `find`, `diff`, `test` and a few git commands are on its benign-exit-1 list.
> Fix: exit 0 and print an explicit empty state, reserve 1 for errors.

> [!warning] A pager or editor in a non-interactive call
> Trigger: `git log`, `man`, or any command that opens `$PAGER` or `$EDITOR`.
> Symptom: output stops at a pager, or the call blocks on an editor until the timeout.
> Fix: set `GIT_PAGER=cat` (git: an empty string or `cat` means no pager), `GIT_EDITOR=true` where an edit is not wanted, or use `--no-pager` style flags; for your own command, never launch a pager or editor unless both stdin and stdout are terminals.

> [!warning] Reading secrets from flags
> Trigger: `--password hunter2` or `--token ...` on the command line.
> Symptom: the value is visible in `ps` output and ends in shell history and harness transcripts; the agent's transcript is stored by the harness.
> Fix: accept secrets from a file or stdin, as CLIG advises (`--password-file`); the lab uses no secrets, and a documentation example should use an obviously invalid placeholder such as `sk_live_EXAMPLE-NOT-A-REAL-KEY`.

## Security and robustness

- `-y` is a convenience, not a security boundary.
  An agent that can pass `-y` can do everything the command can do, and a prompt-injected agent will pass it; the boundary is the sandbox ([[Agent-Shell-Sandboxing-Seatbelt-and-Landlock]]) and the permission or guard layer in front of the shell ([[Command-Safety-Guards]]).
  What the command can add is a smaller maximum: only files in one root, only names from a tiny alphabet, no directories, no `/`.
- Option and operand injection.
  Anything an agent copies from a file, a web page, or a tool result can start with `-`.
  `--` before operands is the portable defence and `valid_name` is the second line; neither covers a wrapped tool that has its own argument grammar, so a wrapper passes its own `--` to the tool it invokes (the lab does: `rm -f -- ...`, `mv -f -- ...`).
- Time of check, time of use.
  The `-d`, `-L`, and `-f` checks and the later `rm` or `mv` are separate system calls; another process that can write in the root can swap a directory for a file between them.
  `mv` into a directory that appeared after the check would move the temp file inside it.
  The mitigation is operational: one writer per root, root on a filesystem the agent's sandbox owns.
- Temporary files.
  `mktemp` creates a unique file with mode 0600, in the destination directory, so a crash leaves at most a `.put.XXXXXX` file that the name grammar (no leading dot) can never address.
  A SIGKILL skips the `EXIT` trap; the lab does not test signal delivery, so the claim is only that the temp name is unreachable by operands and ignorable by listings, not that it is cleaned up.
- Environment.
  The root can come from `AGENTCTL_ROOT`; an environment an attacker controls therefore chooses the root, and `-r` overrides it in the lab.
  Anything security-relevant should require the explicit flag, and the script resets `LC_ALL` and `IFS` so that locale and field splitting cannot change validation.
- Secrets and logs.
  Agent harnesses record commands and output; do not print tokens, and do not accept them in `argv`.
- Resource exhaustion.
  A command that reads stdin to memory should stream; `put` copies with `cat` to a file, so memory is bounded by the filesystem, not the shell.

## The principal's view

The decision is not "write a good script" but "what is the narrowest interface that lets an agent do this job, and who enforces the narrowness".
There are three layers to choose between.
The raw shell gives the agent every utility, composes through pipes, and costs few tokens, but its argument contract is the sum of hundreds of tools with different parsers, and every guard has to be written against free-form text.
A purpose-built command, like the lab's, narrows the vocabulary to a handful of verbs with one grammar, validates before acting, and gives the guard layer a stable surface to allow or deny (`agentctl rm -y` is easier to police than `rm -rf` plus a glob).
A typed tool (an MCP tool or a program with a schema) gives machine-checked arguments and structured results, at the cost of a protocol, a server, and tool descriptions that live in the model's context; Anthropic's guidance says that "too many tools or overlapping tools can also distract agents" and recommends consolidating related operations (Anthropic engineering, as of 2026-11).

My rule: write a flag-driven shell command when the operation is a single verb on a named thing, the state is on a filesystem, and the whole script fits in a page; the properties in this note (validate first, never prompt, idempotent, dry run, atomic replace, closed exit vocabulary) are cheap there and make the command safe to retry.
Move to a typed tool when inputs are nested, results are large or structured, state is remote, or the same operation needs two-phase approval, where a `plan` step returns an identifier and `apply` consumes it so the human or the policy layer approves exactly what will run.
The trade-offs I accept with the shell version are visible in the lab: a new inode on every `put`, no compare-and-swap, no durability promise, checks that race with other writers, and `-y` that is honour-system.
The decision to revisit when those bite is not "harden the script" but "stop using a shell for this": a language with real argument parsing, `openat`-style descriptor-relative operations, and a test harness that exercises pty, pipe, `/dev/null`, and closed stdin as four separate inputs.

Test the command the way the agent will run it, not the way you do: stdin from `/dev/null`, from an open pipe, from a pty, and with the output captured by a pipe; the lab's pty probe exists because the one branch that only a terminal reaches (the prompt) is otherwise untested.

## Interview questions

> [!question] L5: Your harness runs `read -r ans; if [ "${ans:-y}" = y ]; then rm -r "$dir"; fi` with stdin from `/dev/null`, so what happens and why?
>
> > [!success]- Answer
> > `read` hits end of file, returns status 1, and leaves `ans` empty (POSIX.1-2024 XCU `read`).
> > The `:-y` default then applies, so the test is true and the directory is removed without anyone answering.
> > The fix is to default to no, and to refuse with a message naming the flag when `[ -t 0 ]` is false.
> >
> > Follow-up: What changes if stdin is an open pipe that nothing writes to?

> [!question] L5: Why does `getopts` need a leading colon in the option string for a script meant for agents?
>
> > [!success]- Answer
> > With a leading `:` the script gets the offending character in `OPTARG` and no automatic diagnostic, so it can print its own structured message and choose exit status 2.
> > Without it the shell writes an unspecified-format message and `getopts` still returns 0, because an unknown option is "not an error in getopts processing" (POSIX.1-2024 XCU `getopts`).
> > Either way the script, not `getopts`, must turn the `?` or `:` into a failure.
> >
> > Follow-up: Which exit status do you pick for it, and why not 1?

> [!question] L5: Predict the output and exit status of `agentctl.sh -r root rm a -y` with stdin from `/dev/null` when the root contains the file `a`.
>
> > [!success]- Answer
> > `getopts` stops at the first operand, so `-y` is the second operand, not an option.
> > Both names are valid, so validation passes, and no `-y` was given, so `confirm` refuses: `agentctl: refused: cannot confirm: remove 2 entries from root, no terminal, pass -y`, exit status 3.
> > Nothing is removed; the lab's test "options may follow the command but a flag after an operand is an operand" asserts status 3 and that `a` still exists.
> > The exception is posh, whose `getopts` permutes like GNU `getopt(3)`: there `-y` is an option and `a` is removed with status 0, which the same test asserts.
> >
> > Follow-up: What would GNU `getopt(3)` have done with the same arguments?

> [!question] L6: Debug this script by naming every defect and giving the fixed version.
>
> ```sh
> #!/bin/sh
> read -p "Delete $1/build? [Y/n] " ans
> if [ "$ans" != n ]; then
>   rm -rf $1/build/*
> fi
> ```
>
> > [!success]- Answer
> > `read -p` is not in POSIX.1-2024 (`read [-r] [-d delim] var...`), and in the shells I tried here (dash 0.5.13.5, bash, `/bin/bash` 3.2) `read -p` with stdin at end of file leaves `ans` empty with status 1, which makes the default "yes" (zsh and ksh93u+ treat `-p` as a coprocess option and also leave `ans` empty).
> > The default is yes, so end of file deletes.
> > `$1` is unquoted, so spaces and glob characters split and expand it.
> > An empty `$1` gives `/build/*` (the Steam failure shape).
> > There is no check that the directory exists and nothing says what is removed.
> > Fixed: `dir=${1:?usage: clean.sh DIR}`, reject a directory that does not end up inside the expected root, require `-y` or `[ -t 0 ] && [ -t 2 ]`, default to no, `printf` the prompt to stderr, and `rm -rf -- "$dir/build"` (not a glob).
> >
> > Follow-up: Why is `rm -rf -- "$dir/build"` safer than the glob form even if `dir` is wrong?

> [!question] L6: Why does `put` create its temporary file next to the destination instead of in `/tmp`?
>
> > [!success]- Answer
> > `rename(2)` is atomic only within one filesystem and fails with `EXDEV` across mount points (rename(2)).
> > If the temp file lives in `/tmp` the final `mv` has to copy and unlink, which POSIX `mv` does on `EXDEV` (POSIX.1-2024 XCU `mv`), and a reader can then see a partial file.
> > Keeping the temp in the destination directory also gives it the same permissions boundary, and a leading-dot name keeps it out of the operand namespace.
> >
> > Follow-up: What do you lose by using rename instead of writing in place?

> [!question] L6: Claude Code reports your `find-todos` command, which exits 1 when nothing matches, as a failure, so what do you change?
>
> > [!success]- Answer
> > Claude Code treats exit 1 as a valid result only for a fixed list (`grep`, `rg`, `egrep`, `fgrep`, `find`, `diff`, `test`, `[`, `git diff`, `git grep`) and shows other exit-1 commands as failures with a shorter excerpt (about 10,000 characters instead of about 30,000), as of 2026-11.
> > Make "no matches" exit 0 with an explicit empty state such as `0 matches`, and reserve 1 for real errors; a distinct code like 3 or 4 is fine for refusals and timeouts.
> >
> > Follow-up: Is that harness behaviour something you may rely on across harnesses?

> [!question] L7+: Specify the contract that makes an agent-facing command safe to retry, and name the test that would catch a violation of each clause.
>
> > [!success]- Answer
> > Clause 1, validation before side effects: a multi-operand call with one bad operand leaves the state unchanged (snapshot before and after).
> > Clause 2, idempotence: the second identical call returns 0 with a state word such as `unchanged` or `absent`, and for `put` does not change the inode.
> > Clause 3, no prompts without a terminal: stdin carrying `y` on a pipe does not grant permission, and a pty run proves the prompt path exists and defaults to no.
> > Clause 4, atomic replace: a failing producer leaves the old content and no temp file.
> > Clause 5, bounded waiting: every wait has a deadline and a distinct status.
> > Clause 6, a dry run with identical validation writes nothing.
> > What the contract cannot give is exactly-once effects under concurrent writers or durability across a crash; say so in the documentation instead of implying it.
> >
> > Follow-up: Where does "retry safe" stop being true for `rm`?

> [!question] L7+: A product manager asks you to add `--force` so the agent can bypass the confirmation, so what is your answer?
>
> > [!success]- Answer
> > The command already has `-y`, and a flag the agent can pass is not a control over the agent.
> > The question is who is allowed to supply it: a human approval layer, a policy rule, or the agent's own judgement.
> > If the answer is the agent, the confirmation is theatre and should be removed in favour of a smaller blast radius (one root, no directories, a dry run) plus a sandbox.
> > If a human must approve, make the approval apply to the printed plan: `-n` output, then `apply` with a plan identifier, so the thing approved is the thing run.
> >
> > Follow-up: How would you stop the agent from learning to always append `-y`?

> [!question] L7+: Design the test matrix for a new agent-facing command, including which inputs and shells and what each one catches.
>
> > [!success]- Answer
> > Four stdin conditions: `/dev/null` (default-yes prompts), an open silent pipe (hangs, bound with a timeout), a pipe with data (stolen input), and a pty (the interactive branch, via `posix_openpt` or a probe like the lab's `ptyrun`).
> > Closed stdin (`<&-`) is a fifth case worth adding, because the first file the command opens can land on descriptor 0 (open(2): a new descriptor is "the lowest-numbered file descriptor not currently open"); the lab does not test it.
> > Shells: at least bash 3.2 (the macOS `/bin/sh` default) and a current bash, dash, zsh with and without `--emulate sh`, and BusyBox; known divergences such as posh aborting on an empty `"$@"` under `set -u` or mksh builtins shadowing `cat` show up only there.
> > Utilities: GNU, BSD, and BusyBox variants of `mktemp`, `rm`, and `cmp`.
> > Each test must fail if the behaviour is absent, so use an external command when a fork is the point and the real payload when size is the point.
> >
> > Follow-up: Which of these can run in CI without a terminal?

## Related

Prerequisites: [[Agent-Shell-Sandboxing-Seatbelt-and-Landlock]]

Next: [[Agent-Friendly-Output-and-Errors]]

See also: [[13-Agentic-AI/Agentic-Harness/components/axi|AXI principles]], [[AI-Coding-Agents-Sandboxes-Worktrees-and-Ship-Gates]], [[How-Agents-Execute-Shell]], [[Quoting-Across-Tool-Boundaries]], [[Command-Safety-Guards]]

Across the vault: [[CLI-Design-and-Agent-Friendly-Interfaces-AXI]].

## Further reading

- POSIX.1-2024 XBD 12.1 and 12.2 (https://pubs.opengroup.org/onlinepubs/9799919799/basedefs/V1_chap12.html): the 14 syntax guidelines every `getopts`-based command inherits.
- POSIX.1-2024 XCU `getopts` (https://pubs.opengroup.org/onlinepubs/9799919799/utilities/getopts.html): the exact meaning of `OPTIND`, silent mode, and why an unknown option is not a `getopts` error.
- POSIX.1-2024 XSH `rename` (https://pubs.opengroup.org/onlinepubs/9799919799/functions/rename.html): the atomicity and failure guarantees the replace-by-rename pattern rests on.
- rename(2), Linux man-pages (https://man7.org/linux/man-pages/man2/rename.2.html): `EXDEV`, atomic replacement, and `RENAME_NOREPLACE`.
- POSIX.1-2024 XCU 2.7.2 and 2.8.2 (https://pubs.opengroup.org/onlinepubs/9799919799/utilities/V3_chap02.html): `O_TRUNC` on `>`, noclobber, and the reserved exit statuses.
- Claude Code tools reference (https://code.claude.com/docs/en/tools-reference): the timeout, output, and benign-exit-1 rules a command designer has to fit inside.
- AXI skill (https://raw.githubusercontent.com/kunchenguid/axi/main/.agents/skills/axi/SKILL.md): the exit-code contract, idempotence, and "fail loud on unrecognized input".
- Command Line Interface Guidelines (https://clig.dev/): interactivity, dry run, confirmation of dangerous actions, and secrets.
- Anthropic, "Writing effective tools for agents" (https://www.anthropic.com/engineering/writing-tools-for-agents): tool consolidation and response-size guidance from the other side of the interface.
- steam-for-linux issue 3671 (https://github.com/ValveSoftware/steam-for-linux/issues/3671): the empty-variable-before-glob failure as it was diagnosed in public.
