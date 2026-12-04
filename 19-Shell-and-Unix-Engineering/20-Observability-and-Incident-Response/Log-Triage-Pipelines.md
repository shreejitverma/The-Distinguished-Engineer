---
type: playbook
track: [sde, distinguished, low-latency]
level:
status: solid
last_reviewed:
sources:
  - "https://pubs.opengroup.org/onlinepubs/9799919799/utilities/sort.html"
  - "https://pubs.opengroup.org/onlinepubs/9799919799/utilities/uniq.html"
  - "https://pubs.opengroup.org/onlinepubs/9799919799/utilities/grep.html"
  - "https://pubs.opengroup.org/onlinepubs/9799919799/utilities/awk.html"
  - "https://pubs.opengroup.org/onlinepubs/9799919799/utilities/tail.html"
  - "https://pubs.opengroup.org/onlinepubs/9799919799/utilities/xargs.html"
  - "https://pubs.opengroup.org/onlinepubs/9799919799/utilities/zcat.html"
  - "https://pubs.opengroup.org/onlinepubs/9799919799/utilities/V3_chap02.html"
  - "https://raw.githubusercontent.com/coreutils/coreutils/master/src/sort.c"
  - "https://raw.githubusercontent.com/coreutils/coreutils/master/src/uniq.c"
  - "https://raw.githubusercontent.com/coreutils/coreutils/master/src/tail.c"
  - "https://raw.githubusercontent.com/coreutils/coreutils/master/doc/coreutils.texi"
  - "https://raw.githubusercontent.com/coreutils/gnulib/master/lib/hard-locale.c"
  - "https://raw.githubusercontent.com/gnu-mirror-unofficial/grep/master/doc/grep.texi"
  - "https://raw.githubusercontent.com/gnu-mirror-unofficial/gawk/master/doc/gawk.texi"
  - "https://raw.githubusercontent.com/gnu-mirror-unofficial/gzip/master/zgrep.in"
  - "https://raw.githubusercontent.com/ThomasDickey/mawk-snapshots/master/man/mawk.1"
  - "https://raw.githubusercontent.com/mirror/busybox/master/editors/awk.c"
  - "https://raw.githubusercontent.com/mirror/busybox/master/coreutils/sort.c"
  - "https://raw.githubusercontent.com/mirror/busybox/master/coreutils/tail.c"
  - "https://raw.githubusercontent.com/mirror/busybox/master/findutils/grep.c"
  - "https://raw.githubusercontent.com/apple-oss-distributions/text_cmds/main/sort/sort.c"
  - "https://man7.org/linux/man-pages/man7/pipe.7.html"
  - "https://git.kernel.org/pub/scm/utils/dash/dash.git/plain/src/options.c?h=v0.5.13"
  - "https://raw.githubusercontent.com/uutils/coreutils/main/src/uu/sort/src/sort.rs"
  - "https://raw.githubusercontent.com/uutils/coreutils/main/src/uu/tail/src/args.rs"
  - "https://raw.githubusercontent.com/uutils/coreutils/main/src/uu/tr/src/operation.rs"
  - "https://logging.apache.org/log4j/2.x/manual/lookups.html"
  - "https://man7.org/linux/man-pages/man7/inotify.7.html"
  - "https://man7.org/linux/man-pages/man1/tail.1.html"
  - "https://man7.org/linux/man-pages/man1/xargs.1.html"
  - "https://man7.org/linux/man-pages/man8/logrotate.8.html"
  - "https://www.rfc-editor.org/rfc/rfc5424.txt"
  - "https://www.rfc-editor.org/rfc/rfc3164.txt"
  - "https://www.rfc-editor.org/rfc/rfc3339.txt"
  - "https://httpd.apache.org/docs/2.4/logs.html"
  - "https://cwe.mitre.org/data/definitions/117.html"
  - "https://services.nvd.nist.gov/rest/json/cves/2.0?cveId=CVE-2003-0020"
  - "https://services.nvd.nist.gov/rest/json/cves/2.0?cveId=CVE-2021-44228"
  - "https://services.nvd.nist.gov/rest/json/cves/2.0?cveId=CVE-2012-5667"
  - "https://services.nvd.nist.gov/rest/json/cves/2.0?cveId=CVE-2015-1345"
  - "https://archive.org/stream/bstj57-6-1899/bstj57-6-1899_djvu.txt"
  - "https://pubs.opengroup.org/onlinepubs/9799919799/utilities/comm.html"
  - "https://raw.githubusercontent.com/uutils/coreutils/main/src/uu/uniq/src/uniq.rs"
  - "https://metadata.ftp-master.debian.org/changelogs//main/d/dash/dash_0.5.12-12_changelog"
---

# Log Triage Pipelines

> [!summary] Claim
> A log is a stream of line records, and triage is a pipeline that narrows, projects, groups, and ranks it, which is correct only when every stage's contract (line framing, field splitting, collation, buffering, and exit status) is stated instead of assumed.

Part of [Observability and Incident Response](README.md) in [Shell and Unix Engineering](../README.md).

## TL;DR

- Mechanism: each stage is a process joined to the next by a kernel pipe; `grep`, `cut`, and `awk` use memory bounded by one line, while `sort` must see every record before it emits the first, so the shape of an answer is `narrow -> project -> group -> rank`.
- Rule: run the whole pipeline under `LC_ALL=C`, group with `sort` then `uniq -c` (or one `awk` array), and rank with `sort -k1,1nr -k2` so ties break on the key and the output is reproducible and diffable between runs.
- Trap: every stage that is not a terminal block-buffers its output on a pipe, so `tail -F app.log | grep ERROR | awk '{ print $9 }'` shows nothing for minutes (lab: 3 s of delay became 3 s of silence), and a numeric field sorted as text gives the wrong percentile.
- Portability fact: `uniq -c` pads the count to 7 columns on GNU, BusyBox, and uutils but to 4 on BSD and macOS; POSIX has no `tail -F`, no `xargs -P`, no `grep -A`, no `sort -s`, and although POSIX.1-2024 `zcat` must decompress gzip (`.gz`) as well as `compress` (`.Z`) data (Austin Group Defect 1041), the macOS `zcat` still reads only `.Z` (as of 2026-11).
- When not to use it: for JSON or multi-line records use `jq` or a parser, for repeated questions over days of data load a columnar store, and for fleet-wide correlation use the log platform; keep the pipeline for the first ten minutes of an incident on one or a few hosts.

## Mental model

```mermaid
flowchart LR
  SRC["Sources<br/>app.log, app.log.1, app.log.2.gz<br/>tail -F, journalctl"] --> DEC["Decode<br/>gzip -cd by magic bytes<br/>one record per line"]
  DEC --> NAR["Narrow<br/>grep -F, awk pattern<br/>time window"]
  NAR --> PRO["Project<br/>awk fields, cut<br/>normalize the key"]
  PRO --> GRP["Group<br/>sort then uniq -c<br/>or awk array"]
  GRP --> RNK["Rank<br/>sort -k1,1nr -k2<br/>head -n"]
  RNK --> OUT["Answer<br/>counts, percentiles<br/>per-minute series"]
  ENV["Contracts<br/>LC_ALL=C<br/>pipe 64 KiB, stdio buffering<br/>pipefail, SIGPIPE"] -.-> NAR
  ENV -.-> GRP
  ENV -.-> RNK
  OUT --> DRILL["Drill down<br/>grep -F one key<br/>comm or join on request id"]
  DRILL --> NAR
```

Bytes enter from files, rotated archives, or a live `tail`, are decoded to one record per line, and then flow left to right through stages that each read standard input and write standard output.
The narrow and project stages are streaming: they hold one line at a time and can run at pipe speed, which is why they come first and why a good triage pipeline discards as much as possible before the first `sort`.
The group stage is the only one that holds state, either a sorted run on disk (`sort` then `uniq -c`) or a hash table in memory (`awk`), and the rank stage turns that state into an ordered, truncated answer.
The dotted arrows are the contracts that bind the whole chain: the locale decides what "equal" and "less than" mean, the pipe and stdio buffers decide when a result becomes visible, and the exit statuses decide whether a failure is noticed.
The answer is rarely the end: it names a key (an endpoint, a host, a request id), and the loop closes by feeding that key back into the narrow stage.

## How it works

### Why the pipeline shape works

The Bell System Technical Journal foreword to the 1978 UNIX issue states the maxim that makes this style possible: "Expect the output of every program to become the input to another, as yet unknown, program" (McIlroy, Pinson, Tague, BSTJ 57(6), 1978, "Style").
POSIX encodes the same contract in XCU 2.9.2: for each command but the last the shell connects standard output to the next command's standard input "as if by creating a pipe", and the standard input and output are assigned by the pipeline before any redirection in the command (POSIX.1-2024 XCU 2.9.2).
Because stages are separate processes the kernel provides the flow control: a Linux pipe has a bounded capacity (16 pages, 65,536 bytes with 4 KiB pages, as of 2026-11), a full pipe blocks the writer, and a write to a pipe whose readers are all closed raises `SIGPIPE` (or fails with `EPIPE` if the signal is ignored) (pipe(7)).
That last rule is what lets `head -n 10` stop a producer early, and it is also the source of the `141` exit statuses in the pitfalls below.

### Records and framing

Every tool in the chain defines a record as bytes up to a newline.
POSIX `sort` states the trailing newline is not part of the line for comparison and that it adds a newline to a file that ends with an incomplete last line (POSIX.1-2024 XCU sort, INPUT FILES).
GNU `sort` documents the same and adds that GNU utilities place no limit on line length (coreutils.texi, `sort invocation`).
Three framing failures dominate real logs:

- Multi-line records, such as a stack trace under one timestamp, are many records to a line tool; the fix is to join them at the source or with an `awk` rule keyed on "line starts with a timestamp", not to hope `grep -A` shows enough context.
- Carriage returns from CRLF writers stay on the last field, so `$NF == "200"` never matches `200\r`; strip them with `tr -d '\r'` or `sub(/\r$/, "")` in the first stage.
- NUL bytes and bytes that are not valid in the current locale change what `grep` does (next section).

### Field extraction: formats the pipeline meets

`awk` splits on runs of blanks by default (POSIX.1-2024 XCU awk: a sequence of one or more characters matching the field separator delimits fields), which is right for some formats and wrong for others:

| Format | Shape (as of 2026-11) | Consequence for field splitting |
| --- | --- | --- |
| Common Log Format | `%h %l %u %t "%r" %>s %b`, for example `127.0.0.1 - frank [10/Oct/2000:13:55:36 -0700] "GET /apache_pb.gif HTTP/1.0" 200 2326` (httpd 2.4 logs) | The bracketed time contains a space, so it is `$4` and `$5`; the quoted request is `$6 $7 $8`; status is `$9` and bytes `$10` only for this exact shape. |
| Combined Log Format | CLF plus `"%{Referer}i" "%{User-agent}i"` (httpd 2.4 logs) | The user agent has spaces, so extract it with `-F'"'` and count quotes, not blanks. |
| RFC 3164 syslog | `Mmm dd hh:mm:ss HOSTNAME ...`, local time, no year, no zone; a day below 10 is written as a space plus the digit, for example `Aug  7` (RFC 3164 section 4.1.2) | Two blanks in a row: `awk` default splitting copes, `cut -d' '` does not. The timestamp cannot be ordered across a year boundary or a DST change. |
| RFC 5424 syslog | `TIMESTAMP = NILVALUE / FULL-DATE "T" FULL-TIME`; `NILVALUE` is `-`; HOSTNAME up to 255, APP-NAME 48, PROCID 128, MSGID 32 printable characters (RFC 5424 section 6) | The timestamp is RFC 3339, so it sorts as a string; a missing field is a literal `-`, not an empty field. |

The sortability point deserves its own sentence.
RFC 3339 states that if the date-time strings are in the same zone, written the same way (all `Z` or all `+00:00`), and carry the same number of fractional-second digits, they can be sorted as strings and "a time-ordered sequence will result" (RFC 3339 section 5.1).
The CLF form `10/Oct/2000:13:55:36` has the day first and a month name, so it does not have that property: sorted as text, `01/Jan/2001` precedes `10/Oct/2000` and `31/Dec/2000`.
The lab proves it, and the `clf-iso` mode rewrites the stamp to `2000-10-10T13:55:36` so a plain `sort` is chronological; it does not normalize the zone offset, which is the log source's job (emit UTC).

### Narrow: `grep` and `awk` patterns

POSIX `grep` selects lines matching a pattern list given with `-e` or `-f`, with `-E` or `-F` choosing the syntax, and its option set is `-c -l -q -i -n -s -v -x` (POSIX.1-2024 XCU grep, SYNOPSIS).
Exit status is 0 if a line was selected, 1 if none was, and above 1 on error, and with `-q` the status is zero if any line is selected "even if an error was detected" (POSIX.1-2024 XCU grep, EXIT STATUS and CONSEQUENCES OF ERRORS).
Everything that makes `grep` pleasant in an incident (`-A`, `-B`, `-C`, `-o`, `-m`, `-r`, `-a`, `--line-buffered`) is an extension, so a runbook that must run on a BusyBox host should not depend on it.

Choose the cheapest matcher that is exact:

- `grep -F -e ' 500 '` or `grep -F -f ids.txt` is a fixed-string search; it cannot backtrack, so it is safe on hostile input and fast on large pattern sets.
- `awk '$9 >= 500'` tests a field, not a substring, so it does not match `500` in a byte count or a path; use it whenever the position matters.
- A regex with nested quantifiers on attacker-influenced log lines is a denial-of-service hazard; see [[ReDoS]].

GNU grep treats "non-text bytes" specially: unless `-a` is given, it suppresses output after it finds NUL input bytes, and it suppresses output lines that contain bytes improperly encoded for the current locale, following the output with a message on standard error saying that a binary file matches (grep manual, `--binary-files`).
The consequence for a pipeline is silent loss: lines are dropped, the message goes to a stream nobody reads, and the exit status is still 0.
The manual's own advice is to use `-a` or set `LC_ALL=C` when reading files of unknown encoding, with a warning that `-a` may print binary garbage that a terminal can interpret as commands.
Long lines have been a security surface in `grep` itself: CVE-2012-5667 (integer overflows in GNU Grep before 2.11 triggered by a long input line) and CVE-2015-1345 (an out-of-bounds heap read in `bmexec_trans` in `kwset.c` for grep 2.19 through 2.21 with `-F`) (NVD).

### Group: sorting and counting

`uniq` "compar[es] adjacent lines", and POSIX adds that "repeated lines in the input shall not be detected if they are not adjacent" (POSIX.1-2024 XCU uniq), so the idiom is always `sort` then `uniq -c`.
The count column is implementation-defined: GNU coreutils' `writeline` in `uniq.c` right-aligns the count in 7 columns followed by one space; BusyBox 1.37.0 gave the same width in the shell matrix images, uutils' `uniq.rs` uses the same `COUNT_PREFIX_WIDTH` of 7, and the macOS host's BSD `uniq` uses 4.
Do not parse it with `read count rest` (it strips the key's leading blanks); the lab's `top` mode parses it with `sed`, and the same fix is covered in [[uniq-and-Counting]].

GNU `sort` is an external merge sort, and its parameters are the numbers that bound a triage on a large file (coreutils master `src/sort.c` and `doc/coreutils.texi`, as of 2026-11):

- It reads into a buffer whose growth limit comes from `default_sort_size`: start at `SIZE_MAX`, lower it to `RLIMIT_DATA` and `RLIMIT_AS` and halve that, cap at 15/16 of `RLIMIT_RSS`, cap at 0.75 of total memory, and then take the smaller of that and the greater of available memory or one eighth of total memory, never below `MIN_SORT_SIZE`.
- `-S size` changes only the initial buffer; the buffer grows beyond it when a line is longer (coreutils.texi, `-S`), and `%` means a percentage of physical memory.
- For a non-regular input such as a pipe it guesses an input size of `INPUT_FILE_SIZE_GUESS`, 128 KiB (a byte count, not a line count), and the comment warns that the guess "is multiplied by ~130 to obtain the size of the actual buffer" and that up to 8 threads may do it at once.
- When the buffer fills, it sorts the run, writes it to a temporary file in `TMPDIR` or in each `-T` directory (several `-T` options spread the files over several directories), and later merges at most `nmerge` runs at a time (`NMERGE_DEFAULT` is 16; `--batch-size` changes it); `--compress-program` compresses those files.
- The thread count is `min(number of processors, 8)` unless `--parallel` sets it, and the manual states that `n` threads multiply memory use by a factor of log n.

The comparison function shows why `LC_ALL=C` matters.
`compare()` first calls `keycompare` when keys exist and returns if the keys differ or `-u` or `-s` is set; otherwise it falls through to the last-resort comparison, which uses `xmemcoll0` (locale collation) when `hard_LC_COLLATE` is true and a plain `memcmp` followed by a length comparison when it is false, and applies `-r` to the result (`compare` in `sort.c`).
`hard_LC_COLLATE` is set once in `main` from `hard_locale (LC_COLLATE)`, which is false in the C and POSIX locales; so the collation call is skipped only under `LC_ALL=C` or `POSIX`; that is GNU `sort` source evidence, and the one-run `grep -c` timing in Numbers showed no difference on macOS, so do not read it as a universal speed law.
The last-resort comparison is also why `sort -rn` is not a stable "rank": with `-r` the tie-break order is reversed too, so rank with `-k1,1nr -k2` instead.
`-s` and `-u` switch that comparison off (coreutils.texi, `sort invocation`); POSIX has neither a `-s` option nor a stability guarantee, and says only that lines which compare equal are ordered as if no `-d -f -i -n -k` options were given (POSIX.1-2024 XCU sort).

The alternative is one `awk` pass: `c[$9]++` keeps one entry per distinct key, so memory is proportional to the number of distinct keys, not lines.
POSIX says `for (key in array)` iterates "in an unspecified order" (POSIX.1-2024 XCU awk), so always pipe the summary through `sort` to get a defined order; gawk can order the traversal with `PROCINFO["sorted_in"]` (gawk manual, "Controlling Array Traversal"), a gawk extension that a portable script cannot use.
The failure mode is cardinality: grouping on a raw URL that contains a request id creates a key per request, and the hash table grows without bound; normalize the key first (`sub(/[0-9]+/, "N", u)`).

### Rank, percentiles, and time series

Rank with a total order: `sort -t "$tab" -k1,1nr -k2` sorts counts numerically descending and ties by key ascending, which is what the lab's `rank_by_count` does, so two runs over the same data give byte-identical output.
`head -n` ends the pipeline early; the upstream `sort` is not affected as long as it has already written its output into the pipe buffer, which is the data-size-dependent `141` trap described below.

Percentiles need a numeric sort and a stated definition.
The lab uses nearest rank: the p-th percentile of N values is the value at rank `ceil(p * N / 100)` in ascending order, computed in integer arithmetic as `(p * N + 99) / 100` so no float rounding is involved.
Sorting as text puts `100` before `9`, so the median of `2 9 10 100` comes out as `100` instead of `9`; the lab asserts the numeric answer.
Other definitions interpolate between ranks and give different numbers for small N; whichever you use, write it next to the figure.

Per-minute series: for RFC 3339 data, `cut -c1-16` keeps `YYYY-MM-DDTHH:MM`, and `uniq -c` on time-ordered input counts per minute without a sort, valid only when one source produced the file in order.
To merge per-host files that are each sorted by the key, use `sort -m` (POSIX: merge only, "the input file shall be assumed to be already sorted") instead of a full sort; it skips the sorting phase entirely.
Check the assumption with `sort -c`: POSIX makes it exit 1 when the input is not sorted (coreutils `main` comment: "POSIX requires that sort return 1 IFF invoked with -c or -C and the input is not properly sorted").

### Live streams: `tail`, rotation, and buffering

POSIX `tail` has `-c`, `-n`, `-r`, and `-f`, and `-f` is ignored when standard input is a pipe or FIFO (POSIX.1-2024 XCU tail).
GNU `-F` is `--follow=name --retry`, and the default `--follow=descriptor` keeps reading the old file even after it is renamed, which is why rotation by rename needs `--follow=name` (tail(1)).
For a local file GNU `tail` uses `inotify` (`IN_MODIFY`, plus `IN_ATTRIB`, `IN_DELETE_SELF`, and `IN_MOVE_SELF` when following by name) and otherwise polls every 1.0 s by default (`-s`), reopening a name that has not changed size after 5 iterations (`--max-unchanged-stats`); `tail.c` disables `inotify` when a file is on a remote file system (a pipe counts as remote in `fremote`), is a symlink, could not be opened while following by descriptor, or is standard input (`tail.c`, the comment in `main` above the `tail_forever_inotify` call).
inotify(7) explains why: it "does not catch remote events that occur on network filesystems", and events beyond `max_queued_events` are dropped with an `IN_Q_OVERFLOW` event; there are per-user limits on instances and watches in `/proc/sys/fs/inotify/`.
`logrotate`'s `copytruncate` truncates the live file in place, and its manual warns that "there is a very small time slice between copying the file and truncating it, so some logging data might be lost" (logrotate(8)); no reader can recover those lines.

The buffering rule is the one that bites most often in a live pipeline.
When standard output is not a terminal the C library block-buffers it; gawk's manual shows `awk '{ print $1 + $2 }' | cat` printing nothing until end of input (gawk manual, "Interactive Versus Noninteractive Buffering"), and mawk's manual says it uses "block-buffering otherwise (e.g., if mawk is run in a pipe)" for both `stdin` and `stdout`, unless `-W interactive` is given.
GNU grep documents `--line-buffered` as the escape hatch ("by default, standard output is line buffered for interactive devices, and is fully buffered otherwise"), and POSIX.1-2024 adds `fflush()` to `awk` for the same purpose (Austin Group Defect 634, POSIX.1-2024 XCU awk, CHANGE HISTORY).
mawk is the trap inside the fix: because it also block-buffers its input on a pipe, the record has not been read yet, so `fflush()` changes nothing; measured once in the Debian matrix image, mawk 1.3.4 20250131 delivered the line after 3 s with and without `fflush()` and after 0 s with `-W interactive`.
BusyBox `awk` is the other exception: its evaluator calls `fflush(F)` after every `print` and `printf` (`editors/awk.c`), and the BusyBox `grep.c` on master has no `--line-buffered` option at all (searched for `line-buffered`, `setlinebuf`, and `fflush`: no match; Alpine's BusyBox 1.37.0 rejects it as an unrecognized option).
The lab's `lag.sh` makes this measurable: a producer writes one line and stays alive 3 s; a block-buffering `awk` delivers the line after 3 s, and gawk, the one true awk, and BusyBox awk that call `fflush()` deliver it in under a second (mawk does not, as above).
See [[stdio-Buffering-and-stdbuf]] for `stdbuf` and what it can and cannot change.

### Compressed and rotated inputs

A gzip stream starts with the bytes `1f 8b`, and `gzip -cd` writes the decompressed bytes to standard output; the lab's `cat-all` mode checks those two bytes with `od -An -tx1 -N2` and falls back to `cat`, so one command reads `app.log`, `app.log.1`, and `app.log.2.gz` in the order given.
Do not use `zcat` for this: POSIX historically defined `zcat` as the `compress` family's `.Z` reader, and although POSIX.1-2024 merged the `compress`, `uncompress`, and `zcat` pages and now requires the DEFLATE (`.gz`) algorithm alongside adaptive LZW (`.Z`) (Austin Group Defect 1041, POSIX.1-2024 XCU compress), on this macOS host `zcat h.gz` failed with `zcat: can't stat: h.gz (h.gz.Z)` while `gzip -cd h.gz` and `gzcat h.gz` worked (measured 2026-11-28); GNU gzip's and BusyBox 1.37.0's `zcat` read the same file in the shell matrix images.
`zgrep` is itself a shell script: the gzip `zgrep.in` runs `gzip -cdfq -- "$i"` and passes the exit status through a spare file descriptor (`echo $? >&5`) because a pipeline's status is otherwise that of the last stage, then maps gzip status 2 (a warning) to success and status 1 to error.
That is the same problem `pipefail` solves, and the same advice applies: a decompression failure must not look like "no matches".

To use all cores on many files, fan out per file and merge the small results: `xargs -P` is not in POSIX.1-2024's `xargs` page (GNU `xargs` documents `-P max-procs`), and its exit statuses are 123 (a command exited with a status other than 0 or 255), 124 (255), 125 (killed by a signal) (xargs(1)).
Each worker should print one short line, because on Linux writes of at most `PIPE_BUF` (4096) bytes to a pipe are atomic and larger ones may interleave with other writers (pipe(7)); POSIX only guarantees 512.

### Exit status and failure

A pipeline's status is, by default, that of its last command (POSIX.1-2024 XCU 2.9.2).
POSIX.1-2024 adds `set -o pipefail` (Austin Group Defect 789): with it, the status is zero only if every command returned zero, and otherwise it is the status of the rightmost command that failed.
Two consequences matter for triage scripts under `set -e` and `pipefail`:

- `grep` returning 1 for "no lines selected" is a normal answer, not an error, but under `pipefail` it fails the pipeline.
- A downstream `head` that exits early makes the upstream writer die of `SIGPIPE` (status 128 + 13 = 141 in most shells), and `pipefail` reports it.

The second one depends on data size: if the upstream's whole output fits in the pipe buffer before `head` exits, the write succeeds and the pipeline is "green"; if the output is larger (many distinct keys), the same script fails.
See [[Pipefail-and-PIPESTATUS]] and [[SIGPIPE-and-EPIPE]] for the per-shell behavior.

### The method: count first, read second

1. Bound the data: `wc -l`, the first and last lines, and a field-count check (`awk '{ print NF }' | sort -n | uniq -c`) tell you whether the format is what you think.
2. Establish the baseline: a per-minute count for the incident window and for the same window a day earlier.
3. Split by one dimension at a time: status class, endpoint, host, user agent, and caller, each as a top-N.
4. Pick the outlier key and `grep -F` it to see its raw lines (through the `safe` filter if the output goes to a terminal).
5. Correlate by id: request ids in the error log that are absent from the access log are `comm -23` of two sorted-unique lists, which the lab's `missing` mode does.
6. Write the pipeline down, and promote it to a tested script once you have run it twice (see [[Runbooks-as-Tested-Scripts]]).

## Numbers and limits

| Quantity | Value | Source and date |
| --- | --- | --- |
| Linux pipe capacity | 16 pages, 65,536 bytes with 4 KiB pages (lower under the `pipe-user-pages-soft` limit) | pipe(7), as of 2026-11 |
| `PIPE_BUF` | at least 512 (POSIX); 4096 on Linux | pipe(7), as of 2026-11 |
| macOS pipe buffer | starts at 16 KiB, grows to 64 KiB | shell matrix, 2026-10 |
| GNU `sort` threads | `min(processors, 8)` by default | coreutils `sort.c` `DEFAULT_MAX_THREADS`, and the manual, as of 2026-11 |
| GNU `sort` merge fan-in | 16 files at a time (`NMERGE_DEFAULT`) | `sort.c`, as of 2026-11 |
| GNU `sort` merge buffer | at least 256 KiB (`merge_buffer_size`) | `sort.c`, as of 2026-11 |
| GNU `sort` pipe-input guess | 128 KiB of input (`INPUT_FILE_SIZE_GUESS`, bytes), multiplied by about 130 to size the buffer | `sort.c` comment, as of 2026-11 |
| `uniq -c` count width | 7 columns (GNU, BusyBox, uutils), 4 (BSD, macOS) | `uniq.c` `writeline` and uutils `uniq.rs` `COUNT_PREFIX_WIDTH`; measured in the shell matrix images (coreutils 9.7, BusyBox 1.37.0) and on the macOS host, 2026-11 |
| `tail -f` poll interval, unchanged-stat reopen | 1.0 s, 5 iterations | tail(1); `tail.c` `sleep_interval` and `DEFAULT_MAX_N_UNCHANGED_STATS_BETWEEN_OPENS`, as of 2026-11 |
| RFC 3164 message size | a packet "MUST be 1024 bytes or less" | RFC 3164 section 4.1 |
| RFC 5424 message size | receivers MUST accept 480 octets and SHOULD accept 2048 | RFC 5424 section 6.1 |
| RFC 5424 header fields | HOSTNAME 255, APP-NAME 48, PROCID 128, MSGID 32 | RFC 5424 section 6 |
| Lab: block-buffered `awk` lag | 3 s or more for a producer that lives 3 s | lab, `lag.sh`, host run 2026-11-28 (one-true-awk 20200816 and gawk both printed 3; with `fflush()` both printed 0); one run in the Debian matrix image 2026-11-28: plain/`fflush()` gave 3/0 for gawk and original-awk, 3/3 for mawk 1.3.4 20250131, 0/0 for BusyBox awk |
| Lab: generator vs `top` vs `top1` | 100,000 rows, status counts equal on all three | lab, `triage.bats`, host run 2026-11-28 |
| Measured: 1,000,000-row CLF file (67,559,494 bytes), status ranking | `top` 1.489 s, `top1` 1.578 s, `gawk` single pass 0.230 s, one-true-awk single pass 1.376 s, extract then `sort` then `uniq -c` 1.438 s (real time) | one run each, Apple M3 Pro, macOS 27.3, BSD `sort` 2.3-Apple, 2026-11-28; not a benchmark |
| Measured: `grep -c ' 500 '` on the same file | 0.451 s under `LC_ALL=C`, 0.481 s under `en_US.UTF-8` (BSD grep 2.6.0-FreeBSD) | one run each, 2026-11-28; no evidence of a difference |

The timing rows are a single run on one machine and are given so the order of magnitude is checkable, not to rank tools.
The one robust reading is the gap between `gawk` and one-true-awk on the identical program (0.230 s against 1.376 s), which says the choice of `awk` implementation can matter more than `sort` versus hash; the cause (field splitting versus array update) was not isolated here.

## Portability

Shell column facts come from POSIX.1-2024 or from the matrix-run labs for [[Pipefail-and-PIPESTATUS]]; the lab for this note runs its scripts under the shell under test, and the behaviors it asserts are shell-independent by design.

| Shell | `set -o pipefail` | Per-stage status array | Status of a stage killed by `SIGPIPE` | Note |
| --- | --- | --- | --- | --- |
| POSIX sh (XCU 2.9.2) | specified in POSIX.1-2024 | none specified | not specified here | The 2024 text is the first to require `pipefail`. |
| bash 3.2 (macOS `/bin/sh` in POSIX mode) | yes | `PIPESTATUS` | 141 | macOS `/bin/sh` is bash 3.2.57 (matrix). |
| bash 5.x | yes | `PIPESTATUS` | 141 | |
| zsh (native) | yes | `pipestatus` | 141 | Runs the last stage in the current shell. |
| zsh `--emulate sh` | yes | none: `pipestatus` is marked `<Z>`, not created in sh emulation (zshparam(1)); it expanded empty on the macOS host | 141 | |
| dash | upstream 0.5.12 rejects it (Alpine's 0.5.12-r3: "Illegal option -o pipefail"); Debian's 0.5.12-7 and later accept it (Debian changelog: "Implement pipefail option"; 0.5.12-12 measured in the matrix image); upstream v0.5.13 accepts it (its `src/options.c` option table lists `pipefail`; the v0.5.12 file has no such entry) | none | 141 | Feature-detect in a subshell, `(set -o pipefail) 2>/dev/null`, because a failing `set` exits a non-interactive dash. |
| ksh93 (u+ 2012 and u+m 1.0.10) | yes | none | u+m 1.0.10: 256 + 13 = 269 (matrix); macOS u+ 2012: 13, the bare signal number, under `pipefail` (measured on the host) | ksh93u+m 1.0.10 connects stages with sockets, so a writer can see `ECONNRESET` instead of `EPIPE`; runs the last stage in the current shell. |
| mksh | yes | `PIPESTATUS` | 141 | |
| yash 2.58.1 | yes | none | 384 + 13 = 397 | |
| posh 0.14.1 | no | none | 141 | Aborts on an empty `"$@"` under `set -u`; use `${1+"$@"}`. |
| BusyBox ash 1.37.0 | yes | none | 141 | |

The 141 in the table is the rule "128 + N in most shells" that the shell matrix confirmed; ksh93 and yash are the two measured exceptions listed above, and the macOS ksh93u+ 2012 reports only the signal number (13) for a `pipefail` stage, so a check for 141 must also accept 13, 269, and 397.

| Utility fact | GNU | BSD and macOS | BusyBox | uutils |
| --- | --- | --- | --- | --- |
| `uniq -c` count width | 7 (coreutils 9.7, measured) | 4 (measured) | 7 (1.37.0, measured) | 7 (`uniq.rs` source) |
| `sort -S` and `--parallel` | both (manual; both accepted by coreutils 9.7) | both in `sort.c`; this host printed `sort: 1m: Invalid argument` for `-S 1m` and still exited 0 | `-S` accepted and ignored ("Ignored for GNU compatibility" in `sort.c`), `--parallel` rejected as an unrecognized option (1.37.0, measured) | both defined in uutils `sort.rs` (`-S`/`--buffer-size`, `--parallel`; read from source, not run) |
| `sort -s` (stable) | yes (measured) | yes (macOS `sort` 2.3-Apple kept tied lines in input order, measured) | yes (usage text; accepted by 1.37.0) | yes (`-s`/`--stable` in uutils `sort.rs`; read from source, not run) |
| `tail -F` | yes (measured) | accepted here (`tail -F /dev/null` ran until an alarm at 2 s) | yes (usage text; 1.37.0 ran until killed) | yes (`-F` sets follow-by-name and retry in uutils `args.rs`; read from source, not run) |
| `grep --line-buffered` | yes (manual, measured) | accepted here | absent from `grep.c`; 1.37.0 rejects it as an unrecognized option | no `grep` in uutils coreutils (`src/uu` has no such crate), so not applicable |
| `awk` output on a pipe | gawk block-buffers and `fflush()` fixes it; mawk block-buffers input and output, so only `-W interactive` fixes it (lab `lag.sh`, Debian matrix image) | one-true-awk 20200816 block-buffers (lab) | flushes after every print (`awk.c`; lab `lag.sh` printed 0) | not applicable |
| `zcat` on a `.gz` file | gzip's `zcat` reads gzip (measured) | `zcat` looks for `.Z` and fails (measured here) | reads gzip (1.37.0, measured) | no `zcat` or `gzip` in uutils coreutils (`src/uu` has neither crate), so not applicable |
| `tr -c '\11\12\40-\176' '?'` | works (coreutils 9.7, measured) | works (lab, host run) | works (1.37.0, measured) | `-c`/`--complement`, ranges, and up to three-digit octal escapes in uutils `tr.rs` and `operation.rs` (read from source, not run) |

An empty cell would be a claim, so unmeasured cells say so; the GNU, BusyBox, and mawk cells were run once by hand in the Debian and Alpine shell matrix images (2026-11-28), and the uutils column, which no matrix image carries, is read from its source tree (as of 2026-11) and was never run.

## Worked example

The lab is [lab](../labs/20-log-triage-pipelines/): `triage.sh` implements the stages as modes, `lag.sh` measures buffering, and `triage.bats` asserts both.
The code below is the lab's `triage.sh` and `lag.sh` verbatim.

```sh
#!/bin/sh
# triage.sh MODE [ARG...]: log-triage pipeline stages that read a log on stdin (or files named as operands).
#
#   top FIELD [N]       top N values (default 10) of whitespace field FIELD as COUNT<TAB>VALUE, by sort | uniq -c
#   top1 FIELD [N]      the same answer from one awk pass with an associative array, then a sort of the summary
#   pctl P FIELD        nearest-rank percentile P (1..100) of the numeric field FIELD; non-numeric rows are skipped
#                       and reported as "skipped=K" on stderr
#   clf-iso             rewrite the Common Log Format timestamp as a sortable "YYYY-MM-DDTHH:MM:SS " prefix
#                       (the zone offset is not normalized); malformed rows are skipped and reported on stderr
#   missing A B         lines of file A that do not occur in file B, as sorted unique lines (sort -u, comm -23)
#   safe                replace every byte except TAB, LF and printable ASCII by "?" so the log is safe to display
#   cat-all FILE...     concatenate plain and gzip-compressed files, deciding by the gzip magic bytes; the exit
#                       status is 1 if any file failed, but the remaining files are still written
#
# Every mode runs in the C locale: byte order for sort and comm, byte semantics for awk and tr.
set -eu

LC_ALL=C
export LC_ALL
tab=$(printf '\t')

usage() {
  printf 'usage: triage.sh top|top1 FIELD [N] | pctl P FIELD | clf-iso | missing A B | safe | cat-all FILE...\n' >&2
  exit 2
}

# require_uint WORD: reject anything other than a non-empty string of decimal digits.
require_uint() {
  case $1 in
    '' | *[!0-9]*) usage ;;
    *) ;;
  esac
}

# rank_by_count: read COUNT<TAB>VALUE rows, write them by count descending, then value ascending.
rank_by_count() {
  sort -t "$tab" -k1,1nr -k2
}

mode=${1-}
[ "$#" -gt 0 ] && shift

case $mode in
  top | top1)
    [ "$#" -ge 1 ] && [ "$#" -le 2 ] || usage
    field=$1
    n=${2:-10}
    require_uint "$field"
    [ "$field" -ge 1 ] || usage
    require_uint "$n"
    if [ "$mode" = top ]; then
      # uniq compares a line only with the line before it, so sort must come first.
      # uniq -c pads the count (width 7 in GNU, 4 in BSD); sed trims the padding and inserts a tab.
      awk -v f="$field" '{ print $f }' \
        | sort \
        | uniq -c \
        | sed "s/^ *\\([0-9][0-9]*\\) /\\1$tab/" \
        | rank_by_count \
        | head -n "$n"
    else
      awk -v f="$field" '{ c[$f]++ } END { for (k in c) printf "%d\t%s\n", c[k], k }' \
        | rank_by_count \
        | head -n "$n"
    fi
    ;;
  pctl)
    [ "$#" -eq 2 ] || usage
    p=$1
    field=$2
    require_uint "$p"
    [ "$p" -ge 1 ] && [ "$p" -le 100 ] || usage
    require_uint "$field"
    [ "$field" -ge 1 ] || usage
    awk -v f="$field" '
      $f ~ /^[0-9]+(\.[0-9]+)?$/ { print $f; next }
      { skipped++ }
      END { if (skipped > 0) printf "skipped=%d\n", skipped > "/dev/stderr" }' \
      | sort -n \
      | awk -v p="$p" '
        { v[NR] = $1 }
        END {
          if (NR == 0) exit 3
          # nearest rank: ceil(p * NR / 100) in integer arithmetic, clamped to 1..NR
          r = int((p * NR + 99) / 100)
          if (r < 1) r = 1
          if (r > NR) r = NR
          print v[r]
        }'
    ;;
  clf-iso)
    [ "$#" -eq 0 ] || usage
    awk '
      {
        ts = $4
        sub(/^\[/, "", ts)
        if (ts !~ /^[0-9][0-9]\/[A-Z][a-z][a-z]\/[0-9][0-9][0-9][0-9]:[0-9][0-9]:[0-9][0-9]:[0-9][0-9]$/) { bad++; next }
        m = (index("JanFebMarAprMayJunJulAugSepOctNovDec", substr(ts, 4, 3)) + 2) / 3
        if (m != int(m)) { bad++; next }
        printf "%s-%02d-%sT%s %s\n", substr(ts, 8, 4), int(m), substr(ts, 1, 2), substr(ts, 13, 8), $0
      }
      END { if (bad > 0) printf "skipped=%d\n", bad > "/dev/stderr" }'
    ;;
  missing)
    [ "$#" -eq 2 ] || usage
    tmp=$(mktemp -d "${TMPDIR:-/tmp}/triage.XXXXXX")
    trap 'rm -rf "$tmp"' EXIT
    sort -u -- "$1" >"$tmp/a"
    sort -u -- "$2" >"$tmp/b"
    comm -23 "$tmp/a" "$tmp/b"
    ;;
  safe)
    [ "$#" -eq 0 ] || usage
    tr -c '\11\12\40-\176' '?'
    ;;
  cat-all)
    [ "$#" -ge 1 ] || usage
    rc=0
    for f in "$@"; do
      magic=$(od -An -tx1 -N2 -- "$f" 2>/dev/null | tr -d ' ') || magic=
      if [ "$magic" = 1f8b ]; then
        gzip -cd -- "$f" || rc=1
      else
        cat -- "$f" || rc=1
      fi
    done
    exit "$rc"
    ;;
  *) usage ;;
esac
```

`lag.sh` verbatim:

```sh
#!/bin/sh
# lag.sh plain|fflush AWK [AWKARG...]: print how many whole seconds pass before the first line that
# AWK printed reaches the end of a pipeline, when the producer writes one line and then stays alive for 3 s.
# A stage that block-buffers its output delivers the line only when the producer closes the pipe
# (3 s or more); a stage that flushes delivers it at once (0 or 1 s on a stalled machine).
set -eu

mode=${1-}
[ "$#" -ge 2 ] || {
  printf 'usage: lag.sh plain|fflush AWK [AWKARG...]\n' >&2
  exit 2
}
shift
case $mode in
  plain) prog='{ print }' ;;
  fflush) prog='{ print; fflush() }' ;;
  *)
    printf 'lag.sh: unknown mode %s\n' "$mode" >&2
    exit 2
    ;;
esac

start=$(date +%s)
end=$({
  printf 'a\n'
  /bin/sleep 3
} | "$@" "$prog" | {
  read -r _
  date +%s
})
echo $((end - start))
```

Run it against the lab's fixtures (`a.log` is the seven-line CLF file from `triage.bats`, with one malformed row; `t.log` has three stamps across a year boundary; `<TAB>` stands for a tab character):

```sh
$ ./triage.sh top 9 <a.log
3<TAB>200
2<TAB>404
1<TAB>
1<TAB>500
$ printf '9 x\n10 y\n100 z\n2 w\n- q\n- r\n' | ./triage.sh pctl 50 1
skipped=2
9
$ LC_ALL=C sort -k4,4 t.log | awk '{ print $7 }'
/b
/c
/a
$ ./triage.sh clf-iso <t.log | LC_ALL=C sort | awk '{ print $8 }'
/c
/a
/b
$ printf 'ok\033]0;pwned\007\033[2Jx\rfake\n' | ./triage.sh safe
ok?]0;pwned??[2Jx?fake
$ ./lag.sh plain awk
3
$ ./lag.sh fflush awk
0
```

Reading the output: the empty value in the ranking is the malformed row (no ninth field), counted as a key like any other and sorted before `500` because the tie-break is byte order.
`pctl` skips the two `-` rows (Apache logs `-` in `%b` when no content was returned) and says so on standard error before it prints the answer.
The naive sort of the CLF field puts `/b` (January 2001) first and `/a` (31 December 2000) last, which is wrong; the rewritten stamp restores `/c /a /b`.
The last two lines are the buffering lag: 3 s for a plain `awk` print, 0 s with `fflush()`.

The core of the lag assertion, as a simplified excerpt (the real test loops over every installed `awk`, asserts `plain >= 3` for `gawk`, `mawk`, and one-true-awk, and `plain <= 1` for BusyBox awk, asserts `fflush >= 3` for mawk, whose input is block-buffered too, and `fflush <= 1` for the others, and fails on an unknown flavor):

```bash
run_lab "$LAG" plain "${words[@]}"
[ "$output" -ge 3 ]
run_lab "$LAG" fflush "${words[@]}"
[ "$output" -le 1 ]
```

Captured output of `bats --tap triage.bats` on the host (macOS, `sh` is bash 3.2.57, `awk` is one-true-awk 20200816, plus gawk; 2026-11-28).
The first run had one failure, in my own assertion for the `CLF timestamps` test (it read line 1 where line 2 holds the January row); after correcting it and rewriting the tests to satisfy ShellCheck, this full run passed:

```text
1..16
ok 1 top counts a field, ranks by count then value, and counts a missing field as the empty value
ok 2 top N truncates the ranking
ok 3 sort | uniq -c and the single-pass awk array give the generator's counts on 100000 rows
ok 4 uniq without the sort stage splits equal values into runs, which top avoids
ok 5 pctl is nearest rank on numeric order and skips non-numeric rows
ok 6 pctl on an input with no numeric rows fails instead of printing a number
ok 7 CLF timestamps do not sort chronologically as strings, and clf-iso fixes that
ok 8 clf-iso skips a malformed timestamp and says how many
ok 9 missing lists the ids of A absent from B, sorted and unique, in byte order
ok 10 safe turns escape, bell and carriage return into question marks, and a plain cat does not
ok 11 safe keeps tab and newline and printable ASCII, and maps a UTF-8 byte pair to two question marks
ok 12 cat-all reads plain and gzip files, keeps going after a corrupt member, and reports failure
ok 13 cat-all fails on a file that does not exist but still prints the others
ok 14 bad usage exits 2 with a usage line
ok 15 an awk stage block-buffers a pipe unless it flushes, per implementation
ok 16 lag.sh rejects an unknown mode
```

The BusyBox and mawk arms of test 15 and every shell other than the host's `sh` were not run by this suite here; `lag.sh` itself was run once by hand in the Debian matrix image, where mawk 1.3.4 20250131 printed 3 with `fflush()` as well as without, so test 15 now expects mawk's `fflush()` run to stay at 3 s or more (the drafter's version asserted under 1 s for every flavor and would have failed on Debian's default `awk`).
With that change the suite passed 16/16 in one `bats --tap` run in the Debian matrix image (2026-11-28), where test 15 looped over mawk, gawk, original-awk, and BusyBox awk.

## Pitfalls

> [!warning] `uniq` without `sort` counts runs, not values
> Trigger: `awk '{ print $9 }' access.log | uniq -c` on a log whose statuses interleave.
> Symptom: the same status appears many times with small counts; a count of 5 requests for `200` becomes five lines of `1 200` in the lab test.
> Fix: `sort` first, or use an `awk` array; verify an assumed order with `sort -c`, which exits 1 on disorder.
> POSIX: "Repeated lines in the input shall not be detected if they are not adjacent" (POSIX.1-2024 XCU uniq).

> [!warning] Mismatched locales between `sort`, `comm`, and `join`
> Trigger: sort the two ID lists in one locale and run `comm -23` in another, or in the same locale but with a different `LC_COLLATE` on a different host.
> Symptom: IDs reported as missing that are present, or a "not in sorted order" diagnostic; POSIX says that when the lines are not ordered per the current locale "the results are unspecified" (POSIX.1-2024 XCU comm).
> Fix: set `LC_ALL=C` for every stage that sorts or merges, as the lab's script does once at the top, and record it in the runbook.

> [!warning] Sorting numbers as text
> Trigger: `sort | awk` to take a percentile, or `sort -r | head` to find the maximum, on a latency column.
> Symptom: `100` sorts before `9`, so the p50 of `2 9 10 100` is `100`; a `-` for a missing value sorts to the front as text in the C locale and counts as zero numerically.
> Fix: `sort -n` (POSIX `-n` reads an optional sign, digits, and the locale's radix character), filter non-numeric rows first and report how many were dropped, and state the percentile definition.

> [!warning] A live pipeline that prints nothing
> Trigger: `tail -F app.log | grep ERROR | awk '{ print $9 }'` with a terminal at the end.
> Symptom: no output for minutes, then a burst; each stage that is not writing to a terminal holds its output until a buffer fills or its input ends (lab: a plain `awk` delivered a line after 3 s, an `awk` with `fflush()` delivered it in 0 s).
> Fix: `grep --line-buffered` (GNU and BSD), `awk '{ print; fflush() }'` (POSIX.1-2024), `mawk -W interactive` for mawk (it block-buffers its input too, so `fflush()` alone does not help; measured in the Debian matrix image), or `stdbuf -oL` where available; on BusyBox use `awk`, because its `grep` has no flag for it.

> [!warning] `head` and `pipefail` make a script fail only on big inputs
> Trigger: `set -eo pipefail` and `... | sort | uniq -c | sort -k1,1nr | head -n 3` in a cron script.
> Symptom: green for months, then exit status 141 once the distinct-key count makes `sort`'s output larger than the pipe buffer (65,536 bytes on Linux), because `head` has exited and `sort`'s remaining writes raise `SIGPIPE` (pipe(7)).
> Fix: read the whole stage before truncating (`awk 'NR <= 3'` consumes all input), write the ranking to a file and `head` the file, or treat 141 from a non-final stage as success explicitly.

> [!warning] `grep` finding nothing is a failure under `set -e` and `pipefail`
> Trigger: `grep ERROR app.log | wc -l` under `pipefail`, on a quiet day.
> Symptom: the script aborts although zero errors is the good answer; POSIX defines exit status 1 for "no lines were selected", distinct from the above-1 error statuses.
> Fix: `grep -c ERROR app.log || [ "$?" -eq 1 ]`, or test the status explicitly (`rc=0; grep ... || rc=$?; [ "$rc" -le 1 ]`).

> [!warning] Timestamps that look sortable but are not
> Trigger: `sort -k4,4` on CLF stamps (`10/Oct/2000:13:55:36`), or `sort` on RFC 3164 syslog (`Aug  7 12:00:00`).
> Symptom: January 2001 sorts before October 2000 (lab: order `/b /c /a` instead of `/c /a /b`); syslog stamps carry no year and no zone (RFC 3164 section 4.1.2) so a file that spans New Year or a DST change cannot be ordered, and a day below 10 starts with two blanks that `cut -d' '` miscounts.
> Fix: rewrite to RFC 3339 in one zone before sorting (the lab's `clf-iso` shows the shape), and make sources emit UTC.

> [!warning] Following a file that rotates
> Trigger: `tail -f app.log` across a `logrotate` run, or reading `app.log` while a writer appends.
> Symptom: with the default `--follow=descriptor` `tail` stays on the renamed file and goes silent; with `copytruncate` the lines written between the copy and the truncate are gone (logrotate(8)); a `grep` of a file being written may see a partial last line.
> Fix: `tail -F` (GNU, BusyBox, and the BSD `tail` on this host accept it; POSIX has only `-f`), configure the writer to reopen on rotation (`postrotate` signal) instead of `copytruncate`, and ignore the last line of a live file in counts.

> [!warning] Silent loss to the binary-file heuristic
> Trigger: `grep ERROR app.log` in a UTF-8 locale on a log that holds one invalid byte or a NUL.
> Symptom: output stops or lines are suppressed, GNU grep writes a "binary file matches" message to standard error, and the exit status is still 0, so a count under-reports with no error (grep manual, `--binary-files`).
> Fix: `grep -a`, or `LC_ALL=C` (the manual recommends either for files of unknown encoding), and compare `grep -c` with `wc -l` for a sanity check.

> [!warning] High-cardinality grouping keys
> Trigger: `awk '{ c[$7]++ }'` where `$7` is a URL with an id or a query string.
> Symptom: the `awk` process grows to the number of distinct URLs and is killed, or the answer is a million rows of count 1 that rank nothing.
> Fix: normalize before grouping (`sub(/[0-9]+/, "N", u)`, strip the query), group by a dimension with a small cardinality first, and check the distinct count with `sort -u | wc -l` on a sample.

> [!warning] Hostile bytes in the log reach your terminal
> Trigger: `cat access.log`, `grep -a`, or `tail` of a log that includes a request line, user agent, or header written by a client, in a terminal.
> Symptom: terminal escape sequences execute on the analyst's machine; NVD records CVE-2003-0020 for exactly this: "Apache does not filter terminal escape sequences from its error logs, which could make it easier for attackers to insert those sequences into terminal emulators containing vulnerabilities related to escape sequences."
> Fix: pass anything you will display through a filter that removes control bytes (the lab's `safe` mode), see [[Terminal-Escape-Injection]], and never use `grep -a` output directly on a terminal (the grep manual's own warning).

> [!warning] `zcat` on a gzip file
> Trigger: `zcat app.log.2.gz` in a script that must run on macOS and Linux.
> Symptom: on this macOS host `zcat: can't stat: h.gz (h.gz.Z): No such file or directory`, because the macOS `zcat` is the historical `compress` (`.Z`) reader and does not implement the gzip support that POSIX.1-2024 added (Austin Group Defect 1041); the same script works on GNU and BusyBox hosts.
> Fix: `gzip -cd -- file` everywhere, as the lab's `cat-all` does, with an explicit check of the gzip magic bytes for mixed plain and compressed inputs.

## Security and robustness

- Treat every byte of a log as attacker-controlled when any client, header, username, or message text reaches it: CWE-117 (improper output neutralization for logs) describes forged entries, and the NVD entry for CVE-2021-44228 (Log4j 2.0-beta9 through 2.15.0) says an attacker who "can control log messages or log message parameters" can reach code execution when message lookup substitution is enabled, so the logged request is itself the indicator to search for.
  The literal `${jndi:` is a weak pattern on its own because Log4j lookup expressions can contain nested lookups and the manual documents `lower` and `upper` lookups that rewrite their argument (Apache Log4j lookups manual), so the literal can be split up and a plain string search misses it.
  Pair string search with the application's own request fields.
- Neutralize before display, not after storage: keep the raw log intact for evidence and pass only the view through `safe`.
  The lab's filter maps every byte outside TAB, LF, and printable ASCII to `?`, which also destroys UTF-8 text (a two-byte letter becomes two question marks); that is the right default for an untrusted view and the wrong one for a log that is known to be UTF-8.
- Never put log content into `eval`, a command line built with `sh -c`, or an unquoted `xargs` argument: a path or ID taken from a log is data, so pass it with `--` and `-0`/`-print0` conventions (see [[Argument-Injection-and-Double-Dash]] and [[Hostile-Filenames]]).
- `grep -f patterns.txt` with an attacker-influenced pattern file or a regex built from log text is an injection and a ReDoS vector; use `-F` for literal matches.
- Logs carry secrets and personal data; redact in the first stage (`awk '{ gsub(/token=[^& ]*/, "token=REDACTED") } 1'`) before the output is pasted into a ticket, a chat, or an AI tool, and use obviously invalid placeholders in examples.
- Bound resource use: `sort` spills to `TMPDIR` or `-T`, so point it at a disk with room (and not at a memory-backed directory you cannot afford to fill), bound runaway pipelines with `timeout`, and run heavy scans under `nice` and `ionice` so triage does not worsen the incident.
- Create scratch files with `mktemp -d` and an `EXIT` trap, as the lab's `missing` mode does, and never write them into the directory that holds the evidence.
- Exit-status contracts: make each script say what 0, 1, and 2 mean (the lab uses 2 for usage, 3 for "no numeric data", and 1 for a failed input in `cat-all`) so a caller cannot mistake "no matches" for "could not read".

## The principal's view

The decision is how much of the incident to run through pipes before moving to a different tool.
The shell wins on time to first answer: no schema, no ingestion, and the first count in the first minute, which is when the most expensive decisions (roll back, fail over, page another team) are made.
It loses on three things you must plan for: correctness is implicit (a malformed line is a skipped line or a counted empty key, never an error unless you write one), cost grows with data volume because every question rereads the files, and results are not shareable unless the pipeline is saved.

A staff-plus engineer therefore does four things.
First, makes the logs pipeline-friendly at the source: one record per line, RFC 3339 UTC timestamps, a request or trace id on every line, key=value or JSON lines, and control characters escaped by the logger, because the cheapest fix for every pitfall above is upstream.
Second, keeps a short library of tested pipelines (top-N by dimension, per-minute series, percentile, id correlation, safe display) as scripts with fixtures and an exit-code contract, which is what the lab is, and promotes any pipeline run twice into [[Runbooks-as-Tested-Scripts]].
Third, sets the exit criteria: when the question needs a join across hosts, a time range beyond the files on disk, a repeated query, or JSON with nested fields, stop and use `jq` ([[jq-Streaming-Large-Inputs]]), a columnar or SQL store (see [[When-to-Stop-Using-Text-Tools]]), or the log platform.
Fourth, treats the answer as evidence: name the file set, the time window, the locale, the percentile definition, and the number of skipped lines next to every figure that goes into a postmortem.

The trade-off to state explicitly is determinism against convenience: `LC_ALL=C` and a total tie-break make output reproducible and diffable but give up locale-aware collation and character-aware field widths, and the single-pass `awk` keeps one entry per distinct key in memory and skips the sort of every line, while `sort` spills runs to disk, bounds its memory by its buffer, and pays for that with temporary space and a full sort of the data.

## Interview questions

> [!question] L5: Why must `sort` come before `uniq -c`, and what does `sort -u` change?
>
> > [!success]- Answer
> > `uniq` compares only a line with the line before it, so equal lines that are not adjacent are counted as separate groups.
> > `sort` makes equal lines adjacent, after which `uniq -c` counts each group once.
> > `sort -u` removes duplicates in the sort itself, so it replaces `sort | uniq` but cannot count, and with `-k` it compares only the key, so it keeps one line per key.
> >
> > Follow-up: How do you verify that a file is already sorted before running `uniq` or `comm` on it? (`sort -c`, which exits 1 on disorder.)

> [!question] L5: A script under `set -e` aborts when `grep -c ERROR app.log` finds nothing, so why does it, and what is the fix?
>
> > [!success]- Answer
> > `grep` exits 1 when no line is selected, and 1 is a normal answer that `set -e` treats as failure.
> > POSIX reserves statuses above 1 for errors.
> > Capture the status (`rc=0; grep -c ERROR app.log || rc=$?`) and accept 0 and 1, failing only above 1.
> >
> > Follow-up: What changes if the `grep` is the first stage of a pipeline under `pipefail`? (The pipeline fails whenever it matches nothing, even if the last stage succeeds.)

> [!question] L5: Predict the output: `printf '200\n404\n200\n404\n200\n' | uniq -c | wc -l`, and then the same with `sort` before `uniq -c`.
>
> > [!success]- Answer
> > The first prints 5, because no two equal lines are adjacent, so every line is its own group of 1.
> > The second prints 2: after `sort` the input is `200 200 200 404 404`, giving groups of 3 and 2.
> > The lab's `uniq without the sort stage` test asserts exactly these numbers.
> >
> > Follow-up: What would `uniq -c` print for the count column on GNU and on macOS? (Width 7 with a trailing space on GNU, width 4 on BSD and macOS.)

> [!question] L6: `tail -F app.log | grep ERROR | awk '{ print $9 }'` shows nothing for a long time, so why, and how do you fix it portably?
>
> > [!success]- Answer
> > When a process's standard output is a pipe and not a terminal, stdio block-buffers it, so `grep` holds its lines until a buffer fills, and `awk` does the same one stage later.
> > Fix `grep` with `--line-buffered` (GNU and BSD) and `awk` with `fflush()` after the `print`, which POSIX.1-2024 specifies; mawk also block-buffers its input on a pipe, so it needs `-W interactive` instead.
> > BusyBox `awk` already flushes after each print and its `grep` has no such option, so there the cure is to do the matching in `awk`.
> >
> > Follow-up: What can `stdbuf` change and what can it not? (See [[stdio-Buffering-and-stdbuf]] for its mechanism and limits.)

> [!question] L6: Debug this script, which ran for a year and now exits 141 on one host.
>
> ```sh
> set -eo pipefail
> awk '{ print $7 }' access.log | sort | uniq -c | sort -k1,1nr | head -n 3
> ```
>
> > [!success]- Answer
> > `head -n 3` exits after three lines, and the `sort` before it then writes to a pipe with no reader and is killed by `SIGPIPE` (status 128 + 13 = 141).
> > On small inputs `sort` has already written all its output into the 65,536-byte pipe buffer, so the write succeeds and the pipeline is green; on a host with many distinct URLs the output is larger than the buffer and the failure appears.
> > Fix it by letting the early stage finish (`... | awk 'NR <= 3'`), writing the ranking to a temp file and printing three lines of that, or accepting 141 from non-final stages deliberately; `pipefail` is doing its job.
> >
> > Follow-up: Why does it depend on the data and not on the script? (The race is between the size of the upstream's output and the pipe capacity, pipe(7).)

> [!question] L6: How do you compute p95 latency from a log in the shell, and what are the traps?
>
> > [!success]- Answer
> > Extract the numeric field, drop rows that are not numbers and count them, `sort -n`, and print the value at rank `ceil(0.95 * N)` (nearest rank), using integer arithmetic such as `(95 * N + 99) / 100`.
> > Traps: sorting as text puts `100` before `9`, a `-` placeholder sorts as zero, interpolating definitions give different numbers for small N, and the log's own units and rounding bound the precision.
> > The lab's `pctl` mode implements this and asserts p50, p95, p99, p100, and the text-sort counterexample.
> >
> > Follow-up: Why is a mean a bad summary for latency? (It hides the tail that users feel and that triggers timeouts.)

> [!question] L6: Given two ID lists, one from the access log and one from the error log, how do you find the IDs only in the second, and what breaks it?
>
> > [!success]- Answer
> > `LC_ALL=C sort -u` both lists to files and run `LC_ALL=C comm -13 a b`, or build a hash in `awk` (`NR == FNR { a[$0]; next } !($0 in a)`).
> > `comm` requires input ordered in the collating sequence it runs under, and POSIX says the results are unspecified otherwise, so the sort and the `comm` must run under the same locale.
> > The `awk` form needs no ordering but holds one file in memory.
> >
> > Follow-up: What do you do when both lists are too large for memory and too large to sort once? (Partition by a hash or a key prefix, then sort and compare each partition, or use `sort -m` over presorted shards.)

> [!question] L7+: A postmortem figure came from `sort -rn | head` on a count column and the ranking changed between two runs on identical data, so explain the mechanism and the fix.
>
> > [!success]- Answer
> > Equal counts are ties, and a tie falls through to the last-resort comparison of the whole line, which GNU `sort` reverses under `-r` (`compare` ends with `diff_reversed (diff, reverse)`).
> > That comparison uses locale collation when the locale is hard and `memcmp` otherwise, so the same data ranks its ties differently under `en_US.UTF-8` and under `C`.
> > Fix: pin `LC_ALL=C` and give an explicit total order, `sort -k1,1nr -k2`, so ties break on the key ascending.
> >
> > Follow-up: Why not `sort -s`? (It keeps ties in input order, which is deterministic only if the producer's order is, and `awk` array iteration order is unspecified in POSIX.)

> [!question] L7+: Design the minimum tooling that lets a team trust log triage during incidents.
>
> > [!success]- Answer
> > Define the logging contract at the source: one record per line, UTC RFC 3339, a request id, control characters escaped, and a version field.
> > Ship a small library of triage scripts that fix `LC_ALL`, forbid unportable flags, state their exit codes, skip and count malformed rows, and run in CI against fixtures on the userlands the fleet uses (GNU, BusyBox, macOS).
> > Add a `safe` display path, a rule that evidence files are read-only, and a path from pipeline to runbook to dashboard when a question recurs.
> > Measure the failure modes the pipelines hide: skipped-row counts, binary-file warnings, and clock skew between hosts.
> >
> > Follow-up: When do you refuse to use shell pipelines? (Multi-line or nested records, cross-host joins, retention beyond local disk, or anything repeated daily.)

> [!question] L7+: Why can the same pipeline give a different answer on a BusyBox host than on a laptop, even with no flag differences?
>
> > [!success]- Answer
> > Utilities differ in unspecified areas: `uniq -c` width (7 on GNU and BusyBox, 4 on macOS), `awk` array iteration order (unspecified by POSIX), `awk` and `grep` buffering (BusyBox `awk` flushes every print, others block-buffer, and mawk block-buffers its input as well), and whether `grep` rejects binary data.
> > Locale support differs too, for example whether `LC_ALL=C.UTF-8` exists, which changes collation and character counting.
> > The cure is to pin the contract (`LC_ALL=C`, explicit tie-breaks, `sed` to parse counts) and to test the pipeline on each userland, which is what the lab matrix exists for.
> >
> > Follow-up: Which of these can a test not catch? (Behaviors that depend on production data volume, such as the `SIGPIPE` and cardinality failures, which need a large fixture.)

## Related

Prerequisites: [[bpftrace-One-Liners]]

Next: [[journalctl-Queries]]

See also: [[Analyze-Gigabyte-Terminal-Logs]], [[Git-Trace2-Telemetry-and-Diagnostics]]

## Further reading

- POSIX.1-2024 XCU 2.9.2 Pipelines and `set`: the exit-status table and `pipefail`; https://pubs.opengroup.org/onlinepubs/9799919799/utilities/V3_chap02.html
- POSIX.1-2024 `sort`, `uniq`, `grep`, `awk`, `tail`, `xargs`, `zcat`: what is and is not portable; https://pubs.opengroup.org/onlinepubs/9799919799/utilities/sort.html
- GNU coreutils `src/sort.c` (`compare`, `default_sort_size`, `main`) and `doc/coreutils.texi` (`sort invocation`): the memory, thread, and tie-break rules; https://raw.githubusercontent.com/coreutils/coreutils/master/src/sort.c
- GNU coreutils `src/uniq.c` (`writeline`) and `src/tail.c` (`tail_forever_inotify`): the count width and the follow logic; https://raw.githubusercontent.com/coreutils/coreutils/master/src/tail.c
- GNU grep manual, `--binary-files` and `--line-buffered`: the silent-drop and buffering rules; https://raw.githubusercontent.com/gnu-mirror-unofficial/grep/master/doc/grep.texi
- gawk manual, "Controlling Array Traversal", "Interactive Versus Noninteractive Buffering", and `mktime`; https://raw.githubusercontent.com/gnu-mirror-unofficial/gawk/master/doc/gawk.texi
- mawk manual, `-W interactive` and buffering; https://raw.githubusercontent.com/ThomasDickey/mawk-snapshots/master/man/mawk.1
- BusyBox `editors/awk.c` (flush after every print) and `findutils/grep.c`; https://raw.githubusercontent.com/mirror/busybox/master/editors/awk.c
- gzip `zgrep.in`: how a shell script propagates a pipeline's component statuses without `pipefail`; https://raw.githubusercontent.com/gnu-mirror-unofficial/gzip/master/zgrep.in
- pipe(7), inotify(7), tail(1), xargs(1), logrotate(8): capacity and `SIGPIPE`, event loss, follow modes, exit statuses, `copytruncate`; https://man7.org/linux/man-pages/man7/pipe.7.html
- RFC 3164, RFC 5424, RFC 3339: syslog formats, size limits, and the string-sortable timestamp; https://www.rfc-editor.org/rfc/rfc5424.txt
- Apache httpd 2.4 log files: the CLF and Combined formats; https://httpd.apache.org/docs/2.4/logs.html
- CWE-117 and NVD CVE-2003-0020, CVE-2021-44228, CVE-2012-5667, CVE-2015-1345: log forging, terminal escapes, logged payloads, and `grep` long-line bugs; https://cwe.mitre.org/data/definitions/117.html
- McIlroy, Pinson, Tague, "UNIX Time-Sharing System: Foreword", BSTJ 57(6), 1978: the pipeline design maxims; https://archive.org/stream/bstj57-6-1899/bstj57-6-1899_djvu.txt
