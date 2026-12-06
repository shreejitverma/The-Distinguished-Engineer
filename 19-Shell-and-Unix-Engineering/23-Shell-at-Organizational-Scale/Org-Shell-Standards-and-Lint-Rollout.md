---
type: playbook
track: [sde, distinguished]
level:
status: solid
last_reviewed:
sources:
  - "https://github.com/koalaman/shellcheck/blob/master/shellcheck.1.md"
  - "https://github.com/koalaman/shellcheck/blob/master/CHANGELOG.md"
  - "https://github.com/koalaman/shellcheck/blob/master/README.md"
  - "https://github.com/koalaman/shellcheck/blob/master/shellcheck.hs"
  - "https://github.com/koalaman/shellcheck/wiki/Ignore"
  - "https://github.com/koalaman/shellcheck/wiki/Directive"
  - "https://github.com/koalaman/shellcheck/wiki/Optional"
  - "https://github.com/koalaman/shellcheck/wiki/SC2148"
  - "https://github.com/koalaman/shellcheck/wiki/Integration"
  - "https://github.com/mvdan/sh/blob/master/cmd/shfmt/shfmt.1.scd"
  - "https://github.com/mvdan/sh/blob/master/CHANGELOG.md"
  - "https://spec.editorconfig.org/"
  - "https://git-scm.com/docs/git-blame"
  - "https://docs.github.com/en/actions/reference/workflows-and-actions/workflow-syntax"
  - "https://github.com/actions/runner-images/blob/main/images/ubuntu/Ubuntu2404-Readme.md"
  - "https://github.com/rhysd/actionlint/blob/main/docs/checks.md"
  - "https://google.github.io/styleguide/shellguide.html"
  - "https://pubs.opengroup.org/onlinepubs/9799919799/utilities/V3_chap02.html"
  - "https://pubs.opengroup.org/onlinepubs/9799919799/idx/utilities.html"
  - "https://pubs.opengroup.org/onlinepubs/9799919799/utilities/xargs.html"
  - "https://github.com/mvdan/sh/blob/v3.14.1/cmd/shfmt/main.go"
  - "https://github.com/mvdan/sh/blob/v3.14.1/cmd/shfmt/shfmt.1.scd"
  - "https://github.com/mvdan/sh/blob/master/cmd/shfmt/main.go"
  - "https://github.com/actions/runner-images/issues/14748"
  - "https://github.com/github/docs/blob/main/data/reusables/actions/supported-shells.md"
---

# Org Shell Standards and Lint Rollout

> [!summary] Claim
> A shell standard becomes real only when a pinned linter and formatter, one configuration per repository, shebang-based discovery, and a ratchet keyed by file and warning code are enforced by a gate that treats its own failure as a failure, so the estate improves monotonically instead of being fixed once and decaying.

Part of [Shell at Organizational Scale](README.md) in [Shell and Unix Engineering](../README.md).

## TL;DR

- Mechanism: the gate discovers scripts by shebang, checks the tool pin, runs `shellcheck -f gcc` over all of them, and compares per-file, per-code counts with a committed baseline that may only shrink.
- Rule: pin the ShellCheck and shfmt versions, keep exactly one `.shellcheckrc` at the repository root, require a reason on every `disable` directive, and never let a nested rc silently replace the root one.
- Trap: a severity floor such as `-S warning` hides SC2086 (an `info`), and a gate that pipes ShellCheck through `tee`, `xargs`, or `|| true` turns "the linter crashed" into "no findings".
- Portability: ShellCheck reads the dialect from a directive, then the shebang, then a `.bash`, `.bats`, `.dash`, or `.ksh` extension, and `.sh` sets nothing, so an unmarked `.sh` file gets SC2148 and only the shebang tells the linter which shell the file is for.
- When not to use it: a repository with a handful of scripts should simply be fixed to zero findings, and logic that has outgrown shell (the Google guide's line is 100 lines or non-straightforward control flow) belongs in a real language, not in a deeper baseline.

## Mental model

```mermaid
flowchart LR
  std["Written standard:<br/>dialect, header, format,<br/>suppression and size rules"] --> cfg["Repo config:<br/>.shellcheckrc, .editorconfig,<br/>tool pin file"]
  cfg --> disc["Discover scripts<br/>by shebang and by name"]
  disc --> pin["Check tool pin"]
  pin --> run["shellcheck -f gcc<br/>over every script"]
  run --> st{"exit status<br/>0 or 1?"}
  st -- "2, 3, 4" --> gatefail["Gate fails (exit 2):<br/>never read as no findings"]
  st -- "0 or 1" --> rat["Ratchet:<br/>per path and code counts<br/>against the baseline"]
  rat -- "any count rose<br/>or a pair is new" --> block["Block the change"]
  rat -- "no count rose" --> pass["Pass"]
  pass --> tight["Tighten baseline<br/>when counts fell"]
  tight --> cfg
```

The standard is prose until it is translated into three committed artifacts: configuration (`.shellcheckrc`, `.editorconfig`), a tool pin, and a baseline.
The gate reads those artifacts, finds every script by its shebang rather than its name, and refuses to run on an unpinned tool.
ShellCheck's exit status is split at the first diamond: 0 and 1 are results to be judged, while 2, 3, and 4 mean the linter did not do its job and end the run with a gate failure.
Only then does the ratchet compare counts keyed by file and code with the baseline, block any increase, and let a decrease flow back into a tighter baseline, which closes the loop that makes the estate improve monotonically.

## How it works

### A standard is six decisions, not one tool

A written shell standard has to settle six things, and each one maps to a mechanism with its own failure mode.

| Decision | Typical answer | Mechanism that enforces it |
|---|---|---|
| Which interpreter | One: bash for executables (Google guide: "Bash is the only shell scripting language permitted for executables", with `#!/bin/bash` and minimal flags), or POSIX `sh` where the target is a container or BusyBox image | shebang plus ShellCheck dialect, found by discovery |
| How the dialect is declared | A shebang on every script, a `shell=` directive on include-only files | ShellCheck order: directive, shebang, then `.bash`/`.bats`/`.dash`/`.ksh` extension (man page, `-s`) |
| Formatting | `shfmt` with the options from `.editorconfig`; the `shfmt -i 2 -ci -bn` flags "closely resemble Google's shell style" (shfmt man page, EXAMPLES) | `shfmt -d` in the gate |
| Static analysis | ShellCheck at a pinned version, one rc file, a ratchet | the gate in this note |
| Suppression policy | Every `disable` has a reason, no `disable=all`, no range that hides a family | `directive-hygiene.sh` in the lab |
| Size and escape hatch | Past a size or control-flow threshold, rewrite (Google guide: more than 100 lines "or that uses non-straightforward control flow logic") | review, plus [[Migrating-Shell-to-Real-Languages]] |

ShellCheck deliberately owns only analysis: its README says it "does not attempt to enforce any kind of formatting or indenting style" and points to shfmt for that.
So "the standard" is always at least two tools, and the rest of this note is about keeping their configuration, versions, and coverage consistent across thousands of files.

The runtime half of the standard is easy to forget.
GitHub Actions runs a `run:` step with `bash -e {0}` when no `shell:` is given and with `bash --noprofile --norc -eo pipefail {0}` when `shell: bash` is given explicitly (GitHub Docs, workflow syntax, `jobs.<job_id>.steps[*].shell`, fetched 2026-11-29).
A snippet that is correct under the second form (a failing early stage of a pipeline aborts) is silently weaker when pasted into a script file that starts with `#!/bin/bash` and nothing else, so the standard has to name the header (`set -euo pipefail` or the team's chosen subset, see [[Exit-Code-Contracts]] and [[errexit-Semantics-and-Exceptions]]).
`pipefail` itself is part of the shell language since POSIX.1-2024: the exit status of a pipeline depends on it (POSIX.1-2024 XCU 2.9.2), and the pipeline's `set -o pipefail` setting at the time it begins is the one that counts.

### Discovery: coverage is the first-order bug

A linter checks the files it is given and nothing else; ShellCheck has no directory walker, and by default it follows `source` only into files named on the command line unless `-x` or `external-sources=true` is set (man page, `-x`).
A gate that runs `shellcheck **/*.sh` therefore has a hole the size of every extensionless script in `bin/` and every `.bash` or `.ksh` file, and it passes for the wrong reason.

The filename is the wrong key because POSIX never made it one.
The shell command language says that if the first line of a file of shell commands starts with `#!`, "the results are unspecified" (POSIX.1-2024 XCU 2.1), and for an executable without a usable shebang the shell falls back to running it as a script when `execl()` fails with `ENOEXEC` (POSIX.1-2024 XCU 2.9.1.6).
So the thing that decides which shell runs a file is the shebang (kernel-level, outside POSIX) or, if absent, whichever shell happened to launch it, which is exactly why ShellCheck cannot guess a dialect without one and reports SC2148 "Tips depend on target shell and yours is unknown" (ShellCheck wiki, SC2148).
The SC2148 wiki page states the same rule from the other side: a `.sh` extension does not imply `--shell=sh` "since it's so generic".

The lab script `find-scripts.sh` implements the discovery rule as a union of two sets, and the lab asserts each side:

- `all`: every regular file whose first line is a shebang that names a shell (`sh`, `bash`, `dash`, `ash`, `ksh`, `ksh93`, `mksh`, `zsh`, `busybox`), looking through `env` and skipping its options and `NAME=value` words, whatever the file is called.
- `glob`: every `*.sh` file, which adds the scripts that lack a shebang, so that they are linted and ShellCheck reports their missing dialect instead of nobody noticing.
- `.git` is pruned, python and plain-text files are skipped, and symlinks and file names containing a newline are out of scope (the script says so in its header).

shfmt has the same problem and exposes the knob directly: when walking directories it skips non-shell extensions such as `foo.go`, uses shell extensions and extensionless files with a shell shebang by default, and takes `--detect exec` (also read shebangs of executable files, "costing an extra stat per skipped file") or `--detect all` (read the shebangs of all regular files) (shfmt man page, `--detect`).

Two cheap coverage metrics fall out of discovery and belong on the dashboard before any finding count: the number of scripts discovered, and the number of scripts the gate actually passed to the linter.
A gate that finds zero scripts must fail, and the lab gate does: "a gate that checks nothing must not pass".

### Configuration resolution: two systems with opposite inheritance

ShellCheck looks for `.shellcheckrc` (then `shellcheckrc`) in the script's directory and each parent directory (man page, RC FILES), and the implementation stops at the first file it finds: `getConfigPaths` builds the list from the script's directory up to the root and appends the home-directory and XDG paths last, and `findConfig` returns the first one that exists (shellcheck master `shellcheck.hs`, `getConfigPaths`, `findConfig`, fetched 2026-11-29).
The man page describes the search but never says that several rc files are combined, and the code does not combine them: a nested `.shellcheckrc` replaces the one above it, and `~/.shellcheckrc` is read only when no rc exists in any parent.
Three consequences follow, and the lab proves two of them:

- A team rc that sets one option silently drops every `disable=` and `enable=` of the org rc above it (lab test "the nearest .shellcheckrc replaces the one above it"): with `disable=SC2086` at `org/` and only `enable=quote-safe-variables` at `org/team/`, `org/team/b.sh` gets SC2086 back, and restating the `disable` restores silence.
- Any rc in the repository, even a comment-only one, shadows a personal `~/.shellcheckrc` (lab test "a repository rc shadows a personal ~/.shellcheckrc"), so a repository with a root rc lints identically on every laptop and in CI, and a repository without one lints differently for everyone.
- `--rcfile FILE` replaces the search, `--norc` disables it, and `SHELLCHECK_OPTS` is split on spaces and prepended to every invocation (man page), so an environment variable on a CI runner can change the result without any file in the repository changing.

EditorConfig, which both shfmt and (in newer ShellCheck builds) the linter read, has the opposite rule.
The EditorConfig specification searches the file's directory and every parent until a file with `root = true`, and "pairs from the closer EditorConfig file are read last, so pairs in closer files take precedence" (EditorConfig specification, "File Processing", fetched 2026-11-29).
So in one repository, a nested `.editorconfig` layers on top of its parent while a nested `.shellcheckrc` replaces its parent, and a standard that relies on directory inheritance is right for one tool and wrong for the other.

ShellCheck's own support for `shellcheck.*` keys in `.editorconfig` ("Support EditorConfig `shellcheck.*` keys") is listed under the unreleased "Git" section of the ShellCheck changelog, after v0.11.0 (CHANGELOG, fetched 2026-11-29); I observed ShellCheck 0.11.0 reporting SC2086 on a file whose `.editorconfig` section said `shellcheck.disable=SC2086`, so on a pinned 0.11.0 those keys do nothing.
The same changelog section adds `--files-from FILE` and `extended-analysis=local`, which the 0.11.0 `--help` does not list: master documentation describes tools that a pinned release may lack, so read the man page of the version you pin.

shfmt's configuration has three rules a rollout has to know, each asserted in the lab:

- With no formatting flags, shfmt takes indentation and the rest from `.editorconfig`; "If any parser or printer flags are given to the tool, no EditorConfig formatting options will be used" (shfmt man page, DESCRIPTION).
  A CI job that passes `-i 2` while editors read an `.editorconfig` that says 4 will disagree forever (lab: `shfmt -d four.sh` passes under an indent of 4, and `shfmt -d -i 2 four.sh` fails with a diff).
- The dialect is detected from the file name and, failing that, from a shell shebang, with `bash` as the fallback (shfmt man page, `-ln`), so `#!/bin/sh` followed by `a=(1 2)` is a parse error and the same line under `#!/bin/bash` is fine (lab test "shfmt parses by the shebang"), which makes `shfmt` a cheap parse-time portability gate for `sh` scripts.
- EditorConfig `ignore = true` sections are honoured when shfmt walks a directory, skipped when a file is named directly, and re-applied by `--apply-ignore` (shfmt man page; lab test), so any tool that formats one file at a time must pass that flag or it will rewrite vendored code.

### Version pinning: the baseline is a function of the tool version

A ShellCheck release changes what it reports even for unchanged scripts.
The changelog says so about 0.9.0: "ShellCheck now has a Data Flow Analysis engine ... Existing checks will gradually start using it, which may cause them to trigger differently (but more accurately)", and SC2086 itself "Now uses DFA to make more accurate predictions about values".
Each release adds codes (counted from the changelog: eight in 0.9.0, SC2316 to SC2323; nine in 0.10.0, SC2324 to SC2326 and SC3012 to SC3017; eight in 0.11.0, SC2327 to SC2332, SC3062, and the optional SC2335) and changes defaults (0.11.0 turned SC2002, useless use of `cat`, off by default and made SC2236 and SC2237 optional under `avoid-negated-conditions`).
Meanwhile the Ubuntu 24.04 hosted runner image lists `shellcheck 0.9.0-1` in its installed software (runner-images, Ubuntu 24.04 readme, image version 20261122.23.1, fetched 2026-11-29), two releases behind the 0.11.0 that a current Homebrew install gives you, and the same file's announcements say the `ubuntu-latest` label moves to Ubuntu 26.04 in November 2026.
The ShellCheck README says it is "a good idea to manually install a specific ShellCheck version regardless", which "avoids any surprise build breaks when a new version with new warnings is published".

So a baseline is only meaningful together with the tool version that produced it.
The lab's `pin-check.sh` makes that a gate step: it reads `shellcheck=VERSION` from a pin file, runs `shellcheck --version`, takes the `version:` line, and exits 0 on equality, 1 on a mismatch, and 2 when the tool is missing or cannot report a version.
The same pin has to be what developers, pre-commit (the README's hook is pinned by `rev: v0.11.0`), and CI install, and a version bump is its own change: bump the pin, regenerate the baseline with `snapshot`, and review the delta as code, never mixed with feature work.

### The ratchet: why the key is the file and the code

The obvious rollout, "turn on the linter and fix everything", fails on any real estate because the first run produces thousands of findings that nobody can fix in one change.
The three tempting shortcuts each fail in a specific way:

| Shortcut | Why it fails |
|---|---|
| Raise the severity floor in steps (`-S error`, then `warning`, then `info`) | Severity is the check author's estimate of how likely a pattern is wrong, not of how much damage it does, and SC2086 (unquoted expansion) is `info`, so a `warning` floor exempts the most common destructive bug |
| Lint only changed files or changed lines | Moved code is "changed", untouched dangerous code is never reported, and the first author to touch a 2,000-line file inherits all of it |
| Baseline keyed by file and line | Any edit above a finding shifts its line, so the baseline reports it as new, and a mass reformat invalidates the whole file |

The ratchet keys on `(path, code)` and stores a count.
A change may not raise any count, may not introduce a pair that is not in the baseline (a new file starts at zero tolerance), and may lower counts freely, after which `tighten` writes the smaller baseline.
Because it counts findings instead of tracking positions, it is indifferent to code that only moves, which the lab asserts through the gate: adding two comment lines above a finding changes its line number and nothing else, and the gate still passes.

The core of `ratchet.sh`, verbatim from the lab:

```sh
# AWK_COUNT defines count_line(), shared by snapshot and check: it counts one gcc line into n[path SUBSEP code].
AWK_COUNT='
function count_line(line,    path, code) {
  if (match(line, /:[0-9][0-9]*:[0-9][0-9]*: /) == 0) return
  path = substr(line, 1, RSTART - 1)
  if (match(line, /\[SC[0-9][0-9]*\]$/) == 0) return
  code = substr(line, RSTART + 1, RLENGTH - 2)
  n[path SUBSEP code]++
}
'

# shellcheck disable=SC2016 # awk program text, not a shell expansion
AWK_SNAPSHOT='
{ count_line($0) }
END { for (k in n) { split(k, p, SUBSEP); printf "%s\t%s\t%d\n", p[1], p[2], n[k] } }
'

# shellcheck disable=SC2016 # awk program text, not a shell expansion
AWK_CHECK='
BEGIN { FS = "\t" }
FILENAME == ARGV[1] { if ($0 != "") base[$1 SUBSEP $2] = $3; next }
{ count_line($0) }
END {
  for (k in n) {
    split(k, p, SUBSEP)
    if (!(k in base)) { printf "new\t%s\t%s\t%d\n", p[1], p[2], n[k]; bad++ }
    else if (n[k] > base[k] + 0) { printf "worse\t%s\t%s\t%d -> %d\n", p[1], p[2], base[k], n[k]; bad++ }
    else if (n[k] < base[k] + 0) { printf "better\t%s\t%s\t%d -> %d\n", p[1], p[2], base[k], n[k]; good++ }
  }
  for (k in base) {
    if (!(k in n)) { split(k, p, SUBSEP); printf "gone\t%s\t%s\t%d -> 0\n", p[1], p[2], base[k]; good++ }
  }
  printf "summary\t%d regressions\t%d improvements\n", bad, good
  if (bad > 0) exit 7
}
'
```

`check` exits 0 when no pair got worse, 1 on a regression, and 2 when it could not run, and it prints one line per difference (`new`, `worse`, `better`, `gone`) followed by a `summary` line, sorted with `LC_ALL=C` so that the baseline and the report diff cleanly.
The baseline file is the same tab-separated, sorted text, so two branches that each fix different findings merge as line-oriented text edits.

The ratchet has three known holes, and a review process has to cover them.
Fixing one finding and adding another of the same code in the same file nets to zero and passes.
A rename is a delete plus an add, so the renamed file appears as `new` and its old entry as `gone`, and the baseline has to be updated in the same commit.
A directive that suppresses the new finding passes the ratchet while hiding it, which is what the suppression policy in the next section exists to bound.

### Suppression policy: directives are debt with a reason

A directive hides a finding by its position in the syntax tree, not by its line (see [[ShellCheck-Internals]]), and the documented scope is awkward: `# shellcheck disable=SC####` before `command1; command2; command3` affects only `command1` (ShellCheck wiki, Ignore, which cites issue 3448).
Directives are written as comments, and a trailing `# reason` after the directive is accepted by the parser, so a reason can be mandated without any tooling support from ShellCheck.
ShellCheck does not require one, so the org has to: `directive-hygiene.sh` flags `# shellcheck disable=...` lines with no ` # reason` text and any `disable=all`, prints `FILE:LINE: no-reason: ...` or `FILE:LINE: disable-all: ...`, and exits 1 on any violation.
The rc file is the right place for policy-level disables that apply to a whole repository, each with a comment, and the directive is the right place for a one-off with a reason.
Optional checks are "more subjective rather than more comprehensive" and "may conflict with each other" (ShellCheck wiki, Optional), so an org rc should enable a deliberate few, not `enable=all`.

### Gate semantics: the linter's exit status has five values

ShellCheck exits 0 for no issues, 1 for issues, 2 for files that could not be processed, 3 for bad invocation syntax, and 4 for bad options (man page, RETURN VALUES; asserted in the lab against real invocations: clean file 0, SC2086 file 1, missing file 2, unknown flag 3, unknown format 4).
Only 0 and 1 are results.
A gate that maps "nonzero" to "findings" cannot tell a policy violation from a typo in its own command line, and the failure that matters is the quiet one: the linter dies, prints nothing, and the pipeline reads no findings as success.

The lab gate's core, verbatim:

```sh
rc=0
"$sc" -f gcc -- "$@" >"$work/findings" || rc=$?
case $rc in
  0 | 1) ;;
  *)
    printf 'lint-gate: %s failed with status %s; refusing to treat that as "no findings"\n' "$sc" "$rc" >&2
    exit 2
    ;;
esac

case $mode in
  snapshot) sibling ratchet.sh snapshot "$work/findings" ;;
  check) sibling ratchet.sh check "$baseline" "$work/findings" ;;
  *) exit 2 ;;
esac
```

Four other ways to lose the status are common enough to name.

- Piping through another command (`shellcheck ... | tee lint.log`) makes the pipeline's status the last command's unless `pipefail` is set, which also mixes ShellCheck's 1 with real failures (see [[pipefail-and-PIPESTATUS]]).
- `shellcheck ... || true` turns every status into success.
- Batching through `xargs` folds the statuses together: POSIX gives `xargs` only the range "1-125" for "one or more of the invocations of utility returned a non-zero exit status" (POSIX.1-2024 `xargs`, EXIT STATUS), and in practice a child exiting 1 and a child exiting 4 both produce 1 under macOS `xargs` and 123 under GNU findutils 4.11.0 (measured here; lab test "xargs folds a command's findings status 1 and failure status 4 into one status").
  See [[xargs-and-Argument-Batching]].
- Passing all files in one command line is bounded by `ARG_MAX` (1048576 bytes from `getconf ARG_MAX` on the macOS 27.3 host used here; see [[Program-Startup-argv-envp-and-ARG_MAX]]), so a very large estate needs batching that preserves per-batch statuses (a loop over fixed-size batches that inspects each status), or the `--files-from` option that exists only in builds after v0.11.0.

ShellCheck output formats are `tty`, `gcc`, `checkstyle`, `diff`, `json1`, `json`, and `quiet` (man page, FORMATS); there is no SARIF formatter, so a code-scanning UI needs a converter you own.
The lab parses `gcc` (`<file>:<line>:<column>: <type>: <message> [SC####]`) because it is one finding per line and stable; `json1` carries the same fields plus a `fix` object, and `-f diff` emits an auto-fix as a unified diff "that can be piped to `git apply` or `patch -p1`" (man page).

Inline CI scripts are an estate of their own: a `run:` block has no file and no shebang, so file discovery never sees it.
actionlint runs ShellCheck on `run:` steps only when the step's shell is `bash` or `sh`, replaces `${{ }}` expressions with underscores, and disables SC1091, SC2050, SC2194, SC2154, SC2157, and SC2043 because they conflict with expression syntax (actionlint docs, "shellcheck integration for `run:`", fetched 2026-11-29).
The standard that closes the gap is simpler than the tooling: a `run:` block longer than a few lines moves into a file with a shebang, which is the golden-path argument of [[Golden-Paths-for-Automation]].

### Rollout phases and exit criteria

| Phase | What the gate enforces | Exit criterion | Failure mode if skipped |
|---|---|---|---|
| 0 Observe | Nothing blocks; the job publishes scripts discovered, scripts linted, and counts by code | Coverage (linted over discovered) is known and the pin is chosen | A baseline built on partial coverage hides whole directories |
| 1 Format | `shfmt -d` on the files; one mass-format commit | The tree is stable under `shfmt -d` | Whitespace noise buries real changes in every later diff |
| 2 Ratchet | Pin check, discovery, ShellCheck, ratchet against the committed baseline | Baseline committed, owners named for each directory, gate required for merge | Every PR argues about old findings, or the gate is bypassed |
| 3 Burn down | Same gate; the baseline is tightened with `tighten` | Per code, in order of blast radius, counts reach zero and the code leaves the baseline | Bulk mechanical fixes change behavior (see the pitfall on `-f diff`) |
| 4 Strict | Plain `shellcheck` exit status, empty baseline deleted, optional checks per team | No baseline file, no `disable=all`, every `disable` has a reason | A permanent baseline becomes the new normal |

The formatting commit in phase 1 is cheap to undo in `git blame`: `git blame --ignore-revs-file FILE` and the `blame.ignoreRevsFile` setting ignore the listed revisions, in a file of "one unabbreviated object name per line" in which "whitespace and comments beginning with `#` are ignored" (git-blame documentation, fetched 2026-11-29).
Formatting does not change the ratchet baseline at all, since the baseline counts findings and a formatter moves lines but does not add or remove findings, which is why formatting first and snapshotting second costs nothing.

Phase 3 order is a risk decision, not an alphabetical one: fix codes in destructive code paths first, using the ranking of the estate inventory ([[Shell-Estate-Inventory-and-Risk-Ranking]]) and the family view of [[ShellCheck-Warning-Families]].
Characterize the script before a bulk fix ([[Characterization-Tests-for-Legacy-Scripts]]), because a fix that quotes a variable that was meant to split changes behavior.

## Numbers and limits

| Quantity | Value | Source |
|---|---|---|
| ShellCheck exit statuses | 0 clean, 1 findings, 2 unprocessable file, 3 bad syntax, 4 bad options | man page, RETURN VALUES (master, fetched 2026-11-29); lab test "ShellCheck exit statuses" against ShellCheck 0.11.0 |
| Severity order and default floor | error, warning, info, style; default `style` | man page, `-S` |
| `-S warning` against `-S info` on `cp $src $dst` | 0 findings against 2 findings (two SC2086) | lab test "a -S warning floor hides SC2086", ShellCheck 0.11.0, macOS 27.3 arm64, bash 5.3.15 as the shell under test, 2026-11-29 |
| Latest ShellCheck release (as of 2026-11) | v0.11.0, 2025-08-03; the changelog "Git" section is unreleased | CHANGELOG |
| New codes per release | 0.9.0: 8; 0.10.0: 9; 0.11.0: 8 | counted from CHANGELOG entries |
| ShellCheck on the Ubuntu 24.04 hosted image | 0.9.0-1 (image version 20261122.23.1) | runner-images Ubuntu 24.04 readme (as of 2026-11) |
| GitHub `run:` default shell on Linux and macOS | `bash -e {0}`; with `shell: bash` it is `bash --noprofile --norc -eo pipefail {0}` | GitHub Docs, workflow syntax |
| `xargs` status when a child exits 1 and when it exits 4 | the same value: 1 (macOS xargs), 123 (GNU findutils 4.11.0) | measured here by hand, and asserted equal by the lab |
| `ARG_MAX` | 1048576 | `getconf ARG_MAX`, macOS 27.3 arm64, measured here |
| shfmt installed here | 3.14.1; the shfmt changelog heads an unreleased 3.15.0 ("2026-11-??") | `shfmt --version`; CHANGELOG |
| Google guide limits | 2-space indent, 80-column lines, rewrite past 100 lines | Google Shell Style Guide (fetched 2026-11-29) |
| Lab | 31 `@test` blocks; all 31 passed in one full run under bash 5.3.15 with ShellCheck 0.11.0 and shfmt 3.14.1 | `bats` run of this lab, macOS 27.3 arm64, 2026-11-29; no matrix run |

## Portability

The lab scripts use only POSIX features (`read -r`, `case`, parameter trimming, `$(...)`, `trap ... EXIT`) plus `mktemp -d`, which is not in the POSIX.1-2024 utilities index (fetched 2026-11-29), and they avoid constructs the shell matrix has already shown to diverge.
This machine has only bash 5.3.15, dash, zsh, and ksh93u+ at hand, and the lab was run once, so the table separates what was run here from what the cross-shell matrix still has to decide; I did not run the lab under any other shell.

| Shell or tool | Status | Hazard the lab was written around (source) |
|---|---|---|
| POSIX sh | not run; scripts restrict themselves to POSIX features | `mktemp` is not POSIX; `trap ... EXIT` and `read -r` are |
| macOS bash 3.2 (also `/bin/sh` there, bash in POSIX mode) | not run; matrix to decide | the lab avoids arrays and `${var,,}` in scripts under test |
| current bash | run here: bash 5.3.15, all 31 tests in one full run, all passed | none relevant |
| zsh native | not run; matrix to decide | native zsh does not field split unquoted parameters (measured in the shell matrix), so the scripts never rely on an unquoted expansion splitting; `path` and `status` are special in zsh and are not used as variable names |
| zsh `--emulate sh` | not run | splits unquoted parameters like the other shells; the gate's `${LAB_SHELL}` split depends on it |
| dash | not run; matrix to decide | `$'...'` is unsupported in dash 0.5.12 (measured in the shell matrix), and the scripts do not use it |
| ksh93 (93u+m 1.0.10; macOS 93u+) | not run | the scripts do not use `"$*"` under a null `IFS`, where 1.0.10 inserts a backslash (measured in the shell matrix) |
| mksh | not run | Alpine's mksh has a `cat` builtin (measured in the shell matrix); the scripts call `cat` only for text, never for a process-identity claim |
| yash | not run | `<(cmd)` is process redirection, not substitution (measured in the shell matrix); not used |
| posh | passed (Debian 13) | posh 0.14.1 aborts on an empty `"$@"` under `set -u`, so `lint-gate.sh` writes `${1+"$@"}` where the list may be empty and expands `"$@"` directly only after checking `"$#"` is above zero (measured in the shell matrix) |
| BusyBox ash | not run | `awk` there is BusyBox awk; the scripts use only `match`, `substr`, `split`, `printf %d`, and bracket expressions without intervals |

| Utility | Difference that matters here |
|---|---|
| `awk` (mawk, gawk, one-true-awk, BusyBox) | the ratchet's awk uses only `match`, `RSTART`, `RLENGTH`, `substr`, `split`, `SUBSEP`, and `[0-9][0-9]*` instead of interval expressions; the lab does not use paragraph mode, where mawk diverges (measured in the shell matrix) |
| `xargs` | child statuses 1 and 4 both become 1 (macOS) or 123 (GNU findutils 4.11.0), measured here; BusyBox and uutils were not run |
| `find`, `sort`, `grep -E` | scripts use `find -name .git -prune -o -type f -print`, `LC_ALL=C sort`, and POSIX classes such as `[[:space:]]` |
| `shellcheck` | 0.9.0 on the Ubuntu 24.04 image, 0.11.0 here; `.editorconfig` keys, `--files-from`, and `extended-analysis=local` exist only after 0.11.0 (CHANGELOG, "Git") |
| `shfmt` | `--apply-ignore` and `--detect` are in 3.14.1 here; `-bl`, the fallback `$XDG_CONFIG_HOME/shfmt/editorconfig`, and rejection of `[[` under `-ln=posix` are listed under the unreleased 3.15.0 (shfmt CHANGELOG) |

Measured by hand with shfmt 3.14.1: an unmarked `*.sh` file containing `a=(1 2)` formats without error, while the man page (both the v3.14.1 tag and master) says `.sh` "implies posix"; the file with a `#!/bin/sh` shebang is rejected as the man page says.
The cause is in the code, not a version gap: `langFromFilename` in `cmd/shfmt/main.go` deliberately skips the `sh` extension ("Note that \".sh\" doesn't mean it's POSIX Shell for sure"), so a `.sh` file with no shebang gets no dialect from its name or its first line and falls back to `bash` (shfmt v3.14.1 and master `cmd/shfmt/main.go`, fetched 2026-11-29), which is a reason to give every script a shebang rather than rely on the extension.

## Worked example

The [lab](../labs/23-org-shell-standards-and-lint-rollout/) holds five scripts and one bats file.
`find-scripts.sh` discovers, `pin-check.sh` enforces the tool pin, `ratchet.sh` keeps the baseline, `directive-hygiene.sh` enforces suppression reasons, and `lint-gate.sh` ties them together.
`test.bats` has 31 tests; the ones that need ShellCheck or shfmt run the real tools and fail if a tool is missing.

The fixture repository the gate tests build is three scripts and a README:

```text
repo/.shellcheckrc          # hermetic: no personal or ancestor rc applies
repo/bin/deploy             #!/usr/bin/env bash  then  src=$1  dst=$2  cp $src $dst
repo/lib/util.sh            #!/bin/sh  then  echo "$1"
repo/lib/frag.sh            echo "$1"            (no shebang)
repo/README.md              not a script
```

Snapshot it, then check an unchanged tree, then add a finding.
The first test below is the lab's "moved code" test, verbatim, and the second is the lab's gate-failure test, verbatim:

```bash
@test "ratchet check passes when the same findings only moved to other lines" {
  {
    gcc_line a.sh 3 SC2086 note
    gcc_line a.sh 9 SC2086 note
  } >"$T/old"
  {
    gcc_line a.sh 13 SC2086 note
    gcc_line a.sh 19 SC2086 note
  } >"$T/moved"
  run_lab "$RATCHET" snapshot "$T/old"
  printf '%s\n' "$output" >"$T/base"
  run_lab "$RATCHET" check "$T/base" "$T/moved"
  [ "$status" -eq 0 ]
  [ "$output" = "summary${tab}0 regressions${tab}0 improvements" ]
}
```

```bash
@test "gate exits 2, not 0, when ShellCheck itself fails, however the failure looks" {
  make_repo
  write_file "$T/base.txt"
  for code in 2 3 4 127; do
    write_file "$T/fake-sc" '#!/bin/sh' "exit $code"
    chmod +x "$T/fake-sc"
    run_lab_c 'SHELLCHECK="$3" ${LAB_SHELL:-sh} "$1" check "$2" "$4"' sh "$GATE" "$T/repo" "$T/fake-sc" "$T/base.txt"
    [ "$status" -eq 2 ]
    case $output in
      *"failed with status $code"*) ;;
      *) false ;;
    esac
  done
}
```

The output the lab asserts, with `<TAB>` standing for a tab character:

```text
$ lint-gate.sh snapshot repo        (stdout; "lint-gate: 3 scripts" goes to stderr)
bin/deploy<TAB>SC2086<TAB>2
lib/frag.sh<TAB>SC2148<TAB>1

$ lint-gate.sh check repo base.txt  (unchanged tree)
summary<TAB>0 regressions<TAB>0 improvements

$ printf '%s\n' 'rm $1' >> repo/bin/deploy ; lint-gate.sh check repo base.txt
worse<TAB>bin/deploy<TAB>SC2086<TAB>2 -> 3          (second line of the report, exit status 1)

$ (fix: quote both expansions in bin/deploy) ; lint-gate.sh check repo base.txt
gone<TAB>bin/deploy<TAB>SC2086<TAB>2 -> 0

$ SHELLCHECK=./fake-sc lint-gate.sh check repo base.txt   (fake-sc only runs exit 4; the lab also tries 2, 3, and 127)
lint-gate: ./fake-sc failed with status 4; refusing to treat that as "no findings"   (exit status 2)
```

These lines are what the tests assert: the `snapshot` content and the unchanged-tree `summary` line exactly, the `worse` line as the second line of the report, the `gone` line as the first, and a substring of the failure message.
The report also carries a `summary` line in every case (the ratchet unit tests assert its format), which the gate tests do not repeat.
The full suite of 31 tests was run once, under bash 5.3.15 only, and all passed.
Note that `lib/frag.sh` appears in the baseline as SC2148 because discovery includes unmarked `.sh` files, and `bin/deploy` appears because discovery looks at its shebang; a gate built on `*.sh` alone would miss `bin/deploy` entirely.

## Pitfalls

> [!warning] The severity floor that hides SC2086
> Trigger: the rollout plan says "start by failing on errors, then warnings, then info", implemented as `shellcheck -S warning`.
> Symptom: `cp $src $dst` passes the gate, because SC2086 is an `info`; the lab shows 0 findings at `-S warning` and 2 at `-S info` for that script.
> The ShellCheck man page defines the floor but not the ranking, and severity records the check author's confidence in the pattern, not the cost of the bug (see [[ShellCheck-Warning-Families]]).
> Fix: gate at `style` or `info` with a ratchet, and prioritize by code and by blast radius, not by severity.

> [!warning] A nested .shellcheckrc replaces the org rc
> Trigger: a team adds `.shellcheckrc` in a subdirectory to turn on one optional check.
> Symptom: every `disable=` of the repository-root rc stops applying below that directory, and findings the org agreed to ignore flood the team's CI, or (the reverse) a team rc that disables a code hides it only for that subtree.
> `shellcheck.hs` stops at the first file `findConfig` finds, and the lab shows SC2086 returning under `org/team/`.
> Fix: one rc at the repository root, generated from the org template, and a gate check that fails when a second `.shellcheckrc` exists; if a nested one is unavoidable, it restates the full policy.

> [!warning] The hosted runner's ShellCheck is not yours
> Trigger: the gate runs `shellcheck` from the runner image, while developers run a Homebrew build.
> Symptom: the same file passes locally and fails in CI, or the reverse, because of release differences such as the SC2002 default change and the new SC2329 check in 0.11.0; the Ubuntu 24.04 image listed 0.9.0-1 (image 20261122.23.1).
> Fix: install a pinned version in the job (binary release or container image) and run `pin-check.sh` first, so a mismatch is a loud, separate failure.

> [!warning] The gate that reads a crash as "no findings"
> Trigger: `shellcheck $(git ls-files '*.sh') | tee lint.log`, `shellcheck ... || true`, or batching through `xargs`.
> Symptom: ShellCheck exits 2, 3, or 4 (unreadable file, unknown flag, unknown format) and the job is green; or an empty file list passes because there was nothing to check.
> Fix: run ShellCheck with its status captured, treat only 0 and 1 as results, fail with a distinct status on anything else, and fail when discovery finds zero scripts.
> `xargs` makes 1 and 4 indistinguishable (lab test), and GitHub's default `bash -e {0}` has no `pipefail`, so a pipeline stage failing early does not stop the step.

> [!warning] Line-keyed baselines and changed-lines-only gating
> Trigger: the baseline stores `file:line:code`, or the gate lints only the lines in the diff.
> Symptom: inserting a line above a known finding makes it "new", a mass reformat breaks every entry, and moved dangerous code is never reported.
> Fix: key on `(path, code)` with a count; the lab shows the same findings on shifted lines passing and one extra SC2086 failing as `worse`.

> [!warning] A directive that hides more than you meant
> Trigger: `# shellcheck disable=SC2086` placed above `a; b; c` on the assumption that it covers the line.
> Symptom: only the first command is covered (ShellCheck wiki, Ignore, citing issue 3448), or a file-wide `disable=all` silences everything; reformatting changes which findings a directive hides.
> Fix: one directive per command with a reason, rejected by `directive-hygiene.sh` otherwise, and `disable=all` banned.

> [!warning] A `.sh` file with no shebang
> Trigger: library files named `*.sh` that are sourced and have no shebang.
> Symptom: ShellCheck reports SC2148, shfmt silently parses it as bash (3.14.1 accepted an array in an unmarked `.sh` file, measured by hand, because `langFromFilename` skips the `.sh` extension, although the man page says `.sh` implies POSIX), and no tool knows which shell the code is written for.
> Fix: a `# shellcheck shell=bash` directive or a shebang on every file the gate sees (the lab's `unmarked` mode lists the offenders).

> [!warning] shfmt flags in CI that disagree with the editor
> Trigger: CI runs `shfmt -d -i 2`, the repository has an `.editorconfig` with another indent.
> Symptom: editors format to the `.editorconfig`, CI demands the flags, and every PR flips whitespace; the lab shows `shfmt -d` passing without flags and failing with `-i 2` on the same 4-space file.
> Fix: pass no formatting flags in CI, keep all options in `.editorconfig`, and pass `--apply-ignore` from any editor integration that formats a single file.

> [!warning] A bulk auto-fix that changes behavior
> Trigger: `shellcheck -f diff | git apply` across the estate.
> Symptom: `$FLAGS`, which was a deliberate list of options split into words, becomes `"$FLAGS"` and the command receives one argument; a glob in an unquoted expansion stops expanding.
> Fix: apply auto-fixes per code, review each diff, and run characterization tests first ([[Characterization-Tests-for-Legacy-Scripts]]).

> [!warning] A mass-format commit that ruins blame
> Trigger: running `shfmt -w .` over the repository in one commit.
> Symptom: `git blame` attributes every line to the formatter.
> Fix: record the commit in a file of revisions and set `blame.ignoreRevsFile` or pass `--ignore-revs-file` (git-blame documentation).

## Security and robustness

- The configuration and the baseline are policy, and a pull request can edit both to make its own findings disappear.
  Put `.shellcheckrc`, `.editorconfig`, the pin file, and the baseline under code owners, and run the gate's configuration from the target branch for untrusted changes.
- ShellCheck's `external-sources` defaults to false "only due to ShellCheck's origin as a remote service for checking untrusted scripts", and the man page says it "can safely be enabled for normal development" (man page, DIRECTIVES).
  In CI that lints untrusted contributions, leaving it off keeps the linter from opening files that a `source` line in the contribution names.
- A tool pin is a supply-chain control only if the artifact is verified: pin a checksum or an image digest, not just a version string, and fetch from the release asset you reviewed.
- The gate itself follows its own rules: it creates its scratch directory with `mktemp -d`, removes only that directory in an `EXIT` trap, passes `--` before file names, never evaluates a file name, and states in its header that names containing a newline are out of scope.
- `SHELLCHECK_OPTS` and `--rcfile` are ways to change the result without changing the repository; the gate should print the effective tool version and the rc in use so a log shows what was enforced.
- `disable=all` and bare directives are a suppression channel, not a style problem: count them over time, and treat a rising count as a regression the ratchet cannot see.

## The principal's view

The decision is where to spend an organization's scarce attention: on making new shell safe by default, on making old shell stop getting worse, or on removing shell.
Those are three different programs, and the ratchet is the cheapest one that scales.
It converts an unfixable pile into a monotone number, assigns every finding a place (a path and a code), and lets the work be done by whoever touches the file.

The trade-offs are explicit.
The baseline is state that must be reviewed and kept merge-friendly, a tool upgrade is a planned event rather than a free one, and the ratchet's holes (net-zero swaps, renames, directive suppression) have to be closed by review and by the hygiene gate.
Pinning the tool means someone owns the upgrade cadence, which is a cost the "just use the runner's ShellCheck" approach hides until a runner image moves.

Choose differently in four cases.
A repository with a handful of scripts should skip the baseline and fix to zero.
A shared library consumed by many repositories is better served by a single versioned wrapper that carries the pin, rc, and gate, which is the golden-path argument ([[Golden-Paths-for-Automation]]) and a build-or-buy question when a vendor offers pinned universal linting ([[Build-versus-Buy-for-Tooling]]; the ShellCheck README lists Trunk as one that "allows you to explicitly version your shellcheck install").
Code whose complexity exceeds what ShellCheck can reason about, such as data transformation with nested quoting, should be migrated, not linted harder ([[Migrating-Shell-to-Real-Languages]]).
Finally, every directory in the baseline needs a named owner, or the ratchet turns into a record of orphaned risk ([[Ownership-and-On-Call-for-Scripts]]).

Measure the program with coverage first (scripts linted over scripts discovered), then findings by code, then suppression count, and last the number of scripts left in the baseline; the last one is the least informative because it hides how dangerous the remaining ones are.

## Interview questions

> [!question] L5: ShellCheck exits 1 on a file with only SC2086 findings and 0 when you add `-S warning`; why, and is the file safe to merge?
>
> > [!success]- Answer
> > SC2086 has severity `info`, and `-S warning` removes findings below `warning` before the exit status is computed.
> > The status reports what remains after filtering, not what exists.
> > The file is not safe to merge: SC2086 is the unquoted expansion that field-splits and globs, which is how `rm -rf $dir/` becomes a disaster.
> >
> > Follow-up: What would you gate on instead of a severity floor?

> [!question] L5: What are ShellCheck's exit statuses, and which are results?
>
> > [!success]- Answer
> > 0 means no issues, 1 means issues, 2 means some files could not be processed, 3 means bad invocation syntax, and 4 means bad options.
> > Only 0 and 1 are results about the scripts.
> > 2, 3, and 4 mean the run did not check what you asked, so a gate must fail on them instead of reading them as "no findings".
> >
> > Follow-up: Which common pipeline constructs erase the difference between 1 and 4?

> [!question] L5: Predict the output when `org/.shellcheckrc` contains `disable=SC2086`, `org/team/.shellcheckrc` contains `enable=quote-safe-variables`, and `org/team/b.sh` is `#!/bin/bash`, `src=$1`, `dst=$2`, `cp $src $dst`: what does `shellcheck -f gcc org/team/b.sh` print, and what is the status?
>
> > [!success]- Answer
> > It prints two SC2086 lines, one at column 4 and one at column 9 of line 4, and exits 1.
> > ShellCheck stops at the nearest rc file, so the team rc replaces the org rc and the `disable=SC2086` no longer applies below `org/team/`.
> > Adding `disable=SC2086` to the team rc would restore silence, because nothing is inherited.
> >
> > Follow-up: How would the same layout behave with two `.editorconfig` files instead?

> [!question] L6: Debug this CI step, `shellcheck $(git ls-files '*.sh') | tee lint.log`, by listing every way it can go green while the repository is full of bugs.
>
> > [!success]- Answer
> > The status of the step is `tee`'s, so ShellCheck's 1, 2, 3, and 4 are all lost unless `pipefail` is set, and GitHub's default `bash -e {0}` does not set it.
> > The glob `'*.sh'` skips every extensionless script and every `.bash`, `.ksh`, or `.bats` file, so coverage is partial by construction.
> > The unquoted `$(...)` field-splits file names containing spaces, and a huge list can exceed `ARG_MAX`.
> > An empty list is not an error, and nothing pins the ShellCheck version.
> > The fix is the lab gate: discover by shebang plus name, capture the status, accept only 0 and 1, fail on zero scripts, and pin the tool.
> >
> > Follow-up: Why not just replace `tee` with `xargs`?

> [!question] L6: Why key a ShellCheck baseline by file and code instead of file, line, and code?
>
> > [!success]- Answer
> > Line numbers move on any edit above a finding, so a line-keyed baseline reports unchanged findings as new and breaks on every reformat.
> > A count per (path, code) is invariant under code that only moves.
> > The lab shows two extra comment lines above a finding leaving the gate green, and one extra SC2086 turning it into `worse ... 2 -> 3`.
> > The cost is that a fix plus a new finding of the same code in the same file nets to zero and passes, which review has to catch.
> >
> > Follow-up: What happens to the baseline when a file is renamed?

> [!question] L6: Design the rollout for a 4,000-script estate with no linting today; what are the phases and the exit criterion of each?
>
> > [!success]- Answer
> > Observe first: publish scripts discovered, scripts linted, and counts by code, with nothing blocking, until coverage is known and a ShellCheck version is pinned.
> > Format next with one `shfmt` commit recorded in a blame ignore file, so later diffs show only real changes.
> > Then commit a baseline and block regressions, with owners per directory and the gate required for merge.
> > Burn down by code in order of blast radius using the inventory ranking, with characterization tests before any bulk fix, tightening the baseline as counts fall.
> > Finish by deleting the baseline, enforcing plain exit status, and enabling optional checks per team.
> >
> > Follow-up: Which phase would you drop for a repository with five scripts, and why?

> [!question] L7+: The Ubuntu hosted image carries ShellCheck 0.9.0 and your developers have 0.11.0; argue for and against using the image's version, then decide.
>
> > [!success]- Answer
> > For: zero maintenance, nothing to install, and the label tracks what the runner provider supports.
> > Against: the image changes on the provider's schedule (and `ubuntu-latest` moves to Ubuntu 26.04 in November 2026), the version is two releases behind with different defaults and codes, and developers cannot reproduce CI.
> > A baseline is a function of the tool version, so an unpinned tool makes the baseline meaningless.
> > Decide to pin: install a specific release or container image with a verified checksum in the job, check it with a pin file, and treat an upgrade as a reviewed change that regenerates the baseline.
> >
> > Follow-up: How do you make the upgrade PR reviewable instead of a wall of baseline churn?

> [!question] L7+: A team asks for a nested `.shellcheckrc` to relax two codes in their directory; what do you say?
>
> > [!success]- Answer
> > A nested rc replaces the root rc for that subtree, so granting the request silently removes every other org-level setting there.
> > Either the team copies the full policy into its rc and a check keeps the copies in sync, or, better, the relaxation is a directive with a reason at the call site, or a documented repository-level `disable` in the one root rc.
> > The decision belongs to the owner of the standard, because the cost of divergence is paid by whoever reads the gate later.
> >
> > Follow-up: How would you detect drift between the org template and the team copies?

> [!question] L7+: When is a ratchet the wrong tool, and what do you do instead?
>
> > [!success]- Answer
> > For a small repository the baseline is overhead, so fix to zero and run plain ShellCheck.
> > For code that is mostly data manipulation or has non-straightforward control flow, the finding count is a symptom: the Google guide's threshold is more than 100 lines, and the right move is migration, not a deeper baseline.
> > For a library used across repositories, ship the gate as a versioned package so the pin, rc, and baseline logic live in one place.
> >
> > Follow-up: What signal tells you a directory should leave shell rather than shrink its baseline?

> [!question] L7+: Debug the claim "we format with shfmt in CI, so style is consistent", given that CI runs `shfmt -d -i 2 .`, the repository has an `.editorconfig` with `indent_size = 4`, and `vendor/` is listed with `ignore = true`; what goes wrong?
>
> > [!success]- Answer
> > Passing a printer flag turns off EditorConfig formatting options, so CI enforces 2 while editors following the `.editorconfig` produce 4, and the two fight on every PR.
> > The `ignore = true` rule is honoured when shfmt walks `.`, but a hook or editor that passes `vendor/x.sh` directly skips the ignore rule unless `--apply-ignore` is given, so vendored code gets rewritten.
> > Remove the flags from CI, keep every option in `.editorconfig`, and add `--apply-ignore` to single-file integrations.
> >
> > Follow-up: Why does the lab pass `#!/bin/sh` plus an array to shfmt, and what does it prove?

## Related

Prerequisites: [[Shell-Estate-Inventory-and-Risk-Ranking]]

Next: [[Golden-Paths-for-Automation]]

See also: [[ShellCheck-Internals]], [[ShellCheck-Warning-Families]], [[shfmt]], [[bats-core]], [[Cross-Shell-CI-Matrices]], [[Reviewing-Shell-at-Staff-Level]], [[Characterization-Tests-for-Legacy-Scripts]], [[Exit-Code-Contracts]], [[errexit-Semantics-and-Exceptions]], [[pipefail-and-PIPESTATUS]], [[xargs-and-Argument-Batching]], [[Program-Startup-argv-envp-and-ARG_MAX]], [[env-and-Shebang-Tricks]], [[Four-Userlands-GNU-BSD-BusyBox-uutils]], [[Migrating-Shell-to-Real-Languages]], [[Ownership-and-On-Call-for-Scripts]], [[Incident-Reviews-of-Script-Failures]], [[Build-versus-Buy-for-Tooling]]

## Further reading

- ShellCheck `shellcheck.1.md` on master: exit statuses, severities, directives, rc and EditorConfig lookup, `SHELLCHECK_OPTS`, and the output formats; read the page for the version you pin.
- ShellCheck `shellcheck.hs` on master (`getConfigPaths`, `findConfig`, `getEditorConfig`): the proof that the nearest rc wins and that nothing is merged across rc files.
- ShellCheck `CHANGELOG.md`: what each release added, changed, and removed, which is what a tool upgrade does to a baseline.
- ShellCheck README, "In your build or test suites": the pin-a-version advice, the pre-commit hook, and the list of hosted services.
- ShellCheck wiki pages Ignore, Directive, Optional, SC2148, and Integration: directive scope and the issue 3448 caveat, optional checks, the missing-dialect warning, and the machine-readable formats.
- shfmt `shfmt.1.scd`: how EditorConfig, flags, dialect detection, `--detect`, and `--apply-ignore` interact.
- EditorConfig specification, "File Processing": the closer-file-wins cascade that differs from ShellCheck's replace-the-rc rule.
- git-blame documentation (`--ignore-revs-file`, `blame.ignoreRevsFile`): how to absorb a mass-format commit.
- GitHub Docs, workflow syntax, `jobs.<job_id>.steps[*].shell`: the exact commands behind the default and the explicit `bash` shell.
- actionlint documentation, "shellcheck integration for `run:`": how inline CI scripts are linted and which codes are disabled.
- Google Shell Style Guide: a published organizational standard, with its bash-only rule, size threshold, and ShellCheck recommendation.
- POSIX.1-2024 XCU 2.1, 2.8.2, 2.9.1.6, 2.9.2, 2.15 (`set`, `trap`), and `xargs`: the shebang is unspecified, the exit statuses 126 and 127, the `ENOEXEC` fallback, `pipefail`, and the `xargs` status range.
