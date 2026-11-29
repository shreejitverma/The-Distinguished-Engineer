---
type: playbook
track: [sde, distinguished]
level:
status: solid
last_reviewed:
sources:
  - "https://pubs.opengroup.org/onlinepubs/9799919799/utilities/V3_chap02.html"
  - "https://pubs.opengroup.org/onlinepubs/9799919799/functions/exec.html"
  - "https://pubs.opengroup.org/onlinepubs/9799919799/utilities/find.html"
  - "https://pubs.opengroup.org/onlinepubs/9799919799/utilities/make.html"
  - "https://man7.org/linux/man-pages/man2/execve.2.html"
  - "https://raw.githubusercontent.com/torvalds/linux/master/include/uapi/linux/binfmts.h"
  - "https://raw.githubusercontent.com/torvalds/linux/master/fs/binfmt_script.c"
  - "https://git.kernel.org/pub/scm/utils/dash/dash.git/plain/src/exec.c"
  - "https://git-scm.com/docs/git-ls-files"
  - "https://raw.githubusercontent.com/github-linguist/linguist/main/lib/linguist/languages.yml"
  - "https://raw.githubusercontent.com/koalaman/shellcheck/master/shellcheck.1.md"
  - "https://raw.githubusercontent.com/koalaman/shellcheck/master/src/ShellCheck/Parser.hs"
  - "https://raw.githubusercontent.com/koalaman/shellcheck/master/src/ShellCheck/ASTLib.hs"
  - "https://raw.githubusercontent.com/koalaman/shellcheck/master/src/ShellCheck/Data.hs"
  - "https://raw.githubusercontent.com/wiki/koalaman/shellcheck/SC2148.md"
  - "https://raw.githubusercontent.com/mvdan/sh/master/cmd/shfmt/main.go"
  - "https://raw.githubusercontent.com/mvdan/sh/master/cmd/shfmt/shfmt.1.scd"
  - "https://raw.githubusercontent.com/mvdan/sh/master/fileutil/file.go"
  - "https://raw.githubusercontent.com/github/docs/main/content/actions/reference/workflows-and-actions/workflow-syntax.md"
  - "https://raw.githubusercontent.com/github/docs/main/data/reusables/actions/supported-shells.md"
  - "https://securitylab.github.com/resources/github-actions-untrusted-input/"
  - "https://docs.docker.com/reference/dockerfile/"
  - "https://man7.org/linux/man-pages/man5/systemd.service.5.html"
  - "https://man7.org/linux/man-pages/man5/crontab.5.html"
  - "https://docs.npmjs.com/cli/v10/using-npm/config"
  - "https://github.com/ValveSoftware/steam-for-linux/issues/3671"
  - "https://sre.google/sre-book/automation-at-google/"
  - "https://aws.amazon.com/message/41926/"
  - "https://services.nvd.nist.gov/rest/json/cves/2.0?cveId=CVE-2014-6271"
  - "https://doi.org/10.1145/3517193"
  - "https://owasp.org/www-community/OWASP_Risk_Rating_Methodology"
  - "https://raw.githubusercontent.com/github-linguist/linguist/main/lib/linguist.rb"
  - "https://pubs.opengroup.org/onlinepubs/9799919799/idx/utilities.html"
  - "https://api.github.com/repos/ValveSoftware/steam-for-linux/issues/3671/comments"
  - "https://api.crossref.org/works/10.1145/3517193"
  - "https://raw.githubusercontent.com/mirror/make/master/doc/make.texi"
  - "https://raw.githubusercontent.com/mirror/bash/master/execute_cmd.c"
---

# Shell Estate Inventory and Risk Ranking

> [!summary] Claim
> An organization cannot govern shell it cannot count, so the first deliverable is a reproducible inventory that finds every place shell runs (files, CI steps, image layers, build recipes), resolves each one to the dialect that will actually interpret it, and ranks it by fragility times exposure instead of by size.

Part of [Shell at Organizational Scale](README.md) in [Shell and Unix Engineering](../README.md).

## TL;DR

- Mechanism: discovery is a join of three views, the files in version control, the files on disk and in images, and the surfaces that embed shell in other formats (CI `run:` steps, `RUN` lines, make recipes, `sh -c` strings); dialect comes from the first two bytes of the file, because the kernel reads `#!` itself (Linux `fs/binfmt_script.c`, `load_script`).
- Rule: rank by `F x I` (fragility of the code times exposure of the place it runs) and join runtime evidence (user, frequency, owner) before trusting the order; size alone is a weak proxy, and the weights are policy to be calibrated against incident history, not facts.
- Trap: `*.sh` is not an inventory and `#!/bin/sh` is not a language; extensionless scripts, `.bash`/`.ksh`/`.zsh` files, `#!/usr/bin/env -S` lines, CRLF shebangs, and shebang-less files each defeat a naive finder, and a tool that reports "0 findings" may not have analyzed the file at all (ShellCheck skips `zsh` scripts with SC1071).
- Portability fact: a file with no shebang is run by whichever shell the caller is (POSIX.1-2024 XCU 2.9.1.6 requires the `ENOEXEC` fallback), so its dialect is unknowable from the file; `/bin/sh` is dash on Debian, BusyBox ash on Alpine, and bash 3.2.57 in POSIX mode on macOS, as measured in the shell matrix.
- When not to use it: a repository with a few dozen scripts, one owner, and a CI gate that already runs ShellCheck needs a read-through, not a scoring model; and static ranking cannot replace runtime evidence for the question "what runs as root every hour".

## Mental model

```mermaid
flowchart TD
  subgraph SRC["Sources of shell"]
    G["Tracked files<br/>git ls-files -z"]
    D["Working tree and images<br/>find -type f"]
    E["Embedded surfaces<br/>CI run, RUN, recipes, sh -c"]
  end
  G --> U["Union of candidates<br/>one record per file or surface"]
  D --> U
  E --> U
  U --> C{"Classify dialect<br/>shebang, then extension,<br/>then surface default"}
  C -->|"known shell"| F["Static features<br/>rm -rf var, eval, pipe to sh,<br/>sudo, bashisms, CRLF"]
  C -->|"other interpreter"| O["Count as non-shell<br/>do not rank"]
  C -->|"no evidence"| X["Unclassified bucket<br/>reported, never dropped"]
  F --> S["Score = F x I<br/>1 to 25"]
  R["Runtime evidence<br/>user, runs per day, owner"] --> S
  S --> K["Sorted report<br/>summary first, top N rows"]
  K --> Q["Queues<br/>lint rollout, migration,<br/>ownership, incident review"]
```

Three kinds of source feed one list of candidate records: tracked files, everything physically present (including untracked and generated files and image layers), and shell embedded in other formats.
Each candidate is classified by evidence the operating system itself uses (the `#!` line), then by weaker evidence (extension, then the default shell of the surface), and anything with no evidence goes to an explicit unclassified bucket instead of vanishing.
Known shells get static features and a fragility score `F`; runtime evidence from cron tables, unit files, CI history, and ownership data sets the exposure score `I`; the product ranks the estate.
The sorted report puts the aggregate counts first and the table second, and its top rows become the work queues for the sibling notes: lint rollout, migration, ownership, and incident review.

## How it works

### Step 1: enumerate with a defined universe

An inventory answers "what exists" against a stated universe, and the universe changes the answer.

| View | Command shape | Sees | Misses |
|---|---|---|---|
| Tracked files | `git ls-files -z` (with `--stage` for the mode, `--eol` for line endings) | everything in the index, and the mode `100755` that records the execute bit | untracked, ignored, generated, vendored-by-copy, and image content |
| Physical tree | `find ROOT -name .git -prune -o -type f ...` | all regular files on disk, including generated ones | other repositories, other hosts, files created at deploy time |
| Embedded surfaces | pattern per format | shell with no file of its own | anything inside a format you did not write a pattern for |

`git ls-files -z` terminates records with NUL and does not quote names, which is the property that makes a hostile name safe (git-ls-files documentation, `-z`; see [[Hostile-Filenames]]).
`--stage` shows the mode bits and `--eol` shows `<eolinfo>` per file, which is how a repository-wide CRLF audit is done without opening every file (git-ls-files documentation, `-s` and `--eol`).
The lab walks the physical tree with POSIX `find` because that is the view that also covers a container filesystem exported to a directory.
It uses `-name .git -prune -o -type f -perm -100 -exec ... {} +`, all of which POSIX.1-2024 XCU `find` specifies: `-prune` evaluates true and stops descent, `-exec ... {} +` batches names, and `-perm -mode` tests that the bits are set.
`-type f` is deliberate: it skips symbolic links (no double counting, no loops out of the tree) and FIFOs (a `read` of a FIFO with no writer blocks forever).

The embedded surfaces are the large blind spot, because each has its own default shell and none has a `.sh` file:

| Surface | What interprets it | Source |
|---|---|---|
| GitHub Actions `run:` step, `shell` unspecified | `bash -e {0}` on Linux and macOS, falling back to `sh -e {0}` if `bash` is not on `PATH` | GitHub docs, supported shells (as of 2026-11) |
| GitHub Actions `shell: bash` | `bash --noprofile --norc -eo pipefail {0}` | GitHub docs, supported shells |
| Dockerfile `RUN` in shell form | `/bin/sh -c` on Linux, changeable with `SHELL` | Docker Dockerfile reference, `SHELL` |
| make recipe line | the `SHELL` macro, which make sets to the shell command language interpreter; the `SHELL` environment variable does not affect it, but defining `SHELL` in the makefile replaces it, and other effects are implementation-defined | POSIX.1-2024 XCU make |
| crontab command | `SHELL`, set to `/bin/sh` by the daemon unless the crontab overrides it | crontab(5) as hosted by man7.org |
| npm `scripts` entry | `script-shell`, default `/bin/sh` on POSIX | npm CLI v10 config documentation |
| systemd `ExecStart=` | no shell at all: redirection, pipes, and `&` are "not supported" | systemd.service(5) |

The last row matters for inventory because it inverts the question.
A unit file contains shell only when someone wrote `ExecStart=/bin/sh -c '...'`, so the pattern to search for is the `sh -c` string, not the unit.
GNU make takes the recipe shell from the `SHELL` variable and uses `/bin/sh` if the makefile does not set it, passes `.SHELLFLAGS` (default `-c`, or `-ec` in POSIX-conforming mode), never reads `SHELL` from the environment, and does not export a makefile-set `SHELL` to recipe lines unless it is explicitly exported (GNU make manual, "Choosing the Shell", source `doc/make.texi`).

### Step 2: resolve the dialect, in the order the system resolves it

When a file is executed directly, the kernel decides.
On Linux the handler for scripts is `load_script` in `fs/binfmt_script.c`.
It returns `-ENOEXEC` unless the first two bytes of the first `BINPRM_BUF_SIZE` bytes (256, `include/uapi/linux/binfmts.h`) are `#!`.
It then locates the first newline; if there is none inside the buffer, it refuses to exec a possibly truncated interpreter path (`-ENOEXEC`) but accepts a truncated argument string, because "the interpreter can re-read the script to parse them on its own" (source comment in `load_script`).
It trims trailing spaces and tabs only (the `spacetab` helper tests `' '` and `'\t'`), skips leading ones, splits the interpreter path from at most one argument, and calls `open_exec` on the path, which fails with `ENOENT` if the path does not exist.
The man page states the observable rules: the limit on the text after `#!` is 127 characters before Linux 5.1 and 255 since, and on Linux the whole remainder of the line is one argument, which other systems split differently (execve(2), "Interpreter scripts" and VERSIONS, as of Linux man-pages in 2026-11).

Two consequences drive the classifier.
The `\r` of a CRLF line ending is not a space or a tab, so it stays on the interpreter name: the kernel asks for `/bin/sh\r`, `open_exec` fails, and the caller sees "bad interpreter" or "not found" while the script body never runs.
The first line is the only evidence: `#!` must be bytes 0 and 1, so a leading blank line, a BOM, or a space before `#` makes the file a shebang-less file.
(ShellCheck reports its own version of this as SC1128, "The shebang must be on the first line", `Parser.hs`.)

POSIX specifies almost none of this.
XCU 2.1 says only that if the first line of a file of shell commands starts with `#!`, "the results are unspecified" (POSIX.1-2024 XCU 2.1).
What POSIX does specify is the fallback for a file the kernel will not run: when `execl` fails with `ENOEXEC`, the shell executes a command equivalent to a shell invoked with the file as its first operand, and may refuse with status 126 if a heuristic says the file cannot be a script, for example a NUL byte before the first newline (POSIX.1-2024 XCU 2.9.1.6).
dash implements it in `tryexec` in `src/exec.c`: on `ENOEXEC` it rebuilds `argv` and re-executes `_PATH_BSHELL`, which is `/bin/sh` in a normal build, so on a machine where `/bin/sh` is bash, a shebang-less file that dash executes (for example `dash -c ./script`) falls back to bash; `dash script` is different, because dash then reads the file itself and nothing is executed.
The rationale in POSIX.1-2024 XSH `exec` records why: some historical systems recognized `#!` and others returned `ENOEXEC`, and `execlp` and `execvp` must supply the shell fallback.

The estate-level consequence is the central one: a file with no shebang has no dialect of its own.
It runs under the caller's shell (or the caller's `/bin/sh`), so the inventory must record it as `sh?` with `via=ext` or as unclassified, never guess `bash`.
The lab asserts the split (test 14): the same body run directly with and without a `#!/bin/sh` line, where the shebang file reports what `/bin/sh` is and the shebang-less file reports the caller's family.
The split is only visible where the caller and `/bin/sh` differ: on macOS, where `/bin/sh` is bash, both files report bash under a bash caller, while in the Debian matrix image a bash caller ran the shebang-less file itself and dash, zsh, mksh, and posh callers all handed it to `/bin/sh` (dash) (measured 2026-11-29).
The bash result follows from its source: `shell_execve` in `execute_cmd.c` calls `execve`, and on `ENOEXEC` it rejects a file that looks binary with status 126, and otherwise commits to "attempting to execute the contents of this file as shell commands" in a subshell of itself, with `shell_name` as `argv[0]` (GitHub mirror of the bash repository, read 2026-11-29).

Each tool resolves dialect differently, which is why inventories built from different tools disagree:

| Tool | Order of evidence | Recognized shells | Gap |
|---|---|---|---|
| ShellCheck | `shell=` directive, then shebang, then extension; default `Bash` if nothing matches (`Parser.hs`, `shellFromFilename` in `Data.hs`) | `sh`, `bash`, `dash`, `ksh`, `busybox` (man page, `-s`); extensions `.ksh`, `.bash`, `.bats`, `.dash`, `.envrc` | `.sh` is "too generic" to decide; a missing shebang emits SC2148; `zsh` is a "bad shell" (SC1071, body skipped); `mksh`, `yash`, `posh` are unrecognized (SC1008) but still parsed |
| shfmt | shebang regex `^#![ \t]*/(usr/)?bin/(env[ \t]+)?(sh\|dash\|bash\|mksh\|bats\|zsh)(\s\|$)`, extension `\.(sh\|bash\|mksh\|bats\|zsh)$` (`fileutil/file.go`) | `sh`, `dash`, `bash`, `mksh`, `bats`, `zsh` | skips dotfiles, symlinks, and any name with a dot in a non-shell extension; misses `ksh`, `yash`, `busybox`, and `/usr/local/bin/bash`; `--detect=exec` or `all` widens it |
| GitHub linguist | modeline, then filename, then shebang interpreter, then extension, then heuristics and a classifier (`STRATEGIES` in `lib/linguist.rb`; lists in `languages.yml`, `Shell`) | interpreters `ash`, `bash`, `dash`, `ksh`, `mksh`, `pdksh`, `rc`, `sh`, `zsh` | classifies by language statistics for the UI, not by how the file will run |
| The lab | shebang (looking through `env`, `-S`, and `--split-string=`), then extension, then surface default | `sh`, `bash`, `dash`, `ash`, `zsh`, `yash`, `posh`, `mksh`, `ksh` family, `busybox` | no content sniffing; a shebang-less, extensionless script is ignored |

ShellCheck's `executableFromShebang` has property tests for `/usr/bin/env -S foo=bar bash -x` giving `bash` and `/bin/busybox sh` giving `busybox sh` (`ASTLib.hs`), which is the grammar the lab's `parse_shebang` follows.
For `env`, a robust parser must skip option words and `NAME=value` words before the program name; `env -S` exists because Linux hands the interpreter one argument, and `env -S` re-splits it.
See [[env-and-Shebang-Tricks]].

### Step 3: extract features without pretending to parse

There are two ways to extract risk features.
A parser (ShellCheck, shfmt's `syntax` package, tree-sitter) understands quoting and structure and has a low false positive rate, but it fails on dialects it does not support, and its "no findings" can mean "not analyzed" (the SC1071 case).
A line scanner is crude, runs on any text including YAML and Dockerfiles, and is explicit about being a heuristic.
The right design uses both: the scanner for the universe-wide first pass and for surfaces no parser covers, and ShellCheck's `-f json1` output for per-file detail on the files it supports, joined on the path (each comment has `file`, `line`, `endLine`, `column`, `endColumn`, `level`, `code`, `message`, and `fix`, per the ShellCheck man page).

The lab's scanner records these features per file, on non-comment lines only:

| Feature | Test (simplified) | Why it matters |
|---|---|---|
| `rm-rf-var` | `rm -rf` (or `-fr`, `-Rf`, `-rfv`) on a line that also contains `$` | an empty variable turns the path into a root or cwd glob (the Steam case below); `rm -r -f` with split flags is a known false negative, and the lab has a test that says so |
| `eval` | the word `eval` as a command | re-parses data as code |
| `pipe-to-sh` | `curl` or `wget` piped into `sh`, `bash`, `zsh`, or `dash`, optionally via `sudo` | runs unreviewed remote code with the script's privilege (see [[Piped-Installers]]) |
| `sudo` | `sudo` or `doas` as a command | the script runs privileged or escalates |
| `net` | `curl`, `wget`, `ssh`, `scp`, `rsync`, `nc`, `ftp` | external dependency and exfiltration path |
| `destructive` | `mkfs`, `dd if=`, `DROP TABLE`, `kubectl delete`, `terraform destroy`, `git push -f`, `shutdown`, `reboot` | irreversible effect |
| `secret` | `PASSWORD`, `SECRET`, `TOKEN`, `API_KEY` assigned a literal | credential in source; the report never prints the matched text |
| `mismatch` | `#!/bin/sh` (or `dash`, `ash`, `busybox`, `posh`) and at least one bashism line | the file works where `/bin/sh` is bash and breaks where it is dash |
| `bashisms` | bashism lines in a file whose dialect is not known to be POSIX | latent mismatch |
| `crlf` | the first line ends in a carriage return | the file cannot be executed directly |
| `no-shebang` | script without `#!` | dialect is the caller's |
| `no-errexit` | executable or shebang script with no `set -e`, `-eu`, or `set -o errexit` | weak signal only; see [[Unofficial-Strict-Mode-Critique]] |
| `ci-injection` | `${{ github.event.` in a workflow | attacker-controlled text substituted into a script before the shell runs (GitHub Security Lab) |

The `ci-injection` row has a precise mechanism: a workflow expression in `${{ }}` is evaluated and substituted into the generated script text before the shell starts, so text such as an issue title becomes shell syntax (GitHub Security Lab, "Keeping your GitHub Actions and workflows secure Part 2: Untrusted input", which describes the `run` step as generating a temporary shell script from the template).
The bashism list is also a heuristic: `[[`, `${v//x/y}` and `${v:1}`, `<(`, `echo -e`, the `function` keyword, `$RANDOM` and other `BASH_`-style variables, `source`, arrays `a=(...)`, `$'...'`, and `==` inside single brackets.
The lab checks one of them against real shells instead of trusting the list (test 15 asserts the per-shell result): the same `#!/bin/sh` file containing `printf '%s\n' $'x'` prints `x` under bash, zsh, yash, BusyBox ash, mksh, and ksh93, and prints the literal `$x` under dash 0.5.12 and posh 0.14.1, which is what the shell matrix measured for dollar-single-quotes (2026-10; see [[Dollar-Single-Quotes]] and [[Dash-and-Bashisms]]).

### Step 4: score fragility times exposure

The model is deliberately the smallest one that can express the argument.
Risk is likelihood times impact, which is the standard risk model that the OWASP Risk Rating Methodology starts from (`Risk = Likelihood * Impact`), applied here to scripts rather than web vulnerabilities, and tuned by the organization (the OWASP page says the framework should be customized).
The lab uses two 1 to 5 factors and multiplies them, giving a score from 1 to 25.

| Factor | Increment | Condition |
|---|---|---|
| `F` (fragility), base 1 | +2 | `mismatch` |
| | +2 | `ci-injection` |
| | +1 each | `rm-rf-var`, `eval`, `pipe-to-sh`, `crlf`, 200 or more code lines, no shebang, ownerless (when a META file is given) |
| `I` (exposure), base 1 | +2 | runs as `root` (META) or contains `sudo` |
| | +1 each | `destructive` or `rm-rf-var`, `net`, `pipe-to-sh`, `secret`, runs at least once a day (META), lives in a CI workflow |
| Tier | | 16 or more `critical`, 9 or more `high`, 4 or more `medium`, else `low` |

Both factors are capped at 5.
Sorting is `LC_ALL=C sort -t TAB -k1,1nr -k2,2`: descending score, ties broken by path in byte order, so two runs on the same tree give byte-identical reports and a diff between runs shows only real change (see [[sort-Keys-and-Stability]]).

Three properties of this design are intentional and worth defending in review.
Impact comes from where the script runs, not what it says: a script with no dangerous commands that runs as root every hour outranks a messy script run by hand.
The size term is small: Dong et al. analyzed over one million open-source Bash scripts from GitHub and report a moderately positive correlation between error-proneness and script size, with quoting, resource management, command options, permissions, and error handling as the common problem areas (ACM TOSEM 2023, abstract), which supports a modest size term and no more.
The weights are policy: nothing here is a measured coefficient, and the principal's step is to calibrate them (see below).

### Step 5: join runtime evidence

Static features estimate how likely a script is to fail.
They cannot say who runs it, as whom, or how often.
The lab's optional META file is a tab-separated list of `path`, `user`, `runs_per_day`, and `owner`; in production the same columns come from crontabs, unit files, CI run history, audit logs, and ownership files.
Joining it changes the ranking, and the lab asserts exactly how: without META, `ci/build.sh` (12) outranks `bin/backup.sh` (8); with META declaring that `backup.sh` runs as root 24 times a day with no owner, `backup.sh` scores 15 and moves above it.
A script missing from META counts as ownerless, which is the point: an estate where most rows lack an owner is itself the finding.

### Step 6: account for completeness

The report puts counts first: scripts ranked, non-shell interpreters seen, files not scanned because they were unreadable, and counts by dialect, tier, and flag.
Unreadable files matter because awk aborts the whole batch at the first file it cannot open (measured 2026-11-29 with `awk a b c` where `b` has mode 000: one-true-awk 20200816 and the host's gawk both print `a`, report a fatal error for `b`, exit with status 2, and never read `c`): the lab guards each file with `-exec test -r {} \;` and counts the unreadable ones separately, and a test shows the rest of the batch still scanned.
An inventory that silently skips files is worse than none, because the missing rows are the ones nobody looked at.
Empty results are explicit: an estate with no scripts prints `# scripts: 0` and no table.

## Numbers and limits

| Quantity | Value | Source |
|---|---|---|
| `BINPRM_BUF_SIZE`, the buffer the kernel reads to parse `#!` | 256 bytes | Linux `include/uapi/linux/binfmts.h`, master, fetched 2026-11-29 |
| Text allowed after `#!` | 127 characters before Linux 5.1, 255 since | execve(2), "Interpreter scripts" |
| Interpreter-is-a-script nesting | up to four levels, since Linux 2.6.28 | execve(2), "Interpreter scripts" |
| `MAX_ARG_STRLEN` | `PAGE_SIZE * 32`, 131072 bytes with 4 KiB pages | `binfmts.h` (the arithmetic is the author's) |
| Set-user-ID bit on a script | ignored by Linux "like most other modern UNIX systems" | execve(2), VERSIONS |
| GitHub Actions `run:` size | commands that "do not exceed 21,000 characters" | GitHub workflow syntax documentation, `jobs.<job_id>.steps[*].run` (as of 2026-11) |
| Extensions linguist treats as Shell | 16 (`.sh`, `.bash`, `.bats`, `.cgi`, `.command`, `.fcgi`, `.ksh`, `.pacscript`, `.sbatch`, `.sh.in`, `.slurm`, `.tmux`, `.tool`, `.trigger`, `.zsh`, `.zsh-theme`) | `languages.yml`, counted by the author, 2026-11-29 |
| Interpreters linguist treats as Shell | 9 | `languages.yml`, same |
| Dialects ShellCheck analyzes | 5: `sh`, `bash`, `dash`, `ksh`, `busybox` | ShellCheck man page, `-s` |
| Bash scripts in the Dong et al. study | over one million, from GitHub | ACM TOSEM 2023, abstract |
| Sample estate in the lab | 14 ranked scripts, 1 non-shell interpreter, 1 ignored text file, 1 pruned `.git` hook, 1 symlink | lab tests 2, 3, and 6 (run 2026-11-29 on macOS) |
| Score range and tiers | 1 to 25; 16, 9, 4 thresholds | lab policy, `inventory.awk` (policy, not measurement) |
| `/bin/sh` identity | Debian: dash 0.5.12; Alpine: BusyBox ash 1.37.0; macOS: bash 3.2.57 in POSIX mode | shell matrix, 2026-10 |
| Default `awk` | Debian: mawk 1.3.4; macOS: one-true-awk 20200816; Alpine: BusyBox awk | shell matrix, 2026-10 |

Nothing in this table is a performance claim.
The lab's cost model is one `test -r` process per file plus one awk process per batch, and no throughput was measured.

## Portability

Every cell that names a lab test is an assertion in `inventory.bats`.
Only macOS `/bin/sh` (bash 3.2.57 in POSIX mode) and the host's `awk` and `gawk` were run by the author on 2026-11-29, and the full shell matrix has not been run on this lab, so for the other shells a cell rests on the lab's assertion plus the cited measurement or source.
The lab's test 2 asserts the exact ranked report under whichever shell runs it, but that assertion has been exercised only under macOS bash 3.2, so this note makes no per-shell claim about the report.

| Environment | `#!` handling and fallback | `printf '%s\n' $'x'` | Shebang-less script runs under |
|---|---|---|---|
| POSIX `sh` (spec) | `#!` unspecified (XCU 2.1); `ENOEXEC` fallback required (XCU 2.9.1.6) | `$'...'` is in POSIX.1-2024 (XCU 2.2.4) | "a shell" invoked with the file as its first operand; XCU 2.9.1.6 does not say which |
| macOS bash 3.2 (`/bin/sh`) | kernel reads `#!`; bash implements fallback | `x` (lab test 15, bash arm) | bash itself (lab test 14, bash arm) |
| current bash | same | `x` (lab test 15) | bash itself (lab test 14; Debian image, measured 2026-11-29) |
| zsh, native | same | `x` (lab test 15) | caller or `/bin/sh` (lab test 14 asserts the disjunction); Debian zsh handed it to `/bin/sh`, measured 2026-11-29 |
| zsh `--emulate sh` | same | `x` (lab test 15) | caller or `/bin/sh` (lab test 14) |
| dash | `tryexec` re-execs `_PATH_BSHELL` on `ENOEXEC` (`src/exec.c`) | literal `$x` (lab test 15; shell matrix) | whatever `/bin/sh` is (lab test 14, dash arm; Debian image, measured 2026-11-29) |
| ksh93 (u+ 2012 and u+m 1.0.10) | same | `x` (lab test 15) | caller or `/bin/sh` (lab test 14) |
| mksh | same | `x` (lab test 15) | caller or `/bin/sh` (lab test 14); Debian mksh handed it to `/bin/sh`, measured 2026-11-29 |
| yash | same | `x` (lab test 15) | caller or `/bin/sh` (lab test 14) |
| posh | same | literal `$x` (lab test 15; shell matrix) | caller or `/bin/sh` (lab test 14); Debian posh handed it to `/bin/sh`, measured 2026-11-29 |
| BusyBox ash | same | `x` (lab test 15; shell matrix) | caller or `/bin/sh` (lab test 14) |

Utilities the inventory depends on:

| Utility | GNU | BSD and macOS | BusyBox | uutils | Evidence |
|---|---|---|---|---|---|
| `find -prune`, `-perm -100`, `-exec ... {} +`, `-type f` | yes | yes | yes | not exercised | POSIX.1-2024 XCU find; the lab runs it on macOS |
| `sort -t TAB -k1,1nr -k2,2` with `LC_ALL=C` | yes | yes | yes | not exercised | lab test 2 asserts the order; POSIX does not guarantee `LC_ALL=C` order across implementations beyond the locale rules |
| `awk` (inventory program) | gawk | one-true-awk | BusyBox awk | not applicable | lab test 16 asserts a byte-identical report for every awk `lab_awks` finds; the author ran one-true-awk 20200816 and gawk |
| `mktemp -d` | yes | yes | yes | not exercised | not a POSIX utility: absent from the POSIX.1-2024 utilities index (`idx/utilities.html`, checked 2026-11-29) |
| `getopts` | builtin | builtin | builtin | n/a | POSIX shell builtin; the lab uses it in `inventory.sh` |

See [[Four-Userlands-GNU-BSD-BusyBox-uutils]] and [[Userland-Portability-Traps]] for the userland divergences in general.

## Worked example

[lab](../labs/23-shell-estate-inventory-and-risk-ranking/)

Test numbers below count the `@test` blocks in `inventory.bats` from 1.
The lab has four pieces: `make-estate.sh` builds a 14-script sample estate, `inventory.sh` walks it, `inventory.awk` classifies and scores each file, and `inventory.bats` asserts the result under any shell and any awk.

The estate contains the cases a naive finder gets wrong: an extensionless script with `#!/usr/bin/env -S bash -eu`, a `.sh` file with no shebang, a `#!/bin/sh` file full of bashisms, a CRLF shebang, a `#! /usr/local/bin/bash` line with a space, a `#!/bin/busybox sh` line, a file name with a space, a symlink, a Python script, a text file, a hook inside `.git`, a GitHub Actions workflow, a Dockerfile, and a Makefile.

Simplified excerpt of `inventory.sh`, the two passes and the sort (the full file also validates arguments, builds a scratch directory with `mktemp -d`, and prints the summary):

```sh
find "$root" -name .git -prune -o -type f -perm -100 -exec test -r {} \; \
  -exec "$awk" -v X=1 -f "$here/inventory.awk" {} + >>"$tmp/raw"
find "$root" -name .git -prune -o -type f ! -perm -100 -exec test -r {} \; \
  -exec "$awk" -v X=0 -f "$here/inventory.awk" {} + >>"$tmp/raw"
unread=$(find "$root" -name .git -prune -o -type f ! -exec test -r {} \; -print | "$awk" 'END { print NR }')
LC_ALL=C sort -t "$tab" -k1,1nr -k2,2 "$tmp/raw" >"$tmp/sorted"
```

Simplified excerpt of the scoring in `inventory.awk`:

```awk
F = 1
if (mismatch) F += 2
if (f_rm) F++
if (f_eval) F++
if (f_pipe) F++
if (f_inject) F += 2
if (sloc >= 200) F++
if (kind == "script" && via != "shebang") F++
if (crlf) F++
if (ownerless) F++
if (F > 5) F = 5
I = 1
if (root_user || f_sudo) I += 2
if (f_dest || f_rm) I++
if (f_net) I++
if (f_pipe) I++
if (f_secret) I++
if (frequent) I++
if (kind == "workflow") I++
if (I > 5) I = 5
risk = F * I
```

Run it (the `TMPDIR` assignment keeps the scratch directory inside the job):

```sh
sh labs/23-shell-estate-inventory-and-risk-ranking/make-estate.sh /path/to/estate
sh labs/23-shell-estate-inventory-and-risk-ranking/inventory.sh /path/to/estate
sh labs/23-shell-estate-inventory-and-risk-ranking/inventory.sh -n 5 /path/to/estate /path/to/estate.meta.tsv
```

Output captured on 2026-11-29 (macOS, `sh` is bash 3.2.57 in POSIX mode, `awk` is one-true-awk 20200816).
The real output is tab-separated; the blocks below pad the same fields with spaces so they read as columns, and no field was changed.

```
# scripts: 14
# non-shell interpreters: python3=1
# unreadable (not scanned): 0
# by dialect: bash=5 busybox=1 dash=1 ksh=1 mksh=1 sh=3 sh?=1 zsh=1
# by tier: critical=1 high=1 medium=3 low=9
# by flag: ci-injection=1 crlf=1 mismatch=1 net=3 no-errexit=8 no-shebang=1 pipe-to-sh=2 rm-rf-var=3 sudo=1
# exposure: no META given, so owner, user and runs_per_day are not scored
rank  score  tier      F  I  kind        dialect  via      sloc  flags                               path
1     16     critical  4  4  workflow    bash     surface  9     pipe-to-sh,net,ci-injection         .github/workflows/ci.yml
2     12     high      4  3  script      sh       shebang  2     mismatch,pipe-to-sh,net,no-errexit  ci/build.sh
3     8      medium    2  4  script      bash     shebang  4     rm-rf-var,sudo                      bin/backup.sh
4     6      medium    2  3  dockerfile  sh       surface  3     rm-rf-var,net                       Dockerfile
5     4      medium    2  2  makefile    sh       surface  3     rm-rf-var                           Makefile
6     2      low       2  1  script      sh?      ext      1     no-shebang                          lib/helpers.sh
7     2      low       2  1  script      bash     shebang  1     crlf,no-errexit                     win/deploy.sh
8     1      low       1  1  script      dash     shebang  1     no-errexit                          bin/my script.sh
9     1      low       1  1  script      ksh      shebang  2     no-errexit                          legacy/old.ksh
10    1      low       1  1  script      bash     shebang  1     no-errexit                          misc/a.sh
11    1      low       1  1  script      busybox  shebang  1     no-errexit                          misc/b
12    1      low       1  1  script      zsh      shebang  1     no-errexit                          misc/c
13    1      low       1  1  script      mksh     shebang  1     no-errexit                          misc/d
14    1      low       1  1  script      bash     shebang  1     -                                   tools/clean
```

The same estate with the META file (`bin/backup.sh` is root, 24 runs a day, no owner; `ci/build.sh` and `tools/clean` are owned, not frequent), top five rows (the summary lines are omitted here; the real run prints them first):

```
rank  score  tier      F  I  kind        dialect  via      sloc  flags                                   path
1     20     critical  5  4  workflow    bash     surface  9     pipe-to-sh,net,ci-injection,ownerless   .github/workflows/ci.yml
2     15     high      3  5  script      bash     shebang  4     rm-rf-var,sudo,ownerless,root,frequent  bin/backup.sh
3     12     high      4  3  script      sh       shebang  2     mismatch,pipe-to-sh,net,no-errexit      ci/build.sh
4     9      high      3  3  dockerfile  sh       surface  3     rm-rf-var,net,ownerless                 Dockerfile
5     6      medium    3  2  makefile    sh       surface  3     rm-rf-var,ownerless                     Makefile
# showing top 5 of 14; rerun without -n for all
```

What the example demonstrates, each point asserted by a lab test:

- The nine-line workflow is the top risk, above every script, because an attacker-controlled issue title reaches a shell (test 2).
- `backup.sh` rises from third to second when runtime evidence says it runs as root every hour with no owner (test 8).
- A `.git` hook is not counted but a copy of it outside `.git` is, and the symlink is not double counted (test 6).
- A name with a tab or a newline cannot corrupt the table: every row has 11 columns and the control characters print as `?` (test 7).
- An unreadable file is counted and the rest of the batch still scans (test 11, which adds 40 readable scripts beside it because the order of `find` within a batch is not fixed, so a scan that aborted at the unreadable file loses the files listed after it).
- A CRLF shebang script fails to run directly while its LF twin runs, and the inventory flags the CRLF one (test 13).
- A shebang-less file takes the caller's dialect, while the `#!/bin/sh` twin reports `/bin/sh`'s (test 14).
- The same `#!/bin/sh` file prints `x` or `$x` depending on the shell, and the inventory flags it as a `mismatch` (test 15).
- Every awk on the host produces a byte-identical report (test 16).

## Pitfalls

> [!warning] Counting `*.sh` is not an inventory
> Trigger: the first count of the estate is `find . -name '*.sh' | wc -l`.
> Symptom: the number is low by an unknown factor, because extensionless commands in `bin/`, `.bash` and `.ksh` files, `.git/hooks`, Dockerfiles, workflows, and make recipes are all missing, and a tool that globs `*.sh` also reads names with spaces as several files.
> Fix: classify by shebang first, then extension, then surface; report all three counts; use `-exec ... {} +` or `git ls-files -z` instead of word splitting (see [[find-print0-and-exec-Plus]]).
> Evidence: shfmt's own finder skips any name with a dot and a non-shell extension, and its shebang regex omits `ksh`, `yash`, and `busybox`, so even a formatter's file list is not an inventory (`fileutil/file.go`, `CouldBeScript2`).

> [!warning] `#!/bin/sh` names a path, not a language
> Trigger: a script with `#!/bin/sh` and `[[ ]]`, `echo -e`, or `$'...'` written on a machine where `/bin/sh` is bash.
> Symptom: it works on the developer's laptop and fails in a Debian container (`/bin/sh` is dash 0.5.12) or an Alpine one (BusyBox ash 1.37.0), with errors like "unexpected operator" or a literal `$x` in the output.
> Fix: pick the shebang that names the dialect the code is written in (`#!/usr/bin/env bash` for bash code), or lint with the dialect set to `sh` so portability findings appear; the inventory's `mismatch` flag lists the files to fix.
> Evidence: the lab's `$'x'` test, and the matrix identity of `/bin/sh` in the numbers table.

> [!warning] A shebang-less file silently takes the caller's dialect
> Trigger: a library-style `.sh` file, or a script copied without its first line, is executed directly or from a cron table.
> Symptom: it runs under the `/bin/sh` of the host (dash fallback re-execs `_PATH_BSHELL`) or under the invoking shell, so the same file behaves differently under cron than in an interactive session.
> Fix: require a shebang on every executable, mark sourced libraries with a `shell=` directive for ShellCheck, and report shebang-less executables as their own bucket (the lab's `no-shebang` flag).
> Evidence: POSIX.1-2024 XCU 2.9.1.6, dash `tryexec`, lab test 14.

> [!warning] CRLF shebang
> Trigger: a script checked out on Windows with `autocrlf`, or edited in a tool that saves CRLF.
> Symptom: `./script` fails with "bad interpreter" or "not found" although the file exists and the interpreter path looks right; `sh script` works, which makes the failure look like a permissions problem.
> Fix: store the file with LF line endings (`.gitattributes` `eol=lf` for shell files), find existing offenders with `git ls-files --eol`, and flag them in the inventory (`crlf`).
> Evidence: `load_script` trims only spaces and tabs, so the `\r` stays in the interpreter name and `open_exec` fails; lab test 13 shows the CRLF script never runs while its LF twin does.

> [!warning] "No findings" is not "analyzed"
> Trigger: a coverage metric of the form "files with zero ShellCheck findings".
> Symptom: zsh scripts always pass, because ShellCheck treats `zsh` as a bad shell, emits SC1071, and parses an empty body; `mksh` and `yash` scripts get SC1008 and are parsed as bash.
> Fix: count a file as analyzed only when its dialect is one ShellCheck supports (`sh`, `bash`, `dash`, `ksh`, `busybox`), and report the rest as unanalyzed (`Parser.hs`: `goodShells`, `badShells`).

> [!warning] Ranking by size or by warning count
> Trigger: the migration queue is sorted by lines of code or by ShellCheck findings.
> Symptom: the 2,000-line build script tops the list while a 9-line root cron job with an unguarded `rm -rf` is never looked at.
> Fix: rank by fragility times exposure and keep the size term small; calibrate against incidents (see The principal's view).
> Evidence: on 2015-01-14 a user reported that starting Steam for Linux after moving its data directory deleted everything their account owned, including a mounted 3 TB drive (`ValveSoftware/steam-for-linux` issue 3671); commenters in that thread traced it to `rm -rf "$STEAMROOT/"*` in `steam.sh`, with `STEAMROOT` computed by `$(cd "${0%/*}" && echo $PWD)`, which would be empty if the `cd` failed, making the argument `/*`.
> The diagnosis is the commenters', not a vendor postmortem; the lesson for ranking is that the script's size and its quality of surrounding checks said nothing about its blast radius.
> The same mechanism, "the empty set meant everything", is the Diskerase incident in the Google SRE book, where a restarted decommission step treated the (correctly) empty set of machines still to erase as a special value meaning "everything" and, "within minutes", wiped the disks on all machines in Google's CDN, and remediation added sanity checks including rate limiting and made the decommission workflow idempotent (SRE book, "Automation at Google"); that automation is not described as shell, so treat it as the same failure class, not the same code.

> [!warning] Embedded shell is the largest unreviewed surface
> Trigger: the inventory counts files and skips `.github/workflows`, Dockerfiles, and make recipes.
> Symptom: the riskiest shell in the organization, a workflow `run:` that interpolates `${{ github.event.issue.title }}`, has no owner, no lint, and no row in any report.
> Fix: treat each surface as a first-class source with its own default dialect (see the table in Step 1) and score it with the same model; link the findings to [[Untrusted-Input-in-CI]].

> [!warning] A scanner that aborts on one unreadable file
> Trigger: `find ... -exec awk ... {} +` over a tree with one mode-000 file.
> Symptom: awk stops at the file it cannot open (status 2 in the measurement above), so every later file in that batch is missing from the report, and a `find -exec ... {} +` wrapper that ignores the status makes the loss silent.
> Fix: guard with `-exec test -r {} \;` and report the unreadable count (lab test 11); in a non-privileged scanner that count is itself a finding.

> [!warning] Treating the score as truth
> Trigger: a dashboard shows the ranking with no weights and no evidence columns.
> Symptom: teams argue about the number, game it (adding `set -e` to lower the flag count), or ignore it after the first false positive.
> Fix: publish the flag columns and the weights next to the score, regenerate the report in CI, and keep a calibration record of incidents against rank.

## Security and robustness

The inventory runs a program over untrusted input, so the scanner has its own threat model (see [[Shell-Threat-Model]]).

- Never execute or source what you scan: the lab reads files with awk and never runs them; the CRLF and `$'x'` tests run their own fixtures under the shell being tested, not estate content.
- File names are attacker-controlled: names with spaces, tabs, newlines, and leading dashes are all legal (see [[Hostile-Filenames]]); the lab keeps names as arguments to `-exec`, never in a word-split list, and replaces every non-printable byte with `?` in the report, which also blocks terminal escape sequences in a name from reaching an analyst's terminal (see [[Terminal-Escape-Injection]]).
- The report must not leak what it finds: the `secret` feature prints a flag, never the matched text, and the lab fixture uses an obviously invalid placeholder.
- The ranked list is a map of the weakest and most privileged automation in the company; restrict who can read it, and treat the META file (users, schedules, owners) as sensitive.
- Resource bounds: awk reads line by line so a huge file does not need memory proportional to its size unless it has no newlines; the lab does not cap file size, and a production scanner should add a `-size` bound and a timeout for the whole run.
- Do not run the scanner as root over a tree you do not trust: it follows no links and opens no FIFOs, but reading as root defeats the readability guard, and the unreadable count then reports 0 for files a normal user could not read.
- Symlinks are deliberately not followed (`-type f`): following them can walk out of the tree or loop, and a link into a secrets directory would put those files in the report.
- Scratch state is created with `mktemp -d` under `TMPDIR` and removed by an `EXIT` trap; a lab test uses a `sort` shim to prove the scratch directory exists under `TMPDIR` during the run and is gone after it.
- Determinism is a security property for review: the same tree gives byte-identical output (`LC_ALL=C` sort with a path tie-break), so a changed report always means a changed estate.

## The principal's view

The decision is not "build a scanner"; it is "what question will the organization ask of the estate in a year, and what evidence will answer it".

1. Define the estate before measuring it.
   Write down the universe (repositories, images, hosts, CI definitions) and the surfaces (the table in Step 1), and publish the coverage (scanned, unreadable, unanalyzed) next to every number.
   A confident count over an undefined universe is the usual failure.
2. Separate what is cheap from what is valuable.
   Static features are cheap and run on every pull request; runtime evidence (who runs it, as whom, how often) is expensive and is what makes the ranking correct.
   Invest in the join before investing in more static rules.
3. Treat the weights as hypotheses and calibrate them.
   After each script-related incident, record the script's rank at the time; track recall at K (what fraction of incident scripts were in the top K) and adjust weights when the incidents are not where the model said they would be.
   This is the author's recommended method, not a published standard; the incident-review process is the sibling note [[Incident-Reviews-of-Script-Failures]].
4. Feed the ranking into work, not a dashboard.
   The top tier becomes the migration queue ([[Migrating-Shell-to-Real-Languages]]), the unowned rows become the ownership backlog ([[Ownership-and-On-Call-for-Scripts]]), and the unanalyzed and mismatched rows become the first targets of the lint rollout, the next note ([[Org-Shell-Standards-and-Lint-Rollout]]).
   New scripts should arrive through [[Golden-Paths-for-Automation]] so the estate stops growing in the shapes that score badly.
5. Prefer an existing tool to the lab's awk once the estate is large.
   ShellCheck's JSON output, a formatter's file finder, and the code-search system you already have cover most of Step 3 with better parsing; the build-versus-buy trade is in [[Build-versus-Buy-for-Tooling]].
   The trade-off you accept is dependence on their dialect coverage, which is exactly the SC1071 gap above.

When not to do this: under a few dozen scripts, with one team and a lint gate in CI, read them.
When to change language rather than rank: anything that parses structured input, holds secrets, or has a retry or concurrency model has outgrown shell, and the ranking's job is to point at it.

## Interview questions

> [!question] L5: How do you decide which shell will run a given script, and what does `#!/bin/sh` tell you?
>
> > [!success]- Answer
> > For a script executed directly, the kernel decides from the first line: it reads the first bytes, requires `#!`, and executes the named interpreter with the script path as an argument.
> > `#!/bin/sh` names a path, not a language: `/bin/sh` is dash on Debian, BusyBox ash on Alpine, and bash 3.2.57 in POSIX mode on macOS.
> > For `sh script`, `source`, CI steps, `RUN` lines, and cron, the caller or the surface decides instead.
> >
> > Follow-up: What runs a file with no shebang that you execute directly?

> [!question] L5: Why is `find . -name '*.sh'` a bad way to inventory shell?
>
> > [!success]- Answer
> > It misses extensionless executables, `.bash` and `.ksh` files, hooks, and embedded shell in workflows, Dockerfiles, and makefiles.
> > Piped into a `for` loop it also splits names with spaces and newlines.
> > Classify by shebang, then extension, then surface, and batch with `-exec ... {} +` or `git ls-files -z`.
> >
> > Follow-up: Name two file kinds that shfmt's own finder skips by default, and why that matters.

> [!question] L5: Predict the output: the file `dq.sh` contains `#!/bin/sh` and `printf '%s\n' $'x'`; what do `bash dq.sh` and `dash dq.sh` print?
>
> > [!success]- Answer
> > `bash dq.sh` prints `x`, because bash implements dollar-single-quotes.
> > `dash dq.sh` prints `$x`: dash 0.5.12 does not support the syntax, so the `$` stays literal in front of the single-quoted word.
> > This is why the inventory flags such a file as a `mismatch` when its shebang says `sh`.
> >
> > Follow-up: Which other shell in the matrix behaves like dash here?

> [!question] L6: Debug this script that lists bash scripts, and list every way it under-reports or misreports: `for f in $(find . -name '*.sh'); do head -1 "$f" | grep -q '^#!/bin/bash' && echo "$f"; done`
>
> > [!success]- Answer
> > The command substitution is word split and globbed, so a name with a space becomes two paths and a name with `*` expands.
> > The `-name` filter misses extensionless scripts.
> > The `grep` misses `#!/usr/bin/env bash`, `#! /bin/bash`, and `#!/usr/local/bin/bash`, and it matches `#!/bin/bashful`.
> > A CRLF first line still matches although the script cannot run.
> > The pipeline hides read errors, so unreadable files vanish silently.
> > Replace it with `find ROOT -type f -exec awk ... {} +` that parses the shebang once and counts unreadable files.
> >
> > Follow-up: Why does the lab guard each file with `-exec test -r {} \;`?

> [!question] L6: A script has `#!/bin/bash\r` as its first line, so what does `./script` do on Linux, and why does `bash script` work?
>
> > [!success]- Answer
> > `load_script` in `fs/binfmt_script.c` trims only spaces and tabs, so the interpreter name is `/bin/bash` followed by a carriage return, which does not exist; `open_exec` fails and the exec returns `ENOENT`.
> > The caller reports "bad interpreter" or "not found" and the body never runs.
> > `bash script` skips the kernel's `#!` handling; bash reads the file itself, so only a different class of problems (a stray `\r` in the body) remains.
> >
> > Follow-up: How do you find every CRLF file in a repository without opening each one?

> [!question] L6: Two scripts both score 12, so which is listed first, and why does that matter for operations?
>
> > [!success]- Answer
> > The one with the smaller path in byte order, because the report sorts `LC_ALL=C sort -k1,1nr -k2,2`, so ties are broken by path.
> > In the lab, `.github/workflows/ci.yml` precedes `ci/build.sh` for the same reason (`.` sorts before `c`).
> > A deterministic tie-break means two runs on the same tree are byte-identical, so a diff of two reports shows only real change.
> >
> > Follow-up: What breaks if the sort runs in a UTF-8 locale on one machine and `C` on another?

> [!question] L6: Your ShellCheck dashboard shows zero findings for all zsh scripts, so is the zsh estate clean?
>
> > [!success]- Answer
> > No: ShellCheck lists `zsh` among bad shells, reports SC1071, and parses an empty body, so there is nothing to find.
> > `mksh`, `yash`, and `posh` shebangs give SC1008 and are parsed as bash, which is also not an analysis of those dialects.
> > Count a file as analyzed only when its dialect is one of the five ShellCheck supports, and report the rest as unanalyzed.
> >
> > Follow-up: How would you lint zsh scripts, or decide to migrate them?

> [!question] L7+: Design the risk model for an estate of 40,000 scripts across 600 repositories: what is in the score, what joins in, and how do you know it is right?
>
> > [!success]- Answer
> > Fragility comes from cheap static features (dialect mismatch, destructive patterns with variables, eval, remote code execution, CI injection, CRLF, no shebang), with size weighted lightly.
> > Exposure comes from runtime evidence: the user it runs as, frequency from cron and CI history, reach (hosts, environments), and ownership.
> > The product ranks; the flag columns and the weights are published beside it.
> > It is right only to the extent that it predicts incidents: record each incident script's rank, track recall at K, and recalibrate.
> > Without that loop the weights are opinions.
> >
> > Follow-up: What would make you stop trusting the ranking?

> [!question] L7+: Compare the kernel's `#!` handling, the POSIX `ENOEXEC` fallback, and `sh script` as ways to run a file, and say what each means for an inventory.
>
> > [!success]- Answer
> > The kernel reads `#!` and picks the interpreter; the shebang is ground truth for direct execution, and the Linux limit on its text is 255 characters since 5.1.
> > When the kernel refuses the file with `ENOEXEC`, POSIX requires the shell (and `execlp`/`execvp`) to run it with a shell, which in dash is a re-exec of `_PATH_BSHELL`; the dialect is then the host's `/bin/sh`, not anything in the file.
> > `sh script` bypasses both: the dialect is the interpreter you named.
> > An inventory must therefore record how each script is invoked, not only what it contains, and treat shebang-less executables as a separate, higher-risk bucket.
> >
> > Follow-up: Where does a CI `run:` step fit among these three?

> [!question] L7+: A leader asks for "the number of shell scripts we have" by Friday, so what do you deliver, and what do you refuse to claim?
>
> > [!success]- Answer
> > A count with its universe and coverage: repositories scanned, files seen, files unreadable, files by dialect and by how the dialect was determined, and embedded surfaces counted separately.
> > I refuse to give one number without the definition, because the answer ranges over an order of magnitude depending on whether Dockerfiles, workflows, hooks, and generated scripts are in.
> > I also state what the number cannot say: runtime reach and ownership, which is the next investment.
> >
> > Follow-up: Which sources would you add first to improve the count?

## Related

Prerequisites: [[Shell-Landscape-What-Runs-Where]], [[env-and-Shebang-Tricks]], [[Reading-the-POSIX-Standard]], [[Shell-Threat-Model]]
Next: [[Org-Shell-Standards-and-Lint-Rollout]]
See also: [[Golden-Paths-for-Automation]], [[Migrating-Shell-to-Real-Languages]], [[Ownership-and-On-Call-for-Scripts]], [[Incident-Reviews-of-Script-Failures]], [[Build-versus-Buy-for-Tooling]], [[ShellCheck-Internals]], [[ShellCheck-Warning-Families]], [[shfmt]], [[Dash-and-Bashisms]], [[Hostile-Filenames]], [[Untrusted-Input-in-CI]], [[GitHub-Actions-Shells-and-Flags]], [[Dockerfile-Shell-and-Exec-Form]], [[Safe-rm-and-Destructive-Operations]], [[Piped-Installers]], [[Shellshock]], [[Characterization-Tests-for-Legacy-Scripts]]

## Further reading

- POSIX.1-2024 XCU 2.1 and 2.9.1.6 (https://pubs.opengroup.org/onlinepubs/9799919799/utilities/V3_chap02.html): what the standard leaves unspecified about `#!` and what it requires after `ENOEXEC`.
- POSIX.1-2024 XSH `exec` (https://pubs.opengroup.org/onlinepubs/9799919799/functions/exec.html): the rationale for the shell fallback and the `EINVAL` change.
- Linux `fs/binfmt_script.c` and `include/uapi/linux/binfmts.h`: the exact `#!` parser, including truncation and the 256-byte buffer.
- execve(2) (https://man7.org/linux/man-pages/man2/execve.2.html): the interpreter-script rules and the 127 to 255 character change at Linux 5.1.
- dash `src/exec.c` (https://git.kernel.org/pub/scm/utils/dash/dash.git/plain/src/exec.c): `tryexec` and its `ENOEXEC` re-exec of `_PATH_BSHELL`.
- ShellCheck `Parser.hs`, `Data.hs`, and `ASTLib.hs`: how a mature tool resolves dialect, and where it gives up (SC1008, SC1071, SC2148).
- shfmt `fileutil/file.go` and `cmd/shfmt/main.go`: a real shell-file finder and its exact limits.
- GitHub linguist `languages.yml`: how a hosting platform classifies shell by extension, filename, and interpreter.
- GitHub Actions workflow syntax and supported shells: the default commands behind a `run:` step.
- GitHub Security Lab, "Keeping your GitHub Actions and workflows secure Part 2: Untrusted input": the injection mechanism behind the `ci-injection` flag.
- git-ls-files (https://git-scm.com/docs/git-ls-files): `-z`, `--stage`, and `--eol` for tracked-file inventories.
- Dong et al., "Bash in the Wild: Language Usage, Code Smells, and Bugs", ACM TOSEM 2023 (https://doi.org/10.1145/3517193): the large-scale empirical study of Bash scripts and their defects.
- OWASP Risk Rating Methodology (https://owasp.org/www-community/OWASP_Risk_Rating_Methodology): the likelihood-times-impact framing to customize.
- Google SRE book, "Automation at Google": the empty-set-means-everything incident and the safeguards added afterwards.
- Amazon S3 service disruption summary, 2017-02-28 (https://aws.amazon.com/message/41926/): a tool that allowed too much capacity to be removed too quickly, and the safeguards and tool audit that followed; the page does not say the tool was a shell script.
- NVD CVE-2014-6271 (https://services.nvd.nist.gov/rest/json/cves/2.0?cveId=CVE-2014-6271): the Shellshock record, the reason an inventory also needs the shell versions that sit behind CGI, `ForceCommand`, and similar entry points.
