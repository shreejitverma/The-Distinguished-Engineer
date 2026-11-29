---
type: concept
track: [sde, distinguished]
level:
status: solid
last_reviewed:
sources:
  - "https://pubs.opengroup.org/onlinepubs/9799919799/utilities/V3_chap02.html"
  - "https://pubs.opengroup.org/onlinepubs/9799919799/utilities/sort.html"
  - "https://pubs.opengroup.org/onlinepubs/9799919799/utilities/uniq.html"
  - "https://pubs.opengroup.org/onlinepubs/9799919799/utilities/find.html"
  - "https://pubs.opengroup.org/onlinepubs/9799919799/utilities/du.html"
  - "https://pubs.opengroup.org/onlinepubs/9799919799/utilities/df.html"
  - "https://pubs.opengroup.org/onlinepubs/9799919799/utilities/ps.html"
  - "https://pubs.opengroup.org/onlinepubs/9799919799/utilities/date.html"
  - "https://pubs.opengroup.org/onlinepubs/9799919799/utilities/comm.html"
  - "https://pubs.opengroup.org/onlinepubs/9799919799/utilities/touch.html"
  - "https://pubs.opengroup.org/onlinepubs/9799919799/utilities/tr.html"
  - "https://pubs.opengroup.org/onlinepubs/9799919799/utilities/awk.html"
  - "https://pubs.opengroup.org/onlinepubs/9799919799/utilities/xargs.html"
  - "https://pubs.opengroup.org/onlinepubs/9799919799/utilities/tail.html"
  - "https://pubs.opengroup.org/onlinepubs/9799919799/utilities/timeout.html"
  - "https://pubs.opengroup.org/onlinepubs/9799919799/utilities/readlink.html"
  - "https://pubs.opengroup.org/onlinepubs/9799919799/functions/write.html"
  - "https://man7.org/linux/man-pages/man5/proc_pid_fd.5.html"
  - "https://man7.org/linux/man-pages/man5/proc_pid_exe.5.html"
  - "https://man7.org/linux/man-pages/man5/proc_pid_net.5.html"
  - "https://man7.org/linux/man-pages/man7/pipe.7.html"
  - "https://man7.org/linux/man-pages/man2/unlink.2.html"
  - "https://man7.org/linux/man-pages/man8/lsof.8.html"
  - "https://git.kernel.org/pub/scm/linux/kernel/git/torvalds/linux.git/plain/fs/d_path.c"
  - "https://git.kernel.org/pub/scm/linux/kernel/git/torvalds/linux.git/plain/include/net/tcp_states.h"
  - "https://git.kernel.org/pub/scm/linux/kernel/git/torvalds/linux.git/plain/Documentation/networking/proc_net_tcp.rst"
  - "https://git.kernel.org/pub/scm/linux/kernel/git/torvalds/linux.git/plain/net/ipv4/tcp_ipv4.c"
  - "https://raw.githubusercontent.com/coreutils/coreutils/master/src/uniq.c"
  - "https://raw.githubusercontent.com/coreutils/coreutils/master/src/date.c"
  - "https://raw.githubusercontent.com/mirror/busybox/master/coreutils/date.c"
  - "https://raw.githubusercontent.com/mirror/busybox/master/coreutils/uniq.c"
  - "https://raw.githubusercontent.com/mirror/busybox/master/coreutils/tr.c"
  - "https://raw.githubusercontent.com/mirror/busybox/master/coreutils/timeout.c"
  - "https://httpd.apache.org/docs/2.4/mod/mod_log_config.html"
  - "https://nginx.org/en/docs/http/ngx_http_log_module.html"
  - "https://about.gitlab.com/blog/postmortem-of-database-outage-of-january-31/"
  - "https://blog.cloudflare.com/details-of-the-cloudflare-outage-on-july-2-2019/"
  - "https://www.brendangregg.com/USEmethod/use-linux.html"
---

# Incident One Liner Cookbook

> [!summary] Claim
> An incident one-liner is a read-only, bounded, deterministic pipeline whose every stage is chosen for what the least capable box in your fleet and the most hostile line in your logs will do to it, not for how short it is.

Part of [Reference](README.md) in [Shell and Unix Engineering](../README.md).

## TL;DR

- Mechanism: a recipe is a pipeline of forked processes joined by pipes (POSIX.1-2024 XCU 2.9.2), so it is concurrent, it ends early when a reader exits, and its status is the last stage's unless `pipefail` is on.
- Rule: read-only source, one record per line, aggregate with `awk` or `sort`, pin `LC_ALL=C` and a second sort key so ties are deterministic, and bound the output with `head -n` and the work with `tail -n` or `timeout`.
- Trap: the one-liner that looks right on your laptop is wrong on the incident box, because of field positions in quoted logs, locale collation, `uniq -c` padding, `find` unit rules, or an option that is GNU-only.
- Portability: POSIX.1-2024 specifies `find -print0`, `-newer`, `-size` in 512-byte blocks, `du -kx`, `df -P`, `ps -o`, `timeout`, and `readlink`, but not `date -d`, `find -mmin`, `sort -s`, a `ps -o` process-state specifier (state appears only as the `S` column of the XSI `-l` long listing), `pgrep`, or `mktemp`.
- When not to use it: when the answer must be reproducible, shared, or run unattended, write the tested script ([[Runbooks-as-Tested-Scripts]]), and when the answer needs percentiles across hosts or time, read the metrics system, because a log tail on one host cannot give it.

## Mental model

```mermaid
flowchart LR
  Q["Question<br/>who, what, where, when"] --> S["Read-only source<br/>log text, /proc, find, du, ps"]
  S --> X["Extract<br/>awk or grep, one record per line"]
  X --> A["Aggregate<br/>awk hash, or sort then uniq"]
  A --> R["Rank deterministically<br/>LC_ALL=C and an explicit tie key"]
  R --> B["Bound<br/>head -n, tail -n, timeout"]
  B --> D["Decision<br/>mitigate, escalate, or ask a sharper question"]
  H["Hostile or drifting data<br/>escapes, locale, utility flavor, wrong host"] -.-> X
  H -.-> R
  H -.-> B
```

The question picks a source that cannot change the system, and the extractor turns that source into one record per line.
The aggregator collapses records to counts or extremes, and the ranking step makes the result identical on the next run and on the next machine.
The bound at the end limits the output you must read, and the `tail -n` or `timeout` earlier in the pipe limits the work the host must do while it is already struggling.
The dotted arrows are the three places a one-liner is silently wrong: the extractor sees data it did not expect, the ranker sorts under a different locale or utility, and the bound is missing so the recipe hurts the host it is diagnosing.

## How it works

### Every recipe is a pipeline, so it inherits pipeline mechanics

- The shell connects the standard output of each command to the standard input of the next "as if by creating a pipe", and waits for the last command, and "may also wait for all commands" (POSIX.1-2024 XCU 2.9.2).
- Each stage is its own process, forked and then exec'd, and the stages run concurrently; the pipe buffer between them is 65,536 bytes by default on Linux since 2.6.11 (pipe(7), man-pages as fetched 2026-11-29), so a fast writer blocks when a slow reader falls behind.
- When the reader exits, the next `write` to the pipe fails with `EPIPE` and the kernel also sends `SIGPIPE` (POSIX.1-2024 XSH write, ERRORS); this is why `... | head -n 10` ends a pipeline early, and why the upstream stage's status is the signal.
- Bounding output is not bounding work: `sort` must read all of its input before it writes a line, so a `head` after `sort` saves you reading, not the host's CPU and disk; put `tail -n N` or a `find` limit before the expensive stage.
- The status of the pipeline is the last command's, unless `set -o pipefail` is on, in which case it is the last non-zero status (POSIX.1-2024 XCU 2.9.2, exit status table); the shell reads the option when the pipeline starts, so `cmd | set -o pipefail` has no effect on that pipeline.
- A stage killed by `SIGPIPE` reports 141 in most shells, 269 in ksh93, and 397 in yash under `pipefail` (measured in the shell matrix, 2026-10); a recipe that tests `$?` for 141 must be written per family ([[Signals-Exit-Codes-and-Limits]], [[pipefail-and-PIPESTATUS]], [[SIGPIPE-and-EPIPE]]).

### Counting and ranking: awk hash versus sort and uniq

- `awk '{ c[$k]++ } END { for (v in c) print c[v], v }'` makes one pass and holds one entry per distinct key, so memory grows with cardinality, not with input size.
- `for (v in c)` visits keys "in an unspecified order" (POSIX.1-2024 XCU awk), so every awk counting recipe must be followed by a sort, or two awks give two orders; the lab runs each recipe under every awk installed and compares to one expected text.
- `sort | uniq -c` is not required to hold the input in memory, because `sort` may spill to disk and merge (how implementations do it is in [[External-Merge-Sort]]), but `uniq` only compares adjacent lines ("Repeated lines in the input shall not be detected if they are not adjacent", POSIX.1-2024 XCU uniq), so omitting the `sort` silently undercounts ([[uniq-and-Counting]]).
- The ranking sort is `LC_ALL=C sort -k1,1nr -k2`: key 1 is the count in numeric reverse order and key 2 (the rest of the line) breaks ties in ascending byte order.
- `-n` is defined as an initial numeric string with an optional radix character "as defined in the current locale" (POSIX.1-2024 XCU sort), so the radix character is a locale variable too; `LC_ALL=C` removes that variable as well as the collation one ([[Locale-and-LC_ALL]], [[LC_ALL-C-for-Speed]]).
- Ties are not random but locale-dependent: POSIX orders lines that compare equal "as if none of the options -d, -f, -i, -n, or -k were present (but with -r still in effect ...)", and "the order in which lines that still compare equal are written is unspecified" (POSIX.1-2024 XCU sort).
- Where the locale has no total ordering, lines that collate equally are "further compared byte-by-byte using the collating sequence for the POSIX locale" (POSIX.1-2024 XCU sort).
- The collating sequence itself decides the visible order: the same four lines rank `a A b B` under `en_US.UTF-8` and `A B a b` in the C locale, as measured on macOS 27.3 on 2026-11-29 ([[sort-Keys-and-Stability]]).
- POSIX specifies no stable-sort flag: the rationale says an implementation "provides a stable sort option as an extension (usually -s)" (POSIX.1-2024 XCU sort, RATIONALE), so a second key is the portable way to get determinism.
- `uniq -c` prints the count and a space, "%d %s" in POSIX.1-2024 XCU uniq, but implementations pad: GNU right-aligns the count in 7 columns and then writes one space (`writeline` in coreutils `src/uniq.c`, master as fetched 2026-11-29), BusyBox copies that with `printf("%7lu ", dups + 1)` (BusyBox `coreutils/uniq.c`, master mirror as fetched 2026-11-29), and macOS 27.3 pads to 4 columns (measured here); read the count with `read -r n rest`, which strips the padding.

### Percentiles: nearest rank, and what a log tail cannot say

- Sort the values ascending, number them 1 to N, and the nearest-rank P-th percentile is the value at rank `ceil(P * N / 100)`, clamped to the range 1 to N.
- In integer arithmetic that is `int((N * P + 99) / 100)`, which is exact because `N * P` is an integer; the awk in the lab computes it after `sort -n`, so an unsorted or lexicographically sorted input cannot change the answer.
- Nearest rank returns a value that was actually observed, which is the right property for latency: interpolating between a 10 ms and a 1000 ms sample invents a latency nobody experienced.
- With N = 100, rank 99 is the second-worst sample, so p99 cannot see a single outlier; the lab fixture of 99 samples at 10 ms and one at 1000 ms gives p99 = 10, p100 = 1000, and mean = 19.9.
- Percentiles are not additive: the p99 of two hosts is not the mean of their p99s, so a one-liner on one host's log tail can answer "is this host slow now" and cannot answer "what is the fleet's p99" (that needs raw samples or a histogram).

### Parsing text logs: tokens, quotes, and escape rules

- Field numbers from whitespace splitting move when a quoted field contains spaces: in `"GET /b?q=x y HTTP/1.1" 500`, the status is field 10, not field 9, and the naive `{ c[$9]++ }` histogram counts the string `HTTP/1.1"` as a status (lab test, asserted).
- Splitting on the double quote is stable: field 1 is everything before the request, field 2 is the request, and field 3 starts with the status, so `split($0, f, "\""); split(f[3], r, " "); r[1]` yields the status whatever the request or user agent contains.
- That holds only while the server never writes a raw quote inside a quoted field, and servers differ: nginx's default escaping writes `"` and `\` and bytes below 32 or above 126 as `\xXX` (nginx `ngx_http_log_module`, `escape=default`, as fetched 2026-11-29), so a quote never appears raw.
- Apache's `mod_log_config` writes `\xhh` for non-printable bytes but escapes `"` and `\` by prepending a backslash, and writes whitespace in C notation (Apache httpd 2.4 `mod_log_config`, as fetched 2026-11-29), so a quote can appear as `\"` inside a quoted field.
- The lab's `status` recipe first rewrites every `\\` and then every `\"` to a placeholder, in that order, because `\\"` is an escaped backslash followed by a real closing quote; reversing the order mis-parses a request that ends in a backslash.
- A log line is attacker-influenced text: a client chooses the request line and user agent, so no one-liner on a text log is evidence of what the server saw unless the format escapes every delimiter ([[Log-Triage-Pipelines]], [[Hostile-Filenames]]).

### Files and disks: find, du, df, and the deleted-but-open file

- `find -size n[c]` compares "the file size in bytes, divided by 512 and rounded up to the next integer" to `n`, in bytes with the `c` suffix (POSIX.1-2024 XCU find); `+1` therefore means more than one block, so a 512-byte file does not match and a 513-byte file does (lab test, asserted).
- POSIX has no `-size 100M`: `M` and `G` suffixes are extensions, and the portable form is blocks (`-size +204800` is more than 100 MiB).
- `find -newer file` is "more recent" than the reference's modification time (POSIX.1-2024 XCU find), so a file with the same time as the reference does not match, and `touch -t` (POSIX.1-2024 XCU touch, whose time argument may omit the century and the seconds) makes a reference at any minute; this is the portable substitute for `-mmin`, which POSIX.1-2024 does not define (the `find` page has no `-mmin`).
- `-mtime n` is the integer division of the age in seconds by 86400, and the rationale states that `-atime 2` is true for access "from 72 hours to 48 hours ago" (POSIX.1-2024 XCU find, RATIONALE); therefore `-mtime +1` means 2 days old or more, and `-mtime -1` means under 24 hours.
- `find . ! -name . -prune -exec du -skx {} +` lists the immediate children, dotfiles included: `-prune` is always true and stops descent, `! -name .` skips the starting point, and `-exec ... {} +` batches the arguments (POSIX.1-2024 XCU find).
- The shell glob `*` does not match a leading period: "If a filename begins with a <period> ('.'), the <period> shall be explicitly matched by using a <period> as the first character of the pattern or immediately following a <slash> character" (POSIX.1-2024 XCU 2.14.3 Patterns Used for Filename Expansion), so `du -sk *` omits `.cache` and every other dotted directory, which is often where the space went.
- `du` reports 512-byte units by default and 1024-byte units with `-k`; `-s` is the per-operand total and `-x` stays on one device (POSIX.1-2024 XCU du); POSIX `du` has no depth option, so `du -d 1` and `--max-depth=1` are extensions.
- `df -P` guarantees one line per file system and, with `-k`, the header `Filesystem 1024-blocks Used Available Capacity Mounted on`; without `-k` the unit is 512-byte blocks (POSIX.1-2024 XCU df), so parse `df -Pk`, never bare `df`.
- A disk can be full while `du` finds nothing, because `unlink` removes a name, not the file: "If the name was the last link to a file but any processes still have the file open, the file will remain in existence until the last file descriptor referring to it is closed" (unlink(2), man-pages as fetched 2026-11-29).
- `du` walks directory entries, so it cannot see such a file, but `df` reports blocks the file system has allocated, so the two disagree by the size of the unlinked-but-open files ([[Inodes-and-Links]], [[Sparse-Files-and-Holes]]).
- On Linux each open descriptor is a symlink in `/proc/PID/fd/` whose `readlink` is the path, or `type:[inode]` for pipes and sockets (proc_pid_fd(5)).
- For an unlinked file the kernel appends the suffix in `d_path()`: its comment is `If the entry has been deleted the string " (deleted)" is appended`, followed by `Note that this is ambiguous`, and the code calls `prepend(&b, " (deleted)", 11)` (Linux `fs/d_path.c`, master as fetched 2026-11-29).
- The suffix is ambiguous because a live file can be named `x (deleted)`; the lab's `deleted` recipe therefore also prints the link count from `ls -lL` (0 for an unlinked inode, 1 for the live look-alike, as printed by GNU `ls` on Debian 13 and BusyBox 1.37.0 `ls` on Alpine 3.22, run by hand in the shell matrix containers 2026-11-29), which is the condition `lsof +L1` selects: "open files that have been unlinked" (lsof(8), as fetched 2026-11-29; [[lsof]], [[The-proc-Filesystem]]).

### Sockets without `ss`, `netstat`, or `lsof`

- A minimal container often has none of those tools but always has `/proc/net/tcp` and `/proc/net/tcp6` on Linux; the kernel documents them as "deprecated in favor of tcp_diag" and lists listening sockets before established ones (`Documentation/networking/proc_net_tcp.rst`, as fetched 2026-11-29).
- Each row is printed by `"%4d: %08X:%04X %08X:%04X %02X %08X:%08X %02X:%08lX %08X %5u %8d %llu ..."` (`get_tcp4_sock` in `net/ipv4/tcp_ipv4.c`, master as fetched 2026-11-29), so after the header the fields are `sl`, local `ADDR:PORT`, remote `ADDR:PORT`, state, queues, timer, retransmits, uid, timeout, inode.
- The port is hexadecimal (`%04X`), so `0016` is port 22, not 16, which is why the lab decodes it with a small awk `hex()` function instead of reading the digits.
- The state is the hexadecimal value of the kernel's enum (`include/net/tcp_states.h`): 01 ESTABLISHED, 02 SYN_SENT, 03 SYN_RECV, 04 FIN_WAIT1, 05 FIN_WAIT2, 06 TIME_WAIT, 07 CLOSE, 08 CLOSE_WAIT, 09 LAST_ACK, 0A LISTEN, 0B CLOSING, 0C NEW_SYN_RECV, and 0D BOUND_INACTIVE, which the header marks as a "Pseudo-state for inet_diag" (master as fetched 2026-11-29).
- To find the owner of a socket, match its inode against `socket:[inode]` links under `/proc/*/fd/` (proc_pid_fd(5)); that step is not exercised by the lab, because a test would need a listening socket, and it needs the privilege to read other users' descriptors ([[ss-and-Socket-States]]).
- The files show the network namespace of the reading process, so inside a container they list the container's sockets, not the host's: since Linux 2.6.25 `/proc/net` is a symbolic link to `/proc/self/net`, whose files "expose information for the network namespace" of the process (proc_pid_net(5), man-pages as fetched 2026-11-29), and in the shell matrix's Debian 13 image `/proc/net/tcp` held 0 rows in the container's own namespace and 2 rows under `--network host` (run by hand 2026-11-29).

### Processes, time, and snapshots

- POSIX `ps` takes `-A` (or `-e`), `-o format`, and, if every header is null (`-o pid= -o args=`), writes no header line (POSIX.1-2024 XCU ps), so `ps -A -o pid= -o args=` is the portable listing; the process-state letters that `ps aux` shows are not a POSIX `-o` format specifier (POSIX shows "The state of the process" only as the `S` column of the XSI `-l` long listing), and `pgrep` has no POSIX page.
- `ps -A -o args= | grep '[s]shd'` works because the bracket expression `[s]` matches the text `s`, while the literal argument `[s]shd` in grep's own command line contains `s]shd`, which the pattern cannot match; the lab proves this on a computed fixture, and the real race (whether `ps` sees the `grep` process at all) is unordered because the stages start concurrently.
- POSIX `date` has no way to parse a time: its synopsis is `date [-u] [+format]` plus a clock-setting form (POSIX.1-2024 XCU date), so epoch conversion is an extension that differs by userland.
- GNU `date` takes `-d @N` (its usage text shows `date --date='@2147483647'`) and uses `-r FILE` for a reference file (GNU coreutils `src/date.c`, master as fetched 2026-11-29); BusyBox takes `-d @seconds_since_1970` and `-r FILE` the same way (BusyBox `coreutils/date.c`); macOS 27.3 rejects `-d @0` with "illegal option -- d", and its usage line reads `-r filename|seconds`: a numeric operand is taken as seconds even when a file of that name exists in the current directory (measured here 2026-11-29); GNU coreutils 9.7 and BusyBox 1.37.0 both convert `-d @0` and fail `-r 0` with "No such file or directory" (run by hand in the shell matrix containers, 2026-11-29).
- The lab's `epoch` recipe tries `date -u -d @N` and falls back to `date -u -r N`, and it asserts that where `-d @N` works, `date -u -r 0` fails because `0` is read as a file name.
- `comm` expects inputs that "should be ordered in the current collating sequence", and "If the lines in both files are not ordered according to the collating sequence of the current locale, the results are unspecified" (POSIX.1-2024 XCU comm), so a snapshot diff sorts both files under the same `LC_ALL=C` first; the lab's `added` recipe uses temporary files from `mktemp -d` rather than `<(...)`, which POSIX sh lacks and yash implements as a redirection, not a substitution (shell matrix, 2026-10); `mktemp` itself has no POSIX.1-2024 page (HTTP 404 on 2026-11-29), so it is a de facto utility.
- `tail -f` is POSIX; `-F` (follow across rotation) is not in the POSIX synopsis, and `tail -r` appears in the POSIX.1-2024 synopsis (XCU tail).

### Bounding, and viewing hostile text

- POSIX.1-2024 specifies `timeout [-fp] [-k time] [-s signal_name] duration utility` ("First released in Issue 8"), exit status 124 when the limit was reached, 125 for another error, and 126 or 127 when the utility was found but could not be executed or was not found (POSIX.1-2024 XCU timeout); macOS 27.3 has `/usr/bin/timeout` (listed here 2026-11-29), and GNU coreutils 9.7 returned 124 for `timeout 1 sleep 3` (Debian 13, run by hand 2026-11-29).
- BusyBox 1.37.0 does not: its `timeout` execs the utility in its own process and has a grandchild kill that process (`coreutils/timeout.c`, master mirror as fetched 2026-11-29), so on expiry the shell sees the utility's signal status, 143 after a "Terminated" message for `SIGTERM` (Alpine 3.22, run by hand 2026-11-29), and its option string `+s:k:` has no `-f` or `-p`; a recipe should therefore test for 124 and, on BusyBox, for 128 + the signal number ([[timeout]], [[Timeouts-in-Scripts]]).
- A log can carry terminal control sequences, so printing it raw is an input to the terminal; `LC_ALL=C tr -d '\000-\010\013-\037\177'` deletes C0 controls and DEL but keeps tab and newline, and POSIX `tr` defines `\octal` sequences with ranges (POSIX.1-2024 XCU tr; BusyBox `tr.c` `expand` resolves an escaped range end) ([[Terminal-Escape-Injection]]).
- That filter keeps bytes at or above 0x80 on purpose, because deleting them would corrupt UTF-8 text; the lab asserts that `caf` plus the two bytes of e-acute survive, and it does not claim to neutralize 8-bit C1 controls on a non-UTF-8 terminal.

## Numbers and limits

| Quantity | Value | Source and date |
|---|---|---|
| Default pipe capacity, Linux | 65,536 bytes (16 pages of 4096) | pipe(7), man-pages, fetched 2026-11-29 |
| `PIPE_BUF`, Linux | 4096 bytes; POSIX minimum 512 | pipe(7), fetched 2026-11-29 |
| `getconf PIPE_BUF /`, macOS 27.3 | 512 | measured by hand on this machine, 2026-11-29 |
| macOS pipe buffer | starts at 16 KiB and grows to 64 KiB | measured in the shell matrix, 2026-10 |
| `find -size` unit | 512 bytes, rounded up | POSIX.1-2024 XCU find |
| `du` units | 512 bytes by default, 1024 with `-k` | POSIX.1-2024 XCU du |
| `df -P` header | `1024-blocks` with `-k`, `512-blocks` without | POSIX.1-2024 XCU df |
| `uniq -c` prefix, GNU | count right-aligned in 7 columns, then one space | coreutils `src/uniq.c` `writeline`, fetched 2026-11-29 |
| `uniq -c` prefix, BusyBox | `%7lu ` | BusyBox `coreutils/uniq.c`, mirror fetched 2026-11-29 |
| `uniq -c` prefix, macOS 27.3 | 4 columns, then one space (`   2 a`) | measured by hand on this machine, 2026-11-29 |
| Nearest-rank index | `int((N*P+99)/100)`, clamped to 1..N | derived above; lab asserts p90, p95, p99, p100 |
| p99 of 99 x 10 ms plus 1 x 1000 ms | 10 (mean 19.9, p100 1000) | lab test, asserted |
| TCP state `LISTEN` in `/proc/net/tcp` | `0A` (decimal 10) | `include/net/tcp_states.h`, fetched 2026-11-29 |
| `timeout` exit status on expiry | 124 (GNU coreutils 9.7 agrees); BusyBox 1.37.0 gives 143 for the default `SIGTERM` | POSIX.1-2024 XCU timeout; Debian 13 and Alpine 3.22 containers, run by hand 2026-11-29 |
| Data removed before the engineer stopped the command, GitLab 2017 | about 300 GB | GitLab postmortem, 2017-02-10 |
| Lab result | 21 of 21 tests passed once, with `LAB_SHELL=sh` resolving to bash 5.3.15, awk 20200816 (one true awk) and gawk, macOS 27.3 | run by hand 2026-11-29, and rerun once by the verifier the same day with the same result; the Linux branch of the `deleted` test did not run (no `/proc`), but the `deleted` recipe itself gave the expected link counts when run by hand in the Debian 13 and Alpine 3.22 containers |

## Portability

Shell families, restricted to behavior this topic depends on; every row cites the shell matrix (macOS host, Alpine 3.22, Debian 13, 2026-10) or a fetched source.
The lab script uses only POSIX constructs, but its test suite was run under one shell here, so the per-family cells below state known divergences that the recipes were written around, not results of running the cookbook in each shell; only the `deleted` recipe was also run by hand, under dash on Debian 13 and BusyBox ash on Alpine 3.22.

| Shell | Behavior that shapes a recipe | Source |
|---|---|---|
| POSIX sh | Pipeline status is the last command's; `pipefail` is specified | POSIX.1-2024 XCU 2.9.2 |
| macOS bash 3.2 | `/bin/sh` is bash 3.2.57 in POSIX mode; `/bin/bash --version` here reports 3.2.57 | shell matrix; measured here 2026-11-29 |
| current bash | The lab's 21 tests passed under bash 5.3.15 invoked as `sh` | run by hand 2026-11-29 |
| zsh, native | Unquoted parameter expansions are not field split, so every recipe quotes its expansions | shell matrix, 2026-10 |
| zsh `--emulate sh` | Field splits like POSIX sh | shell matrix, 2026-10 |
| dash 0.5.12 | No `$'...'`, so a control byte goes to `tr` as `'\033'`, never `$'\033'` | shell matrix, 2026-10 |
| ksh93 | A signal-killed stage reports 256 + N; ksh93u+m 1.0.10 connects stages with sockets, so a pipe-reading recipe sees `socket:[...]` | shell matrix, 2026-10 |
| mksh | Forks the last command of `sh -c 'a; b'`; `disown` is absent | shell matrix, 2026-10 |
| yash 2.58.1 | 384 + N for signals (397 for `SIGPIPE` under `pipefail`); `<(cmd)` is a redirection | shell matrix, 2026-10 |
| posh 0.14.1 | `"$@"` aborts under `set -u` with no arguments; no `alias`; no `$'...'` | shell matrix, 2026-10 |
| BusyBox ash 1.37.0 | Execs the last command of `sh -c 'a; b'`; `$'...'` lacks `\e` and `\c` | shell matrix, 2026-10 |

Utilities, with the implementation named in each cell.
GNU cells were run by hand in the shell matrix's Debian 13 image (coreutils 9.7, findutils 4.10.0) and BusyBox cells in its Alpine 3.22 image (BusyBox 1.37.0, every utility below an applet), once each on 2026-11-29.
The uutils column is omitted because no uutils instance was available to run; see [[Four-Userlands-GNU-BSD-BusyBox-uutils]] for that userland.

| Construct | POSIX.1-2024 | macOS 27.3 (measured here) | GNU | BusyBox |
|---|---|---|---|---|
| `sort -k1,1nr -k2` | specified | lab passes | same order as macOS (run) | same order as macOS (run) |
| `sort -s`, `-h`, `-V` | not specified (rationale calls `-s` an extension) | all three accepted; `-h` and `-V` order `2K 1M` and `1.9 1.10` (run) | all three accepted, same orders (run) | all three accepted, same orders (run) |
| `uniq -c` padding | `%d %s` | 4 columns | 7 columns (source and run) | 7 columns (source and run) |
| `find -newer`, `-size +N`, `-prune`, `-exec {} +` | specified | lab passes | `-newer` strict, `-size +1` skips 512 bytes, `-prune` form runs (run) | same as GNU (run) |
| `find -print0` | added by Austin Group defect 243 | not exercised | writes a null byte (run) | writes a null byte (run) |
| `find -mmin` | absent | not exercised | accepted (run) | accepted (run) |
| `date -d @N` | absent | illegal option | converts (documented example in `date.c`, and run) | converts (documented in `date.c`, and run) |
| `date -r` | absent | takes seconds; usage reads `-r filename\|seconds`, and a numeric operand is seconds even if such a file exists | takes a file; `-r 0` fails (run) | takes a file; `-r 0` fails (run) |
| `du -skx`, `df -Pk` | specified | `du` lab passes, `df` not run | `du` form runs; `df -Pk` header matches POSIX (run) | same as GNU (run) |
| `tr -d '\000-\010...'` | octal ranges specified | lab passes | deletes ESC, keeps UTF-8 bytes (run) | same as GNU (run); `expand` resolves escaped range ends |
| `readlink` | specified (first released in Issue 8) | not exercised (only the Linux branch of `deleted` calls it) | used by the `deleted` recipe, which ran | used by the `deleted` recipe, which ran |
| `timeout` | specified (first released in Issue 8) | present at `/usr/bin/timeout` | 124 on expiry (run) | 143 on expiry, no `-f` or `-p` (run and source) |
| `mktemp -d` | no page | lab passes | creates a directory (coreutils, run) | applet present |
| `awk` hash order | unspecified | lab sorts after counting | gawk on Debian 13 listed `A B x y 9 10 a b c zz aa` for the input `b a c 10 9 aa B A zz y x` (run) | BusyBox awk (Debian 13 and Alpine 3.22) listed `zz A B 10 a b c aa 9 x y` for the same input (run); mawk and original-awk on Debian 13 gave two further orders, so no two awks agreed except BusyBox with itself |

The lab runs each awk recipe under every installed awk; the integrator's matrix (Debian with mawk, gawk, original-awk, BusyBox awk) fills the awk dimension on Linux.

## Worked example

Lab: [lab](../labs/27-incident-one-liner-cookbook/)

Run it with `bats labs/27-incident-one-liner-cookbook/cookbook.bats`, and set `LAB_SHELL` to run the script under another shell.
The fixture is the access log the test writes, six lines in combined format, one with a space inside the request, one with an escaped quote, and one that ends in an escaped backslash:

```text
203.0.113.7 - - [29/Nov/2026:10:15:03 +0000] "GET /a HTTP/1.1" 200 512 "-" "curl/8.5.0"
203.0.113.7 - - [29/Nov/2026:10:15:41 +0000] "GET /b?q=x y HTTP/1.1" 500 12 "-" "Mozilla/5.0 (X11; Linux x86_64) Gecko/20100101"
198.51.100.9 - - [29/Nov/2026:10:16:02 +0000] "GET /c HTTP/1.1" 200 7 "-" "-"
198.51.100.9 - - [29/Nov/2026:10:16:09 +0000] "GET /a\"b HTTP/1.1" 404 9 "-" "-"
192.0.2.1 - - [29/Nov/2026:10:16:30 +0000] "GET /e\\" 200 3 "-" "-"
203.0.113.7 - - [29/Nov/2026:10:17:00 +0000] "GET /a HTTP/1.1" 200 512 "-" "curl/8.5.0"
```

Simplified excerpt of `cookbook.sh` (the modes the first outputs come from, dedented):

```sh
rank() {
  LC_ALL=C sort -k1,1nr -k2 | head -n "$1"
}

# topn FIELD N
awk -v k="$1" '{ c[$k]++ } END { for (v in c) print c[v], v }' | rank "$2"

# status
awk '{ gsub(/\\\\/, "_"); gsub(/\\"/, "_"); split($0, f, "\""); split(f[3], r, " "); c[r[1]]++ } END { for (v in c) print c[v], v }' | rank 20

# pct P
LC_ALL=C sort -n | awk -v p="$1" '{ v[NR] = $1 } END { i = int((NR * p + 99) / 100); if (i < 1) i = 1; if (i > NR) i = NR; print v[i] }'
```

Expected output, which the lab asserts (the first block is `cookbook.sh topn 1 10 <access.log`, the second `cookbook.sh status <access.log`, the third the naive `awk '{ c[$9]++ }'` histogram):

```text
3 203.0.113.7
2 198.51.100.9
1 192.0.2.1

4 200
1 404
1 500

3 200
1 3
1 404
1 HTTP/1.1"
```

The tail-hides-the-outlier fixture is 99 lines of `10` and one line of `1000`:

```text
cookbook.sh pct 99 <lat      ->  10
cookbook.sh pct 100 <lat     ->  1000
cookbook.sh mean <lat        ->  19.9
```

The socket recipes read a synthetic file in the kernel's `/proc/net/tcp` row format (the test builds each row in the layout of the format string quoted above) and print:

```text
cookbook.sh tcpstates tcp tcp6   ->  4 LISTEN / 3 TIME_WAIT / 2 ESTABLISHED / 1 UNKNOWN_FF
cookbook.sh listen tcp tcp6      ->  22 0 22222 / 22 0 66666 / 80 33 33333 / 8080 1000 11111
```

The file recipes assert that `bigger 1` matches a 513-byte file but not a 512-byte one, that `recent` skips a file whose time equals the reference's, and that `sizes` ranks `./.hid`, then `./-n`, so a dotted directory and a file named like an option are both found.
The `deleted` test opens one file, unlinks it, opens a live file named `live (deleted)`, and expects the two to differ only in the link-count column (`0` and `1`); it ran only its no-`/proc` branch on the macOS host here, and its Linux branch is for the integrator's matrix; run by hand in the Debian 13 and Alpine 3.22 containers on 2026-11-29, the recipe printed `3 0 /tmp/gone (deleted)` and `4 1 /tmp/live (deleted)` (tab-separated) in both.

## Pitfalls

> [!warning] The one-liner that mutates the wrong host
> Trigger: a destructive command is typed into a shell that is not the one you think it is, under incident pressure.
> Symptom: GitLab's 2017 outage began when an engineer "proceeds to wipe the PostgreSQL database directory, errantly thinking they were doing so on the secondary", but on the primary, after which "around 300 GB of data had already been removed" (GitLab postmortem, 2017-02-10).
> Fix: make every cookbook recipe read-only, print `hostname` before anything that mutates, run a dry listing first, and route deletions through [[Safe-rm-and-Destructive-Operations]] and [[Dry-Run-and-Apply]].

> [!warning] The mean hides the tail and p99 can hide the outlier
> Trigger: summarizing latency from a log sample with an average, or with p99 of fewer than 100 samples.
> Symptom: 99 requests at 10 ms and one at 1000 ms give mean 19.9, p99 10, and p100 1000, so each statistic tells a different story (lab test, asserted).
> Fix: print count, p50, p99, and max together, say how many samples there are, and never average percentiles across hosts.

> [!warning] Field-number parsing of a quoted log
> Trigger: `awk '{ print $9 }'` on a combined-format log whose request or user agent contains a space.
> Symptom: the histogram contains `HTTP/1.1"` and `3` as "statuses" (lab test, asserted), and a client can shift fields on purpose by choosing its request line.
> Fix: split on the quote, rewrite `\\` and `\"` first when the server is Apache, and prefer a structured log format over a text one ([[Log-Triage-Pipelines]]).

> [!warning] Ranking that depends on the locale
> Trigger: `sort | uniq -c | sort -rn | head` run on two machines with different `LANG`.
> Symptom: ties and case-mixed keys come out in different orders (`a A b B` under `en_US.UTF-8` on macOS 27.3, `A B a b` in the C locale, both measured 2026-11-29), and a report diffed between hosts shows changes that are not there.
> Fix: pin `LC_ALL=C` and add an explicit second sort key ([[sort-Keys-and-Stability]], [[Locale-and-LC_ALL]]).

> [!warning] Parsing the raw `uniq -c` column
> Trigger: `uniq -c | cut -c1-7` or `awk -F' '` on the padded count.
> Symptom: the count is read wrongly or empty, because GNU and BusyBox pad to 7 columns and macOS to 4 (sources and measurement above).
> Fix: read it with `while read -r n rest`, or count in awk and never print a padded column.

> [!warning] `find` units and day arithmetic
> Trigger: `find -size +1`, `-size 100M`, or `-mtime +1`.
> Symptom: `+1` is more than 512 bytes, not more than 1 KiB (a 513-byte file matches, lab test); `100M` is not POSIX; and `-mtime +1` means two days old or more, while `-mtime 2` is the 24-hour period from 72 to 48 hours ago (POSIX.1-2024 XCU find rationale).
> Fix: use `-size +N` in blocks or `N` with `c` for bytes, make a `touch -t` reference and `-newer` for minutes, and say the day arithmetic aloud before pasting a deletion.

> [!warning] `du` and `df` disagree, or `du -sk *` misses the space
> Trigger: a full disk where `du` of the visible tree is small.
> Symptom: either the space is in a dotted directory the glob skipped (POSIX.1-2024 XCU 2.14.3), or a process holds an unlinked file open (unlink(2)), so `df` counts blocks that no directory entry names.
> Fix: use the `find . ! -name . -prune -exec du -skx {} +` form, then list unlinked-but-open files with the `deleted` recipe or `lsof +L1`; do not delete the process's log on the disk blindly, restart or signal the owner so it reopens the file ([[lsof]]).

> [!warning] The suffix ` (deleted)` is not proof
> Trigger: treating any `/proc/PID/fd` target ending in ` (deleted)` as an unlinked file.
> Symptom: the kernel's own comment says "Note that this is ambiguous", and a live file named `live (deleted)` is listed too (lab test, Linux branch; reproduced by hand in the Debian and Alpine containers, 2026-11-29).
> Fix: also check the link count (`ls -lL` shows 0 for an unlinked inode) before acting.

> [!warning] A date flag that means something else
> Trigger: `date -r 1000000000` copied between macOS and Linux.
> Symptom: on macOS it converts seconds, and on GNU and BusyBox `-r` names a file, so the command fails or, worse, reads a file called `1000000000` that happens to exist (the lab asserts the failure wherever `-d @N` works, and GNU coreutils 9.7 and BusyBox 1.37.0 both failed `date -u -r 0` with "No such file or directory" when run by hand, 2026-11-29).
> Fix: use the lab's `epoch` fallback, or `date -u -d @N` where it exists, and name the userland in the runbook ([[date-and-Time-Zones]], [[Four-Userlands-GNU-BSD-BusyBox-uutils]]).

> [!warning] A backtracking regex in the one-liner
> Trigger: running an unreviewed pattern with a backtracking engine over a large or adversarial input.
> Symptom: Cloudflare's 2019-07-02 outage came from a WAF rule whose regular expression "backtracked enormously and exhausted CPU", on an engine with "no mechanism to protect against a runaway expression" (Cloudflare postmortem); a pattern with nested `.*` run through a backtracking engine can burn a host that is already sick.
> Fix: prefer `grep -F` and anchored extended expressions, bound the scan with `timeout` and `tail -n`, and read [[ReDoS]] and [[Regex-Engines-NFA-DFA-and-Backtracking]] before pasting a clever pattern.

> [!warning] Printing hostile text to a terminal
> Trigger: `cat` or `tail -f` of a log that includes client-controlled bytes.
> Symptom: escape sequences reach the terminal emulator, which can move the cursor, rewrite earlier lines, or set the window title.
> Fix: pass the log through the `sanitize` recipe before it reaches a terminal, and see [[Terminal-Escape-Injection]].

> [!warning] A buffered pipe in a live tail
> Trigger: `tail -f app.log | grep ERROR | awk ...` shows nothing for minutes.
> Symptom: the middle stage buffers its output in blocks because its output is a pipe, not a terminal.
> Fix: flush per line (`fflush()` in awk, which POSIX.1-2024 added through Austin Group defect 634, or the tool's line-buffer option) as described in [[stdio-Buffering-and-stdbuf]].

## Security and robustness

- Read-only by default: a recipe writes to standard output, creates files only in a directory from `mktemp -d` (and removes it), and never takes a path from an argument and then deletes it.
- Treat every log line as attacker-influenced: a client controls request lines and user agents, a tenant controls file names ([[Hostile-Filenames]]), and a log pasted into a ticket can carry a secret, so redact before sharing and keep secrets out of arguments, where `ps` shows them ([[Secrets-in-argv-env-and-History]]).
- Do not make the incident worse: scanning a deep tree on a host that is thrashing costs I/O it does not have, so use `find -xdev` (POSIX) or `du -x`, run heavy recipes under `nice` and `ionice` ([[nice-ionice-and-Priorities]]), and bound them with `timeout`.
- Bound output and work separately: `head -n` limits what you read, `tail -n` and `timeout` limit what the host does.
- Quote and prefix: pass `./name` or `--` before any name from the data, and use `-print0` or `-exec ... {} +` in place of parsing `ls` ([[find-print0-and-exec-Plus]], [[Argument-Injection-and-Double-Dash]]).
- Never put a credential-shaped string in an example or a fixture; use an obviously invalid placeholder with hyphens.
- Record what you ran: paste the command and its output into the incident timeline, because a one-liner you cannot reproduce is not evidence in a postmortem.

## The principal's view

The decision is how much to trust the shell during an incident.
A one-liner is the fastest way to generate a hypothesis from raw text and kernel state, and the weakest way to prove one: it samples one host, one log tail, and one moment, and it is exactly as portable as its least portable flag.
The cost of the fast answer is that its failure modes are silent: a wrong field, a locale, a padded column, or a missing `sort` gives a plausible number.

My policy is three tiers.
Tier one is the cookbook: a short list of recipes that are read-only, bounded, and tested on the userlands you actually run (GNU, BSD and macOS, BusyBox), kept in the runbook next to the alert, as this note's lab does.
Tier two is a tested script ([[Runbooks-as-Tested-Scripts]]) for anything that mutates, runs unattended, runs on a schedule, or exceeds about twenty lines, because at that size the one-liner's advantage, that you can read it at a glance, is gone.
Tier three is the metrics and tracing system, which is where percentiles across hosts, rates over time, and saturation belong: Gregg's USE method asks for "utilization, saturation and errors" per resource (USE Method, as fetched 2026-11-29), and a pipeline over a log cannot see saturation on a host that cannot write the log.

Use a different tool when the data is JSON (`jq`, see [[sed-awk-and-jq-Quick-Reference]]), when the file is larger than what a single pass should touch on a sick host, when the logic needs state across lines that awk makes unreadable, or when correctness has to survive a hostile client: then use a structured format and a real language ([[When-to-Stop-Writing-Shell]], [[Shell-Cost-Model]]).
The trade-off is speed now against evidence later, and the discipline is to leave every incident with the recipes that worked promoted into the tested set and the ones that misled you deleted.

## Interview questions

> [!question] L5: Why does `sort | uniq -c | sort -rn | head` give a different order for equal counts on two machines?
>
> > [!success]- Answer
> > `sort -rn` compares only the numeric count, and POSIX orders lines that compare equal by a last-resort comparison of the whole line, with `-r` still applied.
> > That comparison uses the locale's collating sequence, so `en_US.UTF-8` and the C locale rank `a`, `A`, `b`, `B` differently.
> > POSIX also says the order of lines that still compare equal is unspecified.
> > Pin `LC_ALL=C` and give an explicit second key, as in `sort -k1,1nr -k2`.
> >
> > Follow-up: Why not rely on `sort -s` for determinism?

> [!question] L5: Predict the output of `printf '%s\n' 10 9 100 | sort | head -n 1`, and of the same command with `sort -n`.
>
> > [!success]- Answer
> > Plain `sort` compares the lines as strings in the collating sequence, so `10`, `100`, `9` is the order and the first line is `10`.
> > With `sort -n` the numeric order is `9`, `10`, `100`, so the first line is `9`.
> > The same mistake in a percentile one-liner moves the answer to the wrong sample, which is why the lab's `pct` mode sorts numerically before it indexes.
> >
> > Follow-up: Which part of the definition of `-n` depends on the locale besides collation?

> [!question] L5: `ps -ef | grep sshd` prints the grep itself. Fix it without `pgrep`, and explain why the fix works.
>
> > [!success]- Answer
> > Use `ps -ef | grep '[s]shd'`.
> > The pattern `[s]shd` matches the text `sshd`.
> > The `grep` process's own command line contains `[s]shd`, which has a `]` after the `s`, so the pattern cannot match it.
> > `pgrep` has no POSIX page, so this form works wherever `ps` and `grep` do.
> >
> > Follow-up: Why is whether the `grep` process shows up at all a race?

> [!question] L6: Debug this script: `du -sk * | sort -rn | head -5` reports a small total on a full disk, and it fails on a directory whose name is `-n`.
>
> > [!success]- Answer
> > The glob `*` does not match names that begin with a period (POSIX.1-2024 XCU 2.14.3), so dotted directories such as `.cache` are never measured.
> > A name that begins with `-` is passed to `du` as an option.
> > Use `find . ! -name . -prune -exec du -skx {} +`, which lists every child with a `./` prefix, stays on one device with `-x`, and batches with `+`.
> > Add `LC_ALL=C` and a second sort key so the ranking is stable.
> >
> > Follow-up: The numbers still do not add up to `df`; what is left?

> [!question] L6: `df` says 100% used, `du` says 40%. What happened, and how do you find it without `lsof`?
>
> > [!success]- Answer
> > A process holds a file open after its last name was removed, so the blocks stay allocated (unlink(2)) while no directory entry leads `du` to them.
> > On Linux, loop over `/proc/PID/fd/*`, `readlink` each, and select targets ending in ` (deleted)` (`d_path()` appends it).
> > Check the link count with `ls -lL`, because a live file can be named `x (deleted)`.
> > Free the space by making the owner close or reopen the file, not by deleting anything else.
> >
> > Follow-up: What is the risk of truncating the file through `/proc/PID/fd/N`?

> [!question] L6: There is no `ss`, `netstat`, or `lsof` in the container. How do you list listening ports and who owns them?
>
> > [!success]- Answer
> > Read `/proc/net/tcp` and `/proc/net/tcp6`: field 4 is the state in hex, `0A` is `LISTEN`, and field 2 is `ADDR:PORT` with the port in hex (`%04X`).
> > Decode the port in awk, since POSIX awk has no hex conversion, and take the inode from field 10.
> > Match the inode against `socket:[inode]` links under `/proc/*/fd/` to find the process.
> > The interface is deprecated in favor of `tcp_diag`, and it shows only the reader's network namespace.
> >
> > Follow-up: Why does `0016` mean port 22 and not port 16?

> [!question] L6: Under `set -o pipefail`, `big_producer | head -n 1` returns non-zero in a script that "worked". Why, and what do you do?
>
> > [!success]- Answer
> > `head` exits after one line, the producer's next `write` gets `EPIPE` and `SIGPIPE` (POSIX.1-2024 XSH write), and with `pipefail` the pipeline status is the last non-zero status, usually 141.
> > The status is a signal number plus a shell-specific offset: 141 in most shells, 269 in ksh93, and 397 in yash under `pipefail` (shell matrix, 2026-10).
> > Either read the producer to the end, treat the signal status as success for that stage, or check `PIPESTATUS` where the shell has it.
> >
> > Follow-up: Why does `head` after `sort` not make the sort cheaper?

> [!question] L7+: Your team keeps a wiki page of incident one-liners. What is your policy for what stays one-liners and what must become scripts?
>
> > [!success]- Answer
> > A recipe stays a one-liner only while it is read-only, bounded, deterministic under `LC_ALL=C`, and short enough to read at a glance.
> > It becomes a tested script when it mutates, runs unattended, needs state, or needs different flags per userland, because then it needs tests per userland and a place to review changes.
> > Each recipe carries the userland and shell it was proven on, and the page has a dated review.
> > Anything that needs percentiles across hosts or saturation moves to the metrics system.
> >
> > Follow-up: How do you test a recipe against GNU, BSD and macOS, and BusyBox without three machines?

> [!question] L7+: A customer claims their requests never reached you; your log one-liner shows nothing. What could make the one-liner lie?
>
> > [!success]- Answer
> > Unescaped delimiters let a client shift fields, so the status or path lands in the wrong column.
> > Rotation or a buffered writer means the line is not in the file you are reading yet, and `tail -f` without `-F` can follow a rotated file.
> > A load balancer or CDN may have answered before the origin logged, and clock skew can place the event in another minute bucket.
> > Compare against a second source (balancer logs, traces) before concluding, and use a format that escapes every delimiter.
> >
> > Follow-up: What is the difference between Apache's and nginx's default escaping for a quote in the request line?

> [!question] L7+: Why can you not compute a fleet p99 by averaging per-host p99 values from log one-liners, and what do you do instead?
>
> > [!success]- Answer
> > A percentile is a rank statistic, so it is not linear: the average of two hosts' p99s is not the p99 of their combined samples, and with a skew in traffic it can be far off.
> > You need the raw samples or a mergeable summary such as fixed-bucket histograms, which add exactly.
> > A log one-liner is fine for one host's recent window, labelled with its sample count.
> > For the fleet, query the metrics system that keeps histograms.
> >
> > Follow-up: At what sample count does the nearest-rank p99 stop being able to see a single outlier?

## Related

Prerequisites: [[sed-awk-and-jq-Quick-Reference]]

Next: [[Shell-Reading-List]]

See also: [[Log-Triage-Pipelines]], [[Sixty-Second-Linux-Analysis]], [[Runbooks-as-Tested-Scripts]], [[lsof]], [[ss-and-Socket-States]], [[ps-and-Process-States]], [[strace-for-Incidents]], [[The-proc-Filesystem]], [[uniq-and-Counting]], [[sort-Keys-and-Stability]], [[find-Expressions]], [[find-print0-and-exec-Plus]], [[Locale-and-LC_ALL]], [[timeout]], [[mktemp]], [[Four-Userlands-GNU-BSD-BusyBox-uutils]], [[Userland-Portability-Traps]], [[Userland-Differences-Map]], [[Shell-Feature-Portability-Map]], [[Signals-Exit-Codes-and-Limits]], [[Hostile-Filenames]], [[Terminal-Escape-Injection]], [[ReDoS]], [[Safe-rm-and-Destructive-Operations]], [[awk-Implementations]]

## Further reading

- POSIX.1-2024 XCU 2.9.2 Pipelines, https://pubs.opengroup.org/onlinepubs/9799919799/utilities/V3_chap02.html - the exit status table, `pipefail`, and the rule that the shell waits for the last command.
- POSIX.1-2024 XCU `sort`, https://pubs.opengroup.org/onlinepubs/9799919799/utilities/sort.html - the key syntax, the last-resort comparison, and the rationale on stable sort.
- POSIX.1-2024 XCU `find`, https://pubs.opengroup.org/onlinepubs/9799919799/utilities/find.html - `-size`, `-newer`, `-mtime`, `-print0`, and the rationale for day arithmetic.
- POSIX.1-2024 XCU `timeout`, https://pubs.opengroup.org/onlinepubs/9799919799/utilities/timeout.html - the bound every recipe should carry, and exit status 124.
- Linux man-pages, `proc_pid_fd(5)`, https://man7.org/linux/man-pages/man5/proc_pid_fd.5.html - what a descriptor link contains for files, pipes, and sockets.
- Linux `fs/d_path.c`, https://git.kernel.org/pub/scm/linux/kernel/git/torvalds/linux.git/plain/fs/d_path.c - where ` (deleted)` is appended, and the comment that it is ambiguous.
- Linux `Documentation/networking/proc_net_tcp.rst`, https://git.kernel.org/pub/scm/linux/kernel/git/torvalds/linux.git/plain/Documentation/networking/proc_net_tcp.rst - the `/proc/net/tcp` row format and its deprecation.
- GNU coreutils `src/uniq.c`, https://raw.githubusercontent.com/coreutils/coreutils/master/src/uniq.c - the 7-column count padding in `writeline`.
- Apache httpd 2.4 `mod_log_config`, https://httpd.apache.org/docs/2.4/mod/mod_log_config.html - how quotes and control bytes are escaped in access logs.
- nginx `ngx_http_log_module`, https://nginx.org/en/docs/http/ngx_http_log_module.html - the default `\xXX` escaping.
- GitLab, "Postmortem of database outage of January 31", https://about.gitlab.com/blog/postmortem-of-database-outage-of-january-31/ - a primary account of a command run on the wrong host.
- Cloudflare, "Details of the Cloudflare outage on July 2, 2019", https://blog.cloudflare.com/details-of-the-cloudflare-outage-on-july-2-2019/ - a primary account of regular-expression backtracking exhausting CPU.
- Brendan Gregg, USE Method: Linux Performance Checklist, https://www.brendangregg.com/USEmethod/use-linux.html - utilization, saturation, and errors per resource.
