---
type: problem
track: [sde, distinguished]
level:
status: solid
last_reviewed:
sources:
  - "https://leetcode.com/problems/word-frequency/"
  - "https://leetcode.com/problems/valid-phone-numbers/"
  - "https://leetcode.com/problems/transpose-file/"
  - "https://leetcode.com/problems/tenth-line/"
  - "https://pubs.opengroup.org/onlinepubs/9799919799/utilities/V3_chap01.html"
  - "https://pubs.opengroup.org/onlinepubs/9799919799/utilities/V3_chap02.html"
  - "https://pubs.opengroup.org/onlinepubs/9799919799/basedefs/V1_chap09.html"
  - "https://pubs.opengroup.org/onlinepubs/9799919799/basedefs/limits.h.html"
  - "https://pubs.opengroup.org/onlinepubs/9799919799/utilities/sort.html"
  - "https://pubs.opengroup.org/onlinepubs/9799919799/utilities/uniq.html"
  - "https://pubs.opengroup.org/onlinepubs/9799919799/utilities/tr.html"
  - "https://pubs.opengroup.org/onlinepubs/9799919799/utilities/grep.html"
  - "https://pubs.opengroup.org/onlinepubs/9799919799/utilities/sed.html"
  - "https://pubs.opengroup.org/onlinepubs/9799919799/utilities/awk.html"
  - "https://pubs.opengroup.org/onlinepubs/9799919799/utilities/head.html"
  - "https://pubs.opengroup.org/onlinepubs/9799919799/utilities/tail.html"
  - "https://pubs.opengroup.org/onlinepubs/9799919799/utilities/cut.html"
  - "https://pubs.opengroup.org/onlinepubs/9799919799/utilities/paste.html"
  - "https://pubs.opengroup.org/onlinepubs/9799919799/utilities/read.html"
  - "https://raw.githubusercontent.com/coreutils/coreutils/master/src/sort.c"
  - "https://raw.githubusercontent.com/coreutils/coreutils/master/src/tail.c"
  - "https://raw.githubusercontent.com/coreutils/coreutils/master/src/head.c"
  - "https://raw.githubusercontent.com/mirror/sed/master/sed/execute.c"
  - "https://invisible-island.net/mawk/CHANGES"
  - "https://raw.githubusercontent.com/mirror/busybox/master/editors/sed.c"
  - "https://raw.githubusercontent.com/mirror/busybox/master/findutils/grep.c"
  - "https://raw.githubusercontent.com/mirror/busybox/master/coreutils/sort.c"
  - "https://man.freebsd.org/cgi/man.cgi?query=grep&sektion=1&format=html"
---

# LeetCode Shell Problems

> [!summary] Claim
> The four LeetCode shell problems (192 to 195) each hide one mechanism that decides whether a one-liner is correct, fast and portable: tie order in `sort`, regex dialects, awk string building, and early exit through `SIGPIPE`.

Part of [Interview Drills](README.md) in [Shell and Unix Engineering](../README.md).

## TL;DR

- Mechanism: each problem is a pipeline of single-purpose filters that the shell connects with `pipe(2)`, and the pipeline ends as soon as the last reader closes its input, because the next `write(2)` of its writer fails with `SIGPIPE`.
- Rule: write the POSIX spelling (`grep -E` with `[0-9]`, `sed -n '10{p;q;}'`, `sort -k2,2nr -k1,1`) and make every order, boundary and error status explicit instead of inherited.
- Trap: `head -n 10 | tail -n 1` prints the last line of a short file, `sort -k2 -nr` orders ties by the reversed whole line, and a status of 1 from `grep` is an answer, not an error.
- Portability: `grep -P`, `\d` in an ERE, `sed '10{p;q}'`, and awk interval expressions each work in some implementations and fail or change meaning in others (as of 2026-11, measured on macOS and read from sources).
- When not to use it: once the input no longer fits one machine's sort buffer and disk, once records are not newline-delimited text, or once the logic needs more than two pipeline stages that a reviewer must trace, use a real language or a data system.

## Mental model

```mermaid
flowchart LR
  F["file or producer"] --> W["192 awk counts<br/>sort orders"]
  F --> P["193 grep -E<br/>anchored ERE"]
  F --> T["194 awk 2D array<br/>printf per cell"]
  F --> N["195 sed n p q<br/>early exit"]
  W --> O["stdout"]
  P --> O
  T --> O
  N --> O
  N -. "reader closes<br/>SIGPIPE" .-> F
```

Every problem reads one file and writes lines to standard output.
192 sends the file through `awk`, which builds a table of counts in memory, and then through `sort`, which orders the table; the memory cost is the number of distinct words.
193 needs no state at all: `grep` tests each line against an anchored extended regular expression, so it streams in constant memory.
194 must hold the whole table, because the first output line needs the last input row; the choice is between one pass with memory proportional to the file and one pass per column with memory proportional to a row.
195 is the only problem that can stop early: `sed` quits after line 10, closes its input, and whatever feeds it dies on the next write, shown by the dotted arrow.

## How it works

### The shell side: what the pipeline does

A pipeline of `n` commands makes the shell create `n - 1` pipes with `pipe(2)`, fork one process per stage, and wait for them; its exit status is that of the last command unless `pipefail` is set (POSIX.1-2024 XCU 2.9.2).
Two consequences drive most of the traps below.
First, a failure in an earlier stage, including a failed `<` redirection, does not change the status: `awk '{ print }' <missing | sort` exits 0 (lab test "without pipefail a failed redirection ... still gives status 0").
Second, when the reader exits, the writer's next `write(2)` to the pipe raises `SIGPIPE` (or fails with `EPIPE` if the signal is ignored), which is the whole mechanism of early exit.
The lab proves it with a producer that writes 300,000 lines (3,488,895 bytes, computed with `awk`) and then creates a marker file: after `sed -n '10{p;q;}'` the marker does not exist, after `sed -n 10p` it does.
ksh93u+m 1.0.10 on Linux connects a pipeline with a `socketpair(2)` instead of a pipe (`[ -S /dev/stdin ]` is true in a pipeline reader there, measured in the Debian matrix image), so when `sed` exits with data still queued the writer's next `write(2)` can fail with `ECONNRESET` instead of raising `SIGPIPE`; `mawk` then prints `write failure (Connection reset by peer)` and exits, and the marker is still absent.
See [[SIGPIPE-and-EPIPE]] and [[Pipelines-and-And-Or-Lists]] for the signal and status rules in full.

### 192 Word Frequency

The statement (fetched from leetcode.com on 2026-11-28) promises lowercase words separated by one or more whitespace characters, and that every count is unique, so ties never occur in the judge's data.
The script still defines ties, because a tie that the specification leaves open is a bug waiting for the first real input.

`awk` splits each record into fields on runs of blanks and newlines (the default `FS`), so `for (i = 1; i <= NF; i++) count[$i]++` needs no `tr`.
`for (w in count)` visits the array in an order POSIX leaves unspecified (POSIX.1-2024 XCU awk, `for (variable in array)`), so the order of the table is decided entirely by the `sort` that follows.

`sort -k2,2nr -k1,1` compares by count, descending numerically, then by word, ascending.
Without the second key the order of ties is still defined by POSIX: lines that compare equal on every key "shall be ordered as if none of the options -d, -f, -i, -n, or -k were present (but with -r still in effect, if it was specified)" (POSIX.1-2024 XCU sort, `-k`).
That is the last-resort comparison: a whole-line comparison, reversed by `-r`.
So `sort -k2 -nr` on `a 2`, `b 2`, `c 1`, `d 2` prints `d 2`, `b 2`, `a 2`, `c 1`, which the lab asserts, and which is deterministic but reads backwards.
In GNU `sort`, `compare()` runs `keycompare()` first and returns its result when it is nonzero or when `-u` or `-s` is in effect; otherwise it falls through to a `memcmp` of the whole line, or `xmemcoll0` when the locale has a non-trivial collation (coreutils master 2026-11, `src/sort.c`, `compare`).
That `memcmp` branch is also why `LC_ALL=C` is both faster and byte-ordered: the scripts set it so the tie order does not depend on the user's locale.
`-k2` means "from field 2 to the end of the line", while `-k2,2` means "field 2 only"; with `-n` the difference is invisible on this input, and with any other comparison it is not.
Field 1 of the `uniq -c` output in the pipeline variant has leading blanks; `-n` tolerates them (POSIX.1-2024 XCU sort, `-n`), which is why that variant can sort on `-k1,1nr`.

The pipeline variant spells the classic answer: `tr -s '[:space:]' '\n'` squeezes each run of whitespace into one newline (POSIX.1-2024 XCU tr, `-s`), `sed '/^$/d'` removes the empty first line that leading whitespace produces, `sort` brings equal words together, `uniq -c` prefixes each group with its count (POSIX.1-2024 XCU uniq, `-c`), a second `sort` orders by count, and `awk` swaps the columns.
It needs a full sort of every word occurrence, where the `awk` version needs memory only for the distinct words.
Measured on the 2,000,000-word file in the Numbers table, that is 126 MB against 9 MB of peak resident size.
GNU `sort` bounds its memory by spilling sorted runs to temporary files under `TMPDIR` and merging up to 16 at a time (coreutils master 2026-11, `src/sort.c`, `NMERGE_DEFAULT`, `default_sort_size`, `mergefps`); see [[External-Merge-Sort]] and [[sort-Keys-and-Stability]].

### 193 Valid Phone Numbers

The statement allows `(xxx) xxx-xxxx` or `xxx-xxx-xxxx` and promises no leading or trailing whitespace.
The solution is one anchored alternation: `^([0-9]{3}-|\([0-9]{3}\) )[0-9]{3}-[0-9]{4}$`.

- In an ERE, `(` opens a group and `\(` is a literal parenthesis (POSIX.1-2024 XBD 9.4.3); in a BRE it is the reverse, and `\(` opens the group (POSIX.1-2024 XBD 9.3.6).
  The lab asserts both on the same input.
- `\d` is not in either grammar: "the interpretation of an ordinary character preceded by an unescaped backslash is undefined" (POSIX.1-2024 XBD 9.4.2, and 9.3.2 for BREs).
  So `\d` is an extension where it works at all.
- `{3}` is an interval expression, defined for EREs in POSIX.1-2024 XBD 9.4.6.
  In `awk` the standard's rationale says regular expressions are "a pure superset" of EREs whose "main extensions are internationalization features and interval expressions" (POSIX.1-2024 XCU awk, rationale); older awks lack them.
  The mawk change log adds repetition support on 20200717 behind `-W repetitions` and enables it by default on 20200724 (mawk CHANGES, entries 20200717 and 20200724), so the portable awk spelling writes `[0-9][0-9][0-9]`, and the lab checks the interval form per implementation.
- `grep` exits 0 when it selected a line, 1 when it selected none, and above 1 on an error (POSIX.1-2024 XCU grep, EXIT STATUS; the FreeBSD page gives the same three values).
  The script maps 1 to 0, because "no valid number" is a correct answer, and keeps status 2 for an unreadable file.
  It passes the file as a `grep` operand after `--` rather than as `< "$1"`, because a failed redirection makes the shell exit with status 1 on some shells, which would then be mistaken for "no match".

`$` matches before the newline and not before a carriage return, so `987-123-4567` followed by a CR is rejected; the statement's input has none, and the lab shows both behaviors.

### 194 Transpose File

The statement promises the same number of columns in every row and a single space as separator.
The script keeps the table in a two-dimensional array and writes each output row field by field.

- `cell[NR, c]` is `cell[NR SUBSEP c]`, one key per cell (POSIX.1-2024 XCU awk, array subscripts); no row has to be rectangular, and a missing cell reads as the empty string, so a short row leaves a blank (`c ` in the lab test).
- The vault's solution (`s[i] = s[i] " " $i`) builds each output row by repeated concatenation.
  Each append may copy the whole string built so far, so the time is quadratic in the number of rows.
  Measured on a 100,000-row, 3-column file of 2,066,685 bytes, the one true awk 20200816 takes 10.00 s for that program and 0.31 s for the `printf` version; gawk 5.4.2 takes 1.50 s and 0.22 s.
  Both programs print identical output (same `md5`).
- Memory is the file itself plus per-cell overhead: no streaming algorithm exists, because output line 1 contains the last row's first field.
  The `cut` and `paste` variant trades that for one read of the file per column: `cut -d ' ' -f i` selects a column (POSIX.1-2024 XCU cut, `-d` and `-f`) and `paste -s -d ' ' -` joins its lines with spaces (POSIX.1-2024 XCU paste, `-s` and `-d`).
  It needs a seekable file, since it opens the file once per column, and it splits on exactly one space where `awk` splits on any run of blanks, so the two disagree on input with doubled spaces.

### 195 Tenth Line

The statement asks for line 10 and, in its note, "If the file contains less than 10 lines, what should you output?" (leetcode.com, 2026-11-28); the lab's answer is nothing and status 0.

| Spelling | Reads the whole file | Short file (3 lines) | Notes |
|---|---|---|---|
| `sed -n '10{p;q;}'` | no, stops at line 10 | prints nothing | the POSIX spelling of `q` inside braces |
| `sed -n 10p` | yes | prints nothing | correct, but reads to the end |
| `awk 'NR==10'` | yes | prints nothing | the vault's awk answer |
| `awk 'NR==10{print;exit}'` | no | prints nothing | `exit` stops `awk` |
| `tail -n +10 \| head -n 1` | no, `tail` dies of `SIGPIPE` | prints nothing | `+10` means "start at line 10" |
| `head -n 10 \| tail -n 1` | no | prints line 3, wrong | POSIX: a short file "shall be copied ... in its entirety" |
| `read` loop in the shell | no | prints nothing | needs `\|\| [ -n "$line" ]` for an unterminated last line |

`tail -n +10` starts at line 10 because a `+` sign makes the location "Relative to the beginning of the file" (the sign table under `-c`, which `-n` applies to lines) and "The origin for counting shall be 1" (POSIX.1-2024 XCU tail, `-c` and `-n`; DESCRIPTION adds "Both line and byte counts start from 1").
GNU `tail` implements that in `start_lines()`: it reads `BUFSIZ` chunks and walks them with `memchr` for the line terminator, counting down `n_lines`, then copies the rest (coreutils master 2026-11, `src/tail.c`, `start_lines`).
`head -n 10` is `head_lines()`: it reads a buffer, counts line ends, writes up to the tenth, and then tries to `lseek` back by the bytes it read past that line, so a seekable standard input is left positioned just after line 10 (coreutils master 2026-11, `src/head.c`, `head_lines`).
That is the behavior POSIX requires of every standard utility that stops before end of file, and it gives this example: `(sed -n 1q; cat) < file` equals `tail -n +2 file` only when the file is seekable, and `cat file | (sed -n 1q; cat)` leaves the offset unspecified (POSIX.1-2024 XCU 1.4, Utility Description Defaults).
The lab runs both.
GNU and BSD sed leave lines 2 to 5 of a five-line file.
BusyBox sed 1.37.0 reads one line ahead so the `$` address can see the next line (`editors/sed.c`, `process_files`), and `q` discards that lookahead; at exit musl's stdio seeks the descriptor back over the unread buffered bytes only, so `cat` then prints lines 3 to 5 (measured, Alpine BusyBox).
The pipe leaves nothing on every sed measured here, because the lookahead has already been taken out of the stream and a pipe cannot be rewound.

In GNU `sed`, `q` prints the pattern space unless `-n` is set, flushes the append queue, and returns from the execution loop (sed master 2026-11, `sed/execute.c`, `case 'q'` in `execute_program`), which is why `q` after `p` under `-n` prints once.
`output_line()` sets the output's `missing_newline` flag when a line had no terminator, and `output_missing_newline()` writes the pending newline before any later output, so GNU `sed -n 10p` reproduces an unterminated last line byte for byte (sed master 2026-11, `sed/execute.c`, `output_line`, `output_missing_newline`).
The `q` command is the exception: it calls `dump_append_queue()`, which starts with `output_missing_newline()`, so GNU `sed -n '10{p;q;}'` writes the newline anyway (same file, `case 'q'` and `dump_append_queue`).
Measured here on `Line 10` without a final newline: GNU `sed` 4.10 gives 7 bytes for `10p` and 8 for `10{p;q;}`, macOS `sed` gives 7 for both, BusyBox sed 1.37.0 gives 8 for both (`puts_maybe_newline` writes the newline for `p`), and `awk` gives 8, because `print` ends with `ORS`.
The lab asserts those counts per `sed` flavor.
BusyBox `sed --version` prints `This is not GNU sed version 4.0`, so a detector that looks for `GNU sed` first classifies BusyBox as GNU.
POSIX requires `sed` input to be text files (POSIX.1-2024 XCU sed, INPUT FILES), so an unterminated last line is outside the contract and each implementation chooses; `read` is specified: it sets the variable and returns 1 (POSIX.1-2024 XCU read, DESCRIPTION), which is why the loop needs the `|| [ -n "$line" ]` guard.
See [[The-read-Builtin]] and [[sed-Addresses-and-Branching]].

The brace rule has its own sentence in the standard: the closing `}` must be preceded by a newline or a semicolon (POSIX.1-2024 XCU sed, `{`).
So `10{p;q}` is not portable.
GNU `sed` 4.10 accepts it; macOS `sed` rejects it with `extra characters at the end of q command` (measured here).
`10{p;q;}` is accepted by both.
POSIX.1-2024 also adds `-E` to `sed` (Austin Group defect 528 in the CHANGE HISTORY), so `sed -E` is standard now and was an extension before.

## Numbers and limits

| Quantity | Value | Source |
|---|---|---|
| Shell problems on LeetCode | 4: 192 Word Frequency (Medium), 193 Valid Phone Numbers (Easy), 194 Transpose File (Medium), 195 Tenth Line (Easy) | leetcode.com problem data, fetched 2026-11-28 |
| `-k` options every `sort` must honor | at least 9 | POSIX.1-2024 XCU sort, `-k` |
| `tail` internal buffer lower bound | `{LINE_MAX}` x 10 bytes | POSIX.1-2024 XCU tail, DESCRIPTION |
| `{POSIX2_LINE_MAX}` minimum for a text-file line | 2048 bytes, including the newline | POSIX.1-2024 XCU 1.2 Utility Limits; the value is XBD `<limits.h>` `{_POSIX2_LINE_MAX}` |
| GNU `sort` merge fan-in | 16 files at a time (`NMERGE_DEFAULT`) | coreutils master 2026-11, `src/sort.c` |
| mawk interval expressions | added 20200717 behind `-W repetitions`, default from 20200724 | mawk CHANGES |
| Pipe capacity | Linux 64 KiB; macOS starts at 16 KiB and grows to 64 KiB | measured in the vault's shell matrix, 2026-10 |
| Lab producer volume | 300,000 lines, 3,488,895 bytes, about 53 times a 64 KiB pipe | lab (`producer.sh`, size computed with `awk`) |
| `sed -n 10p` on 5,000,000 lines (63,888,896 bytes) | 0.41 s (three runs: 0.406, 0.410, 0.409) | measured once here, macOS 27.3 arm64, BSD `sed`, warm cache; a second check gave 0.45 s |
| `sed -n '10{p;q;}'`, same file | 0.002 s | same |
| `awk 'NR==10'`, same file (one true awk 20200816) | 1.46 s | same |
| `awk 'NR==10{print;exit}'`, same file | 0.002 s | same |
| `tail -n +10 \| head -n 1`, same file | 0.003 s | same |
| 192 on 2,000,000 words, 48,781 distinct (12,727,572 bytes) | `awk` plus `sort`: 0.60 s, 9.3 MB peak; `tr`, `sort`, `uniq`, `sort`, `awk`: 0.75 s, 126 MB peak; identical output | measured once here (`/usr/bin/time -l`, peak resident size of the largest process) |
| 194 on 100,000 rows x 3 columns (2,066,685 bytes) | concatenation: 10.00 s (one true awk), 1.50 s (gawk 5.4.2); per-cell `printf`: 0.31 s and 0.22 s | measured once here |

The timings are single-machine, warm-cache, one-off figures taken without the lab; they show an order of magnitude, not a benchmark.

## Portability

The scripts use only POSIX `sh` syntax, so the shell differs little here; the utilities differ a great deal.

### Shells

| Shell | Result on these scripts | Divergence that touches them |
|---|---|---|
| POSIX `sh` | the scripts use only `case`, `[`, `read`, redirections and pipelines | none |
| macOS bash 3.2 (`/bin/sh`) | run here: all 35 tests pass | none |
| current bash | the lab asserts the same output as bash 3.2 (no family arm) | none known for these constructs |
| zsh native and `--emulate sh` | same assertions, no family arm | native zsh does not field split an unquoted expansion; the scripts quote every expansion that matters |
| dash 0.5.12 | same assertions, no family arm | none known for these constructs |
| ksh93u+m 1.0.10 | same assertions, no family arm | connects pipeline stages with sockets, so a writer whose reader left can fail with `ECONNRESET` instead of `EPIPE` |
| mksh | same assertions, no family arm | Alpine's mksh R59 has a builtin `cat` (matters only for `{ read -r x; cat; }`, which both builtin and external `cat` satisfy) |
| yash | same assertions, no family arm | none known for these constructs |
| posh 0.14.1 | same assertions, no family arm | inherits `IFS` from the environment; the scripts set `IFS=` explicitly before every `read` |
| BusyBox ash | same assertions, no family arm | none known for these constructs |

"Same assertions, no family arm" means the lab asserts one expected value for that shell and has no per-family branch.
The lab was run for this note only under macOS `/bin/sh` (bash 3.2.57, 35 of 35 pass), and the shell matrix was not run for it, so the rows for the other shells describe what the lab asserts and what the vault's shell matrix measured for those shells in general, not a run of this lab (as of 2026-11).

### Utilities

| Behavior | GNU (sed 4.10, gawk 5.4.2, grep 3.12, coreutils 9.12) | BSD and macOS (grep 2.6.0-FreeBSD, awk 20200816) | BusyBox (read from `master` source 2026-11, not run) |
|---|---|---|---|
| `sed -n '10{p;q}'` | accepted (measured with `gsed` 4.10) | rejected: `extra characters at the end of q command` (measured) | accepted: `add_cmd()` has no end-of-command check and reads `}` as the next command (`editors/sed.c`); the lab asserts only the `q;}` spelling |
| `sed` keeps a missing final newline | yes for `10p`; no for `10{p;q;}`, where `q` writes it (8 bytes; source: `dump_append_queue`; measured with `gsed` 4.10) | yes for both (7 bytes, measured) | no for `p`: it calls `sed_puts(pattern_space, '\n')`, so `10p` gives 8 bytes; without `-n` the autoprint keeps it through `puts_maybe_newline` (`editors/sed.c`); the lab asserts nothing for BusyBox here |
| `grep -P` | accepted, matches (measured with GNU grep 3.12) | rejected, status 2; the FreeBSD page lists no `-P` (measured and read) | rejected: `P` is not in `OPTSTR_GREP` (`findutils/grep.c`); the lab asserts a nonzero status |
| `\d` in `grep -E` | matches the letter `d`, with `warning: stray \ before d` on stderr (measured with GNU grep 3.12) | matches a digit (measured) | depends on the C library: `-E` calls libc `regcomp` with `REG_EXTENDED`, or the GNU regex API when built with `ENABLE_EXTRA_COMPAT`, and `grep.c` has no `\d` case; the lab asserts nothing |
| `sort -k2 -nr` ties | reversed whole line (measured with `gsort` 9.12; source: `compare`) | reversed whole line (measured) | reversed whole line: `compare_keys()` falls back to `strcmp` of the line unless `-s` or `-u`, and `-r` reverses it (`coreutils/sort.c`) |
| `{3}` in awk | gawk: yes (lab) | one true awk 20200816: yes (measured; lab) | not examined |

The awk row for mawk is the one place where the lab branches on the implementation: mawk 20200724 or later must accept `{3}`, and an older mawk fails the test loudly.
`awk` implementations in the matrix: gawk, mawk, the one true awk and BusyBox awk (use `lab_awk_flavor` and `lab_awks`).
The point of the two tables together: choosing the spelling POSIX defines makes every cell of the second table where the implementations differ, or where BusyBox was only read, irrelevant to the result, which is the argument for the scripts in this note.
See [[Userland-Portability-Traps]] and [[awk-Implementations]].

## Worked example

The lab is at [lab](../labs/25-leetcode-shell-problems/); run it with `bats labs/25-leetcode-shell-problems/leetcode-shell-problems.bats`, or under another shell with `LAB_SHELL=dash bats ...`.

Word frequency, `word-frequency.sh` (verbatim from the lab):

```sh
#!/bin/sh
# LeetCode 192 Word Frequency: print "word count" lines, most frequent first.
# Ties are broken by word in byte order, so the output is fully determined.
# usage: word-frequency.sh FILE
if [ "$#" -ne 1 ]; then
  echo "usage: word-frequency.sh FILE" >&2
  exit 2
fi
# A redirection that fails inside a pipeline is lost: sort at the end would still exit 0.
if [ ! -r "$1" ]; then
  echo "cannot read $1" >&2
  exit 2
fi
# The redirection keeps a FILE that starts with "-" from being read as an option.
awk '
{ for (i = 1; i <= NF; i++) count[$i]++ }
END { for (w in count) print w, count[w] }
' <"$1" | LC_ALL=C sort -k2,2nr -k1,1
```

Tenth line, `tenth-line.sh` (verbatim from the lab):

```sh
#!/bin/sh
# LeetCode 195 Tenth Line: print line N (default 10), nothing if the file is shorter.
# sed quits right after printing, so it stops reading as soon as it has the line.
# The ";q;}" spelling is the one POSIX allows: a closing brace must follow a newline or a semicolon.
# N is checked before it is put into the sed script, so it cannot smuggle in another command.
# usage: tenth-line.sh FILE [N]
if [ "$#" -lt 1 ] || [ "$#" -gt 2 ]; then
  echo "usage: tenth-line.sh FILE [N]" >&2
  exit 2
fi
n=${2-10}
case $n in
  '' | *[!0-9]*)
    echo "tenth-line.sh: N must be a positive integer" >&2
    exit 2
    ;;
  *) ;;
esac
if [ "$n" -lt 1 ]; then
  echo "tenth-line.sh: N must be a positive integer" >&2
  exit 2
fi
sed -n "${n}{p;q;}" <"$1"
```

Phone numbers, `valid-phone-numbers.sh` (verbatim from the lab):

```sh
#!/bin/sh
# LeetCode 193 Valid Phone Numbers: print the lines that are "(xxx) xxx-xxxx" or "xxx-xxx-xxxx".
# POSIX ERE, no \d and no -P, so GNU, BSD, macOS and BusyBox grep agree.
# grep exits 1 for "no match", which is an answer here and not a failure; 2 or more is a failure.
# FILE is a grep operand, not a redirection: a failed redirection can exit with status 1,
# which the shell would then be unable to tell apart from "no match".
# usage: valid-phone-numbers.sh FILE
if [ "$#" -ne 1 ]; then
  echo "usage: valid-phone-numbers.sh FILE" >&2
  exit 2
fi
grep -E '^([0-9]{3}-|\([0-9]{3}\) )[0-9]{3}-[0-9]{4}$' -- "$1"
# status is read-only in native zsh (an alias of ?), so the exit code lives in rc.
rc=$?
if [ "$rc" -le 1 ]; then
  exit 0
fi
exit "$rc"
```

Native zsh makes `status` a read-only alias of `?`, so this script stores grep's exit code in `rc` (Alpine zsh 5.9).

Transpose, `transpose-file.sh` (verbatim from the lab):

```sh
#!/bin/sh
# LeetCode 194 Transpose File: rows become columns, fields separated by blanks.
# The table is kept in a two-dimensional array and each output row is written piece by piece,
# so no string is ever grown by repeated concatenation; a short row leaves an empty cell.
# usage: transpose-file.sh FILE
if [ "$#" -ne 1 ]; then
  echo "usage: transpose-file.sh FILE" >&2
  exit 2
fi
awk '
{
  for (c = 1; c <= NF; c++) cell[NR, c] = $c
  if (NF > cols) cols = NF
}
END {
  for (c = 1; c <= cols; c++) {
    for (r = 1; r <= NR; r++) printf "%s%s", (r > 1 ? " " : ""), cell[r, c]
    printf "\n"
  }
}
' <"$1"
```

Transcript of the four scripts on the statements' examples, and of the early-exit proof, run with `sh` on macOS 27.3 (bash 3.2.57 in POSIX mode) from a scratch directory:

```text
$ sh word-frequency.sh words.txt
the 4
is 3
sunny 2
day 1
$ sh valid-phone-numbers.sh file.txt
987-123-4567
(123) 456-7890
$ sh transpose-file.sh table.txt
name alice ryan
age 21 30
$ sh tenth-line.sh l12.txt
Line 10
$ sh producer.sh early.marker | sed -n "10{p;q;}"
Line 10
early.marker: absent
$ sh producer.sh full.marker | sed -n 10p
Line 10
full.marker: exists
$ head -n 10 short.txt | tail -n 1   (short.txt has 3 lines)
l3
```

The last command is the trap: `head -n 10 | tail -n 1` answers `l3` for a three-line file, where the right answer is nothing.

The lab, run under macOS `/bin/sh` (`LAB_SHELL=/bin/sh`), reports `1..35` and 35 `ok` lines (one earlier run found two real script bugs, both fixed: an unreadable file gave status 0, and an empty `N` was treated as 10; a source and GNU-tool review then fixed two GNU-only assertions, the `q` final newline and the `grep` stray-backslash warning, and a BusyBox source read removed the assertions the lab could not back for that `sed` and `grep`; those BusyBox changes were not run).
Its other tests prove the claims in the sections above: tie order with and without the second key, CRLF input, a file named `-x`, the BRE and ERE parenthesis duality, the `grep` flavor arms, interval expressions per awk implementation, ragged and empty transposition input, `N` injection, the read loop's unterminated-line guard, byte-for-byte final-newline behavior, the `q;}` spelling per `sed` flavor, the POSIX seekable-input example, and the SIGPIPE marker.

## Pitfalls

> [!warning] A pipeline hides a failed first stage
> Trigger: `awk '...' <"$1" | sort` with a missing or unreadable file.
> Symptom: the shell prints a redirection error, `sort` sees empty input, and the pipeline exits 0 with no output, so a caller cannot tell "no words" from "no file" (POSIX.1-2024 XCU 2.9.2 gives the status of the last command unless `pipefail` is set).
> Fix: test `[ -r "$1" ]` before the pipeline and exit 2, or set `pipefail` where the shell has it (detect it with `set -o pipefail`; see [[pipefail-and-PIPESTATUS]]).

> [!warning] `head -n 10 | tail -n 1` answers for a short file
> Trigger: a file with fewer than 10 lines.
> Symptom: it prints the last line (`l3` in the transcript), because `head` "shall" copy a short file "in its entirety" and "This shall not be an error" (POSIX.1-2024 XCU head, DESCRIPTION).
> Fix: `sed -n '10{p;q;}'` or `tail -n +10 | head -n 1`, both of which print nothing.

> [!warning] `sed -n 10p` and `awk 'NR==10'` read the whole file
> Trigger: line 10 of a large file.
> Symptom: 0.41 s and 1.46 s on a 64 MB file against 0.002 s for the quitting forms (measured once here), and on a pipe the producer runs to the end.
> Fix: quit after printing, with `q` in `sed` or `exit` in `awk`.

> [!warning] A closing brace right after `q`
> Trigger: `sed -n '10{p;q}'`.
> Symptom: GNU `sed` prints `Line 10`; macOS `sed` fails with `extra characters at the end of q command` and prints nothing, status nonzero.
> Fix: write `q;}`; POSIX requires a newline or semicolon before the brace (POSIX.1-2024 XCU sed, `{`).

> [!warning] `grep -P`, `\d`, and `\w` are not regular expressions in the standard sense
> Trigger: the vault's original `grep -P '^(\d{3}-|\(\d{3}\) )\d{3}-\d{4}$'`.
> Symptom: macOS `grep` exits 2 with `invalid option -- P`; `grep -E '\d'` means a digit on macOS and the letter `d` on GNU `grep` 3.12, which also warns `stray \ before d` (both measured here); POSIX calls the backslash before an ordinary character undefined (POSIX.1-2024 XBD 9.4.2).
> Fix: `grep -E` with `[0-9]`, which every implementation in the matrix accepts.

> [!warning] Status 1 is a result, and a failed redirection can look like it
> Trigger: `set -e` with a bare `grep -E ... file`, or `grep ... < "$1"` followed by `[ $? -le 1 ]`.
> Symptom: a file with no valid number aborts the script silently; conversely, a redirection failure that the shell reports as status 1 is read as "no match" ([[errexit-Semantics-and-Exceptions]]).
> Fix: `grep ... -- "$1"`, then treat 1 as success and 2 or more as failure, as `valid-phone-numbers.sh` does.

> [!warning] Ties in `sort -k2 -nr`
> Trigger: the vault's `awk ... | sort -k2 -nr` with two words of equal count.
> Symptom: the tied words come out in reverse byte order of the whole line (`d 2`, `b 2`, `a 2` in the lab), a result that is deterministic by POSIX, differs from most readers' expectation, and depends on the locale unless `LC_ALL=C` is set.
> Fix: add the explicit tie key, `sort -k2,2nr -k1,1`, under `LC_ALL=C`.

> [!warning] Building a string by repeated concatenation
> Trigger: `s[i] = s[i] " " $i` over many rows.
> Symptom: quadratic time on awks that copy on append: 10.00 s for 100,000 rows with the one true awk 20200816, against 0.31 s when each cell is written with `printf` (measured once here).
> Fix: store cells in a two-dimensional array and print them piece by piece.

> [!warning] A `read` loop loses an unterminated last line
> Trigger: `while IFS= read -r line; do ...; done <file` on a file whose last line has no newline.
> Symptom: `read` sets `line` and returns 1, the loop ends before the body runs, and the last line is dropped (the lab shows `c` lost; POSIX.1-2024 XCU read, DESCRIPTION).
> Fix: `while IFS= read -r line || [ -n "$line" ]; do`.

> [!warning] CRLF input
> Trigger: a file saved with CRLF line endings.
> Symptom: `a` and `a<CR>` are different words in 192, and no line matches in 193 because `$` stops before the CR (lab shows both).
> Fix: `tr -d '\r' <file` first, or state in the contract that input is LF-only.

> [!warning] `for w in $(cat words.txt)` instead of a filter
> Trigger: counting words in a shell loop over an unquoted command substitution.
> Symptom: each result is field split and then pathname expanded, so a word such as `*` becomes the file names of the current directory (POSIX.1-2024 XCU 2.6.5 and 2.6.6).
> Fix: keep the words in a filter (`awk`, `tr`), or `set -f` and a controlled `IFS`; see [[Field-Splitting-and-IFS]] and [[Pathname-Expansion]].

## Security and robustness

- Treat the file operand as data: `<"$1"` and `-- "$1"` stop a file named `-x` from being read as an option (the lab creates one).
- Never put an argument inside an interpreter's program text: `tenth-line.sh` accepts only digits and at least 1 for `N` before it builds the `sed` script, because `1w /path` would otherwise write a file (the lab tries it and finds no file).
  The same applies to `awk -v`, where backslash has a special meaning in the value (POSIX.1-2024 XCU awk, APPLICATION USAGE, which recommends `ENVIRON` or `ARGV` instead), and to any pattern built from user input.
- A pattern taken from untrusted input should not reach a backtracking engine: PCRE behind `grep -P` is one, and whether a given `grep -E` backtracks depends on the implementation; see [[Regex-Engines-NFA-DFA-and-Backtracking]] and [[grep-in-Depth]].
- `sort` writes temporary files under `TMPDIR` when its input exceeds its buffer (coreutils master 2026-11, `src/sort.c`, `DEFAULT_TMPDIR`); on a shared host point `TMPDIR` at a private directory with enough space, since the word list is data.
- Decide the empty-input and short-input contract on purpose: the scripts print nothing and exit 0 for a short file, 2 for a missing one.
- POSIX bounds the length of a text-file input line at `{LINE_MAX}` (POSIX.1-2024 XCU 1.2); input longer than that is outside the contract, so reject or split untrusted input before it reaches these tools.

## The principal's view

These four problems are a good test of whether someone knows the standard utilities or only remembers recipes, and the decision they train is about contracts, not cleverness.
For a throwaway analysis on one machine, the `awk` plus `sort` pipeline is the right tool: constant code, no dependencies, and 0.6 s for two million words.
For anything that ships, write down three things first: what the output must be when input is short, empty, ragged, or CRLF; which order ties take; and which implementations must run it.
The portable subset in this note (`grep -E` with `[0-9]`, `sed -n '10{p;q;}'`, an explicit second sort key under `LC_ALL=C`, per-cell `printf` in `awk`) costs nothing at run time and removes the implementation-specific cells in the portability table from the result.
The trade-off is readability: the explicit forms are longer, and a reader must know why `q;}` and `-k2,2nr -k1,1` are spelled that way, which is what the comments in the scripts are for.
Choose a different tool when the data is large enough that the sort spills (a distributed system or a columnar engine), when records contain embedded newlines or need a real CSV parser (a language with a library), or when the transposition needs more than memory (a column store).
Cost of the alternative: a Python or Go program is ten times the lines of code, a dependency to deploy and a test suite to maintain, so it is worth it only when the shell version has already failed its contract once.
The other pipeline-shaped drills are in [[One-Liner-Drills]] and the design drills in [[Script-Design-Drills]].

## Interview questions

> [!question] L5: What does `printf 'l1\nl2\nl3\n' | head -n 10 | tail -n 1` print, and what should "print the tenth line" do for that input?
>
> > [!success]- Answer
> > It prints `l3`.
> > `head -n 10` copies a short input in its entirety without an error (POSIX.1-2024 XCU head), and `tail -n 1` then prints the last line of what it received.
> > The contract for a file with fewer than ten lines is to print nothing, so the pipeline is wrong.
> > `sed -n '10{p;q;}'` or `tail -n +10 | head -n 1` satisfy it.
> >
> > Follow-up: Which of the two stops reading a very large file after ten lines, and how?

> [!question] L5: Predict the output: `printf 'a 2\nb 2\nc 1\nd 2\n' | LC_ALL=C sort -k2 -nr`.
>
> > [!success]- Answer
> > `d 2`, `b 2`, `a 2`, `c 1`, one per line.
> > The key is field 2 to the end of the line, compared numerically and reversed; the three `2` lines tie, and POSIX orders ties by a whole-line comparison with `-r` still in effect (POSIX.1-2024 XCU sort, `-k`).
> > Adding `-k1,1` as a second key makes the tied lines come out as `a 2`, `b 2`, `d 2`.
> >
> > Follow-up: What does GNU `sort -s` do to that order, and why does POSIX allow the extension?

> [!question] L5: Debug this script: why does it print nothing, and never print `done`, for a file with no valid number?
>
> ```sh
> #!/bin/sh
> set -e
> grep -E '^[0-9]{3}-[0-9]{3}-[0-9]{4}$' file.txt
> echo done
> ```
>
> > [!success]- Answer
> > `grep` exits 1 when it selects no line (POSIX.1-2024 XCU grep, EXIT STATUS), and `set -e` aborts the script on a failing simple command.
> > The script also ignores the second format, `(xxx) xxx-xxxx`.
> > Treat 1 as success and 2 or more as failure, for example by testing `$?` after the call, and add the alternation for the parenthesized form.
> >
> > Follow-up: What changes if the `grep` is the left side of a pipeline, or if `pipefail` is set?

> [!question] L6: Why does `sed -n '10{p;q}'` work on GNU and fail on macOS, and what is the portable spelling?
>
> > [!success]- Answer
> > POSIX requires a newline or semicolon before a closing brace (POSIX.1-2024 XCU sed, `{`), so `q}` is non-conforming and GNU `sed` accepts it as an extension.
> > macOS `sed` reports `extra characters at the end of q command`.
> > The portable form is `10{p;q;}`, or the same commands in separate `-e` arguments.
> >
> > Follow-up: What does `q` print under `-n`, and what changes if you use `Q`?

> [!question] L6: `sed -n 10p`, `sed -n '10{p;q;}'` and `awk 'NR==10'` print the same line; which would you ship for a log file and why?
>
> > [!success]- Answer
> > The `q` form, because it stops reading at line 10 and closes its input.
> > On a pipe, the writer then gets `SIGPIPE` on its next write, so the producer stops too; measured here on a 64 MB file, 0.002 s against 0.41 s for `sed -n 10p` and 1.46 s for `awk 'NR==10'`.
> > The cost is none in correctness: all three print nothing for a short file.
> >
> > Follow-up: What happens to the producer if `SIGPIPE` is ignored in the environment, and what does the producer see?

> [!question] L6: The vault's `transpose-file.sh` builds rows with `s[i] = s[i] " " $i`; why is a rewrite worth it?
>
> > [!success]- Answer
> > Repeated concatenation can copy the accumulated string on every append, so a row of `r` cells costs about `r^2` bytes of copying.
> > On 100,000 rows the one true awk took 10.00 s against 0.31 s for a two-dimensional array printed with `printf` (measured once here), and gawk took 1.50 s against 0.22 s.
> > The rewrite also handles ragged rows without leading spaces, and no algorithm can use less than the file's size in memory.
> >
> > Follow-up: How would you transpose a file that does not fit in memory?

> [!question] L6: Why does `sed -n 1q` leave the rest of a file for `cat` when the file is redirected, but not when it comes through a pipe?
>
> > [!success]- Answer
> > POSIX requires a standard utility that stops before end of file on a seekable input to leave the file offset just past the last byte it processed, and leaves it unspecified for other files (POSIX.1-2024 XCU 1.4).
> > A redirected regular file is seekable, so `sed` repositions the descriptor; a pipe is not, and `sed` has already consumed its buffer.
> > The lab shows lines 2 to 5 for `(sed -n 1q; cat) <file` and nothing for `cat file | (sed -n 1q; cat)`.
> >
> > Follow-up: Which of `head`, `read` and `sed` can you rely on for that behavior, and which share the pipe limitation?

> [!question] L7+: What breaks in the awk word-frequency version on a 500 GB log on one machine, and what do you change?
>
> > [!success]- Answer
> > The `awk` table needs memory for the distinct words, which is small for natural text and unbounded for identifiers, hashes or typos, so measure the distinct count first.
> > If it fits, keep `awk` and `sort`, and run the input through `LC_ALL=C` so comparisons are `memcmp` (GNU `sort` falls back to `memcmp` unless the locale has a non-trivial collation, coreutils `src/sort.c`, `compare`).
> > If it does not, use an external sort: `sort` spills runs to `TMPDIR` and merges 16 at a time, so put `TMPDIR` on a fast, large disk and raise the buffer with `-S`; then count with `uniq -c` on the sorted stream, which holds one line at a time.
> > Past one machine, partition by a hash of the word, count each partition, and merge the small sorted outputs.
> >
> > Follow-up: What do you give up when you partition by hash, and how do you get a global top-k?

> [!question] L7+: A team wants a shell script to be "portable to macOS, Alpine and Debian". Which of these four solutions would you reject in review, and what policy do you write?
>
> > [!success]- Answer
> > Reject any use of `grep -P` or `\d` (not in POSIX; `-P` is rejected by macOS `grep` as measured and by BusyBox `grep` as read in its source, and `\d` means a digit on macOS and the letter `d` on GNU `grep`), `sed '10{p;q}'` (rejected by macOS `sed`), and awk interval expressions where mawk older than 20200724 can run.
> > The policy: write to the POSIX utility description, name the supported implementations, run the lab under each in CI, and branch on measured behavior, never on an operating system file.
> > Where the standard has no answer (for example `sort` stability), state the order you need with explicit keys instead of relying on the default.
> >
> > Follow-up: How do you prove the policy holds when a new implementation (for example uutils) joins the matrix?

> [!question] L7+: Someone proposes `set -o pipefail` to catch a missing file; what does it fix, what does it break, and what do you do instead?
>
> > [!success]- Answer
> > It makes the status of `awk ... <missing | sort` nonzero, which fixes the silent success, but the pipeline status becomes that of the rightmost failing stage, so a `SIGPIPE` death of an upstream writer after an early `q` also fails the pipeline (status 141 in most shells, other values in ksh93 and yash as measured in the shell matrix).
> > It is specified in POSIX.1-2024 XCU 2.9.2 but older shells lack it, so a script that uses it must detect it with `set -o pipefail` first.
> > Test the input with `[ -r "$1" ]` before the pipeline, which works everywhere and fails with a clear message.
> >
> > Follow-up: Where would you still use `pipefail`, and what would you add to tolerate `SIGPIPE` from an upstream stage?

## Related

Prerequisites: [[One-Liner-Drills]]

Next: [[Script-Design-Drills]]

See also: [[03-Data-Structures-Algorithms/02-Practice-Platforms/LeetCode/README|LeetCode solutions]], [[Predict-the-Output-Drills]], [[Debug-This-Script-Drills]], [[sort-Keys-and-Stability]], [[External-Merge-Sort]], [[grep-in-Depth]], [[awk-Associative-Arrays-and-Idioms]], [[sed-Addresses-and-Branching]], [[The-read-Builtin]], [[SIGPIPE-and-EPIPE]], [[Userland-Portability-Traps]]

## Further reading

- [POSIX.1-2024 XCU sort](https://pubs.opengroup.org/onlinepubs/9799919799/utilities/sort.html): the last-resort comparison and the `-k` rules that decide tie order.
- [POSIX.1-2024 XCU sed](https://pubs.opengroup.org/onlinepubs/9799919799/utilities/sed.html): the brace rule, `q`, and the Issue 8 addition of `-E`.
- [POSIX.1-2024 XCU grep](https://pubs.opengroup.org/onlinepubs/9799919799/utilities/grep.html): exit status 0, 1 and above 1.
- [POSIX.1-2024 XCU awk](https://pubs.opengroup.org/onlinepubs/9799919799/utilities/awk.html): the unspecified `for (x in array)` order, `SUBSEP` arrays, and the rationale on interval expressions.
- [POSIX.1-2024 XCU head](https://pubs.opengroup.org/onlinepubs/9799919799/utilities/head.html) and [tail](https://pubs.opengroup.org/onlinepubs/9799919799/utilities/tail.html): short-file behavior and the `+number` form.
- [POSIX.1-2024 XCU read](https://pubs.opengroup.org/onlinepubs/9799919799/utilities/read.html): exit status 1 with the variables set when the last line has no newline.
- [POSIX.1-2024 XCU 1.4 Utility Description Defaults](https://pubs.opengroup.org/onlinepubs/9799919799/utilities/V3_chap01.html): the seekable-input rule and the `(sed -n 1q; cat) < file` example.
- [POSIX.1-2024 XBD 9 Regular Expressions](https://pubs.opengroup.org/onlinepubs/9799919799/basedefs/V1_chap09.html): BRE and ERE grammars, intervals, and the undefined backslash.
- [coreutils sort.c](https://raw.githubusercontent.com/coreutils/coreutils/master/src/sort.c), [tail.c](https://raw.githubusercontent.com/coreutils/coreutils/master/src/tail.c) and [head.c](https://raw.githubusercontent.com/coreutils/coreutils/master/src/head.c): the comparison fall-through, `start_lines`, and `head_lines` with its `lseek` back.
- [GNU sed execute.c](https://raw.githubusercontent.com/mirror/sed/master/sed/execute.c): `output_line`, `output_missing_newline` and the `q` command.
- [mawk CHANGES](https://invisible-island.net/mawk/CHANGES): the dates interval expressions arrived and became the default.
- [FreeBSD grep(1)](https://man.freebsd.org/cgi/man.cgi?query=grep&sektion=1&format=html): the BSD option set (no `-P`) and exit status.
