---
type: concept
track: [sde, distinguished]
level:
status: solid
last_reviewed:
sources:
  - "https://pubs.opengroup.org/onlinepubs/9799919799/utilities/sh.html"
  - "https://pubs.opengroup.org/onlinepubs/9799919799/utilities/V3_chap02.html"
  - "https://pubs.opengroup.org/onlinepubs/9799919799/utilities/make.html"
  - "https://pubs.opengroup.org/onlinepubs/9799919799/utilities/env.html"
  - "https://pubs.opengroup.org/onlinepubs/9799919799/functions/execve.html"
  - "https://pubs.opengroup.org/onlinepubs/9799919799/functions/system.html"
  - "https://pubs.opengroup.org/onlinepubs/9799919799/functions/popen.html"
  - "https://man7.org/linux/man-pages/man2/execve.2.html"
  - "https://raw.githubusercontent.com/torvalds/linux/master/fs/binfmt_script.c"
  - "https://raw.githubusercontent.com/torvalds/linux/master/include/uapi/linux/binfmts.h"
  - "https://ftp.gnu.org/gnu/bash/bash-5.3.tar.gz"
  - "http://gondor.apana.org.au/~herbert/dash/files/dash-0.5.12.tar.gz"
  - "http://gondor.apana.org.au/~herbert/dash/files/dash-0.5.13.tar.gz"
  - "http://gondor.apana.org.au/~herbert/dash/files/dash-0.5.13.1.tar.gz"
  - "https://git.kernel.org/pub/scm/utils/dash/dash.git/plain/src/main.c"
  - "https://git.kernel.org/pub/scm/utils/dash/dash.git/plain/src/var.c"
  - "https://raw.githubusercontent.com/mirror/busybox/master/shell/ash.c"
  - "http://www.mirbsd.org/htman/i386/man1/mksh.htm"
  - "https://magicant.github.io/yash/doc/"
  - "https://sources.debian.org/data/main/p/posh/0.14.1/posh.1"
  - "https://www.debian.org/doc/debian-policy/ch-files.html"
  - "https://wiki.debian.org/Shell"
  - "https://support.apple.com/en-us/102360"
  - "https://man.openbsd.org/sshd.8"
  - "https://docs.docker.com/reference/dockerfile/"
  - "https://docs.github.com/en/actions/reference/workflows-and-actions/workflow-syntax"
  - "https://services.nvd.nist.gov/rest/json/cves/2.0?cveId=CVE-2014-6271"
  - "https://busybox.net/downloads/busybox-1.37.0.tar.bz2"
  - "https://sources.debian.org/data/main/p/posh/0.14.1/syn.c"
  - "https://sources.debian.org/data/main/p/posh/0.14.1/sh.h"
  - "https://sources.debian.org/data/main/p/posh/0.14.1/c_test.c"
  - "https://magicant.github.io/yash/doc/syntax.html"
  - "https://raw.githubusercontent.com/coreutils/coreutils/master/doc/coreutils.texi"
  - "https://raw.githubusercontent.com/coreutils/coreutils/master/src/env.c"
  - "https://man.freebsd.org/cgi/man.cgi?query=env&sektion=1"
  - "https://raw.githubusercontent.com/uutils/coreutils/main/src/uu/env/src/env.rs"
  - "https://raw.githubusercontent.com/ksh93/ksh/dev/src/cmd/ksh93/data/builtins.c"
  - "https://raw.githubusercontent.com/ksh93/ksh/dev/src/cmd/ksh93/data/aliases.c"
  - "https://sources.debian.org/data/main/p/posh/0.14.1/eval.c"
  - "https://magicant.github.io/yash/doc/params.html"
---

# Choosing a Shell

> [!summary] Claim
> "Which shell" is four separate decisions (login, interactive, script interpreter, and the `sh -c` target), each made by a different mechanism, so choose per role from what the target guarantees and what the script needs, and prove the choice with a capability probe rather than a shell name.

Part of [Zsh, Ksh, Dash, and Other Shells](README.md) in [Shell and Unix Engineering](../README.md).

## TL;DR

- Mechanism: the kernel picks the interpreter of a `#!` script, the C library and `make` pick `sh` for `system()`, `popen()` and recipes, and only a login or terminal picks your personal shell; the `SHELL` variable decides none of the script paths.
- Rule: write scripts that run on machines you do not control to POSIX `sh`, name `bash` (or another shell) explicitly when you need more, and test the script under the shell you named plus the lowest `sh` you must support.
- Trap: `sh` is not one shell: it is dash on Debian, BusyBox ash on Alpine, and bash 3.2 in POSIX mode behind a selector stub on macOS, so a script that "works with `sh`" on one host proves nothing about another.
- Portability fact: `[[`, arrays, `${v//a/b}`, and `<(...)` are absent from dash, and upstream dash 0.5.12 (Alpine 3.22) also lacks `set -o pipefail` and `$'...'`, both of which arrived in dash 0.5.13; Debian 13's dash 0.5.12-12 backports `pipefail` alone (measured in the shell matrix images, as of 2026-12).
- When not to: do not change `/bin/sh` or a login shell to chase features, and do not write a program in shell once it needs structured data, long-lived state, or a portability promise that no installed shell can keep.

## Mental model

```mermaid
flowchart TD
  T["Trigger<br/>login, terminal, exec of a script,<br/>system, popen, make, ssh, CI step"] --> Q{"How is the shell named?"}
  Q -->|"login or terminal"| P["passwd shell field<br/>listed in /etc/shells"]
  Q -->|"exec of a file starting with #!"| K["kernel binfmt_script<br/>interpreter plus one optional argument"]
  Q -->|"exec of a file without #!"| E["execve fails with ENOEXEC<br/>glibc and Apple execvp fall back to sh,<br/>musl execvp does not"]
  Q -->|"system, popen, make recipe"| S["C library or make runs sh -c<br/>SHELL variable ignored"]
  Q -->|"ssh command, CI run step, Docker RUN"| F["user shell with -c, or a command line<br/>fixed by the service"]
  P --> I["Interactive shell<br/>free choice, never a contract"]
  K --> X["Script interpreter<br/>a contract with every host"]
  E --> X
  S --> Y["Command shell<br/>whatever sh is on that host"]
  F --> Y
  X --> C{"Capability probe<br/>every needed feature present?"}
  Y --> C
  C -->|"no"| L["Lower the script to POSIX sh<br/>or install and name a better shell"]
  C -->|"yes"| N["Name that shell in the #! line<br/>and test under it"]
```

A shell is chosen at one of five entry points, and each entry point has its own rule for naming the program.
A login or terminal reads the shell from the password database and your preference, which is free choice with no contract, so it is the only role where taste is a legitimate criterion.
A script started by `exec` is named by its `#!` line or, with none, by the caller's fallback to `sh`, and a command string from `system()`, `popen()`, `make` or a CI step is named by the host's `sh` or by the service's fixed command line.
The second and third boxes are contracts with every machine the code will ever run on, so the right question is not "which shell do I like" but "which features does this code need, and does the target guarantee them", and the capability probe at the bottom is how you turn that into a checked fact.

## How it works

### Four roles, four mechanisms

| Role | Who names the shell | Your lever |
|---|---|---|
| Login shell | The shell field of the user's password database entry, normally restricted to paths in `/etc/shells` | `chsh`, terminal settings |
| Interactive shell | The terminal emulator command, `$SHELL` by convention, or an `exec` from a startup file | Terminal profile, dotfiles |
| Script interpreter | The `#!` line, read by the kernel at `execve` time | The `#!` line, `PATH` when `env` is used |
| Command-string shell | `system()`, `popen()`, `make`, `ssh host cmd`, CI `run:` steps, Docker `RUN` | Very little: the host's `sh`, or an explicit service setting |

POSIX itself says almost nothing about the second column.
The shell command language chapter defines the language as used by the `sh` utility and by `system()` and `popen()` (POSIX.1-2024 XCU 2.1), and it says that if the first line of a file of shell commands starts with `#!`, "the results are unspecified" (POSIX.1-2024 XCU 2.1).
The `#!` mechanism is therefore a widespread implementation practice, not a portable contract, and the rationale for `execve()` records that "some historical implementations" recognize the first two bytes `#!` while others return `ENOEXEC` (POSIX.1-2024 XSH execve, RATIONALE).

### The `#!` line and the kernel

On Linux the work is done in `load_script()` in `fs/binfmt_script.c` (linux master as of 2026-11, `load_script`).
It returns `-ENOEXEC` unless the first two bytes of the first `BINPRM_BUF_SIZE` bytes are `#` and `!`, where `BINPRM_BUF_SIZE` is 256 (`include/uapi/linux/binfmts.h`).
It finds the newline with `strnchr`, trims trailing blanks, skips leading blanks to find the interpreter name, and sets `i_arg` to the text after the first run of blanks that follows the name.
It then splices the interpreter name, the optional argument as one string, and the script path in front of the original arguments, and restarts the exec with the interpreter's file.
`execve(2)` states the consequence: "the entire string following the interpreter name is passed as a single argument to the interpreter, and this string can include white space", the limit on the line is 127 characters before Linux 5.1 and 255 since 5.1, and the interpreter may itself be a script up to four levels deep since Linux 2.6.28 (execve(2), "Interpreter scripts", man-pages online copy fetched 2026-11).
The same page says "some systems use the first white space to terminate optional-arg" and that on others "an interpreter script can have multiple arguments", which is exactly what the lab measured on macOS 27.3: `#!/path/showargv -x -y` delivers two arguments there and one argument (`-x -y`) on Linux.

Three practical consequences follow.
First, `#!/bin/bash -eu` works only because the whole tail `-eu` is one argument, so a second flag separated by a space (`-e -u`) breaks on Linux and works on macOS.
Second, `#!/usr/bin/env bash` moves the choice from a fixed path to `PATH` order, so on a Mac with Homebrew or Nix first on `PATH` it runs a different bash than `#!/bin/bash` does (macOS ships bash 3.2.57 at `/bin/bash`, measured here), and the lab proves that the first `PATH` match wins.
Third, `env -S` splits a string into arguments to rebuild the multi-argument behavior portably; POSIX.1-2024 `env` does not define `-S` (the fetched utility page has no such option), GNU coreutils documents `-S`/`--split-string` as the way to pass multiple arguments on a shebang line (coreutils manual, `env invocation`), FreeBSD `env(1)` lists `-S string`, uutils `env` implements `-S` and `--split-string` (`env.rs`), BusyBox 1.37.0 `env` parses only `-i`, `-0` and `-u` (`coreutils/env.c`, `getopt32long`), so it has no `-S`, and the lab host's `env -S 'echo a b'` printed `a b` (as of 2026-11).

### No `#!` at all

`execve()` of an executable text file with no `#!` fails with `ENOEXEC`, which the lab observes through a C probe.
POSIX.1-2024 now requires `execlp()` and `execvp()` to handle that failure by invoking a command interpreter on the file (POSIX.1-2024 XSH execve, RATIONALE: "This is now required by POSIX.1-2024"), so the same file runs through `execvp()` with glibc and with Apple's libc, and `$0` is the file's path.
musl does not: its `__execvpe` (`src/process/execvp.c`) returns as soon as `execve()` fails with any error other than `EACCES`, `ENOENT` or `ENOTDIR`, so on Alpine `execvp()` reports `ENOEXEC` too, and the lab asserts that branch by asking the probe which C library it was built against (measured in the Alpine 3.22 matrix image, 2026-12).
A shell asked to run such a file by name decides for itself, which is why a script without a `#!` line "runs under whatever called it": it is the caller's choice (the lab leaves this per-shell behavior to [[Zsh-Emulation-Modes]] and the sibling shell notes and tests only the C library path).

### `system()`, `popen()`, `make`, and the other `sh -c` callers

`popen()` is specified to behave as if the child ran `execl(<shell path>, "sh", "-c", "--", command, (char *)0)` where `<shell path>` is "an unspecified pathname for the sh utility" (POSIX.1-2024 XSH popen).
`system()` must interpret the command "as in the shell command language" (POSIX.1-2024 XSH system, RATIONALE), and `make` runs each recipe line "by a shell as if it were passed as the argument to the system() interface" (POSIX.1-2024 XCU make).
`make` goes further: "The SHELL environment variable shall not affect the value of the SHELL macro" (POSIX.1-2024 XCU make, Macros), so exporting `SHELL=/bin/zsh` cannot move a recipe off `sh`.
The lab's C probe shows the same for `system()` and `popen()`: with `SHELL=/bin/zsh` in the environment the child still reports `$0` as `sh` and `ZSH_VERSION` unset, on macOS 27.3.
Services follow suit: OpenSSH runs a remote command "via the user's shell using its -c option" (sshd(8)), Docker's `RUN` shell form uses `["/bin/sh", "-c"]` on Linux unless a `SHELL` instruction overrides it (Dockerfile reference), and GitHub Actions runs a step with no `shell:` as `bash -e {0}`, an explicit `bash` as `bash --noprofile --norc -eo pipefail {0}`, and `sh` as `sh -e {0}` (workflow syntax documentation, as of 2026-11).
These three defaults differ in `pipefail`, in whether rc files load, and in whether `sh` is dash, so the identical `run:` text can pass or fail depending on a single `shell:` line.

### What `sh` is on each host

A program decides how to behave from the name it was started under.
bash checks whether the basename of `argv[0]` is exactly `sh` and, if so, increments `act_like_sh` (bash-5.3 shell.c, `set_shell_name`); it then sets `POSIXLY_CORRECT=y` and calls `sv_strict_posix` in `main`, and in `run_startup_files` a non-interactive bash reads `BASH_ENV` only when `posixly_correct == 0 && act_like_sh == 0 && privileged_mode == 0` (bash-5.3 shell.c, `run_startup_files`).
An interactive bash named `sh` reads `$ENV` instead of `~/.bashrc` (bash-5.3 shell.c, `run_startup_files`).
Hosts bind the name `sh` to different programs:

- Debian: dash.
  The Debian wiki says Debian "uses Dash ... as the target of the /bin/sh symlink" since Squeeze, and that selecting bash with `dpkg-reconfigure dash` "is no longer supported" as of Bookworm (wiki.debian.org/Shell, as of 2026-11).
  Debian Policy 10.4 lets scripts assume POSIX.1-2017 plus `echo -n`, `test -a` and `-o`, `local`, and numeric `kill` and `trap` arguments, and nothing more (Debian Policy 4.7.4.1, section 10.4).
- Alpine: BusyBox ash (BusyBox 1.37.0 in the shell matrix this vault runs).
- macOS: `/bin/sh` is its own 166576-byte binary that embeds the strings `/private/var/select/sh`, `/bin/bash`, `/bin/dash` and `/bin/zsh` (measured with `strings`), and `/private/var/select/sh` is a symlink to `/bin/bash` here; Apple documents changing that link to test scripts under `/bin/dash` or `/bin/zsh` (Apple Support 102360).
  `/bin/sh -c 'echo $BASH_VERSION'` printed `3.2.57(1)-release`.
  That bash 3.2.57 is old enough that bash 5.3's own `COMPAT` file calls 3.2 the version "which is still the `standard' version for Mac OS X" (bash-5.3 COMPAT).

### A shell name is not a version

Shells in one family differ by release, and the differences are exactly the features that scripts depend on.
dash 0.5.12 has neither `set -o pipefail` nor `$'...'`; dash 0.5.13 has both (`options.h` defines `pipefail` as `optlist[16]` and `parser.c` contains `dollarsq_escape` in the 0.5.13 and 0.5.13.1 tarballs, and neither exists in 0.5.12; checked by `grep`).
macOS ships `/bin/dash` that behaves like the old one (`set -o pipefail` prints `Illegal option -o pipefail` and exits 2), while Homebrew's dash-shell 0.5.13.5 accepts it, so "dash" without a version predicts nothing about `pipefail`.
bash 3.2 has no associative arrays and bash 3.2 in POSIX mode disables process substitution, while bash 5.3 in POSIX mode keeps it (both measured by the lab).
For this reason the lab detects features by running the code that needs them, never by reading `/etc/os-release` or a version string, and the same rule is the right production practice.

### Selecting by capability

`capabilities.sh` runs nine probes, each an `eval` in a subshell with output discarded, so a syntax error in one probe (dash and mksh parse a whole file before running it) cannot stop the next.
`choose-shell.sh need:FEATURE... CANDIDATE...` runs `capabilities.sh` under each candidate in order and prints the first one whose output contains `FEATURE=yes` for every need.
It treats a missing candidate as a skip, an unknown feature as an error (status 2), and "no candidate qualifies" as `none` with status 1, so a build script can fall back or fail loudly instead of guessing.

## Numbers and limits

| Quantity | Value | Source |
|---|---|---|
| `#!` line limit, Linux before 5.1 | 127 characters | execve(2), as of 2026-11 |
| `#!` line limit, Linux since 5.1 | 255 characters; `BINPRM_BUF_SIZE` is 256 | execve(2); `include/uapi/linux/binfmts.h` on master, 2026-11 |
| Nested interpreter scripts, Linux since 2.6.28 | 4 levels | execve(2) |
| `#!` optional argument, Linux | whole tail as one argument | execve(2); lab, Linux arm of the shebang test (read from source, not run here) |
| `#!` optional argument, macOS 27.3 | split on white space (`-x -y` gives two arguments) | lab, measured here |
| `/bin/sh` binary on macOS 27.3 | 166576 bytes, selector stub, `/private/var/select/sh` -> `/bin/bash` | `ls -l`, `strings`, measured here |
| `/bin/bash` on macOS 27.3 | 3.2.57, 1961872 bytes (universal binary) | measured here |
| dash 0.5.13.5 (Homebrew) binary | 155128 bytes | `ls -l`, measured here |
| Spawn plus `-c :` plus wait, `/usr/bin/true` baseline (no shell) | 1378 us; 2765 us in a second session | lab `shellprobe spawn 300`, minimum of 3 runs per session, macOS 27.3 arm64 |
| same, `/bin/dash` | 2393 us; 2247 us | same |
| same, Homebrew dash 0.5.13.5 | 2661 us; 3565 us | same |
| same, `/bin/bash` 3.2.57 | 2720 us; 4854 us | same |
| same, `/bin/ksh` (ksh93u+ 2012-08-01) | 3166 us; 3434 us | same |
| same, `/bin/zsh` 5.9 | 3885 us; 5325 us | same |
| same, `/bin/sh` (selector stub, then bash 3.2) | 6100 us; 7063 us | same |
| same, Nix bash 5.3 | 9379 us; 13220 us | same |
| same, fish 4.9.3 | 45898 us; 43176 us | same |

How the timings were produced: `shellprobe spawn 300 SHELL -c :` runs `posix_spawnp` and `waitpid` 300 times and prints the mean wall time per spawn, under `env -i` with `HOME` set to an empty directory so no user dotfile loads, three runs per shell, minimum reported.
The second figure in each row is a second session on the same laptop (2026-11-29), measured the same way.
Run-to-run spread was large within a session (for example `/bin/bash` gave 4410, 3198, 2720 us in the first and 5433, 5255, 4854 us in the second) and the baseline itself moved from 1378 to 2765 us, so only the order of magnitude and the ranking are meaningful.
In both sessions dash, bash 3.2, ksh93 and zsh sit within about two and a half times of each other, `/bin/sh` costs about 1.5 to 2.2 times more than `/bin/bash` (the extra exec of the selector stub is a plausible cause that neither session traced), a Nix-built bash 5.3 costs about 2.7 to 3.4 times more than Apple's bash 3.2, and fish costs about 19 times more than dash and about 9 to 17 times more than Apple's bash.
The spawn cost of a shell is dominated by the dynamic loader and library initialization, not by parsing `:`, so the build of a shell matters more than its family.
All of these are one machine and one operating system, not a benchmark of the shells.

## Portability

Cells marked (m) were measured by the lab or the vault's shell matrix, (s) are from a cited source, and (g) are expectations that no run or source check has confirmed: only the four `posix_core` cells for mksh, yash, posh and BusyBox ash are left.
Columns: POSIX sh | bash 3.2 as `/bin/sh` (macOS) | bash 3.2 native | bash 5.x | zsh native | zsh `--emulate sh` | dash | ksh93 | mksh | yash | posh | BusyBox ash.

| Probe | POSIX sh | bash 3.2 `sh` | bash 3.2 | bash 5.x | zsh | zsh sh | dash | ksh93 | mksh | yash | posh | BusyBox ash |
|---|---|---|---|---|---|---|---|---|---|---|---|---|
| `posix_core` | yes | yes (m) | yes (m) | yes (m) | yes (m) | yes (m) | yes (m) | yes (m) | yes (g) | yes (g) | yes (g) | yes (g) |
| `local` | unspecified (XCU 2.9.1.4 lists the name) | yes (m) | yes (m) | yes (m) | yes (m) | yes (m) | yes (m) | no (m, u+; s, u+m) | yes (s) | yes (s) | yes (s) | yes (s) |
| `pipefail` | yes (XCU 2.9.2) | yes (m) | yes (m) | yes (m) | yes (m) | yes (m) | 0.5.12 no, 0.5.13 yes (m, s) | yes (m) | yes (s) | yes (s) | no (s) | yes (s) |
| `dbl_bracket` | no | yes (m) | yes (m) | yes (m) | yes (m) | yes (m) | no (m) | yes (m) | yes (s) | yes (s) | no (s) | yes (s) |
| `indexed_array` | no | yes (m) | yes (m) | yes (m) | yes (m) | yes (m) | no (m) | yes (m) | yes (s) | yes (s) | no (s) | no (s) |
| `assoc_array` | no | no (m) | no (m) | yes (m) | yes (m) | yes (m) | no (m) | yes (m) | no (s) | no (s) | no (s) | no (s) |
| `pattern_subst` | no | yes (m) | yes (m) | yes (m) | yes (m) | yes (m) | no (m) | yes (m) | yes (s) | yes (s) | no (s) | yes (s) |
| `dollar_squote` | yes (XCU 2.2.4) | yes (m) | yes (m) | yes (m) | yes (m) | yes (m) | 0.5.12 no, 0.5.13 yes (m, s) | yes (m) | yes (s) | yes (s) | no (s) | yes (s) |
| `process_subst` | no | no (m) | yes (m) | yes (m) | yes (m) | yes (m) | no (m) | yes (m) | no (s) | no (s) | no (s) | yes (s) |

Sources behind the (s) cells: mksh manual page (`local='\builtin typeset'` alias, `pipefail`, `[[`, the `name=(...)` form of `set -A`, `$'...'`); yash documentation (the double-bracket command, arrays "not supported in the POSIXly-correct mode", `local` as an alias of `typeset`, `-o pipefail`, `${v/pat/rep}`, arrays); BusyBox 1.37.0 `shell/ash.c` (no `typeset` builtin and no array syntax, which settles the two array cells, the `local` and `[[` builtins, `BASH_PIPEFAIL`, `BASH_PATTERN_SUBST`, `BASH_DOLLAR_SQUOTE`, `BASH_TEST2`, and `BASH_PROCESS_SUBST` for `<(...)` and `>(...)` where `/dev/fd` exists, all tied to `ASH_BASH_COMPAT`, which defaults to `y`) and `coreutils/test.c` (invoked as `[[`, `=` and `==` call `fnmatch`); the posh manual page (`local` documented, no `pipefail`) and posh 0.14.1 `syn.c` and `sh.h` (the `[[` keyword is compiled only under `#ifdef KSH`, which posh never defines, although the manual page still lists `[[` among the reserved words); POSIX.1-2024 XCU 2.2.4 for dollar-single-quotes in the POSIX column.
The posh `indexed_array`, `assoc_array`, `pattern_subst` and `process_subst` cells come from the posh 0.14.1 manual page and source: it documents only `name[expr]` subscripts (indices 0 to 1023) and `set -A` for arrays, the probe's `a=(x y)` form and `typeset -A` are not documented, `eval.c` implements only the `#` and `%` trims and no `/` substitution, and the manual has no `<(...)`.
The ksh93u+m `local` cell comes from the `ksh93/ksh` development tree: `data/builtins.c` and `data/aliases.c` define `typeset` but no `local` (as of 2026-11).
The mksh and yash (s) cells were re-read in the mksh manual page (`local` alias for `\builtin typeset`, `pipefail`, `[[`, `${name//pattern/string}`, `$'...'`, `foo=(a b c)` as an alternative to `set -A`, no associative arrays or `<(...)` documented) and the yash manual (double-bracket command, `-o pipefail`, `${parameter/word1/word2}`, `var=(...)` arrays that are unsupported in the POSIXly-correct mode, dollar-single-quotes, `local` as `typeset`, and `<(command)` as process redirection that "incompatibly differs" from substitution).
Known-divergence facts from the shell matrix that bear on these cells: posh 0.14.1 and dash 0.5.12 do not support `$'...'`, and the `pipefail` cell of dash 0.5.12 is `no` for upstream (Alpine 3.22) but `yes` for Debian 13's 0.5.12-12, which backports it; BusyBox 1.37.0 ash does, without `\c`, `\e` or `\u`; yash's `<(cmd)` is process redirection, so `cat <(echo a) <(echo b)` prints only `b`; ksh93u+ 2012 lacks `local` (measured here), and the ksh93u+m source defines no `local` either.
The BusyBox ash `dbl_bracket` and `process_subst` cells come from the 1.37.0 source, not a run: `ash.c` maps `[[` to the `test` builtin, but `test.c` switches to glob matching with `fnmatch` when it is invoked as `[[`, so `[[ abc == a* ]]` succeeds (`[[` is still a regular builtin there, so whether `a*` first undergoes pathname expansion against the current directory was not checked), and `<(...)` is compiled in on Linux.
This also means BusyBox ash, unlike dash, will not catch a `[[` or `<(...)` bashism in a `#!/bin/sh` script.
Alpine's BusyBox also installs `[[` as a program, `/usr/bin/[[`, so on Alpine even dash runs `[[ abc == a* ]]` successfully, by finding that program on `PATH`; the lab's `dbl_bracket` probe therefore empties `PATH` first, so it asks whether the shell itself knows `[[` (measured in the Alpine 3.22 matrix image, 2026-12).
The cell `bash 3.2 sh` for `process_subst` is `no` and bash 5.3 `--posix` is `yes` (measured), so POSIX mode is not a uniform switch across bash versions; [[Bash-POSIX-Mode]] covers the rest.

Utilities that the lab and the decision depend on:

| Utility | Behavior that matters here | Where |
|---|---|---|
| `env` | `env -S` splits one string into arguments: absent from POSIX.1-2024 `env` and from BusyBox 1.37.0 `env` (`-i`, `-0`, `-u` only); present in macOS (measured), GNU coreutils, FreeBSD and uutils (documented or in source) | shebang tests |
| `awk` | the lab uses only `{ printf }`, `END { print NR }`, and field splitting on `=`, which every awk in the matrix treats the same | test assertions |
| `grep` | `-q` and `-x` exist in GNU, BSD and macOS, and BusyBox grep | `choose-shell.sh` |

## Worked example

The lab is [lab](../labs/06-choosing-a-shell/).
This excerpt is simplified from `capabilities.sh`; the file in the lab has nine probes:

```sh
probe() {
  if (eval "$2") >/dev/null 2>&1; then
    printf '%s=yes\n' "$1"
  else
    printf '%s=no\n' "$1"
  fi
}
probe local 'f() { local v=in; [ "$v" = in ]; }; v=out; f && [ "$v" = out ]'
probe pipefail 'set -o pipefail; ! { false | true; }'
probe assoc_array 'typeset -A m && m[k]=v && [ "${m[k]}" = v ]'
probe process_subst '[ "$(cat <(echo a) <(echo b))" = "$(printf "a\nb")" ]'
```

Output of `capabilities.sh` on macOS 27.3 arm64, one row per shell, columns in probe order (`posix_core local pipefail dbl_bracket indexed_array assoc_array pattern_subst dollar_squote process_subst`), `y` for yes and `n` for no:

```text
bash 5.3                y y y y y y y y y
/bin/bash 3.2.57        y y y y y n y y y
/bin/sh (bash 3.2)      y y y y y n y y n
zsh 5.9                 y y y y y y y y y
zsh --emulate sh        y y y y y y y y y
dash-shell 0.5.13.5     y y y n n n n y n
/bin/dash               y y n n n n n n n
/bin/ksh (ksh93u+)      y n y y y y y y y
```

The chooser picks by capability and not by order alone:

```text
$ bash choose-shell.sh need:dbl_bracket /opt/homebrew/bin/dash bash
/run/current-system/sw/bin/bash
$ bash choose-shell.sh need:pipefail /bin/dash /opt/homebrew/bin/dash
/opt/homebrew/bin/dash
$ bash choose-shell.sh need:assoc_array /bin/dash
none
```

The kernel and libc probes, from a script whose `#!` line is `#!/path/showargv -x -y` and from C `system()`:

```text
$ ./t/s1 a 'b c'                   # macOS 27.3; per execve(2) Linux would print argc=5 and argv[1]=<-x -y>
argc=6
argv[1]=<-x>
argv[2]=<-y>
argv[3]=<./t/s1>
argv[4]=<a>
argv[5]=<b c>
$ SHELL=/bin/zsh shellprobe system 'echo $0 ${ZSH_VERSION-nozsh}'
sh nozsh
status=0
```

The lab asserts 18 behaviors, and under `LAB_SHELL=bash` (bash 5.3.15) all 18 passed on the machine that produced the output above.
The lab was run only on the macOS host; the Linux arm of the `#!` test, the glibc and musl behavior of `system()` and `popen()`, and every non-host shell column are read from sources and documentation, not from a run.

## Pitfalls

> [!warning] `sh` means a different shell on each host
> Trigger: a `#!/bin/sh` script uses `[[`, arrays, `${v//a/b}`, `<(...)` or `local -n`, and is developed on macOS, where `/bin/sh` is bash 3.2.
> Symptom: it runs on the Mac and fails on Debian with `Syntax error: "(" unexpected` (measured with dash: `sh -c 'a=(x y); echo ${#a[@]}'` exits 2, while macOS `/bin/sh` prints `2`).
> Fix: either name `bash` in the `#!` line and depend on it, or lower the script to POSIX and check it with `dash` and BusyBox ash, as Debian Policy 10.4 recommends with `checkbashisms` and `posh`.

> [!warning] A bash version is not a bash feature
> Trigger: `#!/usr/bin/env bash` plus `declare -A` or `mapfile`, run on a stock Mac.
> Symptom: `env` finds `/bin/bash` 3.2.57 when `PATH` has no newer bash first, and `declare -A` fails (the lab's `assoc_array` is `no` for bash 3.2).
> Fix: probe at the top (`[ "${BASH_VERSINFO:-0}" -ge 4 ] || { echo "need bash 4+" >&2; exit 1; }`), pin the bash by package or Nix, and prefer the capability probe over comparing version strings.

> [!warning] Multi-argument `#!` lines are not portable
> Trigger: `#!/usr/bin/env bash -eu` or `#!/bin/sh -e -u`.
> Symptom: on Linux the interpreter receives one argument `-eu` or `-e -u` (execve(2)), so `env` looks for a program named `bash -eu`, or the shell sees one malformed option; on macOS the same line splits.
> Fix: keep at most one single-word argument, put options in the script body with `set -eu`, or use `env -S` where it exists and the portability target allows it.

> [!warning] `$SHELL` is not the running shell
> Trigger: a script reads `$SHELL`, or a `Makefile` or `popen` caller exports `SHELL=/bin/bash` expecting a bash recipe.
> Symptom: `SHELL` names the user's login shell, not the process; POSIX `make` ignores it, and the lab's C probe shows `system()` and `popen()` still run `sh` with `ZSH_VERSION` unset.
> Fix: detect the running shell from its own variables (`BASH_VERSION`, `ZSH_VERSION`, `KSH_VERSION`, `BB_ASH_VERSION`, as `lab_shell_family` does), and set `.SHELL` or `SHELL` as a makefile macro (see [[ONESHELL-and-SHELLFLAGS]]).

> [!warning] `set -o pipefail` aborts a non-interactive dash 0.5.12
> Trigger: `RUN set -o pipefail && curl ... | tar ...` in a Dockerfile based on Debian 13, or any `#!/bin/sh` script on dash 0.5.12.
> Symptom: `set: Illegal option -o pipefail` and exit status 2 (measured with macOS `/bin/dash`), because a special built-in error terminates a non-interactive shell; the build fails before the pipeline runs.
> Fix: use `SHELL ["/bin/bash", "-o", "pipefail", "-c"]` after installing bash, or feature-detect with `(set -o pipefail) 2>/dev/null` and a fallback, and note that GitHub Actions' `bash` default adds `-eo pipefail` while `sh` adds only `-e`.

> [!warning] A non-POSIX login shell breaks every remote command
> Trigger: `chsh -s fish` (or nushell) on a server or workstation that other tools reach with `ssh host 'cmd'`, `scp`, or `rsync`.
> Symptom: sshd executes remote commands "via the user's shell using its -c option" (sshd(8)), so POSIX text reaches a non-POSIX shell: measured with fish 4.9.3, `fish -c 'x=1; echo $x'` fails with `Unsupported use of '='` and `fish -c 'for f in a b; do echo $f; done'` fails with `Missing end to balance this for loop`.
> Fix: keep a POSIX-compatible login shell and start fish or zsh from the terminal profile, or `exec` into it from `~/.bashrc` only for interactive shells.

> [!warning] Choosing a shell for startup speed on the wrong evidence
> Trigger: replacing `bash` with `dash` in a loop that spawns thousands of children, expecting a large win.
> Symptom: on the measured machine dash costs 2393 us per spawn and Apple's bash 3.2.57 2720 us in one session (2247 and 4854 us in another), whereas a Nix bash 5.3 costs 9379 us (13220 us), so the build of the shell, not its family, drives the cost; over 10000 spawns, dash against Apple's bash saves about 3 to 26 s and dash against the Nix bash saves about 70 to 110 s on this laptop.
> Fix: measure with `shellprobe spawn N SHELL -c :` on the target, then decide whether the loop should spawn at all (a `find -exec ... {} +` or `xargs` batch removes most spawns).

## Security and robustness

- Startup injection.
  `ENV` "shall be ignored if the real and effective user IDs or real and effective group IDs of the process are different" (POSIX.1-2024 XCU sh, ENVIRONMENT VARIABLES).
  dash reads `ENV` only for interactive shells (dash `main.c`: `if (iflag)`; the user ID check is compiled out on Linux), and bash skips `BASH_ENV` in privileged mode and when it runs as `sh` (bash-5.3 `run_startup_files`).
  A non-interactive `bash -c` therefore still sources `$BASH_ENV` when it is not named `sh`, which makes `BASH_ENV` an injection point for any service that runs bash with an attacker-influenced environment ([[BASH_ENV-and-ENV]]).
- Setuid scripts.
  Linux "ignores the set-user-ID and set-group-ID bits on scripts" (execve(2)), so a `#!` script cannot be made setuid by choosing a better shell.
  Use a compiled wrapper or `sudo` instead ([[sudo-and-sudoers]]).
- Environment-borne code.
  CVE-2014-6271 (Shellshock) let a crafted environment variable run code because "GNU Bash through 4.3 processes trailing strings after function definitions in the values of environment variables" (NVD, published 2014-09-24).
  dash does not import functions from the environment; its initialization loop imports only names accepted by `endofname`, as plain variables (dash `var.c`, `INIT` block), which is one reason a small `/bin/sh` shrinks attack surface, but dash was not an audit of bash, and the real defense is not passing attacker data into environment names and values ([[Shellshock]]).
- `PATH` and `env`.
  `#!/usr/bin/env bash` trusts `PATH`, so a writable directory early in `PATH` replaces the interpreter ([[PATH-Hijacking]]); use an absolute `#!` path for privileged or root-run scripts.
- The login shell as policy.
  The shell field is an authorization decision: `/etc/shells` limits what `chsh` will accept, and `nologin` or a restricted shell is policy, not a sandbox ([[Restricted-Shells]]).
- Failure mode of capability probes.
  A probe that evaluates untrusted text with `eval` is a code-execution path; `capabilities.sh` evaluates only its own constant strings, and `choose-shell.sh` runs candidates by absolute path from `command -v`, never an argument as code.

## The principal's view

The decision is made once per code base and enforced in CI, not rediscovered per script.

- Pick a floor and a ceiling for scripts that ship.
  The floor is POSIX `sh` tested under dash and BusyBox ash, which covers installers, container entrypoints, and anything that runs in Alpine or a distroless image where `bash` is absent.
  The ceiling is one named bash version (or zsh) pinned by a package manager or Nix, used for internal tooling where arrays, `[[`, and `pipefail` pay for themselves.
  Nothing should live in the middle on "whatever `sh` is".
- Record the choice where tools read it: the `#!` line, `shell:` in CI, `SHELL` in the Dockerfile, `.SHELL` in the makefile, and a header comment that names the minimum version.
  Enforce it with a matrix that runs the same tests under each shell you claim to support ([[Cross-Shell-CI-Matrices]]) and with static checks that know the dialect ([[ShellCheck-Warning-Families]]).
- Separate personal taste from contracts.
  Developers may use zsh or fish interactively, and the costs (a broken `ssh host cmd`, a non-POSIX `$SHELL`) are contained by keeping the login shell POSIX and exec-ing the preferred shell from the terminal.
- The trade-off of the POSIX floor is expressiveness and a growing pile of idioms for arrays and error handling; the trade-off of the bash ceiling is a dependency and, on macOS, a version gap you must close yourself.
  A capability probe costs one extra process at startup and buys a message that says what is missing instead of a syntax error on line 40.
- Leave shell when the program needs structured data or typed values, concurrency beyond job control, a long-lived process with state, or a portability promise (for example Windows) that no common shell keeps.
  Use a compiled language or Python for the program and keep shell as the thin launcher; the sibling notes on [[Oils-and-YSH]], [[Nushell]] and [[PowerShell-Pipelines]] describe the alternatives that change the language and what they cost in deployment.

## Interview questions

> [!question] L5: A `#!/bin/sh` script that uses `[[ -f "$f" ]]` passes on your Mac and fails in a Debian container: why, and what are your options?
>
> > [!success]- Answer
> > On macOS, `/bin/sh` is bash 3.2.57 in POSIX mode, and bash accepts `[[`.
> > On Debian, `/bin/sh` is dash, which has no `[[` (the lab's `dbl_bracket` probe is `no` for dash).
> > Option one is to change the `#!` line to bash and make bash a dependency.
> > Option two is to rewrite the test as `[ -f "$f" ]` and verify under dash and BusyBox ash.
> > Follow-up: how would you detect this class of bug before merging?

> [!question] L5: Predict the output: `sh -c 'a=(x y); echo ${#a[@]}'` on macOS and on Debian 13.
>
> > [!success]- Answer
> > On macOS the shell is bash 3.2.57 in POSIX mode and it prints `2` (measured: the `indexed_array` probe is `yes` for `/bin/sh`).
> > On Debian dash 0.5.12 rejects the parenthesis at parse time, prints `Syntax error: "(" unexpected`, and exits 2 (measured with dash: same message, status 2).
> > Because dash parses the whole `-c` string first, nothing runs, not even a prefix `echo`.
> > Follow-up: what changes if the string is passed to `eval` inside a subshell, as `capabilities.sh` does?

> [!question] L5: Debug this Dockerfile line on a Debian 13 base image: `RUN set -o pipefail && wget -qO- "$URL" | tar -xz`.
>
> > [!success]- Answer
> > `RUN` in shell form uses `["/bin/sh", "-c"]` on Linux, and on Debian 13 that is dash 0.5.12, which does not know `set -o pipefail`.
> > The build prints an `Illegal option -o pipefail` error and fails with status 2.
> > Fix it with `SHELL ["/bin/bash", "-o", "pipefail", "-c"]` after installing bash, or drop `pipefail` and split the pipeline into two steps with a temporary file.
> > Follow-up: why does the same line pass on a GitHub Actions `run:` step with `shell: bash`?

> [!question] L6: Compare `#!/bin/bash`, `#!/usr/bin/env bash`, and `#!/bin/sh` as interpreter lines for a tool you distribute.
>
> > [!success]- Answer
> > `#!/bin/sh` runs the host's `sh`, so it commits you to POSIX plus what Debian Policy 10.4 adds, and you must test under dash and BusyBox ash.
> > `#!/bin/bash` pins a path and a bash that may be 3.2.57 on macOS and absent on Alpine.
> > `#!/usr/bin/env bash` follows `PATH`, which finds a newer bash when one is installed but also lets a writable `PATH` entry substitute the interpreter.
> > For a distributed tool use `sh` if you can, and otherwise use `env bash` plus a version probe that fails with a clear message.
> > Follow-up: what breaks if you add `-eu` to the `env` form on Linux?

> [!question] L6: With `SHELL=/bin/zsh` exported, does `popen("...")` or a `make` recipe use zsh?
>
> > [!success]- Answer
> > No.
> > `popen()` is specified as an `execl` of the `sh` utility with `-c --` (POSIX.1-2024 XSH popen), and POSIX `make` says the `SHELL` environment variable shall not affect the `SHELL` macro (POSIX.1-2024 XCU make).
> > The lab measured `system()` and `popen()` reporting `$0` as `sh` with `ZSH_VERSION` unset while `SHELL=/bin/zsh` was set.
> > To change a recipe's shell, define the makefile macro, and note that behavior beyond that is implementation-defined.
> > Follow-up: how would you detect the real shell from inside a script?

> [!question] L6: Why is `#!/usr/bin/env bash -eu` broken on Linux but fine on macOS?
>
> > [!success]- Answer
> > On Linux the kernel passes the whole text after the interpreter name as one argument (execve(2); `i_arg` in `load_script`), so `env` receives `bash -eu` as a single word and looks for a program with that name.
> > macOS splits on white space (measured with the lab's `showargv`), so `env` gets `bash` and `-eu`.
> > The portable forms are a single-word argument, `set -eu` in the body, or `env -S` where available.
> > Follow-up: what is the limit on the `#!` line, and what happens when it is exceeded?

> [!question] L7+: Your company runs shell steps on macOS laptops, Debian CI, Alpine containers, and Windows runners: set the shell policy.
>
> > [!success]- Answer
> > Define two classes: POSIX `sh` scripts (installers, entrypoints) tested under dash and BusyBox ash, and bash scripts that pin a bash version via the package manager or Nix and fail fast if `BASH_VERSINFO` is too old.
> > Set `shell:` explicitly in CI because the unspecified default, `bash`, and `sh` differ in `pipefail` and rc loading, and set `SHELL` in Dockerfiles for the same reason.
> > On Windows runners use the bash from Git for Windows only for scripts in the second class, and keep platform-specific logic out of the first ([[Windows-Shells-WSL-MSYS2-and-Cygwin]]).
> > Enforce it with a cross-shell matrix and a lint that rejects bashisms in files marked `sh`.
> > Follow-up: which part of the policy do you drop first if the CI budget is cut?

> [!question] L7+: A teammate wants to swap `/bin/sh` to bash on your base image "to fix portability". What do you say?
>
> > [!success]- Answer
> > The swap hides bugs rather than removing them: scripts written to Debian's `sh` contract still run, and scripts written against bash start to pass on your image and fail on the next one.
> > Debian removed support for selecting bash as `/bin/sh` in Bookworm (wiki.debian.org/Shell), which shows how far the distribution is from that direction.
> > Fix the scripts that need bash by naming bash, and keep `/bin/sh` as the conformance check, which also keeps the smaller and faster interpreter for `system()` and `popen()` callers.
> > Follow-up: what evidence would change your mind?

> [!question] L7+: When is a shell the wrong tool, and what do you use instead?
>
> > [!success]- Answer
> > Shell is the wrong tool when the program parses structured data, needs real error types, runs concurrent work with shared state, must run unmodified on Windows and Unix, or must keep a stable API for other programs.
> > Use Python or a compiled language for the program and keep a POSIX `sh` wrapper only for environment setup and `exec`.
> > A typed shell (Nushell, PowerShell, YSH) removes some pain but adds a runtime you must ship to every host, so it fits controlled environments better than public installers.
> > Follow-up: how do you keep the wrapper from drifting into a second program?

## Related

Prerequisites: [[Windows-Shells-WSL-MSYS2-and-Cygwin]]

Next: [[Shell-Style-Guides]]

See also: [[Shell-Landscape-What-Runs-Where]], [[Zsh-versus-POSIX]], [[Zsh-Emulation-Modes]], [[Dash-and-Bashisms]], [[Strict-POSIX-Shells-posh-and-yash]], [[ksh93-Features]], [[mksh]], [[BusyBox-ash]], [[Fish]], [[Bash-3-2-on-macOS]], [[Bash-POSIX-Mode]], [[Bash-Startup-Files-and-Modes]], [[POSIX-2024-Changes]], [[Reading-the-POSIX-Standard]], [[Portable-sh-for-configure]], [[Installer-Script-Design]], [[Cross-Shell-CI-Matrices]], [[Startup-File-Decision-Table]], [[pipefail-and-PIPESTATUS]]

Across the vault: [[POSIX-sh-Bash-Zsh-and-Fish-Compared]].

## Further reading

- POSIX.1-2024 `sh` utility and Shell Command Language (pubs.opengroup.org): the portable floor, `ENV`, `-c`, and the advice to find `sh` through `getconf PATH`.
- POSIX.1-2024 `execve`, `system`, `popen`, `make`: where a shell is, and is not, chosen by the platform.
- `execve(2)` on man7.org: the `#!` rules for Linux, including the 127 and 255 character limits and the single-argument semantics.
- Linux `fs/binfmt_script.c`: the 159-line file (master as of 2026-11) whose `load_script()` implements the interpreter handoff.
- bash 5.3 `shell.c` and `COMPAT`: how the name `sh` changes bash, and what changed since 3.2.
- dash 0.5.12 and 0.5.13 sources (`options.h`, `parser.c`, `main.c`): what the Debian and Ubuntu `sh` can and cannot do.
- Debian Policy 10.4 and the Debian Shell wiki page: the contract for `/bin/sh` scripts and the history of dash as `sh`.
- Apple Support, "Use zsh as the default shell on Mac": the macOS default shell, `/var/select/sh`, and the zsh profile equivalents.
- GitHub Actions workflow syntax, Dockerfile reference, and `sshd(8)`: the fixed shell command lines that services use.
- NVD record CVE-2014-6271: the vulnerability that made "which shell parses the environment" a security question.
