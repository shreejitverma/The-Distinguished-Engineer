---
type: concept
track: [sde, distinguished, cloud-ai]
level:
status: solid
last_reviewed:
sources:
  - "https://pubs.opengroup.org/onlinepubs/9799919799/functions/shutdown.html"
  - "https://pubs.opengroup.org/onlinepubs/9799919799/idx/utilities.html"
  - "https://man.openbsd.org/nc.1"
  - "https://raw.githubusercontent.com/openbsd/src/master/usr.bin/nc/netcat.c"
  - "https://manpages.debian.org/bookworm/netcat-openbsd/nc.1.en.html"
  - "https://manpages.debian.org/bookworm/netcat-traditional/nc.1.en.html"
  - "https://nmap.org/book/ncat-man.html"
  - "https://nmap.org/ncat/guide/index.html"
  - "https://raw.githubusercontent.com/mirror/busybox/master/networking/nc.c"
  - "https://raw.githubusercontent.com/mirror/busybox/master/networking/nc_bloaty.c"
  - "http://www.dest-unreach.org/socat/doc/socat.html"
  - "http://www.dest-unreach.org/socat/CHANGES"
  - "http://www.dest-unreach.org/socat/"
  - "http://www.dest-unreach.org/socat/download/socat-1.8.1.3.tar.gz"
  - "https://man7.org/linux/man-pages/man2/shutdown.2.html"
  - "https://man7.org/linux/man-pages/man7/tcp.7.html"
  - "https://man7.org/linux/man-pages/man7/unix.7.html"
  - "https://tiswww.case.edu/php/chet/bash/bashref.html"
  - "https://magicant.github.io/yash/doc/redir.html"
  - "https://raw.githubusercontent.com/ksh93/ksh/dev/src/cmd/ksh93/sh.1"
  - "https://zsh.sourceforge.io/Doc/Release/Zsh-Modules.html"
  - "https://raw.githubusercontent.com/openbsd/src/master/usr.bin/nc/nc.1"
  - "https://sources.debian.org/data/main/n/netcat/1.10-47/netcat.c"
  - "https://sources.debian.org/data/main/n/netcat-openbsd/1.219-1/netcat.c"
  - "https://www.rfc-editor.org/rfc/rfc9293.txt"
  - "https://man7.org/linux/man-pages/man7/socket.7.html"
  - "https://man.openbsd.org/getsockopt.2"
---

# netcat and socat

> [!summary] Claim
> `nc` and `socat` are thin `poll(2)` loops that copy bytes between two descriptors, and almost every hang, truncated reply, or surprise with them is a question of when (or whether) they call `shutdown(SHUT_WR)` on the socket after stdin reaches EOF.

Part of [Networking and SSH from the Shell](README.md) in [Shell and Unix Engineering](../README.md).

## TL;DR

- Mechanism: both tools loop on `poll(2)` over a socket and a pair of standard descriptors, and translate "EOF on the input side" into `shutdown(fd, SHUT_WR)` so the peer's `read` returns 0 while the reverse direction stays open.
- Rule: decide explicitly who closes which half, then pick the flag that does it (`-N` on OpenBSD `nc`, nothing on macOS `nc`, BusyBox `nc` and ncat, `shut-down` or `-t` on `socat`), and always bound the run with `-w`, `-t`, or `-T`.
- Trap: the same one-liner `printf req | nc host port` returns immediately on one `nc` and hangs until the idle timeout on another, because "netcat" is five unrelated programs with one name (measured on macOS 27.3 and read from `netcat.c`).
- Portability fact: POSIX.1-2024 defines no `nc` or `socat` utility (they are absent from its utilities index), `nc -l PORT` and `nc -l -p PORT` are mutually exclusive across flavors, and `/dev/tcp` is a bash, ksh93 and yash extension that dash, zsh, and `mksh` do not have.
- When not to use it: for anything long-lived, authenticated, or multi-tenant use a real daemon (systemd socket activation, `sshd`, `haproxy`, `stunnel`) or an `ssh` tunnel, because neither tool authenticates, rate-limits, or encrypts by default.

## Mental model

```mermaid
flowchart LR
  IN["stdin<br/>pipe, file or tty"] -->|"read() returns bytes"| LOOP["nc or socat<br/>poll() loop<br/>two buffers"]
  LOOP -->|"write()"| SEND["socket send half"]
  IN -->|"read() returns 0 (EOF)"| LOOP
  LOOP -->|"shutdown(fd, SHUT_WR)<br/>peer read() returns 0"| SEND
  SEND <-->|"TCP connection"| PEER["peer process"]
  PEER -->|"reply bytes, then close"| RECV["socket receive half"]
  RECV -->|"read()"| LOOP
  LOOP -->|"write()"| OUT["stdout"]
```

Bytes from stdin are read, buffered, and written to the socket's send half, while bytes arriving on the receive half are written to stdout; the loop runs until both directions are finished or an idle timer fires.
The decisive arrow is the one from "EOF" to `shutdown(fd, SHUT_WR)`: if the tool takes it, the peer sees end of input and can finish and reply, and if it does not, the peer waits for more input while the tool waits for the peer, so both sit idle until a timer fires.
That arrow is taken by default in macOS `nc`, BusyBox `nc`, ncat, and `socat`, and only on request in the OpenBSD `nc` (`-N`) and Debian's netcat-traditional (`-q`).

## How it works

### The system calls under both tools

A TCP socket carries two independent byte streams, one per direction.
`shutdown(socket, SHUT_WR)` "disables further send operations" (POSIX.1-2024 XSH `shutdown`); on a TCP socket the peer then reads end-of-file after the queued data while it can still send.
The lab measures this with its own C probe: after `shutdown(SHUT_WR)` the peer's `read` returns 0 and its reply arrives, and without it the peer sees no EOF while the socket stays open (lab tests 1 and 2).
On the wire that half-close is a FIN segment: RFC 9293 section 3.6 defines CLOSE as "I have no more data to send" and treats it "in a simplex fashion", so "the user who CLOSEs may continue to RECEIVE"; the packet-level view is covered by the sibling [[tcpdump-and-tshark]].

`close(fd)` is different: it releases one descriptor, and the connection is torn down only when the last descriptor referring to the open file description goes away.
That is why a shell cannot half-close a `/dev/tcp` socket: `exec 4<&3 3>&-` leaves descriptor 4 open, so no EOF reaches the peer (lab test 17, measured), and plain `exec 3>&-` closes both directions at once.
`shutdown(2)` on Linux "shut down part of a full-duplex connection"; the constants `SHUT_RD`, `SHUT_WR`, `SHUT_RDWR` are 0, 1, 2 (Linux man-pages `shutdown(2)`, NOTES).

### OpenBSD `nc` (the code behind Debian `netcat-openbsd`)

`readwrite()` in `usr.bin/nc/netcat.c` (OpenBSD master, fetched 2026-11-28) is the whole data path.
It builds four `pollfd` entries, `POLL_STDIN`, `POLL_NETOUT`, `POLL_NETIN`, and `POLL_STDOUT`, and two buffers of `BUFSIZE` (16384) bytes, one per direction.
Each iteration it calls `poll(pfd, 4, timeout)` and returns when `poll` reports 0 ready descriptors, which is how `-w` bounds an idle connection.
Flow control is done by toggling `events`: a full stdin buffer clears `POLLIN` on stdin, and a non-empty buffer sets `POLLOUT` on the destination.

EOF handling is explicit in the source:
- When stdin reads 0 bytes, its `pfd` is set to -1, and once the buffer is empty the loop runs `if (pfd[POLL_NETOUT].fd != -1 && Nflag) shutdown(pfd[POLL_NETOUT].fd, SHUT_WR)`.
  Without `-N` (`Nflag`) nothing is sent, which is the hang the man page hints at with "Some servers require this to finish their work".
- When the socket reads 0 bytes it calls `shutdown(..., SHUT_RD)` and stops polling it, and in listen mode the loop returns once net-in is gone and the buffers are empty.
- `SIGPIPE` is ignored (`signal(SIGPIPE, SIG_IGN)` in `main`), so a write to a closed peer surfaces as an error return instead of killing the process.

The listener path (`local_listen()`) resolves with `AI_PASSIVE`, defaults to an IPv4 wildcard when no host is given, sets `SO_REUSEPORT` (not `SO_REUSEADDR`), and calls `listen(s, 1)`, so there is a backlog of exactly one (all `netcat.c`, `local_listen`).
Without `-k` it accepts one connection and exits.
Unix-domain sockets (`-U`) use `unix_listen()` with `listen(s, 5)`, and `-u -U` creates a temporary receiving socket in `/tmp` unless `-s` names one (man page).
TLS (`-c`) is handled by libtls in the same loop, with `TLS_WANT_POLLIN` and `TLS_WANT_POLLOUT` retries; `-T noverify` and `-T noname` disable certificate verification and name checks, so verification is on by default (man page).
Details of certificate chains and `openssl s_client` equivalents live in [[openssl-s_client-and-TLS-Debugging]].

### macOS `nc`

macOS ships Apple's own `nc`; `nc -h` on macOS 27.3 lists dozens of `--apple-*` options.
Two of its short options collide with the OpenBSD meaning: `-N` is "Number of probes to send before generating a write timeout event" (a TCP adaptive timeout), not "shutdown after EOF", and there is no `-q`.
In the lab, `printf abcde | nc -w 6 127.0.0.1 PORT` made the peer see EOF after 5 bytes and return "got 5" with no EOF flag at all, so macOS `nc` half-closes by default (measured 2026-11-28; the `-w 6` was never reached).

### BusyBox `nc`

`networking/nc.c` has a two-`pollfd` loop: `safe_poll(pfds, 2, -1)`, then `safe_read` into `bb_common_bufsiz1`.
On a read of fewer than 1 byte from stdin it runs `shutdown(cfd, SHUT_WR)` with the comment "Close outgoing half-connection so they get EOF, but leave incoming alone so we can see response", then stops polling stdin.
On EOF from the socket it calls `exit_SUCCESS()`.
With `CONFIG_NC_110_COMPAT` (default `y`) `nc.c` includes `nc_bloaty.c`, a port of Hobbit's netcat 1.10, which also calls `shutdown(netfd, SHUT_WR)` on stdin EOF under the comment "nc 1.10 doesn't do this", meaning the original 1.10 did not half-close.
BusyBox `-e PROG` runs a program after connect, `-l` listens, `-p PORT` names the port, and `-ll` with `-e` makes a persistent server (usage text in `nc.c`).

### netcat-traditional and ncat

Hobbit's netcat 1.10 (packaged as `netcat-traditional`) takes `-p port` for the listener port, `-e filename` and `-c string` to exec after connect ("use with caution"), and, in Debian's build, `-q seconds` ("after EOF on stdin, wait the specified number of seconds and then quit") (Debian `nc.1`).
The man page does not say whether that half-closes, but the source does: in Debian's patched `netcat.c` (1.10-47, bookworm) the stdin-EOF branch of `readwrite()` calls `shutdown(netfd, 1)` only when `o_quit` (the `-q` value, default -1) is 0 or positive, so with no `-q` the peer never sees EOF, `-q 0` half-closes and exits at once (without waiting for a reply), and `-q N` half-closes and arms `alarm(N)`.

Ncat (Nmap project) does half-close: its man page lists `--no-shutdown` ("Do not shutdown into half-duplex mode ... provided for backward-compatibility with OpenBSD netcat, which exhibits this behavior when executed with its -d option") and `--send-only` ("quit on EOF").
Measured with Ncat 7.993: `printf abcde | ncat -w 5 127.0.0.1 PORT` gives "got 5", and adding `--no-shutdown` gives "peer: no EOF after 5 bytes".
Its `-k` has two meanings: in listen mode it keeps accepting and "never close its output stream", so a reader of its stdout "will also hang"; in connect mode a remote half-close no longer ends the session, which the manual says was "the default behavior in Ncat 7.95 and earlier" (current Ncat man page, as of 2026-11).
Other Ncat features: `--max-conns` (default 100), `--allow` and `--deny` access lists, `--broker` and `--chat` modes, `--ssl` (no verification) versus `--ssl-verify`, `--proxy` with `--proxy-type` http, socks4, or socks5, and `-e`, `-c`, and `--lua-exec`.

### socat

socat connects two addresses (`socat ADDR1 ADDR2`), each a stream with a read half and a write half.
Its life cycle is init, open, transfer, and closing (man page, DESCRIPTION): the addresses are opened one after the other (blocking), the transfer phase watches both streams' descriptors and copies data, and when one stream reaches EOF "socat transfers the EOF condition to the other stream, i.e. tries to shutdown only its write stream", then waits a bounded time before closing everything.

In `socat.c` (1.8.1.3, built and run for this note) the loop calls `xiopoll(fds, 4, to)` with `to` set to the closing timeout once `closing >= 1` and to the total-inactivity timeout otherwise.
When a read returns 0, it logs the notice "socket 1 (fd N) is at EOF" and calls `xioshutdown(sock2, SHUT_WR)`.
The log text itself changed in 1.8.0.3, which "reworked and harmonized ipapp client addresses" (`CHANGES`): with `-d -d` a refused `TCP:127.0.0.1:PORT` now logs `N opening connection to 127.0.0.1:PORT` and `E TCP:127.0.0.1:PORT: Connection refused`, while 1.8.0.0 (Ubuntu 24.04) logs the resolved socket address, `N opening connection to AF=2 127.0.0.1:PORT`, and the failed call, `E connect(5, AF=2 127.0.0.1:PORT, 16): Connection refused` (CI-host replica, 2026-12); the lab's log test asserts each form by `socat -V`.
`xioshutdown()` (`xioshutdown.c`) switches on the address's `howtoshut`: `XIOSHUT_NONE` returns 0 without doing anything, `XIOSHUT_CLOSE` calls `close`, `XIOSHUT_DOWN` calls `shutdown(fd, how)`, and `XIOSHUT_NULL` writes a zero-length packet (the datagram case).
The man page names the matching address options `shut-none`, `shut-close`, `shut-down`, and `shut-null`; since 1.8.1.0 UDP addresses default to `shut-null`, and `null-eof` on the receiver turns an empty datagram into EOF.

Defaults that matter and where they come from:
- `-t` closing timeout: 0.5 s (`closwait` initialized to `{0,500000}` in `socat.c`, man page `-t`), "only useful with addresses where write and read part can be closed or shut down independently".
- `-T` total inactivity timeout: no limit by default; "up to version 1.8.0.0 `0` meant infinite; since version 1.8.0.1 `0` means 0 and values <0 mean infinite" (man page).
- `-b` block size: 8192 bytes (man page).
- `TCP-LISTEN` accepts one connection unless `fork` is given ("It will not accept a second connection", man page example), backlog 5 (`int backlog = 5` in `xio-listen.c`, man page), and `reuseaddr` is applied automatically for TCP listen addresses since 1.8.0 (man page).
- Exit status: 0 on EOF or inactivity timeout, positive on error, negative on fatal error (man page); a refused connection gave 1 in the lab.

Other address types the man page documents: `EXEC` (fork, `execvp`, a `socketpair()` by default, options `pipes`, `pty`, `stderr`, `nofork`), `SYSTEM`, `SHELL`, `PIPE`, `PTY`, `UNIX-LISTEN` and `UNIX-CONNECT`, `UDP`, `SCTP`, `OPENSSL` and `OPENSSL-LISTEN` (`verify` default 1), `PROXY`, `SOCKS4`, `SOCKS5-CONNECT`, `READLINE`, `FILE`, `OPEN`, `CREATE`, `STDIO`, `TCP4-LISTEN`, and `VSOCK`.
Logging is `-d` (each repeat adds a level), `-v` (text dump to stderr with `>` and `<` prefixes), and `-x` (hex dump), and the options `range=`, `tcpwrap=`, `su=`, `chroot=`, and `max-children=` restrict a listener.

### Shell redirections as a minimal client

bash can open a socket with a redirection when built with `--enable-net-redirections`: `/dev/tcp/host/port` opens a TCP socket and `/dev/udp/host/port` a UDP one (Bash Reference Manual, Redirections and Optional Features).
The ksh93 manual documents `/dev/tcp/host/port`, `/dev/udp/host/port`, and `/dev/sctp/host/port` redirections, and yash documents "socket redirection ... yash's extension that is not defined in POSIX".
zsh does not have it and offers the `zsh/net/tcp` module's `ztcp` builtin instead (zsh manual, Zsh Modules).
This gives a dependency-free client for minimal containers, but the single read-write descriptor cannot half-close (the lab proves the dup trap).

## Numbers and limits

| Quantity | Value | Source |
|---|---|---|
| OpenBSD `nc` copy buffer per direction | 16384 bytes (`BUFSIZE`) | `netcat.c`, OpenBSD master, as of 2026-11 |
| OpenBSD `nc` TCP listen backlog | 1 (`listen(s, 1)`); 5 for Unix-domain (`listen(s, 5)`) | `netcat.c`, `local_listen`, `unix_listen` |
| OpenBSD `nc` `-w` | idle or connect timeout in whole seconds; ignored by `-l`; default none | man page `nc(1)`, June 24 2025 |
| socat block size `-b` | 8192 bytes | socat man page 1.8.1.x |
| socat closing timeout `-t` | 0.5 s | `socat.c` `closwait`, man page |
| socat inactivity timeout `-T` | infinite by default; `0` means 0 since 1.8.0.1 | man page |
| socat `TCP-LISTEN` backlog | 5 | `xio-listen.c`, man page `backlog` |
| Ncat `--max-conns` default | 100 (60 on Windows); default port 31337 | Ncat man page, as of 2026-11 |
| Linux `tcp_fin_timeout` | 60 s default (180 in Linux 2.2), seconds to wait for a final FIN before the socket is forcibly closed | `tcp(7)` |
| macOS `nc` EOF behavior | half-closes with no flag; `-N` means probe count | produced by the lab, macOS 27.3, 2026-11-28 |
| Lab peer windows | 2000 ms peer EOF window, 3000 ms client hold, 4 s tool timeouts | chosen by the lab, not properties of the tools |

## Portability

POSIX.1-2024 has no `nc`, `socat`, or `telnet` utility in its utilities index, so nothing below is specified; every cell is measured by the lab or stated by the cited source.

Shell support for socket redirections (`exec 3<>/dev/tcp/HOST/PORT`):

| Shell | `/dev/tcp` | Basis |
|---|---|---|
| POSIX sh | not defined | yash manual: "not defined in POSIX" |
| macOS bash 3.2.57 | works | measured 2026-11-28; bash manual: needs `--enable-net-redirections` |
| bash 5.3 | works | measured 2026-11-28 (5.3.15) |
| zsh (native) | fails, "no such file or directory" | measured 2026-11-28; use `ztcp` (zsh manual) |
| zsh `--emulate sh` | fails | measured 2026-11-28 |
| dash | fails, "Directory nonexistent" | measured 2026-11-28 (Homebrew dash) |
| ksh93 | works | measured with macOS ksh93u+ 2012-08-01 and ksh93u+m 1.0.10 (Debian), 2026-11; documented in the ksh93 `sh.1` |
| mksh | fails, "No such file or directory" | measured in the shell matrix (Debian and Alpine mksh), 2026-11 |
| yash | works | measured in the shell matrix (Alpine yash), 2026-11; yash manual, "Socket redirection" |
| posh | fails, "No such file or directory" | measured in the shell matrix (Debian posh), 2026-11 |
| BusyBox ash | fails, "nonexistent directory" | measured in the shell matrix (Debian and Alpine BusyBox), 2026-11 |

`nc` flavors on the same questions:

| Flavor | Half-close on stdin EOF | Listen form | `-N` / `-q` / `-e` |
|---|---|---|---|
| macOS `nc` (Apple fork) | yes, no flag (measured 2026-11-28) | `-l HOST PORT`; `-l -p PORT` is rejected, "missing port with option -l" (measured) | `-N` is a probe count (`nc -h`), no `-q` |
| OpenBSD `nc`, Debian `netcat-openbsd` | only with `-N` (man page, `Nflag` in `netcat.c`) | `-l [HOST] PORT`; `-p` cannot combine with `-l` (`errx` in `netcat.c`) | `-N` shutdown; `-q` in Debian's man page only; `-e name` is the TLS peer name |
| Ncat 7.993 | yes, default; `--no-shutdown` disables (measured, man page) | `-l -p PORT` and `-l HOST PORT` both work (measured) | `-q` delay; `-e`/`-c` execute |
| BusyBox `nc` | yes (`nc.c`, `nc_bloaty.c` `shutdown(.., SHUT_WR)`) | `-l -p PORT` (usage text) | `-e PROG` executes |
| netcat-traditional 1.10 | no by default; Debian's `-q SECS` (0 or more) adds `shutdown(netfd, 1)` (Debian 1.10-47 `netcat.c`); original 1.10 never, per the `nc_bloaty.c` comment | `-l -p PORT` (Debian man) | `-q`, `-e`, `-c` |
| uutils, GNU coreutils | no `nc`; not applicable | not applicable | not applicable |

## Worked example

[lab](../labs/11-netcat-and-socat/)

The lab has three parts: `sockprobe.c` (a loopback peer and client in C, used to prove the half-close mechanism with no `nc` involved), `ncx.sh` (identifies the flavor of `nc` and drives it), and `netcat-and-socat.bats` (17 tests).
Simplified excerpt of the peer's EOF loop in `sockprobe.c`, which prints the line every test compares against:

```c
for (;;) {
  long left = window_ms - (now_ms() - start);
  struct pollfd p = {.fd = cfd, .events = POLLIN};
  ssize_t n;
  if (left <= 0 || poll(&p, 1, (int)left) != 1) {
    break;                           /* window passed with the socket still open */
  }
  n = read(cfd, buf, sizeof buf);
  if (n <= 0) {
    eof = (n == 0);                  /* read() == 0 is the peer's shutdown(SHUT_WR) */
    break;
  }
  total += n;
}
printf("peer: %s after %ld bytes\n", eof ? "EOF" : "no EOF", total);
```

Simplified excerpt of `ncx.sh send`, the one place that knows OpenBSD needs `-N`:

```sh
send)
  case $(flavor) in
    openbsd) exec "${nc}" -N -w "$3" 127.0.0.1 "$2" ;;
    apple | ncat | busybox | traditional) exec "${nc}" -w "$3" 127.0.0.1 "$2" ;;
    *) echo "ncx.sh: unknown nc flavor" >&2 && exit 2 ;;
  esac
  ;;
```

Simplified excerpt of the socat test that proves `shut-none` loses the reply:

```bash
@test "socat shut-none: the peer is told nothing and the reply is lost" {
  start_peer serve-eof 2000
  run_lab_c '"$1" -t 4 - TCP:127.0.0.1:"$2",shut-none <"$3"' sh "$SOCAT" "$PORT" "$PAYLOAD"
  [ "$status" -eq 0 ]
  [ -z "$output" ]
  wait "$PEER_PID"
  assert_peer "peer: no EOF after 5 bytes"
}
```

Run it (set `NC` or `SOCAT` to test a specific binary; a missing `socat` fails the test, while with no `nc` at all `ncx.sh flavor` prints `none`, every mode that drives `nc` exits 127 with `ncx.sh: nc not found`, and the `nc` tests assert exactly that):

```sh
bats --tap labs/11-netcat-and-socat/netcat-and-socat.bats
```

Output captured on macOS 27.3 (Apple `nc`, socat 1.8.1.3 built from the release tarball, bash 5.3.15 as the shell under test), 2026-11-28:

```
1..17
ok 1 sockprobe: shutdown(SHUT_WR) is what delivers EOF to the peer
ok 2 sockprobe: with no shutdown the peer sees no EOF while the socket stays open
ok 3 ncx.sh flavor names one of the known netcat implementations
ok 4 ncx.sh with no mode prints usage and exits 64
ok 5 nc send: stdin EOF reaches the peer as a FIN and the reply comes back
ok 6 nc send-plain: whether stdin EOF half-closes by default depends on the flavor
ok 7 nc -z: an open port succeeds and a closed port fails
ok 8 nc listen: one connection is copied to stdout and the listener then exits
ok 9 socat: stdin EOF becomes shutdown(SHUT_WR) and the reply comes back
ok 10 socat shut-none: the peer is told nothing and the reply is lost
ok 11 socat -u: unidirectional mode sends the data and never reads the reply
ok 12 socat TCP-LISTEN with fork serves two consecutive clients
ok 13 socat TCP-LISTEN without fork accepts one connection and then exits
ok 14 socat exits 0 after a clean EOF and 1 when the connection is refused
ok 15 socat -d -d logs notice lines with the letter N and the failure with E
ok 16 redirection to /dev/tcp is a shell extension that most families lack
ok 17 a duplicated /dev/tcp descriptor keeps the socket open, so the shell cannot half-close
```

The per-tool manual probes behind tests 5, 6, 9, and 10, against the same EOF-aware peer (2000 to 3000 ms window), printed:

```
apple nc, no flag:      got 5            peer: EOF after 5 bytes
ncat, default:          got 5            peer: EOF after 5 bytes
ncat --no-shutdown:     (no reply)       peer: no EOF after 5 bytes
socat, default:         got 5            peer: EOF after 5 bytes
socat -t 4 ...,shut-none: (no reply)     peer: no EOF after 5 bytes
```

The BusyBox arm of tests 3, 5, 6, 7, and 8 ran in the Alpine 3.22 matrix image (BusyBox 1.37.0 `nc`), where all 17 tests passed under every shell on 2026-12-05.
The Debian 13 image installs netcat-openbsd 1.229, the flavor Debian and Ubuntu ship by default, so there the `nc` tests take the OpenBSD arm, and all 17 passed under every shell as well.
The OpenBSD and traditional arms were not run here; their expectations rest on the source code cited above (OpenBSD `netcat.c` and Debian's netcat-traditional `netcat.c`).

## Pitfalls

> [!warning] Missing `-N`: the pipeline hangs until the idle timeout
> Trigger: `printf 'req' | nc host port` against a server that replies only after it sees EOF, using OpenBSD `nc` (Debian's `netcat-openbsd`) without `-N`.
> Symptom: no output and no exit until `-w` expires (or forever with no `-w`), while macOS `nc`, BusyBox `nc`, and ncat finish at once.
> Fix: use `-N` on OpenBSD `nc` (Debian also has `-q 0`, which per its man page implies `-N`; in Debian's `netcat.c` a TCP client with `-q 0` still reads the reply until the server closes), or switch to `socat` or ncat, and always pass `-w`.
> Evidence: `Nflag` gate in `readwrite()` in `netcat.c` and the man page; the lab shows the flavor split in test 6.

> [!warning] `nc -l PORT` versus `nc -l -p PORT`
> Trigger: copying a listener command from a tutorial written for another flavor.
> Symptom: macOS `nc -l -p 9000` prints "nc: missing port with option -l" and the usage text (measured); OpenBSD `nc` refuses `-p` with `-l` by design (`errx(1, "cannot use -p and -l")` in `netcat.c`); netcat-traditional and BusyBox need `-p`.
> Fix: write `-l 127.0.0.1 PORT` for the BSD family, `-l -p PORT` for BusyBox and traditional, or use `socat TCP-LISTEN:PORT,bind=127.0.0.1,reuseaddr`, which is the same everywhere.

> [!warning] `-e` means four different things
> Trigger: pasting `nc -e /bin/sh` or `ncat -e` examples.
> Symptom: OpenBSD `nc` treats `-e name` as the expected TLS peer name and has no exec option at all; ncat, netcat-traditional, and BusyBox execute the program after connect, so a listener becomes a remote shell for whoever connects.
> Fix: never bind an exec listener to a wildcard address; the Ncat manual's own example binds `/bin/bash` "for the world to access freely" and pairs the safe version with `--allow` and `--max-conns`.

> [!warning] `socat` serves exactly one connection without `fork`
> Trigger: `socat TCP-LISTEN:8080 ...` used as a test server.
> Symptom: the first client works, the socat process exits, and the second client gets "Connection refused" (lab test 13, measured).
> Fix: add `fork` (and `reuseaddr` on older versions), and `max-children=N` to bound it (lab test 12).

> [!warning] Tight `-t` and `shut-none` lose the reply
> Trigger: a slow server that answers after it sees EOF, with `socat -t 0` or `shut-none`.
> Symptom: stdout is empty and socat exits 0 (lab test 10).
> Fix: keep the default `shut-down` on TCP and raise `-t` above the server's worst-case latency; per the man page the default `-t` is 0.5 s, so a reply that takes longer after EOF is cut off (not measured here).

> [!warning] UDP has no EOF
> Trigger: `nc -u host 53 < query` or `socat - UDP:host:port`.
> Symptom: the tool waits forever, because "no end-of-file condition can be transported" over plain UDP (socat man page); `nc -uz` "will always report success irrespective of the target machine's state" (OpenBSD man page CAVEATS).
> Fix: bound with `-w` or `-T`, or use `shut-null` and `null-eof` on both ends (socat 1.8.1.0 and later, which makes `shut-null` the UDP default).

> [!warning] `/dev/tcp` cannot half-close
> Trigger: `exec 3<>/dev/tcp/h/p; printf req >&3; exec 3>&-` in bash.
> Symptom: closing descriptor 3 closes both directions so the reply is lost, and duplicating first (`exec 4<&3 3>&-`) keeps the socket fully open so the server never sees EOF (lab test 17, measured).
> Fix: send a protocol-level terminator (`Connection: close`, a length prefix) or use `socat` or `nc` where the tool owns the socket.

> [!warning] `ncat -k` in listen mode never ends its output
> Trigger: `ncat -l -k | consumer`.
> Symptom: the consumer never sees EOF because "it will also never close its output stream".
> Fix: drop `-k` for one-shot receives, or end the consumer with a framing marker or a count.

> [!warning] Real vulnerabilities in the tools themselves
> `socat` security advisories listed in its `CHANGES` file include CVE-2024-54661 (1.8.0.2: `readline.sh` used a predictable temporary directory, allowing arbitrary file overwrite), CVE-2013-3571 (1.7.2.2: after refusing a client the listener did `shutdown()` but not `close()`, leaking a descriptor per refusal until "Too many open files"), CVE-2015-1379 (1.7.3.0: non-async-signal-safe functions in signal handlers could freeze socat and allow denial of service), CVE-2014-0019 (1.7.2.3: `PROXY-CONNECT` buffer overflow), and CVE-2026-56123 (1.8.1.2: a possible heap overflow in the SOCKS5 client code, triggered by connecting to a malicious SOCKS5 server, only for builds with signed `char`).
> Fix: run a current release (1.8.1.3 at the time of writing, as of 2026-11), and never let untrusted input build a socat command line (advisory 8: a stack overflow with arguments over 512 bytes, fixed in 1.7.3.1).

## Security and robustness

- Neither tool authenticates or encrypts by default.
  Anything sent is readable and forgeable on the path; use `ssh` tunnels ([[SSH-Port-Forwarding-and-Tunnels]]), OpenBSD `nc -c`, `ncat --ssl-verify`, or `socat OPENSSL:` with `verify` left at its default of 1 (socat man page: disabling `verify` "might open your socket for everyone, making the encryption useless").
- `ncat --ssl` encrypts without verifying the server; only `--ssl-verify` also checks the certificate (Ncat man page).
  OpenBSD `nc -c` verifies by default and needs `-T noverify` to stop.
- Bind loopback or a specific address explicitly.
  OpenBSD `nc -l PORT` binds an IPv4 wildcard when given no host (`local_listen()`), ncat defaults to all IPv4 and IPv6 addresses, and `socat TCP-LISTEN` binds a wildcard unless `bind=` is given.
- The listeners set `SO_REUSEPORT` (OpenBSD `nc`) or `SO_REUSEADDR` (socat since 1.8.0), and the two options relax `bind(2)` differently.
  On Linux, `SO_REUSEADDR` on an `AF_INET` socket lets a bind succeed "except when there is an active listening socket bound to the address", so it does not let a second process share a live listener; `SO_REUSEPORT` (since Linux 3.9) "permits multiple AF_INET or AF_INET6 sockets to be bound to an identical socket address" when it is set on every socket before `bind`, and requires the same effective UID "to prevent port hijacking" (Linux `socket(7)`, as of 2026-11).
  OpenBSD documents `SO_REUSEPORT` only as "enables duplicate address and port bindings" (OpenBSD `getsockopt(2)`), so an OpenBSD `nc -l` can share its port with another process that also set the option; other kernels' exact rules were not tested here.
- Restrict peers with ncat `--allow`, `--deny`, and `--max-conns`, or socat `range=`, `tcpwrap=`, `max-children=`, and drop privileges with `su=` and `chroot=`.
  These are access hints, not authentication.
- `socat EXEC:` and `SYSTEM:` run commands with the listener's privileges, and the man page warns that the command string "must not contain ',' or '!!'"; pass untrusted data only on the socket, never in the address string.
- Always bound the run: `-w` for OpenBSD `nc`, `-t` and `-T` for socat, `--idle-timeout` for ncat.
  A forgotten listener or an unbounded `nc` in a script is a leaked port and a stuck CI job.
- In scripts, probe the flavor (as `ncx.sh` does) or avoid the question by using `socat`, which behaves the same across platforms for the options used here.

## The principal's view

The decision is where a byte-pipe tool is the right abstraction and where it is a liability.
Use `nc` for a five-second reachability or banner check and `socat` when you need to control EOF semantics, fork per connection, or bridge address types (TCP to Unix socket, pty, exec, TLS), and use `/dev/tcp` only in images that lack both.
The trade-off is portability against precision: `nc` is installed everywhere but is five incompatible programs, so a script that must run on macOS, Debian, and Alpine should detect the flavor or require `socat`, accepting an extra dependency.
Do not let either tool become infrastructure: a `socat ... fork` forwarder with no authentication, logging, health checks, or connection limits is an outage and an exposure waiting to happen, and the right replacement is a systemd socket unit, `haproxy`, `stunnel`, or an `ssh -L` tunnel with keys.
For the checks around it, use [[ip-and-ss]] to see what is listening, [[DNS-from-the-Shell-dig-and-getent]] before blaming the socket, `openssl s_client` for the TLS layer, and [[tcpdump-and-tshark]] to see whether the FIN left the host.
For tunnels and `ProxyCommand` use [[SSH-Config-and-ProxyJump]] (`ProxyJump` replaced the `nc` `ProxyCommand` idiom).
When protocol logic grows past a few lines, write a real client in a language with a socket library, where half-close, timeouts, and errors are explicit.

## Interview questions

> [!question] L5: What does `nc -N` do, and what is the symptom of omitting it?
>
> > [!success]- Answer
> > On OpenBSD `nc` it calls `shutdown(fd, SHUT_WR)` on the socket after stdin reaches EOF.
> > Without it the peer never sees end-of-input, so a server that replies after EOF keeps waiting and `nc` sits idle until `-w` expires.
> >
> > Follow-up: Why does macOS `nc`, which is derived from the same code, not need it?

> [!question] L5: Why does `nc -l -p 9000` work on one machine and fail on another?
>
> > [!success]- Answer
> > Flavors differ: BusyBox and netcat-traditional take the listen port with `-p`, while macOS and OpenBSD `nc` take it as a positional argument and reject `-p` with `-l`.
> > Ncat accepts both.
> >
> > Follow-up: How would you write a listener that works the same on all of them?

> [!question] L5: What is the difference between `shutdown(fd, SHUT_WR)` and `close(fd)` on a socket?
>
> > [!success]- Answer
> > `shutdown` ends one direction of the connection and leaves the descriptor and the other direction usable.
> > `close` releases the descriptor, and the connection ends only when the last descriptor on that open file description is closed.
> >
> > Follow-up: Why does duplicating a bash `/dev/tcp` descriptor before closing the original not half-close?

> [!question] L6: Predict the output: the peer reads until EOF and replies "got N" (N is the byte count), then runs `printf abcde | socat -t 4 - TCP:127.0.0.1:PORT,shut-none`.
>
> > [!success]- Answer
> > The socat output is empty and exit status 0, and the peer reports "no EOF after 5 bytes".
> > `shut-none` makes `xioshutdown()` a no-op, so no EOF is sent, the peer's window passes, the peer closes without replying, and socat sees EOF and exits.
> >
> > Follow-up: What changes if you drop `shut-none`, and why does the output become "got 5"?

> [!question] L6: Debug this script: `printf '%s\n' "$cmd" | nc "$host" 9000 > out` hangs forever on Debian but finishes on macOS.
>
> > [!success]- Answer
> > Debian's `nc` is the OpenBSD variant, which does not half-close on stdin EOF, while the server waits for EOF before replying.
> > Add `-N` (or `-q 0`), add `-w` as a safety net, or use `socat - TCP:"$host":9000`, and detect the flavor if the script must run on both.
> >
> > Follow-up: Why is adding only `-w 5` a bad fix?

> [!question] L6: Why does `socat TCP-LISTEN:8080 EXEC:/bin/cat` stop after one client, and how do you fix it?
>
> > [!success]- Answer
> > Without `fork`, the listening address is consumed by its first accepted connection and socat exits when that transfer ends.
> > Add `fork` so the parent keeps listening and each connection is handled by a child, and bound it with `max-children`.
> >
> > Follow-up: What is the failure mode of `fork` without `max-children` on an exposed port?

> [!question] L7+: A health check built on `nc -z` reports healthy for a UDP service that is down.
> What is happening and what do you use instead?
>
> > [!success]- Answer
> > UDP has no connection setup or EOF, so `-uz` only proves a packet was sent; the OpenBSD man page says it "will always report success irrespective of the target machine's state".
> > Use an application-level probe that expects a reply (a real query), with a timeout, or check receipt on the target (for example [[tcpdump-and-tshark]] or `ss`).
> >
> > Follow-up: How would `socat` with `shut-null` and `null-eof` change a UDP request-reply test?

> [!question] L7+: You must ship a one-line forwarder from a bastion to an internal port for six hours.
> What do you run, and what do you refuse to run?
>
> > [!success]- Answer
> > Prefer `ssh -L` or `ProxyJump` with keys and a bounded lifetime; if socat is unavoidable, bind a specific address, use `fork`, `max-children`, `range=` or an allowlist, `su=`, and an outer timeout, and record the owner and expiry.
> > Refuse any exec-capable listener on a wildcard address and any unauthenticated plaintext path to production data.
> >
> > Follow-up: What would you monitor to prove it was removed on time?

> [!question] L7+: Design a portable `tcp_request host port` shell function for a minimal container that has neither `nc` nor `socat`.
>
> > [!success]- Answer
> > Use `exec 3<>/dev/tcp/$host/$port` in bash, ksh93, or yash and fall back to a tiny compiled helper elsewhere, since dash, zsh, `mksh`, and BusyBox ash lack the redirection.
> > Because the shell cannot half-close, the protocol must self-delimit (a length, `Connection: close`, or a terminator) and the read must be bounded.
> >
> > Follow-up: How would you test that the function fails cleanly, with a non-zero status, on dash?

## Related

Prerequisites: [[openssl-s_client-and-TLS-Debugging]]

Next: [[tcpdump-and-tshark]]

See also: [[ip-and-ss]], [[DNS-from-the-Shell-dig-and-getent]], [[SSH-Port-Forwarding-and-Tunnels]], [[SSH-Config-and-ProxyJump]], [[SSH-Protocol-and-Keys]]

## Further reading

- POSIX.1-2024 XSH `shutdown()` (https://pubs.opengroup.org/onlinepubs/9799919799/functions/shutdown.html): the normative meaning of `SHUT_RD`, `SHUT_WR`, and `SHUT_RDWR`.
- OpenBSD `nc(1)` (https://man.openbsd.org/nc.1) and `usr.bin/nc/netcat.c` (https://raw.githubusercontent.com/openbsd/src/master/usr.bin/nc/netcat.c): the reference implementation of `readwrite()` and the `-N` logic.
- Debian `netcat-openbsd` and `netcat-traditional` man pages (https://manpages.debian.org/bookworm/netcat-openbsd/nc.1.en.html): the `-q` option and the exec options that exist only in some builds.
- Ncat reference guide (https://nmap.org/book/ncat-man.html): `--no-shutdown`, `--send-only`, `-k` semantics, access lists, `--ssl-verify`.
- BusyBox `networking/nc.c` and `nc_bloaty.c` (https://raw.githubusercontent.com/mirror/busybox/master/networking/nc.c): the smallest complete `nc`, with the half-close comment.
- socat manual (http://www.dest-unreach.org/socat/doc/socat.html): the life cycle, `-t`, `-T`, `shut-*`, `fork`, and address option groups.
- socat `CHANGES` (http://www.dest-unreach.org/socat/CHANGES): security advisories 3 through 10 with CVE identifiers and fix versions.
- Linux `shutdown(2)` and `tcp(7)` (https://man7.org/linux/man-pages/man2/shutdown.2.html): kernel-side behavior and TCP sysctls such as `tcp_fin_timeout`.
- Bash Reference Manual, Redirections (https://tiswww.case.edu/php/chet/bash/bashref.html): `/dev/tcp` and the `--enable-net-redirections` build option.
- yash manual, Redirections (https://magicant.github.io/yash/doc/redir.html): the explicit "extension not defined in POSIX" statement for socket redirection.
