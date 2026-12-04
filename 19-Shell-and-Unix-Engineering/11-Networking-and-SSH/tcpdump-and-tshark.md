---
type: concept
track: [sde, distinguished, cloud-ai]
level:
status: solid
last_reviewed:
sources:
  - "https://www.tcpdump.org/manpages/tcpdump.1.html"
  - "https://www.tcpdump.org/manpages/pcap-filter.7.html"
  - "https://www.tcpdump.org/manpages/pcap-savefile.5.html"
  - "https://www.tcpdump.org/manpages/pcap.3pcap.html"
  - "https://www.tcpdump.org/manpages/pcap_set_immediate_mode.3pcap.html"
  - "https://www.tcpdump.org/manpages/pcap_set_timeout.3pcap.html"
  - "https://www.tcpdump.org/manpages/pcap_set_buffer_size.3pcap.html"
  - "https://www.tcpdump.org/manpages/pcap_set_snaplen.3pcap.html"
  - "https://www.tcpdump.org/manpages/pcap_stats.3pcap.html"
  - "https://www.tcpdump.org/manpages/pcap_setfilter.3pcap.html"
  - "https://www.tcpdump.org/manpages/pcap-tstamp.7.html"
  - "https://www.tcpdump.org/linktypes.html"
  - "https://www.tcpdump.org/public-cve-list.txt"
  - "https://www.tcpdump.org/papers/bpf-usenix93.pdf"
  - "https://raw.githubusercontent.com/the-tcpdump-group/libpcap/libpcap-1.10/pcap-linux.c"
  - "https://raw.githubusercontent.com/the-tcpdump-group/libpcap/libpcap-1.10/pcap-bpf.c"
  - "https://raw.githubusercontent.com/the-tcpdump-group/libpcap/libpcap-1.10/gencode.c"
  - "https://raw.githubusercontent.com/the-tcpdump-group/tcpdump/tcpdump-4.99/tcpdump.c"
  - "https://man7.org/linux/man-pages/man7/packet.7.html"
  - "https://docs.kernel.org/networking/filter.html"
  - "https://docs.kernel.org/networking/packet_mmap.html"
  - "https://www.wireshark.org/docs/man-pages/tshark.html"
  - "https://www.wireshark.org/docs/man-pages/dumpcap.html"
  - "https://www.wireshark.org/docs/man-pages/editcap.html"
  - "https://www.wireshark.org/docs/man-pages/capinfos.html"
  - "https://wiki.wireshark.org/TLS"
  - "https://wiki.wireshark.org/CaptureSetup/CapturePrivileges"
  - "https://wiki.wireshark.org/CaptureSetup/Offloading"
  - "https://pubs.opengroup.org/onlinepubs/9799919799/utilities/V3_chap02.html"
  - "https://pubs.opengroup.org/onlinepubs/9799919799/utilities/od.html"
  - "https://services.nvd.nist.gov/rest/json/cves/2.0?cveId=CVE-2023-1801"
  - "https://services.nvd.nist.gov/rest/json/cves/2.0?cveId=CVE-2018-14879"
  - "https://services.nvd.nist.gov/rest/json/cves/2.0?cveId=CVE-2024-2397"
---

# tcpdump and tshark

> [!summary] Claim
> `tcpdump` and `tshark` are two front ends over one capture path - a filter compiled in user space and run by the kernel before any copy, a bounded buffer, a savefile - so almost every capture mistake comes from not knowing which layer (shell quoting, kernel filter, snapshot length, buffer, dissector) an option acts on.

Part of [Networking and SSH from the Shell](README.md) in [Shell and Unix Engineering](../README.md).

## TL;DR

- Mechanism: libpcap compiles your expression to classic BPF, the kernel runs it on every packet at the tap (an `AF_PACKET` socket on Linux, a `/dev/bpf` device on BSD and macOS), copies only the first snaplen bytes of accepted packets into a buffer, and `tcpdump` or `dumpcap` drains it.
- Rule: capture narrow and raw (`-n`, an explicit `-s`, a tight filter, `-w` to a savefile), pass the expression as one quoted argument after `--`, and do the thinking later on the savefile with `-r` or `tshark`.
- Trap: a clean exit proves nothing about completeness (check "dropped by kernel"), and the capture-filter offsets such as `tcp[13]` read IPv4 only, so IPv6 and 802.1Q-tagged SYNs slip past them while a `tshark` display filter sees them.
- Portability: the savefile and the filter language are portable, but the flags are not (tcpdump `-B` is KiB while `tshark -B` is MiB, `--count` printed `0 packets` on Apple's 4.99.1 build, and a Linux capture needs `CAP_NET_RAW` while macOS needs read access to `/dev/bpf*`).
- When not to use it: when the payload is TLS and nobody holds a key log, when you need weeks of flow history rather than packets, or when the packet rate exceeds what one host can copy and wake up for.

## Mental model

```mermaid
flowchart LR
  NIC["NIC and driver"] --> TAP["Kernel tap<br/>AF_PACKET or /dev/bpf"]
  TAP --> BPF{"BPF program<br/>returns bytes to keep"}
  BPF -->|"0: reject"| DROP["not copied"]
  BPF -->|"N: keep first N"| BUF["kernel buffer<br/>TPACKET_V3 ring or BPF buffers"]
  BUF -->|"block timeout,<br/>buffer full, or immediate"| LIB["libpcap<br/>in tcpdump or dumpcap"]
  LIB -->|"-w"| SAVE[("savefile<br/>pcap or pcapng")]
  LIB -->|"print"| TXT["terminal lines"]
  SAVE -->|"-r"| DISS["dissectors<br/>tcpdump printers or tshark epan"]
  DISS --> OUT["text, fields, statistics"]
```

The packet leaves the driver and reaches the kernel tap before the protocols implemented in the kernel see it, and a BPF program that libpcap compiled from your expression decides at that point how many bytes to keep, where zero means the packet is never copied.
Accepted packets are appended to a kernel buffer, a ring of blocks on Linux or a pair of buffers per `/dev/bpf` descriptor on BSD, and the capture process is woken when a block retires on its timeout, when the buffer fills, or at once in immediate mode.
Everything after the buffer is user space: `libpcap` hands packets to `tcpdump` to print, or to a writer that appends them to a savefile.
The savefile is the boundary between capture and analysis, so decoding (the `tcpdump` printers or the `tshark` dissectors, which understand far more than a BPF program ever can) runs later, offline, on data that no longer depends on the interface.

## How it works

### The tap on Linux

A packet socket is created with `socket(AF_PACKET, SOCK_RAW, protocol)` and the caller needs `CAP_NET_RAW` in the user namespace that governs its network namespace (packet(7)).
With `protocol` set to `htons(ETH_P_ALL)` every protocol is received, and "all incoming packets of that protocol type will be passed to the packet socket before they are passed to the protocols implemented in the kernel" (packet(7)).
If `protocol` is zero no packets arrive until `bind(2)` is called with a nonzero `sll_protocol`.
libpcap uses that on purpose: `setup_socket` creates the socket with protocol 0, a `SOCK_DGRAM` (cooked) socket for the `any` pseudo-device and `SOCK_RAW` otherwise, "This allows us to setup the ring buffers without dropping any packets" before it binds (libpcap-1.10 pcap-linux.c, `setup_socket`).
Promiscuous mode is requested with `setsockopt(SOL_PACKET, PACKET_ADD_MEMBERSHIP)` and `PACKET_MR_PROMISC`, and only for a real interface, never for `any` (libpcap-1.10 pcap-linux.c, `setup_socket`; tcpdump(1) says the same: captures on `any` are not done in promiscuous mode).
packet(7) also states that "packet sockets are not subject to the input or output firewall chains".
Netfilter hooks live inside the kernel's protocol handlers, so an inbound packet that a firewall rule later drops was already delivered to the tap; this is an inference from the two packet(7) sentences, so confirm it on your own host with a `DROP` rule and a capture before you rely on it in an incident.

The filter is attached with `setsockopt(SOL_SOCKET, SO_ATTACH_FILTER)` carrying a `struct sock_fprog` (libpcap-1.10 pcap-linux.c, `set_kernel_filter`; Linux socket filtering documentation).
The kernel validates the program ("if your filter code passes the kernel check") and, where `CONFIG_BPF_JIT` is built, compiles it to native code (`/proc/sys/net/core/bpf_jit_enable`; the same document).
`SO_LOCK_FILTER` lets a privileged process attach a filter, lock it, and drop privileges knowing the filter stays until the socket closes, and the document names libpcap as "the biggest user of this construct".

Delivery is the part that decides throughput.
Plain `AF_PACKET` "requires one system call to capture each packet, it requires two if you want to get packet's timestamp (like libpcap always does)", while `PACKET_MMAP` maps a ring into user space so that "most of the time there is no need to issue a single system call" (packet_mmap documentation).
libpcap 1.10 asks for `TPACKET_V3` unless the caller requested immediate mode, because "the only mode in which buffering is done on PF_PACKET sockets ... is TPACKET_V3 mode" and "the buffering cannot be disabled in that mode" (libpcap-1.10 pcap-linux.c, `prepare_tpacket_socket`).
In a V3 ring the unit of handoff is a block, not a packet, and the block retires after a timeout: `create_ring` sets `req.tp_retire_blk_tov = handlep->timeout` for a positive timeout and `UINT_MAX` milliseconds for zero (libpcap-1.10 pcap-linux.c, `create_ring`).
The ring size defaults to 2 MiB when the caller set none (libpcap-1.10 pcap-linux.c, `setup_mmapped`), the block size starts at one page and doubles until a frame fits (`create_ring`), and statistics come from `getsockopt(SOL_PACKET, PACKET_STATISTICS)`, which resets the kernel counters on every call, so libpcap keeps running totals (libpcap-1.10 pcap-linux.c, `pcap_stats_linux`).
The tap also records direction: `sll_pkttype` is `PACKET_HOST`, `PACKET_BROADCAST`, `PACKET_MULTICAST`, `PACKET_OTHERHOST` (caught in promiscuous mode) or `PACKET_OUTGOING` (a locally originated packet looped back to the socket), which is the `In`, `B`, `M`, `P` and `Out` that `tcpdump -i any` prints before the packet (packet(7); tcpdump(1) "Interface").

### The tap on BSD and macOS

BPF there is a character device.
`bpf_open` tries the cloning device `/dev/bpf` and falls back to walking `/dev/bpf0`, `/dev/bpf1`, and so on until an open succeeds (libpcap-1.10 pcap-bpf.c, `bpf_open`), so a user needs read access to those nodes (Wireshark capture privileges page), and on this macOS host `/dev/bpf0` is mode `crw-------` owned by root, which is why the lab never captures live.
The read buffer is set with `BIOCSBLEN` and defaults to `DEFAULT_BUFSIZE`, 524288 bytes on everything but AIX (libpcap-1.10 pcap-bpf.c, `pcap_activate_bpf`).
Statistics come from `BIOCGSTATS` (`bs_recv`, `bs_drop`) in `pcap_stats_bpf`, and the comment in `pcap_stats_linux` spells out the consequence: BPF counts every packet handed to it whether or not it passed the filter, while Linux counts packets that passed the filter and either fit in the ring or were dropped, so `received by filter` differs between platforms by design.
Immediate mode on these systems is `BIOCIMMEDIATE`, and on Linux with libpcap 1.5.0 and later capture devices are, by default, not in immediate mode (pcap_set_immediate_mode(3PCAP), "Backward compatibility").

### Classic BPF, and the program libpcap emits

A classic BPF program is a short list of instructions over an accumulator and an index register, and its return value is the number of bytes of the packet to keep, with zero meaning reject (McCanne and Jacobson, 1993: the filter decides "whether a packet is to be accepted and how many bytes of each packet should be" copied).
The design goal was to throw unwanted packets away before paying for the copy across the kernel boundary, and the paper reports a register-based filter evaluator "up to 20 times faster than the original design" and an overall "10 to 150 times faster than Sun's NIT and 1.5 to 20 times faster than CSPF on the same hardware and traffic mix" (1993 hardware, so read these as direction, not as a current figure).

`pcap_compile` stores the snapshot length in the compiler state and the accepting block returns it: `gen_retblk(&cstate, cstate.snaplen)` (libpcap-1.10 gencode.c, `pcap_compile`).
That is why `tcpdump -d` ends in `ret #262144` and `ret #0`.
`tcpdump -d` prints the program in human form, `-dd` as a C array of `struct bpf_insn`, and `-ddd` as decimal numbers preceded by a count (tcpdump(1)); the `-ddd` form is what the Linux socket filtering document shows being fed to `SO_ATTACH_FILTER`.
This is the compiled program for `tcp port 80` on an Ethernet savefile, captured from tcpdump 4.99.7 with libpcap 1.11.1 (as of 2026-11); the lab asserts its properties (both EtherTypes, the `ret #262144` and `ret #0` exits, and no `0x8100` test) and not these exact instructions, because the optimizer's output can change between libpcap versions:

```text
(000) ldh      [12]
(001) jeq      #0x86dd          jt 2	jf 8
(002) ldb      [20]
(003) jeq      #0x6             jt 4	jf 19
(004) ldh      [54]
(005) jeq      #0x50            jt 18	jf 6
(006) ldh      [56]
(007) jeq      #0x50            jt 18	jf 19
(008) jeq      #0x800           jt 9	jf 19
(009) ldb      [23]
(010) jeq      #0x6             jt 11	jf 19
(011) ldh      [20]
(012) jset     #0x1fff          jt 19	jf 13
(013) ldxb     4*([14]&0xf)
(014) ldh      [x + 14]
(015) jeq      #0x50            jt 18	jf 16
(016) ldh      [x + 16]
(017) jeq      #0x50            jt 18	jf 19
(018) ret      #262144
(019) ret      #0
```

Read it as the expression's real semantics.
Instruction 0 loads the EtherType at byte 12, and the program has exactly two branches, `0x86dd` (IPv6) and `0x800` (IPv4); an 802.1Q frame has `0x8100` there, so it falls to `ret #0`, which is why `tcp port 80` skipped the tagged frame in the lab.
The IPv6 branch checks that the Next Header byte at offset 20 is 6 and then reads the ports at fixed offsets 54 and 56, which assumes no extension headers; pcap-filter(7) says the same for `port` ("for IPv6 this also implies that the packet does not use any extension ... headers").
The IPv4 branch loads the fragment field at offset 20 and rejects any packet with a nonzero fragment offset (`jset #0x1fff`), so non-first fragments never match a port test, then `ldxb 4*([14]&0xf)` computes the IP header length into the index register and the port loads use `[x + 14]` and `[x + 16]`.
`vlan and tcp port 80` starts instead with a test for `0x8100`, followed by tests for `0x88a8` and `0x9100`, and shifts every later offset by four bytes per tag (the lab's `-d` output; pcap-filter(7): "the first `vlan` keyword encountered in an expression changes the decoding offsets for the remainder of the expression").

The optimizer removes redundant tests: `ip proto 6 and ip proto 6` compiles to fewer instructions than `tcpdump -O` (no optimizer) emits, and the lab asserts that the unoptimized program is longer.

### The filter language and what it cannot see

pcap-filter(7) is the specification of the expression grammar, and several of its rules are traps:

- `tcp`, `udp`, `icmp`, `igmp`, `pim`, `vrrp`, `carp`, `sctp` and `igrp` used as packet data accessors (`tcp[13]`) "do not match IPv6 packets" in the current implementation, and `icmp6` implies there are no extension headers.
- `tcp[13]` can be written `tcp[tcpflags]`, and the flag masks `tcp-syn`, `tcp-fin`, `tcp-rst`, `tcp-push`, `tcp-ack`, `tcp-urg`, `tcp-ece`, `tcp-cwr` are available, but the last two need libpcap 1.9.0 or later (tcpdump(1) "Backward compatibility").
- The accessor size is 1, 2 or 4 and defaults to 1, and "all integer values are 32-bit unsigned" in a filter program.
- `ip6 proto` "does not chase the protocol header chain", while `protochain` does, but its code "cannot be optimized by the BPF optimizer code, and is not supported by filter engines in the kernel", so it runs in user space after the copy and "may cause more packets to be dropped".
- The `%` and `^` operators are filtered in the kernel only on some systems (Linux 3.7 and later among them), and elsewhere the filter runs in user mode.
- Negation binds tightest, and "alternation and concatenation have equal precedence and associate left to right", so `icmp or udp and port 80` means `(icmp or udp) and port 80`, not what C programmers expect.
- When an identifier appears without a keyword "the most recent keyword is assumed", so `not host vs and ace` is `not host vs and host ace`.
- `inbound` and `outbound` exist only for some link types (the Linux `any` pseudo-interface among them, which uses `DLT_LINUX_SLL` or `DLT_LINUX_SLL2`), and `ifindex` only for SLL2.

The savefile adds one more rule, and the lab proves it.
A filter given to `-r` runs in user space over the stored bytes, and the stored bytes are only the first snaplen of each packet, so a savefile cut at 40 bytes answers `tcp[13] & 2 != 0` with 0 matches where the full file answers 3.
A live capture does not have this problem, because the kernel runs the filter on the whole packet and the program's return value is what truncates it.

### Buffering, timeouts, and immediate mode

pcap(3PCAP) explains why delivery is delayed: waking the application per packet costs one or more system calls each, while a "packet buffer timeout" lets many packets accumulate and be delivered together, which "reduces the per-packet CPU overhead if packets are arriving at a high rate".
A zero timeout means wait forever on platforms that honor it, "the behavior, if the timeout isn't specified, is undefined", and the timeout "cannot be used to cause calls that read packets to return within a limited period of time" (pcap_set_timeout(3PCAP); pcap(3PCAP)).
`tcpdump` sets a default timeout of 1000 ms and lowers it to 100 ms when it prints packets to a terminal or when `-l` is given (tcpdump-4.99 tcpdump.c: the file-scope `static int timeout = 1000;` and, in `main`, `if ((WFileName == NULL || print) && (isatty(1) || lflag)) timeout = 100;`).
`--immediate-mode` sets `pcap_set_immediate_mode(pc, 1)`, delivering each packet as it arrives, and tcpdump(1) says it is the default when printing to a terminal rather than a file or pipe; on Linux it also forces libpcap off `TPACKET_V3` (the `prepare_tpacket_socket` comment above), trading CPU for latency.

stdio buffering sits on top of that.
`-w` output "will be buffered if written to a file or pipe, so a program reading from the file or pipe may not see packets for an arbitrary amount of time", `-U` makes it packet-buffered, `-l` makes printed output line-buffered, and `SIGUSR2` with `-w` forces a flush (tcpdump(1)).

### Snapshot length

`-s` sets the snapshot length, 262144 bytes by default and `0` meaning the same, and tcpdump(1) is explicit about the trade: "taking larger snapshots both increases the amount of time it takes to process packets and, effectively, decreases the amount of packet buffering".
A truncated packet prints as `[|proto]` where `proto` is the layer at which decoding ran out, and the savefile keeps both lengths so analysis tools know bytes are missing (next section).
The cost of a small snapshot is that everything above the transport layer is gone: `-s 96` leaves the headers and loses the HTTP request line, the DNS answer section, and every TLS record.

### The savefile

pcap-savefile(5) defines the format that `-w` writes and `-r` reads.
A 24-byte file header holds the magic number, a 2-byte major and a 2-byte minor version (2 and 4), two reserved words, the snapshot length, and a link-layer word whose low 16 bits are the `LINKTYPE_` value.
Each packet then has a 16-byte header of time stamp seconds, microseconds or nanoseconds, captured length and original length, followed by the captured bytes.
All header fields are in the byte order of the host that wrote the file, and the reader learns the order from the magic number: `0xa1b2c3d4` read as `0xa1b2c3d4` means same order and `0xd4c3b2a1` means swap.
The magic `0xa1b23c4d` (read as `0x4d3cb2a1` on a host of the opposite order) marks the same format with nanosecond time stamps, which is why, with `--nano`, "the time stamps are written with nanosecond resolution, and the file is written with a different magic number" and why "not all programs that read pcap savefiles will be able to read those captures" (tcpdump(1)).
The man page also says to read savefiles through libpcap and not by hand, "if, in the future, a new file format is supported by libpcap, applications ... using libpcap ... will be able to read the new format".
The lab's `pcapinfo.sh` does it by hand anyway, with `od` and shell arithmetic, to make the layout concrete: it refuses a pcapng file (whose first four bytes are `0a 0d 0d 0a`) with status 2 and a file cut in the middle of a packet with status 3.

pcapng is a different, block-based format.
`tshark` writes it by default and `dumpcap` does too ("-F" selects pcap), while `tcpdump -w` writes the classic format, and `tcpdump -r` and the Wireshark tools read both (tshark(1); dumpcap(1); tcpdump(1)).
pcapng can embed decryption secrets in a Decryption Secrets Block, which `editcap --inject-secrets tls,keys.txt in.pcap out-dsb.pcapng` creates (Wireshark TLS wiki page).

### Rotation, privilege drop, signals, and the exit report

Rotation is where units differ.
`tcpdump -C n` rotates after `n` million bytes (1,000,000, "not 1,048,576 bytes") and accepts `k`, `m`, `g` suffixes that mean 1,024-based units; `-G n` rotates every `n` seconds and wants a `strftime(3)` pattern in the `-w` name because "whenever a generated filename is not unique, tcpdump will overwrite the preexisting data"; `-W n` bounds the number of files, making `-C` a ring buffer; `-z cmd` runs `cmd file` on each closed file at the lowest priority (tcpdump(1)).
`tshark -b filesize:n` and `dumpcap -b filesize:n` count kB, `-b duration:n` and `-b interval:n` switch by time, `-b files:n` makes the ring and must stay under 100000, and `-b printname:stdout` prints each closed file's name for a pipeline (tshark(1); dumpcap(1)).

`-Z user` drops root after the capture device or input savefile is open and before any output savefile is opened; tcpdump's `droproot` calls `getpwnam`, then `initgroups`, `setgid`, `setuid`, or `capng_change_id` when built with libcap-ng, and refuses a `chroot` without a user ("Chroot without dropping root is insecure") (tcpdump-4.99 tcpdump.c, `droproot`).
Because output files are opened after the drop, a rotating capture fails with a permission error if the dropped user cannot write the output directory, and a distribution may compile `-Z` in by default (tcpdump(1): "This behavior can also be enabled by default at compile time").

On exit tcpdump reports three counters: "packets captured" (received and processed by tcpdump), "packets received by filter" (meaning depends on the OS), and "packets dropped by kernel" (lack of buffer space, and 0 if the OS does not report it).
`SIGINT` and `SIGTERM` end the capture cleanly, `SIGINFO` (BSD, macOS) or `SIGUSR1` prints the counters and continues, and `SIGUSR2` flushes a `-w` buffer (tcpdump(1); tcpdump-4.99 tcpdump.c defines `SIGNAL_REQ_INFO` as `SIGINFO` or else `SIGUSR1`, and `SIGNAL_FLUSH_PCAP` as `SIGUSR2`).
`pcap_stats(3PCAP)` states the portability limits behind those numbers: `ps_recv` "might count packets whether they passed any filter ... or it might count only packets that pass the filter", `ps_drop` is zero where unavailable, and `ps_ifdrop` of zero "should not be treated as an indication that the interface did not drop any packets".

### Output format, time stamps, checksums, offload

A tcpdump TCP line is `src > dst: Flags [tcpflags], seq data-seqno, ack ackno, win window, options [opts], length len`.
`S` is SYN, `F` FIN, `P` PSH, `R` RST, `U` URG, `W` CWR, `E` ECE, `e` AE and `.` ACK, and the first segment of a conversation prints its absolute sequence number while later ones print offsets from it, "interpreted as relative byte positions", until `-S` restores absolute values (tcpdump(1)).
The lab shows it: the SYN prints `seq 1000`, the later segment `seq 1:19`.
`-v` adds TTL, identification, fragment fields and "additional packet integrity checks such as verifying the IP and ICMP header checksum", and for TCP and UDP prints `cksum 0xe8ba (correct)` or `cksum 0x0000 (incorrect -> 0xc1f4)`, which `-K` disables.
`-e` prints the link-level header and is the only way to see an 802.1Q tag in the default decoder (the lab's tagged frame prints as an ordinary `IP` line without `-e`).

Time stamps are applied by the kernel, "no attempt is made to account for the time lag between when the network interface finished receiving the packet ... and when the kernel applied a time stamp", and the default `hh:mm:ss.frac` form is local time (tcpdump(1)); the lab prints the same frame as `17:13:20` under `TZ=EST5` and `22:13:20` under `TZ=UTC0`.
`-tt` prints epoch seconds, `-ttt` the delta from the previous line, `-tttt` adds the date, and `-ttttt` the delta from the first line.
pcap-tstamp(7) lists why even the kernel's time is approximate: interrupt latency, timer resolution, clock adjustment, unsynchronized cores, and leap seconds, and "packets time-stamped by different cores might be time-stamped in one order and added to the queue ... in another order, so time stamps might not be monotonically increasing".
`-j` selects a time stamp type (`host`, `host_lowprec`, `host_hiprec`, `host_hiprec_unsynced`, `adapter`, `adapter_unsynced`), and `-J` lists the ones an interface supports.

Offloads change what the tap sees.
With transmit checksum offload "Wireshark captures packets before they are sent to the network adapter", so outbound checksums look wrong; with segmentation offload, where the page's example is a card that reassembles traffic on receive, "packets that are larger than expected, such as a 2900-byte packet on a network with a 1500-byte MTU" appear (Wireshark Offloading page, "Segmentation Offload"), and a sender using TSO hands the tap the same oversized segments before the NIC splits them; tcpdump labels a total length of zero from a presumed TSO send as `[was 0, presumed TSO]` (tcpdump(1)).
The lab builds the transmit-offload case on purpose: frame 10 carries a TCP checksum of zero and `-v` flags it, which is exactly what a real offloaded outbound packet looks like at the tap.

### tshark, dumpcap, editcap, capinfos

`tshark` is `libwireshark` (the dissector engine) plus a capture front end.
For live captures `tshark` can only write the formats `dumpcap(1)` writes (pcapng or pcap), and with privilege separation the capture runs in `dumpcap` as root (or with file capabilities) while "the vast majority of Wireshark's code is run as a normal user" (tshark(1); Wireshark capture privileges page).
Two filter languages meet in one command line.
`-f` is a capture filter in pcap-filter(7) syntax and runs in the kernel; `-Y` is a display filter in Wireshark syntax and runs after dissection; "capture filters are much more efficient than display filters, and it may be more difficult for TShark to keep up with a busy network if a display filter is specified for a live capture" (tshark(1)).
Handing a capture-filter expression to `-Y` is an error, and `tshark` says so ("`port` was unexpected in this context" and a note that it "looks like a valid capture filter; maybe you mixed them up?" were printed by Wireshark 4.6.10 in the lab).
`tshark -Y ... -w` with a live capture is unsupported ("display filters are currently not supported when capturing and saving the captured packets"), but reading a file, filtering and writing works, and the lab converts the six packets of `tcp.port == 80` to a classic pcap with `-F pcap`.

`-2` runs two passes so that forward-looking fields such as "response in frame #" can be filled in, buffering output until the first pass ends; it needs to seek backwards and so "cannot be used with live captures or when reading from a pipe or FIFO", and the lab proves the refusal ("The standard input cannot be opened for random access").
`-R` is a first-pass filter that only makes sense with `-2`; use `-Y` for ordinary single-pass filtering.
`-T fields` with repeated `-e field` is the scripting interface: `-E header=y`, `-E separator=,`, `-E occurrence=f|l|a`, `-E aggregator=`, `-E quote=d|s|n` and `-E escape=y|n` control the layout, and tab is the default separator (tshark(1)).
`-T json`, `-T ek`, `-T pdml` and `-T psml` carry whole decoded trees, `-j` and `-J` prune them, and `-x` adds hex.
`-z` is the statistics engine: `conv,tcp`, `endpoints,ip`, `io,stat,interval`, `follow,tcp,ascii,N` (which prefixes each chunk with its length in bytes), `http,tree`, `dns,tree`, `expert`, and `proto,colinfo,filter,field`, and `-q` suppresses per-packet output so only the statistics print.
`--export-objects http,dir` writes the files carried in HTTP (and other protocols) into a directory without overwriting duplicates.
`-d tcp.port==8888,http` is "Decode As", `-n` turns name resolution off, and `-N` selects types with a default of `-N dmN`, where `N` has "no effect without `n` also enabled", so by default no reverse DNS happens but MAC vendor names do; "in tshark single-pass mode, external resolution ... is performed synchronously" and "for live captures ... this makes it more difficult for dissection to keep up with a busy network, possibly leading to dropped packets".
Use `-n` in every scripted command so output does not depend on DNS or `/etc/services`.
`-t ad|a|e|r|d|dd|u|ud` and `-u` pick the time format, and a time format with a time zone is local unless you pick the `u` forms.

`dumpcap` is capture only: `-D`, `-i`, `-f`, `-s`, `-B` (MiB, default 2 MiB, which "the system or interface ... might silently limit ... to a lower value or raise ... to a higher value"), `-b`, `-a`, `-w`, `-F pcap`, and `-d` to dump the compiled filter (dumpcap(1)).
`editcap` edits a savefile: `-c` and `-i` split by packet count or seconds, `-A` and `-B` cut a time range, `-s` truncates to a snapshot length, `-C` chops bytes, `-D` drops duplicates, and `--inject-secrets` embeds a key log (editcap(1); Wireshark TLS wiki page).
`capinfos` reports file facts (the lab-built file: 10 packets, 775 bytes, duration 1.000000 second, microsecond precision, link type Ethernet), and `-T` with `-c -u -a -e` gives a one-line table.

### TLS and what a capture can and cannot show

A capture of TLS shows the handshake and encrypted records; decryption needs secrets.
The universal route is a key log file written by the client library when `SSLKEYLOGFILE` is set (Firefox, Chrome, curl, and "applications using OpenSSL 3.4 and later"), pointed at by the TLS preference `tls.keylog_file`, which `tshark` takes as `-o tls.keylog_file:path` (Wireshark TLS wiki page; tshark(1) `-o`).
An RSA private key works only when the session did not use (EC)DHE, the version is SSLv3 or (D)TLS 1.0 through 1.2, the key matches the server certificate, and the session was not resumed, so it never works for TLS 1.3, and the key log file "works in all cases".
Embed the secrets in a pcapng file with `editcap --inject-secrets tls,keys.txt in.pcap out-dsb.pcapng` so the capture is self-contained, and treat the result as sensitive as the traffic itself.
For producing and reading the handshake from the other side, see [[openssl-s_client-and-TLS-Debugging]].

## Numbers and limits

| Quantity | Value | Source and date |
|---|---|---|
| Default snapshot length | 262144 bytes (`-s 0` means the same) | tcpdump(1) man page 5.0.0-PRE-GIT as of 2026-11; the lab's tcpdump 4.99.7 prints `snapshot length 262144` |
| pcap file header, record header | 24 bytes, 16 bytes; version 2.4 | pcap-savefile(5), as of 2026-11; the lab's `pcapinfo.sh` decodes them |
| Magic numbers | `0xa1b2c3d4` microseconds, `0xa1b23c4d` nanoseconds; byte-swapped when the writer's order differs | pcap-savefile(5) |
| Lab savefile | 10 frames, 775 bytes, 591 bytes of frame data, header snaplen 262144 | produced by the lab (`mkpcap.sh`, `pcapinfo.sh`) |
| Lab savefile at snaplen 40 | 10 frames, `caplen_total=400`, `len_total=591` | produced by the lab |
| Linux default capture ring | 2 MiB, `TPACKET_V3`, block size starts at one page and doubles to fit a frame | libpcap-1.10 pcap-linux.c (`setup_mmapped`, `create_ring`), as of 2026-11 |
| BSD and macOS default BPF buffer | 524288 bytes (32768 on AIX) | libpcap-1.10 pcap-bpf.c (`DEFAULT_BUFSIZE`), as of 2026-11 |
| tcpdump packet buffer timeout | 1000 ms, or 100 ms when printing to a terminal or with `-l` | tcpdump-4.99 tcpdump.c (`timeout`, `main`), as of 2026-11 |
| `-B` unit | tcpdump: KiB; tshark and dumpcap: MiB, default 2 MiB | tcpdump(1); tshark(1); dumpcap(1) |
| `-C` unit and `-b filesize` unit | tcpdump: 1,000,000 bytes by default (suffixes `k`/`m`/`g` are 1,024-based); tshark, dumpcap: kB; tshark `-b files` below 100000; file size at most 2 TB | tcpdump(1); tshark(1) |
| Kernel BPF speedups, historical | evaluator up to 20x over the stack design; whole path 10 to 150x over NIT and 1.5 to 20x over CSPF | McCanne and Jacobson, USENIX Winter 1993 (1993 hardware) |
| Largest ring block, old example | `PAGE_SIZE << MAX_PAGE_ORDER`: 4 MiB (2.4/i386, order 10) or 8 MiB (2.6/i386, order 11) | packet_mmap documentation |
| Filter results on the lab file | `tcp` 6, `tcp port 80` 5, `vlan and tcp port 80` 1, `ip` 7, `tcp[13] & 2 != 0` 3, `ip6 and tcp` 1, `tcp[tcpflags] & (tcp-syn\|tcp-ack) == tcp-syn` 2 | produced by the lab |
| Same filters on the snaplen-40 file | `tcp` 6, `tcp port 80` 4, `tcp[13] & 2 != 0` 0 | produced by the lab |
| Display filter on the lab file | `tcp.flags.syn == 1 && tcp.flags.ack == 0` selects frames 2, 8, 9, 10 where the capture filter selects 2 and 10 | produced by the lab (Wireshark 4.6.10) |
| libpcap and tcpdump fixes since 4.9.3 | the public CVE list shows a large batch of tcpdump printer bugs fixed in 4.9.3, CVE-2023-1801 fixed in 4.99.4, libpcap filter-engine fixes in 1.10.7 | tcpdump.org public CVE list, as of 2026-11 |

## Portability

Both tables are about this note's subject: the shell that quotes the expression, and the tools that read it.
Cells marked "lab" are assertions in the lab's `.bats` files; "verified here" means the lab's code was run on this macOS host under that shell outside the matrix; "measured in the shell matrix" means the same command was run under that shell in the Debian or Alpine matrix image (as of 2026-11).

| Shell | Unmatched `tcp[13]` word | `mkpcap.sh` and `pcapinfo.sh` |
|---|---|---|
| POSIX sh | left unchanged: "if the pattern does not match any existing filenames or pathnames, the pattern string shall be left unchanged" (POSIX.1-2024 XCU 2.14.3) | uses only `printf`, `cut`, `od`, parameter expansion (XCU 2.6.2) and `$((...))` (XCU 2.6.4); lab |
| macOS bash 3.2 (`/bin/sh`) | literal `tcp[13]`; verified here | byte-identical output; verified here |
| current bash (5.x) | literal; verified here (bash 5 from Homebrew) | byte-identical; verified here |
| zsh native | error `no matches found: tcp[13]`, status 1, command not run; verified here; lab | byte-identical; verified here |
| zsh `--emulate sh` | literal; verified here with `zsh --emulate sh -c` | same as native zsh script run; lab |
| dash | literal; verified here | byte-identical; verified here |
| ksh93 (macOS ksh93u+ 2012) | literal; verified here | byte-identical; verified here |
| mksh | literal, status 0; measured in the shell matrix (Debian and Alpine); lab | `mkpcap.sh` output has the same SHA-1 as on the macOS host; measured in the shell matrix |
| yash | literal, status 0; measured in the shell matrix (Alpine); lab | same SHA-1 as on the macOS host; measured in the shell matrix (Alpine) |
| posh | literal, status 0; measured in the shell matrix (Debian); lab | same SHA-1 as on the macOS host; measured in the shell matrix (Debian) |
| BusyBox ash | literal, status 0; measured in the shell matrix (Debian and Alpine); lab | same SHA-1 as on the macOS host; measured in the shell matrix |

| Tool or build | Behavior | Source |
|---|---|---|
| tcpdump 4.99.7, libpcap 1.11.1 (Homebrew, macOS) | `--count` prints `10 packets` for the lab file; `--lengths` is rejected with status 1; `-r file -d expr` works without privileges | lab, measured as of 2026-11 |
| Apple tcpdump 4.99.1 (Apple version 161), libpcap 1.10.1 (`/usr/sbin/tcpdump`) | `--count` prints `0 packets` for the same 10-packet file; `--lengths` is rejected; reading, filtering, `-v`, `-K` and the ten printed lines matched 4.99.7 | run by hand as of 2026-11; the lab asserts the `--count` and `--lengths` results whenever the first `tcpdump` on `PATH` is this build |
| Linux tcpdump | Both prebuilt matrix images lack `tcpdump` and `tshark`, so the lab asserts their absence and exercises the shell-built capture and decoder. | lab, measured as of 2026-12-04 |
| `tshark` 4.6.10 | `-Y` rejects capture-filter syntax; `-2` refuses standard input; `-G fields` lists the field names the note uses | lab, measured as of 2026-11 |
| `tshark` 5.0.0 (Homebrew, macOS) | `tsfields.sh` selects warning-level logging to suppress the informational JSON dictionary notice on stderr while keeping filter and file errors. | lab, measured as of 2026-12-04 |
| GNU, BSD, BusyBox and uutils `od`, `cut`, `tr`, `wc` | the lab uses `od -An -v -tu1`, `od -An -v -tx1 -N 24`, `cut -c`, `tr -d`, `wc -c` and `wc -l`; POSIX defines `od` with `-v`, `-A n`, `-N` and `-t`; the other implementations are not run here | POSIX.1-2024 `od`; lab |

The lab requires both capture tools on the host.
On a matrix image that lacks them, the tool-specific tests assert the absence and verify that `pcapfilter.sh` exits 1 and `tsfields.sh` exits 127.

## Worked example

The lab is [lab](../labs/11-tcpdump-and-tshark/).
It needs no privileges and no live traffic: `mkpcap.sh` assembles a ten-frame classic pcap with shell arithmetic and `printf`, then `tcpdump` and `tshark` read it offline.
The ten frames are an ARP request, an IPv4 SYN, SYN-ACK, ACK, and a PSH-ACK carrying `GET / HTTP/1.0`, a DNS query, an ICMP echo, an IPv6 SYN, an 802.1Q-tagged IPv4 SYN, and an IPv4 SYN to port 8080 whose TCP checksum is zero.

This is a simplified excerpt of `mkpcap.sh`: the checksum and the byte writer, the two pieces that keep the file honest (the full file also holds the frame builders).

```sh
# csum HEX: the 16-bit ones-complement Internet checksum (RFC 1071) of a hex string.
csum() {
  _cs=$1
  _sum=0
  case $((${#_cs} % 4)) in 0) ;; *) _cs=${_cs}00 ;; esac
  while [ -n "$_cs" ]; do
    _rest=${_cs#????}
    _w=${_cs%"$_rest"}
    _sum=$((_sum + 0x$_w))
    _cs=$_rest
  done
  while [ "$_sum" -gt 65535 ]; do
    _sum=$(((_sum & 65535) + (_sum >> 16)))
  done
  be16 "$((65535 - _sum))"
}

# hex2bin HEX: write the bytes a hex string names, with printf octal escapes.
hex2bin() {
  _hb=$1
  _fmt=
  while [ -n "$_hb" ]; do
    _rest=${_hb#??}
    _n=$((0x${_hb%"$_rest"}))
    _fmt="$_fmt\\$((_n / 64))$((_n / 8 % 8))$((_n % 8))"
    _hb=$_rest
  done
  # shellcheck disable=SC2059 # the format holds only octal escapes built above
  printf "$_fmt"
}
```

`pcapfilter.sh` is the lab file verbatim.
It is the pattern the note recommends: one quoted expression, `--` before it, and a tcpdump failure that is a failure of the script, never a silent zero.

```sh
#!/bin/sh
# pcapfilter.sh FILE EXPR
# Print how many packets of the savefile FILE the pcap filter expression EXPR selects, by reading
# it with tcpdump. EXPR is one argument, passed after "--" the way tcpdump(1) recommends, so the
# shell never sees its brackets, ampersands or parentheses a second time. A tcpdump failure is a
# failure of this script, never a count of zero.
set -eu

file=${1:?usage: pcapfilter.sh FILE EXPR}
expr=${2:?usage: pcapfilter.sh FILE EXPR}

out=$(tcpdump -n -r "$file" -- "$expr" 2>/dev/null) || {
  echo "pcapfilter: tcpdump rejected the filter or the file: $expr" >&2
  exit 1
}
if [ -z "$out" ]; then
  echo 0
else
  printf '%s\n' "$out" | wc -l | tr -d ' '
fi
```

`tsfields.sh` is also the lab file verbatim.
Its `for` loop rewrites the field list into `-e` pairs without arrays, which is the portable way to build an argument vector.

```sh
#!/bin/sh
# tsfields.sh FILE DISPLAY_FILTER FIELD...
# Print the named tshark fields, tab separated, for every packet of FILE that DISPLAY_FILTER
# selects. Name resolution is off (-n) so the output does not depend on DNS or /etc/services, and
# --log-level warning suppresses informational startup messages (such as TShark 5.0's missing JSON
# dictionary notice) while keeping filter and file errors on stderr.
set -eu

file=${1:?usage: tsfields.sh FILE DISPLAY_FILTER FIELD...}
filter=${2:?usage: tsfields.sh FILE DISPLAY_FILTER FIELD...}
shift 2
[ "$#" -gt 0 ] || {
  echo "tsfields: give at least one field" >&2
  exit 1
}

# turn "f1 f2" into "-e f1 -e f2": each pass drops the oldest word and appends its -e form
for field in "$@"; do
  set -- "$@" -e "$field"
  shift
done
exec tshark --log-level warning -n -r "$file" -Y "$filter" -T fields "$@"
```

Build the file and decode it by hand (the output the lab's `pcapfile.bats` asserts, with `TZ=UTC0` for the later commands):

```sh
sh mkpcap.sh t.pcap
sh pcapinfo.sh t.pcap
```

```text
magic=d4c3b2a1 order=little resolution=micro version=2.4 snaplen=262144 linktype=1
1 ts=1700000000.000000 caplen=42 len=42 ethertype=0806
2 ts=1700000000.001000 caplen=58 len=58 ethertype=0800
3 ts=1700000000.002500 caplen=58 len=58 ethertype=0800
4 ts=1700000000.003000 caplen=54 len=54 ethertype=0800
5 ts=1700000000.050000 caplen=72 len=72 ethertype=0800
6 ts=1700000000.120000 caplen=71 len=71 ethertype=0800
7 ts=1700000000.130000 caplen=46 len=46 ethertype=0800
8 ts=1700000000.140000 caplen=74 len=74 ethertype=86dd
9 ts=1700000000.150000 caplen=62 len=62 ethertype=8100
10 ts=1700000001.000000 caplen=54 len=54 ethertype=0800
packets=10 caplen_total=591 len_total=591
```

Read it with tcpdump.
The lab's `tcpdump.bats` asserts that each of the ten lines begins as shown; the tails (window, options, length) vary by tcpdump version, so they are elided with `...`:

```sh
TZ=UTC0 tcpdump -n -r t.pcap
```

```text
22:13:20.000000 ARP, Request who-has 10.0.0.2 tell 10.0.0.1, length 28
22:13:20.001000 IP 10.0.0.1.40000 > 10.0.0.2.80: Flags [S], seq 1000, ...
22:13:20.002500 IP 10.0.0.2.80 > 10.0.0.1.40000: Flags [S.], seq 5000, ack 1001, ...
22:13:20.003000 IP 10.0.0.1.40000 > 10.0.0.2.80: Flags [.], ack 1, ...
22:13:20.050000 IP 10.0.0.1.40000 > 10.0.0.2.80: Flags [P.], seq 1:19, ack 1, ...
22:13:20.120000 IP 10.0.0.1.53000 > 10.0.0.53.53: 4660+ A? example.com. (29)
22:13:20.130000 IP 10.0.0.1 > 10.0.0.2: ICMP echo request, id 1, seq 1, length 12
22:13:20.140000 IP6 2001:db8::1.40001 > 2001:db8::2.80: Flags [S], seq 7000, ...
22:13:20.150000 IP 10.0.0.1.40000 > 10.0.0.2.80: Flags [S], seq 1000, ...
22:13:21.000000 IP 10.0.0.1.40002 > 10.0.0.2.8080: Flags [S], seq 9000, ...
```

Notice that the tagged frame (the ninth line) is indistinguishable from the first SYN without `-e`.
Ask the capture-filter language questions and compare them with the display-filter answer:

```sh
for f in 'tcp' 'tcp port 80' 'vlan and tcp port 80' 'tcp[13] & 2 != 0' 'ip6 and tcp' \
  'tcp[tcpflags] & (tcp-syn|tcp-ack) == tcp-syn' 'icmp or udp and port 80'; do
  printf '%s -> %s\n' "$f" "$(sh pcapfilter.sh t.pcap "$f")"
done
sh tsfields.sh t.pcap 'tcp.flags.syn == 1 && tcp.flags.ack == 0' frame.number tcp.dstport
```

```text
tcp -> 6
tcp port 80 -> 5
vlan and tcp port 80 -> 1
tcp[13] & 2 != 0 -> 3
ip6 and tcp -> 1
tcp[tcpflags] & (tcp-syn|tcp-ack) == tcp-syn -> 2
icmp or udp and port 80 -> 0
2	80
8	80
9	80
10	8080
```

The two SYN questions disagree because they are different questions: the pure-SYN capture filter reads IPv4 header offsets and misses frames 8 (IPv6) and 9 (tagged), while the display filter reads dissected fields.
Frame 10 is the offload case: `-v` prints `cksum 0x0000 (incorrect -> 0xc1f4)` for it, and `-K` silences that.
Cut the file to 40 bytes and the filters lose their data:

```sh
sh mkpcap.sh s40.pcap 40
sh pcapfilter.sh s40.pcap 'tcp[13] & 2 != 0'
```

```text
0
```

The expected counts are a property of the filter being run on the stored 40 bytes: `tcp` still gives 6 (the protocol byte is inside the snapshot), `tcp port 80` gives 4, and the flag test gives 0 because TCP byte 13 is at file offset 47.

Last, the compiled program and what an unquoted expression does to your shell:

```sh
tcpdump -n -r t.pcap -d 'tcp port 80'      # the 20-instruction program shown earlier
mkdir empty && cd empty
printf '%s\n' tcp[13]                      # an unmatched bracket word
```

In every shell but native zsh the last command prints `tcp[13]`; native zsh prints `zsh:1: no matches found: tcp[13]` and runs nothing, and the lab asserts that split with `lab_shell_family`.

## Pitfalls

> [!warning] The shell eats the expression
> Trigger: `tcpdump -i eth0 tcp[13] & 2 != 0` or `tcpdump port 80 and (host a or host b)`.
> Symptom: the `&` backgrounds the command, `(` is a syntax error, the bracket word is globbed into a file name when one matches (the lab creates `tcp1` and `tcp[13]` becomes `tcp1`), or native zsh stops with `no matches found`.
> Fix: pass the expression as one single-quoted argument after `--`, the form tcpdump(1) calls best practice because it "works with all expressions, all implementations of `getopt_long(3)` and regardless of whether the `POSIXLY_CORRECT` environment variable is set".
> POSIX.1-2024 XCU 2.14.3 is why: a word with an unquoted `[` is a pattern, and if it matches a file it is replaced by the file name.

> [!warning] The offsets only read what they were written for
> Trigger: `tcp[13] & 2 != 0` or `tcp[tcpflags] & tcp-syn != 0` as a "SYN filter" on a dual-stack or VLAN-trunk link.
> Symptom: IPv6 SYNs and tagged SYNs are missing (the lab: 3 matches where `ip6 and tcp` finds another and `vlan and tcp` a fourth).
> Cause: the accessors "do not match IPv6 packets", and the whole program assumes untagged Ethernet until a `vlan` keyword shifts the offsets by four bytes per tag.
> Fix: write the branches you mean (`tcp[tcpflags] & tcp-syn != 0 or (ip6 and ip6[6] == 6 and ip6[53] & 2 != 0)`), or capture wide with a cheap filter and use a `tshark` display filter on the savefile.

> [!warning] Equal precedence for `and` and `or`
> Trigger: `icmp or udp and port 80`.
> Symptom: it means `(icmp or udp) and port 80` and matches nothing in the lab, where `icmp or (udp and port 80)` matches the ICMP echo.
> Fix: parenthesize every mixed expression, and quote the parentheses.

> [!warning] A clean exit is not a complete capture
> Trigger: a busy link, a small buffer, a slow consumer (name resolution, terminal output, `-v`), or a large `-s`.
> Symptom: the final report shows `dropped by kernel` greater than zero, or shows zero because the OS does not report it (`ps_drop` is zero where unavailable, and `ps_ifdrop` of zero proves nothing).
> Fix: `-n`, a narrower filter, a smaller `-s` when payload is not needed, `-w` instead of printing, a larger buffer (`-B` is KiB in tcpdump and MiB in `tshark` and `dumpcap`, and "the system ... might silently limit" it), and a shorter pipeline.
> tcpdump(1) adds that `-v` with `-w` reports the capture count once a second and that on Solaris and FreeBSD this "can cause loss of captured packets on their way from the kernel to tcpdump".

> [!warning] Killing a `-w` capture loses the tail
> Trigger: `tcpdump -w out.pcap ... &` followed by `kill -9 "$!"`, or reading `out.pcap` while the capture still runs.
> Symptom: a truncated or empty savefile, because `-w` output "will be buffered if written to a file or pipe".
> Fix: end it with `SIGINT` or `SIGTERM` and `wait` for it, use `-U` when a reader must see packets promptly, wait for the `listening on` line before generating the traffic you want to see, and read `-w -` into `-r -` only with `-U`.

> [!warning] Offload makes good packets look bad
> Trigger: capturing on the sending host with transmit checksum or segmentation offload on.
> Symptom: `cksum ... (incorrect ...)` on every outbound TCP segment, or a 2900-byte frame on a 1500-byte MTU.
> Fix: `-K` for the checksum check, `ethtool --show-offload` and `ethtool --offload dev rx off tx off` for a diagnostic window on Linux (Wireshark Offloading page), or capture on the receiving side or a tap.

> [!warning] Time stamps are local, approximate, and not always ordered
> Trigger: comparing `tcpdump -tttt` output from hosts in different zones, or subtracting stamps from a multi-core capture.
> Symptom: the same frame shows `17:13:20` and `22:13:20`, packets appear out of order, or a trace across a daylight saving change is skewed (tcpdump(1) BUGS: "the time change is ignored").
> Fix: print `-tt` (epoch) or set `TZ=UTC0`, sort by time stamp when order matters, and for sub-microsecond questions use a hardware time stamp type with `-j`.

> [!warning] Units differ between the tools that look alike
> Trigger: copying `-C 100` from a tcpdump command to a `tshark -b filesize:100` command, or `-B 4096` from tcpdump to `dumpcap`.
> Symptom: files of 100 million bytes versus 100 kB, a 4 MiB buffer versus a 4 GiB request.
> Fix: tcpdump `-C` is millions of bytes and `-B` is KiB; `tshark` and `dumpcap` `-b filesize` is kB and `-B` is MiB (tcpdump(1); tshark(1); dumpcap(1)).

> [!warning] A truncated savefile cannot be filtered like a live capture
> Trigger: capturing with `-s 96` and later filtering the savefile on TCP flags or payload.
> Symptom: `tcp[13] & 2 != 0` returns 0 on a file full of SYNs (the lab: 0 on the 40-byte file, 3 on the full one).
> Fix: decide the snapshot length for the questions you will ask later; keep full packets for the first hour and truncate with `editcap -s` after.

> [!warning] Name resolution stalls or drops the capture
> Trigger: printing live with names on.
> Symptom: output lags, drops rise, or the process hangs on a slow resolver ("usually it hangs forever translating non-local Internet numbers" is the reason for `-f`).
> Fix: `-n` always on a live capture, and in `tshark` leave `n` out of `-N` or pass `-n`, because external resolution is synchronous in single-pass mode.

> [!warning] Version drift in flags
> Trigger: a script written against the development man page.
> Symptom: tcpdump 4.99.7 prints ``unrecognized option `--lengths'`` and its usage text for `--lengths` (asserted by the lab; Apple's 4.99.1 rejects it too, hand-run), and `--skip` and `--print-sampling` are rejected the same way by 4.99.7 (hand-run, not lab-asserted), although all three are documented in the 5.0.0-PRE-GIT man page; Apple's 4.99.1 `--count` prints `0 packets` on a ten-packet file (run by hand; the lab asserts it when it runs against that build).
> Fix: feature-detect with the real command and a fixture file, as the lab does, and pin versions in images.

> [!warning] Hand-run on this host, not asserted in the lab
> Apple's `/usr/sbin/tcpdump -d 'tcp port 80'` with no `-r` and no privilege failed here with `ioctl(SIOCIFCREATE): Operation not permitted`, because that build tries to open a capture device even to dump a program, while `-r file -d expr` worked on both builds.
> This was run by hand and reproduced twice more, the last time on 2026-11-29 (Apple tcpdump 4.99.1, Apple version 161, as of 2026-11), but it is not a lab assertion, and it is claimed only for this host and this build.

## Security and robustness

- Capture is a privilege: `CAP_NET_RAW` for the socket and `CAP_NET_ADMIN` as well for promiscuous mode and some operations in the Wireshark setup instructions, read access to `/dev/bpf*` on BSD and macOS, and in containers "the container needs the same `NET_RAW` and `NET_ADMIN` capabilities" (Wireshark capture privileges page).
  Grant it to a narrow binary, not to a user: `setcap cap_net_raw,cap_net_admin+eip` on `dumpcap` and a `wireshark` group on that binary is the documented route, and setuid root `dumpcap` is the fallback where file capabilities are unavailable.
- Drop privileges as early as the job allows: `-Z user` after the device is open (`droproot` refuses a `chroot` without a user), and run the decoder (`tcpdump -r`, `tshark -r`) as an unprivileged user on a copy of the file, which needs no capture privilege at all ("reading a saved packet file doesn't require special privileges", tcpdump(1)).
- Treat every savefile as hostile input.
  The tcpdump.org public list records a large batch of printer bugs fixed in 4.9.3 (many of them out-of-bounds reads, named `oobr` in the list's file column), CVE-2023-1801 (an out-of-bounds write in the SMB decoder, `smb_fdata1()`, in 4.99.3, fixed in 4.99.4), CVE-2018-14879 (a buffer overflow in the command-line parser at `get_next_file()` before 4.9.3, the `-V` file-list reader), and CVE-2024-2397 (an infinite loop in the PPP printer, present only in the git master branch from 2023-06-05 to 2024-03-21 and in no release), and libpcap fixes through 1.10.7 for its filter-evaluation code (the same list, as of 2026-11).
  Decode untrusted captures in a throwaway container or VM with no network, with a CPU and memory limit, and keep tcpdump and libpcap current.
- Captures contain secrets: credentials in cleartext protocols, session cookies, DNS names, and with `-A` or `-X` they scroll onto a terminal and into scrollback.
  Restrict file modes, keep captures off shared disks, delete on a schedule, and log who captured what and why; capturing other people's traffic needs authorization, and an incident-response capture is still a data-protection event.
- A TLS key log file is a master key: "it allows decryption of all your TLS traffic", which is why the Wireshark page recommends setting `SSLKEYLOGFILE` in a launcher script and not globally.
  Keep it mode `0600`, outside backups, and short-lived, and embed secrets in a pcapng only for the capture they belong to.
- `-E spi@ipaddr algo:secret` puts an ESP key on the command line and "you make it visible to others, via ps(1) and other occasions", and tcpdump(1) says to use it only for debugging; `-M secret` for TCP-MD5 digests has the same exposure, so prefer the file form (`-E file`) where it exists.
- A `-z postrotate-command` is run once per closed file with the file name as its last argument: write it as a script that quotes `"$1"`, never as an inline command line that splices the name into a shell string.
- A capture that must not miss packets needs verification, not hope: record the exit report, compare `dropped by kernel`, compare against a second vantage point if the stakes justify it, and rotate with `-C`/`-W` or `-b files` so a full disk does not end the capture.
- Wrapper scripts should fail closed: the lab's `pcapfilter.sh` returns status 1 for a rejected filter, so a typo in a monitoring expression cannot be read as "zero matches".

## The principal's view

The decision is rarely `tcpdump` versus `tshark`; it is whether packets are the right evidence and where to take them from.
A packet capture answers "what crossed this interface and when" with ground truth the application cannot argue with, and it answers nothing about intent inside an encrypted payload, nothing about what the application did with the bytes, and nothing about flows that happened last week unless you were already capturing.

Use a capture when the question is about the wire: a handshake that stalls, a retransmission pattern, an MTU or fragmentation black hole, a DNS exchange, a middlebox that rewrites headers, or "did it leave this host at all".
Use socket and kernel state first when the question is about the host (`ss -ti` for per-connection TCP state, see [[ip-and-ss]]), application logs when the question is about semantics, and flow records when you need history rather than a window.
A byte-level capture is the expensive tool, so reach for it after the cheap ones have narrowed the question.

When you do capture, split the job in two.
Capture with the least that can answer the question: a kernel filter, `-n`, a snapshot length chosen for the later analysis, `-w`, a rotating ring, and an owner for the file.
Analyze offline with the richer tool, `tshark -T fields` into tab-separated text for the rest of the shell toolbox, `-z conv,tcp` and `-z io,stat` for shape, `-z follow` for one stream, and `-2` when you need the forward-looking fields.
The trade-off is explicit: a tight capture filter protects the buffer and the privacy of bystander traffic but bakes your hypothesis into the evidence, while a wide capture preserves options at the cost of drops, disk, and a larger data-protection footprint.
A reasonable default for an investigation is a filter on the endpoints plus a ring of rotated files, with the filter loosened only when the first result shows the hypothesis was wrong.

Move to something else when the constraint changes.
If the host cannot copy and wake up per packet at the rate the link delivers (the batching in `TPACKET_V3` and the buffer size are the knobs, and past them you are in specialized capture or NIC-level territory), capture on a tap or mirror port with dedicated hardware.
If the payload is TLS and you cannot get a key log, move the observation point to where the plaintext exists (the client library's key log, a proxy you operate, or an application trace) instead of fighting the cipher.
If the question is fleet-wide, a packet capture on one host is the wrong unit of work; a single `tcpdump` per host fanned out with [[Fleet-Fan-Out-pssh-and-ansible-ad-hoc]] can still help, but design the retention and access control first.

In code review, the rules are short.
A script that runs `tcpdump` must quote the expression, use `-n`, bound the capture (`-c`, `-G`, `timeout`, or an explicit signal), end it with a signal it can survive, check the drop counter, and treat a nonzero status as failure.
A script that analyzes a savefile must not run as the capture user, and must not assume the file came from a friend.

## Interview questions

> [!question] L5: What is the difference between a capture filter and a display filter, and when do you use each?
>
> > [!success]- Answer
> > A capture filter is a pcap-filter(7) expression that libpcap compiles to BPF and the kernel runs before copying a packet, so rejected packets cost almost nothing.
> > A display filter is a Wireshark expression evaluated by `tshark` after dissection, so it can use any decoded field but runs on every packet that was captured.
> > Use a capture filter to keep the buffer and the disk small and to protect bystander traffic, and a display filter to ask questions of what you kept.
> > `tshark -f` takes the first kind and `-Y` the second, and passing `tcp port 80` to `-Y` is an error.
> >
> > Follow-up: Why can a display filter find IPv6 and 802.1Q SYNs that `tcp[13] & 2 != 0` misses?

> [!question] L5: Why do you run `tcpdump -n`, and what else makes a capture slow?
>
> > [!success]- Answer
> > Without `-n` tcpdump converts addresses and ports to names, and a slow or hung resolver stalls the reader while the kernel buffer fills and drops packets.
> > Printing to a terminal, `-v`, a huge snapshot length, and a pipeline of slow consumers have the same effect.
> > Write to a savefile with `-w`, decode later, and read the `dropped by kernel` count at the end.
> >
> > Follow-up: The counter says 0 but you suspect loss; what does `ps_drop` of zero actually prove?

> [!question] L5: Predict the output: with the lab file, what does `sh pcapfilter.sh t.pcap 'icmp or udp and port 80'` print, and what does `icmp or (udp and port 80)` print?
>
> > [!success]- Answer
> > The first prints `0` and the second prints `1`.
> > `and` and `or` have equal precedence and associate left to right, so the first is `(icmp or udp) and port 80`, and the ICMP echo has no port.
> > The second selects the ICMP echo through the left operand, and the parenthesized `udp and port 80` selects nothing.
> > Always parenthesize mixed expressions, and quote the parentheses so the shell does not parse them.
> >
> > Follow-up: What would `icmp or udp and port 53` select, and why?

> [!question] L5: Debug this script: it prints `0` or a "truncated dump file" error although the traffic was generated.
>
> ```sh
> tcpdump -i eth0 -w /var/tmp/cap.pcap port 443 &
> pid=$!
> curl -s https://example.com >/dev/null
> kill -9 "$pid"
> tcpdump -nr /var/tmp/cap.pcap | wc -l
> ```
>
> > [!success]- Answer
> > Three bugs combine.
> > The capture may not have opened the device when `curl` ran, because nothing waits for the `listening on` line.
> > `-w` output is buffered when it goes to a file, so `kill -9` discards the unflushed tail, and a `SIGKILL` also skips the clean shutdown that writes the final report.
> > The reader then sees a short or empty file, and the pipeline hides a failing `tcpdump`.
> > Fix: start the capture, wait for readiness, run `curl`, send `SIGINT` or `SIGTERM`, `wait "$pid"`, and use `-U` if anything reads the file while the capture runs.
> >
> > Follow-up: How would you make the readiness wait race-free without `sleep`?

> [!question] L6: A capture on a busy link ends with "dropped by kernel" in the thousands, so walk through your diagnosis and fixes.
>
> > [!success]- Answer
> > Drops mean the kernel buffer filled faster than the reader drained it, so the question is what slowed the reader or shrank the buffer.
> > Remove per-packet user-space cost first: `-n`, no terminal output, `-w` with a large write buffer, no `-v`, and no user-space-only filter such as `protochain`.
> > Cut the data volume: a tighter kernel filter and a smaller `-s` if payload is not needed.
> > Grow the buffer with `-B` (KiB in tcpdump) and remember the system may clamp it.
> > Check the interface and driver for their own drops, since `ps_ifdrop` of zero is not proof, and consider offloads and CPU placement of the capture process.
> > If it still drops, the host cannot do per-packet work at that rate, and you capture on a tap or with specialized capture software.
> >
> > Follow-up: Why does the immediate mode setting make drops more likely on Linux?

> [!question] L6: What filter finds every TCP SYN on a dual-stack VLAN trunk, and what are its limits?
>
> > [!success]- Answer
> > A single `tcp[tcpflags]` expression is wrong because the TCP accessors read IPv4 only and assume untagged Ethernet.
> > Write each branch: `tcp[tcpflags] & (tcp-syn|tcp-ack) == tcp-syn` for untagged IPv4, an `ip6 and ip6[6] == 6 and ip6[53] & 2 != 0` branch for IPv6 without extension headers, and a `vlan and ...` copy for tagged frames, remembering each `vlan` shifts later offsets by four bytes.
> > IPv6 extension headers defeat the fixed offset, and `protochain` does not run in the kernel.
> > A better design captures broadly and filters offline with `tshark -Y 'tcp.flags.syn == 1 && tcp.flags.ack == 0'`, which walks real headers.
> >
> > Follow-up: What does the compiled program from `-d` look like for the VLAN case, and how many EtherTypes does it test?

> [!question] L6: Why does a savefile captured with `-s 96` break a filter that worked live?
>
> > [!success]- Answer
> > Live, the kernel runs the BPF program on the full packet and the program's return value truncates what is copied, so the filter sees every byte.
> > In a savefile the filter runs in user space over only the stored bytes, and an access beyond them rejects the packet.
> > The lab shows `tcp[13] & 2 != 0` matching 3 packets on the full file and 0 on the file cut at 40 bytes, while `tcp` (protocol byte inside the snapshot) still matches 6.
> > Pick the snapshot length for the questions you will ask, and keep full packets while you are still deciding.
> >
> > Follow-up: Which parts of a TCP header survive a snapshot of 54 bytes on untagged IPv4 Ethernet?

> [!question] L6: Outbound TCP segments show bad checksums in the capture but the connection works, so explain why and how you would prove it.
>
> > [!success]- Answer
> > The tap sees the packet before the NIC fills in the checksum on a transmit-offloaded send, so the stored checksum is a partial or placeholder value.
> > `tcpdump -v` reports it as incorrect, and `-K` disables the check; Wireshark 4.2 and later recognize partial checksums.
> > Prove it by capturing the same flow on the receiving host or a tap, where the checksum is correct, or by turning offload off for a short window with `ethtool` and seeing the errors vanish.
> > The lab's frame 10 reproduces the symptom with a zero checksum.
> >
> > Follow-up: What similar artifact does segmentation offload produce, and how does tcpdump annotate a zero total length?

> [!question] L7+: Design a rotating capture on a fleet of Linux hosts that is safe, bounded, and auditable.
>
> > [!success]- Answer
> > Give a narrow binary the capability, not a user: `dumpcap` or `tcpdump` with `cap_net_raw,cap_net_admin` in a group, in a unit that sets `-Z` or a non-root user after open, with `-C`/`-W` or `-b filesize -b files` for a bounded ring and a `-z` script that quotes `"$1"`.
> > Pick the filter and snapshot length per question, with the default of endpoints plus `-s` just above the headers you need, and log the expression, the operator, and the reason.
> > Put files on a dedicated volume with restrictive modes and a retention timer, alert on the exit report's drop count, and verify with a canary flow.
> > Decode on an isolated analysis host as an unprivileged user in a throwaway container, because savefiles are hostile input.
> > Add a break-glass path for widening the filter so on-call does not edit the unit under pressure.
> >
> > Follow-up: What breaks if the rotated files are written by a user that `-Z` dropped to, and how do you detect it before the incident?

> [!question] L7+: Explain end to end why a kernel BPF filter plus a ring buffer is cheaper than receiving every packet in user space, and what still bounds throughput.
>
> > [!success]- Answer
> > The filter runs at the tap before a copy, so rejected packets cost one short program and no copy, which is the design goal of McCanne and Jacobson.
> > Accepted packets are copied once into a ring that user space maps, so reading needs no per-packet system call, where plain `AF_PACKET` needs one or two, and `TPACKET_V3` hands over whole blocks on a timeout.
> > What still bounds the rate is the per-packet copy and driver work in the kernel, the cache and memory bandwidth of the copy, the user-space consumer (decode, write, and name lookup are slower than the kernel side), the ring size against bursts, and the disk if you write.
> > Immediate mode removes the batching and raises the wakeup rate, and a user-space-only filter such as `protochain` puts the rejected packets back into the copy.
> >
> > Follow-up: How would you measure, rather than guess, which of those is your bottleneck?

> [!question] L7+: You must analyze an untrusted customer capture with `tcpdump` and `tshark`. What is your threat model and your setup?
>
> > [!success]- Answer
> > The risk is memory-safety and parser bugs in decoders reached by crafted packets, and the public record shows them: a batch of printer bugs fixed in tcpdump 4.9.3, an SMB decoder write in 4.99.3, and a command-line overflow in the `-V` reader.
> > Run the decoder as an unprivileged user in a throwaway sandbox without network or secrets, with CPU, memory, and wall-time limits, on a copy of the file, using current releases.
> > Disable protocols you do not need (`--disable-all-protocols --enable-protocol eth,ip,tcp` or `--only-protocols`), prefer `-T fields` for narrow extraction, and treat the output as untrusted too.
> > Do not feed the capture's contents to a shell, and do not load Lua scripts or plugins that came from the sender.
> >
> > Follow-up: What would you add if the customer also sent a TLS key log file?

## Related

Prerequisites: [[netcat-and-socat]]

Next: [[SSH-Protocol-and-Keys]]

See also: [[ip-and-ss]], [[openssl-s_client-and-TLS-Debugging]], [[DNS-from-the-Shell-dig-and-getent]], [[SSH-Port-Forwarding-and-Tunnels]], [[Fleet-Fan-Out-pssh-and-ansible-ad-hoc]]

## Further reading

- tcpdump(1), https://www.tcpdump.org/manpages/tcpdump.1.html - the flag reference, the output format, and the recommended `--` quoting pattern.
- pcap-filter(7), https://www.tcpdump.org/manpages/pcap-filter.7.html - the filter language, its precedence rule, and the IPv6 and VLAN caveats.
- pcap-savefile(5), https://www.tcpdump.org/manpages/pcap-savefile.5.html - the byte-exact file format the lab decodes by hand.
- pcap(3PCAP), https://www.tcpdump.org/manpages/pcap.3pcap.html - packet buffer timeout, buffer size, and immediate mode, as the library defines them.
- pcap-tstamp(7), https://www.tcpdump.org/manpages/pcap-tstamp.7.html - why capture time stamps are approximate and can be out of order.
- McCanne and Jacobson, "The BSD Packet Filter: A New Architecture for User-level Packet Capture", USENIX Winter 1993, https://www.tcpdump.org/papers/bpf-usenix93.pdf - the origin of filter-before-copy and the register-machine filter.
- packet(7), https://man7.org/linux/man-pages/man7/packet.7.html - `AF_PACKET`, `CAP_NET_RAW`, packet types, and the firewall-chain statement.
- Linux socket filtering, https://docs.kernel.org/networking/filter.html - `SO_ATTACH_FILTER`, `SO_LOCK_FILTER`, and the JIT.
- PACKET_MMAP, https://docs.kernel.org/networking/packet_mmap.html - the ring buffer that makes capture cheap.
- libpcap pcap-linux.c, https://github.com/the-tcpdump-group/libpcap/blob/libpcap-1.10/pcap-linux.c - the real socket, ring, and statistics code.
- tshark(1), https://www.wireshark.org/docs/man-pages/tshark.html - display filters, `-T fields`, `-z` statistics, and two-pass mode.
- Wireshark TLS wiki page, https://wiki.wireshark.org/TLS - key log files, which decryption methods work, and embedding secrets.
- Wireshark capture privileges, https://wiki.wireshark.org/CaptureSetup/CapturePrivileges - file capabilities, groups, `/dev/bpf*`, and containers.
- tcpdump.org public CVE list, https://www.tcpdump.org/public-cve-list.txt - the maintainers' record of printer and library bugs and the versions that fixed them.
- POSIX.1-2024 XCU 2.14.3, https://pubs.opengroup.org/onlinepubs/9799919799/utilities/V3_chap02.html - why an unquoted `[` word is globbed and left alone when nothing matches.
