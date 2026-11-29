---
type: playbook
track: [sde, distinguished, low-latency]
level:
status: solid
last_reviewed:
sources:
  - "https://www.freedesktop.org/software/systemd/man/latest/journalctl.html"
  - "https://www.freedesktop.org/software/systemd/man/latest/systemd.journal-fields.html"
  - "https://www.freedesktop.org/software/systemd/man/latest/journald.conf.html"
  - "https://www.freedesktop.org/software/systemd/man/latest/systemd.time.html"
  - "https://www.freedesktop.org/software/systemd/man/latest/sd_journal_add_match.html"
  - "https://www.freedesktop.org/software/systemd/man/latest/sd_journal_open.html"
  - "https://www.freedesktop.org/software/systemd/man/latest/systemd-journald.service.html"
  - "https://systemd.io/JOURNAL_EXPORT_FORMATS/"
  - "https://systemd.io/JOURNAL_FILE_FORMAT/"
  - "https://github.com/systemd/systemd/blob/v262.2/src/journal/journalctl-filter.c"
  - "https://github.com/systemd/systemd/blob/v262.2/src/journal/journalctl.c"
  - "https://github.com/systemd/systemd/blob/v262.2/src/journal/journalctl-show.c"
  - "https://github.com/systemd/systemd/blob/v262.2/src/shared/logs-show.c"
  - "https://github.com/systemd/systemd/blob/v262.2/src/libsystemd/sd-journal/sd-journal.c"
  - "https://github.com/systemd/systemd/blob/v262.2/src/basic/unit-name.c"
  - "https://github.com/systemd/systemd/blob/v262.2/src/libsystemd/sd-journal/journal-internal.h"
  - "https://github.com/systemd/systemd/blob/v262.2/src/journal/journald-manager.c"
  - "https://github.com/systemd/systemd/blob/v262.2/src/systemd/sd-messages.h"
  - "https://github.com/systemd/systemd/blob/v262.2/README"
  - "https://github.com/uutils/coreutils/blob/main/Cargo.toml"
  - "https://pubs.opengroup.org/onlinepubs/9799919799/utilities/V3_chap02.html"
  - "https://pubs.opengroup.org/onlinepubs/9799919799/basedefs/V1_chap09.html"
  - "https://nvd.nist.gov/vuln/detail/CVE-2023-26604"
  - "https://nvd.nist.gov/vuln/detail/CVE-2018-16864"
  - "https://nvd.nist.gov/vuln/detail/CVE-2018-16865"
---

# journalctl Queries

> [!summary] Claim
> `journalctl` is a query planner over an indexed, structured log: a correct query names a trusted field, bounds the time or boot, and lets the AND-of-ORs match algebra do the filtering before any text is printed.

Part of [Observability and Incident Response](README.md) in [Shell and Unix Engineering](../README.md).

## TL;DR

- Mechanism: each entry is a set of `FIELD=value` pairs, and `journalctl` turns its options and arguments into `sd_journal_add_match()` calls, a four-level AND/OR tree that is evaluated against per-value indexes in the journal files.
- Rule: match on trusted fields (those starting with `_`, such as `_SYSTEMD_UNIT=`) or use `-u`, bound the query with `-b`, `-S` and `-U`, and print with `-o` and `--no-pager` when a program, not a person, reads the result.
- Trap: `-u nginx` is not `_SYSTEMD_UNIT=nginx.service`; it expands to several terms (PID 1 messages, coredumps, `OBJECT_` messages), while a bare `UNIT=` match can be forged by any local writer.
- Portability fact: `journalctl` exists only where systemd-journald runs (Linux); this note's lab models the match algebra and the export format in portable shell, awk and C, and was run on macOS, where no `journalctl` exists.
- When not to use it: for fleet-wide search, long retention or full-text analysis, ship the journal off the host (`-o export` to a collector) and query there; on one box, use `journalctl` only for the last boot's worth of data.

## Mental model

```mermaid
flowchart LR
  A["argv<br/>-u -p -b -S MATCH + MATCH"] --> B["option parse<br/>journalctl.c parse_argv"]
  B --> C["add_filters<br/>journalctl-filter.c"]
  C --> D["sd_journal match tree<br/>AND of OR of AND of OR"]
  E["journal files<br/>/var/log/journal and /run/log/journal"] --> F["DATA objects<br/>one per FIELD=value<br/>with entry arrays"]
  D --> G["iterate matching entries<br/>sd_journal_next"]
  F --> G
  G --> H["formatter<br/>short json export cat"]
  H --> I["pager or pipe<br/>stdout"]
```

The command line is parsed once and `add_filters()` turns each option into a group of matches that are joined by `sd_journal_add_conjunction()`, so every option is an AND with the others.
Inside a group, `sd_journal_add_disjunction()` starts a new OR term, and matches on the same field inside one term are alternatives.
The library walks the journal files, uses the per-value DATA objects and their entry arrays to find candidate entries without reading every entry, and returns the entries that satisfy the whole tree in order.
Only then does the formatter run, which is why a narrow match is cheap and a text search over `MESSAGE=` is not.

## How it works

### Entries are field sets, not lines

The journal stores each entry as a set of `FIELD=value` pairs, resembling an environment block but with binary-safe values and non-unique names allowed (systemd.journal-fields(7), as of 2026-11, systemd 262).
Three groups of fields matter for queries:

- User fields are passed by the client and are not validated by journald: `MESSAGE=`, `PRIORITY=`, `MESSAGE_ID=`, `SYSLOG_IDENTIFIER=`, `UNIT=`, `CODE_FILE=` and application fields.
- Trusted fields start with one underscore and are attached by journald from the kernel's view of the sender, so "cannot be altered by client code": `_PID=`, `_UID=`, `_COMM=`, `_EXE=`, `_SYSTEMD_UNIT=`, `_SYSTEMD_CGROUP=`, `_BOOT_ID=`, `_TRANSPORT=`, `_HOSTNAME=`.
- Address fields start with two underscores (`__CURSOR=`, `__REALTIME_TIMESTAMP=`, `__MONOTONIC_TIMESTAMP=`, `__SEQNUM=`) and exist only in serialized output; they cannot be used as matches.

The value of `_TRANSPORT=` tells you the path an entry took: `audit`, `driver`, `syslog`, `journal`, `stdout` or `kernel`.
For `stdout` entries, `_PID=` and `_UID=` describe the process that opened the stream, which may be a parent of the process that wrote the line: such entries "will contain credentials valid for a parent process" (systemd.journal-fields(7), `_PID=`).

### Matches: the four-level tree

`sd_journal_add_match()` takes `FIELD=value`, where the field name consists only of `0-9`, `A-Z` and `_` and may not start with two underscores (sd_journal_add_match(3)).
The implementation is `match_is_valid()` in `sd-journal.c`: it rejects `size < 2`, a leading `__`, any character before the first `=` outside `[A-Z0-9_]`, and an `=` at position zero (systemd v262.2 `src/libsystemd/sd-journal/sd-journal.c`, `match_is_valid`).
So `_systemd_unit=x` and `=x` fail with `Invalid argument`, and `A=` (an empty value) is valid.

The same file documents the tree in a comment inside `sd_journal_add_match()` (v262.2): level 0 is an AND term, level 1 OR terms, level 2 AND terms, level 3 OR terms, and level 4 the concrete matches.
That gives the rules the man page states in prose (journalctl(1)):

- Matches on different fields are ANDed.
- Matches on the same field are ORed.
- A separate word `+` ORs everything before it with everything after it.
- Options such as `-b` and `-u` are "logical AND" with the matches.

Because the same-field rule is implicit, `PRIORITY=3 PRIORITY=4` means "error or warning", and `_SYSTEMD_UNIT=a.service _SYSTEMD_UNIT=b.service` means "either unit".
The `+` separator splits a query into terms, and AND binds tighter than `+`: `_SYSTEMD_UNIT=nginx.service PRIORITY=6 + _SYSTEMD_UNIT=sshd.service` is "(nginx AND info) OR sshd" (the lab proves this).
A `+` at the start, at the end, or doubled is an error: `add_matches()` in `journalctl-filter.c` tracks `have_term` and reports `"+" can only be used between terms.` (v262.2).

An absolute path argument is not a match; `add_matches_for_path()` resolves it: an executable regular file adds `_EXE=<canonical path>`, a script adds `_COMM=<name truncated to TASK_COMM_LEN-1>` plus the interpreter's `_EXE=` unless the interpreter is a symlink, and a device node adds `_KERNEL_DEVICE=` matches for the device and its parents plus the current boot ID.
It is refused with `--root`, `--image` and `-M` (v262.2 `journalctl-filter.c`).

### What `-u` really expands to

`journalctl -u name` calls `journal_add_unit_matches()`, which mangles the name with `unit_name_mangle()` (suffix `.service`, glob allowed) and, for a non-glob name, calls `add_matches_for_unit_full()` followed by a disjunction (v262.2 `journalctl-filter.c` and `src/shared/logs-show.c`).
`unit_name_mangle_with_suffix()` keeps a name that is already a valid unit name or a valid glob, turns an absolute path into a `.device` or `.mount` unit name, and otherwise escapes `/` to `-` and other invalid characters, then appends `.service` when the name has no unit type suffix and is not a glob (v262.2 `src/basic/unit-name.c`).
So `nginx` becomes `nginx.service`, `nginx.socket` is kept, and `nginx*` stays a glob that is matched later.
The expansion for a system unit `U` is, term by term:

1. `_SYSTEMD_UNIT=U` (messages from the unit's own processes).
2. `_SYSTEMD_CGROUP=/init.scope` AND `UNIT=U` (messages from PID 1 about the unit; the code comment says the match is on `init.scope` rather than `_PID=1` so that helper processes forked by init are included).
3. `_UID=0` AND `OBJECT_SYSTEMD_UNIT=U` (messages from privileged programs that logged on behalf of the unit).
4. `MESSAGE_ID=fc2e22bc6ee647b6b90729ab34a250b1` AND (`_UID=<systemd-coredump uid>` OR `_UID=0`, two values of one field) AND `COREDUMP_UNIT=U` (coredump records; `add_matches_for_coredump_uid()` adds `_UID=0` for older systemd-coredump versions), unless the query uses `-D`, `--root`, `--file`, `-M` or stdin, where the coredump uid match is dropped because the uid may differ on the foreign host (`add_units()`, v262.2).
5. For a name ending in `.slice` only: `_SYSTEMD_SLICE=U`, so every child of the slice is shown.

The man page prints a shorter expansion that still shows `UNIT=name.service _PID=1` for item 2; the source at v262.2 uses `_SYSTEMD_CGROUP=/init.scope`, so trust the source and the debug output below over the prose.
With `--user`, `-u` is rewritten to `--user-unit=`, which matches `_SYSTEMD_USER_UNIT=` AND `_UID=<your uid>` and similar user-scoped terms (v262.2 `parse_argv`, `add_matches_for_user_unit_full`).
If the unit arguments add no match at all (for example a glob pattern that matched no unit in the journal), `journal_add_unit_matches()` returns `-ENODATA` rather than matching everything; its comment says "otherwise everything would be matched" (v262.2 `journalctl-filter.c`).

To see the planned filter without guessing, run with `SYSTEMD_LOG_LEVEL=debug`: `add_filters()` logs `Journal filter: ...` built by `journal_make_match_string()` when debug logging is on (v262.2).

### Priorities, facilities, identifiers

`-p` takes a name or number 0 to 7, or a `FROM..TO` range.
A single level means "that level or more severe": `parse_priorities()` sets bits `0..p`, and for a range it accepts either order (`from < to` or not) and sets the inclusive span (v262.2 `journalctl.c`).
Each set bit becomes one `PRIORITY=i` match, which are all the same field and so ORed.
`--facility=` adds `SYSLOG_FACILITY=` matches the same way, and `-t` adds `SYSLOG_IDENTIFIER=` matches with a disjunction between values.
`-T`/`--exclude-identifier` is not a match at all: it is installed as a set on the journal handle (`j->exclude_syslog_identifiers`) and filtered during iteration, so it cannot be combined into the AND/OR tree.
`-k` adds `_TRANSPORT=kernel` (`add_dmesg()`) and, unless `-b` or `-m` is given, selects the current boot (`arg_boot` resolution in `parse_argv`; v262.2 `journalctl.c` and `journalctl-filter.c`).

### Time and boot scoping

`-S`/`-U` take `systemd.time(7)` timestamps: `2012-10-30 18:17:16`, `yesterday`, `today`, `now`, relative `-1h` or `15min ago`, and `@1395716396` for epoch seconds.
Omitting the time gives `00:00:00`, omitting the date gives today, and a timezone suffix is allowed.
`--output=short-full` prints timestamps in exactly this syntax, so output can be pasted back as a bound (journalctl(1)).
`parse_argv()` rejects `--since` later than `--until`, and rejects combining `--since`, `--cursor`, `--cursor-file` and `--after-cursor` (v262.2).

`-b` adds `_BOOT_ID=` for the chosen boot.
`-b 0` or `-b` is the current boot, `-b -1` the previous one, `-b 1` the first boot in the journal, and a 32-hex-digit ID with an optional offset names a boot directly.
`--list-boots` prints the boot table, and `-b` with `-m` (merge) is rejected.
`-f`, `-k` and `-e` imply the current boot unless `-b` or `-m` is given: the unresolved `arg_boot` tristate becomes `!arg_merge && (arg_follow || arg_dmesg || pager jump-to-end)` (v262.2 `parse_argv`).

`-I`/`--invocation` (added in version 257) scopes to one run of a unit and adds matches on the four invocation-ID fields; with an invocation, the boot and unit filters are skipped because the ID already identifies the run (v262.2 `add_filters`).

### Counting, ordering and following

`-n N` shows the last N entries, `-n +N` the first N, `-n all` everything; with no number it is 10.
`-f` implies `-n 10` unless `--since` is given, and `--no-tail` removes the limit.
`-r` reverses; `-f` with `-r` is an error, and `-n +N` with `-r` or `-f` is an error (v262.2 `parse_argv`).
`--grep` (`-g`) uses PCRE2 on `MESSAGE=`; an all-lowercase pattern is case-insensitive unless `--case-sensitive`.
When `--grep` is combined with a counted `-n` that starts from the end, `parse_argv` sets `--reverse` so the search runs backwards and stops after N hits.
A `--grep` that matches nothing makes `journalctl` return non-zero (`-ENOENT` in `journalctl-show.c`), unlike an ordinary query with no entries, which prints `-- No entries --` unless `-q` and exits 0 (v262.2).

### Output formats

`-o short` is the default (syslog-like).
`short-iso`, `short-iso-precise`, `short-precise`, `short-full`, `short-monotonic`, `short-delta` and `short-unix` change only the timestamp.
`verbose` shows every field; `cat` shows only the message, or the fields named by `--output-fields=`; `with-unit` prefixes the unit; `json`, `json-pretty`, `json-sse` and `json-seq` give structured output; `export` gives the binary-safe stream described next.
`--output-fields=` filters only `verbose`, `export`, the JSON modes and `cat`; in the full-field modes (all but `cat`) it always keeps `__CURSOR`, `__REALTIME_TIMESTAMP`, `__MONOTONIC_TIMESTAMP` and `_BOOT_ID` (journalctl(1): "For the former, ... are always printed").

In JSON, a field larger than 4096 bytes becomes `null` unless `--all` is given (`JSON_THRESHOLD` is 4096 in `logs-show.c`, v262.2), a repeated field becomes an array, and a field with non-printable or non-UTF-8 bytes becomes an array of byte values.
That means a parser that reads `.MESSAGE` as a string must also accept an array and `null`.

### The export format, down to the bytes

`journalctl -o export` writes entries separated by a blank line (systemd.io Journal Export Formats).
A field whose value is valid text without control characters is written as `NAME=VALUE` plus newline.
Any other field is written as `NAME`, newline, a 64-bit little-endian length, the raw bytes, newline.
Control means anything except tab below code point 32, plus DEL and the C1 range 128 to 159, so a message with an embedded newline is always in the binary form.
Meta-fields start with two underscores, may appear in any order, and a consumer "should skip over the fields it does not know".
The lab's `export2rec.c` is a reader for this format: it reads a line, treats a line with `=` as a text field and a line without it as the name of a binary field, reads exactly eight length bytes, then exactly that many data bytes, then demands a newline.

### Where the speed comes from

The file format stores every distinct `FIELD=value` payload once as a DATA object, found through a hash table; each DATA object holds the offset of its first ENTRY and a chain of entry arrays listing the other entries that reference it (systemd.io Journal File Format).
Entry arrays are sorted and "may be searched with a binary search".
A match on `_SYSTEMD_UNIT=nginx.service` therefore starts from one DATA object and walks only that unit's entries, not the whole file.
Only whole payloads are hashed, so there is no index inside `MESSAGE=` text: `--grep` has to read the messages, and the v262.2 `journalctl-show.c` loop does exactly that, fetching `MESSAGE` for each candidate entry and running the compiled pattern on it (the cost is inferred from the code and the format description, not measured).
Files are discovered under `/run/log/journal` and `/var/log/journal` (the directory list in v262.2 `sd-journal.c`; sd_journal_open(3) calls these "the usual" locations, searched below the given root with `SD_JOURNAL_OS_ROOT`), and the library refuses to add more than 7168 files (`JOURNAL_FILES_MAX` in `src/libsystemd/sd-journal/journal-internal.h`, enforced in `add_any_file()`, v262.2).
Per-UID user journals are separate files, so a normal user may see only their own unless they are in `systemd-journal`, `adm` or `wheel` (journalctl(1)).

### Following and cursors

`--show-cursor` prints a cursor after the last entry; `--after-cursor=C` starts after it, and `--cursor-file=FILE` reads the cursor from `FILE` if it exists and writes the last cursor back at the end (journalctl(1), added in version 242).
That gives a restartable batch reader that never double-counts and never skips entries as long as the cursor file survives; the format of a cursor is "private and subject to change", so store and replay it, never parse it.
The `-f` mode sends `READY=1` through `sd_notify` once its watch is established, so a service wrapper can start the producer only after the follower is listening (a non-follow run also sends `READY=1`, just before it starts printing; v262.2 `journalctl-show.c`).

## Numbers and limits

| Quantity | Value | Source |
|---|---|---|
| Default `-n` with no argument | 10 | journalctl(1); `parse_lines()` (systemd 262, as of 2026-11) |
| Journal files the library will open | 7168 | `JOURNAL_FILES_MAX`, `journal-internal.h` (v262.2) |
| JSON field size cut-off (`null` above it) | 4096 bytes | journalctl(1) and `JSON_THRESHOLD` in `logs-show.c` (v262.2) |
| Library data threshold default | 64 KiB (`DEFAULT_DATA_THRESHOLD`) | `sd-journal.c` (v262.2) |
| Ellipsis threshold with `--no-full` | 300 characters (`PRINT_CHAR_THRESHOLD`) | `logs-show.c` (v262.2); `arg_full` defaults to true |
| Rate limit per service | 10000 messages per 30 s by default | journald.conf(5), `RateLimitBurst=` (as of 2026-11) |
| Burst multiplier by free disk | 1 (<= 1 MB), 2 (<= 16 MB), 3 (<= 256 MB), 4 (<= 4 GB), 5 (<= 64 GB), 6 (<= 1 TB) | journald.conf(5) table |
| `SystemMaxUse=` default | 10% of the file system, capped at 4 GiB | journald.conf(5) |
| `SystemKeepFree=` default | 15% of the file system, capped at 4 GiB | journald.conf(5) |
| `SystemMaxFileSize=` default | 1/8 of `SystemMaxUse=`, capped at 128 MiB; 4 GiB cap in compact mode | journald.conf(5) |
| `SystemMaxFiles=` default | 100 | journald.conf(5) |
| `MaxFileSec=` default | one month | journald.conf(5) |
| `SyncIntervalSec=` default | 5 minutes; CRIT, ALERT and EMERG sync at once | journald.conf(5) |
| Compression threshold | objects over 512 bytes | journald.conf(5) `Compress=` |
| `LineMax=` for stdout streams | 48 KiB; values under 79 are raised to 79 | journald.conf(5) |
| Max priority levels | 8 (0 emerg to 7 debug) | journalctl(1) |
| Lab: fixture entries and records | 10 and 10 | produced by the lab (`fixture.sh`, `export2rec`) |
| Lab: largest binary field the parser accepts | 64 MiB (the lab's own limit, not systemd's) | `MAX_FIELD` in `export2rec.c` |

Numbers that depend on the host (journal size on disk, entries per second, query latency) are not given here: none was measured for this note, and they vary with storage, compression and the number of files.

## Portability

`journalctl` itself is a systemd tool.
The lab's scripts are portable shell, awk and C, and the cells below say what was run.

| Environment | Status | Evidence |
|---|---|---|
| Linux with systemd-journald | `journalctl` and all options here | man pages and v262.2 source, as of 2026-11 |
| macOS | No `journalctl`; `/usr/bin/log` exists as the native log tool | `command -v journalctl` found nothing and `/usr/bin/log` is present on Darwin 27.3 (this host); see [[macOS-Diagnostics]] |
| BSDs, Alpine (OpenRC), BusyBox | No `journalctl`; BusyBox offers `syslogd` and `logread` instead | Alpine 3.22.7 and Debian 13 matrix images: `command -v journalctl` found nothing, and `busybox --list` has `logread` and `syslogd` but no `journalctl` (run here); upstream systemd lists a Linux kernel as a build requirement (v262.2 `README`), so the BSDs have no upstream port |
| uutils | No `journalctl`; uutils reimplements coreutils, not systemd | the uutils/coreutils `Cargo.toml` (main, as of 2026-11) names no journal utility |
| POSIX sh | `jmatch.sh` uses only `case`, `${var%%pat}`, `$(( ))`, `read -r` and a here-document | specified by POSIX.1-2024 XCU 2.9.4.3 (case), 2.6.2 (Remove Largest Suffix Pattern), 2.6.4 (arithmetic) and 2.7.4 (here-document); not run under a strict POSIX shell here |
| macOS `/bin/sh` and bash 3.2 | Expected to behave the same | not run here; the matrix decides |
| Current bash (5.3.15 as `sh` on this host) | 23 of 23 lab tests passed | run here, once |
| zsh native, `zsh --emulate sh` | Expected to work: the scripts quote every expansion and do not rely on field splitting of unquoted parameters | not run here; the shell matrix confirmed that native zsh does not field split unquoted expansions, and `jmatch.sh` quotes its own |
| dash | Expected to work | not run here |
| ksh93, mksh, yash, posh, BusyBox ash | Expected to work; `jmatch.sh` avoids `set -u` so posh's empty `"$@"` failure does not apply, and uses `${1+"$@"}` for the match loop | not run here; shell-matrix result for posh `"$@"` under `-u` |
| `awk` for `jmatch.sh` | Passed with `awk` (one true awk 20200816) and `gawk` | run here through `lab_awks`; mawk, original-awk and BusyBox awk not run here |
| Field-name validation | Uses an explicit list of capital letters, not `[A-Z]` | a range expression has unspecified behavior outside the POSIX locale (POSIX.1-2024 XBD 9.3.5); the explicit list does not depend on collation |
| C compiler | `export2rec.c` built with `-Wall -Wextra -Werror` using Apple clang 21 | run here; uses only `getc`, `putchar`, `fwrite`, `realloc` |

## Worked example

The lab is [lab](../labs/20-journalctl-queries/).
It cannot call `journalctl` (there is no systemd on the macOS host), so it builds the pieces a query depends on and tests them:

- `fixture.sh` writes a ten-entry journal in the Journal Export Format, including one binary-safe `MESSAGE` with an embedded newline, a PID 1 message, a coredump record, an `OBJECT_SYSTEMD_UNIT=` record, a forged `UNIT=` record, a lookalike unit and a slice child.
- `export2rec.c` parses that format and escapes values to one line per field.
- `jmatch.sh` is a model of the match algebra: option groups are ANDed, `+` splits terms, same-field matches are alternatives, and `-u` expands as in `add_matches_for_unit_full()`.

It is a model, not `journalctl`: it omits the systemd-coredump uid match, unit globs, user units, `--boot`, `--since`, `--grep` and path arguments.
Its use is to make the algebra and the traps runnable and testable.

The core of the model, the query combiner, is this simplified excerpt of `jmatch.sh` (the lab file has the full script, including option parsing, validation and the awk program):

```sh
# one group per option; "&&" ends a group, "+" ends a term inside it
add "_SYSTEMD_UNIT=$u"
add +
add '_SYSTEMD_CGROUP=/init.scope'
add "UNIT=$u"
add +
add '_UID=0'
add "OBJECT_SYSTEMD_UNIT=$u"
add +
add 'MESSAGE_ID=fc2e22bc6ee647b6b90729ab34a250b1'
add '_UID=0'
add "COREDUMP_UNIT=$u"
add '&&'
```

Run on the fixture (captured on macOS, bash 5.3.15 as `sh`, one true awk 20200816):

```text
$ jmatch.sh _SYSTEMD_UNIT=nginx.service
GET /ok 200
upstream timed out
$ jmatch.sh -u nginx
GET /ok 200
upstream timed out
Started nginx.service
Process 100 (nginx) dumped core
audit event about nginx
$ jmatch.sh UNIT=nginx.service
Started nginx.service
forged line claiming to be about nginx
$ jmatch.sh -u nginx -p err
upstream timed out
Process 100 (nginx) dumped core
```

The first query misses three entries that are about nginx.
The third query returns the forged record that an unprivileged process wrote with `UNIT=nginx.service`, and the second and fourth do not, because the PID 1 term requires `_SYSTEMD_CGROUP=/init.scope`, a trusted field.
The test suite also asserts that a lowercase field name, `__CURSOR=`, a missing `=` and a stray `+` are all errors, and that the same result comes out under each installed awk.

The same tests, run on this host (excerpt of the TAP output):

```text
1..23
ok 1 the fixture holds ten entries and the binary MESSAGE carries its 8-byte little-endian length
ok 11 unit expansion finds PID 1 messages, coredumps and OBJECT_ messages that a plain match misses
ok 12 a plain UNIT= match is spoofable by an unprivileged writer, the unit expansion is not
ok 22 the result is the same under every awk installed
(all 23 tests: ok)
```

On a real Linux host the equivalent commands are:

```sh
# the planned filter, without printing entries
SYSTEMD_LOG_LEVEL=debug journalctl -u nginx -b -p err --no-pager -n 0 2>&1 | grep 'Journal filter'

# errors from one unit in the last hour, as JSON lines for a tool
journalctl -u nginx -p err -S -1h -o json --no-pager

# restartable batch read: new entries since the last run, cursor kept in a file
journalctl --cursor-file=/var/lib/myjob/cursor -o export --no-pager > batch.export
```

These three commands were not run here (there is no `journalctl` on this host).

## Pitfalls

> [!warning] `-u` is not a prefix or a substring match
> Trigger: `journalctl -u nginx` when you also run `nginx-exporter.service`.
> Symptom: none of the exporter's messages appear, and a reader thinks the unit logged nothing.
> Fix: the name is mangled to `nginx.service` and matched exactly (the lab's `nginx-exporter.service` entry is not returned); use a glob such as `-u 'nginx*'` (quoted so the shell does not expand it) when you want several units, and check the debug filter line.

> [!warning] A bare `UNIT=` or `_COMM=` match trusts the wrong thing
> Trigger: a runbook that greps `UNIT=nginx.service` to find "systemd's view" of a service.
> Symptom: records written by any local process that sets that user field appear, as in the lab's forged entry; the journal "does not validate the values of any structured journal fields whose name is not prefixed with an underscore" (systemd.journal-fields(7)).
> Fix: use `-u`, which ties the `UNIT=` term to `_SYSTEMD_CGROUP=/init.scope`, or add a trusted field such as `_UID=0` or `_SYSTEMD_UNIT=`.

> [!warning] Lowercase or misspelled field names are errors, not empty results
> Trigger: `journalctl _systemd_unit=nginx.service`.
> Symptom: `Failed to add match '_systemd_unit=nginx.service': Invalid argument` and a non-zero exit; a valid but misspelled name such as `_SYSTEMD_UNT=x` instead returns nothing with exit 0.
> Fix: list real names with `journalctl -N` and values with `-F FIELD`; `-F` and `-N` cannot be combined with options that limit the journal (`parse_argv`, v262.2).

> [!warning] `+` and the implicit OR surprise people
> Trigger: `_SYSTEMD_UNIT=a.service _PID=1 + _SYSTEMD_UNIT=b.service`, or two `PRIORITY=` matches meant as AND.
> Symptom: too many entries (a same-field pair is OR, never AND) or a parse error for a leading or trailing `+`.
> Fix: write the query as `(AND-group) + (AND-group)`; to AND two values of one field, a single entry would need two values of that field, which is rare, so use `--grep` or post-filter.

> [!warning] The pager is a security boundary under `sudo`
> Trigger: a sudoers rule that lets a user run `journalctl` (or `systemctl status`) as root with the pager enabled.
> Symptom: `less` runs as root and can start a shell with `!`; this was CVE-2023-26604 for systemd before 247, where systemd did not set `LESSSECURE=1` (NVD describes it with `systemctl status` under sudo; `journalctl` uses the same pager logic).
> Fix: use `--no-pager` or `SYSTEMD_PAGERSECURE=1`; the man page says to set one of them explicitly when untrusted users run commands with elevated privileges, and notes that `$SYSTEMD_PAGER` and `$PAGER` are ignored (except to disable the pager) when the secure mode is not set.

> [!warning] A JSON consumer that assumes strings
> Trigger: `journalctl -o json | consumer` where the consumer reads `.MESSAGE` as a string.
> Symptom: it crashes or drops entries when a message is above 4096 bytes (`null`), has a repeated field (array), or contains non-UTF-8 bytes (array of numbers).
> Fix: add `--all` to keep large values, handle all three shapes, or use `-o export`, which is length-prefixed and binary-safe; the lab's `export2rec.c` shows the framing.

> [!warning] `--grep` returns non-zero when nothing matches
> Trigger: `set -e` or `pipefail` around `journalctl -g pattern` in a script.
> Symptom: the script aborts on an ordinary "no hits" outcome, which `grep` also reports with status 1 (`-ENOENT` return in `journalctl-show.c`, v262.2).
> Fix: treat that status as a result: `if journalctl ... -g 'pattern' --no-pager -q >/dev/null; then ...`.

> [!warning] Volatile storage loses the previous boot
> Trigger: `journalctl -b -1` on a host with `Storage=auto` and no `/var/log/journal` directory.
> Symptom: `-b -1` finds no entries or `--list-boots` shows only the current boot, because data lives under `/run/log/journal` and is gone after reboot (journald.conf(5): "auto behaves like persistent if the /var/log/journal directory exists, and volatile otherwise").
> Fix: create `/var/log/journal` (or set `Storage=persistent`) before the incident you will want to investigate.

> [!warning] Rate limiting makes silence a false negative
> Trigger: a runaway service logging faster than `RateLimitBurst=` per `RateLimitIntervalSec=`.
> Symptom: entries are dropped and replaced by a message that says how many were suppressed; the absence of an error line does not prove the code did not log it (journald.conf(5)).
> Fix: search the journal for journald's own suppression notice: it is a `_TRANSPORT=driver` entry from journald with `MESSAGE_ID=a596d6fe7bfa4994828e72309e95d61e`, text `Suppressed N messages from UNIT`, an `N_DROPPED=` field and the throttled process's `OBJECT_SYSTEMD_UNIT=` (v262.2 `src/journal/journald-manager.c`, `manager_driver_message()` with the client's pid as object), so `journalctl -u UNIT` already shows it through the `_UID=0` and `OBJECT_SYSTEMD_UNIT=` term, and `journalctl MESSAGE_ID=a596d6fe7bfa4994828e72309e95d61e` lists every unit that was throttled; then raise or disable the limit for the unit with `LogRateLimitBurst=` in its unit file while debugging.

> [!warning] Forwarding to a hung console can stall every logger
> Trigger: `ForwardToConsole=yes` on a cloud serial console that stops draining.
> Symptom: journald blocks, and services that write synchronously to it block too (journald.conf(5) states this cascading effect).
> Fix: for production, run a `journalctl --follow` service redirected to the console instead of enabling console forwarding.

## Security and robustness

- Treat every non-underscore field as attacker-controlled text, including `UNIT=`, `SYSLOG_IDENTIFIER=` and `MESSAGE=`; log lines can contain terminal escape sequences and newlines, so print untrusted messages with `-o json` or `-o export` and a real parser, and avoid `cat`-ing them to a terminal.
- A local attacker can make a record claim to be about any unit through user fields, as the lab shows; trusted fields (`_SYSTEMD_UNIT=`, `_UID=`, `_EXE=`) come from the kernel's credentials of the sender.
- For `stdout` streams, `_PID=` and `_UID=` identify the process that opened the stream: such entries "will contain credentials valid for a parent process" of the real writer (systemd.journal-fields(7)).
- The journal daemon is itself an attack surface: CVE-2018-16864 and CVE-2018-16865 (NVD) describe unbounded stack allocation in systemd-journald through a long command line passed to syslog and through many entries sent to the journal socket, affecting versions through v240; patch journald and treat the journal socket as input from every local user.
- Reading is a privilege: system journals are readable by root and the groups `systemd-journal`, `adm` and `wheel`, which "traditionally have additional privileges", so membership is not a harmless grant (journalctl(1)).
- With `sudo`, use `--no-pager` or `SYSTEMD_PAGERSECURE=1` (see the pager pitfall); never export `SYSTEMD_PAGER` from untrusted input.
- A parser for the export format must bound the length it reads: a length prefix is attacker-controlled, and `export2rec.c` rejects any field over 64 MiB before it allocates anything and rejects a field shorter than its length, both tested in the lab.
- Journal files can be tampered with; Forward Secure Sealing (`--setup-keys`, `--verify`) detects unnoticed alteration of persistent files only if the verification key is kept off the host (journalctl(1)).
- Do not paste `-x` output into bug reports: the man page says "when attaching journalctl output to bug reports, please do not use -x", since `-x` mixes explanation text from the message catalog into the log lines (journalctl(1)).

## The principal's view

The decision is where the query runs, and what it is allowed to cost.
On a single Linux host during an incident, `journalctl` is the right first tool: it is indexed on trusted fields, binary-safe, and already installed, and `-u UNIT -b -p warning` answers most questions in seconds.
The trade-off is retention and reach: the journal is size-capped (10% of the file system up to 4 GiB by default), rotated, per host, and lost on reboot if it is volatile, so it cannot be the system of record for audit or for the host that has just died.
Make the decision once, ahead of time: choose `Storage=persistent` on every host, set `SystemMaxUse=` deliberately, ship `-o export` (or the journald socket forwarding) to a central store, and write runbooks that call `journalctl` with a unit, a boot and a priority, never a bare `journalctl | grep`.
For text mining across weeks or machines, use the pipelines in [[Log-Triage-Pipelines]] on exported data or a log platform; for single-host kernel and process evidence use [[strace-for-Incidents]] and [[perf-from-the-Shell]] instead of reading logs for a symptom that logs never capture.
In a script, prefer `-o json` or `-o export` with a parser that handles all value shapes over `-o short` with `awk`, because the short format is for humans and changes with locale and options.
Use a different tool when the host has no systemd (macOS: `log show`, see [[macOS-Diagnostics]]), when you need joins or aggregates (a log store), or when the question is about live behavior rather than recorded events (tracing).

## Interview questions

> [!question] L5: What does `journalctl -u nginx -b -p err` mean, term by term?
>
> > [!success]- Answer
> > `-u nginx` is mangled to `nginx.service` and expands to several terms: the unit's own messages, PID 1 messages about it, privileged `OBJECT_` messages and coredump records.
> > `-b` adds `_BOOT_ID=` for the current boot.
> > `-p err` adds `PRIORITY=0` through `PRIORITY=3`, which are ORed because they are the same field.
> > All three groups are ANDed.
> >
> > Follow-up: how would you see the exact filter that was built?
> > Run with `SYSTEMD_LOG_LEVEL=debug`, which logs `Journal filter: ...`.

> [!question] L5: How do you get the logs of the previous boot, and when does it fail?
>
> > [!success]- Answer
> > `journalctl -b -1` selects the boot before the current one; `--list-boots` shows the table.
> > It fails when the journal is volatile, because `Storage=auto` is volatile unless `/var/log/journal` exists and `/run/log/journal` is gone after reboot.
> >
> > Follow-up: what makes the journal persistent?
> > Create `/var/log/journal` or set `Storage=persistent` in `journald.conf`.

> [!question] L5: Predict the output of `journalctl PRIORITY=3 PRIORITY=4` and `journalctl _SYSTEMD_UNIT=a.service PRIORITY=3`.
>
> > [!success]- Answer
> > The first prints entries with priority 3 or 4, because two matches on the same field are alternatives.
> > The second prints only entries from `a.service` with priority 3, because different fields are ANDed.
> > The lab asserts both cases on the fixture (`PRIORITY=3 PRIORITY=4` returns the error and the warning entry).
> >
> > Follow-up: how do you write "unit a at priority 3, or unit b at any priority"?
> > `_SYSTEMD_UNIT=a.service PRIORITY=3 + _SYSTEMD_UNIT=b.service`.

> [!question] L6: Why is `journalctl UNIT=nginx.service` weaker than `journalctl -u nginx.service`?
>
> > [!success]- Answer
> > `UNIT=` is a user field that journald does not validate, so any local process can write it.
> > `-u` ties the `UNIT=` term to `_SYSTEMD_CGROUP=/init.scope`, which comes from the kernel's view of the sender, and adds the unit's own messages, `OBJECT_SYSTEMD_UNIT=` with `_UID=0`, and coredump records.
> > The lab's forged entry is returned by the first and not by the second.
> >
> > Follow-up: what does the man page's expansion show for the PID 1 term, and why trust the source?
> > It shows `_PID=1`; the v262.2 source uses `_SYSTEMD_CGROUP=/init.scope` so that helper processes forked by init are covered.

> [!question] L6: Debug this script: it reports zero errors on a host where the journal is unreadable by the caller.
>
> ```sh
> set -eu
> if journalctl -u myjob -b -g 'ERROR' --no-pager -q; then handle; fi
> n=$(journalctl -u myjob -b -g 'ERROR' --no-pager -q | wc -l)
> ```
>
> > [!success]- Answer
> > In the `if`, a no-match status is harmless because `if` tests it.
> > In the assignment, `-g` with no match returns non-zero, but the pipeline status is that of `wc`, so a failure of `journalctl` itself (for example no permission) is silently counted as zero lines.
> > Fix: capture `journalctl` output first (`out=$(journalctl ...) || rc=$?`), distinguish "no match" from real errors by status and stderr, and use `pipefail` where the shell has it.
> >
> > Follow-up: why does `--grep` combined with `-n 20` search backwards?
> > `parse_argv` sets `--reverse` when counting from the end so it can stop after 20 hits.

> [!question] L6: Why use `-o export` or `-o json` instead of `-o short` in a script, and what must the parser handle?
>
> > [!success]- Answer
> > The short format is for humans: its timestamps depend on options and locale, and a multi-line message is flattened.
> > JSON can have `null` (value over 4096 bytes without `--all`), arrays (repeated fields) and number arrays (binary values).
> > Export is length-prefixed for non-text values: name, newline, 8-byte little-endian length, bytes, newline, and a parser must bound the length it trusts.
> >
> > Follow-up: what does the parser do with an unknown field starting with two underscores?
> > It skips it, as the format document requires.

> [!question] L7+: Design the incident-time log access for a fleet of systemd hosts with a hard retention requirement.
>
> > [!success]- Answer
> > Make each host persistent, cap it with `SystemMaxUse=` and `SystemKeepFree=`, and treat the local journal as a cache.
> > Forward with `ForwardToSocket=` or an export shipper to a store that is append-only to the host, because the journal can be tampered with (FSS detects it only with an off-host key).
> > Give responders `-u UNIT -b -p warning` runbooks, not raw greps; alert on rate-limit suppression messages; budget for the burst multiplier tied to free disk.
> > Avoid console forwarding in production, since a hung console can block journald and its writers.
> >
> > Follow-up: what do you lose by relying on the local journal alone?
> > Entries on a crashed or reimaged host, history beyond the size cap, and a trustworthy record after a compromise.

> [!question] L7+: A service logs 40000 lines per second in a burst and the log shows no errors: how do you test the claim that it logged none?
>
> > [!success]- Answer
> > Per-service rate limiting drops messages above `RateLimitBurst=` per `RateLimitIntervalSec=` (10000 per 30 s by default, scaled by a factor that grows with free disk space) and writes a suppression notice, so absence of an error is not evidence.
> > Look for journald's suppression notice for the unit, check the unit's own `LogRateLimit*=` settings, and reproduce with the limit disabled.
> > Fix the producer (log less, or log structured counters) rather than raising the limit permanently.
> >
> > Follow-up: how does a stdout-connected service differ from one using the native protocol?
> > Stdout lines are split at newline and NUL, and `LineMax=` (48 KiB default) forces a boundary in an over-long line, which adds `_LINE_BREAK=`.

> [!question] L7+: What are the correctness limits of the lab's model, and how would you close them against a real host?
>
> > [!success]- Answer
> > The model omits the systemd-coredump uid match, unit globs, user units, boot and time scoping, `--grep`, path arguments and the `-T` exclude set, and its `.service` mangling is simplified.
> > To close the gap, run the same fixture through a real journal (`systemd-journal-remote` can import an export stream into a journal file) and compare `journalctl -D DIR` output with the model on every query in the test suite.
> > Any disagreement is either a model bug or a version change in `add_matches_for_unit_full()`.
> >
> > Follow-up: which part of the model would you trust least?
> > The `-u` expansion, because the man page text already differs from the v262.2 source.

## Related

Prerequisites: [[Log-Triage-Pipelines]]

Next: [[macOS-Diagnostics]]

See also: [[Sixty-Second-Linux-Analysis]], [[strace-for-Incidents]], [[Runbooks-as-Tested-Scripts]]

## Further reading

- journalctl(1), https://www.freedesktop.org/software/systemd/man/latest/journalctl.html - every option, the match rules and the `-u` expansion example.
- systemd.journal-fields(7), https://www.freedesktop.org/software/systemd/man/latest/systemd.journal-fields.html - which fields are trusted and which are client-controlled.
- sd_journal_add_match(3), https://www.freedesktop.org/software/systemd/man/latest/sd_journal_add_match.html - the AND/OR match levels as an API.
- Journal Export Formats, https://systemd.io/JOURNAL_EXPORT_FORMATS/ - the binary-safe framing and the JSON mapping.
- Journal File Format, https://systemd.io/JOURNAL_FILE_FORMAT/ - DATA objects, hash tables and entry arrays that make matches cheap.
- journald.conf(5), https://www.freedesktop.org/software/systemd/man/latest/journald.conf.html - storage, rate limits, size caps and the forwarding warning.
- systemd.time(7), https://www.freedesktop.org/software/systemd/man/latest/systemd.time.html - the timestamp grammar for `--since` and `--until`.
- systemd v262.2 `src/journal/journalctl-filter.c` and `src/shared/logs-show.c`, https://github.com/systemd/systemd/tree/v262.2 - the actual filter construction and unit expansion.
- CVE-2023-26604, https://nvd.nist.gov/vuln/detail/CVE-2023-26604 - the pager-as-root escalation behind `SYSTEMD_PAGERSECURE`.
- CVE-2018-16864 and CVE-2018-16865, https://nvd.nist.gov/vuln/detail/CVE-2018-16865 - journald stack exhaustion through unbounded allocation.
