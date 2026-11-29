---
type: concept
track: [sde, distinguished]
level:
status: solid
last_reviewed:
sources:
  - "https://pubs.opengroup.org/onlinepubs/9799919799/basedefs/V1_chap03.html"
  - "https://pubs.opengroup.org/onlinepubs/9799919799/utilities/read.html"
  - "https://pubs.opengroup.org/onlinepubs/9799919799/utilities/cut.html"
  - "https://pubs.opengroup.org/onlinepubs/9799919799/utilities/grep.html"
  - "https://pubs.opengroup.org/onlinepubs/9799919799/utilities/awk.html"
  - "https://pubs.opengroup.org/onlinepubs/9799919799/utilities/V3_chap02.html"
  - "https://www.rfc-editor.org/rfc/rfc4180.html"
  - "https://www.rfc-editor.org/rfc/rfc8259.html"
  - "https://git.savannah.gnu.org/cgit/bash.git/tree/builtins/read.def"
  - "https://git.savannah.gnu.org/cgit/bash.git/tree/subst.c"
  - "https://git.savannah.gnu.org/cgit/coreutils.git/tree/src/cut.c"
  - "https://nvd.nist.gov/vuln/detail/CVE-2020-15228"
  - "https://nvd.nist.gov/vuln/detail/CVE-2020-14144"
  - "https://jqlang.org/manual/"
  - "https://pubs.opengroup.org/onlinepubs/9799919799/basedefs/limits.h.html"
  - "https://ftp.gnu.org/gnu/bash/bash-5.3.tar.gz"
  - "https://github.com/coreutils/coreutils/blob/v9.7/src/cut.c"
  - "https://github.com/coreutils/coreutils/blob/master/src/cut.c"
  - "https://github.com/coreutils/coreutils/blob/master/src/ioblksize.h"
  - "https://github.com/jqlang/jq/blob/master/src/util.c"
  - "https://services.nvd.nist.gov/rest/json/cves/2.0?cveId=CVE-2020-15228"
  - "https://services.nvd.nist.gov/rest/json/cves/2.0?cveId=CVE-2020-14144"
---

# When to Stop Using Text Tools

> [!summary] Claim
> Unix text tools fail fundamentally when input grammars violate the line-oriented, single-byte-delimited stream model, requiring immediate migration to structured stream parsers or general-purpose programming languages.

Part of [Structured Data and HTTP](README.md) in [Shell and Unix Engineering](../README.md).

## TL;DR

Unix text tools operate strictly on flat streams of bytes bounded by `<newline>` characters without state tracking for hierarchical context, quoting enclosures, or nested grammars.
Graduate from line tools to structured format tools (`jq`, `mlr`, `qsv`) at the first presence of quotes, embedded delimiters, or nested hierarchies, and to general-purpose languages (`Python`, `Go`) when scripts require schemas, retries, or multi-step transactions.
Parsing JSON or CSV with `grep`, `sed`, or `awk` silently corrupts multiline fields, rounds 64-bit integer identifiers above $2^{53}$ as soon as `awk` treats them as numbers, and opens injection paths when extracted values reach `eval`, `sh -c`, or an in-band command channel.
POSIX `read` assigns an incomplete final line (no trailing newline) to its variable but returns status 1 `(POSIX.1-2024 XCU 4 read)`, so a plain `while read` loop skips that record unless the loop also tests the variable's length.
Never replace simple line-oriented pipelines on clean, single-line, delimiter-guaranteed inputs (such as `/etc/passwd` or TSV metric streams) with heavy runtime interpreters when basic POSIX utilities start instantly and need no runtime.

## Mental model

```mermaid
flowchart TD
    A["Raw Input Stream<br/>(Stdin / File / HTTP)"] --> B{"Grammar & Schema<br/>Evaluation"}
    B -->|"Flat, single-line records<br/>No embedded delimiters<br/>Single-byte FS"| C["Tier 0: Line Tools<br/>(grep, sed, awk, cut, sort)"]
    B -->|"Hierarchical / Quoted<br/>Embedded newlines / commas<br/>RFC 4180 CSV, JSON, YAML"| D{"Transformation<br/>Complexity"}
    D -->|"Stream filtering<br/>Document extraction<br/>Pipeline projection"| E["Tier 1: Structured CLI<br/>(jq, yq, mlr, qsv, xmlstarlet)"]
    D -->|"Multi-table joins<br/>Aggregations, windowing<br/>Out-of-core datasets"| F["Tier 2: Embedded Engines<br/>(sqlite3, DuckDB)"]
    D -->|"Schema validation (Pydantic)<br/>Network retries & state machines<br/>Codebase > 100 lines"| G["Tier 3: Systems Languages<br/>(Python, Go, Rust)"]
    C -->|"Delimiter collision<br/>or nested structure"| H["Runtime Failure / Data Corruption<br/>(Silent truncation, injection)"]
```

Incoming data streams enter through the grammar evaluation layer, where data is categorized by its structural depth, quote enclosure, and delimiter purity.
Flat records lacking embedded delimiters or nested hierarchies remain in Tier 0, where classic POSIX text tools process line-delimited records with minimal memory overhead and kernel-buffered throughput.
When data introduces constructs whose records are not physical lines, such as RFC 4180 quoted fields (a regular grammar whose records can span lines), JSON nesting (context-free), or YAML indentation (context-sensitive), routing data through Tier 0 leads directly to silent data corruption, field desynchronization, or command injection.
Workflows containing structured data branch by transformation complexity: basic projections and stream filtering move to Tier 1 structured CLI tools (`jq`, `mlr`); relational joins, multi-way grouping, and analytical queries graduate to Tier 2 embedded database engines (`sqlite3`, `DuckDB`); and complex business logic, strict schema validation, retry state machines, or codebases exceeding 100 lines migrate decisively to Tier 3 general-purpose languages.

## How it works

The classic Unix philosophy, formulated by Doug McIlroy, Dennis Ritchie, and Ken Thompson, established the byte stream as the universal program interface.
This model rests on five foundational assumptions regarding the nature of data:
First, records are homogeneous and separated by a single control character, universally chosen as the `<newline>` character (`\n`, ASCII `0x0A`).
Second, fields within each record are flat and separated by a fixed delimiter, such as `<tab>` (`\t`, ASCII `0x09`), `<space>` (`0x20`), or comma (`,`, ASCII `0x2C`).
Third, metadata and payload share the same in-band character channel without escaping ambiguities, meaning the delimiter character never appears as a literal data value within a field.
Fourth, every record is independent and self-contained, requiring zero lookahead or lookbehind across record boundaries.
Fifth, values are processed as raw byte sequences or opaque strings without typed arithmetic constraints, schemas, or hierarchical parent-child relationships.

The POSIX.1-2024 standard codifies these assumptions across the Base Definitions and Shell Utilities specifications.
Under Base Definitions Section 3.185 `(POSIX.1-2024 XBD 3.185)`, a Line is formally defined as a sequence of zero or more non-`<newline>` characters plus a terminating `<newline>` character.
Under Base Definitions Section 3.387 `(POSIX.1-2024 XBD 3.387)`, a Text File is defined as a file containing characters organized into zero or more lines, where no line contains `NUL` characters (`0x00`) and none exceeds `{LINE_MAX}` bytes in length, including the `<newline>` character.
Under Base Definitions Section 3.172 `(POSIX.1-2024 XBD 3.172)`, a sequence of one or more non-`<newline>` characters at the end of a file is classified not as a line, but as an Incomplete Line.
The standard specifies `{_POSIX2_LINE_MAX}` as 2048 bytes, and that value is the minimum acceptable `{LINE_MAX}` `(POSIX.1-2024 <limits.h>)`.
Utilities whose STDIN or INPUT FILES sections say "text files" only promise predictable or meaningful output on text files `(POSIX.1-2024 XBD 3.387)`; on other input the results are unspecified, and implementations variously truncate, warn, or abort.

The core utilities reflect these line-oriented primitives at the implementation level.
The `cut` utility `(POSIX.1-2024 XCU 4 cut)` operates line by line.
In GNU Coreutils 9.7 `src/cut.c`, the `cut_fields` function reads the stream byte by byte and compares each byte `c` against the single delimiter byte stored in `static unsigned char delim` (`if (c == delim)`).
Coreutils master (as of 2026-11) has rewritten `cut` for multibyte delimiters (`delim_mcel`, `delim_bytes`), still without any quote state.
The utility maintains no internal stack, no quote-state machine, and no escape parser; any comma encountered inside a double-quoted string is treated unconditionally as a field boundary.
The shell `read` builtin `(POSIX.1-2024 XCU 4 read)` splits fields according to the Internal Field Separator variable `$IFS` as defined in Section 2.6.5 `(POSIX.1-2024 XCU 2.6.5)`.
In GNU Bash 5.3 `builtins/read.def`, the `read_builtin` function sets `unbuffered_read` when the input is a pipe (`fd_ispipe`), or a terminal read with `-n` or `-d`, and then calls `zread (fd, &c, 1)` from `lib/sh/zread.c`.
Because a pipe cannot seek back, the shell reads single bytes with `read(fd, &c, 1)` so it never consumes bytes past the delimiter that a later command sharing that input needs.
On seekable input, such as a regular file redirected with `<`, it calls `zreadc` instead, which fills a 4096-byte buffer (`ZBUFSIZ`), and `zsyncfd` then seeks the file offset back to just past the consumed line.
The per-byte path costs one system call (a user-to-kernel mode switch) for every byte in the line.
Furthermore, if standard input terminates without a trailing `<newline>` character, POSIX.1-2024 requires that `read` assign the accumulated characters to the target variable and return exit status 1 (Austin Group Defect 367 separated end-of-file, status 1, from errors, status greater than 1).
In an idiomatic shell loop `while read -r line; do ... done`, the loop condition tests the exit status of `read`.
Upon encountering an incomplete final line, `read` returns status 1, causing the shell to terminate the loop immediately and drop the final record without executing the loop body.

The fundamental failure of text tools on modern data arises from formal language theory and the Chomsky hierarchy.
The pattern languages of line-oriented tools (`grep` EREs, the regular expressions of `sed` and `awk`) describe Regular Languages (Type 3 Grammars); BRE back-references are the exception and exceed them.
Their matchers evaluate each line with deterministic or non-deterministic finite state automata (DFA/NFA), or backtracking equivalents, without an auxiliary storage stack.
`awk` and `sed` are themselves programming languages (`awk` can host a full parser), but their idiomatic use applies one regular expression per line, and that is where the failures arise.
A finite automaton cannot maintain an unbounded counter to match balanced opening and closing delimiters, such as nested braces `{ ... { ... } ... }` in JSON or tags `<tag> ... </tag>` in XML.
Modern data formats (JSON, XML, YAML) belong to Context-Free Grammars (Type 2 Grammars) or context-sensitive grammars.
Parsing a context-free grammar requires a pushdown automaton equipped with a last-in, first-out (LIFO) stack to track nesting depth, scope, and escaping context.
Attempting to parse a context-free format using a regular expression tool (`grep -o` or `sed`) creates an unbridgeable language-theoretic mismatch.
CSV is a different case: the RFC 4180 ABNF has no recursion and quotes never nest, so CSV is a regular language that a two-state quote-parity automaton recognizes (the lab's record counter is one); line tools fail on it because they fix the record terminator at the physical newline and keep no state across lines, not because CSV needs a stack.

In RFC 4180 CSV `(RFC 4180 Section 2)`, Rule 5 makes quoting optional, and Rule 6 says fields containing line breaks (CRLF), double quotes, and commas "should" be enclosed in double-quote characters; LF-only files are common in practice.
Rule 7 dictates that a literal quote inside a quoted field "must" be escaped by a preceding double quote, giving two consecutive double quotes (`""`).
Consequently, an RFC 4180 record can span dozens of physical lines in a file.
When `cut`, `awk`, or `grep` processes such a file, every embedded newline terminates the current record prematurely.
The second half of the field is parsed as a brand-new record on the next physical line, shifting every subsequent column offset out of alignment and corrupting downstream calculations.

In RFC 8259 JSON `(RFC 8259 Section 2)`, Section 2 establishes that insignificant whitespace consisting of spaces (`0x20`), horizontal tabs (`0x09`), line feeds (`0x0A`), and carriage returns (`0x0D`) may appear freely before or after any of the six structural characters (`[`, `{`, `]`, `}`, `:`, `,`).
A JSON key-value pair can be minified onto a single 100-megabyte line with zero newlines, or pretty-printed across multiple lines where the key name, colon, and value occupy separate physical lines.
Furthermore, keys can be nested at arbitrary depths within objects or arrays.
A regular expression matching `"status": "([^"]+)"` matches any field named `"status"`, regardless of whether it resides in the top-level response, an error metadata object, a nested customer profile, or inside a string literal within a log payload.
Additionally, JSON string values permit escaped quotes (`\"`), unicode escape sequences (`\uXXXX`), and escaped control characters `(RFC 8259 Section 7)`.
Text tools lack lexical tokenizers to resolve string escape state, leading to truncated extractions when a value contains escaped quotes.

Arithmetic evaluation inside text tools introduces silent numeric corruption.
Standard POSIX `awk` specifies that all arithmetic follows ISO C floating-point semantics and that numeric strings convert to type `double` `(POSIX.1-2024 XCU 4 awk)`.
Implementations such as Brian Kernighan's `onetrue awk`, `mawk`, BusyBox `awk`, and `gawk` without `-M` store numbers internally as C `double`, which is IEEE 754 binary64 on every platform in the shell matrix.
An IEEE 754 double provides a 53-bit significand (mantissa), guaranteeing exact integer representation only up to $2^{53} - 1$, which equals $9,007,199,254,740,991$.
Modern distributed systems generate 64-bit integer identifiers, such as database primary keys, PostgreSQL `bigint` values, and distributed sequence numbers (Snowflake IDs) spanning up to $2^{63} - 1 \approx 9.22 \times 10^{18}$.
When `awk` reads a 64-bit identifier exceeding $2^{53}$ and performs arithmetic, formatting, or numeric comparison (`id + 0` or `$1 == $2`), the number is coerced to an IEEE 754 double.
A field compared with a number is compared numerically because fields are numeric strings, but a string constant compared with a number is compared as a string `(POSIX.1-2024 XCU 4 awk, Expressions in awk)`: with `id = "9007199254740993"`, `id == 9007199254740992` is 0 in gawk, mawk, and BusyBox awk and 1 only in the one true awk (measured in the shell matrix).
The low-order bits are rounded away to the nearest representable double (ties to even).
For example, ID $9007199254740993$ is silently rounded down to $9007199254740992$.
Two distinct transaction IDs or database records compare as identical, resulting in silent data corruption or accidental cross-record mutations.

Kernel buffering and process creation overhead dictate when pipelines collapse under scale.
A pipeline of five text tools (`curl | grep | sed | awk | sort`) forks five separate operating system processes connected by four kernel pipes `(pipe(7))`.
On Linux, a pipe buffer defaults to 65,536 bytes (64 KiB), while on macOS it starts at 16,384 bytes (`PIPE_SIZE`) and grows to 65,536 bytes (`BIG_PIPE_SIZE`, both in `sys/pipe.h`; measured in the shell matrix).
`PIPE_BUF` defines the threshold for atomic writes: 4096 bytes on Linux and 512 bytes on macOS (`getconf PIPE_BUF /`, measured in the shell matrix; macOS `sys/syslimits.h`).
When several processes write more than `PIPE_BUF` bytes at a time into the same pipe or FIFO, their writes can interleave, producing corrupted lines.
When data volume reaches gigabytes, streaming millions of records through inter-process pipes incurs heavy context-switching overhead across process boundaries.
Moreover, storing multi-megabyte API responses into shell variables via command substitution (`res=$(curl ...)`) strips trailing newlines and, in Bash, grows the result buffer in fixed 512-byte steps (`read_comsub` in bash-5.3 `subst.c` calls `RESIZE_MALLOCED_BUFFER` from `general.h` with an increment of 512), so the worst-case copying cost of `xrealloc` is quadratic in the response size, although `realloc` often extends in place.

To prevent operational failure, software architecture requires a four-tier classification model:
Tier 0 comprises classic line-oriented text tools (`grep`, `sed`, `awk`, `cut`, `sort`, `tr`, `wc`).
Tier 0 is appropriate exclusively for flat, single-line records where delimiters are guaranteed never to appear inside fields, schemas are rigid, and calculations fit within IEEE 754 limits.
Tier 1 comprises structured format CLI processors (`jq` for JSON, `yq` for YAML, `mlr` / Miller and `qsv` / `xsv` for tabular CSV/TSV, `xmlstarlet` for XML).
Tier 1 tools parse the input format into an in-memory abstract syntax tree (AST) or token stream, preserving quoting, multiline fields, and typed keys while operating as pipeline filters.
Tier 2 comprises embedded analytical database engines (`sqlite3`, `DuckDB`).
Tier 2 is required when data processing demands relational joins across multiple files, aggregations, window functions, out-of-core memory management, or ACID transactional boundaries.
Tier 3 comprises general-purpose compiled or strongly-typed languages (`Go`, `Python` with Pydantic v2, `Rust`).
Tier 3 is mandated whenever a script exceeds approximately 100 lines, requires bidirectional network interactions with exponential backoff and retries, demands formal schema validation, handles asynchronous concurrency, or executes destructive operational mutations.

## Numbers and limits

The operational boundaries between text tools, structured processors, and kernel buffers are governed by fixed operating system limits, standards, and memory layouts.

| Limit / Parameter | Value | Specification / System Source | Operational Failure Mode / Impact |
| :--- | :--- | :--- | :--- |
| Minimum `{_POSIX2_LINE_MAX}` | 2048 bytes | `POSIX.1-2024 <limits.h>` (minimum acceptable `{LINE_MAX}`) | Standard minimum line length; longer lines are outside the text-file definition, so results are unspecified and legacy tools may truncate. |
| Linux `PIPE_BUF` (atomic write ceiling) | 4096 bytes | Linux `limits.h`, `pipe(7)`; `getconf PIPE_BUF /` (measured in the shell matrix) | Writes exceeding 4096 bytes to a pipe or FIFO are non-atomic and interleave when multiple writers write concurrently. |
| macOS `PIPE_BUF` (atomic write ceiling) | 512 bytes | macOS `sys/syslimits.h` (`#define PIPE_BUF 512`) | POSIX minimum atomic write size (`_POSIX_PIPE_BUF`); concurrent writes above 512 bytes into one pipe interleave and corrupt stream records. |
| Linux default pipe buffer capacity | 65,536 bytes (64 KiB) | Linux kernel `pipe(7)` (measured in the shell matrix) | Maximum unread data a pipe holds before blocking the writing process on `write(2)`. |
| macOS default pipe buffer capacity | 16,384 to 65,536 bytes | macOS `sys/pipe.h` `PIPE_SIZE` and `BIG_PIPE_SIZE` (measured in the shell matrix) | Pipe buffer capacity starts at 16 KiB and grows to 64 KiB when a writer fills it. |
| IEEE 754 double precision integer limit | 9,007,199,254,740,991 ($2^{53} - 1$) | IEEE 754-2019, `(POSIX.1-2024 XCU 4 awk)` | Between $2^{53}$ and $2^{54}$ only even integers are representable, so odd values round (ties to even); 64-bit database keys and Snowflake IDs collide silently in `awk`. |
| Shell `read` I/O granularity | 1 byte per `read(2)` on a pipe; 4096-byte buffer plus `lseek` on seekable input | GNU `bash-5.3` `builtins/read.def` (`zread`, `zreadc`), `lib/sh/zread.c` (`ZBUFSIZ`) | Reading a 100 MiB stream from a pipe via `while read` executes about $1.05 \times 10^8$ system calls, one mode switch per byte. |
| Compiled utility I/O buffer granularity | 4 KiB to 256 KiB, tool-specific | Coreutils `src/ioblksize.h` (`IO_BUFSIZE` 256 KiB, used by `cat` and `cp`); jq `src/util.c` (`char buf[4096]`, filled by `fgets`) | Block-sized reads move data in KiB-scale chunks, 4,096 to 262,144 times fewer calls than a per-byte shell loop. |
| Linux `MAX_ARG_STRLEN` | 131,072 bytes (128 KiB), including the terminating NUL | Linux `include/uapi/linux/binfmts.h` (`PAGE_SIZE * 32` with 4 KiB pages), enforced in `fs/exec.c` | Maximum byte length of a single command-line argument passed to `execve(2)`; a 131,071-character argument runs and a 131,072-character one fails with `E2BIG` (measured in the shell matrix, Debian). |
| Linux `ARG_MAX` | 2,097,152 bytes (2 MiB) with the default 8 MiB stack limit | Linux `sysconf(_SC_ARG_MAX)` (1/4 of `RLIMIT_STACK`); `getconf ARG_MAX` (measured in the shell matrix, Debian) | Maximum total space for arguments and environment strings; expanding large file glob lists triggers `E2BIG`. |
| macOS `ARG_MAX` | 1,048,576 bytes (1 MiB) | macOS Darwin `sysconf(_SC_ARG_MAX)`; `getconf ARG_MAX` on the macOS host (as of 2026-11) | Total argument and environment vector ceiling on macOS Darwin. |
| RFC 4180 CSV line length limit | Unlimited | `RFC 4180 Section 2` | Quoted fields can span arbitrarily many lines; line tools splitting on `\n` break records into corrupted fragments. |
| RFC 8259 JSON whitespace characters | 4 characters (`%x20`, `%x09`, `%x0A`, `%x0D`) | `RFC 8259 Section 2` | Any structural token can be separated by arbitrary whitespace and newlines, defeating regex token parsers. |

## Portability

Text tool behavior, shell expansion semantics, and utility quirks vary significantly across Unix implementations, operating system kernels, and shell versions (as of 2026-11).
Cells marked measured were run in the shell matrix (macOS host, Debian 13, Alpine 3.22) with `x=$(printf 'a\0b')`, `printf abc | { read -r x; echo "$? $x"; }`, and `echo $((9007199254740993 + 0))`; the awk columns follow the matrix awks and the cited specification.

| Shell / Utility Implementation | NUL Byte (`\0`) Handling in Variables | Incomplete Final Line Exit Status | Unquoted Variable Field Splitting | Awk 64-Bit Integer Precision | Awk Paragraph Mode `RS=""` Newline Behavior |
| :--- | :--- | :--- | :--- | :--- | :--- |
| `POSIX.1-2024 sh` | Unspecified: parameters cannot hold the null byte (XCU 2.5), and command substitution output containing null bytes is unspecified (XCU 2.6.3); `read -d ''` reads NUL-delimited input (XCU 4 read) | Exactly 1; sets variables to the accumulated characters (XCU 4 read) | Splits on `$IFS` whitespace and non-whitespace characters | `awk` uses `double` ($2^{53}-1$ limit); shell `$(( ))` must support at least signed `long` and may use a floating type (XCU 2.6.4) | Treats newline as field separator in addition to `FS` |
| macOS bash 3.2 (3.2.57) | Command substitution drops NUL silently (`ab`, no warning; measured) | Status 1; assigns trailing chars to variable (measured) | Splits on `$IFS` characters | N/A (awk is external); `$((9007199254740993 + 0))` is exact (measured) | Follows host awk implementation |
| Current bash (5.x in the matrix) | Command substitution drops NUL with `warning: command substitution: ignored null byte in input` (`ab`; measured) | Status 1; assigns trailing chars to variable (measured) | Splits on `$IFS` characters | N/A (awk is external); `$(( ))` exact to 64 bits (measured) | Follows host awk implementation |
| zsh (native) | Keeps the embedded NUL (`a\0b`; measured) | Status 1; assigns trailing chars to variable (measured) | Does NOT field-split unquoted parameters | N/A (awk is external); `$(( ))` exact to 64 bits (measured) | Follows host awk implementation |
| zsh (`--emulate sh`) | Keeps the embedded NUL (`a\0b`; measured) | Status 1; assigns trailing chars to variable | Splits on `$IFS` characters | N/A (awk is external); `$(( ))` exact to 64 bits | Follows host awk implementation |
| dash (0.5.12) | Command substitution drops NUL (`ab`; measured) | Status 1; assigns trailing chars to variable (measured) | Splits on `$IFS` characters | N/A (awk is external); `$(( ))` exact to 64 bits (measured) | Follows host awk implementation |
| ksh93 (ksh93u+m 1.0.10) | Truncates value at first NUL byte (`a`; measured, also macOS ksh93u+ 2012) | Status 1; assigns trailing chars to variable (measured) | Splits on `$IFS` characters | N/A (awk is external); `$((9007199254740993 + 0))` exact on Debian, but macOS ksh93u+ 2012 evaluates in floating point and prints 9007199254740992 (measured) | Follows host awk implementation |
| mksh (R59) | Drops NUL bytes from assigned variable (`ab`; measured) | Status 1; assigns trailing chars to variable (measured) | Splits on `$IFS` characters | N/A (awk is external); `$(( ))` is 32-bit, so `$((9007199254740993 + 0))` is 1 (measured) | Follows host awk implementation |
| yash (2.58.1) | Truncates value at first NUL byte (`a`; measured) | Status 1; assigns trailing chars to variable (measured) | Splits on `$IFS` characters | N/A (awk is external); `$(( ))` exact to 64 bits (measured) | Follows host awk implementation |
| posh (0.14.1) | Command substitution drops NUL (`ab`; measured) | Status 1; assigns trailing chars to variable (measured) | Splits on `$IFS` characters | N/A (awk is external); `$(( ))` exact to 64 bits (measured) | Follows host awk implementation |
| BusyBox ash (1.37.0) | Command substitution drops NUL (`ab`; measured) | Status 1; assigns trailing chars to variable (measured) | Splits on `$IFS` characters | Builtin awk uses C `double` ($2^{53}-1$ limit); `$(( ))` exact to 64 bits (measured) | Treats newline as field separator in paragraph mode |
| GNU coreutils / gawk | GNU `cut`, `sort`, and `uniq` take `-z` for NUL-terminated records; gawk accepts `RS = "\0"` | Conforms to POSIX utility input specifications | N/A (Utility level) | IEEE 754 default; arbitrary precision with `-M` when built with MPFR (Debian's is: `9007199254740993 + 0` stays exact; measured) | Conforms to POSIX; treats newline as field separator |
| BSD / macOS / onetrue awk | macOS `cut` has no `-z` (`illegal option -- z`; measured); `find -print0` and `xargs -0` exist | Conforms to POSIX utility input specifications | N/A (Utility level) | Strictly C `double` ($2^{53}-1$ limit); no `-M` support; compares a numeric-looking string constant numerically, unlike POSIX (measured) | Treats newline as field separator in paragraph mode |
| mawk (1.3.4) | Preserves NUL bytes in records (`length` counts them and `print` emits them; measured, mawk 1.3.4 on Debian) | Conforms to POSIX utility input specifications | N/A (Utility level) | Strictly C `double` ($2^{53}-1$ limit); no `-M` support | Does NOT treat newline as field separator if `FS != " "` |

## Worked example

The accompanying [lab](../labs/09-when-to-stop-using-text-tools/) verifies four core failure modes where line-oriented text tools corrupt structured data: RFC 4180 CSV multiline splitting, JSON hierarchy mismatches, `awk` 64-bit integer precision truncation, and POSIX `read` incomplete line drops.

Here is the complete demonstration script from `labs/09-when-to-stop-using-text-tools/demo.sh`:

```sh
#!/bin/sh
# demo.sh - Demonstrate failure modes when using line-oriented text tools
# on structured data (CSV, JSON, 64-bit IDs, and incomplete lines).
# Usage: demo.sh [csv|json|precision|trailing|all]

set -eu

mode="${1:-all}"

run_csv() {
  tmp_csv=$(mktemp)
  # Write RFC 4180 compliant CSV containing quoted multiline field and comma
  cat <<'EOF' >"$tmp_csv"
id,name,comment,status
101,alpha,"Clean record",active
102,bravo,"Line 1
Line 2, with comma",pending
103,charlie,"Single line",active
EOF

  naive_lines=$(wc -l <"$tmp_csv" | tr -d ' ')
  # cut on line 4 extracts the split second half of row 102
  naive_orphan=$(sed -n '4p' "$tmp_csv" | cut -d, -f2)

  # Awk RFC 4180 record counter tracking quote parity
  logical_records=$(awk '
    BEGIN { in_quotes = 0; records = 0 }
    {
      line = $0
      # Count double quotes in this line
      q = gsub(/"/, "\"", line)
      in_quotes = (in_quotes + q) % 2
      if (in_quotes == 0) {
        records++
      }
    }
    END {
      # Subtract header row
      print (records > 0 ? records - 1 : 0)
    }
  ' "$tmp_csv")

  rm -f "$tmp_csv"

  printf 'NAIVE_LINE_COUNT: %s\n' "$naive_lines"
  printf 'LOGICAL_RECORD_COUNT: %s\n' "$logical_records"
  printf 'NAIVE_ROW2_ORPHAN_FIELD: %s\n' "$naive_orphan"
}

run_json() {
  tmp_json=$(mktemp)
  cat <<'EOF' >"$tmp_json"
{
  "service": "auth",
  "config": {
    "status": "maintenance",
    "retry": false
  },
  "status": "operational",
  "error_log": "Warning: status is degraded in backup node"
}
EOF

  # Naive grep matches child object "status": "maintenance" first
  first_match=$(grep -o '"status": *"[^"]*"' "$tmp_json" | head -n 1)

  tmp_multi=$(mktemp)
  cat <<'EOF' >"$tmp_multi"
{
  "status":
    "operational"
}
EOF

  # Grep across newline fails to match
  multi_matches=$(grep -c '"status": *"[^"]*"' "$tmp_multi" 2>/dev/null || true)
  multi_matches=${multi_matches:-0}

  rm -f "$tmp_json" "$tmp_multi"

  printf 'GREP_MATCH_FIRST: %s\n' "$first_match"
  printf 'GREP_MULTILINE_MATCHES: %s\n' "$multi_matches"
}

run_precision() {
  # 2^53 + 1 = 9007199254740993 exceeds 53-bit IEEE 754 mantissa
  awk 'BEGIN {
    id = "9007199254740993"
    printf "ORIGINAL: %s\n", id
    num = id + 0
    printf "AWK_FLOAT_ROUNDED: %.0f\n", num
    # Compare the numeric value: POSIX compares a string constant as a
    # string, so (id == 9007199254740992) is 0 in gawk, mawk and BusyBox awk.
    printf "COLLISION_DETECTED: %d\n", (num == 9007199254740992)
  }'
}

run_trailing() {
  tmp_count_naive=$(mktemp)
  tmp_count_safe=$(mktemp)

  # Text stream with 3 records, but final line lacks terminating newline
  printf 'rec1\nrec2\nrec3' | {
    count=0
    while read -r _line; do
      count=$((count + 1))
    done
    printf '%s\n' "$count" >"$tmp_count_naive"
  }

  printf 'rec1\nrec2\nrec3' | {
    count=0
    while IFS= read -r line || [ -n "$line" ]; do
      count=$((count + 1))
    done
    printf '%s\n' "$count" >"$tmp_count_safe"
  }

  naive_count=$(cat "$tmp_count_naive")
  safe_count=$(cat "$tmp_count_safe")

  rm -f "$tmp_count_naive" "$tmp_count_safe"

  printf 'NAIVE_RECORDS_READ: %s\n' "$naive_count"
  printf 'SAFE_RECORDS_READ: %s\n' "$safe_count"
}

case "$mode" in
  csv)
    run_csv
    ;;
  json)
    run_json
    ;;
  precision)
    run_precision
    ;;
  trailing)
    run_trailing
    ;;
  all)
    printf '=== DEMO 1: CSV RFC 4180 DELIMITER AND MULTILINE FAILURE ===\n'
    run_csv
    printf '\n=== DEMO 2: JSON HIERARCHY AND MULTILINE REGEX FAILURE ===\n'
    run_json
    printf '\n=== DEMO 3: AWK IEEE 754 FLOAT 64-BIT INTEGER PRECISION TRUNCATION ===\n'
    run_precision
    printf '\n=== DEMO 4: POSIX READ INCOMPLETE FINAL LINE SILENT DROP ===\n'
    run_trailing
    ;;
  *)
    printf 'Unknown mode: %s\n' "$mode" >&2
    exit 1
    ;;
esac
```

Executing this script on the macOS host produces the exact captured output; `precision` mode prints the same three lines under Debian's mawk, gawk, and original-awk and under BusyBox awk on Alpine and Debian (measured in the shell matrix):

```text
=== DEMO 1: CSV RFC 4180 DELIMITER AND MULTILINE FAILURE ===
NAIVE_LINE_COUNT: 5
LOGICAL_RECORD_COUNT: 3
NAIVE_ROW2_ORPHAN_FIELD:  with comma"

=== DEMO 2: JSON HIERARCHY AND MULTILINE REGEX FAILURE ===
GREP_MATCH_FIRST: "status": "maintenance"
GREP_MULTILINE_MATCHES: 0

=== DEMO 3: AWK IEEE 754 FLOAT 64-BIT INTEGER PRECISION TRUNCATION ===
ORIGINAL: 9007199254740993
AWK_FLOAT_ROUNDED: 9007199254740992
COLLISION_DETECTED: 1

=== DEMO 4: POSIX READ INCOMPLETE FINAL LINE SILENT DROP ===
NAIVE_RECORDS_READ: 2
SAFE_RECORDS_READ: 3
```

In Demo 1, `wc -l` reports 5 physical lines for 3 logical CSV records because record 102 contains an embedded newline inside its comment field.
When `cut -d, -f2` runs against physical line 4, it extracts ` with comma"` as field 2 because the comma inside the quoted field split the record into an orphaned row fragment.
In Demo 2, `grep -o` extracts `"status": "maintenance"` from the child `config` object instead of the top-level `"status": "operational"`.
When the same payload is formatted with a newline between the key and value, `grep -c` returns 0 matches, demonstrating the fragility of line-oriented regular expressions against valid JSON whitespace variations.
In Demo 3, `awk` reads the 64-bit integer $9007199254740993$ ($2^{53} + 1$).
Upon numeric conversion (`num = id + 0`), the value is rounded to $9007199254740992$, so `num == 9007199254740992` reports a false equality collision with the adjacent even integer.
The lab compares `num`, not the string constant `id`: POSIX compares a string constant with a number as strings, so `id == 9007199254740992` is 0 in gawk, mawk, and BusyBox awk and 1 only in the one true awk (measured in the shell matrix).
In Demo 4, an input stream with 3 records lacking a trailing `<newline>` is read by a naive `while read -r` loop.
The loop terminates prematurely after 2 records because `read` returns exit status 1 on EOF, whereas the safe idiom `read -r line || [ -n "$line" ]` correctly processes all 3 records.

## Pitfalls

> [!warning] Splitting CSV with cut or awk on RFC 4180 multiline records
> **Trigger:** Passing a CSV file containing quoted fields with embedded commas or newlines into `cut -d,` or `awk -F,`.
> **Symptom:** Physical lines split across quoted newlines, desynchronizing column alignments; `cut -d, -f4` extracts comment fragments instead of status fields, producing silent data corruption.
> **Fix:** Use RFC 4180 aware CLI utilities such as `mlr --csv cut -f status` or `qsv select status`, or parse with the standard Python `csv` module.

> [!warning] Extracting JSON fields with line-oriented regular expressions in grep or sed
> **Trigger:** Parsing API responses using `grep -o '"status": *"[^"]*"'` or `sed` patterns.
> **Symptom:** The regular expression matches identically named keys inside child objects, matches substrings inside log text, or fails entirely when JSON formatters insert newlines between key and value; the same in-band design produced CVE-2020-15228, where `@actions/core` before 1.2.6 sent `set-env` and `add-path` commands to the GitHub Actions runner as formatted stdout lines, so a workflow that logged untrusted data could have its environment variables or `PATH` modified (NVD).
> **Fix:** Use an AST-based JSON parser such as `jq -r .status` or `gron`, which evaluates path hierarchies independent of whitespace formatting.

> [!warning] Silent truncation of 64-bit integer identifiers in awk
> **Trigger:** Performing numeric comparisons, arithmetic, or formatted output on 64-bit database IDs, Snowflake IDs, or millisecond timestamps in `awk`.
> **Symptom:** Integers exceeding $2^{53} - 1$ ($9,007,199,254,740,991$) round silently to the nearest IEEE 754 representable float; distinct primary keys collide, causing data overwrite bugs or incorrect billing aggregations.
> **Fix:** Treat 64-bit IDs strictly as literal strings in `awk` (`print $1`, or force a string comparison with `($1 "") == ($2 "")`), use GNU `awk` with arbitrary precision (`gawk -M`, when built with MPFR), or migrate to `sqlite3`, `DuckDB`, or Python.

> [!warning] Command injection and argument splitting via unquoted field expansion
> **Trigger:** Extracting structured fields using `awk` or `cut` into shell variables, then expanding those variables unquoted in downstream shell commands.
> **Symptom:** Unquoted expansion field-splits on `IFS` and pathname-expands `*`, `?`, and `[`, so one extracted value becomes several arguments or a list of files; a semicolon or `$(...)` inside the value is not executed by expansion alone, but becomes code once the value reaches `eval`, `sh -c`, `ssh host "cmd $var"`, or, in bash and ksh, an arithmetic context such as an array subscript.
> CVE-2020-14144 is often cited here, but NVD records it as Gitea's git hook feature (1.1.0 through 1.12.5) letting authorized accounts run arbitrary hook code, disputed by the vendor as intended functionality, so it is a privilege-design case rather than a parsing one.
> **Fix:** Always double-quote variable expansions (`"$var"`), enforce strict input sanitization, or execute programs directly using language arrays without shell invocation (`execve`).

> [!warning] Silent loss of incomplete final records in while read loops
> **Trigger:** Reading input files or streams whose final record lacks a trailing `<newline>` character using standard `while read -r line; do ... done`.
> **Symptom:** The final line of the file is assigned to `$line`, but `read` returns an exit status of 1 upon encountering EOF; the `while` loop condition evaluates to false, dropping the last record from processing.
> **Fix:** Use the standard defensive shell loop: `while IFS= read -r line || [ -n "$line" ]; do ... done`.

## Security and robustness

Parsing structured data with text tools represents a primary attack vector under Language-Theoretic Security (LangSec).
LangSec establishes that vulnerabilities emerge when input handling is performed by ad-hoc, informal state machines scattered across application logic (the "Shotgun Parser" anti-pattern).
In shell scripts, treating structured formats like JSON or CSV as unescaped character streams creates an in-band control signaling vulnerability.
When untrusted user input contains characters that the shell or line tool interprets as delimiters (commas, newlines, quotation marks, or semicolons), the boundary between data and control code collapses.

Parser differentials constitute a pervasive operational hazard.
A parser differential occurs when two distinct components in a distributed architecture evaluate the same input stream using different grammar specifications.
Consider an API gateway or pre-receive security hook that validates incoming requests using a line-oriented regular expression (`grep -q '"role": *"admin"'`), while the downstream microservice parses the payload using a compliant recursive-descent JSON parser.
An attacker can bypass the security filter by formatting the JSON with a newline (`"role":\n"admin"`), inserting comments where supported, or placing the target key inside an un-evaluated metadata object.
The security filter reports no match and allows the request through, while the downstream service parses the payload successfully and grants administrative privileges.
In CVE-2020-15228, the GitHub Actions runner parsed workflow stdout lines for workflow commands such as `::set-env` and `::add-path`, which `@actions/core` before 1.2.6 used to set variables (NVD).
Because the runner treated log streams as command channels without separating data from control, untrusted data logged to stdout (for example an issue title containing a newline followed by `::set-env name=PATH::/tmp`) could modify runner environment variables or `PATH`; the fix moved these commands to environment files.

Denial of service via resource exhaustion represents another systemic boundary.
Under `POSIX.1-2024 XBD 3.387`, conforming text files cannot contain lines exceeding `{LINE_MAX}` (2048 bytes minimum).
However, modern minified JSON documents, GeoJSON payloads, and GraphQL responses frequently span gigabytes without a single `<newline>` character.
Passing a 2 GiB single-line JSON document to `grep`, `sed`, or a shell `read` loop causes the utility to attempt allocating an internal buffer capable of holding the entire line.
In older or memory-constrained environments, this triggers immediate out-of-memory (OOM) process termination, and with backtracking regex engines (or GNU `grep` patterns that use back-references) catastrophic backtracking (ReDoS).
Conversely, `jq --stream` emits path-value events as it parses, so it can start processing a large document before the parse completes (jq manual, `STREAMING`; the manual gives no memory bound); `simdjson` parses at memory bandwidth but needs the whole document in memory, except its `iterate_many` API for streams of concatenated documents.

Robust systems enforce strict perimeter schema validation.
Distinguished engineers establish a strict boundary: untrusted structured data must never be manipulated via text-substitution tools.
Data entering a system must be parsed immediately by a formal parser and validated against a strongly typed schema (such as Pydantic v2 in Python or serde in Rust) before being processed by application logic.
Inside shell automation, any pipeline processing structured data must use validated format tools (`jq`, `yq`, `mlr`) with strict error checking (`set -euo pipefail`), or graduate directly into a typed programming language.

## The principal's view

The staff-plus engineer views choice of tooling not through developer convenience, but through the lens of lifecycle maintainability, blast radius, and failure modes.
Shell scripts composed of line-oriented text tools (`curl | grep | awk | sed`) provide rapid initial velocity for exploratory diagnostics.
However, in production automation, they represent significant technical debt.
Text-tool pipelines fail silently: when an upstream API adds a new field, changes whitespace formatting, or returns an escaped quote, `grep` and `awk` do not throw syntax errors.
Instead, they emit empty strings, misaligned columns, or truncated values, allowing corrupted state to propagate silently into production databases.

A practical test, the three boundaries below, determines when a shell pipeline must become a program:
The first boundary is the Grammar Boundary.
If the input format is RFC 4180 CSV, JSON, YAML, or XML, line tools are categorically prohibited.
The team must use format-aware processors (`jq`, `yq`, `mlr`, `qsv`) or graduate to a programming language.
A single instance of `grep` or `sed` parsing JSON in a CI/CD pipeline or deployment script is flagged as an operational blocker during architectural review.
The second boundary is the Relational and State Boundary.
If a data transformation requires joining two files, computing group-by aggregations, calculating window functions, or maintaining intermediate state across records, text tools are banned.
Shell loops performing nested file scans exhibit $O(N^2)$ quadratic computational complexity.
The pipeline must graduate to an embedded analytical engine (`sqlite3`, `DuckDB`), where hash joins, B-trees, and vectorized columnar scanning execute several orders of magnitude faster with ACID correctness guarantees.
The third boundary is the Operational Blast Radius Boundary.
If an automated workflow exceeds approximately 100 lines of shell code, requires network interaction with exponential backoff and retries, demands transactional rollback upon failure, handles concurrency, or mutates mission-critical infrastructure, it must not be written in shell.
It must be authored in a typed systems language such as `Go` or `Python` (leveraging Pydantic v2).

The trade-off is explicit: shell scripts require zero external runtime compilation, execute in minimal container environments, and offer ubiquitous availability.
However, that portability is purchased at the cost of static type safety, formal testing harnesses, structural error handling, and robust memory management.
When software governs production data or financial transactions, correctness and predictability far outweigh the lightweight convenience of shell text manipulation.

## Interview questions

> [!question] L5: What does the following awk command output, and what underlying mechanism causes this behavior?
> ```sh
> awk 'BEGIN { id = "9007199254740993"; print (id + 0), (id == 9007199254740992) }'
> ```
>
> > [!success]- Answer
> > The output depends on the awk: gawk, mawk, and BusyBox awk print `9007199254740992 0`, and the one true awk (macOS `awk`, Debian `original-awk`) prints `9007199254740992 1` (measured in the shell matrix).
> > In standard POSIX `awk`, all arithmetic follows ISO C floating-point semantics, and numeric strings convert to type `double`, which is IEEE 754 binary64 on these platforms.
> > An IEEE 754 double possesses a 53-bit significand, which can uniquely and accurately represent consecutive integers only up to $2^{53} - 1$, which equals $9,007,199,254,740,991$.
> > The value $9007199254740993$ equals $2^{53} + 1$, which exceeds the 53-bit precision limit and rounds to the nearest representable even floating-point number, $9007199254740992$.
> > So `id + 0` prints `9007199254740992` everywhere.
> > The comparison differs because `id` holds a string constant, which is not a numeric string: POSIX then converts the number to the string `9007199254740992` and compares strings, which differ, giving `0` `(POSIX.1-2024 XCU 4 awk, Expressions in awk)`.
> > The one true awk instead treats the numeric-looking constant as a number, finds both values identical after rounding, and reports `1`.
> > Data read from input behaves the dangerous way in every awk: `echo 9007199254740993 | awk '{ print ($1 == 9007199254740992) }'` prints `1` in all four, because a field is a numeric string and is compared numerically (measured in the shell matrix).
> >
> > Follow-up: How do you safely compare 64-bit database identifiers in `awk` without risking truncation?

> [!question] L5: Why does a standard `while read -r line; do ... done < file` loop silently drop the last record if the input file lacks a trailing newline, and how is the loop fixed?
>
> > [!success]- Answer
> > Under the POSIX specification `(POSIX.1-2024 XCU 4 read)`, if `read` reaches the end of a file without encountering a terminating `<newline>` character, it assigns the remaining bytes to the variable but returns exit status 1 (every shell in the shell matrix does so).
> > The `while` construct tests the exit status of `read`.
> > Because `read` returns a non-zero exit status on the incomplete final line, the `while` loop condition fails immediately and the loop terminates without executing the loop body for that accumulated record.
> > To prevent data loss, the loop condition must be written as `while IFS= read -r line || [ -n "$line" ]; do ... done`.
> > If `read` returns non-zero due to EOF, the logical OR operator evaluates `[ -n "$line" ]`, which succeeds if any characters were read into the variable, allowing the final record to be processed.
> >
> > Follow-up: Why is `IFS=` prefixed to the `read` command in robust shell scripts?

> [!question] L6: Debug a deployment webhook that extracts branch names from a JSON payload using text tools by identifying three distinct failure modes and providing the production-grade replacement.
> ```sh
> #!/bin/sh
> payload=$(cat)
> branch=$(printf '%s\n' "$payload" | grep -o '"ref": *"[^"]*"' | cut -d'"' -f4)
> git checkout "$branch"
> ```
>
> > [!success]- Answer
> > The first failure mode is structural ambiguity: `grep` will match any `"ref"` key regardless of whether it resides at the top level or inside nested sub-objects such as commit authors, base repositories, or pull request merge references, and several matches leave several lines in `$branch`.
> > The second failure mode is formatting sensitivity: if the JSON payload is formatted with a newline between the key and value (`"ref":\n  "main"`), the regular expression fails completely and `$branch` expands to an empty string.
> > The third failure mode is argument injection: `"$branch"` is quoted, so it cannot split or glob, but a value beginning with `-` (for example `--orphan=x` or `-f`) is parsed by `git` as an option, and an escaped quote (`\"`) in the value truncates the `cut` extraction.
> > Adding `--` does not fix it: `git checkout -- name` treats `name` as a pathspec and restores files instead of switching branches.
> > The production-grade replacement uses `jq` to parse the AST, rejects option-like and invalid names, and double-quotes the expansion:
> > ```sh
> > #!/bin/sh
> > set -eu
> > branch=$(jq -er '.ref // empty')
> > case $branch in
> >   '' | -*) echo "Bad ref" >&2; exit 1 ;;
> > esac
> > git check-ref-format --branch "$branch" >/dev/null
> > git checkout "$branch"
> > ```
> >
> > Follow-up: How does `jq -e` change the exit status when a queried key is `null` or `false`?

> [!question] L6: Explain why `cut -d, -f2` corrupts data when processing RFC 4180 CSV files containing multiline comments, and state the grammar limitation that prevents POSIX text tools from handling CSV.
>
> > [!success]- Answer
> > Under RFC 4180 Section 2, fields enclosed in double quotes may contain literal commas and line breaks (the RFC specifies CRLF; LF-only files are common in practice).
> > The `cut` utility processes input line by line and scans for a single delimiter byte (`delim` in coreutils 9.7 `cut_fields`) without tracking quotation state across or within lines.
> > When `cut` encounters an embedded newline inside a quoted field, it treats the newline as a record boundary, prematurely terminating the current record.
> > The second half of the multiline field is read as a new record on the following physical line, and any comma within that field is treated as a delimiter, shifting subsequent column offsets out of alignment.
> > In language theory, the limitation is not the Chomsky level: the RFC 4180 ABNF has no recursion and quotes never nest, so CSV is a regular language that a two-state quote-parity automaton recognizes (the lab's `awk` record counter is one).
> > The limitation is that line tools fix the record terminator at the physical newline and restart their automaton on every line, so no state survives from one physical line to the next, whereas a CSV record ends only at a newline outside quotes.
> >
> > Follow-up: How does the `qsv` or `mlr` utility parse RFC 4180 CSV without suffering from line-splitting corruption?

> [!question] L6: Compare the system call overhead and kernel interaction of a shell `while IFS= read -r line` loop against a compiled utility like `jq` or `duckdb` when processing a 1 GiB input stream.
>
> > [!success]- Answer
> > When standard input is a pipe, the bash `read` builtin reads byte-by-byte with `zread (fd, &c, 1)` so it never consumes bytes past the `<newline>` that a later reader of the same pipe needs (bash-5.3 `builtins/read.def`).
> > Processing a 1 GiB stream from a pipe in a shell `read` loop therefore triggers 1,073,741,824 `read(2)` system calls, each a user-to-kernel mode switch.
> > When the input is a seekable regular file (`while read ...; done < file`), bash instead fills a 4096-byte buffer (`zreadc`, `ZBUFSIZ` in `lib/sh/zread.c`) and seeks back after each line, cutting that to roughly 262,144 reads plus an `lseek` per line.
> > In contrast, compiled utilities read standard input in blocks: coreutils `cat` uses `IO_BUFSIZE` (256 KiB, `src/ioblksize.h`), while `jq` reads through `fgets` into a 4096-byte buffer (`src/util.c`) on top of the stdio stream buffer.
> > A 1 GiB stream processed by a compiled tool therefore needs between about 4,096 (256 KiB reads) and 262,144 (4 KiB reads) system calls, and all of its per-record work stays in user space.
> > Furthermore, compiled tools process tokens in contiguous CPU cache lines without memory allocation thrashing in shell string tables.
> >
> > Follow-up: Under what conditions does GNU Bash optimize `read` to use buffered reads instead of single-byte syscalls?

> [!question] L7: Explain how parser differentials between a perimeter text filter (`grep`/`sed`) and an internal service parser (`json.Unmarshal`) lead to security bypasses, citing LangSec principles and real vulnerability patterns.
>
> > [!success]- Answer
> > A parser differential arises when two systems process the same data stream using disparate grammar interpretations, allowing an attacker to craft an input that appears benign to the filter but executes malicious logic in the sink.
> > Under LangSec principles, regular expression filters operate without an AST and cannot account for context-free structural nuances such as whitespace variations, unicode escapes, or duplicate keys.
> > An attacker targeting a perimeter filter that searches for forbidden strings like `"role": "admin"` can inject insignificant JSON whitespace (`"role":\n"admin"`) or encode characters via unicode escapes (`\u0072\u006f\u006c\u0065`).
> > The perimeter filter fails to match the pattern and permits the request, while the downstream `json.Unmarshal` parser decodes the unicode escapes, resolves the newline, and grants administrative privileges.
> > This pattern mirrors CVE-2020-15228, where the GitHub Actions runner treated stdout lines matching `::set-env` and `::add-path` as control directives without separating data from control, so a workflow that logged untrusted data (an issue or PR title, for example) could have its environment variables or `PATH` modified (NVD).
> >
> > Follow-up: How do modern API gateways eliminate parser differentials when validating incoming JSON payloads?

> [!question] L7: When assessing technical debt in a 500-line Bash script that orchestrates a distributed data backfill using `curl`, `jq`, `awk`, and temporary files, how do you define the criteria for rewriting it in Go or Python?
>
> > [!success]- Answer
> > Technical debt in large shell automation manifests as lack of static type safety, missing unit test harnesses, fragile error handling, and silent failures in subshell pipelines.
> > The first criterion for a rewrite is the presence of complex control flow, such as paginated API retrieval requiring exponential backoff, jitter, and circuit-breaking.
> > The second criterion is the need for relational operations, where temporary files are sorted and joined using `sort` and `join` instead of relational queries.
> > The third criterion is data integrity: if the script processes financial records or distributed 64-bit IDs where `awk` float rounding or shell word-splitting causes data corruption, migration is immediate.
> > The fourth criterion is concurrency and transactional safety, where the script requires bounded parallel workers, graceful signal cleanup (`SIGTERM`), or transactional rollback upon partial failure.
> > In a production environment, rewriting the pipeline in Go or Python provides structured logging, formal schema validation via Pydantic or structs, native concurrency primitives, and deterministic unit testing.
> >
> > Follow-up: If migration to Go must happen incrementally, how do you isolate shell stages safely during the transition?

> [!question] L7+: When is the Unix text-stream model (`\n`-delimited text) architecturally superior to structured binary formats (Protobuf, Parquet) or serialized JSON, and where must the boundary between shell pipelines and structured programs be drawn?
>
> > [!success]- Answer
> > The Unix text-stream model is architecturally superior for ad-hoc operational introspection, low-cardinality streaming logs, metric aggregation, and composable systems diagnostics where human inspection and zero-dependency tooling are paramount.
> > Text streams enable zero-schema debugging using ubiquitous standard utilities without compiling schema definitions or depending on runtime SDK versions.
> > However, the boundary must be drawn strictly where data introduces schemas, nested hierarchies, high-frequency serialization, or mission-critical transactions.
> > High-throughput distributed services must use structured binary protocols like Protobuf or Parquet at the storage and RPC layer to eliminate serialization overhead, enforce backward-compatible schema evolution, and prevent in-band delimiter injection.
> > Within the system boundary, shell pipelines are reserved for terminal diagnostics, ephemeral glue code under 50 lines, and single-line delimiter-clean metric filtering.
> > Any service component that ingests untrusted inputs, manages database transactions, or enforces business logic belongs decisively in a strongly-typed systems language.
> >
> > Follow-up: How does an organization enforce this boundary programmatically across thousands of repositories?

## Related

Prerequisites: [[HTTP-Retries-and-Timeouts-with-curl]]

Next: [[jq-Language]], [[CSV-Quoting-and-Edge-Cases]]

See also: [[jq-Paths-and-Updates]], [[jq-Streaming-Large-Inputs]], [[yq-Variants-and-YAML-Hazards]], [[XML-with-xmlstarlet]], [[Miller]], [[xsv-and-qsv]], [[sqlite3-from-the-Shell]], [[DuckDB-from-the-Shell]], [[curl-in-Depth]], [[Field-Splitting-and-IFS]]

API Engineering goes deeper in [[20-API-Engineering/README|API Engineering]]: [[20-API-Engineering/09-Pydantic-v2-Internals-and-Validation/README|Pydantic v2 Internals and Validation]], [[20-API-Engineering/23-History-and-Primary-Sources/README|History and Primary Sources]]; start with [[Pydantic-v2-Architecture-CoreSchema-and-Rust-Pydantic-Core]].

## Further reading

- IEEE Std 1003.1-2024 (POSIX.1-2024) Base Definitions and Utilities Specifications (https://pubs.opengroup.org/onlinepubs/9799919799/): Defines the standard constraints for lines, text files, and standard utility behaviors including `read`, `cut`, `grep`, and `awk`.
- RFC 4180: Common Format and MIME Type for Comma-Separated Values (CSV) Files (https://www.rfc-editor.org/rfc/rfc4180.html): The authoritative specification defining quoting, multiline fields, and delimiter escaping rules for CSV data.
- RFC 8259: The JavaScript Object Notation (JSON) Data Interchange Format (https://www.rfc-editor.org/rfc/rfc8259.html): The internet standard specifying JSON grammar, insignificant whitespace rules, and string encoding requirements.
- GNU Bash Source Code Repository (https://git.savannah.gnu.org/cgit/bash.git): Implementation reference for shell builtins (`builtins/read.def`), I/O buffering routines (`lib/sh/zread.c`), and word expansion mechanisms (`subst.c`).
- GNU Coreutils Source Code Repository (https://git.savannah.gnu.org/cgit/coreutils.git): Source code for standard Unix text utilities, illustrating single-byte delimiter processing in `src/cut.c` (`cut_fields` in 9.7, https://github.com/coreutils/coreutils/blob/v9.7/src/cut.c) and the `IO_BUFSIZE` choice in `src/ioblksize.h`.
- Language-Theoretic Security (LangSec) Research Papers (http://langsec.org/): Foundational computer science papers by Len Sassaman, Meredith Patterson, and Sergey Bratus detailing how ad-hoc shotgun parsers create exploitation surfaces.
- National Vulnerability Database CVE-2020-15228 Analysis (https://nvd.nist.gov/vuln/detail/CVE-2020-15228): The vulnerability record detailing how `@actions/core` before 1.2.6 sent `set-env` and `add-path` commands over stdout, letting logged untrusted data modify environment variables and `PATH`.
- National Vulnerability Database CVE-2020-14144 Analysis (https://nvd.nist.gov/vuln/detail/CVE-2020-14144): The disputed record on Gitea 1.1.0 through 1.12.5, whose git hook feature lets authorized accounts run arbitrary code on the server; a privilege-design lesson, not a parsing one.
