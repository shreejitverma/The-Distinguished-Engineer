---
type: concept
track: [sde, distinguished, low-latency, cloud-ai]
level:
status: solid
last_reviewed:
sources:
  - "https://www.freedesktop.org/software/systemd/man/latest/systemd-journald.service.html"
  - "https://www.freedesktop.org/software/systemd/man/latest/journald.conf.html"
  - "https://www.freedesktop.org/software/systemd/man/latest/journalctl.html"
  - "https://www.freedesktop.org/software/systemd/man/latest/systemd.journal-fields.html"
  - "https://www.freedesktop.org/software/systemd/man/latest/systemd.exec.html"
  - "https://www.freedesktop.org/software/systemd/man/latest/sd_journal_stream_fd.html"
  - "https://www.freedesktop.org/software/systemd/man/latest/sd_journal_print.html"
  - "https://www.freedesktop.org/software/systemd/man/latest/systemd-cat.html"
  - "https://systemd.io/JOURNAL_NATIVE_PROTOCOL/"
  - "https://systemd.io/JOURNAL_EXPORT_FORMATS/"
  - "https://systemd.io/JOURNAL_FILE_FORMAT/"
  - "https://raw.githubusercontent.com/systemd/systemd/main/src/journal/journald-native.c"
  - "https://raw.githubusercontent.com/systemd/systemd/main/src/journal/journald-stream.c"
  - "https://raw.githubusercontent.com/systemd/systemd/main/src/journal/journald-rate-limit.c"
  - "https://raw.githubusercontent.com/systemd/systemd/main/src/journal/journald-manager.c"
  - "https://raw.githubusercontent.com/systemd/systemd/main/src/journal/journald-config.c"
  - "https://raw.githubusercontent.com/systemd/systemd/main/src/journal/journald-syslog.c"
  - "https://raw.githubusercontent.com/systemd/systemd/main/src/journal/journald-context.c"
  - "https://raw.githubusercontent.com/systemd/systemd/main/src/libsystemd/sd-journal/journal-def.h"
  - "https://raw.githubusercontent.com/systemd/systemd/main/src/libsystemd/sd-journal/journal-file.c"
  - "https://raw.githubusercontent.com/systemd/systemd/main/src/libsystemd/sd-journal/journal-send.c"
  - "https://raw.githubusercontent.com/systemd/systemd/main/src/basic/syslog-util.c"
  - "https://raw.githubusercontent.com/systemd/systemd/main/src/fundamental/logarithm.h"
  - "https://www.qualys.com/2019/01/09/system-down/system-down.txt"
  - "https://services.nvd.nist.gov/rest/json/cves/2.0?cveId=CVE-2018-16864"
  - "https://services.nvd.nist.gov/rest/json/cves/2.0?cveId=CVE-2018-16865"
  - "https://services.nvd.nist.gov/rest/json/cves/2.0?cveId=CVE-2018-16866"
  - "https://pubs.opengroup.org/onlinepubs/9799919799/utilities/logger.html"
  - "https://pubs.opengroup.org/onlinepubs/9799919799/functions/syslog.html"
  - "https://raw.githubusercontent.com/systemd/systemd/main/src/journal/journald-client.c"
  - "https://raw.githubusercontent.com/systemd/systemd/main/src/shared/logs-show.c"
  - "https://raw.githubusercontent.com/systemd/systemd/main/src/basic/utf8.c"
  - "https://raw.githubusercontent.com/systemd/systemd/main/src/basic/utf8.h"
  - "https://raw.githubusercontent.com/systemd/systemd/main/meson.version"
  - "https://raw.githubusercontent.com/torvalds/linux/master/net/unix/af_unix.c"
---

# journald

> [!summary] Claim
> `systemd-journald` is a single-process daemon that turns five untrusted log transports into indexed, binary-safe, rate-limited records stamped with kernel-attested metadata, and a script uses it correctly only by speaking one of those transports precisely (one `<N>` prefix per line on stdout, or the native datagram protocol) and reading it back only through `journalctl -o export` or `-o json`.

Part of [Linux System Interfaces](README.md) in [Shell and Unix Engineering](../README.md).

Version basis: the freedesktop manual pages fetched are the "latest" set for systemd 262, and the source read is the `main` branch whose `meson.version` is `263~rc1` (as of 2026-11).
Where the two disagree this note says so.
Source citations read `(systemd main 263~rc1 journald-native.c, manager_process_entry)` and name only functions that were read in that file.

## TL;DR

- Mechanism: journald listens on a native `AF_UNIX`/`SOCK_DGRAM` socket, a stdout `SOCK_STREAM` socket, `/dev/log`, `/dev/kmsg` and audit netlink, learns the sender from kernel credentials, adds `_`-prefixed trusted fields, applies per-unit level, pattern and rate filters, and appends to journal files (`systemd-journald.service(8)`, `systemd.journal-fields(7)`).
- Rule: from a shell service write one line per record to stdout with a `<N>` prefix on every physical line (`N` in 0..7), reach for `systemd-cat` or the native protocol when you need fields, and read records back with `journalctl -o export` or `-o json` plus a cursor, never by parsing the binary files.
- Trap: the per-unit rate limiter drops silently (default 10000 messages per 30 s per priority class, scaled by free disk space), and the `Suppressed N messages` record appears only when that unit next logs after the window ends.
- Portability fact: journald exists only on Linux with systemd; `<N>` prefixes are a systemd convention, while POSIX standardises `logger` (default priority `user.notice`) and the XSI `syslog()` severities (POSIX.1-2024 XCU `logger`, XSH `syslog`).
- When not to use it: for portable tools and containers that may run without systemd, log to stderr in plain text and let the supervisor decide; for audit-grade or very high-rate event streams use a dedicated pipeline, because journald is one process that forwards synchronously.

## Mental model

```mermaid
flowchart LR
  subgraph clients["Untrusted writers"]
    A["sd_journal_send, systemd-cat<br/>native datagram"]
    B["service stdout and stderr<br/>stream, one prefix per line"]
    C["syslog(3), logger<br/>RFC3164 on /dev/log"]
    D["kernel /dev/kmsg<br/>audit netlink"]
  end
  A -->|"SOCK_DGRAM + SCM_CREDENTIALS<br/>or sealed memfd"| J
  B -->|"SOCK_STREAM, 7 line setup header"| J
  C -->|"SOCK_DGRAM"| J
  D --> J
  J["systemd-journald<br/>single process"] --> F["per unit filters<br/>LogLevelMax, LogFilterPatterns"]
  F --> FW["forwards<br/>syslog, kmsg, console, wall, socket"]
  F --> R["MaxLevelStore, then per unit<br/>rate limiter, 5 pools per group"]
  R --> S["journal files<br/>/run/log/journal or /var/log/journal"]
  S --> Q["journalctl, sd_journal API<br/>-o export, -o json"]
```

Every writer is untrusted, so each transport ends in the same place: journald reads bytes and the sender's kernel-supplied credentials, builds a list of `NAME=value` fields, and appends `_TRANSPORT=` and the credential-derived trusted fields itself.
The native and stream paths first run the per-unit filters (`LogLevelMax=`, `LogFilterPatterns=`) and then hand the message to the forwarders, which therefore run before the store-level and rate-limit checks.
Only messages that survive `MaxLevelStore=` and the per-unit rate limiter reach the journal files, where they are indexed by every field, and readers pull them back out through the C API or as export or JSON streams.
The rest of this note walks each arrow down to the source function and then shows which parts the lab reproduces on a host that has no journald.

## How it works

### 1. The transports and the sockets behind them

`systemd-journald.service(8)` lists the inputs: kernel messages via kmsg, `syslog(3)` messages, structured messages through the native API, stdout and stderr of service units, and kernel audit records.
The files it lists are `/dev/kmsg`, `/dev/log`, `/run/systemd/journal/dev-log`, `/run/systemd/journal/socket` and `/run/systemd/journal/stdout`, plus a netlink audit socket controlled by `systemd-journald-audit.socket`.
Each journald instance serves one namespace, and the default namespace is the only one that reads kernel and audit messages by default.

The native socket is configured in `(systemd main 263~rc1 journald-native.c)` with `SO_PASSCRED`, `SO_PASSSEC` (a failure there is ignored, logged at warning level, or at debug level when the kernel does not support it) and `SO_TIMESTAMP` (`manager_open_native_socket`), so every datagram arrives with the sender's pid, uid and gid from the kernel, an optional security label and a receive timestamp.
That is why `_PID=`, `_UID=`, `_GID=`, `_COMM=`, `_EXE=`, `_CMDLINE=` and the cgroup-derived `_SYSTEMD_UNIT=` cannot be forged by the sender: they are not read from the payload.

One qualification comes from the source comment in `journald-context.c`: metadata beyond the credentials is fetched from `/proc` by pid and cached.
Entries older than 5 s are never used, entries older than 1 s are refreshed incrementally, and the comment says plainly that this only "increase[s] the window of inaccuracy" because the data is requested "at a different time" than the log entry was created.
A process that logs and exits immediately can therefore be described by stale or missing metadata.

### 2. The native protocol: one datagram, one or more entries

The client side is `sd_journal_sendv()` in `(systemd main 263~rc1 journal-send.c, sd_journal_sendv)`.
For each `NAME=value` it checks that an `=` exists and is not the first byte, that no newline precedes the `=`, and then picks one of two serializations:

- No newline in the value: the field is sent as written, followed by one `\n`.
- A newline in the value: `NAME`, `\n`, the value length as an unaligned little-endian 64-bit integer, the raw value, `\n`.

If the caller did not supply `SYSLOG_IDENTIFIER=` the library appends `program_invocation_short_name` when that string is "safe".
The message goes out with `sendmsg(2)` and `MSG_NOSIGNAL` to the fixed address `/run/systemd/journal/socket`.
If that fails with `ENOENT` the function returns 0, so a program on a host without journald logs nothing and reports success.
If it fails with `EMSGSIZE`, `ENOBUFS` or `EAGAIN` the library writes the same bytes into a sealed `memfd` and passes only the descriptor, an empty-payload datagram with one `SCM_RIGHTS` file descriptor, which is the second legal datagram shape in the protocol document.

The server side is `manager_process_entry()` and `manager_process_native_message()` in `(systemd main 263~rc1 journald-native.c)`.
Read as code, the rules are:

| Input in the datagram | What journald does |
|---|---|
| A line with no `\n` at the end of the buffer | Logs "trailing noise" at debug level and ignores it; the fields collected before it are still stored as an entry |
| An empty line | Ends the current entry; the next entry in the same datagram is processed only if this entry returned 0 (see the note under this table) |
| A line starting with `.` or `#` | Skipped (reserved for control commands and comments) |
| `NAME=value` with a valid name | Kept; a name is valid if it is 1 to 64 bytes of `A-Z`, `0-9`, `_`, does not start with a digit and, for clients, does not start with `_` (`journal_field_valid` in `journal-file.c`) |
| `NAME=value` with an invalid or `_`-prefixed name | Dropped silently, the line is consumed |
| `NAME` newline, 8 size bytes, data, newline | Kept after the size and the closing `\n` are verified; on a mismatch the entry so far is stored and the rest is abandoned |
| More than 1024 accepted fields (invalid names do not count) | The entire entry is discarded (`ENTRY_FIELD_COUNT_MAX`) |
| An entry with no accepted field | Ends processing of the whole datagram, even if more entries follow |

The multi-entry rule needs a caveat that the protocol document does not give.
`manager_process_native_message()` calls `manager_process_entry()` in a `do ... while (r == 0)` loop, and `manager_process_entry()` sets `r = 0` once an entry is parsed but then assigns `r` the result of `client_context_check_keep_log()`, which is 1 for any `MESSAGE=` that passes `LogFilterPatterns=` (and always 1 when the unit has no patterns; `journald-client.c`).
So, as the code on main reads (systemd main 263~rc1 `journald-native.c`, `journald-client.c`), a datagram's second entry is processed only when the first had no `MESSAGE=` or was dropped by `LogLevelMax=` or `LogFilterPatterns=`; an ordinary first entry with a kept `MESSAGE=` ends the datagram and the later entries are silently lost.
This was found by reading the source and was not run against a live journald; send one entry per datagram, which is what `sd_journal_sendv()` does anyway.

After the loop journald appends `_TRANSPORT=journal`, reads `PRIORITY=`, `SYSLOG_IDENTIFIER=` and `MESSAGE=` for the forwarders, applies the per-unit filters, and calls `manager_dispatch_message()`.
Duplicate field names are legal and stored as written, but the protocol document warns that consumers usually show only the first `MESSAGE=`.
A privileged sender (uid 0) may add `OBJECT_PID=` to log on behalf of another process, and journald then attaches `OBJECT_*` fields describing that process (`systemd.journal-fields(7)`).

The size path has a second set of limits.
For a descriptor-passed entry `manager_process_native_file` requires a regular file, requires a sealed `memfd` unless the sender is root (an unsealed file must live under `/dev/shm/`, `/tmp/` or `/var/tmp/`), refuses a file system with mandatory locking, copies an unsealed file instead of mapping it (a client could truncate it and cause `SIGBUS`), and caps unprivileged senders at `ENTRY_SIZE_UNPRIV_MAX`, 32 MiB (halved for unsealed files because they are copied; `entry_size_max_by_ucred` exempts `systemd-coredump` units and honours a `SYSTEMD_JOURNAL_FD_SIZE_MAX` override in journald's environment).
The privileged ceilings are `DATA_SIZE_MAX` 768 MiB per field and `ENTRY_SIZE_MAX` 770 MiB per entry, from `journal-def.h` on main.

### 3. Stdout and stderr: a line protocol with a 7 line handshake

For a unit with `StandardOutput=journal`, the default, `systemd` connects the process's descriptors 1 and 2 to a `SOCK_STREAM` socket at `/run/systemd/journal/stdout` before `execve(2)`.
`sd_journal_stream_fd_with_namespace()` shows the handshake byte for byte: it connects, calls `shutdown(SHUT_RD)`, raises `SO_SNDBUF` to 8 MiB, and writes seven lines: identifier, unit id (empty), priority digit, level-prefix flag (`0` or `1`), then three more `0` lines for forward-to-syslog, forward-to-kmsg and forward-to-console.
On the server `stdout_stream_line()` is a state machine over exactly those states (`IDENTIFIER`, `UNIT_ID`, `PRIORITY`, `LEVEL_PREFIX`, `FORWARD_TO_SYSLOG`, `FORWARD_TO_KMSG`, `FORWARD_TO_CONSOLE`, then `RUNNING`), and a setup line terminated by NUL, by the length limit or by end of file is an error.
The unit id from the client is honoured only when the peer's uid is 0.
The setup priority accepts 0 to 999, so it can carry a facility, while the per-line level prefix cannot.

In the running state `stdout_stream_scan()` splits the byte stream at `\n` and at NUL, and forces a break when a line reaches `LineMax=` (default 48 KiB, values below 79 are raised to 79).
A record that ended any other way carries `_LINE_BREAK=` with one of `nul`, `line-max`, `eof` or `pid-change`.
When level prefixes are on, `stdout_stream_log()` calls `syslog_parse_priority(&p, &priority, false)`, drops the line if nothing remains after the prefix, counts the message, applies the per-unit filters, runs the forwarders and builds the entry with `_TRANSPORT=stdout`, `_STREAM_ID=` and `PRIORITY=`.

The prefix grammar is exact, and the lab's `prefix_priority.sh` mirrors it (`syslog-util.c, syslog_parse_priority`):

- The line must start with `<`, and a `>` must exist somewhere later (it is found with `strchr`).
- The text between them must be 1, 2 or 3 characters, all decimal digits.
- Without facility parsing, only the last digit may be non-zero and it must be at most 7, so `<3>`, `<03>` and `<003>` are priority 3, while `<8>`, `<08>`, `<10>`, `<013>`, `<>`, `<a>` and `<3` are not prefixes and stay in the message.
- Only a leading prefix counts, and only one: `<3><4>x` is priority 3 with the message `<4>x`.

Two transport facts matter to shell authors.
Metadata for a stream describes the process that opened it, not whoever is writing now: `systemd-journald.service(8)` says that if the descriptor is passed to children, records "will continue to describe the original process".
And because a service's stdout is a socket, stopping journald makes writes fail with `EPIPE`; the manual says systemd therefore sets `IgnoreSIGPIPE=` true by default, and that a plain restart of journald keeps stream connections alive because the service manager holds copies of the descriptors, whereas stop followed by start severs them until the service restarts.

### 4. Syslog, kernel and audit

The `/dev/log` path parses RFC3164 text with `syslog_parse_priority(&msg, &priority, true)`, so the full facility and severity value `<0..999>` is accepted, and then strips the timestamp and identifier (`journald-syslog.c`).
If the stored `MESSAGE=` differs from the received text (leading or trailing whitespace stripped, or an embedded NUL, after which the rest is discarded), or the timestamp could not be parsed in full, the original is kept in `SYSLOG_RAW=`.
Kernel messages arrive from `/dev/kmsg` with `_TRANSPORT=kernel`; `ReadKMsg=` controls this and defaults to on only in the default namespace.
The kernel side of that buffer and its rate limiting belong to [[Kernel-Modules-and-dmesg]] and [[sysctl-and-proc-sys]].

### 5. The decision pipeline and the per-unit rate limiter

`manager_dispatch_message()` in `(systemd main 263~rc1 journald-manager.c)` runs these steps in order:

1. Return if `n == 0`.
2. Return if the priority is above `MaxLevelStore=`.
3. Return if `Storage=none`.
4. If the client has a unit, compute the free space and call `journal_ratelimit_test()` with the unit's `LogRateLimitIntervalSec=` and `LogRateLimitBurst=` (which default from the `journald.conf` values).
5. If the result is greater than 1, write a driver message `Suppressed %i messages from %s` carrying `N_DROPPED=` and the message id `SD_MESSAGE_JOURNAL_DROPPED`.
6. Call `manager_dispatch_message_real()`, which writes the entry.

The limiter, `journal_ratelimit_test()` in `(systemd main 263~rc1 journald-rate-limit.c)`, is a fixed-window counter, not a token bucket:

- State is one group per unit name, holding five pools indexed by a priority map: emerg, alert, crit share pool 0; err is pool 1; warning is pool 2; notice and info share pool 3; debug is pool 4.
  A flood of debug lines therefore cannot starve error lines.
- The first message of a window records `begin = now` and counts as 1.
- A later message with `begin + interval < now` opens a new window and returns `1 + suppressed`, so the caller can report how many were lost.
  The comparison is strict: a message exactly at `begin + interval` is still inside the old window.
- Inside a window messages pass while `num < burst` and are counted as suppressed afterwards.
- `interval == 0` or `burst == 0` disables limiting.
- `burst_modulate()` computes `burst * (k - 16) / 4` in unsigned integer arithmetic (multiply first, then divide), where `k = floor(log2(available_bytes))`, but only if `k > 20` (`log2u64(0) == log2u64(1) == 0` in `logarithm.h`).
  At the powers of two it matches the manual's table: 1 MiB or less gives 1, 16 MiB gives 2, 256 MiB gives 3, 4 GiB gives 4, 64 GiB gives 5, 1 TiB gives 6.
  Between them the code moves in quarter steps (2 MiB gives 1.25, 1 GiB gives 3.5), so the manual's bins (for example "<= 16MB" gives 2, while 2 MiB really gives 1.25) round the code rather than state its rule (`journald.conf(5)` 262, `journald-rate-limit.c`).
- The table of groups is capped at 2047 (`GROUPS_MAX`); when full the oldest groups are freed first, then expired ones.

Two consequences are easy to miss.
First, the suppression notice is generated only when the same unit logs again after its window ends; a unit that floods and then goes quiet never produces the "Suppressed" line.
Second, a message with no unit (a client the journal cannot place in a unit) skips the limiter entirely, because step 4 is guarded by `c && c->unit`.
The defaults are `DEFAULT_RATE_LIMIT_INTERVAL` 30 s and `DEFAULT_RATE_LIMIT_BURST` 10000 in `journald-config.c`, matching the 262 manual.

The ordering in the native and stream handlers has one more effect.
`process_entry` and `stdout_stream_log` call the forwarders before `manager_dispatch_message()`, so a message that `MaxLevelStore=` or the rate limiter keeps out of the journal can still be written to syslog, kmsg, the console or wall, subject to each target's own `MaxLevel*=`.
Per-unit `LogLevelMax=` and `LogFilterPatterns=` act earlier, and `systemd.exec(5)` states that filtered messages are not forwarded.

### 6. Storage, rotation and the file format

Files live in `/run/log/journal/MACHINE_ID/` (volatile) or `/var/log/journal/MACHINE_ID/` (persistent).
The default for `Storage=` is a build-time choice (`journal-storage-default` in `meson_options.txt` allows `persistent`, `auto`, `volatile`, `none`), and the manuals disagree on what it is: `systemd-journald.service(8)` describes persistent-if-the-directory-exists, while `journald.conf(5)` for 262 says the default is `persistent`.
Check `journalctl --header` and `ls /var/log/journal` on the machine rather than assuming.
Journald starts volatile and switches to persistent on `journalctl --flush` or `SIGUSR1`, which `systemd-journal-flush.service` does at boot.

The on-disk format begins with the signature `LPKSHHRH`, uses little-endian 64-bit offsets, aligns every object to 8 bytes, hashes with siphash24 (older files used Jenkins lookup3), and writes new objects first and links them afterwards so that a crash leaves the file readable (`JOURNAL_FILE_FORMAT`).
Object types are data, field, entry, two hash tables, entry array and tag (the forward-secure-sealing tag).
Every distinct `NAME=value` is stored once as a data object and entries point at data objects, which is why every field is indexed and why `journalctl -F FIELD` is cheap.
The format document itself says the code, not the document, is authoritative and that readers should use the C API, the export format or JSON instead.
A writer that detects corruption rotates immediately and keeps the file; unclean shutdown or corruption renames the file with a `~` suffix (`.journal~`).
Archived files are renamed `NAME@SUFFIX.journal` and are the only files vacuuming deletes.

Retention is size first: `SystemMaxUse=` defaults to 10 percent of the file system and `SystemKeepFree=` to 15 percent, each capped at 4 GiB, and the smaller limit wins.
`SystemMaxFileSize=` defaults to one eighth of `SystemMaxUse=` capped at 128 MiB, and compact mode (on by default) caps any configured file size at 4 GiB, `SystemMaxFiles=` to 100, `MaxFileSec=` to one month, `MaxRetentionSec=` to 0 (off), `Compress=` to a 512 byte threshold, and `SyncIntervalSec=` to 5 minutes except that CRIT, ALERT and EMERG messages are synced immediately.
Signals: `SIGUSR1` flush to `/var`, `SIGUSR2` rotate, `SIGRTMIN+1` sync, `SIGHUP` reload (since 258); `journalctl --flush`, `--rotate` and `--sync` wrap them and wait for completion.

### 7. Reading it back

`journalctl` ANDs different fields, ORs repeated matches of the same field, and treats a lone `+` word as OR between groups.
Useful selectors are `-u UNIT` (which adds matches for the unit and the manager's messages about it), `-b` for a boot, `-p LEVEL` or `FROM..TO`, `-S` and `-U` for time, `-g REGEX` (PCRE2, case-insensitive when the pattern is all lowercase unless `--case-sensitive`), `-n`, `-r`, `-f`, `-k` for kernel messages, and `-F FIELD` to list distinct values.
`--cursor=`, `--after-cursor=` and `--cursor-file=FILE` give resumable reading: with `--cursor-file` journalctl starts after the stored cursor and writes the last entry's cursor back on exit.
Output modes for programs are `export` (stable, binary safe, double newline between entries), `json` (field values as arrays of numbers when they are not valid text, an array when a field repeats, `null` for oversize values when a size limit is on), `json-seq` and `cat` with `--output-fields=`.

The export format is what the lab parses: a text field is `NAME=value\n` when the value contains only TAB and code points of 32 or more (excluding DEL and the C1 range), any other field is `NAME\n`, the 64-bit little-endian size, the data, `\n`, and entries are separated by an empty line.
Address metadata appears as fields starting with two underscores (`__CURSOR=`, `__REALTIME_TIMESTAMP=`, `__MONOTONIC_TIMESTAMP=`, `__SEQNUM=`, `__SEQNUM_ID=`), and a reader must skip unknown `__` fields.
`ForwardToSocket=` also uses the export format on the wire, which is what `systemd-journal-remote` consumes.

### 8. Per-unit knobs that matter to scripts

From `systemd.exec(5)`: `StandardOutput=` and `StandardError=` default to `journal`; `SyslogIdentifier=` sets the tag (default is the process name); `SyslogFacility=` defaults to `daemon`; `SyslogLevel=` to `info`; `SyslogLevelPrefix=` to true, which is what makes `<N>` work and also what makes untrusted text dangerous; `LogLevelMax=` drops messages above a level early; `LogExtraFields=` adds fields to every record of the unit (UTF-8 only, system services only); `LogRateLimitIntervalSec=` and `LogRateLimitBurst=` override the journald defaults; `LogFilterPatterns=` takes extended regular expressions where a leading `~` means deny, deny patterns are tested first, and a message matching no allow pattern is dropped when allow patterns exist; `LogNamespace=` sends the unit to a separate journald instance (`systemd-journald@NAME.service`) by bind-mounting the socket directory in the unit's mount namespace, which breaks mount propagation to the host.
The same page says that rate limiting does not apply to output sent to a file with `StandardOutput=file:...` because that path never reaches journald.
Units and drop-ins are the subject of [[systemd-Units-for-Scripts]]; this note only uses the logging directives.

## Numbers and limits

| Quantity | Value | Source and date |
|---|---|---|
| Native socket and stream socket | `/run/systemd/journal/socket` (datagram), `/run/systemd/journal/stdout` (stream) | `systemd-journald.service(8)`, `journal-send.c` (as of 2026-11) |
| Default rate limit | 10000 messages per 30 s per unit, per priority class | `journald.conf(5)` 262; `DEFAULT_RATE_LIMIT_*` in `journald-config.c` main 263~rc1 |
| Burst multiplier by free space | 1 (<= 1 MiB), 2 (16 MiB), 3 (256 MiB), 4 (4 GiB), 5 (64 GiB), 6 (1 TiB) | `journald.conf(5)`; reproduced by lab test "ratelimit multiplies the burst" (10, 12, 20, 35, 40 permitted of 100 for 1 MiB, 2 MiB, 16 MiB, 1 GiB, 4 GiB) |
| Rate-limit pools and groups | 5 pools per unit, 2047 groups | `journald-rate-limit.c`, `POOLS_MAX`, `GROUPS_MAX` |
| Fields per native entry | at most 1024 | `journal-def.h`, `ENTRY_FIELD_COUNT_MAX`; lab test "1024 fields and 1025" |
| Field name length | 1 to 64 bytes, `A-Z0-9_`, no leading digit, no leading `_` from clients | `journal-file.c`, `journal_field_valid`; lab test "64 and 65 character name" |
| Largest field and entry | 768 MiB and 770 MiB; 32 MiB entry for unprivileged descriptor-passed data | `journal-def.h` main 263~rc1 |
| Datagram refused with `EMSGSIZE` | a 16 MiB datagram on an `AF_UNIX` datagram socket fails | lab test, measured on Darwin 27.3 arm64 where `net.local.dgram.maxdgram` is 2048 (`sysctl`, 2026-11); on Linux `unix_dgram_sendmsg()` in `net/unix/af_unix.c` returns `EMSGSIZE` when the length exceeds the sender's `sk_sndbuf` minus 32 (kernel master, as of 2026-11), which is why the client falls back to a memfd (`JOURNAL_NATIVE_PROTOCOL`); the lab was not run on Linux |
| Client send buffer | 8 MiB requested | `SNDBUF_SIZE` in `journal-send.c` |
| Stream line length | `LineMax=` 48 KiB default, minimum 79; setup-phase line limited to the unit name length | `journald.conf(5)`; `journald-config.c` `DEFAULT_LINE_MAX`; `journald-stream.c` |
| Concurrent stdout streams | 4096 in the 262 manual, `64*1024` in `STDOUT_STREAMS_MAX` on main | the two sources disagree; the manual says that above the limit new streams "may be established but will receive EPIPE right from the beginning" (`systemd-journald.service(8)`) |
| Journal retention | 10 percent and 15 percent of the file system, each capped at 4 GiB; 100 files; one month per file | `journald.conf(5)` 262 |
| Sync | every 5 minutes, immediately for CRIT and worse | `journald.conf(5)` |
| Level-store defaults | store `debug`, syslog `debug`, kmsg `notice`, console `info`, wall `emerg` | `journald.conf(5)` |
| Header signature | `LPKSHHRH` | `JOURNAL_FILE_FORMAT` |

## Portability

| Environment | Fact | Evidence |
|---|---|---|
| journald | Linux with systemd only; no BSD, macOS or musl-without-systemd equivalent | `systemd-journald.service(8)`; `journalctl` and `systemd-cat` are absent on the macOS host used here (checked with `command -v`, 2026-11) |
| POSIX sh and utilities | `logger [-i] [-f file] [-p priority] [-t tag] [string...]`, priority `facility.level` with `user` and `local0` to `local7`, default `user.notice`; `syslog()` severities are XSI | POSIX.1-2024 XCU `logger`, XSH `syslog` (fetched) |
| `<N>` stdout prefix | A systemd convention, not in POSIX; the lab models the grammar in any `sh` | lab tests "a level prefix of one digit" and "sd_log gives every line" |
| Shells the lab was run under | `prefix_priority.sh` and `sd_log.sh` use only `case`, `read -r`, `printf` and `${var#pattern}`; the suite was run once, under the host `sh` (bash 5.3.15), and no other shell was run (as of 2026-11) | lab tests 25 to 31 |
| Shell-specific hazards the scripts were written around | `prefix_priority.sh` reads with `IFS= read -r` and `sd_log.sh` joins with `IFS=' '`, so neither depends on an inherited `IFS`; a null `IFS` is where ksh93u+m 1.0.10 puts a backslash into `"$*"` | the posh and ksh93u+m behaviors were measured in the shell matrix for other labs |
| Quoting | Every expansion in both scripts is quoted, so a shell that does not split unquoted expansions (native zsh) is not a variable | native zsh not splitting was measured in the shell matrix for other labs |
| Exit status after a `SIGPIPE` write | 141 in most shells, 269 in ksh93, 397 in yash | shell matrix findings; relevant when a script writes to a journal stream after journald stopped and the unit has `IgnoreSIGPIPE=false` |
| GNU, BSD and macOS, BusyBox, uutils utilities | The lab calls only `awk` (to generate numbers), `od -An -tu1`, `grep -c`, `cmp`, `head` and `cc`; `logger` differs: macOS has `[-is] [-f file] [-p pri] [-t tag]`, util-linux 2.41.5 adds `-s`, `-n`, `-T`, `-d`, `-u` and `--journald`, and BusyBox 1.37.0 has only `-s`, `-t` and `-p`, so the POSIX `-i` and `-f` are missing there | macOS `logger(1)` synopsis, `logger --help` on Debian 13 (util-linux) and Alpine 3.22 (BusyBox), 2026-11; FreeBSD and uutils not checked |
| Container images | Whether a given base image runs journald is image-specific; most minimal images do not, so test the fallback | lab tests need no journald and the native client treats a missing socket as success (`journal-send.c`) |

## Worked example

The lab is [lab](../labs/12-journald/).
It cannot talk to a real journald on the macOS host, so it contains byte-exact models of the three behaviors a script depends on, written against the source read for this note: the native datagram encoder and parser, the per-unit rate limiter, and the stdout level-prefix rules, plus the export format reader and the `JOURNAL_STREAM` check.
The C file `journal_probe.c` is the model (it adds only `_TRANSPORT=journal` and never the kernel-attested fields), the two shell scripts are what a service would run, and `journald.bats` asserts every number in this note that carries the label "lab".

`sd_log.sh` is the logging helper (verbatim from the lab):

```sh
#!/bin/sh
# Write a message to stdout in the form a journald stream understands: every physical line gets
# its own "<N>" prefix, because journald splits the stream at newlines and a prefix applies to
# one line only.
# usage: sd_log.sh LEVEL MESSAGE...   LEVEL is emerg|alert|crit|err|warning|notice|info|debug or 0..7
if [ "$#" -lt 2 ]; then
  printf 'usage: sd_log.sh LEVEL MESSAGE...\n' >&2
  exit 2
fi
level=$1
shift
case $level in
  emerg) n=0 ;;
  alert) n=1 ;;
  crit) n=2 ;;
  err) n=3 ;;
  warning) n=4 ;;
  notice) n=5 ;;
  info) n=6 ;;
  debug) n=7 ;;
  [0-7]) n=$level ;;
  *)
    printf 'sd_log.sh: unknown level: %s\n' "$level" >&2
    exit 2
    ;;
esac
IFS=' '
msg=$*
printf '%s\n' "$msg" | while IFS= read -r line; do
  printf '<%s>%s\n' "$n" "$line"
done
```

The prefix parser, as a simplified excerpt (the lab file has two more arms for the zero-padded forms `<03>` and `<003>`):

```sh
while IFS= read -r line || [ -n "$line" ]; do
  prio=$default
  msg=$line
  case $line in
    "<"[0-7]">"*)
      prio=${line#"<"}
      prio=${prio%%">"*}
      msg=${line#*">"}
      ;;
  esac
  [ -z "$msg" ] || printf '%s\t%s\n' "$prio" "$msg"
done
```

Expected and captured output, produced on the macOS host (Darwin 27.3 arm64) with the lab's code.
The suite result was `1..33` with all 33 tests `ok`, run once under the host `sh`, which is bash 5.3.15 here.

```text
$ sh sd_log.sh err 'a
b'
<3>a
<3>b
$ sh sd_log.sh info '<0>text'
<6><0>text
$ printf '%s\n' '<3>disk full' plain '<8>x' '<10>y' '<03>z' '<3><4>d' | sh prefix_priority.sh 6
3	disk full
6	plain
6	<8>x
6	<10>y
3	z
3	<4>d
```

The native datagram for the protocol document's shape, with a value containing a newline (`journal_probe encode PRIORITY=3 CODE_LINE=77 'BINARY_BLOB=xx<newline>x' MESSAGE='Something happened.' | od -c`):

```text
0000000    P   R   I   O   R   I   T   Y   =   3  \n   C   O   D   E   _
0000020    L   I   N   E   =   7   7  \n   B   I   N   A   R   Y   _   B
0000040    L   O   B  \n 004  \0  \0  \0  \0  \0  \0  \0   x   x  \n   x
0000060   \n   M   E   S   S   A   G   E   =   S   o   m   e   t   h   i
0000100    n   g       h   a   p   p   e   n   e   d   .  \n
0000115
```

A real `AF_UNIX` `SOCK_DGRAM` round trip, with a two-line `MESSAGE`, decoded back through the export reader, and the oversize datagram:

```text
$ journal_probe roundtrip DIR PRIORITY=4 'MESSAGE=line1<newline>line2' | journal_probe export-dump
PRIORITY text 1
MESSAGE binary 11
_TRANSPORT text 7
--
entries=1
$ journal_probe send-big DIR
send: EMSGSIZE
```

The rate limiter with `30000000 10 0` (30 s window, burst 10, no disk-space factor) fed 12 messages at priority 6 and then two more at the window edge; each number is the limiter's return value (0 suppressed, `1 + n` allowed after `n` drops):

```text
1 1 1 1 1 1 1 1 1 1 0 0 0 4
```

The disk-space factor, 100 messages in one window with burst 10, permitted counts by available bytes:

```text
1048576 10
16777216 20
1073741824 35
4294967296 40
```

On a real systemd host the same checks use the real tools.
These commands were not run in this lab because the host has no journald: `systemd-cat -t demo -p err echo hello`, then `journalctl -t demo -o export | head`, then `journalctl -u UNIT --cursor-file=/var/tmp/cursor -o json`.

## Pitfalls

> [!warning] One prefix, many lines
> Trigger: a service function does `printf '<3>%s\n' "$(cat trace.txt)"` or passes a multi-line string to a logger that prefixes once.
> Symptom: line 1 is an error, lines 2 and onward are priority `info` (the stream's default), so `journalctl -p err` shows a truncated trace and the rest looks like noise.
> Fix: prefix every physical line, as `sd_log.sh` does, or send the whole trace as one native `MESSAGE=` (lab test "a message with one prefix loses the priority on its second line").

> [!warning] Untrusted text that looks like a prefix
> Trigger: a script writes request data, a filename or a remote hostname to stdout under `SyslogLevelPrefix=yes` without its own prefix.
> Symptom: a value starting with `<0>` is recorded at emergency priority, which can trigger wall messages (`MaxLevelWall=` defaults to `emerg`) and alerting.
> Fix: always emit your own prefix first, so the attacker's `<0>` becomes message text, or set `SyslogLevelPrefix=no` for units that echo untrusted input (lab test "untrusted text that looks like a prefix cannot raise its own priority").

> [!warning] Silent drops at the rate limit
> Trigger: a unit logs more than 10000 messages in 30 s in one priority class, for example a retry loop printing each failure.
> Symptom: the journal has a gap; the `Suppressed N messages from UNIT` record appears only when the unit next logs after the window ends, so a unit that floods and stops shows no notice at all.
> Fix: log less, raise `LogRateLimitBurst=` for that unit, or set `LogRateLimitIntervalSec=0` deliberately; search with `journalctl -u UNIT -g Suppressed` (the record has `N_DROPPED=`).

> [!warning] Parsing the binary files
> Trigger: a monitoring script runs `strings` or a home-made reader over `/var/log/journal/*/*.journal`.
> Symptom: it reads partially written objects, misses compressed data and breaks on a format revision; the format document says the code, not the document, is authoritative.
> Fix: use `journalctl -o export` or `-o json`, with `--after-cursor=` or `--cursor-file=` for resumption.

> [!warning] Assuming a journal exists
> Trigger: a portable script calls `systemd-cat` or `journalctl` unconditionally, or a container image has no journald.
> Symptom: `command not found`, or, with the native client library, success with no output because `ENOENT` on the socket is swallowed (`journal-send.c`).
> Fix: detect the transport, prefer stdout when `JOURNAL_STREAM` matches your stderr (below), and fall back to stderr.

> [!warning] Stale `JOURNAL_STREAM` after a redirect
> Trigger: a service script does `exec 2>>/var/log/app.log` or runs a child with `2>&1`, then trusts `JOURNAL_STREAM` to mean "my stderr goes to the journal".
> Symptom: structured logging is attempted for a descriptor that is no longer the journal stream, or is skipped when it is.
> Fix: compare `JOURNAL_STREAM` (`st_dev:st_ino`) with `fstat(2)` of the actual descriptor, as the native protocol document prescribes (lab test "is_journal_stream says yes only when stderr is the stream").

> [!warning] Console forwarding that blocks the logger
> Trigger: `ForwardToConsole=yes` on a cloud VM whose console is a slow virtual serial port.
> Symptom: journald stalls and every service that logs synchronously stalls with it; the `journald.conf(5)` text says forwarding is synchronous and a hung console blocks journald.
> Fix: keep it off in production and run a `journalctl --follow` service redirected to the console instead.

> [!warning] A stack-clash class bug in the logger itself
> Trigger: attacker-controlled sizes reaching `alloca()` in journald.
> Symptom: CVE-2018-16864 (long command line through `syslog`) and CVE-2018-16865 (many entries to the native socket) let a local user crash journald or run code as it; Qualys obtained a local root shell in about 10 minutes on i386 and 70 minutes on amd64 on average, and CVE-2018-16866 was an out-of-bounds read in the syslog identifier parser (`system-down.txt`, 2019-01-09; NVD says versions through v240 are affected for the first two and v221 to v239 for the third).
> Fix: patch, and note the stated mitigation that distributions built with `-fstack-clash-protection` were not exploitable; the current native code bounds every field and entry before allocating, as the limits in the table show.

## Security and robustness

- Trust boundary: everything in a datagram or stream is attacker text; only the `_`-prefixed fields, derived from `SO_PASSCRED` credentials and the cgroup, are trustworthy, and journald drops client fields beginning with `_`.
  Even so, the `/proc` metadata cache can be up to a few seconds stale or describe a recycled pid (`journald-context.c`).
- Secrets: `_CMDLINE=` records the full command line of the logging process, so any password passed as an argument is readable by everyone who can read the journal; pass secrets by descriptor or environment file, not `argv`.
- Access: journal files are owned by the `systemd-journal` group; `journalctl(1)` says members of `systemd-journal`, `adm` and `wheel` can read all journal files, while `systemd-journald.service(8)` describes the `adm` and `wheel` access as ACLs that distributions and administrators may choose to add with `setfacl`, so check `getfacl /var/log/journal` on the host; per-user files for non-system uids are made readable to the user through ACLs (`systemd-journald.service(8)`, `journalctl(1)`).
  Per-user files need persistent storage.
- Integrity: `Seal=` plus a key from `journalctl --setup-keys` enables Forward Secure Sealing (change interval default 15 minutes) so alteration after the fact is detectable with `--verify`; it does not stop an attacker who already has root from deleting recent records, and it is off until a key exists.
- Availability: set `SystemMaxUse=`, `SystemKeepFree=` and per-unit `LogRateLimit*=` deliberately; remember that only archived files are vacuumed, so active files can exceed the limit until the next rotation, and that a full disk stops growth without removing data.
- Forwarding: `ForwardToSocket=` accepts `AF_INET`, `AF_INET6`, `AF_UNIX` and `AF_VSOCK` addresses and sends the export format; the page documents no authentication or encryption for that option, so treat an IP socket as cleartext.
- Newline and escape injection: through the native protocol a newline in a value is safe because the binary serialization carries a length, through a stream or `syslog` it creates new records, and `journalctl` abbreviates fields with unprintable characters as "blob data" unless `-a` is given.
- Failure mode: if journald stops, streams get `EPIPE`; scripts that print to a journal stream should expect write errors rather than hanging, and should not rely on `SIGPIPE` (ignored by default per `IgnoreSIGPIPE=`).
- Model limits: the lab's models mirror the source as read on `main` 263~rc1; they do not cover `/proc` metadata, namespaces, compression, the actual file writer or a real kernel credential check, so they prove protocol shape and arithmetic, not end-to-end behavior on a live host.
  The parser model also continues to the next entry of a datagram after every accepted entry, whereas journald on main stops after the first entry whose `MESSAGE=` is kept (section 2), so the lab's two-entry round trip shows what a client sends, not what journald stores.

## The principal's view

The decision is where the log contract lives.
For a shell-based service on a systemd host, the cheapest correct contract is "plain lines on stdout with a `<N>` on every line", because it needs no dependency, works in a container, and journald adds the identity, timestamp, unit and cgroup that a script could never attest about itself.
When the service needs searchable fields (request id, tenant, error code) move to the native protocol through `systemd-cat` for one-shot structured events or a library client for long-running programs, and keep the field names stable because every field becomes an index key.

The trade-offs to name explicitly:

- You gain trusted metadata and cheap queries; you accept a single-process daemon with synchronous forwarding, a rate limiter that drops by design, and a binary format whose only supported interfaces are the C API, export and JSON.
- Rate limiting protects the host from a runaway unit and also hides the evidence of one, so alert on `N_DROPPED=` and on journald's own `Suppressed` records, not only on application errors.
- Persistent storage and retention are a capacity decision, not a default: choose `SystemMaxUse=` from the disk budget and the retention you owe, and verify the effective `Storage=` on the build you run.

Use a different tool when the code must also run where systemd is absent (log to stderr and let the platform collect it), when records are legal or audit evidence (write append-only, signed events to a purpose-built store and treat the journal as a convenience copy), or when the producing path is latency sensitive (never log to journald from a hot path; hand records to a bounded in-process queue and a writer thread, see [[Logging-from-Scripts]] for the shell side and the low-latency notes for the C++ side).
I have not measured journald throughput for this note, so no throughput figure is claimed.

## Interview questions

> [!question] L5: A script prints `<3>build failed` followed by a second line `see log for details`; what priority does the second line get, and how do you fix it?
>
> > [!success]- Answer
> > The second line gets the unit's default priority, `info` (6) unless `SyslogLevel=` changed it.
> > A level prefix applies to the physical line that carries it, because journald splits the stream at newlines before parsing the prefix.
> > Prefix every line, or send the multi-line text as one native `MESSAGE=` so it stays one record.
> >
> > Follow-up: How does `journalctl -p err` treat the unprefixed line?

> [!question] L5: How do you read all error-or-worse records of one service from the current boot as JSON, and what do you get for a field that contains a newline?
>
> > [!success]- Answer
> > `journalctl -u NAME.service -b -p err -o json` (the `-p err` selects emerg through err).
> > A value containing a newline stays a JSON string with the newline escaped as `\n`, because `journalctl` tests values with `utf8_is_printable()`, which allows newline and TAB (`logs-show.c`, `utf8.c` on systemd main, as of 2026-11); only the export format switches to the binary form for a newline.
> > A value that is not valid UTF-8 or contains another control byte is emitted as an array of byte values.
> > A field that occurs more than once becomes an array of values, and with a size limit an oversize value becomes `null`.
> >
> > Follow-up: Which output mode would you use to ship records to another host and why?

> [!question] L5: Why does a program on a host without journald that calls `sd_journal_send()` not fail?
>
> > [!success]- Answer
> > `sd_journal_sendv()` treats `ENOENT` from `sendmsg` as success because the journal socket path does not exist.
> > The message is dropped and the return value is 0.
> > If you need to know that a record was stored you must not rely on the return value; check the transport first.
> >
> > Follow-up: How would a client decide to upgrade from stderr logging to the native protocol?

> [!question] L6: Predict the output of the rate limiter (30 s interval, burst 10, 1 MiB or less of free space so the disk-space factor is 1) for 12 priority 6 messages at 1000001 to 1000012 microseconds followed by single messages at 31000001 and 31000003: what are the 14 results?
>
> > [!success]- Answer
> > `1 1 1 1 1 1 1 1 1 1 0 0 0 4`.
> > The window starts at the first message, 1000001, so it ends strictly after 31000001, and a message exactly at 31000001 is still inside it and is suppressed (the third drop).
> > The message at 31000003 opens a new window and returns `1 + 3 = 4`, which makes journald log "Suppressed 3 messages".
> > The lab test "ratelimit allows BURST messages per interval" asserts exactly this line.
> > With ample disk the answer changes: at 4 GiB free the effective burst is 40, so all 12 messages and both later ones return 1.
> >
> > Follow-up: What would the last value be if the comparison were `<=` instead of `<`?

> [!question] L6: A unit's log has gaps and no "Suppressed" line; where do you look, and what could explain the missing notice?
>
> > [!success]- Answer
> > Check the unit's `LogRateLimitIntervalSec=` and `LogRateLimitBurst=` with `systemctl show`, the global `RateLimitIntervalSec=` and `RateLimitBurst=`, and search the journal for `Suppressed`.
> > The notice is written only when the same unit logs again after the window has ended, so a unit that floods and then stays silent never produces it.
> > The burst is also scaled by free disk space, so the effective limit differs by machine.
> >
> > Follow-up: Which records bypass the limiter entirely?

> [!question] L6: Debug this service script, run with default logging: why does `journalctl -p err` show only `line1`?
> ```sh
> #!/bin/sh
> log_err() { printf '<3>%s\n' "$1"; }
> log_err "$(sh -c 'echo line1; echo line2')"
> ```
>
> > [!success]- Answer
> > The command substitution yields two lines, `printf` adds one prefix, and journald parses the prefix per line.
> > `line2` is stored at the default priority and is filtered out by `-p err`.
> > Fix with a helper that prefixes each line, as in `sd_log.sh`: read the message line by line and `printf '<3>%s\n'` each one.
> >
> > Follow-up: Why is the same text safe through `sd_journal_send("MESSAGE=...")`?

> [!question] L6: Why can `_PID=` be trusted in an entry but `SYSLOG_PID=` cannot?
>
> > [!success]- Answer
> > `_PID=` comes from the credentials the kernel attaches to the datagram (`SO_PASSCRED`), and journald discards any client field that starts with an underscore.
> > `SYSLOG_PID=` is an ordinary field that the client wrote, and the manual states that journald does not validate fields without an underscore prefix.
> > For stream transports the credentials describe the process that opened the connection, not the writer after a descriptor is inherited.
> >
> > Follow-up: What extra field lets a privileged process log on behalf of another pid?

> [!question] L7+: Design the logging contract for 400 shell-based services on systemd hosts that must also run in containers without systemd.
>
> > [!success]- Answer
> > Define one library function that writes `<N>`-prefixed lines to stdout, one prefix per physical line, and keep the format identical outside systemd so the container collector sees plain text.
> > Use `JOURNAL_STREAM` compared with `fstat(2)` to decide whether to emit prefixes at all, because outside journald the prefixes are noise.
> > Set `SyslogIdentifier=`, `LogRateLimit*=` and `LogLevelMax=` per unit in drop-ins, size `SystemMaxUse=` from the retention budget, and alert on `N_DROPPED=` records.
> > Forward off the host with a follower (`journalctl -o export --cursor-file`) or `systemd-journal-upload`, never `ForwardToConsole=`.
> >
> > Follow-up: What changes if some services must emit structured fields?

> [!question] L7+: A postmortem shows an attacker crashed journald through a very large command line; what class of bug was it, and which design properties limit its recurrence?
>
> > [!success]- Answer
> > It was a Stack Clash style attacker-controlled `alloca()` (CVE-2018-16864 via `syslog`, CVE-2018-16865 via many native entries), exploitable because the stack could be made to jump into another mapping.
> > Hardening that applies to a log daemon is bounded sizes before allocation (`ENTRY_FIELD_COUNT_MAX`, `DATA_SIZE_MAX`, `ENTRY_SIZE_MAX`, `ENTRY_SIZE_UNPRIV_MAX` in the current source), heap allocation for input-sized buffers, and compiler stack-clash protection.
> > Architecturally, a privileged single-process daemon that parses data from any local user is a high-value target, which is why the sender, not the payload, defines trust and why descriptor-passed data is capped lower for unprivileged senders.
> >
> > Follow-up: Which field of every entry leaks the process command line, and what does that mean for secrets?

## Related

Prerequisites: [[systemd-Units-for-Scripts]]

Next: [[initramfs-and-Boot-Scripts]]

See also: [[Init-Systems-SysV-and-systemd]], [[cgroups-v2-from-the-Shell]], [[System-Calls-and-strace]], [[Kernel-Modules-and-dmesg]], [[sysctl-and-proc-sys]], [[Logging-from-Scripts]], [[Daemonization]], [[SIGPIPE-and-EPIPE]], [[Pipes-and-FIFOs]], [[Log-Triage-Pipelines]]

## Further reading

- `systemd-journald.service(8)`, https://www.freedesktop.org/software/systemd/man/latest/systemd-journald.service.html: transports, stream semantics, namespaces, signals and access control in one page.
- `journald.conf(5)`, https://www.freedesktop.org/software/systemd/man/latest/journald.conf.html: every storage, retention, rate-limit and forwarding option with its default.
- `systemd.journal-fields(7)`, https://www.freedesktop.org/software/systemd/man/latest/systemd.journal-fields.html: which fields are client-supplied and which are trusted.
- Native Journal Protocol, https://systemd.io/JOURNAL_NATIVE_PROTOCOL/: the authoritative datagram format and the `JOURNAL_STREAM` upgrade rule.
- Journal Export Formats, https://systemd.io/JOURNAL_EXPORT_FORMATS/: the stable serialization and the JSON mapping.
- Journal File Format, https://systemd.io/JOURNAL_FILE_FORMAT/: the on-disk structures, and why the C API is preferred over reading them.
- `systemd.exec(5)`, https://www.freedesktop.org/software/systemd/man/latest/systemd.exec.html: the per-unit logging directives (`LogLevelMax=`, `LogFilterPatterns=`, `LogRateLimit*=`, `LogNamespace=`).
- systemd `src/journal/journald-native.c`, `journald-stream.c`, `journald-rate-limit.c`, `journald-manager.c`: the code the models in the lab follow.
- Qualys, "System Down: A systemd-journald exploit", https://www.qualys.com/2019/01/09/system-down/system-down.txt: the primary account of CVE-2018-16864, -16865 and -16866.
- POSIX.1-2024 `logger` and `syslog`, https://pubs.opengroup.org/onlinepubs/9799919799/utilities/logger.html: the portable subset a script can rely on everywhere.
