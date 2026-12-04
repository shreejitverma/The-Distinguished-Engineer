---
type: concept
track: [sde, distinguished, cloud-ai]
level:
status: solid
last_reviewed:
sources:
  - "https://www.rfc-editor.org/rfc/rfc4250.txt"
  - "https://www.rfc-editor.org/rfc/rfc4251.txt"
  - "https://www.rfc-editor.org/rfc/rfc4252.txt"
  - "https://www.rfc-editor.org/rfc/rfc4253.txt"
  - "https://www.rfc-editor.org/rfc/rfc4254.txt"
  - "https://www.rfc-editor.org/rfc/rfc4256.txt"
  - "https://www.rfc-editor.org/rfc/rfc4344.txt"
  - "https://www.rfc-editor.org/rfc/rfc4716.txt"
  - "https://www.rfc-editor.org/rfc/rfc5656.txt"
  - "https://www.rfc-editor.org/rfc/rfc8308.txt"
  - "https://www.rfc-editor.org/rfc/rfc8332.txt"
  - "https://www.rfc-editor.org/rfc/rfc8709.txt"
  - "https://www.rfc-editor.org/rfc/rfc8731.txt"
  - "https://www.rfc-editor.org/rfc/rfc9142.txt"
  - "https://raw.githubusercontent.com/openssh/openssh-portable/master/PROTOCOL"
  - "https://raw.githubusercontent.com/openssh/openssh-portable/master/PROTOCOL.key"
  - "https://raw.githubusercontent.com/openssh/openssh-portable/master/kex.c"
  - "https://raw.githubusercontent.com/openssh/openssh-portable/master/packet.c"
  - "https://raw.githubusercontent.com/openssh/openssh-portable/master/myproposal.h"
  - "https://raw.githubusercontent.com/openssh/openssh-portable/master/ssh.h"
  - "https://raw.githubusercontent.com/openssh/openssh-portable/master/cipher-chachapoly.c"
  - "https://raw.githubusercontent.com/openssh/openssh-portable/master/kexmlkem768x25519.c"
  - "https://raw.githubusercontent.com/openssh/openssh-portable/master/ssh-keygen.1"
  - "https://raw.githubusercontent.com/openssh/openssh-portable/master/sshd.8"
  - "https://raw.githubusercontent.com/openssh/openssh-portable/master/sshd_config.5"
  - "https://raw.githubusercontent.com/openssh/openssh-portable/master/ssh_config.5"
  - "https://www.openssh.com/txt/release-6.5"
  - "https://www.openssh.com/txt/release-8.2"
  - "https://www.openssh.com/txt/release-8.5"
  - "https://www.openssh.com/txt/release-8.8"
  - "https://www.openssh.com/txt/release-9.0"
  - "https://www.openssh.com/txt/release-9.5"
  - "https://www.openssh.com/txt/release-9.6"
  - "https://www.openssh.com/txt/release-9.8"
  - "https://www.openssh.com/txt/release-9.9"
  - "https://www.openssh.com/txt/release-10.0"
  - "https://www.openssh.com/txt/release-10.1"
  - "https://www.openssh.com/txt/release-10.3"
  - "https://www.openssh.com/txt/release-10.4"
  - "https://www.openssh.com/txt/release-10.5"
  - "https://www.openssh.com/txt/release-10.6"
  - "https://services.nvd.nist.gov/rest/json/cves/2.0?cveId=CVE-2023-48795"
  - "https://services.nvd.nist.gov/rest/json/cves/2.0?cveId=CVE-2024-6387"
  - "https://services.nvd.nist.gov/rest/json/cves/2.0?cveId=CVE-2008-0166"
  - "https://services.nvd.nist.gov/rest/json/cves/2.0?cveId=CVE-2016-0777"
  - "https://services.nvd.nist.gov/rest/json/cves/2.0?cveId=CVE-2018-15473"
  - "https://services.nvd.nist.gov/rest/json/cves/2.0?cveId=CVE-2024-3094"
  - "https://www.openwall.com/lists/oss-security/2024/03/29/4"
  - "https://raw.githubusercontent.com/openssh/openssh-portable/master/kex.h"
  - "https://raw.githubusercontent.com/openssh/openssh-portable/master/sshkey.c"
  - "https://raw.githubusercontent.com/mkj/dropbear/master/CHANGES"
  - "https://www.libssh.org/security/advisories/CVE-2023-48795.txt"
  - "https://learn.microsoft.com/en-us/windows-server/administration/openssh/openssh-overview"
---

# SSH Protocol and Keys

> [!summary] Claim
> SSH is three stacked protocols over one TCP connection (an authenticated key exchange that makes an encrypted packet stream, a user-authentication layer that proves a private key signed this exact session, and a channel multiplexer), and every operational skill with `ssh`, `sshd`, and `ssh-keygen` is a statement about which bytes are signed, which are encrypted, and which file holds the key.

Part of [Networking and SSH from the Shell](README.md) in [Shell and Unix Engineering](../README.md).

All OpenSSH facts below are against the OpenSSH master tree and release notes read on 2026-11-28 (OpenSSH 10.6, released 2026-10-06), and against the macOS and Homebrew builds on the author's machine (OpenSSH 10.5p1 with LibreSSL, and 10.6p2 with OpenSSL).
Version-dependent defaults are dated `(as of 2026-11)`.

## TL;DR

- Mechanism: version-string exchange, then `SSH_MSG_KEXINIT` lists, then an ephemeral key exchange whose hash `H` is signed by the server host key, then `SSH_MSG_NEWKEYS`; only after that does the client prove a private key by signing data that starts with the session identifier (RFC 4253 sections 4.2, 7, 8; RFC 4252 section 7).
- Rule: trust a server only through its host key (`known_hosts`, a CA, or a fingerprint you checked out of band), trust a user only through a public key listed in `authorized_keys` or signed by a trusted CA, and give each private key its own file with a passphrase and a bcrypt KDF.
- Trap: a host key mismatch, a `known_hosts` entry written by a first-use prompt, and a key file with the wrong mode all fail differently, and `StrictHostKeyChecking=no` turns the first failure into a silent man-in-the-middle window (RFC 4251 section 4.1).
- Portability fact: the wire protocol is fixed by RFCs, but defaults are not: OpenSSH 10.6 offers `mlkem768x25519-sha256` first and `ssh-keygen` writes Ed25519 with 32 KDF rounds, while macOS 10.5p1 writes 24 rounds, and DSA is gone from 10.0 (measured here; release notes 9.5, 10.0, 10.6).
- When not to use it: do not use raw long-lived user keys for a fleet (use certificates, [[SSH-Certificates]]), do not use `ssh` as a transport for secrets you could keep out of argv, and do not expose `sshd` password authentication to the internet.

## Mental model

```mermaid
flowchart TD
  T["TCP connection<br/>port 22"] --> V["Identification lines<br/>SSH-2.0-software CR LF, both sides send first"]
  V --> K["SSH_MSG_KEXINIT x2 in clear<br/>name-lists: kex, host key, cipher, MAC, compression"]
  K --> X["Key exchange<br/>client and server contribute ephemeral values"]
  X --> H["Exchange hash H = hash of V_C, V_S, I_C, I_S, K_S, e, f, K<br/>server signs H with its host key"]
  H --> N["SSH_MSG_NEWKEYS<br/>six keys derived from K, H, session id"]
  N --> E["Encrypted binary packets<br/>length, padding, payload, MAC or AEAD tag"]
  E --> U["ssh-userauth service<br/>none probe, publickey, password, keyboard-interactive"]
  U --> S["Signature over session id and request fields<br/>proves the private key"]
  S --> C["ssh-connection service<br/>channels: session, direct-tcpip, forwarded-tcpip"]
  KH["known_hosts, CA marker, SSHFP"] -. "verifies K_S" .-> H
  AK["authorized_keys, TrustedUserCAKeys"] -. "authorizes key" .-> S
```

Read the arrows top to bottom: TCP carries two human-readable identification lines, then two cleartext `KEXINIT` packets that each side hashes into `H`, so tampering with the negotiation changes `H` and the host-key signature fails.
The key exchange gives both sides a shared secret `K`; the server signs `H` with its host key, and the client checks that key against `known_hosts` (the dashed arrow), which is the only moment the server is authenticated.
`NEWKEYS` switches both directions to the negotiated cipher, and from then on the user-authentication service asks the client to sign a blob that begins with the session identifier (the first `H`), so a signature cannot be replayed on another connection.
Only after `SSH_MSG_USERAUTH_SUCCESS` does the connection service open channels, which is where shells, `sftp`, and the forwarding covered in [[SSH-Port-Forwarding-and-Tunnels]] live.

## How it works

### Layers and their specifications

RFC 4251 defines the architecture and the data types: `uint32` big-endian, `string` as a `uint32` length then bytes, `mpint` as a string holding a two's-complement integer (a positive number whose top bit is set needs a leading zero byte), and `name-list` as a comma-separated string.
RFC 4253 is the transport layer (identification, binary packets, algorithm negotiation, key exchange, rekeying).
RFC 4252 is user authentication, and RFC 4254 is the connection protocol (channels).
Message numbers are allocated by layer: 1 to 19 transport generic, 20 to 29 algorithm negotiation, 30 to 49 key-exchange specific, 50 to 59 user authentication generic, 60 to 79 method specific, then connection protocol messages from 80 (RFC 4250 section 4.1.1 and RFC 4251 section 7 give the ranges; RFC 4252 section 6; RFC 4254 section 9 lists 80 to 100).
A message of 80 or higher before authentication completes is an error to which the server must respond by disconnecting (RFC 4252 section 6).
Algorithm names without an at-sign are reserved for IANA; vendor extensions use `name@domain`, at most 64 characters, which is why OpenSSH ciphers read `chacha20-poly1305@openssh.com` (RFC 4251 section 6).

### The identification exchange

When the TCP connection opens, both sides must send `SSH-protoversion-softwareversion SP comments CR LF`, at most 255 characters including the CR LF, with `protoversion` equal to `2.0` (RFC 4253 section 4.2).
The server may send other lines first, which must not begin with `SSH-`; the stated purpose is to let TCP wrappers print an error before disconnecting (RFC 4253 section 4.2).
A server that also supports the old protocol 1 identifies as `1.99` (RFC 4253 section 5.1).
These strings, minus the CR LF, are `V_C` and `V_S` in the exchange hash, so a man in the middle cannot rewrite a version string to trigger a downgrade without breaking the host-key signature.

OpenSSH implements this in `kex_exchange_identification()` (kex.c, master 2026-11).
Read the code order: it writes its own `SSH-2.0-OpenSSH_x.y` line first, then loops reading the peer's bytes one at a time.
It accepts a bare LF, rejects a NUL or a CR not followed by LF, caps a line at `SSH_MAX_BANNER_LEN` (8192, ssh.h), skips up to `SSH_MAX_PRE_BANNER_LINES` (1024) non-`SSH-` lines when it is the client, and refuses pre-banner lines from a client when it is the server.
It accepts major version 2, and major version 1 only with minor 99; anything else logs `Protocol major versions differ`.
So the 255-character limit in the RFC is not what OpenSSH enforces: the lab sends an 8000-byte line and the client proceeds, and a 9000-byte line makes it fail with `invalid format`.
The software-version string is also used for bug-compatibility flags (`compat_banner()`), which is how implementation quirks are worked around without a protocol change.

### The binary packet protocol

After the identification lines, everything is a binary packet (RFC 4253 section 6):

```text
uint32    packet_length        (not counting itself or the MAC)
byte      padding_length       (at least 4, at most 255)
byte[n1]  payload             (n1 = packet_length - padding_length - 1)
byte[n2]  random padding
byte[m]   mac                  (absent when the cipher is AEAD)
```

`4 + packet_length` must be a multiple of the larger of 8 and the cipher block size, even for stream ciphers, so the minimum packet is 16 bytes plus the MAC.
The MAC, in the original construction, is `MAC(key, sequence_number || unencrypted_packet)`.
The sequence number is an implicit `uint32` that starts at 0, increments for every packet whether or not encryption is on, never resets at rekey (in the original protocol), and wraps after 2^32 packets (RFC 4253 section 6.4).
Every implementation must handle a payload of 32768 bytes and a total packet of 35000 bytes (RFC 4253 section 6.1); OpenSSH reads up to `PACKET_MAX_SIZE` of 256 KiB (packet.c).

The original order is MAC-then-encrypt, and the length field is itself encrypted, so a receiver must decrypt a length before it can authenticate anything.
OpenSSH documents the consequence in PROTOCOL section 1.5: decryption of unauthenticated ciphertext is a decryption oracle, so it added `-etm` MACs that compute `MAC(key, sequence_number || packet_length || encrypted_packet)` and send the length in clear.
The default MAC list puts the `-etm` variants first (myproposal.h `KEX_SERVER_MAC`).
AEAD ciphers avoid the question: `aes128-gcm@openssh.com` and `aes256-gcm@openssh.com` implement RFC 5647 with the changed negotiation rules of draft-miller-sshm-aes-gcm (PROTOCOL section 1.6), and `chacha20-poly1305@openssh.com` uses two ChaCha20 instances.
In `chachapoly_crypt()` (cipher-chachapoly.c) the packet sequence number is the nonce, the Poly1305 key is the first 32 bytes of the main cipher's keystream at counter 0, the payload is encrypted from counter 1, and the 4-byte length is encrypted separately by a second instance keyed from the other half of a 64-byte key (`header_ctx` is keyed from `key + 32`).
Keeping the length under its own key lets a receiver decrypt the 4-byte length to find the packet boundary before it has verified the tag, without exposing any payload.

### Algorithm negotiation: `SSH_MSG_KEXINIT`

Each side sends one `KEXINIT` (message 20) before any encryption (RFC 4253 section 7.1):

```text
byte      SSH_MSG_KEXINIT
byte[16]  cookie
name-list kex_algorithms
name-list server_host_key_algorithms
name-list encryption_algorithms_client_to_server
name-list encryption_algorithms_server_to_client
name-list mac_algorithms_client_to_server
name-list mac_algorithms_server_to_client
name-list compression_algorithms_client_to_server
name-list compression_algorithms_server_to_client
name-list languages_client_to_server
name-list languages_server_to_client
boolean   first_kex_packet_follows
uint32    0
```

The selection rule is asymmetric: for each category, the chosen algorithm is the first on the client's list that is also on the server's list.
The two directions are chosen independently for cipher, MAC, and compression.
For key exchange there is an extra condition: the chosen method must be compatible with a host key algorithm both sides support, because a signature-based method needs a signature-capable host key.
If either side guessed the first kex and host-key algorithms correctly, a `first_kex_packet_follows` packet that was already sent is used; if the guess was wrong, that packet is ignored (RFC 4253 section 7.1).
The OpenSSH 10.6p2 client sends the flag as 0 (the lab reads `first_kex_packet_follows=0` from the real client).
The cookie, 16 random bytes, makes it impossible for either side to fully determine the keys and session identifier (RFC 4253 section 7.1; `KEX_COOKIE_LEN` is 16 in kex.h).

Two details turn this from a pure RFC mechanism into what actually runs.
First, `kex_proposal_populate_entries()` (kex.c) appends `ext-info-c,kex-strict-c-v00@openssh.com` to the client's kex list (and `ext-info-s,kex-strict-s-v00@openssh.com` to the server's), so these capability flags ride inside the list that is hashed into `H`.
Second, an `-o KexAlgorithms=X` option replaces the default list but the two markers are still appended: the lab asserts `curve25519-sha256,ext-info-c,kex-strict-c-v00@openssh.com` from a real client.
Because the client's first choice wins, the order of your `KexAlgorithms` and `Ciphers` lists is policy; the server's order matters only as a filter.

The cleartext lists are also a fingerprint.
The OpenSSH 10.6p2 client sends a `KEXINIT` packet of 1708 bytes (1712 with the length field) in the default configuration, measured by the lab, and a different one for a different client, which is how scanners identify implementations without authenticating.

### Key exchange and the exchange hash

For classic Diffie-Hellman (RFC 4253 section 8) the client sends `e = g^x mod p`, the server answers with its host key `K_S`, `f = g^y mod p`, and a signature `s` over `H`, where

```text
H = hash(V_C || V_S || I_C || I_S || K_S || e || f || K)
```

`I_C` and `I_S` are the payloads of the two `KEXINIT` messages, each encoded as a string.
Values of `e` and `f` outside `[1, p-1]` must not be sent or accepted.
The client then verifies that `K_S` is really the server's key (this is the host-key check) and verifies `s` over `H`.
The same shape is used for ECDH (RFC 5656), for `curve25519-sha256` (RFC 8731, which also registers the name previously deployed as `curve25519-sha256@libssh.org`), and for the hybrids.
RFC 8731 section 3.1 differs from RFC 5656 in how the shared secret becomes the `mpint` `K`: the 32 raw output bytes of X25519 are interpreted as an unsigned fixed-length integer in network byte order, and that integer is then encoded as an `mpint` per RFC 4251 section 5.

The hybrid methods are what changed the OpenSSH defaults.
`sntrup761x25519-sha512@openssh.com` became the default in OpenSSH 9.0 (release notes 9.0, 2022-04-08); `mlkem768x25519-sha256` became available by default in 9.9 and the default in 10.0 (release notes 9.9, 10.0).
In `kexmlkem768x25519.c` the server builds a buffer from the ML-KEM-768 shared secret followed by the X25519 shared secret, hashes it with the method's hash, and encodes that digest as the `string` that serves as `K`.
So breaking the exchange requires breaking both X25519 and ML-KEM-768, which is the "no less strong than curve25519" claim in the 10.0 release notes.
The motivation is store-now-decrypt-later: an attacker who records ciphertext today and gets a quantum computer later can only recover sessions protected by a non-hybrid exchange.
OpenSSH 10.1 added a client warning when a non-post-quantum key agreement is negotiated (`WarnWeakCrypto`), and 10.6 added the same option to `sshd` (release notes 10.1, 10.6).
The server host-key signature is still classical, so the hybrid protects confidentiality against a future adversary but not authentication against a present one; that is why 10.6 enabled the composite signature `ssh-mldsa44-ed25519` (release notes 10.6, which also say it no longer carries the `@openssh.com` suffix and that keys from the earlier experimental support must be regenerated).
RFC 9142 sets the requirement levels for key-exchange method names (it lists `curve25519-sha256` as SHOULD, the `ecdh-sha2-nistp*` methods as SHOULD, and `diffie-hellman-group14-sha256` as the one MUST, which is the method the OpenSSH 10.0 server default no longer offers).

### Key derivation, `NEWKEYS`, and rekeying

`K` and `H` become six values with the same hash: the initial IVs, encryption keys, and integrity keys for each direction, derived as `HASH(K || H || X || session_id)` with `X` being the letters `A` through `F`; longer keys are extended by hashing the key so far (RFC 4253 section 7.2).
The `H` of the first exchange is the session identifier and never changes, even after later exchanges.
Each side sends `SSH_MSG_NEWKEYS` (21) and starts using the new keys for everything it sends afterwards.

Rekeying reuses the whole mechanism over the encrypted channel, with the session identifier unchanged and all keys recomputed (RFC 4253 section 9).
The RFC recommends rekeying after 1 GB or one hour, whichever comes first.
RFC 4344 section 3 tightens that: rekey at least every 2^32 outgoing packets (preferably after 2^31) and before encrypting more than 2^(L/4) blocks for block size L bits.
OpenSSH enforces this in `packet.c`: `MAX_PACKETS` is 2^31, the hard block limit is `1 << (block_size*2)` blocks for 16-byte blocks (which is 2^32 blocks, 64 GiB, derived from that expression) and 1 GiB for smaller blocks (the "RFC4344 section 3.2" comment in the source), and `RekeyLimit` can only lower it.
The documented default is "between 1G and 4G, depending on the cipher", with no time-based rekey unless you set one (ssh_config.5).
OpenSSH 10.3 stopped working around peers that do not support rekeying, so such a peer now fails when its transport needs a rekey (release notes 10.3).
OpenSSH 10.4 made a post-authentication rekey stricter: a peer that sends non-KEX messages during re-exchange is disconnected, as RFC 4253 section 7.1 already required (release notes 10.4).

### Strict KEX and the Terrapin attack

The binary packet protocol had a real design flaw, not just an implementation bug.
In the Terrapin attack (CVE-2023-48795; NVD published 2023-12-18, CVSS 3.1 base score 5.9), a man in the middle on the TCP path inserts messages before encryption starts and deletes the same number of messages right after, and because the sequence number never resets and early messages are not bound into `H`, neither peer notices.
The OpenSSH 9.6 notes call the impact limited: the most serious consequence found was deleting the `SSH2_MSG_EXT_INFO` message, which can disable part of the keystroke-timing obfuscation added in 9.5.
The fix is "strict KEX", enabled when both sides advertise it in the kex list (the two `kex-strict-*-v00@openssh.com` markers above).
It makes two changes: any unexpected message during key exchange (even a previously legal `SSH_MSG_DEBUG`) terminates the connection, and the MAC sequence counter is reset at the end of each key exchange; the source resets `p_send.seqnr` when sending `NEWKEYS` if `kex_strict` is set (packet.c).
The practical rule is that the fix needs both ends: a patched client talking to an unpatched server silently does not get it.
The 10.0 note that `sshd` moved authentication into a separate `sshd-auth` binary, and the 10.4 note about a pre-authentication denial of service in GSSAPI, show the same trend: keep the pre-authentication surface small.

### Extension negotiation: `ext-info`

RFC 8308 adds a way to send extra facts without changing the `KEXINIT` format.
A client that wants them puts `ext-info-c` in its kex list, a server `ext-info-s`, and the receiving side may then send `SSH_MSG_EXT_INFO` (message 7) right after `NEWKEYS` with name-value pairs.
The key one is `server-sig-algs`: the list of public-key signature algorithms the server accepts for user authentication.
It exists because RSA keys have one key type (`ssh-rsa`) but three signature algorithms, and the client cannot guess which the server accepts.
OpenSSH adds its own: `ping@openssh.com` for the transport-level `SSH2_MSG_PING` (192) and `SSH2_MSG_PONG` (193), and `ext-info-in-auth@openssh.com` to allow a second `EXT_INFO` during authentication (PROTOCOL sections 1.8 and 1.10).
The most serious practical effect of the Terrapin attack described above was the deletion of exactly this message, which is why strict KEX matters for it.

### The authentication layer

After key exchange the client sends `SSH_MSG_SERVICE_REQUEST` for `ssh-userauth` (RFC 4250 lists the service names `ssh-userauth` and `ssh-connection`).
The server drives authentication: each failure carries the list of methods that can continue and a `partial success` boolean (`SSH_MSG_USERAUTH_FAILURE`, 51), and the client picks (RFC 4252 section 5.1).
The `none` method exists only to ask which methods are available; it must not be listed as supported and fails unless the user needs no authentication (RFC 4252 section 5.2).
RFC 4252 recommends a 10-minute authentication timeout and a 20-attempt limit; OpenSSH's defaults are stricter: `LoginGraceTime` 120 seconds and `MaxAuthTries` 6 (sshd_config.5).

Public-key authentication, the only method every implementation must support, runs in two steps (RFC 4252 section 7).
First the client may query: a `SSH_MSG_USERAUTH_REQUEST` with the `publickey` method, the boolean `FALSE`, the algorithm name, and the key blob.
The server answers `SSH_MSG_USERAUTH_PK_OK` (60) if the key would be acceptable, or `FAILURE`.
The query exists so the client can avoid a passphrase prompt or a hardware-token touch for a key that will be refused.
Then the client sends the same request with `TRUE` and a signature over:

```text
string    session identifier
byte      SSH_MSG_USERAUTH_REQUEST
string    user name
string    service name
string    "publickey"
boolean   TRUE
string    public key algorithm name
string    public key to be used for authentication
```

Everything that matters is inside the signed blob: the session identifier ties it to this connection, and the user name and service name stop an attacker from retargeting a captured signature.
The signature algorithm name is separate from the key type: an RSA key signs with `rsa-sha2-256` or `rsa-sha2-512` (RFC 8332), where the original `ssh-rsa` meant RSA with SHA-1.
OpenSSH supported the SHA-2 variants from 7.2, and disabled `ssh-rsa` (SHA-1) signatures by default in 8.8, citing a chosen-prefix collision cost under USD 50,000; existing RSA keys keep working because they negotiate the SHA-2 algorithm (release notes 8.5, 8.8).
Servers count queries and attempts against `MaxAuthTries`; OpenSSH 10.6 separates "key ok" queries with `PubkeyAuthOptions max-pk-ok:N` (default 6) so an agent holding many keys does not exhaust the limit before the right key is tried (release notes 10.6).
An unusual consequence is `ssh -Z user@host` in 10.5, which prints the keys that would be tried in order (release notes 10.5).

The other methods: `password` sends the password inside the encrypted transport (RFC 4252 section 8, which says password authentication should be disabled if there is no confidentiality), `keyboard-interactive` (RFC 4256) is a generic prompt-response method used for one-time codes and PAM, and `hostbased` authenticates the client host, not the user (RFC 4252 section 9).
`AuthenticationMethods` in `sshd_config` chains methods by using the partial-success flag, for example key then one-time code.

### The connection layer

After `SSH_MSG_USERAUTH_SUCCESS` (52), the `ssh-connection` service multiplexes channels over the one encrypted stream (RFC 4254).
`SSH_MSG_CHANNEL_OPEN` (90) carries a channel type, an initial window size, and a maximum packet size; data is flow-controlled by `SSH_MSG_CHANNEL_WINDOW_ADJUST` (93), so a slow consumer on one channel does not stall the others except through the shared TCP stream.
Shells, commands, and subsystems are `SSH_MSG_CHANNEL_REQUEST` (98) with types such as `pty-req`, `shell`, `exec`, and `subsystem`.
This note stops here; forwarding, multiplexing, and quoting live in [[SSH-Port-Forwarding-and-Tunnels]], [[SSH-Multiplexing-ControlMaster]], and [[SSH-Remote-Command-Quoting]].
One security-relevant fact belongs here because it is a protocol property: compression is shared across all channels, and a chosen-plaintext attack can recover secrets from one channel through the shared dictionary, so OpenSSH 10.6 disabled the LZ77 stage, which makes `Compression` less effective (release notes 10.6).

### Host keys and `known_hosts`

The client must know the server's host key a priori, by one of two trust models: a local name-to-key database, or a CA that certified the name-to-key association (RFC 4251 section 4.1).
RFC 4251 also allows not checking on first connection, which gives protection against passive listening only and is vulnerable to an active man in the middle; it says implementations SHOULD NOT normally allow that by default.
OpenSSH's `StrictHostKeyChecking` controls it: `yes` never adds keys and refuses changed keys (ssh_config.5).

The `known_hosts` format (sshd.8, SSH_KNOWN_HOSTS FILE FORMAT) is one line per key: optional marker, comma-separated host patterns, key type, base64 key, comment.
Patterns support `*`, `?`, and `!` negation, and a non-default port is written `[host]:port`.
The markers are `@cert-authority` (the line holds a CA key) and `@revoked` (the key is never accepted).
A hashed host name starts with `|1|`, then a base64 salt, `|`, and a base64 hash; only one hashed name may appear on a line and no wildcards or negation apply.
`HashKnownHosts` hashes new entries and `ssh-keygen -H` hashes an existing file, keeping the original as `known_hosts.old`; the lab confirms that the salt and the hash are each 28 base64 characters (20 bytes), consistent with HMAC-SHA1, and that `ssh-keygen -F` still finds the host.
Hashing hides which hosts you connect to if the file leaks, but it does not stop an attacker who can guess host names from testing them.
Authentication is accepted if any matching line has the proper key, from either the user file or `/etc/ssh/ssh_known_hosts`.

OpenSSH can also learn keys as servers rotate them.
With `UpdateHostKeys`, a server sends all its host keys after authentication (`hostkeys-00@openssh.com`) and proves possession of the private halves (`hostkeys-prove-00@openssh.com`), so the client can add new keys and later drop an old one (PROTOCOL section 2.5; ssh_config.5).
Since 10.5 a server host key is allowed at most one signature operation per such request (release notes 10.5).
SSHFP records in DNS can supply fingerprints (`VerifyHostKeyDNS`, [[DNS-from-the-Shell-dig-and-getent]]); OpenSSH 10.1 announced that a future release will ignore SHA-1 SSHFP records and that `ssh-keygen -r` will generate only SHA-256 records (release notes 10.1).

### Public keys on the wire and on disk

A public-key blob is a sequence of strings starting with the algorithm name, and the blob is exactly what is signed, hashed for fingerprints, and base64-encoded in `.pub` files and `authorized_keys`:

| Key type | Blob fields | Measured blob size |
|---|---|---|
| `ssh-ed25519` | name, 32-byte key (RFC 8709 section 4) | 51 bytes |
| `ssh-rsa` (2048-bit) | name, `e` as mpint, `n` as mpint (RFC 4253 section 6.6) | 279 bytes (n is 257 bytes with a leading 00) |
| `ecdsa-sha2-nistp256` | name, curve name, point `Q` (RFC 5656 section 6.2) | 104 bytes (65-byte uncompressed point) |

RFC 5656 says point compression may be used, but OpenSSH neither accepts nor generates compressed points (PROTOCOL section 1.4).
The lab decodes each of these from a real `.pub` file with nothing but `awk` and compares the SHA-256 fingerprint with `ssh-keygen -l`.
A fingerprint is the SHA-256 of the raw blob, base64 without padding, prefixed `SHA256:` (43 characters of base64); MD5 colon-hex fingerprints are still available with `ssh-keygen -E md5`.
`ssh-keygen -e` exports the RFC 4716 format (`---- BEGIN SSH2 PUBLIC KEY ----`, header lines limited to 72 bytes), which some other implementations expect.

The private key format that OpenSSH writes is `openssh-key-v1` (PROTOCOL.key), introduced in 6.5 (January 2014) with a bcrypt KDF and used unconditionally for Ed25519 (release notes 6.5):

```text
"openssh-key-v1" 0x00
string ciphername   string kdfname   string kdfoptions (salt string, rounds uint32)
uint32 number of keys
string publickey1 ... publickeyN
string encrypted section: checkint, checkint, then per key: private key and a comment string, then padding 1, 2, 3, ...
```

The two `checkint` values are equal random integers, so a wrong passphrase is detected cheaply.
The section is padded to the cipher block size, which is 8 for `none` and 16 for `aes256-ctr`.
The public keys sit outside the encrypted section, so you can derive the public key without the passphrase.
`ssh-keygen -a` sets the bcrypt rounds: the default was 24 and became 32 in 10.6, and 10.6 also refuses to load or write a key with more than 1M rounds so a hostile key cannot make a service hang (release notes 10.6).
On this machine a new passphrase-protected Ed25519 key takes 0.24 s at 32 rounds with 10.6p2 (measured with `time`), which is the cost an attacker who steals the file pays per guess times a factor depending on hardware.
Older PEM formats (`-m PEM`, PKCS#8) have a weak KDF; avoid them unless a tool forces you.
The lab shows `ciphername=aes256-ctr`, `kdfname=bcrypt`, a 16-byte salt, and the requested round count from a real file, and that the private section is opaque.

Key sizes and types as of 2026-11: RSA minimum 1024 and default 3072 in `ssh-keygen` (ssh-keygen.1), Ed25519 is the `ssh-keygen` default since 9.5 (release notes 9.5), ECDSA accepts only 256, 384, and 521, DSA was removed in 10.0 (release notes 10.0), and FIDO keys (`ecdsa-sk`, `ed25519-sk`) have been supported since 8.2.
Certificates are public keys signed by a CA and are covered in [[SSH-Certificates]]; their agent handling is in [[ssh-agent-and-Forwarding]].

### `authorized_keys` and server-side checks

`sshd` reads `~/.ssh/authorized_keys` (the `AuthorizedKeysFile` default) where each line is optional comma-separated options, key type, base64 key, comment (sshd.8, AUTHORIZED_KEYS FILE FORMAT).
Options include `command="..."`, `from="..."`, `restrict`, `no-pty`, `permitopen`, `permitlisten`, `expiry-time`, `cert-authority`, `principals`, `no-touch-required`, and `verify-required`; `restrict` turns on every restriction at once and is the safe baseline, because future restrictions are added to it automatically.
`restrict` did not cover tunnel forwarding correctly until 10.5 and 10.6 (release notes 10.5, 10.6), a reminder to treat options as a policy that needs a tested version.
`StrictModes yes` (the default) makes `sshd` refuse keys when the home directory or key files have unsafe permissions (sshd_config.5).
Since 10.3 an `authorized_keys` certificate with an empty principals section never matches, and an incorrect comma handling in `principals=""` matching was fixed (release notes 10.3).

### Process structure of the server

`sshd` follows privilege separation: a listener accepts a connection and starts a per-connection process.
OpenSSH 10.0 split the pre-authentication code into its own `sshd-auth` binary so that the code an unauthenticated peer can reach has an address space disjoint from the post-authentication `sshd-session` (release notes 10.0).
10.4 made a failure to enable `seccomp` or `NO_NEW_PRIVS` fatal on Linux where the sandbox is enabled (release notes 10.4).
`MaxStartups` (default `10:30:100`) drops unauthenticated connections with random early drop, and `PerSourcePenalties` (default on) refuses source ranges after events such as `authfail` (5 s), `invaliduser` (5 s, added in 10.3), `noauth` (1 s), `crash` (90 s), and `grace-exceeded` (10 s), accumulating to at most 10 minutes (sshd_config.5).

### Defaults you will see in a KEXINIT

From `myproposal.h` in master (2026-11), in order (the lab's capture of a real 10.6p2 client confirms the kex, cipher, and MAC lists):

| Category | Default order |
|---|---|
| kex, server | `mlkem768x25519-sha256`, `sntrup761x25519-sha512`, `sntrup761x25519-sha512@openssh.com`, `curve25519-sha256`, `curve25519-sha256@libssh.org`, `ecdh-sha2-nistp256`, `ecdh-sha2-nistp384`, `ecdh-sha2-nistp521` |
| kex, client adds | `diffie-hellman-group-exchange-sha256`, `diffie-hellman-group16-sha512`, `diffie-hellman-group18-sha512`, `diffie-hellman-group14-sha256` |
| cipher | `chacha20-poly1305@openssh.com`, `aes128-gcm@openssh.com`, `aes256-gcm@openssh.com`, `aes128-ctr`, `aes192-ctr`, `aes256-ctr` |
| MAC | `umac-64-etm`, `umac-128-etm`, `hmac-sha2-256-etm`, `hmac-sha2-512-etm`, `hmac-sha1-etm`, then the non-etm forms (all `@openssh.com` for the umac and etm names) |
| compression | `none`, `zlib@openssh.com` |

The server default dropped the finite-field Diffie-Hellman methods in 10.0, while the client keeps them (release notes 10.0).
AEAD ciphers ignore the MAC list; a negotiated MAC is irrelevant for `chacha20-poly1305` and GCM.

## Numbers and limits

| Quantity | Value | Source (and date) |
|---|---|---|
| Identification line, RFC limit | 255 characters including CR LF | RFC 4253 section 4.2 |
| Identification line, OpenSSH limit | 8192 bytes; 1024 pre-banner lines | `SSH_MAX_BANNER_LEN`, `SSH_MAX_PRE_BANNER_LINES` in ssh.h (master, 2026-11) |
| Identification limit proof | 8000-byte line accepted, 9000-byte line refused with `invalid format` | lab, `ssh-handshake.bats`, OpenSSH 10.6p2 |
| Minimum padding | 4 bytes; maximum 255 | RFC 4253 section 6 |
| Packet alignment | `4 + packet_length` multiple of max(8, block size) | RFC 4253 section 6; lab asserts `aligned8=1` on the real client |
| Must-handle packet | 32768-byte payload, 35000-byte total | RFC 4253 section 6.1 |
| OpenSSH receive cap | 256 KiB (`PACKET_MAX_SIZE`) | packet.c (master, 2026-11) |
| KEXINIT cookie | 16 bytes | RFC 4253 section 7.1; `KEX_COOKIE_LEN` in kex.h |
| Default client KEXINIT | 1708-byte `packet_length`, 1712 bytes with the length field | lab, OpenSSH 10.6p2 (measured 2026-11-28) |
| Restricted KEXINIT | 232 bytes with one algorithm per list | lab, same run |
| Session keys derived | 6 (IV, key, MAC key, each direction) | RFC 4253 section 7.2 |
| Rekey recommendation | 1 GB or 1 hour | RFC 4253 section 9 |
| Rekey packet limits | after 2^31 packets (preferred), never beyond 2^32 | RFC 4344 section 3.1; `MAX_PACKETS` is `1U<<31` in packet.c |
| Rekey block limit | 2^32 blocks (64 GiB) for 16-byte blocks; 1 GiB for 8-byte blocks | packet.c expression `1 << (block_size*2)` and the 1<<30 branch |
| Default `RekeyLimit` | 1G to 4G by cipher, no time limit | ssh_config.5 (2026-11) |
| Sequence number | uint32, wraps after 2^32 packets | RFC 4253 section 6.4 |
| Auth timeout and tries | RFC suggests 10 minutes and 20; OpenSSH `LoginGraceTime` 120 s, `MaxAuthTries` 6 | RFC 4252 section 4; sshd_config.5 |
| `MaxStartups` | `10:30:100` | sshd_config.5 |
| Per-source penalties | `authfail` 5 s, `noauth` 1 s, `crash` 90 s, max 10 m, min 15 s | sshd_config.5 (2026-11) |
| Ed25519 public blob | 51 bytes (11 + 32 + two length words) | lab, measured |
| RSA-2048 public blob | 279 bytes | lab, measured |
| ECDSA P-256 public blob | 104 bytes | lab, measured |
| Ed25519 private file body | 234 bytes decoded unencrypted, 274 with a passphrase and `-a 16` | lab, measured with a 4-byte and 3-byte comment |
| Private section padding | 8-byte blocks (`none`), 16-byte (`aes256-ctr`) | PROTOCOL.key section 3; lab asserts both |
| Default bcrypt rounds | 32 (10.6p2, measured), 24 (10.5p1 on macOS, measured); was 24 until 10.6 | release notes 10.6; lab `kdf_rounds` |
| Maximum accepted rounds | 1,000,000 | release notes 10.6 |
| New Ed25519 key with passphrase | 0.24 s total at 32 rounds on one Apple-silicon core (single run, not a benchmark) | `time ssh-keygen`, 2026-11-28 |
| Default RSA size | 3072 bits; minimum 1024 | ssh-keygen.1 (2026-11) |
| Fingerprint length | `SHA256:` plus 43 base64 characters | lab (`sshwire.sh` equals `ssh-keygen -l`) |
| Hashed known_hosts fields | 20-byte salt, 20-byte hash (28 base64 characters each) | lab, `ssh-keygen -H` |
| `SSH_MSG_PING`, `SSH_MSG_PONG` | 192, 193 | PROTOCOL section 1.8 |

## Portability

The lab scripts are `sh` plus `awk` and were run once each, outside the matrix, on the author's macOS host under the shells listed as measured; the other rows await the integrator's matrix.
The matrix images (Alpine 3.22 and Debian 13, as of 2026-12-02) do not install OpenSSH, so every test there stops at `need_openssh` and is reported as skipped, never as passed; the other rows stay open until the images carry `ssh` and `ssh-keygen`.

| Environment | Behavior | Evidence |
|---|---|---|
| POSIX `sh` features used | `case`, `${v%%pat}`, `$(...)`, `command -v`, `set -eu`; no bashisms in the two decoders | the scripts themselves; POSIX.1-2024 was not fetched for this note, so no section is cited |
| macOS `/bin/sh` (bash 3.2.57, POSIX mode) | `sshwire.sh pub`, `sshwire.sh priv`, and `kexinit.sh` print byte-identical output; the two `.bats` files pass | measured here, 2026-11-28 |
| bash 5.3 (5.3.15, and 5.3.20 on a re-run) | same output as above | measured here |
| zsh 5.x native and `--emulate sh` | same output as above; the awk wrapper splits `AWK="busybox awk"` by hand because native zsh does not field split unquoted expansions | measured here; native zsh not field splitting an unquoted expansion was measured in the shell matrix |
| dash (Homebrew build) | same output as above | measured here |
| ksh93u+ 2012 (macOS `/bin/ksh`) | same output as above | measured here |
| mksh, yash, posh, BusyBox ash, ksh93u+m | not run here | integrator's matrix decides |
| `awk` | the decoders use only `index`, `substr`, `sprintf("%c")`, and double arithmetic below 2^53; run here under the one-true-awk 20200816 only, with `AWK` selecting others | measured with one awk; mawk, gawk, and BusyBox awk not run here |
| `base64 -d`, `sha256sum` or `shasum -a 256` | fingerprint path needs one of each; macOS has `base64 -d` and `shasum` | measured on macOS; GNU and BusyBox forms not run here |
| OpenSSH 10.6p2 (Homebrew) vs 10.5p1 (macOS, LibreSSL) | `ssh-keygen` default type is Ed25519 on both; default bcrypt rounds are 32 vs 24 | measured here |
| Other SSH servers (Dropbear, libssh, Windows OpenSSH) | the RFC wire format applies; OpenSSH-only extensions (`@openssh.com` names, `openssh-key-v1`, strict KEX markers) are implementation choices: Dropbear 2024.84 added strict KEX and 2022.82 added OpenSSH-format private key handling to `dropbearconvert`; libssh fixed CVE-2023-48795 in 0.10.6 and 0.9.8; Windows OpenSSH is Microsoft's fork of OpenSSH (as of 2026-11) | RFC 4251 section 6 for the naming rule; Dropbear CHANGES; libssh advisory CVE-2023-48795; Microsoft Learn OpenSSH for Windows overview |

## Worked example

[lab](../labs/11-ssh-protocol-and-keys/)

The lab has three small tools and two test files.
`sshwire.sh` decodes the wire format of a public or private key file with `awk`; `fakesrv.c` is a one-shot listener that plays the server's first bytes and records what the real `ssh` client sends back; `kexinit.sh` decodes that capture.
This is a simplified excerpt of one test in `ssh-handshake.bats`, with the helper calls expanded:

```sh
# 1. the listener sends only the identification line, then records the client's bytes
printf 'SSH-2.0-fake_1.0\r\n' >banner
./fakesrv port cap banner &
ssh -F /dev/null -o BatchMode=yes -o StrictHostKeyChecking=no \
  -o UserKnownHostsFile=/dev/null -o GlobalKnownHostsFile=/dev/null \
  -o KexAlgorithms=curve25519-sha256 -o HostKeyAlgorithms=ssh-ed25519 \
  -o Ciphers=aes128-ctr -o MACs=hmac-sha2-256 \
  -p "$(cat port)" lab@127.0.0.1 true
wait
# 2. decode the capture: identification line, packet framing, and the ten name-lists
sh kexinit.sh cap
# 3. decode a key file
ssh-keygen -q -t ed25519 -N '' -C demo -f k
sh sshwire.sh pub k.pub
sh sshwire.sh priv k
ssh-keygen -lf k.pub
```

The `ssh` command prints `Connection closed by 127.0.0.1 port N` and exits 255, because the listener never answers with a `KEXINIT`.
Captured output from the real run (OpenSSH 10.6p2, macOS arm64, 2026-11-28):

```text
ident=SSH-2.0-OpenSSH_10.6
ident_ends_crlf=1
ident_bytes=22
packet_length=228
padding_length=9
msg=20
bytes_after_ident=232
aligned8=1
complete=1
kex_algorithms=curve25519-sha256,ext-info-c,kex-strict-c-v00@openssh.com
server_host_key_algorithms=ssh-ed25519
encryption_c2s=aes128-ctr
encryption_s2c=aes128-ctr
mac_c2s=hmac-sha2-256
mac_s2c=hmac-sha2-256
compression_c2s=none,zlib@openssh.com
compression_s2c=none,zlib@openssh.com
languages_c2s=
languages_s2c=
first_kex_packet_follows=0
reserved=0
payload_end_matches=1
```

And the key decoders (the key is random, so the key bytes and fingerprint differ per run; the structure is fixed):

```text
blob_bytes=51
type=ssh-ed25519
field 1: len=11 str=ssh-ed25519
field 2: len=32 first=c3 bits=256
fingerprint=SHA256:3+130mjojKdY2Sbnd/YwhBzXRMh/x/iS8nM2XtOQdts
blob_bytes=234
magic=openssh-key-v1 nul=1
ciphername: len=4 str=none
kdfname: len=4 str=none
kdfoptions: len=0
nkeys=1
publickey1: len=51 first=00 bits=380
private_section_bytes=136
checkint_equal=1
private.keytype: len=11 str=ssh-ed25519
private.public: len=32 first=c3 bits=256
private.secret: len=64 first=49 bits=511
private.comment: len=4 str=demo
padding_bytes=1 sequential=1
256 SHA256:3+130mjojKdY2Sbnd/YwhBzXRMh/x/iS8nM2XtOQdts demo (ED25519)
```

Read the first block against RFC 4253: `packet_length=228` plus 4 is 232 bytes, a multiple of 8, with 9 bytes of padding (at least 4), and the message number is 20.
`ident_bytes=22` is the 20-character `SSH-2.0-OpenSSH_10.6` plus CR LF.
The kex list is the one you asked for, followed by the two markers `ssh` appended.
The second block shows the Ed25519 private file: the 136-byte private section holds two equal check integers, the 32-byte public key again, the 64-byte secret (`sshkey.c` passes the first `ED25519_SK_SZ - ED25519_PK_SZ` = 32 bytes to libcrypto's `EVP_PKEY_new_raw_private_key()` as the Ed25519 seed, and on import appends the public key after them, so the rest is the public key), the 4-byte comment, and one padding byte `01` to reach a multiple of 8.
`private.secret` shows `bits=511` here because the first byte (`49`) has its top bit clear; it is a random seed, not an mpint.

The `.bats` tests assert these facts (all 20 passed on the author's host with the default `sh`): the client sends its identification line before reading the server's, so a silent server yields a capture that is exactly the identification line; a server may send lines before its identification line; a bare LF and `SSH-1.99` are accepted; `SSH-1.5` is refused with no `KEXINIT` sent; an 8000-byte identification line is accepted and a 9000-byte one refused; the fingerprint computed from the blob equals `ssh-keygen -l`; the RSA modulus is a 257-byte `mpint` with a leading zero; the encrypted private section is a multiple of 16 and opaque; and `ssh-keygen -H` produces 20-byte salt and hash fields.

## Pitfalls

> [!warning] Host key changed: the remote host identification has changed
> Trigger: a server is rebuilt, a cloud instance gets a recycled address, a load balancer rotates behind one name, or someone is actually intercepting.
> Symptom: `WARNING: REMOTE HOST IDENTIFICATION HAS CHANGED!` and a refusal, or with `StrictHostKeyChecking=no` a silent acceptance that defeats the check (RFC 4251 section 4.1 says the first-use shortcut is vulnerable to an active man in the middle).
> Fix: find out why before removing the line; then `ssh-keygen -R host` (which keeps `known_hosts.old`), verify the new fingerprint out of band, or manage host keys with a CA marker so rotation does not need touching clients.

> [!warning] Weak keys from a broken random number generator
> Trigger: key generation with a predictable RNG; the canonical incident is Debian's OpenSSL 0.9.8c-1 through before 0.9.8g-9, where NVD records that the RNG "generates predictable numbers" (CVE-2008-0166, published 2008-05-13).
> Symptom: valid-looking keys that an attacker can enumerate.
> Fix: regenerate any key created on an affected system, and generate keys on the machine that will use them, with a current OpenSSH.

> [!warning] Terrapin: a patched peer talking to an unpatched one
> Trigger: strict KEX needs both sides; CVE-2023-48795 (CVSS 3.1 5.9) affects "OpenSSH before 9.6 and other products" per NVD.
> Symptom: no error, because the connection works while the early-stream integrity guarantee is absent.
> Fix: upgrade both ends, and check the capture or `ssh -vv` output for `kex-strict-c-v00@openssh.com` in the client's kex list and its server counterpart.

> [!warning] The regreSSHion signal-handler race
> Trigger: `sshd` in Portable OpenSSH 8.5p1 through 9.7p1 (CVE-2024-6387, CVSS 3.1 8.1; NVD: "a race condition which can lead sshd to handle some signals in an unsafe manner", triggered by failing to authenticate within a set time period; release notes 9.8 say exploitation was shown on 32-bit Linux/glibc with ASLR, averaging 6 to 8 hours of continuous connections, and that OpenBSD is not vulnerable).
> Symptom: none until exploited; the unauthenticated attacker only needs to fail to authenticate within the time window.
> Fix: upgrade to 9.8 or later; the release notes name no configuration workaround, so do not rely on one.

> [!warning] Client memory leak to a hostile server (roaming)
> Trigger: an OpenSSH 5.x, 6.x, or 7.x client before 7.1p2, whose `resend_bytes` function in the roaming code could be made to transmit a whole buffer (CVE-2016-0777; NVD says a remote server could obtain sensitive information from process memory, "as demonstrated by reading a private key").
> Symptom: none on the client.
> Fix: upgrade, and as a lesson, treat the server as untrusted code when you connect to hosts you do not run.

> [!warning] User enumeration by timing and parsing
> Trigger: OpenSSH through 7.7 bailed out for an invalid user before fully parsing the request (CVE-2018-15473).
> Symptom: different behavior for valid and invalid names, so an attacker can list accounts without credentials.
> Fix: upgrade; and note that OpenSSH 10.4 fixed further cases where GSSAPI authentication sent observably different messages for valid and invalid users and where the minimum authentication delay was not enforced (release notes 10.4).

> [!warning] A key file that is too open, or the wrong key offered
> Trigger: a private key with group or world access, or an agent that offers many keys before the right one.
> Symptom: `UNPROTECTED PRIVATE KEY FILE` and the key is ignored, or `Too many authentication failures` because every offered key counts against the server's `MaxAuthTries` (default 6).
> Fix: `chmod 600` the key, set `IdentitiesOnly yes` with an explicit `IdentityFile` for each host, and on servers use `PubkeyAuthOptions max-pk-ok:N` from 10.6 so queries are accounted separately.

> [!warning] Shell injection through an untrusted user or host name
> Trigger: a program builds an `ssh` command line from names it did not write, and the config uses `ProxyCommand`, `Match exec`, or `LocalCommand` with `%u`, `%h`, or `%r` tokens.
> Symptom: an attacker-controlled name runs a command on the client; the 9.6 notes describe this arriving through git submodule names, and 10.1, 10.3, and 10.6 each tightened name validation after further cases.
> Fix: validate names before building the command line, quote tokens in `ProxyCommand`, and see [[SSH-Config-and-ProxyJump]] and [[SSH-Remote-Command-Quoting]]; the maintainers themselves say mitigations in `ssh` "can not be absolute".

> [!warning] Legacy RSA/SHA-1 and DSA servers
> Trigger: connecting to an old appliance that offers only `ssh-rsa` (SHA-1) or `ssh-dss`.
> Symptom: `no matching host key type found`, or `Unable to negotiate`, because 8.8 disabled `ssh-rsa` signatures by default and 10.0 removed DSA.
> Fix: for RSA/SHA-1, scope a re-enable to that one host with `HostkeyAlgorithms +ssh-rsa` and `PubkeyAcceptedAlgorithms +ssh-rsa` (the 8.8 notes give this exact stanza as a stopgap); for DSA there is no option in 10.0 or later, so use an older client in a container and upgrade the device.

> [!warning] Compression across channels
> Trigger: `Compression yes` on a connection that carries both trusted and untrusted data (a shared multiplexed master, an agent-forwarded session).
> Symptom: none; the leak is in ciphertext lengths.
> Fix: leave compression off; 10.6 disabled the LZ77 stage after the "Crossing the Streams" preprint, so the option is now less effective by design.

## Security and robustness

- Verify the host key on first contact through a channel you trust, preferably by distributing `known_hosts` lines or a `@cert-authority` entry from configuration management; never use `StrictHostKeyChecking=no` in scripts, and prefer `accept-new` where first use is unavoidable (which accepts new hosts but still refuses changed keys).
- Prefer Ed25519 for user and host keys, give every user key a passphrase (bcrypt KDF, 32 rounds as of 2026-11), and keep it in `ssh-agent` or on a FIDO token for interactive use; see [[ssh-agent-and-Forwarding]].
- Pin the algorithm lists on servers that must meet a policy, and check the result by reading the real `KEXINIT` as the lab does, not by reading your config; a typo in `KexAlgorithms` silently changes what is offered.
- Keep the pre-authentication surface small: current OpenSSH (10.0 and later), `PasswordAuthentication no`, `PermitRootLogin prohibit-password`, `MaxAuthTries`, `LoginGraceTime`, `MaxStartups`, and `PerSourcePenalties` at their defaults or tighter.
- Use `restrict` in `authorized_keys`, then add back only what a key needs; for a key that runs one command, `command="..."` with `restrict` bounds the damage of theft.
- The release cadence has changed: 10.6 says the team is making more frequent releases because security reports (many AI-assisted) are arriving faster, so track releases instead of waiting for a schedule.
- Revoke by `RevokedKeys` or `@revoked`; an `authorized_keys` line deletion does not revoke a key that is also trusted through a CA.
- The "store now, decrypt later" risk applies to any session whose recorded ciphertext is sensitive for years: ensure a hybrid key exchange is negotiated on both ends, and treat the 10.1 `WarnWeakCrypto` warning as an action item.
- Never write a real key into a note or a test; the lab generates throwaway keys under `$BATS_TEST_TMPDIR`, and `known_hosts` is redirected to `/dev/null` so the lab does not touch `~/.ssh`.
- About the xz backdoor (CVE-2024-3094): NVD records that malicious code in the upstream tarballs of xz 5.6.0 and later modified liblzma functions for any software linked against it; the path into `sshd` is indirect: OpenSSH does not use liblzma, but Debian and several other distributions patch it for systemd notification, and libsystemd depends on liblzma (Andres Freund's disclosure, oss-security, 2024-03-29).

## The principal's view

The decision is not "which key type"; it is where authority lives and how it is revoked.
Per-host `authorized_keys` files and `known_hosts` entries scale linearly with people times hosts, have no expiry, and cannot be audited, so past a handful of machines the staff-plus choice is an SSH CA: short-lived user certificates (minutes to hours), host certificates with a `@cert-authority` line on clients, and principals mapped to roles.
The trade-off is a new tier-0 system: the CA signing key and its issuing path become the most valuable thing you operate, and a certificate that is valid for an hour is only as good as the identity check in front of the CA.
See [[SSH-Certificates]] for the mechanics.
For interactive access to a large fleet consider replacing raw SSH with a session broker or a cloud-native mechanism (Session Manager style agents, Identity-Aware Proxy) when you need per-command audit and no inbound port 22; the cost is a dependency on a vendor control plane and the loss of plain `ssh` semantics such as `ProxyJump` and port forwarding.
For machine-to-machine transfers, a pipe over `ssh` is the simplest authenticated transport, but if you need an authenticated, replayable, high-volume stream with its own identity model, mutual TLS ([[openssl-s_client-and-TLS-Debugging]]) or a purpose-built queue is the better tool.
Treat the algorithm list as a deprecation pipeline: set a date when a method disappears from your servers, warn on clients (the `WarnWeakCrypto` option makes this cheap), and watch the release notes, because `ssh-rsa` SHA-1 (8.8), DSA (10.0), finite-field Diffie-Hellman on servers (10.0), and compression effectiveness (10.6) each changed defaults within about five years.
Choose Ed25519 over RSA for new keys, but keep a plan for post-quantum signatures: the 10.6 composite `ssh-mldsa44-ed25519` is the first deployed option, and its draft status means you should not make it a requirement yet.
Finally, never debug this layer by guessing: capture it (`tcpdump` shows the identification line and the cleartext `KEXINIT` before encryption, see [[tcpdump-and-tshark]]) and read what was actually offered.

## Interview questions

> [!question] L5: What is the difference between a host key and a user key in SSH, and what does each authenticate?
>
> > [!success]- Answer
> > The host key authenticates the server to the client: the server signs the exchange hash `H` during key exchange, and the client checks the key against `known_hosts` or a CA.
> > The user key authenticates the client to the server: after `NEWKEYS` the client signs a blob that starts with the session identifier, and the server checks the key against `authorized_keys` or a trusted CA.
> > They are different files, with different trust stores, and neither is used for the symmetric encryption, which uses keys derived from the ephemeral key exchange.
> >
> > Follow-up: Why does a stolen `authorized_keys` file not let an attacker log in, while a stolen private key does?

> [!question] L5: What do you do when `ssh` prints `WARNING: REMOTE HOST IDENTIFICATION HAS CHANGED!`?
>
> > [!success]- Answer
> > First establish whether the change is legitimate: was the host rebuilt, re-imaged, or re-addressed, or is the key rotation announced.
> > Verify the new fingerprint through a trusted channel, then remove the old entry with `ssh-keygen -R host` and reconnect.
> > Do not disable `StrictHostKeyChecking` to make the message go away, because that removes the only server authentication SSH has when no CA is used.
> >
> > Follow-up: How would you make host key changes a non-event across a fleet?

> [!question] L6: Predict the output: what kex list does the client `KEXINIT` carry for `ssh -o KexAlgorithms=curve25519-sha256 -o Ciphers=aes128-ctr host`?
>
> The server never answers the `KEXINIT`, and the question is why the list is not just `curve25519-sha256`.
>
> > [!success]- Answer
> > The list is `curve25519-sha256,ext-info-c,kex-strict-c-v00@openssh.com`.
> > `kex_proposal_populate_entries()` appends the two markers to whatever kex list is in force, so the client advertises that it can process `SSH_MSG_EXT_INFO` and that it supports strict KEX.
> > They are not algorithms, so the server ignores them when choosing a method, but they are hashed into `H` because the whole `KEXINIT` is.
> > The lab asserts exactly this string from a real client.
> >
> > Follow-up: Why must the strict-KEX marker be inside the negotiated list rather than sent as a separate message?

> [!question] L6: Why does a user with the correct key get `Too many authentication failures` when their agent holds eight keys, and what are two fixes?
>
> > [!success]- Answer
> > The client offers keys in turn, and each rejected offer counts as a failed attempt against the server's `MaxAuthTries`, which defaults to 6, so the right key is never reached.
> > One fix is client-side: `IdentitiesOnly yes` with an explicit `IdentityFile` for that host, so only one key is offered.
> > The other is server-side: from OpenSSH 10.6, `PubkeyAuthOptions max-pk-ok:N` counts the "would you accept this key" queries separately, and until then you can raise `MaxAuthTries`.
> > `ssh -Z user@host` (10.5) prints the order in which keys will be tried, which makes the diagnosis concrete.
> >
> > Follow-up: Why does the protocol have a query step at all, given that it costs a round trip?

> [!question] L6: Debug this script, which should print the uptime of every host in `hosts.txt` but prints only the first.
>
> ```sh
> while read -r h; do
>   ssh "$h" uptime
> done < hosts.txt
> ```
>
> > [!success]- Answer
> > `ssh` reads its standard input and forwards it to the remote command, and here its standard input is the same file the `while` loop is reading from.
> > The first `ssh` consumes the rest of `hosts.txt`, so the next `read` sees end of file and the loop ends after one host.
> > Fix it by giving `ssh` its own input: `ssh -n "$h" uptime`, or `ssh "$h" uptime < /dev/null`.
> > `-n` redirects stdin from `/dev/null`, which is what you want for any non-interactive remote command in a loop.
> >
> > Follow-up: What breaks if you add `-n` to a command that needs to read a heredoc you pipe in on purpose?

> [!question] L6: Walk through what is signed in public-key authentication and explain why a captured signature cannot be replayed on another connection.
>
> > [!success]- Answer
> > The signature covers the session identifier, the `SSH_MSG_USERAUTH_REQUEST` byte, the user name, the service name, the string `publickey`, `TRUE`, the algorithm name, and the public key (RFC 4252 section 7).
> > The session identifier is the exchange hash of the first key exchange, which includes both ephemeral values and both identification strings, so it is different for every connection.
> > A signature from one connection therefore fails verification on any other, and the user and service names stop it being retargeted within one connection.
> >
> > Follow-up: What changes about this when a client forwards its agent to an untrusted host?

> [!question] L6: Why did OpenSSH add `-etm` MACs and AEAD ciphers when the RFC already had a MAC?
>
> > [!success]- Answer
> > The RFC order computes the MAC over the plaintext after encryption, so the receiver has to decrypt, including the packet length, before it can check anything, which gives an attacker an oracle on unauthenticated ciphertext.
> > The `-etm` variants compute the MAC over the ciphertext and send the length in clear, so a bad packet is rejected before any decryption.
> > AEAD modes (`chacha20-poly1305@openssh.com`, AES-GCM) authenticate the ciphertext by construction, and ChaCha20-Poly1305 encrypts the length with a separate key stream, so no plaintext is processed before the tag verifies.
> >
> > Follow-up: What is the downside of sending the length in clear for an `-etm` MAC?

> [!question] L7+: Explain the Terrapin attack at the protocol level, why it worked, and what strict KEX changes.
>
> > [!success]- Answer
> > Early in the connection the packets are unencrypted or not yet bound into `H`, and the sequence number is a counter that never resets and is part of every MAC.
> > A man in the middle on the TCP path injects a message before `NEWKEYS` (which advances the counter on the receiver) and deletes the same number of messages immediately after encryption starts, so the MAC sequence numbers still line up and neither side sees a gap.
> > Strict KEX makes two changes, both negotiated through the markers in the kex lists: it aborts if any non-key-exchange message arrives during the exchange, so nothing can be injected, and it resets the sequence number at `NEWKEYS`, so a deletion that relied on a shifted counter fails the MAC.
> > It is only effective when both ends support it, and the practical impact was small (deleting `EXT_INFO` to disable keystroke obfuscation) because deleting most messages breaks authentication.
> >
> > Follow-up: Why does adding the markers to the `KEXINIT` kex list, rather than a new message, give them integrity?

> [!question] L7+: Design the move from raw SSH keys to certificates for a 5000-host fleet, including failure modes and break-glass access.
>
> > [!success]- Answer
> > Host side: sign each host key with a host CA, publish the CA public key as a `@cert-authority` line in clients' `known_hosts`, and rotate host certificates before expiry.
> > User side: an issuing service signs user certificates after strong authentication, with a lifetime of hours, principals mapped to roles, and `TrustedUserCAKeys` plus `AuthorizedPrincipalsFile` on servers.
> > Failure modes: the CA key is a single point of compromise and must be offline or in an HSM; an issuing outage locks everyone out; clock skew breaks validity windows; a revoked certificate needs a `RevokedKeys` list distributed to every host, which is the part that most designs forget (10.3 also fixed the empty-principals case in `authorized_keys`).
> > Break-glass: one or two audited raw keys with `restrict` on a bastion, stored offline, tested regularly.
> >
> > Follow-up: What would you monitor to know the design is working?

> [!question] L7+: Are SSH sessions safe against "harvest now, decrypt later", and what do you change?
>
> > [!success]- Answer
> > Confidentiality depends on the key exchange: with the classical `curve25519-sha256` a recorded session can be decrypted by a future quantum computer, while the hybrid `mlkem768x25519-sha256` (default in OpenSSH 10.0) requires breaking both X25519 and ML-KEM-768.
> > Authentication is different: the host-key signature is classical, so a future adversary cannot retroactively impersonate a past server, but a present active attacker with a quantum computer could; the composite `ssh-mldsa44-ed25519` addresses that but is a draft (enabled in 10.6, not yet widely supported).
> > The change is to make sure both ends are 10.0 or later or otherwise support the hybrid, remove classical-only methods from servers where you can, and treat the `WarnWeakCrypto` warning (client since 10.1, server since 10.6) as a signal.
> > You also have to account for what is outside SSH: a session that tunnels another protocol is only as strong as the weakest layer.
> >
> > Follow-up: How would you detect which of your connections still negotiate a classical-only exchange?

## Related

Prerequisites: [[tcpdump-and-tshark]]

Next: [[ssh-agent-and-Forwarding]]

See also: [[SSH-In-Depth-Keys-Forwarding-Certificates-and-FIDO2]], [[Git-Hooks-and-Cryptographic-Signing]]

Siblings in this folder that own the topics this note only touches: [[SSH-Certificates]], [[SSH-Config-and-ProxyJump]], [[SSH-Multiplexing-ControlMaster]], [[SSH-Port-Forwarding-and-Tunnels]], [[SSH-Remote-Command-Quoting]], [[Fleet-Fan-Out-pssh-and-ansible-ad-hoc]], [[DNS-from-the-Shell-dig-and-getent]], [[openssl-s_client-and-TLS-Debugging]], [[netcat-and-socat]], [[ip-and-ss]].

## Further reading

- RFC 4253, SSH Transport Layer Protocol (https://www.rfc-editor.org/rfc/rfc4253): identification, binary packet, `KEXINIT`, exchange hash, rekeying; the normative text for most of this note.
- RFC 4252, SSH Authentication Protocol (https://www.rfc-editor.org/rfc/rfc4252): the exact data a public-key signature covers.
- RFC 4251, SSH Protocol Architecture (https://www.rfc-editor.org/rfc/rfc4251): data types, naming, and the host-key trust models.
- RFC 4254, SSH Connection Protocol (https://www.rfc-editor.org/rfc/rfc4254): channels and flow control.
- RFC 4344, SSH Transport Layer Encryption Modes (https://www.rfc-editor.org/rfc/rfc4344): why 2^31 packets and 2^(L/4) blocks bound a session key.
- RFC 8308 and RFC 8332 (https://www.rfc-editor.org/rfc/rfc8308, https://www.rfc-editor.org/rfc/rfc8332): `ext-info`, `server-sig-algs`, and the `rsa-sha2-*` signatures.
- RFC 8709, RFC 5656, RFC 8731 (https://www.rfc-editor.org/rfc/rfc8709, https://www.rfc-editor.org/rfc/rfc5656, https://www.rfc-editor.org/rfc/rfc8731): Ed25519 keys, ECDSA keys and ECDH, `curve25519-sha256`.
- OpenSSH `PROTOCOL` and `PROTOCOL.key` (https://raw.githubusercontent.com/openssh/openssh-portable/master/PROTOCOL): every vendor extension, and the private key format.
- OpenSSH release notes (https://www.openssh.com/txt/release-10.6 and the earlier releases): the dated history of defaults, deprecations, and security fixes.
- NVD records for CVE-2023-48795 (https://nvd.nist.gov/vuln/detail/CVE-2023-48795) and CVE-2024-6387 (https://nvd.nist.gov/vuln/detail/CVE-2024-6387): Terrapin and the `sshd` signal-handler race, with affected versions.
