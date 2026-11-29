---
type: concept
track: [sde, distinguished]
level:
status: solid
last_reviewed:
sources:
  - "https://pubs.opengroup.org/onlinepubs/9799919799/basedefs/V1_chap07.html"
  - "https://pubs.opengroup.org/onlinepubs/9799919799/basedefs/V1_chap08.html"
  - "https://pubs.opengroup.org/onlinepubs/9799919799/basedefs/V1_chap09.html"
  - "https://pubs.opengroup.org/onlinepubs/9799919799/functions/setlocale.html"
  - "https://pubs.opengroup.org/onlinepubs/9799919799/utilities/locale.html"
  - "https://pubs.opengroup.org/onlinepubs/9799919799/utilities/V3_chap02.html"
  - "https://pubs.opengroup.org/onlinepubs/9799919799/utilities/sort.html"
  - "https://pubs.opengroup.org/onlinepubs/9799919799/utilities/tr.html"
  - "https://pubs.opengroup.org/onlinepubs/9799919799/utilities/awk.html"
  - "https://man7.org/linux/man-pages/man7/locale.7.html"
  - "https://man7.org/linux/man-pages/man3/setlocale.3.html"
  - "https://ftp.gnu.org/gnu/glibc/glibc-2.41.tar.xz"
  - "https://sourceware.org/git/?p=glibc.git;a=blob_plain;f=locale/findlocale.c;hb=refs/tags/glibc-2.41"
  - "https://raw.githubusercontent.com/bminor/glibc/glibc-2.41/locale/setlocale.c"
  - "https://raw.githubusercontent.com/bminor/glibc/glibc-2.41/NEWS"
  - "https://musl.libc.org/releases/musl-1.2.5.tar.gz"
  - "https://wiki.musl-libc.org/functional-differences-from-glibc.html"
  - "https://ftp.gnu.org/gnu/bash/bash-5.3.tar.gz"
  - "https://git.kernel.org/pub/scm/utils/dash/dash.git/snapshot/dash-0.5.12.tar.gz"
  - "https://git.kernel.org/pub/scm/utils/dash/dash.git/snapshot/dash-0.5.13.5.tar.gz"
  - "https://git.kernel.org/pub/scm/utils/dash/dash.git/plain/src/var.c?h=v0.5.13.5"
  - "https://git.kernel.org/pub/scm/utils/dash/dash.git/plain/src/var.c?h=v0.5.13.4"
  - "https://busybox.net/downloads/busybox-1.37.0.tar.bz2"
  - "https://ftp.gnu.org/gnu/coreutils/coreutils-9.9.tar.xz"
  - "https://ftp.gnu.org/gnu/grep/grep-3.12.tar.xz"
  - "https://ftp.gnu.org/gnu/gawk/gawk-5.3.2.tar.xz"
  - "https://ftp.gnu.org/gnu/gettext/gettext-0.26.tar.xz"
  - "https://raw.githubusercontent.com/uutils/coreutils/main/src/uu/sort/src/sort.rs"
  - "https://raw.githubusercontent.com/uutils/coreutils/main/src/uucore/src/lib/features/i18n/collator.rs"
  - "https://wiki.postgresql.org/wiki/Locale_data_changes"
  - "https://peps.python.org/pep-0538/"
  - "https://peps.python.org/pep-0540/"
  - "https://man.openbsd.org/sshd_config"
  - "https://man.openbsd.org/ssh_config"
  - "https://services.nvd.nist.gov/rest/json/cves/2.0?cveId=CVE-2014-0475"
  - "https://git.musl-libc.org/cgit/musl/plain/src/internal/locale_impl.h?h=v1.2.5"
  - "https://raw.githubusercontent.com/bminor/glibc/glibc-2.41/localedata/locales/C"
  - "https://raw.githubusercontent.com/bminor/glibc/glibc-2.41/localedata/locales/tr_TR"
  - "https://raw.githubusercontent.com/bminor/glibc/glibc-2.41/sysdeps/generic/unsecvars.h"
  - "https://raw.githubusercontent.com/coreutils/coreutils/v9.9/NEWS"
  - "https://raw.githubusercontent.com/uutils/coreutils/main/src/uu/sort/Cargo.toml"
---

# Locale and LC_ALL

> [!summary] Claim
> A program learns its language, character encoding, collation order, and number format once, from the first non-empty of `LC_ALL`, the category variable, and `LANG`, so a script whose output must be exact has to pin `LC_ALL` itself instead of inheriting whatever the caller happened to have.

Part of [Regular Expressions and Text Processing](README.md) in [Shell and Unix Engineering](../README.md).

## TL;DR

- Mechanism: a locale-aware program calls `setlocale(LC_ALL, "")` once at startup, and the C library resolves each of six categories (`LC_CTYPE`, `LC_COLLATE`, `LC_MESSAGES`, `LC_MONETARY`, `LC_NUMERIC`, `LC_TIME`) from a non-empty `LC_ALL`, else a non-empty `LC_xxx`, else a non-empty `LANG`, else an implementation default (POSIX.1-2024 XBD 8.2).
- Rule: in a script, `export LC_ALL=C` (or prefix one command with `LC_ALL=C`) for byte-exact, reproducible, fast behavior, and name a UTF-8 locale deliberately when the program must treat bytes as characters.
- Trap: a locale name the system cannot load fails silently, so the program stays in the C locale (glibc, macOS) or is quietly treated as UTF-8 (musl), and the same command then sorts, counts, and prints differently under cron, `ssh`, containers, and your terminal.
- Portability: POSIX requires only `C` and `POSIX`; `C.UTF-8` is not in POSIX, and shells disagree about whether they react to the locale at all (dash up to 0.5.13.4 never calls `setlocale`; bash calls it again on every assignment to `LC_ALL`).
- When not to use it: do not use a locale to get human-correct text semantics (case folding, collation, normalization) from shell tools; use a Unicode library for that, and use `LC_ALL=C` for the machine-facing parts of the pipeline.

## Mental model

```mermaid
flowchart TD
  env["Environment<br/>LC_ALL, LC_xxx, LANG, LANGUAGE"] --> sl["setlocale LC_ALL with empty string<br/>per category: LC_ALL, then LC_xxx, then LANG, then default"]
  sl -->|"name loads"| data["Locale data<br/>glibc: locale-archive, LOCPATH, /usr/lib/locale<br/>macOS: /usr/share/locale<br/>musl: built in, MUSL_LOCPATH"]
  sl -->|"name does not load"| fail["setlocale returns NULL<br/>glibc and macOS: stay in C<br/>musl: accept as UTF-8"]
  data --> ctype["LC_CTYPE<br/>what a character is<br/>classes and case"]
  data --> coll["LC_COLLATE<br/>sort order, ranges<br/>equivalence classes"]
  data --> num["LC_NUMERIC<br/>radix and grouping"]
  data --> msg["LC_MESSAGES, LC_TIME<br/>language and date format"]
  ctype --> tools["grep, sed, awk, sort, tr, wc, cut<br/>and shell patterns"]
  coll --> tools
  num --> tools
  msg --> tools
  fail --> tools
```

The environment is read exactly once per process, by `setlocale(LC_ALL, "")`, which walks the precedence list for each category and either loads the locale data or fails; a failure for any one category makes the whole call return `NULL` and leaves the process in the C locale.
Each category then governs a different family of behavior, and every tool that did not call `setlocale` (or was built without locale support) simply ignores the variables.
The child of a shell inherits only exported variables, so the arrows from the environment to a tool pass through `export`, not through the shell's own variable table.

## How it works

### The six categories and the precedence rule

POSIX.1-2024 XBD 7.1 names six categories and ties each to an environment variable of the same name: `LC_CTYPE` (character classification and case conversion), `LC_COLLATE` (collation order), `LC_MONETARY`, `LC_NUMERIC`, `LC_TIME`, and `LC_MESSAGES`.
`LC_ALL` is not a category; it is the override.
XBD 8.2 gives the rule, "the first condition met below determines the value": a defined, non-null `LC_ALL`; else a defined, non-null `LC_xxx` for that category; else a defined, non-null `LANG`; else "the implementation-defined default locale".
"Defined and is not null" means an empty variable is treated as unset: `LC_ALL= LC_CTYPE=C.UTF-8` selects `C.UTF-8` for `LC_CTYPE` (the lab asserts this against the C library, not only against a model of the rule).

A value of `C` or `POSIX` selects the POSIX locale (XBD 7.2).
A value starting with `/` is "the pathname of a file that was created in the output format used by the localedef utility" (XBD 8.2).
Any other value is `language[_territory][.codeset][@modifier]`, and "if the locale value is not recognized by the implementation, the behavior is unspecified".
The `@modifier` field is why `LC_COLLATE=De_DE@dict` is a valid example in the standard.

`LANGUAGE` is not a locale variable in that sense.
XBD 8.2 lists it for the `gettext` family: a colon-separated priority list of message languages, examined before `NLSPATH`, overriding the language of the active category "unless the locale name that would be overridden is C or POSIX".
The gettext manual says the same from the other side: `LANGUAGE` "is ignored if the locale is set to C", which is why `LC_ALL=C` also silences `LANGUAGE` (gettext manual, "The LANGUAGE variable"; the XBD 8.2 rule above states the same exception).
GNU `grep` documents the identical special case: `LANGUAGE` overrides the three variables for `LC_MESSAGES` only (grep-3.12 `doc/grep.texi`, "Environment Variables").

The `locale` utility shows the outcome of the rule without calling it from C.
Its output is meant to expose the precedence through a quoting convention (XCU `locale`, STDOUT): a variable set in the environment prints as `NAME=value`, an implied value prints as `NAME="value"`, and `LC_ALL` comes last.
That is the fastest way to see what a process would resolve to, with one caveat measured here.

```sh
LANG=de_DE.UTF-8 LC_COLLATE=C locale
```

On the macOS 27.3 lab host this printed `LANG="de_DE.UTF-8"`, `LC_COLLATE="C"`, `LC_CTYPE`, `LC_MESSAGES`, `LC_MONETARY`, `LC_NUMERIC`, and `LC_TIME` all `"de_DE.UTF-8"`, then `LC_ALL=`.
macOS quotes every value, including the ones set in the environment, so the quoting convention is not reliable across systems; trust the values, not the quotes.

### One call: `setlocale(LC_ALL, "")`

A C program starts in the POSIX locale: "For C-language programs, the POSIX locale shall be the default locale when the setlocale() function is not called" (XBD 7.2).
The environment variables do nothing until a program asks for them; the glibc manual says so directly: "these variables do not automatically control the locale used by the library functions, because ISO C says that all programs start by default in the standard `C` locale" (glibc-2.41 `manual/locale.texi`, "How Programs Set the Locale").
Every utility that honors the locale therefore begins with that call: GNU `sort` has `locale_ok = !! setlocale (LC_ALL, "");` as one of the first statements of `main` (coreutils-9.9 `src/sort.c`), BusyBox calls it in `lbb_prepare` when built with `LOCALE_SUPPORT` (busybox-1.37.0 `libbb/appletlib.c`), and bash calls it in `set_default_locale` (bash-5.3 `locale.c`).

The call is all-or-nothing.
XSH `setlocale` says that for `setlocale(LC_ALL, "")` the function "shall first verify that the values of all the environment variables it needs according to the precedence rules ... indicate supported locales", and that if any non-null value names an unsupported locale it "shall return a null pointer and the global locale shall not be changed".
So `LANG=en_US.UTF-8 LC_COLLATE=en_GB.UTF-8` on a machine that has only the first makes the whole program run in C, including `LC_CTYPE`, and the only evidence is a return value that most programs never check.
The lab shows it: `LC_CTYPE=C.UTF-8 LC_COLLATE=zz_ZZ.UTF-8` leaves `MB_CUR_MAX` at 1 on glibc and macOS.

glibc implements the lookup in two files.
`setlocale` in `locale/setlocale.c` reads `LOCPATH` with `getenv`, splits a composite `CATEGORY=VALUE;...` name for `LC_ALL`, and calls `_nl_find_locale` for each category.
`_nl_find_locale` in `locale/findlocale.c` is the precedence rule in code: for an empty name it tries `getenv ("LC_ALL")`, then the category's variable, then `getenv ("LANG")`, then `_nl_C_name`; it returns the built-in data for `"C"` and `"POSIX"` without touching the disk; it rejects names that fail `valid_locale_name`; and otherwise it tries the compiled locale archive first (only when `LOCPATH` is unset), then an alias expansion, then the default directory, stripping the codeset, then normalizing it, then dropping the territory, then the modifier.
The Linux `locale(7)` page gives the resulting search order for `en_GB.UTF-8`: `en_GB.UTF-8`, `en_GB.utf8`, `en_GB`, `en.UTF-8`, `en.utf8`, `en`, under `/usr/lib/locale`, with `/usr/lib/locale/locale-archive` as the usual archive; if `LOCPATH` is set, "any available locale archives are not used".

musl takes the opposite design.
`__get_locale` in musl-1.2.5 `src/locale/locale_map.c` applies the same three-variable order but defaults to `"C.UTF-8"` when nothing is set (only `LC_CTYPE` gets UTF-8 data from that default; in the shell matrix's Alpine image a probe with an empty environment reports `ctype=C.UTF-8` and `collate=C`), forbids a leading dot or any slash in the name, and treats `C`, `POSIX`, and `C.UTF-8` as built in.
For any other name it searches only the directories in `MUSL_LOCPATH` (there is no default path, "FIXME: add a default path?"), and if no file is found it still creates a locale object that carries the name and the C.UTF-8 data, with the comment that this is "for the sake of being able to do message translations at the application level".
The comment above the final return says "For LC_CTYPE, never return a null pointer unless the requested name was C or POSIX".
The consequences are measurable and the lab asserts them: on musl `LC_ALL=zz_ZZ.UTF-8` succeeds and behaves as UTF-8, where on glibc and macOS it fails and stays in C.
Beyond that, musl's locale model is thin: `strcoll` is `return strcmp(l, r);` (`src/locale/strcoll.c`), `localeconv` returns one constant table with `decimal_point = "."` (`src/locale/localeconv.c`), and `MB_CUR_MAX` is `(CURRENT_UTF8 ? 4 : 1)` (`src/internal/locale_impl.h`).
The musl wiki ("Functional differences from glibc") records the rationale: since 1.1.11 the plain C locale treats bytes 0x80 to 0xff as abstract single-byte characters, after "as of Spring 2013, the Austin Group ... resolved to require in future versions of the standard that the C locale be '8 bit clear'", and every other locale is UTF-8.

macOS keeps one directory per locale under `/usr/share/locale`.
On the 27.3 host used for the lab, `locale -a` lists 288 locales, 84 of them UTF-8; `C.UTF-8` exists and contains only `LC_CTYPE`, and `en_US.UTF-8/LC_CTYPE` is a symlink to `../C.UTF-8/LC_CTYPE`.

### What each category changes

| Category | Changes | Consumers (examples) |
|---|---|---|
| `LC_CTYPE` | Where one character ends, `[:alpha:]` and the other classes, case mapping, `MB_CUR_MAX` | `grep` and `sed` `.`, `tr [:upper:]`, `wc -m`, `cut -c`, `${#v}`, shell `?` patterns |
| `LC_COLLATE` | Order of strings, meaning of `[a-z]`, `[=a=]`, multi-character collating elements, order of glob results | `sort`, `ls`, `comm`, `join`, glob expansion, `grep` ranges |
| `LC_NUMERIC` | Radix character and thousands grouping | `printf`, `sort -n`, `awk`, `seq`, `numfmt` |
| `LC_TIME` | Month and day names, date formats | `date`, `ls -l`, `strftime` |
| `LC_MESSAGES` | Language of diagnostics, the yes and no patterns | every tool's error text, `LANGUAGE` |
| `LC_MONETARY` | Currency symbols and grouping | `strfmon`; rarely visible in shell work |

XBD 8.2 states the first two precisely.
`LC_CTYPE` "determines the interpretation of sequences of bytes of text data as characters (for example, single as opposed to multi-byte characters), the classification of characters (for example, alpha, digit, graph), and the behavior of character classes".
`LC_COLLATE` "determines collation information for regular expressions and sorting, including equivalence classes and multi-character collating elements".

Two consequences of the collation row matter more than the others.
First, range expressions: XBD 9.3.5 says "In the POSIX locale, a range expression represents the set of collating elements that fall between two elements in the collation sequence, inclusive."
It continues: "In other locales, a range expression has unspecified behavior: strictly conforming applications shall not rely on whether the range expression is valid, or on the set of collating elements matched."
`[a-z]` is therefore portable only in the C locale, and `[[:lower:]]` is the portable spelling of "a lowercase letter" because the twelve classes must exist in every locale.
`tr` has the same restriction in its own text: "In locales other than the POSIX locale, this construct has unspecified behavior" for `c-c`.
Second, ordering and uniqueness: XCU `sort` says that when the collating sequence is not total, lines that collate equally are compared "byte-by-byte using the collating sequence for the POSIX locale", and GNU `sort -u` disables that last-resort comparison, so two byte-different lines that collate equal in some locale are one line to `sort -u` (coreutils-9.9 `doc/coreutils.texi`, "sort invocation").
The same rule covers pathname expansion: XCU 2.14.3 sorts the expansion "according to the collating sequence in effect in the current locale", with the same byte-by-byte tie-break.

### The shell itself

The shell is a locale-aware program with its own rules.
XCU 2.5.3 gives `LC_COLLATE` to the shell for "the behavior of range expressions, equivalence classes, and multi-character collating elements within pattern matching", and `LC_CTYPE` for "the interpretation of sequences of bytes of text data as characters ... and the behavior of character classes within pattern matching".
It also adds a rule that explains a bash behavior below: "Changing the value of LC_CTYPE after the shell has started shall not affect the lexical processing of shell commands in the current shell execution environment or its subshells."
A new shell, whether through a script's `#!` line or `exec sh`, does see the change.
XCU 2.14 adds the warning that matters for file names: matching a string that contains bytes that "do not form part of a valid character" is unspecified, so "portable applications need to ensure that the current locale is the C or POSIX locale when performing pattern matching (or expansion) on arbitrary pathnames".
XCU 2.6.5 pins one locale-independent fact for field splitting: `<space>`, `<tab>`, and `<newline>` in `IFS` are IFS white space "regardless of whether they are white-space characters in any relevant locale", while for other white space it is unspecified whether the character is judged when it is assigned or when splitting happens, "(The locale might have changed between those events.)"

bash wires the variables directly to `setlocale`.
In `variables.c` (bash-5.3) the table of special variables maps `LANG`, `LC_ALL`, `LC_COLLATE`, `LC_CTYPE`, `LC_MESSAGES`, `LC_NUMERIC`, and `LC_TIME` to `sv_locale`, which calls `set_lang` for `LANG` and `set_locale_var` for the rest.
`set_locale_var` in `locale.c` does three things worth knowing.
Assigning `LC_ALL` calls `setlocale (LC_ALL, lc_all)`, refreshes the cached `locale_mb_cur_max` and `locale_utf8locale`, and on failure emits only a warning, `setlocale: LC_ALL: cannot change locale (NAME)`, through `internal_warning`.
Assigning `LC_CTYPE`, `LC_COLLATE`, `LC_MESSAGES`, `LC_NUMERIC`, or `LC_TIME` calls `setlocale` for that category only `if (lc_all == 0 || *lc_all == '\0')`, so a script that inherited a non-empty `LC_ALL` cannot change its own `LC_CTYPE` by assignment: the precedence rule applies inside the shell too.
`get_locale_var` is the rule from XBD 8.2 written as three `if` statements over `lc_all`, the named variable, and `lang`.
In POSIX mode a failed locale assignment also sets the exit status (`sv_locale`: `if (r == 0 && posixly_correct) set_exit_status (EXECUTION_FAILURE);`).
The lab shows the result with a two-byte string: bash 3.2.57 and 5.3.15 count 1 under `LC_ALL=C.UTF-8`, 2 after the script assigns `LC_ALL=C`, and 1 again after it assigns `LC_ALL=C.UTF-8`.

bash 5.0 changed the meaning of ranges in its own patterns.
`CHANGES` records, in the section for bash-5.0-beta, "The `globasciiranges' option is now enabled by default; it can be set to off by default at configuration time."
In `lib/glob/smatch.c`, `charcmp` returns `c1 - c2` when `glob_asciirange` is set and otherwise calls `strcoll`, so since 5.0 `[a-z]` in a `case` pattern, a glob, or `[[ x == [a-z] ]]` compares code points whatever `LC_COLLATE` says, while `grep '[a-z]'` and a regex used with `=~` still follow the locale.
The manual states the old and new behavior: with the option off, `[a-dx-z]` "might be equivalent to `[aBbCcDdxYyZz]`".

dash is the instructive exception.
The dash-0.5.12 source (the version the matrix runs as Debian's `sh`) has no call to `setlocale` anywhere in `src/*.c`, so the shell always runs in the C locale: `${#v}` counts bytes and `?` matches one byte whatever the environment says, though children still inherit the variables.
dash-0.5.13.5 changed that.
`src/var.c` now registers `LC_ALL`, `LC_COLLATE`, `LC_CTYPE`, `LC_NUMERIC`, and `LANG` in `varinit[]` with a `changelocale` hook that calls `putenv` and `setlocale(LC_ALL, nullstr)`, and `src/expand.c` gained `mbrlen`, `mbrtowc`, and a `CTLMBCHAR` marker for multibyte characters.
The tarballs for 0.5.13, 0.5.13.1, 0.5.13.2, 0.5.13.3, and 0.5.13.4 contain no `setlocale` in `var.c`, so the first release with it among those checked is 0.5.13.5.
A Homebrew dash-shell 0.5.13.5 on the lab host measures `len=1` for a two-byte string under `LC_ALL=C.UTF-8`; dash 0.5.12 (Debian 0.5.12-12 in the shell matrix's Debian image), which never leaves the C locale, measured `len=2 q=nomatch` at all three stages of the shell probe.
Only five variables are hooked, so `LC_MESSAGES` and `LC_TIME` assigned inside a dash 0.5.13.5 script do not reach the shell's own library calls.

BusyBox ash hooks its own variables similarly: `change_lc_all` and `change_lc_ctype` in `shell/ash.c` call `setlocale` on assignment and ignore an empty value.
BusyBox's Unicode layer reads the environment itself: `init_unicode` in `libbb/unicode.c` takes `getenv("LC_ALL")`, then `LC_CTYPE`, then `LANG`, and `reinit_unicode` sets only `LC_CTYPE`, with the comment that "internationalized LC_NUMERIC and LC_TIME are more PITA than benefit (for one, some utilities have hard time with comma used as a fractional separator)".
Both are conditional on build options: `LOCALE_SUPPORT` defaults to `n` and `UNICODE_SUPPORT` defaults to `y` in `libbb/Config.src`.
The matrix measured BusyBox 1.37.0 ash counting characters in both images unless `LC_ALL=C`, and Alpine's mksh R59 counting bytes until `set -U`.
Two builds of the same versions diverge further, measured with the shell probe in the shell matrix images: Debian's BusyBox 1.37.0 (package 1:1.37.0-6+b9, as of 2026-11) reports `${#s}` as 1 under `C.UTF-8`, yet its `?` pattern does not match the two-byte character (`len=1 q=nomatch`), where Alpine's BusyBox reports `len=1 q=match`; and Debian's mksh R59 2025/04/26 follows the locale at startup and on assignment (1, 2, 1), where Alpine's mksh R59 2020/10/31 stays bytewise (2, 2, 2) until `set -U`.
yash 2.58.1 on Alpine reports one character at all three stages (1, 1, 1, also with `-o posix`), so assigning `LC_ALL=C` inside the script did not change how it counts or matches `s`.

### Utilities

Each utility reads the locale at its own `setlocale` call and uses different categories, so the same environment means different things to different tools.

GNU `grep` takes the locale as its most important input.
grep-3.12 `doc/grep.texi` says the `LC_CTYPE` locale decides "whether text is encoded in UTF-8, ASCII, or some other encoding", that in the C locale "every character is encoded as a single byte and every byte is a valid character", and that "Regardless of locale, the 103 characters in the POSIX Portable Character Set ... are always encoded as a single byte".
In a UTF-8 locale, bytes that are not valid UTF-8 are encoding errors, and "the presence of null characters in input or of encoding errors in output causes GNU grep to treat the file as binary and suppress details about matches", which is why `LC_ALL=C` or `-a` is the standard workaround.
On performance the manual says "setting `LC_ALL` to a single-byte locale can help performance considerably."
It adds that "Setting `LC_ALL='C'` can be particularly efficient, as grep is tuned for that locale."
The full engine consequences (`dfasupported`, `-P`, `-i`) belong to [[grep-in-Depth]].

`sort`, `join`, and `comm` must agree.
The coreutils manual says "The sort and join commands should use consistent locales and options if the output of sort is fed to join" and recommends `LC_ALL=C sort -k 1b,1 file | LC_ALL=C join ...`; `comm` requires input "sorted using the collating sequence specified by the LC_COLLATE locale".
Its `sort` footnote explains why to set `LC_ALL` and not `LC_COLLATE`: setting only `LC_COLLATE` "is ineffective if LC_ALL is also set", and "has undefined behavior if LC_CTYPE (or LANG, if LC_CTYPE is unset) is set to an incompatible value", for example `LC_CTYPE=ja_JP.PCK` with `LC_COLLATE=en_US.UTF-8`.
POSIX says the same about the incompatible-codeset case in XBD 7.1.
Inside GNU `sort`, `hard_LC_COLLATE = hard_locale (LC_COLLATE)` selects the byte-comparison fast path for C and POSIX; a measured consequence is in the numbers below.
BusyBox 1.37.0 `sort` and `ls` call `strcoll` only `#if ENABLE_LOCALE_SUPPORT` and `strcmp` otherwise (`coreutils/sort.c`, `coreutils/ls.c`).
uutils `sort` on the main branch (as of 2026-11) uses ICU collation through `uucore::i18n::collator` when built with the `i18n-collator` feature, which is in its default feature set.
`sort` calls `init_locale_collation` from `src/uu/sort/src/sort.rs`; the function in `src/uucore/src/lib/features/i18n/collator.rs` returns false, and so keeps byte comparison, unless the locale encoding is UTF-8 and the locale is not C or POSIX, so `C.UTF-8` still compares bytes.

`tr` is the byte tool that borrows locale syntax.
The coreutils manual says "GNU tr fully supports only safe single-byte locales, where each possible input byte represents a single character", so `tr 'a-z' 'A-Z'` cannot upper-case a multibyte letter, and it recommends `LC_ALL=C tr` to avoid ambiguity.
macOS `tr` is multibyte-aware: on the lab host `printf 'a\303\251z\n' | LC_ALL=C.UTF-8 tr '[:lower:]' '[:upper:]'` upper-cases the e with an acute accent (U+00E9 to U+00C9) and `LC_ALL=C` does not.

`awk` splits the numeric rule from the rest.
POSIX XCU `awk`: "Regardless of locale, the period character ... is the decimal-point character recognized in processing awk programs (including assignments in command line arguments)", while input conversion and output formatting use the `LC_NUMERIC` radix.
gawk 5.3.2 deviates on purpose: `main.c` forces `setlocale(LC_NUMERIC, "C")` before parsing the program and, unless `--use-lc-numeric` or POSIX mode is given, keeps the period for input and output; its manual says users "complained about this behavior, because their data used a period", so "the default behavior was restored to use a period".
The one true awk 20200816 that macOS ships follows the locale: under `LC_ALL=de_DE.UTF-8` it printed `3,14 0,5` for `printf "%.2f %s\n", 3.14159, 0.5` and `5,5` for `echo 4,5 | awk '{print $1+1}'`, where `gawk` printed `3.14 0.5` and `5`, and `POSIXLY_CORRECT=1 gawk` printed `5,5`.
Which awk a script meets is covered in [[awk-Implementations]].

Many GNU commands accept either radix.
coreutils NEWS for 8.31 says "printf, seq, sleep, tail, and timeout now accept floating point numbers in either the current or the C locale", so under a comma locale `sleep 0,1` and `sleep 0.1` both work; `src/printf.c` parses through `cl_strtold`.
Shell builtins do not: bash 5.3.15's builtin `printf '%.2f' 3.14159` under `LC_ALL=de_DE.UTF-8` on the lab host printed an invalid-number error (translated by `LC_MESSAGES`, so in German there) and `3,00`, because the argument is parsed with the locale's radix (`,`) and `3.14159` is not a number there.

### Where the variables come from, and where they vanish

Nothing in POSIX sets a locale for a process; a login or a supervisor does.
Three paths matter in practice.

- `ssh` forwards locale variables only by configuration.
  `ssh_config` `SendEnv` and `sshd_config` `AcceptEnv` are both opt-in ("The default is not to accept any environment variables"), and the `sshd_config` text adds "Be warned that some environment variables could be used to bypass restricted user environments."
  The macOS host used here ships `SendEnv LANG LC_*` in `/etc/ssh/ssh_config.d/100-macos.conf` and `AcceptEnv LANG LC_*` in `/etc/ssh/sshd_config.d/100-macos.conf`, so a Mac client sends its locale and a Mac server accepts it; whether the server has that locale installed is another matter, which is the classic "Setting locale failed" case.
- Containers and supervisors start with the environment they are given.
  The shell matrix's Debian image sets no `LANG` or `LC_*`, and PEP 538's transcripts show the same for the Fedora and Debian container images of its day, which is why a program that works in a terminal behaves differently in a container.
- Language runtimes may rewrite the locale themselves.
  PEP 538 (Python 3.7) coerces the legacy C locale to a UTF-8 one by setting `LC_CTYPE` in the environment of the interpreter and its children, and skips the coercion entirely when `LC_ALL` is set; PEP 540's UTF-8 mode, which "is disabled by default and enabled by the POSIX locale", changes only Python's own behavior.
  Therefore `LC_ALL=C python3 ...` really runs in the C locale, while `LC_CTYPE=C python3 ...` is silently upgraded and then exports `C.UTF-8` to what it spawns.

### `C`, `C.UTF-8`, and the collation of everything else

The C locale is the only one every system has and the only one whose behavior POSIX specifies in full; XBD 7.2 says "in a conforming POSIX implementation, the POSIX locale and the C locale are identical".
`C.UTF-8` is not in POSIX.
glibc added it in 2.35: NEWS says it "supports full code-point sorting for all valid Unicode code points", has a compromise where "only ASCII-based range expressions are supported for now (see bug 28255)", is "only ~400KiB, with 346KiB coming from LC_CTYPE information", and "is not built into glibc, and must be installed".
Its locale source is explicit that collation is just byte order: `localedata/locales/C` (glibc-2.41) contains `codepoint_collation`, with the comment that it "immediately discards all collation information and causes the locale to use strcmp/wcscmp".
musl has it built in (above), and macOS has it with only `LC_CTYPE`.
That is the reason `C.UTF-8` is the usual answer for "UTF-8 character handling, but deterministic order": on the lab host `sort` gives `A B a b` under both `C` and `C.UTF-8`, and the lab asserts the same equality everywhere, plus byte order wherever `en_US.UTF-8` is not installed.

Everything else uses real collation data.
glibc 2.28 replaced the ISO 14651 data: NEWS says it "is updated to match the 2016 Edition 4 release of the standard", with "significant improvements to the collation of Unicode characters", and that glibc "deviates slightly from the standard" so that "regular expressions with ranges like [a-z] and [A-Z] don't interleave e.g. A is not matched by [a-z]".
New collation data means a different order for some strings, and the PostgreSQL wiki page "Locale data changes" documents what that did to databases; the pitfalls below summarize it.

## Numbers and limits

| Quantity | Value | Source |
|---|---|---|
| Locale categories POSIX defines | 6 (`LC_CTYPE`, `LC_COLLATE`, `LC_MONETARY`, `LC_NUMERIC`, `LC_TIME`, `LC_MESSAGES`); `LC_ALL` is not one | POSIX.1-2024 XBD 7.1 |
| Precedence list length | 4 steps: `LC_ALL`, `LC_xxx`, `LANG`, default | POSIX.1-2024 XBD 8.2 |
| Portable-character-set characters always one byte | 103 | grep-3.12 `doc/grep.texi` |
| glibc locale name length limit | longer than 255 bytes rejected | glibc-2.41 `locale/findlocale.c`, `valid_locale_name` |
| musl locale name length (`LOCALE_NAME_MAX`) | 23 bytes | musl-1.2.5 `src/internal/locale_impl.h` |
| musl `MB_CUR_MAX` | 4 in a UTF-8 locale, 1 in C | musl-1.2.5 `src/internal/locale_impl.h` |
| glibc `MB_CUR_MAX` under `C.UTF-8` | 6 (1 under `C`) | `locale_probe` in the shell matrix's Debian image, glibc 2.41 (as of 2026-11) |
| UTF-8 sequence length accepted | musl 4 bytes maximum; glibc also accepts 5 and 6 byte forms | musl wiki, "Functional differences from glibc" |
| glibc `C.UTF-8` size | about 400 KiB, 346 KiB of it `LC_CTYPE` | glibc-2.41 NEWS, 2.35 section |
| `MB_CUR_MAX` on the lab host (macOS 27.3, aarch64) | 1 under `C`, 4 under `C.UTF-8`, `en_US.UTF-8`, `de_DE.UTF-8` | lab, `locale_probe` (as of 2026-11) |
| Locales installed on the lab host | 288, of which 84 UTF-8 | `locale -a`, measured 2026-11-21 |
| `sort` of 1,000,000 random 12-letter lines (13 MB, mixed case), Apple `sort` 2.3-Apple (201) | `C` 0.37 s and 0.53 s; `C.UTF-8` 2.11 s; `en_US.UTF-8` 4.36 s and 4.32 s (wall clock, one run each, two for `C` and `en_US`) | measured here 2026-11-21, not a benchmark |
| `grep -ci abc` over the same file, BSD `grep` on macOS | 0.34 s, 0.33 s, 0.34 s under `C`, `C.UTF-8`, `en_US.UTF-8`; same count (569) | measured here 2026-11-21 |

The `sort` rows are the only performance numbers in this note, they come from one machine and one implementation, and they show the shape rather than a constant: byte order took about 0.4 s and a locale-aware comparison took 5 to 12 times longer.
The `grep` row shows that the gap is implementation-specific: GNU grep documents a large effect (above), while macOS `grep` showed none in this test.

## Portability

| Implementation | Reads the locale at startup | Reacts to assignment of `LC_ALL` | Evidence |
|---|---|---|---|
| POSIX `sh` | Yes, for `LC_CTYPE` and `LC_COLLATE` in patterns | Not for lexical analysis after a `LC_CTYPE` change | POSIX.1-2024 XCU 2.5.3 |
| macOS bash 3.2.57 (`/bin/bash`, `/bin/sh`) | Yes | Yes | Lab, `shell-probe.sh`: 1, 2, 1 characters |
| bash 5.3.15 | Yes | Yes; warns `setlocale: LC_ALL: cannot change locale` on failure | Lab; bash-5.3 `locale.c`, `set_locale_var` |
| zsh 5.9.2, native and `--emulate sh` | Yes | Yes | Lab, `shell-probe.sh`: 1, 2, 1 |
| dash 0.5.12 | No: never calls `setlocale`, bytes always | No effect | dash-0.5.12 `src/*.c` has no `setlocale`; shell matrix Debian image: 2, 2, 2 |
| dash 0.5.13.5 | Yes | Yes for `LC_ALL`, `LC_COLLATE`, `LC_CTYPE`, `LC_NUMERIC`, `LANG` only | dash-0.5.13.5 `src/var.c` `changelocale`; lab on Homebrew dash: 1, 2, 1 |
| ksh93u+ 2012-08-01 (macOS `/bin/ksh`) | Yes | Yes | Lab, `shell-probe.sh`: 1, 2, 1 |
| ksh93u+m 1.0.10 | Yes | Yes | Shell matrix Debian image (93u+m/1.0.10 2024-08-01): 1, 2, 1; lab asserts the same triple |
| mksh R59 2020/10/31 (Alpine) | Bytes until `set -U` | Bytes | Shell matrix Alpine image: 2, 2, 2, and 1 after `set -U`; lab asserts bytes for this version |
| mksh R59 2025/04/26 +Debian | Yes | Yes | Shell matrix Debian image: 1, 2, 1; lab asserts characters for this version |
| yash 2.58.1 | Yes | No change seen: 1 character at every stage | Shell matrix Alpine image: 1, 1, 1 (also `-o posix`); lab asserts this triple |
| posh 0.14.1 | Bytes | Bytes | Shell matrix Debian image: 2, 2, 2; lab asserts bytes |
| BusyBox ash 1.37.0 | Yes, characters unless `LC_ALL=C` | Yes: `change_lc_all` calls `setlocale` | busybox-1.37.0 `shell/ash.c`; shell matrix: Alpine 1, 2, 1; Debian `${#s}` 1, 2, 1 but `?` never matches the two-byte character |
| `locale` utility | Prints the resolved environment | n/a | POSIX.1-2024 XCU `locale` |

| Utility | GNU | BSD and macOS | BusyBox | uutils |
|---|---|---|---|---|
| `sort` order | `LC_COLLATE` through `strcoll`; byte fast path when not `hard_locale` | Locale collation: `a A b B` under `en_US.UTF-8`, `A B a b` under `C` and `C.UTF-8` (lab host) | `strcoll` only if built with `LOCALE_SUPPORT`, else `strcmp` | ICU collation in UTF-8 locales when built with `i18n-collator` (main, as of 2026-11) |
| `tr` on multibyte text | Single-byte locales only | Multibyte-aware: `[:lower:]` to `[:upper:]` maps U+00E9 to U+00C9 under `C.UTF-8` (lab host) | Not covered here | Not covered here |
| `awk` numbers | gawk: period unless `--use-lc-numeric` or POSIX mode | one true awk 20200816: follows `LC_NUMERIC` (lab host) | Not covered here | n/a |
| `grep` `.` on U+00E9 | One character in UTF-8, one byte in C | Same (lab, `LC_ALL decides what grep calls one character`) | Not covered here | n/a |

## Worked example

The [lab](../labs/07-locale-and-lc_all/) has four files: a C probe that calls `setlocale(LC_ALL, "")` and prints what it got, a shell resolver for the XBD 8.2 rule, a shell probe that shows how the running shell counts a two-byte character, and the bats file that asserts all of it.

The C probe (the lab file, byte for byte):

```c
/* locale_probe: print what the C library made of the locale environment.
 * It calls setlocale(LC_ALL, "") exactly as a locale-aware utility does at startup,
 * then reports one key=value line per observation.
 * Build: "${CC:-cc}" -o locale_probe locale_probe.c
 */
#include <locale.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <wchar.h>
#include <wctype.h>

static int sign(int v)
{
  return (v > 0) - (v < 0);
}

int main(void)
{
  const char *all = setlocale(LC_ALL, "");
  const char *name;
  wchar_t wc = 0;
  size_t n;
  struct lconv *lc;

  printf("setlocale=%s\n", all ? "ok" : "NULL");
  name = setlocale(LC_CTYPE, NULL);
  printf("ctype=%s\n", name ? name : "NULL");
  name = setlocale(LC_COLLATE, NULL);
  printf("collate=%s\n", name ? name : "NULL");
  name = setlocale(LC_NUMERIC, NULL);
  printf("numeric=%s\n", name ? name : "NULL");
  printf("mb_cur_max=%d\n", (int)MB_CUR_MAX);

  lc = localeconv();
  printf("radix=%s\n", lc->decimal_point);

  printf("strcoll_a_B=%d\n", sign(strcoll("a", "B")));

  /* U+00E9 encoded in UTF-8: the two bytes C3 A9. */
  n = mbrtowc(&wc, "\303\251", 2, NULL);
  if (n == (size_t)-1) {
    printf("mbrtowc_e_acute=EILSEQ\n");
  } else {
    printf("mbrtowc_e_acute=%d\n", (int)n);
  }

  /* Case mapping of ASCII 'i': the Turkish locales map it to U+0130, not 'I'. */
  printf("towupper_i=%#x\n", (unsigned)towupper(L'i'));
  return 0;
}
```

The resolver (the lab file, byte for byte):

```sh
#!/bin/sh
# resolve-locale: print the locale name POSIX.1-2024 XBD 8.2 selects for one category.
# Precedence: a non-empty LC_ALL, then a non-empty LC_xxx of that category, then a
# non-empty LANG; otherwise the implementation default, printed as the word "default".
# Usage: resolve-locale.sh CATEGORY      (for example LC_CTYPE)
# Example: LC_ALL= LC_CTYPE=C.UTF-8 LANG=C resolve-locale.sh LC_CTYPE  ->  C.UTF-8
if [ "$#" -ne 1 ]; then
  echo "usage: resolve-locale.sh CATEGORY" >&2
  exit 2
fi
case $1 in
  LC_COLLATE) own=${LC_COLLATE-} ;;
  LC_CTYPE) own=${LC_CTYPE-} ;;
  LC_MESSAGES) own=${LC_MESSAGES-} ;;
  LC_MONETARY) own=${LC_MONETARY-} ;;
  LC_NUMERIC) own=${LC_NUMERIC-} ;;
  LC_TIME) own=${LC_TIME-} ;;
  *)
    echo "resolve-locale: not a locale category: $1" >&2
    exit 2
    ;;
esac
if [ -n "${LC_ALL-}" ]; then
  printf '%s\n' "$LC_ALL"
elif [ -n "$own" ]; then
  printf '%s\n' "$own"
elif [ -n "${LANG-}" ]; then
  printf '%s\n' "$LANG"
else
  printf 'default\n'
fi
```

The shell probe (the lab file, byte for byte):

```sh
#!/bin/sh
# shell-probe: how the shell running this script sees the two bytes of U+00E9 (e with an
# acute accent) at startup and after each assignment to LC_ALL.
# For each stage it prints the length of the string, ${#s}, and whether the single-character
# pattern ? matches the whole string.
# A shell that sees one character reports len=1 q=match; a byte-oriented shell reports
# len=2 q=nomatch.
# Run it with the starting locale in the environment, for example LC_ALL=C.UTF-8.
s=$(printf '\303\251')
show() {
  case $s in
    ?) q=match ;;
    *) q=nomatch ;;
  esac
  printf '%s len=%s q=%s\n' "$1" "${#s}" "$q"
}
show start
LC_ALL=C
show assigned-C
LC_ALL=C.UTF-8
show assigned-UTF-8
```

Output captured on the lab host (macOS 27.3, aarch64, bash 5.3.15), one run of the probe per environment, with `tr '\n' ' '` joining the lines:

```text
LC_ALL=C             setlocale=ok ctype=C collate=C numeric=C mb_cur_max=1 radix=. strcoll_a_B=1 mbrtowc_e_acute=1 towupper_i=0x49
LC_ALL=C.UTF-8       setlocale=ok ctype=C.UTF-8 collate=C.UTF-8 numeric=C.UTF-8 mb_cur_max=4 radix=. strcoll_a_B=1 mbrtowc_e_acute=2 towupper_i=0x49
LC_ALL=en_US.UTF-8   setlocale=ok ctype=en_US.UTF-8 collate=en_US.UTF-8 numeric=en_US.UTF-8 mb_cur_max=4 radix=. strcoll_a_B=-1 mbrtowc_e_acute=2 towupper_i=0x49
LC_ALL=de_DE.UTF-8   setlocale=ok ctype=de_DE.UTF-8 collate=de_DE.UTF-8 numeric=de_DE.UTF-8 mb_cur_max=4 radix=, strcoll_a_B=-1 mbrtowc_e_acute=2 towupper_i=0x49
LC_ALL=xx_YY.UTF-8   setlocale=NULL ctype=C collate=C numeric=C mb_cur_max=1 radix=. strcoll_a_B=1 mbrtowc_e_acute=1 towupper_i=0x49
LANG=C.UTF-8 LC_CTYPE=C   setlocale=ok ctype=C collate=C.UTF-8 numeric=C.UTF-8 mb_cur_max=1 radix=. strcoll_a_B=1 mbrtowc_e_acute=1 towupper_i=0x49
LC_ALL=C.UTF-8 LC_COLLATE=en_US.UTF-8   setlocale=ok ctype=C.UTF-8 collate=C.UTF-8 numeric=C.UTF-8 mb_cur_max=4 radix=. strcoll_a_B=1 mbrtowc_e_acute=2 towupper_i=0x49
```

Read the last three rows against the rule: with `LC_CTYPE=C` the character set is C while collation and numeric come from `LANG`, and `LC_ALL` makes `LC_COLLATE` irrelevant.
The `xx_YY` row is the silent-fallback trap: `setlocale=NULL` and every category reads `C`.
`towupper_i=0x49` on every row means no Turkish mapping of `i` showed up here; `LC_ALL=tr_TR.UTF-8` also gave `0x49` on this host, so macOS does not implement the mapping that glibc's `tr_TR` defines (see Security and robustness).

The shell probe under `LC_ALL=C.UTF-8`, identical for bash 5.3.15, bash 3.2.57, zsh 5.9.2 (native and `--emulate sh`), ksh93u+ 2012-08-01, and Homebrew dash 0.5.13.5:

```text
start len=1 q=match
assigned-C len=2 q=nomatch
assigned-UTF-8 len=1 q=match
```

The bats run (one run of the final file, `LAB_SHELL=bash`, bash 5.3.15):

```text
1..12
ok 1 XBD 8.2: LC_ALL beats LC_CTYPE, which beats LANG, and the C library agrees
ok 2 XBD 8.2: an empty LC_ALL is ignored, so LC_CTYPE takes effect
ok 3 with every variable unset the resolver says default and the C library picks C or C.UTF-8
ok 4 an unknown locale name makes setlocale fail and leaves the program in C, except on musl
ok 5 one bad category makes setlocale(LC_ALL, "") fail as a whole
ok 6 C and C.UTF-8 differ in what a character is, and neither changes collation
ok 7 the radix character follows LC_NUMERIC only where the library implements it
ok 8 LC_ALL decides what grep calls one character
ok 9 sort uses LC_COLLATE through LC_ALL, and byte order where the locale is not installed
ok 10 a shell sees U+00E9 as one character or two bytes at startup and after LC_ALL is assigned
ok 11 the single-character pattern matches exactly when the shell reports one character
ok 12 a shell assignment to LC_ALL that is not exported never reaches a child
```

The tests that need a locale beyond `C` and `C.UTF-8` (`en_US.UTF-8`, `de_DE.UTF-8`) detect it from the C library first and assert the installed and the not-installed outcome in separate arms.
On the lab host both are installed, so only the installed arms ran here; the other arms were not exercised on this machine and are the integrator's matrix job.
The shell families `mksh`, `posh`, `yash`, `busybox`, and `ksh93u+m` were not available on the author's machine; their arms in tests 10 and 11 follow the shell probe as measured in the shell matrix's Debian and Alpine images (Portability table), including the per-build differences of mksh, yash, and Debian's BusyBox.

## Pitfalls

> [!warning] Setting `LC_COLLATE` alone
> Trigger: a script sets `LC_COLLATE=C` (or the reverse, `LC_COLLATE=en_US.UTF-8`) to control `sort`, in an environment where `LC_ALL` is already set.
> Symptom: no effect, because a non-empty `LC_ALL` wins (XBD 8.2); and if `LC_CTYPE` names an incompatible codeset the behavior is undefined (coreutils `sort` footnote, POSIX XBD 7.1).
> Fix: set `LC_ALL`, and set and export it before the command that needs it.

> [!warning] A locale that is not installed
> Trigger: `LANG=en_US.UTF-8` on a minimal Debian image, an Alpine image, or a new server where `locale-gen` was never run.
> Symptom: glibc and macOS return `NULL` from `setlocale` and the program silently stays in C (the lab's `xx_YY` row); bash prints `setlocale: LC_ALL: cannot change locale (en_US.UTF-8)` on assignment; musl accepts the name and gives UTF-8 with byte collation and a period radix, so the same script differs between Debian and Alpine.
> Fix: check the outcome (`locale -a`, or `LC_ALL=NAME locale charmap`), install the locale or choose `C.UTF-8`, and never assume the name loaded.

> [!warning] `[a-z]` outside the C locale
> Trigger: `grep '[a-z]'`, `sed 's/[A-Z]//'`, or `tr a-z A-Z` under a non-C locale.
> Symptom: unspecified by POSIX (XBD 9.3.5, `tr`); GNU grep's manual lists "[a-d] might be equivalent to [abcd] or [aBbCcDd] or some other bracket expression, or it might fail to match any character".
> On the lab host, BSD `grep '[a-z]'` under `en_US.UTF-8` printed only `b` and `a` from `A B b a Z`; bash 5.0 and later match code points in its own patterns because `globasciiranges` is on by default.
> Fix: use `[[:lower:]]` and `[[:upper:]]` (the twelve classes exist in every locale), or run under `LC_ALL=C`.

> [!warning] `sort | join` or `comm` across mismatched locales
> Trigger: one input sorted by a script under `LC_ALL=C`, the other by a human under `en_US.UTF-8`, then merged with `join` or `comm`.
> Symptom: "file 1 is not in sorted order" warnings, or silently missing joins, because the order the tool expects (`LC_COLLATE` of the current process) differs from the order the input has.
> Fix: use one locale for both sides, as the coreutils manual shows: `LC_ALL=C sort ... | LC_ALL=C join ...`.

> [!warning] The glibc 2.28 collation change
> Trigger: a distribution upgrade to glibc 2.28 or later (Debian 10, Ubuntu 18.10, RHEL 8, SLE 15 SP3 per the PostgreSQL wiki) with data kept from before.
> Symptom: the order of `en_US.UTF-8` strings changed, so any structure built on the old order is wrong; PostgreSQL btree indexes on `text`, `varchar`, and `char` need reindexing, and the standby of a streaming-replication pair with different locale data is "potentially corrupted".
> The wiki gives a smoke test: `( echo "1-1"; echo "11" ) | LC_COLLATE=en_US.UTF-8 sort` "will sort differently on different locale versions".
> The same page records the macOS version of this problem: up to macOS 10.15 every UTF-8 `LC_COLLATE` file was a symlink to a dummy with essentially byte-order collation, and macOS 11 repointed about half of them to their ISO 8859-1 counterparts.
> Fix: never persist data ordered by a system locale; use the `C` collation or a versioned collation library (the wiki notes that "Table columns using collations with the ICU provider are not affected"), and treat an OS upgrade as a collation migration.

> [!warning] Decimal commas
> Trigger: `LC_NUMERIC` (or `LC_ALL`, or `LANG`) set to a comma locale on a server or a laptop, and a script that formats or parses a number with a tool that honors it.
> Symptom: on the lab host bash 5.3.15 `printf '%.2f' 3.14159` under `de_DE.UTF-8` failed with an invalid-number error and printed `3,00`; macOS `awk` printed `3,14` where `gawk` printed `3.14`.
> Fix: `LC_ALL=C` around any code that parses or emits machine-read numbers, or `LC_NUMERIC=C` when only numbers matter and `LC_ALL` is not set.

> [!warning] Assigned but not exported
> Trigger: a script starts with `LC_ALL=C` and no `export`, run in an environment where `LANG=C.UTF-8` is exported.
> Symptom: the shell's own behavior changes (bash re-calls `setlocale`), but every child still resolves from `LANG`: the lab's last test shows `grep -c '^.$'` on U+00E9 printing 1 without `export` and 0 with it.
> Fix: `export LC_ALL=C`, or prefix the single command: `LC_ALL=C grep ...`.

> [!warning] `LC_ALL=C` on text that is UTF-8
> Trigger: `export LC_ALL=C` at the top of a script that also measures or edits human text.
> Symptom: `${#v}`, `cut -c`, `wc -m`, `fold`, and `.` operate on bytes; `grep -i` and `tr '[:lower:]' '[:upper:]'` fold only ASCII; truncating at a character count can split a multibyte sequence.
> Fix: pin the locale per command, `LC_ALL=C` for the byte-oriented step and a UTF-8 locale for the character-oriented step, and put the character-oriented step in a tool with Unicode support (see [[Unicode-and-UTF-8-in-Text-Tools]]).

> [!warning] `LC_ALL` exported in a profile
> Trigger: a system or user profile that exports `LC_ALL`.
> Symptom: per-category overrides and `LANG` no longer work for anyone using that account, and the gettext manual notes that some systems "set LC_ALL in /etc/profile", so users "have to unset this variable" before `LANG` and the `LC_xxx` variables take effect (gettext manual, "Locale Environment Variables").
> Fix: set `LANG` in profiles and keep `LC_ALL` for scripts that need a pin.

> [!warning] Statically linked programs after a glibc upgrade
> Trigger: a static binary that calls `setlocale`, on a system whose locale data was rebuilt by a newer glibc.
> Symptom: glibc 2.27 NEWS: "Statically compiled applications attempting to load locales compiled for the GNU C Library version 2.27 will fail and fall back to the builtin C/POSIX locale", and dynamically linked programs can do the same in the window between the library upgrade and a restart.
> Fix: rebuild static binaries against the new glibc, and restart long-running processes after a glibc upgrade.

## Security and robustness

- Locale names reach the file system.
  CVE-2014-0475 (NVD, published 2014-07-29) records "Multiple directory traversal vulnerabilities in GNU C Library (aka glibc or libc6) before 2.20 allow context-dependent attackers to bypass ForceCommand restrictions and possibly have other unspecified impact via a .. (dot dot) in a (1) LC_*, (2) LANG, or other locale environment variable."
  The mechanism is `ssh`'s `AcceptEnv LANG LC_*`, which hands a remote user control of locale names, plus a locale loader that treated a name as a path.
  glibc-2.41 `valid_locale_name` in `locale/findlocale.c` is the fix in its current form: it rejects names over 255 bytes, any `/../`, `..` at either end, and any slash in a name that does not begin with one, with the comment "to prevent directory traversal".
- Privileged programs must not trust these variables.
  XBD 8 allows implementations to ignore variables "for security reasons, for example in programs whose real and effective user IDs ... were not equal", as if read with `secure_getenv`, and glibc's `sysdeps/generic/unsecvars.h` removes `LOCPATH` and `NLSPATH` from the environment of set-user-ID programs; the comment in `setlocale.c` says `LOCPATH` "must only be used when the binary has no SUID or SGID bit set".
  A name that begins with a slash is a path to a locale definition (XBD 8.2), which is the reason that rule exists.
- `AcceptEnv` is an allowlist for a reason.
  The `sshd_config` manual warns that "some environment variables could be used to bypass restricted user environments" and that the default accepts none; accept `LANG` and `LC_*` only on servers that need them, and prefer fixing the locale on the server.
- Case mapping can defeat validation.
  glibc's `tr_TR` locale (glibc-2.41 `localedata/locales/tr_TR`) maps `i` to U+0130 in `toupper` and `I` to U+0131 in `tolower`; a filter that upper-cases input and compares it with `INSERT` or `TITLE` is wrong in that locale.
  Normalize with `LC_ALL=C` before a security comparison, or use a case-fold function that is locale-independent.
- Parsing localized messages is a robustness bug.
  A wrapper that greps `Permission denied` from a tool's stderr breaks under a translated `LC_MESSAGES`; run the tool with `LC_ALL=C`, which also neutralizes `LANGUAGE`.
- Pin early, pin narrowly, and do not leak the pin.
  `export LC_ALL=C` at the top of a sourced file changes the caller's environment for everything after it; prefer `LC_ALL=C command` or a subshell, and re-check that `LC_ALL` is exported where children need it.
- Treat the locale as input to a build or a test.
  A test that passes only because the developer's locale is `en_US.UTF-8` is flaky across machines; run the suite under `LC_ALL=C`, `LC_ALL=C.UTF-8`, and one comma-radix locale.

## The principal's view

The decision is to treat the locale as an explicit dependency of every program that handles text, not as ambient configuration.
For a machine-facing pipeline (logs, file names, protocol text, anything compared or merged by another program) the answer is `LC_ALL=C`, set per command or exported at the top of the script: it is the only locale POSIX defines in full, it is the fastest for GNU `sort` and `grep`, and it is the same on every host.
The cost is that character semantics disappear, so for human text do not stay in the shell: if the step needs case folding, normalization, grapheme counts, or culturally correct sorting, use a language with a Unicode library (ICU, or the standard library of Python, Rust, or Go), and decide there which Unicode rules apply, rather than inheriting whatever `libc` and the installed locale data provide.
The middle option, `C.UTF-8`, is right when the program needs characters but not culture: deterministic code-point order, UTF-8 character boundaries, and no dependency on `locale-gen`; its cost is that it is missing from older glibc (before 2.35 it is a distribution patch) and that the shells and tools above disagree on what "UTF-8 aware" means.

Operationally, own the defaults: set `LANG` (and `LC_ALL` only deliberately) in every container image and unit file instead of relying on the base image, install the locales you name, and test the deliverable under three settings, `LC_ALL=C`, `LC_ALL=C.UTF-8`, and a real locale with a comma radix and non-ASCII letters.
The trade-offs are real: pinning to `C` hides bugs in non-ASCII handling until a user finds them, and leaving the locale alone makes ordering, parsing, and message text depend on the account that launched the job.
Use a different tool when the data is not text (use bytes and `LC_ALL=C`), when ordering must survive an operating system upgrade (store a canonical sort key, or use the C collation, not the system's locale), and when the correctness argument is about Unicode (ripgrep and the language libraries do not consult the locale at all, see [[ripgrep-Internals]]).

## Interview questions

> [!question] L5: In what order does a program decide which locale a category uses, and what does an empty variable mean?
>
> > [!success]- Answer
> > The first condition that holds wins: a defined and non-empty `LC_ALL`, then a defined and non-empty `LC_xxx` for that category, then a defined and non-empty `LANG`, then an implementation default (POSIX.1-2024 XBD 8.2).
> > An empty variable counts as unset, so `LC_ALL= LC_CTYPE=C.UTF-8` still gives `C.UTF-8` for `LC_CTYPE`.
> > `LANGUAGE` is separate: it only affects message translation, and it is ignored when the locale would be `C`.
> >
> > Follow-up: Why does `LC_ALL=C` also silence a user's `LANGUAGE=de`?

> [!question] L5: A cron job and an interactive shell sort the same file differently; what are the first three things you check?
>
> > [!success]- Answer
> > Print `locale` in both contexts, because cron starts with a minimal environment and probably has no `LANG`, which means the C locale and byte order.
> > Check that the interactive locale is installed on the machine at all, because an unloadable name silently becomes C on glibc and macOS.
> > Check whether `LC_ALL` is set in one of them, since it overrides every `LC_xxx`.
> > The fix is to pin `LC_ALL` explicitly in the job, not to copy the interactive environment.
> >
> > Follow-up: Why is setting only `LC_COLLATE` a weak fix?

> [!question] L5: Predict the output on the lab host (macOS 27.3): `env -i LANG=C.UTF-8 LC_CTYPE=C ./locale_probe | tr '\n' ' '`.
>
> > [!success]- Answer
> > `setlocale=ok ctype=C collate=C.UTF-8 numeric=C.UTF-8 mb_cur_max=1 radix=. strcoll_a_B=1 mbrtowc_e_acute=1 towupper_i=0x49`.
> > `LC_CTYPE=C` beats `LANG` for the character-set category, while `LC_COLLATE` and `LC_NUMERIC` have no variable of their own and take `LANG`.
> > `mb_cur_max=1` shows the program treats bytes as characters even though `LANG` names UTF-8.
> >
> > Follow-up: What changes if `LC_ALL=C.UTF-8` is added, and why?

> [!question] L6: Debug this script: it starts with `LC_ALL=C`, yet `printf 'caf\303\251\n' | grep -c '^....$'` still prints 1 while the environment has `LANG=C.UTF-8`; why?
>
> > [!success]- Answer
> > The assignment `LC_ALL=C` created a shell variable that is not exported, so the child `grep` never saw it and resolved its locale from the exported `LANG`.
> > In a UTF-8 locale the word is four characters, which matches the pattern; in the C locale it is five bytes and would not match.
> > `export LC_ALL=C` (or `LC_ALL=C grep ...`) fixes it, and the lab test "a shell assignment to LC_ALL that is not exported never reaches a child" asserts exactly this pair of results.
> > The shell itself did switch: bash re-called `setlocale` when `LC_ALL` was assigned, which is why `${#v}` in the same script reports bytes.
> >
> > Follow-up: a script inherits `LC_ALL=en_US.UTF-8` and assigns `LC_CTYPE=C` to count bytes in bash; what happens, and why?

> [!question] L6: Why is `sort | join` with different locales a bug, and what does the coreutils manual recommend?
>
> > [!success]- Answer
> > `join` and `comm` assume their input is ordered by the `LC_COLLATE` of their own process, so input ordered by another locale violates the precondition and produces missing matches or order warnings.
> > The manual says `sort` and `join` "should use consistent locales and options" and shows `LC_ALL=C sort -k 1b,1 file | ... LC_ALL=C join ...`.
> > `C` is also the only order that is the same on every host and does not change when the operating system's locale data is upgraded.
> >
> > Follow-up: Why does `sort -u` possibly drop a line that `sort | uniq` keeps in some locales?

> [!question] L6: What happened to databases with glibc 2.28, how would you detect that your host is affected, and what is the durable fix?
>
> > [!success]- Answer
> > glibc 2.28 updated its ISO 14651 collation data, so `en_US.UTF-8` strings sort differently than before, and persistent structures that depend on the old order (PostgreSQL btree indexes on text types, range partitions, replicas on different glibc versions) can be wrong after an OS upgrade.
> > The PostgreSQL wiki's smoke test is `( echo "1-1"; echo "11" ) | LC_COLLATE=en_US.UTF-8 sort` on the old and the new system, compared.
> > The mitigations are to reindex affected indexes before serving traffic, to upgrade through logical replication instead of binary copies, and to use the `C` collation or a versioned provider such as ICU, which the wiki lists as not affected.
> >
> > Follow-up: How does the macOS 10.15 to 11 change in the same wiki page differ in mechanism?

> [!question] L7: Design the locale policy for a fleet: containers, `ssh`, cron, CI, and developer laptops.
>
> > [!success]- Answer
> > Separate machine behavior from human behavior: every script that produces or consumes machine-read text pins `LC_ALL=C` at the command or the script top, and every character-aware step names `C.UTF-8` or a specific installed UTF-8 locale and checks that it loaded.
> > Images set `LANG=C.UTF-8` and install any named locale, because Debian-style images carry no `LANG` and musl and glibc disagree about unknown names.
> > `AcceptEnv` and `SendEnv` stay off except for `LANG` and `LC_*` where users need them, because locale names reach the file system (CVE-2014-0475).
> > CI runs the suite under `LC_ALL=C`, `LC_ALL=C.UTF-8`, and a comma-radix locale, and databases use C or ICU collations, never the system's.
> >
> > Follow-up: What would make you choose to ban shell for a text-processing task entirely?

> [!question] L7: Why can two shells give different `${#v}` for the same bytes and the same environment, and how does bash implement locale switching?
>
> > [!success]- Answer
> > Because the shell decides itself whether to call `setlocale` and whether its expansions use the multibyte path: dash up to 0.5.13.4 never calls `setlocale` and counts bytes, dash 0.5.13.5 hooks `LC_ALL`, `LC_COLLATE`, `LC_CTYPE`, `LC_NUMERIC`, and `LANG` in `var.c`, Alpine's mksh R59 2020 stays bytewise until `set -U` while Debian's mksh R59 2025 build follows the locale, and builds of the same BusyBox version disagree on whether `?` matches a multibyte character (all measured in the shell matrix).
> > bash registers the locale variables as special variables that run `sv_locale` on assignment, which calls `set_locale_var` and then `setlocale`, refreshing cached values such as `locale_mb_cur_max`.
> > For per-category assignments it acts only when `LC_ALL` is empty, so the shell enforces the same precedence as the C library.
> > POSIX adds that changing `LC_CTYPE` after startup does not change lexical processing in the current shell, which is why scripts must set the locale before they run, not inside themselves, when they depend on it for parsing.
> >
> > Follow-up: Which of your `#!/bin/sh` scripts could change behavior when Debian moves its `sh` from dash 0.5.12 to dash 0.5.13.5 or later?

> [!question] L7: Explain every way `[a-z]` can differ between environments, and what you would put in a portable script instead.
>
> > [!success]- Answer
> > POSIX makes ranges unspecified outside the C locale (XBD 9.3.5), so the result depends on the tool, the locale data, and the version.
> > glibc 2.28 adjusted its collation data so that `[a-z]` does not match `A` and the ranges do not interleave (its NEWS says so), bash 5.0 and later use code points in its own patterns through `globasciiranges`, and macOS `grep` showed only lowercase letters under `en_US.UTF-8` on the lab host.
> > A portable script uses `[[:lower:]]` and `[[:upper:]]`, or runs the tool under `LC_ALL=C` so the range is the ASCII range.
> > It never mixes a locale-ordered tool with a code-point-ordered one in the same pipeline.
> >
> > Follow-up: What does `tr` do with `a-z` in a UTF-8 locale on GNU and on macOS?

> [!question] L7: A reviewer proposes accepting `LC_*` from users over SSH so error messages are localized; what is your answer?
>
> > [!success]- Answer
> > Accepting variables is opt-in for a reason: the `sshd_config` manual warns they can bypass restricted environments, and CVE-2014-0475 showed a locale name with `..` could make glibc before 2.20 load files from an attacker-chosen path.
> > Current glibc validates names (`valid_locale_name`) and strips `LOCPATH` for privileged programs, but the server still needs the locale installed, or the user gets a silent C fallback.
> > Accept only `LANG` and `LC_*`, never `LOCPATH` or `NLSPATH`, keep the allowlist per server role, and run tools whose output is parsed with `LC_ALL=C` regardless of what the client sent.
> >
> > Follow-up: Where in the C library is the check that a name beginning with a slash is allowed, and why is it dangerous for set-user-ID programs?

## Related

Prerequisites: [[column-fold-and-fmt]]

Next: [[Unicode-and-UTF-8-in-Text-Tools]]

See also: [[Locale-Collation-and-Unicode-in-CLI-Tools]], [[grep-in-Depth]], [[BRE-ERE-and-PCRE]], [[tr-cut-and-paste]], [[join-and-comm]], [[awk-Implementations]], [[ripgrep-Internals]], [[Environment-Variables-and-Inheritance]], [[Reading-the-POSIX-Standard]]

## Further reading

- POSIX.1-2024 XBD 7 Locale and XBD 8 Environment Variables (`https://pubs.opengroup.org/onlinepubs/9799919799/basedefs/V1_chap07.html`, `.../V1_chap08.html`): the categories, the C locale, and the precedence rule this note rests on.
- POSIX.1-2024 `setlocale` (`https://pubs.opengroup.org/onlinepubs/9799919799/functions/setlocale.html`): the all-or-nothing behavior of `setlocale(LC_ALL, "")` and what a failure leaves behind.
- POSIX.1-2024 XCU 2.5.3 Shell Variables and 2.14 Pattern Matching Notation (`.../utilities/V3_chap02.html`): what the shell itself does with `LC_CTYPE` and `LC_COLLATE`.
- glibc-2.41 `locale/setlocale.c`, `locale/findlocale.c`, and `localedata/locales/C` and `tr_TR` (`https://ftp.gnu.org/gnu/glibc/glibc-2.41.tar.xz`): the lookup code, the traversal check, and the locale sources that define `C.UTF-8` collation and the Turkish case maps.
- glibc NEWS for 2.27, 2.28, and 2.35 (`https://raw.githubusercontent.com/bminor/glibc/glibc-2.41/NEWS`): the static-locale fallback, the ISO 14651 update, and the arrival of `C.UTF-8`.
- musl-1.2.5 `src/locale/locale_map.c` and `setlocale.c`, and the musl wiki "Functional differences from glibc" (`https://wiki.musl-libc.org/functional-differences-from-glibc.html`): the opposite design, with a built-in UTF-8 default.
- bash-5.3 `locale.c` and `variables.c` (`https://ftp.gnu.org/gnu/bash/bash-5.3.tar.gz`): how a shell ties variable assignment to `setlocale`.
- dash-0.5.13.5 `src/var.c` (`https://git.kernel.org/pub/scm/utils/dash/dash.git/snapshot/dash-0.5.13.5.tar.gz`): the `changelocale` hook that dash 0.5.12 does not have.
- GNU coreutils manual, `sort`, `join`, `comm`, `tr` (`https://ftp.gnu.org/gnu/coreutils/coreutils-9.9.tar.xz`, `doc/coreutils.texi`): the consistent-locale rule and the single-byte limit of `tr`.
- GNU grep manual (`https://ftp.gnu.org/gnu/grep/grep-3.12.tar.xz`, `doc/grep.texi`): locale selection, encoding errors, and the performance note for `LC_ALL=C`.
- gettext manual, "Locale Environment Variables" (`https://ftp.gnu.org/gnu/gettext/gettext-0.26.tar.xz`): the `LANGUAGE` variable and why it is ignored in the C locale.
- PostgreSQL wiki, "Locale data changes" (`https://wiki.postgresql.org/wiki/Locale_data_changes`): the field account of what a collation change does to persistent data.
- PEP 538 and PEP 540 (`https://peps.python.org/pep-0538/`, `.../pep-0540/`): how a language runtime copes with the C locale.
- NVD CVE-2014-0475 (`https://services.nvd.nist.gov/rest/json/cves/2.0?cveId=CVE-2014-0475`) and the OpenBSD `sshd_config` manual (`https://man.openbsd.org/sshd_config`): the directory-traversal case and the `AcceptEnv` warning.
