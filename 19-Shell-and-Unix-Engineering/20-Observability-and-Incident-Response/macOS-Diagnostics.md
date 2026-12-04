---
type: playbook
track: [sde, distinguished, low-latency]
level:
status: solid
last_reviewed:
sources:
  - "https://raw.githubusercontent.com/apple-oss-distributions/system_cmds/main/vm_stat/vm_stat.c"
  - "https://raw.githubusercontent.com/apple-oss-distributions/system_cmds/main/fs_usage/fs_usage.c"
  - "https://raw.githubusercontent.com/apple-oss-distributions/system_cmds/main/fs_usage/entitlements.plist"
  - "https://raw.githubusercontent.com/apple-oss-distributions/xnu/main/doc/vm/memorystatus.md"
  - "https://raw.githubusercontent.com/apple-oss-distributions/xnu/main/doc/vm/memorystatus_kills.md"
  - "https://raw.githubusercontent.com/apple-oss-distributions/xnu/main/doc/vm/memorystatus_notify.md"
  - "https://raw.githubusercontent.com/apple-oss-distributions/xnu/main/bsd/kern/kern_memorystatus_notify.c"
  - "https://raw.githubusercontent.com/apple-oss-distributions/xnu/main/bsd/sys/csr.h"
  - "https://raw.githubusercontent.com/apple-oss-distributions/xnu/main/bsd/dev/dtrace/dtrace.c"
  - "https://raw.githubusercontent.com/apple-oss-distributions/libdispatch/main/dispatch/source.h"
  - "https://developer.apple.com/documentation/os/generating-log-messages-from-your-code.md"
  - "https://developer.apple.com/documentation/os/customizing-logging-behavior-while-debugging.md"
  - "https://developer.apple.com/documentation/os/viewing-log-messages.md"
  - "https://pubs.opengroup.org/onlinepubs/9799919799/utilities/ps.html"
  - "https://man7.org/linux/man-pages/man1/ps.1.html"
  - "https://man7.org/linux/man-pages/man8/vmstat.8.html"
  - "https://services.nvd.nist.gov/rest/json/cves/2.0?keywordSearch=sysdiagnose"
  - "https://services.nvd.nist.gov/rest/json/cves/2.0?cveId=CVE-2020-9786"
---

# macOS Diagnostics

> [!summary] Claim
> Every Linux incident question has a macOS answer, but the answers come from Mach and XNU interfaces (`host_statistics64`, `sysctl`, kdebug tracing, the memorystatus subsystem, the `logd` store) instead of `/proc`, so the tools, units, privileges, and traps differ and have to be learned as their own system.

Part of [Observability and Incident Response](README.md) in [Shell and Unix Engineering](../README.md).

## TL;DR

- Mechanism: there is no `/proc`; `vm_stat` calls `host_statistics64(HOST_VM_INFO64)`, `fs_usage` rides the kernel trace facility and needs root, `dtruss` is a `/bin/sh` wrapper over DTrace, and `log` reads the binary `logd` store (vm_stat.c `get_stats`, fs_usage.c, macOS `dtruss(1)`, Apple Logging documentation).
- Rule: ask for pressure, not free pages (`sysctl -n kern.memorystatus_vm_pressure_level`: 1 normal, 2 warn, 4 critical), charge memory with `footprint` instead of VSZ or RSS, read the second sample of `top -l 2`, and put a time bound on every tool.
- Trap: in native zsh the word `log` is a builtin, so `log show` fails with `too many arguments` (use `/usr/bin/log`); the first row of `vm_stat -c N S` and the first sample of `top -l` are not rates; a `K` suffix in `vm_stat` output means thousands.
- Portability: `/bin/sh` on macOS is bash 3.2 and the userland is BSD (no `date -d`, `grep -P`, `ps --sort`, `stat -c`, bare `sed -i`), and `vmstat`, `free`, `ss`, `strace`, `perf`, `journalctl` do not exist (lab `tool-presence` and `utility-features`, macOS 27.3).
- When not to use it: for fleet-wide or always-on telemetry, these are per-host, partly root-only, and DTrace is gated by System Integrity Protection; export counters and logs through an agent instead.

## Mental model

```mermaid
flowchart LR
  Q["Question<br/>slow? hung? full? who?"] --> U["Stock tool<br/>top vm_stat sample log"]
  U -->|"same uid"| M["Mach and BSD calls<br/>host_statistics64 task_info sysctl"]
  U -->|"root"| K["Kernel trace<br/>fs_usage spindump ktrace"]
  U -->|"root and SIP policy"| D["DTrace<br/>dtruss iotop dtrace"]
  U -->|"read"| L["logd store<br/>tracev3 files"]
  M --> X["XNU<br/>VM compressor memorystatus scheduler"]
  K --> X
  D --> X
  X -->|"pressure notes<br/>jetsam kills"| L
```

A question about the machine goes to a stock tool, and the tool takes one of four routes into the kernel.
Same-uid reads (`top`, `vm_stat`, `sysctl`, `sample`, `footprint`) use Mach and BSD calls that need no privilege for your own processes.
Whole-system observation (`fs_usage`, `spindump`, `powermetrics`, `sc_usage`) goes through the kernel trace facility and demands root.
DTrace is a third route that SIP restricts even for root.
The fourth route is not a probe at all: the kernel and daemons write what they saw into the `logd` store, and `log show` reads it back later, which is why a memorystatus kill leaves evidence there after the process is gone.

## How it works

### Where the numbers come from

`vm_stat` calls `host_statistics64(myHost, HOST_VM_INFO64, ...)` in `get_stats` and prints `vm_kernel_page_size` in its header (vm_stat.c `snapshot`, `get_stats`).
The page size is therefore a property of the output, not a constant: it is 16384 on this Apple silicon host (lab `pagesize-check` asserts that `sysctl -n hw.pagesize` equals the header).
Three details of `vm_stat.c` matter for parsing:

- "Pages free" prints `free_count - speculative_count`, so the kernel's free list and the number you see differ by exactly the speculative pages (`snapshot`).
- In interval mode `banner` zeroes the `last` snapshot and `print_stats` re-prints the banner every 21 rows (`count > 20` resets the counter), so the row after every banner holds cumulative totals, not deltas; the man page says the same ("the first line of output following each banner displays the system-wide totals").
- `pstat` shortens an overflowing field to `n / 1000` plus `K`, then if still too wide to `n / 1000000` plus `M`, then `n / 1000000000` plus `G`, so `9602314K` means about 9.6 billion events, not 9.6 billion KiB.

The synopsis is `vm_stat [-c count] interval` with the whole option group optional, so `vm_stat 1 3` is a usage error; write `vm_stat -c 3 1` (measured, macOS 27.3).
The man page of `vm_stat` on 27.3 also says `meminfo(1)` is "the modern, preferred tool" for physical memory breakdown (as of 2026-11); on this host `meminfo --summary` splits RAM into Anonymous, Cached files, Compressor, Wired, Free, Static carveouts, and Unaccounted, and prints a Swap section.

`sysctl` is the other bulk source: `sysctl -a` prints 1789 lines on this host, 613 of them under `net.` (measured 2026-11-28, one host).
Use `sysctl -n NAME` for scripts, `-N` to list names, and `-d` for descriptions; some values are structs printed in braces (`kern.boottime`, `vm.loadavg`) and need explicit parsing (lab `boottime` and `loadavg` modes).

### Memory: pages, compressor, pressure, jetsam

macOS keeps free memory small on purpose and holds the working set in file cache, anonymous pages, and the compressor.
The kernel documentation defines what the VM calls available memory (xnu `doc/vm/memorystatus_notify.md`):

- `AVAILABLE_NON_COMPRESSED_MEMORY` is active plus inactive plus free plus speculative.
- `AVAILABLE_MEMORY` adds compressed pages.
- The pressure level steps up when `AVAILABLE_NON_COMPRESSED_MEMORY` drops below thresholds expressed as fractions of `AVAILABLE_MEMORY`.

The levels in the kernel are Normal 0, Warning 1, Urgent 2 (treated as Warning), Critical 3, and Jetsam 4 (kernel threads only).
The sysctl does not return those numbers.
`sysctl_memorystatus_vm_pressure_level` returns `convert_internal_pressure_level_to_dispatch_level(...)`, which maps Normal to `NOTE_MEMORYSTATUS_PRESSURE_NORMAL`, Warning and Urgent to `..._WARN`, and Critical to `..._CRITICAL` (kern_memorystatus_notify.c); the libdispatch constants are `DISPATCH_MEMORYPRESSURE_NORMAL 0x01`, `_WARN 0x02`, `_CRITICAL 0x04` (dispatch/source.h).
So the value you read is 1, 2, or 4, and a script that tests for 3 never fires (kern_memorystatus_notify.c; lab `pressure-name` checks only that the lab's own decoder maps 1, 2, 4 and rejects 0 and 3).
On release kernels the sysctl is registered with `CTLFLAG_MASKED`, so `sysctl -a` does not list it while `sysctl -n kern.memorystatus_vm_pressure_level` still reads it (kern_memorystatus_notify.c; measured: `sysctl -a | grep -c memorystatus_vm_pressure_level` printed 0 on macOS 27.3).
This host reported 1 (normal) while holding 2.7 GB in swap and a 5.5 GB compressor, which is the point: swap and compression are the mechanism, not the alarm.

Two controllers act on memory, and the xnu documentation keeps them apart:

- The pressure subsystem (`VM_pressure` thread) tells processes to drop caches and does idle exits on macOS; its measure is `AVAILABLE_NON_COMPRESSED_MEMORY`.
- Jetsam (the `VM_memorystatus_1` thread) kills processes in ascending priority bands when `memorystatus_available_pages` is low; it has 210 priority levels, and the thresholds are the sysctls `kern.memstat_pressure_mb`, `kern.memstat_idle_mb`, and `kern.memstat_critical_mb` (xnu `doc/vm/memorystatus.md`).
  The kill reasons include `JETSAM_REASON_MEMORY_VMPAGESHORTAGE`, `_PERPROCESSLIMIT`, `_VMCOMPRESSOR_SPACE_SHORTAGE`, `_ZONE_MAP_EXHAUSTION`, and `JETSAM_REASON_VNODE` (xnu `doc/vm/memorystatus_kills.md`).

The contrast with Linux is the trigger and the victim policy: the Linux OOM killer fires when an allocation cannot be satisfied (see [[strace-for-Incidents]] and [[vmstat-iostat-and-mpstat]] for the Linux side), while jetsam is a continuous control loop with priority bands and soft per-process limits.
The kill-reason document separates iOS from macOS behavior.
On macOS, `JETSAM_REASON_MEMORY_IDLE_EXIT` kills one opted-in idle daemon per second, up to 100 per normal-to-pressure transition, and `JETSAM_REASON_MEMORY_VMCOMPRESSOR_SPACE_SHORTAGE` runs a "no-paging-space" action (kill the largest process if it holds over half of the compressed pages, or run a process's voluntary `pcontrol` action) at most once every 5 seconds, then asks the user to Force Quit an application.
`JETSAM_REASON_MEMORY_DISK_SPACE_SHORTAGE` exists only with `CONFIG_FREEZE`, which the document says is currently just iOS (xnu `doc/vm/memorystatus_kills.md`).
Desktop macOS also records jetsam kills: the test host holds a root-owned `JetsamEvent-*.ips` report (`bug_type` 298, macOS 27.3) in `/Library/Logs/DiagnosticReports` whose kill reason is `per-process-limit` (measured 2026-11-28, one host).

### Per-process memory: footprint, not VSZ or RSS

`footprint` reports "memory considered dirty by the operating system kernel for purposes of accounting" and de-duplicates shared objects across the processes it is given (macOS `footprint(1)`).
The lab shows why `ps` cannot answer the same question.
The probe reserves 64 MiB and either touches every page or does not (output of lab `footprint`, macOS 27.3, Apple silicon, 2026-11):

| Probe | `footprint -f bytes` | RSS (KiB) | VSZ (KiB) |
| --- | --- | --- | --- |
| 64 MiB touched | 68338048 | 67024 | 488847344 |
| 64 MiB reserved, untouched | 1196368 | 1488 | 488847152 |

The virtual sizes differ by 192 KiB, while the footprints differ by about 64 MiB; an independent re-run on the same host reproduced the touched footprint exactly (68338048 bytes) and gave VSZ values 464 KiB apart in the other direction, which is why the lab asserts only a VSZ gap under 4 MiB.
A trivial process shows a VSZ near 466 GiB because every process maps the shared region (the one-process baseline above is 488847152 KiB), so VSZ carries no signal on macOS.
`vmmap -summary PID` prints "Physical footprint" and the region table, `leaks PID` looks for unreferenced malloc buffers, and `heap PID` groups live allocations by class (macOS `vmmap(1)`, `leaks(1)`, `heap(1)`); `leaks -outputGraph` writes a `.memgraph` that `vmmap`, `heap`, `footprint`, and `leaks` read offline.
Allocation stacks need `MallocStackLogging` set when the process starts (macOS `leaks(1)`).

### CPU and hangs: top, sample, spindump, tailspin

`top` on macOS has a logging mode (`-l samples`, 0 means forever) and the man page warns that "the first sample displayed will have an invalid %CPU"; the lab fixture shows the first sample with `0.0` for every row and the second with `124.9`, `76.6`, `65.5` for the top three.
`%CPU` is per core, so a multi-threaded process exceeds 100.
Put `command` last in `-stats` (`-stats pid,cpu,state,command`) so a process name containing a space does not shift the columns.
The state `stuck` is the man page's name for uninterruptible sleep, and `ps` shows the same state as `U` (see [[ps-and-Process-States]] and [[top-and-Load-Average]]).

`sample PID [duration [interval]]` "suspends the process at specified intervals (by default, every 1 millisecond), records the call stacks of all threads", with a default duration of 10 seconds, and writes `<name>_<date>_<time>.<XXXX>.sample.txt` in `/tmp` unless you pass `-file` (macOS `sample(1)`).
It works without root on your own processes: the lab samples a `/bin/sleep` child and finds `nanosleep` over `__semwait_signal` in the stack (lab `sample-sleep`).
`spindump` samples every process and needs root for the live system ("spindump must be run as root when sampling the live system", measured); its defaults are 10 seconds at 10 ms, and it can emit a heavy (count-sorted) or timeline format (macOS `spindump(8)`).
`tailspin` is the post-hoc version: it keeps a kernel trace ring so a save contains "about 20s prior to the save"; on this host `tailspin info` reports it enabled with a 100 MB buffer (macOS `tailspin(1)`, measured).
`sysdiagnose` bundles a spindump, `top` output, kernel zone data, kext status, recent logs, a System Profiler report, crash reports, disk and network state, and, for a named process, heap, leaks, and VM region data; it needs root and writes to `/var/tmp` (macOS `sysdiagnose(1)`).

### Syscalls and files: fs_usage, sc_usage, DTrace

`fs_usage` "requires root privileges due to the kernel tracing facility it uses"; the source checks `geteuid() != 0` and prints `'fs_usage' must be run as root...` (fs_usage.c; lab `priv-gate` measures exit status 1 and that message as a non-root user).
Its defaults hide the very shells you may be debugging: it excludes itself, Terminal, `telnetd`, `telnet`, `sshd`, `rlogind`, `tcsh`, `csh`, `sh`, and `zsh` unless you name processes explicitly (macOS `fs_usage(1)`).
The filters are `-f network|filesys|pathname|exec|diskio|cachehit`, `-t seconds` bounds the run, and the path column keeps only the last 28 bytes of a path.
`sc_usage` is the per-process, `top`-style view and also needs root.

`dtruss` is a 1030-line `/bin/sh` script written by Brendan Gregg (version 0.80 in its man page) that parses options with `getopts`, assembles a D program around `syscall:::entry`, and runs `dtrace` (macOS `/usr/bin/dtruss`, `dtruss(1m)`).
macOS also ships the other DTraceToolkit wrappers (`iotop`, `iosnoop`, `opensnoop`, `execsnoop`, `rwsnoop`, `topsyscall`, and more).
They all inherit DTrace's policy under SIP: the `dtrace` man page says destructive actions are not allowed even with `-w` when SIP is enabled and that "with default System Integrity Protection settings, D programs are not permitted to access kernel address values or kernel memory contents".
In the kernel, `dtrace_priv_kernel` fails when `dtrace_is_restricted() && !dtrace_are_restrictions_relaxed()`, and `dtrace_priv_kernel_destructive` fails whenever `dtrace_is_restricted()` (dtrace.c); the relaxing bit is `CSR_ALLOW_UNRESTRICTED_DTRACE (1 << 5)` in `csr.h`.
As a non-root user on this SIP-enabled host, `dtrace -n 'BEGIN { exit(0); }'` prints `dtrace: system integrity protection is on, some features will not be available` and then `DTrace requires additional privileges`, exit status 1 (lab `priv-gate`).

### Logs: the unified log

All unified-log messages are written to memory first, and severity decides what reaches disk (Apple, "Generating log messages from your code"):

| Level | `log` type code | Persisted to disk |
| --- | --- | --- |
| Debug | `Db` | No |
| Info | `I` | Only when collected with the `log` tool |
| Default (Notice) | `Df` | Yes, up to a storage limit |
| Error | `E` | Yes, up to a storage limit |
| Fault | `F` | Yes, up to a storage limit |

`log show` prints default-level messages and hides info, debug, and signposts unless you pass `--info`, `--debug`, `--signpost` (macOS `log(1)`).
Dynamic strings are redacted as `<private>` unless the call site marks them `%{public}` (Apple doc, "Redact Sensitive User Data"); on the test host, `log show --last 2m --style compact` printed thousands of lines with `<private>` fields from system daemons (measured 2026-11-28).
Persistence can be changed per subsystem with `sudo log config --mode "level:debug" --subsystem NAME` or a profile in `/Library/Preferences/Logging/Subsystems/` (Apple, "Customizing Logging Behavior While Debugging"); `log config` as non-root fails with `Must be root to run 'config' command` (measured).

The lab proves the persistence table from the command line, since `log emit` writes one message per level (`--type debug|info|default|error|fault`) and `log show --predicate 'subsystem == "..."'` reads them back.
On this host a debug message never appeared with `--info --debug`, the default view held exactly `Df E F`, and the info message was visible with `--info` about three seconds after `log emit` (lab `log-roundtrip`); the Apple table says info is persisted "only when collected with the log tool", so I assert the debug and default behavior and leave the info row to the documentation.

The useful filters are `--predicate` (an NSPredicate over `subsystem`, `category`, `process`, `processImagePath`, `sender`, `senderImagePath`, `messageType`, `eventType`, `eventMessage`) or a shorthand (`s=...`, `p=...`, `type=error`), `--last 5m`, `--start/--end`, and `--style compact|json|ndjson|syslog`.
`log stream --timeout 30 --level info` is the live tail, `log collect --last 1h --output X.logarchive` snapshots the store for later `log show --archive`, and `log stats` summarizes by process or sender (macOS `log(1)`).
Bound every `log show` with `--last` or `--start`: in this session `log stats --overview` over the whole store did not finish in two minutes, while `log show --last 3h` with a predicate returned in 2.4 seconds.
Diagnostic reports live in `/Library/Logs/DiagnosticReports` and `~/Library/Logs/DiagnosticReports`; on this host they hold mostly `.diag` files, plus `.spin`, `.hang`, and `.ips` (counts: 151, 4, 1, 2 on 2026-11-28, which includes a `JetsamEvent-*.ips` kill report).
For the Linux side of the same job see [[journalctl-Queries]] and [[Log-Triage-Pipelines]].

### Disk, network, power, scheduling

- Disk: BSD `iostat -d -w1 -c2` prints "averaged over the system uptime" on its first row, then per-interval rows; on this host a re-run printed 872 tps and then 9656 tps (macOS `iostat(8)`, measured). `fs_usage -f diskio` attributes I/O to a process.
- Network: `netstat -an -p tcp` and `netstat -s -p tcp` are the BSD forms, and `netstat -m` shows the mbuf pool (`2349/3021 mbufs in use` here); `nettop -P -l 1 -J bytes_in,bytes_out -n` gives per-process traffic without root (measured); sockets per process are `lsof` ([[lsof]]), and the Linux `ss` has no counterpart ([[ss-and-Socket-States]]).
- Power and thermal: `powermetrics` needs root (as non-root it prints `powermetrics must be invoked as the superuser`, measured), samples every 5000 ms by default, and its power numbers are estimates that "should not be used for any comparison between devices" (macOS `powermetrics(1)`); `pmset -g therm` and `pmset -g assertions` run without root and answer "is it throttled" and "what is keeping it awake".
- Scheduling: `taskpolicy` runs a program under altered I/O policy (`-d`, `-g`), QoS clamp (`-c`), background priority (`-b`), memory limit in MiB (`-m`), or jetsam priority (`-j`) via `setiopolicy_np` and `setpriority`, and its `-p PID` form changes a running process but accepts only `-b`, `-B`, `-t`, and `-l` (macOS `taskpolicy(8)` synopsis); that is the macOS lever where [[CPU-Affinity-and-chrt]] pins and sets real-time classes on Linux.
- Services: `launchctl list` prints PID, last exit status, and label per job; `launchctl print system` and `launchctl print user/UID` show full service state.

### Shell-level mechanics

- `log` resolves differently per shell: native zsh has a builtin `log` (it lists watched users), so `log show --last 1m` fails with `zsh:log:1: too many arguments`; `zsh --emulate sh`, bash, dash, and ksh93 find `/usr/bin/log`; `disable log` removes the builtin in zsh (measured, lab `log: native zsh shadows ...`).
- `/bin/sh` and `/bin/bash` are bash 3.2.57 (see [[Bash-3-2-on-macOS]]); `macdiag.sh` is POSIX `sh` and ran under it.
- Stock tools are not on every `PATH`: `lsof` is `/usr/sbin/lsof`, and `top` may be an alias in an interactive shell (it was `btop` in the author's zsh); scripts should set `PATH=/usr/bin:/bin:/usr/sbin:/sbin` as `macdiag.sh` does.
- The userland is BSD: no `date -d`, `grep -P`, `ps --sort`, `stat -c`, or bare `sed -i`; use `date -r SECONDS`, `stat -f`, `sed -i ''`, and `ps -r` or `ps -m` for CPU or memory sort (lab `utility-features`, macOS 27.3).
  macOS 27.3 ships `/usr/bin/timeout` (as of 2026-11); its man page says only that the command first appeared in FreeBSD 10.3 and does not name the macOS release that added it, so a script that must run on older macOS should not assume it (macOS `timeout(1)`, HISTORY).
- `ps` states differ from Linux: BSD `ps` uses `U` for uninterruptible wait, `I` for idle more than about 20 seconds, `S` for sleeping less than about 20 seconds, and `T` for stopped (macOS `ps(1)`), while Linux uses `D` for uninterruptible sleep (man7 `ps(1)`); POSIX leaves the meaning "implementation-defined" (POSIX.1-2024 XCU ps, STDOUT).
  `ps -aux` fails on macOS because `-u` takes a user name there; write `ps aux` or `ps -ax`.

### A first-five-minutes sequence

| Question | Command | Root |
| --- | --- | --- |
| Is memory under pressure? | `sysctl -n kern.memorystatus_vm_pressure_level` and `meminfo --summary` | no |
| Is it swapping or compressing now? | `vm_stat -c 5 1` (ignore row 1), `sysctl vm.swapusage` | no |
| Who is using CPU? | `top -l 2 -n 10 -o cpu -stats pid,cpu,state,command` (read sample 2) | no |
| Who owns the memory? | `footprint -p NAME`, `vmmap -summary PID` | same uid |
| Why is one process stuck? | `sample PID 5 -file out.txt` | same uid |
| Why is the whole machine slow? | `sudo spindump -notarget 10 10 -o DIR` | yes |
| What files is it touching? | `sudo fs_usage -t 10 -f filesys NAME` | yes |
| What happened earlier? | `log show --last 30m --style compact --predicate 'messageType == fault'` | no |
| Thermal or power? | `pmset -g therm`, `sudo powermetrics -n 1 -i 1000` | partly |

## Numbers and limits

| Quantity | Value | Source | As of |
| --- | --- | --- | --- |
| Page size on the test host | 16384 bytes | lab `pagesize-check` | 2026-11, macOS 27.3, Apple silicon |
| Physical memory of the test host | 38654705664 bytes = 2359296 pages | lab `memsize-check` | 2026-11 |
| `vm_stat` banner repeat | every 21 rows, with a cumulative row after it | vm_stat.c `print_stats` | main branch 2026-11 |
| `vm_stat` suffix | `K` is `n / 1000` | vm_stat.c `pstat` | 2026-11 |
| Pressure sysctl values | 1 normal, 2 warn, 4 critical | kern_memorystatus_notify.c, dispatch/source.h | 2026-11 |
| Kernel pressure enum | 0 Normal, 1 Warning, 2 Urgent, 3 Critical, 4 Jetsam | xnu `memorystatus_notify.md` | 2026-11 |
| Jetsam priority levels | 210 | xnu `memorystatus.md` | 2026-11 |
| Compressor compact threshold (macOS) | `0.5 * AVAILABLE_MEMORY` | xnu `memorystatus_notify.md` | 2026-11 |
| Swap and unthrottle thresholds (macOS) | `0.4` and `0.29` of `AVAILABLE_MEMORY` | xnu `memorystatus_notify.md` | 2026-11 |
| Footprint of 64 MiB touched / untouched | 68338048 / 1196368 bytes | lab `footprint` | 2026-11 |
| VSZ of a trivial process | about 488.8 million KiB | lab `footprint` | 2026-11 |
| `sample` defaults | 10 s duration, 1 ms interval | `sample(1)` | macOS 27.3 |
| `spindump` defaults | 10 s duration, 10 ms interval | `spindump(8)` | macOS 27.3 |
| `tailspin` history and buffer | about 20 s, 100 MB default | `tailspin(1)`, `tailspin info` | macOS 27.3 |
| `powermetrics` default interval | 5000 ms | `powermetrics(1)` | macOS 27.3 |
| `fs_usage` path column | last 28 bytes | `fs_usage(1)` | macOS 27.3 |
| `kern.maxfiles` / `kern.maxfilesperproc` | 276480 / 138240 | `sysctl` on one host | 2026-11-28 |
| `kern.argmax` / `kern.maxproc` | 1048576 / 9000 | `sysctl` on one host | 2026-11-28 |
| Logical CPUs (6 + 6 perf levels) | 12 | `sysctl hw.ncpu` | 2026-11-28 |
| Whole-store `log stats --overview` | did not finish in 120 s | measured once | 2026-11-28 |
| `log show --last 3h` with a predicate | 2.4 s | measured once | 2026-11-28 |

The host was heavily loaded during measurement (load average 19 to 34 on 12 logical CPUs), so no timing here is a benchmark; the sizes and formats are what the lab asserts.

## Portability

`macdiag.sh` is POSIX `sh`; the parsing modes run on any platform and the live modes exit 3 with `not-darwin` elsewhere.
Evidence marked "run" was executed on the macOS 27.3 host; "not run" means the lab asserts it but the shell matrix has not run it yet (as of 2026-11).

| Shell | `command -v log` (macOS unless stated) | Parsing and live modes | Evidence |
| --- | --- | --- | --- |
| POSIX `sh` (macOS `/bin/sh`, bash 3.2.57 POSIX mode) | `/usr/bin/log` | all 17 lab tests (one after a fix, see Worked example) | run |
| macOS bash 3.2 | `/usr/bin/log` | same script as above | run (`type log` only) |
| current bash (Homebrew) | `/usr/bin/log` | all 17 lab tests | run |
| zsh (native) | `log`, a builtin; `log show` fails with `too many arguments` | `log` test | run (that test only) |
| zsh `--emulate sh` | `/usr/bin/log` | `log` test | run (that test only) |
| dash | `/usr/bin/log` | not run | run (`type log` only) |
| ksh93 (macOS ksh93u+ 2012) | `/usr/bin/log` (`type` says tracked alias) | `log` test | run (that test only) |
| mksh, yash, posh, BusyBox ash | not installed on the test host; the lab expects `/usr/bin/log` by ordinary `PATH` search | all tests | not run |
| Linux (Debian 13: dash, bash, mksh, posh, ksh93, zsh) | `command -v log` fails in every shell except native zsh, which prints `log` (builtin) | live modes must print `not-darwin` and exit 3 | run (`command -v log` only, Debian image) |

| Utility | macOS stock (27.3) | GNU/Linux |
| --- | --- | --- |
| `date -d @0` | fails (`illegal option`) | not checked here |
| `date -r 0 +%Y` | works (BSD form, seconds since epoch) | not checked here |
| `grep -P` | fails (BSD grep 2.6.0-FreeBSD) | not checked here |
| `ps --sort=pid` | fails | documented in man7 `ps(1)` |
| `stat -c %s` / `stat -f %z` | fails / works | not checked here |
| `sed -i 's/x/y/' f` | fails; `sed -i '' ...` works | not checked here |
| `/usr/bin/timeout` | present | not checked here |
| `vmstat free mpstat pidstat sar ss strace ltrace perf bpftrace journalctl` | all missing from the stock `PATH` | the Linux tools themselves |

GNU manuals were not reachable from this environment (connection timed out), so the GNU column is empty except where a fetched man7 page states it.
BusyBox and uutils behavior was not checked.

## Worked example

The lab is [lab](../labs/20-macos-diagnostics/): `macdiag.sh` (probes), `memprobe.c` (a heap that is touched or not), `fixtures/` (real captures from the 27.3 host), and `macdiag.bats` (17 tests).
Simplified excerpt of the memory probe in `macdiag.sh footprint WORKDIR touch|untouched MIB`:

```sh
"${CC:-cc}" -Wall -Wextra -Werror -o "$work/memprobe" "$here/memprobe.c"
"$work/memprobe" "$mode" "$mib" >"$work/ready" &   # prints "ready" once pages are in their final state
pid=$!
# poll until "ready" appears, then:
fp=$(footprint -f bytes "$pid" | awk '{ for (i = 1; i < NF; i++) if ($i == "Footprint:") { print $(i + 1); exit } }')
mem=$(ps -o rss=,vsz= -p "$pid")
kill "$pid"; wait "$pid" 2>/dev/null
```

Output captured on the 27.3 host:

```text
mode=touch mib=64 footprint_bytes=68338048 rss_kib=67024 vsz_kib=488847344
mode=untouched mib=64 footprint_bytes=1196368 rss_kib=1488 vsz_kib=488847152
```

The interval parser on the fixture `vm_stat -c 3 1` (row 1 is cumulative, rows 2 and 3 are one-second deltas):

```text
row=1 kind=totals free=70687 faults=9602314K faults_min=9602314000 pageins=192883K swapouts=17214025
row=2 kind=delta free=68166 faults=41470 faults_min=41470 pageins=145 swapouts=0
row=3 kind=delta free=85049 faults=49357 faults_min=49357 pageins=526 swapouts=0
```

The `log emit` round trip (`log-roundtrip`) and the `sample` probe (`sample-sleep`):

```text
with_info_debug=Df E F I
default_view=Df E F
Call graph:=yes
nanosleep=yes
__semwait_signal=yes
Physical footprint:=yes
```

The author ran the lab on the macOS host: all 17 tests passed under `LAB_SHELL=bash`; under the default `sh` one assertion (`log-roundtrip`) had a pattern bug that was fixed and the test then passed; `zsh`, `zsh --emulate sh`, and `/bin/ksh` ran only the `log` test.
No other shell, no Linux image, and no root-only path (`fs_usage`, `spindump`, `sysdiagnose`, `powermetrics`, `dtruss` as root) was run.

## Pitfalls

> [!warning] `log` is a zsh builtin
> Trigger: typing `log show ...` in native zsh, in an interactive session or a `#!/bin/zsh` script.
> Symptom: `zsh:log:1: too many arguments` and no output (measured; the bare builtin lists watched users).
> Fix: call `/usr/bin/log`, or run `disable log` once; `zsh --emulate sh` and every other shell tested resolve the tool.

> [!warning] The first sample is not a rate
> Trigger: reading the first block of `top -l N` or the first row of `vm_stat -c N S`.
> Symptom: every `%CPU` is `0.0` in the top block (fixture), and `vm_stat` shows totals such as `9602314K` faults (vm_stat.c `banner` zeroes `last`; `top(1)`: "the first sample displayed will have an invalid %CPU").
> Fix: take the last sample, and drop the row after every `vm_stat` banner.

> [!warning] `K` is thousands, and free is not "free"
> Trigger: converting a `vm_stat` column to bytes, or alerting on "Pages free".
> Symptom: a value off by 2.4 percent (`K` is 1000, not 1024), a hard-coded 4096 off by 4x on 16 KiB-page hardware, and a low free count that pages nobody because pressure is normal.
> Fix: take the page size from the header, treat suffixed values as lower bounds, and alert on `kern.memorystatus_vm_pressure_level` greater than 1 plus swap and compression rates.

> [!warning] VSZ and RSS lie about cost
> Trigger: ranking processes by `ps -o vsz` or by RSS.
> Symptom: every process shows about 466 GiB of VSZ, and RSS misses compressed and swapped dirty pages.
> Fix: `footprint -p NAME` and `top -o mem` (physical footprint per the `top(1)` key list).

> [!warning] fs_usage hides your shell
> Trigger: running `sudo fs_usage` while debugging a `zsh` or `sh` script.
> Symptom: the script's file activity is missing, because `sh` and `zsh` are in the default exclusion list (`fs_usage(1)`).
> Fix: name the process, `sudo fs_usage -w -f filesys zsh`, since an explicit name overrides the default.

> [!warning] An unbounded `log show`
> Trigger: `log show` or `log stats` with no `--last` or `--start`.
> Symptom: minutes of CPU and a huge stream; `log stats --overview` did not finish in two minutes here.
> Fix: always bound by time and predicate, `log show --last 30m --style compact --predicate 'subsystem == "X"'`, and use `--style ndjson` for pipelines.

> [!warning] Debug and info are gone unless enabled before the event
> Trigger: looking for a debug message after an incident.
> Symptom: nothing, because debug is memory-only and info reaches disk only when collected with the `log` tool (Apple, "Choose the Appropriate Log Level"; measured: no `Db` record after `log emit --type debug`).
> Fix: raise the level before reproducing, `sudo log config --mode "level:debug" --subsystem NAME`, and reset it with `--reset` afterwards.

> [!warning] `ps -aux`
> Trigger: Linux muscle memory.
> Symptom: macOS reads `-u` as "user name" and fails or lists user `x` (`ps(1)`: "ps -aux will fail (unless you want to know about user x)").
> Fix: `ps aux` or `ps -ax -o pid,stat,pcpu,rss,command`, and `-r` or `-m` for the CPU or memory sort.

> [!warning] Default `sample` output lands in `/tmp`
> Trigger: `sample PID` with no `-file`.
> Symptom: a world-listable file `<name>_<date>_<time>.<XXXX>.sample.txt` holding call stacks, library paths, and thread names (`sample(1)`).
> Fix: pass `-file` inside a private directory and delete it when done.

## Security and robustness

- Privilege boundaries are the design: same-uid tools (`top`, `vm_stat`, `sample`, `footprint`, `vmmap`, `leaks`) work unprivileged and `fs_usage`, `sc_usage`, `spindump`, `powermetrics`, and `log config` refuse with explicit messages (measured).
  A script should test `id -u` first and print the exact `sudo` line, never prompt.
- SIP is a control, not an obstacle: do not run `csrutil disable` on a shared or production Mac to get `dtruss` working; prefer `fs_usage`, `sample`, and `spindump`, which do not depend on DTrace policy.
- `sysdiagnose` gathers logs, crash reports, network state, and I/O Kit data (`sysdiagnose(1)`); treat its archive as sensitive, and note that an unprivileged application was once able to trigger one, fixed in macOS Catalina 10.15.4 and in Security Update 2020-002 for Mojave and High Sierra (NVD CVE-2020-9786, published 2020-10-27, "An application may be able to trigger a sysdiagnose"; NVD lists base scores 3.3 under CVSS 3.1 and 4.3 under CVSS 2.0).
- `memory_pressure -l critical` applies real memory pressure until the critical notifications fire, and `-S` simulates a level for a set duration (`memory_pressure(1)`); never run either on a host others share, because every process is told the level changes.
- Bound everything: `sample PID 5`, `fs_usage -t 10`, `top -l 2`, `log stream --timeout 30`, `powermetrics -n 1`; wrap the whole probe in `/usr/bin/timeout` where available (27.3) and kill the process group on exit, as `macdiag.sh` does for its background `sleep` and `memprobe`.
- Prefer machine formats over scraping: `log show --style ndjson`, `footprint -j FILE`, `system_profiler -json`, `powermetrics -f plist`, `sysctl -n`; the lab parsers exist only because `vm_stat` and `top` have no structured mode.
- Never put credentials or PII in `log emit` messages; they land in a store that `sysdiagnose` and `log collect` copy elsewhere.

## The principal's view

The decision is how much macOS-specific diagnostic machinery to own.
For a fleet of developer laptops and CI Macs, own a small, tested wrapper (see [[Runbooks-as-Tested-Scripts]]) that does five things: reads the pressure level and swap rate, takes the second `top` sample, captures `sample` for the top CPU process, collects a bounded `log show` for faults, and writes a `sysdiagnose` only on request with a named root step.
That keeps the common path unprivileged, avoids touching SIP, and produces evidence an engineer can read without a Mac expert.

The trade-off is depth for safety.
DTrace gives you syscall-level answers (the Linux `strace` and `bpftrace` role, [[strace-for-Incidents]], [[bpftrace-One-Liners]]), but only with SIP relaxed, which is not an acceptable standing state for a managed fleet, so the principal choice is `fs_usage` plus `sample` for most questions and Instruments (not covered here) for profiling a build you own.
Use a different tool when the question is fleet-wide ("which 3 percent of Macs swap daily") because per-host command-line probes do not aggregate, and when the target runs in a Linux VM or container on the Mac, because the kernel you are diagnosing there is Linux and the tools in [[Sixty-Second-Linux-Analysis]] apply inside it.
Know the dated facts: `meminfo`, `log emit`, and `/usr/bin/timeout` are in 27.3 (as of 2026-11) and not guaranteed on older releases.

## Interview questions

> [!question] L5: `vm_stat` shows 70 thousand free pages on a 36 GiB Mac and the machine feels slow. Is it out of memory?
>
> > [!success]- Answer
> > Not from that number alone.
> > "Pages free" excludes speculative pages, and macOS keeps free memory low by design because it uses RAM for file cache and the compressor.
> > Check `sysctl -n kern.memorystatus_vm_pressure_level` (1 normal, 2 warn, 4 critical), then the rates: `vm_stat -c 5 1` compressions, decompressions, pageins, and swapouts, ignoring row 1.
> > Multiply pages by the page size from the header, 16384 on Apple silicon, not 4096.
> >
> > Follow-up: What does `meminfo --summary` add over `vm_stat`?

> [!question] L5: Which sample of `top -l 2` do you read, and why?
>
> > [!success]- Answer
> > The second.
> > `top(1)` says the first sample has an invalid `%CPU`, because CPU is computed from the delta to the previous sample.
> > In the lab fixture the first sample shows `0.0` for every row and the second shows `124.9` for the top process.
> > Use `-stats pid,cpu,state,command` with the command last, so names with spaces stay in one field.
> >
> > Follow-up: Why can `%CPU` exceed 100?

> [!question] L5: Predict the output of `zsh -c 'log show --last 1m | head -1'` on a Mac.
>
> > [!success]- Answer
> > `zsh:log:1: too many arguments`.
> > Native zsh has a builtin named `log` that takes no such arguments, and it shadows `/usr/bin/log`.
> > `/usr/bin/log show --last 1m` or `zsh --emulate sh` runs the tool, and `disable log` removes the builtin.
> >
> > Follow-up: How would you make a `#!/bin/zsh` script immune?

> [!question] L6: Debug this script; it reports nonsense or fails on an M-series Mac.
>
> ```sh
> #!/bin/sh
> free_pages=$(vm_stat | awk '/free/ {print $3}')
> echo "$((free_pages * 4096 / 1048576)) MiB free"
> ```
>
> > [!success]- Answer
> > Three bugs.
> > `$3` is `70688.` (from the lab fixture `vm_stat-arm64.txt`) with the trailing dot, which is not a valid arithmetic operand in `sh`.
> > The page size is hard-coded to 4096, but the header says 16384 on this hardware.
> > "Free" is the wrong signal anyway; it excludes speculative pages and says nothing about pressure.
> > Parse the header (`macdiag.sh vmstat-mib FILE` does) or read `sysctl -n hw.pagesize`, strip the dot with `+0` in awk, and alert on the pressure level instead.
> >
> > Follow-up: Why does the awk pattern `/free/` stay fragile on newer hardware?

> [!question] L6: `sudo fs_usage` shows nothing while your `zsh` deploy script runs. Why?
>
> > [!success]- Answer
> > `fs_usage` excludes itself, Terminal, `telnet`, `telnetd`, `sshd`, `rlogind`, `tcsh`, `csh`, `sh`, and `zsh` by default.
> > Naming a process overrides the default, so `sudo fs_usage -w -f filesys zsh` shows it, and `-t 10` bounds the run.
> > It needs root because it uses the kernel trace facility; non-root exits 1 with `'fs_usage' must be run as root...`.
> >
> > Follow-up: How would you find which file a blocked process is waiting on without root?

> [!question] L6: Explain footprint, RSS, and VSZ with a measurement.
>
> > [!success]- Answer
> > In the lab a probe reserves 64 MiB.
> > Touched: footprint 68338048 bytes, RSS 67024 KiB.
> > Untouched: footprint 1196368 bytes, RSS 1488 KiB.
> > VSZ is about 488.8 million KiB in both cases and differs by only 192 KiB in that capture (under 1 MiB in a re-run), because every process maps the shared region.
> > Footprint is the kernel's dirty-memory accounting and de-duplicates shared objects; VSZ carries no signal on macOS.
> >
> > Follow-up: How do compressed or swapped pages show up in each?

> [!question] L6: Why does the lab assert that `log emit --type debug` never appears but leaves the info row to documentation?
>
> > [!success]- Answer
> > The Apple table says debug is never persisted and info is persisted only when collected with the `log` tool.
> > The measured default view was exactly `Df E F`, and no `Db` record appeared even with `--info --debug`.
> > The info record did appear with `--info`, which the documentation does not obviously predict for a message from `log emit`, so asserting it would encode an observation of one host, not a contract.
> >
> > Follow-up: What would you change to keep debug messages for an incident tomorrow?

> [!question] L7+: Compare jetsam and the Linux OOM killer, and say how you would investigate a "my app just disappeared" report.
>
> > [!success]- Answer
> > The OOM killer reacts to a failed allocation; jetsam is a continuous loop (the `VM_memorystatus_1` thread) that watches `memorystatus_available_pages` against `kern.memstat_*_mb` thresholds and kills in ascending jetsam priority bands, with per-process limits and a separate pressure-notification thread (xnu `doc/vm/memorystatus*.md`).
> > Investigate in order: pressure level and swap now, diagnostic reports in `/Library/Logs/DiagnosticReports` and `~/Library/Logs/DiagnosticReports` for `JetsamEvent-*.ips`, `.diag`, `.ips`, `.spin`, then `log show --last` around the time with a `process` predicate.
> > Start from the `JetsamEvent-*.ips` report, which names the kill reason (`per-process-limit` on the test host), rather than from a log message match.
> >
> > Follow-up: What does `sysctl kern.memorystatus_vm_pressure_level` return at Critical, and why not 3?

> [!question] L7+: Design the incident bundle for a CI Mac that went unresponsive, within one minute and without disabling SIP.
>
> > [!success]- Answer
> > Unprivileged first, in parallel and bounded: `sysctl` pressure and `vm.swapusage`, `top -l 2`, `vm_stat -c 5 1`, `pmset -g therm`, `log show --last 30m --predicate 'messageType == fault'`.
> > Then one named root step: `sudo spindump -notarget 10 10 -o DIR`, and run `sudo sysdiagnose -u` (`-u` disables UI feedback) only after the minute is spent, because the man page lists many collections and gives no duration.
> > Budget the minute for the unprivileged captures and the `spindump`.
> > Save `sample` output for the top CPU process into a private directory, not `/tmp`.
> > Do not use `dtruss`; SIP blocks the kernel parts, and `fs_usage -t 10` answers the file questions.
> > Treat the bundle as sensitive; it contains logs and system state.
> >
> > Follow-up: Which part of this would you move into a tested runbook, and how would you test it without a real hang?

## Related

Prerequisites: [[journalctl-Queries]]

Next: [[CPU-Affinity-and-chrt]]

See also: [[macOS-vs-Linux-Toolchain-Mechanics]], [[Bash-3-2-on-macOS]], [[Sixty-Second-Linux-Analysis]], [[Runbooks-as-Tested-Scripts]]

Across the vault: [[macOS-Instruments-xctrace-and-DTrace]].

## Further reading

- Apple, "Generating log messages from your code" (https://developer.apple.com/documentation/os/generating-log-messages-from-your-code): the level and persistence table the log section relies on.
- Apple, "Customizing logging behavior while debugging" (https://developer.apple.com/documentation/os/customizing-logging-behavior-while-debugging): `log config` and logging profiles.
- xnu `doc/vm/memorystatus.md`, `memorystatus_kills.md`, `memorystatus_notify.md` (https://github.com/apple-oss-distributions/xnu/tree/main/doc/vm): the kernel's own description of jetsam, kill reasons, and pressure thresholds.
- `bsd/kern/kern_memorystatus_notify.c` in the same tree: `sysctl_memorystatus_vm_pressure_level` and the level conversion.
- `system_cmds` `vm_stat/vm_stat.c` and `fs_usage/fs_usage.c` (https://github.com/apple-oss-distributions/system_cmds): why the first row is cumulative, what `K` means, and the root check.
- `xnu/bsd/dev/dtrace/dtrace.c` and `bsd/sys/csr.h`: how SIP restricts DTrace.
- macOS man pages on the host: `top(1)`, `vm_stat(1)`, `meminfo(1)`, `footprint(1)`, `vmmap(1)`, `leaks(1)`, `sample(1)`, `spindump(8)`, `tailspin(1)`, `sysdiagnose(1)`, `fs_usage(1)`, `log(1)`, `powermetrics(1)`, `taskpolicy(8)`, `dtrace(1)`: the authoritative flag lists for the release you run.
- POSIX.1-2024 `ps` (https://pubs.opengroup.org/onlinepubs/9799919799/utilities/ps.html): what is portable about process listing and what is implementation-defined.
- NVD record for CVE-2020-9786 (https://services.nvd.nist.gov/rest/json/cves/2.0?cveId=CVE-2020-9786): the sysdiagnose trigger issue.
