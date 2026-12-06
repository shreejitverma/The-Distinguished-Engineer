---
type: concept
track: [sde, distinguished]
level:
status: solid
last_reviewed:
sources:
  - "https://pubs.opengroup.org/onlinepubs/9799919799/utilities/sed.html"
  - "https://pubs.opengroup.org/onlinepubs/9799919799/utilities/awk.html"
  - "https://raw.githubusercontent.com/mirror/sed/master/doc/sed.texi"
  - "https://raw.githubusercontent.com/freebsd/freebsd-src/main/usr.bin/sed/sed.1"
  - "https://raw.githubusercontent.com/mirror/busybox/master/editors/sed.c"
  - "https://raw.githubusercontent.com/mirror/busybox/master/editors/awk.c"
  - "https://raw.githubusercontent.com/onetrueawk/awk/master/main.c"
  - "https://raw.githubusercontent.com/jqlang/jq/master/docs/content/manual/v1.8/manual.yml"
  - "https://raw.githubusercontent.com/jqlang/jq/master/NEWS.md"
  - "https://raw.githubusercontent.com/jqlang/jq/master/src/main.c"
  - "https://cveawg.mitre.org/api/cve/CVE-2026-40164"
  - "https://cveawg.mitre.org/api/cve/CVE-2026-43894"
  - "https://cveawg.mitre.org/api/cve/CVE-2024-23337"
  - "https://cveawg.mitre.org/api/cve/CVE-2023-50246"
  - "https://raw.githubusercontent.com/uutils/coreutils/main/README.md"
  - "https://raw.githubusercontent.com/mirror/busybox/master/shell/ash.c"
  - "https://git.kernel.org/pub/scm/utils/dash/dash.git/commit/?id=6347b9fc52d742f36a0276cdea06cd9ad1f02c77"
---

# sed, awk, and jq Quick Reference

> [!summary] Claim
> `sed` edits a stream of lines, `awk` computes over records and fields, and `jq` transforms JSON values, and in all three the bugs live at the same three boundaries: how the shell quotes the program, whether data is spliced into the program text, and which stage's exit status the caller actually sees.

Part of [Reference](README.md) in [Shell and Unix Engineering](../README.md).

## TL;DR

- **Mechanism**: each tool takes its program as one `argv` string and its data from files or standard input; `sed` runs the script once per line against a pattern space and a hold space, `awk` runs `BEGIN`, then every pattern-action pair once per `RS`-delimited record, then `END`, and `jq` runs one filter per parsed JSON value (POSIX.1-2024 XCU sed and awk, EXTENDED DESCRIPTION; jq 1.8 manual, Invoking jq).
- **Rule**: pass data as data and never as program text: `ENVIRON` or `ARGV` for `awk` (not `-v`, which processes backslash escapes), `--arg` and `--argjson` for `jq`, and an escaped pattern or a different tool for `sed`; stage a multi-tool pipeline through files, or enable `pipefail` where the shell has it, so each stage's status is seen.
- **Trap**: the status of `a | b | c` is the status of `c` alone, and `jq` itself exits with the status of its last input only, so a failing `sed` or an early malformed document disappears (lab; `jq` `src/main.c`, `main`).
- **Portability fact**: POSIX.1-2024 `sed` has only `-E`, `-e`, `-f`, and `-n`; `-i`, `-s`, `-z`, `\+` in a BRE, and the one-line `a text` form are extensions, and `awk -Ft` means a tab in the one true awk only (`main.c`, `setfs`).
- **When not to use it**: not for nested or quoted formats (JSON with `sed` or `awk`, CSV with `awk -F,`), not for exact integers above 2^53 in `awk` or in `jq` arithmetic, and not for a program that has outgrown one screen or needs tests and types; use `jq` for JSON, [[Miller]] or [[xsv-and-qsv]] for CSV, or [[Python-as-a-Shell-Companion]].

## Mental model

```mermaid
flowchart LR
  SH["shell<br/>quotes the program text,<br/>expands nothing inside single quotes"] --> PT["program text<br/>one argv string"]
  SH --> DT["data<br/>stdin, files, ENVIRON, --arg"]
  PT --> SED["sed<br/>cycle: read line,<br/>run script, autoprint"]
  PT --> AWK["awk<br/>BEGIN, per record<br/>pattern-action, END"]
  PT --> JQ["jq<br/>per JSON value<br/>run one filter"]
  DT --> SED
  DT --> AWK
  DT --> JQ
  SED --> OUT["stdout text<br/>+ one exit status"]
  AWK --> OUT
  JQ --> OUT
  OUT --> NEXT["next pipeline stage<br/>or the caller"]
  NEXT -. "only the last stage's<br/>status survives" .-> ST["pipeline status"]
```

The shell turns the quoted program into a single `argv` string and sends the data down a separate channel, so the tool can tell code from data only if the caller never merges them.
`sed`, `awk`, and `jq` each parse that string into their own program form and then loop over the data: `sed` over lines with two string registers, `awk` over records with global variables and arrays, `jq` over JSON values with a stream of results per filter.
Each run ends with one exit status and a stream of bytes, and the dotted edge is where most real incidents start: the next stage reads whatever the previous one managed to print, and the pipeline reports only the last stage's status.

## How it works

### The three execution models

| | `sed` | `awk` | `jq` |
|---|---|---|---|
| Unit of input | one line, newline stripped | one record (`RS`, default newline), split into fields by `FS` | one JSON text, parsed into a value |
| State between units | the hold space, branch flag, line number | every global variable, array, and open stream | nothing, unless `reduce`, `foreach`, `input`, or `--slurp` carries it |
| Program form | `[address[,address]]command` | `pattern { action }` pairs plus `function` | a filter that maps one value to zero or more values |
| Output default | the pattern space after the script (autoprint) | nothing, until `print` or a pattern with no action | each result, pretty-printed, one per line |
| Parameters | none; build the script text | `ENVIRON`, `ARGV`, `-v name=value`, `name=value` operands | `--arg`, `--argjson`, `--slurpfile`, `--rawfile`, `--args`, `$ENV` |
| Exit status | 0, or greater than 0 on error | 0, greater than 0 on error, or the `exit` expression | 0, 1 and 4 under `-e`, 2, 3, or 5 |

### sed

POSIX.1-2024 defines the cycle: read a line without its newline into the pattern space, apply in sequence every command whose address selects it until a command starts the next cycle or quits, then at the end of the script write the pattern space (unless `-n`) and delete it (POSIX.1-2024 XCU sed, EXTENDED DESCRIPTION).
`D` with a newline in the pattern space restarts the cycle without reading input, and the pattern space and the hold space must each hold at least 8192 bytes.
The deep treatment of that machine is in [[sed-Pattern-and-Hold-Space]], of addresses and branches in [[sed-Addresses-and-Branching]], and of `-i` in [[sed-In-Place-Editing-Portability]]; this section is the lookup table.

Options, as specified and as implemented:

| Option | POSIX.1-2024 | GNU sed | FreeBSD and macOS | BusyBox (master) |
|---|---|---|---|---|
| `-n` | yes | yes | yes | yes |
| `-e SCRIPT`, `-f FILE` | yes, order matters, `-e` pieces are joined by newlines | yes | yes | yes |
| `-E` | yes (added through Austin Group Defect 528, POSIX.1-2024 XCU sed, CHANGE HISTORY) | `-E`, `-r`, `--regexp-extended` | `-E`, and `-r` as a synonym (FreeBSD `sed.1`) | `-E` and `-r` (`sed.c`, `getopt32` string `i::rEne:*f:*`) |
| `-i` | not specified | `-i[SUFFIX]`, optional argument, implies `-s` | macOS usage line is `-i extension`, argument mandatory (measured); FreeBSD main also has `-I` (one line space across files) and `-i` (per file) | `-i[SFX]`, optional argument |
| `-s`, `-z`, `-u`, `--posix`, `--sandbox`, `--debug` | not specified | all GNU (sed manual, Invoking sed) | `-s` rejected on macOS (lab); `-u` and `-l` exist (FreeBSD `sed.1`) | none of them in the option string (`sed -s` is `unrecognized option`, BusyBox 1.37.0) |

BusyBox `sed --version` prints `This is not GNU sed version 4.0`, which contains the text `GNU sed`, so a flavor check has to reject that line before it accepts a GNU version string (BusyBox 1.37.0, measured).

Commands in POSIX.1-2024 (the only ones a portable script may use): `{ }`, `a`, `b`, `c`, `d`, `D`, `g`, `G`, `h`, `H`, `i`, `l`, `n`, `N`, `p`, `P`, `q`, `r`, `s`, `t`, `w`, `x`, `y`, `:`, `=`, `#`.
GNU adds `e`, `F`, `Q`, `R`, `T`, `v`, `W`, `z`, the address forms `0,/re/`, `first~step`, `addr,+N`, and `addr,~N`, and the flags `M` and `e` (sed manual, Command-Line Options and Commands; the address forms are in [[sed-Addresses-and-Branching]]).

The `s` command, field by field (POSIX.1-2024 XCU sed, `s`):

| Piece | Rule |
|---|---|
| Delimiter | any character except backslash and newline; inside a bracket expression the delimiter keeps its normal meaning |
| `&` in the replacement | the matched text; `\&` is a literal ampersand |
| `\1` to `\9` | the text of the n-th group; an unmatched group gives the empty string |
| Newline in the replacement | must be written as backslash-newline; `\n` there is unspecified, though GNU and macOS sed both produce a newline (measured) |
| Flags | `n` (nth match), `g`, `i` (case-insensitive, new in 2024 through Austin Group Defect 779; `I` is a common alias), `p`, `w file`; `g` with `n` is unspecified |
| Empty regex | reuses the last regex used at run time, address or substitute |
| `p` with `-n` | `s/a/A/p` prints twice without `-n` and once with it (POSIX rationale; lab) |

Status: POSIX says only 0 for success and greater than 0 for an error; GNU documents 1 (bad script), 2 (an input file could not be opened, processing continues), 4 (I/O error), and `q` or `Q` with an explicit code (sed manual, Exit status).

### awk

Program structure and `ARGV` processing (POSIX.1-2024 XCU awk):

1. `-v` assignments run first, then every `BEGIN` action in source order.
2. If the program has only `BEGIN` actions, `awk` exits without reading input; with `END` or any pattern it then iterates `ARGV[1]` to `ARGV[ARGC-1]`.
3. For each element: a null string is skipped, a `name=value` form is an assignment executed at that moment (after `BEGIN`, just before the next file), anything else is a file (`-` is standard input).
4. With no file operand, standard input is read, after any assignment operands have run.
5. Every record is matched against every pattern in order; `next` abandons the record, `nextfile` abandons the file, `exit` runs the `END` actions.
6. A named file that cannot be opened makes `awk` write a diagnostic and stop without further action.

Fields and records:

| Rule | Detail |
|---|---|
| `RS` | the first character is the separator (more than one is unspecified); empty `RS` is paragraph mode, where blank lines separate records and newline is always a field separator, whatever `FS` is |
| `FS` default | a single space: skip leading and trailing blanks and newlines, split on runs |
| `FS` one other character | split at each single occurrence, so `FS = "|"` is literal |
| `FS` longer | an extended regular expression; a null `FS` is unspecified |
| Assigning a field | recomputes `$0` joined by `OFS`; assigning `$(NF+2)` creates the gap fields and raises `NF` |
| Assigning `$0` | resets every field and `NF` |
| Reference past `NF` | the uninitialized value, and it does not create a field |

Typing, which is where most surprises live (POSIX.1-2024 XCU awk, Expressions in awk):

- Strings that come from fields, `getline`, `FILENAME`, `ARGV`, `ENVIRON`, `split()` elements, and command-line assignments are numeric strings when they look like numbers.
- A comparison is numeric if both sides are numbers or numeric strings, or one is a number and the other the uninitialized value; otherwise it is a string comparison, and `==` and `!=` compare strings for identity, not collation.
- `x + 0` forces a number and `x ""` forces a string; there are no other explicit conversions.
- An uninitialized variable is both `""` and `0`.
- A number exactly equal to an integer converts to a string as `%d`; any other number uses `OFMT` in `print` and `CONVFMT` elsewhere, both `%.6g` by default.

Built-in variables and functions in POSIX.1-2024: `ARGC ARGV CONVFMT ENVIRON FILENAME FNR FS NF NR OFMT OFS ORS RLENGTH RS RSTART SUBSEP`; arithmetic `atan2 cos sin exp log sqrt int rand srand`; strings `gsub index length match split sprintf sub substr tolower toupper`; I/O `close fflush getline system`; statements `next nextfile delete exit break continue`.
`length(array)` and `delete array` are in POSIX.1-2024, where [[awk-Associative-Arrays-and-Idioms]] records them as new in that edition.
`asort`, `PROCINFO["sorted_in"]`, `--csv`, and `--sandbox` are gawk, not POSIX (`gawk --help` lists `-k --csv` and `-S --sandbox`; the rest are covered in [[awk-Associative-Arrays-and-Idioms]] and [[awk-Implementations]]).

Streams: `print > file` truncates on first open and appends afterwards while the file stays open; `print | cmd` is `popen(cmd, "w")`; `cmd | getline` is `popen(cmd, "r")`; all stay open until `close(expr)` is called with the identical string, and `getline` returns 1, 0, or -1 (POSIX.1-2024 XCU awk, Output Statements and Input/Output).
The lab shows the consequence: a second `cmd | getline` returns 0 until `close(cmd)` has been called, and `print | "sort"` emits nothing until `close("sort")` or exit.

### jq

`jq` reads a stream of whitespace-separated JSON values, runs the filter on each, and prints every result (jq 1.8 manual, Invoking jq).
A filter is a generator: `.[]`, `range(n)`, `,`, `empty`, and `select(f)` produce zero or more outputs, `|` feeds each output of the left side to the right side, and `limit(n; f)` and `first(f)` stop the generator early.
The language, paths, and streaming each have their own note: [[jq-Language]], [[jq-Paths-and-Updates]], [[jq-Streaming-Large-Inputs]].

Options worth knowing (jq 1.8 manual; all measured on jq 1.8.2 where marked by a lab test):

| Option | Effect |
|---|---|
| `-n` | run once with `null` input; use it with `input` and `inputs` to read manually |
| `-R`, `-Rs` | each line is a string; with `-s` the whole input is one string |
| `-s` | slurp every input value into one array |
| `-c`, `--tab`, `--indent n` | compact output, tab indent, or an indent of up to 7 spaces |
| `-r`, `-j`, `--raw-output0` | raw strings; `-j` omits the newline; `--raw-output0` ends each output with NUL and exits non-zero if a value contains NUL (manual; added in 1.7) |
| `-a`, `-S` | escape non-ASCII; sort object keys on output |
| `--arg n v`, `--argjson n j` | bind `$n` to a string or to parsed JSON |
| `--slurpfile n f`, `--rawfile n f` | bind an array of values or the file text |
| `--args`, `--jsonargs` | the remaining arguments are `$ARGS.positional`, as strings or as JSON |
| `-e` | exit 1 if the last output is `false` or `null`, 4 if there was no output |
| `--stream`, `--seq` | path-leaf event stream; RFC 7464 framing |
| `-f FILE` | read the program from a file; the first argument is then a data file |

Exit status (jq 1.8 manual and `src/main.c`, enum with `JQ_ERROR_SYSTEM = 2`, `JQ_ERROR_COMPILE = 3`, `JQ_ERROR_UNKNOWN = 5`):

| Status | Cause | Lab |
|---|---|---|
| 0 | the program ran (or, with `-e`, the last output was truthy) | yes |
| 1 | with `-e`, the last output was `false` or `null` | yes |
| 2 | usage problem, or an input file that cannot be read | yes |
| 3 | the program does not compile | yes |
| 4 | with `-e`, no output was produced | yes |
| 5 | a runtime error, `halt_error` without a code, or an input parse error | yes (runtime error); parse error measured on 1.8.2 |

The manual's `--exit-status` prose lists only 2, 3, and 0 besides the `-e` codes (its `halt_error` entry gives 5 as the default code), but `main.c` assigns `JQ_ERROR_UNKNOWN` (5) to a parse error and `process()` returns it for a runtime error (both measured as 5 on 1.8.2).
In the main loop, `ret = process(...)` is reassigned for every input, so the final status reflects the last input only, and a parse error breaks the loop with status 5 (jq `src/main.c`, `main`, as of 2026-11).

### Choosing the tool

| The data is | The job is | Use | Why |
|---|---|---|---|
| lines of text | substitute, delete, or insert by pattern or line number | `sed` | one pass, no state, smallest program |
| lines of text | multi-line edit with at most a hold buffer | `sed` with `N`, `H`, `x` | see [[sed-Pattern-and-Hold-Space]] |
| whitespace or single-character delimited columns | filter, sum, group, count, reformat | `awk` | fields, arrays, and arithmetic are built in |
| paragraphs or `key: value` blocks | one record per block | `awk` with `RS = ""` | but not portably with a regex `FS` in mawk (lab) |
| JSON or JSON lines | select, reshape, aggregate | `jq` | it parses; regular expressions do not |
| CSV, TSV with quoting, YAML, XML | anything | a parser for that format | see [[CSV-Quoting-and-Edge-Cases]], [[yq-Variants-and-YAML-Hazards]], [[Miller]] |
| lines | count distinct, sort, join | `sort`, `uniq`, `join` | see [[sort-Keys-and-Stability]], [[uniq-and-Counting]], [[join-and-comm]] |
| anything with more than a screen of logic | state, types, tests | [[Python-as-a-Shell-Companion]] | see [[When-to-Stop-Using-Text-Tools]] |

## Numbers and limits

| Quantity | Value | Source |
|---|---|---|
| sed pattern space and hold space, minimum | 8192 bytes each (historical 4000 bytes, early proposal 20480) | POSIX.1-2024 XCU sed, EXTENDED DESCRIPTION and RATIONALE |
| sed distinct `w` files, minimum | 10 | POSIX.1-2024 XCU sed, RATIONALE |
| sed label length that must be unique | at least 8 bytes | POSIX.1-2024 XCU sed, Editing Commands |
| GNU sed `l` wrap width | 70 by default; `-l N`, 0 means never wrap | sed manual, Invoking sed |
| GNU sed exit statuses | 0, 1, 2, 4 | sed manual, Exit status |
| awk record length that must be supported | up to `LINE_MAX` bytes | POSIX.1-2024 XCU awk, INPUT FILES |
| awk `CONVFMT` and `OFMT` defaults | `%.6g` | POSIX.1-2024 XCU awk, Variables and Special Variables |
| awk `srand` seed range | 0 to 2147483647 | POSIX.1-2024 XCU awk, Arithmetic Functions |
| awk 65536 colliding keys | one true awk 12.7 s against 0.09 s for non-colliding keys; BusyBox 12.6 s against 0.04 s | measured in the lab of [[awk-Associative-Arrays-and-Idioms]] |
| jq `--indent` | at most 7 | jq 1.8 manual, Invoking jq |
| jq array or object size | at most 536870912 (2^29) elements since 1.8.0 | jq NEWS 1.8.0, fix for CVE-2024-23337 |
| jq number literal digits | rejected above 999999999 digits since 1.8.2 | jq NEWS 1.8.2, CVE-2026-43894 |
| jq 1.8.2 CVE fixes listed | 16 | jq NEWS 1.8.2 (counted) |
| jq literal `10000000000000001` | printed unchanged by `.`; `. + 0` collapses to `1e+16` on 1.8.2 | measured; the lab asserts both |
| jq exit statuses | 0, 1, 2, 3, 4, 5 | jq 1.8 manual and `src/main.c` |
| jq hash-collision slowdown | a crafted object of about 100 KB makes lookups O(n) and any expression O(n^2) before the seed was randomized | CVE-2026-40164 record (CVE Program) |

## Portability

Shell axis: the program text is the same bytes in every shell, so the shell matters only for how a script builds it, runs the stages, and checks them.
The lab runs every test under `LAB_SHELL`, so a divergence in how the program text reaches the tool would fail a test in that shell.

| Shell | Single-quoted program reaches the tool unchanged | `set -o pipefail` | `$'...'` for a newline in a script | Unquoted `$cmd` splits into words |
|---|---|---|---|---|
| POSIX sh (spec) | yes (XCU 2.2.2, Single-Quotes) | yes, added in 2024 | yes, added in 2024 (XCU 2.2.4) | yes (XCU 2.6.5) |
| macOS bash 3.2 (`/bin/sh`) | yes (lab) | yes | yes | yes |
| bash 5.x | yes (lab) | yes | yes | yes |
| zsh native | yes (lab) | yes | yes | no, unless `SH_WORD_SPLIT` (shell matrix) |
| zsh `--emulate sh` | yes (lab) | yes | yes | yes (shell matrix) |
| dash 0.5.12 | yes (lab) | yes in Debian 13's 0.5.12-12 (measured in the shell matrix image); upstream added it in commit 6347b9fc, committed 2024-04-05, after the 0.5.12 release | no (literal `$`, shell matrix) | yes |
| ksh93, mksh, yash | yes (lab) | yes | yes | yes |
| posh 0.14.1 | yes (lab) | no, "set: pipefail: bad option" (measured in the shell matrix image) | no (shell matrix) | yes |
| BusyBox ash 1.37 | yes (lab) | yes (measured in the shell matrix image) | yes when built with `CONFIG_ASH_BASH_COMPAT` (`ash.c` defines `BASH_DOLLAR_SQUOTE` as `ENABLE_ASH_BASH_COMPAT`; on in the Alpine and Debian builds, shell matrix) | yes |

The lab was run here under one shell only (macOS `/bin/sh`, bash 3.2 in POSIX mode), so every other shell row rests on the cited notes and on hand measurements in the Debian matrix image (the `pipefail` and `$'...'` cells for dash, posh, BusyBox ash, mksh, ksh93, bash, and zsh) until the matrix runs it.
Sources for the `pipefail`, `$'...'`, and splitting columns: [[Pipelines-and-And-Or-Lists]], [[Dollar-Single-Quotes]], and the shell matrix results recorded in [[Shell-Feature-Portability-Map]].

Cells marked lab are asserted by `quickref.bats`.
The BSD and macOS, one true awk, gawk, and `jq` 1.8.2 arms were run on the author's Mac, the GNU `sed` arms were checked by hand against `gsed` 4.10, and the BusyBox 1.37.0 and mawk 1.3.4 arms were measured by hand in the Alpine and Debian matrix images until the matrix runs the lab.

Utility axis, `sed`:

| Behavior | POSIX.1-2024 | GNU sed 4.10 | BSD and macOS sed | BusyBox sed |
|---|---|---|---|---|
| `s/a\+/X/` on `aaa` | `\+` in a BRE is undefined | `X` (lab) | `aaa`, the plus is literal (lab) | `X` with glibc and with musl: the BRE goes to the C library `regcomp` (`sed.c`, `xregcomp`; measured in the shell matrix images) |
| `sed -E 's/a+/X/'` | required | `X` (lab) | `X` (lab) | `X` (lab) |
| one-line `a text` | not allowed, `a\` then newline then text | accepted, a GNU extension (sed manual) | rejected, "expects \ followed by text" (lab) | accepted (`sed.c`, parse of `a`, `i`, `c`) |
| `a\` newline `text` | required | works (lab) | works (lab) | works (lab) |
| `-s` | not specified | accepted (lab) | rejected (lab) | rejected (option string) |
| `printf a \| sed p`, bytes out | input must be a text file, so unspecified | 3, newline added between and none at the end (lab) | 2, nothing added (lab) | 3 (lab asserts; measured on 1.37.0 in the shell matrix images) |
| `{ s//x/; p }` with `p}` on one line | newline or `;` must precede `}` | accepted (measured) | rejected: "extra characters at the end of p command" (measured) | accepted (measured 1.37.0) |
| `s/hello/X/I` and `/i` | `i` only, `I` is a common alias | both (measured) | both (measured) | both (measured 1.37.0) |

Utility axis, `awk`:

| Behavior | POSIX.1-2024 | gawk | mawk | one true awk | BusyBox awk |
|---|---|---|---|---|---|
| `-v 'k=a\tb'` length of `k` | escapes are processed, so 3 | 3 (lab) | 3 (lab) | 3 (lab) | 3 (lab) |
| `ENVIRON["KEY"]` for `a\tb` | no escape processing, so 4 | 4 (lab) | 4 (lab) | 4 (lab) | 4 (lab) |
| `-Ft` | `t` is a letter | letter (lab) | letter (lab asserts; measured 1.3.4) | a tab: `setfs()` "wart: t=>\t" (`main.c`, lab) | letter (lab asserts; measured 1.37.0) |
| `RS = ""`, `FS = ":"`, input `a:b` newline `c:d` | newline always separates fields, 4 fields | 4 (lab) | 3, newline is not a separator (shell matrix; the lab asserts it) | 4 (lab) | 4 for a record followed by a blank line, but the last record keeps its final newline as an empty field, so `a:b` newline `c:d` newline at end of input gives 5 (measured 1.37.0 in the shell matrix images; the lab asserts the trailing empty field) |
| `2**3` | not in the grammar | 8, but a syntax error under `--posix` (measured) | syntax error (measured 1.3.4) | 8 (measured 20200816) | 8 on Alpine; the Debian build fails with "Math support is not compiled in" (measured 1.37.0) |
| `"0x1A" + 0` | not a decimal NUMBER token | 0 (measured 5.4.2) | 0 (measured 1.3.4) | 26 in 20200816 (measured), 0 in the 2025-01-16 release (measured in the Debian matrix image) | 26 (measured 1.37.0) |
| `substr("hello", -1, 3)` | at most 3 characters from position -1 | `hel` (measured) | `hell` ([[awk-Implementations]]) | `hel` (measured) | `hel` ([[awk-Implementations]]) |
| default `awk` | any | not the default on Debian, Alpine, or macOS | Debian | macOS | Alpine (shell matrix) |

Utility axis, `jq` (the release that introduced the behavior, from NEWS and the manual):

| Behavior | Introduced or changed |
|---|---|
| exact `-e` exit codes: 0 truthy, 1 for `false` or `null`, 4 for no output | 1.7 |
| decimal number literals preserved by `.`, comparison uses the full value, arithmetic truncates | 1.7 |
| decNumber converted to binary64 on arithmetic instead of decimal64 | 1.7.1 |
| `--raw-output0`, `pick(f)`, `abs`, `debug(msgs)`, `scan(re; flags)`, `if` without `else`, `halt` and `halt_error` exit at once | 1.7 |
| `trim`, `ltrim`, `rtrim`, `trimstr`, `skip(n; f)`, `@urid` | 1.8.0 |
| `ltrimstr` and `rtrimstr` error on non-strings; `limit` errors on a negative count; `tonumber` rejects surrounding whitespace | 1.8.0 |
| precision kept on unary minus, `abs`, `length` | 1.8.0 |
| 16 CVE fixes including hash-seed randomization and a digit limit on number literals | 1.8.2 |

The `uutils` coreutils README (fetched 2026-11-29) mentions neither `sed` nor `awk`, so there is no `uutils` column; the multicall `sed` and `awk` on a Rust userland are other projects (as of 2026-11).
The userland-wide picture is in [[Userland-Differences-Map]], [[Four-Userlands-GNU-BSD-BusyBox-uutils]], and [[Userland-Portability-Traps]].

## Worked example

[lab](../labs/27-sed-awk-and-jq-quick-reference/)

`summarize.sh` is a four-stage pipeline in which `sed` cleans the text, `awk` aggregates it, `sort` fixes the order that `for (k in n)` does not define, and `jq` shapes JSON.
Each stage writes a file so that `set -e` sees its status; the pipeline form would hide a failing `sed` (see the pitfall below).

```sh
#!/bin/sh
# summarize.sh LOGFILE: per-service request count, error count, and mean latency as one JSON array.
# Input lines: SERVICE STATUS LATENCY_MS (CRLF line ends, comment lines, and blank lines are tolerated).
# Four stages, each staged through a file so that a failing stage stops the script:
#   sed cleans the text, awk aggregates, sort fixes the order, jq shapes the JSON.
set -eu

[ "$#" -eq 1 ] || {
  echo "usage: summarize.sh LOGFILE" >&2
  exit 2
}
case $1 in
  -*) set -- "./$1" ;; # a name that starts with - must not be read as an option; an absolute path is untouched
  *) ;;
esac

work=$(mktemp -d "${TMPDIR:-/tmp}/summarize.XXXXXX") || exit 1
trap 'rm -rf "$work"' EXIT
trap 'exit 1' HUP INT TERM

cr=$(printf '\r')

# Stage 1 (sed): strip CR, drop comment lines and blank lines.
sed -e "s/${cr}\$//" -e '/^[[:space:]]*#/d' -e '/^[[:space:]]*$/d' "$1" >"$work/clean"

# Stage 2 (awk): one tab-separated row per service; a malformed latency is counted and reported on stderr.
awk '
  $3 !~ /^[0-9]+$/ { bad++; next }
  { n[$1]++; sum[$1] += $3; if ($2 >= 500) err[$1]++ }
  END {
    for (k in n) printf "%s\t%d\t%d\t%.1f\n", k, n[k], err[k], sum[k] / n[k]
    if (bad) printf "summarize: skipped %d malformed line(s)\n", bad > "/dev/stderr"
  }
' "$work/clean" >"$work/agg"

# Stage 3 (sort): for (k in n) has no defined order, so fix it explicitly in the C locale.
LC_ALL=C sort "$work/agg" >"$work/sorted"

# Stage 4 (jq): raw lines in, one compact JSON array out.
jq -R -n -c '[inputs | split("\t") | {service: .[0], requests: (.[1] | tonumber), errors: (.[2] | tonumber), mean_ms: (.[3] | tonumber)}]' "$work/sorted"
```

Input, with CRLF line endings on the first four lines (the comment, two `api` lines, and the blank line), and one malformed latency:

```text
# service status latency_ms
api 200 12
api 503 31

web 200 40
api 200 21
web 500 x
web 200 60
```

Expected output (the lab asserts both lines; stderr and stdout interleave in any order):

```text
summarize: skipped 1 malformed line(s)
[{"service":"api","requests":3,"errors":1,"mean_ms":21.3},{"service":"web","requests":2,"errors":0,"mean_ms":50.0}]
```

Reading it: `sed` removed the CR, the comment, and the blank line; `awk` skipped the line whose latency is `x`, counted the 503 as the only error for `api`, and printed `%.1f` of 64 divided by 3, which is 21.3; `sort` put `api` before `web`; `jq -R -n` read raw lines through `inputs`, split on tab, converted with `tonumber`, and emitted one compact array.
The tests also assert the argument rule: a file named `-dash.log` is read because the script prefixes `./` only to names that start with a dash, and an absolute path is untouched.

The quick-reference facts above are each a small test in the same lab (`quickref.bats`): the `p` flag printing twice, `-E` and `\2\1`, `-i.bak`, `-s`, the `a\` form, the missing final newline, `\+`, `-v` versus `ENVIRON`, assignment timing, numeric strings, `-Ft`, field rebuild, paragraph mode, `getline` and `close`, `jq -e` statuses, `//`, `--arg`, `@sh`, `-R`, `-s`, `.a?`, `limit`, key order, `--stream`, `@csv`, `@tsv`, and the number literal.

## Pitfalls

> [!warning] The pipeline status belongs to the last stage
> Trigger: `sed -f script.sed input | awk ... | jq ...` in a script.
> Symptom: `sed` fails (a bad regex, a missing file), `awk` and `jq` see empty input, `jq .` prints nothing and exits 0, so the script reports success; the lab shows `pipeline=0` while the same `sed` alone fails.
> Fix: stage through files as `summarize.sh` does, or set `pipefail` where the shell has it (not posh 0.14.1, nor a dash built without upstream commit 6347b9fc of 2024-04-05, although Debian 13's dash 0.5.12-12 has it, as measured in the shell matrix; see [[Pipelines-and-And-Or-Lists]]); never assume a quiet success means a stage ran.

> [!warning] jq reports the status of the last input only
> Trigger: `jq` over several documents where an earlier one fails and the last one succeeds, or `jq -e` with a filter such as `select(.ok)` over several documents.
> Symptom: a runtime error on an earlier input goes to stderr, later inputs are still processed, and the exit status is 0; with the order reversed it is 5 (lab).
> Under `-e`, an input that produces no output leaves the earlier input's result in force, so `printf 'true\nfalse\n' | jq -e 'select(.)'` exits 0 (lab).
> Fix: `src/main.c` assigns `ret = process(...)` for each input, so check inputs one at a time, or slurp with `-s` and assert over all documents in one filter, for example `jq -s -e 'all(.[]; .ok == true)'`.

> [!warning] awk -v and name=value operands process backslash escapes
> Trigger: `awk -v pattern="$user_value"` where the value contains `\t`, `\n`, or a backslash before a quote.
> Symptom: the 4 characters `a`, backslash, `t`, `b` arrive as 3 characters with a real tab in the middle, while `ENVIRON["KEY"]` keeps all 4 (lab).
> Fix: POSIX.1-2024 says applications that need to pass strings without special interpretation should use `ARGV` or `ENVIRON` (XCU awk, APPLICATION USAGE); `KEY=$value awk '... ENVIRON["KEY"] ...'`.

> [!warning] Numeric strings turn string equality into number equality
> Trigger: `awk -F'\t' -v k="$key" '$1 == k'` where keys look like numbers.
> Symptom: `1.0` also selects the row `1`, because both sides are numeric strings and compare as numbers; the lab selects both rows.
> Fix: force strings on both sides, `$1 "" == k ""`, as `params.sh` does (POSIX.1-2024 XCU awk, Expressions in awk).

> [!warning] Splicing a value into program text injects code
> Trigger: `jq ".[] | select(.name == \"$name\")"`, `awk "BEGIN { k = \"$k\" }"`, or `sed "s/$pattern/x/"`.
> Symptom: a value such as `x" or true or "y` selects every element in `jq`; in `awk` a value with `"; system("...")` runs a command (the lab creates the marker file); in `sed` a value with `/` or `&` changes the command or an unescaped `.` matches anything.
> Fix: `jq --arg`, `awk` through `ENVIRON`, and for `sed` escape `[ ] \ . * ^ $ /` and refuse newlines, as `params.sh` does, or use `awk` for exact string matching.

> [!warning] The p flag duplicates the autoprint
> Trigger: `sed 's/a/A/p'` without `-n`.
> Symptom: every changed line is printed twice; with `-n` once.
> Fix: pair `p` with `-n`; POSIX.1-2024 chose the BSD and System V behavior, and some System V systems printed once (POSIX rationale for sed).

> [!warning] GNU-only sed syntax on macOS
> Trigger: `sed -i 's/a/b/' f`, `sed 'a text'`, `sed 's/a\+/X/'`, `sed -s`, or `p}` on one line, tested only on Linux.
> Symptom: on macOS the first takes `s/a/b/` as the backup suffix, the second fails with "expects \ followed by text", the third silently leaves the line unchanged (the plus is literal), the fourth is "illegal option", and the fifth is "extra characters at the end of p command" (lab and measured).
> Fix: write `sed -i.bak ... f && rm -f f.bak`, `a\` newline `text`, `-E` with `+`, loop over files for `-s`, and `p;}` (see [[sed-In-Place-Editing-Portability]] and [[Userland-Portability-Traps]]).

> [!warning] awk -Ft is a tab in the one true awk
> Trigger: `awk -Ft '{print $1}'` on macOS, whose `awk` is the one true awk.
> Symptom: the input `atb:c` prints `atb:c` there and `a` in gawk (lab), because `main.c` rewrites an `FS` of `t` to a tab with the comment "wart: t=>\t".
> Fix: write `-F'\t'` or `-F "$(printf '\t')"` for a tab and `-F'[t]'` for the letter.

> [!warning] jq numbers are doubles after arithmetic
> Trigger: a 64-bit identifier or a decimal with many digits passes through `jq` arithmetic, `tonumber`, or an older `jq`.
> Symptom: `10000000000000001` prints unchanged through `.` on jq 1.7 and later, but `. + 0` rounds to `1e+16` (measured 1.8.2); on jq 1.6 and earlier, which predate the 1.7 change to decimal number literals, the literal itself is rounded (jq NEWS 1.7, Language changes; jq 1.6 not run here).
> Fix: keep identifiers as strings in the producer, compare with `==` rather than arithmetic, and read the jq manual's Identity section, which says the behavior is descriptive of the current version and not a promise.

> [!warning] The // default also replaces false
> Trigger: `.enabled // true`.
> Symptom: an explicit `false` becomes `true`, because `//` takes the right side for `false` and `null`, while `0`, `""`, and `[]` are kept (lab).
> Fix: test presence explicitly: `if has("enabled") then .enabled else true end`, or `.enabled | if . == null then true else . end`.

## Security and robustness

- **Data is never program text.**
  The three tools execute what they are given: `awk` has `system()` and pipes, GNU `sed` has the `e` command, the `s///e` flag, and `w` or `r` with arbitrary paths, and `jq` programs can read `$ENV`, `input_filename`, and files named by `--rawfile` or `import`.
  `params.sh` below shows the three safe channels, and the lab proves an injected `awk` program creates a file while the `ENVIRON` form does not.
- **Constrain the tool when you must run someone else's script.**
  GNU `sed --sandbox` rejects `e`, `w`, and `r` before running (sed manual, Invoking sed), and `gawk -S` (`--sandbox`) makes `system()` and every redirection fatal, including `print > file`, `print | cmd`, `cmd | getline`, and `getline < file` (measured on gawk 5.2.1; the gawk manual itself was not reachable); BSD and BusyBox `sed` have no such option.
- **Resource attacks on the parser, not only the program.**
  jq 1.8.2 randomizes the hash seed because a crafted object of about 100 KB degraded every lookup to O(n) (CVE-2026-40164 record), rejects number literals over 999999999 digits (CVE-2026-43894), and 1.8.0 caps arrays and objects at 2^29 elements after an integer overflow on index 2147483647 (CVE-2024-23337); jq 1.7 had a heap buffer overflow in `jvp_literal_number_literal`, fixed in 1.7.1 (CVE-2023-50246, per jq NEWS and the CVE record).
  Run a current `jq` on untrusted JSON and bound it with `timeout` and `ulimit`; the same collision attack on awk arrays is measured in [[awk-Associative-Arrays-and-Idioms]], and pattern cost is in [[ReDoS]].
- **File names are untrusted.**
  A name starting with a dash is an option: prefix `./` only to names that start with `-` (an absolute path stays untouched, as the lab asserts), or put `--` before operands where the tool accepts it ([[Argument-Injection-and-Double-Dash]]).
- **Temporary files.**
  Scratch space comes from `mktemp -d` with an EXIT trap, never a fixed name in a shared directory ([[mktemp]], [[Temporary-File-Attacks]]).
- **Terminals.**
  `jq -r`, `awk print`, and `sed` pass control bytes through, so untrusted text printed to a terminal can inject escape sequences; filter or escape it first ([[Terminal-Escape-Injection]]).
- **Locale.**
  POSIX recommends `LC_ALL=C` (or at least `LC_CTYPE` and `LC_COLLATE`) when processing pathnames because bytes that are not valid characters make `sed` and `awk` behavior undefined (POSIX.1-2024 XCU sed and awk, APPLICATION USAGE); see [[Locale-and-LC_ALL]] and [[Unicode-and-UTF-8-in-Text-Tools]].
- **In-place edits and data loss.**
  `sed -i` replaces the file with a new inode and is not atomic against a crash or a concurrent reader ([[sed-In-Place-Editing-Portability]]); `jq` has no in-place option, so write a temporary file and `mv` it ([[Atomic-Writes]]).

`params.sh`, the lab script, shows the three safe channels for the same job (print the rows whose first tab-separated field equals a key):

```sh
#!/bin/sh
# params.sh MODE KEY FILE: print the lines of FILE whose first tab-separated field is exactly KEY,
# passing KEY to the tool as data and never as program text.
#   awk: KEY travels in the environment (ENVIRON), because -v would process backslash escapes.
#   jq:  KEY travels through --arg, which always binds a string.
#   sed: KEY is escaped for a basic regular expression; a newline cannot be escaped, so it is refused.
set -eu

[ "$#" -eq 3 ] || {
  echo "usage: params.sh awk|jq|sed KEY FILE" >&2
  exit 2
}
mode=$1 key=$2 file=$3
tab=$(printf '\t')
nl='
'

case $mode in
  awk)
    # Both sides get "" appended: a field and an ENVIRON value that look numeric would compare as numbers.
    KEY=$key awk -F "$tab" 'BEGIN { key = ENVIRON["KEY"] } $1 "" == key ""' "$file"
    ;;
  jq)
    jq -rR --arg key "$key" 'select(split("\t")[0] == $key)' "$file"
    ;;
  sed)
    case $key in
      *"$nl"*)
        echo "params.sh: a key containing a newline cannot be matched with sed" >&2
        exit 2
        ;;
      *) ;;
    esac
    # Escape the characters that are special in a BRE or end the address: [ ] \ . * ^ $ /
    esc=$(printf '%s\n' "$key" | sed 's/[][\\.*^$/]/\\&/g')
    sed -n "/^${esc}${tab}/p" "$file"
    ;;
  *)
    echo "params.sh: unknown mode: $mode" >&2
    exit 2
    ;;
esac
```

Running it on a file with the rows `a.c`, `abc`, `a/b&c`, `$x*`, `[z]`, `1`, `1.0`, and `a\tb` (a literal backslash and `t`) gives, for `awk`, `jq`, and `sed` alike, only the row whose first field is exactly the key: key `a.c` gives `a.c` and tab and `1` (not `abc`), key `1.0` gives the `1.0` row only, and key `a\tb` gives its own row.

## The principal's view

The decision is not which of three tools is best; it is where the program ends and the data begins, and who owns the contract between stages.

- **Pick by data shape, then by size of the program.**
  Lines to `sed`, columns and counters to `awk`, JSON to `jq`, everything else to the format's parser; when the logic needs a second screen, state beyond a few tables, a test suite, or types, move it to a language, because a 200-line `awk` or `sed` script has no debugger and no refactoring tool ([[When-to-Stop-Using-Text-Tools]], [[Python-as-a-Shell-Companion]]).
- **Pin the implementation you depend on.**
  Name `gawk` when you need `--csv` or `asort`, or write to POSIX and test on the awks your fleet ships (mawk on Debian, the one true awk on macOS, BusyBox on Alpine, per the shell matrix); for `sed` test GNU, macOS, and BusyBox, or install one GNU `sed` and call it by name.
  For `jq` pin a version: the 1.7 changes alter exit codes and number handling, the 1.8 changes alter `ltrimstr`, `tonumber`, and `limit`, and 1.8.2 carries 16 CVE fixes (as of 2026-11).
- **Make failure visible.**
  Decide the exit-status contract of every stage and test it: stage through files or `pipefail`, `jq -e` for assertions with the last-input caveat in mind, `awk` with explicit `exit` codes, and an error line on stderr for every skipped record, as `summarize.sh` does ([[Exit-Code-Contracts]], [[Error-Handling-Patterns]]).
- **Treat a program string as code.**
  Review and test it, keep it in a file (`sed -f`, `awk -f`, `jq -f`) once it passes one line, run it through ShellCheck's view of the surrounding shell ([[ShellCheck-Warning-Index]]), and never build it from request data.
- **The trade-off.**
  These tools give a tiny, dependency-free, streaming program that runs everywhere with a POSIX userland; the price is silent type coercion in `awk`, implementation drift in `sed` and `awk`, double-precision numbers and a moving language in `jq`, and no static checking in any of them.
  When correctness depends on 64-bit identifiers, money, quoting rules, or untrusted structure, pay for a language with types.

## Interview questions

> [!question] L5: What does `echo "10 9" | awk '{print ($1>$2), ("10">"9")}'` print, and why?
>
> > [!success]- Answer
> > It prints `1 0`.
> > Fields from input are numeric strings, so `$1 > $2` is a numeric comparison and `10 > 9` is true.
> > The two string constants are not numeric strings, so `"10" > "9"` is a string comparison and `"10"` sorts before `"9"`.
> > Force one mode with `$1 + 0` or `$1 ""` (POSIX.1-2024 XCU awk, Expressions in awk; the lab runs this under every awk installed).
> >
> > Follow-up: how would you make `$1 == k` compare as strings when `k` holds `1.0` and the data has both `1` and `1.0`?

> [!question] L5: What do `printf 'a\n' | sed 's/a/A/p'` and `printf 'a\n' | sed -n 's/a/A/p'` print?
>
> > [!success]- Answer
> > The first prints `A` twice and the second prints `A` once.
> > Without `-n` the `p` flag prints the pattern space and the autoprint at the end of the cycle prints it again.
> > POSIX.1-2024 adopted this behavior because no justification exists for an interaction between `p` and `-n`, and scripts that use `d`, `D`, `q`, or branches rely on `p` to print.
> >
> > Follow-up: where does the idiom `sed -n '/re/p'` differ from `grep re`?

> [!question] L5: What do `jq -nc '[false // 1, (null // 2), (0 // 3), ("" // 4), (empty // 5)]'` print?
>
> > [!success]- Answer
> > It prints `[1,2,0,"",5]`.
> > The alternative operator `//` yields the left side's outputs that are neither `false` nor `null`, and the right side only if there are none.
> > So `0` and the empty string are kept, and `empty` produces no outputs, so the default `5` appears (jq 1.8 manual, Alternative operator; the lab asserts a similar array).
> >
> > Follow-up: what is the difference between `(false, null, 1) // 42` and `(false, null, 1) | . // 42`?

> [!question] L6: A script ends in `sed ... | awk ... | jq ...` and exits 0 although `sed` failed on a missing file; debug it.
>
> > [!success]- Answer
> > The pipeline status is the status of the last command, `jq`, which read empty input and exited 0.
> > Fix it by writing each stage to a temporary file under `set -e` as `summarize.sh` does, or by `set -o pipefail` in a shell that has it, which POSIX.1-2024 standardized but posh 0.14.1 rejects (dash gained it upstream in 2024, and Debian 13's dash 0.5.12-12 already accepts it, measured in the shell matrix).
> > Also remember that `jq` itself reports only the last input's status, so a pipeline of many documents needs its own checks.
> >
> > Follow-up: with `pipefail`, what status does the pipeline report when two stages fail?

> [!question] L6: Why is `jq ".[] | select(.name == \"$name\")"` wrong, and what is the fix?
>
> > [!success]- Answer
> > The shell splices `$name` into the program text, so a value such as `x" or true or "y` changes the program and selects every element; the lab shows both outputs.
> > Pass the value as data: `jq --arg name "$name" '.[] | select(.name == $name)'`.
> > `--arg` always binds a string, so use `--argjson` when a number or a structure is meant.
> >
> > Follow-up: how do you pass a list of values from the shell, and what does `$ARGS.positional` hold with `--args` and `--jsonargs`?

> [!question] L6: Your `awk -v pat="$1"` works for most input but breaks for a value that contains a backslash; why, and what do you change?
>
> > [!success]- Answer
> > POSIX.1-2024 says the `-v` argument and a `name=value` operand are processed like an awk string literal, so `\t` becomes a tab and a trailing backslash is a special case.
> > The lab shows `-v 'k=a\tb'` has length 3 while `ENVIRON["KEY"]` for the same bytes has length 4.
> > Pass the value through the environment, `KEY=$1 awk 'BEGIN { pat = ENVIRON["KEY"] } ...'`, or through `ARGV`.
> >
> > Follow-up: how does the numeric-string rule apply to an `ENVIRON` value that looks like `1e3`?

> [!question] L6: Which portable spelling of in-place editing works on GNU, macOS, and BusyBox sed, and what are its limits?
>
> > [!success]- Answer
> > `sed -i.bak 's/a/b/' file` with the suffix attached works on all three (lab), and then `rm -f file.bak` if no backup is wanted.
> > POSIX.1-2024 `sed` has no `-i`; every implementation writes a new file and renames it, so the inode changes, hard links break, and the edit is not crash-safe.
> > For a controlled replacement write a temporary file in the same directory and `mv` it ([[sed-In-Place-Editing-Portability]]).
> >
> > Follow-up: what happens to a symlink named on the command line under GNU `sed -i` without `--follow-symlinks`?

> [!question] L7: Design the processing of a 50 GB file of JSON lines: which tool, which options, and how do you know it worked?
>
> > [!success]- Answer
> > Use `jq -c` with a filter per line, or `--stream` only if single documents are too large to hold, because each JSON text is parsed into memory unless streamed ([[jq-Streaming-Large-Inputs]]).
> > Split the file with `split` or parallelize with `xargs -P` on chunks, run a current `jq` (1.8.2 or later as of 2026-11) with `timeout`, and treat the exit status as covering only the last input.
> > Verify by counting: `wc -l` of input against the count of outputs, a second `jq -e` assertion pass over the output, and stderr captured per chunk; if the transform needs state across lines or joins, use a language or DuckDB ([[DuckDB-from-the-Shell]]).
> >
> > Follow-up: what changes if one line in a million is malformed JSON and must not stop the run?

> [!question] L7: A reviewer finds `awk "/$user_regex/ { print }" log` in a CI script; explain the attack surface and the remediation.
>
> > [!success]- Answer
> > The shell splices attacker-controlled text into an awk program, so the value can end the regex and add actions, including `system()` or `print > file`; the lab runs exactly this construction to create a marker file.
> > A hostile regex can also cost exponential time in backtracking engines ([[ReDoS]]), and a value with a leading dash in a file name becomes an option ([[Argument-Injection-and-Double-Dash]]).
> > Pass the value through `ENVIRON`, match with `index()` or `$0 ~ ENVIRON["RE"]` under a time limit, prefer `grep -F` for literals, and use `gawk --sandbox` only as defense in depth, never as the control.
> >
> > Follow-up: why is `gawk --sandbox` not an answer when the awk on the box is mawk or BusyBox awk?

> [!question] L7: A CI step runs `jq -e '.ok' results/*.json` and passes although one file says `"ok": false`; why, and how do you make it correct?
>
> > [!success]- Answer
> > `jq` takes the `-e` status from the last input that produced output, because `main` in `src/main.c` reassigns `ret` for each input, so a later truthy file hides an earlier false one.
> > With `select(.ok)` the failing file produces no output at all, so even a final failing file leaves the earlier success in force (lab).
> > Run it per file in a loop and fail on the first nonzero status, or slurp and assert over all documents in one filter: `jq -s -e 'all(.[]; .ok == true)' results/*.json`.
> > Also decide what a missing `ok` means, since `.ok == true` and `.ok // false` treat it differently.
> >
> > Follow-up: what status does `jq -e` return if no input produces any output?

## Related

Prerequisites: [[Expansion-and-Redirection-Cheat-Sheet]]

Next: [[Incident-One-Liner-Cookbook]]

See also: [[sed-Pattern-and-Hold-Space]], [[sed-Addresses-and-Branching]], [[sed-In-Place-Editing-Portability]], [[awk-Language]], [[awk-Associative-Arrays-and-Idioms]], [[awk-Implementations]], [[jq-Language]], [[jq-Paths-and-Updates]], [[jq-Streaming-Large-Inputs]], [[BRE-ERE-and-PCRE]], [[POSIX-Leftmost-Longest-Matching]], [[Locale-and-LC_ALL]], [[Unicode-and-UTF-8-in-Text-Tools]], [[ReDoS]], [[When-to-Stop-Using-Text-Tools]], [[CSV-Quoting-and-Edge-Cases]], [[Userland-Differences-Map]], [[Shell-Feature-Portability-Map]], [[Signals-Exit-Codes-and-Limits]], [[Pipelines-and-And-Or-Lists]], [[Shell-and-Unix-Glossary]], [[Shell-Reading-List]]

## Further reading

- [POSIX.1-2024 sed](https://pubs.opengroup.org/onlinepubs/9799919799/utilities/sed.html): the normative command list, the `s` rules, and the rationale for the `p` flag and the buffer sizes.
- [POSIX.1-2024 awk](https://pubs.opengroup.org/onlinepubs/9799919799/utilities/awk.html): `ARGV` processing, field splitting, numeric strings, and the advice to use `ENVIRON` instead of `-v`.
- [GNU sed manual source (sed.texi, GitHub mirror)](https://raw.githubusercontent.com/mirror/sed/master/doc/sed.texi): the GNU options, extension commands, exit statuses, and the "Reporting Bugs" section on `N` and regex clashes.
- [FreeBSD sed(1) source](https://raw.githubusercontent.com/freebsd/freebsd-src/main/usr.bin/sed/sed.1): the BSD option set, including `-I` against `-i`.
- [BusyBox sed.c](https://raw.githubusercontent.com/mirror/busybox/master/editors/sed.c) and [awk.c](https://raw.githubusercontent.com/mirror/busybox/master/editors/awk.c): what the small implementations accept.
- [One true awk main.c](https://raw.githubusercontent.com/onetrueawk/awk/master/main.c): `setfs()` and the command-line handling.
- [jq 1.8 manual source](https://raw.githubusercontent.com/jqlang/jq/master/docs/content/manual/v1.8/manual.yml): options, filters, and the section on how numbers are handled.
- [jq NEWS](https://raw.githubusercontent.com/jqlang/jq/master/NEWS.md): the release-by-release changes and the security fixes.
- [jq src/main.c](https://raw.githubusercontent.com/jqlang/jq/master/src/main.c): the exit-status enum and the per-input `ret` assignment.
- [CVE-2026-40164](https://cveawg.mitre.org/api/cve/CVE-2026-40164), [CVE-2026-43894](https://cveawg.mitre.org/api/cve/CVE-2026-43894), [CVE-2024-23337](https://cveawg.mitre.org/api/cve/CVE-2024-23337), and [CVE-2023-50246](https://cveawg.mitre.org/api/cve/CVE-2023-50246): the primary records behind the jq limits cited above.
