---
type: concept
track: [sde, distinguished, cloud-ai]
level:
status: solid
last_reviewed:
sources:
  - "https://www.rfc-editor.org/rfc/rfc9987.txt"
  - "https://raw.githubusercontent.com/openssh/openssh-portable/master/PROTOCOL.agent"
  - "https://raw.githubusercontent.com/openssh/openssh-portable/master/PROTOCOL"
  - "https://raw.githubusercontent.com/openssh/openssh-portable/master/ssh-agent.c"
  - "https://raw.githubusercontent.com/openssh/openssh-portable/master/ssh-agent.1"
  - "https://raw.githubusercontent.com/openssh/openssh-portable/master/ssh-add.1"
  - "https://raw.githubusercontent.com/openssh/openssh-portable/master/ssh-add.c"
  - "https://raw.githubusercontent.com/openssh/openssh-portable/master/ssh_config.5"
  - "https://raw.githubusercontent.com/openssh/openssh-portable/master/sshd_config.5"
  - "https://raw.githubusercontent.com/openssh/openssh-portable/master/sshd.8"
  - "https://raw.githubusercontent.com/openssh/openssh-portable/master/ssh.1"
  - "https://raw.githubusercontent.com/openssh/openssh-portable/master/ssh-keygen.1"
  - "https://raw.githubusercontent.com/openssh/openssh-portable/master/authfd.c"
  - "https://raw.githubusercontent.com/openssh/openssh-portable/master/channels.c"
  - "https://raw.githubusercontent.com/openssh/openssh-portable/master/session.c"
  - "https://raw.githubusercontent.com/openssh/openssh-portable/master/clientloop.c"
  - "https://raw.githubusercontent.com/openssh/openssh-portable/master/sshconnect2.c"
  - "https://raw.githubusercontent.com/openssh/openssh-portable/master/misc-agent.c"
  - "https://raw.githubusercontent.com/openssh/openssh-portable/master/pathnames.h"
  - "https://www.openssh.com/releasenotes.html"
  - "https://www.openssh.com/agent-restrict.html"
  - "https://www.qualys.com/2023/07/19/cve-2023-38408/rce-openssh-forwarded-ssh-agent.txt"
  - "https://services.nvd.nist.gov/rest/json/cves/2.0?cveId=CVE-2023-38408"
  - "https://services.nvd.nist.gov/rest/json/cves/2.0?cveId=CVE-2016-10009"
  - "https://services.nvd.nist.gov/rest/json/cves/2.0?cveId=CVE-2021-28041"
  - "https://man7.org/linux/man-pages/man7/unix.7.html"
  - "https://pubs.opengroup.org/onlinepubs/9799919799/utilities/V3_chap02.html"
  - "https://raw.githubusercontent.com/tmux/tmux/master/options-table.c"
  - "https://raw.githubusercontent.com/mkj/dropbear/master/manpages/dbclient.1"
  - "https://raw.githubusercontent.com/mkj/dropbear/master/manpages/dropbear.8"
  - "https://raw.githubusercontent.com/mkj/dropbear/master/src/cli-agentfwd.c"
  - "https://raw.githubusercontent.com/mkj/dropbear/master/src/svr-agentfwd.c"
  - "https://raw.githubusercontent.com/openssh/openssh-portable/master/openbsd-compat/bsd-getpeereid.c"
---

# ssh-agent and Forwarding

> [!summary] Claim
> An ssh-agent is a per-user signing oracle behind a Unix socket whose only access control is the filesystem and the connecting uid, so agent forwarding lends that oracle (never the keys) to every process on the remote host that can reach the forwarded socket, and the defensible defaults are `ProxyJump` for hops, destination-constrained or confirm-constrained keys when forwarding is unavoidable, and no forwarding to a host you do not fully trust.

Part of [Networking and SSH from the Shell](README.md) in [Shell and Unix Engineering](../README.md).

Source basis: the OpenSSH sources and manuals below are the `openssh-portable` master branch fetched on 2026-11-28, whose `ssh-agent.1` revision is dated 2026/11/28; the latest release at that date is OpenSSH 10.6p2 (2026-11-05), so a master detail that is newer than a release is marked as such (as of 2026-11).
The wire protocol is RFC 9987 (May 2026), written by the OpenSSH maintainer, and OpenSSH's own extensions are in `PROTOCOL.agent`.

## TL;DR

- Mechanism: `ssh-agent` keeps decrypted private keys in its memory and answers length-prefixed requests on a Unix socket, so `ssh` asks it to sign instead of reading a key file; forwarding relays that socket through an SSH channel to a socket that `sshd` creates on the remote host and names in `SSH_AUTH_SOCK`.
- Rule: the agent authenticates the connecting uid and nothing else, so anyone who can open the forwarded socket (the same uid, or root, on the remote host) can make the agent sign for as long as the connection lives, and the keys never leave the agent.
- Trap: `ssh -A` and `ForwardAgent yes` are trust grants to the remote host, and a chain of hops multiplies the grant; also `eval $(ssh-agent -s)` without quotes, a stale `SSH_AUTH_SOCK` in long-lived shells, and offering every agent key to a server that stops after `MaxAuthTries` (6).
- Portability: `ssh-agent -s` and `-c` print `eval`-able text on every OpenSSH, but the socket location, the agent's lifecycle owner (launchd on macOS, a systemd user unit or your shell elsewhere), and the constraint features (destination constraints need OpenSSH 8.9 on every hop) differ; an unquoted `eval $(ssh-agent -s)` survives a path with spaces only in native zsh.
- When not to use it: for a bastion hop use `ProxyJump`; for automation use short-lived credentials or [[SSH-Certificates]] with a dedicated key; for any host where someone else is root, do not forward at all.

## Mental model

```mermaid
flowchart LR
  subgraph L["Local machine, trusted"]
    A["ssh-agent<br/>keys + sign()"]
    S["Unix socket<br/>mode 0600, peer uid check"]
    C["ssh client<br/>ForwardAgent / -A"]
  end
  subgraph R["Remote host, partly trusted"]
    D["sshd<br/>AllowAgentForwarding"]
    F["forwarded socket<br/>named by SSH_AUTH_SOCK"]
    P["remote process<br/>your ssh, git, or root"]
  end
  A --- S
  C -->|"connect + session-bind"| S
  C <-->|"SSH channel<br/>auth-agent@openssh.com or agent-connect"| D
  D --- F
  P -->|"connect(2)"| F
```

`ssh` on the local machine authenticates to the agent socket (`connect`) and, when forwarding is on, tells `sshd` on the remote host to create a second socket (`F`) and to open a new SSH channel to the client whenever something connects to it.
A remote process that connects to `F` is spliced, byte for byte, through the channel and the client's own `connect` into the local agent, so the agent sees an ordinary local client whose request happens to originate remotely.
The only thing that marks such a connection as remote is a `session-bind@openssh.com` message that a cooperating `ssh` sends first, and the only things that stop a remote process from using a key are constraints the key was loaded with.
The agent never sends keys anywhere: the arrows carry requests and signatures, which is why forwarding is "use" and not "theft", and why use is still enough to log in as you for as long as the connection stays up.

## How it works

### The agent process

- `ssh-agent` is a poll loop over one listening socket and its accepted connections, started as `ssh-agent`, `eval "$(ssh-agent -s)"`, with a command to run under it (`ssh-agent COMMAND`, the agent exits when the command does), or by a supervisor through socket activation when `LISTEN_FDS` and `LISTEN_PID` are set and `-d` or `-D` is given (ssh-agent.1, DESCRIPTION; ssh-agent.c, `main`).
- It creates its socket with `socket(AF_UNIX, SOCK_STREAM, 0)`, `bind`, `listen`; for an explicit `-a PATH` it brackets the listener with `umask(0177)`; then it `fork`s, the parent prints the environment assignments and exits, and the child calls `setsid`, points descriptors 0 to 2 at `/dev/null`, sets `RLIMIT_CORE` to 0 ("deny core dumps, since memory contains unencrypted private keys"), installs handlers for `SIGTERM` and `SIGHUP` (clean up and exit), `SIGINT` (clean up only under `-d` or `-D`, otherwise ignored) and `SIGUSR1` (drop keys), and loops in `ppoll` (ssh-agent.c, `main`).
- The printed text is `SSH_AUTH_SOCK=PATH; export SSH_AUTH_SOCK;`, `SSH_AGENT_PID=PID; export SSH_AGENT_PID;`, and `echo Agent pid PID;` for Bourne shells, and `setenv NAME VALUE;` lines for C shells; `-c` or `-s` is chosen from `SHELL` when absent, and `ssh-agent -k` sends `SIGTERM` to `SSH_AGENT_PID` and prints `unset` lines (ssh-agent.c, `main`; the captured transcript below shows the real output).
- Where the socket lives changed in OpenSSH 10.1 (2025-10-06): the default moved from a directory under `/tmp` to `$HOME/.ssh/agent/` (a 0700 directory made with `mkdir_path(dir, 0700)`), "so processes that have restricted filesystem access that includes /tmp do not ambiently have the ability to use keys in an agent" (release notes 10.1; misc-agent.c, `agent_listener_user`); because the OS no longer cleans that directory, `ssh-agent` removes stale sockets at startup (`-U` suppresses, `-u` cleans and exits, `-uu` ignores the hostname hash) and the name carries a 10-character hash of the hostname so a `$HOME` on NFS shared by several hosts is safe (misc-agent.c, `hostname_hash`, `agent_cleanup_stale`).
- `-T` returns to a randomized directory `shared:/tmp` (`_PATH_SSH_AGENT_SOCKET_TMPDIR`), `-A` takes a `user:DIR` or `shared:/ABSOLUTE/DIR` spec with `%u`, `%U`, `%h` tokens and a relative user directory is made under `$HOME` (misc-agent.c, `expand_pathspec`, `agent_listener`; 10.6, 2026-10-06).
- Loaded keys are held encrypted in memory with a symmetric key derived from a 16 KB random "prekey", against speculation and memory side channels (release notes 8.1, 2019-10-09; the code path is `sshkey_shield_private` in `process_add_identity`).
- `SIGUSR1` removes every key without needing the socket: the handler sets a flag and `check_keydrop` runs before each request and each loop pass (release notes 10.0; ssh-agent.c, `keydrop_handler`, `check_keydrop`; the toy agent in the lab and the real 10.6p2 both behave this way, see Worked example).

### The wire protocol

- Every message is `uint32 length`, `byte type`, `length - 1` bytes of contents, big endian, client-driven, and "replies are sent in order" (RFC 9987 section 3 and section 5).
- The numbers an implementer needs: requests `SSH_AGENTC_REQUEST_IDENTITIES` 11, `SIGN_REQUEST` 13, `ADD_IDENTITY` 17, `REMOVE_IDENTITY` 18, `REMOVE_ALL_IDENTITIES` 19, `ADD_SMARTCARD_KEY` 20, `REMOVE_SMARTCARD_KEY` 21, `LOCK` 22, `UNLOCK` 23, `ADD_ID_CONSTRAINED` 25, `ADD_SMARTCARD_KEY_CONSTRAINED` 26, `EXTENSION` 27; replies `FAILURE` 5, `SUCCESS` 6, `IDENTITIES_ANSWER` 12, `SIGN_RESPONSE` 14, `EXTENSION_FAILURE` 28, `EXTENSION_RESPONSE` 29; constraints `LIFETIME` 1, `CONFIRM` 2, `EXTENSION` 255; signature flags `RSA_SHA2_256` 0x2 and `RSA_SHA2_512` 0x4 (RFC 9987 section 8).
- A sign request carries `string key blob`, `string data`, `uint32 flags`, and the agent signs `data` with the named key; for an ordinary key it does not look inside `data`, because the protocol cannot know what the caller is authenticating to (ssh-agent.c, `process_sign_request2`: the userauth parse happens only when the key has destination constraints, and only the FIDO "web-safe" check inspects the data of other keys).
- That is the central design fact: the agent is a signing oracle, so what a forwarded connection can do is limited by which keys are listed and which constraints guard them, never by the content of the request.
- An unknown message type or unsupported extension gets the single-byte `SSH_AGENT_FAILURE`, and a constraint the agent does not recognize must abort the add, "fail safely", because an unparsed constraint cannot be skipped (RFC 9987 sections 5.1, 5.2.7, 5.8).
- Limits in the OpenSSH agent: a message longer than 262144 bytes closes the connection, at most 2048 identities, and a 4096-byte read per `read(2)` (ssh-agent.c, `AGENT_MAX_LEN`, `AGENT_MAX_IDENTITIES`, `AGENT_RBUF_LEN`, `process_message`); the client side caps a reply at 256 KiB and 2048 keys (authfd.c, `MAX_AGENT_REPLY_LEN`, `MAX_AGENT_IDENTITIES`).
- Several requests in one `write(2)` are handled in order (release notes 8.4); the lab sends four in one write and checks four replies in order.

### Locking and lifetime

- `ssh-add -x` sends `LOCK` with a passphrase; while locked the agent answers `REQUEST_IDENTITIES` with an empty list, processes the `session-bind` extension (so that new connections are still marked as remote) and refuses the other extensions, and answers everything else with failure; `ssh-add -X` unlocks (ssh-agent.c, `process_message`, `process_lock_agent`).
- The lock hash is `bcrypt_pbkdf` with one round, a fresh 16-byte salt and a 32-byte hash, an empty passphrase is refused, and each failed unlock sleeps `0.1 s * fail_count` with the count capped at 100, so at most 10 seconds (ssh-agent.c, `LOCK_ROUNDS`, `process_lock_agent`).
- A key added with `ssh-add -t SECONDS` (or the agent's `-t`, or `AddKeysToAgent` with a time) is removed by `reaper()`, which runs on every loop pass and before each message, using a monotonic clock; certificates are added with a lifetime that ends shortly after their expiry unless `-N` (ssh-add.1; ssh-agent.c, `reaper`).
- RFC 9987 asks agents to take "countermeasures against brute-force guessing attacks on the passphrase", which the growing delay is (RFC 9987 section 10).

### Constraints

- `-c` (confirm) makes the agent ask an askpass program before every signature, and before 8.9 such a prompt could not name the destination host or the forwarding path, which is why the OpenSSH author calls confirmation "somewhat easy to phish" (ssh-add.1; agent-restrict.html).
- `ssh-add -h` adds a destination constraint, `restrict-destination-v00@openssh.com`, since 8.9 (2022-02-23): each constraint is a hop `[user@]dest` from the origin, or `src>[user@]dst` through a forwarded hop, with hosts identified by host keys looked up in known_hosts files at `ssh-add` time (agent-restrict.html; ssh-add.1; PROTOCOL.agent section 2).
- Enforcement needs the agent to know which host the connection reaches, and that is what `session-bind@openssh.com` carries: `string hostkey`, `string session identifier`, `string signature` (the server's own signature over the session identifier from the first key exchange), `bool is_forwarding`; the agent verifies the signature, rejects a session identifier already recorded against a different key and any bind on a connection already bound for authentication, and records the pair (PROTOCOL.agent section 1; ssh-agent.c, `process_ext_session_bind`, with at most 16 bindings per connection and a session identifier of at most 128 bytes).
- The second half is the host-bound public key authentication method `publickey-hostbound-v00@openssh.com`, which adds the server host key to the signed `SSH_MSG_USERAUTH_REQUEST`, so that "a binding between the destination user, the server identity and the session identifier is visible to the signer" (PROTOCOL section 3.1); when a constrained key signs, the agent parses the data as a userauth request, checks the user, the session identifier of the latest binding, and the embedded host key against it (ssh-agent.c, `process_sign_request2`, `parse_userauth_request`, `identity_permitted`).
- Visibility is filtered too: `REQUEST_IDENTITIES` omits any key that is not permitted on this path, and a key permitted to authenticate to a host but not beyond it is hidden when the last binding was a forwarding hop (ssh-agent.c, `process_request_identities`, `identity_permitted`).
- A failed bind makes the agent refuse constrained signatures on that connection (fixed to fail closed in 9.6, release notes 9.6), and a locked agent used to refuse binds, which made a remote connection look local, until 10.5 (2026-08-11) (release notes 10.5).
- Limits: 1024 destination constraints per key, 16384 constraint host keys across the whole agent, 256 bytes of user name in a constrained signature (ssh-agent.c, `AGENT_MAX_DEST_CONSTRAINTS`, `AGENT_MAX_DEST_CONSTRAINT_KEYS`, `AGENT_USER_CONSTRAINT_MAX_LEN`).
- Constraints are enforced "only when a key is used, or when it is forwarded by a cooperating ssh", so an attacker with the remote `SSH_AUTH_SOCK` can forward it again, but still only to a permitted destination (ssh-add.1, `-h`).
- FIDO keys get a separate guard: unless the key's application string starts with `ssh:` the agent signs only data that parses as an SSH userauth request or an `ssh-keygen` signature, so a forwarded agent cannot be used to answer a web authentication challenge (ssh-agent.1, `no-restrict-websafe`, `websafe-allow`; release notes 8.4).

### The client side

- `ssh` finds the agent through `SSH_AUTH_SOCK` or the `IdentityAgent` keyword (`none` disables it, a leading `$` names a variable); an unset or empty variable is "agent not present", any other failure is a system error from `connect(2)` (authfd.c, `ssh_get_authentication_socket`; ssh_config.5, `IdentityAgent`).
- The connection is made with `socket(AF_UNIX, SOCK_STREAM, 0)`, `FD_CLOEXEC`, and `connect(2)` on a `sockaddr_un` filled with `strlcpy` of the path into `sun_path`, so a path longer than the field is silently truncated and the connection goes to a different name (authfd.c, `ssh_get_authentication_socket_path`).
- During authentication `ssh` sends `session-bind` with `is_forwarding = 0` over its agent connection, fetches the key list, then queues certificates, then agent keys (all of them unless `IdentitiesOnly yes`, which keeps only those that match a configured `IdentityFile`), then the remaining file keys, and offers them in that order; until 10.6 the server counted every rejected offer against `MaxAuthTries` (default 6), and 10.6 gave "key ok" queries their own budget, `PubkeyAuthOptions max-pk-ok` (default 6) (sshconnect2.c, `get_agent_identities`, `pubkey_prepare`; ssh_config.5, `IdentitiesOnly`; sshd_config.5; release notes 10.6).
- `AddKeysToAgent` adds a key the first time it is loaded from a file and "keys already held by the agent are never replaced, so that any constraints they were added with remain in force" (ssh_config.5).

### Forwarding

- The client asks per session channel: `agent-req` when the server advertised `agent-forward` in `SSH_MSG_EXT_INFO`, otherwise the older `auth-agent-req@openssh.com`; the server answers by opening a channel of type `agent-connect` or `auth-agent@openssh.com` each time something connects to its forwarded socket (RFC 9987 section 7; clientloop.c, `client_channel_request_agent_forwarding`; channels.c, `channel_post_auth_listener`; the IANA names arrived in 10.3, 2026-04-02).
- On the server, `session_auth_agent_req` refuses unless `AllowAgentForwarding` is yes (the default), the key's `authorized_keys` options and certificate extensions allow it (`no-agent-forwarding`, `restrict`, the certificate extension `permit-agent-forwarding`), and `DisableForwarding` is off; it also refuses a second request on the same connection through a static flag, so one connection forwards at most one agent (session.c, `session_auth_agent_req`; sshd.8, authorized_keys options; ssh-keygen.1, certificate extensions; RFC 9987 section 7.3 says the same: "an SSH connection can effectively forward access to only a single SSH client-side agent").
- `sshd` drops privileges with `temporarily_use_uid`, creates the listener under `AgentSocketPath` (default `user:.ssh/agent`, so under `~/.ssh/agent/`; before 10.1 a fresh directory under `/tmp`), allocates a channel of type `SSH_CHANNEL_AUTH_SOCKET`, and passes the socket path to the session's environment as `SSH_AUTH_SOCK`; `sshd` removes the socket when it cleans up the connection (session.c, `auth_input_request_forwarding`, `auth_sock_cleanup_proc`; sshd_config.5, `AgentSocketPath`).
- On the client, `client_request_agent` first checks `options.forward_agent`; if forwarding was not requested it logs "this is probably a break-in attempt by a malicious server" and refuses; otherwise it connects to the local agent (from `SSH_AUTH_SOCK` or the path or variable given to `ForwardAgent`, a feature of 8.2), sends `session-bind` with `is_forwarding = 1` using the initial host key and signature of this very connection, and creates a channel that `force_drain`s (clientloop.c, `client_request_agent`).
- In a chain A to B to C, the agent at A sees on one connection first a forwarding bind for B (made by A's `ssh`) and then an authentication bind for C (made by B's `ssh` over the forwarded socket), which is exactly the path `identity_permitted` walks hop by hop when it matches `A>B` and `B>C` constraints (ssh-agent.c, `identity_permitted`).
- The agent authenticates each connection by peer uid: `getpeereid(2)` on accept, and a connection is refused unless the peer is root or the agent's own uid (ssh-agent.c, `handle_socket_read`); the forwarded socket on the remote host is therefore usable by that account and by root there, which is the documented caveat "users with the ability to bypass file permissions on the remote host (for the agent's Unix-domain socket) can access the local agent through the forwarded connection" (ssh.1, `-A`; ssh_config.5, `ForwardAgent`).
- A relay is invisible to the agent's uid check: the process that connects to the agent after the channel arrives is your own `ssh` client, same uid, so the lab's relay shows the agent seeing the same uid and a different pid for the relayed connection, which is the whole reason `session-bind` exists.
- Whether a connection is remote also decides what it may load: by default a remote client cannot add PKCS#11 providers or FIDO authenticator libraries (`-Oallow-remote-pkcs11`, `-Oallow-remote-fido` restore it), and "signalling that an ssh-agent client is remote is performed by ssh, and use of other tools to forward access to the agent socket may circumvent this restriction" (ssh-agent.1, `-O`; ssh-agent.c, `socket_is_remote`; release notes 9.3p2).

### What changed when (as of 2026-11)

| Release (date) | Agent or forwarding change | Source |
|---|---|---|
| 7.4 (2016-12-19) | PKCS#11 provider paths limited to an allow-list after the forwarded-agent code execution report | release notes 7.4; CVE-2016-10009 |
| 8.1 (2019-10-09) | keys held encrypted in memory with a 16 KB prekey | release notes 8.1 |
| 8.2 (2020-02-14) | `ForwardAgent` accepts a socket path or `$VARIABLE` | release notes 8.2 |
| 8.4 (2020-09-27) | FIDO web-challenge refusal; `AddKeysToAgent` takes a lifetime; `scp -A`, `sftp -A`; several requests in one write | release notes 8.4 |
| 8.5 (2021-03-03) | double free reachable from the socket fixed (introduced in 8.2) | release notes 8.5; CVE-2021-28041 |
| 8.9 (2022-02-23) | destination constraints, `session-bind@openssh.com`, host-bound public key auth | release notes 8.9; agent-restrict.html |
| 9.3p2 (2023-07-19) | CVE-2023-38408 fix; remote clients may not load PKCS#11 by default | release notes 9.3p2 |
| 9.6 (2023-12-18) | constrained keys refuse signing after a failed bind; certificates for PKCS#11 keys | release notes 9.6 |
| 10.0 (2025-04-09) | `SIGUSR1` drops keys; systemd socket activation; `websafe-allow` | release notes 10.0 |
| 10.1 (2025-10-06) | sockets move to `~/.ssh/agent`; `-T`, `-U`, `-u` | release notes 10.1 |
| 10.3 (2026-04-02) | RFC 9987 names via `EXT_INFO`; `query` extension and `ssh-add -Q`; whitespace-safe `SSH_AUTH_SOCK` output | release notes 10.3 |
| 10.5 (2026-08-11) | locked agents accept `session-bind`, closing a bypass of remote-only limits | release notes 10.5 |
| 10.6 (2026-10-06) | `AgentSocketPath`, `ssh-agent -A`, `PubkeyAuthOptions max-pk-ok` | release notes 10.6 |

### The shell layer

- `eval "$(ssh-agent -s)"` works because command substitution strips trailing newlines and `eval` concatenates its operands with spaces and parses the result in the current shell, so the assignments and `export` take effect there (POSIX.1-2024 XCU 2.6.3 Command Substitution, XCU 2.15 eval).
- Unquoted, the output is first field-split on the default `IFS` and rejoined by `eval` with single spaces, so a socket path with two spaces comes out with one, and the unquoted form works unchanged only where the shell does not field-split unquoted expansions (native zsh) (POSIX.1-2024 XCU 2.6.5 Field Splitting; the lab proves both outcomes per shell family).
- The exit status of `ssh-add -l` is the supported probe: 0 when keys are listed, 1 when the agent holds none ("The agent has no identities."), 2 when it cannot be contacted (ssh-add.1 EXIT STATUS, which phrases 1 generically as "the specified command fails"; ssh-add.c, `list_identities` prints the no-identities message and fails, and `exit(2)` follows a failed `ssh_get_authentication_socket`); an unset variable and a stale socket both give 2 but with different messages, which the transcript below shows.
- A shell or a `tmux` server that was started before you reconnected holds the `SSH_AUTH_SOCK` of the previous login, whose socket `sshd` removed when that connection ended (session.c, `auth_sock_cleanup_proc`); `tmux` therefore lists `SSH_AUTH_SOCK` in its default `update-environment` option so that a new client refreshes the session's copy (tmux options-table.c).
- Related notes: [[SSH-Protocol-and-Keys]] for the key types and the userauth flow, [[SSH-Config-and-ProxyJump]] for `ProxyJump`, `Match` and `IdentityAgent` per host, [[SSH-Port-Forwarding-and-Tunnels]] for forwarded Unix sockets in general, [[SSH-Certificates]] for short-lived credentials, [[SSH-Multiplexing-ControlMaster]] for what a shared master connection means for a forwarded agent, [[Environment-Variables-and-Inheritance]] for why `SSH_AUTH_SOCK` reaches children, and [[Field-Splitting-and-IFS]] for the splitting rules above.

## Numbers and limits

Every row is sourced; "lab" means the number is produced or asserted by the lab in `labs/11-ssh-agent-and-forwarding/` (the toy agent mirrors OpenSSH's constants), "source" means read from the file named, and the source files are the `openssh-portable` master of 2026-11-28 unless a release is named.

| Quantity | Value | Basis |
|---|---|---|
| Largest agent message accepted | 262144 bytes (`AGENT_MAX_LEN`, 256 KiB); a longer header closes the connection with no reply | source `ssh-agent.c`; lab: `big 262144` is answered, `big 262145` ends in `closed` (toy mirror) |
| Largest reply the client accepts | 262144 bytes (`MAX_AGENT_REPLY_LEN`) | source `authfd.c` |
| Identities in one agent | 2048 (`AGENT_MAX_IDENTITIES`, also `MAX_AGENT_IDENTITIES` in the client) | source `ssh-agent.c`, `authfd.c` |
| Bytes read per `read(2)` on a client connection | 4096 (`AGENT_RBUF_LEN`) | source `ssh-agent.c` |
| Session bindings per agent connection | 16 (`AGENT_MAX_SESSION_IDS`); session identifier at most 128 bytes | source `ssh-agent.c` |
| Destination constraints | 1024 per key, 16384 host keys over all keys, 1024 associated certificates, 256 bytes of user name | source `ssh-agent.c` |
| Lock passphrase hashing | `bcrypt_pbkdf`, 1 round, 16-byte salt, 32-byte hash | source `ssh-agent.c` (`LOCK_ROUNDS`, `LOCK_SALT_SIZE`, `LOCK_SIZE`) |
| Unlock failure delay | `0.1 s * consecutive failures`, capped at 100 failures, so 10 s | source `ssh-agent.c`, `process_lock_agent` |
| Key shielding "prekey" | 16 KB of random data | release notes 8.1 (2019-10-09) |
| Agent polls for a dead parent | every 10 s, only when it runs a command (`ssh-agent COMMAND`) | source `ssh-agent.c` (`parent_alive_interval`) |
| `sun_path` capacity | 104 bytes on macOS, 108 on Linux; the longest usable path is one byte less | lab (`sunpath`, measured on macOS 104); `unix(7)` for Linux 108 and "some implementations have sun_path as short as 92 bytes" |
| Default agent socket directory | `$HOME/.ssh/agent/`, mode 0700; socket mode `srw-------` | source `pathnames.h`, `misc-agent.c`; observed on the macOS host; lab: socket is 0600 under `umask 000` |
| Socket name (release 10.x installed here) | `s.` + 10 characters + `.agent.` + 10 characters, so `$HOME` + 41 bytes; the master branch adds a tag and a pid to the name | observed on the macOS host (creating version not recorded); source `misc-agent.c` for master |
| Longest `$HOME` that leaves room for that default name on macOS | 62 bytes (103 - 41), computed from the two rows above | computed |
| `MaxAuthTries` (sshd) | default 6; `max-pk-ok` default 6 from 10.6 | `sshd_config.5` |
| Wire numbers | request types 11 to 27, replies 5, 6, 12, 14, 28, 29, constraints 1, 2, 255, RSA flags 0x2 and 0x4 | RFC 9987 section 8 |
| Latest OpenSSH release | 10.6p2, 2026-11-05 (as of 2026-11) | release notes |

## Portability

Two things vary: which shell parses the agent's output, and which agent and OpenSSH release you are talking to.

Shell column: what `eval` does with the `ssh-agent -s` style output for a socket path that contains two consecutive spaces.
The first row of the lab was run on this machine (`sh` resolved to bash 5.3.15 in POSIX mode); every row is also the lab test `eval of the agent's output survives spaces...` asserting that family, and each cell below was additionally checked by running `eval "$1"` and `eval $1` on an `SSH_AUTH_SOCK='/tmp/work  dir/q.sock'; export SSH_AUTH_SOCK;` line under that shell (macOS host, and the Debian and Alpine images of the shell matrix, 2026-11).

| Shell | `eval "$out"` (quoted) | `eval $out` (unquoted) | Basis |
|---|---|---|---|
| POSIX sh (specification) | path intact | two spaces become one | XCU 2.6.5 field splitting on unquoted expansions, XCU 2.15 `eval` joins operands with a space |
| `sh` here: bash 5.3.15 in POSIX mode | intact | collapsed | lab, run here; also run directly on the macOS host |
| macOS bash 3.2 (`/bin/bash`) | intact | collapsed | run on the macOS host (bash 3.2.57); lab asserts the bash family; XCU 2.6.5 |
| current bash 5.x | intact | collapsed | run on the macOS host (5.3.15) and in the Debian and Alpine matrix images; lab asserts the bash family |
| zsh native | intact | intact | run on the macOS host (`/bin/zsh`); lab asserts the zsh family; native zsh does not field split unquoted parameter expansions, as the shell matrix also measured |
| zsh `--emulate sh` | intact | collapsed | run on the macOS host; lab asserts the zsh-sh family; `emulate sh` field splits |
| dash, ksh93, mksh, yash, posh, BusyBox ash | intact | collapsed | run directly: dash (macOS, Debian, Alpine), ksh93 93u+ (macOS, Debian), mksh (Debian, Alpine), yash (Alpine), posh (Debian), BusyBox `sh` (Alpine); lab asserts each family; XCU 2.6.5 |

The unquoted result for native zsh is the one exception, and it is why the portable rule is the quoted form `eval "$(ssh-agent -s)"` in every shell.

| Platform or implementation | What differs | Basis |
|---|---|---|
| OpenSSH on Linux and the BSDs | `ssh-agent` is started by your shell, by a desktop session, or by socket activation with `LISTEN_FDS`/`LISTEN_PID` and `-D` or `-d` | ssh-agent.1 DESCRIPTION |
| macOS | a launchd-managed `/usr/bin/ssh-agent -l` is already running, with `SSH_AUTH_SOCK` pointing into `/var/run/com.apple.launchd.*/Listeners`; Apple's `ssh` reported `OpenSSH_10.5p1, LibreSSL 3.3.6` and Homebrew's `OpenSSH_10.6p2`; Apple's `ssh-add` adds `--apple-use-keychain` (store each passphrase in the user's keychain when adding) and `--apple-load-keychain` (add identities using stored passphrases), which replace the older `-K` and `-A` | observed on the macOS host (`ssh -V`, `ps`); Apple's `ssh-add(1)` installed at `/usr/share/man/man1/ssh-add.1` (as of 2026-11) |
| Windows | agents listen on a named pipe instead of a Unix socket | RFC 9987 section 6 |
| Dropbear | `dbclient -A` forwards to any OpenSSH-style agent found through `SSH_AUTH_SOCK` and the server sets `SSH_AUTH_SOCK` for the session, but the client only speaks the older `auth-agent-req@openssh.com` and `auth-agent@openssh.com` names and only the identities and sign requests, so there is no `session-bind` and no constraint handling on the Dropbear side; the server honors the `no-agent-forwarding` option | dbclient.1 (`-A`), dropbear.8 (`no-agent-forwarding`, `SSH_AUTH_SOCK`), cli-agentfwd.c and svr-agentfwd.c in the Dropbear tree (as of 2026-11) |
| OpenSSH older than 8.9 | no destination constraints; destination-constrained keys need 8.9 on the client, the server, and the agent | ssh-add.1 (`-h`), release notes 8.9 |
| OpenSSH older than 10.1 | sockets under `/tmp`, not cleaned by the agent | release notes 10.1 |
| OpenSSH older than 10.3 | only the `auth-agent-req@openssh.com` and `auth-agent@openssh.com` names | release notes 10.3; RFC 9987 section 7 |
| Any filesystem path | a socket path longer than `sun_path` cannot be bound, and the client truncates instead of failing | lab (`sunpath`, path-too-long test); authfd.c |

## Worked example

[lab](../labs/11-ssh-agent-and-forwarding/)

The lab has three layers, and the first two need no OpenSSH, so they run in every matrix image.

- `agentlab.c` is a toy agent, relay, and client that speak the RFC 9987 framing with a made-up key type, copy OpenSSH's size limits and lock rules, and print `ssh-agent -s` style text; it stands in for the agent so the tests can break and rebuild it freely.
- `agent-env.sh` and `ensure-demo.sh` are the shell code a real script would use to find or start an agent, run under the shell under test with the toy agent in place of `ssh-agent` and `ssh-add -l`.
- `capture-real-openssh.sh` runs the real `ssh-agent`, `ssh-add` and `ssh-keygen` once and prints a transcript; it is not in the bats suite because the matrix images carry no OpenSSH client.

Run the suite with `bats labs/11-ssh-agent-and-forwarding/`, or under another shell with `LAB_SHELL=dash bats labs/11-ssh-agent-and-forwarding/`.

The shell code under test, byte for byte (`labs/11-ssh-agent-and-forwarding/agent-env.sh`):

```sh
#!/bin/sh
# agent-env.sh: find or start an ssh-agent from POSIX sh. Source it with `. ./agent-env.sh`.
#
# agent_probe  succeeds like `ssh-add -l`: status 0 when the agent holds keys, 1 when it holds none,
#              2 when it cannot be reached (ssh-add.c exits 2 for "unable to contact the agent").
# agent_spawn  prints Bourne-shell lines that set SSH_AUTH_SOCK and SSH_AGENT_PID, like `ssh-agent -s`.
# Override both before calling agent_ensure to test against another agent.

agent_probe() {
  ssh-add -l
}

agent_spawn() {
  ssh-agent -s
}

# agent_status: print unset, dead, empty, or live for the agent that $SSH_AUTH_SOCK names.
agent_status() {
  if [ -z "${SSH_AUTH_SOCK-}" ]; then
    echo unset
    return 0
  fi
  agent_probe >/dev/null 2>&1
  case $? in
    0) echo live ;;
    1) echo empty ;;
    *) echo dead ;;
  esac
}

# agent_ensure: keep a reachable agent, otherwise start one and import its environment.
agent_ensure() {
  case $(agent_status) in
    live | empty) return 0 ;;
    *) ;;
  esac
  agent_env=$(agent_spawn) || return 1
  eval "$agent_env" >/dev/null
  case $(agent_status) in
    live | empty) return 0 ;;
    *) ;;
  esac
  return 1
}

# agent_stop: ask the agent we started to exit and forget its environment.
agent_stop() {
  if [ -n "${SSH_AGENT_PID-}" ]; then
    kill "$SSH_AGENT_PID" 2>/dev/null
  fi
  unset SSH_AGENT_PID SSH_AUTH_SOCK
}
```

The driver's `quoting` mode, as a simplified excerpt (the real file also starts the agent and defines `agent_spawn`):

```sh
out=$(agent_spawn)          # three lines: SSH_AUTH_SOCK=...; export ...; SSH_AGENT_PID=...; ...
want=$dir/q.sock            # $dir is "work  dir", two spaces
got=$(
  eval "$out" >/dev/null
  printf '%s\n' "$SSH_AUTH_SOCK"
)
# ... prints quoted=intact when "$got" = "$want"
got=$(
  eval $out >/dev/null      # unquoted on purpose
  printf '%s\n' "$SSH_AUTH_SOCK"
)
# ... prints unquoted=intact or unquoted=changed
```

The relay test, as a simplified excerpt of `ssh-agent-and-forwarding.bats`:

```sh
agentlab agent -t 60 -p a.pid -a s >/dev/null     # the "local" agent
agentlab relay -t 60 -p r.pid r s                 # r is the forwarded socket, a byte pump to s
agentlab client s peer                            # direct connection
agentlab client r peer                            # through the relay
```

### Output the lab asserts

The three driver modes print exactly this, in every shell family except the one marked:

```text
$ sh ensure-demo.sh status work
unset=unset
missing=dead
stale-file=socket
stale=dead
fresh=empty
loaded=live

$ sh ensure-demo.sh ensure work
before=dead
after=empty
exported=1
reused=yes
stopped=yes

$ sh ensure-demo.sh quoting "work  dir"
quoted=intact
unquoted=changed      # native zsh prints unquoted=intact
```

Other asserted lines, from the toy agent (the exit statuses mirror `ssh-add -l`: 1 for an empty agent, 2 when unreachable):

```text
The agent has no identities.        exit 1
success / alice                     after adding a key, exit 0
Error connecting to agent: Permission denied      exit 2, socket chmod 0400 or parent directory chmod 000
Error connecting to agent: Connection refused     exit 2, agent killed with SIGKILL, socket file still there
reply type=5 / closed               a 262144-byte message is answered, a 262145-byte one closes the connection
uid=U pid=P self=P                  direct: the agent sees the client's own pid
uid=U pid=R self=S                  through the relay: same uid U, the relay's pid R, not the client's S
```

The suite was run on this machine twice, before and after one small change to the toy client (`sh` is bash 5.3.15 in POSIX mode, `bats` 1.14.0, macOS 27.3, arm64); the second run printed `1..21` and `ok` for all 21 tests, with no agent or relay process left behind.
The other shells and Linux are the integrator's matrix run; nothing here claims they passed.

### The real tools, captured once

`labs/11-ssh-agent-and-forwarding/capture-real-openssh.sh` was run once with OpenSSH 10.6p2 (Homebrew build; the relative `-a agent.sock` is deliberate, so a long work directory cannot exceed `sun_path`).
Its transcript, trimmed to the lines that matter:

```text
$ ssh-add -l   # SSH_AUTH_SOCK unset
Could not open a connection to your authentication agent.
exit=2
$ ssh-agent -s -a agent.sock
SSH_AUTH_SOCK=agent.sock; export SSH_AUTH_SOCK;
SSH_AGENT_PID=84231; export SSH_AGENT_PID;
echo Agent pid 84231;
$ ls -l agent.sock
srw-------@ agent.sock
$ ssh-add -l   # empty agent
The agent has no identities.
exit=1
$ ssh-add -t 600 k1
Identity added: k1 (lab-key-EXAMPLE-NOT-A-REAL-KEY)
Lifetime set to 00:10:00
$ ssh-add -Q   # agent protocol extensions
session-bind@openssh.com
$ kill -USR1 AGENT_PID; ssh-add -l
The agent has no identities.
exit=1
$ ssh -F /dev/null -G example.invalid | grep -i -e forwardagent -e identityagent -e addkeystoagent
addkeystoagent false
forwardagent no
$ ssh-agent -k
unset SSH_AUTH_SOCK;
unset SSH_AGENT_PID;
echo Agent pid 84231 killed;
$ ssh-add -l   # after the agent was killed
Error connecting to agent: Connection refused
exit=2
```

Read it against the source: the unset-variable and the stale-socket cases are both status 2 with different messages; the agent after `kill -USR1` is alive and empty; `forwardagent no` is the default, so forwarding is always something you or a `Match` block turned on; and the last line is a relative-path artifact explained under Pitfalls.

## Pitfalls

> [!warning] Forwarding to a host where someone else is root
> Trigger: `ssh -A host` or `ForwardAgent yes` for a shared server, a bastion, a CI runner, or a host an attacker may control.
> Symptom: nothing, until a login you did not make appears in the logs of a machine your key reaches; any process with your uid on the remote host, and root there, can connect to the forwarded socket and ask your agent to sign.
> The manuals state it directly (ssh.1, `-A`; ssh_config.5, `ForwardAgent`):
> "Users with the ability to bypass file permissions on the remote host (for the agent's Unix-domain socket) can access the local agent through the forwarded connection."
> "An attacker cannot obtain key material from the agent, however they can perform operations on the keys that enable them to authenticate using the identities loaded into the agent."
> The agent's own page says the socket "is accessible only to the current user, but is easily abused by root or another instance of the same user" (ssh-agent.1, ENVIRONMENT).
> Fix: do not forward; use `ProxyJump` for the hop ([[SSH-Config-and-ProxyJump]]), a deploy key or short-lived [[SSH-Certificates]] for what the remote needs, and where forwarding is unavoidable constrain the keys (below).

> [!warning] Disabling forwarding on the server as a security control
> Trigger: setting `AllowAgentForwarding no` and calling the problem solved.
> Symptom: users with a shell still reach their own agent by running their own relay (for example `ssh -R` of a socket path, or `socat`); the setting does not stop them.
> `sshd_config.5` says so itself: "disabling agent forwarding does not improve security unless users are also denied shell access, as they can always install their own forwarders" (sshd_config.5, `AllowAgentForwarding`).
> Fix: treat it as policy and hygiene, and combine it with `no-agent-forwarding` or `restrict` in `authorized_keys` and certificate extensions (sshd.8; ssh-keygen.1) only where the shell access is also controlled.

> [!warning] A forwarded agent that can still load libraries (CVE-2023-38408, CVE-2016-10009)
> Trigger: agent forwarding to a hostile host, with an `ssh-agent` older than 9.3p2 (or 7.4 for the first report).
> Symptom: remote code execution on your local machine: a remote client could ask the agent to `dlopen()` and `dlclose()` any shared library under `/usr/lib*` through the PKCS#11 provider path, and Qualys chained four ordinary library side effects into a reliable one-shot exploit on Ubuntu Desktop with three extra packages (Qualys advisory, "Summary"; NVD scores it 9.8).
> The history: the 2010 PKCS#11 support, then the 7.4 (2016-12-19) allow-list `/usr/lib*/*,/usr/local/lib*/*` after Jann Horn's report (CVE-2016-10009), then 9.3p2 (2023-07-19), whose notes say "this release removes the ability for remote ssh-agent(1) clients to load PKCS#11 modules by default" and note that an empty allow-list (`ssh-agent -P ''`) also prevents it; NVD says the 2023 bug "exists because of an incomplete fix for CVE-2016-10009".
> Fix: run a current OpenSSH, keep `allow-remote-pkcs11` and `allow-remote-fido` off, and remember the marking of a remote client is done by `ssh`, so a third-party forwarder bypasses it (ssh-agent.1, `-O`).

> [!warning] Memory corruption reachable from the socket (CVE-2021-28041)
> Trigger: an agent before 8.5 that an attacker can connect to, which means a forwarded agent on a host with an attacker, or an unconstrained socket on a legacy OS.
> Symptom: a double free introduced in 8.2, which the release notes treat as potentially exploitable, with the most likely route "a user forwarding an agent either to an account shared with a malicious user or to a host with an attacker holding root access" (release notes 8.5; NVD CVE-2021-28041).
> Fix: upgrade, and do not forward.

> [!warning] `eval $(ssh-agent -s)` without quotes
> Trigger: the unquoted form in a script or dotfile, with a `$HOME` or socket directory containing whitespace, or any shell where the output gets split.
> Symptom: the path in `SSH_AUTH_SOCK` has runs of spaces collapsed to one (or, for paths with more complicated content, a syntax error), and `ssh-add` then says "No such file or directory"; the lab shows the collapse in every shell family except native zsh, where it works by accident and then breaks the day the script runs under `sh`.
> OpenSSH itself had to fix the same class of bug: the 10.3 notes say `ssh-agent` now escapes `SSH_AUTH_SOCK` paths sent to the shell, which "unbreaks ssh-agent for home directory paths that contain whitespace" (release notes 10.3, bz3884).
> Fix: `eval "$(ssh-agent -s)"`, always quoted.

> [!warning] A stale `SSH_AUTH_SOCK` in `tmux`, `screen`, or a long-lived shell
> Trigger: reconnecting to a remote host and attaching to an existing multiplexer session.
> Symptom: `ssh-add -l` exits 2, "Error connecting to agent: No such file or directory" or "Connection refused", because the session's variable still names the socket of the previous connection, which `sshd` removed at disconnect (session.c, `auth_sock_cleanup_proc`).
> Fix: refresh the variable from a shell that holds the current one; `tmux` does this itself for variables in its `update-environment` option, whose default includes `SSH_AUTH_SOCK` and `SSH_AGENT_PID` (tmux options-table.c); do not paper over it by pointing everything at a fixed path that any later login can replace.

> [!warning] Offering every agent key and running out of authentication attempts
> Trigger: an agent holding many keys, and a server with the default `MaxAuthTries 6`.
> Symptom: `Too many authentication failures`, before the key that would have worked is tried, because `ssh` offers agent keys in order and each rejected offer counts against the server's limit; OpenSSH 10.6 (2026-10-06) added `PubkeyAuthOptions max-pk-ok` (default 6) so that "key ok" queries have their own budget, but older servers do not have it (sshd_config.5; release notes 10.6).
> Fix: `IdentitiesOnly yes` with an explicit `IdentityFile` per host (ssh_config.5 says the option "is intended for situations where ssh-agent offers many different identities"), which also lets you point at the public key file alone so the private key stays in the agent.

> [!warning] A socket path longer than `sun_path`
> Trigger: a long `$HOME`, a deep `$TMPDIR` (common in CI and in containers), or a custom `-a` path.
> Symptom: the agent cannot start ("path ... too long for Unix domain socket"), or worse the client truncates: `ssh_get_authentication_socket_path` copies the name with `strlcpy` into `sun_path`, so a name past 103 bytes on macOS (107 on Linux) connects to a different path and reports "No such file or directory" for a socket that exists (misc-agent.c; authfd.c).
> With the default socket name at `$HOME` plus 41 bytes, a `$HOME` of more than 62 bytes breaks the default location on macOS (computed in Numbers and limits).
> Fix: keep the path short (`ssh-agent -a /tmp/a` style under a private directory, or `-A user:short`), and in tests use names relative to the working directory, as the lab does.

> [!warning] A relative `-a` path leaves a stale socket
> Trigger: `ssh-agent -a agent.sock` (a relative name) followed by `ssh-agent -k` or `kill`.
> Symptom: after the agent exits the file `agent.sock` is still there and `ssh-add -l` says "Connection refused" instead of "No such file or directory", which looks like a live-but-broken agent; the capture above shows it, and the cause is in the source: the agent child does `chdir("/")`, then at exit `unlink(socket_name)` on the relative name fails (ssh-agent.c, `main`, `cleanup_socket`; misc-agent.c, `agent_listener_cleanup`).
> Fix: pass an absolute `-a` path, or let the agent choose its own socket.

> [!warning] Treating `ssh-add -l` exit 1 as failure
> Trigger: `set -e` or `|| exit` around `ssh-add -l` in a bootstrap script.
> Symptom: the script dies on a healthy but empty agent, because 1 means "the agent has no identities" (ssh-add.c, `list_identities`; the manual calls 1 "the specified command fails") and only 2 means "unable to contact the authentication agent" (ssh-add.1, EXIT STATUS).
> Fix: classify the three outcomes, as `agent_status` in the lab does.

> [!warning] A locked agent that did not stay "local only"
> Trigger: relying on `ssh-add -x` plus remote-client restrictions, with an agent older than 10.5 (2026-08-11).
> Symptom: a locked agent refused `session-bind`, so a forwarded connection was not recognized as remote and could add PKCS#11 tokens and use destination-restricted keys; the release notes call this out ("operations that were intended to be limited to local use only could be performed remotely") (release notes 10.5).
> Fix: upgrade to 10.5 or later, and do not lean on locking as an access control for a forwarded agent.

> [!warning] Treating a confirm prompt as authorization
> Trigger: `ssh-add -c` as the only protection on a forwarded key.
> Symptom: the prompt says "Allow use of key ..." with a fingerprint and, for destination-constrained keys, the destination; an attacker who times the request near a real login gets a click, which the OpenSSH author calls "somewhat easy to phish" (agent-restrict.html; ssh-agent.c, `confirm_key`).
> Fix: combine confirmation with destination constraints, or use a FIDO key that needs a touch and a PIN (`verify-required`), and keep forwarding rare.

## Security and robustness

- Threat model, in the RFC's words (RFC 9987 section 10):
  "an attacker with unprivileged access to their victim's agent should be prevented from gaining a copy of any keys that have been loaded into it."
  "This may not preclude the attacker from stealing use of those keys."
  Everything in this note follows from those two sentences.
- What a connection to the agent can do: list public keys, sign any data with any key it can see (subject to constraints), add keys (including PKCS#11 and FIDO providers, which are blocked for remote clients by default), remove keys, lock and unlock; it cannot read a private key out.
- Who can connect: the agent's own uid and root (`getpeereid` check in `handle_socket_read`), plus any process the forwarding path hands the socket to; on the forwarded side that is the account `sshd` created the socket for, and root; the portable build supplies `getpeereid` from `SO_PEERCRED` or `getpeerucred` where the platform lacks it, and on a platform with neither its fallback returns the process's own uid, so the check is then vacuous (openbsd-compat/bsd-getpeereid.c).
- The agent defends its own memory: core dumps denied with `RLIMIT_CORE` 0, tracing disabled with `platform_disable_tracing`, keys held encrypted with a 16 KB prekey, and since 9.9 private keys kept out of core files in `ssh`, `sshd`, and `ssh-agent` on OpenBSD, Linux and FreeBSD (ssh-agent.c, `main`; release notes 8.1 and 9.9); RFC 9987 asks for the same and for side-channel-resistant signing.
- Reduce the lend: keep forwarding off by default, enable it per host in a `Match` or `Host` block, load forwarded keys with `ssh-add -h` destination constraints (8.9 or later on the client, the server, and the agent), `-t` a lifetime, and `-c` confirmation, and prefer hardware keys that require a touch (the FIDO web-safe guard keeps a forwarded agent from answering web challenges).
- Separate agents per trust domain: start a second agent with its own `-a` socket and point `IdentityAgent` at it for the hosts that need those keys, so the daily agent never holds production keys (ssh_config.5, `IdentityAgent`; ssh-agent.1, `-a`).
- Prefer short-lived credentials over agent-held long-lived keys: a certificate with a validity of minutes, added with `ssh-add` (the agent removes it shortly after expiry unless `-N`) turns a stolen use into a stolen few minutes ([[SSH-Certificates]]).
- Watch the supply chain of the socket path: `$TMPDIR` or `/tmp` sockets were reachable by any sandboxed process that could see `/tmp`, which is why 10.1 moved them (release notes 10.1).
- Fail-closed behaviours worth knowing: an unknown constraint aborts the add; a failed `session-bind` blocks constrained signatures; an agent that cannot parse a lock request aborts ("deliberately fatal") rather than guess (ssh-agent.c, `process_lock_agent`).
- Related hardening for scripts that handle the environment: [[Shell-Threat-Model]] and [[Close-on-Exec-and-Descriptor-Inheritance]] (the client sets `FD_CLOEXEC` on its agent socket).

## The principal's view

The decision is not "agent or no agent", it is "where do the keys live and who may ask them to sign".
Locally an agent is clearly right: it keeps a passphrase-protected key usable without repeated prompts, it keeps decrypted keys in one hardened process, and a hardware-backed key can live in it with a touch requirement.
Forwarding is the part to ration: it converts a trust boundary (you to the remote host) into a transitive one (the remote host's root to everything your keys reach), and the cost of a mistake is a login as you somewhere you did not intend.

The default I would set for a team is: no `ForwardAgent` anywhere; bastions through `ProxyJump`; hosts that must pull from a private repository get a read-only deploy key or a short-lived token; and where a human really must hop and use their identity on the far side, forward only a dedicated agent holding destination-constrained, lifetime-limited, confirm-on-use or touch-on-use keys, and require OpenSSH 8.9 or later everywhere on the path so that the constraints actually bind.

The trade-offs, named: constraints add operational load (known_hosts must have the right host keys on the machine that runs `ssh-add`, constraints name hosts by host key and so break across key rotation), they only bind on cooperating clients, and a per-use confirm costs a click per connection; short-lived certificates cost a CA and an issuance flow ([[SSH-Certificates]]).

Use a different tool when the job is not "a human hops hosts": for fleets and automation use certificates or workload identity and a bounded-privilege key per job ([[Fleet-Fan-Out-pssh-and-ansible-ad-hoc]]); for one-hop access use `ProxyJump`; for reaching a service rather than a login use a [[SSH-Port-Forwarding-and-Tunnels]] forward; and keep the shell glue here (find or start an agent, classify its state, quote the `eval`) as small as `agent_ensure`, because anything more elaborate belongs in a proper supervisor (a socket-activated unit, a launchd job) rather than a dotfile.

## Interview questions

> [!question] L5: What does `ssh-agent` hold, and what can a process that connects to its socket learn or do?
>
> > [!success]- Answer
> > It holds private keys decrypted in its own memory, shielded at rest with a symmetric key from a 16 KB prekey.
> > A connecting process can list public keys, ask for signatures with any key it can see, add or remove keys, and lock or unlock the agent.
> > It cannot extract a private key through the protocol, which is the design goal in RFC 9987 section 10, but stealing use of a key is enough to authenticate as you while the connection is open.
> >
> > Follow-up: Which constraints narrow what a connected process can do with a key?

> [!question] L5: Predict the output of these three lines and say why.
>
> > [!success]- Answer
> > ```sh
> > unset SSH_AUTH_SOCK; ssh-add -l >/dev/null 2>&1; echo "a=$?"
> > eval "$(ssh-agent -s)" >/dev/null; ssh-add -l >/dev/null 2>&1; echo "b=$?"
> > ssh-add k1 >/dev/null 2>&1; ssh-add -l >/dev/null 2>&1; echo "c=$?"
> > ```
> > It prints `a=2`, `b=1`, `c=0`, assuming `k1` is a key without a passphrase.
> > Status 2 means the agent cannot be contacted, which includes an unset or empty `SSH_AUTH_SOCK`.
> > Status 1 means the agent answered and holds no identities, and 0 means at least one key was listed (ssh-add.1, EXIT STATUS; the real transcript above shows 2, 1, and success).
> >
> > Follow-up: Which of the three would change if the agent socket existed but its process had been killed with `SIGKILL`?

> [!question] L5: Debug this script: it starts an agent but `git pull` still asks for the passphrase every run.
>
> > [!success]- Answer
> > ```sh
> > #!/bin/sh
> > ssh-agent -s
> > ssh-add ~/.ssh/id_ed25519
> > git pull
> > ```
> > `ssh-agent -s` only prints the assignments; nothing evaluates them, so `SSH_AUTH_SOCK` is never set in the script and `ssh-add` fails with status 2 (or talks to some other agent).
> > Also the agent that was started keeps running after the script exits, because the child detaches.
> > The fix is `eval "$(ssh-agent -s)" >/dev/null`, a `trap 'ssh-agent -k >/dev/null' EXIT` after it, and quoting; for a long-lived session reuse an existing agent as `agent_ensure` does.
> >
> > Follow-up: Why is `ssh-agent COMMAND` (the agent runs your command and exits with it) a tidier shape for a one-shot script?

> [!question] L6: Why is `ProxyJump` safer than agent forwarding for reaching a host behind a bastion?
>
> > [!success]- Answer
> > With `ProxyJump` the client opens a connection through the bastion to the target and the bastion only relays encrypted bytes; the end-to-end session and the authentication use your local agent directly, so no socket for your agent ever exists on the bastion.
> > With forwarding the bastion, and root on it, can connect to your agent for as long as you stay connected.
> > `ssh.1` calls a jump host "a safer alternative" in its `-A` description.
> >
> > Follow-up: What do you lose with `ProxyJump` when the target host must itself `git clone` with your identity?

> [!question] L6: A teammate reattaches to `tmux` after reconnecting and `ssh-add -l` fails though the agent is running locally; explain and fix it.
>
> > [!success]- Answer
> > The `tmux` server and its shells were started under the previous connection, so their `SSH_AUTH_SOCK` names the forwarded socket that `sshd` created for that connection and removed when it ended.
> > `ssh-add` gets "No such file or directory" (or "Connection refused" if something replaced it); the new connection created a new socket with a different name.
> > `tmux` refreshes `SSH_AUTH_SOCK` into a session when a client attaches, through its `update-environment` option; panes created before the attach keep the old value until you update them from a shell that has the current one.
> >
> > Follow-up: Why is a fixed symlink to "the latest socket" a poor fix?

> [!question] L6: `ssh` reports "Too many authentication failures" although the right key is in the agent; what happened and what do you change?
>
> > [!success]- Answer
> > `ssh` offers agent keys in order, each rejected offer is an authentication failure to the server, and the server disconnects after `MaxAuthTries` (default 6) before reaching the right key; OpenSSH 10.6 added a separate `max-pk-ok` budget for "key ok" queries.
> > Set `IdentitiesOnly yes` and an `IdentityFile` (a `.pub` file is enough to name an agent-held key) for that host so only the intended identity is offered.
> >
> > Follow-up: What does `IdentitiesOnly` do to keys that appear in the agent but not in any `IdentityFile`?

> [!question] L7: Describe exactly how an agent can tell a forwarded connection from a local one, and what defeats the check.
>
> > [!success]- Answer
> > It cannot tell from the socket, because the connecting process is your own `ssh` with your own uid; the OpenSSH client therefore sends `session-bind@openssh.com` first, carrying the server host key, the session identifier, the server's signature over it from the key exchange, and a flag saying whether the bind is for forwarding.
> > The agent verifies the signature and records the (host key, session id, forwarding) tuple per connection, up to 16, and uses it to evaluate destination constraints and to mark the connection remote, so that remote clients may not load PKCS#11 or FIDO providers.
> > A different forwarder (`socat`, a hand-written relay) sends no bind, so the agent treats the connection as local; and a locked agent refused binds before 10.5.
> >
> > Follow-up: Why does the signature in the bind matter, as opposed to just sending the host name?

> [!question] L7: Engineers hop through a bastion to production hosts and some hosts must reach a private Git server; what policy do you configure?
>
> > [!success]- Answer
> > No default `ForwardAgent`; `ProxyJump` for the bastion; for hosts that fetch from Git, deploy keys or short-lived certificates instead of forwarding; if forwarding stays for a few workflows, a separate agent per trust domain with keys added `ssh-add -t SECONDS -c -h` destination constraints so each key works only from the engineer's machine to the named host and the named user, require 8.9 or later on clients, servers and agents, and a FIDO key with a touch for production.
> > Add server-side `no-agent-forwarding` or `restrict` for service accounts, and log connections that arrive through forwarded agents.
> > The limits to state: constraints identify hosts by host key, bind only against cooperating `ssh`, and a remote user can still use a permitted key to a permitted destination while connected.
> >
> > Follow-up: How do you roll the constraints when a production host key is rotated?

> [!question] L7: A reviewer says "the agent checks the connecting uid, so a remote attacker cannot use my forwarded agent". Rebut it, and say what the lab shows.
>
> > [!success]- Answer
> > The uid check protects the local socket against other local users, and the forwarded socket on the remote host has the same owner as the remote session, so the attacker is already that uid or root there.
> > The connection that reaches the agent is made by your own `ssh` client, which the agent sees as your uid, so a relay erases the real origin; the lab's relay shows the agent reporting the same uid and the relay's pid instead of the real client's pid.
> > What limits the attacker is the key list, constraints, and lifetimes, not the identity check.
> >
> > Follow-up: What would you log on the remote host to detect use of a forwarded agent by someone else?

> [!question] L7: Walk through the CVE-2023-38408 chain and say which three controls break it.
>
> > [!success]- Answer
> > A remote client of a forwarded agent could ask it to load a PKCS#11 provider path; the agent's helper `dlopen()`s anything matching the allow-list `/usr/lib*/*,/usr/local/lib*/*` and `dlclose()`s it if it has no `C_GetFunctionList`; Qualys chained four side effects of ordinary libraries into code execution on the machine running the agent.
> > It needs forwarding to an attacker-controlled host plus the right libraries installed locally; fixing any link breaks it: upgrade to 9.3p2 or later, which blocks remote clients from loading PKCS#11 modules by default, start the agent with an empty or narrow `-P` allow-list, and do not forward to hosts you do not trust.
> >
> > Follow-up: Why does "ssh-agent loads the library in a separate helper process" not make this safe?

## Related

Prerequisites: [[SSH-Protocol-and-Keys]]

Next: [[SSH-Config-and-ProxyJump]]

See also: [[SSH-In-Depth-Keys-Forwarding-Certificates-and-FIDO2]], [[SSH-Port-Forwarding-and-Tunnels]], [[SSH-Certificates]], [[SSH-Multiplexing-ControlMaster]], [[Field-Splitting-and-IFS]], [[The-eval-Builtin]], [[Environment-Variables-and-Inheritance]], [[Permissions-umask-and-Special-Bits]], [[Shell-Threat-Model]]

## Further reading

- RFC 9987, "Secure Shell (SSH) Agent Protocol" (https://www.rfc-editor.org/rfc/rfc9987.txt): the normative wire format, constraint and message numbers, forwarding channel names, and the security considerations quoted above.
- OpenSSH `PROTOCOL.agent` and `PROTOCOL` section 3.1 (https://raw.githubusercontent.com/openssh/openssh-portable/master/PROTOCOL.agent): `session-bind@openssh.com`, `restrict-destination-v00@openssh.com`, `associated-certs-v00@openssh.com`, and host-bound public key authentication.
- "SSH agent restriction" (https://www.openssh.com/agent-restrict.html): the design reasoning behind destination constraints and their stated limitations.
- OpenSSH release notes (https://www.openssh.com/releasenotes.html): the dated record of every agent change in the timeline table.
- `ssh-agent.c`, `authfd.c`, `misc-agent.c`, `session.c`, `clientloop.c`, `sshconnect2.c` in `openssh-portable` (https://github.com/openssh/openssh-portable): the behavior, limits, and checks cited by function name.
- `ssh-agent(1)`, `ssh-add(1)`, `ssh_config(5)`, `sshd_config(5)`, `sshd(8)` in the same repository: option semantics and the "use with caution" text.
- Qualys Security Advisory on CVE-2023-38408 (https://www.qualys.com/2023/07/19/cve-2023-38408/rce-openssh-forwarded-ssh-agent.txt): how a forwarded agent became code execution, and why helper processes are not a boundary.
- `unix(7)` (https://man7.org/linux/man-pages/man7/unix.7.html): socket permissions, `sun_path` size, and why socket file modes are not portable security.
- POSIX.1-2024 XCU 2.6.3, 2.6.5 and 2.15 `eval` (https://pubs.opengroup.org/onlinepubs/9799919799/utilities/V3_chap02.html): the specification behind `eval "$(ssh-agent -s)"` and its quoting rules.
