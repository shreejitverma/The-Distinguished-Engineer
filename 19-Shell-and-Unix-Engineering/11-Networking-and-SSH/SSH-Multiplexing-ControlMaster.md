---
type: concept
track: [sde, distinguished, cloud-ai]
level:
status: solid
last_reviewed:
sources:
  - "https://raw.githubusercontent.com/openssh/openssh-portable/master/PROTOCOL.mux"
  - "https://raw.githubusercontent.com/openssh/openssh-portable/master/mux.c"
  - "https://raw.githubusercontent.com/openssh/openssh-portable/master/ssh.c"
  - "https://raw.githubusercontent.com/openssh/openssh-portable/master/clientloop.c"
  - "https://raw.githubusercontent.com/openssh/openssh-portable/master/clientloop.h"
  - "https://raw.githubusercontent.com/openssh/openssh-portable/master/channels.c"
  - "https://raw.githubusercontent.com/openssh/openssh-portable/master/readconf.c"
  - "https://raw.githubusercontent.com/openssh/openssh-portable/master/misc.c"
  - "https://raw.githubusercontent.com/openssh/openssh-portable/master/sshconnect.c"
  - "https://raw.githubusercontent.com/openssh/openssh-portable/master/monitor_fdpass.c"
  - "https://man.openbsd.org/ssh_config"
  - "https://man.openbsd.org/ssh"
  - "https://man.openbsd.org/sshd_config"
  - "https://www.openssh.com/releasenotes.html"
  - "https://pubs.opengroup.org/onlinepubs/9799919799/basedefs/sys_un.h.html"
  - "https://pubs.opengroup.org/onlinepubs/9799919799/functions/bind.html"
  - "https://man7.org/linux/man-pages/man7/unix.7.html"
  - "https://man.archlinux.org/man/dbclient.1.en"
  - "https://docs.ansible.com/ansible/latest/collections/ansible/builtin/ssh_connection.html"
  - "https://nvd.nist.gov/vuln/detail/CVE-2026-73282"
  - "https://www.rfc-editor.org/rfc/rfc4254.txt"
  - "https://www.rfc-editor.org/rfc/rfc9293.txt"
---

# SSH Multiplexing with ControlMaster

> [!summary] Claim
> One authenticated SSH transport can carry many sessions because a master `ssh` process owns the TCP connection and hands each later `ssh` invocation a channel over a private Unix socket, and the price is that the socket becomes a bearer credential for the whole connection.

Part of [Networking and SSH from the Shell](README.md) in [Shell and Unix Engineering](../README.md).

## TL;DR

- Mechanism: the master `ssh` listens on a Unix socket named by `ControlPath`; a later `ssh` with the same path connects to it, passes its stdin, stdout and stderr as file descriptors, and the master opens a new SSH `session` channel on the transport it already has.
- Rule: derive the socket name from everything that identifies the connection (`%C`, or `%h`, `%p` and `%r`), keep it in a private directory, and keep the whole path at most `sizeof(sun_path) - 18` bytes (86 on macOS, 90 on Linux) because the master binds a 17-byte-longer temporary name first.
- Trap: a client that finds a master ignores its own connection options, so `-l`, `-p` and `IdentityFile` silently do nothing, and a session the server refuses falls back to a brand-new TCP connection instead of failing.
- Portability fact: this is OpenSSH behavior, not POSIX or shell behavior; `sun_path` is 108 bytes on Linux and 104 on macOS (measured), POSIX only promises 92, and the Dropbear `dbclient` manual page documents no connection sharing.
- When not to use it: bulk transfers that must not share a TCP window with interactive work, hosts where other users can reach the socket directory, connections with `Compression yes` mixed with untrusted channels, and any flow where a stale master would be worse than a slow connect.

## Mental model

```mermaid
flowchart LR
  subgraph local["local host"]
    M["master ssh<br/>owns TCP and keys"]
    S(["ControlPath socket<br/>mode 0600"])
    C1["client ssh 2<br/>passenger"]
    C2["client ssh 3<br/>passenger"]
  end
  subgraph remote["remote host"]
    D["one sshd connection<br/>MaxSessions bound"]
    SH1["session channel 0"]
    SH2["session channel 1"]
    SH3["session channel 2"]
  end
  M -- "listen, link into place" --> S
  C1 -- "connect, hello, NEW_SESSION,<br/>3 fds via SCM_RIGHTS" --> S
  C2 -- "connect, hello, NEW_SESSION,<br/>3 fds via SCM_RIGHTS" --> S
  S --> M
  M == "one encrypted transport" ==> D
  D --> SH1
  D --> SH2
  D --> SH3
```

The master process authenticates once, binds the control socket, and then runs an ordinary SSH client loop in which the socket is just one more channel.
Each later `ssh` finds the socket, exchanges a hello, and sends a `MUX_C_NEW_SESSION` request followed by its three standard descriptors as ancillary data on the Unix socket.
The master opens a `session` channel on the existing transport and shovels bytes between the passed descriptors and that channel, so the passenger does no cryptography and no authentication.
The remote `sshd` sees one TCP connection with several session channels, which is why `MaxSessions` on the server bounds how many passengers one master can carry.

## How it works

### Master side: where the socket comes from

Three keywords and two flags select the role (`ssh_config(5)`, `ssh(1)`):

- `ControlPath` names the socket, or `none` to disable sharing.
- `ControlMaster` is `no` (the default), `yes`, `ask`, `auto` or `autoask`.
  `auto` and `autoask` are the opportunistic forms: try an existing master, otherwise become one.
- `ControlPersist` keeps the master in the background after its first client leaves.
- `-M` is `ControlMaster yes` and repeating it (`-MM`) is `ask`; `-S path` is `ControlPath`.

The listener is created late.
In `ssh_session2` the call to `muxserver_listen` comes after authentication and forwarding setup, so a socket on disk implies a master that has already authenticated (`openssh-portable ssh.c, ssh_session2`).
`muxserver_listen` in `mux.c` does not bind the final name.
It builds `<ControlPath>.<16 random alphanumerics>`, sets `umask(0177)`, calls `unix_listener(path, 64, 0)` (backlog 64), and then calls `link(temporary, final)` and unlinks the temporary name (`openssh-portable mux.c, muxserver_listen`).
Two facts from the standards explain the dance.
`bind()` on a pathname that already names a file, "including a symbolic link", must be treated as address in use (POSIX.1-2024 XSH `bind()`), so a stale socket always blocks a bind to the final name.
And a bound-but-not-yet-listening socket at the final name would let a client connect and hang, so the code makes the name appear only once it is ready.
`link()` fails with `EEXIST` if another master won the race, in which case this process logs `ControlSocket %s already exists, disabling multiplexing`, removes its temporary name, and carries on as an ordinary non-master connection.
The `umask(0177)` makes the socket mode `srw-------`, which the lab asserts.

The temporary name costs 17 extra bytes (`.` plus 16 characters).
The path must therefore fit in `sizeof(sun_path)` after that suffix, which the lab proves with a path of exactly `size - 18` bytes working and `size - 17` failing after authentication.

The master registers the socket as a channel of type `SSH_CHANNEL_MUX_LISTENER` in the same channel table that carries SSH channels, so socket I/O, session I/O and forwarded ports are all serviced by the same client loop (`mux.c, muxserver_listen`).

### Client side: what a multiplexed `ssh` skips

In `ssh.c` the call `muxclient(options.control_path)` runs immediately after option processing and before `load_public_identity_files`, name resolution and `connect`.
If it returns a socket descriptor (only in `-O proxy` mode) the code jumps to `skip_connect`.
For the normal passenger case `muxclient` handles the whole session and `exit`s, and on any failure it returns -1 and the ordinary connection path continues.
Consequences you can measure:

- No private key is read, no DNS lookup is made and no key exchange happens, so a bogus `-i` or `-l` cannot affect a multiplexed run (lab test `a client -l is ignored by the master`).
  The one exception is `CanonicalizeHostname`, whose lookups run earlier in `main`, before the `muxclient` call (`ssh.c`).
- The configuration files are still parsed in full, so `Match exec` commands still run for every invocation.
- The connection-defining options of the client are discarded; only per-session options (command, tty, `-A`, `-X`, environment, escape character) travel in the request.

`muxclient` opens `socket(PF_UNIX, SOCK_STREAM, 0)` and `connect()`s.
Before that it copies the path into `sun_path` with `strlcpy` and calls `fatal("ControlPath too long ('%s' >= %u bytes)")` if it does not fit, so the client-side limit is `sizeof(sun_path) - 1` bytes while the master-side limit is 17 bytes lower.
When `connect()` fails the outcome depends on the command and the mode:

| Situation | Behavior (`mux.c, muxclient`) |
| --- | --- |
| `-O` command, any connect error | `fatal("Control socket connect(%.100s): ...")`, exit 255; the path is truncated to 100 characters |
| session, `ENOENT` | debug message only, then a normal connection |
| session, `ECONNREFUSED`, `ControlMaster` is `auto` or `autoask` | `Stale control socket %.100s, unlinking`, then this process becomes the new master |
| session, `ECONNREFUSED`, `ControlMaster no` | an `error()` line on every run, socket left in place, then a direct connection |
| other errno | `error()` and a direct connection |
| `ControlMaster yes` or `ask` | `muxclient` returns at once without connecting (`default: return -1` in its switch), so an existing socket is never reused or unlinked; the new master later logs `ControlSocket ... already exists, disabling multiplexing` and runs unshared (lab test `ControlMaster yes never reuses an existing socket`) |

The timeout in `ConnectTimeout` applies only to the hello exchange on the socket (`mux.c: "Timeout on initial connection only"`; OpenSSH release notes, section "Changes since OpenSSH 9.3p2").

### The wire protocol (version 4)

`PROTOCOL.mux` (`$OpenBSD: PROTOCOL.mux,v 1.14 2024/01/08`) defines framing: every packet is a big-endian `uint32` length followed by that many bytes, the first of which is a `uint32` message type.
Requests carry a `uint32` request id that the master echoes as the "client request id" in the reply.
The protocol version in `clientloop.h` is `#define SSHMUX_VER 4`.

Neither side waits for the other.
The master sends its hello as soon as it accepts the connection: `channel_post_mux_listener` in `channels.c` creates the `mux-control` channel and immediately calls its read callback "to establish state", and the first call of `mux_master_read_cb` takes the branch `if (c->mux_ctx == NULL)`, which queues `MUX_MSG_HELLO`, version 4, and the extension pair `info`, `0`, then returns without reading client input (`openssh-portable channels.c, channel_post_mux_listener`; `mux.c, mux_master_read_cb`).
The `info` pair is new in OpenSSH 10.3, with `-O conninfo` and `-O channels`; a 10.2 or older master sends a bare hello with no extensions (`/* no extensions */` in `mux.c` at V_10_2_P1), which the lab's client prints as `extension=none` against the 10.0p2 master of the matrix images.
A probe that connected to a real OpenSSH 10.6p2 master and sent nothing received those 25 bytes (length 21, type `0x00000001`, version 4, `info`, `0`) within the first read, measured 2026-11-28 on macOS arm64.
This matches `PROTOCOL.mux`, which says "the first action of each is send a hello", so a client may send its own hello first, as the lab's hand-written client does, or read the master's first; the order on the wire does not matter.
A version mismatch makes the master log `unsupported multiplexing protocol version` and close the connection (`mux_master_process_hello` returns -1); the lab's `badver` probe sees EOF and the master keeps running.

The message set (from `PROTOCOL.mux` section 11 and `mux.c`):

| Type | Value | Meaning |
| --- | --- | --- |
| `MUX_MSG_HELLO` | `0x00000001` | version and optional extension pairs |
| `MUX_C_NEW_SESSION` | `0x10000002` | passenger session; three fds follow |
| `MUX_C_ALIVE_CHECK` | `0x10000004` | reply `MUX_S_ALIVE` carries the master pid |
| `MUX_C_TERMINATE` | `0x10000005` | `-O exit` |
| `MUX_C_OPEN_FWD`, `MUX_C_CLOSE_FWD` | `0x10000006`, `0x10000007` | `-O forward`, `-O cancel` |
| `MUX_C_NEW_STDIO_FWD` | `0x10000008` | `ssh -W` through the master |
| `MUX_C_STOP_LISTENING` | `0x10000009` | `-O stop` |
| `MUX_C_PROXY` | `0x1000000f` | `-O proxy`, defined in `mux.c` but not listed in section 11 of the document |
| `MUX_C_EXT_INFO` | `0x20000001` | `-O conninfo`, `-O channels`, needs the `info` extension |
| `MUX_S_OK` ... `MUX_S_TTY_ALLOC_FAIL` | `0x80000001` to `0x80000008` | replies |

The `MUX_S_ALIVE` reply is built from `getpid()` and nothing else (`mux_master_process_alive_check`), so `ssh -O check` proves that the master process exists and the socket works, not that the TCP connection to the server is alive.

A session request is a `MUX_C_NEW_SESSION` packet with the fields `reserved`, tty flag, X11 flag, agent flag, subsystem flag, escape character, `$TERM`, command string and up to 4096 environment strings (`#define MUX_MAX_ENV_VARS 4096`).
The client then calls `mm_send_fd` three times, once each for stdin, stdout and stderr; `mm_send_fd` in `monitor_fdpass.c` uses `sendmsg()` with a control message of type `SCM_RIGHTS`.
The master replies `MUX_S_SESSION_OPENED` with a session id, and when the remote command ends it sends `MUX_S_EXIT_MESSAGE` with the exit value.
The client exits with that value and defaults to 255 if the master vanishes before sending one (`mux_client_request_session`: `exitval = 255`, "Control master terminated unexpectedly").
The lab shows both: exit status 7 propagates, and `-O exit` against a running session produces 255.
Only one session can hang off a single mux connection: a second `NEW_SESSION` on the same connection is answered `Multiple sessions not supported` (`mux.c`, `XXX support multiple child sessions in future`), so concurrency means several client connections, not several requests per connection.

`PROTOCOL.mux` describes a second mode that avoids descriptor passing.
A `MUX_C_PROXY` client turns the Unix socket into an unencrypted SSH connection-protocol stream, with the master translating channel numbers (`ssh -O proxy`, added in the release notes section "Changes since OpenSSH 7.3", "inspired by the version in PuTTY").
The release notes say this allows running the multiplexing client on systems without descriptor passing, and potentially on a different machine over a forwarded socket.
The master refuses proxy mode when the host key was not trusted (`hostkey_untrusted`) and asks the user first in `ask` modes.

### Session lifetime inside the master

A multiplexed session is a `session` channel in the master's SSH connection.
`sshd` caps open sessions per connection with `MaxSessions` (default 10 per `sshd_config(5)`; 1 disables multiplexing, 0 allows only forwarding).
When the open is refused, the master answers the passenger `MUX_S_FAILURE` with the text `Session open refused by peer`, and `mux_client_request_session` prints `mux_client_request_session: session request failed: ...` and returns -1.
`muxclient` then returns -1 too, so the passenger proceeds to connect on its own.
The lab proves this with `MaxSessions 2`: two long sessions fill the master, the third command still prints its output and exits 0, the refusal line is on stderr, and `sshd` logs a second authenticated connection.

Ordinary (non-master) clients tell the server `no-more-sessions@openssh.com` after opening their one session when `ControlMaster` is `no` (`ssh.c, ssh_session2`), which is a server-side hardening that a master must not apply because it will open more sessions later.

The master's own foreground client behaves like any other client with one addition: it does not exit until every passenger channel has closed.
The lab shows a master whose command finishes after about 2 seconds staying alive until a 6-second passenger ends, with both clients reporting status 0.
This is the origin of the familiar "my first terminal will not close" symptom.

### `ControlPersist`: how the master leaves the foreground

With `ControlPersist` and a working listener, `ssh_session2` overrides the master's own session: it sets `stdin_null`, `session_type = SESSION_TYPE_NONE`, `tty_flag = 0` and `fork_after_authentication = 1`, and remembers the original values.
After authentication `control_persist_detach` in `ssh.c` calls `fork()`.
The child continues the main loop as the master: it redirects standard input and output to `/dev/null` (and standard error too, unless debug output goes to stderr) with `stdfd_devnull`, then calls `daemon(1, 1)`.
The parent restores the saved flags, closes its copy of the listener, sets `control_master = SSHCTL_MASTER_NO` and calls `muxclient`, so the command you typed runs as an ordinary passenger of the child (`ssh.c, control_persist_detach`).
Authentication therefore happens in the foreground, where passphrase and `ssh-askpass` prompts work, and only the established connection is backgrounded.

The idle timer lives in `clientloop.c`.
`set_control_persist_exit_time` returns "not using a timeout" when the master is not persistent or the timeout is 0; if any channel is still open (`channel_still_open`) it cancels the deadline; otherwise it sets `control_persist_exit_time = monotime() + timeout` once, when the last client closed.
The main loop breaks with `ControlPersist timeout expired` when `monotime()` passes the deadline.
`ControlPersist yes` or `0` means no deadline; a number accepts the time formats of `sshd_config(5)`, so `ControlPersist 10m` is 600 seconds (the lab checks `ssh -G` prints `controlpersist 600`).
The lab shows `ControlPersist=5` ending the idle master by itself and removing the socket.

`ssh -O stop` calls `client_stop_mux`, which unlinks the socket and, when the process is a `ControlPersist` master or has no shell (`-N`), sets `session_closed`.
The effect is that an idle persistent master exits at once, and a busy one exits when its last channel closes; it does not linger without a socket.
Both cases are lab tests.
`-O exit` is different: `mux_master_process_terminate` sets `quit_pending`, and the master tears down its sessions, so passengers get status 255.

### `ControlPath` tokens and the `%C` hash

`ControlPath` accepts `~`, environment variables and the tokens `%%`, `%C`, `%d`, `%h`, `%i`, `%j`, `%k`, `%L`, `%l`, `%n`, `%p`, `%r` and `%u` (`ssh_config(5)`, TOKENS).
The manual recommends including at least `%h`, `%p` and `%r`, or `%C`, so that a socket identifies one (host, port, user) triple.
`%C` was added in the release notes section "Changes since OpenSSH 6.6" to avoid "miserly pathname limits for Unix domain sockets".
It is the SHA-1 of the connection fields as 40 hexadecimal characters, computed in `ssh_connection_hash` in `readconf.c` over local host (`%l`), remote host, port, remote user and jump host (`%j`).
The two releases of that function differ in how the fields are delimited:

- The development source fetched on 2026-11-28 hashes each field together with its terminating NUL, with a comment that otherwise host `10.0.0.1` port `2222` and host `10.0.0.12` port `222` would hash identically.
- The installed release, OpenSSH 10.6p2, produces the hash of the plain concatenation: the lab computes SHA-1 of `Mac` + `example.test` + `2222` + `bob` and gets exactly what `ssh -G` prints for `%C`, on this host.

The lab therefore accepts either form and asserts that one of them matches, that the result is 40 hex digits, and that changing the port changes the hash.
The current manual page already says "delimited concatenation".
Treat the exact byte layout as an implementation detail; what matters is that two connection tuples that differ in any field get different sockets.

## Numbers and limits

| Quantity | Value | Source |
| --- | --- | --- |
| `sizeof(sun_path)`, POSIX minimum | at least 92 bytes | POSIX.1-2024 XBD `<sys/un.h>` |
| `sizeof(sun_path)`, Linux | 108 bytes | `unix(7)`, fetched 2026-11-28; measured with the lab's `sunpath.c` under glibc (Debian 13) and musl (Alpine 3.22), 2026-11-28 |
| `sizeof(sun_path)`, macOS arm64 | 104 bytes | measured, lab `sunpath.c`, Darwin arm64, 2026-11-28 |
| Longest `ControlPath` a client accepts | `sizeof(sun_path) - 1` | `mux.c, muxclient`; lab test 1 |
| Longest `ControlPath` a master can bind | `sizeof(sun_path) - 18` (86 on macOS, 90 on Linux by arithmetic) | `mux.c, muxserver_listen` temporary name; lab test `a master needs a ControlPath 17 bytes shorter` (macOS) |
| Characters of the path shown in `connect()` errors | 100 | `mux.c`, format `%.100s`; lab test 1 |
| Listen backlog of the control socket | 64 | `mux.c, muxserver_listen` |
| Control socket mode | `0600` (`umask(0177)`) | `mux.c`; lab asserts `srw-------` |
| Mux protocol version | 4 | `clientloop.h`, `PROTOCOL.mux`; lab reads it off the wire |
| Environment strings per session request | 4096 | `mux.c, MUX_MAX_ENV_VARS` |
| `%C` length | 40 hex digits (SHA-1) | lab test, `readconf.c` |
| Sessions per server connection | `MaxSessions`, default 10 | `sshd_config(5)`; lab uses 2 |
| Session requests per mux client connection | 1 | `mux.c`, `Multiple sessions not supported` |
| `ssh -O exit` effect on running sessions | passengers exit 255 | lab test |
| Cost of `ssh host true`, direct vs multiplexed | 65.6 to 67.7 ms vs 14.3 to 15.1 ms per call, 3 runs of n = 30 each | measured 2026-11-29 with the lab's private `sshd`, loopback, macOS arm64, OpenSSH 10.6p2, includes a `sh` loop and process start; an earlier single run gave 75.5 vs 23.6 ms; not representative of a WAN |
| Lab wall time | 25 tests in 23.5 s under macOS `sh` | measured 2026-11-29 |

The direct-versus-multiplexed figure isolates only the loopback cost of key exchange, authentication and process startup, because there is no round-trip time to save.
Over a real path the saved work additionally includes the TCP handshake and every network round trip of the SSH key exchange and user authentication.
I did not measure that and do not state a number for it.

## Portability

| Implementation or shell | Fact | Evidence |
| --- | --- | --- |
| OpenSSH 10.6p2 (Homebrew, macOS arm64) | Every lab test passes: socket mode, `-O` commands, persist timers, protocol version 4, `%C` | lab run 2026-11-29, 25 of 25 in one full run |
| Apple `/usr/bin/ssh` | `OpenSSH_10.5p1, LibreSSL 3.3.6`; same upstream mux code, lab not run against it | `ssh -V` measured |
| OpenSSH on Linux | `sun_path` is 108, so the master limit is 90 | `unix(7)` and `sunpath.c` measured 108 on Debian 13 and Alpine 3.22; the limit is arithmetic from `mux.c` |
| OpenSSH 10.0p2 (Alpine 3.22 and Debian 13 matrix images) | every lab test passes; the master's hello carries no `info` extension | shell matrix, 2026-12-05, 25 of 25 under every shell of both images |
| OpenSSH releases before 6.7 | no `%C`; sockets named with `%h-%p-%r` risk the path limit | release notes, "Changes since OpenSSH 6.6" |
| OpenSSH before 5.9 | no `-O stop` | release notes, "Changes since OpenSSH 5.8" |
| OpenSSH before 7.4 | no `-O proxy` | release notes, "Changes since OpenSSH 7.3" |
| OpenSSH before 10.3 | no `-O conninfo` or `-O channels`, and the master's hello carries no `info` extension | release notes, "Changes since OpenSSH 10.2"; `mux.c` at V_10_2_P1; lab, 10.0p2 in the matrix images |
| Dropbear `dbclient` | its manual page lists no connection-sharing or control-socket option | fetched page, no match for "multiplex", "share" or "control" |
| Ansible `ssh` connection plugin | default `ssh_args` is `-C -o ControlMaster=auto -o ControlPersist=60s`; `control_path_dir` defaults to `~/.ansible/cp` and `control_path` is a generated hash | Ansible documentation, fetched 2026-11-28 |
| POSIX | specifies the socket pathname size only as at least 92 bytes; `ssh` and its protocol are not in POSIX | POSIX.1-2024 `<sys/un.h>` |
| POSIX sh, macOS `/bin/sh` (bash 3.2.57 in POSIX mode) | the lab scripts and `.bats` files pass | lab run 2026-11-28 |
| dash, bash 3.2 to 5.3, zsh native and `--emulate sh`, ksh93, mksh, yash, posh, BusyBox ash | `ssh` behavior does not depend on the shell, but launching it in the background does: yash keeps a forked shell waiting for `"$sshd" -D ... >log &` with a saved copy of its own stdout, and the background subshell of yash and Debian's mksh keeps one too, so a bats `run` that reads the launching shell's output waited for the whole job (the suite was killed after 600 s, or the polls timed out); `mux-lab.sh` now starts sshd as `{ exec "$sshd" ...; } >log &`, and the tests launch background clients without `run` | shell matrix, 2026-12-05: 25 of 25 under every shell of both images after those changes |
| GNU, BSD, BusyBox, uutils utilities | lab uses `ls -l` mode characters, `awk`, `sed`, `grep -c`, `sha1sum` or `shasum -a 1`, `pkill -f` | BSD on macOS, GNU on Debian, BusyBox on Alpine all ran the lab (2026-12-05); uutils not run |

## Worked example

The [lab](../labs/11-ssh-multiplexing-controlmaster/) starts a private `sshd` on `127.0.0.1` as the current user (`mux-lab.sh up`), generates throwaway host and user keys under the test directory, and drives real `ssh` clients through a real master.
Everything it creates lives under `$BATS_TEST_TMPDIR`; `mux-lab.sh down` stops the processes whose command line mentions that directory.

Excerpt from `e2e.bats` (verbatim), showing one master and three passengers against three direct connections, counted by the server's own log:

```bash
@test "three sessions through one master cost one sshd connection; direct ones cost one each" {
  start_lab
  sshm -fN -M mux
  [ "$status" -eq 0 ]
  assert_accepted 1
  for i in 1 2 3; do
    sshm mux "echo s$i"
    [ "$status" -eq 0 ]
    [ "$output" = "s$i" ]
  done
  assert_accepted 1
  for i in 1 2 3; do
    sshm -o ControlPath=none mux "echo d$i"
    [ "$status" -eq 0 ]
  done
  assert_accepted 4
}
```

The helper that makes the count honest is `accepted`, which counts the `Accepted publickey` lines in `sshd`'s log:

```bash
accepted() {
  grep -c 'Accepted publickey' "$D/sshd.log" || true
}
```

The trap from the TL;DR, as a test:

```bash
@test "a client -l is ignored by the master and runs as the master's user when ControlPath lacks %r" {
  start_lab
  me=$(id -un)
  sshm -fN -M mux
  sshm -l no-such-user-xyz mux 'id -un'
  [ "$status" -eq 0 ]
  [ "$output" = "$me" ]
  sshm -o ControlPath=none -l no-such-user-xyz mux 'id -un'
  [ "$status" -eq 255 ]
}
```

The hand-written protocol client (`muxclient.c`) speaks version 4 to the real master.
The excerpt below is a simplified excerpt of the test that compares its answer with `ssh -O check`:

```bash
sshm -fN -M mux
pid=$(master_pid)
run "$D/muxclient" "$D/cm" alive
[ "$output" = "alive reply=0x80000005 rid=77 pid=$pid" ]
```

Run it with `bats labs/11-ssh-multiplexing-controlmaster/nosrv.bats labs/11-ssh-multiplexing-controlmaster/e2e.bats`; `e2e.bats` needs an OpenSSH server binary and fails, rather than skips, when none is found (`SSHD` overrides the search).
Captured output of the last full run (macOS arm64, `LAB_SHELL=sh`, OpenSSH 10.6p2, 2026-11-29):

```text
1..25
ok 1 ControlPath of sizeof(sun_path) bytes is refused; one byte shorter reaches connect()
ok 2 -O check against a missing socket fails with status 255 and names the path
ok 3 -O without any ControlPath is a usage error
ok 4 %h %p %r and ~ expand inside ControlPath
ok 5 %C is the SHA-1 of the connection fields, as 40 hex digits
ok 6 ControlPersist and ControlMaster values parse as documented
ok 7 three sessions through one master cost one sshd connection; direct ones cost one each
ok 8 multiplexed sessions share the remote parent process; direct ones do not
ok 9 stdout, stderr and the exit status cross the control socket
ok 10 a client -l is ignored by the master and runs as the master's user when ControlPath lacks %r
ok 11 ControlPersist=yes: the master outlives its first client; -O exit stops it and removes the socket
ok 12 ControlPersist=5: the idle master exits by itself
ok 13 -O stop removes the socket at once; a ControlPersist master then exits when its last session ends
ok 14 -O stop on an idle ControlPersist master makes it exit immediately
ok 15 after SIGKILL the socket file stays: a plain client complains and goes direct, an auto client replaces it
ok 16 a session refused by sshd MaxSessions falls back silently to a new connection
ok 17 -O exit kills the sessions running through the master: the client gets 255
ok 18 the master's own client stays alive until the passenger sessions end
ok 19 -O forward -R 0 reports the port sshd allocated; -O cancel closes it
ok 20 the control socket is mode 0600 and no temporary link is left behind
ok 21 a hand-written client speaks protocol version 4 to the real master
ok 22 MUX_C_ALIVE_CHECK returns the pid that ssh -O check prints
ok 23 the master hangs up on a client that speaks another protocol version
ok 24 a master needs a ControlPath 17 bytes shorter than sun_path: it authenticates, then dies with 255
ok 25 ControlMaster yes never reuses an existing socket: after a crash it runs without sharing and says so
```

Two details the lab surfaced that are easy to get wrong in your own scripts:

- `ssh` terminates its own status messages (`Master running`, `Exit request sent.`, `Stop listening request sent.`, and fatal errors) with CR LF, so a comparison against the plain text needs the carriage returns stripped (`mux.c` formats the first three with `\r\n`, and the fatal errors carry it too, as the lab's first run showed; `PROTOCOL.mux` is silent on this).
- `ssh -O cancel -R PORT:host:port` must repeat the forward exactly as requested.
  A forward created with `-R 0:127.0.0.1:1` is cancelled with `-R 0:127.0.0.1:1`; cancelling with the port `sshd` allocated answers `port not forwarded` because `compare_forward` matches the stored listen port, which is 0 (`mux.c, mux_master_process_close_fwd`).

## Pitfalls

> [!warning] A ControlPath that does not name the connection
> Trigger: `ControlPath ~/.ssh/cm` or any path without `%C` (or `%h`, `%p`, `%r`) shared by several destinations or users.
> Symptom: `ssh -l other host id -un` prints the master's user, or a second host's command runs on the first host.
> The lab reproduces it: with a fixed socket, `-l no-such-user-xyz` succeeds and returns the real user, while the same command with `ControlPath=none` exits 255.
> Fix: `ControlPath ~/.ssh/cm/%C`, with the directory created mode 0700.

> [!warning] A path the client accepts and the master cannot bind
> Trigger: a `ControlPath` between `sizeof(sun_path) - 17` and `sizeof(sun_path) - 1` bytes, which happens easily with `%h-%p-%r` under a long `$HOME` or an automation tool's temporary directory.
> Symptom: the client's own check passes, authentication succeeds, and then the master dies with `unix_listener: path "..." too long for Unix domain socket` and status 255, so the intended command never runs; a path of `sizeof(sun_path)` bytes or more instead fails at once with `ControlPath too long`.
> Fix: use `%C` in a short directory (40 hex characters plus a slash leave room for a directory of 45 bytes on macOS and 49 on Linux), and test the longest realistic path on the platform with the smallest `sun_path`.
> Ansible documents the same class of problem by hashing the control path by default since 2.3 and exposing `control_path_dir` (Ansible `ssh` connection plugin documentation).

> [!warning] Stale socket after a crash
> Trigger: the master is killed with SIGKILL, the host reboots, or a laptop sleeps through its network.
> Symptom: with `ControlMaster no` every `ssh` prints `Control socket connect(...): Connection refused` and then works over a fresh, slower connection; the file never goes away.
> With `ControlMaster auto` the same condition logs `Stale control socket ..., unlinking` at debug level only and silently replaces it.
> The lab asserts both behaviors after `kill -9`.
> Fix: use `auto` for interactive use, and in scripts run `ssh -O check` and `rm -f` the socket, or `ssh -O exit`, before restarting.

> [!warning] Silent fallback when a session is refused
> Trigger: more concurrent multiplexed sessions than the server's `MaxSessions` (default 10), for example a fan-out tool with a high fork count aimed at one host.
> Symptom: no failure, only an `mux_client_request_session: session request failed: Session open refused by peer` line on stderr and extra authenticated connections in `sshd`'s log; fixed rate limits such as `MaxStartups` or `fail2ban` then fire on the extra connections.
> The lab shows a third command succeeding after the refusal and `sshd` logging a second connection.
> Fix: raise `MaxSessions` where you control the server, or cap concurrency per host.
> See [[Fleet-Fan-Out-pssh-and-ansible-ad-hoc]].

> [!warning] -O exit versus -O stop
> Trigger: using `ssh -O exit` to "gracefully" retire a master while jobs are running through it.
> Symptom: every passenger session ends with status 255; `mux_master_process_terminate` in `mux.c` even carries the comment `XXX exit happens too soon - message never makes it to client`.
> The lab shows a passenger exiting 255 after `-O exit`.
> Fix: `ssh -O stop` removes the socket and lets running sessions finish, then a persistent master exits on its own (release notes, "Changes since OpenSSH 5.8": "Allow graceful shutdown of multiplexing").

> [!warning] The first terminal will not close
> Trigger: starting a master with `ControlMaster yes` or `auto` without `ControlPersist`, finishing the first command, and opening other sessions through it.
> Symptom: the first `ssh` keeps running after its command or shell ends, until the last passenger ends; killing it kills every session.
> The lab shows a master client still alive after its command finished and exiting only after the passenger.
> Fix: use `ControlPersist 10m` so the master is a detached process with an idle timer, or `ssh -fN -M host` in scripts.

> [!warning] Forwarded agent, display and environment come from the master
> Trigger: starting the master from one shell or desktop session and reusing it from another after the agent socket or `$DISPLAY` changed.
> Symptom: remote `ssh-add -l` or X clients talk to a dead or wrong local endpoint.
> `ssh_config(5)` states that "the display and agent forwarded will be the one belonging to the master connection".
> Fix: short `ControlPersist`, or a separate `ControlPath` per login session (`%i` and `%L` tokens), or forward nothing through shared masters.

> [!warning] Head-of-line blocking and shared fate
> Trigger: a bulk `scp` or `sftp` or a large forward on the same master as an interactive session.
> Symptom: every channel rides one TCP connection, which delivers a single in-order byte stream (RFC 9293, section 2.2), and SSH multiplexes all channels into one tunnel (RFC 4254, section 5), so a stalled or lossy connection delays every session on the master together, and `ssh -O check` still reports `Master running` because it only reads the master's pid (`mux_master_process_alive_check`).
> The note makes no latency claim: the shared-fate statement follows from the two RFCs, and the bulk-versus-interactive latency cost was not measured here.
> Fix: give bulk work its own connection (`-o ControlPath=none` or a second `ControlPath`), set `ServerAliveInterval` so a dead transport is noticed (default 0, never, per `ssh_config(5)`), and keep `ControlPersist` finite.
> Since OpenSSH 10.0, `scp` and `sftp` pass `ControlMaster no` to `ssh` so they do not create a master implicitly, but they still use an existing one (OpenSSH 10.0 release notes).

> [!warning] Compression across channels
> Trigger: `Compression yes` on a master that also carries untrusted traffic such as an exposed port forward.
> Symptom: the shared compression context can leak one channel's content to another through ciphertext length; OpenSSH 10.6 disabled the LZ77 dictionary coder for this reason, citing a 2026 paper, and the manual already advised against compression for connections that share trusted and untrusted traffic (release notes, "Changes since OpenSSH 10.5"; `ssh_config(5)`).
> Fix: leave `Compression no` on shared masters.

## Security and robustness

- The control socket is a bearer credential.
  Anyone who can `connect()` to it, meaning the same user, root, or any other user that the directory permissions allow, can open sessions, forwards and (in proxy mode) arbitrary channels on an already authenticated connection with no key and no passphrase.
  The socket mode is 0600 by construction, but a world-writable parent directory such as `/tmp` lets another user pre-create the path.
  The client then connects to the attacker's listener and hands over its command, environment strings and standard descriptors.
  Put `ControlPath` in a directory you own with mode 0700 (the manual says "a directory that is not writable by other users").
- `ControlMaster ask` and `autoask` (and `-MM`) make the master call `ask_permission` through `ssh-askpass` before each operation that changes multiplexing state: new session, stdio forward (`-W`), port forward, terminate, stop and proxy.
  The code paths are visible in `mux.c` (each handler checks `SSHCTL_MASTER_ASK` or `SSHCTL_MASTER_AUTO_ASK`).
- If the host key was not trusted (`StrictHostKeyChecking no` accepting a changed key), `sshconnect.c` sets `hostkey_untrusted` and the master refuses forwardings and proxy mode with "Port forwarding is disabled to avoid man-in-the-middle attacks" and "Multiplex proxy is disabled to avoid man-in-the-middle attacks".
- `muxclient` performs no ownership or mode check on the socket it connects to (`mux.c, muxclient`), so the directory permissions are the only protection.
- A master removes its socket on `cleanup_exit`; it cannot do that after `SIGKILL`, hence the stale-socket cases above.
- The OpenSSH 10.5 release fixed a client use-after-free "if a remote forwarding is added via the local session multiplexing socket while a remote forwarding open request is pending with the server" (release notes, "Changes since OpenSSH 10.4"; NVD records it as CVE-2026-73282, published 2026-08-11, "a use-after-free for realloc data can occur if a certain pair of remote-forwarding operations are concurrent").
  The practical lesson is that the mux socket is an attack surface of the client process, so patch levels on workstations matter.
- Do not put untrusted values into `ControlPath`: tokens "are expanded without quoting or escaping of shell characters" (`ssh_config(5)`, TOKENS), and the same applies to other keywords that run commands.
- Robust automation closes what it opens: start the master explicitly, and register the `-O exit` in a `trap` so a failed script does not leave a persistent master (and its forwards) behind.

```sh
dir=$(mktemp -d) || exit 1
sock=$dir/cm
trap 'ssh -S "$sock" -O exit host >/dev/null 2>&1; rm -rf "$dir"' EXIT
ssh -fN -M -S "$sock" host || exit 1
ssh -S "$sock" host 'uname -s'
ssh -S "$sock" host 'uptime'
```

On macOS `mktemp -d` returns a path under a long `/var/folders/...` directory, which can approach the 86-byte master limit once the socket name is added; use `TMPDIR=/tmp` or a short directory when in doubt.

## The principal's view

Multiplexing is a latency optimization with a security and failure-domain cost, and the decision is about where the shared connection's blast radius ends.
Use it for interactive work and for many short commands against one host (Git over SSH loops, `rsync` or `ssh` calls in a build, Ansible-style fan-out), where setup cost dominates and the roughly 4.5x loopback gain measured here (about 66 ms against about 15 ms per call) is a lower bound on what a WAN shows.
Configure it once, in `Host *` or per-class blocks, with `ControlMaster auto`, `ControlPersist 10m` and `ControlPath ~/.ssh/cm/%C`, so users never type `-M`.

Do not use it where the shared fate is a problem: one big transfer next to an interactive session, a CI runner shared by tenants, a path that cannot satisfy the socket length, or credentials that must be re-evaluated per use (hardware-token touch policy, certificates with short validity, agent-forwarding with confirmation), because a master that outlives the credential keeps working until it is closed.
For those, prefer separate connections, `ControlPath none` in the specific `Host` block, or `ControlPersist` measured in seconds.

When the real need is "many logical streams over one connection" across services rather than shells, an SSH master is the wrong tool: use the protocol's own multiplexing (HTTP/2 or QUIC), a connection pool in the client, or a bastion with a tunnel from [[SSH-Port-Forwarding-and-Tunnels]].
When the need is fleet execution rather than one-host reuse, use a tool built for it, and treat the `ControlPersist` default of Ansible (60 seconds) as a good template for how long a master should live.

Operationally, own three things: a documented `ControlPath` convention (directory, `%C`, maximum length on your smallest `sun_path`), a way to inspect masters (`ssh -O check`, `-O conninfo`, `-O channels` on 10.3 or later), and a policy for killing them (`-O exit` in a logout hook, short persist times on shared hosts).

## Interview questions

> [!question] L5: What does `ControlMaster auto` plus `ControlPersist 10m` do on the first and second `ssh host` call?
>
> > [!success]- Answer
> > The first call finds no socket (`ENOENT`), connects and authenticates normally, and becomes the master.
> > Because of `ControlPersist` it forks: the child is the detached master, and the parent becomes a passenger of that child to run your command.
> > The second call connects to the socket, exchanges hellos, and runs the command as a new session channel with no key exchange or authentication.
> > After the last passenger closes, the master waits 10 minutes with no open channel and then exits and removes the socket.
> >
> > Follow-up: What does `ssh -O check host` tell you, and what does it not tell you?

> [!question] L5: Why do multiplexed clients ignore `-l` and `-p`?
>
> > [!success]- Answer
> > A client that finds a master never reaches the code that resolves, connects or authenticates, so it cannot choose the connection's user or port.
> > It sends only per-session fields in `MUX_C_NEW_SESSION`: command, tty, agent and X11 flags, escape character, `$TERM` and environment.
> > If `ControlPath` lacks `%r`, `%h` and `%p` (or `%C`), a different user or host maps to the same socket and silently reuses the master's identity.
> >
> > Follow-up: What would you put in `ControlPath` and why?

> [!question] L5: What is `ssh -O exit` versus `-O stop`?
>
> > [!success]- Answer
> > `exit` sends `MUX_C_TERMINATE`; the master quits and its running sessions end with status 255.
> > `stop` sends `MUX_C_STOP_LISTENING`: the socket is removed and no new passengers are accepted, but existing sessions continue.
> > A `ControlPersist` or `-N` master with `stop` exits by itself when its last channel closes; an idle one exits immediately.
> >
> > Follow-up: How would you retire a master during a rolling restart without breaking running jobs?

> [!question] L6: Predict the output of two `ssh host 'echo $PPID'` runs and one `ssh -o ControlPath=none host 'echo $PPID'` run after `ssh -fN -M host` against an `sshd` on the same machine: how many distinct values print, and how many `Accepted publickey` lines appear?
>
> > [!success]- Answer
> > Two distinct values and two log lines.
> > The first two commands run as children of the same server-side `sshd` connection process, so their `$PPID` is identical.
> > The third uses its own TCP connection, so it prints a different value.
> > The log shows one line for the master (which also served the two passengers) plus one for the direct connection.
> >
> > Follow-up: How does the lab turn that into a discriminating assertion?

> [!question] L6: Debug this setup: with `ControlPath /tmp/ssh-%h-%p-%r`, `ControlMaster auto` and `ControlPersist yes`, a CI job that runs `ssh build 'make test'` leaves a process behind and the next job's `ssh` hangs for a minute, so what is wrong?
>
> > [!success]- Answer
> > `ControlPersist yes` has no idle timeout, so the master outlives the job and keeps its forwards, agent and its first job's environment.
> > The next job reuses a master whose TCP connection may be dead after a network change; passengers hang until TCP gives up because nothing probes the transport (`ServerAliveInterval` defaults to 0).
> > `/tmp` is shared, so another tenant or earlier user can also own or pre-create the socket path.
> > Fixes: a per-job `mktemp -d` socket directory, `ControlPersist 60s` or an explicit `trap ... ssh -O exit`, `ServerAliveInterval 15`, and `%C`.
> >
> > Follow-up: Which one setting would you add so that a dead master is detected rather than waited on?

> [!question] L6: A command prints `mux_client_request_session: session request failed: Session open refused by peer` and still succeeds, so what explains both halves?
>
> > [!success]- Answer
> > The server refused another `session` channel because the connection reached `MaxSessions` (default 10).
> > The master relayed that as `MUX_S_FAILURE`, and `mux_client_request_session` returned -1, which makes `muxclient` return -1 and lets the client continue as a normal, non-multiplexed connection.
> > The success is therefore on a brand-new TCP connection that costs a full handshake and authentication and counts against `MaxStartups`.
> >
> > Follow-up: How would you detect this in the server logs?

> [!question] L7+: Why does `muxserver_listen` bind a temporary name and then `link()` it, and what is the consequence for path length?
>
> > [!success]- Answer
> > `bind()` fails with address in use if the path names any existing file, so the final name must not exist beforehand (POSIX `bind()`), and a socket that is bound but not yet listening at the final name would let a client connect into a dead end.
> > Binding `<path>.<16 random chars>`, then `listen()`, then `link()` to the final name gives an atomic "appears ready" step and a clean loser when two masters race (`EEXIST` disables multiplexing in the loser).
> > The suffix is 17 bytes, so a master needs `ControlPath` at most `sizeof(sun_path) - 18` bytes while the client check allows 17 more, producing a path that authenticates and then kills the master.
> >
> > Follow-up: Which POSIX text tells you the minimum `sun_path` size you can rely on?

> [!question] L7+: Design the `ControlPath` and persistence policy for 2,000 engineers sharing bastion hosts and macOS laptops.
>
> > [!success]- Answer
> > Use `ControlPath ~/.ssh/cm/%C` with the directory created 0700 by the provisioning tool; `%C` removes the need to embed host, port and user and keeps the name at 40 characters, so the directory holding the sockets (for example `$HOME/.ssh/cm`) must be at most 45 bytes to fit macOS's 86-byte master limit.
> > Use `ControlMaster auto` and `ControlPersist 10m` on laptops, 60s or none on shared bastions, and `ControlPath none` for hosts that need per-use credential checks.
> > Forbid `Compression yes` on shared masters, set `ServerAliveInterval` and `ServerAliveCountMax` so dead masters die, raise `MaxSessions` on bastions deliberately, and expose `ssh -O check` and `-O exit` in a documented `sshctl` helper.
> > Alert on the `Session open refused` symptom through `sshd` log rates of repeated connections from one source.
> >
> > Follow-up: What breaks when the home directory is on NFS or the username is long?

> [!question] L7+: Explain why the multiplexing protocol hands over file descriptors, what proxy mode changes, and what you would lose if descriptor passing were unavailable.
>
> > [!success]- Answer
> > Passenger mode passes stdin, stdout and stderr as `SCM_RIGHTS` ancillary data so the master can read and write the user's terminal or pipes directly and the client stays a thin waiter; that requires a Unix socket and a local client.
> > Proxy mode instead turns the socket into an SSH connection-protocol stream (unencrypted, unpadded packets, channel ids translated by the master), so the client needs a substantial subset of the SSH protocol but can be relayed to another host, and works where descriptor passing does not exist.
> > Without descriptor passing, passenger mode is unavailable, so a platform must use proxy mode or no multiplexing; the master also refuses proxy mode when the host key was untrusted.
> >
> > Follow-up: Which bytes does the master send on a new control connection before the client has said anything, and what must a client check in them?

## Related

Prerequisites: [[SSH-Config-and-ProxyJump]]

Next: [[SSH-Port-Forwarding-and-Tunnels]]

See also: [[SSH-In-Depth-Keys-Forwarding-Certificates-and-FIDO2]], [[Drill-Command-Line-SSH-Multiplexing-and-Broken-PTY]]

## Further reading

- `PROTOCOL.mux` in openssh-portable: the wire format, message numbers and the passenger versus proxy modes; read it next to `mux.c`.
- `mux.c` in openssh-portable (`muxserver_listen`, `mux_master_read_cb`, `muxclient`): the behavior that the man pages leave out, such as the temporary socket name and the hello the master sends as soon as it accepts (with `channel_post_mux_listener` in `channels.c`).
- `ssh_config(5)` at man.openbsd.org: `ControlMaster`, `ControlPath`, `ControlPersist` and the TOKENS section.
- `ssh(1)` at man.openbsd.org: the `-M`, `-S` and `-O` options and the `~C` escape.
- `sshd_config(5)` at man.openbsd.org: `MaxSessions`, the server-side bound on multiplexed sessions.
- OpenSSH release notes (openssh.com/releasenotes.html): when `%C`, `-O stop`, `-O proxy`, `-O conninfo` and the compression change landed.
- POSIX.1-2024 `<sys/un.h>` and `bind()`: the 92-byte minimum for `sun_path` and the rule that bind on an existing pathname is address in use.
- `unix(7)` in the Linux man-pages: `sun_path` is 108 bytes and what happens at the limit.
- Ansible `ssh` connection plugin documentation: a production default (`ControlPersist=60s`) and the hashed control path.
