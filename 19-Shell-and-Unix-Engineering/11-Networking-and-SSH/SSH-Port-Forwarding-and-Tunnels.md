---
type: concept
track: [sde, distinguished, cloud-ai]
level:
status: solid
last_reviewed:
sources:
  - "https://www.rfc-editor.org/rfc/rfc4254.txt"
  - "https://www.rfc-editor.org/rfc/rfc4253.txt"
  - "https://www.rfc-editor.org/rfc/rfc4251.txt"
  - "https://raw.githubusercontent.com/openssh/openssh-portable/master/PROTOCOL"
  - "https://raw.githubusercontent.com/openssh/openssh-portable/master/channels.c"
  - "https://raw.githubusercontent.com/openssh/openssh-portable/master/channels.h"
  - "https://raw.githubusercontent.com/openssh/openssh-portable/master/ssh.c"
  - "https://raw.githubusercontent.com/openssh/openssh-portable/master/clientloop.c"
  - "https://raw.githubusercontent.com/openssh/openssh-portable/master/serverloop.c"
  - "https://raw.githubusercontent.com/openssh/openssh-portable/master/misc.c"
  - "https://raw.githubusercontent.com/openssh/openssh-portable/master/log.c"
  - "https://raw.githubusercontent.com/openssh/openssh-portable/master/openbsd-compat/port-net.c"
  - "https://raw.githubusercontent.com/openssh/openssh-portable/master/configure.ac"
  - "https://raw.githubusercontent.com/openssh/openssh-portable/master/ssh.h"
  - "https://raw.githubusercontent.com/openssh/openssh-portable/master/version.h"
  - "https://raw.githubusercontent.com/openssh/openssh-portable/master/ssh.1"
  - "https://raw.githubusercontent.com/openssh/openssh-portable/master/ssh_config.5"
  - "https://raw.githubusercontent.com/openssh/openssh-portable/master/sshd_config.5"
  - "http://sites.inka.de/bigred/devel/tcp-tcp.html"
  - "https://raw.githubusercontent.com/openssh/openssh-portable/master/sshd.8"
  - "https://www.openssh.com/releasenotes.html"
  - "https://raw.githubusercontent.com/mkj/dropbear/master/manpages/dropbear.8"
  - "https://raw.githubusercontent.com/mkj/dropbear/master/manpages/dbclient.1"
  - "https://raw.githubusercontent.com/torvalds/linux/master/Documentation/networking/tuntap.rst"
  - "https://raw.githubusercontent.com/torvalds/linux/master/Documentation/networking/ip-sysctl.rst"
  - "https://raw.githubusercontent.com/curl/curl/master/docs/cmdline-opts/socks5-hostname.md"
  - "https://raw.githubusercontent.com/torvalds/linux/master/include/uapi/linux/un.h"
  - "https://arxiv.org/abs/2609.07709"
---

# SSH Port Forwarding and Tunnels

> [!summary] Claim
> An SSH forward is a listening socket on one end that opens one typed channel per accepted connection inside a single encrypted TCP connection, so every observable behavior (who can connect, how failure looks, when `ssh` exits) follows from four choices: which side listens, which address it binds, which side connects out, and which policy checks run where.

Part of [Networking and SSH from the Shell](README.md) in [Shell and Unix Engineering](../README.md).

Source citations name files of openssh-portable `master` as fetched on 2026-11-28 (its `version.h` reads `OpenSSH_10.6` with `p2`), for example `(channels.c, channel_fwd_bind_addr)`.
The lab ran the Homebrew `ssh` and `sshd`, which report `OpenSSH_10.6p2, OpenSSL 4.1.0 23 Oct 2026`, on macOS (arm64).

## TL;DR

- Mechanism: `-L` binds a listener in the client and sends a `direct-tcpip` channel open per accepted connection; `-R` sends a `tcpip-forward` global request, the server binds the listener and sends a `forwarded-tcpip` open per connection; `-D` is `-L` whose destination is read from a SOCKS header; all of it shares one TCP connection and one 2 MiB-window flow-control scheme per channel.
- Rule: write every long-lived tunnel as `ssh -N -o ExitOnForwardFailure=yes -o ServerAliveInterval=15 -L 127.0.0.1:PORT:HOST:PORT jump`, bind explicitly, and enforce policy on the server with `restrict,port-forwarding,permitopen="HOST:PORT"` rather than trusting the client.
- Trap: the local `connect()` to a `-L` port always succeeds, because the client `accept()`s first and asks the server to connect afterwards; a dead target shows up as an immediate EOF, and `GatewayPorts yes` on the server silently turns even `-R 127.0.0.1:PORT:...` into a wildcard listener.
- Portability: unix-socket forwarding (OpenSSH 6.7), reverse SOCKS with `-R PORT` and no destination (7.6), `PermitListen` (7.8), and `TCPKeepAlive all` (10.6) are OpenSSH extensions or recent additions; Dropbear's `dbclient` has `-L`, `-R`, and `-B` but no `-D`, and `-w` needs a tun(4) device and usually root on both ends.
- When not to use it: for UDP, bulk or latency-critical traffic, many users, or anything needing per-user audit, use a VPN or an identity-aware proxy; an SSH forward is a per-connection TCP relay, not a network.

## Mental model

```mermaid
flowchart LR
  subgraph C["client host"]
    app["local app"]
    ssh["ssh client<br/>listener for -L and -D<br/>connects out for -R"]
    rtarget["target of -R<br/>a service reachable from the client"]
  end
  subgraph S["server host"]
    sshd["sshd-session<br/>connects out for -L<br/>listener for -R"]
    ltarget["target of -L<br/>a service reachable from the server"]
    rapp["remote app"]
  end
  app -->|"1 connect to the local listener"| ssh
  ssh ==>|"one TCP connection<br/>encrypted, many channels"| sshd
  sshd -->|"2 policy check, then connect"| ltarget
  rapp -->|"3 connect to the remote listener"| sshd
  ssh -->|"4 connect from the client side"| rtarget
```

Arrows 1 and 2 are a local forward: the application talks to a socket owned by `ssh`, `ssh` wraps each accepted connection in a `direct-tcpip` channel, and `sshd` performs the real `connect()` only after its policy checks pass.
Arrows 3 and 4 are a remote forward: the roles swap, so `sshd` owns the listener and the client makes the final connection, which means the client's reachability, not the server's, decides what the remote application can touch.
The thick arrow is the only thing on the network: a single TCP connection that multiplexes every channel, which is why a forward inherits the transport's authentication and encryption but also its single point of failure and its shared flow-control and compression state.

## How it works

### Channel types and requests

An SSH connection carries numbered channels, and each forward is a channel type plus, for listeners, a global request (RFC 4254 5.1, 7.1, 7.2).

| Forward | Listener lives in | Request or channel the wire carries | Spec |
| --- | --- | --- | --- |
| `-L port:host:hostport` | client | channel open `direct-tcpip` with host to connect, port, originator address, originator port | RFC 4254 7.2 |
| `-R port:host:hostport` | server | global request `tcpip-forward` (want reply), then channel open `forwarded-tcpip` per connection | RFC 4254 7.1, 7.2 |
| `-D port` | client | the client reads a SOCKS header first, then opens `direct-tcpip` | `(channels.c, channel_pre_dynamic)` |
| `-W host:port` | none (stdin and stdout) | channel open `direct-tcpip` | `(channels.c, channel_connect_stdio_fwd)` |
| `-R port` with no destination | server | `tcpip-forward`, then the client acts as the SOCKS server for each `forwarded-tcpip` | `(channels.c, rdynamic_connect_prepare)`, OpenSSH 7.6 release notes |
| unix sockets | client or server | `direct-streamlocal@openssh.com`, `streamlocal-forward@openssh.com`, `forwarded-streamlocal@openssh.com` | PROTOCOL 2.4, OpenSSH 6.7 release notes |
| `-w local:remote` | both | channel open `tun@openssh.com` carrying datagrams | PROTOCOL 2.3 |

The `direct-tcpip` open carries `host to connect` and `port to connect`, and RFC 4254 7.2 says the host "may be either a domain name or a numeric IP address".
Name resolution therefore happens on the side that calls `connect()`, not where the user typed the name.
The same section says these opens "MAY also be sent for ports for which no forwarding has been explicitly requested", so the receiver must decide; that is the origin of `PermitOpen`.
The `forwarded-tcpip` direction is stricter: implementations "MUST reject these messages unless they have previously requested a remote TCP/IP port forwarding with the given port number" (RFC 4254 7.2), and the client enforces this in `channel_connect_by_listen_address`, which logs `WARNING: Server requests forwarding for unknown listen_port` and refuses an unrequested open.

### Local forward, down to the system calls

1. `ssh_session2` calls `ssh_init_forwarding`, which calls `channel_setup_local_fwd_listener` for each `-L`, before any session channel exists `(ssh.c, ssh_init_forwarding)`.
2. `channel_setup_fwd_listener_tcpip` computes the bind address with `channel_fwd_bind_addr` (next section), calls `getaddrinfo` with `AI_PASSIVE` only for a wildcard bind, and then loops over every returned address `(channels.c, channel_setup_fwd_listener_tcpip)`.
3. For each address it calls `socket`, sets `SO_REUSEADDR`, sets `IPV6_V6ONLY` on an `AF_INET6` socket, calls `bind`, and calls `listen` with the backlog `SSH_LISTEN_BACKLOG`, which is 128 `(ssh.h)`.
4. Each socket becomes a channel of type `SSH_CHANNEL_PORT_LISTENER` with the TCP window and packet defaults.
5. The function returns success if at least one address bound; a `::1` that is taken next to a free `127.0.0.1` therefore does not fail the forward.
   The debug-1 line `Local forwarding listening on ADDR port N.` is printed for each address before its `bind`, so it names attempted addresses; the lab reads it only in runs where the forward then carried data.
   It is also no readiness signal: the matrix images log `::1` first, and a probe sent to `127.0.0.1` as soon as that first line appeared was sometimes refused, so the lab waits for `Entering interactive session`, which `client_loop` logs only after `ssh_session2` has run `ssh_init_forwarding` `(ssh.c, ssh_session2; clientloop.c, client_loop)`.
6. When the listener becomes readable, `channel_post_port_listener` calls `accept`, sets `TCP_NODELAY`, optionally sets `SO_KEEPALIVE`, creates a channel in state `SSH_CHANNEL_OPENING`, and `port_open_helper` sends `SSH_MSG_CHANNEL_OPEN` `direct-tcpip` whose originator fields come from `getpeername` of the accepted socket `(channels.c, channel_post_port_listener, port_open_helper)`.
7. On the server, `server_input_channel_open` dispatches to `server_request_direct_tcpip`, which refuses unless `AllowTcpForwarding` permits local forwarding, the key's `port-forwarding` flag is on, and `DisableForwarding` is off `(serverloop.c, server_request_direct_tcpip)`.
8. `channel_connect_to_port` then matches the destination against the user permissions (`permitopen`) and the administrator permissions (`PermitOpen`), and both must allow it `(channels.c, channel_connect_to_port)`.
9. `connect_to_helper` resolves the name with `getaddrinfo`, `connect_next` makes a non-blocking `socket` and `connect`, sets `TCP_NODELAY`, and the channel sits in `SSH_CHANNEL_CONNECTING` until the connect finishes `(channels.c, connect_to_helper, connect_next)`.
10. Only then does the server send `SSH_MSG_CHANNEL_OPEN_CONFIRMATION`, after `channel_post_connecting` checks `SO_ERROR` on the finished connect `(channels.c, channel_post_connecting)`; a refusal or a failed connect sends `SSH_MSG_CHANNEL_OPEN_FAILURE` with reason 1 (administratively prohibited) or 2 (connect failed) `(RFC 4254 5.1)`.
11. The client logs `channel N: open failed: REASON: MESSAGE` at INFO level and closes the accepted socket `(channels.c, channel_input_open_failure)`.

Steps 6 and 10 are the source of the most common surprise: the application's `connect()` completes against the client's listener in step 6, so a probe such as `nc -z 127.0.0.1 PORT` reports success while the target is down, and the only symptom is an EOF on the first read.
The lab proves it: with a dead target the probe connected, read `EOF`, and the client log said `connect failed: Connection refused`.

### Which address a listener binds

`channel_fwd_bind_addr` decides whether a listener is loopback, a specific address, or the wildcard, and its comment states the rule `(channels.c, channel_fwd_bind_addr)`: on the client "a specified bind address will always override gateway_ports", and on the server `GatewayPorts yes` "will override the client's specification and force a wildcard bind", while `clientspecified` "will bind to whatever address the client asked for".

The client side is the simple case.
Without a bind address a `-L` or `-D` listener is loopback, unless `GatewayPorts yes` (or `-g`) is set, which makes it a wildcard.
A bind address of `*` or an empty string is the wildcard, `localhost` is loopback on all families, and `127.0.0.1` or `::1` is exactly one family.

The server side for `-R` is where the trap lives.
When the user gives no bind address, the client does not send an empty field: `channel_rfwd_bind_host` turns "no address" into the string `localhost`, and turns `""` or `*` into the empty string `(channels.c, channel_rfwd_bind_host)`.
The server then applies its own `GatewayPorts`.
The lab measured all nine combinations on a real `sshd`, reading the server's own `Local forwarding listening on` lines:

| `GatewayPorts` on sshd | `-R` with no bind address | `-R 127.0.0.1:...` | `-R '*:...'` |
| --- | --- | --- | --- |
| `no` (default) | loopback | exactly `127.0.0.1` | loopback (the request is ignored) |
| `yes` | wildcard, client told `overridden` | wildcard, client told `overridden` | wildcard |
| `clientspecified` | loopback | exactly `127.0.0.1` | wildcard |

Two cells deserve emphasis.
With `no`, a client that asks for `*` gets a loopback listener and no error, so a script that assumed it published a service to the network fails only when a remote host tries to connect.
With `yes`, the server overrides even an explicit `127.0.0.1`, and says so only as a debug message to the client (`Forwarding listen address "127.0.0.1" overridden by server GatewayPorts`, sent with `ssh_packet_send_debug`), so a developer who wrote `127.0.0.1` to be safe has published the port to every interface.
The string `0.0.0.0` is special only for a compatibility flag `SSH_OLD_FORWARD_ADDR` set for old peers; modern clients use `*` for "all interfaces" (RFC 4254 7.1 defines `""`, `0.0.0.0`, `::`, `localhost`, `127.0.0.1`, and `::1`).

### Remote forward and port allocation

1. The client sends `SSH_MSG_GLOBAL_REQUEST` `tcpip-forward` with want-reply set, the bind host, and the port `(channels.c, channel_request_remote_forwarding)`.
2. The client does not wait: the function comments "Assume that server accepts the request", records the destination in its permission set, and the reply is handled later by `ssh_confirm_remote_forward` `(ssh.c, ssh_confirm_remote_forward)`.
3. The server refuses the request if remote forwarding is disallowed, the key forbids it, `DisableForwarding` is set, or the request has port 0 with want-reply false `(serverloop.c, server_input_global_request)`.
4. Otherwise `channel_setup_remote_fwd_listener` first applies `PermitListen` and the key's `permitlisten`, then binds as above.
5. With port 0, the server allocates one port and reuses it for every address family, and replies `SSH_MSG_REQUEST_SUCCESS` with that port as a `uint32` (RFC 4254 7.1).
   The kernel picks the number on the first address that binds (`::1` for loopback here, on macOS and in the matrix images), and sshd then binds that same number on the other family `(channels.c, channel_setup_fwd_listener_tcpip)`.
   The number is guaranteed free only on the first family: if any socket already holds it on `127.0.0.1`, that bind fails, sshd only logs `bind [127.0.0.1]:PORT: Address in use`, and the client is still told the port.
   On Linux a `::1` allocation ignores IPv4 use (with 2000 IPv4 loopback ports held, 259 of 2000 `::1` allocations were taken on `127.0.0.1`), and even a `TIME_WAIT` on `127.0.0.1:PORT` blocks sshd's `SO_REUSEADDR` bind; macOS avoided the IPv4 ports in 500 of 500 allocations.
   The lab hit this without any load: 2 of about 200 probes of `127.0.0.1` were refused, with nothing listening on the port and sshd's log showing the failed bind; each target the lab starts closes first and so leaves such a `TIME_WAIT` on its own port.
   The lab therefore probes the address sshd allocated on, read from the last `Local forwarding listening on ADDR port 0.` line before `Allocated listen port` in sshd's log.
6. The client prints `Allocated port N for remote forward to HOST:PORT` at INFO level and patches its own permission entry with the allocated port so the later `forwarded-tcpip` opens match.
7. On each remote connection the server sends `forwarded-tcpip` carrying the address that was connected, the port, and the originator; the client looks up its recorded forward and connects to the destination.

Because step 2 is asynchronous, `ExitOnForwardFailure=yes` cannot make `ssh` exit before the reply arrives.
`ssh -f` handles this by waiting: `forwarding_success` counts pending confirmations and calls `fork_postauth` only when they reach zero `(ssh.c, forwarding_success)`, which matches the `ssh(1)` text that `-f` "will wait for all remote port forwards to be successfully established before placing itself in the background".
On failure the client either calls `fatal("Error: remote port forwarding failed for listen port %d")` or, without the option, logs `Warning: remote port forwarding failed for listen port N` and keeps the connection (the lab shows the warning with exit status unaffected).

### Dynamic forwarding and SOCKS

`-D` creates the same kind of listener as `-L`, with the connect port recorded as 0, which `channel_post_port_listener` maps to state `SSH_CHANNEL_DYNAMIC` `(channels.c, channel_post_port_listener)`.
`channel_pre_dynamic` waits for 3 bytes, peeks the first, and dispatches: `0x04` goes to `channel_decode_socks4`, `0x05` to `channel_decode_socks5`, anything else marks the channel dead `(channels.c, channel_pre_dynamic)`.

What the decoders accept is narrow, and the lab asserts each limit:

- SOCKS4 needs at least 9 bytes, command `CONNECT` (1), and a user-id string of at most 1024 bytes; an address of `0.0.0.x` with `x` nonzero marks SOCKS4A and a nul-terminated host name follows `(channels.c, channel_decode_socks4)`.
- SOCKS5 accepts only the no-authentication method (`0x00`), only command `CONNECT`, and address types IPv4, domain name, and IPv6 `(channels.c, channel_socks5_check_auth, channel_decode_socks5)`.
- `BIND` and `UDP ASSOCIATE` close the connection without a reply (lab: `closed` for commands 2 and 3).
- The reply is queued in the channel output buffer and is sent only after the server confirms the channel open, so the client's SOCKS library sees the success reply only after the remote `connect()` succeeded; a refused destination produces no SOCKS reply at all, just EOF (lab: `method=0500` then `EOF`).
- The success reply reports bound address `0.0.0.0` and a bound port equal to the requested destination port (lab: `reply=0500000100000000c402` for destination port `0xc402`).
  That port echo is new in OpenSSH 10.3, whose rewritten SOCKS parser puts `dest_port` in the reply; 10.2 and older set it to 0 with the comment `/* ignored */` (`channels.c` at V_10_2_P1), so the 10.0p2 client in the matrix images replies `05000001000000000000`, and the lab asserts each by the client version.

Two consequences follow.
A SOCKS client cannot distinguish "refused", "unreachable", and "denied by `PermitOpen`", because OpenSSH never emits a SOCKS error code.
A domain name sent as SOCKS5 address type 3 (or SOCKS4A) is resolved by `sshd`, which is what you want for private DNS; curl calls this `socks5h` and its documentation says `--socks5-hostname` lets "the proxy resolve the hostname", while plain `socks5` resolves locally and leaks the name to the local resolver.

Since OpenSSH 7.6, `-R PORT` with no destination reverses the direction: the server listens, and the client acts as the SOCKS proxy for each connection, "implemented solely at the client", so the server needs no update `(OpenSSH 7.6 release notes)`.
`channel_connect_by_listen_address` sees a permission with `port_to_connect == 0` and calls `rdynamic_connect_prepare`, which sends the open confirmation before any file descriptor exists so the SOCKS header can arrive `(channels.c, rdynamic_connect_prepare)`.
`PermitRemoteOpen` constrains where that reverse proxy may connect.
The lab ran the whole path: a SOCKS5 client on the "server" side reached the target through the client, with the same `0500` method reply and `echo:hello` payload.

### `-W`, ProxyJump, and stdio forwarding

`-W host:port` connects the client's stdin and stdout to a `direct-tcpip` channel `(channels.c, channel_connect_stdio_fwd)`.
The man page says it "implies `-N`, `-T`, `ExitOnForwardFailure` and `ClearAllForwardings`", and `ssh -G -W` shows `exitonforwardfailure yes` and `clearallforwardings yes`.
`ProxyJump` is built on it: `ssh.c` composes the proxy command `ssh ... -W '[%h]:%p' JUMP`, so the jump host runs no shell and needs only `AllowTcpForwarding` for local forwarding `(ssh.c, main, the ProxyJump branch)`.
The configuration layer is the subject of [[SSH-Config-and-ProxyJump]].

### Unix-domain socket forwarding

OpenSSH 6.7 added forwarding between TCP ports and Unix sockets in either direction (release notes), with the three `@openssh.com` types in PROTOCOL 2.4.
A forwarding spec is a Unix socket if either argument contains a `/`; `ssh -F /dev/null -G -L fwd.sock:127.0.0.1:80 x` is rejected as `Bad local forwarding specification` while `-L ./fwd.sock:127.0.0.1:80` parses to `localforward ./fwd.sock [127.0.0.1]:80` (checked on the host with 10.6p2), and the lab's `unix` mode forwards through `./fwd.sock`.
`StreamLocalBindMask` defaults to `0177`, so the socket file is created `0600`; the lab showed `srw-------`.
`StreamLocalBindUnlink` defaults to `no`, so a stale socket file makes the bind fail and the forward with it; this is the usual symptom after a crashed remote forward.
`connect_to_helper` rejects a path longer than `sizeof(sun_path)` with `ENAMETOOLONG`, and that size is 104 bytes on the macOS host (measured by a C probe on this machine, and `char sun_path[104]` in the SDK's `sys/un.h`) and 108 bytes on Linux (`UNIX_PATH_MAX` in `include/uapi/linux/un.h`).
The `sshd_config(5)` option `AllowStreamLocalForwarding` is separate from `AllowTcpForwarding`, and `DisableForwarding` covers both.

### Tunnel devices with `-w`

`-w` is the only mode that forwards packets, not connections.
The client opens a tun(4) device locally, requests `tun@openssh.com` with a mode (1 point-to-point layer 3, 2 ethernet layer 2) and a remote unit (`0x7fffffff` means "any"), and the server opens its own device `(PROTOCOL 2.3, clientloop.c, client_request_tun_fwd, serverloop.c, server_request_tun)`.
Each packet travels as one channel data message: in point-to-point mode `uint32 length`, `uint32 address family` (2 for IPv4, 24 for IPv6, OpenBSD numbering), then the datagram; in ethernet mode only `uint32 length` and the frame (PROTOCOL 2.3); the channel is marked `datagram` so boundaries survive.
On Linux `sys_tun_open` opens `/dev/net/tun` and issues `TUNSETIFF` with `IFF_TUN` or `IFF_TAP` plus `IFF_NO_PI`, naming the device `tun%d` or `tap%d` `(openbsd-compat/port-net.c, sys_tun_open)`; the kernel documentation says creating a device needs `CAP_NET_ADMIN`, and persistent devices can be pre-created and owned by an unprivileged user `(tuntap.rst)`.
On OpenBSD `tun_open` opens `/dev/tunN` or `/dev/tapN` and brings the interface up with `SIOCSIFFLAGS` `(misc.c, tun_open)`.
`configure.ac` defines the FreeBSD-style code path for the Darwin target (`*-*-darwin*` sets `SSH_TUN_FREEBSD`), and `tun_open` then opens `/dev/tunN` or `/dev/tapN` `(misc.c, tun_open)`, so whether `ssh -w` works on macOS depends on such a device node existing there; the macOS host has no `/dev/tun*` or `/dev/tap*` nodes (checked with `ls /dev`, 2026-11-28), and an end-to-end `ssh -w` was not attempted.
On the server, `PermitTunnel` defaults to `no`, the device node's own permissions still apply, `tunnel="n"` in `authorized_keys` forces a unit, and the allocated device is exported to the session as `SSH_TUNNEL` (OpenSSH 7.7 release notes); on the client `%T` in `LocalCommand` names it.

### Flow control, EOF, and close

Each channel has an independent receive window.
The defaults for forwarding channels are a 32 KiB maximum packet and a window of 64 packets, 2,097,152 bytes `(channels.h, CHAN_TCP_PACKET_DEFAULT, CHAN_TCP_WINDOW_DEFAULT)`, and the lab read both numbers from `ssh -vv`: `open confirm rwindow 2097152 rmax 32768`.
The sender may not exceed the peer's window (RFC 4254 5.2), and `channel_handle_rfd` enforces it by capping the `read()` from the application socket at `remote_window` minus what is already buffered `(channels.c, channel_handle_rfd)`.
When the window is exhausted `ssh` stops reading the socket, the kernel receive buffer fills, and TCP backpressure reaches the application with no extra mechanism.
The receiver sends `SSH_MSG_CHANNEL_WINDOW_ADJUST` when its window falls below half of the maximum or when more than three packets have been consumed `(channels.c, channel_check_window)`.
A channel's throughput is therefore at most window divided by round-trip time, no matter how fast the link is (numbers section).

Closing follows RFC 4254 5.3: `SSH_MSG_CHANNEL_EOF` half-closes one direction and "the channel remains open after this message", and `SSH_MSG_CHANNEL_CLOSE` must be answered with a close before the channel number is reused.
That is why `shutdown(SHUT_WR)` on the application side reaches the target as an EOF while the reply direction keeps flowing, which request-response protocols over `nc` depend on.

### Lifecycle, supervision, and signals

- `-N` skips the remote command and `-f` backgrounds after authentication (and after the forward confirmations, with `ExitOnForwardFailure`); `-n` is implied by `-f`.
- With `-N`, `SIGTERM` is treated as a deliberate stop: `client_loop` clears the signal and sets `exit_status = 0` when the session type is none, so `kill PID; wait PID` returns 0 and logs no `Killed by signal` message, while other terminating signals log it (at `VERBOSE` level, so it shows only with `-v`) and exit with 255 `(clientloop.c, client_loop, the received_signal handling)`.
- `ssh` installs its `SIGHUP`, `SIGINT`, `SIGQUIT`, and `SIGTERM` handlers only if the signal is not already ignored (the source comment says this "matches behaviour from rsh(1)"), so a `ssh -N ... &` in a non-interactive shell, where an asynchronous list starts with `SIGINT` and `SIGQUIT` ignored, will not stop on `kill -INT`; the shell matrix measured that ignoring in dash, ksh93, bash, yash, zsh, BusyBox ash, and Debian's mksh, while posh and Alpine's mksh R59 2020 leave both at default, so there `kill -INT` does stop it (derived from `client_loop` and those matrix facts; not run end to end here) `(clientloop.c, client_loop)`.
- A running connection can be edited: `ssh -O forward -L ...` and `-O cancel` against a ControlMaster socket add and remove forwards, and `-O forward -R 0:...` prints the allocated port; the lab walked add, probe, cancel, probe, and a reverse forward on one master (details of the master in [[SSH-Multiplexing-ControlMaster]]).
- The `~C` escape command line, which adds `-L`, `-R`, `-D` and cancels with `-KL`, `-KR`, `-KD`, is off by default since OpenSSH 9.2 (`EnableEscapeCommandline` defaults to `no`).
- Liveness: `ServerAliveInterval` and `ServerAliveCountMax` probe inside the encrypted channel; `TCPKeepAlive` probes the TCP connection and is spoofable; `ClientAliveInterval` is the server-side twin; `ChannelTimeout` closes idle channels by type (`direct-tcpip`, `forwarded-tcpip`, `tun-connection`, and others) on the server.

## Numbers and limits

| Quantity | Value | Source or how obtained |
| --- | --- | --- |
| Initial window, forwarding channel | 2,097,152 bytes (64 x 32768) | `(channels.h, CHAN_TCP_WINDOW_DEFAULT)`; lab prints `rwindow 2097152` |
| Maximum packet, forwarding channel | 32,768 bytes | `(channels.h, CHAN_TCP_PACKET_DEFAULT)`; lab prints `rmax 32768` |
| Largest window a peer may advertise | 2^32 - 1 bytes | RFC 4254 5.2 |
| Packet size every implementation must accept | payload 32768, total 35000 bytes | RFC 4253 6.1 |
| Throughput ceiling of one channel at 10 ms RTT | 209,715,200 bytes/s | derived: 2,097,152 / 0.010 s |
| Same at 50 ms, 100 ms, 200 ms RTT | 41,943,040, 20,971,520, 10,485,760 bytes/s | derived: window / RTT; an upper bound, TCP and cipher limits come on top |
| Window adjust trigger | window below half of max, or more than 3 packets consumed | `(channels.c, channel_check_window)` |
| Listener backlog | 128 | `(ssh.h, SSH_LISTEN_BACKLOG)` |
| Hard limit on channels per connection | 16,384 | `(channels.h, CHANNELS_MAX_CHANNELS)` |
| Maximum channel input buffer | 16 MiB | `(channels.h, CHAN_INPUT_MAX)` |
| SOCKS4 user-id and host string cap | 1024 bytes each | `(channels.c, channel_decode_socks4)` |
| SOCKS5 domain name cap | 255 bytes | `(channels.c, channel_decode_socks5)` |
| Channel open failure reason codes | 1 prohibited, 2 connect failed, 3 unknown type, 4 resource shortage | RFC 4254 5.1 |
| `ServerAliveCountMax` default, `ServerAliveInterval` default | 3, 0 (disabled) | `ssh_config(5)`; interval 15 detects a dead peer in about 45 s |
| `ClientAliveCountMax` default | 3 | `sshd_config(5)` |
| `MaxSessions` default | 10; 0 still permits forwarding | `sshd_config(5)` |
| Linux TCP keepalive defaults | 7200 s idle, 9 probes, 75 s apart | `(ip-sysctl.rst, tcp_keepalive_*)`; worst case about 7200 + 9 x 75 = 7875 s (derived) |
| macOS TCP keepalive here | 7,200,000 ms idle, 8 probes, 75,000 ms apart | measured with `sysctl net.inet.tcp.keepidle` and neighbors on the host, 2026-11-29; about 7800 s (derived) |
| `sun_path` size | 104 bytes on the macOS host, 108 bytes on Linux | macOS measured by a C probe on this machine and `sun_path[104]` in the SDK `sys/un.h`; Linux `UNIX_PATH_MAX` 108 in `include/uapi/linux/un.h` |
| First unprivileged port, Linux | 1024 (`ip_unprivileged_port_start`) | `(ip-sysctl.rst)`; `ssh(1)` says only the superuser can forward privileged ports |
| ssh log line terminator | CR LF, even when stderr is a file | `(log.c, do_log)`; the lab hit it as a stray `\r` that broke an exact-line grep |
| Lab run, 24 tests, macOS host `sh` | all pass; per-test times 31 ms to 2.4 s | produced by the lab, 2026-11-29 |

## Portability

Two things vary: the shell that drives a tunnel from a script, and the SSH implementation at each end.
The lab drives everything from a POSIX `sh` script under `LAB_SHELL`.
On 2026-12-05 all 24 tests passed under every shell of the Alpine 3.22 and Debian 13 matrix images (OpenSSH 10.0p2) and under the macOS host shells.
Cells marked "shell matrix fact" state a fact measured there for another lab and relevant to the driver.

| Shell | What matters for a script that manages a tunnel | Evidence |
| --- | --- | --- |
| POSIX sh and macOS `/bin/sh` (bash 3.2 in POSIX mode) | `ssh -N ... &`, poll the log for readiness, `kill`, `wait` returns 0; all 24 lab tests pass | lab, macOS host, 2026-11-29 |
| macOS bash 3.2 | can print a `Terminated` job notice when a script kills its own background job; wrap cleanup in `{ ...; } 2>/dev/null`; once failed `echo` with `write error: Interrupted system call` when the `ssh` master it had just told to exit died during the write, so the driver reaps its children before printing | shell matrix fact; host matrix run, 2026-12-05 |
| current bash | a bare `wait` forgets every job, so a later `wait PID` gives 127; wait on named PIDs | shell matrix fact |
| zsh native | does not split an unquoted `$SSH_OPTS` string; `--emulate sh` does; pass options as separate quoted words; `status` is a read-only special parameter (the same value as `$?`), so the driver keeps `ssh`'s wait status in `rc` (the first version used `status` and failed under zsh with `read-only variable: status`) | shell matrix fact; lab run under zsh 5.9.2 on macOS, 2026-12-05 |
| dash | the driver avoids `$'...'`, which dash 0.5.12 lacks; no other divergence recorded against this driver | shell matrix fact, reading `sshlab.sh` |
| ksh93 | a signal-killed child gives status 256 + N, but `ssh -N` handles `SIGTERM` itself and exits 0 | shell matrix fact, `(clientloop.c, client_loop)` |
| mksh | catches `SIGTERM`, so a `kill` between `fork` and `execve` is swallowed; poll the log until `ssh` is running before killing | shell matrix fact |
| yash | a signal-killed child gives 384 + N; same `ssh -N` caveat as ksh93 | shell matrix fact |
| posh | `set -u` aborts on an empty `"$@"`, so pass `${1+"$@"}`; leaves `SIGINT` at default in asynchronous lists where other shells ignore it; no `sleep` builtin | shell matrix fact |
| BusyBox ash | the driver uses `sleep 0.1`, which is not POSIX; BusyBox 1.37.0 `sleep 0.1` exits 0 in the Alpine matrix image | `sleep` checked in the Alpine image, 2026-11-28; lab run in the shell matrix, 2026-12-05 |
| every shell | a background job's `>file` truncates only once the job is scheduled, so a driver that polls a log or port file reused from the previous run can read stale lines; `start_ssh` and `start_target` now empty the file before the fork (seen as intermittent wrong `listen=` and refused targets in the Alpine image) | shell matrix, 2026-12-05 |
| yash | a background command with a redirection that does not exec leaves a forked shell waiting for it, so `$!` names that shell; killing it orphaned the target, which kept the caller's stderr open and hung the run, so `start_target` starts the probe as `{ exec ...; } >file &` | lab run under yash in the Alpine image, 2026-12-05 |

| Implementation or platform | Forwarding behavior | Evidence |
| --- | --- | --- |
| OpenSSH on Linux, BSD, macOS | all modes above; `-w` selected per OS in `configure.ac` (Linux `SSH_TUN_LINUX`, FreeBSD, NetBSD, DragonFly, and Darwin `SSH_TUN_FREEBSD`, OpenBSD `SSH_TUN_OPENBSD`) | `(configure.ac)` |
| OpenSSH 6.7 and later | unix-socket forwarding | release notes 6.7 |
| OpenSSH 7.6 and later | `-R PORT` as a client-side SOCKS proxy, needs no server support | release notes 7.6 |
| OpenSSH 7.8 and later | `PermitListen` and `permitlisten=` | release notes 7.8 |
| OpenSSH 9.2 and later | `~C` command line off by default | release notes 9.2 |
| OpenSSH before 10.3 | the `-D` SOCKS5 success reply carries port 0, not the destination port | `channels.c` at V_10_2_P1; lab, 10.0p2 in the matrix images |
| OpenSSH before 10.6 | `ssh -G -o TCPKeepAlive=all` exits 255 with `command-line line 0: unsupported option "all".` | lab, 10.0p2 in the matrix images |
| OpenSSH 10.6 and later | `TCPKeepAlive all` reaches forwarded sockets; the LZ77 compression coder is disabled, so `Compression` is less effective | release notes 10.6; the lab's `ssh -G -o TCPKeepAlive=all` test branches on support |
| Dropbear server | `-j` disables local forwarding (including unix stream forwards), `-k` disables remote forwarding, `-a` lets remote hosts connect to forwarded ports; `authorized_keys` supports `no-port-forwarding`, `restrict`, `permitopen=`, `permitlisten=` (port only) | `(dropbear.8)` |
| Dropbear client | `-L`, `-R`, and `-B` (netcat-alike) are documented; no `-D` appears in `dbclient.1` | `(dbclient.1)` |
| GNU, BSD, BusyBox, and uutils userland | the forwards themselves use no userland tool; the lab uses `sed`, `tr`, `grep`, `cut`, and `ls` with POSIX options only | lab |

## Worked example

The lab is [lab](../labs/11-ssh-port-forwarding-and-tunnels/).
It starts a real `sshd` per connection with `sshd -i` as the `ProxyCommand` of a real `ssh`, so no daemon listens, no port is reserved for sshd, and nothing outlives the test.
A small C probe, `fwdprobe`, is the target service and the client: it echoes one line, speaks SOCKS4A and SOCKS5, and refuses cleanly.
Every scenario is a mode of `sshlab.sh`, and each prints `key=value` lines that the `.bats` file asserts exactly.

Simplified excerpt (the real `run_ssh` and `start_ssh` are in `sshlab.sh`; the lab also passes `-v` so the log shows the bound addresses):

```sh
run_ssh() {
  dir=$1; shift
  exec ssh -F /dev/null -v \
    -o "ProxyCommand=$sshd -i -f $dir/sshd_config -E $dir/sshd.log" \
    -o "IdentityFile=$dir/client_key" -o IdentitiesOnly=yes \
    -o UserKnownHostsFile=/dev/null -o StrictHostKeyChecking=no \
    -o BatchMode=yes "$@" lab-host
}
# local forward: start ssh in the background, wait until every listener is set up, probe, report
start_ssh "$dir" -N -L "${bind:+$bind:}$port:127.0.0.1:$T"
wait_for "$dir/ssh.log" 'Entering interactive session' 20
reply=$("$probe" ask 127.0.0.1 "$port" hello) || true
```

Output captured on the macOS host, 2026-11-29 (ports vary per run; the `socks` run's `c402` is the hex of that run's target port; the parenthesized annotations on the `##` headers were added by hand):

```text
## local live              (-L to a live target)
forward=echo:hello
listen=::1,127.0.0.1
openfailed=none
## local dead              (-L to a port nothing listens on)
forward=EOF
listen=::1,127.0.0.1
openfailed=connect failed: Connection refused
## local star              (-L '*:PORT:...')
forward=echo:hello
listen=::,0.0.0.0
openfailed=none
## remote gw=yes bind=127.0.0.1     (sshd GatewayPorts yes, -R 127.0.0.1:0:...)
forward=echo:hello
serverlisten=::,0.0.0.0
overridden=yes
## remote gw=no bind=*              (sshd GatewayPorts no, -R '*:0:...')
forward=echo:hello
serverlisten=::1,127.0.0.1
overridden=no
## socks
target-port-hex=c402
socks5-domain:
method=0500
reply=0500000100000000c402
echo:hello
socks4a:
reply=005a000000000000
echo:hello
socks5-dead-destination:
method=0500
EOF
socks5-bind:
closed
socks5-udp:
closed
## stdio                   (printf 'hi\n' | ssh -W)
echo:hi
## mux                     (-O forward, -O cancel, -O forward -R 0 on one master)
before=refused
after-forward=echo:hello
after-cancel=refused
rforward-port-numeric=yes
rforward=echo:hello
## unix
forward=echo:hello
mode=srw-------
## window
forward=echo:hello
rwindow 2097152 rmax 32768
## killed                  (kill -TERM an ssh -N tunnel, then wait)
wait-status=0
killed-message=no
## exitfail                (ExitOnForwardFailure yes, then no, with the port taken)
ssh=exited status=255
ssh=running
## local denied            (sshd AllowTcpForwarding no)
forward=EOF
listen=::1,127.0.0.1
openfailed=administratively prohibited: open failed
## remotedeny              (sshd AllowTcpForwarding local, client -R)
Warning: remote port forwarding failed for listen port 0
```

Run with `bats ssh-port-forwarding.bats` from the lab directory; the 24 tests passed on the macOS host (`ssh` 10.6p2 from Homebrew).
The `ssh -G` tests need only a client: they show that `-L 8080:db:5432` is parsed to a `localforward` line, that `-w 0:1` becomes `tunnel point-to-point` with `tunneldevice 0:1`, and that `-L 8080:db` is a hard `Bad local forwarding specification` error with status 255.
The lab needs `sshd`, `ssh-keygen`, and a C compiler on the machine, and fails loudly, not skips, when one is missing.

## Pitfalls

> [!warning] The local port accepts before the remote connect
> Trigger: `ssh -N -L 8080:db:5432 jump` while `db:5432` is down, then a health check `nc -z localhost 8080`.
> Symptom: the check passes, the application sees an immediate EOF or reset, and the real reason appears only in the `ssh` log as `channel N: open failed: connect failed: Connection refused`.
> Fix: health-check through the protocol, not the port (send a real request and require a reply), and run `ssh` with `-v` or a log file during bring-up; `channel_post_port_listener` calls `accept` before the open is confirmed, which is by design.

> [!warning] `GatewayPorts yes` overrides your loopback bind
> Trigger: a server with `GatewayPorts yes` and a client running `ssh -R 127.0.0.1:9000:localhost:80 host`.
> Symptom: port 9000 listens on all interfaces; the only hint is a debug-level message `Forwarding listen address "127.0.0.1" overridden by server GatewayPorts` (lab: `serverlisten=::,0.0.0.0`, `overridden=yes`).
> Fix: set `GatewayPorts clientspecified` or `no` on servers, or pin the exposure with `PermitListen`; verify with `ss -ltn` on the server (see [[ip-and-ss]]); the OpenSSH 10.6 release notes (2026-10-06) record that on platforms that do not support file descriptor passing and require root for PTY allocation (QNX 6, SCO OpenServer 5, and builds made with `--disable-fd-passing`), where the post-authentication `sshd-session` keeps root, `GatewayPorts` and `StreamLocalForwarding` are now forcibly disabled, because that process could make Unix-domain socket connections or bind low-numbered ports through `-R` as root.

> [!warning] A wildcard request under `GatewayPorts no` is ignored without an error
> Trigger: `ssh -R '*:8443:localhost:443' host` against a default `sshd`.
> Symptom: the forward is up and works from the server itself, and remote hosts cannot connect; there is no warning (lab: `serverlisten=::1,127.0.0.1`).
> Fix: decide where the policy lives; if the port must be public, set `GatewayPorts clientspecified` on that server and restrict with `PermitListen`, otherwise front it with a proper reverse proxy.

> [!warning] `ForceCommand`, `command=`, and `AllowTcpForwarding no` are not forwarding controls
> Trigger: a bastion account with `ForceCommand` or a restricted shell, forwarding left at the default `yes`.
> Symptom: users still tunnel anywhere the bastion can reach; `sshd_config(5)` says disabling TCP forwarding "does not improve security unless users are also denied shell access, as they can always install their own forwarders", and OpenSSH 10.3 added a warning to `ForceCommand` that forcing a command "doesn't automatically disable forwarding".
> Fix: use `restrict` (disables port, agent, and X11 forwarding and PTY) and re-enable only `port-forwarding,permitopen="HOST:PORT"` per key; the lab shows `restrict` and `no-port-forwarding` produce `administratively prohibited`.

> [!warning] Forwarding policy bugs have shipped, so test the control, not the keyword
> Trigger: relying on `restrict` or `DisableForwarding` to block `-w`.
> Symptom: OpenSSH 10.4 (2026-07-06) fixed `DisableForwarding=yes` not overriding `PermitTunnel=yes`, 10.5 (2026-08-11) made `restrict` apply to tunnel forwarding, and 10.6 (2026-10-06) fixed `restrict` still not being fully applied to tunnel forwarding (the notes call it separate from the problem fixed in 10.5); `PermitTunnel` is off by default, which limited the exposure.
> Fix: leave `PermitTunnel no`, keep the server current (as of 2026-11 the portable release is 10.6p2, released 2026-11-05), and add a regression test that a restricted key cannot open `-w`.

> [!warning] `ExitOnForwardFailure` is off by default
> Trigger: `ssh -N -L 5432:db:5432 jump` when port 5432 is already taken, for example by a stale tunnel.
> Symptom: `ssh` logs `Could not request local forwarding` and keeps running with no forward, so the application silently talks to whatever owns the port (lab: `ssh=running`); with the option, `ssh` exits 255.
> Fix: always pass `-o ExitOnForwardFailure=yes`, and prefer a dynamically allocated or Unix-socket endpoint over a fixed port; note the option does not cover failures of connections made over a forward, and a forward counts as established if any one address family bound.

> [!warning] SOCKS clients get no error codes and may resolve names locally
> Trigger: pointing a browser or `curl` at a `-D` port.
> Symptom: every failure is a closed connection (lab: `EOF` with no reply for a refused destination), and with `socks5://` the client resolves the name itself, leaking it and failing on private zones.
> Fix: use `socks5h://` or `--socks5-hostname`, treat EOF as the only error signal, and remember only `CONNECT` works (no UDP, no `BIND`).

> [!warning] Dead tunnels look alive for two hours
> Trigger: a laptop sleeps or a NAT drops the mapping while a tunnel is idle.
> Symptom: `TCPKeepAlive` alone waits for the OS timers, about 7200 s idle plus 9 probes at 75 s on Linux; `ssh` still shows the forward as up.
> Fix: set `ServerAliveInterval 15` and the default `ServerAliveCountMax 3` for detection in about 45 s, and let a supervisor restart the tunnel with backoff; the 8.4 release fixed a bug where traffic from a forwarding client reset the alive timer, and 7.6 fixed forwarded-port activity starving the server keepalive, so keep both ends current.

> [!warning] Exact-line greps on ssh logs fail because of CR LF
> Trigger: a script runs `ssh -v ... 2> ssh.log` and later `grep -x` or compares a captured line.
> Symptom: lines end in `\r\n` even in a file, so an equality test fails by one invisible byte (this broke two of this lab's tests until `tr -d '\r'` was added).
> Fix: strip carriage returns before comparing (`tr -d '\r'`), or match with a pattern that ignores the end of the line; the cause is `do_log` writing `"%s%s%.*s\r\n"` for `log_on_stderr` `(log.c, do_log)`.

> [!warning] Compression mixes trust domains across channels
> Trigger: `Compression yes` on a connection that carries an untrusted channel next to a sensitive one, for example a shared SOCKS proxy beside a session.
> Symptom: the OpenSSH 10.6 notes cite "Crossing the Streams: SSH Plaintext Recovery via a Common Compression Context in Multiplexed Channels" (Baumer and Brinkmann, arXiv 2609.07709): a chosen-plaintext attack through one channel can recover secrets from another because all channels share one compression dictionary.
> Fix: leave `Compression no` for any connection with forwards; 10.6 disabled the LZ77 coder, which makes `Compression` less effective in any case.

> [!warning] Tunneling TCP inside a tunnel degrades under loss
> Trigger: using `-w` or a SOCKS chain to carry TCP traffic through an `ssh` connection that is itself TCP.
> Symptom: long stalls and frequent connection aborts after packet loss, because the outer TCP backs off its retransmission timer while the inner TCP, whose timer is shorter, queues retransmissions faster than the outer one can send them, an "internal meltdown" (Titz, "Why TCP Over TCP Is A Bad Idea", read in a Wayback copy of 2016-02-01; Titz reports PPP over SSH becoming "fairly unusable" at 10 to 20 percent loss); this was not measured here.
> Fix: for a routed network use a UDP-based VPN, and use SSH forwards for individual TCP flows, where the inner connection is the only one with loss recovery above the SSH TCP connection.

## Security and robustness

- A forward gives its user the network position of the host that makes the final `connect()`: `-L` borrows `sshd`'s view of the network, `-R` borrows the client's.
  Authorization is a property of the SSH login, so grant it per key with `permitopen` and `permitlisten`, not per host.
- Layer the controls: `restrict` first, then only `port-forwarding` plus `permitopen="HOST:PORT"` for a key, `PermitListen` for remote forwards, `AllowTcpForwarding local` or `remote` when only one direction is needed, and `DisableForwarding yes` on accounts that must have none (it also covers X11, agent, tunnel, and unix-socket forwarding).
- Loopback is not per-user: any local account can connect to `127.0.0.1:PORT`.
  Use a Unix socket with `StreamLocalBindMask 0177` when the local machine is shared, and set `StreamLocalBindUnlink yes` only where you control who can create the path.
- Keep wildcard binds rare and explicit.
  `-L '*:PORT:HOST:PORT'` and `-g` expose the destination to the whole network with no authentication on the listener, because authentication applies to the SSH connection, not to clients of the listener.
- Server logs: refusals are logged at INFO, and `channel_fwd_refusal_ratelimited` demotes them to debug level after a burst and logs a summary count, so a flood of denied opens cannot drown the log.
  Raise `LogLevel` to `VERBOSE` or `DEBUG1` temporarily when auditing (the lab reads `DEBUG1` lines to see the bound addresses).
  Use `ChannelTimeout` to close idle forwards.
- Host keys still matter: the lab uses `StrictHostKeyChecking=no` and `UserKnownHostsFile=/dev/null` only because it talks to a throwaway local `sshd`; a production script must pin host keys, because a man-in-the-middle on a forward sees plaintext inside the tunnel.
- Pick ports without a race: the lab picks a free port and then binds it, which can lose a race, so production code should ask the kernel (`-R 0`, a Unix socket, or a port-0 listener it controls) and read the result.
  With `-R 0` and no bind address the port is reserved only on the first loopback family, so bind the forward to one family (`-R 127.0.0.1:0:...`) when clients will connect to `127.0.0.1`.
- Supervise, do not trust: wrap the tunnel in a supervisor that restarts with backoff, bound every wait, and tear down with `ssh -O exit` on a control socket so no orphaned `ssh` remains (the lab kills only the PIDs it started and asserts the exit status).
- Compression off, `Tunnel` off, and agent forwarding off are the safe defaults; none of them is needed for a plain port forward.

## The principal's view

The decision is whether an SSH forward is the right control plane, not how to type `-L`.
An SSH forward is excellent for ad hoc and break-glass access: one engineer, one TCP service, no new infrastructure, authentication and encryption inherited from keys or certificates, and the policy expressed in `authorized_keys` or `sshd_config`.
It is a poor foundation for steady-state access: each tunnel is a long-lived process with no central inventory, no per-flow audit beyond `sshd` logs, a single TCP connection as a failure domain, a per-channel window that caps throughput at window over RTT, and no UDP.

Choose by what has to be true after the first incident.
If the access must be revocable per person within minutes, audited per connection, and survive a laptop sleeping, move to short-lived certificates ([[SSH-Certificates]]) behind a bastion with `restrict,port-forwarding,permitopen=...`, or to an identity-aware proxy that terminates TCP and logs flows; if it is a network (several subnets, UDP, many services), use a VPN and accept its operational cost; if it is a developer reaching one database, an `ssh -J` plus a `-L` on a bastion with `PermitOpen` is the cheapest correct answer.
The trade-off is operational cost against blast radius: forwards are cheap to start and expensive to inventory.

Keep the shell for the small case: a script that starts one or two tunnels, waits for readiness by polling a log or a socket, and cleans up with a trap is fine, and the lab is that script.
Past a handful of tunnels, per-tunnel health checks, backoff, and inventory, move the logic into a service (a systemd unit per tunnel or a program using an SSH library) and keep policy in `sshd_config`, where it is enforced regardless of what the client script does.

## Interview questions

> [!question] L5: Why does the health check `nc -z localhost 8080` return 0 for a forward made with `ssh -N -L 8080:db:5432 jump` while the database is down, and what does the application see?
>
> > [!success]- Answer
> > The `ssh` client owns the listener on port 8080 and calls `accept` as soon as the application connects, so the TCP handshake with the listener always succeeds.
> > Only afterwards does it send a `direct-tcpip` channel open, and `sshd` performs the `connect()` to `db:5432`.
> > If that fails, `sshd` returns `SSH_MSG_CHANNEL_OPEN_FAILURE` with reason 2 and `ssh` closes the accepted socket, so the application sees an immediate EOF or reset and the log says `open failed: connect failed: Connection refused`.
> >
> > Follow-up: How would you health-check a forward correctly?

> [!question] L5: What is the difference between `-L`, `-R`, and `-D`, in terms of which side listens and which side connects?
>
> > [!success]- Answer
> > With `-L` the client listens and the server makes the final connection, using a `direct-tcpip` channel.
> > With `-R` the server listens, after a `tcpip-forward` request, and the client makes the final connection, using a `forwarded-tcpip` channel.
> > With `-D` the client listens like `-L`, but the destination comes from a SOCKS4, SOCKS4A, or SOCKS5 `CONNECT` header, so one listener serves many destinations.
> >
> > Follow-up: Which of the three lets the remote machine reach a service that is only reachable from your laptop?

> [!question] L6: Predict the output: with `GatewayPorts yes` on the server, which addresses does `ssh -N -R 127.0.0.1:9000:localhost:80 host` listen on, and what does the client learn?
>
> > [!success]- Answer
> > The server listens on the wildcard addresses (`0.0.0.0` and `::` in the lab), not on `127.0.0.1`.
> > `channel_fwd_bind_addr` forces a wildcard bind whenever `gateway_ports` is 1 on the server, regardless of the address the client asked for.
> > The only signal to the client is a debug message, `Forwarding listen address "127.0.0.1" overridden by server GatewayPorts`, visible with `-v`.
> >
> > Follow-up: Which `GatewayPorts` value would have honored `127.0.0.1`, and what would it do with `-R '*:9000:...'`?

> [!question] L6: Why does `AllowTcpForwarding no` not stop a user who has shell access, and what controls actually bound what a key can forward?
>
> > [!success]- Answer
> > A user with a shell can run their own forwarder (a `socat` relay or another `ssh`), so disabling the SSH feature does not remove the capability, as `sshd_config(5)` states.
> > The controls that bound a key are `restrict` plus an explicit `port-forwarding` and `permitopen="HOST:PORT"` in `authorized_keys`, `PermitOpen` and `PermitListen` in `sshd_config`, and network egress policy on the server.
> > Denying shell access with `restrict`, `no-pty`, and a forced command removes the user's ability to improvise.
> >
> > Follow-up: Can a key with `command="/bin/true"` but no `restrict` still forward?

> [!question] L6: Debug this script, which sets up a tunnel, runs a query, and tears down.
>
> ```sh
> ssh -f -N -L 5432:db:5432 bastion
> psql -h localhost -p 5432 -c 'select 1'
> kill $!
> ```
>
> > [!success]- Answer
> > Three bugs.
> > `ssh -f` forks itself after authentication, so `$!` is not the tunnel's PID (it is empty or an earlier job), and `kill $!` leaves the tunnel running.
> > There is no `ExitOnForwardFailure`, so if port 5432 is already taken `ssh` keeps running without a forward and `psql` talks to whatever owns the port.
> > There is no readiness or liveness handling, so a transient failure leaves a stale listener behind.
> > Fix: use a control socket, `ssh -M -S "$sock" -f -N -o ExitOnForwardFailure=yes -L ... bastion`, run the query, and finish with `ssh -S "$sock" -O exit bastion` in a trap; prefer a port the kernel allocates or a Unix socket.
> >
> > Follow-up: What changes if the forward is `-R 0:localhost:5432` and you need the allocated port?

> [!question] L6: Why does one forwarded connection top out far below the link speed on a long-latency path, and how would you measure and fix it?
>
> > [!success]- Answer
> > Each channel has a receive window of 2 MiB (64 packets of 32 KiB), and the sender stops when the window is used up, so throughput is at most window divided by round-trip time: about 21 MB/s at 100 ms, whatever the link speed.
> > `channel_handle_rfd` stops reading the application socket when the window is empty, so TCP backpressure reaches the sender.
> > Measure with a single large transfer through the forward and compare it with the same transfer over parallel connections; if parallel flows scale, the per-channel window is the limit.
> > Fix by using several forwarded connections in parallel, or by choosing a tool whose window is configurable (Dropbear exposes `-W`), or by not tunneling bulk data.
> >
> > Follow-up: Does `-C` compression help here, and what does the OpenSSH 10.6 security note say about it?

> [!question] L6: Why does a SOCKS5 client behind `ssh -D` see only a closed connection for every failure, and how do you make its DNS private?
>
> > [!success]- Answer
> > OpenSSH never emits a SOCKS error reply; it queues the success reply and flushes it only after the channel open is confirmed, so a refused or denied destination gives plain EOF.
> > Only `CONNECT` is supported, with no authentication, so `BIND` and `UDP ASSOCIATE` close the connection with no reply.
> > Send the host name to the proxy (`socks5h://` or `--socks5-hostname` in curl), so `sshd` resolves it on its side; with `socks5://` the client resolves it locally.
> >
> > Follow-up: How would you restrict where a reverse SOCKS proxy made with `-R PORT` may connect?

> [!question] L7+: How would you design access for 200 engineers to private databases through a bastion, covering `sshd_config`, `authorized_keys` or certificates, and what you refuse to build?
>
> > [!success]- Answer
> > Use short-lived user certificates so access expires without key cleanup, and put the policy in the certificate or the bastion's `AuthorizedPrincipalsFile` mapping: `restrict`, `port-forwarding`, and `permitopen` for the allowed database hosts and ports.
> > In `sshd_config` set `AllowTcpForwarding local`, `PermitTunnel no`, `GatewayPorts no`, `PermitOpen` as an administrator-wide ceiling, `ChannelTimeout` and `ClientAliveInterval` for idle forwards, and `LogLevel VERBOSE` shipped to a central store so each `direct-tcpip` open is attributable.
> > Refuse standing tunnels, shared accounts, `-w` and wildcard binds, and shell access on the bastion, because any of them lets a user bypass the per-key policy.
> > If the traffic is high volume or needs per-query audit, graduate to an identity-aware proxy or database gateway, since SSH forwards give connection-level logs only.
> >
> > Follow-up: How do you prove the policy holds after an upgrade, given that `restrict` once failed to cover `-w`?

> [!question] L7+: When would you refuse to build a VPN out of `ssh -w`, and what are the specific failure modes?
>
> > [!success]- Answer
> > Refuse it for anything beyond a short-lived lab link.
> > It needs a tun device and privilege on both ends (`CAP_NET_ADMIN` or a pre-created device on Linux, `PermitTunnel` on the server, and a device node you may open), and each packet becomes a channel message over a single TCP connection.
> > Loss in the outer TCP stalls every inner flow together, and the inner TCP's congestion control interacts with the outer one (engineering reasoning, not measured here).
> > There is no UDP-native transport, no roaming, and policy bugs in this path have shipped (10.4 and 10.6 notes), so use WireGuard or another purpose-built VPN.
> >
> > Follow-up: What would you still use `-w` for?

## Related

Prerequisites: [[SSH-Multiplexing-ControlMaster]]

Next: [[SSH-Certificates]]

See also: [[SSH-In-Depth-Keys-Forwarding-Certificates-and-FIDO2]], [[ssh-agent-and-Forwarding]], [[SSH-Config-and-ProxyJump]], [[netcat-and-socat]], [[ip-and-ss]], [[Background-Jobs-and-wait]], [[Exit-Status-and-Wait-Status]]

## Further reading

- RFC 4254, sections 5 and 7 (https://www.rfc-editor.org/rfc/rfc4254.txt): the channel, window, and port-forwarding messages this note describes, with the `MUST` and `MAY` language quoted above.
- RFC 4251, section 9.5.2 (https://www.rfc-editor.org/rfc/rfc4251.txt): the architecture document's security warning about proxy forwarding and who may target which ports.
- OpenSSH `PROTOCOL`, sections 2.3 and 2.4 (https://raw.githubusercontent.com/openssh/openssh-portable/master/PROTOCOL): the `tun@openssh.com` and streamlocal extensions as wire formats.
- OpenSSH `channels.c` (https://raw.githubusercontent.com/openssh/openssh-portable/master/channels.c): `channel_fwd_bind_addr`, `channel_setup_fwd_listener_tcpip`, `channel_decode_socks5`, and `channel_check_window` are the whole forwarding implementation in one file.
- `ssh(1)`, `ssh_config(5)`, `sshd_config(5)`, and `sshd(8)` (same repository): the option semantics, including `GatewayPorts`, `PermitOpen`, `PermitListen`, `restrict`, and `ExitOnForwardFailure`.
- OpenSSH release notes (https://www.openssh.com/releasenotes.html): dated history of every forwarding feature and fix cited here, including the 10.6 compression change.
- Linux `tuntap.rst` (https://raw.githubusercontent.com/torvalds/linux/master/Documentation/networking/tuntap.rst): why `-w` needs `CAP_NET_ADMIN` or a pre-created device.
- Linux `ip-sysctl.rst` (https://raw.githubusercontent.com/torvalds/linux/master/Documentation/networking/ip-sysctl.rst): the TCP keepalive and unprivileged-port defaults used in the numbers table.
- Dropbear manuals `dropbear.8` and `dbclient.1` (https://github.com/mkj/dropbear): the forwarding controls of the other widely deployed SSH implementation.
