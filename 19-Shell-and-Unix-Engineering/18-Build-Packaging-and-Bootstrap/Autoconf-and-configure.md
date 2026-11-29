---
type: concept
track: [sde, distinguished]
level:
status: solid
last_reviewed:
sources:
  - "https://pubs.opengroup.org/onlinepubs/9799919799/utilities/V3_chap02.html"
  - "https://raw.githubusercontent.com/autotools-mirror/autoconf/master/doc/autoconf.texi"
  - "https://raw.githubusercontent.com/autotools-mirror/autoconf/master/lib/m4sugar/m4sh.m4"
  - "https://raw.githubusercontent.com/autotools-mirror/autoconf/master/lib/autoconf/general.m4"
  - "https://raw.githubusercontent.com/autotools-mirror/autoconf/master/lib/autoconf/status.m4"
  - "https://raw.githubusercontent.com/autotools-mirror/autoconf/master/NEWS"
  - "https://www.openwall.com/lists/oss-security/2024/03/29/4"
  - "https://services.nvd.nist.gov/rest/json/cves/2.0?cveId=CVE-2024-3094"
---

# Autoconf and configure

> [!summary] Claim
> `configure` is not a hand-written script but the output of an M4 macro compiler: a portable-`sh` program thousands of lines long that first repairs its own shell, then answers questions about the machine by compiling tiny C programs, caches the answers as shell variables, and finally hands them to `config.status`, which fills `Makefile.in` and `config.h.in` with an `awk` program.

Part of [Build, Packaging, and Bootstrap](README.md) in [Shell and Unix Engineering](../README.md).

## TL;DR

- Mechanism: `autoconf` expands `configure.ac` through M4 into one `sh` script; running it probes the system, writes `config.log` and `config.status`, and `config.status` substitutes `@VAR@` tokens and `#undef` lines.
- Rule: ask whether a feature works by compiling or linking a minimal program, never by guessing from `uname`, and give every run-a-program test a cross-compiling fallback.
- Trap: the cache (`-C`, `config.cache`) and a stale generated `configure` both give confident wrong answers, and a `configure.ac` fragment is raw shell that no tool checks for portability.
- Portability fact: the generated script normalizes its own shell first (`emulate sh` for zsh, `set -o posix` for bash, a reset `IFS`, `LC_ALL=C`) and can re-`exec` itself under a better shell, because the standard promises only that `/bin/sh` is some Bourne-family shell.
- When not to use it: a new C or C++ project with no exotic targets is better served by Meson or CMake (see [[Meson-Build-System-and-WrapDB]]), and a non-C project has little to probe.

## Mental model

```mermaid
flowchart LR
  subgraph maint["Maintainer machine"]
    CA["configure.ac<br/>+ aclocal.m4 macros"] --> M4["autom4te + GNU M4<br/>m4sugar -> m4sh -> autoconf"]
    M4 --> CFG["configure<br/>(about 4800 lines of sh)"]
    CA --> AH["autoheader"]
    AH --> HIN["config.h.in"]
    MA["Makefile.am"] --> AM["automake"]
    AM --> MIN["Makefile.in"]
  end
  subgraph user["Build machine"]
    CFG --> RUN["./configure --prefix=..."]
    RUN --> LOG["config.log"]
    RUN --> CACHE["config.cache<br/>(only with -C)"]
    RUN --> CS["config.status"]
    MIN --> CS
    HIN --> CS
    CS --> MK["Makefile"]
    CS --> CH["config.h"]
    MK --> MAKE["make"]
    CH --> MAKE
  end
  CS -. "--recheck" .-> RUN
```

The maintainer side runs once and ships `configure`, `Makefile.in`, and `config.h.in` in the tarball, so a user needs only a shell, a compiler, `make`, and `awk`.
On the user side `configure` runs the probes, each of which compiles a throwaway `conftest.c`, and records every command in `config.log`.
It then writes `config.status`, a second script that embeds all collected values, and runs it to turn the two `.in` templates into `Makefile` and `config.h`.
The dotted arrow is the reverse edge: `make` can call `./config.status --recheck` to re-run `configure` with the original arguments when `configure` itself changed.

## How it works

### The toolchain and the language

`autoreconf` runs `autoconf`, `autoheader`, `aclocal`, `automake`, `libtoolize`, `intltoolize`, `gtkdocize`, and `autopoint` as needed, and by default remakes only files older than their sources (autoconf.texi, "Using autoreconf to Update configure Scripts").
Autoconf itself is a layer on top of `sh` implemented as an M4 macro expander: the manual says it treats actual code the same as plain text, so a `configure.ac` is shell with macros expanded in place (autoconf.texi, "The Autoconf Language").
The macro stack is layered: `m4sugar` adds a sane macro language to M4, `m4sh` adds shell-generation macros such as `AS_IF` and `AS_CASE`, and the `AC_*` macros sit on top (autoconf `lib/m4sugar/m4sh.m4`, `lib/autoconf/general.m4`).
Arguments are quoted with `[` and `]`, and there must be no white space between a macro name and its opening parenthesis (autoconf.texi, "The Autoconf Language").

`AS_IF` shows why the generated code looks odd.
Its `else` branch is emitted as `else case e in e) ... ;; esac`, because a `:` placeholder would clobber the `$?` that the branch might read, while `case e in e) ;; esac` stays valid even when the expanded body is empty (autoconf `lib/m4sugar/m4sh.m4`, comment above `_AS_IF`).
The result runs without M4 and without Perl: the 2.72 NEWS entry states both that generated `configure` scripts continue to run without Perl and that they continue to run without M4 (autoconf NEWS, 2.72).
A maintainer needs GNU M4 1.4.8 or later and 1.4.16 or later is recommended, because all earlier versions are known to have had serious bugs in the text-processing builtins on some operating systems (autoconf NEWS, 2.72).

### Phase 1: the generated script repairs its own shell

The first 300 lines of the `configure` that Autoconf 2.73 generated here (M4sh initialization) do this, in order:

1. For zsh (`${ZSH_VERSION+y}` set and `emulate sh` works) it runs `emulate sh`, sets `NULLCMD=:`, and `setopt NO_GLOB_SUBST`; for any other shell whose `set -o` output mentions `posix` it runs `set -o posix`.
2. It resets `IFS` to space, tab, newline, sets `PS1`, `PS2`, `PS4`, exports `LC_ALL=C` and `LANGUAGE=C`, and unsets `BASH_ENV`, `ENV`, `MAIL`, `MAILPATH`, and `CDPATH`.
3. It makes sure descriptors 0, 1, and 2 are open, finds its own path in `PATH` if `$0` has no slash (the "Find who we are" block), and works out `PATH_SEPARATOR`.
4. If `$CONFIG_SHELL` is set and the guard variable `_as_can_reexec` is not `no`, it sets the guard and `exec`s `$CONFIG_SHELL` on itself, passing `-v` and `-x` through; if the `exec` returns it prints "could not re-execute" and exits 255.
5. Otherwise it tests the current shell with `as_required`: shell functions that return statuses, positional parameters kept across a function call, nested command substitution, and `test -x /`.
6. If that fails, or the `$LINENO` test `as_suggested` fails, it searches `/bin`, `/usr/bin`, then `$PATH` for `sh`, `bash`, `ksh`, `sh5`, runs the same tests inside each candidate, remembers the first that passes `as_required`, stops at the first that also passes `as_suggested`, tries `$SHELL` as a last resort, and re-`exec`s under the chosen shell; with none left it prints "This script requires a shell more modern than all the shells that I found on your system" and exits 1.
7. It sets `SHELL=${CONFIG_SHELL-/bin/sh}` and exports it, which is the value later substituted for `@SHELL@`.

Why this exists is stated in the manual: vendor `/bin/sh` programs are often not POSIX shells, so "part of the job of M4sh is to find such a shell" (autoconf.texi, "Portable Shell Programming").
POSIX requires that a shell sets `IFS` to space, tab, newline when it is invoked (POSIX.1-2024 XCU 2.5.3), yet the resets above run anyway because a conforming shell is only one of the shells the script might meet.
The bootstrap block is also why a `configure` written in 1998 still starts: it assumes nothing beyond what it has just tested.
Autoconf 2.72.90 stopped generating `${1+"$@"}` in scripts, as a workaround for a bug in AIX 7.2 ksh93 (autoconf NEWS, 2.72.90), though the zsh branch of the preamble still carries the `alias -g` that neutralizes it for old zsh.

### Phase 2: options, directories, and the cache

Option parsing is a hand-expanded `for ac_option` loop with `ac_prev` handling and every unambiguous abbreviation spelled out, so `--cache`, `--c`, and `--cache-file` are one option.
`--enable-NAME` and `--with-NAME` are validated against `[-+._alnum]` before they reach `eval enable_NAME=...`, with the error "invalid feature name"; a name not declared by `AC_ARG_ENABLE` or `AC_ARG_WITH` is collected in `ac_unrecognized_opts` and by default only warns, while `--enable-option-checking=fatal` turns it into an error (generated `configure`; macro `AC_ARG_ENABLE` in `lib/autoconf/general.m4`).
Arguments of the form `VAR=VALUE` are exported to the probes, which is how `CC=clang ./configure` works.

Installation directories are never expanded by `configure`.
`config.log` shows `prefix='/usr/local'` but `bindir='${exec_prefix}/bin'` and `exec_prefix='${prefix}'`, so the `Makefile` carries make references and `make install prefix=/other` re-points every derived directory.

If `--host` is given, `cross_compiling` is `maybe` when `--build` is absent, `yes` when `--build` differs, and `ac_tool_prefix` becomes `HOST-` so that `AC_PROG_CC` looks for `HOST-gcc` first (generated `configure`).
A `config.site` script is sourced before the tests run, from `$CONFIG_SITE`, or else from `$prefix/share/config.site` and `$prefix/etc/config.site` (default prefix if none was given).

The cache is a shell script of `ac_cv_*` assignments that `configure` sources with `.`.
By default it is `/dev/null`: the manual says no cache is used "to avoid problems caused by accidental use of stale cache files", and `-C` or `--cache-file=FILE` turns it on (autoconf.texi, "Cache Files").
A relative cache name is sourced as `. "./$cache_file"`, which matters because the dot utility searches `PATH` when its operand has no slash and the file need not be executable, and a non-interactive shell aborts if no readable file is found (POSIX.1-2024 XCU 2.15, dot).
Only variables whose names contain `_cv_` are saved; `AC_CACHE_VAL` warns "suspicious cache-id, must contain _cv_ to be cached" otherwise, and the dump function drops values that contain newlines with a warning (autoconf `lib/autoconf/general.m4`, `AC_CACHE_VAL`; generated `ac_cache_dump`).
`AC_CACHE_CHECK` is `AC_MSG_CHECKING`, then `AC_CACHE_VAL`, then `AC_MSG_RESULT`, and `AC_CACHE_VAL` prints `(cached) ` and skips the test when the variable is already set (`general.m4`).
That is also why `./configure ac_cv_sizeof_int=4` works: a value given on the command line is just a preset cache variable.

Before any test, configure compares "precious" variables with the cache.
Autoconf 2.73 with `AC_PROG_CC` makes `CC`, `CFLAGS`, `CPPFLAGS`, `LDFLAGS`, `LIBS`, `build_alias`, `host_alias`, and `target_alias` precious, and a mismatch is fatal: `error: 'CFLAGS' was not set in the previous run`, then `changes in the environment can compromise the build`, then `run 'make distclean' and/or 'rm config.cache' and start over`.
Whitespace-only differences are downgraded to a warning (`general.m4`, the `ac_cache_corrupted` block).

### Phase 3: probes are real compiles

Every check writes `confdefs.h` plus a test program into `conftest.c`, runs the compiler through `eval "$ac_compile"` with stderr to `conftest.err`, logs the command, its diagnostics, and `$? = N` to descriptor 5 (`config.log`), and succeeds only if the status is 0, no warnings appear when `ac_c_werror_flag` is set, and `conftest.o` is non-empty (generated `ac_fn_c_try_compile`).
On failure it appends `failed program was:` and the source with each line prefixed by `| `, which is the line to search for in `config.log`.
Lines that begin with `+` (shell `xtrace` output) are filtered out of `conftest.err` before it is tested for emptiness.
Descriptor 6 carries the `checking for X... yes` messages that the user sees; `--quiet` redirects it to `/dev/null`.

A function check does not call the function by its header: `ac_fn_c_check_func` defines `NAME` to `innocuous_NAME`, includes `<limits.h>`, undefines it, then declares `char NAME (void);` and calls it, so the test links against the symbol rather than matching a compiler builtin.
It also treats `__stub_NAME` as failure, which is how glibc marks functions that always return `ENOSYS`.
The side effect of that declaration is a Clang warning, `incompatible redeclaration of library function 'strlcpy'`, visible in the `config.log` this note's measurements came from; development NEWS after 2.73 records that `AC_CHECK_FUNC` "now work[s] better with Clang and MSVC" so the old `-Wno-incompatible-library-redeclaration` workaround is no longer needed (autoconf NEWS, head, as of 2026-11).

`AC_RUN_IFELSE` compiles, links, and runs the program.
If the compiler's output cannot run here, or `--build` and `--host` differ, the program is not run and the fourth argument runs instead; if that is empty, `configure` fails with `cannot run test program while cross compiling` (autoconf.texi, "Checking Runtime Behavior"; `AC_MSG_FAILURE` in `general.m4`).
The manual advises: "Avoid running test programs if possible, because this prevents people from configuring your package for cross-compiling."
When only `--host` is given, the generated script compiles an empty program, tries to run it, and either settles on `cross_compiling=no` or stops with `cannot run C compiled programs. If you meant to cross compile, use '--host'.` and exit status 77.
The same status 77 is used for `C compiler cannot create executables`; every other `AC_MSG_ERROR` uses the previous `$?`, forced to 1 if it was 0 (generated `as_fn_error`).

### Phase 4: config.status

At the end `configure` generates `config.status`, a script that contains every output variable and the whole substitution engine, and runs it unless `--no-create` was given.
`config.status` is also the thing `make` re-runs: its options include `--recheck`, `--file`, `--header`, and positional file names, and the manual's remaking rules rebuild `Makefile` from `Makefile.in` and `config.status` with `./config.status`, and `config.status` from `configure` with `./config.status --recheck` (generated `config.status`; autoconf.texi, "Automatic Remaking").

Substitution of output variables is done with `awk`, not `sed`, and the generator is careful; only the per-file directory variables (`@srcdir@`, `@top_srcdir@`, `@abs_srcdir@`, `@builddir@`, `@configure_input@`, and their relatives) go through a short `sed` pass whose output is piped into the `awk` program (generated `config.status`, `ac_sed_extra`).
`status.m4` writes each substituted variable as `NAME!VALUE$ac_delim` into `conf$$subs.awk` and checks that the delimiter string occurs on exactly one line per variable; if a value happens to contain the delimiter, it lengthens `ac_delim` (it starts as `%!_!# `, and the loop tries at most six times) and regenerates (`lib/autoconf/status.m4`, the `ac_delim` loop).
A second `sed` pass escapes `"` and `\`, splits long values into 148-character awk string literals to comply with awk string-literal limits ("Some awk's have small limits, such as Solaris and AIX awk"), and emits `S["NAME"]="value"` assignments (`status.m4`, comment on `_AC_AWK_LITERAL_LIMIT`).
The per-line program splits on `@`, looks each candidate key up in `S`, and rebuilds the line with `substr`; a token that is not a known variable is left exactly as written, and `&`, `\`, `|`, and `/` in values are inert because they are never interpreted by a regex replacement (generated `config.status`, `subs.awk`).
Autoconf 2.72.90 made `config.status` fail with a diagnostic if `awk` is missing, "rather than misbehaving" (autoconf NEWS, 2.72.90).

For `config.h`, the same machinery turns each `#undef NAME` line of `config.h.in` into `#define NAME VALUE` or `/* #undef NAME */`.
If the new text equals the existing `config.h`, `config.status` prints `config.h is unchanged` and leaves the file alone, so that its timestamp does not trigger a rebuild; the manual's remaking rules need a `stamp-h` file for exactly this reason (autoconf.texi, "Automatic Remaking").
Putting definitions in `config.h` instead of `-D` options avoids command lines that "can exceed the length limits of some operating systems" (autoconf.texi, "Configuration Header Files"), and a VPATH build needs `-I.` because `#include "config.h"` searches the source directory, not the build directory.

### Phase 5: VPATH and the Makefile's shell

`configure` run from another directory computes `srcdir` from its own path, and `config.status` rewrites `@srcdir@`, `@top_srcdir@`, and `@abs_srcdir@` per output file.
When `srcdir` is `.`, the generator strips sole `$(srcdir)`, `${srcdir}`, and `@srcdir@` entries from `VPATH`, and empties the line if nothing is left, because "VPATH may cause trouble with some makes" (`lib/autoconf/status.m4`; the `ac_vpsub` block of the generated `configure`, which `config.status` runs as part of `ac_sed_extra`).

The manual recommends `SHELL = @SHELL@` in `Makefile.in` so that recipes run under the shell `configure` found rather than a hard-coded `/bin/sh`, noting that POSIX `make` says portable makefiles should neither define nor use `$(SHELL)`, that `/bin/sh` is not POSIX on some systems such as Solaris 10, and that implementations differ on whether `make`'s `SHELL` reaches subprocesses (autoconf.texi, "The Make Macro SHELL").
How a recipe line becomes a shell process is covered in [[Make-Recipe-Execution]] and [[ONESHELL-and-SHELLFLAGS]].
The portable `sh` subset that lets `configure` run everywhere is the subject of [[Portable-sh-for-configure]].

## Numbers and limits

All measured rows come from Autoconf 2.73 and a 12-line `configure.ac` with `AC_PROG_CC`, `AC_CHECK_HEADERS`, `AC_CHECK_FUNCS`, `AC_ARG_ENABLE`, `AC_CACHE_CHECK`, `AC_CONFIG_HEADERS`, and `AC_CONFIG_FILES`, on macOS (arm64, Apple clang as `gcc`), single runs on 2026-11-28; they show magnitude, not a benchmark.

| Quantity | Value | Source |
|---|---|---|
| Generated `configure` for the 12-line `configure.ac` | 4813 lines, 136,835 bytes | measured here, `wc -lc configure` |
| `autoconf`, then `autoheader`, wall time | 0.285 s, 0.251 s | measured here, `time`, single run |
| First `./configure` (23 checks) | 2.34 s wall | measured here, `time`, single run |
| Second run with `-C` (19 results `(cached)`) | 0.75 s wall | measured here, `time`, single run |
| `config.log` / `config.status` produced | 490 lines / 971 lines, 26,565 bytes for `config.status` | measured here; both depend on path lengths (a rerun in a longer directory gave 491 lines and 26,574 bytes) |
| Precious variables saved in the cache | 8 (`CC`, `CFLAGS`, `CPPFLAGS`, `LDFLAGS`, `LIBS`, `build_alias`, `host_alias`, `target_alias`) | measured here, `config.log` "Cache variables" |
| Awk string literal chunk in `config.status` | 148 characters | `_AC_AWK_LITERAL_LIMIT` in `lib/autoconf/status.m4`; the `sed` `.\{148\}` lives in the generated `configure` code that writes `config.status` |
| `ac_delim` attempts before giving up | 6 (initial plus 5 lengthenings) | `lib/autoconf/status.m4`, the `ac_last_try` loop |
| Exit status for an unusable or cross compiler | 77 | generated `configure`; lab tests assert the same convention in `mini-configure` |
| Exit status when re-`exec` fails | 255 | generated `configure` |
| Autoconf releases | 2.69 (2012-04-24), 2.70 (2020-12-08), 2.71 (2021-01-28), 2.72 (2023-12-22), 2.73 (2026-03-20) | autoconf NEWS |
| Minimum / recommended GNU M4 for maintainers | 1.4.8 / 1.4.16 | autoconf NEWS, 2.72 |
| Lab tests | 37 (`mini-configure.bats`), all passing under the host `sh` (macOS bash 3.2.57 in POSIX mode) on 2026-11-28 | measured here with `bats` |

The cost of a real project scales with the number of checks, each of which forks a compiler or a utility, so it is dominated by process creation and by the compiler driver, not by shell parsing.
A verifier rerun of the same `configure.ac` on the same machine gave 4813 lines and 136,835 bytes again, 23 checks, 19 `(cached)` results, and 1.64 s and 0.68 s wall, so the timings vary by run while the counts are stable.

## Portability

The "Evidence" column says what supports each cell: a lab assertion, a smoke run on this machine that is not a lab assertion, a single run of `mini-configure` and the lab's control commands in the Debian 13 and Alpine 3.22 shell matrix images on 2026-11-28 (not the full bats suite), or a cited source.

| Environment | Behavior that matters to `configure` | Evidence |
|---|---|---|
| POSIX sh | `IFS` is set to space, tab, newline at invocation; a missing or unreadable file given to `.` aborts a non-interactive shell; exit statuses 127 (not found) and 126 (not executable) | POSIX.1-2024 XCU 2.5.3, 2.15 (dot), 2.8.2 |
| macOS bash 3.2 (`/bin/sh`) | `mini-configure` and all 37 tests pass; the `set -o` probe finds `posix` and enters POSIX mode | lab run 2026-11-28 |
| current bash (5.3.15) | `mini-configure` runs and the preamble line reads `ifs_ok=yes lc_all=C reexeced=no cdpath=unset split=2` | smoke run here, not a lab assertion |
| zsh, native | Does not split unquoted parameters, so without the preamble `set -- $x` yields 1 field; `emulate sh` in the preamble restores splitting (2 fields) | lab control test and preamble test; smoke run here; same result in the Debian and Alpine images; autoconf.texi "Shellology" says that by default zsh "is not compatible with the Bourne shell: you must execute `emulate sh`" |
| zsh `--emulate sh` | Splits unquoted expansions (2 fields) | lab control test; smoke run here |
| dash | `mini-configure` runs; its `test` builtin rejects `==` (`test: a: unexpected operator`, status 2) | smoke run here; Debian and Alpine images; checked with `dash -c 'test a == a'` in the Debian image (dash 0.5.12) |
| ksh93 | macOS `/bin/ksh` (ksh93u+ 2012-08-01) and Debian ksh93u+m run `mini-configure` with the same preamble line; Autoconf 2.72.90 dropped `${1+"$@"}` because of a bug in AIX 7.2 ksh93 | smoke run here; Debian image; autoconf NEWS, 2.72.90 |
| mksh | `mini-configure` runs with the preamble line `ifs_ok=yes lc_all=C reexeced=no cdpath=unset split=2`, and an `IFS` from the environment is reset at startup | Debian and Alpine images; lab assertion |
| yash | the same result as mksh | Alpine image (the Debian image has no yash); lab assertion |
| posh | inherits `IFS` from the environment instead of resetting it, which the preamble's `IFS=" $as_tab$as_nl"` repairs (`ifs_ok=yes` in `config.log` when started with `IFS=:` in the environment); lab control asserts `inherited` for posh and `reset` for all other families | measured in the shell matrix (Debian image, posh 0.14.1); lab assertion |
| BusyBox ash | the same result as mksh; the Autoconf 2.72 NEWS lists "the BusyBox shell and utilities" among improved compatibility targets | Alpine `sh` and Debian `busybox sh`; autoconf NEWS, 2.72; lab assertion |
| GNU, BSD and macOS, BusyBox sed | `&` in a `sed` replacement means the matched text, so naive substitution of a value containing `&` corrupts it; the awk table in `config.status` does not | lab control test (`s\|@EXTRA@\|x&y\|` gives `x@EXTRA@y`); the same output from GNU `sed` and BusyBox `sed` in the Debian image and from macOS `/usr/bin/sed` |
| awk implementations | `config.status` needs `awk` and uses only `split`, `substr`, `length`, and `in`; Autoconf 2.72.90 added BusyBox awk to `AC_PROG_AWK` | autoconf NEWS, 2.72.90; `mini-configure`'s `config.status` ran under mawk 1.3.4 (Debian default), BusyBox awk (Alpine default), and the macOS one true awk |

## Worked example

The lab is [lab](../labs/18-autoconf-and-configure/).
It does not need Autoconf installed: `mini-configure` is a hand-written miniature of the structure of a generated script (shell normalization, `CONFIG_SHELL` re-exec, option parsing with `eval` guards, precious variables and cache, compile/link/run probes, `config.log`, and a `config.status` with an `awk` substitution engine), and `mini-configure.bats` has 37 tests that pin each mechanism.
Fixtures `src/Makefile.in` and `src/config.h.in` are the templates, and `fake-cc` is a compiler whose output cannot run.

A simplified excerpt of the cache and probe core:

```sh
if test -r "$cache_file"; then
  if test /dev/null != "$cache_file" && test -f "$cache_file"; then
    case $cache_file in
      /*) . "$cache_file" ;;
      *) . "./$cache_file" ;;
    esac
  fi
else
  : >"$cache_file"
fi

ac_check() { # DESCRIPTION CACHE-VAR COMMAND [ARG...]  (like AC_CACHE_CHECK)
  ac_desc=$1 ac_cvar=$2
  shift 2
  printf '%s' "checking for $ac_desc... " >&6
  if eval "test \${$ac_cvar+y}"; then
    printf '%s' '(cached) ' >&6
  else
    "$@"
  fi
  eval "ac_res=\$$ac_cvar"
  printf '%s\n' "$ac_res" >&6
}

try_header() { # HEADER VAR
  ac_src <<EOF
#include <$1>
int main(void) { return 0; }
EOF
  ac_try "$CC $CFLAGS -c conftest.c" && test -s conftest.o
  ac_yes_no "$2" $?
  ac_clean
}
```

A simplified excerpt of two of the tests:

```bash
@test "a stale cache entry is trusted over the real system" {
  printf "ac_cv_header_stdio_h='no'\n" >config.cache
  configure -C
  [ "$status" -eq 0 ]
  case $output in
    *"checking for stdio.h... (cached) no"*) ;;
    *) false ;;
  esac
  grep -Fx -- '/* #undef HAVE_STDIO_H */' config.h
}

@test "the cache file is read from the current directory, never searched for in PATH" {
  mkdir "$BATS_TEST_TMPDIR/decoy"
  printf 'ac_cv_header_stdio_h=decoy\n' >"$BATS_TEST_TMPDIR/decoy/cache.sh"
  printf 'ac_cv_header_stdio_h=real\n' >cache.sh
  run_lab_env "PATH=$BATS_TEST_TMPDIR/decoy:$PATH" -- "$DIST/mini-configure" --cache-file=cache.sh
  [ "$status" -eq 0 ]
  case $output in
    *"checking for stdio.h... (cached) real"*) ;;
    *) false ;;
  esac
}
```

Output captured on 2026-11-28 from `sh mini-configure --srcdir=SRC -C --prefix=/opt/lab 'EXTRA=x&y'` run twice in an empty build directory (macOS, `sh` is bash 3.2.57):

```text
checking for the C compiler... cc
checking whether the C compiler works... yes
checking whether we are cross compiling... no
checking for stdio.h... yes
checking for mini_no_such_header.h... no
checking for printf... yes
checking for mini_no_such_func... no
checking for size of int... 4
mini-configure: creating ./config.status
config.status: creating Makefile
config.status: creating config.h
```

The second run, which reuses `config.cache`:

```text
checking for the C compiler... cc
checking whether the C compiler works... yes
checking whether we are cross compiling... no
checking for stdio.h... (cached) yes
checking for mini_no_such_header.h... (cached) no
checking for printf... (cached) yes
checking for mini_no_such_func... (cached) no
checking for size of int... (cached) 4
mini-configure: creating ./config.status
config.status: Makefile is unchanged
config.status: config.h is unchanged
```

The generated `Makefile` shows the substitution engine at work: `EXTRA = x&y` survives the `&`, `bindir = ${exec_prefix}/bin` stays a make reference, and `UNKNOWN = @NOT_A_SUBST@` is untouched.
The generated `config.h` has `#define HAVE_STDIO_H 1`, `/* #undef HAVE_MINI_NO_SUCH_HEADER_H */`, `#define HAVE_PRINTF 1`, `/* #undef HAVE_MINI_NO_SUCH_FUNC */`, and `#define SIZEOF_INT 4`.
A failing probe leaves this in `config.log`:

```text
mini-configure: checking for mini_no_such_header.h
mini-configure: cc  -c conftest.c
conftest.c:1:10: fatal error: 'mini_no_such_header.h' file not found
    1 | #include <mini_no_such_header.h>
      |          ^~~~~~~~~~~~~~~~~~~~~~~
1 error generated.
mini-configure: $? = 1
mini-configure: failed program was:
| #include <mini_no_such_header.h>
| int main(void) { return 0; }
mini-configure: result: no
```

The compiler diagnostic lines depend on the compiler; the lab asserts only the `failed program was:` block and the `| ` prefixes.

## Pitfalls

> [!warning] A stale or shared cache answers for a machine that no longer exists
> Trigger: `./configure -C` after installing a library, upgrading the compiler, or copying a build tree.
> Symptom: `checking for X... (cached) no` for something that is now present, or a later link failure; the lab's "stale cache entry is trusted" test shows `(cached) no` winning over a header that exists.
> Fix: delete `config.cache` (the manual says a cache file is not useful on other systems and that distributing one per system type "is wrong") and reconfigure without `-C` when the environment changed; the precious-variable check catches changed `CC` and `CFLAGS`, not changed system contents (autoconf.texi, "Cache Files").

> [!warning] A run-a-program test breaks cross builds
> Trigger: `AC_RUN_IFELSE` or a macro that uses it, with `--host` different from `--build`.
> Symptom: `configure: error: cannot run test program while cross compiling`, or exit 77 with `cannot run C compiled programs` when only `--host` is given.
> Fix: pass a non-empty fourth argument with a pessimistic default, wrap the test in `AC_CACHE_CHECK` so a user can preset the `ac_cv_` variable (the lab's cross test with `ac_cv_sizeof_int=4`), or compute the value at compile time with `AC_COMPUTE_INT` (autoconf.texi, "Checking Runtime Behavior").

> [!warning] Unquoted macro arguments silently change what is generated
> Trigger: `AC_INIT ([x], [1])` with a space before the parenthesis, or an argument that contains a comma, a parenthesis, or another macro name and is not wrapped in `[` and `]`.
> Symptom: a shell syntax error in the generated `configure`, or "entire blocks of the configure script not getting executed", as the 2.70 NEWS warns, because many macros became pickier about quotation in that release.
> Fix: quote every argument, follow the "M4 Quotation" chapter's rules, and rerun `autoconf` with warnings on (`-Wall`); `autoupdate` cannot repair quotation (autoconf NEWS, 2.70).

> [!warning] A prerequisite macro used inside a shell `if`
> Trigger: calling `AC_PROG_CC` or another `AC_REQUIRE`-using macro from an `if test ...` written in `configure.ac`.
> Symptom: the prerequisite is expanded once, before the `if`, or its output variable is unset on the branch that skipped it, so a `Makefile` variable is empty only on some systems.
> Fix: use `AS_IF` and `AS_CASE`, call macros that set result variables explicitly, and avoid `AC_REQUIRE` outside `AC_DEFUN`; the 2.70 NEWS lists "Autoconf macros that use AC_REQUIRE are not safe to use in shell control-flow constructs that appear outside of macros defined by AC_DEFUN" (autoconf NEWS, 2.70).

> [!warning] Bashisms in `configure.ac` pass straight through
> Trigger: `if [[ $host_os == linux* ]]`, `test a == b`, `$(( ))` with arrays, or `local` in a fragment.
> Symptom: the generated `configure` is syntactically fine for the maintainer's bash and breaks on a dash `/bin/sh` with `test: a: unexpected operator` and status 2 (reproduced here with `dash -c 'test a == a'`).
> Fix: write the fragment in POSIX `sh`, using `=` and `case`, and run the generated script under `dash` and `bash --posix` in CI; the macro processor does not check shell portability because it treats code as text (autoconf.texi, "The Autoconf Language").

> [!warning] `-Werror` in the configure-time flags
> Trigger: `CFLAGS='-Wall -Werror' ./configure`.
> Symptom: checks report `no` because an incidental warning (such as the Clang builtin-redeclaration warning on `strlcpy`) fails the probe, producing a wrongly stripped feature.
> Fix: configure with plain flags and add `-Werror` at `make` time; the 2.70 NEWS states that "Running configure tests with warnings promoted to errors is not supported" (autoconf NEWS, 2.70).

> [!warning] A regenerated or stale `configure` disagrees with `configure.ac`
> Trigger: editing `configure.ac` or upgrading Autoconf or Automake without regenerating, or checking in a generated `configure` produced by a different version.
> Symptom: new `AC_*` calls have no effect, the `Makefile` rule that reruns `autoconf` fails because the tool is missing, or macros behave differently across versions (2.70 changed `AC_REQUIRE` use and added `config.sub` dependencies).
> Fix: run `autoreconf --install --force` (`-fi`) in CI and fail if the checked-in generated files change; the 2.70 NEWS also notes that `autoreconf --install` adds `config.sub`, `config.guess`, and `install-sh` when macros need them (autoconf NEWS, 2.70).

> [!warning] The release tarball is not the repository
> Trigger: building from a release tarball whose generated files and M4 macros you did not compare with the tagged source.
> Symptom: the xz backdoor (CVE-2024-3094, published 2024-03-29, CVSS base score 10.0 in NVD): one part existed "solely in the distributed tarballs", in `m4/build-to-host.m4`, a line that was not in the upstream source of `build-to-host`, "nor is build-to-host used by xz in git", and it injected an obfuscated script to be executed at the end of `configure` (oss-security post of 2024-03-29; NVD CVE-2024-3094).
> Fix: build from a verified checkout where you can, diff `make dist` output against the tag, treat tarball-only `.m4` and generated files as untrusted input, and note that rerunning `autoreconf` from the tarball's own `m4/` directory would still pick up a poisoned macro; see [[xz-Utils-Backdoor]].

> [!warning] `configure`'s shell and `make`'s shell are different shells
> Trigger: a hand-written `Makefile` with `SHELL = /bin/sh` next to a `configure` that found a better shell, or recipes that rely on bash.
> Symptom: the same command behaves differently in `configure` and in a recipe, and on Solaris 10 `/bin/sh` is not POSIX.
> Fix: set `SHELL = @SHELL@` so both use one shell, as the manual recommends, and do not rely on `make` exporting `SHELL` (autoconf.texi, "The Make Macro SHELL"); see [[ONESHELL-and-SHELLFLAGS]].

## Security and robustness

- `configure` is arbitrary code: it compiles and runs programs, sources `config.site` and the cache with `.`, and the xz tarball shows that its inputs can differ from the repository.
  Never run an unreviewed `configure` as root, and run builds as an unprivileged user in a throwaway directory.
- The files `configure` sources are code, not data: `$CONFIG_SITE`, `$prefix/share/config.site`, `$prefix/etc/config.site`, and `config.cache`.
  A writable `config.site` directory or a poisoned cache is command execution at build time.
- Option names reach `eval enable_NAME=...`, which is why the generated script rejects any name outside `[-+._alnum]` before the `eval`; the lab test "a feature name with a shell metacharacter is rejected before it reaches eval" shows `--enable-x;touch injected` creating nothing.
- The preamble removes inherited hazards: `CDPATH` (which makes `cd` print and change paths), `BASH_ENV` and `ENV` (which run code at shell startup), a hostile `IFS`, and locale-dependent output; `m4sh` creates scratch space with `mktemp -d` under `umask 077`, falling back to `mkdir` under `umask 077`, rather than using a predictable file (autoconf `lib/m4sugar/m4sh.m4`, `AS_TMPDIR`).
- Test programs run in the build directory under fixed names (`conftest.c`, `conftest`), so a shared writable build directory is an attack surface; use a private build directory.
- Robustness rule for your own macros: keep output deterministic, quote every argument, give every run test a cross-compiling default, and never write results outside the build directory.

## The principal's view

Autoconf is the right default when the package must build on many unknown Unix-like systems from a plain tarball, or when downstream distributions expect `./configure && make && make install` with `--prefix`, `--host`, `DESTDIR`, and `config.site` behaving as documented.
That contract is worth more than the tool's elegance, and a packager can drive any Autoconf project the same way.

The trade-offs are real: two languages in one file (M4 and `sh`), a slow serial probe phase that forks a compiler per check, generated files that are easy to leave stale, and a trust problem when the tarball differs from the repository.
For a new C or C++ project that targets a few modern platforms, choose Meson or CMake and spend the effort on tests; see [[Meson-Build-System-and-WrapDB]].
For a project in another language, `configure` has little to probe and a plain `Makefile` or the language's own build tool is simpler.

If you inherit an Autoconf tree, the decisions that pay off are: regenerate in CI and fail on drift, prefer feature checks that compile or link over platform names, remove every `AC_RUN_IFELSE` that lacks a cross default, keep `configure.ac` in POSIX `sh`, and compare release tarballs with tags before shipping.
The things not worth fighting are the size of the generated script and its odd constructs: they are portability insurance, and nobody is meant to read or edit the output.

## Interview questions

> [!question] L5: What files does `./configure` create, and which of them does `make` read?
>
> > [!success]- Answer
> > `configure` writes `config.log`, `config.status`, optionally `config.cache`, and then runs `config.status` to create `Makefile`, `config.h`, and any other configured outputs.
> > `make` reads the `Makefile` and, through `#include "config.h"`, the compiled sources read `config.h`.
> > `config.log` is for humans and `config.status` is what `make` re-runs to refresh outputs.
> >
> > Follow-up: Which file do you open first when a check says `no` and why?

> [!question] L5: A check reports `no` for a header that exists. Where do you look?
>
> > [!success]- Answer
> > Open `config.log` and find the `configure:LINE: checking for X` entry.
> > It shows the exact compiler command, its diagnostics, `$? = N`, and the `failed program was:` block with each line prefixed by `| `.
> > Usual causes are a missing prerequisite header in the test, a `-Werror` in `CFLAGS`, or a `(cached) no` from an old `config.cache`.
> >
> > Follow-up: What changes if the compiler is a cross compiler?

> [!question] L5: Predict the output. `printf "ac_cv_header_stdio_h='no'\n" >config.cache` then `./configure -C`.
>
> > [!success]- Answer
> > The line for that check reads `checking for stdio.h... (cached) no`, and no `-c conftest.c` compile for it appears in `config.log`.
> > The generated `config.h` then contains `/* #undef HAVE_STDIO_H */`.
> > A cache file is trusted completely, which is why stale caches are dangerous.
> >
> > Follow-up: Why is `CFLAGS` different from `ac_cv_header_stdio_h` in this respect?

> [!question] L6: Why does the script source the cache as `. "./$cache_file"` instead of `. "$cache_file"`?
>
> > [!success]- Answer
> > The `.` utility searches `PATH` when its operand contains no slash, and the file need not be executable (POSIX.1-2024 XCU 2.15, dot).
> > A bare `config.cache` could therefore load a same-named file from a directory in `PATH`, not the one in the build directory.
> > The `./` prefix forces a path lookup relative to the current directory, which the lab proves with a decoy directory that otherwise wins.
> >
> > Follow-up: What does a non-interactive shell do if the file given to `.` is not found?

> [!question] L6: Debug this `configure.ac` fragment: it works on the maintainer's laptop and fails on a Debian `sh` with `unexpected operator`.
>
> ```
> AC_PROG_CC
> if test "$host_os" == linux-gnu; then
>   AC_DEFINE([ON_LINUX], [1])
> fi
> AC_CHECK_HEADERS([sys/epoll.h])
> ```
>
> > [!success]- Answer
> > The `==` operator is a bashism and is not accepted by dash's `test` builtin (it reports `unexpected operator` and returns 2); POSIX `test` has only `=`.
> > `host_os` is unset unless `AC_CANONICAL_HOST` is called, so the test is also wrong where it does not fail.
> > `AC_DEFINE` with no third description argument gives `autoheader` nothing to put in `config.h.in`, so `autoheader` fails with `missing template: ON_LINUX` (autoconf.texi, "Autoheader Macros"; reproduced with Autoconf 2.73), and a macro with prerequisites should not sit in a raw shell `if`.
> > Rewrite with `AC_CANONICAL_HOST` and `AS_CASE([$host_os], [linux*], [AC_DEFINE([ON_LINUX], [1], [Define on Linux.])])`.
> >
> > Follow-up: How would you catch this class of bug in CI?

> [!question] L6: A cross build fails with `cannot run test program while cross compiling`. What are your options?
>
> > [!success]- Answer
> > The test is an `AC_RUN_IFELSE` with an empty fourth argument, and `configure` refuses to guess.
> > Supply the answer as a preset cache variable (`./configure --host=... ac_cv_sizeof_int=4`), or fix the macro to give a pessimistic default, or replace the run test with a compile-time check such as `AC_COMPUTE_INT`.
> > The preset works because `AC_CACHE_VAL` skips the test when the variable is already set, which the lab shows with no program executed.
> >
> > Follow-up: What does `--host` alone, without `--build`, do?

> [!question] L6: Why is `SHELL = @SHELL@` in `Makefile.in`, and what breaks if you hard-code `/bin/sh`?
>
> > [!success]- Answer
> > `@SHELL@` is the shell `configure` found and tested, so recipes use the same shell as the probes.
> > A hard-coded `/bin/sh` is not POSIX on some systems (the manual names Solaris 10), and POSIX `make` says portable makefiles should neither define nor use `$(SHELL)`, yet many `make` implementations, GNU `make` among them, use it to spawn recipe shells, so defining it helps wherever it is honored (autoconf.texi, "The Make Macro SHELL").
> > `make` implementations also differ on whether `SHELL` is exported to child processes.
> >
> > Follow-up: What does `.ONESHELL` change about this?

> [!question] L7: How does `config.status` substitute a value that contains `&`, `|`, `\`, quotes, or `@` without corrupting it?
>
> > [!success]- Answer
> > It does not use a regex replacement; it generates an `awk` program with an `S["NAME"]="value"` table, after escaping `"` and `\` and splitting long values into 148-character literals.
> > The per-line program splits on `@`, looks each candidate key up in `S`, and rebuilds the line with `substr`, so punctuation in values is never interpreted.
> > A delimiter string `ac_delim`, initially `%!_!# `, separates values while the generator builds the table and is lengthened if any value contains it.
> > The lab's naive `sed` control shows `s|@EXTRA@|x&y|` producing `x@EXTRA@y`, which is exactly what this design avoids.
> >
> > Follow-up: What happens to a token such as `@NOT_A_SUBST@`?

> [!question] L7: Design review: your team wants to commit the generated `configure` to the repository. Argue both sides and decide.
>
> > [!success]- Answer
> > Committing it lets users build without Autoconf and makes the exact script reviewable, but it creates noisy diffs, stale-file bugs, and a place to hide changes (the xz case hid a macro in the tarball, not in the repository).
> > Not committing it forces every consumer to run `autoreconf`, which requires matching Autoconf and Automake versions but guarantees the script matches `configure.ac`.
> > A defensible policy is: do not commit generated files, generate in CI, publish the tarball from CI, and verify that the tarball equals a fresh `make dist` from the tag.
> > Either way, fail CI if `autoreconf -fi` changes any tracked file.
> >
> > Follow-up: How does the answer change for a project that ships to distributions?

> [!question] L7: Explain how `configure` finds a usable shell and why it needs `_as_can_reexec`.
>
> > [!success]- Answer
> > The script first normalizes the current shell, then tests it with `as_required` (functions, positional parameters, nested command substitution, `test -x /`); if that fails it tries `sh`, `bash`, `ksh`, `sh5` under `/bin`, `/usr/bin`, and `PATH`, and `exec`s itself under the first that passes.
> > `exec` replaces the process, so a failure to improve would loop forever without a guard; `_as_can_reexec=no` is exported before the `exec` and checked on entry, then unset so it does not reach subprocesses.
> > If `exec` returns it prints "could not re-execute" and exits 255.
> > The lab's wrapper test shows exactly one re-exec, with `-x` preserved and `reexeced=yes` in the second pass.
> >
> > Follow-up: What does `config.status --recheck` set before it calls `configure` again, and why?

> [!question] L7: When would you choose Meson or CMake over Autoconf for a new project, and what do you give up?
>
> > [!success]- Answer
> > For a new C or C++ project on modern platforms, a declarative build with built-in dependency handling, fast configuration, and no M4 is simpler to maintain and review.
> > You give up the universal `./configure && make && make install` contract on obscure Unix systems, the huge body of existing probes and packager tooling, and drop-in compatibility with distribution scripts that assume Autotools.
> > Stay on Autoconf when you inherit a large tree, must support many legacy targets, or your downstream expects the GNU build interface.
> >
> > Follow-up: What do you do about the probes when you migrate?

## Related

Prerequisites: [[ONESHELL-and-SHELLFLAGS]]

Next: [[Portable-sh-for-configure]]

See also: [[Meson-Build-System-and-WrapDB]], [[Make-Recipe-Execution]], [[Nix-Builders-and-stdenv-Phases]], [[xz-Utils-Backdoor]], [[Special-Built-ins-versus-Utilities]], [[Command-Search-and-PATH]], [[Zsh-Emulation-Modes]], [[Strict-POSIX-Shells-posh-and-yash]]

## Further reading

- GNU Autoconf manual (autoconf.texi): the authoritative description of macros, caching, cross compiling, and portable shell; read "Making configure Scripts" and "Portable Shell Programming".
- Autoconf `lib/m4sugar/m4sh.m4`: the shell-generation layer behind `AS_IF`, the bootstrap block, and the secure temporary directory.
- Autoconf `lib/autoconf/general.m4` and `status.m4`: the cache, precious-variable, and `config.status` substitution code that this note describes.
- Autoconf `NEWS`: version-by-version behavior changes (2.70 quoting and `AC_REQUIRE`, 2.72 C23, the GNU M4 minimum, and the no-Perl and no-M4 guarantees, 2.72.90 awk requirement, 2.73).
- POSIX.1-2024 XCU 2.5.3, 2.8, and 2.15 (dot): the shell facts `configure` relies on (`IFS` initialization, exit statuses, the dot utility).
- oss-security, 2024-03-29, "xz-utils backdoor": the first public analysis of the tarball-only `build-to-host.m4` injection.
- NVD record for CVE-2024-3094: the canonical identifier, dates, and scoring for the xz compromise.
