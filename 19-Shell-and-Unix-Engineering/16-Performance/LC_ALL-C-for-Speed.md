---
type: concept
track: [sde, distinguished, low-latency]
level:
status: solid
last_reviewed:
sources:
  - "https://pubs.opengroup.org/onlinepubs/9799919799/basedefs/V1_chap08.html"
  - "https://pubs.opengroup.org/onlinepubs/9799919799/basedefs/V1_chap07.html"
  - "https://pubs.opengroup.org/onlinepubs/9799919799/utilities/sort.html"
  - "https://pubs.opengroup.org/onlinepubs/9799919799/utilities/comm.html"
  - "https://pubs.opengroup.org/onlinepubs/9799919799/utilities/join.html"
  - "https://pubs.opengroup.org/onlinepubs/9799919799/utilities/tr.html"
  - "https://pubs.opengroup.org/onlinepubs/9799919799/utilities/grep.html"
  - "https://raw.githubusercontent.com/coreutils/coreutils/master/src/sort.c"
  - "https://raw.githubusercontent.com/coreutils/coreutils/master/doc/coreutils.texi"
  - "https://raw.githubusercontent.com/coreutils/gnulib/master/lib/memcoll.c"
  - "https://raw.githubusercontent.com/coreutils/gnulib/master/lib/hard-locale.c"
  - "https://raw.githubusercontent.com/coreutils/gnulib/master/lib/xmemcoll.c"
  - "https://sourceware.org/git/?p=glibc.git;a=blob_plain;f=string/strcoll_l.c;hb=HEAD"
  - "https://sourceware.org/git/?p=glibc.git;a=blob_plain;f=locale/C-collate.c;hb=HEAD"
  - "https://raw.githubusercontent.com/kraj/musl/master/src/locale/strcoll.c"
  - "https://raw.githubusercontent.com/kraj/musl/master/src/locale/locale_map.c"
  - "https://wiki.musl-libc.org/functional-differences-from-glibc.html"
  - "https://raw.githubusercontent.com/gnu-mirror-unofficial/grep/master/NEWS"
  - "https://raw.githubusercontent.com/gnu-mirror-unofficial/grep/master/src/grep.c"
  - "https://raw.githubusercontent.com/gnu-mirror-unofficial/gawk/master/doc/gawk.texi"
  - "https://raw.githubusercontent.com/gnu-mirror-unofficial/bash/master/doc/bashref.texi"
  - "https://raw.githubusercontent.com/gnu-mirror-unofficial/bash/master/NEWS"
  - "https://man.freebsd.org/cgi/man.cgi?query=sort&sektion=1&format=html"
  - "https://man7.org/linux/man-pages/man7/locale.7.html"
  - "https://man7.org/linux/man-pages/man3/setlocale.3.html"
  - "https://services.nvd.nist.gov/rest/json/cves/2.0?cveId=CVE-2014-0475"
  - "https://raw.githubusercontent.com/mirror/busybox/master/coreutils/sort.c"
  - "https://raw.githubusercontent.com/mirror/busybox/master/coreutils/tr.c"
  - "https://raw.githubusercontent.com/mirror/busybox/master/findutils/grep.c"
  - "https://raw.githubusercontent.com/mirror/busybox/master/editors/awk.c"
  - "https://raw.githubusercontent.com/uutils/coreutils/main/src/uu/tr/src/tr.rs"
  - "https://raw.githubusercontent.com/uutils/coreutils/main/src/uucore/src/lib/features/i18n/collator.rs"
  - "https://raw.githubusercontent.com/uutils/coreutils/main/src/uu/sort/src/sort.rs"
  - "https://raw.githubusercontent.com/tklauser/dash/master/src/expand.c"
  - "https://raw.githubusercontent.com/torvalds/linux/master/Makefile"
  - "https://raw.githubusercontent.com/git/git/master/t/test-lib.sh"
  - "https://pubs.opengroup.org/onlinepubs/9799919799/utilities/V3_chap02.html"
  - "https://raw.githubusercontent.com/uutils/coreutils/main/src/uu/sort/Cargo.toml"
---

# LC_ALL=C for Speed

> [!summary] Claim
> Setting `LC_ALL=C` on a text pipeline replaces locale-aware collation and multibyte decoding with byte comparison, which makes `sort` several times faster on a measured 1,000,000-line input, at the price of changing the order and the character semantics of every program that sees it.

Part of [Performance of Shell Programs](README.md) in [Shell and Unix Engineering](../README.md).

## TL;DR

- Mechanism: `LC_ALL=C` makes `LC_COLLATE` and `LC_CTYPE` the POSIX locale, so GNU `sort` compares lines with `memcmp` instead of `strcoll`, and tools stop decoding multibyte characters.
- Rule: put `LC_ALL=C` in front of each machine-oriented stage (`LC_ALL=C sort`, `LC_ALL=C join`, `LC_ALL=C grep`), and use the same value for every stage that must agree on order.
- Trap: `sort`, `comm` and `join` must share one collation; a case-folding or locale order fed to a byte-comparing `comm` silently drops common lines with no error.
- Portability: precedence is `LC_ALL`, then `LC_*`, then `LANG` (POSIX.1-2024 XBD 8.2); the speedup is real on GNU and BSD `sort`, absent on musl (where `strcoll` is `strcmp`), and small for `grep` and `awk` on ASCII data.
- Do not use it for text a human reads in order, for character counts, for case-insensitive matching of non-ASCII text, or when the stage is I/O bound.

## Mental model

```mermaid
flowchart LR
  env["LC_ALL, LC_COLLATE,<br/>LC_CTYPE, LANG"] -->|"XBD 8.2 precedence"| sl["setlocale LC_ALL ''<br/>at program start"]
  sl --> coll{"LC_COLLATE is<br/>C or POSIX?"}
  coll -->|yes| cmp["memcmp or strcmp<br/>on raw bytes"]
  coll -->|no| sc["strcoll: multi-level weights<br/>from a locale file"]
  sl --> ct{"LC_CTYPE<br/>multibyte?"}
  ct -->|"C: one byte is one char"| nb["no decoding,<br/>no encoding errors"]
  ct -->|"UTF-8"| mb["mbrtowc decoding,<br/>invalid bytes possible"]
  cmp --> out["order = byte order<br/>same on every machine"]
  sc --> out2["order = locale order<br/>depends on installed locale"]
```

The environment variables are read once, by the program itself, when it calls `setlocale(LC_ALL, "")`; the shell does not translate them for the child.
The precedence rule picks one value per category, and the two categories that matter for speed are `LC_COLLATE` (how two strings compare) and `LC_CTYPE` (what a byte sequence means).
If the collation is the C or POSIX locale, GNU `sort` takes the `memcmp` branch and never touches a locale file; otherwise every comparison goes through `strcoll`.
The right-hand side of the diagram is the real cost of `LC_ALL=C`: the output order becomes a property of the bytes alone, which is stable across machines and wrong for a human.

## How it works

### Selecting the locale (POSIX.1-2024 XBD 8.2, XBD 7.2)

A C program starts in the "C" locale and only changes it by calling `setlocale` (setlocale(3), "On startup of the main program, the portable "C" locale is selected as default").
A utility that honors the environment calls `setlocale(LC_ALL, "")`, and the empty string means "take it from the environment" (POSIX.1-2024 XBD 7.1).
The precedence for each category is fixed by POSIX.1-2024 XBD 8.2:

1. `LC_ALL`, if defined and not null.
2. The category variable (`LC_COLLATE`, `LC_CTYPE`, `LC_MESSAGES`, `LC_MONETARY`, `LC_NUMERIC`, `LC_TIME`), if defined and not null.
3. `LANG`, if defined and not null.
4. An implementation-defined default.

"Defined and not null" matters: `LC_ALL=` (empty) is ignored and `LANG` decides, which the lab proves.
Values `C` and `POSIX` select the POSIX locale; a value that begins with a slash is the pathname of a compiled locale file "created in the output format used by the localedef utility" (XBD 8.2), so the locale name is also a file path, a fact the Security section returns to.
The POSIX locale is mandated on every conforming system and is identical to the C locale (POSIX.1-2024 XBD 7.2).
Its collation lists the portable characters in ASCII order and puts every other character after them "in ascending order according to their coded character set values" (XBD 7.3.2.6), and for a UTF-8 text the bytewise order equals the code point order, which the lab checks against `C.UTF-8`.

### What a collating locale costs

GNU `sort` decides once, at startup, whether the collation is "hard" (coreutils master `src/sort.c`, `main`):

```c
locale_ok = !! setlocale (LC_ALL, "");
...
hard_LC_COLLATE = hard_locale (LC_COLLATE);
```

`hard_locale` (gnulib `lib/hard-locale.c`) returns false only when the category name is exactly `"C"` or `"POSIX"`; any other name, including `C.UTF-8`, is hard.
The comparison function then branches (coreutils master `src/sort.c`, `compare`):

```c
else if (hard_LC_COLLATE)
  diff = xmemcoll0 (a->text, alen + 1, b->text, blen + 1);
else
  {
    diff = memcmp (a->text, b->text, MIN (alen, blen));
    if (!diff)
      diff = _GL_CMP (alen, blen);
  }
```

The same split exists per key in `keycompare` (comment in the source: "Locale-dependent string sorting.  This is slower than C-locale sorting, which is implemented below").
`xmemcoll0` (gnulib `lib/xmemcoll.c`) calls `memcoll0` and, if `errno` is set, prints "string comparison failed" with the advice "Set LC_ALL='C' to work around the problem." and exits (`collate_error`); `memcoll0` (`lib/memcoll.c`) returns 0 immediately when the two blocks are byte-equal and otherwise calls `strcoll` in a loop that steps over embedded NUL bytes (`strcoll_loop`); the sibling `memcoll` in the same file states the reason for that check: "strcoll is slow on many platforms, so check for the common case where the arguments are bytewise equal".
`sort --debug` reports which path was taken: "text ordering performed using simple byte comparison" versus "text ordering performed using %s sorting rules" (`src/sort.c`, `main`).
The `--help` text carries the same advice: "Set LC_ALL=C to get the traditional sort order that uses native byte values".

`strcoll` in glibc (`string/strcoll_l.c`, `__strcoll_l`) reads the locale's rule count and, for the C locale, returns before doing any work:

```c
uint32_t nrules = current->values[_NL_ITEM_INDEX (_NL_COLLATE_NRULES)].word;
...
if (nrules == 0)
  return STRCMP (s1, s2);
```

The C locale's table sets `_NL_COLLATE_NRULES` to 0 (glibc `locale/C-collate.c`).
For any locale with rules, the function walks both strings with `get_next_seq` and compares weights pass by pass (forward and backward rule sets), so a comparison can cost several table lookups per character instead of one byte compare.
musl has no collation at all: `__strcoll_l` is `return strcmp(l, r);` (musl `src/locale/strcoll.c`), so on Alpine `LC_ALL=C` removes no comparison cost.
musl also maps any locale name it cannot find to its built-in `C.UTF-8` data (`src/locale/locale_map.c`, `__get_locale`), and its default when nothing is set is `C.UTF-8` (musl wiki, "Default locale").

A comparison sort does about `n log2 n` comparisons, so a per-comparison penalty multiplies: for `n = 1,000,000` that is about 2.0e7 comparisons, and the measured gap in the Numbers table works out to roughly 95 ns of extra time per comparison for Apple `sort` and roughly 29 ns for GNU `sort 9.12` on the same machine (derived; merge sort does slightly fewer than `n log2 n` comparisons, so the true per-comparison figure is a little higher).

### Other sorts: Apple and FreeBSD

macOS `sort` is `2.3-Apple (201)` and its man page matches FreeBSD's: `--radixsort` "can only be used for trivial locales (C and POSIX)", and the NOTES section says "locale C is the fastest, then single-byte locales follow and multi-byte locales as the slowest" (FreeBSD 15.1 `sort(1)`, dated November 30, 2023).
That is consistent with the measurement below, where `C.UTF-8` is 4.1 times slower than `C` on Apple `sort` although both order bytes identically: `C.UTF-8` is not a "trivial locale".
The mechanism inside Apple's `sort` is not shown by the man page; the radix-sort eligibility is the documented part.

### Ordering contracts that need one collation

POSIX requires `sort` to compare with the current locale's collating sequence, and if that sequence is not a total order, to break ties byte-by-byte in the POSIX locale (POSIX.1-2024 XCU sort, DESCRIPTION; Austin Group Defect 1070 is applied per the `sort` CHANGE HISTORY).
`comm` and `join` read two files "ordered in the collating sequence" of their own locale; the result is unspecified or "might not be useful" if they are not (POSIX.1-2024 XCU comm, XCU join).
Both pages recommend `LC_ALL` or at least `LC_CTYPE` and `LC_COLLATE` set to `C` for pathnames, "since pathnames can contain byte sequences that do not form valid characters in some locales", and "in the POSIX locale each byte is a valid single-byte character" (XCU sort, APPLICATION USAGE).
The GNU manual makes the same point for `join`: "To avoid any locale-related issues, it is recommended to use the C locale for both commands" (coreutils master `doc/coreutils.texi`, node `Sorting files for join` under `join invocation`).

### Other tools in the pipeline

- GNU `grep` (master mirror, as of 2026-11): `initialize_unibyte_mask` builds a mask of bytes that are not single-byte characters; in a unibyte locale such as C the mask is 0 and `buf_has_encoding_errors` returns false without scanning (`src/grep.c`).
  In UTF-8 the mask is `0x80` repeated, `skip_easy_bytes` skips ASCII a machine word at a time, and each non-ASCII sequence goes through `imbrlen` (grep's wrapper around `mbrlen`), so ASCII-only data is cheap and non-ASCII data pays per sequence.
  Since 2.25 (2016-04-21) "In the C or POSIX locale, grep now treats all bytes as valid characters" (NEWS); in a UTF-8 locale an encoding error found before any output makes the file binary (NEWS 2.21, 2014-11-23) and prints "grep: FOO: binary file matches" since 3.5 (NEWS 3.5, 2020-09-27).
- `gawk` converts multibyte characters to wide characters unless run with `-b`/`--characters-as-bytes`, and for a single-character `RS` other than the default newline "setting LC_ALL=C in the environment will give you much better performance when reading records" (gawk manual, "Locales").
- GNU `tr` is byte oriented even in UTF-8: the manual's example of translating a two-byte o-umlaut to a two-byte L-with-stroke (written with literal characters there) is equivalent to `tr '\303\266' '\305\201'`, and the manual advises `LC_ALL=C tr` to avoid surprises (coreutils master `doc/coreutils.texi`, node `Character arrays` under `tr invocation`).
  POSIX says range expressions in `tr` have "unspecified behavior" outside the POSIX locale (XCU tr, `string1` ranges).
- GNU `cut -w` is faster when the blanks are ASCII, "you can efficiently search for ASCII blanks by invoking cut like LC_ALL=C cut" (coreutils master `doc/coreutils.texi`, `cut invocation`).
- The shell sorts pathname-expansion results with `LC_COLLATE` and applies it to bracket ranges: bash documents that in a non-C locale `[a-dx-z]` "might be equivalent to `[aBbCcDdxXyYz]`", introduces `globasciiranges` in 4.3 (NEWS, bash-4.3 section), and enables it by default in 5.0 (NEWS, bash-5.0 section); `bash 5.3` and `bash 3.2` expansion times are in the Numbers table.

### The two idioms, and what they leak

```sh
LC_ALL=C sort big.txt | LC_ALL=C uniq -c        # per stage: the assignment goes to that child only
export LC_ALL=C                                 # whole script: every later child inherits it
```

A prefix assignment on an external command is exported to that command and no further; `LC_ALL=C` alone, with the variable not previously exported, changes the shell's own variable and reaches no child until `export` (the lab prints `during=C after=none unexported=none exported=C`).
`export LC_ALL=C` at the top of a script is simpler and also changes `LC_MESSAGES`, `LC_NUMERIC`, and `LC_TIME` for every child, which is why the per-stage form is the safer default.

## Numbers and limits

Environment for every measured row: Apple M3 Pro, 12 cores, 36 GiB, macOS 27.3 (Darwin 27.3.0), `LANG=en_US.UTF-8` in the login shell, other build jobs running at the same time, so absolute times move by up to 2 x between runs (the GNU `C` row was 0.213 s on one run and 0.096 s on a later one) and only the ratios are stable.
Input: 1,000,000 lines, 16,888,887 bytes, letters plus a tab and a counter (generator below); wall time is the best of 3 runs of `sort` with stdout to `/dev/null`.
"Lab" means produced by `bench.sh` in the lab, re-run on 2026-11-29; "hand" means the same machine and input, timed with a best-of-3 wrapper outside the lab on 2026-11-28 and not repeated.

| Measurement | Value | Source |
| --- | --- | --- |
| Apple `sort` 2.3-Apple (201), `LC_ALL=C` | 0.300 s | lab `bench.sh` |
| Apple `sort`, `LC_ALL=en_US.UTF-8` | 2.206 s (7.4 x slower) | lab `bench.sh` |
| Apple `sort`, `LC_ALL=C.UTF-8` vs `C` | 1.076 s vs 0.282 s (3.8 x) | lab `bench.sh` |
| GNU `sort` 9.12 (Homebrew, macOS libc `strcoll`), `C` | 0.096 s | lab `bench.sh` |
| GNU `sort` 9.12, `en_US.UTF-8` | 0.667 s (6.9 x) | lab `bench.sh` |
| GNU `sort` 9.12, `C.UTF-8` vs `C` | 0.126 s vs 0.096 s (1.3 x) | lab `bench.sh` |
| GNU `sort` repeat run, `C` / `C.UTF-8` / `en_US.UTF-8` | 0.155 / 0.210 / 0.974 s (6.3 x) | hand |
| `sort words.txt \| uniq -c`, Apple tools, `C` vs `en_US.UTF-8` | 0.596 s vs 3.359 s | hand |
| BSD `grep -c 'ab.*cd'`, `C` vs `en_US.UTF-8` | 0.096 s vs 0.091 s (no effect) | hand |
| `gawk '{n+=length($1)}'`, `C` vs `en_US.UTF-8` | 0.129 s vs 0.161 s | hand |
| one-true-awk 20200816 regex match, `C` vs `en_US.UTF-8` | 0.509 s vs 0.629 s | hand |
| BSD `sed 's/[a-z]*q//'`, `C` vs `en_US.UTF-8` | 0.927 s vs 0.697 s (C slower: noise) | hand |
| `bash 5.3.15` `set -- *` over 50,000 files, `C` vs `en_US.UTF-8` | 0.073 s vs 0.156 s | hand |
| `bash 3.2.57` `set -- *` over 50,000 files, `C` vs `en_US.UTF-8` | 0.047 s vs 0.148 s | hand |
| 1,000 empty `sort </dev/null` starts, `C` vs `en_US.UTF-8` | 2.116 s vs 2.934 s; `/usr/bin/true` reversed (2.674 vs 1.928) | hand; no effect above noise |
| macOS locale data: `en_US.UTF-8/LC_COLLATE`, `C.UTF-8/LC_CTYPE` | 81,288 bytes, 53,064 bytes (no `LC_COLLATE` in `C.UTF-8`) | `ls -l /usr/share/locale` on this host |
| Comparisons for `n = 10^6` | about 2.0e7 (`n log2 n`) | arithmetic |
| `grep -i` in a multibyte locale | "typically 10 times faster" in 2.17 (2014-02-17) for patterns without `\` or `[`; up to 200 x slower than 2.16 in 2.17 for a non-UTF-8 multibyte locale, fixed in 2.18 (2014-02-20) | grep NEWS |
| `grep '[0-9]'` vs `[[:digit:]]` in a multibyte locale | equal since 3.1 (2017-07-02); "several times slower" before | grep NEWS 3.1 |
| Release that made the C locale 8-bit clean for grep | 2.25 (2016-04-21); musl did it in 1.1.11 | grep NEWS; musl wiki |
| `LC_ALL=C` effect on musl `sort` | none on collation: `strcoll` is `strcmp` | musl `strcoll.c` |
| glibc `strcoll` in the C locale | `nrules == 0`, immediate `strcmp` | glibc `strcoll_l.c`, `C-collate.c` |

No Linux machine was used, so no glibc `strcoll` timing is claimed: the GNU rows use GNU `sort` over the macOS C library.
The slowdown of a real `en_US.UTF-8` on glibc was not measured here and the note claims no figure for it; the mechanism (`nrules != 0`, the weight-table walk) is read from the glibc source above.

The generator used for `words.txt` (not part of the lab; the lab's own test uses a 20,000-line input):

```sh
awk 'BEGIN{s=12345; for(i=0;i<1000000;i++){ line=""; n=6+int(i%7); for(j=0;j<n;j++){ s=(s*1103515245+12345)%2147483648; c=int(s/65536)%52; line=line sprintf("%c", c<26?97+c:65+c-26)}; print line "\t" i}}' > words.txt
```

## Portability

Shell behavior, each row proved by the lab test named in the last column (the matrix runs it under every shell; this host ran it under native zsh with `LAB_SHELL=zsh`, all 16 tests `ok`):

| Behavior | POSIX sh, bash 3.2 and 5.x, zsh native and `--emulate sh`, dash, ksh93, mksh, yash, posh, BusyBox ash | Proof |
| --- | --- | --- |
| `LC_ALL=C cmd` exports to that external command only; `LC_ALL=C` alone reaches no child until `export` | same in every shell: required by POSIX.1-2024 XCU 2.9.1.2 ("the variable assignments shall be exported for the execution of the command"); ksh93 and Debian's mksh also run `setlocale` in the shell for prefix locale assignments and warn on stderr when the C library lacks that locale | lab `scope` and byte-sort tests |
| Pathname expansion under `LC_ALL=C` is byte order (`B D a c`) and `[a-z]` does not match `B` | same in every shell: XCU 2.14.3 sorts pathnames "according to the collating sequence in effect in the current locale", which under C is byte order | lab glob test, passed on 2026-12-06 under every shell of the Debian and Alpine matrix images and of the macOS host matrix |
| `${#x}` of a two-byte UTF-8 character under `LC_ALL=C` is 2 | same in every shell: XCU 2.6.2 defines the length "in characters", and in the POSIX locale each byte is a character; BusyBox ash counts bytes under `LC_ALL=C` (shell matrix finding) | lab `${#x}` test, passed on 2026-12-06 under every shell of the Debian and Alpine matrix images and of the macOS host matrix |
| `${#x}` under `C.UTF-8` | bash 3.2.57 and 5.3, zsh, and BusyBox ash 1.37.0: 1; dash 0.5.12 and Apple `/bin/dash` count bytes (2, `strlen` in `src/expand.c`), while dash 0.5.13 added multibyte character counting and returns 1 (measured on Homebrew dash 0.5.13.6 and asserted via `lab_dash_lineage`); Alpine mksh R59 2020/10/31 counts bytes (2, asserted); yash, posh, ksh93 and newer mksh: the lab tolerates 1 or 2 and the note makes no claim | lab `${#x}` test |

Tool behavior under `LC_ALL=C`:

| Tool | GNU coreutils / GNU grep / gawk | BSD and macOS | BusyBox | uutils | musl libc |
| --- | --- | --- | --- | --- | --- |
| `sort` collation | `memcmp` when `hard_locale` is false (`sort.c`) | radix sort allowed only for C and POSIX (FreeBSD `sort(1)`); `C.UTF-8` 3.8 x slower than `C` here | `strcoll` when built with `ENABLE_LOCALE_SUPPORT`, else `strcmp` (BusyBox `coreutils/sort.c`, mirror master, as of 2026-11) | byte comparison when the locale is C or POSIX; ICU collation (feature `i18n-collator`, in the `uu_sort` crate's `default` features) only for a UTF-8 locale that is not C, POSIX or `C.UTF-8` (uutils `uucore` `i18n/collator.rs`, `init_locale_collation`, main as of 2026-11) | `strcoll` is `strcmp`, no change (`strcoll.c`) |
| `sort` with `C.UTF-8` | still the `strcoll` path (`hard_locale` is true), 1.3 x on this host | slow path, 3.8 x here | BusyBox: `strcoll` of whatever the C library does; not measured | uutils: byte comparison, because `C.UTF-8` is not collated (the `collator.rs` comment says C.UTF-8 still uses byte comparison); not measured | `C.UTF-8` is the default locale |
| `grep` | skips the encoding check; C treats all bytes as valid since 2.25 | BSD grep: no effect on `ab.*cd` here | no locale code of its own: `findutils/grep.c` compiles the pattern with `xregcomp` and matches with `regexec`, so behavior is whatever the C library's regex does (BusyBox mirror master, as of 2026-11) | uutils coreutils does not ship `grep` | n/a |
| `awk length("e-acute")` under `C` | gawk 2, mawk 2 (lab) | one-true-awk 20200816: 2; other releases are not recorded and the lab tolerates 1 or 2 | BusyBox awk 2 (lab) | n/a | n/a |
| `awk length` under `C.UTF-8` | gawk 1 (lab) | one-true-awk 20200816: 2 (measured here) | always bytes: the `F_le` case of `editors/awk.c` ends in `R_d = strlen(L.s)` (BusyBox mirror master, as of 2026-11) | n/a | n/a |
| `tr` ranges | byte-oriented even in UTF-8 (coreutils manual) | unspecified outside the POSIX locale (XCU tr) | byte tables: `coreutils/tr.c` keeps 256-entry vectors and contains no locale call, only the comment "In POSIX locale, these are the same" on `-C` versus `-c` (BusyBox mirror master, as of 2026-11) | byte sequences: `tr.rs` reads its operands with `os_str_as_bytes`, and its comment on the undocumented GNU `-A` says "Our classes are ASCII-only anyway" (uutils main, as of 2026-11) | n/a |

This host ran the awk test with gawk 5.4.2 and one-true-awk 20200816 only; cells that no source or lab run supports are not claimed.
BusyBox `awk` therefore does not change with `LC_ALL`, so adding `LC_ALL=C` to it buys nothing and a multibyte `length` is always a byte count there.

## Worked example

The lab is [lab](../labs/16-lc_all-c-for-speed/): `bench.sh` times `sort` under `C` and another locale, `lcdemo.sh` proves the `comm` mismatch and the assignment scope, `localeprobe.c` prints what `setlocale` made of the environment, and `walltime.c` is the best-of-N timer.

`bench.sh`, verbatim from the lab:

```sh
#!/bin/sh
# bench: time sort over one input file under LC_ALL=C and under another locale, best of N runs each.
# Usage: bench.sh WALLTIME INPUT LOCALE [N]
#   WALLTIME  path of the compiled walltime helper (walltime.c)
#   INPUT     file to sort; LOCALE is the locale to compare against C (for example en_US.UTF-8)
# Prints: sort C=<seconds> <LOCALE>=<seconds> ratio=<LOCALE time / C time>
set -eu

walltime=${1:?usage: bench.sh WALLTIME INPUT LOCALE [N]}
input=${2:?input file required}
locale=${3:?locale required}
runs=${4:-3}

t_c=$("$walltime" "$runs" "$input" env LC_ALL=C sort)
t_l=$("$walltime" "$runs" "$input" env LC_ALL="$locale" sort)
awk -v c="$t_c" -v l="$t_l" -v loc="$locale" 'BEGIN { printf "sort C=%s %s=%s ratio=%.1f\n", c, loc, l, (c > 0 ? l / c : 0) }'
```

Run on this host (best of 3, 1,000,000 lines):

```console
$ cc -O2 -o walltime walltime.c
$ ./bench.sh ./walltime words.txt en_US.UTF-8 3
sort C=0.300 en_US.UTF-8=2.206 ratio=7.4
$ PATH=/opt/homebrew/opt/coreutils/libexec/gnubin:$PATH ./bench.sh ./walltime words.txt en_US.UTF-8 3
sort C=0.096 en_US.UTF-8=0.667 ratio=6.9
```

The mismatch, as a simplified excerpt of the `comm-mismatch` and `comm-consistent` modes of `lcdemo.sh`:

```sh
printf 'a\nB\nc\nD\n' | LC_ALL=C sort -f >f1     # case-folding order: a B c D
printf 'B\nD\n' >f2
LC_ALL=C comm -12 f1 f2                            # a byte-comparing comm: prints nothing
printf 'a\nB\nc\nD\n' | LC_ALL=C sort >f1        # byte order: B D a c
printf 'B\nD\n' | LC_ALL=C sort >f2
LC_ALL=C comm -12 f1 f2                            # prints B and D
```

Output the lab asserts, from the `bats` run on this host (16 tests, all `ok`):

```console
$ ./lcdemo.sh comm-mismatch "$dir"
f1=a B c D common=0
$ ./lcdemo.sh comm-consistent "$dir"
f1=B D a c common=2
$ ./lcdemo.sh scope
during=C after=none unexported=none exported=C
$ LC_ALL=C LC_COLLATE=C.UTF-8 LANG=C.UTF-8 ./localeprobe
LC_COLLATE=C LC_CTYPE=C MB_CUR_MAX=1 strcoll_a_B=1 strcmp_a_B=1
```

The ordering itself, measured here with both Apple `sort` and GNU `sort 9.12` (they agree) on the ten lines `b A a B _x -y e-acute e f Z`:

| Locale | Output order |
| --- | --- |
| `C`, `C.UTF-8` | `-y A B Z _x a b e f` then e-acute |
| `en_US.UTF-8` | `_x -y a A b B e` then e-acute then `f Z` |

## Pitfalls

> [!warning] Two collations in one pipeline
> Trigger: one stage runs `sort` under the login locale and the next stage (`comm`, `join`, `uniq`, a merge in `awk`) under another, or `sort -f` feeds a byte-comparing consumer.
> Symptom: no error and no warning on the consumer side; matching lines are reported as unique to one file (the lab's `common=0` case).
> Fix: set the same `LC_ALL` on every stage that shares an order, and prefer `C` so the order does not depend on installed locale files.
> POSIX documents the hazard in XCU comm and XCU join, and the coreutils manual shows the `LC_ALL=C` triple for `join`.

> [!warning] Setting only `LC_COLLATE`
> Trigger: a script exports `LC_COLLATE=C` while the user's environment already has `LC_ALL=en_US.UTF-8`.
> Symptom: the setting has no effect, because `LC_ALL` has precedence (XBD 8.2); a mismatched `LC_CTYPE` adds undefined behavior.
> Fix: use `LC_ALL=C`, as the coreutils manual footnote says ("Setting only LC_COLLATE has two problems"); the Linux kernel `Makefile` does the opposite and deliberately `unexport LC_ALL` before exporting `LC_COLLATE=C` and `LC_NUMERIC=C`, with the comment "Avoid funny character set dependencies".

> [!warning] `LC_ALL=C` on text a person reads
> Trigger: an exported `LC_ALL=C` in a script that also formats UTF-8 names, aligns columns, or counts characters.
> Symptom: `${#x}` is 2 for one accented letter (lab-proved), `cut -c1` splits a character (`c3` alone, measured), `grep '^[[:alpha:]]$'` does not match it (measured 0 under `C`, 1 under `C.UTF-8`), `sed 's/./X/g'` turns it into `XX`, and `grep -i` and `sort -f` fold only ASCII.
> Fix: apply `C` per stage to the machine-oriented parts, and keep the display step in the user's locale.

> [!warning] Expecting a speedup that is not there
> Trigger: adding `LC_ALL=C` to a `grep`, `sed` or `awk` stage on ASCII data, to a stage on musl, or to a short command.
> Symptom: no change; on this host BSD `grep -c 'ab.*cd'` ran 0.096 s versus 0.091 s, and 1,000 process starts differed by less than the noise between runs.
> Fix: measure first (see [[Measuring-with-hyperfine]]) and find the actual bottleneck; on musl `strcoll` is already `strcmp`, and an I/O-bound stage will not speed up ([[IO-Bound-versus-CPU-Bound-Stages]]).

> [!warning] `C.UTF-8` is not `C`
> Trigger: choosing `C.UTF-8` "because it is also bytewise".
> Symptom: GNU `sort` still takes the `strcoll` path because `hard_locale` only treats the exact names `C` and `POSIX` as simple (1.3 x on this host), and Apple `sort` loses radix sort (3.8 x).
> Fix: use `C` where order or speed is the goal; use `C.UTF-8` only when you need UTF-8 decoding with code point order.
> The behavior is implementation-specific: uutils `sort` keeps byte comparison for `C.UTF-8` (as of 2026-11), so a `C.UTF-8` speed result measured on GNU or Apple `sort` does not transfer.

> [!warning] Silent fallback to C
> Trigger: a container image without the `en_US.UTF-8` locale files, running a script tested on a laptop.
> Symptom: `setlocale` fails and the program continues in the C locale; GNU `sort` only says "failed to set locale" under `--debug` (`src/sort.c`, `main`), so the order differs from the developer's output and golden files flake.
> Fix: state the intended collation in the script (`LC_ALL=C` for byte order, or install the locale and pin it), as Git's test harness does by exporting `LANG=C` and `LC_ALL=C` (`t/test-lib.sh`).

> [!warning] Binary-file false positives in a UTF-8 locale
> Trigger: `grep` over logs that contain a stray Latin-1 byte.
> Symptom: "grep: FOO: binary file matches" (the stderr wording since grep 3.5) and missing lines; the encoding check is why (`buf_has_encoding_errors`).
> Fix: `LC_ALL=C grep` treats every byte as a character (since 2.25), or use `grep -a` when the whole file is text.

> [!warning] Assignment scope
> Trigger: `LC_ALL=C` on its own line followed by `sort`, in a shell where `LC_ALL` was not already exported.
> Symptom: `sort` still runs in the user's locale, because the assignment did not reach the child (lab `scope` test: `unexported=none`).
> Fix: `export LC_ALL=C`, or prefix the command.

## Security and robustness

- The locale name is attacker-reachable input when an environment is forwarded (`ssh` `SendEnv`, `sudo` environment keeping, CGI); POSIX lets a value that begins with a slash be a path to a compiled locale file in `localedef` output format (XBD 8.2).
  CVE-2014-0475 (published 2014-07-29, NVD) was exactly this class: directory traversal in glibc before 2.20 through "a .. (dot dot) in a LC_*, LANG, or other locale environment variable", allowing bypass of `ForceCommand` restrictions.
  musl's loader forbids a slash or a leading dot in a locale name (such a name is replaced by `C.UTF-8`) and ignores `MUSL_LOCPATH` when `libc.secure` is set (`locale_map.c`, `__get_locale`).
  A script run with elevated privilege should reset the locale explicitly (`LC_ALL=C`) rather than inherit it.
- A bracket range is a locale-dependent set outside C, so input validation such as `case $x in *[!a-z]*)` can accept or reject different bytes on different hosts (bash manual: `[a-dx-z]` "might be equivalent to `[aBbCcDdxXyYz]`"; POSIX XCU tr: unspecified outside the POSIX locale).
  Validate under `LC_ALL=C` with explicit ranges, or with `globasciiranges` in bash 4.3 and later.
- `sort -u` deduplicates by collation, so where the collating sequence is not a total order, lines that are different bytes can be treated as duplicates (XCU sort, APPLICATION USAGE); a deduplicated allowlist or denylist built that way can lose entries.
  `LC_ALL=C sort -u` compares bytes only.
- POSIX recommends the C locale for sorting, joining and grepping pathnames because a filename can hold byte sequences that are not valid characters in a given locale (XCU sort, comm, join, grep, APPLICATION USAGE).
  Under `C` every byte is a valid character, so no filename can make `grep` classify the data as binary or make a utility reject it.
- Robustness cost of `LC_ALL=C` as a global: messages revert to English (`LC_MESSAGES`), number formats use `.` (`LC_NUMERIC`), and date names are English; that is usually the wanted behavior for logs and parsers.

## The principal's view

The decision is a contract about ordering, not a tuning flag.
For machine pipelines (log keys, IDs, paths, join keys, deduplication) bytewise order is the only order that is the same on a laptop, in a minimal container, on Alpine and on a CI runner, so `LC_ALL=C` buys reproducibility first and speed second.
The speed is real when the stage is `sort`, `join`, `comm` or `uniq` over millions of lines on a glibc or BSD system, where collation is on the critical path, and absent where it is not (musl, I/O-bound stages, small inputs, `grep` on ASCII).

The trade-off is semantic: byte order is not dictionary order, case folding is ASCII only, and every character count is a byte count.
Apply it per stage, document it at the interface ("sorted bytewise"), put the same `LC_ALL` in every producer and consumer of a sorted file, and never export it globally in a script that formats user text.

Past a point the shell is the wrong tool: when a job is bound by sort comparisons, a single pass with a hash table, an external merge sort tuned for the data ([[External-Merge-Sort]]), or a compiled program that compares raw bytes beats tuning locale variables; see [[Big-Data-Pipelines]], [[Shell-versus-Python-versus-Compiled-Benchmarks]] and [[When-to-Stop-Writing-Shell]].
Before adding `LC_ALL=C` for speed, measure with the cost model in [[Shell-Cost-Model]] and report the number, because on musl and for `grep` the answer is "no change".

## Interview questions

> [!question] L5: Why is `LC_ALL=C sort` faster than `sort` on a typical Linux box?
>
> > [!success]- Answer
> > In the C locale GNU `sort` compares lines with `memcmp`, and in any other locale it calls `strcoll` for every comparison.
> > `strcoll` in glibc returns `strcmp` immediately only when the locale has no collation rules (`nrules == 0`); otherwise it walks weight tables.
> > A sort does about `n log2 n` comparisons, so the per-comparison difference multiplies.
> >
> > Follow-up: What does `sort --debug` print to show which path was taken?

> [!question] L5: In what order do `LC_ALL`, `LC_COLLATE` and `LANG` apply?
>
> > [!success]- Answer
> > `LC_ALL` first if it is set and not null, then the category variable, then `LANG`, then an implementation default (POSIX.1-2024 XBD 8.2).
> > An empty `LC_ALL` is ignored.
> >
> > Follow-up: A script exports `LC_COLLATE=C` but the order does not change; why?

> [!question] L5: Predict the output of `printf 'b\nA\na\nB\n' | LC_ALL=C sort | tr '\n' ' '`, and of the same pipeline under `en_US.UTF-8`.
>
> > [!success]- Answer
> > Under `C` it prints `A B a b`, because uppercase letters have smaller byte values than lowercase.
> > Under `en_US.UTF-8` on GNU and Apple `sort` it prints `a A b B`, the dictionary order measured in the lab table.
> > The second result depends on the installed locale; on musl or a container without the locale it is the `C` answer again.
> >
> > Follow-up: How would you detect which of the two orders your `sort` is using?

> [!question] L6: This script reports no common lines, but both files contain `B`. Find the bug.
> ```sh
> sort -f a.txt > a.s
> LC_ALL=C sort b.txt > b.s
> LC_ALL=C comm -12 a.s b.s
> ```
>
> > [!success]- Answer
> > `a.s` is in case-folded order while `comm` compares bytes, so the merge walk sees `a` after `B` and skips matches without an error.
> > The three commands must share one collation: `LC_ALL=C sort` for both files, then `LC_ALL=C comm`.
> > POSIX says the result is unspecified or "might not be useful" when the inputs are not in the order `comm` expects (XCU comm).
> >
> > Follow-up: How would you make this failure loud instead of silent?

> [!question] L6: Why does `LC_ALL=C` not speed up `sort` on Alpine?
>
> > [!success]- Answer
> > musl implements `strcoll` as `strcmp` (`src/locale/strcoll.c`), so there is no collation cost to remove.
> > Unknown locale names fall back to the built-in `C.UTF-8` data (`locale_map.c`).
> > The decoding side of `LC_CTYPE` can still change, which affects tools that decode characters.
> >
> > Follow-up: What does `LC_ALL=C` still change on Alpine that a script might depend on?

> [!question] L6: Why is `C.UTF-8` slower than `C` for GNU `sort` if both order bytes the same way?
>
> > [!success]- Answer
> > gnulib `hard_locale` returns false only for the exact names `C` and `POSIX`, so `C.UTF-8` takes the `xmemcoll0` and `strcoll` path.
> > The ordering agrees with bytes (UTF-8 byte order equals code point order, which the lab checks), but the path cost remains: 1.3 x here for GNU `sort`, 3.8 x for Apple `sort`.
> >
> > Follow-up: When is `C.UTF-8` still the right choice?

> [!question] L7+: A nightly 2 billion line dedupe must get 3 x faster; is `LC_ALL=C` the answer?
>
> > [!success]- Answer
> > It is one step: bytewise comparison removes the `strcoll` multiplier, but at that size the job is dominated by I/O, the external merge passes, and temporary space.
> > Measure with a profile before and after, check [[IO-Bound-versus-CPU-Bound-Stages]], tune `sort -S`, `--parallel` and `-T`, and consider a hash-based dedupe if exact sorted output is not required.
> > Pin `LC_ALL=C` on every stage so the output is reproducible across hosts, and document that the file is bytewise sorted.
> >
> > Follow-up: What would change the answer if the downstream consumer is `join` on a human-sorted file?

> [!question] L7+: Design a policy for locale handling in a shell codebase used by 200 engineers.
>
> > [!success]- Answer
> > Separate machine pipelines from user-facing output: machine stages use `LC_ALL=C` as a per-command prefix, user-facing stages inherit the user's locale.
> > Every sorted artifact documents its collation; tests pin `LC_ALL=C` (as Git's `t/test-lib.sh` does) so results do not depend on the runner image.
> > Lint for bare `export LC_ALL=C` at the top of scripts that also format text, and for `LC_COLLATE` set without `LC_ALL`.
> > Measure before adding it for speed and record the number in the commit message.
> >
> > Follow-up: How does the policy change for scripts that run with elevated privilege?

> [!question] L7+: Explain how a locale name can become a security bug.
>
> > [!success]- Answer
> > POSIX lets a locale value that begins with a slash name a compiled locale file (`localedef` output format), and implementations map other names to files under a locale path.
> > CVE-2014-0475 was a directory traversal in glibc before 2.20 through `..` in `LC_*` or `LANG`, which let an attacker who controlled forwarded environment variables bypass `ForceCommand`.
> > musl rejects slashes and a leading dot and ignores `MUSL_LOCPATH` for secure processes.
> > The defense is to reset or whitelist forwarded locale variables and to set `LC_ALL=C` explicitly for privileged scripts.
> >
> > Follow-up: Which environment-forwarding settings would you audit first?

## Related

Prerequisites: [[Big-Data-Pipelines]]

Next: [[IO-Bound-versus-CPU-Bound-Stages]]

See also: [[Shell-Cost-Model]], [[Measuring-with-hyperfine]], [[Fork-Avoidance]], [[while-read-Loops-versus-Single-Pass-Tools]], [[Shell-versus-Python-versus-Compiled-Benchmarks]], [[When-to-Stop-Writing-Shell]], [[Locale-and-LC_ALL]], [[Unicode-and-UTF-8-in-Text-Tools]], [[join-and-comm]], [[grep-in-Depth]], [[awk-Implementations]], [[sort-Keys-and-Stability]], [[External-Merge-Sort]], [[uniq-and-Counting]], [[Pathname-Expansion]], [[Environment-Variables-and-Inheritance]], [[Simple-Commands-and-Assignment-Prefixes]]

## Further reading

- POSIX.1-2024 XBD 8.2 Internationalization Variables - the precedence rule and the meaning of `C` and `POSIX`: https://pubs.opengroup.org/onlinepubs/9799919799/basedefs/V1_chap08.html
- POSIX.1-2024 XBD 7 Locale, sections 7.2 and 7.3.2.6 - what the POSIX locale guarantees about collation: https://pubs.opengroup.org/onlinepubs/9799919799/basedefs/V1_chap07.html
- POSIX.1-2024 XCU `sort`, `comm`, `join` - the collating-sequence contract and the pathname advice: https://pubs.opengroup.org/onlinepubs/9799919799/utilities/sort.html
- GNU coreutils `src/sort.c` - the `hard_LC_COLLATE` split between `memcmp` and `xmemcoll0`: https://raw.githubusercontent.com/coreutils/coreutils/master/src/sort.c
- gnulib `lib/memcoll.c` and `lib/hard-locale.c` - the byte-equality fast path and the exact-name test for the simple locales: https://raw.githubusercontent.com/coreutils/gnulib/master/lib/memcoll.c
- glibc `string/strcoll_l.c` and `locale/C-collate.c` - why the C locale is a `strcmp`: https://sourceware.org/git/?p=glibc.git;a=blob_plain;f=string/strcoll_l.c;hb=HEAD
- musl `src/locale/strcoll.c` and `locale_map.c`, and the musl "functional differences from glibc" page - no collation, C.UTF-8 default: https://wiki.musl-libc.org/functional-differences-from-glibc.html
- GNU grep `NEWS` and `src/grep.c` - the C-locale 8-bit rule and the encoding-error scan: https://raw.githubusercontent.com/gnu-mirror-unofficial/grep/master/NEWS
- gawk manual, "Locales" - why `LC_ALL=C` speeds up record splitting: https://raw.githubusercontent.com/gnu-mirror-unofficial/gawk/master/doc/gawk.texi
- bash manual and NEWS - `globasciiranges`, introduced in 4.3 and default on in 5.0: https://raw.githubusercontent.com/gnu-mirror-unofficial/bash/master/doc/bashref.texi
- FreeBSD `sort(1)` - radix sort only for trivial locales and the locale performance note: https://man.freebsd.org/cgi/man.cgi?query=sort&sektion=1&format=html
- NVD CVE-2014-0475 - locale-name directory traversal in glibc: https://services.nvd.nist.gov/rest/json/cves/2.0?cveId=CVE-2014-0475
- Linux kernel top-level `Makefile` - a production example of pinning `LC_COLLATE` and `LC_NUMERIC`: https://raw.githubusercontent.com/torvalds/linux/master/Makefile
