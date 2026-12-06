---
type: concept
track: [sde, distinguished, low-latency]
level:
status: solid
last_reviewed:
sources:
  - "https://pubs.opengroup.org/onlinepubs/9799919799/utilities/V3_chap02.html"
  - "https://pubs.opengroup.org/onlinepubs/9799919799/utilities/sort.html"
  - "https://pubs.opengroup.org/onlinepubs/9799919799/utilities/xargs.html"
  - "https://pubs.opengroup.org/onlinepubs/9799919799/utilities/split.html"
  - "https://pubs.opengroup.org/onlinepubs/9799919799/utilities/uniq.html"
  - "https://pubs.opengroup.org/onlinepubs/9799919799/utilities/comm.html"
  - "https://pubs.opengroup.org/onlinepubs/9799919799/utilities/join.html"
  - "https://pubs.opengroup.org/onlinepubs/9799919799/utilities/tee.html"
  - "https://pubs.opengroup.org/onlinepubs/9799919799/functions/pipe.html"
  - "https://pubs.opengroup.org/onlinepubs/9799919799/functions/write.html"
  - "https://man7.org/linux/man-pages/man7/pipe.7.html"
  - "https://man7.org/linux/man-pages/man1/sort.1.html"
  - "https://man7.org/linux/man-pages/man1/xargs.1.html"
  - "https://github.com/uutils/findutils/blob/main/src/xargs/mod.rs"
  - "https://github.com/uutils/coreutils/blob/main/src/uu/split/src/split.rs"
  - "https://raw.githubusercontent.com/torvalds/linux/master/fs/pipe.c"
  - "https://raw.githubusercontent.com/torvalds/linux/master/include/linux/pipe_fs_i.h"
  - "https://raw.githubusercontent.com/coreutils/coreutils/master/src/sort.c"
  - "https://raw.githubusercontent.com/coreutils/coreutils/master/src/split.c"
  - "https://raw.githubusercontent.com/coreutils/coreutils/master/src/cat.c"
  - "https://raw.githubusercontent.com/coreutils/coreutils/master/src/ioblksize.h"
  - "https://raw.githubusercontent.com/apple-oss-distributions/text_cmds/main/split/split.c"
  - "https://git.kernel.org/pub/scm/utils/dash/dash.git/plain/src/eval.c"
  - "https://pubs.opengroup.org/onlinepubs/9799919799/basedefs/limits.h.html"
---

# Big Data Pipelines

> [!summary] Claim
> A shell pipeline over big data is a set of concurrent processes joined by bounded kernel buffers, so its throughput is set by the slowest stage and by how often bytes cross a pipe, and its memory is set by the stages that must see all the input, not by the pipeline itself.

Part of [Performance of Shell Programs](README.md) in [Shell and Unix Engineering](../README.md).

## TL;DR

- Mechanism: the shell starts every stage at once and joins them with `pipe(2)`; a full pipe blocks the writer and an empty one blocks the reader, so the stages run in lockstep at the speed of the slowest one and no stage holds more than a pipe's worth of data unless it must (`sort`, an awk array, `$(...)`).
- Rule: keep the data streaming, pay for a barrier stage (`sort`) once with a real buffer and a private `TMPDIR`, batch process creation with `xargs -n`, and parallelize only a per-record map or a stage with a cheap associative merge (`sort -m`).
- Trap: the speed-up you expect from chunk-and-merge or `xargs -P` is capped by the serial parts (split, merge, output), and a missing `wait` or an ignored child status turns a parallel job into a silently wrong one.
- Portability fact: POSIX.1-2024 gives you pipes, `sort -m`, `split -l`, `xargs -n`, `-0` and `-r`, and `pipefail`, but not `xargs -P`, `sort -S`, `-T`, `--parallel`, or `split --filter`; GNU, BSD and macOS, and BusyBox each add a different subset, and one macOS `split -l` writes once per line.
- When not to use it: when the data does not fit on one machine's disk, when records are not lines, when you need a join on more than one key with a real planner, or when the pipeline has outgrown a screen; use a database, a columnar tool, or a program.

## Mental model

```mermaid
flowchart LR
  F["input file<br/>N bytes"] -->|"read(2)"| A["stage 1: tr<br/>streams, O(1) memory"]
  A -->|"pipe: 16 pages<br/>write blocks when full"| B["stage 2: sort<br/>barrier: reads all input first"]
  B -->|"pipe"| C["stage 3: uniq -c<br/>streams, remembers one line"]
  C -->|"pipe"| D["stage 4: head -n 3<br/>exits after 3 lines"]
  B -.->|"sorted runs when<br/>buffer is full"| T[("TMPDIR runs<br/>merged k at a time")]
  D -.->|"reader closed: next write<br/>gets SIGPIPE and EPIPE"| C
```

The shell forks all four stages before any of them has produced a byte, and each solid arrow is a bounded buffer: `tr` can run only as far ahead of `sort` as the pipe holds, which is why a slow consumer slows every producer upstream of it.
`sort` is the one stage that cannot emit anything until it has read everything, so for the first part of the run `uniq` and `head` sit idle while `tr` and `sort` are busy, and only then does the data flow through the rest.
When the sort buffer fills before the input ends, `sort` writes sorted runs to `TMPDIR` (dotted arrow) and merges a bounded number of them at a time.
When `head` has its three lines and exits, the read end of the last pipe closes, the next write by `uniq` gets `SIGPIPE`, `uniq` dies, and the death propagates upstream stage by stage, which is how a pipeline over 100 GB can end in milliseconds if no barrier stage sits in front of the `head`.

## How it works

### The shell builds the pipeline (POSIX.1-2024 XCU 2.9.2)

POSIX says the shell connects the standard output of each command to the standard input of the next "as if by creating a pipe", assigns those descriptors before any redirection in the commands themselves, and then, for a foreground pipeline, "shall wait for the last command specified in the pipeline to complete, and may also wait for all commands to complete" (POSIX.1-2024 XCU 2.9.2).
The stages are therefore concurrent processes, never a sequence of steps; there is no point at which stage 1 has "finished" before stage 2 starts.

dash shows the minimum implementation (dash `src/eval.c`, `evalpipe`):

1. count the stages and call `makejob`;
2. for each stage except the last, call `pipe(pip)`;
3. call `forkshell`; in the child, `dup2` the previous read end onto descriptor 0 and the new write end onto descriptor 1, close the originals, and `evaltreenr` the stage;
4. in the parent, close the previous read end and the new write end, and remember the new read end for the next stage;
5. after the loop, `waitforjob`.

The source comment records the process tree: "All the processes in the pipeline are children of the process creating the pipeline" (dash `src/eval.c`, comment above `evalpipe`).
Every stage is a fork, and a stage that is an external utility is also an exec, which is the cost the [[Shell-Cost-Model]] and [[Fork-Avoidance]] notes put numbers on; a pipeline of four utilities costs four forks and four execs once, however many gigabytes flow through it.
That fixed cost is why a pipeline beats a loop that forks per record, the argument of [[while-read-Loops-versus-Single-Pass-Tools]].

### The pipe is a bounded buffer with two wait queues

On Linux a pipe is an array of buffer slots, `PIPE_DEF_BUFFERS` of them, defined as 16 in `include/linux/pipe_fs_i.h`; each slot holds one page, which is why `pipe(7)` says that since Linux 2.6.11 "the pipe capacity is 16 pages (i.e., 65,536 bytes in a system with a page size of 4096 bytes)".
`anon_pipe_write` (Linux `fs/pipe.c`) first tries to append a sub-page write to the tail slot when that slot is flagged `PIPE_BUF_FLAG_CAN_MERGE` and the bytes fit in the page, so many small writes share a slot; otherwise it takes a fresh page and copies into it with `copy_page_from_iter`.
When no slot is free the writer sleeps in `wait_event_interruptible_exclusive(pipe->wr_wait, pipe_writable(pipe))`, or returns `EAGAIN` if the descriptor is non-blocking.
The reader does the mirror image on `rd_wait` and copies out with `copy_page_to_iter` in `anon_pipe_read`.
When no reader remains, the same function sends `SIGPIPE` and returns `-EPIPE` (`send_sig(SIGPIPE, current, 0)` in `anon_pipe_write`), matching the write() requirement that the `[EPIPE]` condition also raise `SIGPIPE` (POSIX.1-2024 XSH write).

Two consequences for big data:

- Every byte that crosses a pipe is copied twice, once into the pipe's page by the writer and once out of it by the reader, and each side makes a system call per read or write, so the cost of a stage boundary is a copy of all the data plus a number of system calls proportional to the data divided by the I/O size.
- Capacity is small and fixed, so a pipe cannot absorb a bursty producer; it only smooths scheduling jitter.
  `fcntl(F_SETPIPE_SZ)` can raise it up to `/proc/sys/fs/pipe-max-size` (default 1 MiB for unprivileged callers), but the total pipe memory per user is limited by `pipe-user-pages-soft` (default 16384 pages), above which new pipes shrink to two pages (one page before Linux 5.14, `pipe(7)`).

The kernel source even records a real bug class: `PIPE_MIN_DEF_BUFFERS` is 2 because "if the pipe has less than two buffers, then a write to a non-empty pipe may block even if the pipe is not full", which broke GNU make's jobserver, where pipes are used as semaphores (Linux `fs/pipe.c`, comment above `PIPE_MIN_DEF_BUFFERS`).

POSIX does not promise any capacity.
It promises only that writes of at most `{PIPE_BUF}` bytes are not interleaved with other writers (POSIX.1-2024 XSH write), that `{PIPE_BUF}` is at least `{_POSIX_PIPE_BUF}`, 512 (POSIX.1-2024 XBD `<limits.h>`), and Linux's is 4096 (`pipe(7)`); see [[PIPE_BUF-and-Write-Atomicity]] and [[Pipes-and-FIFOs]].
The lab measures the capacity of the pipe it runs on by filling a non-blocking pipe until `write` returns `EAGAIN`.

### Throughput is the minimum stage rate, and bytes cross a pipe once per boundary

If stage `i` can process `r_i` bytes per second when it never waits, the steady-state throughput of the whole pipeline is `min(r_i)`, because the pipes fill in front of the slow stage and starve behind it.
Adding a fast stage costs one extra copy of the stream and one extra process but does not lower the throughput until its own `r_i` becomes the minimum; adding a slow stage lowers it immediately.
This is why the useful questions about a big pipeline are "which stage is the minimum", answered by looking at which process is at 100 percent CPU and which are in `S` state waiting on a pipe, and "can that stage be split", answered below.
[[IO-Bound-versus-CPU-Bound-Stages]] covers the diagnosis; this note covers the structure that makes it matter.

The I/O size matters as much as the number of stages.
GNU coreutils reads and writes in blocks of at least 256 KiB (`IO_BUFSIZE` in `src/ioblksize.h`, which says 256 KiB "is determined to be the best blksize to minimize system call overhead across most systems", Feb 2024), but a pipe returns at most what it holds, so on a 64 KiB pipe a reader sees chunks of 64 KiB or less.
`cat` does not insist on read and write: in coreutils master, when no formatting option is given, `src/cat.c` uses `copy_file_range` for regular file to regular file copies, `splice` otherwise when the input is larger than 32768 bytes or of unknown size, and falls back to `read` plus `write` (`copy_cat`, `splice_cat`, `simple_cat`).
So `cat big | stage` is cheaper than it looks on Linux with GNU `cat`, and more expensive elsewhere; the redirection `stage < big` removes the process either way.

### Barriers: which stages remember what

Memory is not a property of the pipeline; it is a property of each stage.
A stage falls into one of four classes:

| Class | Stages | Memory | First output byte |
| --- | --- | --- | --- |
| Streaming | `grep`, `tr`, `cut`, `sed`, line-local `awk`, `head` | O(1) | after the first input line |
| Adjacent state | `uniq` compares only adjacent lines (POSIX.1-2024 XCU uniq) | O(one line) | after the first group ends |
| Hash | `awk` with an associative array | O(distinct keys) | at `END` |
| Sort barrier | `sort` | buffer, then disk runs | after the last input byte |

`sort` is a barrier because the first line of its output is the smallest line of the whole input, and that cannot be known before the last line has been read (POSIX.1-2024 XCU sort defines the output as the ordered result of all the input lines).
That is why `yes | sort | head -n 1` never ends and `yes | head -n 1` does, and why early exit through `SIGPIPE` cannot reach through a `sort`.
A command substitution is a hard barrier of another kind: the shell replaces the text with the whole standard output of the commands, minus trailing newlines (POSIX.1-2024 XCU 2.6.3), so `x=$(big-pipeline)` holds the whole output in the shell's memory and `for f in $(find ...)` holds the whole list.

### Sort, the barrier you will pay for

The full mechanism of `sort` on more data than memory is in [[External-Merge-Sort]]; the parts a pipeline author needs are these (coreutils master `src/sort.c`, as of 2026-11).

- The sort buffer is `-S` if given, otherwise `default_sort_size`, which takes the smallest of half of `RLIMIT_DATA`, half of `RLIMIT_AS`, 15/16 of `RLIMIT_RSS`, 75 percent of physical memory, and the larger of available memory and one eighth of physical memory.
- When the input is a pipe its size is unknown, so `sort` guesses `INPUT_FILE_SIZE_GUESS`, 128 KiB per file, a number the source comment says is "multiplied by ~130 to obtain the size of the actual buffer", and grows the buffer toward the limit; with a regular file it can size the buffer from `fstat`.
- When the buffer fills, `sort` sorts what it has in memory, writes a run to a temporary file in `-T` or `TMPDIR` (default `/tmp`, `DEFAULT_TMPDIR`), and continues; at the end it merges `NMERGE_DEFAULT` = 16 runs at a time (`--batch-size`), so the number of passes over the data is 1 plus the ceiling of log base 16 of the number of runs.
- In-memory sorting is multithreaded: `--parallel` defaults to the processor count capped at `DEFAULT_MAX_THREADS` = 8, and a subtask is only spawned for inputs of at least `SUBTHREAD_LINES_HEURISTIC` = 128 * 1024 lines (the source comment says a 64K-line input sorts about 10 percent faster with one thread than with two).

POSIX specifies none of `-S`, `-T`, `--batch-size`, or `--parallel`; it specifies `-m` (merge presorted files), `-o`, `-u`, `-c`, `-C`, and `TMPDIR` (POSIX.1-2024 XCU sort).
The lab shows the spill without timing anything: with `-S 1k` and a `-T` directory that does not exist, GNU `sort` fails with "cannot create temporary file", and with `-S 64M` on the same 200000-line input it succeeds, so the failure is exactly the spill.
On the macOS host the lab's `sort` is Apple's, so the test took its non-GNU arm there; I ran the GNU commands by hand with `gsort` 9.12 (status 2 and that message for `-S 1k`, status 0 for `-S 64M`), and the same commands in the Debian image with GNU `sort` 9.7 gave status 2 with "cannot create temporary file in '/nonexistent'" and then all 200000 lines (as of 2026-11).

The locale decides how fast the comparison is and which byte order you get, and it must be identical in every sort and `comm` of one job; that is the subject of [[LC_ALL-C-for-Speed]], and every command in this note's lab runs under `LC_ALL=C`.

### Parallelism: free in the pipeline, earned in the data

A pipeline gives you parallelism between stages for free.
Parallelism inside a stage has to be built, and there are three tools:

- `xargs -P N` runs up to N invocations of the utility at once.
  `-P` is not in POSIX.1-2024's `xargs` synopsis, which is `xargs [-prtx] [-E eofstr|-0] [-I replstr|-L number|-n number] [-s size] [utility [argument...]]`; GNU xargs (`xargs(1)`) and the macOS `xargs` measured here have it, and the GNU manual warns to "use the -n option or the -L option with -P; otherwise chances are that only one exec will be done".
- Background jobs and `wait`, as in the lab's `chunk-sort.sh`: cut the input with `split -l`, start one `sort` per chunk with `&`, `wait` for each pid and check its status, then `sort -m` the sorted chunks.
- `parallel` from GNU parallel, which adds ordering, retries, and remote hosts; see [[GNU-parallel]], [[xargs-P]], and [[Bounded-Job-Pools]].

All three need the work to be divisible, and the divisibility test is simple: the stage must be a per-record map (the result for a record does not depend on the others), or it must have a merge that is cheap, associative, and runs at stream speed.
`sort` has one (`sort -m`, a k-way merge that never sorts), a word count has one (add the counts), and `uniq -c` over sorted chunks does not, because a group can straddle two chunks.
The records also must not be cut in half: `split -b` cuts at byte offsets, `split -l` cuts at line boundaries, and GNU `split -n l/N` cuts into N pieces "without splitting lines/records" by sending each line to the piece in which it starts, so pieces differ in size and can even be empty (`lines_chunk_split` in coreutils `src/split.c`).
GNU `split --filter=COMMAND` pipes each chunk into a command with the chunk name in the `FILE` environment variable (`setenv ("FILE", name, 1)` in `src/split.c`) and treats `EPIPE` from the filter as ignorable (`ignorable` in `src/split.c`: `filter_command && err == EPIPE`), so a filter that stops reading early does not fail the split.

The serial parts bound what you gain (Amdahl's law): the split reads the whole input, the merge reads the whole output, and both are single streams.
The measurements below show the bound is real on a fast single-socket machine.

### Early exit and SIGPIPE

When a downstream stage exits, the upstream writer gets `SIGPIPE`, and by default that kills it silently; the kill propagates one stage at a time, so a `head` at the end can stop a producer that would otherwise write gigabytes.
The lab runs `dd if=/dev/zero bs=1024 count=102400 | head -c 10`: `dd` would write 100 MiB, but `head` exits after its first read, `dd` dies on its next write, and its stderr never contains the "102400+0 records out" line it prints on normal completion.

The price is in the exit status.
Without `pipefail` the pipeline's status is the last command's, so a producer killed by `SIGPIPE` is invisible; with `pipefail` it is the status of the rightmost failing command (POSIX.1-2024 XCU 2.9.2 table), which is 141 (128 + 13) in most shells, 397 in yash, 13 in macOS ksh93u+ 2012, and 269 in ksh93u+m 1.0.10 only when the writer actually dies of `SIGPIPE`.
The lab uses `exec dd` inside the redirected producer subshell so yash can report the signal status of `dd` itself.
ksh93u+m joins pipeline stages with sockets, so the writer often fails with `ECONNRESET` instead and exits 1: in the Debian image, `dd ... | head -c 10` under `pipefail` gave 269 once and 1 four times in five runs, and 269 every time under `set -o posix`, which switches it to `pipe(2)` (measured in the shell matrix, 2026-11); the lab asserts per-family values and accepts 269 or 1 for ksh93u+m.
Under `set -e` that makes `producer | head -n 1` abort the script with a failure that is only the success of `head`; see [[SIGPIPE-and-EPIPE]] and [[errexit-Semantics-and-Exceptions]].

### Process-creation batching

Even a perfect streaming pipeline can be wrecked by one `-n 1`: the cost of an exec dwarfs the work.
`xargs` builds command lines of "as many arguments read in sequence from standard input as fit in length and number constraints" (POSIX.1-2024 XCU xargs), limited by `{ARG_MAX}-2048` bytes for arguments plus environment, and GNU xargs additionally caps the default `-s` at 128 KiB (`xargs(1)`).
So `xargs -n 1000` replaces a thousand execs with one, and the default batches the whole stream into the fewest command lines the limits allow.
Details of quoting, `-0`, `-I`, and exit codes are in [[xargs-and-Argument-Batching]]; the lab confirms the batching arithmetic (1050 arguments with `-n 100` is ten command lines of 100 and one of 50) and the empty-input difference.

### Sort-merge versus hash

Counting and joining can be done two ways, and a big-data pipeline chooses between them by memory and by number of passes.

- Sort-merge: `sort | uniq -c`, `sort -u`, `comm`, `join`.
  Memory is bounded by the sort buffer, the data spills to disk, and the cost is the sort, `O(n log n)` comparisons and several passes when it spills.
  `uniq` detects only adjacent repeats (POSIX.1-2024 XCU uniq), and `comm` and `join` require both inputs ordered in the same collating sequence, or the result is wrong ("If the lines in both files are not ordered according to the collating sequence of the current locale, the results are unspecified", POSIX.1-2024 XCU comm; `join` says the same).
- Hash: one `awk` pass with an associative array.
  One pass over the input, `O(1)` expected work per record, but memory grows with the number of distinct keys and there is no spill: when the array does not fit, the process swaps or dies.
  The report from `awk` still needs a final `sort` to rank, which is on the distinct keys only.

The lab runs both for word frequencies and for set intersection and asserts that they agree exactly.
See [[uniq-and-Counting]] and [[sort-Keys-and-Stability]].

### Fan-out without a second pass

`tee` copies standard input to standard output and to files (POSIX.1-2024 XCU tee); with a FIFO as the file, a second consumer can read the same stream while the first pipeline runs, so data is read once from slow storage and consumed twice.
The reader must be started first, because opening a FIFO blocks until the other end is opened; [[tee-and-Fan-Out]] covers the deadlock and the slowest-consumer rule, and the lab's `fanout.sh` counts lines in one consumer and bytes in the other.

## Numbers and limits

Rows marked "lab" come from the lab in this note or from my own runs on the host named below; the others are sourced and dated.
Host for all measured rows: Apple silicon laptop, 12 logical CPUs (`sysctl hw.ncpu`), macOS 27.3, `/usr/bin/sort` 2.3-Apple, `/usr/bin/split` and `xargs` from macOS, GNU coreutils 9.12 as `gsort` and `gsplit`, one-true-awk 20200816 (as of 2026-11-28).
Timings are `hyperfine` means of 5 to 7 runs (except where noted) and varied by 20 percent or more between invocations, so read them as orders of magnitude.

| Quantity | Value | Source or lab |
| --- | --- | --- |
| Linux default pipe capacity | 16 pages = 65,536 bytes (4 KiB pages) | `pipe(7)`; `PIPE_DEF_BUFFERS` 16 in `pipe_fs_i.h` (Linux master, fetched 2026-11-28) |
| Pipe capacity measured on this host (macOS) | 65536 bytes, same for 1-byte and 4096-byte writes; `F_GETPIPE_SZ` is not available | lab `pipecap.c`, test 1 |
| Minimum pipe slots | 2 (`PIPE_MIN_DEF_BUFFERS`) | Linux `fs/pipe.c` |
| Max unprivileged pipe size | 1,048,576 bytes (`/proc/sys/fs/pipe-max-size`) | `pipe(7)`; `pipe_max_size` in `fs/pipe.c` |
| Per-user pipe page budget | 16384 pages soft limit; above it new pipes get 2 pages | `pipe(7)` |
| `PIPE_BUF` | Linux 4096; POSIX minimum 512 | `pipe(7)`; POSIX.1-2024 XSH write |
| GNU coreutils I/O block | 256 KiB (`IO_BUFSIZE`) | `src/ioblksize.h` master, 2026-11 |
| GNU `cat` splice threshold | inputs of at most 32768 bytes use `read`/`write` | `src/cat.c` master, 2026-11 |
| GNU `sort` merge fan-in | 16 runs per merge (`NMERGE_DEFAULT`) | `src/sort.c` master, 2026-11 |
| GNU `sort` threads | min(CPUs, 8); subtasks for at least 131072 lines | `DEFAULT_MAX_THREADS`, `SUBTHREAD_LINES_HEURISTIC`, `src/sort.c` |
| GNU `sort` stdin size guess | 128 KiB per input, times about 130 for the buffer | `INPUT_FILE_SIZE_GUESS` comment, `src/sort.c` |
| GNU `xargs` default `-s` cap | 128 KiB | `xargs(1)` |
| `ARG_MAX` on this host | 1048576 | lab host, `getconf ARG_MAX` |
| POSIX `split` default | 1000 lines per piece; suffix `aa` to `zz`, 676 files at most | POSIX.1-2024 XCU split |
| One `exec` of `/usr/bin/true` | about 1.5 ms: 2000 execs by `xargs -n 1` in 3.07 s (+/- 0.36 s, 3 runs) | lab host, `hyperfine --shell=sh` |
| Same 2000 arguments, `xargs -n 1000` | 6 ms (2 execs, 3 runs) | lab host |
| Same 2000 arguments, `xargs -n 1 -P 8` | 0.86 s (+/- 0.27 s, 3 runs), 3.6 times faster than serial | lab host |
| Word frequency, 3,000,000 words, 20,000 distinct, 15 MB | `sort \| uniq -c \| sort`: 1.67 s +/- 0.24 s; one awk pass plus a final sort: 1.86 s +/- 0.62 s | lab host, `wordfreq-pipe.sh` and `wordfreq-awk.sh` |
| Sort 4,000,000 lines (7 digits, 32 MB), `LC_ALL=C` | `/usr/bin/sort`: 1.22 s (first set of 5 runs) and 0.85 s (second set of 7 runs); `gsort --parallel=1`: 2.77 s; `gsort --parallel=4`: 1.50 s | lab host, outputs `cmp`-identical |
| `chunk-sort.sh`, 4 chunks of 1,000,000 lines | 10.7 s with macOS `split`; 0.84 s with `gsplit` substituted, against 0.85 s for one `sort` in the same run | lab host |
| `split -l 1000000` on 32 MB, 4M lines | macOS `/usr/bin/split`: 6.8 to 8.5 s, almost all system time; `gsplit`: 0.06 to 0.14 s; macOS `split -b`: 0.04 s | lab host, 4 timings |

## Portability

Shells: what the lab asserts about stopping a producer with `head`, and where the shell families differ (rows marked "matrix" were measured by the vault's shell matrix, not by me).

| Shell | `(set -o pipefail)` | Status the lab asserts for a producer killed by SIGPIPE | Note |
| --- | --- | --- | --- |
| POSIX sh | required by POSIX.1-2024 XCU 2.9.2 | numeric value not specified here | the rule for which command's status is used is in the table of XCU 2.9.2 |
| macOS bash 3.2.57 (`/bin/sh`) | accepted (measured) | 141 (measured) | `/bin/sh` is bash 3.2.57 in POSIX mode (matrix) |
| bash 5.3 | accepted (bash 5.3.15 run here) | 141 (measured here) | |
| zsh, native | accepted (measured here) | 141 (measured here) | native zsh does not field split `$var`, so scripts here use `"$@"` and arithmetic instead (matrix) |
| zsh `--emulate sh` | accepted (measured) | 141 (measured) | |
| dash | accepted by Homebrew dash 0.5.13.5 on the host and by Debian's dash 0.5.12-12 (measured); the lab detects it, and asserts status 0 when it is absent | 141 (measured on the host and in the Debian image) | Debian `sh` is dash 0.5.12 (matrix) |
| ksh93 | accepted | u+m 1.0.10: 269 or 1; u+ 2012-08-01: 13 (measured) | exit status for signals is 256 + N in ksh93 (matrix); the 2012 build on macOS reported 13 |
| mksh | accepted (measured, Alpine) | 141 (measured, Alpine) | Alpine's mksh R59 2020 has a `cat` builtin, so name `/bin/cat` where a process matters (matrix) |
| yash | accepted (measured, Alpine) | 397 (384 + 13, measured, Alpine) | 141 only when yash forks an intermediate yash (matrix) |
| posh | rejected: posh 0.14.1 says "set: pipefail: bad option" (measured, Debian), so the lab asserts status 0 | not applicable | posh has no `sleep` builtin (matrix) |
| BusyBox ash | accepted (measured, Alpine BusyBox 1.37.0) | 141 (measured, Alpine) | |
| ksh93u+m 1.0.10 | accepted (measured, Debian) | 269 when the writer dies of `SIGPIPE`, 1 when it fails on `ECONNRESET` (269 once, 1 four times in five runs; always 269 under `set -o posix`) | pipeline stages use sockets, so a writer can see `ECONNRESET` instead of `EPIPE` (matrix) |

Utilities used by the lab, and what each implementation does:

| Behavior | GNU | BSD and macOS | BusyBox | uutils |
| --- | --- | --- | --- | --- |
| `xargs` with empty input and no `-r` | runs the utility once (lab; GNU findutils 4.10.0 in the Debian image, measured) | runs nothing (lab, macOS) | runs once (measured, Alpine BusyBox 1.37.0) | not asserted |
| `xargs -r` with empty input | runs nothing (POSIX.1-2024 XCU xargs) | runs nothing (lab, macOS) | runs nothing (measured, Alpine BusyBox 1.37.0) | not asserted |
| `xargs` status when the utility fails | 123 (`xargs(1)`, lab) | a value from 1 to 125 (lab, macOS) | 123 (measured, Alpine BusyBox 1.37.0) | not asserted |
| `xargs -P` | yes (`xargs(1)`) | yes (measured on macOS) | yes: `-P N` is in the BusyBox 1.37.0 usage and ran in the Alpine image (measured) | accepted but not implemented: the uutils findutils `xargs` help text reads "Run up to this many commands in parallel [NOT IMPLEMENTED]", so commands run one at a time (`src/xargs/mod.rs`, uutils/findutils main, read as of 2026-11, not run) |
| `sort -S`, `-T`, `--parallel`, `--batch-size`, `--compress-program` | all five (`sort(1)`, `src/sort.c`) | listed in the macOS `sort` usage line (measured) | `-S` and `-T` are absent from the BusyBox 1.37.0 usage but accepted (`sort -S 1k -T /missing` sorted with status 0, measured, Alpine), and all input is sorted in memory (see [[External-Merge-Sort]]) | see [[External-Merge-Sort]] |
| `sort -S 1k -T missing` on 200000 lines | fails, "cannot create temporary file" (lab; GNU 9.12 on the host and 9.7 in the Debian image, measured) | `-S 1 -T missing` fails with "No such file or directory" and `-S 64M -T missing` sorts all 200000 lines (measured by hand, not in the lab); `-S 1` with an existing `-T` ran for more than two minutes before I killed it | not asserted | not asserted |
| `split -l` | 0.06 to 0.14 s for the same 4M lines (`gsplit`, measured) | one `getline` and one `write` per line in `split2` (Apple `split.c`; measured 6.8 to 8.5 s for 4M lines) | supported (`-l N` in the BusyBox 1.37.0 usage); speed not measured | supported: `--lines=NUMBER` is implemented, unbuffered like GNU (`src/uu/split/src/split.rs`, uutils/coreutils main, read as of 2026-11; speed not measured) |
| `split --filter`, `-n l/N` | yes (`src/split.c`) | no `--filter`; `-n chunk_count` exists but cuts by bytes, not lines (macOS 27.3 `split(1)`) | neither: BusyBox 1.37.0 `split` rejects both with "unrecognized option" and status 1 (measured, Alpine) | supported: `--filter` and `-n l/N` and `l/K/N` are implemented, and `--filter` is rejected with the Kth-chunk forms (`src/uu/split/src/split.rs`, uutils/coreutils main, read as of 2026-11, not run) |
| `comm -12` on unsorted input | silently wrong; GNU also warns on stderr (the lab discards stderr) | silently wrong (lab, macOS) | silently wrong: the lab's two inputs give no output (measured, Alpine BusyBox 1.37.0) | not asserted |

A cell marked "lab" is proven by a lab test; a cell marked "measured" with an image name was run by hand in that shell-matrix image (Alpine 3.22 with BusyBox 1.37.0, Debian 13) or on the macOS host, as of 2026-11, and is evidence for that build only.

## Worked example

The lab is [lab](../labs/16-big-data-pipelines/).
It has one C probe (`pipecap.c`), seven scripts, and one `.bats` file with 21 tests; every test goes through `run_lab` or `run_lab_c`, so the matrix can swap the shell.

### 1. The pipe is bounded, and a blocked producer proves it

`pipecap.c` makes a pipe, sets `O_NONBLOCK` on the write end, and writes until `EAGAIN`:

```
$ pipecap fill 1
65536
$ pipecap fill 4096
65536
```

Behind it is a test that does not need C (a simplified excerpt of the second test in `big-data-pipelines.bats`).
The producer writes 1 MiB and then creates a marker file; the consumer sleeps one second before reading and checks for the marker:

```sh
{ dd if=/dev/zero bs=1024 count=1024 2>/dev/null; : >"$marker"; } \
  | { /bin/sleep 1; if [ -e "$marker" ]; then echo early; else echo blocked; fi; wc -c; }
```

Expected output, asserted by the test: `blocked`, then 1048576 from `wc -c`.
If a pipe buffered a mebibyte, `dd` would finish, create the marker, and the consumer would print `early`.

### 2. Sort-merge against hash, same answer

`wordfreq-pipe.sh`, verbatim from the lab:

```sh
#!/bin/sh
# wordfreq-pipe.sh FILE: word frequencies as a sort | uniq -c | sort pipeline.
# Output: "COUNT WORD" lines, highest count first, ties by word in byte order.
# Memory is bounded by sort(1), which spills to temporary files; there is no per-word state in the shell.
set -eu

[ "$#" -eq 1 ] || {
  echo "usage: wordfreq-pipe.sh FILE" >&2
  exit 2
}

export LC_ALL=C
tr -cs 'A-Za-z' '\n' <"$1" \
  | sort \
  | uniq -c \
  | sort -k1,1nr -k2,2 \
  | awk 'NF == 2 { print $1, $2 }'
```

`wordfreq-awk.sh`, verbatim from the lab:

```sh
#!/bin/sh
# wordfreq-awk.sh FILE: the same report as wordfreq-pipe.sh, counted in one awk pass.
# Memory grows with the number of distinct words (one array entry each); only the final ranking sorts.
set -eu

[ "$#" -eq 1 ] || {
  echo "usage: wordfreq-awk.sh FILE" >&2
  exit 2
}

export LC_ALL=C
awk '{ for (i = 1; i <= NF; i++) count[$i]++ } END { for (w in count) print count[w], w }' "$1" \
  | sort -k1,1nr -k2,2
```

On the 30000-word corpus built by the test (seven words cycling; `beta`, `delta`, `epsilon`, `gamma`, and `zeta` occur 4286 times and `alpha` and `eta` 4285 times) both scripts print exactly:

```
4286 beta
4286 delta
4286 epsilon
4286 gamma
4286 zeta
4285 alpha
4285 eta
```

The `uniq -c` output is passed through `awk 'NF == 2 { print $1, $2 }'` because its padding differs between GNU and BSD, and the final `sort -k1,1nr -k2,2` under `LC_ALL=C` makes the tie order the byte order.

### 3. A hand-built external sort

`chunk-sort.sh`, verbatim from the lab:

```sh
#!/bin/sh
# chunk-sort.sh INPUT OUTPUT LINES WORKDIR: external merge sort in the shell.
# split cuts INPUT into pieces of LINES lines, one background sort per piece, then sort -m merges them.
# CHUNK_SORT names the per-chunk sort command (default: sort); a failing chunk makes the whole run fail
# and leaves no OUTPUT, so a partial result can never be mistaken for a complete one.
set -eu

[ "$#" -eq 4 ] || {
  echo "usage: chunk-sort.sh INPUT OUTPUT LINES WORKDIR" >&2
  exit 2
}
input=$1
output=$2
lines=$3
work=$(mktemp -d "$4/chunks.XXXXXX")
sorter=${CHUNK_SORT:-sort}

export LC_ALL=C
split -l "$lines" "$input" "$work/c."

nchunks=0
for chunk in "$work"/c.*; do
  nchunks=$((nchunks + 1))
  "$sorter" "$chunk" >"$chunk.sorted" &
  set -- "$@" "$!"
done

# $1..$4 are the original arguments; the background pids follow them.
shift 4
failed=0
for pid in "$@"; do
  wait "$pid" || failed=1
done

if [ "$failed" -ne 0 ]; then
  rm -f "$output"
  rm -rf "$work"
  echo "chunk-sort: a chunk sort failed" >&2
  exit 1
fi

sort -m "$work"/c.*.sorted >"$output"
rm -rf "$work"
echo "chunks=$nchunks"
```

The test generates 5000 lines from a small linear congruential generator and asserts the printed line `chunks=5`, that the output is byte-identical (`cmp`) to one `LC_ALL=C sort`, that `sort -c` accepts it, and that the work directory is gone.
It asserts `chunks=6` for 5001 lines, because the last line forms its own chunk.
Another test shows the merge is necessary: the concatenation of the sorted chunks fails `sort -c`, the `sort -m` of them passes.
A third sets `CHUNK_SORT=false`; the script then exits with status 1, prints `chunk-sort: a chunk sort failed` on stderr, and leaves no output file, because a wrong output that looks complete is worse than none.

A run of the script on that input:

```
$ chunk-sort.sh in5000.txt out.txt 1000 .
chunks=5
$ head -3 out.txt
00006
00011
00014
```

### 4. Batching, fan-out, comm, and early exit

```
$ xargs-batch.sh batches 1050 100 | uniq -c
  10 100
   1 50
$ xargs-batch.sh words
<a>
<b>
<c>
$ xargs-batch.sh nul
<a b>
<c>
$ fanout.sh . < in5000.txt
lines=5000 bytes=30000
$ intersect.sh merge a.txt b.txt .
apple
fig
$ intersect.sh naive a.txt b.txt .
$ sigpipe-status.sh .
status=141
pipefail=yes
producer=killed
```

`intersect.sh naive` prints nothing: `comm -12` on the unsorted `pear apple fig apple` and `fig banana apple` finds no common line, while the sorted path finds `apple` and `fig`.
`sigpipe-status.sh` prints `status=141` here under bash 5.3 on macOS; the test asserts the value for each shell family and `producer=killed` everywhere.

The tests and their result on the host with `LAB_SHELL=bash` (bash 5.3.15, macOS, one run):

```
1..21
ok 1 an empty pipe accepts the same byte count whatever the write size, and it equals F_GETPIPE_SZ where Linux has it
ok 2 a producer of 1 MiB blocks on a full pipe until the consumer reads: the pipe is a bounded buffer
ok 3 the sort|uniq -c pipeline ranks a known three-word input
...
ok 21 a producer stopped by head dies of SIGPIPE and pipefail reports it, in the status each shell family uses
```

All 21 passed in that run; the matrix run across the other shells is the integrator's.

### 5. What I measured with the same scripts

Commands and means are in "Numbers and limits".
The shapes are the point:

- 2000 execs cost three seconds, two execs cost six milliseconds: batch.
- The awk pass was not faster than the pipeline on 20000 distinct words with this awk: choose by memory, not by folklore.
- Chunk-and-merge did not beat one `sort` on 4M short lines, with or without a fast `split`, because the serial split and merge are about as expensive as the sort that was parallelized.
- With the macOS `split -l` in front, the same script was 8.8 times slower than a single `sort`: one `write` per line.

## Pitfalls

> [!warning] A barrier stage ends early exit
> Trigger: `producer | sort | head -n 10` where the producer is large or endless.
> Symptom: `head` has nothing to read until `sort` has read all input, so the producer runs to the end, `TMPDIR` fills with runs, and the "top 10" costs a full sort; with an endless producer it never finishes.
> Fix: put `head` before the `sort` when the question allows it, use `sort -u` or a streaming selection in `awk` that keeps only N lines, or give `sort` a private `-T` on a disk with room.

> [!warning] The spill goes to a small `/tmp`
> Trigger: a sort larger than `-S` with `TMPDIR` unset on a host where `/tmp` is a memory-backed file system or a small partition.
> Symptom: `sort: cannot create temporary file` or `write failed` after a long run, or memory pressure because the "disk" is RAM; the lab provokes the first message by naming a missing `-T`.
> Fix: set `-T` or `TMPDIR` to a directory with at least the input size free, check the exit status, and size `-S` explicitly instead of trusting the machine-wide default (see [[External-Merge-Sort]]).

> [!warning] Chunks merged before they finish, or merged with a failed chunk
> Trigger: `for f in part.??; do sort "$f" > "$f.s" & done; sort -m part.??.s > out` with no `wait`, or with `wait` and no status check.
> Symptom: the merge reads partial chunk files and outputs a short file with exit status 0; a chunk that failed leaves an empty `.s` file, and the merge silently drops that chunk's lines.
> Fix: record each pid, `wait` for each pid and test its status, remove the output on failure, as `chunk-sort.sh` does and its `CHUNK_SORT=false` test proves.

> [!warning] `split -l` on macOS writes once per line
> Trigger: `split -l N` with the macOS `/usr/bin/split` on a file of millions of lines.
> Symptom: 4,000,000 lines took 6.8 to 8.5 s, almost all system time, against 0.06 to 0.14 s for GNU `gsplit`; Apple's `split2` reads with `getline` and calls `write(ofd, buf, len)` per line (`split/split.c` in `text_cmds`).
> Fix: split by bytes (`split -b`, 0.04 s here) and accept cut records only when the format allows, use GNU `split -n l/N`, or generate the chunks in `awk`; measure on the target host before trusting a chunked design.

> [!warning] `-n 1` makes xargs a fork bomb in slow motion
> Trigger: `... | xargs -n 1 cmd` on thousands of items.
> Symptom: 2000 items took 3.07 s on the host, 1.5 ms per exec, against 6 ms for `-n 1000`; extrapolating linearly, 10 million items would spend more than four hours in exec alone.
> Fix: let `xargs` fill the line, or use `-n` with a large value, and add `-P` only after the batching is right; see [[xargs-and-Argument-Batching]].

> [!warning] `comm` and `join` on unsorted or differently collated input
> Trigger: `comm -12 a b` where `a` is not sorted, or where `a` was sorted in one locale and `b` in another.
> Symptom: no error and a wrong result; the lab's `naive` mode prints nothing for an intersection that has two lines, and POSIX calls the result of unordered input unspecified for `comm` and `join`.
> Fix: `LC_ALL=C sort -u` both sides with the same options before `comm`, or use the awk hash when one side fits in memory.

> [!warning] `pipefail` plus `head` fails a correct pipeline
> Trigger: `set -eo pipefail; producer | head -n 1` where the producer writes more than `head` reads.
> Symptom: the script exits with 141 (397 in yash; 269 or, when its socket pipeline reports `ECONNRESET`, 1 in ksh93u+m) although every line it needed was produced; without `pipefail` the same pipeline is silently fine, and with `pipefail` and no `head` an upstream failure is correctly visible.
> Fix: turn `pipefail` off for that one line, as in `( set +o pipefail; producer | head -n 1 )`, or let the consumer read to the end (`sed -n 1p` prints one line but keeps reading, whereas `awk 'NR == 1 { print; exit }'` exits and kills the producer just as `head` does), at the price of running the producer to completion.

> [!warning] Tiny pipes block a "not full" pipe
> Trigger: setting `F_SETPIPE_SZ` below two pages, or relying on a pipe as a token semaphore.
> Symptom: a write to a non-empty pipe blocks even though the pipe is not full; the kernel comment records that it broke GNU make's jobserver.
> Fix: never shrink a pipe below two pages, and do not use a pipe with several writers and readers as a counting semaphore without checking that the capacity is at least the token count times a page.

> [!warning] A hash table that outgrows memory has no spill
> Trigger: `awk '{ c[$1]++ } END { ... }'` on a key with hundreds of millions of distinct values.
> Symptom: the process swaps and slows by orders of magnitude, or is killed by the kernel; unlike `sort`, awk does not spill.
> Fix: estimate distinct keys first (`sort -u | wc -l` on a sample), or use the sort-merge form, whose memory is the `-S` you choose.

## Security and robustness

- Spill files are copies of your data in a directory that other users may be able to list.
  Use a private `-T` directory (mode 0700, from `mktemp -d`), because GNU `sort` removes its runs in `cleanup` and `exit_cleanup` and installs handlers for the signals in `term_sig` (`src/sort.c`), but a `SIGKILL` cannot be caught and leaves the runs behind, and data that was sensitive is then on disk until someone deletes it.
  [[External-Merge-Sort]] covers the historical `sort` temporary-file CVEs; [[mktemp]] covers safe creation.
- `sort --compress-program=PROG` resolves `PROG` through `PATH` (`find_in_given_path (compress_program, getenv ("PATH"), ...)` in `src/sort.c`) and runs it on every run file, so an attacker who controls `PATH` or the option controls code execution in the sort; pass an absolute path.
- Records that contain newlines break every line-oriented stage.
  Use NUL as the separator end to end (`find -print0`, `sort -z`, `xargs -0`) when names or fields are untrusted; POSIX.1-2024 specifies `-0` for `xargs` (XCU xargs), though not `sort -z`, which is an extension present in GNU `sort` (`sort(1)`), macOS `/usr/bin/sort` 2.3-Apple, and BusyBox 1.37.0 `sort` (all three measured, as of 2026-11).
  Filenames that begin with `-` become options of the utility `xargs` runs; put `--` or a `./` prefix on relative paths, but never prefix an absolute path (see [[xargs-and-Argument-Batching]]).
- Resource exhaustion is a security property: an input chosen by someone else decides how many runs `sort` writes, how many distinct keys an awk array holds, and how large a chunked job's temporary directory grows.
  Bound the work with `ulimit`, a quota on the `-T` directory, and `timeout`; see [[timeout]] and [[Safe-rm-and-Destructive-Operations]] for the cleanup.
- Cleanup after failure belongs in a trap, and the exit status of a parallel job must be the OR of its children's statuses; `chunk-sort.sh` removes its work directory on both paths and the lab asserts that, but it does not install a signal trap, so an interrupt leaves `chunks.*` behind (see [[Cleanup-Traps-and-Re-Raising-Signals]]).

## The principal's view

The decision is where the data's real cost lives, and the answer is almost never "make the shell faster".
A staff-plus engineer asks three questions in order.

1. Is the pipeline already streaming?
   If a stage is a loop in the shell, replace it with a single-pass tool first; that removes a per-record fork and is worth two to four orders of magnitude, far more than any parallel trick (see [[while-read-Loops-versus-Single-Pass-Tools]]).
2. Which stage is the minimum, and can it be divided?
   Measure with `hyperfine` ([[Measuring-with-hyperfine]]) and compare outputs byte for byte, as every row above was; then divide only a per-record map or a stage with a cheap merge.
   The honest measurement here is that a four-way chunked sort did not beat one `sort` on 32 MB, and that the chunked version was almost 9 times slower when the `split` was the wrong one; parallel code you have not measured on the target host is a liability.
3. Does the job still fit one machine and one failure domain?
   The shell's strengths are that it composes proven programs and that a pipeline is easy to read; its limits are that failure is a status code per stage, restart means rerun from scratch, there is no schema, and there is no shuffle across hosts.
   When the input is larger than the local disk, when the job must resume from the middle, or when the join is not on a sortable key, stop and use a database, a columnar engine, or a real program; [[Shell-versus-Python-versus-Compiled-Benchmarks]] and [[When-to-Stop-Writing-Shell]] give the criteria and the numbers.

The trade-off to name aloud is complexity against speed: every parallel stage adds a way to fail silently (a missing `wait`, an unchecked status, an ordering assumption) and a temporary-file lifecycle to clean up, in exchange for a speed-up that is capped by the serial split and merge.
Take it only for a job that runs often enough or long enough to pay for the extra code, and keep the sequential version as the test oracle, which is what `cmp` against `LC_ALL=C sort` does in the lab.

## Interview questions

> [!question] L5: Why does `yes | head -n 1` terminate, and what changes if you put a `sort` between them?
>
> > [!success]- Answer
> > `head` exits after one line, which closes the read end of the pipe.
> > The next `write` by `yes` finds no reader, so the kernel raises `SIGPIPE` and `write` would return `EPIPE`; the default action kills `yes`.
> > With a `sort` in between, `sort` must read all of its input before it writes anything, so it never reaches the point of writing to `head`, and `yes | sort | head -n 1` never ends and fills memory and `TMPDIR`.
> >
> > Follow-up: What status does the pipeline report with and without `pipefail`?

> [!question] L5: Predict the output.
> ```sh
> m=$(mktemp -u)
> { dd if=/dev/zero bs=1024 count=1024 2>/dev/null; : >"$m"; } \
>   | { /bin/sleep 1; if [ -e "$m" ]; then echo early; else echo blocked; fi; wc -c; }
> ```
>
> > [!success]- Answer
> > It prints `blocked` and then 1048576 (possibly padded with spaces).
> > The pipe holds 64 KiB on Linux and on the macOS host; `dd` blocks in `write` once it is full and cannot reach `: >"$m"` until the consumer starts reading after its sleep.
> > If pipes were unbounded the marker would exist after one second and the output would be `early`.
> >
> > Follow-up: What changes if the writer sets `O_NONBLOCK`?

> [!question] L5: Why is `find ... -print0 | xargs -0 -n 1000 cmd` better than `-n 1`?
>
> > [!success]- Answer
> > Each exec costs about 1.5 ms on the measured host (3.07 s for 2000 execs against 6 ms for two), and `-n 1000` makes one exec per thousand items.
> > `-0` keeps names with blanks, quotes, or newlines intact.
> > The cost of one exec is fixed, so batching divides it by the batch size, limited by `ARG_MAX` minus 2048 bytes (POSIX.1-2024 XCU xargs).
> >
> > Follow-up: What happens with `xargs` on empty input, with and without `-r`?

> [!question] L6: You must sort a 500 GB file of lines on a host with 64 GB of RAM and a 1 TB scratch disk, so how do you plan it with GNU `sort`?
>
> > [!success]- Answer
> > Use `LC_ALL=C sort -S 32G -T /scratch/tmp --parallel=8 -o out in`, with a private directory on the scratch disk.
> > The passes over the data are 1 plus the ceiling of log base 16 of the number of runs, because the default merge fan-in is 16.
> > A run holds less than `-S` bytes of data, because the buffer also pays for a per-line descriptor, so for short lines expect more runs than 500 / 32 = 16 and plan for a second merge pass; I did not measure the descriptor size, so run on a sample and count the temporary files.
> > In the one-merge-pass case the data is read once, written once as runs, and read once more, about three times the input in I/O, and the scratch disk must hold the runs (about 500 GB) plus the output if it goes to the same disk.
> > `--batch-size` raises the fan-in but is bounded by the descriptor limit.
> >
> > Follow-up: What breaks if the machine-wide default buffer is used on a host shared with other jobs?

> [!question] L6: Debug this script, which sorts a big file in parallel but sometimes outputs fewer lines than the input.
> ```sh
> split -l 1000000 big.txt part.
> for f in part.??; do sort "$f" > "$f.s" & done
> sort -m part.??.s > out.txt
> ```
>
> > [!success]- Answer
> > There is no `wait`, so `sort -m` can start while the background sorts are still writing; it reads whatever each `.s` file holds at that moment and exits 0.
> > Even with a `wait`, the exit status of each background `sort` is not checked, so a failed chunk leaves an empty file and its lines vanish.
> > Collect `$!` for each job, `wait` for each pid, test each status, and delete `out.txt` on failure, as `chunk-sort.sh` does; also run every `sort` and the `sort -m` under the same `LC_ALL`.
> > A subtler hazard is that `part.??` also matches files from an earlier run, so use a fresh `mktemp -d` work directory.
> >
> > Follow-up: What is the minimum change that makes the merge race-free without checking statuses, and why is it still not acceptable?

> [!question] L6: When is one awk pass better than `sort | uniq -c`, and when is it worse?
>
> > [!success]- Answer
> > Awk makes one pass with `O(1)` work per record and memory proportional to the number of distinct keys; `sort | uniq -c` is `O(n log n)` with memory bounded by `-S` and a spill to disk.
> > When the keys are few and the hash table fits, awk avoids a barrier and a spill; when keys are many, awk has no spill and swaps or dies, and the sort-merge form degrades smoothly.
> > On the measured host, with 20000 distinct words in 3 million, the two took 1.9 s and 1.7 s with large noise, so memory, not speed, was the deciding factor.
> >
> > Follow-up: How would you estimate the number of distinct keys without counting them all?

> [!question] L6: Why was a chunked sort 8.8 times slower than one `sort` on macOS, and no faster than one `sort` when GNU `split` replaced it?
>
> > [!success]- Answer
> > macOS `split -l` reads with `getline` and calls `write` once per line (Apple `text_cmds` `split/split.c`, `split2`), so 4 million lines cost 4 million system calls and 6.8 to 8.5 seconds of mostly system time.
> > GNU `split` took 0.06 to 0.14 s for the same input, and then the chunked sort equalled one `sort` (0.84 s against 0.85 s) because the serial split and the serial merge cost about as much as the parallel sort saved.
> > The lesson is to time each stage of a chunked design, not only the total, and not to assume the same utility behaves alike across userlands.
> >
> > Follow-up: Which `split` option avoids the per-line write on macOS, and what does it risk?

> [!question] L7: A four-stage pipeline has stages that can do 400, 50, 200, and 800 MB/s, so what is the throughput and how do you raise it?
>
> > [!success]- Answer
> > The throughput is about 50 MB/s, the minimum, because the pipes fill in front of stage 2 and starve stages 3 and 4.
> > Raising any other stage does nothing; replacing stage 2 or dividing it does.
> > Division works if the stage is a per-record map (run N copies on N slices of the input, keeping records whole) or has a cheap merge; with four copies the new limit is the minimum of 200 MB/s for stage 3, the serial split and merge costs, and the single-stream rate of the input device.
> > If stage 2 is a `sort`, the merge is `sort -m` and its speed is one core's comparison rate over the whole output.
> >
> > Follow-up: What does `pipefail` add to the design of the parallel version?

> [!question] L7: A nightly script line `set -eo pipefail; zcat day.gz | head -n 1000 > sample` started failing after the input file grew, so why?
>
> > [!success]- Answer
> > The file used to fit in the pipe, so `zcat` finished writing before `head` exited and no write ever hit `EPIPE`; once it grew past the pipe capacity `zcat` was still writing when `head` exited and died of `SIGPIPE` with status 141, which `pipefail` reports as the pipeline's status and `set -e` turns into an exit.
> > The pipeline was always racy and the output was always correct; only the status changed.
> > Handle the 141 explicitly for this line (accepting 128 + 13 in most shells, 397 in yash, and in ksh93u+m 269 or a plain 1 when its socket-based pipeline makes `zcat` fail with `ECONNRESET` instead of dying of `SIGPIPE`), or avoid `head` and let the producer finish.
> >
> > Follow-up: Why is catching that status by number a portability trap, and what is the alternative?

> [!question] L7+: Your team's 40-line pipeline now has `xargs -P`, three `mkfifo`s, and a chunked sort, so when do you stop and rewrite, and what do you keep?
>
> > [!success]- Answer
> > Stop when correctness depends on ordering and failure handling you have to prove by hand: partial failure, restart from the middle, exactly-once output, or more than one key.
> > Rewrite in a language with a real type for a record and a real error path, and keep the shell pipeline as the oracle: run both on a sample and `cmp` the outputs.
> > Keep the pieces that were already right: sort-merge as a design for data larger than memory, `LC_ALL=C` for byte order, NUL separators, and the measured baseline, so the rewrite has a number to beat.
> > Do not move to a distributed framework until the data exceeds one machine's disk or the job's value justifies the operational cost.
> >
> > Follow-up: What would you measure before deciding that the input device, not the shell, is the limit?

## Related

Prerequisites: [[while-read-Loops-versus-Single-Pass-Tools]]

Next: [[LC_ALL-C-for-Speed]]

See also: [[Shell-Cost-Model]], [[Measuring-with-hyperfine]], [[Fork-Avoidance]], [[IO-Bound-versus-CPU-Bound-Stages]], [[Shell-versus-Python-versus-Compiled-Benchmarks]], [[When-to-Stop-Writing-Shell]], [[External-Merge-Sort]], [[xargs-and-Argument-Batching]], [[tee-and-Fan-Out]], [[uniq-and-Counting]], [[sort-Keys-and-Stability]], [[Pipes-and-FIFOs]], [[PIPE_BUF-and-Write-Atomicity]], [[SIGPIPE-and-EPIPE]], [[Pipelines-and-And-Or-Lists]], [[GNU-parallel]], [[xargs-P]], [[Bounded-Job-Pools]]

Across the vault: [[Analyze-Gigabyte-Terminal-Logs]].

## Further reading

- [POSIX.1-2024 XCU 2.9.2, Pipelines](https://pubs.opengroup.org/onlinepubs/9799919799/utilities/V3_chap02.html) - the normative text on pipeline construction, waiting, and the `pipefail` exit-status table.
- [POSIX.1-2024 `sort`](https://pubs.opengroup.org/onlinepubs/9799919799/utilities/sort.html) - what is specified (`-m`, `-o`, `-u`, `-c`, `TMPDIR`) and what is not (`-S`, `-T`, `--parallel`).
- [POSIX.1-2024 `xargs`](https://pubs.opengroup.org/onlinepubs/9799919799/utilities/xargs.html) - the batching and limit rules, `-0`, `-r`, and the absence of `-P`.
- [POSIX.1-2024 `split`](https://pubs.opengroup.org/onlinepubs/9799919799/utilities/split.html) - `-l`, `-b`, `-a`, and the 676-file bound that a script must plan for.
- [pipe(7)](https://man7.org/linux/man-pages/man7/pipe.7.html) - capacity, `PIPE_BUF` atomicity, `F_SETPIPE_SZ`, and the per-user page limits.
- [Linux `fs/pipe.c`](https://raw.githubusercontent.com/torvalds/linux/master/fs/pipe.c) - the buffer array, the merge of small writes, the two wait queues, `SIGPIPE`, and the jobserver comment.
- [GNU coreutils `src/sort.c`](https://raw.githubusercontent.com/coreutils/coreutils/master/src/sort.c) - the buffer policy, the merge fan-in, and the thread heuristic cited above.
- [GNU coreutils `src/split.c`](https://raw.githubusercontent.com/coreutils/coreutils/master/src/split.c) - `--filter`, `FILE`, and `-n l/N`.
- [GNU coreutils `src/cat.c`](https://raw.githubusercontent.com/coreutils/coreutils/master/src/cat.c) - `copy_file_range`, `splice`, and the read and write fallback.
- [Apple `text_cmds` `split/split.c`](https://raw.githubusercontent.com/apple-oss-distributions/text_cmds/main/split/split.c) - the per-line write that explains the macOS slowdown.
- [dash `src/eval.c`](https://git.kernel.org/pub/scm/utils/dash/dash.git/plain/src/eval.c) - a complete, small `evalpipe`.
- [xargs(1)](https://man7.org/linux/man-pages/man1/xargs.1.html) - GNU `-P`, `--process-slot-var`, the default size cap, and the exit-status table.
