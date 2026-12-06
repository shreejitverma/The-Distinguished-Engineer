---
type: paper
track: [sde, distinguished]
level:
status: solid
last_reviewed:
sources:
  - "https://www.cs.dartmouth.edu/~doug/reader.pdf"
  - "https://www.cs.dartmouth.edu/~doug/sieve/sieve.pdf"
  - "https://www.cs.dartmouth.edu/~doug/DTSS/commfiles.pdf"
  - "https://www.cs.dartmouth.edu/~doug/pubs.html"
  - "https://web.archive.org/web/2022/https://www.bell-labs.com/usr/dmr/www/mdmpipe.html"
  - "https://www.read.seas.harvard.edu/~kohler/class/aosref/ritchie84evolution.pdf"
  - "https://archive.org/download/bstj57-6-1899/bstj57-6-1899_text.pdf"
  - "https://www.cs.tufts.edu/~nr/cs257/archive/don-knuth/pearls-2.pdf"
  - "https://www.tuhs.org/cgi-bin/utree.pl?file=V3"
  - "https://www.tuhs.org/cgi-bin/utree.pl?file=V3/man/man2/pipe.2"
  - "https://www.tuhs.org/cgi-bin/utree.pl?file=V3/man/man1/sh.1"
  - "https://www.tuhs.org/cgi-bin/utree.pl?file=V6/usr/man/man2/pipe.2"
  - "https://www.tuhs.org/cgi-bin/utree.pl?file=V6/usr/man/man1/sh.1"
  - "https://www.tuhs.org/cgi-bin/utree.pl?file=V6/usr/sys/ken/pipe.c"
  - "https://www.tuhs.org/cgi-bin/utree.pl?file=V6/usr/sys/param.h"
  - "https://pubs.opengroup.org/onlinepubs/9799919799/utilities/V3_chap02.html"
  - "https://pubs.opengroup.org/onlinepubs/9799919799/utilities/set.html"
  - "https://pubs.opengroup.org/onlinepubs/9799919799/functions/pipe.html"
  - "https://pubs.opengroup.org/onlinepubs/9799919799/functions/write.html"
  - "https://pubs.opengroup.org/onlinepubs/9799919799/basedefs/limits.h.html"
  - "https://raw.githubusercontent.com/torvalds/linux/v6.12/fs/pipe.c"
  - "https://raw.githubusercontent.com/torvalds/linux/v6.12/include/linux/pipe_fs_i.h"
  - "https://man7.org/linux/man-pages/man7/pipe.7.html"
  - "https://man7.org/linux/man-pages/man2/pipe.2.html"
  - "https://man7.org/linux/man-pages/man2/splice.2.html"
  - "https://man7.org/linux/man-pages/man2/tee.2.html"
  - "https://mirrors.kernel.org/gnu/bash/bash-5.3.tar.gz"
  - "https://git.kernel.org/pub/scm/utils/dash/dash.git/plain/src/eval.c"
  - "https://git.kernel.org/pub/scm/utils/dash/dash.git/plain/src/jobs.c"
  - "https://cveawg.mitre.org/api/cve/CVE-2022-0847"
---

# McIlroy and Pipes

> [!summary] Claim
> The Unix pipe is a kernel-buffered one-way byte stream that Doug McIlroy asked for in 1964 as a "garden hose" and Ken Thompson built in a single night around 1972-73, and its leverage comes from one design rule: the same programs that run alone, reading standard input and writing standard output, compose unchanged into pipelines.

Part of [History and Primary Sources](README.md) in [Shell and Unix Engineering](../README.md).

## TL;DR

- Mechanism: for each `|` the shell calls `pipe(2)`, forks one process per stage, makes the write end the left stage's standard output and the read end the right stage's standard input, and closes every other copy of both ends so that end-of-file and `SIGPIPE` can fire (POSIX.1-2024 XCU 2.9.2 for the connection; the closing is what dash `evalpipe()` and bash `execute_pipeline()` do).
- Rule: write every tool as a filter - data on standard input and output, diagnostics on standard error, no decoration, no interactive prompts - so that any tool can sit at any position of a pipeline (Bell System Technical Journal foreword, 1978).
- Trap: the status of a pipeline is the status of its last stage unless `pipefail` is set, and each stage runs in a subshell environment, so `printf x | read v` leaves `v` unset in most shells.
- Portability fact: `|`, `!`, and `pipefail` are standard in POSIX.1-2024, but `pipefail` is missing in posh and in some dash builds, the last stage runs in the current shell in native zsh and ksh93 only, and a producer killed by `SIGPIPE` reports 141, 269, 397, or even a bare 13 depending on the shell.
- When not to use it: for a graph with two inputs or two outputs, structured records, per-stage retry and error attribution, or any step that needs random access or two-way conversation.

## Mental model

```mermaid
flowchart LR
  subgraph Idea["From idea to standard"]
    M64["1964 memo<br/>garden hose"] --> BB["blackboard notation<br/>input sort paginate offprint"]
    BB --> V3["V3 1973<br/>pipe(II) and >f1>f2>"]
    V3 --> V4["V4 to V6<br/>two fds, SIGPIPE, infix |"]
    V4 --> PX["POSIX 2.9.2<br/>pipefail added in 2024"]
  end
  subgraph Run["What one pipeline does today"]
    SH["shell"] -->|"pipe, fork, dup2"| A["stage A<br/>fd 1 is the write end"]
    SH -->|"pipe, fork, dup2"| B["stage B<br/>fd 0 is the read end"]
    A -->|"write"| K["kernel pipe buffer<br/>64 KiB on Linux and macOS"]
    K -->|"read"| B
  end
  V4 -.-> SH
```

The top row is the history this note reads from primary sources: a 1964 memo asks for programs that screw together like garden hose segments, a blackboard notation that nobody built, a night of kernel and shell work that produced the Third Edition `pipe` call and a `>filter>` syntax, and a Fourth Edition cleanup (two descriptors, `SIGPIPE`, the infix `|`) that is what POSIX describes today.
The dotted arrow says that the cleaned-up design is what a modern shell still does at run time.
In the bottom row the shell creates one pipe per `|` and one process per stage; each stage sees the pipe only as file descriptor 1 or 0, so a stage cannot tell a pipe from a file or a terminal, which is exactly why every ordinary command works as a pipeline stage.
Data moves only through the kernel buffer: a full buffer blocks the writer (backpressure), an empty one blocks the reader, closing the last write end gives the reader end-of-file, and closing the last read end sends the writer `SIGPIPE`.

## How it works

### The 1964 memo: "garden hose"

Dennis Ritchie keeps the tenth page of an internal Bell Labs memo by McIlroy on his wall and retyped it on his web page.
It is dated October 11, 1964, titled "Summary--what's most important", and item 1 reads: "We should have some ways of connecting programs like garden hose--screw in another segment when it becomes when it becomes necessary to massage data in another way. This is the way of IO also." (the duplicated phrase is in the original, per Ritchie).
The other three items ask for link-loading, a library filing scheme with indexing and generations, and private system components.
At that time Bell Labs ran batch jobs on IBM 7090 and 7094 machines with BESYS, and the PDP-7 later used to start Unix was a graphics controller (all from the same page, retyped by Ritchie).
The same page says McIlroy "has been explicit in saying that he very nearly exercised managerial control to get pipes installed".
McIlroy's own account is that he "finally persuaded Ken Thompson to do it" (A Research UNIX Reader, section on the PIPE page).

### Precedents McIlroy and Ritchie name themselves

Ritchie writes that the pipeline "is merely a specific form of coroutine" and that the idea "was by no means new" (The Evolution of the Unix Time-sharing System, section Pipes).
McIlroy's 1968 Cambridge talk used a coroutine prime sieve as an example, which "spread by word of mouth" and first appeared in print in Hoare's 1978 CSP paper; a 2020 footnote corrects that to Kahn and MacQueen, 1976 (McIlroy, Coroutine prime number sieve).
The Dartmouth Time-Sharing System had communication files, with design evidence placing the concept in 1967 and the system live on January 6, 1969, "more than three years before pipes debuted in UNIX"; they were "much more complicated" and "more powerful" (two-way, with out-of-band signaling), and the Unix lab learned of them only after pipes existed (McIlroy, Communication Files: Interprocess IO before Pipes, 2017).
Ritchie says Multics IO stream splicing was probably not the direct precursor, because Multics spliceable modules "required that the modules be specially coded in such a way that they could be used for no other purpose".
His summary of what was new: "The genius of the Unix pipeline is precisely that it is constructed from the very same commands used constantly in simplex fashion."

### The blackboard notation and the "failure of imagination"

Before any code, McIlroy proposed treating commands as binary operators with the input file on the left and the output file on the right, so that copy was `inputfile copy outputfile` and a pipeline stacked operators: `input sort paginate offprint`, which Ritchie says would today be `sort input | pr | opr`.
The Unix group was intrigued but did not act; the objections were that infix notation looked too radical next to `cp x y`, that command parameters could not be told apart from the input and output files, and that "the one-input one-output model of command execution seemed too confining".
Ritchie's verdict, in his own words: "What a failure of imagination!" (Evolution, section Pipes).

### One night, then a syntax that lasted months

McIlroy's Reader records the implementation: "In one feverish night Ken wrote and installed the pipe system call, added pipes to the shell, and modified several utilities, such as pr and ov (see 5.1 below), to be usable as filters. The next day saw an unforgettable orgy of one-liners as everybody joined in the excitement of plumbing."
One of the first-day showpieces was a four-column page layout, written in the first notation as `roff file >ov>ov>`, which McIlroy says "means in modern language" `roff file | ov | ov` (Reader, OV page).
Dates disagree by a year, and the sources should be read as they stand: Ritchie says "Pipes appeared in Unix in 1972"; the Reader files the change under the Third Edition (v3); the Third Edition `pipe(II)` and `sh(I)` pages in the TUHS archive are both dated 1/15/73, and the TUHS page for V3 calls it "the first version to include pipes".
The Third Edition shell page defines the first notation under the heading "Pipes and Filters": `command >filter>` and `>f1>f2>...>` or `>f1>f2>...>file`, with `<f1<f2<...<` for input and quotes for filter arguments (`ls >"pr -h 'My directory'">`).
Ritchie lists what was wrong with it: the blank-delimited filter string forced quoting (`sort input >"pr -2">opr>`), the trailing `>` was needed so the last command would run at all, and accepting both `<` and `>` made the notation non-unique (`opr <pr<"sort input"<` meant the same pipeline).
It "survived only a couple of months".
Per the Reader, to avoid "the embarrassment of describing it in a big public talk", Thompson proposed the infix `|`, and pipelines became "describable in just four sentences in v4".
The Sixth Edition `sh(I)` page says that one or more commands separated by `|` or `^` "constitute a chain of filters" and that "Each command is run as a separate process, connected by pipes (see pipe(II)) to its neighbors" (the `^` spelling is on that page; this note did not check other editions for when it appeared or disappeared).

### The kernel call, from V3 to V6

The `pipe(II)` page dated 1/15/73 describes a different object from today's: one file descriptor comes back in `r0` and "can be used in both read and write operations"; written data is buffered "up to 504 bytes at which time the writing process is suspended"; a read on an empty pipe with only one end open returns end-of-file, and "Write calls under similar conditions are ignored".
The Sixth Edition page, dated 8/5/73 (TUHS lists the V4 page at the same length, and this note did not diff the two), returns two descriptors (`r0` for reading, `r1` for writing), buffers "up to 4096 bytes", and says a write with no reader generates "a fatal signal (signal (II)); if the signal is ignored, an error is returned on the write".
The Reader confirms the change: "The first implementation of pipes used a single file descriptor for both reading and writing (v3). The modern scheme, with two file descriptors, came in the next edition."
The Sixth Edition source (`usr/sys/ken/pipe.c`) shows how small the mechanism was:

- `pipe()` calls `ialloc(rootdev)`, so a pipe is an inode on the root device, takes two `falloc()` file structures flagged `FREAD|FPIPE` and `FWRITE|FPIPE`, and sets `ip->i_count = 2`, one reference per end; both routines below test `i_count < 2` under the comments "If there are not both reader and writer active" and "If there are not both read and write sides of the pipe active".
- `PIPSIZ` is 4096, and the comment explains the limit: it is "the max size of the file created to implement the pipe", and "if this size is bigger than 4096, pipes will be implemented in LARG files, which is probably not good".
- `writep()` returns `EPIPE` and calls `psignal(u.u_procp, SIGPIPE)` when `ip->i_count < 2`, sleeps when `ip->i_size1 == PIPSIZ`, and otherwise appends at `i_size1`.
- `readp()`, when the reader's offset has caught up with `i_size1` (the pipe is empty), resets both to 0 and wakes a sleeping writer, then returns without data if `ip->i_count < 2` (the caller sees end-of-file) and otherwise sleeps until a writer arrives.
- Both routines wrap their work in `plock()` and `prele()`; `readp()` carries the comment "Very conservative locking".
- `param.h` defines `SIGPIPE` as 13 ("end of pipe"), `NOFILE` as 15, and `NPROC` as 50.

From those two functions, not from any comment: the buffer is a file, not a ring, so the writer sleeps at 4096 bytes and is woken only after the reader has drained everything and reset the offsets.
Modern Linux is different in kind, as the next section shows, but the contract the programs depend on - blocking at full, end-of-file at last writer close, `SIGPIPE` at last reader close - was already complete in V4.

### Filters: what changed in the programs

The programs had to change before pipes were useful.
Ritchie: "no one had imagined that anyone would want the sort or pr utility to sort or print its standard input if given no explicit arguments", and the new facility "was enthusiastically received, and the term 'filter' was soon coined" (Evolution).
Per the Reader, Thompson made `sort` usable as a filter in v4 while keeping the output-file argument because sorting a file in place "couldn't be done with >", invented the name `-` for standard input in v5, and Ritchie later added the `fd` special files at Pike's suggestion (v8) because `-` was a property of individual commands, not of the system.
Diagnostics were the first casualty of concurrency: all programs wrote them to standard output, which "became intolerable when the output was sent to an unsuspecting process", so Ritchie introduced the standard error file shortly after v6, and diagnostics then had to identify which stage of a pipeline emitted them (Reader, PIPE page).
The shell page of V6 documents the fallout for redirections: `>arg` on any but the last command of a pipeline "is ineffectual", and file descriptor 2 in a command called by the shell "refers to the standard output of the Shell before any redirection", so filters can still write diagnostics to a visible place.

The philosophy was written down in the foreword of the July-August 1978 Bell System Technical Journal (McIlroy, Pinson, Tague), whose first two maxims are:

- "Make each program do one thing well. To do a new job, build afresh rather than complicate old programs by adding new "features.""
- "Expect the output of every program to become the input to another, as yet unknown, program. Don't clutter output with extraneous information. Avoid stringently columnar or binary input formats. Don't insist on interactive input."

McIlroy's Reader adds the causal claim: pipes "elevated standard-in-standard-out design to the status of a 'philosophy'" and "affected our outlook on program design far more profoundly than had the original idea of redirectable standard input and output".

### The 1986 test: Knuth's program against six pipeline stages

Jon Bentley's "Programming Pearls" column in CACM (June 1986, volume 29, number 6) asked Don Knuth for a literate program that prints the K most common words of a text, and asked McIlroy to review it.
Knuth wrote a purpose-built Pascal program with a hash-trie.
McIlroy replied with a pipeline "written on the spot" that "worked on the first try" and "took 30 seconds to handle a 10,000-word file on a VAX-11/750":

```sh
tr -cs A-Za-z '\n' | tr A-Z a-z | sort | uniq -c | sort -rn | sed ${1}q
```

His explanation of the stages: make one-word lines by transliterating the complement of the alphabet into newlines and squeezing repeats; fold case; sort so identical words are adjacent; replace each run by one line with a count; sort by count, reversed and numeric; print the first K lines.
His engineering argument is the point of the exercise, and it is worth reading as a trade-off rather than a victory:

- The question to ask first is how often one needs this exact task: "Not at all often, I contend"; similar problems recur, so "a wise engineering solution would produce - or better, exploit - reusable parts".
- Sorting and tabulation are two ways to build equivalence classes; Knuth tabulated, McIlroy sorted, and "in the context of standard software tools, sorting is the more primitive, less irrevocably committed method from which piecewise refinements more easily flow".
  The reverse transformation is harder because the elaborate method obscures the basic pattern.
- The pipeline is "a handsome down payment, useful for testing the value of the answers and for smoking out follow-on questions", and its cost is known: "all the time goes into sorting".
- The next step he proposes is to change one utility, not to start over: make `sort` discard duplicates and keep counts as it goes, which would throw away about 85 percent of a document of some 10,000 words before the second sort; the digit of his overall speedup estimate is illegible in the OCR, so this note does not quote it, and instead quotes the "order of magnitude speedup" he expects if a hash table or trie replaces the first sort and only one sort remains.
- His verdict on Knuth's result: "Knuth has shown us here how to program intelligibly, but not wisely."

The same lines, in the form the lab runs, are in [Worked example](#worked-example).

### What the shell does today (POSIX.1-2024 XCU 2.9.2, 2.13)

The specification text is short.
"A pipeline is a sequence of one or more commands separated by the control operator '|'. For each command but the last, the shell shall connect the standard output of the command to the standard input of the next command as if by creating a pipe and passing the write end of the pipe as the standard output of the command and the read end of the pipe as the standard input of the next command."
The pipe is assigned "before any redirection specified by redirection operators that are part of the command", so `echo x >/dev/null | cat` gives `cat` an empty input in POSIX shells and `zsh --emulate sh`, whereas native zsh enables `MULTIOS` by default and duplicates `x` to both `/dev/null` and the pipe unless `MULTIOS` is unset (the lab proves both).
A foreground pipeline makes the shell "wait for the last command specified in the pipeline to complete", and it "may also wait for all commands to complete".
The pipeline form is `[!] command1 [ | command2 ...]`, and if `command1` is a subshell command the `(` must be separated from the `!` by blanks.

The exit status follows a four-row table (POSIX.1-2024 XCU 2.9.2):

| `pipefail` | begins with `!` | exit status |
|---|---|---|
| off | no | status of the last (rightmost) command |
| off | yes | 0 if the last command returned non-zero, else 1 |
| on | no | 0 if every command returned 0, else status of the rightmost command that returned non-zero |
| on | yes | 0 if any command returned non-zero, else 1 |

The shell uses the `pipefail` setting "at the time it begins execution of the pipeline", so in `command1 | set -o pipefail` the earlier setting is the one that counts.
`pipefail` is listed in the `set` utility of POSIX.1-2024 (XCU set), whose Issue 8 change history says "Austin Group Defect 789 is applied, adding -o pipefail"; bash has had it since 3.0 (bash-5.3 NEWS, section for bash-3.0).

Section 2.13 states that "each command of a multi-command pipeline is in a subshell environment; as an extension, however, any or all commands in a pipeline may be executed in the current environment".
That is why the last stage is a subshell in bash, dash, mksh, yash, BusyBox ash, posh, and zsh in `sh` emulation, and the current shell in native zsh and ksh93 (`printf 'p\n' | read -r x` measured in the shell matrix images and on the macOS host, 2026-11-29; the lab asserts the same per family, except that it turns `lastpipe` on in bash 4.2 and later).
Bash 4.2 added `shopt -s lastpipe` (bash-5.3 NEWS, section for bash-4.2: "runs the last command of a pipeline in the current shell context. The lastpipe option has no effect if job control is enabled").

Implementation in two shells, both short enough to read in full:

- bash 5.3 `execute_cmd.c`, `execute_pipeline()`: a loop walks the `|` connections; for each it calls `pipe (fildes)`, runs the left command with `prev` as input and `fildes[1]` as output through `execute_command_internal`, closes `prev` and `fildes[1]` in the parent, and keeps `fildes[0]` as the next `prev`.
  A comment describes the hazard it guards against: with the close-on-exec code "the read end of the pipe (fildes[0]) stays open in the first process, so that process will never get a SIGPIPE", so the function builds a bitmap of descriptors "that must be closed after making a child process".
  The last command runs after the loop; the in-shell `lastpipe` path is taken only if `lastpipe_opt && job_control == 0 && asynchronous == 0 && pipe_out == NO_PIPE && prev >= 0`.
- dash `src/eval.c`, `evalpipe()`: it counts the stages, creates the job with `makejob(pipelen)`, and for each stage calls `pipe(pip)` and `forkshell(jp, lp->n, n->npipe.backgnd)`; the child closes `pip[0]`, `dup2`s `prevfd` onto 0 and `pip[1]` onto 1, and runs `evaltreenr`; the parent closes `prevfd` and `pip[1]` and waits with `waitforjob(jp)` for foreground jobs.
  The file comment states that "All the processes in the pipeline are children of the process creating the pipeline", unlike "some versions of the shell, which make the last process in a pipeline the parent of all the rest".
  The status comes from `getstatus()` in `src/jobs.c`: the last process's status, and with `pipefail` the rightmost non-zero one, and a signaled process contributes `WTERMSIG + 128`.

### The kernel buffer today

Linux 6.12 (`fs/pipe.c`, `include/linux/pipe_fs_i.h`; as of 2026-11) implements a pipe as a ring of `struct pipe_buffer` slots, each pointing at one page, indexed by `head` and `tail` counters (`pipe_occupancy` is `head - tail`).
`PIPE_DEF_BUFFERS` is 16, so a default pipe on a system with 4 KiB pages holds 65,536 bytes; `pipe(7)` says capacity was one page before Linux 2.6.11, 16 pages since 2.6.11, and settable with `F_SETPIPE_SZ` since 2.6.35.
`pipe_write()` returns 0 for a zero-length write, takes `pipe->mutex`, and if `!pipe->readers` calls `send_sig(SIGPIPE, current, 0)` and returns `-EPIPE`; the same test is repeated inside the loop, and a partly completed write returns the byte count while still raising the signal.
A small write is merged into the last buffer when that buffer has `PIPE_BUF_FLAG_CAN_MERGE` and the data fits in the page; otherwise it allocates a page, takes a ring slot, and copies up to `PAGE_SIZE` bytes.
When the ring is full a non-blocking writer gets `-EAGAIN`, a signal gives `-ERESTARTSYS`, and a blocking writer drops the mutex and sleeps on `wr_wait`.
Wake-ups are "sync" ones, with a comment that explains why: the reader should run as soon as possible, "particularly important for small writes", because the GNU make jobserver uses small pipe writes to wake pending jobs.
Limits: `pipe-max-size` defaults to 1,048,576 bytes and is rounded up to a power of two of at least one page by `round_pipe_size()`; `alloc_pipe_info()` charges pages against a per-user `pipe-user-pages-soft` limit (initial value `PIPE_DEF_BUFFERS * INR_OPEN_CUR`) and, for an unprivileged user over the soft limit, gives the new pipe only `PIPE_MIN_DEF_BUFFERS`, which is 2 pages; `pipe(7)` documents the lower-than-16-pages default "since Linux 4.5".
POSIX only promises that writes of at most `PIPE_BUF` bytes are not interleaved with other writers' data (POSIX.1-2024 XSH write); `_POSIX_PIPE_BUF`, the minimum value of that limit, is 512, and Linux's `PIPE_BUF` is 4096 (`pipe(7)`).
Atomicity, `FIONREAD`, and the details of blocking are in [[PIPE_BUF-and-Write-Atomicity]] and [[Pipes-and-FIFOs]].

macOS differs in the details: its pipes start small and grow to 65,536 bytes (measured in the shell matrix, 2026-10), and the lab's capacity probe measured exactly 65,536 bytes accepted before `EAGAIN` on Darwin arm64 on 2026-11-29.
ksh93u+m 1.0.10 connects pipeline stages with sockets, not `pipe(2)`, so a writer whose reader has gone can see `ECONNRESET` instead of `EPIPE` (measured in the shell matrix, 2026-10).

### The coroutine sieve: McIlroy's own demonstration that processes are cheap enough

The sieve (McIlroy, 1968 talk; written up later with a C program) makes a pipeline that grows while it runs.
A source process writes the integers 2, 3, 4, ... into a pipe; the sink reads the next integer that survives, publishes it as a prime, and inserts a new cull filter for it into the pipeline.
"For every prime it publishes, the sieve allocates another process and another pipe", so "eventually some resource limit will be hit and return an error"; McIlroy's article points out that if the sink stops adding filters at the first error it can still produce primes up to the square of the prime it failed to cull, and gives a variant that deploys filters only up to the square root.
The lab's `sieve.c` is a small version of the same structure that checks every system call and reports how many processes it forked: 16 for primes up to 50 (15 culls and a source) and 26 for primes up to 100 (25 culls and a source).

### Where the model ends

Ritchie names the limit in the same paper.
He says the pipe notation "is unabashedly linear, though there are situations in which multiple redirected inputs and outputs are called for", and asks what the best way is to compare the outputs of two programs, and what notation would invoke a program with two parallel output streams.
Everything since is an answer to that paragraph: `tee(1)` and process substitution for fan-out ([[tee-and-Fan-Out]]), named pipes for rendezvous ([[Pipes-and-FIFOs]]), and the later shells that treat pipelines as typed values ([[Modern-Shell-Language-Design]]).
On Linux, `splice(2)` "moves data between two file descriptors without copying between kernel address space and user address space" when one of them is a pipe, and `tee(2)` duplicates pipe content without consuming it (both man pages), which is how a tool avoids the copy that the plain `read` and `write` of each stage costs.

## Numbers and limits

| Quantity | Value | Source and date |
|---|---|---|
| McIlroy "garden hose" memo | October 11, 1964, page 10 of an internal Bell Labs memo | Ritchie's retyped page, captured by the Internet Archive on 2022-11-30 (the original URL now returns HTTP 410) |
| DTSS communication files live | January 6, 1969 | McIlroy, Communication Files, 2017 |
| Coroutine sieve first presented | 1968, Cambridge Computing Laboratory talk | McIlroy, Coroutine prime number sieve |
| V3 `pipe(II)` | page dated 1/15/73, one descriptor, 504 bytes buffered, write with no reader "ignored" | TUHS `V3/man/man2/pipe.2` |
| V6 `pipe(II)` | page dated 8/5/73, two descriptors, 4096 bytes buffered, fatal signal on write with no reader | TUHS `V6/usr/man/man2/pipe.2`; the Reader dates the two-descriptor scheme to the edition after v3 |
| V6 `PIPSIZ`, `NOFILE`, `NPROC`, `SIGPIPE` | 4096, 15, 50, 13 | TUHS `V6/usr/sys/ken/pipe.c`, `V6/usr/sys/param.h` |
| `SIGPIPE` number today | 13 on Linux and macOS | lab `pipe: a write with no reader kills the writer with SIGPIPE`, Darwin arm64 and the Debian 13 and Alpine containers, 2026-11-29 |
| `_POSIX_PIPE_BUF` (minimum for `PIPE_BUF`) | 512 | POSIX.1-2024 `limits.h` |
| Linux `PIPE_BUF` | 4096 | `pipe(7)`, as of 2026-11 |
| Linux default pipe capacity | 16 pages, 65,536 bytes with 4 KiB pages | `pipe(7)`; `PIPE_DEF_BUFFERS` 16 in `pipe_fs_i.h` at v6.12; lab `capacity` printed `filled=65536` and `F_GETPIPE_SZ=65536` in the Debian 13 and Alpine containers, 2026-11-29 |
| Linux `pipe-max-size` default | 1,048,576 bytes | `fs/pipe.c` at v6.12, `pipe_max_size = 1048576` |
| Linux minimum pipe after soft limit | 2 pages (`PIPE_MIN_DEF_BUFFERS`) | `fs/pipe.c` at v6.12 |
| macOS pipe capacity | 65,536 bytes filled with 4096-byte non-blocking writes | lab `pipe: the buffer holds more than...`, Darwin arm64, 2026-11-29 |
| Descriptors per pipe | 2, one per direction; `write` on the read end fails with `EBADF` (errno 9) | lab `pipe: the read end cannot be written...`, Darwin arm64, 2026-11-29 (POSIX leaves this unspecified) |
| Knuth/McIlroy 1986 | 6 stages, 30 seconds for a 10,000-word file on a VAX-11/750 | CACM 29(6), June 1986, McIlroy's review (read from the OCR of a mirror, as of 2026-11) |
| Processes in the sieve | primes below the limit, plus one source | lab `sieve:` tests: 16 for limit 50, 26 for limit 100, Darwin arm64, 2026-11-29 |
| `pipefail` in bash | since bash 3.0 | bash-5.3 `NEWS`, bash-3.0 section |
| `lastpipe` in bash | since bash 4.2 | bash-5.3 `NEWS`, bash-4.2 section |

## Portability

The lab asserts the per-shell columns below with `lab_shell_family`; the cells marked "matrix" were confirmed by earlier matrix runs (2026-10-25 and 2026-10-26) of the labs for [[Pipes-and-FIFOs]] and [[SIGPIPE-and-EPIPE]] and of this job's predecessors, and this lab repeats the same assertions so the next matrix run re-checks them.
The full suite was first run under bash 5.3.15 (19 of 19 tests passed on Darwin arm64, 2026-11-29) and passed on 2026-12-06 under every shell of the Debian and Alpine matrix images and of the macOS host matrix and on the Ubuntu 24.04 CI replica; the `pipefail`, `yes | head` status, and last-stage columns were then measured by hand for every shell below in the Debian 13 and Alpine matrix images and on the macOS host on 2026-11-29 (cells marked "measured"), and the rest come from the cited source or the earlier matrix run.

| Shell | `pipefail` | Last stage runs in | `yes \| head` with `pipefail` |
|---|---|---|---|
| POSIX sh (POSIX.1-2024) | required by `set -o pipefail` (XCU set) | subshell, or the current environment as an allowed extension (XCU 2.13) | status above 128 for a signal, exact value unspecified |
| macOS bash 3.2 | yes (bash 3.0 NEWS) | subshell; no `lastpipe` (added in 4.2) (measured) | 141 (measured) |
| bash 4.2 and later, 5.3 | yes | subshell (measured), or the current shell with `shopt -s lastpipe` and job control off | 141 (measured) |
| zsh, native | yes (matrix) | current shell (matrix, measured) | 141 (measured) |
| zsh `--emulate sh` | yes (matrix) | subshell (matrix, measured) | 141 (measured) |
| dash | in the current source (`getstatus()` in `src/jobs.c`) and in Debian's 0.5.12-12 build; absent in Alpine's 0.5.12-r3 and in macOS `/bin/dash`, which reject `set -o pipefail` as an illegal option (matrix, measured) | subshell (matrix, measured) | 141 where supported (measured on Debian): `getstatus()` adds 128 to `WTERMSIG` |
| ksh93 | yes (matrix) | current shell (matrix; measured in ksh93u+m 1.0.10 and macOS ksh93u+ 2012-08-01) | 269 (256 + 13) for a process killed by `SIGPIPE` in ksh93u+m 1.0.10, though `yes \| head -c 1` over its Linux `socketpair(2)` pipeline hits `ECONNRESET` and exits 1 with `Connection reset by peer`; a bare 13 in macOS ksh93u+ 2012-08-01 (measured) |
| mksh | yes (matrix) | subshell (matrix, measured) | 141 (measured) |
| yash | yes (matrix) | subshell (matrix, measured) | 397, which is 384 + 13 (matrix, measured in yash 2.58.1) |
| posh | no: `set: pipefail: bad option` (matrix, measured) | subshell (matrix, measured) | not applicable |
| BusyBox ash | yes (matrix) | subshell (matrix, measured) | 141 (measured in BusyBox 1.37.0) |

Utilities used by the lab pipeline:

| Behavior | GNU | BSD and macOS | BusyBox | uutils |
|---|---|---|---|---|
| `uniq -c` count padding | right-aligned in a 7-column field (observed `      5 the`, coreutils 9.7 on Debian 13, 2026-11-29) | right-aligned in a 4-column field (observed `   5 the` on macOS, 2026-11-29) | right-aligned in a 7-column field (observed `      5 the`, BusyBox 1.37.0 on Alpine, 2026-11-29) | not measured here |
| `sort -rn` order of equal counts | reverse of the byte order of the whole line (observed `saw`, `dog`, `cat`, then `s`, `it`, `bird`, `and`, coreutils 9.7, 2026-11-29) | reverse of the byte order of the whole line (observed `saw`, `dog`, `cat` for three words with count 2, macOS, 2026-11-29) | same order as GNU (BusyBox 1.37.0, 2026-11-29) | not measured here |
| `tr -cs A-Za-z '\n'` splits `it's` into `it` and `s` | yes (`wordfreq.sh` run once, coreutils 9.7, 2026-11-29) | yes (lab, macOS, 19 of 19 passed) | yes (`wordfreq.sh` run once, BusyBox 1.37.0, 2026-11-29) | not measured here |

The lab therefore reads counts and words as fields instead of comparing the padded text, and fixes `LC_ALL=C` in `wordfreq.sh` so the collation does not depend on the locale.

## Worked example

The lab is [lab](../labs/24-mcilroy-and-pipes/).
It has four parts: `wordfreq.sh` (McIlroy's pipeline), `sieve.c` (the coroutine sieve), `pipeprobe.c` (system-call level probes of `pipe(2)`), and `mcilroy-and-pipes.bats` (19 tests).

`wordfreq.sh`, verbatim:

```sh
#!/bin/sh
# wordfreq.sh K [FILE...]: the K most common words, McIlroy's six-stage pipeline
# from Bentley, "Programming Pearls: A Literate Program", CACM 29(6), June 1986.
# Stage 1 splits words onto lines, 2 folds case, 3 sorts, 4 counts runs,
# 5 orders by count, 6 keeps the first K lines.
# LC_ALL=C pins the collation so the output does not depend on the locale.
LC_ALL=C
export LC_ALL
k=$1
shift
# shellcheck disable=SC2312 # McIlroy's six-stage pipeline is the subject of the lab, and sed q closes early
cat -- "$@" \
  | tr -cs 'A-Za-z' '\n' \
  | tr '[:upper:]' '[:lower:]' \
  | sort \
  | uniq -c \
  | sort -rn \
  | sed "${k}q"
```

The only changes from McIlroy's 1986 text are the quoting of the newline, the `[:upper:]` classes that ShellCheck prefers, and `LC_ALL=C`.

Simplified excerpt of `sieve.c` (error handling and the `get` and `put` helpers trimmed; the file has them):

```c
/* sink: each prime that survives gets a new cull process and a new pipe */
while ((r = get(in, &n)) > 0) {
  int next[2];
  printf("%d\n", n);
  pipe(next);
  if (fork() == 0) {          /* the cull process for prime n */
    close(next[0]);
    cull(in, next[1], n);     /* reads in, writes multiples-free ints to next[1] */
  }
  close(in);                  /* the parent must not keep the old read end */
  close(next[1]);             /* nor the new write end, or EOF never arrives */
  in = next[0];
}
```

Simplified excerpt of one test, showing how the shell family is asserted (the file has all 19):

```bash
@test "pipeline: the producer dies of SIGPIPE and pipefail reports it in the shell's own encoding" {
  pipe_kind
  run_lab_c 'set -o pipefail'
  if [ "${status}" -ne 0 ]; then
    run_lab_c 'yes | head -c 1 >/dev/null; echo $?'
    [ "${output}" = 0 ]
  elif [ "${PIPE_KIND}" = socket ]; then
    run_lab_c 'set -o pipefail; yes | head -c 1 >/dev/null; echo $?'
    [ "${output}" = $'yes: standard output: Connection reset by peer\n1' ]
    run_lab_c '/bin/sh -c "kill -s PIPE \$\$"; echo $?'
    [ "${output}" = 269 ]
  else
    run_lab_c 'set -o pipefail; yes | head -c 1 >/dev/null; echo $?'
    case $(lab_shell_family) in
      bash | zsh | zsh-sh | busybox | mksh | posh | dash) [ "${output}" = 141 ] ;;
      ksh93)
        case $(lab_shell_version) in
          *93u+m*) [ "${output}" = 269 ] ;;
          *) [ "${output}" = 13 ] ;;
        esac
        ;;
      yash) [ "${output}" = 397 ] ;;
      *) false ;;
    esac
  fi
}
```

Captured output on Darwin arm64 (macOS BSD `uniq`, `sort`, and `tr`), 2026-11-29, for the text `The cat saw the dog.` and `The dog saw THE cat, and the bird.`:

```text
$ wordfreq.sh 4 in.txt
   5 the
   2 saw
   2 dog
   2 cat
$ sieve 30 | tr '\n' ' '
processes=11
2 3 5 7 11 13 17 19 23 29 
$ pipeprobe capacity
filled=65536
F_GETPIPE_SZ=unsupported
$ pipeprobe eof
writer-open: poll=0
writer-closed: poll=1
read=0
$ pipeprobe sigpipe
child killed by signal 13
$ pipeprobe epipe
write=-1 errno=32
child exited 2
```

(`sieve` prints the primes on standard output and `processes=11` on standard error, which reaches the terminal first because `tr` buffers its output: ten primes up to 30 plus the source.)
`bats` with `LAB_SHELL=bash` (bash 5.3.15): `1..19`, all 19 tests `ok`.
The `capacity` mode on Linux prints the same `filled=` as `F_GETPIPE_SZ=` (the test asserts that equality): `filled=65536` and `F_GETPIPE_SZ=65536` in the Debian 13 and Alpine containers, 2026-11-29; the lines above are what macOS printed.
`pipeprobe.c` defines `_GNU_SOURCE` because glibc and musl declare `F_GETPIPE_SZ` only under it; without it the Linux build prints `unsupported` and the equality test fails.
The `sigpipe` and `epipe` modes close the read end before `fork`: an earlier version closed it in the parent after `fork`, so the child's write could land while the parent still held a read descriptor, and it once printed `write=1 errno=0` and `child exited 0` on macOS, which is the leaked-descriptor pitfall below in miniature.

## Pitfalls

> [!warning] A leaked write end means the reader never sees end-of-file
> Trigger: a process keeps a copy of the write descriptor of a pipe it is reading, typically the parent after `fork`.
> Symptom: the consumer blocks forever after the producer exits; the lab's `eof` mode shows `poll` returning 0 for the full 1000 ms while one write descriptor is open and `POLLIN` with `read=0` as soon as it is closed.
> Fix: close both ends you do not use in every process immediately after `fork`, as `sieve.c` and bash's `execute_pipeline()` do; bash's own source describes the opposite leak, a read end left open in the first process, which "will never get a SIGPIPE".

> [!warning] The pipeline's status is the last stage's status
> Trigger: `cmd | tee log` or `cmd | grep -v noise` in a script that checks `$?`.
> Symptom: `cmd` fails and the script continues, because the pipeline returned the status of `tee` or `grep` (POSIX.1-2024 XCU 2.9.2 table, rows with `pipefail` off).
> Fix: `set -o pipefail` where the shell has it (bash since 3.0, standard in POSIX.1-2024; not posh, and not Alpine's dash 0.5.12 or macOS `/bin/dash`), or run the producer into a file and test it on its own.

> [!warning] `pipefail` turns the normal end of `yes | head` into a failure
> Trigger: `set -eo pipefail` plus a consumer that exits early (`head`, `grep -m1`, `sed 1q`).
> Symptom: the producer is killed by `SIGPIPE`, the pipeline status becomes 141 in bash, 269 in ksh93u+m, 13 in macOS ksh93u+ 2012, or 397 in yash (lab `pipeline: the producer dies of SIGPIPE...`; measured in the shell matrix images and on macOS, 2026-11-29), and `set -e` ends the script even though nothing was wrong; the `-e` option text in POSIX.1-2024 XCU set says that "only the failure of the pipeline itself shall be considered".
> Fix: let the consumer read to the end (`sed -n 1p` instead of `sed 1q`), read the data from a file (`head -n 1 file`), or turn `pipefail` off around that one pipeline; do not compare against a hard-coded 141, because the encoding is not portable.
> See [[SIGPIPE-and-EPIPE]] and [[Unofficial-Strict-Mode-Critique]].

> [!warning] Variables set in the last stage vanish
> Trigger: `printf '%s\n' "$data" | read -r first`, or a `while read` loop at the end of a pipeline that counts or accumulates.
> Symptom: the variable is unchanged afterwards in bash, dash, mksh, yash, BusyBox ash, posh, and zsh in `sh` mode, but set in native zsh and ksh93 (measured in the shell matrix images and on macOS, 2026-11-29; lab `pipeline: an assignment in the last stage survives only in...` asserts the same, with `lastpipe` on in bash 4.2 and later).
> Fix: do not depend on the extension; feed the loop from a here-document or a redirected file (`while read -r x; do ...; done <file`), or in bash 4.2 and later set `shopt -s lastpipe` with job control off.

> [!warning] A filter that prints chatter breaks the next stage
> Trigger: a tool prints a progress line, a banner, or a diagnostic on standard output.
> Symptom: the next stage parses it as data; people "tolerated this state of affairs through v6" until Ritchie added the standard error file, and the Reader notes that "a few recalcitrant diagnostics still remain anonymous or appear on the standard output".
> Fix: data on standard output, everything else on standard error, and diagnostics that name the program (the second maxim of the 1978 foreword).

> [!warning] The word-frequency pipeline is not a tokenizer
> Trigger: running `wordfreq.sh` on real text.
> Symptom: `tr -cs A-Za-z '\n'` keeps only ASCII letters, so `it's` becomes the two words `it` and `s` (the lab asserts this), digits are dropped, and a multibyte UTF-8 letter is treated as a separator in the C locale; equal counts come out in the reverse byte order of the line on macOS (observed here; other `sort` implementations were not measured).
> Fix: state the tokenization rule you want, test it on a small input, and keep `LC_ALL=C` in the script so the answer does not change with the user's locale.

> [!warning] Counting on a bigger pipe than you have
> Trigger: a script writes more than the pipe capacity into a pipe or FIFO before any reader is attached, or two processes each write to the other before reading.
> Symptom: both block forever; the capacity is 65,536 bytes on Linux with 4 KiB pages and on macOS (lab `capacity`), 4096 in the Sixth Edition, and smaller for an unprivileged Linux user over the `pipe-user-pages-soft` limit.
> Fix: start the reader first, or write to a file, and never design around the number; see [[Pipes-and-FIFOs]].

## Security and robustness

- Dirty Pipe, CVE-2022-0847 (record published 2022-03-07): "the flags member of the new pipe buffer structure was lacking proper initialization in copy_page_to_iter_pipe and push_pipe functions in the Linux kernel and could thus contain stale values", allowing "an unprivileged local user" to "write to pages in the page cache backed by read only files" and escalate privileges.
  The flag that decides whether `pipe_write()` appends into an existing buffer is `PIPE_BUF_FLAG_CAN_MERGE` (`pipe_fs_i.h` and `pipe_write()` above); the CVE record itself says only that `flags` could hold stale values.
  The lesson is this note's judgement, not the record's: the zero-copy and merge paths that make pipes fast are also where their security bugs live, so keep kernels patched and treat pipe buffers as privileged state.
- Pipes keep data out of `argv`: a secret passed through standard input does not appear in `ps` output or in `/proc/PID/cmdline`, which is a reason to prefer `cmd --password-stdin` over `cmd --password=...`. The same property makes an anonymous pipe safer than a temporary file, which needs a name, a mode, and a cleanup.
- Resource exhaustion is local and per user: every stage is a process and every `|` costs two descriptors, as the sieve shows (one process and one pipe per prime), so a pipeline built from untrusted input length is a fork bomb with extra steps; bound the number of stages and the per-user limits (`RLIMIT_NPROC`, `pipe-user-pages-soft` and `-hard` on Linux).
- Every stage inherits the descriptors of the shell, so a stage can write to a pipe it was never meant to see; close-on-exec handling and the bitmap in bash's `execute_pipeline()` exist for this reason ([[Close-on-Exec-and-Descriptor-Inheritance]]).
- Error handling is the part of a pipeline that does not compose: without `pipefail` a failed producer looks like an empty input, and an empty input often looks like success.
  For anything that moves data or state, check each stage (`pipefail`, or `PIPESTATUS` in bash, which has had it since bash 2.0 per `NEWS`) and verify the output count against the input count.

## The principal's view

A pipeline is the right first draft for any linear transformation of a text stream, and McIlroy's 1986 argument is the justification: it is correct by construction from parts that are already tested, it can be run one stage at a time to see where an answer goes wrong, and it tells you which stage is the bottleneck before anyone writes a data structure.
The decision a staff-plus engineer makes is when the draft stops being the product.
Move off the pipeline when one of these is true:

- The data has structure that text loses (records, nested values, binary), so every stage re-parses; use a language with types, or a structured-data tool, and keep the pipeline for the edges.
- The computation is a graph (two inputs, fan-out and fan-in, joins), which is Ritchie's own list of what the linear notation cannot say; use `tee` and process substitution for small cases, and a real program or a build graph for large ones.
- You need per-stage retry, timeouts, exactly-once behavior, or error attribution; `pipefail` tells you that a stage failed but not which one or why (`PIPESTATUS` in bash gives the first half).
- The measured cost is in the plumbing: the model to check is one `read` and one `write` per stage per buffer-full and a copy through user space, which this note did not measure.
  Measure first; on Linux, `splice(2)` and `tee(2)` remove the copy for a hand-written tool.

McIlroy's own next step in the 1986 column is the model for the transition: he does not throw the pipeline away but replaces the bottleneck stage (give `sort` a way to drop duplicates and count), and only if that fails does he reach for a hash table, still keeping the case-folding and final sort as utilities.
Knuth's side of the argument is equally real: the monolithic program was fast, self-contained, and a demonstration of a data structure; when the task is fixed, large, and performance-critical, a purpose-built program wins, and a pipeline is the tool for the common case in which the task is not yet fixed.
The cost of the pipeline route is operational: the portability table above is the price, and a script that must run under dash, BusyBox, and bash should avoid `pipefail`-dependent logic and last-stage assignments.

## Interview questions

> [!question] L5: What does each of these print, and why? `false | true; echo $?` and `set -o pipefail; false | true; echo $?`
>
> > [!success]- Answer
> > The first prints 0 and the second prints 1.
> > Without `pipefail` the status is that of the last command (POSIX.1-2024 XCU 2.9.2), which is `true`.
> > With `pipefail` it is the status of the rightmost command that failed, which is `false`.
> >
> > Follow-up: what does `! false | true` print with `pipefail` off, and with it on?

> [!question] L5: Why does `count=0; printf 'a\nb\n' | while read -r l; do count=$((count+1)); done; echo $count` print 0 in dash and bash?
>
> > [!success]- Answer
> > Each command of a pipeline runs in a subshell environment (POSIX.1-2024 XCU 2.13), so the increments happen in a child that exits.
> > Fix it by redirecting the loop's input from a file or here-document instead of a pipe, or in bash 4.2 and later by `shopt -s lastpipe` with job control off.
> > Native zsh and ksh93 print 2 because they run the last stage in the current shell.
> >
> > Follow-up: why does bash ignore `lastpipe` in an interactive shell with job control on?

> [!question] L6: List the system calls a shell makes for `a | b`, in order, in the parent and in each child.
>
> > [!success]- Answer
> > The parent calls `pipe(fds)`, then `fork` for `a`; the first child calls `dup2(fds[1], 1)`, closes `fds[0]` and `fds[1]`, and `execve`s `a`.
> > The parent forks again for `b`; that child calls `dup2(fds[0], 0)`, closes both ends, and `execve`s `b`.
> > The parent closes both ends and `waitpid`s (dash `evalpipe()`, bash `execute_pipeline()`).
> >
> > Follow-up: what happens to `b` if the parent forgets to close `fds[1]`?

> [!question] L6: Predict the output: `set -o pipefail; (exit 3) | (exit 5) | true; echo $?` and `set -o pipefail; ! (exit 3) | true; echo $?`
>
> > [!success]- Answer
> > The first prints 5 and the second prints 0.
> > With `pipefail` the status is that of the rightmost non-zero command, which is the second `(exit 5)`.
> > The second pipeline begins with `!` and a command returned non-zero, so the table in POSIX.1-2024 XCU 2.9.2 gives 0.
> >
> > Follow-up: what changes if `set -o pipefail` is placed after the pipeline on the same line, as in `command1 | set -o pipefail`?

> [!question] L6: Debug this script that sometimes aborts with no message: `set -eu -o pipefail; first=$(ps -e | grep -m1 sshd | awk '{ print $1 }')`
>
> > [!success]- Answer
> > `grep -m1` exits after its first match, so `ps` may be killed by `SIGPIPE` while still writing, and `pipefail` turns that into a non-zero pipeline status, which `set -e` treats as failure.
> > It is a race, which is why it is intermittent: on a short listing `ps` may finish before `grep` exits.
> > Remove `-m1` and take the first line in `awk` after reading everything, or query by name (`pgrep`), or disable `pipefail` for this line; never match on the status 141, because ksh93u+m gives 269, macOS ksh93u+ 2012 gives 13, and yash gives 397.
> >
> > Follow-up: how does the answer change if the producer ignores `SIGPIPE`?

> [!question] L6: Why does `yes | head -n 3` terminate, and what does that prove about how the stages run?
>
> > [!success]- Answer
> > `head` exits after three lines and its read end closes, the next `write` by `yes` raises `SIGPIPE`, and `yes` dies.
> > An endless producer can only finish this way if the stages run concurrently and the data streams through a bounded buffer; a shell that ran the stages one after another, spooling to files, would never finish.
> > POSIX.1-2024 XCU 2.9.2 requires the pipe semantics ("as if by creating a pipe"), and only the shell's wait is optional.
> >
> > Follow-up: what does `yes` see if `SIGPIPE` is ignored in the shell that started it?

> [!question] L7: State McIlroy's 1986 argument against Knuth's literate program fairly, and say when Knuth's approach wins.
>
> > [!success]- Answer
> > McIlroy argues that the task will recur in slightly different forms, so reusable parts are cheaper than a monolith, that sorting is the more primitive method from which tabulation can be derived but not the reverse, and that the pipeline is a down payment that gets the answer today (30 seconds for 10,000 words on a VAX-11/750).
> > He proposes to fix the bottleneck by changing `sort`, not by replacing everything.
> > Knuth's program wins when the task is fixed and large, when the data structure is the point, or when the pipeline's per-stage copies and re-parsing dominate a measured cost.
> >
> > Follow-up: which stage of the pipeline would you change first to cut the time, and what does McIlroy estimate that saves?

> [!question] L7: Compare the Sixth Edition pipe with Linux 6.12: structure, capacity, and the three events that matter.
>
> > [!success]- Answer
> > In V6 a pipe is an inode on the root device with a 4096-byte limit (`PIPSIZ`), and the writer sleeps when `i_size1` reaches it and is woken only after the reader has drained and reset both offsets; in Linux 6.12 it is a ring of 16 page slots (65,536 bytes with 4 KiB pages), with small writes merged into the last page.
> > The three events are the same: a full buffer blocks the writer, an empty one blocks the reader, closing the last write end gives the reader end-of-file, and closing the last read end gives the writer `SIGPIPE` and `EPIPE` (V6 `writep()`, Linux `pipe_write()`).
> > The V3 page is different: one descriptor, 504 bytes, and writes "ignored" when there is no reader.
> >
> > Follow-up: what does the `PIPE_BUF` guarantee say about a write of 5000 bytes, and what does `pipe_write()` do with it?

> [!question] L7: How can you compare the outputs of two programs with pipes, which was Ritchie's own open question, and what fails in each answer?
>
> > [!success]- Answer
> > Process substitution (`diff <(a) <(b)`) turns each producer into a `/dev/fd` path, but it is not in POSIX and yash treats `<(...)` as a redirection, not a substitution.
> > A named pipe per stream ([[Pipes-and-FIFOs]]) works anywhere but can deadlock if the reader opens the FIFOs in the wrong order or one side fills the buffer.
> > Writing each output to a temporary file loses streaming and needs cleanup; a real program with two input descriptors is the principled answer.
> >
> > Follow-up: how would `tee` and `splice(2)` change the cost of the fan-out case?

## Related

Prerequisites: [[Unix-Time-Sharing-System-Paper]]

Next: [[Program-Design-in-the-UNIX-Environment]]

See also: [[Pipes-and-FIFOs]], [[SIGPIPE-and-EPIPE]], [[PIPE_BUF-and-Write-Atomicity]], [[Pipelines-and-And-Or-Lists]], [[Subshells-and-the-Execution-Environment]], [[Exit-Status-and-Wait-Status]], [[errexit-Semantics-and-Exceptions]], [[Unofficial-Strict-Mode-Critique]], [[tee-and-Fan-Out]], [[stdio-Buffering-and-stdbuf]], [[sort-Keys-and-Stability]], [[uniq-and-Counting]], [[tr-cut-and-paste]], [[Close-on-Exec-and-Descriptor-Inheritance]], [[Thompson-and-PWB-Shells]], [[Bourne-Shell]], [[Modern-Shell-Language-Design]]

## Further reading

- M. D. McIlroy, A Research UNIX Reader: Annotated Excerpts from the Programmer's Manual, 1971-1986 (https://www.cs.dartmouth.edu/~doug/reader.pdf): the PIPE page, the shell notation, and the filter and standard error history, from the person who asked for pipes.
- D. M. Ritchie, The Evolution of the Unix Time-sharing System (https://www.read.seas.harvard.edu/~kohler/class/aosref/ritchie84evolution.pdf): the section Pipes has the blackboard notation, the `>pr>opr>` syntax, and the open question about two outputs.
- Advice from Doug McIlroy, retyped by Dennis Ritchie, October 11, 1964 (https://web.archive.org/web/2022/https://www.bell-labs.com/usr/dmr/www/mdmpipe.html): the "garden hose" page and Ritchie's reading of its four points.
- McIlroy, Pinson, Tague, UNIX Time-Sharing System: Foreword, Bell System Technical Journal 57(6), July-August 1978 (https://archive.org/download/bstj57-6-1899/bstj57-6-1899_text.pdf): the maxims that turned a mechanism into a design philosophy.
- J. Bentley, Programming Pearls: A Literate Program, CACM 29(6), June 1986 (https://www.cs.tufts.edu/~nr/cs257/archive/don-knuth/pearls-2.pdf): Knuth's program and McIlroy's six-stage review, the best short argument for composition.
- M. D. McIlroy, Coroutine prime number sieve (https://www.cs.dartmouth.edu/~doug/sieve/sieve.pdf): a pipeline whose length grows at run time, with the C program and its resource-limit discussion.
- M. D. McIlroy, Communication Files: Interprocess IO before Pipes (https://www.cs.dartmouth.edu/~doug/DTSS/commfiles.pdf): the Dartmouth precedent, and why pipes were simpler and less capable.
- TUHS archive, Third Edition `pipe(II)` and `sh(I)` pages (https://www.tuhs.org/cgi-bin/utree.pl?file=V3/man/man2/pipe.2, https://www.tuhs.org/cgi-bin/utree.pl?file=V3/man/man1/sh.1): the 504-byte, one-descriptor pipe and the `>filter>` notation as first shipped.
- TUHS archive, Sixth Edition `usr/sys/ken/pipe.c` (https://www.tuhs.org/cgi-bin/utree.pl?file=V6/usr/sys/ken/pipe.c): the whole kernel mechanism in about 200 lines.
- POSIX.1-2024 Shell Command Language, 2.9.2 Pipelines and 2.13 Shell Execution Environment (https://pubs.opengroup.org/onlinepubs/9799919799/utilities/V3_chap02.html): the normative rules for connection, redirection order, status, and subshell environments.
- Linux `fs/pipe.c` and `include/linux/pipe_fs_i.h` at v6.12 (https://raw.githubusercontent.com/torvalds/linux/v6.12/fs/pipe.c), and `pipe(7)` (https://man7.org/linux/man-pages/man7/pipe.7.html): the modern ring-buffer implementation and its documented limits.
- bash 5.3 `execute_cmd.c` (`execute_pipeline`) in https://mirrors.kernel.org/gnu/bash/bash-5.3.tar.gz and dash `src/eval.c` (`evalpipe`, https://git.kernel.org/pub/scm/utils/dash/dash.git/plain/src/eval.c): two small, readable shell implementations of the same section of the standard.
