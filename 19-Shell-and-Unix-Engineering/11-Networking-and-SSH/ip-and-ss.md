---
type: concept
track: [sde, distinguished, cloud-ai]
level:
status: solid
last_reviewed:
sources:
  - "https://man7.org/linux/man-pages/man8/ip.8.html"
  - "https://man7.org/linux/man-pages/man8/ip-address.8.html"
  - "https://man7.org/linux/man-pages/man8/ip-route.8.html"
  - "https://man7.org/linux/man-pages/man8/ip-rule.8.html"
  - "https://man7.org/linux/man-pages/man8/ip-neighbour.8.html"
  - "https://man7.org/linux/man-pages/man8/ip-link.8.html"
  - "https://man7.org/linux/man-pages/man8/ip-netns.8.html"
  - "https://man7.org/linux/man-pages/man8/ss.8.html"
  - "https://man7.org/linux/man-pages/man7/sock_diag.7.html"
  - "https://man7.org/linux/man-pages/man7/netlink.7.html"
  - "https://man7.org/linux/man-pages/man7/rtnetlink.7.html"
  - "https://man7.org/linux/man-pages/man7/tcp.7.html"
  - "https://man7.org/linux/man-pages/man2/listen.2.html"
  - "https://man7.org/linux/man-pages/man5/proc_pid_net.5.html"
  - "https://git.kernel.org/pub/scm/network/iproute2/iproute2.git/plain/misc/ss.c"
  - "https://git.kernel.org/pub/scm/network/iproute2/iproute2.git/plain/misc/ssfilter.y"
  - "https://git.kernel.org/pub/scm/network/iproute2/iproute2.git/plain/lib/libnetlink.c"
  - "https://git.kernel.org/pub/scm/network/iproute2/iproute2.git/plain/lib/utils.c"
  - "https://git.kernel.org/pub/scm/network/iproute2/iproute2.git/plain/lib/namespace.c"
  - "https://git.kernel.org/pub/scm/network/iproute2/iproute2.git/plain/ip/ip.c"
  - "https://git.kernel.org/pub/scm/network/iproute2/iproute2.git/plain/ip/ipaddress.c"
  - "https://git.kernel.org/pub/scm/network/iproute2/iproute2.git/plain/ip/ipmaddr.c"
  - "https://git.kernel.org/pub/scm/network/iproute2/iproute2.git/plain/ip/ipnetns.c"
  - "https://git.kernel.org/pub/scm/network/iproute2/iproute2.git/plain/include/namespace.h"
  - "https://raw.githubusercontent.com/torvalds/linux/master/Documentation/networking/proc_net_tcp.rst"
  - "https://raw.githubusercontent.com/torvalds/linux/master/include/net/tcp_states.h"
  - "https://raw.githubusercontent.com/torvalds/linux/master/include/net/sock.h"
  - "https://raw.githubusercontent.com/torvalds/linux/master/net/ipv4/tcp_diag.c"
  - "https://raw.githubusercontent.com/torvalds/linux/master/net/ipv4/tcp_ipv4.c"
  - "https://raw.githubusercontent.com/torvalds/linux/master/net/ipv4/inet_diag.c"
  - "https://raw.githubusercontent.com/torvalds/linux/master/net/ipv4/af_inet.c"
  - "https://raw.githubusercontent.com/torvalds/linux/master/net/socket.c"
  - "https://blog.cloudflare.com/syn-packet-handling-in-the-wild/"
  - "https://services.nvd.nist.gov/rest/json/cves/2.0?cveId=CVE-2019-20795"
  - "https://busybox.net/downloads/BusyBox.html"
  - "https://man.freebsd.org/cgi/man.cgi?query=sockstat&sektion=1&format=ascii"
  - "https://man.freebsd.org/cgi/man.cgi?query=ifconfig&sektion=8&format=ascii"
  - "https://man.freebsd.org/cgi/man.cgi?query=route&sektion=8&format=ascii"
  - "https://man.freebsd.org/cgi/man.cgi?query=arp&sektion=8&format=ascii"
  - "https://raw.githubusercontent.com/uutils/coreutils/main/Cargo.toml"
  - "https://pubs.opengroup.org/onlinepubs/9799919799/idx/utilities.html"
  - "https://pubs.opengroup.org/onlinepubs/9799919799/utilities/V3_chap02.html"
---

# ip and ss

> [!summary] Claim
> `ip` and `ss` are thin netlink clients (rtnetlink for `ip`, sock_diag for `ss`), so each column they print is a field of a kernel structure sampled at one instant, and their flags, filters, exit statuses and failure modes follow from that protocol and not from the shell.

Part of [Networking and SSH from the Shell](README.md) in [Shell and Unix Engineering](../README.md).

## TL;DR

- Mechanism: `ip` opens an `AF_NETLINK` socket, sends a dump request, and prints the kernel's replies; `ss` does the same over `NETLINK_SOCK_DIAG` and ships its filter to the kernel as bytecode, falling back to parsing `/proc/net/tcp` only when netlink fails.
- Rule: script with `ss -H -n`, `ip -o`, `ip -br` or `ip -j`, quote every filter as one argument, and decide from the output, never from the exit status.
- Trap: `ss` exits 0 when nothing matches, and for a `LISTEN` socket `Recv-Q` is the current accept queue and `Send-Q` is the backlog limit, while for every other TCP state they are unread and unacknowledged bytes.
- Portability fact: neither tool is in POSIX.1-2024, neither exists on macOS, BusyBox ships only a small `ip` applet and no `ss`, so Linux scripts need `iproute2` and a branch for everywhere else.
- When not to use it: for a continuous or high-rate view use `nstat`, `/proc/net/*` counters or eBPF, because `ip` and `ss` are snapshots and a dump can be inconsistent.

## Mental model

```mermaid
flowchart LR
  Shell["Shell word list<br/>quoting decides what argv holds"] --> Prog["ip or ss<br/>(iproute2)"]
  Prog -->|"AF_NETLINK socket<br/>NETLINK_ROUTE"| Rt["rtnetlink<br/>links, addresses, routes,<br/>rules, neighbours"]
  Prog -->|"AF_NETLINK socket<br/>NETLINK_SOCK_DIAG<br/>filter as bytecode"| Diag["inet_diag, unix_diag<br/>socket tables in this netns"]
  Prog -.->|"fallback or PROC_ROOT<br/>read and parse text"| Proc["/proc/net/tcp<br/>/proc/net/unix"]
  Rt --> Ns["network namespace<br/>(setns, ip -n, ss -N)"]
  Diag --> Ns
  Prog --> Out["stdout<br/>human, -o, -br, -j"]
  Out --> Script["awk, grep, jq<br/>in your script"]
```

The shell turns a command line into an `argv` array, and that is the only thing the shell contributes: one unquoted `>` or `(` and `ss` never sees the filter.
`ip` and `ss` each open a netlink socket bound to the current network namespace and send a request with `NLM_F_DUMP`, and the kernel streams back one message per link, address, route or socket.
For `ss` the filter expression is compiled to bytecode and attached to the request, so the kernel discards non-matching sockets before copying them to user space.
Only when the netlink request fails, or when `PROC_ROOT` or `PROC_NET_TCP` is set, does `ss` open `/proc/net/tcp` and parse text, which carries less information (the listener backlog is missing).
The output then flows to your script, where `-H`, `-n`, `-o`, `-br` and `-j` decide whether you can parse it reliably.

## How it works

### Netlink, the one mechanism under both tools

netlink(7) is a datagram socket family, `AF_NETLINK`, used to talk to the kernel, and the protocol number picks the subsystem (man7 netlink.7).
`ip` uses `NETLINK_ROUTE`, documented in rtnetlink(7) as the interface for routing tables, addresses, links and neighbour entries (man7 rtnetlink.7).
`ss` uses `NETLINK_SOCK_DIAG`: a request is an `nlmsghdr` with `nlmsg_type` set to `SOCK_DIAG_BY_FAMILY`, and `NLM_F_DUMP` in the flags means "list sockets" instead of "describe one" (man7 sock_diag.7).
The man page states the set of sockets reachable this way is the set exposed by `/proc/net/unix`, `/proc/net/tcp`, `/proc/net/udp` and the like (man7 sock_diag.7).

The shared client code is `lib/libnetlink.c`, and the points that matter in practice are these (iproute2 `lib/libnetlink.c`, `rtnl_open_byproto`, `rtnl_recvmsg`, `rtnl_dump_filter_l`):

- The socket is `SOCK_RAW | SOCK_CLOEXEC`, with `SO_SNDBUF` set to 32768 and `SO_RCVBUF` set to the global `rcvbuf`, which is `1024 * 1024` (1 MiB); `ip -rcvbuf SIZE` changes it (iproute2 `lib/libnetlink.c` line `int rcvbuf = 1024 * 1024;`, `ip/ip.c` option loop, and the `-rc` entry of man7 ip.8).
- `NETLINK_EXT_ACK` is requested so the kernel can return a text reason with an error, which is why a failure prints `RTNETLINK answers: ...` or a more specific line (`rtnl_talk_error`).
- Each reply is read twice: `rtnl_recvmsg` first calls `recvmsg` with `MSG_PEEK | MSG_TRUNC` to learn the exact size, allocates `max(len, 32768)` bytes, then reads for real, so a large dump never truncates silently.
- A reply is accepted only if it came from the kernel (`nladdr.nl_pid == 0`), is addressed to this socket's port id, and carries the sequence number of the request; anything else is skipped.
- If any message carries `NLM_F_DUMP_INTR`, the table changed while the dump was being produced, and after the `NLMSG_DONE` the tool prints `Dump was interrupted and may be inconsistent.` on stderr but still returns success.

The last point is the honest limit of the whole family: a dump is a sequence of messages, not a transaction.

### How `ip` parses its command line

`main` in `ip/ip.c` first consumes leading options (`-4`, `-6`, `-o`, `-j`, `-br`, `-n NS`, `-batch FILE`, `-force`, and so on), then calls `do_cmd(argv[1], ...)`.
`do_cmd` walks a static table in this order: `address`, `addrlabel`, `maddress`, `route`, `rule`, `neighbor`, `neighbour`, `ntable`, `ntbl`, `link`, `l2tp`, `fou`, `ila`, `macsec`, `tunnel`, `tunl`, `tuntap`, `tap`, `token`, `tcpmetrics`, `tcp_metrics`, `monitor`, `xfrm`, `mroute`, `mrule`, `netns`, `netconf`, `vrf`, `sr`, `nexthop`, `mptcp`, `ioam`, `help`, `stats`, and runs the first entry for which `matches(argv0, name) == 0` (iproute2 `ip/ip.c`, `cmds[]` and `do_cmd`).
`matches(prefix, string)` in `lib/utils.c` returns 0 when `prefix` is a non-empty prefix of `string`, so every command word is an abbreviation match and the first table entry wins.

Consequences you can derive from the table order and then check:

- `ip a` is `address` (first entry), `ip r` is `route`, `ip l` is `link`, `ip n` is `neighbor`, and `ip ro` is `route`.
- `ip m` is `maddress`, not `monitor`, because `maddress` precedes `monitor`; `ip m help` prints `Usage: ip maddr ...` (iproute2 `ip/ipmaddr.c` usage text, lab test).
- An abbreviation that is unambiguous today can change meaning when a release inserts a new object earlier in the table, so scripts should spell objects out (`ip address show`, `ip route get`).
- When `argv[0]` has a basename longer than two characters, `ip` first tries `do_cmd(basename + 2, ...)`, so a link named `ipaddr` behaves as `ip addr` (iproute2 `ip/ip.c`, end of `main`); BusyBox 1.37.0 exposes `ipaddr`, `iplink`, `ipneigh`, `iproute`, `iprule` and `iptunnel` as separate applets in the same spirit (`busybox --list` in the Alpine and Debian images of the shell matrix, as of 2026-11).

Exit statuses follow the code: an unknown object prints `Object "bogus" is unknown, try "ip help".` and returns `EXIT_FAILURE` (1); `usage()` calls `exit(-1)`, which the shell sees as 255; a sub-command that returns -1 (for example `Device "nosuch0" does not exist.` in `ipaddr_list_flush_or_save`) is negated by `do_cmd` into 1 (iproute2 `ip/ip.c` `do_cmd`, `ip/ipaddress.c`; all three statuses and both messages observed with iproute2 6.15.0, 2026-11).

### What each `ip` object asks the kernel

- `ip link`: interface objects; `-s` adds counters and `-d` adds driver details, and the man page says that repeating `-s` increases the amount of information (man7 ip.8, ip-link.8).
- `ip address`: addresses with scope, lifetimes (`valid_lft`, `preferred_lft`) and flags; the flag filters include `tentative`, `deprecated`, `dadfailed`, `temporary`, `secondary` and `permanent` (man7 ip-address.8).
  `ip address flush` is documented as unforgiving, retries up to `-loops` rounds (default 10; 0 means loop until empty), and without `scope global` it removes loopback addresses too (man7 ip-address.8, ip.8).
- `ip route`: the routing tables; `ip route get ADDRESS` resolves a route "exactly as the kernel sees it", is equivalent to sending a packet along the path (no packet is sent), accepts `from`, `iif`, `oif`, `mark`, `ipproto`, `sport`, `dport`, `vrf`, and prints the result of policy routing (man7 ip-route.8).
  `ip route show` only lists what is in one table.
  Since Linux 3.6 there is no IPv4 routing cache, so `ip route show cached` never prints entries (man7 ip-route.8, NOTES).
- `ip rule`: the routing policy database.
  At boot the kernel installs three rules: priority 0 looks up table `local` (255), priority 32766 looks up `main` (254), priority 32767 looks up `default` (253) (man7 ip-rule.8).
  A lower priority number is evaluated first, and a rule's action either yields a route or a failure, ending the lookup, or falls through to the next rule.
- `ip neighbour`: the ARP and NDP cache with states `permanent`, `noarp`, `stale`, `reachable`, `none`, `incomplete`, `delay`, `probe`, `failed`; plain `show` lists every entry except `none` and `noarp`, and `flush` by default skips `permanent` and `noarp` (man7 ip-neighbour.8).
- `ip netns`: named network namespaces; see the dedicated subsection below.
- `ip monitor`: subscribes to netlink multicast groups and prints changes as they happen, which is the only place `ip` is event driven; `-t` and `-ts` add timestamps (man7 ip.8).

### Output modes and what is stable

| Mode | What you get | Use it for |
|------|--------------|------------|
| default | multi-line records, indented continuation lines | humans only |
| `-o` / `-oneline` | one record per line, continuation joined with a backslash | `grep`, `awk`, `wc -l` |
| `-br` / `-brief` | a table of name, state, addresses; only for `address show`, `link show`, `neigh show` | quick reading and light parsing |
| `-j` / `-json` | compact JSON; `-p` pretty-prints | `jq`, anything structured |
| `-4`, `-6`, `-0`, `-f FAMILY` | restrict the address family | removing noise |
| `-N` / `-Numeric` | print numbers for protocols, scopes, dsfield | stable tokens |

The man page describes each of these options (man7 ip.8); the backslash join comes from `_SL_ = oneline ? "\\" : "\n"` in `ip/ip.c`.
`ss` has no JSON mode: the fetched `ss(8)` page contains no mention of JSON, and iproute2 6.15.0 rejects both `ss -j` (`invalid option -- 'j'`) and `ss --json` (as of 2026-11), so structured parsing of `ss` means `-H` plus columns, or `-e`/`-i` key:value fields.

### How `ss` chooses what to ask for

`ss.c` defines the TCP state set in an `enum` where `SS_ESTABLISHED = 1` through `SS_CLOSING = 11`, and then:

- `SS_ALL` is every state.
- `SS_CONN` is `SS_ALL` minus `LISTEN`, `CLOSE`, `TIME_WAIT` and `SYN_RECV`; it is the default state filter, which is why plain `ss -t` shows only connections in the "interesting" states.
- `-a` sets `SS_ALL`; `-l` sets `LISTEN | CLOSE`, and the `CLOSE` bit is what makes unconnected UDP sockets appear as `UNCONN` in `ss -l` (iproute2 `misc/ss.c`, defaults near `SS_CONN` and the `case 'a'` and `case 'l'` branches).

The `state` and `exclude` keywords are parsed by `main` in `ss.c`, not by the filter grammar, and they are only recognized at the start of the filter words: a `while` loop consumes `state X` and `exclude X` pairs until it sees something else, and everything after that goes to the expression parser.
`scan_state` maps names (`established`, `syn-sent`, `syn-recv`, `fin-wait-1`, `fin-wait-2`, `time-wait`, `close`/`closed`/`unconnected`, `close-wait`, `last-ack`, `listening`, `closing`) plus the group names `all`, `connected`, `synchronized`, `bucket` (`syn-recv` and `time-wait`, which the kernel keeps as small "minisockets") and `big`.
A name it does not know prints `ss: wrong state name: NAME` and calls `exit(-1)`, so the status is 255 (`scan_state` in `misc/ss.c`; observed with iproute2 6.15.0).
`scan_state` also accepts `syn-rcv` as a spelling of `syn-recv`.
Note that the name for state 7 is `unconnected` in the code and `closed` in the man page; both are accepted.

The expression grammar is in `misc/ssfilter.y`.
Each argv word is split on whitespace by `get_token_from_line` inside `yylex`, so a single quoted argument such as `'( dport = :22 or sport = :22 )'` works the same as the same words passed separately, and the shell only needs to protect the metacharacters `( ) < > & |`.
Precedence from the grammar and man page: `or` (also `|` and `||`) binds loosest, then `and` (`&`, `&&`, and juxtaposition), then `not` (`!`); the aliases `gt`, `ge`, `lt`, `le`, `eq`, `ne` exist so no operator character is needed (man7 ss.8, `misc/ssfilter.y`).
Predicates are `src`, `dst`, `sport`, `dport`, `dev`, `fwmark`, `cgroup` and `autobound`; the host syntax is `[FAMILY:]ADDRESS[:PORT]`, an IPv6 address must be in brackets, an address may carry a CIDR prefix, `*` is a wildcard, and a UNIX address is a case-insensitive glob (man7 ss.8, HOST SYNTAX).

Once parsed, the filter goes two ways:

1. Netlink path: `inet_show_netlink` opens a `NETLINK_SOCK_DIAG` socket, builds an `inet_diag_req_v2` with the state bitmask, adds `INET_DIAG_REQ_BYTECODE` produced by `ssfilter_bytecompile`, requests extra attribute groups only when needed (`-i` adds `INET_DIAG_INFO`, `INET_DIAG_VEGASINFO`, `INET_DIAG_CONG`; `--tos` adds the TOS attributes), and loops over `PF_INET` and then `PF_INET6` (iproute2 `misc/ss.c`, `sockdiag_send`, `inet_show_netlink`).
   In the kernel `inet_diag_bc_run` evaluates the bytecode per socket (Linux `net/ipv4/inet_diag.c`).
   The bytecode is validated first (`inet_diag_bc_audit`), and a mark condition returns `-EPERM` unless the caller has `CAP_NET_ADMIN`, which is why `ss 'fwmark = 0x1'` needs privilege (Linux `net/ipv4/inet_diag.c`, `INET_DIAG_BC_MARK_COND`); even uid 0 in a container started without `CAP_NET_ADMIN` gets `RTNETLINK answers: Operation not permitted` from it (observed with iproute2 6.15.0, 2026-11).
2. Text path: `tcp_show` checks `getenv("TCPDIAG_FILE")`, then runs the netlink path unless `PROC_NET_TCP` or `PROC_ROOT` is set, and only if netlink returns non-zero does it allocate a buffer (1 MiB, halving down to 64 KiB) and parse `/proc/net/tcp` and `/proc/net/tcp6` line by line with `tcp_show_line` and `run_ssfilter` in user space (iproute2 `misc/ss.c`, `tcp_show`, `generic_proc_open`).

That is why `PROC_ROOT=/proc ss ...` is a legitimate debugging switch: it forces the text path and shows you what a netlink-less `ss` would report.

### What `Recv-Q` and `Send-Q` really are

The kernel fills these two fields in `tcp_diag_get_info`:

- State `LISTEN`: `idiag_rqueue = sk->sk_ack_backlog` (connections complete and waiting for `accept`), `idiag_wqueue = sk->sk_max_ack_backlog` (the backlog limit).
- Any other `SOCK_STREAM` state: `idiag_rqueue = max(rcv_nxt - copied_seq, 0)` (bytes received and not yet read by the application), `idiag_wqueue = write_seq - snd_una` (bytes written and not yet acknowledged).

(Linux `net/ipv4/tcp_diag.c`, `tcp_diag_get_info`.)

The text path is different.
`get_tcp4_sock` in `net/ipv4/tcp_ipv4.c` prints `tx_queue:rx_queue` as `write_seq - snd_una` and then `rx_queue`, where for a listener `rx_queue` is `sk_ack_backlog` and `tx_queue` is `write_seq - snd_una`, which is 0 for a listener; `ss`'s `tcp_show_line` reads the pair into `wq` and `rq`.
So via `/proc/net/tcp` a listener always shows `Send-Q 0`, and the backlog limit is visible only over netlink (Linux `net/ipv4/tcp_ipv4.c`, iproute2 `misc/ss.c`; checked by the lab test that sets `PROC_ROOT=/proc`).

The limit itself is set in two steps: `__sys_listen_socket` caps the application's `backlog` at `net.core.somaxconn` (silently, per listen(2)), then `__inet_listen_sk` stores the capped value in `sk_max_ack_backlog`.
`sk_acceptq_is_full` is `sk_ack_backlog > sk_max_ack_backlog`, so a listener with backlog N holds N+1 completed connections before it starts dropping, which matches the Cloudflare write-up ("of a size of backlog+1") (Linux `net/socket.c`, `net/ipv4/af_inet.c`, `include/net/sock.h`; Cloudflare blog 2018-01-15).

### The `/proc/net/tcp` row, decoded

The kernel documents the row as `sl: local_address rem_address st tx_queue:rx_queue tr:tm->when retrnsmt uid timeout inode ...` and says the interface is deprecated in favour of `tcp_diag` (Linux `Documentation/networking/proc_net_tcp.rst`).
The format string in `get_tcp4_sock` is `%4d: %08X:%04X %08X:%04X %02X %08X:%08X %02X:%08lX %08X %5u %8d %llu ...`.
Addresses are `%08X` of a `__be32` treated as a host integer, so on a little-endian machine `0100007F` is `127.0.0.1`; ports are `%04X` of the host-order value; the state is the kernel's number (1 = ESTABLISHED ... 10 = LISTEN, 11 = CLOSING, 12 = NEW_SYN_RECV), from `include/net/tcp_states.h`, which also defines 13 = `TCP_BOUND_INACTIVE`, a pseudo-state for inet_diag only (Linux master, as of 2026-11).
Timer codes are 0 none, 1 retransmit, 2 another timer such as delayed ACK or keepalive, 3 TIME_WAIT, 4 zero-window probe (`proc_net_tcp.rst`); in the current `get_tcp4_sock` code 1 also covers the reordering and loss-probe timers, and 2 is set only when the keepalive timer is pending.
Rows for `TIME_WAIT` come from `get_timewait4_sock` with queue sizes fixed at 0.

The lab's `proc-net-tcp.sh` decodes exactly this (little-endian only), and its fixture test is independent of the host.

### How `ss -p` finds the process

`ss -p` calls `user_ent_hash_build`, which scans `$PROC_ROOT/PID/` for every process, opens `fd/`, `readlink`s each entry, and for every `socket:[INODE]` target adds `(inode -> comm, pid, fd)` to a hash; the comm comes from `/proc/PID/stat`.
When `opendir` on another user's `fd/` directory fails, the function simply returns, so sockets you cannot inspect are listed without a process (iproute2 `misc/ss.c`, `user_ent_hash_build_task`).
The cost is proportional to the number of processes times open descriptors, paid on top of the dump.

### Network namespaces

Both tools see the sockets and tables of the network namespace of the calling process.
`/proc/net` is a symlink to `/proc/self/net` since Linux 2.6.25, which is why the text path is also per-namespace (man7 proc_pid_net.5).
`ip -n NAME ...` is documented as shorthand for `ip netns exec NAME ip ...`, and `ss -N NAME` switches namespace (man7 ip.8, ss.8).
`ip netns add` creates a bind mount at `/var/run/netns/NAME` (man7 ip-netns.8; the constant is `NETNS_RUN_DIR`, defined as `"/var/run/netns"` in iproute2 `include/namespace.h` and used by `ip/ipnetns.c`).
`ip netns exec` (`netns_switch` in `lib/namespace.c`) calls `setns(fd, CLONE_NEWNET)`, then `unshare(CLONE_NEWNS)`, makes `/` a recursive slave mount, unmounts `/sys` and mounts a fresh sysfs for the new namespace (so `/sys/class/net` matches), and bind-mounts files from `/etc/netns/NAME/` over `/etc`.
These steps need `CAP_SYS_ADMIN`, so unprivileged users cannot enter a named namespace.

### Equivalents on systems without iproute2

| Question | Linux (iproute2) | macOS | FreeBSD |
|----------|------------------|-------|---------|
| Who listens on a TCP port | `ss -Htlnp` | `lsof -nP -iTCP -sTCP:LISTEN` | `sockstat -4 -l` |
| Addresses on interfaces | `ip -br address` | `ifconfig` | `ifconfig` |
| Which route is used | `ip route get DEST` | `route -n get DEST` | `route -n get DEST` |
| Neighbour table | `ip neigh` | `arp -an` | `arp -an` |

On this host `lsof` and `route` were run (outputs in the worked example), `command -v ip ss` finds neither, and `ifconfig` and `arp` were only confirmed present with `command -v`; and the FreeBSD `sockstat` page lists `-4`, `-6`, `-l`, `-c` and `-p ports` (man.freebsd.org sockstat(1)); the FreeBSD `ifconfig(8)` page says that with no arguments `-a` is implied, `route(8)` documents the `get` command and the `-n` flag, and `arp(8)` documents `-a` and `-n` (man.freebsd.org, fetched 2026-11; the commands were not run because no FreeBSD host was available).

## Numbers and limits

| Quantity | Value | Source |
|----------|-------|--------|
| Default netlink receive buffer set by `ip` and `ss` | 1 MiB (`rcvbuf = 1024 * 1024`), changed by `ip -rcvbuf` | iproute2 `lib/libnetlink.c`, man7 ip.8 (as of 2026-11) |
| Netlink send buffer | 32768 bytes | iproute2 `lib/libnetlink.c` (as of 2026-11) |
| Minimum dump read buffer | 32768 bytes after a `MSG_PEEK \| MSG_TRUNC` size probe | iproute2 `lib/libnetlink.c` (as of 2026-11) |
| `/proc/net/tcp` parse buffer in `ss` | 1 MiB, halved down to 64 KiB if `malloc` fails | iproute2 `misc/ss.c` `tcp_show` (as of 2026-11) |
| `net.core.somaxconn` default | 4096 since Linux 5.4, 128 before (hard-coded 128 before 2.4.25) | man7 listen.2 |
| Connections a listener holds before dropping | backlog + 1 (`sk_ack_backlog > sk_max_ack_backlog`) | Linux `include/net/sock.h`, Cloudflare blog 2018 |
| Accept-queue overflow counters | `TcpExtListenOverflows`, `TcpExtListenDrops` | Cloudflare blog 2018 |
| SYN queue entry size | 256 bytes per `inet_request_sock` on kernel 4.14 | Cloudflare blog 2018 (measured by them, 2018) |
| TCP state numbers | ESTABLISHED 1, SYN_SENT 2, SYN_RECV 3, FIN_WAIT1 4, FIN_WAIT2 5, TIME_WAIT 6, CLOSE 7, CLOSE_WAIT 8, LAST_ACK 9, LISTEN 10, CLOSING 11, NEW_SYN_RECV 12 | Linux `include/net/tcp_states.h` |
| Default RPDB rules | priority 0 -> `local` (255), 32766 -> `main` (254), 32767 -> `default` (253) | man7 ip-rule.8 |
| `ip address flush` rounds | 10 by default, 0 means until empty | man7 ip.8 (`-loops`) |
| Exit status: unknown `ip` object | 1 | iproute2 `ip/ip.c` `do_cmd` |
| Exit status: `ss` bad state name or usage error | 255 (`exit(-1)`) | iproute2 `misc/ss.c` |
| Exit status: `ss` with no matching socket | 0 | iproute2 `misc/ss.c`, lab test |
| IPv4 routing cache | removed in Linux 3.6 | man7 ip-route.8 NOTES |
| CVE-2019-20795 CVSS 3.1 base score | 4.4, published 2020-05-09 | NVD API record |

Nothing in this table was benchmarked; the lab produces the queue numbers (`LISTEN 1 5` on netlink, `LISTEN 1 0` through `/proc`), captured on Linux and shown under Worked example.

## Portability

| Environment | `ip` | `ss` | What the source or the lab shows |
|-------------|------|------|----------------------------------|
| POSIX.1-2024 | not a standard utility | not a standard utility | neither name appears in the XCU utility index (fetched 2026-11); redirection and quoting rules are XCU 2.2 and 2.7.2 |
| Linux with iproute2 | full (`-br`, `-j`, `netns`, `rule`, `monitor`, `-batch`) | full | the lab tests `ip -V` reports `iproute2` before every other `ip` test; the `ip` and `ss` results in this note were captured with iproute2 6.15.0 on Debian 13 |
| BusyBox 1.37.0 (Alpine, Debian `busybox`) | applet `ip`: `address`, `route`, `link`, `tunnel`, `neigh`, `rule`, with `-f` and `-o` only | no `ss` applet (`busybox ss` prints `ss: applet not found`) | `busybox ip` usage in the shell matrix images (as of 2026-11); `-br`, `-j` and `netns` are not in the applet usage, and `busybox ip -br link` prints the usage; the busybox.net BusyBox.html page is older and omits `neigh` |
| macOS | not installed on this host | not installed on this host | `command -v ss` fails (lab test on macOS); `lsof -nP -iTCP:PORT -sTCP:LISTEN` names the listener; `route -n get 127.0.0.1` prints `interface: lo0` |
| FreeBSD | not applicable | not applicable | `sockstat` lists open sockets; `ifconfig`, `route -n get` and `arp -an` are documented in the FreeBSD `ifconfig(8)`, `route(8)` and `arp(8)` pages (man.freebsd.org, fetched 2026-11) |
| uutils / GNU coreutils | not part of either | not part of either | the uutils `Cargo.toml` on `main` (fetched 2026-11) lists no `uu_ip`, `uu_ss`, `uu_ifconfig`, `uu_route`, `uu_arp` or `uu_netstat` package, so neither tool is a uutils utility; GNU coreutils has no network utilities |
| POSIX sh, dash, BusyBox ash, mksh, ksh93, yash, posh, bash (3.2 and current), `zsh --emulate sh` | external program, shell-independent | external program, shell-independent | an unmatched `[::1]:22` stays literal; lab test `an unquoted IPv6 literal` asserts this per family (run under macOS bash 3.2.57, dash and ksh93u+ 2012-08-01, and in the shell matrix images under dash, bash 5.2.37, mksh, ksh93u+m, posh, BusyBox ash and `zsh --emulate sh`, and under yash 2.58.1 in an Alpine 3.22 container) |
| native zsh | external program | external program | an unquoted `[::1]:22` aborts with `no matches found` unless `nonomatch` is set (run under zsh 5.9.2 on macOS and zsh 5.9 on Debian, and asserted in the lab) |
| `awk` for decoding `/proc/net/tcp` | `proc-net-tcp.sh` uses only `index`, `substr`, `toupper`, `split`, `printf` | | the lab runs the decoder under every awk from `lab_awks` and compares outputs; run locally under the macOS one-true-awk and gawk |

Two portability facts that are not shell facts matter more than any shell column.
First, `iproute2` versions differ: flags such as `-br`, `-j` and `-H` appeared in different releases (first release tag whose source has the option, checked in iproute2 `ip/ip.c` and `misc/ss.c`: `ip -br` in v4.2.0 and not v4.1.0, `ip -j` in v4.14.0 and not v4.13.0, `ss -H` in v4.7.0 and not v4.6.0), so a script that must run on an old fleet should feature-test with `ip -br link >/dev/null 2>&1`.
Second, every table above is per network namespace and per kernel configuration: `ss -K` needs `CONFIG_INET_DIAG_DESTROY` (Linux `net/ipv4/tcp_diag.c` guards `tcp_diag_destroy` with `#ifdef CONFIG_INET_DIAG_DESTROY`), and container runtimes may hide `/proc` details.

## Worked example

The lab is [lab](../labs/11-ip-and-ss/).
`sockdemo.c` builds a known set of loopback sockets: a listener with `listen(fd, 5)`, an accepted connection that has 100 unread bytes, and a second connection that nobody accepted.
`sockq.sh` prints `STATE RECVQ SENDQ` for every socket whose local port is the listener's:

```sh
#!/bin/sh
# sockq.sh PORT: print "STATE RECVQ SENDQ" for every TCP socket whose local port is PORT, sorted.
# Uses ss(8) with -H (no header), -t (one socket table, so no Netid column), -a (all states), -n.
# Set PROC_ROOT=/proc to make ss read /proc/net/tcp instead of asking the kernel over netlink.
[ "$#" -eq 1 ] || {
  echo "usage: sockq.sh PORT" >&2
  exit 2
}
rows=$(ss -H -t -a -n "sport = :$1") || exit 1
printf '%s\n' "$rows" | awk 'NF { print $1, $2, $3 }' | sort
```

and `port-open.sh` shows the exit-status trap:

```sh
#!/bin/sh
# port-open.sh PORT: exit 0 if a TCP socket is listening on PORT, 1 if not, 2 on usage or ss failure.
# ss exits 0 whether or not the filter matched, so the answer must come from its output.
[ "$#" -eq 1 ] || {
  echo "usage: port-open.sh PORT" >&2
  exit 2
}
out=$(ss -H -t -l -n "sport = :$1") || exit 2
[ -n "$out" ]
```

Captured on Linux (Debian 13 container, iproute2 6.15.0, kernel 7.2.12, 2026-11-28; the lab asserts exactly these strings):

```text
$ sockq.sh PORT                 # netlink (default)
ESTAB 0 0
ESTAB 100 0
LISTEN 1 5
$ PROC_ROOT=/proc sockq.sh PORT # /proc/net/tcp text path
ESTAB 0 0
ESTAB 100 0
LISTEN 1 0
```

Reading it: `LISTEN 1 5` says one finished connection waits in the accept queue and the limit is 5; `ESTAB 100 0` is the accepted server-side socket with 100 bytes the program never read; `ESTAB 0 0` is the server-side half of the connection nobody accepted; the same listener reports a `Send-Q` of 0 through `/proc`, because the text format has no backlog field.

Captured on the macOS host while the lab was run (2026-11-28; macOS has no `ss`, so the lab asserts the macOS tools instead):

```text
$ lsof -nP -iTCP:57032 -sTCP:LISTEN
COMMAND    PID          USER   FD   TYPE             DEVICE SIZE/OFF NODE NAME
sockdemo 57923 shreejitverma    3u  IPv4 0xc2f0042534d0c939      0t0  TCP 127.0.0.1:57032 (LISTEN)
$ route -n get 127.0.0.1 | grep interface
  interface: lo0
$ ./proc-net-tcp.sh fixture-proc-net-tcp.txt
LISTEN 127.0.0.1:22 0.0.0.0:0 rx=3 tx=0
ESTAB 172.16.3.1:40012 172.16.3.3:6000 rx=0 tx=336
TIME-WAIT 127.0.0.1:8080 127.0.0.1:54321 rx=0 tx=0
```

(The `netstat -an -p tcp` command printed no TCP rows inside the job's sandbox even with a listener open, so the lab does not use `netstat`; that observation is not evidence about a normal macOS session.)

The decoder is the portable half of the lab: the fixture test decodes the byte-reversed `0100007F:0016` as `127.0.0.1:22` and the doc example row `010310AC:9C4C` as `172.16.3.1:40012`, with the same output under every awk.

The `ip` half of the lab is `lo-addr.sh` and `route-dev.sh`, which parse `ip -o` and `ip -o route get` (simplified excerpt of `lo-addr.sh`):

```sh
line=$(ip -o -4 address show dev lo) || exit 1
printf '%s\n' "$line" | awk 'NR == 1 { print $4 }'
```

Captured on the same Linux container: `127.0.0.1/8`, and `lo` from `route-dev.sh 127.0.0.1`.
The raw `ip -o -4 address show dev lo` line there was `1: lo    inet 127.0.0.1/8 scope host lo\       valid_lft forever preferred_lft forever`, which shows the backslash join and why field 4 is the address.

## Pitfalls

> [!warning] An unquoted `>` or `(` in a filter
> Trigger: `ss -tn dport > :1024` or `ss -t ( sport = :22 )`.
> Symptom: the shell treats `>` as an output redirection (POSIX.1-2024 XCU 2.7.2) and creates a file named `:1024`, so `ss` receives only `dport`; the parentheses are a syntax error in every shell.
> Fix: quote the whole expression as one argument (`'dport > :1024'`) or use the word operators `gt`, `ge`, `lt`, `le`; the lab creates the file `:1` this way and checks it.

> [!warning] Deciding from the exit status of `ss`
> Trigger: `if ss -ltn "sport = :$p"; then echo up; fi`.
> Symptom: always prints `up`, because `ss` returns 0 whether or not any socket matched (the code only exits non-zero for usage errors and bad state names).
> Fix: test the output (`[ -n "$(ss -H -ltn "sport = :$p")" ]`), as `port-open.sh` does, and still treat a non-zero status as a real failure.

> [!warning] Reading `Recv-Q` and `Send-Q` as one thing
> Trigger: alerting on `Recv-Q > 0` for every row.
> Symptom: on a `LISTEN` row `Recv-Q` is the current accept queue and `Send-Q` is the configured backlog (a constant), while on connected rows they are unread and unacknowledged bytes, so a threshold that is right for one is meaningless for the other.
> Fix: branch on the state column first; for listeners compare `Recv-Q` with `Send-Q`.
> Real case: Cloudflare saw `TcpExtListenDrops` rising while `ss -plnt` showed `Recv-Q 0`, because the application stalled for a fraction of a second, overflowing the queue (backlog + 1) in between samples; they needed a SystemTap script to see the drops, which a point-in-time `ss` cannot catch (Cloudflare blog, "SYN packet handling in the wild", 2018-01-15).

> [!warning] Netlink gives you the backlog, `/proc` does not
> Trigger: setting `PROC_ROOT`, running in a container where sock_diag is unavailable, or using an old `ss` that falls back.
> Symptom: listeners report `Send-Q 0`, and tools that compare `Recv-Q` with `Send-Q` conclude the queue is "never full".
> Fix: confirm the path with `ss -H -tl` against `PROC_ROOT=/proc ss -H -tl`; if the two differ in `Send-Q`, you are on the text path (iproute2 `misc/ss.c` `tcp_show`).

> [!warning] `state` placed after the expression
> Trigger: `ss -tn 'sport = :22' state established`.
> Symptom: `state` is parsed only at the start of the filter words in `main`; later the word reaches `yylex`, which has no `state` keyword, so it falls through to `parse_hostcond` and is treated as a host name (the source ends in `Cannot parse dst/src address.` and `exit(1)` when that fails), so you get an error or a surprising host match instead of a filtered list (iproute2 `misc/ss.c`, `misc/ssfilter.y` `yylex`).
With iproute2 6.15.0, `ss -tn 'sport = :PORT' state established` printed `Error: "state" does not look like a port.` and then `Cannot parse dst/src address.`, with exit status 1 (observed 2026-11).
> Fix: put `state X` first, then the expression: `ss -tn state established 'sport = :22'`.

> [!warning] Default `ss -t` hides what you are hunting
> Trigger: counting `TIME-WAIT` or looking for listeners with `ss -tn`.
> Symptom: empty or low counts, because the default set `SS_CONN` excludes `LISTEN`, `CLOSE`, `TIME-WAIT` and `SYN-RECV`.
> Fix: pass `-a`, `-l`, or `state time-wait`; the lab shows that without `-a` only the two connected server-side sockets appear.
> Also use `-H`, or `wc -l` counts the header line.

> [!warning] Unquoted IPv6 literal in zsh
> Trigger: `ss dst [2001:db8::1]:443` or `[::1]:22` typed unquoted in native zsh.
> Symptom: `zsh: no matches found: [::1]:22` and the command never runs; bash, dash and ksh93 pass the word through when no file matches, which hides the bug until someone creates a matching file.
> Fix: always quote bracketed addresses; the lab asserts the per-family behavior (run locally: zsh 5.9.2 aborts; bash 3.2.57, dash, ksh93u+ 2012-08-01 and `zsh --emulate sh` pass it through).

> [!warning] `ss -p` without privilege is silently partial
> Trigger: running `ss -tlnp` as a normal user on a shared host.
> Symptom: your own sockets show `users:(("name",pid=N,fd=M))`, other users' sockets show no process column, with no error, because `opendir` on `/proc/PID/fd` fails and `user_ent_hash_build_task` just returns.
> Fix: run as root (or with the needed capability) for a complete picture, and treat a missing `users:` field as "unknown", never as "no process".

> [!warning] Name resolution in scripts
> Trigger: `ss -t` without `-n`.
> Symptom: ports print as service names (`*:ssh`) and, with `-r`, hosts are resolved, so output depends on `/etc/services` and DNS, and parsing `:22` fails.
> Fix: always `-n` in scripts (man7 ss.8 `-n`, `-r`).

> [!warning] Abbreviations and human output in scripts
> Trigger: `ip a`, `ip n`, or scraping the default `ip addr` layout with `grep`.
> Symptom: abbreviation resolution depends on the order of the command table (`ip m` is `maddress`, not `monitor`), and the multi-line default layout adds fields between releases.
> Fix: spell objects out and use `-o`, `-br` or `-j` (the lab compares `ip -o a s` with `ip -o address show` only to prove the matching rule, not to recommend it).

> [!warning] `ip address flush` without a scope
> Trigger: `ip address flush dev lo` or a broad flush in a "reset networking" script.
> Symptom: removes every address on the device including `127.0.0.1` and link-local, and the man page calls the command unforgiving.
> Fix: restrict with `scope global` (the man page's own example) and dry-run by printing `ip -o address show dev DEV scope global` first.

> [!warning] Privileged or setuid `ip`
> Trigger: installing `ip` setuid to let operators manage namespaces.
> Symptom: NVD records CVE-2019-20795: iproute2 before 5.1.0 has a use-after-free in `get_netnsid_from_name` in `ip/ipnetns.c`, with a note that relevance is limited to setuid use; the NVD base score is 4.4 (CVSS 3.1) (NVD, published 2020-05-09).
> Fix: use a capability-scoped wrapper or `sudo` for specific commands, and keep iproute2 at 5.1.0 or newer.

> [!warning] Assuming a dump is a snapshot
> Trigger: reconciling `ip route` output with a change made in parallel, or comparing `ss` counts across two calls.
> Symptom: `Dump was interrupted and may be inconsistent.` on stderr, with exit status 0, and rows that appear twice or not at all.
> Fix: retry once on that message, and for correctness-critical state use `ip monitor` plus a full dump, or the kernel's own counters (iproute2 `lib/libnetlink.c`, `rtnl_dump_filter_l`).

## Security and robustness

- Reading is unprivileged: `ip`, `ss` and `/proc/net/*` show every connection in your namespace to any local user, including the local and remote endpoints, uid and inode (the `-e` fields and the `/proc/net/tcp` columns).
  Hardening that depends on `hidepid` or container isolation is a separate decision; do not assume the socket table is private.
- Information that needs `CAP_NET_ADMIN`: the socket mark is only reported to callers with `CAP_NET_ADMIN`, and an `fwmark` filter returns `-EPERM` without it (Linux `net/ipv4/inet_diag.c`); `ss -b` (classic BPF filters) is documented as administrator-only (man7 ss.8).
- Destructive actions: `ss -K` asks the kernel to destroy sockets (`SOCK_DESTROY`) and is available only with `CONFIG_INET_DIAG_DESTROY`; it silently skips sockets the kernel cannot close (man7 ss.8, Linux `net/ipv4/tcp_diag.c`).
  Never put it in a loop without a filter that names exactly the sockets you mean.
- Mutations through `ip` are not transactional: `ip -batch FILE` stops at the first failing line unless `-force` is given, and with `-force` it continues and still returns non-zero (man7 ip.8; lab test; with iproute2 6.15.0 both runs exited 1 after `Command failed FILE:1`).
  A failed batch can leave a half-applied configuration, so batch files for production should be idempotent and followed by a verification dump.
- Never interpolate untrusted text into a filter: the filter is a grammar, and an attacker-controlled port or host string can add `or` clauses.
  Validate with `case $port in *[!0-9]* | '') exit 2 ;; esac` before building `"sport = :$port"`.
- Treat output as data: interface names can contain characters other than letters and digits, and `ip -o` joins fields with spaces; prefer `-j` and a real parser when names matter.
- Robustness: always set a timeout around calls in monitoring loops (`timeout 5 ss ...`), because a dump on a host with millions of sockets is large (the `ss(8)` man page itself says parsing `/proc/net/tcp` is painful there and points to `-s`).

## The principal's view

The decision is how much of your fleet's observability to build on a snapshot tool, and the answer is "just enough to answer a question fast, never as the system of record".
`ip` and `ss` are the right first instrument because they exist on every Linux image with iproute2, ask the kernel directly, need no agent, and are stable enough that an incident runbook can quote them.
The cost is that every number is a sample: queue depth, `TIME-WAIT` counts and routes can change between two keystrokes, and a dump can be flagged inconsistent.
Trade-offs to name explicitly:

- Parsing text versus structured data: `ip -j` gives you a contract and `ss` does not, so for fleet tooling wrap `ss -H -n -t` with a thin, tested parser (like `sockq.sh`) and pin the columns by feature test instead of scraping layouts.
- Netlink versus `/proc`: the text path is simpler and works in odd sandboxes, but it loses data (the listener backlog) and costs more per socket on a large table; prefer netlink, and test with `PROC_ROOT` when you suspect a fallback.
- Snapshot versus counters: for packet loss, accept overflows and retransmits, `nstat` counters (`TcpExtListenDrops`) and eBPF tracing see events that no sampling of `ss` can, as the Cloudflare case shows.
- Portability: a script that must run on macOS developer laptops and Linux servers needs two code paths (`lsof` or `netstat` there, `ss` here) or a container; do not write a single path that pretends `ss` exists everywhere.

Use another tool when: you need continuous per-connection RTT and retransmit history (use eBPF or `tcp_info` exported by the application), when you need to change state reliably at scale (use a declarative network manager with reconciliation, not shell loops over `ip`), when the question is about packets and not sockets (see [[tcpdump-and-tshark]]), when you need one connection's TLS or HTTP behavior (see [[openssl-s_client-and-TLS-Debugging]], [[netcat-and-socat]]), or when the host is not Linux.

## Interview questions

> [!question] L5: What does `ss -ltn 'sport = :PORT'` print for `Recv-Q` and `Send-Q` on a listener with `listen(fd, 5)`, two connected clients, and no `accept` call?
>
> > [!success]- Answer
> > `Recv-Q` is 2 and `Send-Q` is 5.
> > On a `LISTEN` socket the kernel reports `sk_ack_backlog` (completed connections waiting for `accept`) as `Recv-Q` and `sk_max_ack_backlog` (the capped backlog) as `Send-Q` (`tcp_diag_get_info`).
> > Two waiting connections are below the limit, which is backlog + 1 because the full test is `>` and not `>=`.
> >
> > Follow-up: What would `Send-Q` show if `net.core.somaxconn` were 3?

> [!question] L5: Why does `ss -tn` not show the listening socket or `TIME-WAIT` connections, and how do you see them?
>
> > [!success]- Answer
> > The default state set is `SS_CONN`, which is every state except `LISTEN`, `CLOSE`, `TIME-WAIT` and `SYN-RECV`.
> > Use `-a` for every state, `-l` for listeners, or `state time-wait` (or `state listening`) before the expression.
> > Add `-H` when counting lines so the header is not included.
> >
> > Follow-up: Which group name selects both `syn-recv` and `time-wait`, and why are they grouped?

> [!question] L5: Predict the output of `ss -H -tln sport > :1; ls` run in an empty directory.
>
> > [!success]- Answer
> > `ls` prints `:1`.
> > The shell parsed `> :1` as an output redirection (XCU 2.7.2) and created the file before `ss` started, and `ss` was given only `sport`, which is an incomplete expression.
> > The quoted `ss -H -tln 'sport > :1'` or `ss -H -tln sport gt :1` passes the whole expression and creates no file.
> >
> > Follow-up: Why does the unquoted version behave the same in every POSIX shell?

> [!question] L6: Debug this script, which reports the service as up even when it is down.
>
> ```sh
> if ss -ltn "sport = :8080"; then
>   echo "service up"
> else
>   echo "service down"
> fi
> ```
>
> > [!success]- Answer
> > `ss` returns 0 whether or not any socket matched, so the `then` branch always runs.
> > The fix is to test the output: `if [ -n "$(ss -H -ltn 'sport = :8080')" ]; then ...`.
> > A non-zero status from `ss` still means a real failure (bad option or state name gives 255) and should be handled separately.
> >
> > Follow-up: What extra check makes the script correct when `ss` cannot open its netlink socket?

> [!question] L6: Why would you use `ip route get 10.1.2.3` and not `ip route show` to answer "which interface will traffic to this host use"?
>
> > [!success]- Answer
> > `show` prints the contents of one routing table, while `get` asks the kernel to resolve a route for that destination, applying policy rules, source address selection and the longest-prefix match, and returns what a real packet would use.
> > With policy routing (`ip rule`) the answer can come from a table other than `main`, and `show` would not reveal that.
> > `get` accepts `from`, `iif`, `oif`, `mark`, `ipproto`, `sport` and `dport` to simulate other packets, and sends nothing.
> >
> > Follow-up: What is the default rule order, and which table is consulted first?

> [!question] L6: A fleet check parses `ss` output and suddenly reports listeners with `Send-Q 0` on some hosts only; what do you suspect and how do you confirm it?
>
> > [!success]- Answer
> > Those hosts are on the `/proc` text path, where a listener's `Send-Q` is `write_seq - snd_una`, which is 0, instead of the backlog from sock_diag.
> > Compare `ss -H -tl` with `PROC_ROOT=/proc ss -H -tl`, and check why netlink failed (container policy, missing `CONFIG_INET_DIAG`, a different `ss`).
> > If the check needs the backlog, make it fail loudly when `Send-Q` is 0 on a listener instead of silently accepting it.
> >
> > Follow-up: What other fields exist only on the netlink path?

> [!question] L7: Users see intermittent connection resets at peak traffic while dashboards are green and `ss -ltn` shows `Recv-Q 0` on the listener; what is your investigation?
>
> > [!success]- Answer
> > A short stall in `accept` can overflow the queue (backlog + 1) between samples, and `Recv-Q` is only a point-in-time value.
> > Read `nstat -az TcpExtListenOverflows TcpExtListenDrops` twice a few seconds apart, because those counters are cumulative and catch the event; sample `ss -ltn` at a high rate or trace the drop point with eBPF.
> > Fix by raising the application backlog together with `net.core.somaxconn` (the kernel caps the former at the latter), by making `accept` loops faster, or by adding workers; the Cloudflare write-up shows this exact pattern.
> >
> > Follow-up: What changes if SYN cookies are engaged, and which counters show it?

> [!question] L7: Design a safe fleet collector for listening ports and owning processes across 5000 hosts using `ss`, covering privilege, parsing and cost.
>
> > [!success]- Answer
> > Run as root or with the minimum capabilities so `-p` is complete, because without privilege other users' sockets silently show no process.
> > Use `ss -H -n -t -l -p` (and `-u` if needed), parse columns with a tested script, and treat a missing `users:` field as "unknown".
> > Bound each call with `timeout`, run with limited concurrency, and record the iproute2 version since flag availability varies; prefer one call per host over repeated polling.
> > `-p` walks every `/proc/PID/fd`, so on hosts with huge process counts schedule it, and use `ss -s` when only totals are needed.
> >
> > Follow-up: How would you detect that a host fell back to `/proc` and is reporting less data?

> [!question] L7: Explain what `ip netns exec NAME cmd` does inside, and why `ss` run there shows different sockets from the host.
>
> > [!success]- Answer
> > It opens the namespace bind mount under `/var/run/netns`, calls `setns(CLONE_NEWNET)`, then `unshare(CLONE_NEWNS)` so mounts do not propagate back, remounts `/` as a recursive slave, remounts `/sys` to match the new namespace, and bind-mounts `/etc/netns/NAME/*` over `/etc` before executing the command.
> > A netlink socket is bound to the namespace of the process that opens it, so `ss` there sees only that namespace's sockets, and `/proc/net` points at that namespace's tables.
> > The operations need `CAP_SYS_ADMIN`.
> >
> > Follow-up: What is `ip -n NAME` equivalent to, and what does it save?

> [!question] L7: A colleague wants to replace `ip` calls in a provisioning script with `ip -batch` files for speed; what are the risks and what would you require?
>
> > [!success]- Answer
> > Batch mode stops at the first failure unless `-force` is used, and with `-force` the script keeps going and still exits non-zero, so a half-applied configuration is possible either way.
> > Require idempotent commands (use `replace` and check existing state), a final verification dump compared with the desired state, and logging of the batch line that failed.
> > It is faster only because it avoids process starts; the kernel work is the same.
> >
> > Follow-up: When would you move to a declarative network manager instead?

## Related

Prerequisites: [[The-proc-Filesystem]], [[Quoting-Backslash-Single-and-Double]]
Next: [[DNS-from-the-Shell-dig-and-getent]]
See also: [[Namespaces-from-the-Shell-unshare-and-nsenter]], [[sysctl-and-proc-sys]], [[Pathname-Expansion]], [[Redirection-Order-and-Semantics]], [[netcat-and-socat]], [[tcpdump-and-tshark]], [[openssl-s_client-and-TLS-Debugging]], [[SSH-Port-Forwarding-and-Tunnels]], [[Fleet-Fan-Out-pssh-and-ansible-ad-hoc]]

## Further reading

- ss(8), https://man7.org/linux/man-pages/man8/ss.8.html - the option, state and filter syntax reference, including the host syntax and the `-K` and `-s` notes.
- ip(8) and the object pages, https://man7.org/linux/man-pages/man8/ip.8.html - the global options (`-o`, `-br`, `-j`, `-force`, `-n`), then ip-route(8) for `route get`, ip-rule(8) for the default rules, ip-neighbour(8) for the neighbour states.
- sock_diag(7), https://man7.org/linux/man-pages/man7/sock_diag.7.html - the netlink protocol `ss` speaks, with request and response structures.
- netlink(7) and rtnetlink(7), https://man7.org/linux/man-pages/man7/netlink.7.html - the transport and the message families `ip` uses.
- iproute2 `misc/ss.c`, https://git.kernel.org/pub/scm/network/iproute2/iproute2.git/plain/misc/ss.c - where the default state set, the `/proc` fallback and `PROC_ROOT` live.
- Linux `net/ipv4/tcp_diag.c`, https://raw.githubusercontent.com/torvalds/linux/master/net/ipv4/tcp_diag.c - the exact meaning of `Recv-Q` and `Send-Q`.
- Linux `Documentation/networking/proc_net_tcp.rst`, https://raw.githubusercontent.com/torvalds/linux/master/Documentation/networking/proc_net_tcp.rst - the text format and the deprecation note.
- Cloudflare, "SYN packet handling in the wild", https://blog.cloudflare.com/syn-packet-handling-in-the-wild/ - the two queues, `backlog + 1`, `ListenDrops`, and why a sampled `Recv-Q` can miss overflows.
- listen(2), https://man7.org/linux/man-pages/man2/listen.2.html - the silent cap by `somaxconn` and its default of 4096 since Linux 5.4.
- NVD CVE-2019-20795, https://services.nvd.nist.gov/rest/json/cves/2.0?cveId=CVE-2019-20795 - the iproute2 use-after-free in `get_netnsid_from_name`.
- POSIX.1-2024 XCU 2.2 and 2.7.2, https://pubs.opengroup.org/onlinepubs/9799919799/utilities/V3_chap02.html - quoting and output redirection, the rules that decide what `ss` receives.
- BusyBox applet reference, https://busybox.net/downloads/BusyBox.html - the reduced `ip` applet and the absence of `ss`.
