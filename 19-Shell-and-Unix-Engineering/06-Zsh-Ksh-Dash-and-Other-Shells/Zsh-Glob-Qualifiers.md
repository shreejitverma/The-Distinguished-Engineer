---
type: concept
track: [sde, distinguished]
level:
status: solid
last_reviewed:
sources:
  - "https://raw.githubusercontent.com/zsh-users/zsh/zsh-5.9/Doc/Zsh/expn.yo"
  - "https://raw.githubusercontent.com/zsh-users/zsh/zsh-5.9/Doc/Zsh/options.yo"
  - "https://raw.githubusercontent.com/zsh-users/zsh/zsh-5.9/Src/glob.c"
  - "https://raw.githubusercontent.com/zsh-users/zsh/zsh-5.9/Src/subst.c"
  - "https://raw.githubusercontent.com/zsh-users/zsh/zsh-5.9/Src/cond.c"
  - "https://raw.githubusercontent.com/zsh-users/zsh/zsh-5.9/Src/options.c"
  - "https://raw.githubusercontent.com/zsh-users/zsh/zsh-5.9/Src/sort.c"
  - "https://raw.githubusercontent.com/zsh-users/zsh/zsh-5.9/Src/utils.c"
  - "https://raw.githubusercontent.com/zsh-users/zsh/zsh-5.9/NEWS"
  - "https://raw.githubusercontent.com/zsh-users/zsh/zsh-5.0.0/Doc/Zsh/expn.yo"
  - "https://raw.githubusercontent.com/zsh-users/zsh/zsh-5.3/Doc/Zsh/expn.yo"
  - "https://raw.githubusercontent.com/zsh-users/zsh/zsh-5.0.8/Doc/Zsh/expn.yo"
  - "https://raw.githubusercontent.com/zsh-users/zsh/zsh-5.9/Src/lex.c"
  - "https://pubs.opengroup.org/onlinepubs/9799919799/utilities/V3_chap02.html"
  - "https://pubs.opengroup.org/onlinepubs/9799919799/utilities/find.html"
---

# Zsh Glob Qualifiers

> [!summary] Claim
> A glob qualifier list is a parenthesised suffix on a zsh filename pattern that turns the shell itself into a small `find`: it filters, orders, slices, and rewrites the matched names with one `lstat` per candidate and no fork, at the price of a syntax that exists only in zsh and an `e` qualifier that runs arbitrary shell code.

Part of [Zsh, Ksh, Dash, and Other Shells](README.md) in [Shell and Unix Engineering](../README.md).

## TL;DR

- Mechanism: `zglob()` splits a trailing `(...)` off the pattern, turns it into a chain of `struct qual` tests plus global flags, matches names with `readdir`, applies the tests to each candidate's `lstat` result, then sorts every survivor and slices the list (zsh-5.9 `Src/glob.c`, `zglob`, `insert`, `scanner`).
- Rule: letters inside one set are ANDed, comma-separated sets are ORed, `^` negates what follows, `-` makes the tests look through symlinks, and `N`, `D`, `M`, `T`, `n`, `o`, `O`, `[a,b]`, `P`, and `Y` apply to the whole pattern whichever set they sit in (zsh-5.9 `Doc/Zsh/expn.yo`, Glob Qualifiers).
- Trap: without `N` an unmatched pattern is a fatal `no matches found` error in zsh, `m+7` means at least eight whole days, `r` tests the owner's mode bit rather than `access(2)`, and `$~var` with attacker-chosen text can execute code through `(e:...:)`.
- Portability: qualifiers are zsh-only; POSIX requires `(` to be quoted (POSIX.1-2024 XCU 2.2), so dash, bash, yash, posh, and BusyBox ash reject `*(.)` with a syntax error, ksh93 and mksh read it as the unrelated ksh `*(pattern-list)`, and `zsh --emulate sh` rejects it too.
- When not to use it: in any script whose shebang is `/bin/sh` or that CI runs under dash, and for anything that must stay correct against concurrent writers, where you want `find -exec` or a program with `openat` and `fstat`.

## Mental model

```mermaid
flowchart TD
  W["word with an unquoted<br/>*, (, |, <, [ or ?"] --> Z["zglob in glob.c"]
  Z --> C["checkglobqual<br/>does the last ) close a qualifier list?"]
  C -->|"bare list or (#q...)"| P["parse the list right to left<br/>struct qual chain + gf_ flags"]
  C -->|"no"| S
  P --> S["scanner: readdir each directory<br/>match one path component at a time"]
  S --> I["insert: one lstat per candidate<br/>AND inside a set, OR across sets"]
  I --> M["matchbuf: name + size, times, links"]
  M --> Q["qsort every survivor<br/>then apply the [beg,end] slice"]
  Q --> A["P words added, then the words<br/>replace the pattern in argv"]
```

The shell recognises a word containing an unquoted pattern character and hands it to `zglob`, which first asks `checkglobqual` whether the last parenthesised group is a qualifier list or part of the pattern (an alternation such as `(a|b)` is not).
If it is a list, it is parsed into a chain of tests and a few global flags, and the remaining text is parsed as an ordinary pattern.
`scanner` then walks the directory tree one path component at a time, and for each name that matches the final component `insert` runs the lstat-based tests, keeping the name only if one OR-set passes completely.
Survivors are collected with the stat fields the sort keys need, sorted all at once, cut down by the bracketed subscript, and spliced into the argument list in place of the pattern.

## How it works

### Where it sits

Filename generation is the last of the five expansion steps and "is always done last" (zsh-5.9 `Doc/Zsh/expn.yo`, Description).
A word is a pattern if it contains an unquoted `*`, `(`, `|`, `<`, `[`, or `?`; with `EXTENDED_GLOB`, `^` and `#` count as well (`expn.yo`, Filename Generation).
That list contains `(`, which POSIX does not: POSIX.1-2024 XCU 2.14.1 names exactly three special pattern characters, `?`, `*`, and `[`, and XCU 2.2 says `(` and `)` must be quoted to represent themselves.
So a shell that follows the standard has already failed at tokenisation before any qualifier is considered (POSIX.1-2024 XCU 2.2, 2.3).
`globlist()` in `Src/subst.c` walks the word list and calls `zglob()` for each word; `[[ ... ]]` reaches the same code through `cond_subst()` in `Src/cond.c`, but only when the string ends in `(#q...)`.

`zglob()` returns at once, leaving the word alone, if `GLOB` is unset, the word has no pattern characters, or `EXEC` is unset (`setopt noglob`, `set -f`, and `zsh -n` all land here).
`noglob cmd` suppresses it for one command, and quoting removes the pattern characters before `zglob` sees them.

### Recognising the qualifier list

`checkglobqual(str, len, nobareglob, &s)` requires the word to end in `)`, then scans backwards to the matching `(` (`Src/glob.c`).
A `|`, a nested `)`, or (with `EXTENDED_GLOB`) a `~` anywhere inside sets `nobareglob`, which disqualifies the bare form.
So `(a|b)` stays a pattern, `file(1)` is a qualifier list containing the unknown letter `1`, and doubling the parentheses, `((1))`, forces a pattern group (`expn.yo`).
A list that starts with `(#q` is accepted as long as its parentheses balance, whatever it contains, but only with `EXTENDED_GLOB`.

Whether the bare form is allowed at all is the option `BARE_GLOB_QUAL`, declared `OPT_EMULATE|OPT_ZSH` in `Src/options.c`: on in native zsh, off under `emulate sh`, `ksh`, and `csh`.
`zglob` loops while either form is possible and finds groups from the right.
After the first group is found it sets `nobareglob = 1`, so any further group must be `(#q...)`, and the chained groups are merged by AND (a comment in the loop notes "we are searching for sets of qualifiers from the right").
If either side has comma alternatives, the merge distributes into the full cross product of OR-sets; otherwise the chains are simply concatenated.

### Parsing the list

Each letter becomes a `struct qual`: a function pointer, a numeric `data`, an optional string `sdata`, a `sense` (bit 0: negate, bit 1: follow links), and for sizes and times a `range` (`<`, `=`, `>`) and a unit.
The parser is one `switch` per character:

- `^` toggles `sense` bit 0 and `-` toggles bit 1; both persist for the rest of the comma-separated set, and a comma resets `sense` to 0.
- A comma starts a new OR-alternative (`qo->or = qn`).
- `:` ends the test letters; the rest of the parentheses is a history-style modifier chain (`:t`, `:s/a/b/`, `:u`), concatenated across groups and applied to each surviving name by `modify()` after the tests.
- `M`, `T`, `N`, `D`, `n` set per-pattern globals `gf_markdirs`, `gf_listtypes`, `gf_nullglob`, `gf_noglobdots`, and `gf_numsort`; `Y` sets `shortcircuit`; `o` and `O` append to `gf_sortlist`; `[...]` is parsed with the array-subscript code (`getindex`) into `first` and `end`; `P` appends a word to `gf_pre_words` or, when negated, `gf_post_words`.
  These ignore which OR-set they appear in, as the manual says.
- Everything else (`.`, `/`, `@`, `=`, `p`, `*`, `%`, `r`, `w`, `x`, `A`, `I`, `E`, `R`, `W`, `X`, `s`, `S`, `t`, `f`, `F`, `d`, `l`, `U`, `G`, `u`, `g`, `a`, `m`, `c`, `L`, `e`, `+`) selects a test function (`qualisreg`, `qualflags`, `qualmodeflags`, `qualsize`, `qualtime`, `qualsheval`, and so on).
- An unknown letter is `zerr("unknown file attribute: %c")`; a repeated sort key is `doubled sort specifier`; more than twelve sort keys is `too many glob sort specifiers`.

Numbers go through `qgetnum`, a plain decimal accumulator that reports `number expected` on a missing digit.
`u` and `g` accept a numeric id or a delimited name resolved with `getpwnam`/`getgrnam` when the build has them.
`f` goes through `qgetmodespec`, which turns either an octal form (`=`, `+`, `-`, with `?` for "do not care") or a `u`/`g`/`o`/`a` form (`go-rwx`, `u+x`) into a pair of masks, the bits that must be set and the bits that must be clear; the test is `(mode & yes) == yes && !(mode & no)`.

### Scanning and the stat per candidate

After the qualifier text is cut off, the rest is parsed by `parsepat` and `scanner()` walks it one path component at a time.
A component with no pattern characters is appended to the path buffer; any other component is matched by `opendir`/`readdir` (`zreaddir`) against the pattern, so a directory is read only when its component has a wildcard.
When the path would reach `PATH_MAX`, the scanner `chdir`s into the directory and continues with a short relative path (`lchdir` in `scanner`), and `statfullpath` copies into a `PATH_MAX+1` buffer.

For each name matching the last component `scanner` calls `insert(name, 1)`.
Without qualifiers and without `M` or `T`, `insert` performs no stat at all for those names.
With qualifiers it calls `statfullpath(name, &buf, 1)`, which is an `lstat`.
The `-` toggle sets `sense & 2` on a test, and only then does `insert` call `stat` into a second buffer; if the entry is not a symlink the first buffer is copied, and if `stat` fails (a dangling link) the `lstat` result is used, which is why `*(-@)` lists broken links (`expn.yo`: "any symbolic link for whose target the `stat` system call fails ... is treated as a file in its own right").
So the system-call cost of a qualified glob is one `lstat` per candidate, plus one `stat` per symlink candidate when `-` is active.
That is derived from reading `insert`; it was not traced with `strace` or `dtruss` for this note.

The tests run in list order inside a set.
For each test the code evaluates `(!func(...) ^ sense) & 1`; a failing positive or a passing negated test sends control to the next OR-set, and when there is none the name is dropped.
Because a set stops at its first failing test, put cheap tests (`.`, `/`) before expensive ones (`e`, `F`) in the same set.

### The test functions worth knowing

- File types use `S_ISREG`, `S_ISDIR`, `S_ISLNK`, `S_ISFIFO`, `S_ISSOCK`, `S_ISBLK`, and `S_ISCHR` on the stat result (`qualisreg` and friends); `*` is `S_ISREG(mode) && (mode & S_IXUGO)`, so it means "regular file with any execute bit", not "executable by me" (`qualiscom`).
- `r w x A I E R W X s S t` are `qualflags`: `mode_to_octal(st_mode) & bit` with the bits 0400, 0200, 0100, 0040, 0020, 0010, 0004, 0002, 0001, 04000, 02000, 01000 (`Src/utils.c`, `mode_to_octal`).
  The source comment on `r` says "readable by current process", but the code tests the owner's bit only, and the manual calls it "owner-readable files (0400)".
  `access(2)` is never called.
- `F` is `qualnonemptydir`: not a directory means false; `st_nlink > 2` means true without reading it; otherwise `opendir` and `readdir` until an entry other than `.` and `..` is found.
  Negation is why `(^F)` also matches every non-directory and `(/^F)` is the way to say "empty directory".
- `L` scales the file size up before comparing: `p` adds 511 and divides by 512, `k` adds 1023 and divides by 1024, `m` uses 1048575 and 1048576, `g` and `t` exist only when `zlong` is 64-bit (`qualsize`).
  Rounding up is why `Lk1` matches a 1-byte and a 1024-byte file, and `Lk-1` matches only zero-length files.
  `Lp` is the same unit as POSIX `find -size n` (512-byte blocks, rounded up; POSIX.1-2024 `find`).
- `a`, `m`, `c` compute `diff = now - st_xtime` in seconds and divide by 86400 (`d`, default), 3600 (`h`), 60 (`m`), 604800 (`w`), 2592000 (`M`, 30 days), or 1 (`s`) with C integer division, then compare: `-n` is `diff < n`, `+n` is `diff > n`, none is `diff == n` (`qualtime`).
  The truncation is the same "remainder discarded" rule POSIX gives `find -mtime` (POSIX.1-2024 `find`), so `m-1` is `find -mtime -1`.
  It also means `m+7` is "at least eight whole days old", and `m7` is "between 7 and 8 days".
- `e:string:` and `+func` run `qualsheval`: parse the string with `parse_string`, unset `reply`, set `REPLY` to the candidate name, push `globqual` on `zsh_eval_context`, `execode` it in the current shell, restore `lastval`, and accept the name if the status was 0.
  Afterwards `reply` (array or scalar) or `REPLY` becomes the word or words inserted instead of the name, so the code can rewrite the result.
  The string is re-parsed on every call, which is part of why `e` costs more than a built-in letter.
- `Y n` stores `shortcircuit = n`; `scanner` returns as soon as `matchct == n`, and with `Y` the default sort becomes `GS_NONE`, so the answer is the first n names in directory order.
  A count that does not fit an `int` is `value too big`.

### Sorting, slicing, and why `[1]` is not free

After the scan, `zglob` handles an empty result (`N` makes zero words; else `CSH_NULL_GLOB`, `NOMATCH` error `no matches found: pattern`, or the literal pattern when `NOMATCH` is unset).
If the first sort key is not `GS_NONE`, it then runs every `oe` and `o+` key's code once per match (`execode` with `globsort` on `zsh_eval_context`), builds unmetafied names, and calls `qsort` on the whole match buffer with `gmatchcmp`.
`gmatchcmp` walks `gf_sortlist` in order and returns on the first key that differs.

The name key calls `zstrcmp`, which calls `strcoll` when the build has it (`Src/sort.c`, `eltpcmp`), so the default order follows the locale, and `LC_ALL=C` gives byte order.
Size and time keys read fields copied into `struct gmatch`, with nanosecond tie-breaks when the platform exposes `st_mtim`-style fields (`GET_ST_MTIME_NSEC` and friends).
A `-` before the key (`(-oL)`) selects the second copy of those fields, taken from the link target.
The depth key `d` compares only whether one path has a slash left after the common prefix, so it is a two-way split (in a subdirectory, or not), not a depth count.

`qsort` is not required to be stable, and `gmatchcmp` has no implicit final name key once the user gives any sort key, so ties come out in whatever order the C library leaves them.
The manual says only that "multiple order specifiers may occur to resolve ties", and the default `n` applies "unless the `Y` glob qualifier is used".
On this macOS host a list of zero-length files sorted with `oL` alone came back in a non-alphabetical order, so write `oLon`.

The sorted array is in descending comparator order and is inserted back to front ("This is reversed to facilitate insertion into the list"), so the code computes the slice from `first` and `end` after sorting.
The consequence is the one to remember: `*(om[1])` stats every match, sorts all of them, and then discards all but one.
It is O(n log n) with one `lstat` per file, and for "newest file in a directory" there is no cheaper form in zsh (`Y` does not help, because it stops at an arbitrary n names in directory order).

## Numbers and limits

| Quantity | Value | Source |
|----------|-------|--------|
| Sort keys in one pattern | at most 12 (`MAX_SORTS`); a 13th gives `too many glob sort specifiers` | zsh-5.9 `Src/glob.c`; lab test "oe sorts by the REPLY..." |
| Same sort key twice | error `doubled sort specifier` (except `oe`/`o+`, which may repeat) | `Src/glob.c`; lab test "a parenthesised name..." |
| Match buffer | starts at 16 `struct gmatch` entries, doubles when full | `Src/glob.c`, `zglob`, `insert` |
| Stat calls per candidate | 1 `lstat`, plus 1 `stat` per symlink when `-` is active; 0 with no qualifiers, no `M`/`T`, and no size, time, or link-count sort key (those keys also trigger one `lstat`) | derived from `insert`; not traced |
| `L` units | `p` 512, `k` 1024, `m` 1048576 bytes, rounded up; `g`, `t` only on 64-bit builds | `Src/glob.c`, `qualsize` |
| Age units | d 86400 s, h 3600, m 60, w 604800, M 2592000 (30 days), s 1; integer division | `Src/glob.c`, `qualtime` |
| Mode bits | `r w x` 0400 0200 0100; `A I E` 0040 0020 0010; `R W X` 0004 0002 0001; `s S t` 04000 02000 01000 | `expn.yo`; `Src/utils.c` `mode_to_octal` |
| `F` shortcut | `st_nlink > 2` means non-empty without a `readdir` | `Src/glob.c`, `qualnonemptydir` |
| `Y` | count must fit an `int`; `Y99999999999999999999` is `value too big` | `Src/glob.c`; lab test "Y stops the scan..." |
| Path length | scanner switches to `lchdir` before a path reaches `PATH_MAX`; `getconf PATH_MAX /` is 1024 on this macOS host | `Src/glob.c`, `scanner`; measured here |
| `ARG_MAX` | `getconf ARG_MAX` is 1048576 on this macOS host (bounds `rm *(.)` as an external command, not `print` or `for`) | measured here |
| Qualifier syntax added | `om[1]` ordering and indexing is listed under "New features in zsh version 3.1.6", `F` and `+func` under "Changes in 4.2 since version 4.2.0", and `(#q)` inside `[[ ]]` under "Changes from 5.0.0 to 5.0.8"; `Y` is documented in the 5.0.8 manual but not in the 5.0.0 one | zsh-5.9 `NEWS` section headings; `expn.yo` at tags zsh-5.0.0 and zsh-5.0.8 |

Measured cost, one run of three repetitions per case, taking the best, on macOS 27.3 arm64 with Homebrew zsh 5.9.2 under the default `en_US.UTF-8` locale, 20000 one-byte files in one warm directory (ad hoc script, not part of the lab, so treat the ratios as indicative only; as of 2026-11):

| Pattern | Words | Best of 3 |
|---------|-------|-----------|
| `f*` | 20000 | 45.4 ms |
| `f*(oN)` (no sort) | 20000 | 12.1 ms |
| `f*(on)` | 20000 | 43.4 ms |
| `f*(.)` | 20000 | 77.4 ms |
| `f*(.oL)` | 20000 | 43.0 ms |
| `f*(om[1])` | 1 | 45.0 ms |
| `f*(e:[[ -f $REPLY ]]:)` | 20000 | 122.7 ms |
| `f*(Y1)` | 1 | 0.1 ms |

Reading the table: the default name sort costs about 33 ms of the 45 ms (`oN` against `on`), a built-in type test adds about 32 ms for 20000 `lstat` calls (about 1.6 microseconds each, warm cache), a shell-code test costs about 45 ms more again, and `Y1` stops after one match.
A size sort over equal sizes is cheap because the comparator never reaches `strcoll`.
The name-sort cost is mostly `strcoll` in a UTF-8 locale: a re-run of the same script under `LC_ALL=C` gave `f*` 18.5 ms, `f*(oN)` 11.5 ms, `f*(on)` 18.1 ms, and `f*(.)` 46.1 ms, so there the name sort costs about 7 ms and the 20000 `lstat` calls about 28 ms, while the same re-run under the default locale gave `f*(on)` 42.1 ms.

## Portability

All cells are for the pattern `k*(.)` unless noted.
"Lab" means the cell is a `case $(lab_shell_family)` arm in the lab; "run here" means I ran it by hand on this host; "images" means `expand.sh 'k*(.)'` was run by hand in the shell matrix's Debian and Alpine images (as of 2026-11).

| Shell | Result | Evidence |
|-------|--------|----------|
| POSIX sh | `(` is a shell operator that must be quoted, and only `?`, `*`, `[` are pattern characters, so the word is a syntax error | POSIX.1-2024 XCU 2.2, 2.3, 2.14.1 |
| zsh 5.9.2, native | selects regular files | lab (27 tests; the final run under `LAB_SHELL=zsh` passed all of them); zsh 5.9 in the images gives the same four files |
| zsh `--emulate sh` | `parse error near '('`, status 1; `SH_GLOB` is on and `BARE_GLOB_QUAL` is off in this mode, and with `SH_GLOB` set and `KSH_GLOB` unset the lexer ends the word at a `(` that follows text, so `(` becomes a separate token | `Src/options.c` flags `OPT_BOURNE`, `OPT_ZSH`; `options.yo`; zsh-5.9 `Src/lex.c`, `gettokstr`, case `LX2_INPAR`; run here; lab arm `zsh-sh` |
| zsh `emulate ksh` | status 0, the word stays literal (`KSH_GLOB`) | lab test "NO_BARE_GLOB_QUAL leaves only (#q...)..."; run here |
| macOS bash 3.2.57 | syntax error, status 1 | run here; lab arm `bash` |
| bash 5.2.37 and 5.3.20 | syntax error, status 2; after `shopt -s extglob` it is the ksh pattern `*(.)` and the word stays literal | run here with Homebrew bash 5.3.20 and in the images with 5.2.37 (extglob case not in the lab) |
| dash | `Syntax error: "(" unexpected`; `eval` exits the shell with status 2 | run here with Homebrew dash 0.5.13.5 and in the images with Debian dash 0.5.12; lab arm `dash` |
| ksh93u+ 2012-08-01 (macOS `/bin/ksh`) and ksh93u+m 1.0.10 | status 0, the word stays literal (`*(pattern-list)` matches nothing) | run here (2012) and in the Debian image (1.0.10); lab arm `ksh93` |
| mksh R59 | ksh `*(pattern-list)`, status 0, the word stays literal | images (Debian R59 2025/04/26, Alpine R59 2020/10/31); lab arm `mksh` |
| yash 2.58.1, posh 0.14.1, BusyBox ash 1.37.0 | syntax error: yash reports an invalid use of `(` with status 2, posh `` syntax error: `(' unexpected `` with status 1, BusyBox `syntax error: unexpected "("` with status 2 | images (yash in Alpine, posh in Debian, BusyBox in both); lab arms `yash`, `posh`, `busybox` |
| `find` (POSIX) | `-type`, `-perm`, `-size`, `-mtime`, `-newer`, `-prune` cover the same tests; `-mtime n` discards the remainder after dividing by 86400, like `m` | POSIX.1-2024 `find` |
| GNU, BSD and macOS, BusyBox `find` | `find . ! -name . -prune -type f` gave the same list of regular files in the lab fixture under macOS `find`, GNU findutils 4.10.0 (Debian image), and BusyBox 1.37.0 `find` (both images); the other primaries were not run | run here and in the images |

Three portability facts are easy to miss.
First, with `emulate sh` or `emulate ksh` the options flip: `GLOB_SUBST` is on (it is `<C> <K> <S>` in `options.yo`, `OPT_NONZSH` in `Src/options.c`), `NOMATCH` and `BADPATTERN` are off (`OPT_NONBOURNE`), `BARE_GLOB_QUAL` is off (`OPT_ZSH`), and `SH_GLOB` is on (`OPT_BOURNE`).
So a function that runs under `emulate sh` and relies on `*(.)`, `*(N)`, or an unmatched-pattern error is silently running different rules (see [[Zsh-Emulation-Modes]]).
Second, because `NOMATCH` is off in those modes an unmatched pattern is passed through literally, which matches POSIX XCU 2.14.3 ("If the pattern does not match any existing filenames or pathnames, the pattern string shall be left unchanged").
Third, zsh sorts by the locale's collation, as POSIX XCU 2.14.3 requires for filename expansion, but plain `o` keys by size and time use no collation at all.

## Worked example

The lab is [lab](../labs/06-zsh-glob-qualifiers/).
`fixture.sh` builds a fixed tree (files of 0, 1, 1024, and 1025 bytes, three files with 2020 to 2022 modification times, a mode 004 file, symlinks including a dangling one, a fifo, nested directories), and `demo.sh` expands ten patterns in it.
This is the verbatim `demo.sh`:

```sh
#!/bin/sh
# demo.sh DIR: expand a fixed list of zsh glob qualifier patterns inside the fixture tree DIR
# (built by fixture.sh) and print one line per pattern: the pattern, then each word in angle brackets.
# The patterns are data: they reach the shell only through `eval`, so another shell reports its own failure.
# Example output line: k*(.OL[1]) -> <k1025>
cd "$1" || exit 9
for pattern in \
  'k*(.)' \
  'k*(.OL[1])' \
  'k*(.Lk1)' \
  'm*(om[1])' \
  'a*(n)' \
  '*(-@)' \
  '*(@)' \
  "k*(.e:'(( \${#REPLY} > 2 ))':)" \
  'k0(T)' \
  'nope*(.N)'; do
  eval "set -- $pattern" || exit "$?"
  printf '%s ->' "$pattern"
  for word in "$@"; do
    printf ' <%s>' "$word"
  done
  printf '\n'
done
```

Under zsh with `LC_ALL=C` the output is exactly this (captured from the lab's own `demo.sh` run in a fixture directory; the test "the demo prints each pattern with its words in angle brackets" asserts it):

```text
k*(.) -> <k0> <k1> <k1024> <k1025>
k*(.OL[1]) -> <k1025>
k*(.Lk1) -> <k1> <k1024>
m*(om[1]) -> <m3>
a*(n) -> <a2> <a9> <a10>
*(-@) -> <dangling>
*(@) -> <big> <dangling> <dlink> <lnk>
k*(.e:'(( ${#REPLY} > 2 ))':) -> <k1024> <k1025>
k0(T) -> <k0 >
nope*(.N) ->
```

Read the lines top to bottom: `.` keeps regular files, so the symlinks `lnk` and `big` and the directories are not in the first line; `OL[1]` sorts by size descending and keeps the first; `Lk1` rounds sizes up to kilobytes, so the 1-byte and 1024-byte files tie at 1; `om[1]` is the newest of three files with explicit mtimes; `n` is the numeric-sort flag, giving `a2 a9 a10` where the default gave `a10 a2 a9`; `-@` is "a symlink whose target does not exist", while `@` also lists the working links; the `e` string is the manual's own pattern (shell code with `REPLY` set, quoted so `${#REPLY}` is not expanded early) and keeps names longer than two characters; `T` appends a blank to a plain file, which is why the word prints as `<k0 >`; `N` makes an unmatched pattern vanish instead of being an error.
Under other shells the same `demo.sh` either stops at its first `eval` (dash, bash, yash, posh, BusyBox ash, and `zsh --emulate sh`) or prints the first eight patterns literally as unmatched ksh `*(pattern-list)` globs before `k0(T)` stops the script with a syntax error at `(` (ksh93 and mksh), and the lab asserts each case.

The other 26 tests cover every qualifier family; the ones that matter most for the claims in this note are the mode-bit test (a mode 004 file is `R` but not `r`), the sort-tie test (`od` then `on`), the `-oL` test (sorting by link target), the 12-versus-13 sort-key test, the `e` side-effect test (code runs in the current shell for every candidate, accepted or not), and the injection test (`$~x` runs `touch`, plain `$x` does not).

## Pitfalls

> [!warning] An unmatched pattern aborts the script
> Trigger: `for f in *.log(.m+7); do rm -- $f; done` where nothing matches, in a script, with default options.
> Symptom: `no matches found: *.log(.m+7)` and the script stops (zsh `NOMATCH`, `Src/glob.c` `zglob`; lab test "N turns an unmatched pattern into zero words...").
> Fix: add `N` to the list, `*.log(.Nm+7)`, so the loop body runs zero times; use `setopt localoptions nullglob` inside a function if you want it for several patterns.

> [!warning] `m+7` is eight days, not seven
> Trigger: `rm -- *.tmp(.m+7)` meant as "older than a week".
> Symptom: files that are 7 days and 23 hours old survive, because the age is truncated to whole days before it is compared (`Src/glob.c`, `qualtime`); `m+7` means `diff/86400 > 7`.
> Measured on this host with zsh 5.9.2: a file touched 7 days and 23 hours ago is matched by `m+6` and by `m7`, but not by `m+7`.
> Fix: write `m+6` for "at least seven days", or use `mh+168` for hours; `m-1` and `find -mtime -1` agree (POSIX.1-2024 `find`).

> [!warning] `r` is not "readable by me"
> Trigger: `*(.r)` to pick files the current user can read.
> Symptom: a mode 004 file owned by you is not selected, a mode 600 file owned by someone else is (the test is `mode & 0400`, no `access(2)`; lab test "r R w W x X test the mode bits...").
> Fix: ask the kernel with `*(.e:'[[ -r $REPLY ]]':)`, which costs a shell evaluation per file.

> [!warning] `(^F)` is not "empty directories"
> Trigger: `*(^F)` expecting empty directories.
> Symptom: every non-directory is listed too, because `^F` negates "is a non-empty directory" (`expn.yo`, `F`; lab test "F selects non-empty directories...").
> Fix: `*(/^F)`.

> [!warning] Ties are not name-ordered
> Trigger: `*(.oL)` or `*(.om)` over files with equal sizes or times, in a script whose output is compared or diffed.
> Symptom: the tie order depends on the C library's `qsort` and the directory order, so the output differs between machines.
> Fix: end every sort with `on`, as in `*(.oLon)`; and remember `On` means "descending by name" while a lone `n` means "numeric sort" (lab test "a lone n is the numeric-sort flag...").

> [!warning] A literal parenthesis in a name is a pattern, and a trailing one is a qualifier list
> Trigger: `ls report(1)` or `ls archive(final)` for files whose names really end in parentheses, and `ls report(1).txt` for a file literally named that.
> Symptom: the trailing form fails with `unknown file attribute: 1` (or `invalid mode specification`, because `f` starts a mode spec); the middle form silently selects `report1.txt` instead, since `(1)` is a pattern group; and a qualifier in the middle of a path is `bad pattern: nested(/)/inner/*(.)`, because qualifiers are only recognised at the end of the whole pattern (lab test "a parenthesised name is parsed as a qualifier list...").
> Fix: quote the literal part (`"report(1)".txt`), double the parentheses, or `setopt nobareglobqual` and use `(#q...)` explicitly.

> [!warning] Qualifiers in a `#!/bin/sh` script
> Trigger: a script written on a Mac with `*(.)` run by `/bin/sh` on Debian or Ubuntu, where `sh` is dash, or by BusyBox ash in Alpine.
> Symptom: dash prints `Syntax error: "(" unexpected` and exits 2 when it parses the line; ksh93 runs it and silently passes the literal word on, and mksh R59 does the same, as running it in the shell matrix's Debian and Alpine images shows (lab test "a parenthesised qualifier list after a word is expanded only by native zsh").
> Fix: make the shebang `#!/usr/bin/env zsh` and say so in the file, or write the POSIX form: `find . ! -name . -prune -type f` (POSIX.1-2024 `find`, example with `-prune`).
> That form is the equivalent of `*(.D)`, not `*(.)`: it also lists dot files such as `.dot` in the lab fixture, and it prints each name with a `./` prefix in directory order rather than sorted, so append `! -name '.*'` and pipe through `sort` if you need the same list.

> [!warning] Data used as a pattern runs code
> Trigger: `setopt globsubst` or `${~var}` / `$~var` where the text can come from outside, for example a filename, a config value, or the output of `$(...)` under `GLOB_SUBST`.
> Symptom: `x='k0(e:touch ./injected:)'; print -r -- $~x` creates the file `injected` (lab test "an unquoted parameter holding a qualifier list is only globbed under tilde or GLOB_SUBST and then e runs code"); plain `$x` does not.
> Fix: never pattern-expand untrusted text; where you must, escape it with the `b` parameter flag (`${(b)x}`), which backslash-quotes only pattern characters (`expn.yo`, parameter expansion flags), and keep `GLOB_SUBST` off (it is off in native zsh and on in `sh`/`ksh` emulation).

> [!warning] The glob result is a snapshot
> Trigger: `rm -- *(.mh+1)` on a directory other processes write into.
> Symptom: between the `lstat` in `insert` and the `unlink` in `rm`, a file can be replaced by a symlink or a directory, so the name you tested is not the object you delete.
> Fix: for anything security-relevant, do the test and the action on one file descriptor, in a program, not in two commands; for housekeeping on a private directory the snapshot is fine.

> [!warning] Big directories and `ARG_MAX`
> Trigger: `rm -- *(.)` as an external command on hundreds of thousands of files.
> Symptom: `argument list too long` from `execve`, because the expansion becomes `argv`; builtins such as `print` and a `for` loop are not subject to it (`getconf ARG_MAX` is 1048576 here).
> Fix: `print -rN -- *(.N) | xargs -0 rm --`, or `zargs` from `autoload -U zargs`, or `find ... -exec rm {} +`.

> [!warning] `T` adds a blank
> Trigger: `print -l *(T)` or using the result as filenames.
> Symptom: a plain non-executable file comes back as `name ` with a trailing space, a directory as `name/`, a link as `name@`, an executable as `name*`, a fifo as `name|` (`file_type()` in `Src/glob.c`; lab test "T and M mark the names...").
> Fix: use `T` only for display; use `M` if you only want the slash on directories.

## Security and robustness

- Code execution: `e`, `+func`, and `oe` evaluate shell code in the current shell with the current privileges, in the middle of globbing, with `REPLY` writable and side effects visible to the rest of the script (lab test "e runs shell code in the current shell for every candidate, accepted or not": `n` ends at 4).
  A pattern is therefore code, and the only safe source for one is the script's own text.
- Untrusted names: a qualifier selects by type, mode, size, or time, never by "does not begin with `-`".
  `-*(.)` returns `-rf` and `rm -rf`-style option injection is possible; prefix `./` or use `--` (lab test "a qualifier does not protect a leading-dash name from being read as an option").
  The `./` prefix is safe for relative patterns only; an absolute pattern already starts with `/`.
- Control characters in names: `print -l` splits on newline, so a name containing a newline looks like two names; use `print -rN` and `xargs -0`, or keep the array and expand `"${files[@]}"`.
- TOCTOU: the type and mode tests are `lstat` at glob time; see the pitfall above.
- Resource use: a sort key or subscript makes the shell hold one `struct gmatch` per match and sort all of them; `**/*(oL[1])` over a large tree stats and keeps every file in the tree.
  Use `Y` when "any n of them" is enough, and `find` with `-prune` when you need to bound the walk.
- Failure behaviour: in zsh a bad qualifier (`unknown file attribute`, `doubled sort specifier`) removes the word and is a hard error for the command, as is a pattern that fails to parse (`bad pattern`) while `BADPATTERN` is set.
  With `BADPATTERN` unset (the default in `sh` and `ksh` emulation, `Src/options.c`) a pattern that fails to parse is passed on as a literal word, and with `NOMATCH` unset an unmatched pattern is too, so a script can run `rm` with the literal pattern as its argument.
  Do not rely on the literal pass-through for anything destructive.

## The principal's view

Decide by where the code runs and who maintains it.
Qualifiers are the right tool for interactive work, for `.zshrc` and helper functions, and for zsh-only tooling (macOS ships zsh 5.9 as the default login shell, checked here with `/bin/zsh --version`), where they replace a `find ... -exec` pipeline with a one-liner that is evaluated in-process.
They are the wrong tool for anything that must run under `/bin/sh`, in a container image whose `sh` is dash or BusyBox ash, or in a CI step that nobody on the team reads as zsh; there the maintainable choice is POSIX `find` with `-prune`, `-type`, `-mtime`, `-size`, and `-newer`, and `-exec ... {} +` or `xargs -0` for the action.
The trade-off is terseness and zero forks against portability and a second, powerful language embedded in a pattern.
When the selection has security weight (deleting, uploading, or chmod-ing files someone else can write), neither is right: write a small program that opens the directory, uses `openat` and `fstat`, and acts on the descriptor.
A good house rule is that a qualifier list may contain type, mode, size, time, sort, and subscript letters in any zsh script, may contain `e` only in interactive use, and must never be built from data.

## Interview questions

> [!question] L5: What does `print -l *(.)` do that `print -l *` does not, and what happens when nothing matches?
>
> > [!success]- Answer
> > `(.)` keeps only regular files, so directories, symlinks, fifos, and sockets are dropped.
> > The type test is an `lstat` per name, so a symlink to a file is a symlink and is dropped unless you write `(-.)`.
> > With no match, zsh's default `NOMATCH` makes it a fatal `no matches found` error; `*(.N)` turns it into zero words.
> >
> > Follow-up: Which option makes the `N` unnecessary, and why is it a poor global default?

> [!question] L5: How do you get the most recently modified file in a directory in zsh, and what does it cost?
>
> > [!success]- Answer
> > `*(.om[1])`: the `.` keeps regular files, `om` sorts by modification time with the youngest first, `[1]` takes the first of the sorted list.
> > It does one `lstat` per file, sorts all of them with `qsort`, and keeps one, so it is O(n log n) in the directory size.
> > Add `N` if the directory may have no files.
> >
> > Follow-up: Why is `*(.Y1)` not an answer to the same question?

> [!question] L5: Predict the output for a directory containing `a2`, `a9`, and `a10`.
> ```zsh
> print -l a*
> print -l a*(n)
> print -l a*(On)
> print -l a*(nOn)
> ```
>
> > [!success]- Answer
> > `a*` prints `a10`, `a2`, `a9` (character order in the C locale).
> > `a*(n)` prints `a2`, `a9`, `a10`, because a lone `n` turns on numeric sorting.
> > `a*(On)` prints `a9`, `a2`, `a10`: here `n` is the name sort key and `O` reverses it, so it is a descending character sort.
> > `a*(nOn)` prints `a10`, `a9`, `a2`: the first `n` makes name comparison numeric, then `On` sorts by name descending.
> >
> > Follow-up: What would `a*(on)` print and why is it the same as the default?

> [!question] L6: Debug this script, which should delete log files older than a week and killed the job on a quiet night.
> ```zsh
> #!/usr/bin/env zsh
> for f in /var/log/app/*.log(.m+7); do
>   rm $f
> done
> ```
>
> > [!success]- Answer
> > With no match, `NOMATCH` aborts the script with `no matches found`; add `N`.
> > `m+7` means at least eight whole days old, because the age is truncated to days before the comparison; "at least seven days" is `m+6`.
> > `rm $f` is fine for splitting in zsh (parameters are not split by default) but add `--` and quote `"$f"` so the same line survives a port to `emulate sh`.
> > The test and the delete are two steps, so a file written between them is still removed; for a private log directory that is acceptable.
> >
> > Follow-up: Rewrite it for `/bin/sh` with POSIX `find`.

> [!question] L6: Why is `*(^F)` not the list of empty directories, and what is?
>
> > [!success]- Answer
> > `F` means non-empty directory, and `^` negates the test, so `^F` is true for empty directories and for every object that is not a directory.
> > The test for empty directories is `*(/^F)`: first a directory, then not-full.
> > Internally `qualnonemptydir` returns true when `st_nlink > 2` and otherwise reads the directory.
> >
> > Follow-up: How does `-` change the meaning of `*(-/)`?

> [!question] L6: What is the risk when a teammate uses `setopt globsubst` and `print -r -- $pattern` with a pattern read from a config file?
>
> > [!success]- Answer
> > With `GLOB_SUBST` (or `$~pattern`), characters produced by parameter expansion are eligible for filename generation, including a qualifier list.
> > A value such as `k0(e:touch ./injected:)` then runs `touch` in the current shell, which is arbitrary code execution from data.
> > Keep `GLOB_SUBST` off, never apply `~` to untrusted text, and escape with `${(b)var}` when a value is to be used inside a pattern as literal text.
> >
> > Follow-up: Why is the same script safe when run as `emulate sh`, where `GLOB_SUBST` is on?

> [!question] L7: Design the "files modified in the last hour, largest first, at most ten" selection so it works in zsh and in a POSIX shell.
>
> > [!success]- Answer
> > In zsh: `*(.mh-1OL[1,10])`, which is one `lstat` per file, one sort of all matches, and a slice.
> > In POSIX sh there is no sorted slice in the shell, so use `find . ! -name . -prune -type f -mmin -60` where available, or `-newer` against a marker file, and pipe the sizes through `sort -n` and `head`.
> > `-mmin` is not in POSIX.1-2024 `find` (it lists `-mtime` in whole days), so the strictly portable form is a marker file made with `touch -t` and `-newer`.
> > The zsh form has no race-free variant; neither has the `find` form.
> >
> > Follow-up: Which parts of each form are linear and which are O(n log n)?

> [!question] L7: Explain why a function using `*(.)` works in your interactive shell and fails in a plugin run under `emulate sh`.
>
> > [!success]- Answer
> > `emulate sh` sets `SH_GLOB` and clears `BARE_GLOB_QUAL`, `EXTENDED_GLOB`, and `NOMATCH` (`Src/options.c` flags; `EXTENDED_GLOB` is `OPT_EMULATE` with no emulation bit, so every `emulate` resets it to off), so the bare qualifier list is no longer recognised and `(` after a word is a parse error.
> > It also turns `GLOB_SUBST` on and `NOMATCH` off, so unmatched patterns pass through literally.
> > Fix it by wrapping the function body in `emulate -L zsh`, or by writing `(#q.)` with `setopt extendedglob noshglob` locally; `setopt extendedglob` alone is not enough, because `SH_GLOB` still makes the `(` a parse error (checked here with zsh 5.9.2).
> >
> > Follow-up: Why does `emulate -L zsh` inside the function fix it for that function only?

> [!question] L7: Why does `*(om[1])` on a directory with a million files take far longer than `*(Y1)`, and what would you do to find the newest file cheaply?
>
> > [!success]- Answer
> > `om` forces the shell to `lstat` all million files, keep one `struct gmatch` for each, and `qsort` them, then the subscript throws away all but one; `Y1` stops after the first match in directory order.
> > `Y1` is not "the newest", so it answers a different question.
> > A cheap newest-file lookup needs a different data structure: have the writer maintain a `latest` symlink or a marker, or partition by date into subdirectories so only a small one is scanned.
> >
> > Follow-up: At what directory size would you stop calling this from a prompt function?

## Related

Prerequisites: [[Zsh-Expansion-Flags]]

Next: [[Zsh-Line-Editor-Widgets]]

See also: [[Zsh-versus-POSIX]], [[Zsh-Emulation-Modes]], [[Dash-and-Bashisms]], [[ksh93-Features]], [[Strict-POSIX-Shells-posh-and-yash]], [[BusyBox-ash]], [[Choosing-a-Shell]], [[Shell-Landscape-What-Runs-Where]]

## Further reading

- zsh 5.9 `Doc/Zsh/expn.yo`, "Glob Qualifiers": the authoritative list of letters, the `f` mode grammar, `e`/`+`/`P`/`Y`, and the sort rules, at https://raw.githubusercontent.com/zsh-users/zsh/zsh-5.9/Doc/Zsh/expn.yo.
- zsh 5.9 `Src/glob.c`: `checkglobqual`, `zglob`, `insert`, `scanner`, `gmatchcmp`, `qualsheval`, and the `qual*` tests are the whole mechanism, at https://raw.githubusercontent.com/zsh-users/zsh/zsh-5.9/Src/glob.c.
- zsh 5.9 `Src/options.c` and `Doc/Zsh/options.yo`: which options (`BARE_GLOB_QUAL`, `EXTENDED_GLOB`, `GLOB_SUBST`, `NOMATCH`, `SH_GLOB`, `KSH_GLOB`) each emulation flips, at https://raw.githubusercontent.com/zsh-users/zsh/zsh-5.9/Src/options.c.
- zsh 5.9 `Src/sort.c`: `eltpcmp` and `zstrcmp`, where the name sort meets `strcoll`, at https://raw.githubusercontent.com/zsh-users/zsh/zsh-5.9/Src/sort.c.
- zsh `NEWS`: when ordering, indexing, `F`, `+func`, and `(#q)` inside `[[ ]]` arrived, at https://raw.githubusercontent.com/zsh-users/zsh/zsh-5.9/NEWS.
- POSIX.1-2024 XCU chapter 2: 2.2 Quoting, 2.3 Token Recognition, 2.6.6 Pathname Expansion, and 2.14 Pattern Matching Notation, the portable baseline qualifiers extend, at https://pubs.opengroup.org/onlinepubs/9799919799/utilities/V3_chap02.html.
- POSIX.1-2024 `find`: `-prune`, `-type`, `-perm`, `-size`, `-mtime`, and `-newer`, the portable replacements for most qualifiers, at https://pubs.opengroup.org/onlinepubs/9799919799/utilities/find.html.
