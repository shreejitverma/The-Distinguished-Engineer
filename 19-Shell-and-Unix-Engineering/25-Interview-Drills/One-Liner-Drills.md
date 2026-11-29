---
type: problem
track: [sde, distinguished]
level:
status: solid
last_reviewed:
sources:
  - "https://pubs.opengroup.org/onlinepubs/9799919799/utilities/V3_chap02.html"
  - "https://pubs.opengroup.org/onlinepubs/9799919799/utilities/sort.html"
  - "https://pubs.opengroup.org/onlinepubs/9799919799/utilities/uniq.html"
  - "https://pubs.opengroup.org/onlinepubs/9799919799/utilities/xargs.html"
  - "https://pubs.opengroup.org/onlinepubs/9799919799/utilities/find.html"
  - "https://pubs.opengroup.org/onlinepubs/9799919799/utilities/sed.html"
  - "https://pubs.opengroup.org/onlinepubs/9799919799/utilities/head.html"
  - "https://pubs.opengroup.org/onlinepubs/9799919799/utilities/tail.html"
  - "https://pubs.opengroup.org/onlinepubs/9799919799/utilities/cut.html"
  - "https://pubs.opengroup.org/onlinepubs/9799919799/utilities/wc.html"
  - "https://pubs.opengroup.org/onlinepubs/9799919799/utilities/paste.html"
  - "https://pubs.opengroup.org/onlinepubs/9799919799/utilities/grep.html"
  - "https://pubs.opengroup.org/onlinepubs/9799919799/utilities/awk.html"
  - "https://man7.org/linux/man-pages/man2/execve.2.html"
  - "https://man7.org/linux/man-pages/man7/pipe.7.html"
  - "https://raw.githubusercontent.com/coreutils/coreutils/master/src/sort.c"
  - "https://raw.githubusercontent.com/coreutils/coreutils/master/src/head.c"
  - "https://raw.githubusercontent.com/coreutils/coreutils/master/src/tail.c"
  - "https://raw.githubusercontent.com/freebsd/freebsd-src/main/usr.bin/xargs/xargs.c"
  - "https://raw.githubusercontent.com/freebsd/freebsd-src/main/usr.bin/uniq/uniq.c"
  - "https://raw.githubusercontent.com/mirror/busybox/master/coreutils/sort.c"
  - "https://raw.githubusercontent.com/mirror/busybox/master/coreutils/uniq.c"
  - "https://raw.githubusercontent.com/mirror/busybox/master/findutils/xargs.c"
  - "https://magicant.github.io/yash/doc/syntax.html"
---

# One Liner Drills

> [!summary] Claim
> A shell one-liner is a data-flow program whose correctness is decided by four things an interviewer is really probing: the record and field contract of every stage, the behavior at the edges (empty input, odd filenames, ties, batching), whether the utility means the same thing on this userland, and which exit status you actually read.

Part of [Interview Drills](README.md) in [Shell and Unix Engineering](../README.md).

## TL;DR

- Mechanism: a pipeline is N concurrent processes joined by `pipe(2)` buffers (64 KiB on Linux), where streaming stages (`tr`, `sed`, `grep`, `awk` without `END`) run in constant memory and barrier stages (`sort`, `tac`, an `awk` `END` block) must read all input before they emit a byte (POSIX.1-2024 XCU 2.9.2; pipe(7)).
- Rule: for every drill state the record separator, the field separator, the sort order, the locale, and the empty-input answer before writing code, then pin the order with `LC_ALL=C` and break every tie explicitly (`sort -k1,1nr -k2,2`, never `sort -rn` alone).
- Trap: a one-liner that is right on the sample is usually wrong on the edge, for example `awk 'NR==FNR{...}'` silently prints nothing when the first file is empty, `xargs -n` batches each print their own `total` line, and `sort -rn` reverses the whole-line tie break while `sort -k1,1nr` does not.
- Portability fact: POSIX.1-2024 gained `find -print0`, `xargs -0`, `xargs -r` and `tail -r`, but `head -n -N`, `tac`, `sed -i`, `uniq -c` padding and `xargs` on empty input still differ between GNU, BSD and macOS, and BusyBox, so the portable answer is the POSIX one and the fast answer names its userland.
- When not to use it: when the data is quoted CSV or JSON, when the logic needs more than one pass of state or error handling beyond an exit status, or when the script will outlive its author; use `awk` with a real parser, `jq`, or a program in a language with types and tests.

## Mental model

```mermaid
flowchart LR
  A["Source<br/>find, cat, printf<br/>bytes + record separator"] -->|"pipe(2)<br/>64 KiB buffer"| B["Streaming stages<br/>tr, sed, grep, awk<br/>one pass, O(1) memory"]
  B -->|"pipe"| C["Barrier stage<br/>sort, tac, awk END<br/>reads ALL input first"]
  C -->|"pipe"| D["Adjacent-only stage<br/>uniq, paste<br/>needs grouped input"]
  D -->|"pipe"| E["Limiter<br/>head -n N<br/>exits early"]
  E --> F["Pipeline status<br/>= last stage<br/>(XCU 2.9.2)"]
  E -. "read end closed:<br/>SIGPIPE or EPIPE" .-> A
```

Bytes flow left to right through anonymous pipes, and every stage is a separate process, so the slowest stage and the largest barrier set the memory and latency of the whole line.
A barrier stage such as `sort` cannot start emitting until its input ends, which is why `sort | head -n 1` still reads everything while `grep | head -n 1` can stop early.
`uniq` only compares neighbours, so it is correct only when a barrier stage upstream has grouped equal records.
The dashed arrow is the early exit: when `head` has its lines it exits, the read end closes, and the next write by the upstream process raises `SIGPIPE` (or fails with `EPIPE`), which is how `yes | head -n 1` terminates.
The status the shell reports is the last stage's, so an upstream failure is invisible unless `pipefail` is set.

## How it works

### The pipeline as processes

POSIX.1-2024 XCU 2.9.2 says that for each command but the last the shell connects standard output "as if by creating a pipe", and that the shell waits for the last command and may also wait for the others.
XCU 2.13 says each command of a multi-command pipeline is in a subshell environment, and that as an extension any or all may run in the current environment.
That one sentence is why `cmd | while read ...; do n=$((n+1)); done; echo "$n"` prints 0 in bash and dash but 3 in native zsh and ksh93: the loop is the last stage and only some shells run it in the parent (measured here, see Portability).
The Linux pipe holds 16 pages since 2.6.11, which is 65,536 bytes with 4 KiB pages (pipe(7), as of 2026-11); a writer blocks when the buffer is full and a reader sees end of file only when every write end is closed.
Writing to a pipe whose read ends are all closed raises `SIGPIPE`, default action terminate, which gives the status 128 + 13 = 141 in most shells (measured here for bash 5.3.15, bash 3.2.57, dash and zsh 5.9.2), while ksh93 reports 256 + 13 and yash 384 + 13 (measured in the shell matrix).

### Why a drill is not "write a command"

A drill is a four-step habit, and the model answers below follow it.
1. Name each stage's contract: what is a record (newline, NUL, paragraph), what is a field (blank run, single character, regex), and what order the stage needs or produces.
2. Classify each stage as streaming or barrier, because that decides memory and whether an early `head` helps.
3. Attack the edges: empty input, a missing final newline, a filename with a space, a newline or a leading dash, ties, and a batch boundary.
4. Name the userland: if the line uses a flag POSIX does not have, say which implementation it needs and give the POSIX fallback.

### Drill 1: top N words

Prompt: print the 3 most frequent words in a text, case-insensitive, ties broken alphabetically.

```sh
tr '[:upper:]' '[:lower:]' | tr -cs '[:lower:]' '\n' | sed '/^$/d' | sort | uniq -c | sort -k1,1nr -k2,2 | head -n 3 | sed 's/^ *//'
```

- `tr -cs '[:lower:]' '\n'` complements the set and squeezes runs, so every maximal run of non-letters becomes one newline; a text that starts with punctuation yields a leading empty line, which `sed '/^$/d'` removes (lab test "does not count the empty word").
- `sort` groups equal words; `uniq -c` counts only adjacent repeats (POSIX.1-2024 XCU uniq: "Repeated lines in the input shall not be detected if they are not adjacent").
- The second `sort` is the interesting stage.
  POSIX XCU sort says that, except with `-u`, lines whose keys compare equal "shall be ordered as if none of the options -d, -f, -i, -n, or -k were present (but with -r still in effect, if it was specified)".
  The consequence is real and the lab proves it: for the input `2 a`, `2 b`, `1 c`, `sort -rn` prints `2 b` before `2 a` (the global `-r` reverses the last-resort whole-line comparison), while `sort -k1,1nr` prints `2 a` before `2 b` (a modifier attached to a key does not reach the last resort).
  GNU `compare()` shows the mechanism: after `keycompare` returns equal it falls through to a whole-line `memcmp` and returns `diff_reversed (diff, reverse)` with the global flag (coreutils sort.c, `compare`); BusyBox does the same in `compare_keys` (busybox sort.c, fallback sort).
- `uniq -c` pads: GNU and BusyBox print the count in 7 columns (busybox uniq.c prints `%7lu` with the comment that it matches GNU coreutils 6.9), FreeBSD prints `%4lld` (freebsd uniq.c); POSIX specifies `"%d %s"`.
  The line `sed 's/^ *//'` strips the padding so the output compares equal everywhere.
- Follow-up: "the file is 200 GB".
  Barrier stages spill: GNU `sort` is an external merge sort ([[External-Merge-Sort]]), so memory is bounded by `-S` and temporary space by `-T`.
  If the vocabulary is small, `awk '{c[$0]++} END{for (w in c) print c[w], w}'` is one pass with memory proportional to the number of distinct words, and it still needs a final `sort` because `for (w in c)` iterates in an unspecified order (POSIX.1-2024 XCU awk).

### Drill 2: dedupe, keeping first-occurrence order

```sh
awk '!seen[$0]++'
```

- `seen[$0]` is created unset on first reference, so the post-increment returns 0, `!0` is true, and the default action prints the line; every later occurrence returns a positive count and is skipped.
- It is a streaming stage with memory proportional to the number of distinct lines, which is the number an interviewer wants you to say.
- `sort -u` is the other answer and it is not equivalent: it sorts (barrier), loses input order, and under a locale without a total collation order POSIX warns that `sort | uniq` and `sort -u` can disagree because `uniq` compares identical lines while `sort -u` compares collation keys (XCU uniq, APPLICATION USAGE).
- Follow-up: "dedupe by the first column only" is `awk '!seen[$1]++'`; "keep the last occurrence" needs a barrier (`tac | awk ... | tac`, or two passes).

### Drill 3: sum the last column

```sh
awk '{ s += $NF } END { print s + 0 }'
```

- `NF` is the field count, so `$NF` is the last field regardless of width.
- `print s` on empty input prints an empty line because `s` was never assigned; `+ 0` forces numeric context and prints `0` (lab tests `sumlast` and `sumlast-naive`, every installed awk).
- awk numbers are doubles: 2^53 = 9007199254740992 and 2^53 + 1 prints as 9007199254740992 in both the one-true-awk 20200816 and gawk 5.4.2 (measured here, 2026-11-28), so sums of 64-bit identifiers or byte counts above 9 PB lose digits silently.
- Follow-up: "what if the field has a thousands separator or a unit suffix?" awk's string-to-number conversion stops at the first non-numeric character, so `1,234` adds 1; strip the commas with `gsub(/,/, "", $NF)` first.

### Drill 4: reverse the lines of a file

```sh
sed -n '1!G;h;$p'
```

- For each line `G` appends the hold space to the pattern space, `h` copies the result back to the hold space, and `$p` prints it on the last line; the hold space is the growing reversed prefix.
- It is POSIX and runs in dash, BSD sed and GNU sed, but each cycle copies the whole hold space, so total copying is quadratic in the number of lines; the awk array version (`{ a[NR] = $0 } END { for (i = NR; i >= 1; i--) print a[i] }`) is linear.
- `tail -r` is in POSIX.1-2024 (Austin Group Defect 877, XCU tail); the macOS (BSD) `tail` has it (measured), the GNU coreutils `tail.c` has no reverse option (its `getopt_long` string is `c:n:fFqs:vz0123456789`), and GNU instead ships `tac`; BusyBox 1.37.0 `tail` rejects `-r` with `unrecognized option: r` (measured in the shell matrix, Alpine).
  The lab compares the `sed` output with `tail -r` wherever `tail -r` exists.

### Drill 5: join lines with commas

```sh
paste -s -d, -
```

- POSIX `paste -s` serial-merges one file onto one line with the `-d` delimiter list between records, and `-` is standard input (XCU paste).
- `tr '\n' ','` is the tempting answer and it is wrong twice: it leaves a trailing comma and no final newline (measured: `a,b,c,` with no newline byte).
- Follow-up: pairing lines is `paste - -`, because each `-` is one more read of the same standard input.

### Drill 6: drop the lines whose key is in a list

```sh
awk 'FILENAME == ARGV[1] { a[$1]; next } !($1 in a)' list data
```

- The famous idiom `awk 'NR==FNR { a[$1]; next } !($1 in a)' list data` relies on `NR == FNR` being true only while reading the first file.
  If `list` is empty, `NR == FNR` stays true for `data` too, `data` is loaded into the array, and nothing is printed: a silent wrong answer exactly when the blocklist is empty (lab test, every installed awk).
- `FILENAME == ARGV[1]` tests the actual operand and is correct for an empty first file; its own limit is that naming the same path twice matches both.
- `grep -v -x -F -f list data` is the POSIX one-liner for whole-line lists: an empty pattern file matches no lines, so `-v` prints everything (measured).
  The trap there is a blank line in `list`: with `-x` it matches only empty lines, and without `-x` it matches every line, so the output is empty (measured).
- For sorted inputs `comm -23` and `join -v 1` are the streaming answers ([[join-and-comm]]).

### Drill 7: group by and sum

```sh
awk -F, '{ s[$1] += $2 } END { for (k in s) print k "," s[k] }' | sort
```

- The `sort` is not decoration: POSIX XCU awk says `for (index in array)` assigns indices "in an unspecified order", and implementations differ.
- `-F,` splits on every comma, so quoted CSV fields break it; say that out loud and name the real answer (a CSV-aware tool).

### Drill 8: transpose

```sh
awk '{ for (i = 1; i <= NF; i++) a[i] = a[i] (NR > 1 ? " " : "") $i; if (NF > n) n = NF } END { for (i = 1; i <= n; i++) print a[i] }'
```

- Column `i` accumulates field `i` of every row; `n` tracks the widest row so the `END` loop covers ragged input.
- It still misaligns when the first row is short, because `a[i]` is created on a later row and gets a leading separator; the lab pins the supported case (first row widest).

### Drill 9: the biggest files

```sh
find . -type f -print0 | xargs -0 wc -c | sed '/^ *[0-9][0-9]* total$/d' | sort -rn | head -n 5
```

- `find -print0` and `xargs -0` entered POSIX.1-2024 (find: "Austin Group Defect 243 is applied, adding the -print0 primary"); the pair is the only newline-safe stream of pathnames, since filenames may contain any byte except NUL and `/`.
- POSIX warns that `-print0 | xargs -0` is less safe than `find -exec ... {} +` because a `find` that dies mid-pathname can hand a truncated path to `xargs`, which processes it as complete (XCU find, APPLICATION USAGE).
- The trap is `wc`: with more than one file operand it prints a `total` line (XCU wc: "an additional line ... the word total"), and `xargs` splits the list into batches, one `wc` per batch, so a large tree yields several `total` lines that outrank every real file in `sort -rn`.
  The lab forces batching with `xargs -n 3` over 8 files and counts exactly 3 `total` lines.
- The fix `sed '/^ *[0-9][0-9]* total$/d'` is safe here because every real line starts with `./`, so a file named `x total` prints `5 ./x total` and survives (lab test); it would not be safe on bare names.
- `xargs` itself bounds the batch: POSIX requires the command line plus environment to stay under `{ARG_MAX}-2048` bytes and, without `-n` or `-s`, at least `{LINE_MAX}` (XCU xargs).
- Follow-up: "without GNU `find -printf`?" a per-file `wc` through `find -exec sh -c 'for f; do ...; done' sh {} +` removes the totals at the cost of a shell loop.

### Drill 10: `ps | grep` without matching the grep

```sh
ps aux | grep '[f]oo'
```

- The pattern `[f]oo` matches the text `foo`, but the grep process's own command line is `grep [f]oo`, which does not contain `foo`, so it never matches itself (lab test with a simulated listing).
- `pgrep` removes the problem where it exists; it is not in POSIX.

### Drill 11: rename `*.txt` to `*.md`

```sh
for f in *.txt; do [ -e "$f" ] || [ -L "$f" ] || continue; base=${f%.txt}; mv -- "$f" "$base.md"; done
```

- `mv --` survives `-n.txt`; quoting survives spaces; `${f%.txt}` strips the shortest matching suffix (POSIX XCU 2.6.2).
- With no match a POSIX shell leaves the pattern unexpanded, so `f` is the literal `*.txt`; the `[ -e ]` guard skips it.
  Native zsh instead aborts with `no matches found` (status 1, measured and asserted for the `zsh` family; `zsh --emulate sh` keeps the literal).
- `-L` keeps dangling symlinks, which fail `-e` because `-e` follows the link.
- Known limit: `mv` overwrites an existing target silently (measured: `x.txt` replaced `x.md`), so a real rename script checks the destination or uses `mv -i` where a terminal exists.

### Drill 12: why the counter is zero

```sh
n=0; printf 'a\nb\nc\n' | while read -r _; do n=$((n + 1)); done; echo "$n"
```

- The loop is the last stage; if the shell forks it, the update happens in a child and `n` stays 0.
- Fix: redirect the loop from a file or a here-document (`done < file`), which runs it in the current shell in every shell (lab test `count-redirect`), or use `shopt -s lastpipe` in bash, which printed 3 here when job control was off.

### Drill 13: slices of a stream

- Line N: `sed -n 'Np;Nq'`, or the `{p;q;}` form.
  Without the `q`, `sed` reads to the end: `yes | sed -n 2p` never terminated within a 3 second bound, while `yes | sed -n '2{p;q;}'` returned at once (measured here).
- Last line: `sed -n '$p'`; all but the last: `sed '$d'`; all but the first: `tail -n +2`.
- `head -n -1` is an extension outside POSIX: GNU has it (coreutils head.c implements it in `elide_tail_lines_pipe`, `elide_tail_lines_seekable` and `elide_tail_lines_file`) and BusyBox 1.37.0 accepts it (measured in the shell matrix), while macOS `head` rejects it with `illegal line count -- -1` (measured), so `sed '$d'` is the portable form.

### Drill 14: second column

- `cut -d' ' -f2` on `a  b   c` prints an empty line, because every single space is a delimiter and field 2 is the empty string between the first two spaces; `awk '{ print $2 }'` prints `b` because awk's default separator is a run of blanks (lab test, every awk).
- POSIX `cut -f` takes one delimiter character, defaulting to tab, and never collapses runs (XCU cut, `-d` and `-f`).

### Drill 15: stop early

```sh
awk 'BEGIN { for (i = 1; i <= 200000; i++) print i }' | head -n 1
```

- The producer would write 1,288,895 bytes (computed from the digit counts of 1 to 200000), about 19.7 times the 65,536-byte pipe capacity, so it must block on a full pipe and then die on `SIGPIPE` once `head` exits.
  The lab makes the producer create a marker file only after its loop; the test asserts the marker never appears.
- The pipeline status is `head`'s (0); with `set -o pipefail` (in POSIX.1-2024 XCU 2.9.2 and `set`) the status becomes the last non-zero, 141 in bash, zsh and dash here, and 13 from macOS ksh93u+ 2012, whose 269 is truncated to 8 bits (measured here).

## Numbers and limits

| Quantity | Value | Source |
|---|---|---|
| Linux pipe capacity | 65,536 bytes (16 pages) since 2.6.11 | pipe(7), as of 2026-11 |
| macOS pipe capacity | starts at 16 KiB, grows to 64 KiB | measured in the shell matrix, 2026-10 |
| `{ARG_MAX}` on macOS 27.3 | 1,048,576 | `getconf ARG_MAX`, measured 2026-11-28 |
| Linux argument space | 1/4 of `RLIMIT_STACK`, capped at 3/4 of `_STK_LIM` (8 MiB), floor of 32 pages | execve(2), as of 2026-11 |
| Linux per-string limit | 32 pages (`MAX_ARG_STRLEN`) | execve(2), as of 2026-11 |
| `xargs` command-line budget | at most `{ARG_MAX}-2048` bytes, default at least `{LINE_MAX}` | POSIX.1-2024 XCU xargs |
| `uniq -c` count width | GNU 7, BusyBox 7, FreeBSD 4 | uniq.c in each tree, fetched 2026-11; macOS and GNU 9.12 widths also measured here |
| BSD `wc -l` field width | 8 characters for a one digit count | measured on macOS 27.3, 2026-11-28 |
| awk integer precision | 2^53 = 9007199254740992 exactly, 2^53 + 1 prints the same | measured, one-true-awk 20200816 and gawk 5.4.2 |
| SIGPIPE status | 141 = 128 + 13 | measured, bash 5.3.15, bash 3.2.57, dash, zsh 5.9.2 |
| Producer bytes in Drill 15 | 1,288,895 (9 x 2 + 90 x 3 + 900 x 4 + 9,000 x 5 + 90,000 x 6 + 100,001 x 7) | computed |
| `xargs -n 3` batches for 8 files | 3 batches, 3 `total` lines | the lab, test "xargs batching" |
| Lab size | 26 tests over 30 drill modes | `labs/25-one-liner-drills/` |

## Portability

Shell-dependent behavior, using the lab modes `count-pipe` and `rename-ext`:

| Behavior | bash 3.2 | bash 5.3 | zsh native | zsh `--emulate sh` | dash | ksh93 | mksh and posh | yash | BusyBox ash |
|---|---|---|---|---|---|---|---|---|---|
| Counter after `printf 3 lines \| while read` | 0 (measured) | 0 (measured) | 3 (measured) | 0 (measured, 5.9.2) | 0 (measured) | 3 (measured, 93u+ 2012 and 93u+m 1.0.10) | 0 (measured, mksh R59 and posh 0.14.1) | 0 (measured, 2.58.1; the yash syntax doc says every pipeline element runs in a subshell) | 0 (measured, 1.37.0) |
| `for f in *.txt` with no match | literal pattern | literal pattern | error `no matches found`, status 1 (measured) | literal pattern (measured) | literal pattern (measured) | literal pattern (measured) | literal pattern (measured) | literal pattern (measured) | literal pattern (measured) |

Utility-dependent behavior (these do not change with the shell):

| Behavior | POSIX.1-2024 | GNU coreutils and findutils | macOS 27.3 (BSD) | BusyBox |
|---|---|---|---|---|
| `tail -r` | yes (Defect 877) | no reverse option in `tail.c`; `tac` instead | yes (measured) | rejected: `unrecognized option: r` (measured, 1.37.0) |
| `head -n -N` | no | yes (`elide_tail_lines_*` in head.c; measured with 9.12 `ghead`) | rejected: `illegal line count` (measured) | yes (measured, 1.37.0) |
| `xargs` with empty input and no `-r` | runs the utility exactly once; with `-r`, zero times | runs the command once (measured with `gxargs` and findutils 4.10.0) | does not run (measured), unlike POSIX.1-2024; `-r` is accepted as GNU compatibility (xargs.c) | runs the command once (measured, 1.37.0); `-r` sets OPT_NO_EMPTY (xargs.c) |
| `sort` tie break | whole line, reversed by global `-r` only | same (`compare` in sort.c) | same (measured) | same (`compare_keys` fallback) |
| `uniq -c` padding | `"%d %s"` | 7 | 4 (FreeBSD source, macOS measured padded) | 7 |
| `sed -i` | not specified | `sed -i EXPR` | requires a suffix argument: `sed -i 's/a/b/' f` fails (measured) | `sed -i EXPR`, no suffix (measured, 1.37.0) |
| `paste -sd, -` | `-s` and `-d` defined | yes | yes (measured) | yes (measured, 1.37.0) |

awk idioms (`!seen[$0]++`, `FILENAME == ARGV[1]`, group by, transpose) are asserted under every awk the machine has through `lab_awks`; mawk 1.3.4, gawk, the one-true-awk 2025-01-16 and BusyBox awk gave identical results for dedupe, both exclusion forms, group by, transpose and the empty-input sum (measured in the shell matrix, Debian, 2026-11-29), and the full matrix run of the suite is paused (as of 2026-11).

## Worked example

The lab is [lab](../labs/25-one-liner-drills/): `drills.sh` holds one mode per drill and `test.bats` attacks each one.
This is a simplified excerpt of the modes used in the transcript below.

```sh
wordfreq)  tr '[:upper:]' '[:lower:]' | tr -cs '[:lower:]' '\n' | sed '/^$/d' | sort | uniq -c | sort -k1,1nr -k2,2 | head -n "$1" | sed 's/^ *//' ;;
tie-rn)    sort -rn ;;
tie-key)   sort -k1,1nr ;;
exclude-naive) run_awk 'NR == FNR { a[$1]; next } !($1 in a)' "$1" "$2" ;;
exclude)       run_awk 'FILENAME == ARGV[1] { a[$1]; next } !($1 in a)' "$1" "$2" ;;
bigfiles)  (cd "$1" && find . -type f -print0 | xargs -0 -n 3 wc -c | sed '/^ *[0-9][0-9]* total$/d' | sort -rn | head -n "$2" | sed 's/^ *//') ;;
```

Output captured on macOS 27.3 under bash 5.3.15 (the `bigfiles-naive` totals depend on `find` order; the lab asserts only that there are exactly 3):

```text
$ drills.sh wordfreq 3 < text            # "The cat; the dog. THE cat a!"
3 the
2 cat
1 a
$ drills.sh tie-rn < counts              # "2 a", "2 b", "1 c"
2 b
2 a
1 c
$ drills.sh tie-key < counts
2 a
2 b
1 c
$ drills.sh exclude-naive emptylist data # data is a, b, c
$ drills.sh exclude emptylist data
a
b
c
$ drills.sh bigfiles-naive tree 4
140 total
75 total
70 total
70 ./f7
$ drills.sh bigfiles tree 4
70 ./f7
60 ./f6
50 ./f5
40 ./f4
```

The transcript above was rerun on the same host on 2026-11-29 and matched byte for byte.
The test run on the same host, `LAB_SHELL=bash`, passed 24 of 26 on its first run; the two failures were test bugs (a missing `sort-plain` mode and a naive-grep fixture without a self-matching line), and after the fixes those two tests and the `count-pipe` test passed on rerun, but the full 26 were not rerun afterwards, and the shell matrix run of the suite is paused (as of 2026-11).

## Pitfalls

> [!warning] NR == FNR with an empty first file
> Trigger: `awk 'NR==FNR{a[$1];next} !($1 in a)' blocklist data` with an empty `blocklist`.
> Symptom: no output at all and exit status 0; the data file is consumed as the list.
> Fix: `FILENAME == ARGV[1]`, or `grep -v -x -F -f`, and test the empty case.

> [!warning] xargs batches each print their own total
> Trigger: `find ... | xargs wc -c | sort -rn | head` on a tree large enough to exceed one `xargs` batch.
> Symptom: several `total` lines at the top, each larger than any file, so the "biggest file" is a sum.
> Fix: delete anchored `total` lines when every path starts with `./`, or avoid multi-operand `wc` (a per-file loop under `find -exec sh -c ... {} +`).

> [!warning] sort -rn is not sort -k1,1nr
> Trigger: tied counts after `uniq -c | sort -rn`.
> Symptom: ties come out in reverse alphabetical order (`2 b` before `2 a`), and a reviewer who "fixed" it by switching to `-k1,1nr` flips the order again.
> Fix: spell the tie break, `sort -k1,1nr -k2,2`, and pin `LC_ALL=C`.

> [!warning] Unquoted filenames through ls and xargs
> Trigger: `ls *.log | xargs rm` or `find . -name '*.log' | xargs rm` with a file named `my app.log`.
> Symptom: `xargs` splits on blanks and treats quotes specially (POSIX warns of this in XCU xargs, APPLICATION USAGE), so it removes `my` and `app.log`, or fails.
> Fix: `find . -name '*.log' -type f -exec rm -- {} +`, or `-print0 | xargs -0 -r rm --`.

> [!warning] Empty input runs the command once under GNU xargs
> Trigger: `grep -l x * | xargs rm` when nothing matches.
> Symptom: GNU and BusyBox `xargs` still run `rm` once with no operands, which fails, and POSIX.1-2024 requires exactly that ("executed exactly once if the -r option is not specified", XCU xargs); macOS `xargs` does nothing, so the bug appears only in production Linux.
> Fix: always write `xargs -r` (in POSIX.1-2024).

> [!warning] wc -l counts newlines, and BSD pads it
> Trigger: `n=$(wc -l < file)` then `[ "$n" -eq 3 ]`, on a file without a final newline or on macOS.
> Symptom: `printf 'a\nb' | wc -l` prints 1 while `awk 'END{print NR}'` prints 2 (POSIX wc counts `<newline>` characters), and macOS `wc -l` pads to width 8, which breaks string comparison.
> Fix: use `awk 'END{print NR}' file`, or strip the blanks with `n=${n##* }` before comparing.

> [!warning] tr '\n' ',' for joining
> Trigger: building a comma list with `tr`.
> Symptom: a trailing comma and no final newline.
> Fix: `paste -s -d, -`.

> [!warning] Subshell variable loss
> Trigger: counting or collecting inside `cmd | while read`.
> Symptom: 0 in bash and dash, the right answer in zsh and ksh93, the same script behaving differently per shell.
> Fix: read from a file or here-document, or restructure with `awk`.

## Security and robustness

- Filenames are attacker data: use `--` before them, `./` prefixes for relative globs, and NUL-separated streams (`-print0`, `xargs -0`, `read -r -d ''` in shells that have it), never `ls` output or a newline-separated list.
- `xargs` is not a quoting layer: it interprets quotes and backslashes in its input (XCU xargs), so a hostile filename with a quote can change argument boundaries.
- Interpolating a variable into a sed script or awk program is code injection; the lab's `nth` mode validates the count with `case` (`*[!0-9]*`) before it reaches `sed`, and a test proves `1;s/a/b/` is rejected with status 2.
- A partial NUL-terminated pathname can be processed as complete after a `find` failure (XCU find, APPLICATION USAGE), so destructive pipelines prefer `find -exec ... {} +` and a dry run.
- A filename may itself contain a newline followed by text shaped like `5 total`, so a line filter such as the `total` delete in Drill 9 can be forged by a hostile directory; use `-exec` on untrusted trees.
- Pin `LC_ALL=C` for any comparison that a guard or a checksum depends on, because collation changes `sort`, `uniq`, `comm` and `join` results between locales.
- Use `set -o pipefail` (POSIX.1-2024) or `PIPESTATUS` where an upstream failure must stop the script, and remember that `head` closing early makes a healthy producer exit 141.
- A rename or delete one-liner needs a dry run that prints the commands first and a collision check, since `mv` overwrites silently.

## The principal's view

The decision is not whether you can write the one-liner but whether it should exist.
A one-liner is right for an interactive investigation, for a CI step whose inputs are controlled, and for glue between two programs that already speak lines.
It is wrong the moment it must handle quoted CSV, nested data, a failure that must be diagnosed, or an audience that cannot read it; there the cost is not the typing, it is the next incident, so move to `awk` with explicit structure, to `jq`, or to Python or a compiled language with tests.

The trade-off is leverage against verification.
A pipeline composes tools that are fast, streaming and battle-tested, but its failure modes (ties, empty input, batching, locale, the last stage's status) are invisible in the source and platform dependent.
The remedy is cheap: pin the locale, spell the tie break, test the empty and one-element cases, and keep the POSIX form in shared scripts while the GNU form stays in your interactive history.
At staff level the question to ask of a one-liner in a review is "what does it print for no input, for one record, and for a hostile filename?", and the lab pattern (one mode, one test per edge, run under every shell and awk) is the answer to build into the team.

## Interview questions

> [!question] L5: Print the 10 most frequent lines of a file, most frequent first.
>
> > [!success]- Answer
> > `sort file | uniq -c | sort -k1,1nr -k2,2 | head -n 10`.
> > `uniq` only collapses adjacent lines, so the first `sort` must group equal lines.
> > The second sort uses a numeric key on the count and an explicit tie break so output is deterministic.
> >
> > Follow-up: What changes if the file has 200 GB of mostly unique lines?
> > Answer: the first `sort` is an external merge sort that spills to temporary files, so size `-S` and `-T`, or use a hash in `awk` only if the number of distinct lines fits in memory.

> [!question] L5: Remove duplicate lines but keep the first occurrence of each, in original order.
>
> > [!success]- Answer
> > `awk '!seen[$0]++'`.
> > The array element is unset (0) on first sight, so `!` makes the pattern true and the line is printed, and the increment makes every later sighting false.
> > `sort -u` is wrong here because it reorders.
> >
> > Follow-up: What is the memory cost?
> > Answer: proportional to the number of distinct lines, since every distinct line is stored as a key.

> [!question] L5: Why does `tr '\n' ',' < file` not produce a clean comma-separated list?
>
> > [!success]- Answer
> > It replaces every newline including the last, so the output ends with a comma and has no final newline.
> > `paste -s -d, -` joins with commas between records only and ends with a newline.
> >
> > Follow-up: How do you do the same for a quoted field?
> > Answer: you stop using line tools; quoting needs a parser.

> [!question] L6: Predict the output of `printf '2 a\n2 b\n1 c\n' | sort -rn` and of the same input through `sort -k1,1nr`.
>
> > [!success]- Answer
> > `sort -rn` prints `2 b`, `2 a`, `1 c`; `sort -k1,1nr` prints `2 a`, `2 b`, `1 c`.
> > POSIX orders tied lines by whole line as if no key options were present but with a global `-r` still in effect, so the global `-r` reverses the tie break and a modifier attached to a key does not.
> > GNU `compare` in sort.c and BusyBox `compare_keys` implement exactly that, and the lab asserts both outputs.
> >
> > Follow-up: How do you make the tie break explicit regardless of implementation?
> > Answer: add a second key, `sort -k1,1nr -k2,2`.

> [!question] L6: Debug this: `find . -name '*.log' | xargs rm` deletes the wrong files, and fails on an empty tree.
>
> > [!success]- Answer
> > `xargs` splits its input on blanks and honors quotes, so a path like `./my app.log` becomes two operands, `./my` and `app.log`.
> > On an empty result GNU `xargs` runs `rm` once with no operands, which fails; POSIX.1-2024 requires that single run unless `-r` is given.
> > Use `find . -name '*.log' -type f -exec rm -- {} +`, or `find ... -print0 | xargs -0 -r rm --`.
> >
> > Follow-up: Why does POSIX still call `-exec +` safer than `-print0 | xargs -0`?
> > Answer: if `find` dies mid-pathname, `xargs -0` may receive a truncated path and process it as complete.

> [!question] L6: Why does a counter incremented in `printf ... | while read ...` print 0 in dash and 3 in native zsh, and how do you fix it portably?
>
> > [!success]- Answer
> > XCU 2.13 puts each pipeline command in a subshell environment but allows any of them to run in the current environment.
> > dash forks the loop, so its `n` update is lost; zsh and ksh93 run the last stage in the current shell.
> > The portable fix is to remove the pipe: `while read -r _; do n=$((n+1)); done < file` (or a here-document), which counts in the current shell everywhere.
> >
> > Follow-up: What does bash's `lastpipe` change?
> > Answer: with `shopt -s lastpipe` and job control off, bash runs the last stage in the current shell, so the same script prints 3.

> [!question] L6: Why is `awk 'NR==FNR{a[$1];next} !($1 in a)' list data` dangerous, and what do you write instead?
>
> > [!success]- Answer
> > `NR == FNR` is true for the whole of `data` if `list` is empty, so the data is loaded as the list and nothing prints, with status 0.
> > Write `FILENAME == ARGV[1]` for the first rule, or use `grep -v -x -F -f list data`.
> >
> > Follow-up: What breaks `grep -x -F -f list` for a list?
> > Answer: a blank line in the list matches empty lines with `-x` and every line without it.

> [!question] L7+: Why does `find ... | xargs wc -c | sort -rn | head -n 1` return a number far larger than any file, and how do you make it correct and robust at 10^7 files?
>
> > [!success]- Answer
> > `xargs` runs `wc` once per batch and each run with more than one operand prints a `total` line, so the largest line is a batch sum.
> > Correct the stream by deleting anchored `total` lines when every path begins with `./`, or avoid totals with a per-file loop under `find -exec sh -c '...' sh {} +`.
> > At 10^7 files the real costs are the exec count (bounded by `{ARG_MAX}-2048` per batch), the `sort` of 10^7 lines (an external merge), and the `stat` calls; if you only need the top N, keep a bounded heap in `awk` or write a small program.
> >
> > Follow-up: What do you check about `ARG_MAX` on Linux versus macOS?
> > Answer: Linux derives it from the stack limit (a quarter of `RLIMIT_STACK`, floor 128 KiB with 4 KiB pages, 32-page per-string cap), while macOS reports 1,048,576, so batch counts differ between the CI box and the laptop.

> [!question] L7+: What do you ask for before approving a 300-character `sed | awk | sort | uniq` pipeline in a nightly job?
>
> > [!success]- Answer
> > Ask for the record and field contract, the locale pin, an explicit tie break, tests for empty input, one record, a missing final newline and a hostile filename, and a statement of the userland (flags that are GNU only).
> > Ask how an upstream failure surfaces: pipeline status is the last stage's unless `pipefail` is set, and a producer closed early by `head` exits 141.
> > If the data is structured (CSV with quotes, JSON) or the logic needs state across records, ask for a real parser or a typed program, because the one-liner's failure modes are silent.
> >
> > Follow-up: What is the cheapest regression test?
> > Answer: one bats test per edge, run under each shell and awk in the matrix, as the lab does.

> [!question] L7+: Why does `yes | head -n 1` terminate while `yes | sed -n 2p` does not, and which exit statuses are involved?
>
> > [!success]- Answer
> > `head -n 1` exits after one line, the read end closes, and the next `yes` write raises `SIGPIPE`; the pipeline status is `head`'s 0, and `yes` dies with 128 + 13 = 141 (visible with `pipefail` or `PIPESTATUS`).
> > `sed -n 2p` prints line 2 but keeps reading to end of input, which never comes, so it never closes the pipe; add `q` as in `sed -n '2{p;q;}'`.
> >
> > Follow-up: Why can an early-exiting `head` change side effects upstream?
> > Answer: the producer is killed mid-run, so any work after its last successful write (a marker file, a final summary) never happens, which the lab's `early-exit` test proves.

## Related

Prerequisites: [[Debug-This-Script-Drills]]

Next: [[LeetCode-Shell-Problems]]

See also: [[Predict-the-Output-Drills]], [[Script-Design-Drills]], [[Unix-Systems-Questions]], [[Staff-Bar-for-Shell-and-Unix]], [[Pipelines-and-And-Or-Lists]], [[Subshells-and-the-Execution-Environment]], [[sort-Keys-and-Stability]], [[uniq-and-Counting]], [[xargs-and-Argument-Batching]], [[find-print0-and-exec-Plus]], [[awk-Associative-Arrays-and-Idioms]], [[sed-Pattern-and-Hold-Space]], [[join-and-comm]], [[tr-cut-and-paste]], [[External-Merge-Sort]], [[Locale-and-LC_ALL]], [[Four-Userlands-GNU-BSD-BusyBox-uutils]], [[Userland-Portability-Traps]], [[SIGPIPE-and-EPIPE]], [[Pipes-and-FIFOs]], [[Program-Startup-argv-envp-and-ARG_MAX]], [[sed-In-Place-Editing-Portability]], [[Pathname-Expansion]]

## Further reading

- POSIX.1-2024 XCU 2.9.2 Pipelines and 2.13 Shell Execution Environment (https://pubs.opengroup.org/onlinepubs/9799919799/utilities/V3_chap02.html): the pipeline and subshell rules behind Drills 12 and 15.
- POSIX.1-2024 `sort` (https://pubs.opengroup.org/onlinepubs/9799919799/utilities/sort.html): the last-resort comparison rule that decides tie order.
- POSIX.1-2024 `xargs` and `find` (https://pubs.opengroup.org/onlinepubs/9799919799/utilities/xargs.html, https://pubs.opengroup.org/onlinepubs/9799919799/utilities/find.html): `-0`, `-r`, `-print0`, the `{ARG_MAX}-2048` budget and the partial-pathname warning.
- POSIX.1-2024 `uniq`, `wc`, `tail`, `paste`, `cut`, `grep`, `awk` (utility pages under the same base URL): the exact output formats and options used by the drills.
- execve(2) and pipe(7) (https://man7.org/linux/man-pages/man2/execve.2.html, https://man7.org/linux/man-pages/man7/pipe.7.html): argument-space limits, pipe capacity and `SIGPIPE`.
- GNU coreutils `sort.c`, `head.c`, `tail.c` (https://raw.githubusercontent.com/coreutils/coreutils/master/src/sort.c): the `compare` function and which options exist.
- FreeBSD `xargs.c` and `uniq.c`, BusyBox `sort.c`, `uniq.c`, `xargs.c`: how the BSD and BusyBox userlands differ on empty input, tie breaks and count width.
- yash syntax documentation (https://magicant.github.io/yash/doc/syntax.html): states that yash runs every pipeline element in a subshell.
