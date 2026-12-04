---
type: concept
track: [sde, distinguished]
level:
status: solid
last_reviewed:
sources:
  - "https://pubs.opengroup.org/onlinepubs/9799919799/basedefs/V1_chap12.html"
  - "https://pubs.opengroup.org/onlinepubs/9799919799/utilities/sed.html"
  - "https://pubs.opengroup.org/onlinepubs/9799919799/utilities/grep.html"
  - "https://pubs.opengroup.org/onlinepubs/9799919799/utilities/find.html"
  - "https://pubs.opengroup.org/onlinepubs/9799919799/utilities/touch.html"
  - "https://pubs.opengroup.org/onlinepubs/9799919799/utilities/awk.html"
  - "https://raw.githubusercontent.com/mirror/sed/master/sed/sed.c"
  - "https://raw.githubusercontent.com/freebsd/freebsd-src/main/usr.bin/sed/main.c"
  - "https://raw.githubusercontent.com/freebsd/freebsd-src/main/usr.bin/sed/sed.1"
  - "https://raw.githubusercontent.com/apple-oss-distributions/text_cmds/main/sed/main.c"
  - "https://raw.githubusercontent.com/mirror/busybox/master/editors/sed.c"
  - "https://raw.githubusercontent.com/mirror/busybox/master/findutils/find.c"
  - "https://raw.githubusercontent.com/mirror/busybox/master/findutils/grep.c"
  - "https://raw.githubusercontent.com/mirror/busybox/master/coreutils/touch.c"
  - "https://raw.githubusercontent.com/mirror/busybox/master/coreutils/uudecode.c"
  - "https://raw.githubusercontent.com/freebsd/freebsd-src/main/usr.bin/find/option.c"
  - "https://raw.githubusercontent.com/apple-oss-distributions/shell_cmds/main/find/option.c"
  - "https://raw.githubusercontent.com/freebsd/freebsd-src/main/usr.bin/grep/grep.c"
  - "https://raw.githubusercontent.com/freebsd/freebsd-src/main/usr.bin/touch/touch.c"
  - "https://raw.githubusercontent.com/coreutils/coreutils/master/src/basenc.c"
  - "https://discourse.ubuntu.com/t/migration-to-rust-coreutils-in-25-10/59708"
---

# Userland Differences Map

> [!summary] Claim
> A script's behavior is decided by which implementation of `sed`, `find`, `base64`, `awk` and the rest `PATH` resolves, not by the shell, so the portable moves are the POSIX subset, a probe of the tool's own behavior (never `uname`), or a pinned userland.

Part of [Reference](README.md) in [Shell and Unix Engineering](../README.md).

## TL;DR

- **Mechanism**: the shell runs `execve(2)` on whatever `PATH` finds first, so the utility's own option parser, vocabulary, and output format decide the result, and each implementation ships a different `getopt` string (GNU `sed` accepts `-i` with an optional attached suffix, FreeBSD `sed` requires a suffix argument, BusyBox `sed` follows GNU).
- **Rule**: write to the POSIX.1-2024 utility vocabulary; where it has no spelling (in-place edit, `base64` wrapping, `find -printf`), either use a form that all userlands accept (`sed -i.bak` then `rm`, `base64 | tr -d '\n'`) or probe the behavior at the use site and fail loudly on an unknown flavor.
- **Trap**: branching on `uname` or assuming "Linux means GNU, Darwin means BSD" breaks as soon as `PATH` is changed (Homebrew `gnubin`, a container with BusyBox, Ubuntu 25.10 with uutils), and "BSD" is not one thing (FreeBSD `find` implements `-printf`, Apple's fork keeps it commented out).
- **Portability fact**: in the lab, 5 of 15 probed keys differ between macOS 27.3 BSD tools and GNU `sed` 4.10, findutils 4.11.0, and coreutils 9.12, while the choice of shell changes none of them (asserted by lab test 2, run here under macOS `sh` only).
- **When not to use it**: when the job needs more than two or three non-trivial utilities with stateful parsing, replace the shell pipeline with a compiled or scripting runtime, or pin the userland in a container, instead of growing a branch per implementation.

## Mental model

```mermaid
flowchart TD
  Line["script line<br/>sed -i s/a/b/ f"] --> Shell["shell<br/>parses the line, finds no builtin"]
  Shell --> Path["PATH search<br/>execve of the first match"]
  Path --> GNU["GNU<br/>sed, findutils, coreutils"]
  Path --> BSD["BSD and macOS<br/>FreeBSD and Apple forks"]
  Path --> BB["BusyBox applets<br/>Kconfig decides which exist"]
  Path --> UU["uutils<br/>Rust multicall"]
  GNU --> Opt["option grammar<br/>getopt string, permutation"]
  BSD --> Opt
  BB --> Opt
  UU --> Opt
  Opt --> Cls["divergence class<br/>grammar, extension, format, absence"]
  Cls --> Fix{"which defence"}
  Fix -->|"POSIX form exists"| Posix["use it"]
  Fix -->|"one form all accept"| Common["sed -i.bak then rm"]
  Fix -->|"must differ"| Probe["probe behavior, fail on unknown"]
  Fix -->|"too many branches"| Pin["pin the userland or leave shell"]
```

The shell's only job is the `PATH` search, so everything to the right of the `Path` node is a property of the environment and not of the language; the lab proves this by classifying each tool from its own banner and asserting the answer is the same when the shell under test changes.
Each implementation then parses the argument vector with its own option string, and that single string is where `sed -i` splits three ways.
The result lands in one of four classes of divergence: a different option grammar, a vocabulary extension that the other side rejects, the same operation with different output formatting, or a utility or option that a given build does not have.
The decision at the bottom follows the cost: prefer the POSIX spelling, then a spelling every userland accepts, then a runtime probe that fails closed, and only then a pinned environment or another language.

## How it works

### What "the userland" is

A userland is the set of regular utilities that `PATH` resolves to: `sed`, `find`, `awk`, `base64`, `tar`, `grep` and so on.
The shell contributes only the lookup and a small set of builtins, so for external utilities the shell family is irrelevant, which the lab asserts (`the userland flavor does not depend on the shell under test`).
The exceptions are builtins that shadow an external name, listed under Portability; none of `sed`, `find`, `base64`, or `awk` is among the shadows recorded in the shell matrix.

Four families matter in practice (as of 2026-11):

- GNU: `sed`, findutils, coreutils, GNU `grep`, `gawk`, GNU `tar`; the default on Debian, Ubuntu (before 25.10), Fedora, Arch.
- BSD: the FreeBSD base system and Apple's forks in `text_cmds` and `shell_cmds`; macOS ships these, plus `bsdtar` (libarchive), and the one true awk 20200816 (measured on macOS 27.3).
- BusyBox: one multicall binary whose applet set and option set are fixed at build time by Kconfig; Alpine and many initramfs images.
- uutils: a Rust coreutils rewrite, the default in Ubuntu 25.10, with GNU kept installable (Ubuntu Discourse, "Migration to rust-coreutils in 25.10", thread dated 2025-04-23).

The vault's [[Four-Userlands-GNU-BSD-BusyBox-uutils]] explains the architecture of each (dispatch, getopt, system calls), and [[Userland-Portability-Traps]] lists the utility-level traps with measured output.
This note is the lookup table over both, plus the probes that the lab proves.

### Detecting the flavor from behavior

`uname -s` answers "which kernel", not "which `sed`".
On this host `uname -s` prints `Darwin`, yet with Homebrew's `gnubin` directories first on `PATH` the lab's `flavor sed`, `flavor find`, and `flavor base64` all print `gnu` (measured while drafting, with GNU `sed` 4.10, findutils 4.11.0, coreutils 9.12).
The lab's `impl_of` therefore reads the tool's own `--version` and `--help` text, in this order: `BusyBox`, `uutils`, `GNU `, then the BSD markers (`FreeBSD`, `illegal option`, `unknown option`, `unrecognized option`, `usage: `).
The order matters because the BSD markers are loose: BusyBox also rejects an unknown flag with `unrecognized option` (its `grep` printed `grep: unrecognized option: P` on Alpine 3.22), so the `BusyBox` and `GNU ` banners must be tested first; only the BSD tools print a lowercase `usage: `, while BusyBox and GNU print `Usage:`.
An unrecognized banner yields `unknown`, and every test treats `unknown` as a failure rather than guessing.

Banner sniffing is a probe of last resort for tools whose behavior you cannot test directly.
For a single behavior, test the behavior: `sed -i.bak 's/a/b/' f` either edits the file or it does not, and the file content is the answer, which is how the lab's `edited` function judges every in-place spelling.

### Class 1: option grammar

POSIX.1-2024 XBD 12.2 Guideline 9 says all options should precede operands, and Guideline 10 says `--` ends options (POSIX.1-2024 XBD 12.2).
Beyond ordering, the grammar of one option can differ in arity.
GNU `sed` declares the short options as `"bsnrzuEe:f:l:i::V:"` (GNU `sed/sed.c`, `SHORTOPTS`, as mirrored on GitHub) and the long option `in-place` with `has_arg` 2, so `-i` takes an optional argument that must be attached (`-i.bak`).
In the `case 'i'` of that file, a null `optarg` means no backup: `in_place_extension = xstrdup ("*")`.
FreeBSD `sed` declares `"EI:ae:f:i:lnru"` (`usr.bin/sed/main.c`, `getopt`), so `-i` takes a required argument, and Apple's `text_cmds/sed/main.c` keeps `i:` as well.
BusyBox `sed` declares `"i::rEne:*f:*"` in `getopt32long` (`editors/sed.c`), the same optional-attached shape as GNU.

The consequence is exact and mechanical.
For `sed -i 's/a/b/' f`: GNU takes no suffix, the script is `s/a/b/`, and `f` is edited; BSD takes `s/a/b/` as the suffix, then reads `f` as the script and fails.
For `sed -i '' 's/a/b/' f`: BSD takes `''` as the suffix (no backup) and edits `f`; GNU and BusyBox take `''` as the script, `s/a/b/` as an input file that does not exist, and leave `f` unchanged.
Only `sed -i.bak ...` means the same thing everywhere, because an attached argument satisfies the required form of BSD and the optional form of GNU and BusyBox.
That is exactly what the lab prints: `gnu_form`, `bsd_form`, and `suffix_form` in the table under Worked example.
By the POSIX guidelines the BSD grammar is the conforming one: Guideline 6 says each option and option-argument should be a separate argument, and Guideline 7 says option-arguments should not be optional, so GNU's optional attached form deviates from both (POSIX does not specify `-i` at all, so neither is a violation of a requirement).

Two further grammar details come from the same sources.
FreeBSD `sed` has both `-i` and `-I`: the `-i` branch sets `ispan = 0` (do not span input files) and the `-I` branch sets `ispan = 1`, so on BSD `-i` restarts line numbers per file and `-I` treats all files as one stream (`usr.bin/sed/main.c`, and `sed.1`).
GNU `sed` sets `separate_files = true` in its `case 'i'`, so its `-i` also numbers lines per file; the spelling differs but the common case agrees.
GNU additionally changes mode with `POSIXLY_CORRECT` in the environment (`posixicity = POSIXLY_CORRECT` in `main`) and with `--posix` (`POSIXLY_BASIC`), which BSD and BusyBox do not mirror.

### Class 2: vocabulary extensions

POSIX.1-2024 `find` lists `-newer` and, new in Issue 8, `-print0` (the page records "Austin Group Defect 243 is applied, adding the -print0 primary"; the same Issue 8 history also adds `-iname` through Defect 1031 and `-mount` through Defect 1133), and it has no `-maxdepth` and no `-printf` (POSIX.1-2024 XCU find, CHANGE HISTORY).
The implementations then add their own primaries:

- GNU `find` implements `-printf` (lab: `printf=one` with findutils 4.11.0).
- FreeBSD's `find/option.c` defines `-printf` (`{ "-printf", c_printf, f_printf, 0 }`), but Apple's `shell_cmds/find/option.c` has the same slot commented out (`// -printf`), and macOS 27.3 answers `find: -printf: unknown primary or operator` (lab: `printf=no`).
- BusyBox `find` has `-print0`, `-newer`, and `-maxdepth` as Kconfig options, each `default y` (`findutils/find.c`), and no `-printf` in its action table.

`grep -P` follows the same shape.
POSIX.1-2024 `grep` has no `-P` (the option list of the page has none), FreeBSD's `grep.c` option string `"0123456789A:B:C:D:EFGHILOSRUVabcd:e:f:hilm:nopqrsuvwxyz"` has no `P`, and BusyBox's `OPTSTR_GREP` has none either (BusyBox 1.37.0 on Alpine 3.22 prints `grep: unrecognized option: P`, measured in the shell matrix image), while macOS 27.3 prints `grep: invalid option -- P` (measured while drafting).
GNU `grep` has `-P`: GNU grep 3.11 on Debian 13 matched `grep -P '^\d+$'` against `12` with exit status 0 (measured in the shell matrix image).

`touch -d` shows a vocabulary extension that is a looser reading of a standard.
POSIX.1-2024 `touch -d date_time` requires `YYYY-MM-DDThh:mm:SS[.frac][tz]` (or `[,frac]`, and the `T` may be a single space), a complete ISO 8601 date and time, and FreeBSD's `touch.c` usage line prints that same form, so macOS rejects `touch -d '2020-01-03'` (measured: `touch: out of range or illegal time specification: YYYY-MM-DDThh:mm:SS[.frac][tz]`).
GNU `touch` accepts the date-only string through its date parser (measured once with coreutils 9.12 during drafting, outside the lab; the result was a file dated Jan 3 2020).
BusyBox 1.37.0 `touch` accepts it too: on Alpine 3.22 `touch -d 2020-01-03 x` succeeded and dated the file 2020-01-03, with the time of day taken from the current clock (measured in the shell matrix image).
`touch -t [[CC]YY]MMDDhhmm[.SS]` is the older POSIX form, and the lab's `find_ops` uses it for that reason (`newer=1` everywhere).

### Class 3: same operation, different output

`base64` shows the pattern in its purest form.
GNU `basenc.c` documents `-w, --wrap=COLS` with "default 76", BusyBox `base64` initializes `col = 76` in `coreutils/uudecode.c` (and its usage reads "Wrap lines at COL (default 76, 0 disables)"), and macOS's FreeBSD-derived `base64` (its `base64(1)` page is the FreeBSD one shared with `b64encode` and `uuencode`) has `-b, --break` for line length and does not wrap by default.
The lab encodes 69 bytes, which is 92 characters, and prints the length of the first line: 76 under GNU and 92 under macOS.
A consumer that expects one line (an HTTP `Authorization` header, a JSON string) therefore works on macOS and breaks on GNU unless the script strips the wrap with `tr -d '\n'`.
The decode flag splits too: GNU and BSD accept `-d` and `--decode`, BSD also accepts `-D`, and GNU rejects `-D` (lab: `decode_D=fail` with coreutils 9.12); BusyBox declares `"diw:+"` with no `-D` and no long options, so `decode_D` and `decode_long` are `fail` there (from the source, and confirmed by one run of the probe in the Alpine 3.22 shell matrix image, which printed `first_line=76`, `decode_d=ok`, `decode_D=fail`, `decode_long=fail`).

The same class contains the `wc` padding, `df -P` unit, and `stat` format differences, which [[Userland-Portability-Traps]] measures; see the table below.

### Class 4: the tool or the option is absent

BusyBox is configurable per applet and per option, so a name that exists on one image can be missing on the next: the sibling note measured 304 applets in Alpine 3.22's BusyBox 1.37.0 and 271 in Debian 13's.
`FEATURE_FIND_MAXDEPTH`, `FEATURE_FIND_PRINT0`, and `FEATURE_FIND_NEWER` are `default y`, so the lab expects them everywhere in the matrix, but a minimal build can turn them off.
uutils is a moving target: 107 utilities in 0.12.0 (sibling note), with compatibility tracked by the GNU test suite pass rate rather than by a specification.
The Ubuntu 25.10 migration thread is a primary record of what a default switch exposes: a reported `update-initramfs` failure under rust-coreutils (Launchpad bug 2110910, posted 2025-05-15), `uname -p` and `uname -i` printing `unknown` on a daily image (posted 2025-09-17), a `date -r` bug (Launchpad bug 2127970, posted 2025-10-16, uutils `date` 0.2.2), and an AppArmor profile that allowed `readlink` but not the symlink that the new package provides (posted 2025-07-07, `wg-quick`).

### awk is a family, not a tool

POSIX.1-2024 `awk` says that when `RS` is null, "a newline shall always be a field separator, no matter what the value of FS is" (POSIX.1-2024 XCU awk, Variables and Special Variables, `RS`).
The lab's `awk_paragraph` mode feeds `a:b`, `c` as one paragraph with `FS = ":"` and prints `NF`: 3 means the standard behavior.
gawk 5.4.2 and the one true awk 20200816 on macOS both print `nf=3` (measured while drafting).
mawk prints 2, because it does not treat newline as a field separator in paragraph mode when `FS` is not a single space; this was confirmed by the shell matrix (on Debian 13 the probe printed `nf=2` under mawk 1.3.4 20250131 and `nf=3` under gawk, `original-awk`, and `busybox awk`), and the lab encodes it as the `mawk` arm.
The shell under test never changes which `awk` runs, so the lab loops over `lab_awks` and branches on `lab_awk_flavor`; see [[awk-Implementations]] for the engines.

### Builtins that shadow a userland name

A shell builtin wins over `PATH`, so a shell can change a utility's behavior after all.
Shell-matrix findings: Alpine's mksh R59 2020 has a `cat` builtin while Debian's mksh runs `/usr/bin/cat`; ksh93's `sleep` is a builtin that runs inside a forked ksh; zsh has a builtin `which`; posh has no `sleep` builtin; BusyBox `ash` built with `CONFIG_FEATURE_SH_STANDALONE=y` runs applets before searching `PATH` (see [[BusyBox-ash]]).
None of these touches `sed`, `find`, `base64`, or `awk`, which is why the probes here are shell-independent; the problem appears with `echo`, `printf`, `test`, `kill`, `cat`, and `sleep`, which are shell facts covered by [[Shell-Feature-Portability-Map]].

### The defence ladder

1. Prefer the POSIX spelling: `wc -c < file` over `stat`, `sed '$d'` over `head -n -1`, `command -v` over `which`.
2. If POSIX has no spelling, prefer a form every userland accepts: `sed -i.bak ... && rm -f -- f.bak`, or `sed ... f > f.new && mv f.new f` (the lab's `redirect_mv=ok` on all three), and `base64 | tr -d '\n'`.
3. If the behavior must differ, probe the behavior at the use site, fail closed on an unknown result, and log which branch ran.
4. If a script grows more than two or three such branches, pin the userland (a container, a Nix shell, an explicit `PATH` to a known directory) or move the logic to a language with one implementation.

## Numbers and limits

| Quantity | Value | Source |
| :--- | :--- | :--- |
| Lab keys that differ, macOS 27.3 BSD tools against GNU sed 4.10, findutils 4.11.0, coreutils 9.12 | 5 of 15 (`gnu_form`, `bsd_form`, `printf`, `first_line`, `decode_D`) | lab, run while drafting on the macOS host with and without Homebrew `gnubin` first on `PATH` |
| First base64 line for 69 input bytes | 76 (GNU 9.12), 92 (macOS 27.3) | lab (`base64` mode); the 92 is `4 * ceil(69 / 3)` |
| base64 default wrap column | 76 (GNU), 76 (BusyBox, "0 disables"), none (macOS) | GNU `src/basenc.c`; BusyBox `coreutils/uudecode.c`; lab |
| `sed -i` option string | GNU `i::`, FreeBSD `i:`, BusyBox `i::` | `sed/sed.c` (SHORTOPTS); `usr.bin/sed/main.c`; `editors/sed.c` |
| Lab flavors detected here | `bsd` for `sed`, `find`, `base64` on macOS; `gnu` for all three with `gnubin` first | lab (`flavor` mode) |
| awk paragraph-mode `NF` for `a:b`, `c` with `FS = ":"` | 3 (gawk 5.4.2, one true awk 20200816, BusyBox awk), 2 (mawk 1.3.4) | lab (macOS and gawk); shell matrix (mawk, and BusyBox awk on Debian 13) |
| BusyBox applets | 304 (Alpine 3.22, BusyBox 1.37.0), 271 (Debian 13) | [[Four-Userlands-GNU-BSD-BusyBox-uutils]], measured in the shell matrix (as of 2026-11) |
| uutils utilities | 107 in 0.12.0 | [[Four-Userlands-GNU-BSD-BusyBox-uutils]] (as of 2026-11) |
| POSIX `find` primaries added in Issue 8 | `-print0` (Austin Group Defect 243), `-iname` (Defect 1031), `-mount` (Defect 1133) | POSIX.1-2024 XCU find, CHANGE HISTORY |
| Time for the Ubuntu 25.10 default switch to surface four distinct breakages | proposal 2025-04-23, last report in the thread 2025-10-16 | Ubuntu Discourse thread |
| Versions measured on this host | macOS 27.3 (sed, find, grep 2.6.0-FreeBSD, bsdtar 3.5.3 with libarchive 3.7.4, awk 20200816); Homebrew GNU sed 4.10, findutils 4.11.0, coreutils 9.12, gawk 5.4.2 | measured while drafting, 2026-11 |

## Portability

The userland table is keyed by implementation because the shell does not select it.
Cells marked "lab" are asserted by `userland_map.bats`; "src" cells come from the cited source file; "sibling" cells repeat a measurement that the named vault note already proves.
BusyBox and uutils cells were not run on this host; the BusyBox cells rest on the cited source and were confirmed by one run of every probe mode in the Alpine 3.22 shell matrix image ("measured on Alpine"); no uutils binary is in the matrix, so the lab fails loudly on a `uutils` flavor instead of guessing.

| Construct | POSIX.1-2024 | GNU (sed 4.10, findutils 4.11.0, coreutils 9.12) | macOS 27.3 BSD | BusyBox 1.37.0 |
| :--- | :--- | :--- | :--- | :--- |
| `sed -i 's/a/b/' f` | Not in the `sed` synopsis (`-En` only) | Edits `f` (lab) | Fails: `invalid command code f`, `f` unchanged (lab) | Edits `f` (src: `i::`; measured on Alpine) |
| `sed -i '' 's/a/b/' f` | Not specified | `''` is the script, `f` unchanged (lab) | Edits `f` (lab) | `f` unchanged (measured on Alpine) |
| `sed -i.bak 's/a/b/' f` | Not specified | Edits, backup `a` (lab) | Edits, backup `a` (lab) | Edits, backup `a` (src: `i::`; measured on Alpine) |
| `sed -E`, `sed -r` | `-E` is in the synopsis; `-r` is not | Both give `X` (lab) | Both give `X` (lab) | Both give `X` (src: comment "-E is a synonym of -r"; measured on Alpine) |
| `find -newer`, `-print0` | Both specified | `newer=1`, `print0_names=2` (lab) | Same (lab) | Same (src, Kconfig `default y`; measured on Alpine) |
| `find -maxdepth` | Not specified | Works (lab) | Works (lab) | Works (src, `default y`; measured on Alpine) |
| `find -printf` | Not specified | Works (lab) | `unknown primary` (lab; src: commented out in Apple, defined in FreeBSD) | Not in the action table (src; measured on Alpine: `printf=no`) |
| `grep -P` | Not in the option list | Works (measured: GNU grep 3.11 on Debian 13, not in the lab) | `invalid option -- P` (measured, not in the lab) | `unrecognized option: P` (src: not in `OPTSTR_GREP`; measured on Alpine) |
| `touch -t 202001010000` | Specified | Works (lab) | Works (lab) | Works (src: `-t STAMP`; measured on Alpine: `newer=1`) |
| `touch -d 2020-01-03` | Needs the full `YYYY-MM-DDThh:mm:SS` form (`T` or a space) | Accepts date-only (one-off, not in the lab) | Rejected (one-off, not in the lab; src: `touch.c` usage) | Accepts date-only (one-off on Alpine, not in the lab) |
| `base64` first line, 69 bytes | Not in POSIX | 76 (lab) | 92 (lab) | 76 (src: `col = 76`; measured on Alpine) |
| `base64 -d`, `-D`, `--decode` | Not in POSIX | `ok`, `fail`, `ok` (lab) | `ok`, `ok`, `ok` (lab) | `ok`, `fail`, `fail` (src: `"diw:+"`, no long options; measured on Alpine) |
| awk paragraph `NF` | 3 (XCU awk) | gawk 3 (lab) | one true awk 3 (lab) | 3 (shell matrix, BusyBox awk); mawk 2 |
| `cp src dst -p`, `stat -c`, `date -d`, `head -n -K`, `wc` padding | Guideline 9; others not specified | Succeeds, works, works, works, unpadded (sibling) | Fails, fails, fails, fails, padded (sibling) | Mostly as GNU (sibling) |

The shell axis is narrower, and most cells are "not run here":

| Shell | Builtin that shadows a userland name | Lab test 2 (flavor independent of shell) |
| :--- | :--- | :--- |
| POSIX sh (macOS `/bin/sh` is bash 3.2.57 in POSIX mode) | None among `sed`, `find`, `base64`, `awk` | Ran here as `LAB_SHELL=sh`: pass |
| macOS bash 3.2, current bash | None among the four | Not run as `LAB_SHELL` here |
| zsh native, `zsh --emulate sh` | `which` is a builtin (comment in the traps lab of [[Userland-Portability-Traps]]) | Not run here |
| dash | None among the four | Not run here |
| ksh93 | `sleep` runs inside a forked ksh (shell matrix) | Not run here |
| mksh | `cat` builtin in Alpine's R59 2020, external in Debian's R59 2025 (shell matrix) | Not run here |
| yash, posh | posh has no `sleep` builtin and no `alias` (shell matrix) | Not run here |
| BusyBox ash | Applets before `PATH` when `CONFIG_FEATURE_SH_STANDALONE=y` ([[BusyBox-ash]]) | Not run here |

## Worked example

The lab is [lab](../labs/27-userland-differences-map/).
Its probe script is below, verbatim from the lab, followed by a simplified excerpt of the test that holds the `sed -i` claim.
Every line the script prints is computed by running the tool: `edited` reads the file back, `decodes` runs the real decoder, and the `find` counts come from `wc`.

```sh
#!/bin/sh
# userland_map.sh: probe where GNU, BSD (macOS), BusyBox, and uutils utilities differ.
# Usage: userland_map.sh flavor TOOL
#        userland_map.sh awk_paragraph AWK_COMMAND [ARG...]
#        userland_map.sh (sed_inplace|sed_regex|find_ops|base64) PARENT_DIR
# Every value printed is computed by running the tool; the only constants are labels.
# The probes create their files in a fresh directory made with mktemp -d under PARENT_DIR
# and never delete anything; the caller owns PARENT_DIR.
set -eu

# impl_of TOOL: classify TOOL from its own banner or usage text, never from uname.
# gnu, busybox, uutils, bsd (FreeBSD or macOS), or unknown.
impl_of() {
  banner=$({
    "$1" --version || true
    "$1" --help || true
  } 2>&1 </dev/null) || true
  case $banner in
    *BusyBox*) echo busybox ;;
    *uutils*) echo uutils ;;
    *"GNU "*) echo gnu ;;
    *FreeBSD* | *"illegal option"* | *"unknown option"* | *"unrecognized option"* | *"usage: "*) echo bsd ;;
    *) echo unknown ;;
  esac
}

# edited FILE: ok when the in-place edit turned the line "a" into "b", else fail.
edited() {
  contents=$(cat "$1") || return 1
  if [ "$contents" = b ]; then
    echo ok
  else
    echo fail
  fi
}

# decodes FLAG: ok when "base64 FLAG" turns "aGVsbG8=" back into "hello".
decodes() {
  if out=$(printf 'aGVsbG8=\n' | base64 "$1" 2>/dev/null) && [ "$out" = hello ]; then
    echo ok
  else
    echo fail
  fi
}

mode=${1:?usage: userland_map.sh MODE ARG...}
case $mode in
  flavor)
    impl_of "${2:?usage: userland_map.sh flavor TOOL}"
    exit 0
    ;;
  awk_paragraph)
    shift
    # POSIX paragraph mode: with RS empty, newline is also a field separator whatever FS is.
    printf 'a:b\nc\n\nd\n' | "$@" 'BEGIN { RS = ""; FS = ":" } NR == 1 { print "nf=" NF }'
    exit 0
    ;;
  *) ;;
esac

parent=${2:?usage: userland_map.sh MODE PARENT_DIR}
work=$(mktemp -d "$parent/umap.XXXXXX") || exit 99
cd "$work" || exit 99

case $mode in
  sed_inplace)
    # The same edit in the three spellings of -i, judged by the file content afterwards.
    printf 'a\n' >f
    sed -i 's/a/b/' f >/dev/null 2>&1 || true
    result=$(edited f)
    echo "gnu_form=$result"
    printf 'a\n' >f
    sed -i '' 's/a/b/' f >/dev/null 2>&1 || true
    result=$(edited f)
    echo "bsd_form=$result"
    printf 'a\n' >f
    sed -i.bak 's/a/b/' f >/dev/null 2>&1 || true
    result=$(edited f)
    echo "suffix_form=$result"
    if [ -f f.bak ]; then
      result=$(cat f.bak)
      echo "suffix_backup=$result"
    else
      echo "suffix_backup=none"
    fi
    printf 'a\n' >f
    sed 's/a/b/' f >f.new && mv f.new f
    result=$(edited f)
    echo "redirect_mv=$result"
    ;;
  sed_regex)
    if out=$(printf 'aa\n' | sed -E 's/a+/X/' 2>/dev/null); then echo "ere_E=$out"; else echo "ere_E=fail"; fi
    if out=$(printf 'aa\n' | sed -r 's/a+/X/' 2>/dev/null); then echo "ere_r=$out"; else echo "ere_r=fail"; fi
    ;;
  find_ops)
    mkdir d
    : >d/one
    : >d/two
    touch -t 202001010000 old
    touch -t 202001020000 new
    find . -name new -newer old -print >newer.out
    newer=$(awk 'END { print NR }' newer.out)
    printf 'newer=%s\n' "$newer"
    find d -type f -print0 >print0.out
    tr -cd '\000' <print0.out >terminators
    names=$(wc -c <terminators)
    printf 'print0_names=%d\n' "$names"
    if out=$(find d -maxdepth 1 -type f 2>/dev/null); then
      names=$(printf '%s\n' "$out" | awk 'END { print NR }')
      printf 'maxdepth_files=%s\n' "$names"
    else
      echo "maxdepth_files=fail"
    fi
    if out=$(find d -type f -name one -printf '%f\n' 2>/dev/null); then
      echo "printf=$out"
    else
      echo "printf=no"
    fi
    ;;
  base64)
    # 69 input bytes encode to 92 characters, so a 76-column wrap shows as a first line of 76.
    head -c 69 /dev/zero | tr '\000' a >in
    base64 <in >encoded
    width=$(awk 'NR == 1 { print length($0) }' encoded)
    printf 'first_line=%s\n' "$width"
    result=$(decodes -d)
    echo "decode_d=$result"
    result=$(decodes -D)
    echo "decode_D=$result"
    result=$(decodes --decode)
    echo "decode_long=$result"
    ;;
  *)
    echo "unknown mode: $mode" >&2
    exit 1
    ;;
esac
```

Simplified excerpt of the `sed -i` test in `userland_map.bats` (the real test has the same shape and branches on the probe's own flavor, not on the shell):

```sh
@test "sed -i: GNU and BusyBox take an attached suffix, BSD requires a separate argument" {
  run_lab "$PROBE" sed_inplace "$BATS_TEST_TMPDIR"
  case $(flavor_of sed) in
    gnu | busybox) [ "$output" = "$(printf 'gnu_form=ok\nbsd_form=fail\nsuffix_form=ok\nsuffix_backup=a\nredirect_mv=ok')" ] ;;
    bsd) [ "$output" = "$(printf 'gnu_form=fail\nbsd_form=ok\nsuffix_form=ok\nsuffix_backup=a\nredirect_mv=ok')" ] ;;
    *) false ;;
  esac
}
```

Output captured while drafting (2026-11) on the macOS 27.3 host, default `PATH`, probes run directly under `/bin/sh`:

```text
$ userland_map.sh flavor sed        -> bsd
$ userland_map.sh flavor find       -> bsd
$ userland_map.sh flavor base64     -> bsd
$ userland_map.sh sed_inplace DIR
gnu_form=fail
bsd_form=ok
suffix_form=ok
suffix_backup=a
redirect_mv=ok
$ userland_map.sh sed_regex DIR
ere_E=X
ere_r=X
$ userland_map.sh find_ops DIR
newer=1
print0_names=2
maxdepth_files=2
printf=no
$ userland_map.sh base64 DIR
first_line=92
decode_d=ok
decode_D=ok
decode_long=ok
$ userland_map.sh awk_paragraph awk -> nf=3
$ userland_map.sh awk_paragraph gawk -> nf=3
```

The same probes with Homebrew's GNU `sed` 4.10, findutils 4.11.0, coreutils 9.12, and gawk first on `PATH`, on the same Darwin host:

```text
flavor sed, find, base64 -> gnu, gnu, gnu
gnu_form=ok
bsd_form=fail
suffix_form=ok
suffix_backup=a
redirect_mv=ok
ere_E=X
ere_r=X
newer=1
print0_names=2
maxdepth_files=2
printf=one
first_line=76
decode_d=ok
decode_D=fail
decode_long=ok
```

The bats suite under each `PATH` (`LAB_SHELL` unset, so `sh`, which is bash 3.2.57 in POSIX mode on this host) printed:

```text
1..9
ok 1 the flavor comes from the tool's own banner, not from uname
ok 2 the userland flavor does not depend on the shell under test
ok 3 sed -i: GNU and BusyBox take an attached suffix, BSD requires a separate argument
ok 4 sed -i.bak and a redirect plus mv work on every userland, so they are the portable spellings
ok 5 sed -E and sed -r are both accepted, so extended regular expressions are not a divergence
ok 6 find: -newer, -print0 and -maxdepth are common, -printf is GNU only (and absent from Apple find)
ok 7 base64: GNU and BusyBox wrap at 76 columns, BSD does not; -D is BSD only
ok 8 awk paragraph mode: every awk but mawk also splits fields on newline
ok 9 an unknown probe mode fails with a message
```

The BusyBox and mawk arms are not exercised on this host; the matrix run decides them.
A one-off run of every probe mode in the Alpine 3.22 shell matrix image printed exactly the BusyBox expectations the tests encode (`gnu_form=ok`, `bsd_form=fail`, `printf=no`, `first_line=76`, `decode_D=fail`, `decode_long=fail`, `nf=3`), and Debian 13's mawk printed `nf=2`.
Tests 1 and 9 prove the harness itself: the first replaces the tool with a shim that prints a chosen banner and checks all five classifications, so a detector that read `uname` would fail it.

## Pitfalls

> [!warning] The in-place edit spelled for one userland
> **Trigger**: `sed -i 's/a/b/' f` written on Linux and run on macOS, or `sed -i '' 's/a/b/' f` written on a Mac and run in CI on Linux or in an Alpine container.
> **Symptom**: on BSD the suffix slot swallows `s/a/b/` and the file name becomes the script, so the error depends on the file name (`sed: 1: "f` then a newline then `": invalid command code f`, because BSD `sed` prints the script with its appended newline; measured on macOS 27.3); on GNU and BusyBox `''` becomes the script and `s/a/b/` an input file, so the edit silently does not happen and `f` is unchanged.
> **Fix**: `sed -i.bak 's/a/b/' "$f" && rm -f -- "$f.bak"`, or write to a temporary file and `mv` it over the original; the lab proves both on every flavor.
> Source: `sed/sed.c` (`i::`), `usr.bin/sed/main.c` (`i:`), `editors/sed.c` (`i::`).

> [!warning] Branching on uname
> **Trigger**: `case $(uname -s) in Darwin) sed -i '' ... ;; *) sed -i ... ;; esac` on a machine where `PATH` starts with Homebrew's `gnu-sed` `gnubin`, or inside a container whose `sed` is BusyBox.
> **Symptom**: the Darwin branch runs the BSD spelling against GNU `sed`, which treats `''` as the script, so the edit does nothing and the script continues as if it had worked; the lab's `flavor sed` prints `gnu` on a Darwin kernel under that `PATH`.
> **Fix**: probe the behavior (`sed -i.bak` and read the file back) or classify the tool by its own banner, and make `unknown` an error.

> [!warning] Reaching for an extension the other side lacks
> **Trigger**: `find d -printf '%f\n'` or `grep -P '\d+'` in a script that must also run on macOS or Alpine.
> **Symptom**: `find: -printf: unknown primary or operator` and `grep: invalid option -- P` on macOS 27.3 (measured while drafting); BusyBox has neither in its option tables.
> **Fix**: `find d -type f -exec basename {} \;` is slow but portable; better, `find d -type f -print0` (POSIX.1-2024) feeding `xargs -0` or a `while read -r -d ''` loop where the shell has it, and `grep -E` with `[0-9]` instead of `\d`.

> [!warning] Wrapped base64 inside a single-line field
> **Trigger**: `token=$(printf '%s' "$secret" | base64)` placed into a header, a JSON string, or an environment file.
> **Symptom**: GNU and BusyBox insert a newline every 76 characters, so a 92-character result becomes two lines (lab: `first_line=76` on GNU, 92 on macOS), and the header or JSON is malformed only on Linux.
> **Fix**: `base64 | tr -d '\n'` on every userland, or `base64 -w 0` where GNU and recent BusyBox are guaranteed (BusyBox documents `-w COL`, "0 disables"; macOS 27.3 also accepted `-w 0` in a one-off check, and its `base64(1)` page says `--wrap` (or `-w`) is "accepted for compatibility with GNU base64").

> [!warning] Treating BSD as one implementation
> **Trigger**: reading FreeBSD documentation or source for a feature and assuming macOS has it.
> **Symptom**: FreeBSD's `usr.bin/find/option.c` defines `-printf`, Apple's `shell_cmds/find/option.c` has `// -printf` commented out, and the macOS 27.3 binary rejects it; the two share ancestry and not a feature set.
> **Fix**: name the exact implementation and version in the portability target (for example "macOS 14 and later `find`"), and test on it.

> [!warning] A default-userland swap
> **Trigger**: moving a fleet or a base image to a different coreutils, as Ubuntu 25.10 did by making uutils the default and keeping GNU installable.
> **Symptom**: the migration thread records `update-initramfs` failing under rust-coreutils (Launchpad bug 2110910, 2025-05-15), `uname -p` and `uname -i` printing `unknown` (2025-09-17), a `date -r` bug in uutils 0.2.2 (Launchpad bug 2127970, 2025-10-16), and an AppArmor profile that permitted `readlink` but not the new symlink to the multicall binary (2025-07-07).
> **Fix**: gate the rollout on the scripts you own with a canary image, keep a documented escape hatch to the previous userland, and test paths that depend on security profiles that name binaries.
> Source: the Ubuntu Discourse thread "Migration to rust-coreutils in 25.10".

> [!warning] An awk that differs on paragraph mode
> **Trigger**: `awk 'BEGIN { RS = ""; FS = ":" } ...'` on Debian, where `awk` is mawk 1.3.4.
> **Symptom**: `NF` is 2 where POSIX and gawk, the one true awk, and BusyBox give 3, because mawk does not treat newline as a field separator in paragraph mode unless `FS` is a single space.
> **Fix**: set `FS = "[:\n]+"` only if empty fields do not matter, otherwise `FS = "[\n:]"`, or invoke `gawk` explicitly (matrix finding).

## Security and robustness

- `PATH` is the userland, so whoever controls `PATH` controls what `sed` and `find` mean; a probe that reads `--version` from the first `sed` on a hostile `PATH` trusts that tool's banner, so security-sensitive scripts set `PATH` to a fixed list first.
- Option injection is a grammar problem: GNU permutes arguments and BSD does not, so a filename like `-i` that a glob expands after the first operand is an option to GNU and an operand to BSD (expanded first, it is an option to both); always pass `--` before untrusted operands (POSIX.1-2024 XBD 12.2 Guideline 10), and see [[Argument-Parsing-and-CLI-Design]].
- In-place editing is not atomic in general: the FreeBSD `sed.1` warns that a zero-length extension (no backup) risks "corruption or partial content in situations where disk space is exhausted", so the backup form followed by `rm`, or the temporary file plus `mv`, is the safer spelling; GNU `sed` also has `--follow-symlinks`, a long option only (its `'F'` value is not in `SHORTOPTS`, and GNU `sed` 4.10 rejects `-F` with `invalid option -- 'F'`), which `follow_symlinks` in `sed/sed.c` leaves off by default.
- A flavor probe must fail closed: the lab maps an unrecognized banner to `unknown` and every test sends `unknown` to `false`, so a new userland (uutils) cannot pass by falling into a default arm.
- A probe must compute what it reports, never print a constant: `edited` reads the file back, `decodes` runs the decoder, and the `find` counts come from `wc`, so a tool that silently ignores the flag shows as `fail`.
- Judge success by the observable effect, never by the exit status or by silence: a `sed -i` spelled for the wrong userland can leave the file untouched, so the lab reads the file back.

## The principal's view

The decision is a portability target, stated as a list of implementations and versions, not a family name: for example "GNU coreutils 9.x on Debian 13, BusyBox 1.37 on Alpine 3.22, macOS 27 for developers".
Everything that follows is a cost trade-off against that list.
Writing to the POSIX subset costs readability (`sed '$d'`, `tr -d '\n'`, `touch -t`) and buys a script that works on all rows of the table with no probe; its downside is that POSIX is silent on in-place edit, `base64`, and `find -printf`, so the subset is never complete.
Probing buys exactness at the price of code and a test per branch; the lab shows the cost, with one probe mode and one test per divergence, and the rule that an unknown flavor fails the run.
Pinning the userland (a container image, a Nix shell, `PATH` pointed at a pinned directory) removes the matrix entirely for the scripts that run inside it, at the price of a larger image and a second environment for developers on macOS.
Use another tool when the script needs three or more non-trivial utilities with stateful parsing, when it parses `stat`, `date`, `df`, or `ps` output, or when it must run on both Windows and Unix: a compiled or scripting runtime with one implementation removes the userland as a variable, as [[Python-as-a-Shell-Companion]] argues.
Finally, treat a default-userland swap as a release: Ubuntu's 25.10 thread shows the first four breakages arriving within six months of the proposal, so measure on your own scripts before the fleet does.

## Interview questions

> [!question] L5: Why does `sed -i 's/a/b/' f` work on Linux and fail on macOS, and what is the portable spelling?
>
> > [!success]- Answer
> > GNU `sed` declares `-i` with an optional argument that must be attached, so with no attached text there is no backup and `s/a/b/` is the script.
> > FreeBSD and Apple `sed` declare `-i` with a required argument, so `s/a/b/` becomes the backup suffix and `f` becomes the script, which fails with `invalid command code f`.
> > `sed -i.bak 's/a/b/' f` satisfies both grammars, and `rm -f -- f.bak` afterwards removes the backup; a redirect to a new file plus `mv` also works everywhere.
> >
> > Follow-up: What does `sed -i '' 's/a/b/' f` do on GNU `sed`, and why is the file left unchanged?

> [!question] L5: Predict the output: `head -c 69 /dev/zero | tr '\000' a | base64 | awk 'NR == 1 { print length($0) }'` on GNU coreutils 9.12 and on macOS 27.3.
>
> > [!success]- Answer
> > GNU prints 76 and macOS prints 92.
> > 69 bytes encode to `4 * ceil(69 / 3)`, which is 92 characters, and GNU wraps at 76 by default, so the first of two lines has 76 characters.
> > macOS's FreeBSD-derived `base64` does not wrap unless `-b` is given.
> > Use `base64 | tr -d '\n'` when the consumer needs one line.
> >
> > Follow-up: Which flag turns the wrapping off on GNU, and which BusyBox option documents the same?

> [!question] L5: Why is `case $(uname -s) in Darwin) ...` a poor test for "BSD `sed`"?
>
> > [!success]- Answer
> > `uname` names the kernel, while the behavior comes from whichever `sed` `PATH` finds first.
> > With Homebrew's `gnu-sed` `gnubin` ahead on `PATH`, a Darwin machine runs GNU `sed`, and the lab's `flavor sed` prints `gnu` there.
> > The same holds in reverse for a Linux container with a BSD or BusyBox `sed`.
> > Test the behavior or read the tool's own banner, and treat an unknown result as an error.
> >
> > Follow-up: When is sniffing `--version` acceptable and when must you test the behavior directly?

> [!question] L6: Debug this script: find the three portability bugs and fix them.
> ```sh
> #!/bin/sh
> sed -i '' 's/DEBUG=1/DEBUG=0/' config.env
> find conf -maxdepth 1 -type f -printf '%f\n' | sort
> grep -P '^\d+$' ids.txt
> ```
>
> > [!success]- Answer
> > `sed -i ''` is the BSD spelling, so on GNU and BusyBox `''` is the script and the edit does not happen; use `sed -i.bak 's/DEBUG=1/DEBUG=0/' config.env && rm -f -- config.env.bak`.
> > `find -printf` is a GNU extension (Apple's `find` has it commented out and BusyBox has no such primary) and `-maxdepth` is not in POSIX.1-2024; use a glob loop (`for f in conf/*; do [ -f "$f" ] && printf '%s\n' "${f##*/}"; done`) for a flat listing.
> > `grep -P` is not in POSIX, FreeBSD, or BusyBox; use `grep -E '^[0-9]+$' ids.txt`.
> >
> > Follow-up: Which of the three fails loudly on every userland that lacks it, and which fails silently?

> [!question] L6: Why can no single `sed` parser accept both `-i 's/a/b/'` and `-i '' 's/a/b/'`?
>
> > [!success]- Answer
> > The two forms assign the same token, `s/a/b/` or `''`, to different roles, and the parser sees only a flat argument list.
> > In `-i 's/a/b/'`, GNU reads no suffix and takes the next word as the script; in `-i '' 's/a/b/'`, BSD reads the next word as the suffix.
> > A parser that guessed from the word's shape would misparse a real script such as an empty one or a suffix that looks like a script.
> > That is why optional-argument options only bind when attached, and why POSIX Guideline 7 says option-arguments should not be optional and Guideline 6 says they should be separate arguments.
> >
> > Follow-up: What does Guideline 7 imply for new utilities you design?

> [!question] L6: A script using `awk` paragraph mode gives different field counts on Debian and macOS. Why, and what is the fix?
>
> > [!success]- Answer
> > POSIX.1-2024 awk says that with `RS` null a newline is always a field separator whatever `FS` is.
> > Debian's default `awk` is mawk 1.3.4, which does not do that when `FS` is not a single space, so `a:b` newline `c` gives `NF` 2 there and 3 on gawk and macOS's one true awk.
> > Fix it by depending on `gawk` explicitly, or by making `FS` carry the newline (`FS = "[\n:]"`), and test every awk the fleet has with the lab's `lab_awks` loop.
> >
> > Follow-up: Why does the shell under test not matter for this behavior?

> [!question] L7: Design the portability policy for a team that develops on macOS, builds in Debian, and ships on Alpine.
>
> > [!success]- Answer
> > State the target set as implementations and versions (macOS 27 BSD tools, Debian 13 GNU coreutils 9.7, Alpine BusyBox 1.37.0).
> > Require the POSIX subset in repository scripts, a short allowlist of spellings known to work on all three (`sed -i.bak` plus `rm`, `tr -d '\n'` after `base64`, `touch -t`), and a banner or behavior probe with a failing `unknown` arm for anything else.
> > Enforce it with `shellcheck` plus a CI job on each target image, and pin the build and ship environments in containers so macOS is the only variable and is covered by a developer image.
> > The cost is a smaller vocabulary and a CI matrix; the benefit is that no script depends on which `sed` happens to be first.
> >
> > Follow-up: What would make you drop the shell for this job instead of widening the policy?

> [!question] L7: Ubuntu 25.10 made uutils the default coreutils. What breakages should you expect, and how do you gate the change?
>
> > [!success]- Answer
> > Expect four kinds, all of which appear in the migration thread: tools that depend on exact option behavior (`update-initramfs`), output that differs for rarely used flags (`uname -p`, `uname -i`), bugs in individual commands at an early version (`date -r` in 0.2.2), and security profiles keyed to binary paths (an AppArmor profile that allowed `readlink` but not the new symlink).
> > Gate with a canary image running your real scripts and init paths, pin the version, keep the documented `coreutils-from-gnu` escape hatch, and diff outputs against GNU on your own commands rather than trusting a pass rate.
> > The compatibility figure in [[Four-Userlands-GNU-BSD-BusyBox-uutils]] (95.33 percent of the GNU tests in 0.11.0) says nothing about the 4.67 percent your scripts might use.
> >
> > Follow-up: Why does a symlink farm to one multicall binary interact badly with path-based security profiles?

> [!question] L7: "BSD" appears in your portability target. Is that precise enough?
>
> > [!success]- Answer
> > No: FreeBSD, OpenBSD, NetBSD, and Apple's forks diverge, and the sources show it even within one command.
> > FreeBSD's `find/option.c` defines `-printf`, while Apple's `shell_cmds/find/option.c` has the line commented out, so a script verified on FreeBSD can fail on macOS.
> > Name the implementation and version, test on it, and treat "BSD" as shorthand only for the intersection you have actually run.
> >
> > Follow-up: How would you keep that intersection current as macOS releases update its tools?

## Related

Prerequisites: [[Shell-Feature-Portability-Map]]

Next: [[Signals-Exit-Codes-and-Limits]]

See also: [[Four-Userlands-GNU-BSD-BusyBox-uutils]], [[Userland-Portability-Traps]], [[sed-In-Place-Editing-Portability]], [[awk-Implementations]], [[BusyBox-ash]], [[Shell-and-Unix-Glossary]], [[sed-awk-and-jq-Quick-Reference]], [[Incident-One-Liner-Cookbook]], [[Argument-Parsing-and-CLI-Design]], [[Python-as-a-Shell-Companion]], [[date-and-Time-Zones]], [[find-print0-and-exec-Plus]]

## Further reading

- [POSIX.1-2024 XBD 12, Utility Conventions](https://pubs.opengroup.org/onlinepubs/9799919799/basedefs/V1_chap12.html) - Guidelines 7, 9, and 10 are the standard against which every option-grammar divergence in this note is a deviation.
- [POSIX.1-2024 XCU sed](https://pubs.opengroup.org/onlinepubs/9799919799/utilities/sed.html) - the synopsis has `-En` and no in-place option, and the `s` text leaves unknown backslash escapes in the replacement unspecified.
- [POSIX.1-2024 XCU find](https://pubs.opengroup.org/onlinepubs/9799919799/utilities/find.html) - shows `-newer` and the Issue 8 `-print0`, and the absence of `-maxdepth` and `-printf`.
- [POSIX.1-2024 XCU touch](https://pubs.opengroup.org/onlinepubs/9799919799/utilities/touch.html) - defines `-t` and the strict ISO 8601 `-d` form that BSD enforces.
- [POSIX.1-2024 XCU awk](https://pubs.opengroup.org/onlinepubs/9799919799/utilities/awk.html) - the paragraph-mode rule that mawk breaks.
- [GNU sed `sed/sed.c` (GitHub mirror)](https://raw.githubusercontent.com/mirror/sed/master/sed/sed.c) - `SHORTOPTS`, the `case 'i'` backup logic, `POSIXLY_CORRECT`, and `follow_symlinks`.
- [FreeBSD `usr.bin/sed/main.c`](https://raw.githubusercontent.com/freebsd/freebsd-src/main/usr.bin/sed/main.c) - the `i:` and `I:` option string and the `ispan` flag.
- [FreeBSD `sed.1`](https://raw.githubusercontent.com/freebsd/freebsd-src/main/usr.bin/sed/sed.1) - the in-place semantics and the warning about empty extensions.
- [Apple `text_cmds/sed/main.c`](https://raw.githubusercontent.com/apple-oss-distributions/text_cmds/main/sed/main.c) - shows that macOS keeps the required-argument `-i`.
- [BusyBox `editors/sed.c`](https://raw.githubusercontent.com/mirror/busybox/master/editors/sed.c) - the `i::rEne:*f:*` option string and the `-E` and `-r` synonym comment.
- [FreeBSD `find/option.c`](https://raw.githubusercontent.com/freebsd/freebsd-src/main/usr.bin/find/option.c) and [Apple `find/option.c`](https://raw.githubusercontent.com/apple-oss-distributions/shell_cmds/main/find/option.c) - the same table with `-printf` implemented in one and commented out in the other.
- [BusyBox `findutils/find.c`](https://raw.githubusercontent.com/mirror/busybox/master/findutils/find.c) - Kconfig defaults for `-maxdepth`, `-print0`, and `-newer`, and the action table without `-printf`.
- [GNU coreutils `src/basenc.c`](https://raw.githubusercontent.com/coreutils/coreutils/master/src/basenc.c) and [BusyBox `coreutils/uudecode.c`](https://raw.githubusercontent.com/mirror/busybox/master/coreutils/uudecode.c) - the default wrap of 76 and the base64 option strings.
- [Ubuntu Discourse, "Migration to rust-coreutils in 25.10"](https://discourse.ubuntu.com/t/migration-to-rust-coreutils-in-25-10/59708) - the primary record of what swapping a default userland breaks.
