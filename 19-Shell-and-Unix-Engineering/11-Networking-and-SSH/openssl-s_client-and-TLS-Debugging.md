---
type: concept
track: [sde, distinguished, cloud-ai]
level:
status: solid
last_reviewed:
sources:
  - "https://raw.githubusercontent.com/openssl/openssl/master/doc/man1/openssl-s_client.pod.in"
  - "https://raw.githubusercontent.com/openssl/openssl/master/doc/man1/openssl-verification-options.pod"
  - "https://raw.githubusercontent.com/openssl/openssl/openssl-3.5/apps/s_client.c"
  - "https://raw.githubusercontent.com/openssl/openssl/openssl-3.5/apps/lib/s_cb.c"
  - "https://raw.githubusercontent.com/openssl/openssl/openssl-3.5/doc/man3/X509_check_host.pod"
  - "https://raw.githubusercontent.com/openssl/openssl/openssl-3.5/doc/man7/ossl-guide-migration.pod"
  - "https://raw.githubusercontent.com/openssl/openssl/openssl-3.5/NEWS.md"
  - "https://man.openbsd.org/openssl.1"
  - "https://www.rfc-editor.org/rfc/rfc8446.txt"
  - "https://www.rfc-editor.org/rfc/rfc6066.txt"
  - "https://www.rfc-editor.org/rfc/rfc7301.txt"
  - "https://www.rfc-editor.org/rfc/rfc9525.txt"
  - "https://www.rfc-editor.org/rfc/rfc5746.txt"
  - "https://services.nvd.nist.gov/rest/json/cves/2.0?cveId=CVE-2009-3555"
  - "https://letsencrypt.org/docs/dst-root-ca-x3-expiration-september-2021/"
  - "https://raw.githubusercontent.com/cabforum/servercert/main/docs/BR.md"
  - "https://pubs.opengroup.org/onlinepubs/9799919799/utilities/V3_chap02.html"
  - "https://pubs.opengroup.org/onlinepubs/9799919799/functions/exec.html"
  - "https://pubs.opengroup.org/onlinepubs/9799919799/idx/utilities.html"
  - "https://raw.githubusercontent.com/openssl/openssl/openssl-3.5/apps/lib/s_socket.c"
  - "https://www.ietf.org/archive/id/draft-ietf-tls-ecdhe-mlkem-03.txt"
---

# openssl s_client and TLS Debugging

> [!summary] Claim
> `openssl s_client` is a deliberately permissive TLS client that finishes handshakes a real client would refuse, so it shows exactly what a server sends and says, but it only tells you whether a connection is acceptable when you add `-verify_return_error` and a name check, and only tells you whether production will work when your production client behaves like it.

Part of [Networking and SSH from the Shell](README.md) in [Shell and Unix Engineering](../README.md).

## TL;DR

- Mechanism: `s_client` opens a TCP socket (optionally speaks a plain-text `-starttls` preamble), runs the libssl handshake, prints what the peer sent, then pumps stdin into the TLS stream and the decrypted stream to stdout in a `select(2)` loop.
- Rule: for a scripted check always pass `-connect host:port`, an explicit `-servername`, a named trust source, `-verify_return_error`, and `-verify_hostname` (or `-verify_ip`), and bound the run with a timeout.
- Trap: by default it exits 0 after a verification failure, never checks the hostname, and a stdin that ends right after the handshake cuts off TLS 1.3 post-handshake messages, including the alert that rejects you for a missing client certificate.
- Portability: the command is OpenSSL, not POSIX; macOS `/usr/bin/openssl` is LibreSSL 3.3.6 on the machine measured here, which has no `-brief` and cannot `s_server -accept 127.0.0.1:0`, and error text differs even between OpenSSL 3.5.9 and 4.1.0.
- When not to use it: for trust decisions, fleet monitoring, or "will client X work" questions, use a client that shares X's trust store, chain builder, and name rules; use `tcpdump` when the question is about bytes on the wire.

## Mental model

```mermaid
flowchart TD
  A["shell: openssl s_client<br/>-connect host:443 -servername host"] --> B["getaddrinfo, socket, connect<br/>prints CONNECTED(fd)"]
  B --> C{"-starttls?"}
  C -->|yes| D["clear-text preamble<br/>EHLO, STARTTLS, 220 Ready"]
  C -->|no| E
  D --> E["ClientHello<br/>SNI, ALPN, groups, sigalgs, key shares"]
  E --> F["ServerHello, EncryptedExtensions,<br/>Certificate, CertificateVerify, Finished"]
  F --> G["verify callback per certificate<br/>prints depth= and verify error lines"]
  G --> H{"-verify_return_error<br/>and an error?"}
  H -->|yes| I["fatal alert, exit status 1"]
  H -->|no| J["client Finished, print chain,<br/>version, cipher, Verify return code"]
  J --> K["select loop<br/>stdin to TLS, TLS to stdout"]
  K --> L["stdin EOF: print DONE, close_notify,<br/>half-close, drain up to 500 ms, exit 0"]
```

The shell starts one process whose only job is to run a handshake and then act as a two-way pipe between your terminal and the TLS stream.
The arrows from A to F are the protocol you are debugging: connect, optional clear-text negotiation, then the ClientHello and the server's flight, and each box is a place where a different tool shows the failure (`ip` and `ss` for B, `dig` for the name in A, `tcpdump` for E and F).
The fork at G and H is where `s_client` differs from a real client: its verify callback reports every error but, unless you ask, returns "continue", so the handshake finishes and J prints a summary of a connection you would normally have refused.
The last arrows are the other source of surprises: K is an event loop over stdin and the socket, so what you feed on stdin, and when it ends, decides what you see.

## How it works

### The process, down to the system calls

`s_client_main` in `apps/s_client.c` (openssl-3.5) parses options, builds an `SSL_CTX`, installs a verify callback with `SSL_CTX_set_verify`, connects, and then runs one loop over two descriptors.
It allocates three 16 KiB buffers, `cbuf` for stdin, `sbuf` for the socket, and `mbuf` for STARTTLS and other line-oriented exchanges (`#define BUFSIZZ 1024 * 16`), and waits in `select(2)` (a `select` call and `FD_ISSET` tests on stdin and on `SSL_get_fd(con)` appear in that loop).
The connection is made by `init_client` in the apps library (openssl-3.5 `apps/lib/s_socket.c`), which resolves with `BIO_lookup_ex` (OpenSSL's wrapper over `getaddrinfo`), then calls `BIO_socket` and `BIO_connect` for each returned address; no `strace` or `dtruss` run was made here, so this is from the source, not a trace.
A refused connection prints an error line naming `BIO_connect` and `calling connect()` followed by `connect:errno=61` (macOS `ECONNREFUSED`).
The line `CONNECTED(00000003)` prints the socket descriptor number through `bio_c_out` (`CONNECTED(%08X)`, right after `init_client` returns) before the handshake starts, which is why it is a poor proof that TLS worked.
The verify callback writes `depth=N ...` and `verify error:num=N:...` through `bio_err` (openssl-3.5 `apps/lib/s_cb.c`, `verify_callback`), so a merged `2>&1` capture can show those lines before `CONNECTED` (observed here, OpenSSL 3.5.9).

When stdin reaches EOF and `-ign_eof` is not set, the loop prints `DONE` on stderr (`bio_err`, so a script that captures only stdout never sees it) and jumps to the `shut:` label.
There it calls `do_ssl_shutdown`, then `shutdown(fd, SHUT_WR)`, then reads and discards whatever the peer still sends for up to 500000 microseconds in a `select` loop, then closes the socket (openssl-3.5 `apps/s_client.c`, `s_client_main`, the `shut:` label).
The comment in the source says why: closing with unread data in the receive buffer makes the kernel send a TCP RST, which some peers treat as "abandon the connection including buffered alert data".
The drain reads raw bytes with `BIO_read` and throws them away, so a TLS alert that arrives after stdin EOF is consumed without being decoded; a short-lived `s_client </dev/null` sometimes still reports a late alert (see Pitfalls), and I did not trace which code path prints it in those runs.

### The ClientHello it sends

The record layer limits plaintext fragments to 2^14 bytes (RFC 8446 section 5.1), and the handshake messages ride in those records.
The ClientHello keeps `legacy_version` at 0x0303 and signals TLS 1.3 through the `supported_versions` extension (RFC 8446 sections 4.1.2 and 4.2.1).
The `-trace` output of OpenSSL 3.5.9 shows `client_version=0x303 (TLS 1.2)`, 30 cipher suites (three TLS 1.3 suites first), `supported_versions` with TLS 1.3 then TLS 1.2, `psk_key_exchange_modes`, `signature_algorithms`, `session_ticket`, `encrypt_then_mac`, `extended_master_secret`, `renegotiate`, and `key_share`.
Since OpenSSL 3.5 the default supported groups prefer hybrid post-quantum groups and the default key shares are X25519MLKEM768 and X25519 (openssl-3.5 `NEWS.md`, "OpenSSL 3.5").
That choice is visible in the size: the same server, the same client, only `-groups X25519` changed (measured with the lab, OpenSSL 3.5.9, `-msg`):

| Offer | ClientHello handshake length | Bytes the client wrote | Bytes the client read |
|---|---|---|---|
| default groups | 0x05ef = 1519 | 1604 | 1917 |
| `-groups X25519` | 0x011d = 285 | 370 | 851 |

The server's `key_share` extension in the default case is 1124 bytes (`-tlsextdebug`, same run), which matches 2 bytes of group, 2 bytes of length, a 1088-byte ML-KEM-768 ciphertext, and a 32-byte X25519 share; the IETF hybrid draft gives the X25519MLKEM768 server share as "1120 bytes (1088 bytes for the ML-KEM part and 32 bytes for X25519)" (draft-ietf-tls-ecdhe-mlkem-03 section 4.2, as of 2026-11), and the same draft puts the client share at 1216 bytes, which is most of the 1519-byte ClientHello (the 1124 is measured).
A 1519-byte handshake plus a 5-byte record header does not fit one Ethernet frame (1500-byte MTU minus 40 bytes of IPv4 and TCP header leaves at most 1460 bytes of payload), so the default ClientHello is split across at least two TCP segments; a middlebox or server that mishandles that is visible as a hang that `-groups X25519` cures.
That arithmetic is mine; no incident is cited for it.

### SNI: when the name is sent

RFC 6066 section 3 defines `server_name` with a `HostName` that is "the fully qualified DNS hostname of the server" in ASCII without a trailing dot, and states "Literal IPv4 and IPv6 addresses are not permitted in HostName".
It also says a server that does not recognize the name SHOULD either abort with a fatal `unrecognized_name(112)` or continue, and that a warning-level `unrecognized_name` is NOT RECOMMENDED.
`s_client` implements a stricter rule than "send what I was given" (openssl-3.5 `apps/s_client.c`, `s_client_main` and `is_dNS_name`):

- `-servername NAME` sends `NAME` as given, even an IP address; the manual says so.
- With no `-servername`, the host from `-connect` is sent only when `is_dNS_name(host)` accepts it.
- `is_dNS_name` rejects an all-numeric name (an IPv4 literal) and, per its comment, "If the name has just one label, we don't consider it a DNS name", so `localhost` and `intranet` get no SNI.
- With no `-connect` host at all the name is `localhost`, which the code path assigns when the host is `NULL`.
- `-noservername` sends none.

The lab proves the observable half: `-trace` shows `extension_type=server_name(0)` for `-servername app.lab.test` and shows no `server_name` for `-connect 127.0.0.1` or `-connect localhost` (OpenSSL 3.5.9).
On a server that selects a certificate by SNI, no SNI means the default virtual host's certificate, and the verification error you see is about a certificate that was never meant for your name.

### What the output sections are

A default run prints, in order, the verify callback lines, `CONNECTED`, the `Certificate chain` block (index, `s:` subject, `i:` issuer, `a:` key and signature algorithm, `v:` validity), the leaf in PEM under `Server certificate`, the acceptable client CA names if the server asked for a client certificate, the signature type and digest, the negotiated TLS 1.3 group, the byte counts, the `Verification:` line, the `New, TLSv1.3, Cipher is ...` line, and the final `Verify return code:`.
Captured from the lab (OpenSSL 3.5.9, TLS 1.3, trusted lab CA):

```text
depth=1 CN=Lab Root CA
verify return:1
depth=0 CN=app.lab.test
verify return:1
CONNECTED(00000003)
---
Certificate chain
 0 s:CN=app.lab.test
   i:CN=Lab Root CA
   a:PKEY: EC, (prime256v1); sigalg: ecdsa-with-SHA256
...
Verification: OK
---
New, TLSv1.3, Cipher is TLS_AES_256_GCM_SHA384
Protocol: TLSv1.3
Server public key is 256 bit
This TLS version forbids renegotiation.
No ALPN negotiated
Early data was not sent
Verify return code: 0 (ok)
---
DONE
```

Two traps are visible in that block.
The `depth=` lines run from the top of the chain down, so `depth=1` (the CA) is printed before `depth=0` (the leaf).
And the first field of the `New, ...` line is the protocol the cipher suite belongs to, not the negotiated version: against a TLS 1.1 server at security level 0 the same OpenSSL 3.5.9 printed `New, TLSv1.0, Cipher is ECDHE-ECDSA-AES256-SHA` next to `Protocol  : TLSv1.1` (hand run).
Read `Protocol:` or `Protocol version:` for the version.

### Verification: what `s_client` checks and what it does not

`s_client` hands the chain to `X509_verify_cert` with the `sslserver` purpose; the manual states "By default, validation of server certificates and their chain is done w.r.t. the (D)TLS Server (sslserver) purpose" (`openssl-s_client(1)`, `-verify`).
The path-building rules are in `openssl-verification-options(1)`:

- The chain is built from the target certificate toward a trust anchor, matching subject to issuer DN and, when present, authority and subject key identifiers.
- The algorithm "does not allow for backtracking", so equal-looking alternative issuers are ignored.
- The trust store is searched first; "If one issuer certificate was found in the trust store, the list of untrusted certificates will not be consulted anymore", and `-trusted_first` "is on by default and cannot be disabled".
- The untrusted list is the certificates the server sent; the page describes no network fetch of missing issuers, and in the lab a server that sent only the leaf failed with codes 20 then 21.
- Path validation then checks well-formedness, extensions for the purpose (`serverAuth` in the extended key usage, key usage allowing a signature), trust settings, and validity periods against the system time, or against `-attime`.
- "OpenSSL does not provide a default set of trust anchors"; distributions point it at a system bundle, and `-CAfile`, `-CApath`, `-CAstore`, `-no-CAfile` and friends choose the store.

`s_client` is "designed to continue the handshake after any certificate verification errors" and "will accept any certificate chain (trusted or not) sent by the peer", in the manual's words; `-verify_return_error` turns errors into a fatal alert.
Measured (OpenSSL 3.5.9 and 4.1.0, lab, local server with a CA that is not in any trust store):

| Command | Exit status | Visible result |
|---|---|---|
| no `-CAfile` | 0 | `verify error:num=20`, then `num=21`, `Verify return code: 21`, `DONE` |
| no `-CAfile`, `-verify_return_error` | 1 | `certificate verify failed`, `no peer certificate available` |
| `-CAfile ca.pem -servername other.test -verify_return_error` | 0 | `Verify return code: 0 (ok)` although the certificate has no such name |
| `-verify_hostname other.test -verify_return_error` | 1 | `Verification error: hostname mismatch`, code 62 |
| `-verify_ip 127.0.0.2 -verify_return_error` | 1 | `Verification error: IP address mismatch`, code 64 |
| `-attime 4102444800 -verify_return_error` | 1 | code 10, certificate has expired |
| `-attime 1 -verify_return_error` | 1 | code 9, not yet valid |

The third row is the important one: `-servername` is an SNI value for the server, not an identity check, and nothing compares the certificate to it.
With `-verify_hostname app.lab.test` the run succeeds and prints `Verified peername: app.lab.test`.
A server that sends only the leaf gives error 20 ("unable to get local issuer certificate") and then 21 ("unable to verify the first certificate"); a chain that includes the root but whose root is not trusted gives 19 ("self-signed certificate in certificate chain"); a self-signed leaf gives 18 (all measured with the lab PKI).
Error 9 reads "certificate is not yet valid" in 3.5.9 and "certificate is not yet valid or the system clock is incorrect" in 4.1.0, so match the number, not the text.

The documented matcher `X509_check_host` checks "the certificate Subject Alternative Name (SAN) or Subject CommonName (CN)" (openssl-3.5 `X509_check_host(3)`), and a certificate with only a `CN=cnonly.lab.test` and no SAN passed `-verify_hostname cnonly.lab.test` here (3.5.9).
RFC 9525 section 2 says "The Common Name RDN MUST NOT be used to identify a service", so a certificate that `s_client` accepts can still be rejected by a strict client.

### Alerts and error lines

An OpenSSL error line has the shape `<id>:error:<8 hex digits>:<library>:<function>:<reason>:<file>:<line>:` and, when the peer sent an alert, a tail `SSL alert number N`.
The alert numbers are the TLS `AlertDescription` values (RFC 8446 section 6.2).
The ones the lab provokes, all measured:

| Provoked by | Alert | Text printed (3.5.9) |
|---|---|---|
| server TLS 1.2 only, client `-tls1_3` (and the reverse) | 70 | `tlsv1 alert protocol version` |
| no shared cipher (`-tls1_2 -cipher` disjoint) | 40 | `ssl/tls alert handshake failure` |
| `s_server -servername_fatal` and an unknown SNI name | 112 | `tlsv1 unrecognized name` |
| `-alpn foo` against a server offering `h2,http/1.1` | 120 | `tlsv1 alert no application protocol` |
| TLS 1.3 server requiring a client certificate, none sent | 116 | `tlsv13 alert certificate required` |
| TLS 1.2 server requiring a client certificate, none sent | 40 | `ssl/tls alert handshake failure` |

The text comes from the library's error table, which named reason 1120 (alert 120 received) only from 3.0.16 and 3.4.0 (`include/openssl/sslerr.h`); Ubuntu 24.04's 3.0.13 prints `ssl3_read_bytes:reason(1120)` before the same `SSL alert number 120`, and `openssl errstr 0A000460` shows which text a given library has (CI-host replica, 2026-12).
RFC 7301 section 3.2 and RFC 8446 section 6.2 define the 120 case: a server that supports none of the offered protocols sends the fatal `no_application_protocol` alert.
An error with no `SSL alert number` was raised locally: for example `-tls1_1` at the default security level fails with `no protocols available` before a single packet leaves (3.5.9 and 4.1.0, hand run).
`unexpected eof while reading` (code 0A000126) means the peer closed the TCP connection without a `close_notify`.
The OpenSSL 3.0 migration guide introduces `SSL_OP_IGNORE_UNEXPECTED_EOF`: "an unexpected EOF is ignored, it pretends a close notify was received instead" (openssl-3.5 `ossl-guide-migration(7)`), and `s_client` exposes it as `-ignore_unexpected_eof`.
RFC 8446 section 6.1 is the reason for the strictness: a transport close without `close_notify` leaves the receiver unable to know that all data arrived.

### stdin, `-ign_eof`, and the interactive commands

In the default "basic" command mode the first byte of each chunk read from stdin is tested: `Q` quits, `C` reconnects, `R` renegotiates, `k` sends a TLS 1.3 key update, `K` sends one and requests one back (openssl-3.5 `apps/s_client.c`, `user_data_process`).
The manual says "a letter which must appear at the start of a line"; the code tests the first byte of the buffer, so the first byte of a piped payload counts.
`-ign_eof` selects no command mode (the source sets `cmdmode = USER_DATA_MODE_NONE` when `c_ign_eof` is set), and `-quiet` "implicitly turns on `-ign_eof`, `-nocommands` and `-verify_quiet`".
The cost of `-ign_eof` is that EOF on stdin no longer ends the run, so a server that waits for you to close first leaves `s_client` hanging; the manual's own SMTP example shows exactly that and recommends sending `QUIT\r\n` or `Connection: close`.
`-crlf` converts `\n` from the terminal to `\r\n`; without it a line-oriented protocol such as SMTP sees bare line feeds.

The lab shows the command eating bytes.
Against `s_server -rev` (which echoes each line reversed), `{ printf 'QUIT\r\n'; sleep 2; } | openssl s_client ...` prints `DONE` and the server never receives the line, because the leading `Q` is a command; adding `-nocommands` makes the server answer `TIUQ` (measured, 3.5.9).
A leading `R` prints `RENEGOTIATING` and `ERROR` on a TLS 1.3 connection (measured), and the same run prints `This TLS version forbids renegotiation`; `ERROR` comes from the stdin command processor that 3.2 added, and before it s_client ignores what `SSL_renegotiate` returns, so 3.0.13 prints `RENEGOTIATING`, then only the queued `can_renegotiate:wrong ssl version` error, and keeps the session (`apps/s_client.c`; CI-host replica, 2026-12); TLS 1.3's post-handshake messages are `NewSessionTicket`, post-handshake authentication, and `KeyUpdate` (RFC 8446 sections 4.6.1 to 4.6.3).

### TLS 1.3 after the handshake

In TLS 1.3 the client's Finished completes the handshake from the client's point of view, but the server still sends `NewSessionTicket` messages (RFC 8446 section 4.6.1), may ask for post-handshake authentication (4.6.2), and may reject a missing or unacceptable client certificate afterwards.
RFC 8446 section 4.4.2.4 allows a server to "continue the handshake without client authentication or abort the handshake with a `certificate_required` alert", and that alert arrives after the client believes it is connected.
The lab shows both consequences:

- `-sess_out FILE` with `</dev/null` and `-tls1_3` is a race: the session exists only once a `NewSessionTicket` has been processed, and `s_client`'s loop reads the socket before stdin only when the ticket is already readable at that `select` (the `read_ssl` branch precedes the stdin branch in openssl-3.5 `apps/s_client.c`).
  On macOS it wrote no file in 40 of 40 hand runs on 3.5.9 and 4.1.0, because stdin EOF won; in the Alpine and Debian matrix images (OpenSSL 3.5.10, Linux loopback) the tickets were already there, `Post-Handshake New Session Ticket arrived` was printed, and the file was written.
  So the lab asserts the invariant rather than a winner: the file exists exactly when that line appears.
  With stdin held open for 2 seconds the file is always written and `-sess_in FILE` prints `Reused, TLSv1.3`; against `s_server -num_tickets 0` no ticket arrives and no file is written however long stdin stays open; in TLS 1.2 the session exists at the end of the handshake and the file is written even with `</dev/null`.
- Against `s_server -Verify 1`, a client with no certificate and stdin held open for 2 seconds gets `tlsv13 alert certificate required` (alert 116) and exit status 1 every time; with `</dev/null` it usually exits 0 and prints nothing about the alert, but in 3 of 25 hand runs the alert was reported and the status was 1.

That second bullet is the single most misleading `s_client` result in daily use: the handshake "succeeded", `Verification: OK` is on the screen, and the server has already decided to reject you.

### Resumption

`-sess_out` saves the session and `-sess_in` offers it; `-reconnect` repeats the connection five more times with the same session (manual).
The first word of the `New,` or `Reused,` line tells you which happened.
In TLS 1.2, `-reconnect` printed one `New` and five `Reused`; in TLS 1.3 against the same server, with stdin held open for 1 second, it printed six `New` lines (hand run, 3.5.9).
The source explains it: the `-reconnect` branch in `s_client_main` runs as soon as the handshake completes, calls `do_ssl_shutdown`, closes the socket, and jumps back to `re_start` before the loop reads anything from the server (openssl-3.5 `apps/s_client.c`), so the TLS 1.3 `NewSessionTicket` that arrives after the handshake is never processed and no resumable session exists, while in TLS 1.2 the session is complete at the end of the handshake (source reading, not traced); held-open stdin cannot help because the drop happens before stdin is consulted, so use `-sess_out` and `-sess_in` with a held-open stdin to test TLS 1.3 resumption.
Ticket lifetime is bounded: a server MUST NOT use a `ticket_lifetime` above 604800 seconds, 7 days (RFC 8446 section 4.6.1).
Early data (`-early_data FILE`) only works on a resumed session that allows it, and is replayable by design (RFC 8446 section 8 and appendix E.5), so never use it to test a non-idempotent endpoint.

### STARTTLS

`-starttls PROTOCOL` sends the plain-text commands that upgrade a connection, then starts the handshake on the same socket.
The manual lists `smtp`, `pop3`, `imap`, `ftp`, `xmpp`, `xmpp-server`, `irc`, `postgres`, `mysql`, `lmtp`, `nntp`, `sieve`, and `ldap` (as of 2026-11, master manual page; check `openssl s_client -help` on your build); the openssl-3.5 source's `services` table also accepts an undocumented `telnet`.
For SMTP, `-name` sets the host in `EHLO` ("mail.example.com" if omitted, per the manual).
The lab runs a tiny plain-text SMTP server (a C helper, nothing here speaks TLS) and logs every byte `s_client` sends: `EHLO client.lab.test\r\n`, then `STARTTLS\r\n`, then, after `220 Ready`, a first byte of 0x16 (TLS handshake record) and the ClientHello (measured, 3.5.9).
The two wrong-mode failures differ:

- TLS spoken to a plain-text server: the server's first bytes are not a TLS record, so `s_client` stops with `wrong version number` and status 1 (lab, against a server answering `HTTP/1.1 400`).
- `-starttls smtp` spoken to an implicit-TLS server (port 465 style): `s_client` waits for an SMTP banner that never comes while the server waits for a ClientHello, and the run ends only when something kills it; the lab's 20-second alarm ended it with status 142 (hand run, 3.5.9, `s_server` as the TLS peer).

### Client certificates

`-cert` and `-key` supply a client credential, but "if a certificate is specified on the command line using the `-cert` option it will not be used unless the server specifically requests a client certificate" (manual).
The server's list of acceptable issuers prints as `Acceptable client certificate CA names`; in TLS 1.3 it comes from the `certificate_authorities` extension (RFC 8446 section 4.2.4), and `-requestCAfile` lets the client send such a list too.
Some servers request a certificate only for particular URLs, so the manual recommends `-prexit` and an HTTP request to see the list.

### Other probes in one place

- ALPN: `-alpn h2,http/1.1` offers protocols in preference order and prints `ALPN protocol: NAME` or `No ALPN negotiated`; RFC 7301 section 3.1 limits each name to 1..255 bytes.
- OCSP stapling: `-status` requests a stapled response and prints it; a server that does not staple prints `OCSP response: no response sent` (3.5.9, lab server).
  `-ocsp_check_leaf` and `-ocsp_check_all` make a missing or inconclusive response fatal; the manual's history section says they were added in OpenSSL 3.6 (as of 2026-11).
- Certificate Transparency: `-ct` and `-noct`; enabling CT also enables OCSP stapling, per the manual.
- Protocol and algorithm selection: the common `SSL_CONF_cmd(3)` options work, for example `-min_protocol`, `-max_protocol`, `-no_tls1_3`, `-cipher` for TLS 1.2 and below, `-ciphersuites` for TLS 1.3, `-groups`, `-curves`, and `-sigalgs`; the lab used `-groups`, and hand runs accepted `-min_protocol`, `-max_protocol`, `-sigalgs`, and `-curves` (3.5.9).
- Encrypted Client Hello: the `-ech_*` options (`-ech_config_list`, `-ech_grease`, `-ech_outer_sni`, ...) are documented as added in OpenSSL 4.0 and cite RFC 9849 for the `ECHConfigList` structure; `-ech_grease` sends a random ECH extension "to try ensure that server code is less likely to ossify".
- GREASE: `-grease` injects the reserved values of RFC 8701 into the ClientHello (manual).
- Key logging: `-keylogfile FILE` appends the secrets in NSS key log format so an external tool can decrypt a capture; the lab asserts `CLIENT_HANDSHAKE_TRAFFIC_SECRET` and `SERVER_TRAFFIC_SECRET_0` lines (TLS 1.3).
  Decrypting the capture is the job of [[tcpdump-and-tshark]].
- Proxies and sockets: `-proxy host:port` issues an HTTP `CONNECT`; `-unix PATH` connects to a Unix-domain socket; `-bind`, `-4`, `-6`, and `-tfo` (TCP Fast Open, RFC 7413 per the manual) control the transport.
  IPv6 literals must be written in brackets.
- Debug ladder, least to most output: `-brief`, default, `-showcerts`, `-tlsextdebug`, `-msg`, `-trace`, `-debug` (hex dump of all traffic), `-state`.
  `-msg` showed the TLS 1.3 alert decoded as `Alert [length 0002], fatal certificate_required` in the lab.
- `-showcerts` prints the PEM of every certificate the server sent, in the order sent, and is "not a verified chain"; without it only the leaf is printed.

### Turning output into decisions in a script

Human-readable output is not an API, and the lab shows why: error 9 changed text between two OpenSSL releases, and the `-brief` format does not exist in LibreSSL.
Parse numbers (`Verify return code: N`), and prefer the exit status with `-verify_return_error`.
The expiry check is the classic trap: `openssl x509 -checkend` returns 1 both when the certificate "will expire" and when it cannot read its input, so a pipe from a failed `s_client` looks like an expiring certificate.
The lab's `expires-within` fetches the certificate into a file, checks that a PEM block arrived, and only then runs `-checkend`, returning 3 for "no certificate" and 1 for "expires within N seconds".
`split-chain` cuts the `Certificate chain` section into `cert-N.pem` files with `awk`, using only that section because the leaf also appears in the `Server certificate` block.

## Numbers and limits

| Quantity | Value | Source |
|---|---|---|
| Maximum TLS 1.3 plaintext fragment | 2^14 = 16384 bytes | RFC 8446 section 5.1 |
| Maximum protected record body | 2^14 + 256 bytes | RFC 8446 section 5.2 |
| Maximum session ticket lifetime | 604800 s (7 days) | RFC 8446 section 4.6.1 |
| SNI `HostName` | no trailing dot, no IP literals | RFC 6066 section 3 |
| ALPN protocol name | 1 to 255 bytes | RFC 7301 section 3.1 |
| `s_client` stdin, socket, and STARTTLS buffers (`cbuf`, `sbuf`, `mbuf`) | 16 KiB each | openssl-3.5 `apps/s_client.c`, `BUFSIZZ` |
| `s_client` close-time drain | 500000 microseconds | openssl-3.5 `apps/s_client.c`, `shut:` |
| Default target without `-connect` | `localhost` port 4433 | `openssl-s_client(1)`, master manual |
| `-reconnect` repeats | 5 (6 handshakes total) | manual; 6 handshakes counted in the lab, 3.5.9 |
| Default ClientHello, OpenSSL 3.5.9 | 1519 bytes of handshake, 1604 bytes written by the client in the whole handshake | hand run through the lab's `probe`, `-msg`, 2026-11-28 |
| ClientHello with `-groups X25519` | 285 bytes of handshake, 370 bytes written by the client in the whole handshake | hand run through the lab's `probe`, `-msg`, 2026-11-28 |
| Server key share, default groups | 1124 bytes in the extension | hand run, `-tlsextdebug`, 3.5.9 |
| Short mTLS run exits 1 | 3 of 25 hand runs (22 exited 0) | hand run, 3.5.9, macOS, 2026-11-28 |
| TLS 1.3 `-sess_out` with closed stdin | no file in 40 of 40 runs on macOS; a file in the Linux matrix images, where the ticket wins the race | hand run, 3.5.9 and 4.1.0, 2026-11-28; matrix, 3.5.10, 2026-12-05 |
| Alarm-killed `s_client` status | 142 (128 + 14) in most shells | measured in the lab's `sh`; formula from the shell matrix |
| Lab suite, first 21 tests, one shell | about 34 s wall clock | hand run with `time`, Apple silicon, 2026-11-28 |
| Public TLS certificate maximum validity, by issuance date | 398 days before 2026-03-15, 200 days from 2026-03-15, 100 days from 2027-03-15, 47 days from 2029-03-15 | CA/Browser Forum Baseline Requirements v2.3.1, section 6.3.2 |

The last row matters for monitoring: with a 47-day maximum a 30-day warning threshold is most of the certificate's life (as of 2026-11, per the Baseline Requirements text fetched 2026-11-28).

## Portability

Shells, for the lab's `tlslab.sh` and for the way a script wraps `s_client`:

| Environment | Fact that matters | Evidence |
|---|---|---|
| POSIX sh | A pipeline's status is its last command's unless `set -o pipefail` (new in POSIX.1-2024) is on, so an `s_client` fetch piped into `openssl x509` reports only the `x509` status; an asynchronous list without job control gets `/dev/null` as stdin unless redirected; `timeout` is a POSIX.1-2024 utility | POSIX.1-2024 XCU 2.9.2, 2.9.3.1, utilities index |
| macOS `/bin/sh` (bash 3.2.57, POSIX mode) | Full lab suite, 22 of 22 tests, OpenSSL 3.5.9 | lab run 2026-11-28 |
| current bash (5.3.15) | `tlslab.sh` smoke (`build`, `pki`, `serve`, `probe`, `expires-within`, `split-chain`) passed | hand run 2026-11-28 |
| zsh 5.9.2 native and `--emulate sh` | zsh predefines `HOST` (the hostname), so `${HOST:-127.0.0.1}` never falls back; the first version of `tlslab.sh` used `HOST` and every probe hung until the 20 s alarm (status 142); renamed to `TLS_PROBE_HOST` | lab test "zsh predefines HOST", hand smoke |
| dash (Homebrew 0.5.13.5) | `tlslab.sh` smoke passed | hand run 2026-11-28 |
| ksh93 (macOS `/bin/ksh`, 93u+ 2012-08-01) | smoke passed; a signal-killed child reports 256 + N, so an alarm-killed `s_client` is 270 | hand run; status rule from the shell matrix |
| mksh, yash, posh, BusyBox ash | the full suite passed under every shell of the Alpine 3.22 and Debian 13 matrix images (OpenSSL 3.5.10) on 2026-12-05; yash reports 384 + N for a signal death (398 for the alarm), the others 128 + N | lab run in the shell matrix; signal-status rule from the shell matrix |
| yash 2.58.1 | `cmd >log 2>&1 &` forks a shell that waits for `cmd` while holding a saved copy of its own stdout, so `$(tlslab.sh serve ...)`, which is how bats `run` reads the port, never saw end of file and the suite was killed after 600 s; `tlslab.sh` now starts its servers as `{ exec cmd; } >log 2>&1 &`, which makes the background job the server itself | lab run in the Alpine image; `/proc/PID/fd` of the waiting yash showed the pipe |
| GNU, BSD and macOS, BusyBox, uutils utilities | the lab uses only `sed`, `awk`, `od`, `tr`, `grep`, `kill`, `sleep 0.1` with basic options; `sleep 0.1` is also what the shared harness `lab_poll` assumes; this macOS 27.3 has `/usr/bin/timeout` | `ls -la /usr/bin/timeout`, lab sources |

TLS library and version, for `s_client` itself:

| Behavior | OpenSSL 3.5.9 | OpenSSL 4.1.0 | LibreSSL 3.3.6 (macOS `/usr/bin/openssl`) |
|---|---|---|---|
| `-brief` | works | works | `unknown option -brief`; the OpenBSD `openssl(1)` page does not list it |
| `-help` | works | works | `unknown option -help` |
| `s_server -accept 127.0.0.1:0` | prints `ACCEPT 127.0.0.1:PORT` | same | `getservbyname failure for 127.0.0.1:0` (port only) |
| Error 9 text | `certificate is not yet valid` | `... or the system clock is incorrect` | not measured |
| Default key share | X25519MLKEM768 and X25519 (1519-byte ClientHello) | hybrid share, ClientHello over 1200 bytes (lab test 17 passes) | not measured |
| `-tls1_1` at default level | `no protocols available` | `no protocols available` | not measured |
| `-verify_hostname` | works | works (code 62) | not measured |

Evidence: lab runs and hand runs on 2026-11-28; LibreSSL rows are hand runs of `/usr/bin/openssl` and the OpenBSD manual.
The lab refuses LibreSSL by design: `tlslab.sh` looks for OpenSSL 3.x or 4.x (`OPENSSL` overrides) and fails loudly otherwise.
The manual's history section adds: `-engine` removed in 4.0; `-enable_client_rpk`, `-enable_server_rpk`, `-no_rx_cert_comp`, `-no_tx_cert_comp`, `-tfo` added in 3.2; `-ocsp_check_leaf` and `-ocsp_check_all` added in 3.6; the `-ech_*` options and `-expected-rpks` added in 4.0.
OpenSSL 3.0.x was run once, in the CI-host replica (Ubuntu 24.04, 3.0.13, 2026-12): two tests differ there, the alert 120 text and the `R` command, and the lab asserts each per library, by `openssl errstr` and by version; the other values above are from 3.5.9 or 4.1.0.

## Worked example

The lab is [lab](../labs/11-openssl-s_client-and-tls-debugging/): `tlslab.sh` builds a throwaway CA, an intermediate, and leaf and client certificates with `openssl`, starts `s_server` or a plain-text banner server (`labtool.c`) on `127.0.0.1` with an ephemeral port, runs `s_client` under a 20-second alarm, and `tlslab.bats` asserts 22 behaviors.
Simplified excerpt of the probe and port discovery (the real file adds argument handling and error paths):

```sh
# s_server announces "ACCEPT 127.0.0.1:PORT" on stdout; port 0 lets the kernel pick, so parallel jobs never collide.
# exec makes the background job the server itself (see the yash row under Portability).
{ exec "$OSSL" s_server -accept 127.0.0.1:0 -cert "$dir/$cert.pem" -key "$dir/$cert.key" "$@"; } >"$dir/$name.log" 2>&1 </dev/null &
pid=$!
# ... poll the log for the ACCEPT line, fail if "kill -0 $pid" says the server died ...

# probe: bound s_client with SIGALRM; with HOLD, keep stdin open so TLS 1.3 post-handshake messages arrive.
{
  printf '%b' "${INPUT-}"
  /bin/sleep "$hold"
} | "$dir/labtool" bounded 20 "$OSSL" s_client -connect "$host:$port" "$@" 2>&1

# expires-within: fetch first, check for a PEM block, only then -checkend (exit 1 is ambiguous otherwise).
fetch_pem "$dir" "$port" "$dir/peer.pem" || return 3
"$OSSL" x509 -in "$dir/peer.pem" -noout -checkend "$secs"
```

Captured by running the lab's `tlslab.sh` subcommands under `sh` (macOS 27.3, arm64, OpenSSL 3.5.9, `sh` = bash 3.2.57; the leaf is `app.lab.test`, the CA is `Lab Root CA`); lines are filtered with `grep`, text after a `#` and the blank lines are my annotations, and the `od -c` dump is reflowed:

```text
## no trust anchor given: verification fails, exit status 0
verify error:num=20:unable to get local issuer certificate
verify error:num=21:unable to verify the first certificate
Verify return code: 21 (unable to verify the first certificate)
DONE
status=0
status with -verify_return_error=1

## the name asked for is not checked unless you ask
Verification: OK                     # -servername other.test -verify_return_error
Verify return code: 0 (ok)
verify error:num=62:hostname mismatch    # -verify_hostname other.test
Verification error: hostname mismatch
Verify return code: 62 (hostname mismatch)

## ClientHello size (-msg), default groups versus -groups X25519
>>> TLS 1.3, Handshake [length 05ef], ClientHello
SSL handshake has read 1917 bytes and written 1604 bytes
>>> TLS 1.3, Handshake [length 011d], ClientHello
SSL handshake has read 851 bytes and written 370 bytes

## s_server -Verify 1, client sends no certificate, TLS 1.3, stdin held open 2 s
...tlsv13 alert certificate required:ssl/record/rec_layer_s3.c:918:SSL alert number 116
status=1

## a leading Q is a command; -nocommands sends it (server is s_server -rev)
DONE                                 # default: the server never saw QUIT
TIUQ                                 # -nocommands: the server's reversed echo
DONE

## -starttls smtp against the plain-text SMTP helper
...error:0A000126:SSL routines::unexpected eof while reading...
EHLO client.lab.test\r\nSTARTTLS\r\n\026\003\001\005...   # od -c of the helper's log

## expires-within on a 10-day leaf
Certificate will not expire          # 3600 s  -> status 0
Certificate will expire              # 1296000 s (15 days) -> status 1
tlslab: no certificate received from port 1   # status 3
```

The suite result of the final run (OpenSSL 3.5.9, `sh` = bash 3.2.57), with the test titles:

```text
1..22
ok 1 verification errors keep exit status 0 unless -verify_return_error is given
ok 2 the lab CA as -CAfile makes verification succeed, and the chain printed is the server's
ok 3 s_client does not check the hostname unless -verify_hostname or -verify_ip is given
ok 4 -attime moves the verification clock: far future is expired, 1970 is not yet valid
ok 5 SNI selects the certificate, and an unknown name falls back to the default one
ok 6 -servername_fatal turns an unknown SNI name into alert 112
ok 7 the ClientHello carries server_name for -servername but none for an IP or a one-label host
ok 8 a server that sends only the leaf fails verification with 20 then 21; -cert_chain fixes it
ok 9 ALPN: a shared protocol is selected, and no overlap is alert 120
ok 10 protocol and cipher mismatches surface as alert 70 and alert 40
ok 11 TLS 1.3 reports a missing client certificate after the handshake; a short run races the alert
ok 12 TLS 1.2 rejects a missing client certificate during the handshake with alert 40
ok 13 a leading Q on stdin is an s_client command and is not sent; -nocommands sends it
ok 14 a leading R on stdin starts a renegotiation that TLS 1.3 refuses
ok 15 -sess_out saves a TLS 1.3 session only from a ticket that arrives before s_client leaves, a TLS 1.2 one at once
ok 16 -keylogfile writes the TLS 1.3 traffic secrets that Wireshark needs
ok 17 the default ClientHello carries a hybrid post-quantum key share from OpenSSL 3.5 on
ok 18 -starttls smtp speaks EHLO and STARTTLS in clear text before the ClientHello
ok 19 TLS spoken to a plain-text server fails with 'wrong version number'
ok 20 expires-within and split-chain turn s_client output into exit statuses and files
ok 21 expires-within exits 3, not 1, when no server answers
ok 22 zsh predefines HOST, so ${HOST:-default} never falls back and tlslab.sh names its override TLS_PROBE_HOST
```

A first full run on OpenSSL 4.1.0 passed 20 of 21 tests; the failure was test 4, on the error-9 wording, which I changed to match the code number, and it then passed alone on 3.5.9 and 4.1.0.
After the last edits the full suite ran once, under `sh` and OpenSSL 3.5.9 (above); individual tests were also run under zsh, `zsh --emulate sh`, dash, and ksh93u+, and the full suite was not rerun on 4.1.0 or under the other shells.

## Pitfalls

> [!warning] Exit status 0 after a verification failure
> Trigger: `openssl s_client -connect host:443 </dev/null && echo ok` in a health check.
> Symptom: `verify error:num=10:certificate has expired` on stderr, `Verify return code: 10`, and exit status 0; the manual says the tool "will accept any certificate chain (trusted or not)".
> Fix: pass `-verify_return_error`, check the status, and still grep `Verify return code: 0`; better, use a client library for checks that gate anything.

> [!warning] No hostname check
> Trigger: `-servername other.test -verify_return_error` against a certificate for `app.lab.test`.
> Symptom: `Verification: OK` and `Verify return code: 0 (ok)`, exit 0, in OpenSSL 3.5.9 and 4.1.0 (lab test 3 asserts the status and the return code).
> Fix: add `-verify_hostname NAME` or `-verify_ip ADDR`, and look for `Verified peername:`.
> Note that OpenSSL's matcher also accepts a CN-only certificate that RFC 9525 section 2 forbids relying on.

> [!warning] Closed stdin hides TLS 1.3 post-handshake events
> Trigger: `s_client ... </dev/null` against a server that needs a client certificate, or `-sess_out FILE` in a script.
> Symptom: exit status 0 and a clean `Verification: OK` while the server has sent `certificate_required` (exit 1 in 3 of 25 hand runs), or no session file at all on one machine and a session file on another, because whether the ticket arrives before `s_client` acts on stdin EOF is a race (macOS lost it in every hand run, the Linux matrix images won it); the manual's "Note on Non-Interactive Use" warns that the connection may close prematurely, "especially with TLS 1.3".
> Fix: keep stdin open for a bounded time (`{ sleep 2; } | s_client ...`) or send a real request, and use `-ign_eof` only with an application-level close such as `QUIT` or `Connection: close`.

> [!warning] `-ign_eof` and `-quiet` hang
> Trigger: `-quiet`, which implies `-ign_eof`, with stdin from a pipe that ended and a server that waits for the client to close.
> Symptom: the process sits idle until something kills it; in hand runs against `s_server -rev` with `-quiet` or `-ign_eof` the client ended only when a 10-second alarm killed it.
> Fix: wrap every scripted run in a timeout (the lab's alarm, GNU `timeout`, or the vault's [[timeout]] note) and close the application protocol explicitly.

> [!warning] A leading `Q`, `R`, `C`, `k`, or `K` is a command
> Trigger: `printf 'QUIT\r\n' | openssl s_client -starttls smtp -connect m:25`, or an HTTP body that starts with `R` or `Q`.
> Symptom: `DONE` or `RENEGOTIATING` appears, the payload never reaches the server, and the SMTP session never gets its `QUIT` (lab tests 13 and 14 show it against `s_server`).
> Fix: `-nocommands`, or `-ign_eof` (which selects no command mode) with a bounded run.

> [!warning] No SNI for an IP or a one-label name
> Trigger: `-connect 10.0.0.5:443` or `-connect intranet:443` to a server that hosts several names.
> Symptom: the default virtual host's certificate, name mismatch, or a fatal `unrecognized name` alert (112) if the server is strict; `-trace` shows no `server_name` extension (lab test 7).
> Fix: pass `-servername the.real.name`; remember RFC 6066 forbids IP literals in `HostName`, so for IP-only services the certificate must carry an IP SAN and the check is `-verify_ip`.

> [!warning] Missing intermediate certificate
> Trigger: a server configured with only its leaf, tested with `s_client` or any client that does not fetch issuers.
> Symptom: `num=20` then `num=21` (lab test 8); browsers may still succeed through caching or other mechanisms, so "works in Chrome" proves little.
> Fix: serve the full chain (`-cert_chain` in `s_server`, `fullchain.pem` in most servers); confirm with `-showcerts` that the count of `BEGIN CERTIFICATE` blocks is what you intended.
> Related real incident: when `DST Root CA X3` expired on 2021-09-30, Let's Encrypt wrote that "In OpenSSL 1.0.x, a quirk in certificate verification means that even clients that trust ISRG Root X1 will fail when presented with the Android-compatible certificate chain", and told API operators their OpenSSL clients "must use version 1.1.0 or later" (Let's Encrypt, "DST Root CA X3 Expiration (September 2021)").
> `-trusted_first`, which fixes that class of problem, has been always on since OpenSSL 1.1.0 (`openssl-verification-options(1)`).

> [!warning] The default ClientHello is now larger than one TCP segment
> Trigger: OpenSSL 3.5 or later (default hybrid ML-KEM key share) talking through a middlebox or to a server that cannot reassemble a ClientHello.
> Symptom: the handshake hangs or resets with the default groups and works with `-groups X25519` (the lab measured 1519 against 285 bytes).
> Fix: bisect with `-groups`; keep the capture ([[tcpdump-and-tshark]]) to prove where it stops.

> [!warning] Parsing the human output
> Trigger: `grep 'certificate is not yet valid'` or `awk` on `s_client` text.
> Symptom: error 9 prints a different sentence in 4.1.0 than in 3.5.9 (lab test 4 failed on the first 4.1.0 run), and `-brief` does not exist in LibreSSL 3.3.6.
> Fix: match numeric codes and exit statuses; pin the library with `OPENSSL=/path/to/openssl` in scripts.

> [!warning] Unexpected EOF
> Trigger: a server or load balancer closes the TCP connection without a TLS `close_notify`, for example after answering HTTP/1.0.
> Symptom: `error:0A000126:SSL routines::unexpected eof while reading`; the lab's STARTTLS helper produces it by closing after the ClientHello.
> Fix: for diagnosis add `-ignore_unexpected_eof`; in code, `SSL_OP_IGNORE_UNEXPECTED_EOF` is a deliberate trade of truncation detection for compatibility (RFC 8446 section 6.1).

> [!warning] `HOST` is not yours in zsh
> Trigger: a wrapper script that reads `${HOST:-default}` from the environment and runs under zsh, including `zsh --emulate sh`.
> Symptom: the script connects to the machine's own hostname and hangs; the first version of the lab's `probe` did exactly that, and every probe ended with status 142.
> Fix: use namespaced variable names (`TLS_PROBE_HOST`), and run the smoke test under every shell you support.

> [!warning] Renegotiation is not a feature to test casually
> Trigger: `R` or `{reneg}` against a TLS 1.2 server.
> Symptom: servers vulnerable to the 2009 renegotiation attack (CVE-2009-3555: the TLS protocol and SSL 3.0 "does not properly associate renegotiation handshakes with an existing connection", per NVD) are only fixed by RFC 5746's extension; a server that still allows insecure renegotiation is a finding.
> Fix: test with a tool built for it, with permission; TLS 1.3 removed renegotiation, which is why `s_client` prints `This TLS version forbids renegotiation`.

## Security and robustness

- Treat `s_client` as a measuring instrument: it is a test tool, and the manual says non-test applications "should not" continue after verification errors because it "makes them vulnerable to a MITM attack".
- Only connect to hosts you are authorized to probe, and never to a host named by untrusted input without validating it against a hostname or address pattern first; IPv6 literals must be written in brackets.
- Secrets leak in four places: `-pass`, `-psk`, and `-proxy_pass` values appear in the process argument list (the manual notes proxy basic authentication is sent "in easily reversible base64 encoding"; see [[Secrets-in-argv-env-and-History]]); `-keylogfile` writes every traffic secret to disk; `-sess_out` writes a resumable session; and the default output prints `Master-Key:` (TLS 1.2) or `Resumption PSK:` (TLS 1.3) in the session dump (both seen in lab runs).
  Do not paste raw `s_client` output into tickets, and create key log and session files with a restrictive umask under a private temporary directory ([[mktemp]]).
- The output contains bytes chosen by the server (banners, error pages, certificate subject strings); on a terminal that is an escape-sequence injection channel, see [[Terminal-Escape-Injection]].
  Redirect to a file and inspect with `od -c` or `cat -v`.
- Bound every run: unbounded `s_client` can block forever on a silent peer, on `-ign_eof`, or on a STARTTLS mode mismatch; the lab arms `SIGALRM` before `exec` (POSIX.1-2024 exec: the new image inherits the time left to an alarm), so no helper process is left behind.
- Do not use `s_server` default mode as a background fixture: it reads stdin and exits on EOF, so the lab uses only `-www`, `-rev` and similar modes with stdin from `/dev/null` and an ephemeral `-accept 127.0.0.1:0`.
- Do not run `s_client` output through `eval` or into a shell variable that later reaches a command line unquoted.
- A healthy `s_client` result says nothing about revocation: OpenSSL does not check CRLs or OCSP unless asked (`-crl_check`, `-status` with `-ocsp_check_leaf`), and browsers do not behave the same way.

## The principal's view

The decision is not "should I know `s_client`", it is "which question is this tool allowed to answer".
It answers "what bytes does this endpoint present and which alert does it send" better than any library, because it prints the chain, the negotiated parameters, and the alert number without hiding anything.
It does not answer "will my client connect", because a client's behavior is the product of its trust store, its chain builder, its name matcher, its protocol floor, its extension set, and its retry logic, and `s_client` has a different value for each.
The practical policy: use `s_client` to find the failing layer, then reproduce the failure with the production client (the Java, Go, Python, or curl build that actually fails), and fix against that client.

The trade-off is fidelity against convenience.
A purpose-built prober that shares your production TLS library and verification policy costs a small program or a managed monitoring component, and it gives you checks that mean something; `s_client` gives you answers in seconds with no code, at the price of a permissive default you must remember to remove on every invocation.
For certificate lifetime monitoring the shrinking validity ceiling (200 days since 2026-03-15, 47 days from 2029-03-15) turns expiry checking from a quarterly script into an alerting pipeline with its own on-call load; a shell loop around `s_client` and `x509 -checkend` is acceptable as the first version if it handles the empty-pipe case, SNI, a timeout, and a per-name result, and should be replaced when it needs a second owner.

Use a different tool when the question changes.
Use `curl -v` when the question is HTTP semantics over TLS ([[curl-in-Depth]], [[HTTP-Retries-and-Timeouts-with-curl]]), `tcpdump` or `tshark` with the `-keylogfile` output when the question is the wire ([[tcpdump-and-tshark]]), `ss` when the question is the socket ([[ip-and-ss]]), `dig` when the question is the name ([[DNS-from-the-Shell-dig-and-getent]]), and a scanner built for configuration audits when the question is "which protocols and ciphers does this server accept" (a compliance question, not a debugging one).

## Interview questions

> [!question] L5: Why does `openssl s_client -connect host:443 </dev/null` exit 0 against an expired certificate, and how do you make it fail?
>
> > [!success]- Answer
> > `s_client` is a diagnostic tool whose verify callback reports each error and then continues, so the handshake completes and the process exits 0 after printing `DONE`.
> > The manual says it "will accept any certificate chain (trusted or not)".
> > Add `-verify_return_error` so the handshake is aborted with a fatal alert and the status is 1, and add `-verify_hostname` because name checking is also off by default.
> >
> > Follow-up: A teammate wants to parse `Verification: OK`; what is wrong with that?

> [!question] L5: Which two `Verify return code` values mean "the chain I was sent is incomplete", and how do you check what the server sent?
>
> > [!success]- Answer
> > Code 20 is "unable to get local issuer certificate" and 21 is "unable to verify the first certificate"; a server that sends only its leaf produced 20 then 21 in the lab.
> > `-showcerts` prints every certificate the server sent, in order, and is not a verified chain, so count the `BEGIN CERTIFICATE` blocks and compare issuers to subjects.
> > The fix is on the server: serve the leaf plus intermediates (not the root).
> >
> > Follow-up: How does code 19 differ, and what does it tell you about the trust store?

> [!question] L5: Why does connecting to a bare IP address return the wrong certificate, and what do you pass to fix it?
>
> > [!success]- Answer
> > RFC 6066 section 3 forbids IP literals in the SNI `HostName`, and `s_client` sends no `server_name` for an IP or a one-label host, so a virtual-hosting server returns its default certificate.
> > Pass `-servername the.real.name`, which `s_client` sends as given even if it is an IP, and check the identity with `-verify_hostname` or `-verify_ip`.
> >
> > Follow-up: What would you see in `-trace` to prove which case you are in?

> [!question] L6: Predict the output: against `openssl s_server -rev` with the lab CA trusted, what do these two commands print, and why do they differ?
>
> ```sh
> { printf 'QUIT\r\n'; sleep 2; } | openssl s_client -connect 127.0.0.1:$P -CAfile ca.pem
> { printf 'QUIT\r\n'; sleep 2; } | openssl s_client -connect 127.0.0.1:$P -CAfile ca.pem -nocommands
> ```
>
> > [!success]- Answer
> > The first prints the handshake summary and `DONE` and never prints `TIUQ`: in basic command mode a leading `Q` is the quit command, so the line is not sent.
> > The second sends the line, the server answers with the reversed text, and `TIUQ` appears before `DONE`, which prints when stdin ends after the sleep.
> > (Lab test 13, OpenSSL 3.5.9.)
> >
> > Follow-up: Which flag also removes command mode, and what new failure does it introduce?

> [!question] L6: Debug this monitoring script and list every defect it has.
>
> ```sh
> #!/bin/sh
> for h in $HOSTS; do
>   openssl s_client -connect $h:443 </dev/null 2>/dev/null |
>     openssl x509 -noout -checkend 604800 || echo "$h expires soon"
> done
> ```
>
> > [!success]- Answer
> > There is no `-servername`, so a shared IP returns the default certificate and you monitor the wrong one.
> > There is no timeout, so one filtered host stalls the loop.
> > `$h` and `$HOSTS` are unquoted and may contain brackets or option-like words.
> > If `s_client` fails, `x509` reads an empty pipe and exits 1, so an unreachable host is reported as "expires soon" (and a hostname typo looks the same); fetch into a file, test for a PEM block, then run `-checkend`, as the lab's `expires-within` does with distinct exit codes.
> > The 7-day threshold is also too short against validity periods that are heading to 47 days, and the output does not say which name failed for which reason.
> >
> > Follow-up: How would you make the loop parallel and still bound the total run time?

> [!question] L6: Why does a check against a TLS 1.3 server that requires client certificates pass with `</dev/null` while real clients fail?
>
> > [!success]- Answer
> > In TLS 1.3 the client considers the handshake finished after sending its Finished message, and the server's rejection (`certificate_required`, alert 116, RFC 8446 section 4.4.2.4) arrives afterwards.
> > With stdin already at EOF, `s_client` prints `DONE` and shuts down while the alert is still in flight, so the result is usually exit 0 (22 of 25 hand runs) and sometimes exit 1, depending on a race.
> > Hold stdin open for a bounded time or send a request, and pass `-cert` and `-key` to test the success path.
> >
> > Follow-up: Why does the same test fail deterministically with `-tls1_2`?

> [!question] L6: How do you tell "the server did not send the intermediate" from "the root is not in my trust store"?
>
> > [!success]- Answer
> > `-showcerts` shows what the server sent; if the leaf's issuer is not in that list the server is incomplete (codes 20 and 21).
> > If the chain reaches a self-signed certificate that your store lacks, you get 19, "self-signed certificate in certificate chain", and the fix is the trust store or `-CAfile`, not the server.
> > Then repeat with the client that actually fails, because trust stores and chain builders differ (Let's Encrypt's 2021 note on OpenSSL 1.0.x is the standard example).
> >
> > Follow-up: What does `-trusted_first` change, and why can you no longer turn it off?

> [!question] L7: How do you investigate Go and Java services that fail after a certificate rotation when `openssl s_client` connects fine?
>
> > [!success]- Answer
> > First make `s_client` strict: `-verify_return_error -verify_hostname NAME -servername NAME -CAfile` with the same bundle the services use, because its defaults hide name and chain errors.
> > Then compare what differs by client: the trust store and its date of last update, whether the client fetches missing intermediates, CN-versus-SAN handling (RFC 9525 section 2 forbids CN), key usage and extended key usage (`serverAuth`), signature algorithms and key sizes the client refuses, TLS version and cipher floors, ALPN, and SNI source.
> > Capture the failing handshake ([[tcpdump-and-tshark]]) and read the alert, then reproduce with that client's own debug logging; the fix goes in the certificate or chain, not in `s_client` flags.
> >
> > Follow-up: What single piece of evidence would convince you it is a stale trust store rather than a bad certificate?

> [!question] L7: A fleet hangs in the TLS handshake after an OpenSSL upgrade from 3.4 to 3.5, only through one firewall: what do you test and what do you conclude?
>
> > [!success]- Answer
> > Suspect the default hybrid post-quantum key share: the ClientHello grew from about 285 to 1519 bytes of handshake in the lab (OpenSSL 3.5.9), which is no longer one TCP segment, and some middleboxes fail on such hellos.
> > Test with `-groups X25519` versus the default through the firewall, keep a capture of both, and confirm the stall happens after the first segment; the proof is the capture, not the flag.
> > The durable fix is the firewall or middlebox vendor's; the interim mitigation is to configure the client's group list explicitly, with a note that it removes post-quantum protection for those connections.
> >
> > Follow-up: What is the risk of pinning `-groups X25519` fleet-wide, and who owns reversing it?

> [!question] L7: Design certificate-expiry monitoring for 4,000 hostnames when public certificates last 47 days.
>
> > [!success]- Answer
> > Separate discovery (names from DNS, load balancers, and configuration) from probing, and probe each name with SNI and a timeout from where clients are, treating "no certificate", "wrong certificate", and "expiring" as different alerts with different exit codes.
> > Alert on days remaining as a fraction of lifetime (for example the last third) rather than a fixed 30 days, and alert on automation failure (renewal job not running) before expiry.
> > Use `s_client` for the first version and for ad hoc confirmation, but run the fleet probe with a library that shares production verification, and record the chain and issuer so a CA change is visible.
> >
> > Follow-up: How do you keep the prober itself from becoming an outage when 4,000 handshakes fire at once?

## Related

Prerequisites: [[DNS-from-the-Shell-dig-and-getent]]

Next: [[netcat-and-socat]]

See also: [[ip-and-ss]], [[tcpdump-and-tshark]], [[SSH-Protocol-and-Keys]], [[curl-in-Depth]], [[HTTP-Retries-and-Timeouts-with-curl]], [[timeout]], [[Timeouts-in-Scripts]], [[Secrets-in-argv-env-and-History]], [[Terminal-Escape-Injection]], [[Exit-Status-and-Wait-Status]], [[pipefail-and-PIPESTATUS]], [[mktemp]]

Across the vault: [[TLS-1-3-Handshake-Cipher-Suites-and-ALPN-RFC-9846]], [[X509-Certificates-Chain-Validation-SAN-and-OCSP-Stapling]].

## Further reading

- `openssl-s_client(1)` (https://raw.githubusercontent.com/openssl/openssl/master/doc/man1/openssl-s_client.pod.in): every option, the command letters, and the "Note on Non-Interactive Use" that explains the `-ign_eof` hang.
- `openssl-verification-options(1)` (https://raw.githubusercontent.com/openssl/openssl/master/doc/man1/openssl-verification-options.pod): the path-building and validation rules that decide error 20, 21, and 19.
- `apps/s_client.c`, openssl-3.5 branch (https://raw.githubusercontent.com/openssl/openssl/openssl-3.5/apps/s_client.c): the SNI rule in `is_dNS_name`, the command letters in `user_data_process`, and the shutdown drain.
- `X509_check_host(3)` (https://raw.githubusercontent.com/openssl/openssl/openssl-3.5/doc/man3/X509_check_host.pod): what the name matcher accepts, including the CN fallback.
- RFC 8446 (https://www.rfc-editor.org/rfc/rfc8446.txt): the TLS 1.3 handshake, post-handshake messages, alerts, and the closure rules behind most of the behavior above.
- RFC 6066 section 3 (https://www.rfc-editor.org/rfc/rfc6066.txt): SNI, including the ban on IP literals and the `unrecognized_name` guidance.
- RFC 7301 (https://www.rfc-editor.org/rfc/rfc7301.txt): ALPN and the `no_application_protocol` alert.
- RFC 9525 (https://www.rfc-editor.org/rfc/rfc9525.txt): how a service identity must be checked, and why the Common Name must not be used.
- RFC 5746 (https://www.rfc-editor.org/rfc/rfc5746.txt) and NVD CVE-2009-3555 (https://services.nvd.nist.gov/rest/json/cves/2.0?cveId=CVE-2009-3555): the renegotiation flaw and its fix.
- Let's Encrypt, "DST Root CA X3 Expiration (September 2021)" (https://letsencrypt.org/docs/dst-root-ca-x3-expiration-september-2021/): a primary account of a chain-building failure in OpenSSL 1.0.x clients.
- CA/Browser Forum Baseline Requirements (https://raw.githubusercontent.com/cabforum/servercert/main/docs/BR.md): the validity-period schedule that drives certificate monitoring.
- OpenBSD `openssl(1)` (https://man.openbsd.org/openssl.1): the LibreSSL `s_client` option list, for what a macOS system `openssl` does and does not have.
- POSIX.1-2024 XCU 2.9.3.1 and 2.9.2 (https://pubs.opengroup.org/onlinepubs/9799919799/utilities/V3_chap02.html): why a backgrounded `s_client` gets `/dev/null` as stdin, and what a pipeline's exit status is.
