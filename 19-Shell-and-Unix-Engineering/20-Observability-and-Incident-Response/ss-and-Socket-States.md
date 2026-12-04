---
type: playbook
track: [sde, distinguished, low-latency]
level:
status: solid
last_reviewed:
sources:
  - "https://man7.org/linux/man-pages/man8/ss.8.html"
  - "https://man7.org/linux/man-pages/man7/sock_diag.7.html"
  - "https://man7.org/linux/man-pages/man7/tcp.7.html"
  - "https://www.rfc-editor.org/rfc/rfc9293.txt"
  - "https://raw.githubusercontent.com/torvalds/linux/master/include/net/tcp_states.h"
  - "https://raw.githubusercontent.com/torvalds/linux/master/net/ipv4/tcp_diag.c"
  - "https://raw.githubusercontent.com/torvalds/linux/master/net/ipv4/tcp_ipv4.c"
  - "https://raw.githubusercontent.com/torvalds/linux/master/net/ipv4/tcp_input.c"
  - "https://raw.githubusercontent.com/torvalds/linux/master/net/ipv4/tcp_minisocks.c"
  - "https://raw.githubusercontent.com/torvalds/linux/master/net/ipv4/proc.c"
  - "https://raw.githubusercontent.com/torvalds/linux/master/include/net/sock.h"
  - "https://raw.githubusercontent.com/torvalds/linux/master/include/net/tcp.h"
  - "https://raw.githubusercontent.com/torvalds/linux/master/net/socket.c"
  - "https://raw.githubusercontent.com/torvalds/linux/master/Documentation/networking/ip-sysctl.rst"
  - "https://raw.githubusercontent.com/shemminger/iproute2/main/misc/ss.c"
  - "https://raw.githubusercontent.com/ecki/net-tools/master/netstat.c"
  - "https://raw.githubusercontent.com/torvalds/linux/master/net/ipv6/tcp_ipv6.c"
  - "https://man7.org/linux/man-pages/man5/proc_pid_fd.5.html"
  - "https://github.com/brona/iproute2mac"
---

# ss and Socket States

> [!summary] Claim
> `ss` reads the kernel's TCP state machine directly over netlink, so a socket's state, its two queue columns, and its timer tell you which side of the connection is stuck and why, provided you know that the same column means different things for a listener and a connection and that the default listing hides LISTEN and TIME-WAIT.

Part of [Observability and Incident Response](README.md) in [Shell and Unix Engineering](../README.md).

## TL;DR

- Mechanism: `ss` sends a `SOCK_DIAG_BY_FAMILY` dump request on a `NETLINK_SOCK_DIAG` socket and prints the `inet_diag_msg` replies, one per socket, with the kernel's `sk_state` mapped to a name (`sock_diag(7)`, `misc/ss.c` `tcp_show`).
- Rule: always spell the state set out (`ss -tan`, `ss -tln`, `ss -tan state close-wait`), because the default state set is "connected, minus TIME-WAIT and SYN-RECV".
- Trap: for a LISTEN socket `Recv-Q` is the current accept-queue length and `Send-Q` is the backlog limit; for every other TCP socket `Recv-Q` is unread bytes and `Send-Q` is unacknowledged plus unsent bytes (`net/ipv4/tcp_diag.c`, `tcp_diag_get_info`).
- Portability: `ss` is a Linux tool.
  The BSD `netstat -an -p tcp` uses underscore-spelled states such as `TIME_WAIT` and `FIN_WAIT_2`.
  The lab uses `lsof -iTCP` for live macOS observations of sockets that a process still owns.
- When not to use it: for per-packet questions (retransmit cause, reordering) use a capture or `bpftrace`; `ss` is a snapshot of counters and state, not a trace.

## Mental model

```mermaid
flowchart LR
  subgraph passive["Passive side (server)"]
    LISTEN["LISTEN<br/>Recv-Q = accept queue now<br/>Send-Q = backlog limit"]
    SYNR["SYN_RECV<br/>request sock, not in default ss"]
    ESTP["ESTABLISHED<br/>Recv-Q = unread bytes"]
    CW["CLOSE_WAIT<br/>peer closed, we have not"]
    LA["LAST_ACK"]
  end
  subgraph active["Active side (client)"]
    SS["SYN_SENT"]
    ESTA["ESTABLISHED<br/>Send-Q = unacked + unsent"]
    FW1["FIN_WAIT1"]
    FW2["FIN_WAIT2"]
    TW["TIME_WAIT<br/>60 s on Linux, hidden by default"]
  end
  SS -->|"SYN"| LISTEN
  LISTEN -->|"SYN accepted"| SYNR
  SYNR -->|"final ACK, child queued"| ESTP
  SS -->|"SYN+ACK"| ESTA
  ESTA -->|"close() sends FIN"| FW1
  FW1 -->|"ACK of FIN"| FW2
  ESTP -->|"FIN received"| CW
  CW -->|"close() sends FIN"| LA
  FW2 -->|"FIN received, ACK sent"| TW
  LA -->|"ACK of FIN"| GONE["socket destroyed"]
  TW -->|"timer expires"| GONE
  KERN["kernel hash tables<br/>sk_state 1..13"] --> NL["sock_diag netlink dump"] --> SSBIN["ss: filter, format, print"]
```

The top two boxes are the lifetime of one connection seen from each end: the client sends the SYN, the listener parks a request socket (`SYN_RECV`) until the third packet arrives, and only then does the child move into the listener's accept queue and become `ESTABLISHED`.
The active closer walks `FIN_WAIT1`, `FIN_WAIT2`, `TIME_WAIT`; the passive closer sits in `CLOSE_WAIT` for exactly as long as its application takes to call `close()`, then `LAST_ACK`.
The bottom row is the observation path: the kernel keeps `sk_state` values 1 to 13, `sock_diag` dumps them over netlink, and `ss` applies your state and address filters to the stream.
Every incident reading of `ss` is therefore a statement about which arrow a socket stopped on and which side owes the next packet or the next system call.

## How it works

### The state machine, and where Linux departs from it

RFC 9293 section 3.3.2 names eleven states: LISTEN, SYN-SENT, SYN-RECEIVED, ESTABLISHED, FIN-WAIT-1, FIN-WAIT-2, CLOSE-WAIT, CLOSING, LAST-ACK, TIME-WAIT, and the fictional CLOSED (no TCB, no connection).
Linux stores the state in `sk->sk_state` using the enum in `include/net/tcp_states.h`: `TCP_ESTABLISHED = 1` through `TCP_CLOSING = 11`, then `TCP_NEW_SYN_RECV = 12` and `TCP_BOUND_INACTIVE = 13`, with `TCP_STATE_MASK` 0xF.
The two extra values are implementation details.
`TCP_NEW_SYN_RECV` marks a lightweight request socket for a connection that has received a SYN but not yet its third packet; the header comment calls `TCP_BOUND_INACTIVE` a "Pseudo-state for inet_diag" for sockets that are bound but neither listening nor connecting.
`ss` refuses `new-syn-recv` as a user-supplied state name and prints `UNDEF` for both values (`misc/ss.c`, `scan_state` and `sock_state_print`), so you will never see them in its output; iproute2 6.15.0 answers `ss -tan state new-syn-recv` with "ss: wrong state name: new-syn-recv" and exit status 255 (measured 2026-11-28).

The spec says an active closer MUST linger in TIME-WAIT for 2xMSL (RFC 9293 section 3.6.1, MUST-13) and takes MSL to be 2 minutes (section 3.4.2, "Knowing When to Keep Quiet").
Linux does not follow the 4-minute figure: `TCP_TIMEWAIT_LEN` is `60*HZ` in `include/net/tcp.h`, a compile-time constant, not a sysctl.

### Request sockets, the accept queue, and the two limits

A listener has two distinct queues, and `ss` shows one of them.

1. The SYN queue holds request sockets in `SYN_RECV`, one per received SYN that has not been completed.
   Its per-listener limit is `net.ipv4.tcp_max_syn_backlog`; each request socket costs about 304 bytes (`ip-sysctl.rst`).
   When it is full and syncookies are enabled (`tcp_syncookies`, default 1), `tcp_syn_flood_action` in `net/ipv4/tcp_input.c` increments `TCPReqQFullDoCookies`, logs "TCP: Possible SYN flooding on port ADDR:PORT. Sending cookies." once per listener (rate-limited, and not at all when `tcp_syncookies` is 2), and answers with a cookie instead of keeping state; with cookies off it increments `TCPReqQFullDrop` and drops.
2. The accept queue holds fully established children that `accept(2)` has not yet returned.
   Its limit is the `backlog` argument to `listen(2)`, clamped to `net.core.somaxconn` in `__sys_listen_socket` (`net/socket.c`).
   `sk_acceptq_is_full` in `include/net/sock.h` is `sk_ack_backlog > sk_max_ack_backlog`, a strict greater-than, so a listener with backlog N admits N+1 connections before it reports full.

When a SYN arrives and the accept queue is already full, `tcp_conn_request` increments `LINUX_MIB_LISTENOVERFLOWS` (`TcpExt ListenOverflows` in `/proc/net/netstat`, name from `net/ipv4/proc.c`) and drops the SYN silently with no RST.
The client sits in `SYN_SENT` and retransmits.
Measured on Linux 7.2 (the Debian shell-matrix image, 2026-11-28): with the lab's `backlog 1 3` helper running, `nstat -az TcpExtListenOverflows` read 3 after about 3 s, while `/proc/net/tcp` showed the third client in state `02` with timer `01` and `retrnsmt` 2, consistent with the original SYN plus two retransmits all being dropped.
If the overflow happens at the third packet instead, `tcp_check_req` in `net/ipv4/tcp_minisocks.c` takes the `listen_overflow` path: with `tcp_abort_on_overflow` off (the default) it marks the request `acked`, returns without creating the child, and sends nothing, so a burst can recover once the queue drains (`ip-sysctl.rst`: "connection will recover"); with it on, control falls through to `embryonic_reset` and the client gets a RST.
`ip-sysctl.rst` is blunt about the second setting: enable it only if the daemon cannot be tuned to accept faster, because it can harm clients.

### What `ss` reads and what the columns mean

`ss` builds an `inet_diag_req_v2` (family, protocol, extension flags, state bitmask `idiag_states`, socket id) and sends it on a `NETLINK_SOCK_DIAG` socket as a dump request (`sock_diag(7)`); `sockdiag_send` in `misc/ss.c` copies the state set into `idiag_states`.
The state bitmask is how the kernel filters before copying, which is why `ss state established` is cheaper than `ss -tan | grep ESTAB` on a host with a million sockets.
In current iproute2 `tcp_show` calls `inet_show_netlink` only; the reader of `/proc/net/tcp` is gone from that function (`misc/ss.c`, `tcp_show`).
The `TCPDIAG_FILE` environment variable replays a saved dump instead (`tcp_show_netlink_file`), and `-D FILE` writes one.

The columns come from `tcp_diag_get_info` in `net/ipv4/tcp_diag.c`:

| Socket | `Recv-Q` (`idiag_rqueue`) | `Send-Q` (`idiag_wqueue`) |
| --- | --- | --- |
| LISTEN | `sk_ack_backlog`, current accept-queue length | `sk_max_ack_backlog`, the clamped backlog |
| other TCP | `rcv_nxt - copied_seq`, bytes received but not yet read by the application (floored at 0) | `write_seq - snd_una`, bytes written but not yet acknowledged, including unsent |

The `sock_diag(7)` page says the second column for non-listeners is "the amount of memory available for sending", which does not match the kernel code above; trust the code.

`/proc/net/tcp` is the older interface and prints the same quantities differently.
`tcp4_seq_show` and `get_tcp4_sock` in `net/ipv4/tcp_ipv4.c` emit `sl local_address rem_address st tx_queue:rx_queue tr:tm->when retrnsmt uid timeout inode ...`, with addresses as `%08X` of the raw network-order `__be32` read in host order (so 127.0.0.1 is `0100007F` on a little-endian machine), ports as `%04X`, and `st` as the hex `sk_state`.
For a listener `rx_queue` is the accept-queue length but `tx_queue` is `write_seq - snd_una`, which is 0; the backlog limit is not in `/proc/net/tcp` at all.
`TIME_WAIT` rows come from `get_timewait4_sock` with `tx_queue:rx_queue` fixed at 0 and timer code 3, and `SYN_RECV` request sockets from `get_openreq4`, which prints `TCP_SYN_RECV` (3) even though the kernel's internal state is 12.

### Timers

`ss -o` prints `timer:(NAME,EXPIRES,RETRANS)` where NAME is one of `on` (retransmit, early retransmit, or tail loss probe), `keepalive`, `timewait`, `persist` (zero-window probe), or `unknown` (`ss(8)`).
The same classification appears in `/proc/net/tcp` as `tr` 1, 4, 2, 0 and 3 (`get_tcp4_sock`, `get_timewait4_sock`), and `sock_diag(7)` lists the netlink `idiag_timer` values 0 to 4.
A socket in `FIN_WAIT2` that its application has already `close()`d is an orphan: `tcp_rcv_state_process` in `net/ipv4/tcp_input.c` computes `tmo = tcp_fin_time(sk)` and, when `tmo` is not above `TCP_TIMEWAIT_LEN` and no FIN or user lock is in the way, hands the socket to `tcp_time_wait(sk, TCP_FIN_WAIT2, tmo)`, so it lives on as a timewait-bucket with substate `FIN_WAIT2` and the `tcp_fin_timeout` clock (default 60 s).
A socket that is not orphaned, for example after `shutdown(SHUT_WR)`, has no such timer (`ip-sysctl.rst`: a "perfectly valid receive only state").

### Filters, defaults, and the state vocabulary

`misc/ss.c` defines `SS_CONN` as every state except LISTEN, CLOSE, TIME_WAIT, and SYN_RECV, and uses it as the default state set for TCP.
Hence plain `ss -t` shows ESTAB, SYN-SENT, FIN-WAIT-1/2, CLOSE-WAIT, LAST-ACK and CLOSING, and `-a` (all states), `-l` (LISTEN plus CLOSE), or an explicit `state` clause changes that.
The printed names differ from the filter keywords: ss prints `ESTAB`, `SYN-SENT`, `SYN-RECV`, `FIN-WAIT-1`, `FIN-WAIT-2`, `TIME-WAIT`, `UNCONN` (TCP_CLOSE), `CLOSE-WAIT`, `LAST-ACK`, `LISTEN`, `CLOSING`; the `state` filter accepts `established`, `syn-sent`, `syn-recv` (and `syn-rcv`), `fin-wait-1`, `fin-wait-2`, `time-wait`, `unconnected` (and `closed`, `close`), `close-wait`, `last-ack`, `listening`, `closing`, plus the groups `all`, `connected` (everything except LISTEN and CLOSE), `synchronized` (connected minus SYN-SENT), `bucket` (SYN-RECV and TIME-WAIT, the kinds kept as minisockets), `big` (the complement), and `bound-inactive` (`scan_state`).

### Summaries

`ss -s` does not walk the socket table; it reads `/proc/net/sockstat`, `sockstat6`, and `/proc/net/snmp` (`misc/ss.c`, `net_sockstat_open` and friends) and prints one line of the form `TCP:   N (estab N, closed N, orphaned N, timewait N)`.
The man page recommends it when the socket count is so large that parsing `/proc/net/tcp` is painful.
The numbers are kernel counters, so they stay cheap and roughly correct under load where a full dump would itself add load.

### Other platforms

macOS and the BSDs share the 4.4BSD TCP state names from `netinet/tcp_fsm.h`: `CLOSED, LISTEN, SYN_SENT, SYN_RCVD, ESTABLISHED, CLOSE_WAIT, FIN_WAIT_1, CLOSING, LAST_ACK, FIN_WAIT_2, TIME_WAIT` (the macOS SDK header, read on this host).
The BSD `netstat -an -p tcp` prints them as the last column, with `Recv-Q` and `Send-Q` as socket-buffer byte counts and `host.port` addresses.
Per the macOS `netstat(1)` page, the default listing omits server sockets and `-a` adds them.
Linux net-tools `netstat` has its own spelling table (`ESTABLISHED, SYN_SENT, SYN_RECV, FIN_WAIT1, FIN_WAIT2, TIME_WAIT, CLOSE, CLOSE_WAIT, LAST_ACK, LISTEN, CLOSING` in `netstat.c`), which is why the lab normalizes every spelling onto the Linux enum names.

## Numbers and limits

| Quantity | Value | Source |
| --- | --- | --- |
| Linux `sk_state` codes | 1 ESTABLISHED to 11 CLOSING, 12 NEW_SYN_RECV, 13 BOUND_INACTIVE | `include/net/tcp_states.h`, torvalds/linux master, read 2026-11-28 |
| TIME-WAIT duration (Linux) | 60 s, compile-time `TCP_TIMEWAIT_LEN` | `include/net/tcp.h`, master 2026-11 |
| MSL in the spec | 2 minutes; TIME-WAIT must be 2xMSL | RFC 9293 section 3.4.2 and 3.6.1 |
| `net.core.somaxconn` default | 4096 (was 128 before Linux 5.4) | `ip-sysctl.rst`, master 2026-11 |
| `somaxconn` on this macOS host | `kern.ipc.somaxconn` = 128 | measured by `sysctl` on macOS 27.3, 2026-11-28 |
| Accept-queue admission rule | admits backlog + 1 (strict `>` test) | `sk_acceptq_is_full`, `include/net/sock.h`, master 2026-11; the lab asserts it on Linux, and the helper measured 2 of 3 connected on Linux 7.2, 2026-11-28 |
| macOS `listen(1)` completed handshakes | 1 of 3 attempted | measured with the lab helper, 3 runs, macOS 27.3, 2026-11-28 |
| SYN_RECV request socket size | about 304 bytes | `ip-sysctl.rst`, master 2026-11 |
| `tcp_synack_retries` default | 5, final timeout after 63 s | `ip-sysctl.rst`, master 2026-11 |
| `tcp_syn_retries` default | 6, final timeout after 131 s | `ip-sysctl.rst`, master 2026-11 |
| `tcp_retries2` default | 15, about 924.6 s hypothetical timeout | `ip-sysctl.rst`, master 2026-11 |
| `tcp_fin_timeout` default | 60 s, orphaned FIN_WAIT_2 only | `ip-sysctl.rst`, master 2026-11 |
| `tcp_tw_reuse` default | 2 (loopback only); `tcp_tw_reuse_delay` 1000 ms | `ip-sysctl.rst` and `tcp_ipv4.c` (`sysctl_tcp_tw_reuse_delay = 1 * MSEC_PER_SEC`), master 2026-11 |
| `tcp_max_tw_buckets` initial value | `ehash_entries / 2` | `net/ipv4/tcp_ipv4.c`, master 2026-11 |
| Keepalive defaults | 7200 s idle, 75 s interval, 9 probes | `TCP_KEEPALIVE_*` in `include/net/tcp.h`, master 2026-11 |
| `ip_local_port_range` default (Linux) | 32768 to 60999, 28232 ports | `ip-sysctl.rst`; the count is arithmetic |
| Ephemeral range on this macOS host | 49152 to 65535 | measured by `sysctl net.inet.ip.portrange.*`, macOS 27.3, 2026-11-28 |
| macOS `net.inet.tcp.msl` | 15000 ms (2xMSL would be 30 s; not timed here) | measured by `sysctl`, 2026-11-28 |
| Lab: a 1000-byte unread payload | receiver `Recv-Q` 1000 | lab `queue 1000`, read through `lsof -T q` on macOS 27.3, 2026-11-28 |
| Lab: stalled writer on macOS | 65536 bytes accepted, receiver `QR=65536`, writer `QS=0` | one run of the lab `stall` mode, `lsof -T qs`, macOS 27.3, 2026-11-28 |

A back-of-envelope bound that follows from two rows: a client that opens short connections to one fixed server address and port, and always closes first, leaves one 60 s TIME-WAIT per connection on one source address, so 28232 ports / 60 s is about 470 new connections per second before the default range is exhausted (arithmetic, not measured).
`tcp_tw_reuse` and a wider range both move that bound; closing from the server side moves the TIME-WAIT to the server.

## Portability

| Tool or platform | Lists TCP sockets as | State spelling | Queue columns | Evidence |
| --- | --- | --- | --- | --- |
| Linux `ss` (iproute2) | netlink `sock_diag` dump | `ESTAB`, `TIME-WAIT`, `UNCONN` | LISTEN: accept queue / backlog; others: unread / unacked | `misc/ss.c`, `tcp_diag.c`; the lab asserts it on Linux; measured with iproute2 6.15.0 on Linux 7.2, 2026-11-28 |
| Linux `/proc/net/tcp` | `seq_file` text, IPv4 only, hex fields | hex `st` (01 ESTABLISHED, 0A LISTEN, 06 TIME_WAIT) | `tx_queue:rx_queue`; LISTEN `tx_queue` is not the backlog | `tcp_ipv4.c`; decoded by the lab's `tcpstates.sh rows proc`; LISTEN `00000000:00000002` for backlog 1 measured on Linux 7.2, 2026-11-28 |
| Linux net-tools `netstat` | `/proc/net/tcp` | `FIN_WAIT1`, `TIME_WAIT`, `CLOSE` | not exercised by the lab | `netstat.c` `tcp_state[]` table, read 2026-11-28 |
| macOS and BSD `netstat -an -p tcp` | kernel PCB list | `FIN_WAIT_2`, `TIME_WAIT`, `SYN_RCVD`, `CLOSED` | socket-buffer byte counts | the row parser is tested with a fixture because live `netstat` returned no rows for the helper's known loopback sockets on this host (macOS 27.3, 2026-12-04) |
| macOS `lsof -iTCP -T qs` | per-process descriptors | `(ESTABLISHED QR=0 QS=0)` style | `QR`, `QS` | `TIME_WAIT` was visible while the helper retained the descriptor (macOS 27.3, 2026-12-04) |
| BusyBox `netstat -tan` | `/proc/net/tcp` | `TIME_WAIT`, `SYN_SENT`, `ESTABLISHED` | `/proc` values: LISTEN Send-Q is 0, not the backlog | measured with BusyBox 1.37.0 on Alpine, Linux 7.2, 2026-11-28 (listener for backlog 1 showed `2 0`) |
| `ss` on macOS or BSD | absent from the base system | none | none | the lab's macOS arm uses `lsof` |
| Shells running the lab scripts | `tcpstates.sh` uses POSIX `sh` syntax | none | none | the lab checks normalization with each installed awk and splits two-word overrides such as `busybox awk` explicitly |

The Homebrew formula `iproute2mac` installs an `ss` wrapper (`src/ss.py`) that parses `netstat` output (iproute2mac README, read 2026-11-28).

The state-name column is the real portability hazard for scripts: a pipeline that greps `TIME_WAIT` finds nothing on Linux `ss` (which prints `TIME-WAIT`), and one that greps `ESTAB` matches nothing in BSD `netstat` (which prints `ESTABLISHED`).
The lab's `canon` subcommand folds twenty-two spellings onto one set and a test pins the table.

## Worked example

The lab is [lab](../labs/20-ss-and-socket-states/).
`sockstate.c` creates loopback sockets in a chosen state and holds them.
`tcpstates.sh` turns `/proc/net/tcp`, `ss -H -tan`, BSD `netstat`, or `lsof` descriptor fields into rows with the format `STATE LPORT RPORT RECVQ SENDQ`.
`socket_states.bats` asserts the states, the queue meanings, and the accept-queue rule.

Simplified excerpt of the helper, the `backlog` mode that the accept-queue assertions use:

```c
lfd = make_listener(atoi(argv[2]));          /* listen(fd, BACKLOG) */
port = port_of(lfd, 0);
for (i = 1; i <= n; i++) {                   /* nobody ever calls accept() */
  cfd = dial(port, 1);                       /* non-blocking connect */
  p.fd = cfd; p.events = POLLOUT;
  done = poll(&p, 1, 500) == 1 && getsockopt(cfd, SOL_SOCKET, SO_ERROR, &err, &elen) == 0 && err == 0;
  printf("client%d_connected=%d\n", i, done);
}
hold();                                      /* alarm(60); pause() until SIGTERM */
```

Simplified excerpt of the test that pins the Linux rule:

```bash
start_helper backlog 1 3
[ "$(val client1_connected)" = 1 ]
[ "$(val client2_connected)" = 1 ]
[ "$(val client3_connected)" = 0 ]       # backlog 1 admits two: "ack_backlog > max_ack_backlog"
q=$(queues_of ss "$lp" 0)
[ "$q" = "2 1" ]                         # Recv-Q = queued children, Send-Q = backlog
```

Captured on macOS 27.3 (arm64), 2026-11-28, helper `backlog 1 3` (three runs agreed):

```text
listen_port=60750
client1_port=60751
client1_connected=1
client2_port=60752
client2_connected=0
client3_port=60760
client3_connected=0
ready
```

Captured on the same host, helper `queue 1000`, read with `lsof -nP -a -p PID -iTCP -T qs`:

```text
sockstate 22841 ... TCP 127.0.0.1:63799 (LISTEN QR=0 QS=0)
sockstate 22841 ... TCP 127.0.0.1:63800->127.0.0.1:63799 (ESTABLISHED QR=0 QS=0)
sockstate 22841 ... TCP 127.0.0.1:63799->127.0.0.1:63800 (ESTABLISHED QR=1000 QS=0)
```

On this macOS host, `closewait keep-fds` sends the first FIN with `shutdown(SHUT_WR)` so `lsof` can observe `FIN_WAIT2` and `CLOSE_WAIT` on the open descriptors.
`timewait keep-fds` sends both FINs and preserves the descriptors for the same observation.
The lab checks the resulting rows with `tcpstates.sh snapshot lsof PID`, which reads the field output of `lsof -nP -a -p PID -iTCP -Tqs -FfnT`.
The following rows were captured in the Bats test on this macOS host on 2026-12-04.

```text
LISTEN 52156 0 0 0
TIME_WAIT 52157 52156 0 0
CLOSE 52156 52157 0 0
```

After the test stops the helper, a new bind without `SO_REUSEADDR` reports `in-use` for port 52157 and `available` for port 52156.
The active closer's port remains reserved after the descriptors disappear.

The row normalizer's output on the fixtures the lab asserts (captured by running the lab here; `count` of the same rows gives `3 ESTABLISHED`, `1 LISTEN`, `1 TIME_WAIT` for its own fixture):

```text
$ tcpstates.sh rows proc fixture
LISTEN 8080 0 2 0
ESTABLISHED 50000 8080 1000 0
TIME_WAIT 50001 8080 0 0
ESTABLISHED 50002 8080 0 65535
```

Captured on Linux 7.2 (Debian shell-matrix image, iproute2 6.15.0, `somaxconn` 4096), 2026-11-28, one run, with the helper `backlog 1 3` still running (it printed `client1_connected=1`, `client2_connected=1`, `client3_connected=0`):

```text
$ ss -H -tan
LISTEN   2      1      127.0.0.1:35369   0.0.0.0:*
ESTAB    0      0      127.0.0.1:35369 127.0.0.1:36724
ESTAB    0      0      127.0.0.1:35369 127.0.0.1:36738
ESTAB    0      0      127.0.0.1:36724 127.0.0.1:35369
ESTAB    0      0      127.0.0.1:36738 127.0.0.1:35369
SYN-SENT 0      1      127.0.0.1:36744 127.0.0.1:35369
$ ss -H -tano | tail -1
SYN-SENT 0      1      127.0.0.1:36744 127.0.0.1:35369 timer:(on,046ms,2)
```

The `2 1` on the LISTEN row is the whole lesson: two connections are queued and nobody has accepted them, the limit is 1, and the third client is still in `SYN-SENT` because its SYN was dropped.
(Port numbers vary per run.
The lab asserts the LISTEN row's `2 1` and the third client's `SYN-SENT` state; the queue columns of the other rows are real but not asserted.
The `SYN-SENT` row's Send-Q of 1 is the SYN's own sequence number, `write_seq - snd_una`, and its `timer:(on,...,2)` is the retransmit timer after two retransmits.)

On macOS, `netstat -an -p tcp | awk '$NF == "LISTEN"'` lists visible listeners.
When `netstat` returns no rows for a known socket, use `lsof -nP -a -p PID -iTCP -sTCP:LISTEN` to check the listener owned by that process.
The lab asserts accept-queue depth on Linux.

## Pitfalls

> [!warning] The default listing hides TIME-WAIT, SYN-RECV, and LISTEN
> Trigger: running `ss -t` or `ss -tn` during an incident and concluding there are "no" listeners or TIME-WAIT sockets.
> Symptom: `ss -tn` shows only connected states while `ss -s` reports thousands of `timewait`.
> Fix: say what you want, `ss -tan` for everything, `ss -tln` for listeners, `ss -tan state time-wait` for one state (`misc/ss.c` `SS_CONN`).

> [!warning] Recv-Q and Send-Q change meaning on a listener
> Trigger: reading `Recv-Q 129 Send-Q 128` on a LISTEN row as "129 bytes buffered".
> Symptom: the service accepts slowly and clients see connect timeouts, but nobody looks at the accept queue.
> Fix: on LISTEN, Recv-Q is the number of established connections nobody has accepted and Send-Q is the clamped backlog; a Recv-Q above Send-Q means the queue is overflowing and `nstat -az TcpExtListenOverflows TcpExtListenDrops` should be climbing (counter names from `net/ipv4/proc.c`).
> The application is not calling `accept` fast enough, or `listen(fd, N)` asked for less than the burst; raise N and `somaxconn` together, since the kernel takes the smaller (`__sys_listen_socket`).

> [!warning] A full accept queue looks like packet loss
> Trigger: bursts of connections to a listener whose backlog is small.
> Symptom: clients stall for 1, 3, 7 seconds and then connect, because the dropped SYN is retransmitted on the RTO schedule; the kernel logs nothing and sends no RST by default (`tcp_conn_request`, `tcp_abort_on_overflow` default off).
> Fix: read the listener's queue with `ss -ltn`, read `ListenOverflows`, and fix the accept loop or backlog; do not turn on `tcp_abort_on_overflow` to "make it fail fast" without owning the client impact that `ip-sysctl.rst` warns about.

> [!warning] Mistaking TIME-WAIT for a leak
> Trigger: seeing tens of thousands of `TIME-WAIT` rows and lowering `tcp_max_tw_buckets` or hunting for a "leak".
> Symptom: `ss -s` timewait count is large but stable, and no FDs are held; the real failure, if any, is `connect: Cannot assign requested address` from exhausting source ports.
> Fix: TIME-WAIT is the protocol working (RFC 9293 section 3.6.1); `ip-sysctl.rst` says not to lower `tcp_max_tw_buckets` artificially.
> If the client side is the problem, reuse connections, close from the server, widen `ip_local_port_range`, or rely on `tcp_tw_reuse`; `tcp_tw_recycle` no longer exists after Linux 4.11 and `tcp(7)` says enabling it "is not recommended" because remote hosts, such as devices behind NAT, may not use monotonically increasing timestamps, so do not look for it.

> [!warning] CLOSE-WAIT accumulation is your bug, not the network's
> Trigger: a service that reads EOF from its peer but never calls `close()` on the descriptor (a connection pool, a leaked response body).
> Symptom: `ss -tan state close-wait` grows without bound, the process hits its descriptor limit, and `accept` starts failing with `EMFILE`.
> Fix: CLOSE-WAIT means "waiting for a connection termination request from the local user" (RFC 9293 section 3.3.2); find the owner with `ss -tanp state close-wait` and the descriptor with the previous note [[lsof]], then fix the missing `close()`; no sysctl fixes it.

> [!warning] FIN-WAIT-2 without a timer
> Trigger: a peer that never sends its FIN, against a local socket that is not an orphan (the application called `shutdown(SHUT_WR)` and kept the descriptor).
> Symptom: `FIN-WAIT-2` rows that never expire; `tcp_fin_timeout` does nothing for them.
> Fix: only an orphaned FIN_WAIT_2 is bounded by `tcp_fin_timeout` (`ip-sysctl.rst`; `tcp_rcv_state_process`); a half-closed socket is the application's to close.

> [!warning] Counting SYN-RECV as load
> Trigger: seeing many `SYN-RECV` rows and "SYN flooding" in the kernel log on a busy but legitimate service.
> Symptom: the log line "TCP: Possible SYN flooding on port ADDR:PORT. Sending cookies." appears at peak traffic (format string in `tcp_syn_flood_action`).
> Fix: `ip-sysctl.rst` says syncookies are a fallback and must not be used to carry a legitimate connection rate; if investigation shows legitimate load, tune `tcp_max_syn_backlog`, the backlog passed to `listen`, and `tcp_synack_retries` instead.
> Note that `ss` hides SYN-RECV by default, so run `ss -tan state syn-recv`.

> [!warning] Reading the wrong network namespace
> Trigger: running `ss` on a container host to debug a container's sockets, or inside a container to debug the host's.
> Symptom: the port you are looking for is "not listening" although the service answers.
> Fix: sockets are per network namespace; use `ss -N NSNAME` for a named namespace (`ss(8)`), or enter the container's namespace (`nsenter -t PID -n ss -tan`) and compare the inode with `lsof` output.

> [!warning] A snapshot, not a transaction
> Trigger: diffing two `ss` runs a second apart to measure rates.
> Symptom: socket counts disagree with `ss -s`, rows appear in one run and not the other, and per-socket counters move between the dump and your next command.
> Fix: use the counters (`ss -s`, `nstat`, `/proc/net/snmp`) for rates and `ss -i` for per-connection detail at a moment; never subtract rows from two dumps and call it a rate.

> [!warning] Parsing human output in a script
> Trigger: `ss -tan | awk '{print $1}'` on a version with a different header, or `grep TIME_WAIT` against `TIME-WAIT`.
> Symptom: a monitor silently reports zero.
> Fix: use `-H` to drop the header (`ss(8)`), match the spelling your tool prints, or normalize first as `tcpstates.sh` does; when a script feeds an alert, test it against a fixture of the real output as the lab does.

## Security and robustness

- `ss` is read-only, but `-K` is not: it "attempts to forcibly close sockets", is limited to IPv4 and IPv6, and silently skips sockets "that the kernel does not support closing" (`ss(8)`), so a command that looks like a query can sever production connections; confirm the filter with a plain listing first.
- Socket tables leak topology: peer addresses, ports, owning UID (`-e`), inode, cgroup (`--cgroup`), and with `-p` the process name and PID.
  Treat captured output as sensitive before pasting it into a ticket.
- `-p` and `-e` report on what the caller may see; the unprivileged view is a subset, so "no process shown" does not mean "no owner".
  `ss.c` has no permission check of its own: `user_ent_hash_build` walks `/proc/<pid>/fd/` and silently skips any directory it cannot open or link it cannot `readlink`, and the kernel decides visibility, because `proc_pid_fd(5)` says readlink on those links is governed by a `PTRACE_MODE_READ_FSCREDS` check.
- Do not parse `/proc/net/tcp` for security decisions: addresses are host-endian hex and IPv4 only (`tcp4_seq_show`), so an IPv6 or v4-mapped listener is invisible there; use `ss`, which dumps both families, or read `/proc/net/tcp6` as well, which `tcp6_seq_show` in `net/ipv6/tcp_ipv6.c` fills with 32-hex-digit addresses.
- A tool that kills or filters by state must not trust the state name alone: `ss` has no `new-syn-recv` and prints `UNDEF` for kernel-internal values, so a state-driven script should treat unknown names as "ask a human".
- Scripts that start a helper listener on a fixed port can collide or be raced; the lab binds port 0, reads the port back with `getsockname`, binds `127.0.0.1` only, and bounds the helper's life with `alarm(60)`.
- Robustness of the lab's own tools: `tcpstates.sh` writes nothing, reads only the file or pipe it is given, and exits 2 on bad usage; every live test starts a helper that a failing test still kills in `teardown`.

## The principal's view

The decision is what to treat as the source of truth for socket state during an incident: a point-in-time `ss` dump, kernel counters, or a trace.
Use `ss` to answer "who owns the next move": a rising LISTEN `Recv-Q` is the application, a pile of `CLOSE-WAIT` is the application, a pile of `SYN-SENT` is the network or the peer, a pile of `FIN-WAIT-1` with a large `Send-Q` is a peer or path that stopped acknowledging, and a large steady `TIME-WAIT` is usually just a short-connection design.
The trade-off is cost against fidelity: `ss -s` and `nstat` are nearly free and good for rates, `ss -tan` is a bounded dump with a real cost on a host with millions of sockets, and `ss -i` plus `-m` adds per-connection internals you only want for the suspects you already narrowed down.
Prefer a state filter over `grep`; the kernel does the filtering before copying.

Reach for something else when the question is about time or packets rather than state.
`bpftrace` and tracepoints (the sibling [[bpftrace-One-Liners]]) answer "which connection retransmitted and when"; a packet capture answers "what did the peer actually send"; `strace` (the next note, [[strace-for-Incidents]]) answers "why is the process not calling `accept` or `close`".
On macOS none of this is `ss`; teach the team the `netstat` and `lsof` equivalents once, and encode the state-name normalization in a tested script so an on-call does not discover the spelling difference at 3 a.m.
Capacity is a design decision, not a tuning one: pick the backlog from the burst you must absorb (it is clamped by `somaxconn`), decide which side closes first, and make connection reuse the default for chatty clients, because those choices decide where the TIME-WAIT cost lands.

## Interview questions

> [!question] L5: What do `Recv-Q` and `Send-Q` mean for a LISTEN socket in `ss -ltn`?
>
> > [!success]- Answer
> > For a listener, `Recv-Q` is the current length of the accept queue: established connections that `accept()` has not returned yet.
> > `Send-Q` is the backlog limit, the `listen()` argument clamped to `net.core.somaxconn`.
> > This is `tcp_diag_get_info` in `net/ipv4/tcp_diag.c`, which reads `sk_ack_backlog` and `sk_max_ack_backlog` for a LISTEN socket.
> >
> > Follow-up: What does the same pair mean for an ESTABLISHED socket?

> [!question] L5: `ss -tn` shows no TIME-WAIT sockets but the server is churning short connections. Why?
>
> > [!success]- Answer
> > The default TCP state set (`SS_CONN` in `misc/ss.c`) excludes LISTEN, CLOSE, TIME-WAIT, and SYN-RECV.
> > `ss -tan` shows all states, and `ss -tan state time-wait` shows only TIME-WAIT.
> > `ss -s` summarizes the count without dumping the table.
> >
> > Follow-up: Which kernel-side filter makes `state time-wait` cheaper than `grep`?

> [!question] L5: Predict the output: a listener is created with `listen(fd, 1)` on Linux, three clients connect and nobody calls `accept`. What does `ss -H -tan` show for the listener and for the third client?
>
> > [!success]- Answer
> > The listener row shows `Recv-Q 2` and `Send-Q 1`.
> > `sk_acceptq_is_full` is `sk_ack_backlog > sk_max_ack_backlog`, a strict greater-than, so a backlog of 1 admits two completed connections.
> > The third client's SYN is dropped silently (`LINUX_MIB_LISTENOVERFLOWS`), so it stays in `SYN-SENT` and retransmits.
> >
> > Follow-up: What changes if `tcp_abort_on_overflow` is 1?

> [!question] L6: Debug this script. It must alert when more than 100 sockets are in TIME_WAIT, and it never alerts on Linux: `n=$(ss -tan | grep -c TIME_WAIT); [ "$n" -gt 100 ] && alert`
>
> > [!success]- Answer
> > Linux `ss` prints `TIME-WAIT` with a hyphen, so `grep TIME_WAIT` matches nothing and the count is always 0.
> > The BSD and net-tools spelling uses the underscore, which is why the pattern looks plausible.
> > Use `ss -Htan state time-wait | wc -l`, or read the kernel summary with `ss -s`, and test the script against a captured fixture of the real output.
> > Also note `grep -c` exits 1 on zero matches, which breaks a script under `set -e`.
> >
> > Follow-up: Which spellings would your script have to accept to also run on macOS?

> [!question] L6: Hundreds of `CLOSE-WAIT` sockets sit on a service. Whose problem is it, and how do you prove it?
>
> > [!success]- Answer
> > It is the local application's.
> > CLOSE-WAIT means the peer has sent its FIN and the local user has not yet closed (RFC 9293 section 3.3.2), so only a missing `close()` keeps the socket there.
> > Prove it with `ss -tanp state close-wait` for the owning PID, compare the count with `ls /proc/PID/fd`, and read the code path that handles EOF.
> > No sysctl removes CLOSE-WAIT, because there is no kernel timer on it.
> >
> > Follow-up: What is the failure that eventually follows if nobody fixes it?

> [!question] L6: Clients connect to a Linux service with multi-second delays during bursts, yet CPU is idle and nothing is logged. What is your diagnosis path?
>
> > [!success]- Answer
> > Suspect the accept queue.
> > Run `ss -ltn` and compare `Recv-Q` to `Send-Q` on the listener, and read `nstat -az TcpExtListenOverflows TcpExtListenDrops`.
> > A full queue drops the SYN silently, so the client retransmits on the RTO schedule, which is the multi-second delay.
> > Fix the accept loop, raise the `listen()` backlog and `somaxconn` together, and avoid `tcp_abort_on_overflow` unless clients are known to handle the reset.
> >
> > Follow-up: How would the symptoms differ if the SYN queue, not the accept queue, were full?

> [!question] L6: Why does `ss -s` stay fast on a host with five million sockets while `ss -tan` is slow?
>
> > [!success]- Answer
> > `ss -s` reads aggregate counters from `/proc/net/sockstat`, `sockstat6`, and `/proc/net/snmp` and never enumerates sockets (`misc/ss.c`).
> > `ss -tan` asks the kernel for a netlink dump of every matching socket and formats each row.
> > A state filter reduces the dump because the kernel applies `idiag_states` before copying rows out.
> >
> > Follow-up: What does `ss -s` miss that a dump gives you?

> [!question] L7+: A fleet of clients opens one short TCP connection per request to a single server address and port and starts failing with `EADDRNOTAVAIL` at high rate. What is the arithmetic, and what are your options in order?
>
> > [!success]- Answer
> > Each client closes first, so each connection leaves a 60 s TIME-WAIT on the client, pinning one ephemeral port for that destination tuple.
> > The default range 32768 to 60999 is 28232 ports, so about 470 connections per second per source address and destination before exhaustion.
> > In order: reuse connections (pooling, keep-alive), have the server close first so the TIME-WAIT lands on the server, add source addresses or destination ports to widen the tuple space, widen `ip_local_port_range`, and as a last resort rely on `tcp_tw_reuse`, whose default is 2 (loopback only) on current kernels and whose general mode needs timestamps (`tcp_twsk_unique` in `net/ipv4/tcp_ipv4.c` reuses only when the TIME-WAIT socket has `tw_ts_recent_stamp`).
> > Do not look for `tcp_tw_recycle`: it covers Linux 2.4 to 4.11 only and `tcp(7)` says it is not recommended behind NAT.
> >
> > Follow-up: What breaks if the server is the one that closes first at that rate?

> [!question] L7+: Design the monitoring that tells you a listener is about to drop connections before clients complain.
>
> > [!success]- Answer
> > Export, per listener, the ratio `Recv-Q / Send-Q` from `ss -ltn` (or from `idiag_rqueue` and `idiag_wqueue` through netlink in your agent), and the rates of `TcpExtListenOverflows` and `TcpExtListenDrops`, both from `/proc/net/netstat`.
> > Alert on sustained Recv-Q above a fraction of Send-Q, not on overflow alone, since overflow means clients are already stalling.
> > Add `TCPReqQFullDoCookies` and `TCPReqQFullDrop` to see the SYN queue, and keep an `ss -tan` dump on a short ring buffer so an on-call can see state counts at the moment of the alert.
> > Make the state-name normalization a tested script rather than a regular expression in the alert rule.
> >
> > Follow-up: Why is a gauge of Recv-Q a better early signal than a counter of overflows?

> [!question] L7+: Compare what `ss`, `/proc/net/tcp`, `lsof -iTCP`, and BSD `netstat` can and cannot tell you about the same socket.
>
> > [!success]- Answer
> > `ss` dumps both IP families over netlink with state, queues, timers, owner (`-p`), and TCP internals (`-i`, `-m`).
> > `/proc/net/tcp` is IPv4 only, carries the same counters in hex, and lacks the listener's backlog limit.
> > `lsof` enumerates descriptors, so it sees only sockets a process still holds: it cannot show TIME-WAIT, orphaned FIN-WAIT-2, or SYN-RECV request sockets.
> > BSD `netstat` lists the PCB table with BSD-spelled states and byte-count queues but has no accept-queue length.
> > The right tool depends on whether the question is "which process" (`lsof`, `ss -p`), "what state" (`ss`, `netstat`), or "how deep is the queue" (`ss`).
> >
> > Follow-up: Which of the four would you use inside a container whose image has none of them installed?

## Related

Prerequisites: [[lsof]]

Next: [[strace-for-Incidents]]

See also: [[Sixty-Second-Linux-Analysis]], [[ps-and-Process-States]], [[bpftrace-One-Liners]], [[macOS-Diagnostics]], [[Runbooks-as-Tested-Scripts]]

Across the vault: [[TCP-Connection-Lifecycle-Keep-Alive-and-TIME-WAIT]].

## Further reading

- RFC 9293, Transmission Control Protocol, sections 3.3.2 (state machine) and 3.6.1 (close, TIME-WAIT): the normative state names and the 2xMSL rule.
- `ss(8)` at https://man7.org/linux/man-pages/man8/ss.8.html: options, the state filter vocabulary, and the `-o`, `-e`, `-m`, `-i` field definitions.
- `sock_diag(7)` at https://man7.org/linux/man-pages/man7/sock_diag.7.html: the netlink request and `inet_diag_msg` layout that `ss` speaks.
- `include/net/tcp_states.h` and `net/ipv4/tcp_diag.c` in torvalds/linux: the state numbers and the exact meaning of the queue columns.
- `net/ipv4/tcp_ipv4.c` (`get_tcp4_sock`, `get_timewait4_sock`, `get_openreq4`): the `/proc/net/tcp` format and what each row type prints.
- `net/ipv4/tcp_input.c` (`tcp_conn_request`, `tcp_syn_flood_action`) and `include/net/sock.h` (`sk_acceptq_is_full`): how the SYN and accept queues overflow.
- `Documentation/networking/ip-sysctl.rst`: authoritative defaults and warnings for `somaxconn`, `tcp_max_syn_backlog`, `tcp_abort_on_overflow`, `tcp_fin_timeout`, `tcp_tw_reuse`, and `tcp_syncookies`.
- `misc/ss.c` in iproute2: the default state set, the state names, and the summary sources.
- `net/ipv4/proc.c`: the `TcpExt` counter names (`ListenOverflows`, `ListenDrops`, `TCPReqQFullDoCookies`) to alert on.
