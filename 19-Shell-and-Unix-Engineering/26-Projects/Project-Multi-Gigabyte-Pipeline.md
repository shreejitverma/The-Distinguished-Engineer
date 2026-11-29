---
type: playbook
track: [sde, distinguished]
level:
status: solid
last_reviewed:
sources:
  - "https://pubs.opengroup.org/onlinepubs/9799919799/utilities/sort.html"
  - "https://pubs.opengroup.org/onlinepubs/9799919799/utilities/awk.html"
  - "https://pubs.opengroup.org/onlinepubs/9799919799/utilities/V3_chap02.html"
  - "https://pubs.opengroup.org/onlinepubs/9799919799/utilities/set.html"
  - "https://pubs.opengroup.org/onlinepubs/9799919799/utilities/cksum.html"
  - "https://pubs.opengroup.org/onlinepubs/9799919799/utilities/xargs.html"
  - "https://pubs.opengroup.org/onlinepubs/9799919799/utilities/split.html"
  - "https://pubs.opengroup.org/onlinepubs/9799919799/utilities/wc.html"
  - "https://pubs.opengroup.org/onlinepubs/9799919799/utilities/mv.html"
  - "https://pubs.opengroup.org/onlinepubs/9799919799/utilities/kill.html"
  - "https://pubs.opengroup.org/onlinepubs/9799919799/utilities/ulimit.html"
  - "https://pubs.opengroup.org/onlinepubs/9799919799/functions/rename.html"
  - "https://pubs.opengroup.org/onlinepubs/9799919799/basedefs/limits.h.html"
  - "https://man7.org/linux/man-pages/man7/pipe.7.html"
  - "https://www.rfc-editor.org/rfc/rfc1952.txt"
  - "https://raw.githubusercontent.com/coreutils/coreutils/master/src/sort.c"
  - "https://raw.githubusercontent.com/coreutils/coreutils/master/doc/coreutils.texi"
  - "https://raw.githubusercontent.com/coreutils/coreutils/master/NEWS"
  - "https://raw.githubusercontent.com/freebsd/freebsd-src/main/usr.bin/sort/sort.c"
  - "https://raw.githubusercontent.com/mirror/busybox/master/coreutils/sort.c"
  - "https://raw.githubusercontent.com/mirror/busybox/master/findutils/xargs.c"
  - "https://adamdrake.com/command-line-tools-can-be-235x-faster-than-your-hadoop-cluster.html"
---

# Project: A Multi-Gigabyte Pipeline

> [!summary] Claim
> A shell pipeline over data larger than memory is correct only if every stage streams or sorts externally, every stage boundary can be checked and restarted, and the run ends with an accounting identity that a separate step recomputes from the output, because the shell's own exit statuses prove almost nothing.

Part of [Projects](README.md) in [Shell and Unix Engineering](../README.md).

## TL;DR

- Mechanism: a scan stage validates records and hash-partitions them by key into shard files, each shard is sorted, deduplicated and grouped in constant memory, the sorted partial groups are merged with `sort -m`, and the result directory is published with one `rename`.
- Rule: keep memory independent of input size (external sort plus O(1) awk state on sorted input), pin `LC_ALL=C` for every stage, pass stage output through files so every status is checked, and finish with `records_in = rejected + duplicates + conflicts + kept` and output checksums that `verify` recomputes.
- Trap: a pipeline reports the status of its last command, so a truncated `.gz` followed by `awk` exits 0 with partial data; `wc -l` counts newlines, not records; and awk compares ids such as `1e3` and `1000` as numbers.
- Portability fact: `pipefail` entered POSIX only in Issue 8 (2024), `sort -S`, `-T`, `xargs -P` and `split -n` are not in POSIX, and BusyBox `sort` ignores `-m`, `-S` and `-T` and sorts in memory.
- When not to use it: when one awk hash table fits in memory and the job runs once (use awk), when the work is CPU-bound per record (a compiled language), or when the data is joined, updated incrementally or queried repeatedly (a database or columnar engine).

## Mental model

```mermaid
flowchart LR
  IN["inputs<br/>plain or .gz"] --> SCAN["scan: one awk per input<br/>validate, hash(id) mod S"]
  SCAN -->|"malformed"| REJ["rej.I<br/>file, line, reason, text"]
  SCAN --> SH["shard files s.K.I<br/>same id, same K"]
  SH --> W["worker K, J at a time<br/>sort, dedupe, sort by key, group"]
  W --> P["p.K partial groups<br/>then done.K marker"]
  P --> RED["reduce<br/>sort -m, awk sums"]
  REJ --> RES
  RED --> RES["result dir<br/>MANIFEST written last"]
  RES -->|"one rename"| OUT["OUTDIR"]
  OUT --> VER["verify<br/>recount and cksum"]
```

Input is read once, by one awk per input file, which rejects malformed records into a side file and writes each valid record to the shard file chosen by a hash of its id, so every copy of an id lands in the same shard.
Each shard worker is independent: it sorts its lines, drops exact repeats and conflicting repeats by adjacency, re-sorts by the aggregation key and folds equal keys into one row, then writes a partial file and a `done` marker, and up to J workers run at once.
The reduce stage merges the already sorted partial files and sums equal keys, which touches at most S times the number of distinct keys, not the number of records.
The result is built in a private directory with the MANIFEST written last and moved into place by one `rename`, so a reader sees the complete output or nothing, and `verify` later recomputes the counts and checksums from the published files.

## How it works

### The specification

The project is a deliberately small but complete job: aggregate a large event log, prove nothing was lost, and survive being killed.
The lab implements it in `gigapipe.sh` (584 lines of POSIX shell and awk) with a generator `mkdata.sh` and 17 bats tests.

- Input: one or more files, plain or `.gz`, each line `id TAB day TAB user TAB bytes`.
  `id` matches `[A-Za-z0-9_-]+`, `day` is `YYYY-MM-DD`, `user` matches `[A-Za-z0-9_.@-]+`, `bytes` is 1 to 12 digits.
- Outputs, in one directory: `daily_user.tsv` (day, user, count, bytes), `daily.tsv` (day, distinct users, count, bytes), `rejected.tsv`, `conflicts.tsv`, and a `MANIFEST` of counts and `cksum` values.
- Semantics: a repeated identical line is a duplicate and counts once; two different lines with the same id are a conflict, the smaller line in byte order is kept and the others go to `conflicts.tsv`.
- Exit status: 0 success, 1 usage or refusal, 2 a stage failed, 3 an accounting check failed, 4 more rejects than `-r` allows.
- Non-goals: records with embedded newlines, NUL bytes, non-ASCII ids, and anything that needs more than one machine.

The invariants that define "done":

| Id | Invariant | Where the lab proves it |
|----|-----------|-------------------------|
| I1 | `records_in = rejected + valid` | accounting test, `verify` |
| I2 | `valid = duplicates + conflicts + kept` | accounting test, `verify` |
| I3 | the count and byte sums of `daily_user.tsv` and `daily.tsv` equal `kept` and `bytes` | accounting test, `verify`, tamper test |
| I4 | output is identical for any shard count, job count, sort buffer, installed awk, and ambient locale | determinism test, every-awk test, locale test |
| I5 | the output directory is complete or absent | fault, truncated-gzip and reject-limit tests |
| I6 | a killed run resumes and produces the same bytes; a changed job is refused | fault, job-mismatch and lock tests |

Review checklist for this kind of pipeline:

- Is memory independent of N? Name the structure that grows with the data and justify it.
- Does every stage's failure change the exit status, with no stage hidden on the left of a pipe?
- Is every sort, merge and comparison done under one pinned locale and one key definition?
- Do two kinds of counts exist and agree: counts the stages report, and counts recomputed from the output?
- Can a half-written output be mistaken for a finished one, and what is the single commit point?
- What does a rerun do after a kill at each stage boundary, and is that tested?
- What are the temporary-space and file-descriptor bounds, and what happens at the limit?
- Is the work directory ever reused for different inputs, and who refuses that?
- Are numbers kept in a type that is exact at the target size (awk doubles, shell integers)?
- What does the pipeline do with the one malformed record in a billion, and who is told?

### Why these stages: the cost model

A pipeline over N bytes has three costs that do not matter at 10 MB: memory, scratch disk, and the price of a rerun.
Memory is controlled by choosing algorithms whose state is independent of N.
`awk` is O(1) on sorted input because equal keys are adjacent (the group stage keeps one key and two sums), while a hash-set dedupe such as `!seen[$1]++` needs one entry per distinct id and is the usual way a 40 GB job dies at 3 a.m.
The lab test uses exactly that one-liner as an oracle on 3,500 records, because it is the obviously correct algorithm that the pipeline must agree with and must not imitate.
Sorting is external: GNU `sort` fills a buffer, sorts it, writes a run to a temporary file, and merges at most 16 runs per pass (`NMERGE_DEFAULT` in `coreutils master src/sort.c`, as of 2026-11), so the passes over the data are 1 plus the ceiling of log base 16 of the run count (derivation in [[External-Merge-Sort]]).
Scratch disk is therefore roughly the data, again, per sort in flight: the lab keeps the shard files until a shard's `done` marker exists, so the worst case is about N for the shards plus, for each of the J concurrent workers, two shard-sized files (the sorted copy and the grouped copy), which is N + 2JN/S in total (derived from the code, not measured here).
A rerun is made cheap by making every stage boundary a file plus a marker, which is also what lets each stage's exit status be read directly instead of through a pipe.

The shard-by-id, group-by-key split is the one design decision worth defending.
Deduplication needs all copies of an id together, so the partition key must be the id.
Aggregation needs all rows of a (day, user) together, which a shard by id does not give, so each shard aggregates its own rows into a partial group and the reduce stage adds partials of equal key.
Adam Drake's 2014 write-up calls the same shape "conceptually very similar to what the MapReduce implementation would be" (its `find | xargs -P4 awk | awk` on 3.46 GB, as of 2014-01-18).
The reduce stage's input is bounded by S times the number of distinct keys: in the lab's 3.1 million record run that is 4 partial files of at most 185 rows.

### Stage 1: scan

One awk runs per input file (`gp_scan_awk` in the lab), reading plain files by redirection and `.gz` files through `gzip -dc`.
For every record it checks the field count, then each field against an anchored regex, using only bracket expressions so any POSIX awk parses it (interval expressions such as `{4}` are avoided).
A malformed record becomes one line in `rej.I` with the input name, the record number within that input, a reason (`fields`, `id`, `day`, `user`, `bytes`) and the original text, so a reject can be found in the source without a second pass.
A valid record goes to `s.K.I`, where K is a hash of the id modulo the shard count S.

The hash is `h = (33 * h + c) mod 1000003` over the id's bytes, starting at 5381.
Every intermediate value is below 33 * 1000003 + 127, about 3.3e7, so the arithmetic is exact in awk's floating-point numbers on every implementation.
The byte value comes from a table built with `sprintf("%c", c)` for 32 to 126, which is why ids are restricted to printable ASCII.
It must be a pure function of the id: awk's `rand()`, a PID or a per-process seed would put the same id in different shards across runs and silently disable deduplication.
On 3,100,000 sequential ids it split the data 775,042 / 775,002 / 774,960 / 774,996 for S = 4 (measured here with gawk 5.4.2 on 2026-11-29), so sequential keys do not skew it.

Two awk details decide whether the stage is correct.
First, the shard file name is precomputed into an array and used as `print > fname[k]`, never `print > work "/s." k`: concatenation is "represented by adjacent expressions rather than an explicit operator", and POSIX warns that "it is often necessary to use parentheses to enforce the proper evaluation precedence" (POSIX.1-2024 XCU awk, APPLICATION USAGE), so the target is kept a single expression.
Implementations do disagree on the unparenthesized form: `print > w "/s." 1` is a syntax error in the one true awk (macOS 20200816 and the 2025-01-16 release), while gawk 5.2.1 and 5.4.2, mawk 1.3.4 and BusyBox 1.37.0 awk treat the whole concatenation as the file name (measured in the shell matrix images and on macOS, 2026-11-29).
Second, awk keeps every file it has opened until `close`, and the limit on open files is "implementation-defined" (POSIX.1-2024 XCU awk, `close`), so the lab caps S at 64 and each awk holds S + 1 output files.
An input that does not end in a newline is handled because awk is given each input separately: `cat a b` of two such files would glue the last record of `a` to the first of `b` into one malformed record, and the lab has a test for it.
POSIX `sort` adds the missing newline to an incomplete last line (POSIX.1-2024 XCU sort, INPUT FILES), and `split -l` includes the partial line in the last piece (XCU split), but `wc -l` "write[s] ... the number of newline characters" (XCU wc), so a count taken with `wc -l` is one short on such a file.
The lab therefore counts records with awk's `NR`, never with `wc -l`.

For `.gz` input the reader's status is the problem.
In `gzip -dc <f | awk ...` the pipeline's status is awk's, and POSIX says that without `pipefail` it is "the exit status of the last (rightmost) command" (POSIX.1-2024 XCU 2.9.2).
The lab writes the reader as `{ gzip -dc <f || : >reader.failed; } | awk ...` and tests for the marker file after the pipeline, which needs no `pipefail`.
That matters because `pipefail` exists in POSIX only since Issue 8 (XCU 2.15, `set -o pipefail`, Austin Group defect 789) and support differs even between builds of one shell: the Homebrew dash 0.5.13.5 on this host accepts `set -o pipefail`, so the matrix feature-detects it instead of assuming (see [[pipefail-and-PIPESTATUS]]).
On this host a gzip file cut at half its length made `gzip -dc` print "unexpected end of file" and exit 1, and it delivered 0 of the 3,000 records before failing (Apple gzip 487.60.2, measured here), so the damage is invisible to `wc -l | echo $?` and only the marker catches it.
GNU gzip 1.13 on Debian 13 behaves differently on the same kind of cut (3,000 lines, file cut at half): it delivered a prefix of 1,481 lines, then printed "unexpected end of file" and exited 1 (measured in the shell matrix image, 2026-11-29), so the lab asserts only that fewer than all lines arrive.

### Stage 2: one worker per shard

A worker (`gp_shard_worker`) runs five steps, each writing a file and checking its tool's status directly.

1. `sort -o sorted.K s.K.1 ... s.K.n` sorts whole lines.
   Repeats of one line, and all lines of one id, are now adjacent: the id is the first field, its characters are `-`, `0-9`, `A-Z`, `_`, `a-z`, all above TAB (0x09), so in byte order `a<TAB>...` sorts before `a-1<TAB>...` and the lines of any one id form a contiguous run.
2. A filter awk reads `sorted.K` once, keeping a line unless it equals the previous line (a duplicate) or its id equals the previous id (a conflict).
   It writes `kept.K`, `conflicts.K`, and counts `read`, `duplicates`, `conflicts`, `kept` and `kept_bytes`.
   The worker then compares `read` with the number of records the scan stage wrote to that shard, which catches a short write, a lost sort run or a full disk between the two stages.
3. `sort -t TAB -k2,2 -k3,3 -o grouped.K kept.K` orders by (day, user).
4. A group awk folds each run of equal (day, user) into one row and counts `group_count` and `group_bytes`, which the worker compares with `kept` and `kept_bytes`: this is an independent tally of the same quantity, so a grouping bug or a mis-ordered sort shows up as exit 3.
5. The worker renames `ptmp.K` to `p.K`, then writes `done.K` (statistics, via a temporary name and `mv`) last.
   Only the existence of `done.K` means the shard is finished.

The comparison in step 2 is the most expensive bug the lab removed from its first draft.
awk compares two values numerically when both are "numeric strings", and field values are numeric strings when they look like numbers (POSIX.1-2024 XCU awk, Expressions in Awk), so `$1 == prev` is true for the ids `1e3` and `1000`, and for `007` and `7`.
A pipeline written that way merges distinct events and passes every test whose ids are `e00000001`.
The fix, also from the specification, is to force a string by concatenating the null string: `($1 "") == prev` (lab test 4 checks the language rule under every installed awk, and tests 3 and 6 check that the pipeline keeps the four numeric-looking ids apart).

Workers run J at a time with plain `&` and a bare `wait` after each batch, because `wait` with no operands is the only form every shell supports, and because the loop reads success from the marker files rather than from `wait`'s status (the shell matrix shows that a bare `wait` makes bash and yash forget job statuses, while dash, BusyBox ash, ksh93 and zsh keep them).
The cost is that a batch waits for its slowest shard, so S should exceed J, and a real deployment would use `xargs -P` (not in POSIX: the fetched POSIX xargs page lists no `-P`; BusyBox builds it behind `FEATURE_XARGS_SUPPORT_PARALLEL`, default `y` in `busybox master findutils/xargs.c`) or `wait -n` in bash 4.3+ (see [[Bounded-Job-Pools]], [[xargs-P]]).

### What `sort` does with the lab's data

`gp_sort` passes `-S $GP_SORT_BUFFER` when set and always relies on `TMPDIR`, which is what POSIX.1-2024 `sort` documents ("a pathname that shall override the default directory for temporary files"); `-S` and `-T` are not in POSIX.
GNU `sort` reads `TMPDIR` in `main` and falls back to `DEFAULT_TMPDIR`, "/tmp" (`coreutils master src/sort.c`); its manual states that `-T` overrides `TMPDIR` and that repeated `-T` spreads temporary files over several directories (`coreutils master doc/coreutils.texi`, sort invocation).
FreeBSD's `set_tmpdir()` in `usr.bin/sort/sort.c` does the same with `getenv("TMPDIR")`.
Each run file is created by `create_temp_file()` (reached from `create_temp()` through `maybe_create_temp()`) with `mkostemp (file, O_CLOEXEC)`, and a signal handler (`sighandler`) calls `cleanup()` and re-raises, so a `SIGKILL`ed sort leaves its `sortXXXXXX` files behind (consequence of the handler design in `src/sort.c`, not tested here).
The lab points `TMPDIR` into the work directory, which turns that leak into something the final `rm -rf` of the work directory collects.
BusyBox is different in kind: its `sort.c` accepts `-m`, `-S` and `-T` in its option string (`nghMVucszbrdfimS:T:o:k:*t:`) and documents them as "Ignored for GNU compatibility" only in commented-out usage lines, so the built `--help` does not list them (`busybox master coreutils/sort.c`; BusyBox 1.37.0 `sort -m -S 64K -T /tmp` exits 0, measured in the Alpine matrix image), and it reads the whole input into memory, and a pipeline built on it needs the shard count raised until each shard fits (see [[External-Merge-Sort]] and [[sort-Keys-and-Stability]] for the userland comparison).

### Stage 3: reduce

`sort -m` merges the S partial files.
POSIX says of `-m` only that "the input file shall be assumed to be already sorted" (XCU sort), so it never checks, and the partials must have been produced under the same keys and the same locale as the merge, or the result is silently wrong.
That is why `gp_sort` is the only function that calls `sort` and why the script sets `LC_ALL=C` once at the top: the GNU manual gives the same advice for `join`, "to avoid any locale-related issues, it is recommended to use the C locale for both commands" (`coreutils master doc/coreutils.texi`, join invocation).
The reduce awk sums equal (day, user) keys into `daily_user.tsv` and, because input is sorted by day, accumulates `daily.tsv` in the same pass.
It also records `in_range`: awk's arithmetic is floating-point (POSIX.1-2024 XCU awk), which is exact for integers up to 2^53, 9,007,199,254,740,992, so the script exits 3 rather than print a total it cannot represent exactly.

Counts and sums are printed with `%.0f`, never `%d`, and shell arithmetic is not used on counts: POSIX requires only "signed long integer arithmetic" in the shell (XCU 2.6.4), which may be 32 bits, so every comparison of a count goes through awk.
The accounting test feeds two records of 3,000,000,000 bytes and expects a total of 6,000,000,129, which a 32-bit step anywhere would break.

### Publication, resume, and the lock

The result directory `OUTDIR.work/result` is complete, with the MANIFEST (counts plus `cksum` of each file) written last, before it is moved to `OUTDIR` by one `mv`.
POSIX specifies that `mv` "shall perform actions equivalent to the rename() function" for a same-file-system move (XCU mv), and the rationale for `rename()` records that the specification "requires that the action of the function be atomic" (XSH rename, RATIONALE).
So an observer sees `OUTDIR` with all of its files or no `OUTDIR`; the script refuses to run if `OUTDIR` already exists, because `mv dir existing_dir` would move the new directory inside the old one.
The sibling note [[Atomic-Writes]] covers the same pattern for single files.

Resume is "crash-only": the script installs no cleanup trap, and every state is a file that is either absent or complete.
A job record (`job`: format, S, and the size and path of every input) is written on the first run and compared byte for byte on every later run; a mismatch exits 1 and keeps the work directory, rather than mixing shards from two jobs.
The record uses the path as typed, so the same file named relatively and then absolutely counts as a different job (observed here while timing a resume), and it uses the size, not a content hash, so an in-place edit that preserves the size goes unnoticed; stronger fingerprints cost a full read (`cksum` of every input) or non-portable `stat` fields.
A lock directory `OUTDIR.lock` holding the PID (created with `mkdir`, which fails if it exists) stops two runs from sharing one work directory.
If the holder's PID no longer answers `kill -0` (an XSI `-signal_number` form, with 0 listed in POSIX.1-2024 XCU kill) the lock is taken over, which has the usual PID-reuse hole and treats a live process owned by another user as dead (`kill -0` fails with a permission error), so this lock is for one user's batch jobs; see [[Locking-and-Stale-Locks]] and [[flock]].

### Verify

`gigapipe.sh verify OUTDIR` does not trust the MANIFEST's numbers: it recomputes the row, count and byte sums from `daily_user.tsv` and `daily.tsv`, recounts the lines of `rejected.tsv` and `conflicts.tsv`, recomputes each file's `cksum`, and re-checks I1 and I2 on the recorded counts.
`cksum` is the POSIX CRC defined by the generator polynomial in the specification and prints `crc size` for stdin (POSIX.1-2024 XCU cksum); the CRC of an empty file is 4294967295, which the lab output shows for the empty `rejected.tsv` of a clean run (measured here).
A CRC detects accidental damage, not tampering; [[Checksums-and-Integrity]] covers when to sign instead.
The tamper test forges both failure modes: an appended row (checksum and sums disagree) and an edited MANIFEST (the sums disagree with it), so `verify` is shown to recount, not merely to compare checksums.

### Where the time goes

The cost model above says nothing about which stage is slow, so the lab was timed.
On a 95.8 MB, 3.1 million record input the run took 27.9 seconds, of which the scan took about 15 seconds under the system `awk` (one-true-awk 20200816) and about 10 seconds under gawk 5.4.2, and the four shard workers took about 5 and 3 seconds (details in the next section).
That is a rate of about 3.4 MB/s end to end, against the 270 to 272 MB/s Drake measured for `cat` and for `mawk` on 3.46 GB (as of 2014-01-18), because the scan runs an interpreter loop per byte of id (the hash) and a regex per field, and the pipeline then sorts everything it keeps.
The stage is CPU-bound, so [[IO-Bound-versus-CPU-Bound-Stages]] applies: adding disks does nothing, and the options are a cheaper partition function (hash only a prefix, or shard by `substr` of the id), a faster awk (mawk where installed), parallel scans over byte ranges aligned to newlines, or a compiled scan step.
Choosing among them takes a profile of your data, not of this lab's; the structure around the scan stays the same, which is the point of making stages files.

## Numbers and limits

| Quantity | Value | Source or how produced |
|----------|-------|------------------------|
| Linux default pipe capacity | 65,536 bytes (16 pages of 4096) | pipe(7) on man7.org, "Since Linux 2.6.11" (as of 2026-11) |
| Linux `PIPE_BUF` | 4096 bytes | pipe(7) |
| POSIX minimum `PIPE_BUF` | 512 bytes (`_POSIX_PIPE_BUF`) | POSIX.1-2024 XBD limits.h |
| GNU sort merge fan-in | 16 (`NMERGE_DEFAULT`) | `coreutils master src/sort.c` (as of 2026-11) |
| GNU sort default threads | at most 8 (`DEFAULT_MAX_THREADS`) | `src/sort.c`; manual: "limited to 8" |
| GNU sort default temporary directory | `/tmp` unless `TMPDIR` or `-T` | `src/sort.c` `DEFAULT_TMPDIR`; `coreutils.texi` |
| gzip member size field | uncompressed size modulo 2^32 (`ISIZE`) | RFC 1952, section 2.3.1 |
| Exact integer range of awk doubles | up to 2^53 = 9,007,199,254,740,992 | derived from IEEE 754 double; POSIX XCU awk requires only floating-point semantics; the lab guards it (`in_range`) |
| Shell integer width required by POSIX | signed long | POSIX.1-2024 XCU 2.6.4 |
| Hash modulus and bound | 1,000,003; intermediate values below about 3.3e7 | this lab, `gp_scan_awk` |
| Shard cap and per-awk open files | S up to 64, S + 1 files per scan awk | this lab; POSIX leaves awk's limit implementation-defined |
| Input size, lab run | 95,755,683 bytes, 3,100,000 records (3,000,000 unique plus 100,000 repeated) | measured here, 2026-11-29 |
| Whole run, lab run | 27.87 s real, 22.33 s user, 18.21 s system | `/usr/bin/time -l`, S = 4, J = 4, bash 3.2.57 as `sh`, macOS 27.3 arm64, one run |
| Peak resident set of the largest process | 181,092,352 bytes | same run, `maximum resident set size` |
| Scan stage, one-true-awk 20200816 | about 15 s (about 6.4 MB/s) | file mtimes, whole-second resolution, one run, same host |
| Scan stage, gawk 5.4.2 | about 10 s (about 9.6 MB/s) | same method |
| Four shard workers, one-true-awk then gawk | about 5 s and about 3 s | same method |
| Shard sizes for S = 4 on ids `e00000001` to `e03100000` | 775,042 / 775,002 / 774,960 / 774,996 | measured with gawk 5.4.2 |
| `cksum` of an empty file | `4294967295 0` | measured here; follows from POSIX XCU cksum |
| Truncated gzip at 50% (Apple gzip 487.60.2) | exit 1, "unexpected end of file", 0 lines delivered | measured here |
| Drake, 3.46 GB of chess PGN, `cat` only | 13 s (272 MB/s) | Drake 2014-01-18 |
| Drake, `find`, `xargs -P4 mawk`, then `mawk` | 12 s (about 270 MB/s) | Drake 2014-01-18 |
| Drake, Hadoop on 1.75 GB, 7 `c1.medium` nodes | about 26 minutes (1.14 MB/s) | Drake 2014-01-18, quoting the original Hayden post |
| Disk, worst case | about N + 2JN/S bytes | derived from the code, not measured |

Past real-world limits, from release notes: coreutils 6.6 (2006-11-22) fixed "sort would fail to handle very large input (around 40GB) on systems with a mkstemp function that returns a file descriptor limited to 32-bit offsets", and coreutils 8.18 (2012-08-12) made `sort` allocate no more than 75% of physical memory by default (`coreutils master NEWS`).

## Portability

The script uses only POSIX shell features: `getopts`, `case`, functions with `set --` for lists, `$(...)`, `read -r`, `unset IFS`, `kill -0`, `mkdir` as the lock, a bare `wait`, and no arrays, `local`, double-bracket tests, dollar-quote strings, process substitution, or glob patterns on file names.
Everything below that could differ between shells is avoided on purpose; the lab status column says what was actually run.

| Shell | Fact that shaped the script | Lab status |
|-------|----------------------------|------------|
| POSIX sh | `set -o pipefail` only in Issue 8, so no stage depends on it; shell arithmetic only signed long, so counts go through awk | design; nothing to run |
| macOS bash 3.2.57 (`/bin/sh`, POSIX mode) | bash and yash forget job statuses after a bare `wait` (matrix), so the script reads marker files | 17 of 17 tests pass here, 2026-11-29 (one test was fixed and rerun alone, see Worked example) |
| current bash | same code path | not run as the script shell in this job; the bats file itself runs under bash 5.3.15 |
| zsh native | does not split unquoted expansions (matrix), so the script has none; an unmatched glob is a fatal error (`zsh:1: no matches found`, measured here), so the script has no glob on file names | matrix run pending |
| zsh with `--emulate sh` | splits, but the script does not depend on it | matrix run pending |
| dash | `pipefail` support differs by build (0.5.13.5 on this host accepts `set -o pipefail`, measured), which the marker-file design does not need | matrix run pending |
| ksh93 (u+m 1.0.10, macOS u+ 2012) | signal statuses are 256 + N (matrix), but the script never reads them | matrix run pending |
| mksh | counts go through awk, so the width of its `$((...))` does not matter; Alpine's mksh has a `cat` builtin (matrix), which behaves the same here | matrix run pending |
| yash | bare `wait` forgets statuses, so markers; `<(...)` is not process substitution, not used | matrix run pending |
| posh 0.14.1 | inherits `IFS` from the environment (so the script runs `unset IFS` first); does not treat `export` as a declaration utility (so `TMPDIR=...; export TMPDIR` is two commands); aborts on an empty `"$@"` under `set -u` (the script never uses `set -u`) | matrix run pending |
| BusyBox ash | invalid environment names may survive import, irrelevant here | matrix run pending |

The shell facts in the table are the matrix's earlier measurements, not new claims of this note.

The utilities matter more than the shell for this project.

| Utility | GNU | BSD and macOS | BusyBox | Evidence |
|---------|-----|---------------|---------|----------|
| `sort` spills to disk | yes, runs in `TMPDIR` or `/tmp` | yes (see [[External-Merge-Sort]]) | no, in memory, `-m -S -T` ignored | `src/sort.c`; FreeBSD `sort.c` `set_tmpdir`; BusyBox `sort.c` option string and commented-out usage lines |
| `sort -S 64K` accepted | yes | yes, macOS `sort` 2.3-Apple (201) | accepted and ignored (1.37.0 exits 0, measured in the Alpine image) | lab test 5 passes on macOS with `-S 64K`; BusyBox `sort.c` |
| `sort` honours `TMPDIR` | yes | FreeBSD yes | ignored | `src/sort.c`; FreeBSD `sort.c`; BusyBox `sort.c` |
| `xargs -P` | yes | yes | yes if built (`FEATURE_XARGS_SUPPORT_PARALLEL`, default `y`) | BusyBox `xargs.c`; absent from POSIX xargs page |
| `split -n l/N`, `split -d` | GNU extensions (both in the coreutils manual) | macOS `split` has `-d` and `-n N` but rejects `-n l/2` ("number of chunks is invalid") | BusyBox 1.37.0 has neither (only `-b`, `-l`, `-a`) | POSIX split lists only `-a`, `-b`, `-l`; `coreutils.texi`; measured on macOS and in the Alpine image, 2026-11-29 |
| `cksum` default algorithm | POSIX CRC (coreutils 9.7) | POSIX CRC on macOS | POSIX CRC (BusyBox 1.37.0) | all three print `4294967295 0` for empty input and `1219131554 3` for `abc` (measured on macOS and in the Debian and Alpine images, 2026-11-29); POSIX XCU cksum |
| awk implementations | gawk, mawk | one-true-awk 20200816 on macOS | BusyBox awk | lab test 6 loops over every installed awk; here `awk` and gawk 5.4.2 passed, mawk, original-awk and BusyBox awk are for the matrix |
| `gzip -dc` on a truncated file | GNU gzip 1.13: exit 1 after a partial prefix (1,481 of 3,000 lines) | Apple gzip 487.60.2: exit 1, no partial output | not measured | measured on macOS and in the Debian image, 2026-11-29 |
| uutils | not examined in this job | n/a | n/a | see [[Four-Userlands-GNU-BSD-BusyBox-uutils]] |

## Worked example

The lab is [lab](../labs/26-project-multi-gigabyte-pipeline/): `gigapipe.sh`, the generator `mkdata.sh`, and `gigapipe.bats`.
The excerpts below are simplified excerpts of the lab's code (the gate reformats the lab files, so layout can differ).

The scan stage, the heart of stage 1 (simplified excerpt):

```sh
gp_scan_awk() {
  GP_WORK=$work GP_SHARDS=$shards GP_IDX=$1 GP_NAME=$2 awk '
    BEGIN {
      FS = OFS = "\t"
      for (c = 32; c < 127; c++) ord[sprintf("%c", c)] = c
      for (k = 0; k < shards; k++) fname[k] = work "/s." k "." idx
    }
    {
      total++
      if (NF != 4) { bad("fields"); next }
      if ($1 !~ /^[A-Za-z0-9_-]+$/) { bad("id"); next }
      # ... day, user and bytes checks, then the hash of the id:
      h = 5381
      n = length($1)
      for (j = 1; j <= n; j++) h = (h * 33 + ord[substr($1, j, 1)]) % 1000003
      k = h % shards
      cnt[k]++
      print > fname[k]
      valid++
    }'
}
```

The gzip reader with a status that survives (simplified excerpt):

```sh
case $scan_f in
  *.gz) { gzip -dc <"$scan_f" || : >"$work/reader.failed.$scan_i"; } | gp_scan_awk "$scan_i" "$scan_f" ;;
  *) gp_scan_awk "$scan_i" "$scan_f" <"$scan_f" ;;
esac || gp_die 2 "scan failed on $scan_f"
[ ! -e "$work/reader.failed.$scan_i" ] || gp_die 2 "cannot decompress $scan_f (truncated or corrupt)"
```

The duplicate and conflict filter (simplified excerpt); the `""` is the string forcing that keeps `1e3` and `1000` apart:

```awk
{
  nread++
  line = $0 ""
  id = $1 ""
  if (nread > 1 && line == prevline) ndup++
  else if (nread > 1 && id == previd) { nconf++; print > conf }
  else { nkept++; kbytes += $4; print > kept }
  prevline = line
  previd = id
}
```

A real run on the accounting test's input (14 lines: one exact duplicate, one conflicting id, three malformed lines including a CRLF line, ids `007`, `7`, `1e3`, `1000`, two 3,000,000,000 byte records, and no newline after the last record), captured on 2026-11-29 with `gigapipe.sh run -s 3 -j 2 -r 10 -o out in.tsv`:

```text
gigapipe: scan 1/1 in.tsv
gigapipe: shard 0 done
gigapipe: shard 1 done
gigapipe: shard 2 done
format=gigapipe-1
inputs=1
records_in=14
rejected=3
valid=11
duplicates=1
conflicts=1
kept=9
bytes=6000000129
user_days=5
days=3
cksum.daily_user.tsv=1567884410 113
cksum.daily.tsv=553408399 61
cksum.rejected.tsv=3663731259 114
cksum.conflicts.tsv=4263803097 22
```

The order of the three `shard N done` lines varies from run to run because the workers race; the test does not depend on it.
`daily_user.tsv` of that run (byte order puts `Bob` before `alice`; the four numeric-looking ids stay four records, so `zed` has count 4):

```text
2026-11-01	Bob	2	6000000000
2026-11-01	alice	1	100
2026-11-02	alice	1	5
2026-11-02	zed	4	15
2026-11-04	carol	1	9
```

`rejected.tsv` records `11:fields`, `12:day`, `13:bytes`, and `conflicts.tsv` holds `c4	2026-11-03	alice	7`.
`gigapipe.sh verify out` printed `gigapipe: verified out` and exited 0.

The suite, run with `bats --tap gigapipe.bats` under the default `sh` (bash 3.2.57 in POSIX mode) on this host:

```text
1..17
ok 1 mkdata prints the same deterministic records under every awk
ok 2 accounting: every input record lands in exactly one class and the output is exact
ok 3 ids that look numeric stay distinct: 007 and 7, 1e3 and 1000 are four records
ok 4 awk compares numeric-looking strings as numbers unless one side is forced to a string
ok 5 the result does not depend on shard count, job count, or sort buffer, and matches an in-memory oracle
ok 6 the same input gives the same output under every installed awk
ok 7 a plain file without a final newline does not glue to the next input, and .gz inputs are read
ok 8 a truncated gzip input fails the run, although the plain pipeline reports success
ok 9 too many rejects stop the run before the expensive stages, and a looser limit resumes from the scan
ok 10 a failed shard leaves no output, finished shards are kept, and a rerun does only the missing work
ok 11 a work directory is never reused for different inputs or a different shard count
ok 12 a live lock refuses a second run; a dead pid's lock is taken over; a finished run leaves none
ok 13 an existing output directory is refused and left untouched
ok 14 verify recounts the data, so a forged checksum or an edited MANIFEST is still caught
ok 15 a foreign locale cannot change the order: the script pins LC_ALL=C
ok 16 names with spaces and a leading dash work, with -- ending the options
ok 17 usage errors exit 1 and create nothing
```

Honest history of that run: the first full run passed 16 of 17; test 8 had asserted that a truncated gzip delivers a non-empty prefix, which Apple gzip does not, so the assertion was relaxed to "fewer than all 3,000 lines" and the test was rerun alone, then the suite was run once more in full after a ShellCheck cleanup of the test code.
Only the system `sh` (bash 3.2.57) and the two awks on this host (`awk` and gawk 5.4.2) were exercised; the other shells and awks are for the integrator's matrix.

## Pitfalls

> [!warning] The pipeline status hides the failure
> Trigger: `gzip -dc big.gz | awk ... > out; echo $?` with a truncated or corrupt input, or any failed stage left of the last pipe.
> Symptom: status 0, a plausible but short output, and a green job; POSIX gives a pipeline "the exit status of the last (rightmost) command" unless `pipefail` is on, and the shell must wait only for the last command and "may also wait for all commands" (POSIX.1-2024 XCU 2.9.2).
> Fix: write each stage to a file and check its status, or capture the left side's status through a marker file as the lab does, or use `set -o pipefail` where every target shell has it (POSIX only since Issue 8); lab test 8.

> [!warning] awk compares numeric-looking ids as numbers
> Trigger: `$1 == prev` comparisons where ids can look like numbers (`007` and `7`, `1e3` and `1000`).
> Symptom: distinct events merged, counts too low, no error; POSIX makes field values numeric strings and compares numerically when both sides are numeric strings (XCU awk, Expressions in Awk), and says to force a string "by concatenating the null string".
> Fix: compare `($1 "") == (prev "")`; lab tests 3 and 4.

> [!warning] `wc -l` is not a record count
> Trigger: counting records with `wc -l`, or concatenating files with `cat` when the first lacks a final newline.
> Symptom: the count is one short per such file, or the last record of one file is glued to the first of the next and rejected as malformed; POSIX `wc -l` counts newline characters (XCU wc), while `sort` and `split` complete or include the partial line (XCU sort, split).
> Fix: count with awk `NR`, read each input separately; lab test 7.

> [!warning] Two locales in one pipeline
> Trigger: sorting runs under one `LC_ALL` and merging, joining or comparing under another, or an interactive `en_US.UTF-8` in a script that assumes byte order.
> Symptom: `sort -m` and `join` produce output that looks sorted and is wrong, with no diagnostic, because `-m` "assume[s]" sorted input (XCU sort) and the collating sequence is the locale's; the GNU manual recommends the C locale for both sides of `join` (`coreutils.texi`).
> Fix: `LC_ALL=C; export LC_ALL` once at the top of the script, and a test with a foreign locale exported (lab test 15, `Bob` before `alice`).

> [!warning] The temporary directory is the small one
> Trigger: a multi-gigabyte `sort` with the default temporary directory, commonly `/tmp` on a small or memory-backed file system (GNU `DEFAULT_TMPDIR` is "/tmp" in `src/sort.c`).
> Symptom: `sort` fails with a write error part-way, or the machine runs out of RAM-backed storage; a `SIGKILL`ed `sort` leaves its `sortXXXXXX` runs behind.
> Fix: set `TMPDIR` (POSIX) or `-T` (GNU, FreeBSD) to a large private directory, ideally the work directory; check `sort`'s status; see [[Temporary-File-Attacks]] for the privacy side.

> [!warning] BusyBox `sort` does not spill
> Trigger: an Alpine container or a BusyBox-only image running a pipeline tuned on GNU `sort -S 1G -T /big`.
> Symptom: the whole input is read into memory and the process is killed by the OOM killer; `-m`, `-S` and `-T` are accepted and ignored, as commented-out usage lines in BusyBox `coreutils/sort.c` say ("Ignored for GNU compatibility"), so the built `--help` does not even warn about it.
> Fix: install GNU coreutils in the image, or raise the shard count until each shard fits, and measure the peak RSS of the largest stage.

> [!warning] Batch-synchronous workers wait for the slowest shard
> Trigger: `&` in batches of J followed by `wait`, with skewed shards or one slow disk.
> Symptom: J - 1 idle workers while one shard finishes; wall time follows the maximum shard, not the mean.
> Fix: more shards than jobs, a hash that spreads the key (the lab's split of 3.1 million ids was within 0.01% across 4 shards), and for production `xargs -P` or `wait -n`; see [[Bounded-Job-Pools]].

> [!warning] A resume fingerprint that is too weak or too strict
> Trigger: rerunning with the same file given by a relative path and then by an absolute one, or editing an input in place without changing its size.
> Symptom: in the first case the script refuses ("belongs to a different job") although the data is the same, which was observed here; in the second the stale shards are reused and the output describes the old data.
> Fix: canonicalize paths before recording them, and when stale reuse is unacceptable add a content hash of each input (one extra full read) or `stat` fields where the platform has them.

> [!warning] A size field you cannot trust
> Trigger: using the gzip trailer to size or pre-allocate for an input over 4 GiB, or to check that decompression produced the expected number of bytes.
> Symptom: the size is wrong modulo 2^32; RFC 1952 defines `ISIZE` as "the size of the original (uncompressed) input data modulo 2^32".
> Fix: count what you decompress (the lab counts records and bytes itself) and compare with a count carried alongside the data.

> [!warning] Hash-order output
> Trigger: `for (k in arr) print k, arr[k]` as the output stage of an awk aggregation.
> Symptom: output order changes between awks and between runs; POSIX says the loop assigns indexes "in an unspecified order" (XCU awk).
> Fix: sort explicitly, or aggregate over sorted input as the lab does; the lab's in-memory oracle pipes its hash-order output through `sort` for the same reason.

## Security and robustness

- Data is never code: record fields reach awk as data and shell variables only inside double quotes, and no field is passed to `eval` or `sh -c`.
  Paths from the command line are passed with `<` redirections or after `--`, and a relative `OUTDIR` is prefixed `./`, so names starting with `-` cannot become options (lab test 16; see [[Argument-Injection-and-Double-Dash]] and [[Hostile-Filenames]]).
- Hostile inputs: a decompression bomb makes `gzip -dc` write far more than the file size suggests, and `ISIZE` cannot bound it (RFC 1952).
  Bound the damage with a file-size limit on the process (`ulimit -f`, in 512-byte units in POSIX.1-2024 XCU ulimit) and by keeping the work directory on a file system with a quota; see [[Resource-Limits-and-ulimit]].
- `rejected.tsv` and `conflicts.tsv` contain raw input lines: treat them as sensitive if the input is, give the output directory a restrictive `umask`, and never `cat` a reject file to a terminal without filtering control characters ([[Terminal-Escape-Injection]]).
- The work directory is `OUTDIR.work`, created with `mkdir -p` beside the output: if `OUTDIR` lives in a directory other users can write, use a private parent or `mktemp -d` ([[mktemp]], [[Temporary-File-Attacks]]).
  Both `rm -rf` calls in the script act below `OUTDIR.work`: one clears a stale `result` directory, and the final one removes the work directory itself, only after publication and only if `OUTDIR.work/job` exists, the marker that the script created that directory ([[Safe-rm-and-Destructive-Operations]]).
- Disk full and short writes: a failed `sort` is caught by its status, and a short awk write is caught by the per-shard record count comparison, but the lab does not inject `ENOSPC`, so that path is by inspection, not by test.
- Termination: killing the script does not kill its `&` workers, so an orphaned worker can still be writing `ptmp.K` and `p.K` when a new run takes over the stale lock, and the lock does not cover it; this is a known gap of the lab, closed in production by killing the whole process group or running under a supervisor (see [[Signal-Propagation-to-Children]] and [[Graceful-Shutdown]]).
  The rename-then-marker order only guarantees that a marker is never written for a half-written partial by a single worker.
- Exit statuses are a contract: 2 means "rerun the same command", 3 means "do not trust the data", 4 means "fix the input"; see [[Exit-Code-Contracts]].

## The principal's view

The decision is not "shell or not shell" but "what is the cheapest design whose failures I can see".
For a one-off over a few gigabytes that fits in memory, one awk with a hash table and a final checksum is the right answer: Drake reports a single machine at about 270 MB/s against a 7-node Hadoop cluster at 1.14 MB/s on the same task (as of 2014-01-18), and the machinery of this note is wasted there.
The moment the job is recurring, larger than memory, or feeds money or compliance, the failure cost dominates and three properties pay for themselves: stage boundaries that are files (restartable and independently checked), an accounting identity recomputed by a separate step, and a single atomic commit.
Those properties are not shell features; they are what a Spark job, a database load or a Beam pipeline gives you by construction, and the honest comparison is the operating cost of owning them yourself.

Trade-offs to name in a review:

- Files between stages cost disk and a second read, and buy restartability and exact error attribution; pipes between stages are faster and make the first failure unrecoverable.
- Hash sharding buys parallelism and bounds each sort, at the price of an awk-speed scan and a partition function that must never change between a run and its resume.
- Pinning `LC_ALL=C` buys speed and determinism and gives up locale-aware order, which matters for any output a human reads as sorted names.
- Awk doubles buy simplicity and are exact only to 2^53; a ledger-grade total needs integer or decimal arithmetic in another tool.

Use a different tool when:

- The scan stage is the bottleneck on your data (this lab: 6 to 10 MB/s) and parsing is non-trivial: move the scan to a compiled program and keep the shell for orchestration ([[When-to-Stop-Writing-Shell]], [[Shell-versus-Python-versus-Compiled-Benchmarks]]).
- You need joins, late data or point queries: load it into a columnar or SQL engine.
- The data does not fit one machine's disk or its nightly window: use a distributed engine; the shuffle in this note is its single-machine shadow.
- Exactness above 2^53 or decimal currency is required.

The next project, [[Project-Upstream-Contribution]], applies the same evidence discipline to a change you do not own.

## Interview questions

> [!question] L5: Why does `gzip -dc input.gz | awk -f summarize.awk > out.tsv && echo done` print `done` when `input.gz` was cut off mid-transfer, and how do you fix it?
>
> > [!success]- Answer
> > The status of a pipeline is the status of its last command unless `pipefail` is set, so awk's 0 hides `gzip`'s failure (POSIX.1-2024 XCU 2.9.2).
> > `set -o pipefail` is in POSIX only since Issue 8, so portable scripts cannot rely on it.
> > Write `gzip -dc` to a file or use a marker file set by `gzip -dc <f || : >failed` on the left side, then test it after the pipeline.
> > Publish the output by renaming a temporary file only after every check passed.
> >
> > Follow-up: Why does `wc -l | echo $?` not help even in bash?

> [!question] L5: Why does the script export `LC_ALL=C` instead of trusting the caller's locale?
>
> > [!success]- Answer
> > `sort` orders by the current locale's collating sequence (POSIX.1-2024 XCU sort), so the same data sorts differently under `en_US.UTF-8` and `C`.
> > `sort -m` and any adjacency-based dedupe assume all runs were produced by the same ordering and never check it.
> > Byte order is also faster and independent of which locales the machine has installed.
> > The cost is that human-facing names sort with uppercase before lowercase.
> >
> > Follow-up: Where would you still want a locale-aware sort, and how do you keep it out of the merge?

> [!question] L5: Predict the output of `printf '1e3\n1000\n' | awk 'NR == 1 { p = $1 } NR == 2 { a = ($1 == p); b = (($1 "") == (p "")); print a, b }'`.
>
> > [!success]- Answer
> > It prints `1 0`.
> > Both values are numeric strings, so the first comparison is numeric and `1e3` equals `1000`.
> > Concatenating the null string makes each side a string, so the second comparison is a string comparison and they differ.
> > The lab asserts exactly this for every installed awk.
> >
> > Follow-up: Which part of the pipeline would silently produce wrong counts if the first form were used, and what would the accounting identity show?

> [!question] L6: Why shard by `id` but aggregate by `(day, user)`? Why not shard by the aggregation key?
>
> > [!success]- Answer
> > Deduplication is by id, so every copy of an id must meet in one shard; sharding by (day, user) would scatter copies of one event.
> > Aggregation is by (day, user), which a shard by id splits across shards, so each shard emits partial sums and the reduce stage adds equal keys, as a combiner does.
> > The reduce input is bounded by S times the number of distinct keys, which is small compared with the record count.
> > If dedupe were unnecessary, sharding by the aggregation key would remove the reduce sum.
> >
> > Follow-up: What breaks if two ids that are the same event differ only in case?

> [!question] L6: Debug this script, which works on small files and on a 20 GB input prints a total that is too low and sometimes exits 0 with half the data.
>
> ```sh
> set -e
> gzip -dc "$1" | awk -F'\t' '!seen[$1]++ { n[$2]++ } END { for (k in n) print k, n[k] }' > counts.tsv
> echo "days: $(wc -l < counts.tsv)"
> ```
>
> > [!success]- Answer
> > Four defects.
> > `set -e` does not see `gzip`'s failure because the pipeline's status is awk's, so a truncated input exits 0.
> > `!seen[$1]++` keeps every id in memory, so it swaps or is killed at scale.
> > `for (k in n)` iterates in unspecified order, so the output order is unstable.
> > `counts.tsv` is written in place, so a crash leaves a plausible partial file.
> > Fix: external sort for dedupe, a status-checked reader, an explicit `sort` of the output, write to a temporary name and `mv`, and an accounting line.
> >
> > Follow-up: What is the smallest change that makes the status visible without redesigning it?

> [!question] L6: What must be true for reusing `done.K` markers from a previous run to be safe, and what in the lab enforces each part?
>
> > [!success]- Answer
> > A marker must mean the file it describes is complete: the worker writes `p.K` by rename and `done.K` last, via a temporary name.
> > The shard inputs must be the same: the `job` record (shard count, input sizes and paths) must match byte for byte or the run exits 1 without touching the work directory.
> > The partition function must be the same: the hash is a pure function in the script, and the shard count is in the job record.
> > Nobody else may be writing: the lock directory, with stale detection by `kill -0`.
> > The weak points are the size-only input fingerprint and PID reuse.
> >
> > Follow-up: How would you detect an input edited in place with the same size?

> [!question] L7+: Design review says 6 MB/s is too slow for 2 TB a day: what do you do?
>
> > [!success]- Answer
> > First measure per stage, as the lab did with file mtimes and `time -l`: the scan was about 15 of 28 seconds under one-true-awk and about 10 under gawk, so it is CPU-bound in the interpreter, and disks will not help.
> > Cheaper partitioning (hash a prefix, or use the existing day field), mawk, and scanning byte ranges of the input in parallel (aligned to newlines) are the shell-level options; a compiled scan step is the next.
> > 2 TB a day is about 23 MB/s sustained over 24 hours, roughly 2.4 times this lab's best scan rate on one core (about 9.6 MB/s under gawk), so parallel scans are required and so is a rerun budget: restartability and verification matter as much as raw speed.
> > If joins or reprocessing appear, stop and use an engine built for it.
> > State the numbers you did not measure: the lab's rate is one run on one host.
> >
> > Follow-up: What would you measure before choosing between mawk and a C scanner?

> [!question] L7+: How would you prove that this pipeline loses no record, and what can the proof not catch?
>
> > [!success]- Answer
> > Every record falls in exactly one class, so `records_in = rejected + duplicates + conflicts + kept` must hold, and the per-shard record count from the scan must equal what the sort returns, which catches a lost run or a short write.
> > An independent tally of bytes before and after grouping, and a recount of the published files by `verify`, catch a grouping or ordering bug.
> > The proof does not catch a bug that is consistent across all counters (for example a validation regex that wrongly rejects valid records into the reject file), a wrong dedupe rule, a record dropped before the scan counts it (a reader that stops early without failing), or numbers beyond 2^53.
> > Sample a few thousand records through an in-memory oracle, as lab test 5 does, to cover what the identities cannot.
> >
> > Follow-up: What extra control would you add for a reader that stops early without an error?

> [!question] L7+: When is a work directory plus markers the wrong resume design?
>
> > [!success]- Answer
> > When stages are cheap relative to the bookkeeping, or when partial results are not independently valid: restart from scratch is simpler and has no stale-state bugs.
> > When input changes during the run, markers describe a mixture; use a snapshot or immutable inputs.
> > When several users or machines may run the job, a local lock is insufficient and a coordinator or lease is needed.
> > When correctness requires exactly-once effects outside the files (publishing to a database), a marker file does not make the external write idempotent; the commit must be.
> >
> > Follow-up: Which of these does the lab's `job` record not cover, and what would you add?

## Related

Prerequisites: [[Project-Legacy-Script-Rescue]]

Next: [[Project-Upstream-Contribution]]

See also: [[Project-POSIX-Subset-Shell-in-C]], [[Project-Production-CLI-in-Bash]], [[Big-Data-Pipelines]], [[External-Merge-Sort]], [[sort-Keys-and-Stability]], [[uniq-and-Counting]], [[LC_ALL-C-for-Speed]], [[Locale-and-LC_ALL]], [[IO-Bound-versus-CPU-Bound-Stages]], [[xargs-and-Argument-Batching]], [[xargs-P]], [[GNU-parallel]], [[Bounded-Job-Pools]], [[pipefail-and-PIPESTATUS]], [[SIGPIPE-and-EPIPE]], [[Pipes-and-FIFOs]], [[PIPE_BUF-and-Write-Atomicity]], [[Atomic-Writes]], [[Checksums-and-Integrity]], [[Compression-gzip-zstd-xz]], [[awk-Implementations]], [[Idempotent-Scripts]], [[Locking-and-Stale-Locks]], [[Exit-Code-Contracts]], [[Resource-Limits-and-ulimit]], [[When-to-Stop-Writing-Shell]]

## Further reading

- POSIX.1-2024 XCU 2.9.2, Pipelines (https://pubs.opengroup.org/onlinepubs/9799919799/utilities/V3_chap02.html): the exact rule for a pipeline's exit status and the `pipefail` table.
- POSIX.1-2024 XCU `sort` (https://pubs.opengroup.org/onlinepubs/9799919799/utilities/sort.html): `-m`, `-u`, locale collation, `TMPDIR`, and what is unspecified.
- POSIX.1-2024 XCU `awk` (https://pubs.opengroup.org/onlinepubs/9799919799/utilities/awk.html): numeric strings, output redirection, `close`, unspecified `for in` order.
- POSIX.1-2024 XCU `cksum` (https://pubs.opengroup.org/onlinepubs/9799919799/utilities/cksum.html): the CRC definition `verify` depends on.
- POSIX.1-2024 XSH `rename` (https://pubs.opengroup.org/onlinepubs/9799919799/functions/rename.html): the atomicity rationale behind publication by rename.
- GNU coreutils `src/sort.c` (https://raw.githubusercontent.com/coreutils/coreutils/master/src/sort.c): `default_sort_size`, `merge`, `mergefps`, `create_temp`, the fan-in and the temporary-directory logic.
- GNU coreutils manual, sort and join invocation (https://raw.githubusercontent.com/coreutils/coreutils/master/doc/coreutils.texi): `-S`, `-T`, `TMPDIR`, and the C-locale advice for `join`.
- Linux `pipe(7)` (https://man7.org/linux/man-pages/man7/pipe.7.html): pipe capacity, `PIPE_BUF`, and the atomicity rules.
- RFC 1952, GZIP file format (https://www.rfc-editor.org/rfc/rfc1952.txt): why the trailer's size is modulo 2^32.
- BusyBox `coreutils/sort.c` and `findutils/xargs.c` (https://raw.githubusercontent.com/mirror/busybox/master/coreutils/sort.c): the in-memory `sort` and the optional `xargs -P`.
- Adam Drake, "Command-line Tools can be 235x Faster than your Hadoop Cluster" (https://adamdrake.com/command-line-tools-can-be-235x-faster-than-your-hadoop-cluster.html): a measured single-machine pipeline with stage-by-stage timings and its limits.
