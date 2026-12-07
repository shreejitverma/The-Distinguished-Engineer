---
type: playbook
track: [sde, distinguished]
level:
status: solid
last_reviewed:
sources:
  - "https://engineering.atspotify.com/2020/08/how-we-use-golden-paths-to-solve-fragmentation-in-our-software-ecosystem/"
  - "https://tag-app-delivery.cncf.io/whitepapers/platforms/"
  - "https://backstage.io/docs/features/software-templates/"
  - "https://google.github.io/styleguide/shellguide.html"
  - "https://pubs.opengroup.org/onlinepubs/9799919799/utilities/V3_chap02.html"
  - "https://pubs.opengroup.org/onlinepubs/9799919799/utilities/getopts.html"
  - "https://pubs.opengroup.org/onlinepubs/9799919799/utilities/env.html"
  - "https://pubs.opengroup.org/onlinepubs/9799919799/utilities/timeout.html"
  - "https://pubs.opengroup.org/onlinepubs/9799919799/basedefs/V1_chap12.html"
  - "https://pubs.opengroup.org/onlinepubs/9799919799/idx/utilities.html"
  - "https://man7.org/linux/man-pages/man2/execve.2.html"
  - "https://zsh.sourceforge.io/Doc/Release/Parameters.html"
  - "https://about.codecov.io/security-update/"
  - "https://github.com/ValveSoftware/steam-for-linux/issues/3671"
---

# Golden Paths for Automation

> [!summary] Claim
> A golden path for automation is not a style guide but a supported, versioned scaffold plus a machine-checked contract plus expiring exemptions, so that the correct script is the cheapest one to write and drift from it is measured instead of discovered in an incident.

Part of [Shell at Organizational Scale](README.md) in [Shell and Unix Engineering](../README.md).

## TL;DR

- Mechanism: a scaffold emits a script whose framework (interpreter line, `set -eu`, `getopts`, usage, dry run, `mktemp` plus EXIT trap, a final `main` call) is fixed, and a checker reads each script for the same properties and a `# golden-path: vN` marker.
- Rule: make the path shorter than the off-path, keep the contract small enough to check mechanically, version it, and let every exemption name a check, a reason and an end date.
- Trap: the scaffold is copied once and then forks silently, so without a version marker and a conformance report the "standard" describes the scripts of last year.
- Portability fact: the contract is POSIX `sh`, but its edges differ by shell - `getopts` takes single-character options only, bash 3.2 exits 0 on a truncated script that has `set -e` and an EXIT trap, native zsh ties a lowercase `path` variable to `PATH`, and posh aborts on an empty `"$@"` under `set -u`.
- When not to use it: for scripts that are already past about 100 lines or need data structures, concurrency or real tests, where the golden path is a migration (see [[Migrating-Shell-to-Real-Languages]]), and for one-off scripts that will be deleted this week.

## Mental model

```mermaid
flowchart LR
  need["Need: automate a task"] --> scaffold["new-script.sh<br/>emits template vN"]
  scaffold --> repo["Script in repo<br/>marker: golden-path vN"]
  repo --> ci["CI: golden-check.sh<br/>static checks, optional probe"]
  ci -->|"all checks pass"| ok["PASS"]
  ci -->|"check fails, exemption valid"| ex["EXEMPT<br/>until date"]
  ci -->|"check fails, no exemption"| bad["FAIL: block merge"]
  ex -->|"end date passes"| bad
  plat["Platform releases template vN+1"] --> ci
  ci -->|"marker older than minimum"| stale["FAIL stale<br/>upgrade PR"]
  stale --> scaffold
```

A developer who needs automation runs the scaffold, which writes the framework and leaves only the body of `do_work` to write, and stamps the file with the template version.
CI runs the checker over every script; the checker emits `PASS`, `EXEMPT` or `FAIL` per check and exits 1 on any `FAIL`.
A failed check can be covered by a comment that names the check, a reason and an end date, which turns the line into `EXEMPT` until the date passes and then into `FAIL` again.
When the platform team raises the minimum template version, every script with an older marker fails as stale, which is the feedback loop that makes upgrades routine instead of heroic.

## How it works

### What a golden path is, and what it is not

The term comes from Spotify, where the Golden Path is defined as the "opinionated and supported" path to build something, and the tutorial walks you through it (Spotify Engineering, 2020-08-17).
Three words carry the design.
"Opinionated" means choices are made for you, so teams "have fewer decisions to make".
"Supported" means that if you leave the path "you will not have the same support", which is the real price of an escape hatch.
"Path" means a journey with discoverable, ordered steps, not a rule list.
Spotify also names the follow-up concept this note borrows for its checker: a Golden State, "a list of checks that engineers can use to know if their systems are following the Golden Path", with the stated motive that more people on the same thing raises the odds of upgrading them automatically.
The CNCF platforms white paper lists the same capability as "golden path templates and docs": templated compositions of well-integrated code and capabilities for rapid project development (as of 2026-11).
Backstage's Software Templates are one product implementation: a template is run from a `/create` page and each run is a task with its own ID (Backstage docs v1.57.0, as of 2026-11).

A golden path differs from its neighbours in what it delivers.
A standard is a set of rules; a linter enforces a subset of them (see [[Org-Shell-Standards-and-Lint-Rollout]]); a golden path adds the artifact that makes compliance the default (the scaffold), the support promise, and the report on who is on it.
For shell this matters more than in most languages, because shell has no package manager, no compiler gate and no framework: whatever the template does not provide, every author re-invents slightly differently.

### The five parts

| Part | Lab artifact | Failure it prevents |
|------|--------------|---------------------|
| Scaffold | `new-script.sh` | Each author hand-writes option parsing, cleanup and exit codes |
| Contract | The emitted framework | Scripts that cannot be run, tested, dry-run or killed safely |
| Conformance check | `golden-check.sh` | Drift: scripts that stopped following the contract |
| Exemption ledger | `# golden-exempt:` lines with an end date | Permanent, silent exceptions |
| Version marker | `# golden-path: vN` | No way to tell which scripts need the next upgrade |

The sixth part is not code: an owner who answers questions and fixes the template (see [[Ownership-and-On-Call-for-Scripts]]).
Spotify found that tutorials were called "too long" and answered that the Golden Path itself must shorten; the same applies here, a template with 20 prompts and flags loses to copy-paste.

### The contract, decision by decision

The lab's template fixes the following, each tied to a mechanism.
Everything not listed (the body of `do_work`) is the author's.

**1. Interpreter line.**
The kernel reads `#!` at `execve`.
On Linux the text after `#!` is limited to 127 characters before 5.1 and 255 since 5.1, and the whole string after the interpreter name is passed as a single argument; "behavior differs on some other systems" (execve(2), as of 2026-11).
The checker accepts only two exact lines, `#!/bin/sh` and `#!/usr/bin/env bash`, because an exact match also rejects a CRLF line ending, where the interpreter name becomes `/bin/sh` plus a carriage return.
Measured on macOS from zsh 5.9.2, executing such a file reports `bad interpreter: /bin/sh^M: no such file or directory` and status 127.
Linux ignores set-user-ID and set-group-ID bits on scripts (execve(2)), and Google's guide forbids them on shell scripts; the golden path never needs them (see [[Dropping-Privileges]]).

**2. Strict mode, used as a tripwire and not as a safety net.**
The template starts with `set -eu`.
`-u` makes an unset parameter expansion an error except for `@` and `*` (POSIX.1-2024 XCU 2.15 `set`, `-u`).
`-e` exits on a failing command but is switched off in an `if`, `while`, `until` or `elif` condition, after `!`, in every command of an AND-OR list except the last, for a non-final pipeline stage, and for a failure inside a command substitution, which does not exit the parent (POSIX.1-2024 XCU 2.15 `set`, `-e`).
So correctness never depends on `-e`: the template writes `workdir=$(mktemp -d ...) || die "..."`.
`pipefail` is in POSIX.1-2024 (Austin Group Defect 789, XCU `set` and 2.9.2), so it is portable only to shells that implement Issue 8; the checker therefore asks for `set -euo pipefail` only when the interpreter line is bash.
The full critique is in [[Unofficial-Strict-Mode-Critique]].

**3. Options through `getopts`, and the `${1+"$@"}` call.**
`getopts` is the only portable option parser (POSIX.1-2024 XCU `getopts`): `OPTIND` starts at 1, an option argument lands in `OPTARG`, and `--` ends options (XBD 12.2 Guideline 10).
Its limit is XBD 12.2 Guideline 3: "Each option name should be a single alphanumeric character".
There is no `--dry-run`; the golden path uses `-n`, and a team that insists on long options must hand-roll the loop and accept the lint burden (see [[Argument-Parsing-and-CLI-Design]]).
The template calls `main ${1+"$@"}` instead of `main "$@"` because posh 0.14.1 aborts on an empty `"$@"` under `set -u` although POSIX exempts `@` (measured in the shell matrix, 2026-10); the checker accepts both spellings of the final line.

**4. Usage and exit statuses form the second half of the contract.**
`-h` prints usage to stdout and exits 0; an unknown option prints usage to stderr and exits 2; `die MSG [CODE]` exits with CODE or 1.
The diagnostic that `getopts` itself prints differs by shell, so no test asserts its text.
Measured here on 2026-11: dash prints `Illegal option -Z`, bash prints `illegal option -- Z`, zsh prints `bad option: -Z`, and ksh93u+ 2012 prints `-Z: unknown option`.
The status number 2 is an organizational choice, not a standard; the point is that it is distinct from 1 and documented (see [[Exit-Code-Contracts]]).
POSIX fixes only the shell's own statuses: 127 for command not found, 126 for found but not executable, and a value greater than 128 for death by signal, implementation-defined and possibly above 255 (POSIX.1-2024 XCU 2.8.2).

**5. Cleanup: one directory, one trap, one guard.**
The template creates `workdir` with `mktemp -d "${TMPDIR:-/tmp}/$PROG.XXXXXX"` and removes it in an EXIT trap.
`mktemp` is not a POSIX utility: it is absent from the POSIX.1-2024 utilities index (fetched 2026-11).
The variable is initialized empty before the trap is installed and the trap does nothing when it is empty, then calls `rm -rf --` on exactly that directory.
That guard exists because of `rm -rf "$STEAMROOT/"*` (see the pitfall below).
The signals HUP, INT and TERM are trapped to `exit 129`, `exit 130` and `exit 143` so the shell exits through the EXIT trap.
POSIX defers a trap while a foreground utility runs: "the trap associated with that signal shall not be executed until after the foreground command has completed" (XCU 2.12), so a script blocked in a long foreground child does not clean up until the child returns; run the child in the background and `wait` on it, which returns immediately with status above 128 when a trapped signal arrives (XCU 2.12).
`exit 143` is not death by `SIGTERM`: the parent sees an ordinary exit with the number 143, not a signal death.
The template accepts that cost for simplicity; [[Cleanup-Traps-and-Re-Raising-Signals]] covers the re-raise pattern that restores the signal exit.
The explicit numbers also hide a shell difference: a real signal death is reported as 128+N in most shells, 256+N in ksh93 and 384+N in yash (measured in the shell matrix, 2026-10), but `exit 143` is 143 everywhere.

**6. Dry run through one chokepoint.**
`run` prints `+ CMD ARGS` under `-n` and executes otherwise.
Only commands passed through `run` are guarded, and `"$*"` flattens the quoting, so the preview is not copy-pasteable (see [[Dry-Run-and-Apply]]).

**7. `main` is the last line.**
Google's guide says the last non-comment line should be a call to `main` (Google Shell Style Guide, as of 2026-11).
There is a second reason, which the lab proves: a shell executes a script as it reads it, so a truncated file that ends before the `main` call defines functions and runs nothing, a file cut inside a function is a syntax error, and a flat script cut at any line runs the first half.
The cut-inside-a-function case has a trap on bash 3.2, described in the pitfalls.
This is why [[Atomic-Writes]] and an atomic install matter for deployed scripts.

### Delivery: copy, source, or wrap

| Mechanism | Fix propagation | Blast radius | Failure mode |
|-----------|-----------------|--------------|--------------|
| Scaffold (copy once) | None by itself; needs a checker and upgrade PRs | One script | Silent drift |
| Sourced library (`. lib.sh`) | Immediate | Every script that sources it | One bad release breaks the estate; `.` searches `PATH` for a name with no slash (POSIX.1-2024 XCU 2.15 `dot`) |
| Wrapper runner (`golden-run script`) | Immediate | Every script that goes through it | The wrapper becomes a framework with its own bugs |

POSIX also leaves open whether a sourced file is run as it is parsed or parsed whole first (XCU 2.15 `dot`), so a truncated library may do nothing or run partially depending on the shell.
The lab picks scaffold plus checker because it is the only option whose failure is local and whose drift is measurable; a sourced library is worth adding only for code that must change in lockstep (for example a logging format), and then it should be versioned and pinned like any dependency (see [[Supply-Chain-Pinning-and-Verification]]).

### Conformance: static first, probe second

`golden-check.sh` runs six static checks per file - `shebang`, `executable`, `template`, `strict`, `main`, `options` - by reading the file only, with `grep -Fxq` for exact lines, `sed` for the marker, and `awk` for the last non-blank line.
With `-p` it also runs the script twice, `-h` (expect status 0, usage on stdout only) and `-Z` (expect status 2, usage on stderr only), with `env -i PATH=... TMPDIR=...`, `cd` into a scratch directory, and stdin from `/dev/null`.
`env -i` is the POSIX way to start a utility with an empty environment (POSIX.1-2024 XCU `env`).
The probe is a second opinion, not a sandbox: it executes the script, so it is only for scripts you are willing to run, and `GOLDEN_PROBE_WRAP` lets CI prefix a `timeout` or a container runner; `timeout` is a POSIX.1-2024 utility (XCU `timeout`), and macOS 27.3 ships a FreeBSD-derived `/usr/bin/timeout` (measured 2026-11), but which macOS release first shipped it was not checked, so test the runner image instead of assuming.
Static checks are line matches, so a comment that says `getopts ` satisfies `options`; the lab's `liar` fixture passes all six static checks and fails both probes, which is why the probe exists.
For exactness the proper tools are parse-based (see [[ShellCheck-Internals]]); the lab keeps greps so the mechanism is visible.

Exemptions are comment lines of the form `# golden-exempt: CHECK until=YYYY-MM-DD reason=TEXT`.
The check name must match, the reason must be non-empty, and the date is inclusive: on its last day the line is `EXEMPT`, the next day `FAIL ... exemption expired`.
Dates are compared as integers after deleting hyphens, and `GOLDEN_TODAY` replaces the system clock so the tests are deterministic.
The checker trusts a comment written by the author of the script, so in a real program the exemption list must be reviewed by the owning team in CI, not self-served (see the security section).

## Numbers and limits

| Quantity | Value | Source |
|----------|-------|--------|
| Rewrite-in-another-language threshold in Google's guide | more than 100 lines, or non-straightforward control flow | Google Shell Style Guide (as of 2026-11) |
| Linux limit on text after `#!` | 127 characters before 5.1, 255 since 5.1 | execve(2) (as of 2026-11) |
| Shell exit status, not found / not executable / signal | 127 / 126 / greater than 128 | POSIX.1-2024 XCU 2.8.2 |
| Signal death as `$?` | 128+N in most shells, 256+N in ksh93, 384+N in yash | shell matrix, 2026-10 |
| Statuses the template maps explicitly | HUP 129, INT 130, TERM 143 | lab, asserted under every shell |
| `getopts` option names | one alphanumeric character | POSIX.1-2024 XBD 12.2 Guideline 3 |
| `OPTIND` at shell start | 1 | POSIX.1-2024 XCU `getopts` |
| Emitted placeholder script | 69 lines (`wc -l`, macOS, 2026-11); the lab asserts fewer than 100 | lab |
| Checks per file | 6 static, 2 more with `-p` | lab |
| Lab size | 36 tests; all 36 pass under bash 5.3.20, bash 3.2.57, dash, zsh 5.9.2 native and `--emulate sh`, and ksh93u+ 2012-08-01 on the macOS host | lab, 2026-11 |
| Codecov Bash Uploader tampering | 108 windows between Jan 31 and Apr 1, 2021 | Codecov security update |
| Spotify's first Golden Path | written about six years before the 2020-08-17 post, in a Hack Week by eight engineers | Spotify Engineering |

No adoption percentage or time-saved figure is given here: none was found in a primary source, and one that is not measured in your own estate is a fiction (see [[Shell-Estate-Inventory-and-Risk-Ranking]]).

## Portability

The template and checker are written to POSIX `sh`; the table records what the lab proved on the macOS host and what it only asserts.
"Pending" means the lab asserts the same behavior and the integrator's matrix has not run it yet; nothing in a pending cell is an observation.

| Shell | Template and checker (36 tests) | What differs for a golden path |
|-------|--------------------------------|--------------------------------|
| POSIX sh (spec) | Defines `getopts`, `trap`, `set -eu`, `env -i` | `mktemp` is not POSIX; `pipefail` only in Issue 8 (2024) |
| macOS bash 3.2.57 (`/bin/sh`, posix mode) | All pass | Truncated function plus `set -e` plus EXIT trap exits 0 (lab-asserted, measured); without the trap or without `-e` it exits 2 (measured) |
| bash 5.3.20 | All pass | Same truncated file exits 2 (lab-asserted, measured) |
| zsh 5.9.2 native | All pass | Lowercase `path` is tied to `PATH`: `path=/nonexistent; sed` fails with status 127 (lab-asserted) |
| zsh 5.9.2 `--emulate sh` | All pass | Same assignment leaves `PATH` intact (lab-asserted, measured here) |
| dash (macOS `/bin/dash`) | All pass | Truncated file exits 2 (measured) |
| ksh93 | Pass on macOS ksh93u+ 2012-08-01; ksh93u+m 1.0.10 pending | Signal death is 256+N, hidden by the explicit `exit 143` |
| mksh | Pending | Non-interactive mksh catches `SIGTERM`; the template traps it anyway |
| yash | Pending | Signal death is 384+N, hidden by the explicit `exit` |
| posh | Pending | 0.14.1 aborts an empty `"$@"` under `set -u`; the template uses `${1+"$@"}` (shell matrix, 2026-10) |
| BusyBox ash | Pending | The lab ends its `mktemp` template in six `X` characters, which BusyBox 1.37.0 requires: its help says "TEMPLATE must end with XXXXXX", and a template with four `X` or a suffix fails with "Invalid argument" (measured on the Alpine 3.22 image, 2026-11) |

Utility cells were verified on the macOS host (BSD userland); `mktemp` and `awk` were also measured on the Debian 13 and Alpine 3.22 images (GNU coreutils, gawk, mawk, the one true awk, BusyBox), and uutils is pending the integrator's matrix.

| Utility | Used for | Note |
|---------|----------|------|
| `mktemp -d TEMPLATE` | Work directory | Not POSIX; GNU coreutils needs at least 3 trailing `X` in the last component, BusyBox exactly a trailing `XXXXXX` (both measured); uutils pending |
| `grep -Fxq -e LINE` | Exact-line checks | All options are POSIX; verified on macOS only |
| `sed -n 's/...//p'` with BRE | Marker and exemption parsing | POSIX BRE only |
| `awk 'NF { l = $0 } END { print l }'` | Last non-blank line | One program valid for gawk, mawk, the one true awk and BusyBox awk (all four print the same line on the Debian image, 2026-11); the lab does not branch on flavor |
| `head -n N`, `tail -n +N` | Test fixtures | POSIX forms; BSD `wc -l` pads, so tests strip spaces |
| `env -i` | Probe environment | POSIX.1-2024 XCU `env` |

## Worked example

The [lab](../labs/23-golden-paths-for-automation/) holds `new-script.sh`, `golden-check.sh` and `golden-paths.bats` (36 tests).
The block below is a simplified excerpt: lines copied from the framework that `new-script.sh` emits, with the unchanged `usage`, `log`, `die` and `run` helpers elided where marked.

```sh
#!/bin/sh
# golden-path: v1
# demo - copy items
set -eu

PROG=${0##*/}
dry_run=0
workdir=
# ... usage, log, die, run (dry-run chokepoint) ...
cleanup() {
  if [ -n "$workdir" ]; then
    rm -rf -- "$workdir"
  fi
}

exit_on_signal() {
  trap - EXIT
  cleanup || :
  exit "$1"
}

trap cleanup EXIT
trap 'exit_on_signal 129' HUP
trap 'exit_on_signal 130' INT
trap 'exit_on_signal 143' TERM

do_work() {
  for arg; do
    run printf 'item=%s\n' "$arg"
  done
}

main() {
  while getopts hn opt; do
    # ... h) usage; exit 0   n) dry_run=1   *) usage >&2; exit 2 ...
  done
  shift $((OPTIND - 1))
  workdir=$(mktemp -d "${TMPDIR:-/tmp}/$PROG.XXXXXX") || die "cannot create a work directory"
  do_work ${1+"$@"}
}

main ${1+"$@"}
```

Expected session (captured on macOS with `/bin/sh` being bash 3.2.57; the line formats shown are asserted by the lab, the file counts in the last line are from this run, and the 11 `PASS` lines are elided):

```
$ new-script.sh -p 'copy items' demo
$ ./demo a b
item=a
item=b
$ ./demo -n a b
+ printf item=%s\n a
+ printf item=%s\n b
$ ./demo -Z >/dev/null 2>&1; echo $?
2
$ new-script.sh demo; echo $?
new-script.sh: error: refusing to overwrite or create: demo
1
$ grep -vx 'set -eu' demo >lax; chmod +x lax
$ golden-check.sh demo lax
FAIL lax strict - no line 'set -eu'
golden-check.sh: 2 file(s), 1 failure(s), 0 exempt
```

The lab's tests are discriminating by construction:

- A trapped `kill -TERM` sent by the script to itself, which is synchronous and needs no timing, must give status 143, leave no directory in `TMPDIR`, and never print the line after the `kill`; a control script with the EXIT trap deleted must leak exactly one directory, so the leak check can fail.
- Each broken property (execute bit, CRLF shebang, wrong interpreter, no `set -eu`, no `main`, no marker, stale version, no `getopts`) must produce exactly one `FAIL` and five `PASS` lines.
- The `liar` fixture passes all six static checks and writes a canary file only when probed, which proves both that static checks never execute the script and that the probe does.
- `GOLDEN_PROBE_WRAP` is a logging wrapper that records the arguments, the working directory (a `golden-check.sh.XXXXXX` scratch directory) and the environment, which must not contain an exported variable from the test.
- The two checker scripts and the generated script pass the checker themselves (18 `PASS` lines), so the tooling follows its own contract.

## Pitfalls

> [!warning] The scaffold forks silently
> Trigger: the template is copied once and later improved; nothing links old copies to it.
> Symptom: half the estate lacks the fix for the last incident, and nobody can say which half.
> Fix: stamp `# golden-path: vN`, run the checker with a minimum version in CI, and ship upgrades as automated pull requests; Spotify's Golden State rationale is that scripts on the same path can be upgraded automatically.

> [!warning] A path longer than the off-path
> Trigger: the scaffold asks for twenty inputs or the template is three hundred lines of ceremony.
> Symptom: engineers copy an old script instead, and the "golden" population shrinks.
> Fix: shorten the path itself, not the documentation: Spotify's answer to "the tutorials are too long" was that the actual Golden Path should be made easier with fewer steps.
> The lab's placeholder script is 69 lines and the lab asserts it stays under 100.

> [!warning] The central script that everyone pipes into a shell
> Trigger: a shared helper or uploader is fetched and run by every pipeline with no pin.
> Symptom: Codecov's Bash Uploader was modified so that it sent `env` and `git remote -v` output to an attacker's address; the notice dated April 15, 2021 reports 108 windows between Jan 31 and Apr 1 in which the altered script was served.
> Fix: version and checksum-pin whatever the golden path distributes, and never make the golden path a `curl | sh`; see [[Piped-Installers]] and [[Supply-Chain-Pinning-and-Verification]].

> [!warning] An empty variable under `rm -rf`
> Trigger: cleanup uses a variable that may be empty, as in `rm -rf "$STEAMROOT/"*`.
> Symptom: the Steam for Linux issue opened on 2015-01-14 reports that moving a directory and running the client deleted everything the user owned; the thread identifies line 468 and notes that an empty `STEAMROOT` turns the argument into `/` plus a glob.
> Fix: initialize the variable empty before the trap, test `[ -n "$workdir" ]`, delete the directory itself with `--`, and prefer `${var:?}` where a missing value must abort (see [[Safe-rm-and-Destructive-Operations]]).

> [!warning] Truncated script exits 0 on bash 3.2
> Trigger: a download or copy stops inside a function body, in a script with `set -e` and an EXIT trap, run by macOS bash 3.2.
> Symptom: bash prints `syntax error: unexpected end of file` and exits 0, because the status of the EXIT trap replaces the syntax error's status; bash 5.3.20, dash, ksh93u+ and zsh give a nonzero status (measured 2026-11, and asserted per family by the lab); bash 3.2 exits 2 when either the EXIT trap or `-e` is absent, and with `trap 'exit 7' EXIT` it exits 7 (measured).
> Fix: deploy by atomic rename, verify a checksum or length before running, and do not use the exit status alone as proof of completion for installers that must run on stock macOS.

> [!warning] A lowercase `path` in zsh
> Trigger: a helper in a script that may run under native zsh assigns `path=...` (or the checker's own variable named `path`, which this lab hit).
> Symptom: `PATH` is replaced, so the next external command fails with `command not found: sed` and status 127; the zsh manual defines `path` as an array tied to `PATH`.
> Fix: never use `path`, `status` or other zsh special names for locals; the lab asserts that bash, dash, ksh93 and `zsh --emulate sh` are unaffected.

> [!warning] Probing executes the script
> Trigger: the conformance check runs `script -h` to verify the help contract.
> Symptom: a script that ignores its arguments does its work, and the lab's canary file proves it; with a relative path and a scratch working directory the damage is not contained, because the script's own absolute paths still resolve.
> Fix: run static checks on everything, probe only in a throwaway container or user with no credentials, and prefix a timeout through `GOLDEN_PROBE_WRAP`.

> [!warning] Exemptions that never end
> Trigger: an exemption is a free-text comment or a ticket with no date.
> Symptom: the exemption count only grows and the estate converges on the exceptions.
> Fix: require check, reason and end date, treat the end date as inclusive, fail on the next day, and chart the number of live exemptions and their median age as the health metric of the path.

> [!warning] `set -e` trusted as the safety net
> Trigger: the template relies on `-e` to stop after a failure that occurs in an `if` condition, an AND-OR list, a non-final pipeline stage or a command substitution.
> Symptom: execution continues past the failure, because POSIX turns `-e` off in exactly those places (XCU 2.15 `set`, `-e`).
> Fix: write `|| die` where a failure must stop the script and keep `-e` as a tripwire only.

## Security and robustness

- Trust boundary of the template: it is code that runs with every author's privileges, so release it like a dependency - signed or checksummed, pinned by version, reviewed by its owners - and never fetch it at run time (see [[Supply-Chain-Pinning-and-Verification]]).
- The checker's static mode reads files and never executes them; keep it that way by default and make the probe an explicit flag that CI runs inside a sandbox (see [[Sandboxing-Scripts]]).
- The probe's `env -i` removes inherited secrets, `cd` to a scratch directory removes relative-path accidents, and `/dev/null` as stdin removes prompts, but none of this is a security boundary: the script still has the user's filesystem and network.
- Work directories come from `mktemp -d`, which creates a new directory with a random name (mode 0700 on macOS, GNU coreutils on Debian 13 and BusyBox 1.37.0 on Alpine 3.22, measured 2026-11); a predictable name in a shared `/tmp` is a symlink-race target (see [[Temporary-File-Attacks]]).
- Exemptions are privileged: a comment inside the file is self-served by whoever edits the file, so require the owners of the golden path to approve any change that adds one, for example through a code-owner rule on the diff that touches lines starting with `# golden-exempt:`.
- Never let an argument choose a directory that cleanup deletes; the template deletes only the directory it created.
- Do not use the golden path to launder setuid: Linux ignores setuid bits on scripts and the check does not need to model them.

## The principal's view

The decision is not "write a standard" but "what is the smallest contract whose violation has hurt us, and can we make the right behavior cheaper than the wrong one".
The answer is usually five or six things - interpreter, strictness, option parsing, exit codes, cleanup, dry run - and a final `main`; anything beyond that is style and belongs in lint.
The trade-offs are explicit:

- POSIX `sh` costs arrays, the double-bracket test, process substitution and, before Issue 8, `pipefail`, and buys the same behavior on macOS bash 3.2, Alpine BusyBox, Debian dash and zsh.
  Google chose the opposite, mandating bash and `#!/bin/bash` so that "there is generally no need to strive for POSIX-compatibility" (as of 2026-11); either is defensible if it is one choice for the estate and the checker enforces it.
- A scaffold gives local ownership and drift; a library gives propagation and blast radius.
  Pick the scaffold and measure drift unless you have a release process that can carry a library.
- Building the scaffold and checker costs platform time forever (template releases, support, upgrade PRs); buying an internal developer portal's template feature moves the same work elsewhere (see [[Build-versus-Buy-for-Tooling]]).
- Mandates without support create the Spotify failure in reverse: the path exists but nobody answers questions on it.

Measure four things: the share of scripts on the current template version, the number and age of live exemptions, time from "I need a script" to a passing first CI run, and incidents whose cause was a gap in the contract (see [[Incident-Reviews-of-Script-Failures]]).
Retire the golden path for a given script when it crosses the point where shell stops being the right language: more than about 100 lines or non-straightforward control flow (Google's rule), data structures, concurrency, or tests that need more than `bats`.
At that point the golden path is the migration, and the contract (options, exit codes, cleanup, dry run) becomes the specification of the replacement; see [[Migrating-Shell-to-Real-Languages]].
The same path idea generalizes beyond shell: see [[Platform-Engineering-Paved-Roads-and-Deprecation]] for paved roads and deprecation.

## Interview questions

> [!question] L5: What is a golden path, and how is it different from a style guide or a linter?
>
> > [!success]- Answer
> > A golden path is the opinionated, supported route to build something, delivered as artifacts (a scaffold, docs, support) and not only as rules.
> > A style guide states what good looks like; a linter enforces the part of it that can be matched on syntax.
> > A golden path adds the scaffold that makes the compliant script the cheapest one, and a report of who is on the path.
> >
> > Follow-up: What does a team give up by leaving the path?

> [!question] L5: Predict the output and exit status.
>
> ```sh
> set -eu
> trap 'echo cleanup' EXIT
> trap 'exit 143' TERM
> echo start
> kill -TERM "$$"
> echo unreachable
> ```
>
> > [!success]- Answer
> > It prints `start` and then `cleanup`, and exits with status 143.
> > The `kill` sends `SIGTERM` to the shell itself, the TERM trap runs and calls `exit 143`, and `exit` runs the EXIT trap before the shell terminates.
> > `unreachable` is never printed, and the explicit number is the same in every shell, unlike a real signal death (128+N, 256+N in ksh93, 384+N in yash).
> >
> > Follow-up: How does the parent's view differ from the script having died of `SIGTERM`?

> [!question] L5: Debug this cleanup: what can go wrong?
>
> ```sh
> #!/bin/sh
> set -eu
> cleanup() { rm -rf "$workdir/"*; }
> trap cleanup EXIT
> workdir=$(mktemp -d)
> ```
>
> > [!success]- Answer
> > The trap is installed before `workdir` exists, so an early exit runs `cleanup` with an unset variable, which `set -u` turns into an error inside the trap.
> > If the variable were set to empty, the command would be `rm -rf "/"*`, the shape of the Steam incident.
> > It also removes the contents but leaves the directory itself behind.
> > Initialize `workdir=` first, test `[ -n "$workdir" ]` in `cleanup`, and run `rm -rf -- "$workdir"`.
> >
> > Follow-up: Why not `trap 'rm -rf "$workdir"' EXIT` with single quotes?

> [!question] L6: Why does the template call `main ${1+"$@"}` and why is `main` the last line?
>
> > [!success]- Answer
> > posh 0.14.1 aborts on an empty `"$@"` under `set -u` even though POSIX exempts `@` and `*`, and `${1+"$@"}` expands to nothing when there is no first argument.
> > `main` is last because a shell executes a script as it reads it: a file truncated before the call defines functions and does nothing.
> > A file cut inside a function is a syntax error, and a flat script cut anywhere runs its first half.
> >
> > Follow-up: What does bash 3.2 do with the cut-inside-a-function case when `set -e` and an EXIT trap are present?

> [!question] L6: Why check statically before probing, and what can static checks not prove?
>
> > [!success]- Answer
> > Probing runs the script, so an unknown script can act on the real system; static checks only read it.
> > Static checks match text, so a comment that mentions `getopts` passes `options`; the lab's `liar` fixture passes all six and fails both probes.
> > The probe proves behavior (help on stdout, usage error 2 on stderr) but needs a sandbox and a timeout.
> >
> > Follow-up: What would you use instead of `grep` for the static half in production?

> [!question] L6: Design the exemption mechanism: which fields, which failure, which metric?
>
> > [!success]- Answer
> > An exemption names one check, a reason and an end date, and it is inclusive of the end date and fails the next day.
> > An exemption with no reason or for a different check does not apply.
> > The metric is the number of live exemptions and their median age, reviewed by the owners of the path, because a comment in the file is self-served.
> >
> > Follow-up: Who must approve a diff that adds an exemption line?

> [!question] L7+: Scaffold, sourced library, or wrapper runner: which do you pick for 2000 scripts and why?
>
> > [!success]- Answer
> > The scaffold with a checker: a bad template release breaks only new scripts, and drift is measured by the marker and the minimum version.
> > A library propagates fixes instantly and also bad releases, so reserve it for code that must change in lockstep and pin it.
> > A wrapper becomes a framework whose bugs affect every script and which hides what actually runs.
> >
> > Follow-up: What would change your answer if all 2000 scripts ran in one monorepo with a single release train?

> [!question] L7+: Template version 2 changes the exit-code contract and 400 scripts are on version 1: what is the rollout?
>
> > [!success]- Answer
> > Raise the minimum version only after an automated upgrade pull request exists for each script, and ship the checker's `stale` result as a warning first.
> > Give each owner a window, with exemptions for stale scripts that carry an end date, and remove the old template from the scaffold so new scripts start on version 2.
> > Track conformance weekly and escalate by exemption age, not by naming teams.
> >
> > Follow-up: What do you do about callers that depended on the old exit codes?

> [!question] L7+: A team refuses the golden path and ships its own framework: what do you do?
>
> > [!success]- Answer
> > First ask what the path costs them that it should not: Spotify's lesson is that the path must be shorter than the alternative and supported, so a refusal is data about the path.
> > If the framework meets the contract (options, exit codes, cleanup, dry run) and passes the checker, adopt it as a second implementation; if it does not, record an exemption with an end date and the support terms.
> > Decide on risk using the estate inventory (see [[Shell-Estate-Inventory-and-Risk-Ranking]]), not on preference.
> >
> > Follow-up: When is the right answer to stop writing shell for that team?

## Related

Prerequisites: [[Org-Shell-Standards-and-Lint-Rollout]], [[Unofficial-Strict-Mode-Critique]]

Next: [[Migrating-Shell-to-Real-Languages]]

See also: [[Platform-Engineering-Paved-Roads-and-Deprecation]], [[Shell-Estate-Inventory-and-Risk-Ranking]], [[Ownership-and-On-Call-for-Scripts]], [[Incident-Reviews-of-Script-Failures]], [[Build-versus-Buy-for-Tooling]], [[Exit-Code-Contracts]], [[Cleanup-Traps-and-Re-Raising-Signals]], [[Dry-Run-and-Apply]], [[Argument-Parsing-and-CLI-Design]], [[Atomic-Writes]], [[Safe-rm-and-Destructive-Operations]], [[Piped-Installers]], [[Supply-Chain-Pinning-and-Verification]], [[Sandboxing-Scripts]], [[Temporary-File-Attacks]], [[Dropping-Privileges]], [[ShellCheck-Internals]]

## Further reading

- Spotify Engineering, "How We Use Golden Paths to Solve Fragmentation in Our Software Ecosystem" (2020-08-17): the origin of the term, the "opinionated and supported" definition, the Golden State checklist, and the lessons on tutorial length and ownership.
- CNCF TAG App Delivery, Platforms White Paper: places "golden path templates and docs" among platform capabilities.
- Backstage documentation, Software Templates: a product implementation of scaffolding as tasks.
- Google Shell Style Guide: the 100-line rewrite rule, the bash-only mandate, the `main` convention, and the ban on SUID.
- POSIX.1-2024 XCU 2.8.2, 2.12 and 2.15 (`set`, `trap`, `dot`), `getopts` and `env`; XBD 12.2 Utility Syntax Guidelines: the exit-status rules, the trap deferral rule, `-e` exceptions, and single-character options.
- execve(2), Linux man-pages: the interpreter-script limits and the set-user-ID rule.
- zsh manual, Parameters: `path` as an array tied to `PATH`.
- Codecov, "Bash Uploader Security Update" (2021-04-15): a primary account of a distributed shell script being tampered with.
- Steam for Linux issue 3671 (2015-01-14): the original report of an `rm -rf` with an empty variable.
