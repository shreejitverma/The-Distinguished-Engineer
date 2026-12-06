---
type: concept
track: [sde, distinguished, cloud-ai]
level:
status: solid
last_reviewed:
sources:
  - "https://www.ietf.org/archive/id/draft-miller-ssh-cert-03.txt"
  - "https://raw.githubusercontent.com/openssh/openssh-portable/V_10_0_P1/PROTOCOL.certkeys"
  - "https://raw.githubusercontent.com/openssh/openssh-portable/master/PROTOCOL.krl"
  - "https://raw.githubusercontent.com/openssh/openssh-portable/master/sshkey.c"
  - "https://raw.githubusercontent.com/openssh/openssh-portable/master/sshkey.h"
  - "https://raw.githubusercontent.com/openssh/openssh-portable/master/auth2-pubkey.c"
  - "https://raw.githubusercontent.com/openssh/openssh-portable/master/auth2-pubkeyfile.c"
  - "https://raw.githubusercontent.com/openssh/openssh-portable/master/auth-options.c"
  - "https://raw.githubusercontent.com/openssh/openssh-portable/master/auth.c"
  - "https://raw.githubusercontent.com/openssh/openssh-portable/master/authfile.c"
  - "https://raw.githubusercontent.com/openssh/openssh-portable/master/krl.c"
  - "https://raw.githubusercontent.com/openssh/openssh-portable/master/hostfile.c"
  - "https://raw.githubusercontent.com/openssh/openssh-portable/master/sshconnect.c"
  - "https://raw.githubusercontent.com/openssh/openssh-portable/master/ssh-keygen.c"
  - "https://raw.githubusercontent.com/openssh/openssh-portable/master/ssh-keygen.1"
  - "https://raw.githubusercontent.com/openssh/openssh-portable/master/sshd_config.5"
  - "https://raw.githubusercontent.com/openssh/openssh-portable/master/sshd.8"
  - "https://raw.githubusercontent.com/openssh/openssh-portable/master/ssh_config.5"
  - "https://raw.githubusercontent.com/openssh/openssh-portable/master/ssh.1"
  - "https://raw.githubusercontent.com/openssh/openssh-portable/master/version.h"
  - "https://www.openssh.com/releasenotes.html"
  - "https://raw.githubusercontent.com/golang/crypto/master/ssh/certs.go"
  - "https://www.chiark.greenend.org.uk/~sgtatham/putty/changes.html"
  - "https://www.ietf.org/archive/id/draft-miller-ssh-cert-06.txt"
  - "https://raw.githubusercontent.com/openssh/openssh-portable/master/krl.h"
  - "https://www.openssh.com/txt/release-7.4"
  - "https://www.openssh.com/txt/release-7.9"
  - "https://www.openssh.com/txt/release-8.1"
  - "https://www.openssh.com/txt/release-8.2"
  - "https://www.openssh.com/txt/release-8.4"
  - "https://www.openssh.com/txt/release-9.1"
  - "https://www.openssh.com/txt/release-10.1"
  - "https://www.openssh.com/txt/release-10.3"
  - "https://www.openssh.com/txt/release-10.6"
  - "https://raw.githubusercontent.com/mkj/dropbear/master/CHANGES"
  - "https://github.com/mkj/dropbear"
---

# SSH Certificates

> [!summary] Claim
> An OpenSSH certificate is a CA signature over a public key plus an identity, a validity window, principals, and restrictions, so a server or client trusts one CA key instead of thousands of key lines, and a short lifetime does the work that revocation lists do badly.

Part of [Networking and SSH from the Shell](README.md) in [Shell and Unix Engineering](../README.md).

## TL;DR

- Mechanism: `ssh-keygen -s ca -I id -n principals -V validity user.pub` appends a CA signature to a public key; `sshd` accepts it when the CA is in `TrustedUserCAKeys` (or an `authorized_keys` `cert-authority` line), the signature verifies, the time window holds, and a principal matches the account.
- Rule: sign short lifetimes with an explicit `-n` principal list and `-O clear` plus only the permits the role needs, and keep the CA private key off the machines that log in.
- Trap: a certificate with no principals is written without error (a warning only) and then refused by every server; the opposite trap is any principal list that is wider than the role, because the CA signature, not the account, is what grants access.
- Portability: the wire format is the OpenSSH vendor type `ssh-ed25519-cert-v01@openssh.com` and friends, specified today only by an IETF draft (as of 2026-11); `PROTOCOL.certkeys` was removed from the OpenSSH tree after V_10_0_P1, PuTTY (0.78 and later) and Go `x/crypto/ssh` implement it with different enforcement, and Dropbear has no certificate key type in its source or its changelog (as of 2026-11).
- When not to use: a handful of hosts and users with no issuing automation, or servers that are not OpenSSH; a CA you cannot keep available and offline-safe turns every login into an outage or a single point of compromise.

## Mental model

```mermaid
flowchart LR
  CAK["CA private key<br/>offline, agent, or HSM"] -->|"ssh-keygen -s -I -n -V -O -z"| CERT["user-cert.pub<br/>subject key, key id, serial,<br/>principals, validity, options,<br/>CA key, CA signature"]
  UK["user key pair<br/>private half never leaves"] -->|"public half"| CERT
  CERT --> CLI["ssh client<br/>offers the certificate,<br/>signs the session with the user key"]
  CLI -->|"SSH_MSG_USERAUTH_REQUEST<br/>certificate blob, then signature"| SSHD["sshd user_key_allowed<br/>1 revoked<br/>2 CA trusted<br/>3 principal matches<br/>4 time window and options"]
  TCA["TrustedUserCAKeys<br/>ca.pub"] --> SSHD
  KRL["RevokedKeys<br/>text list or KRL"] --> SSHD
  PF["AuthorizedPrincipalsFile<br/>or Command"] --> SSHD
  SSHD --> SESS["session limited by the<br/>certificate critical options<br/>and extensions"]
```

The CA signs once, offline, and hands back a file; nothing about the user key changes.
The client presents the certificate in place of the plain public key and proves possession of the subject key by signing the session, exactly as in plain public key authentication.
The server never contacts the CA: it holds only the CA public key, a revocation list, and optionally a principals mapping, and makes every decision locally from the certificate bytes and its own clock.
The same structure runs in reverse for host certificates, where the client holds the host CA key on an `@cert-authority` line and the server presents the certificate during key exchange.

## How it works

### The certificate is a signed record, not X.509

The authoritative layout is the IETF draft `draft-miller-ssh-cert-06` (10 November 2025, an individual Internet-Draft that expired 2026-05-14 with no later revision as of 2026-11).
Revisions -03 to -05 had only "XXX TODO XXX" as their Security Considerations, which -06 filled in; the section numbers cited below are the same in -03 and -06.
Until OpenSSH V_10_0_P1 the same format was documented in `PROTOCOL.certkeys` (revision 1.20, 2024-12-06); the file returns HTTP 404 at the V_10_1_P1 tag and on master (observed 2026-11-28), so the draft is now the reference.
The draft names the types `ssh-ed25519-cert` and so on and says they are equivalent to the vendor names such as `ssh-ed25519-cert-v01@openssh.com`, which are what travel on the wire today.
The `-v01` format puts a random nonce first (`sshkey.c`, `sshkey_certify_custom`: "-v01 certs put nonce first"), and the signer draws 32 bytes with `arc4random_buf`; the draft requires at least 16 and calls 32 typical (draft Section 2.1.1).

| Field | Wire type | Meaning and rule |
|---|---|---|
| key type | string | the certificate type name |
| nonce | string | CA-chosen random bytes, at least 16 |
| public key fields | per key type | for Ed25519 one 32-byte string; for RSA `e` then `n` mpints; for ECDSA the curve name and `Q` |
| serial | uint64 | CA-assigned number, zero if unused |
| certificate role | uint32 | 1 user, 2 host (draft Section 4.1) |
| identifier | string | free text for logs, the "key id" |
| principals | string | packed list of strings |
| valid after, valid before | uint64 each | seconds since the epoch; 0 means from any time, all ones means no end (draft Section 2.1.1) |
| critical options | string | name and value pairs, sorted by name |
| extensions | string | same encoding, sorted by name |
| reserved | string | ignored, written empty |
| signature key | string | the CA public key blob; certificate keys are not accepted as CAs |
| signature | string | CA signature over everything above, ending with the signature key |

`cert_parse` in `sshkey.c` reads exactly this order (serial, type, key id, principals, valid after, valid before, critical, extensions, reserved, signature key, signature), computes `signed_len` as the certificate blob length minus what remains, extracts the signature, checks its algorithm against the optional `CASignatureAlgorithms` allowlist, parses the CA key, rejects CA keys that are themselves certificates (`sshkey_type_is_valid_ca`), rejects any role other than 1 or 2, and only then calls `sshkey_verify` on the CA key over the signed bytes.
So by the time any caller sees a certificate object, structure and CA signature have already been verified; policy (time, principal, options, revocation) has not.
A principal list longer than `SSHKEY_CERT_MAX_PRINCIPALS` (256, `sshkey.h`) is a format error, and `ssh-keygen` refuses to sign one ("Too many certificate principals specified").

The lab decodes the base64 by hand with `awk` so that the layout is visible.
For an Ed25519 subject key signed by an Ed25519 CA with two principals, two critical options, and the five default extensions, the byte map is (captured ad hoc with the lab inputs; the lab asserts the field values, not these offsets):

| Offset | Bytes | Field |
|---|---|---|
| 0 | 36 | key type string (4 length + 32 name) |
| 36 | 36 | nonce (4 + 32) |
| 72 | 36 | Ed25519 public key (4 + 32) |
| 108 | 8 | serial |
| 116 | 4 | role |
| 120 | 10 | key id `lab-id` (4 + 6) |
| 130 | 20 | principals string (4 + 16: `alice`, `bob`) |
| 150 | 16 | valid after, valid before |
| 166 | 76 | critical options (4 + 72) |
| 242 | 134 | extensions (4 + 130) |
| 376 | 4 | reserved, empty |
| 380 | 55 | CA key blob (4 + 51) |
| 435 | 87 | signature (4 + 83: type string 4 + 11, signature 4 + 64) |

Total 522 bytes, which is what the decoder prints as `total_bytes` for that certificate; the file text is that blob in base64 after the type name.

### Options: restrictions are critical, grants are extensions

Critical options and extensions share one encoding: a sequence of (name, value) string pairs sorted by name, where a flag has an empty value and a string option holds a nested string (draft Section 2.2).
The difference is what a verifier does with a name it does not know.
An unknown critical option makes the verifier refuse the certificate; an unknown extension is ignored (draft Sections 2.3 and 2.4).
The design rationale in the old `PROTOCOL.certkeys` is that critical options restrict, so an unknown restriction must fail closed, while extensions grant, so an unknown grant is safely dropped.

`cert_option_list` in `auth-options.c` implements this for `sshd`.
Extensions it knows: `no-touch-required`, `permit-X11-forwarding`, `permit-agent-forwarding`, `permit-port-forwarding`, `permit-pty`, `permit-user-rc`.
Critical options it knows: `verify-required`, `force-command`, `source-address`.
For a critical name it does not know it logs `Certificate critical option "<name>" is not supported` and fails; for an unknown extension it logs `Certificate extension "<name>" is not supported` and continues; a second `force-command` or `source-address` in one certificate is an error; a known option with trailing data in its value is "corrupt (extra data)".
`source-address` is syntax-checked with `addr_match_cidr_list` and enforced afterwards by `auth_authorise_keyopts`.

By default `ssh-keygen` grants all five `permit-*` extensions (`finalise_cert_exts` in `ssh-keygen.c` adds them unless `no-` options or `clear` removed them), then sorts options with `qsort` so the wire order is lexical.
That sort is byte order, so `permit-X11-forwarding` precedes `permit-agent-forwarding`; OpenSSH 8.4 fixed custom extensions that were not being sorted (release notes, bz#3198).
`-O clear` removes the defaults, so the safe pattern is `-O clear` followed by the single `permit-*` options the role needs.

### Issuing: what `ssh-keygen -s` does

`do_ca_sign` in `ssh-keygen.c` loads the CA key (a file, an agent with `-U`, or a PKCS#11 token with `-D`), then for each public key named on the command line: splits `-n` on commas (an empty name is fatal: "Empty principal name"), loads the key (a certificate cannot be certified again), converts it with `sshkey_to_certified`, fills type (user, or host with `-h`), serial, key id, principals, validity, and the two option buffers, and calls `sshkey_certify`.
`sshkey_certify_custom` resets the blob, writes the type name, a fresh 32-byte nonce, the subject key, the fields, the CA key blob, signs all of that, and appends the signature.
An RSA CA defaults to `rsa-sha2-512` when no algorithm is given (`sshkey_certify_custom` and `do_ca_sign`); the lab shows the resulting certificate has `ca_key_type=ssh-rsa` in its CA key blob and `signature_type=rsa-sha2-512` in its signature, because the key blob type and the signature algorithm are different namespaces.
The output name is the input name with a trailing `.pub` replaced by `-cert.pub`.

Requirements and non-requirements, all from the code:

- `-I` is mandatory ("Must specify key id (-I) when certifying").
- `-n` is not: omitting it prints "Warning: certificate will contain no principals (-n)" and still writes the file; the source comment says generating such certificates is needed "for testing even though they will be rejected".
- The serial defaults to 0; `-z N` sets it and `-z +N` increments it per signed key (`cert_serial_autoinc`).
- The subject key never proves possession to the CA; signing a public key you do not control is harmless to SSH because authentication still needs the private half.

Validity is parsed by `parse_cert_times`.
A single relative time such as `+1h` means valid until now plus that interval, and the start is `((now - 59) / 60) * 60`, a deliberate backdating "to avoid problems on hosts with poorly-synchronised clocks" (comment in `ssh-keygen.c`).
That puts the start between 59 and 118 seconds before the signing time, which the lab measures against `date`.
`from:to` accepts `always` and `forever`, absolute `YYYYMMDD[HHMM[SS]]` in the system time zone or with a `Z` suffix in UTC, relative `+`/`-` times, and raw hexadecimal seconds beginning `0x` (added in OpenSSH 9.1 for regress tests and CA tooling, bz3468).
An interval whose end is not after its start is fatal ("Empty certificate validity interval").
The default with no `-V` is "valid from the Unix Epoch to the distant future" (`ssh-keygen.1`), which is almost never what you want.

### Verification: what `sshd` checks, in order

On the wire the certificate replaces the plain key in `SSH_MSG_USERAUTH_REQUEST` (draft Section 3.4), with the certificate algorithm name as the key algorithm.
`userauth_pubkey` in `auth2-pubkey.c` runs twice per attempted key: first a query without a signature (logged as "Postponed publickey" by `auth_log` in `auth.c`, which is why `Accepted certificate` appears twice), then the signed request.
The signed data is the session identifier plus the reconstructed request including the certificate blob, so the signature binds the session, the user name, and the exact certificate.
Before policy, `sshkey_fromb_allowlist` applies `PubkeyAcceptedAlgorithms` and `CASignatureAlgorithms` (sshd 10.6 logs the lab's refusal as "certificate signature algorithm not in CASignatureAlgorithm"; 10.0 to 10.5 log `userauth_pubkey: certificate signature algorithm rsa-sha2-512: signature algorithm not supported`, measured with 10.0p2 in the matrix images, and the lab asserts each by the `sshd` version), and `sshkey_check_rsa_length` applies `RequiredRSASize`.

`user_key_allowed` then does the following, in this order:

1. `auth_key_is_revoked(key)` and `auth_key_is_revoked(key->cert->signature_key)`: the certificate and its CA are both checked against every `RevokedKeys` file.
2. For each `AuthorizedKeysFile` entry, `auth_check_authkey_line` in `auth2-pubkeyfile.c`: a certificate matches only a line marked `cert-authority` that holds its CA key, and a plain key never matches a CA line.
3. `user_cert_trusted_ca`: the CA key must be listed in `TrustedUserCAKeys`.
4. `AuthorizedKeysCommand`.

Inside `user_cert_trusted_ca` the order is: CA in file; then, if `AuthorizedPrincipalsFile` or `AuthorizedPrincipalsCommand` is configured, the certificate must contain a listed principal (otherwise "Certificate does not contain an authorized principal"); then `sshkey_cert_check_authority_now`; then `sshauthopt_from_cert` and `auth_authorise_keyopts` for the certificate's options; then, if a principals line carried options, `auth_authorise_keyopts` for those and `sshauthopt_merge` of the two.
`sshkey_cert_check_authority` itself is short and exact:

- the role must match the purpose (user for login, host for host authentication);
- `verify_time < valid_after` is "not yet valid" and `verify_time >= valid_before` is "expired", so the interval is half-open: `valid_after <= t < valid_before`;
- `nprincipals == 0` is "Certificate lacks principal list", for every caller, whatever the principal name asked for;
- if a name is given, the caller's `wildcard_pattern` flag picks the comparison: `user_cert_trusted_ca` passes it off, so user certificates compare with `strcmp` (no wildcards), and `sshkey_cert_check_host` passes it on, so host certificates compare with `match_pattern` (wildcards `*` and `?`).
  Before OpenSSH 10.3 the call passed the principal as the string and the host name as the pattern (`match_pattern(k->cert->principals[i], name)` at V_10_2_P1), so a wildcard principal such as `*.example` never matched; 10.3 swapped the arguments ("fixes interpretation of wildcard characters in certificate principals", release notes), and the lab asserts the refusal on 10.0p2 in the matrix images and the match on 10.6p2.

There is no clock-skew tolerance on the verifier; the only allowance is the signer's one-minute backdating and, for agents, the five-minute grace that `ssh-add` adds to the expiry when it loads a certificate (OpenSSH 10.1 release notes).
`sshd` logs the outcome with the identity fields: `Accepted certificate ID "lab-id" (serial 42) signed by ED25519 CA SHA256:... via <file>` (a `verbose` call, so only at `LogLevel VERBOSE`) and `Refusing certificate ID "lab-id" serial=0 signed by ED25519 CA SHA256:...: <reason>` (an `error` call, added in 10.1: "when refusing a certificate for user authentication, log enough information to identify the certificate"), both in `user_cert_trusted_ca`, and the final `Accepted publickey ... ID lab-id (serial 42) CA ED25519 SHA256:...` line, which `auth_log` raises to `INFO` for a successful login and `format_method_key` in `auth.c` fills with the certificate fields.

Principals deserve their own paragraph because they are the authorization model.
With only `TrustedUserCAKeys`, the account name must appear verbatim in the certificate's principals, so a certificate for `alice` logs in as `alice` on every host that trusts the CA.
With `AuthorizedPrincipalsFile` (tokens such as `%u` allowed) or `AuthorizedPrincipalsCommand`, the certificate must instead contain a name from the per-account file, and the account name stops mattering: the lab shows a `role-admin` certificate logging in as the current user while a certificate naming that user is refused.
`AuthorizedPrincipalsCommand` receives tokens including `%i` (key id), `%s` (serial), `%F` (CA fingerprint), `%K` (CA key), `%f`, `%k`, and `%T` (`match_principals_command` in `auth2-pubkey.c`), and must be root-owned, not group or world writable, and run as the user in `AuthorizedPrincipalsCommandUser` (`sshd_config.5`).
`AuthorizedPrincipalsFile` is consulted only for CAs trusted through `TrustedUserCAKeys`; for a CA on an `authorized_keys` line the equivalent is the `principals=` key option (`sshd_config.5`, `sshd.8`), matched by `match_principals_option` with `strcmp`.
If a certificate force-command and a principals or authorized-keys `command=` both exist, `sshd` refuses the certificate unless they are identical (OpenSSH 7.4 release notes).

### Host certificates: the client side

A server loads one with `HostCertificate`, whose public key must match a configured `HostKey` (`sshd_config.5`).
The client lists the CA in `known_hosts` as `@cert-authority <host-patterns> <CA public key>`; the patterns restrict which names that CA may vouch for (`sshd.8` gives `*.mydomain.org,*.mydomain.com` as the example).
`check_hostkeys_by_key_or_type` in `hostfile.c` sets `want_marker` to `MRK_CA` when the offered key is a certificate and returns `HOST_OK` if any `@cert-authority` entry holds the certificate's signature key.
`check_host_key` in `sshconnect.c` then calls `sshkey_cert_check_host` with the name the user typed or `HostKeyAlias`, wildcard matching enabled, and `CASignatureAlgorithms`.
`sshkey_cert_check_host` additionally refuses any host certificate that carries critical options ("Certificate contains unsupported critical options"), because none are defined for hosts.
On success the client turns off `UpdateHostKeys` for that connection, and there is no trust-on-first-use prompt and no new `known_hosts` line (the lab asserts the file stays at one line and that `Permanently added` is absent).
The client puts certificate algorithms first in its host key algorithm list when `known_hosts` contains a `@cert-authority` key (OpenSSH 8.4 release notes, bz#3157).
The client-side revocation hooks are `@revoked` lines in `known_hosts` and `RevokedHostKeys`, which, like the server option, refuses authentication for all hosts if the file is missing or unreadable (`ssh_config.5`).

If the certificate cannot be authorized the draft allows a client to fall back and treat the underlying key as a plain host key (draft Section 3.3); OpenSSH does that only through the ordinary `known_hosts` path, and with only a CA line in `known_hosts` the fallback finds no host key, so strict checking refuses (observed on 2026-11-28 with OpenSSH 10.6p2, a host certificate whose principal did not match the name and `StrictHostKeyChecking=yes`: `Certificate invalid: name is not a listed principal`, then "No ED25519 host key is known for lab-host.example and you have requested strict checking", then `Host key verification failed.`; ad hoc, not asserted by the lab).

### Revocation: KRLs, lists, and the limits of both

`ssh-keygen -k` builds a Key Revocation List.
The format (`PROTOCOL.krl`) is a header with magic `SSHKRL\n\0` (`0x5353484b524c0a00`), format version 1, a monotonic `krl_version`, a generation time, flags, reserved, and a comment, followed by typed sections: certificates (type 1), explicit keys (2), SHA-1 fingerprints (3), signature (4), SHA-256 fingerprints (5), extension (255).
A certificate section is scoped to a CA key, or to every CA when the `ca_key` string is empty (useful for key ids), and holds a serial list (0x20), serial range (0x21), serial bitmap (0x22), or key id list (0x23).
The man page says a KRL takes as little as one bit per certificate when revoking by serial.

`is_key_revoked` in `krl.c` checks SHA-1 hash, SHA-256 hash, and explicit plain-key blobs first, then, for a certificate, the section for its CA, then the wildcard-CA section; `is_cert_revoked` tests key id before serial and skips serial 0 entirely ("Zero serials numbers are ignored (it's the default when the CA doesn't specify one)").
`ssh_krl_check_key` runs the whole check for the certificate and again for its CA key, which is why revoking the CA's public key revokes everything it signed.
`sshkey_check_revoked` tries the file as a KRL and, on a bad magic number only, falls back to a flat list of public keys.
`sshd` treats an unreadable `RevokedKeys` file as a reason to refuse all public key authentication (`sshd_config.5`; the lab reproduces it with a valid certificate), and requires atomic replacement because the file "may be consulted for each public key authentication attempt".
`ssh-keygen -Q -f krl file...` exits non-zero if any key is revoked or on error, and prints `REVOKED` or `ok` per key.

### Client side

`CertificateFile` names a certificate; the matching private key must come from `IdentityFile`, `-i`, an agent, PKCS#11, or a security key provider (`ssh_config.5`).
With no `CertificateFile`, `ssh` looks for `<IdentityFile>-cert.pub` automatically.
`IdentitiesOnly=yes` stops the client from offering other agent keys, which matters because every failed offer counts against `MaxAuthTries` on the server.
`ssh-keygen -L -f cert` prints the decoded certificate (`print_cert` in `ssh-keygen.c`): type, public key fingerprint, signing CA and the algorithm it used, key id, serial, validity in local time, principals, critical options, extensions.
Local-time output is why the lab pins `TZ=UTC` for that command.

## Numbers and limits

| Quantity | Value | Source and date |
|---|---|---|
| Nonce length | at least 16 bytes in the draft; OpenSSH writes 32 | draft-miller-ssh-cert-06 Section 2.1.1; `sshkey.c` `sshkey_certify_custom` (master, OpenSSH 10.6, as of 2026-11) |
| Certificate roles | user = 1, host = 2 | draft Section 4.1 |
| Maximum principals | 256 | `sshkey.h` `SSHKEY_CERT_MAX_PRINCIPALS`; `ssh-keygen.c` `do_ca_sign` (as of 2026-11) |
| Validity test | `valid_after <= t < valid_before`; 0 and all-ones are the open ends | `sshkey.c` `sshkey_cert_check_authority`; draft Section 2.1.1 |
| Relative-start backdating | start is `((now - 59) / 60) * 60`, so 59 to 118 seconds before signing | `ssh-keygen.c` `parse_cert_times`; the lab measures it against `date` |
| Agent expiry grace | certificate expiry plus 5 minutes | OpenSSH 10.1 release notes (2025-10-06) |
| Default serial | 0, which KRLs never match | `ssh-keygen.c`; `krl.c` `is_cert_revoked` |
| Ed25519 certificate, 2 principals, 2 critical options, 5 extensions, Ed25519 CA | 522 bytes of wire blob | lab inputs, captured ad hoc on 2026-11-28 with OpenSSH 10.6p2 |
| Ed25519 CA key blob, Ed25519 signature blob | 51 bytes, 83 bytes | asserted by the lab (`ca_key_len`, `signature_len`) |
| Ed25519 subject key, one principal `alice`, key id `lab-id`, no `-V`, RSA 2048 CA | 864 bytes with the five default extensions, 734 bytes with `-O clear` | ad hoc measurement on 2026-11-28 with OpenSSH 10.6p2 (`base64 -d \| wc -c` of the certificate text), not asserted by the lab |
| KRL cost for a serial bitmap | about one bit per certificate | `ssh-keygen.1` KEY REVOCATION LISTS |
| Default `CASignatureAlgorithms` | `ssh-ed25519`, the three ECDSA curves, the two `sk-` types, `rsa-sha2-512`, `rsa-sha2-256`, `ssh-mldsa44-ed25519` | `sshd_config.5` and `ssh_config.5` on master (as of 2026-11) |
| Lab result | 24 of 24 tests ok, about 6 seconds wall time | `bats` run on 2026-11-28, `sh` resolving to bash 5.3.15, OpenSSH 10.6p2 |

## Portability

The certificate format is OpenSSH's; the shell is incidental.
This table separates what was observed from what is only cited.

| Implementation or shell | Behavior | Evidence |
|---|---|---|
| OpenSSH 10.6p2 (Homebrew, aarch64 macOS 27.3) | All behavior in this note | lab run, 24 of 24 ok, 2026-11-28 |
| Apple `/usr/bin/ssh` | `OpenSSH_10.5p1, LibreSSL 3.3.6` | `ssh -V` on the same host; the lab was not run against it |
| OpenSSH before 7.9 | No `CASignatureAlgorithms`; DSA CA keys not banned | 7.9 release notes introduce the option and ban DSA CAs |
| OpenSSH before 8.1 (CA signing) | RSA CAs sign with `ssh-rsa` (SHA-1) unless told otherwise | 8.1 release notes: default becomes `rsa-sha2-512`, incompatible with servers before 7.2 |
| OpenSSH before 8.2 (verification) | `ssh-rsa` CA signatures accepted by default | 8.2 release notes remove it from `CASignatureAlgorithms` and cite SHA-1 chosen-prefix collisions |
| OpenSSH before 10.3 | An `authorized_keys` `principals=""` matched a certificate with an empty principal list as a wildcard; a comma inside a certificate principal could match inappropriately against a multi-principal `principals=` list; wildcard handling was inconsistent | 10.3 release notes (2026-04-02); `TrustedUserCAKeys` was not affected |
| OpenSSH before 10.6 | `ssh-keygen` date conversion could be off by one hour around DST, producing wrong expiry; `sshd` logs a `CASignatureAlgorithms` refusal as `certificate signature algorithm rsa-sha2-512: signature algorithm not supported` | 10.6 release notes (2026-10-06); `auth2-pubkey.c` at V_10_5_P1 and V_10_6_P1 |
| OpenSSH 10.0p2 (Alpine 3.22 and Debian 13 matrix images) | No `Refusing certificate` line (10.1 added it), so the refusal is identified by `Failed publickey for ME ... ID lab-id (serial 0) CA ED25519 ...`; a wildcard host principal does not match (10.3 fixed it); Alpine's `sshd` is built without PAM and logs `Unsupported option UsePAM`, which is harmless | lab run in the shell matrix, 2026-12-05 |
| `PROTOCOL.certkeys` | Present at V_10_0_P1 (HTTP 200), absent at V_10_1_P1 and master (HTTP 404) | fetched 2026-11-28; the draft replaces it |
| PuTTY | OpenSSH certificates for user and host keys from 0.78 | PuTTY changes page, 0.78 section |
| Go `golang.org/x/crypto/ssh` | `CertChecker` with callbacks: `IsUserAuthority`, `IsHostAuthority`, `IsRevoked` (no KRL reader), explicit `SupportedCriticalOptions`, rejects a certificate with an empty `ValidPrincipals` | `ssh/certs.go` on master |
| Dropbear | No OpenSSH certificate support: no certificate entry in `CHANGES` and no `-cert-v01@openssh.com` key type anywhere in the source | `CHANGES` on master and a GitHub code search of `mkj/dropbear` for `cert-v01` (0 hits), both 2026-11-28 |
| bash 5.3.15 as `sh` | Lab scripts and tests pass | lab run, 2026-11-28 |
| awk: one true awk 20200816 and gawk 5.4.2 | `cert-decode.awk` prints the same fields | lab loop over `lab_awks`, plus an ad hoc `diff` of full output |
| POSIX sh, macOS bash 3.2, zsh native and `--emulate sh`, dash, ksh93, mksh, yash, posh, BusyBox ash | All 24 tests pass under every shell of the Alpine 3.22 and Debian 13 matrix images (OpenSSH 10.0p2) and under every shell `run-matrix.sh` finds on the macOS host; the scripts use no arrays, double-bracket tests, `local`, dollar-quoting, or unquoted parameter splitting | shell matrix and host matrix, 2026-12-05 |
| `sed`, `grep -Fx`, `cut`, `date +%s`, `tr` | POSIX options only; BSD (macOS), GNU (Debian), and BusyBox (Alpine) versions ran in the lab; uutils not run | lab runs on macOS and in the matrix images |
| mawk, BusyBox awk | `cert-decode.awk` avoids bitwise functions, `strtonum`, and `gensub`, and the decoder test, which loops over every awk `lab_awks` finds, passed in both images (Debian: mawk, gawk, original-awk; Alpine: BusyBox awk) | shell matrix, 2026-12-05 |

Native zsh does not field split unquoted parameter expansions and `zsh --emulate sh` does (measured in the shell matrix), which is why every expansion in the lab scripts is quoted and why `AWK="busybox awk"` is handled with an explicit comparison rather than an unquoted `${AWK}`.

## Worked example

The lab is [lab](../labs/11-ssh-certificates/).
It has three scripts and one `bats` file:

- `init-keys.sh DIR NAME...` creates unencrypted Ed25519 key pairs and refuses to overwrite.
- `cert-decode.sh CERT.pub` (with `cert-decode.awk`) prints every wire field using only `sh` and `awk`.
- `sshd-login.sh DIR HOST CMD...` runs a real `ssh` client against a real `sshd -i` started as the `ProxyCommand`, as the current user, so there is no listening port, no root, and no background process.
- `ssh-certificates.bats` has 24 tests that sign, decode, tamper, log in, and revoke.

The decoder in full:

```sh
#!/bin/sh
# cert-decode.sh CERT.pub - print the wire fields of an OpenSSH ssh-ed25519 user or host certificate.
# Pure sh and awk: cert-decode.awk decodes the base64 text by hand, so the field layout is visible
# and no interpreter beyond awk is needed. Set AWK to pick the awk implementation (default: awk;
# "busybox awk" is also accepted).
# Exit status: 0 decoded, 1 malformed or truncated, 2 not an ssh-ed25519 certificate or bad usage.
set -eu

if [ "$#" -ne 1 ]; then
  echo "usage: cert-decode.sh CERT.pub" >&2
  exit 2
fi
case $0 in
*/*) here=${0%/*} ;;
*) here=. ;;
esac
prog=$here/cert-decode.awk
awk_cmd=${AWK:-awk}
if [ "$awk_cmd" = "busybox awk" ]; then
  busybox awk -f "$prog" "$1"
else
  "$awk_cmd" -f "$prog" "$1"
fi
```

Simplified excerpt of the test helpers, showing the pattern every refusal test uses (the real helper also asserts the exact `Refusing certificate` line on `sshd` 10.1 and later, and the certificate fields of the `Failed publickey` line before that):

```bash
sign() {
  run_lab_c 'ssh-keygen -q "$@"' sh "$@"
  [ "$status" -eq 0 ]
}

login() {
  run_lab "$LAB/sshd-login.sh" "$DIR" "$HOST" "$@"
}

refuse() {
  local want=$1
  shift
  rm -f "$DIR/user-cert.pub"
  sign -s "$DIR/ca" -I lab-id "$@" "$DIR/user.pub"
  login echo reached
  [ "$status" -eq 255 ]
  [ "$output" != reached ]
  log_has "$want"
}
```

Issuing and decoding, then the lines of the decoder output that the lab asserts (the full output also prints `total_bytes=522`, the `serial_offset` and `principals_offset`, the section lengths, and one `extension.NAME=` line per extension; the subject key, CA, and fingerprints differ on every run):

```sh
ssh-keygen -q -s ca -I lab-id -n alice,bob -z 42 -V 20300101Z:20310101Z \
  -O force-command=/bin/true -O source-address=192.0.2.0/24 user.pub
sh cert-decode.sh user-cert.pub
```

```text
key_type=ssh-ed25519-cert-v01@openssh.com
nonce_len=32
pubkey_len=32
serial=42
cert_type=1 (user)
key_id=lab-id
principals_count=2
principals=alice,bob
valid_after=1893456000
valid_before=1924992000
critical.force-command=/bin/true
critical.source-address=192.0.2.0/24
critical_names=force-command,source-address
extension_names=permit-X11-forwarding,permit-agent-forwarding,permit-port-forwarding,permit-pty,permit-user-rc
reserved_len=0
ca_key_len=51
ca_key_type=ssh-ed25519
signature_len=83
signature_type=ssh-ed25519
trailing_bytes=0
```

`TZ=UTC ssh-keygen -L -f user-cert.pub` agrees (excerpt in the tool's real line order; the lab asserts the type, key id, serial, validity, option, and CA lines):

```text
        Type: ssh-ed25519-cert-v01@openssh.com user certificate
        Public key: ED25519-CERT SHA256:<fingerprint>
        Signing CA: ED25519 SHA256:<fingerprint> (using ssh-ed25519)
        Key ID: "lab-id"
        Serial: 42
        Valid: from 2030-01-01T00:00:00 to 2031-01-01T00:00:00
                force-command /bin/true
```

The login tests assert these `sshd` log fragments (`ME` is the current user, `DIR` the test directory; each refusal test checks the `Refusing certificate ID "lab-id" serial=0` prefix and the reason as two separate fixed strings, and the `ID lab-id (serial 42) CA ...` tail of the `Accepted publickey` line was observed, not asserted):

```text
Accepted certificate ID "lab-id" (serial 42) signed by ED25519 CA SHA256:<fp> via DIR/ca.pub
Accepted publickey for ME ... ED25519-CERT SHA256:<fp> ID lab-id (serial 42) CA ED25519 SHA256:<fp>
Refusing certificate ID "lab-id" serial=0 signed by ED25519 CA SHA256:<fp>: Certificate invalid: name is not a listed principal
Refusing certificate ID "lab-id" serial=0 signed by ED25519 CA SHA256:<fp>: Certificate invalid: expired
Refusing certificate ID "lab-id" serial=0 signed by ED25519 CA SHA256:<fp>: Certificate invalid: not yet valid
Refusing certificate ID "lab-id" serial=0 signed by ED25519 CA SHA256:<fp>: Certificate lacks principal list
Refusing certificate ID "lab-id" serial=0 signed by ED25519 CA SHA256:<fp>: Refused by certificate options
Authentication key ED25519-CERT SHA256:<fp> revoked by file DIR/krl
```

The tamper test changes one base64 character inside the serial (so the structure stays valid), after which the decoder shows a different serial and `ssh-keygen -L` fails with `incorrect signature`.
The recorded run on 2026-11-28 (bash 5.3.15 as `sh`, OpenSSH 10.6p2, one true awk 20200816 and gawk 5.4.2) printed `1..24` and `ok` for all 24 tests, in about 6 seconds.

## Pitfalls

> [!warning] Certificate without principals
> Trigger: `ssh-keygen -s ca -I id user.pub` with no `-n`.
> Symptom: only a warning is printed, the file is written, and every `sshd` logs `Certificate lacks principal list` (lab).
> The inverse hazard was real before OpenSSH 10.3: an empty principal list matched any principal on a CA trusted by an `authorized_keys` `principals=` option (10.3 release notes).
> Fix: always pass `-n`, check `ssh-keygen -L` shows a principal, and upgrade servers that use `cert-authority` lines.

> [!warning] Principal list wider than the role
> Trigger: signing `-n alice,root` once for convenience.
> Symptom: the certificate logs in as `root` on every host that trusts the CA and keeps working until it expires.
> Fix: one principal per role, an `AuthorizedPrincipalsFile` mapping roles to accounts, and short lifetimes; user principals are never wildcards (`strcmp`), so `-n '*'` matches nothing and the lab shows it refused.

> [!warning] AuthorizedPrincipalsFile silently replaces the username match
> Trigger: adding `AuthorizedPrincipalsFile` while existing certificates list only account names.
> Symptom: every certificate is refused with `Certificate does not contain an authorized principal` (lab), including ones that worked a minute ago.
> Fix: put the old names in the file as well, test with one account first, and remember the file does not apply to CAs trusted through `authorized_keys` (`sshd_config.5`).

> [!warning] Revoking by serial when serial is zero
> Trigger: signing without `-z` and later writing `serial: 1-1000` in a KRL.
> Symptom: `ssh-keygen -Q` reports `ok` for a certificate you meant to kill, because zero serials are skipped (`krl.c` `is_cert_revoked`; lab).
> Fix: number every certificate (`-z +N` or a CA-side counter), or revoke by key id (`id:`), which matched in the lab, or revoke the subject key itself.

> [!warning] Unreadable or half-written RevokedKeys file
> Trigger: a deploy job rewrites the KRL in place, or the path is wrong.
> Symptom: `sshd` refuses public key authentication for every user, valid certificates included, logging `Error checking authentication key ... in revoked keys file` (`sshd_config.5`; lab).
> Fix: write to a temporary file in the same directory and `mv` it over, and alert on that log line.

> [!warning] Clock skew and DST in validity dates
> Trigger: a verifier whose clock is ahead of the signer by more than the backdating, or an absolute `-V 20301231` in a DST-observing zone on OpenSSH before 10.6.
> Symptom: `Certificate invalid: not yet valid`, or a certificate that expires up to an hour early or late (10.6 release notes, bz4004).
> Fix: use relative `+1h` (backdated 59 to 118 seconds), or give absolute times a `Z` suffix, keep NTP on every verifier, and upgrade the CA host.

> [!warning] RSA CA still signing with SHA-1
> Trigger: a CA on OpenSSH before 8.1, or `-t ssh-rsa`, or a verifier that still allows `ssh-rsa` for CAs.
> Symptom: none until an attacker uses a chosen-prefix collision; the 8.2 release notes call certificates "at special risk" because the attacker has unlimited time, and note the CA-chosen nonce makes it hard but "SHA1 is now a demonstrably broken algorithm".
> Fix: Ed25519 CAs, or `rsa-sha2-512`, and `CASignatureAlgorithms` set explicitly; a verifier before 7.2 cannot read RSA-SHA2 CA signatures, so use an Ed25519 or ECDSA CA for old fleets (8.1 and 8.2 release notes).

> [!warning] Unknown critical option on a mixed fleet
> Trigger: adding `-O critical:name@example.com` (or a newer standard option) to certificates that older servers also see.
> Symptom: older `sshd` logs `Certificate critical option "..." is not supported` and refuses (lab), with `Invalid certificate options`.
> Fix: roll out verifiers first, prefer extensions for new grants, and keep critical options for restrictions you are willing to enforce by refusal.

> [!warning] Host certificate name mismatch and over-broad CA lines
> Trigger: connecting by IP or an alias when the certificate lists only the DNS name, or a `known_hosts` line `@cert-authority * <CA>`.
> Symptom: the first gives `Certificate invalid: name is not a listed principal` and `Host key verification failed.` (lab); the second lets that CA vouch for any host the user ever contacts.
> Fix: sign every name and address clients use (host principals accept wildcards), set `HostKeyAlias` deliberately, and scope the pattern on the `@cert-authority` line to your domains.

> [!warning] Same force-command in two places
> Trigger: a certificate with `force-command` and an `authorized_keys` or principals line with a different `command=`.
> Symptom: `sshd` refuses the certificate since OpenSSH 7.4; before 7.4 the certificate's command overrode the other one, as documented (7.4 release notes, 2016-12-19).
> Fix: define the forced command in exactly one place.

## Security and robustness

- The CA key is the whole trust boundary.
  Whoever holds it can mint a login for any principal on every host that trusts it, with any validity, and the server cannot tell the difference.
  Keep it offline, in an agent that signs (`ssh-keygen -U -s ca.pub`), in a PKCS#11 token (`-D`), or on a FIDO key (the tool prompts for the touch, `do_ca_sign`), and run issuance from a small service that authenticates the requester and chooses principals itself.
- Use separate CAs for users and hosts.
  The role field already stops a user certificate being accepted as a host certificate, but a shared key doubles the blast radius and complicates rotation.
- Make short lifetime the primary control.
  A certificate that expires in hours needs no KRL; revocation remains for the long-lived ones and for CA-key compromise.
  Revoking the CA public key through `RevokedKeys` kills everything it signed on servers that have the new list, and `TrustedUserCAKeys` rotation (list old and new CA during the overlap) is the planned path.
- Sign restrictions, not hopes.
  `-O clear` then add `permit-pty`, `source-address`, and `force-command` as the role requires; add `verify-required` for FIDO-backed subject keys.
- The certificate is a bearer credential together with the subject private key.
  A stolen key plus certificate works until expiry, so bind the subject key to hardware where you can.
- Log both ends.
  `sshd` records key id and serial for refusals (an `error` line) and for the final `Accepted publickey` line at the default `LogLevel INFO`, and adds the `Accepted certificate ... via <file>` line at `VERBOSE` (`auth2-pubkey.c`, `auth.c`; the lab runs at `VERBOSE`); the CA must log issuance with the same id and serial, because the server cannot tell you who asked for a certificate.
  Make `-I` a stable, unique, human-attributable string, and `-z` a never-reused counter.
- Validation is strict and bounded: structure and signature are verified before policy, principal count is capped at 256, option buffers are walked with length checks, and an unknown critical option fails closed.
  `sshd` evaluates certificate time against its own clock, so verifier time sync is a security control.
- `AuthorizedPrincipalsCommand` runs a program during authentication: it must be root-owned, not group or world writable, and run as a dedicated user (`sshd_config.5`).
- Never put certificate paths or key ids into shell strings unquoted; the key id is attacker-influenced if your CA copies it from a request, and `ssh-keygen -L` escapes it for display (`escape_string` in `print_cert`) but your own tooling may not.

## The principal's view

The decision is whether to move trust from "a list of keys on each host" to "a signature chain from one CA", and what that costs.
Certificates win when the population churns (employees, contractors, ephemeral hosts), when you need an audit trail tied to identity and ticket (key id, serial, validity), and when you want least privilege per role through principals and options.
They also remove trust-on-first-use for host keys, which is the only systematic fix for the "yes" typed at the fingerprint prompt.

The costs are real.
The issuing service becomes part of the login path: if it is down and certificates are short-lived, nobody can get in, so keep a break-glass path (plain `AuthorizedKeysFile` entries still work alongside `TrustedUserCAKeys`, because `user_key_allowed` tries authorized keys first) and keep the CA key somewhere that survives an incident.
Revocation is weak by construction, since the server learns about a revoked certificate only when you push a KRL, so design for expiry (hours for humans, minutes to hours for automation) and treat KRLs as the emergency lever.
Clock accuracy becomes a security dependency on every verifier.
Principal design is the real authorization model: choose roles, map them to accounts with `AuthorizedPrincipalsFile` or a command, and review the mapping like code.

Use something else when the fleet is a few hosts and one team (authorized keys with FIDO keys are simpler), when servers are not OpenSSH (Dropbear has no certificate support in its source as of 2026-11; Go and PuTTY implement parts, with different enforcement), or when you need identity federation and device posture at the connection layer, where an SSH proxy or access broker that mints certificates behind OIDC is the same mechanism with the issuance problem solved for you.
The wire format is a vendor extension described by an unadopted draft, so budget for tracking OpenSSH releases: 10.3 changed principal matching, 10.6 fixed date conversion, and defaults such as `CASignatureAlgorithms` keep moving.

## Interview questions

> [!question] L5: What does an SSH certificate contain, and what exactly does the CA signature cover?
>
> > [!success]- Answer
> > It contains a nonce, the subject public key, a serial, a role (user or host), a key id, a list of principals, a validity interval, critical options, extensions, a reserved field, the CA public key, and the CA signature.
> > The signature covers every byte from the type string through the CA key blob, which is the whole certificate except the signature itself.
> > `cert_parse` computes that length as the blob length minus the unread tail and verifies it with `sshkey_verify` before any caller sees the certificate.
> > Changing any field, including the serial, makes `ssh-keygen -L` report `incorrect signature` (lab).
> >
> > Follow-up: Why is the nonce at the front, and what would a longer one buy?

> [!question] L5: Predict the output: you sign with `-O clear -O permit-pty -O permit-X11-forwarding`, then decode the extensions.
>
> > [!success]- Answer
> > The extensions are `permit-X11-forwarding,permit-pty`, in that order and with nothing else.
> > `-O clear` removed the five default permits, only the two named were added, and `ssh-keygen` sorts options by name in byte order, where uppercase `X` sorts before lowercase `p`.
> > The critical options section is empty, so `critical_len=0`.
> >
> > Follow-up: What would an `sshd` that does not know `permit-X11-forwarding` do with it, and what if it were a critical option?

> [!question] L5: Debug this: the signing script is `ssh-keygen -s ca -I id user.pub`; it exits 0, but every login fails with `Certificate lacks principal list`.
>
> > [!success]- Answer
> > The script ran `ssh-keygen -s ca -I id user.pub` without `-n`.
> > `ssh-keygen` only warns "certificate will contain no principals (-n)" and writes the file, because the authors wanted to be able to generate such certificates for testing.
> > `sshkey_cert_check_authority` then returns "Certificate lacks principal list" whenever `nprincipals` is zero.
> > Fix the script to require a principal, and check `ssh-keygen -L` output in the pipeline.
> >
> > Follow-up: Before OpenSSH 10.3, which trust path treated an empty principal list as a wildcard, and why was the other path safe?

> [!question] L6: What changes for existing certificates when a host that trusts `TrustedUserCAKeys` gains an `AuthorizedPrincipalsFile`?
>
> > [!success]- Answer
> > The account name no longer matches by itself, and a certificate must contain a principal listed in the file for that account.
> > The code requires a match from the file or command whenever either is configured, then runs the time and option checks without a name.
> > Certificates listing only the username are refused with "Certificate does not contain an authorized principal", as the lab shows.
> > The file applies only to CAs trusted through `TrustedUserCAKeys`; for `authorized_keys` CA lines use `principals=`.
> >
> > Follow-up: How would you migrate a fleet without a lockout window?

> [!question] L6: How does an `sshd` decide that one certificate is valid right now, and where is the clock-skew tolerance?
>
> > [!success]- Answer
> > It checks `valid_after <= t < valid_before` with its own clock in `sshkey_cert_check_authority`.
> > There is no tolerance in the verifier.
> > The only allowance is that `ssh-keygen -V +1h` backdates the start to `((now - 59) / 60) * 60`, 59 to 118 seconds early, and that `ssh-add` adds five minutes to agent-held expiry (10.1).
> > Skew larger than that produces "not yet valid" or "expired".
> >
> > Follow-up: Why does an absolute date without a `Z` suffix need care on OpenSSH before 10.6?

> [!question] L6: Design revocation for a user CA that issues 8-hour certificates.
>
> > [!success]- Answer
> > The primary control is expiry, so a leaked certificate is useful for at most the remaining hours.
> > Keep a KRL for the emergency cases: number every certificate (serial 0 is never matched) and revoke by serial range or by key id, and keep the CA public key revocable for compromise.
> > Distribute the KRL atomically to every `RevokedKeys` path, alert when it is unreadable (sshd then refuses all public key logins), and measure push latency, since that is your real revocation time.
> > Stop issuing to a revoked identity at the CA, because a KRL does not stop new certificates.
> >
> > Follow-up: What does `ssh-keygen -Q` return for a certificate with serial 0 and a KRL entry `serial: 1-1000`, and why?

> [!question] L6: How does a client trust a host certificate, and what stops a CA trusted for one domain vouching for another?
>
> > [!success]- Answer
> > The client holds an `@cert-authority <patterns> <CA key>` line in `known_hosts`, and `check_hostkeys_by_key_or_type` returns `HOST_OK` when a CA line holds the certificate's signature key.
> > `sshkey_cert_check_host` then requires a host-role certificate, a valid time, a principal matching the name used or `HostKeyAlias` (with wildcards), no critical options, and an allowed CA signature algorithm.
> > The host patterns on the `@cert-authority` line are the scope limit, so `*` there lets the CA vouch for any host.
> > No `known_hosts` line is added and no first-use prompt appears (lab).
> >
> > Follow-up: What happens when you connect by IP and the certificate lists only the DNS name?

> [!question] L7+: Why are critical options and extensions separate, and what compatibility rule does that give a CA operator?
>
> > [!success]- Answer
> > Critical options restrict access and extensions enable features, so the verifier's response to an unknown name differs: refuse for a restriction, ignore for a grant.
> > That lets a CA add a new restriction safely, because old servers fail closed instead of ignoring it, and add a new grant safely, because old servers simply do not offer it.
> > The cost is that an unknown critical option locks the certificate out of older servers entirely (lab).
> > So roll out verifier upgrades before issuing certificates that use a new critical option, and prefer extensions when failure to enforce is acceptable.
> >
> > Follow-up: Which defined option is a critical flag that only makes sense for FIDO keys?

> [!question] L7+: Design the CA service for 3,000 engineers and 50,000 hosts.
>
> > [!success]- Answer
> > Authenticate the requester with the identity provider and require a hardware-bound subject key, then derive principals from group membership instead of accepting them from the client.
> > Issue user certificates for hours with `-O clear` and only the permits the role needs, a never-reused serial, and a key id that names the person and ticket; log every issuance centrally.
> > Issue host certificates at provisioning and renew them automatically with all names and addresses clients use, signed by a separate host CA.
> > Hold CA keys in an HSM or a signing agent with an audit trail, publish `TrustedUserCAKeys` and KRLs by atomic file replacement, run old and new CAs in parallel during rotation, and keep a documented break-glass path that does not depend on the CA.
> > Monitor `Refusing certificate` and revoked-keys error lines, issuance rate, and clock offset on verifiers.
> >
> > Follow-up: What happens to logins during a CA outage, and how did you size lifetimes against that outage?

> [!question] L7+: What do you do, in order, when the CA signing key may have been copied?
>
> > [!success]- Answer
> > Generate a new CA, add it to `TrustedUserCAKeys` and `@cert-authority` lines, and start issuing from it.
> > Push a KRL that revokes the old CA public key (`ssh-keygen -k -f krl old-ca.pub`), because `ssh_krl_check_key` checks the CA key as well as the certificate, so every certificate it signed dies on servers that have the list.
> > Remove the old CA from the trusted files once the KRL is deployed, and verify with `ssh-keygen -Q` and a canary login.
> > Then search logs for accepted certificates signed by the old CA fingerprint after the suspected copy date and treat those sessions as hostile.
> > The window between the copy and the KRL reaching a host is the exposure, so the fastest lever is removing the CA key from `TrustedUserCAKeys` itself.
> >
> > Follow-up: Hosts that were offline during the push still trust the old CA; how do you find them?

## Related

Prerequisites: [[SSH-Port-Forwarding-and-Tunnels]]

Next: [[SSH-Remote-Command-Quoting]]

See also: [[SSH-In-Depth-Keys-Forwarding-Certificates-and-FIDO2]], [[Harden-SSH-Access-With-Certificates-and-Hardware-Keys]], [[SSH-Protocol-and-Keys]], [[ssh-agent-and-Forwarding]], [[SSH-Config-and-ProxyJump]], [[openssl-s_client-and-TLS-Debugging]]

## Further reading

- `draft-miller-ssh-cert-06`, https://www.ietf.org/archive/id/draft-miller-ssh-cert-06.txt: the certificate layout, option encoding, accepting rules, and security considerations, now the only maintained specification (latest revision as of 2026-11).
- `PROTOCOL.certkeys` at tag V_10_0_P1, https://raw.githubusercontent.com/openssh/openssh-portable/V_10_0_P1/PROTOCOL.certkeys: the original OpenSSH description and its rationale for critical options versus extensions.
- `PROTOCOL.krl`, https://raw.githubusercontent.com/openssh/openssh-portable/master/PROTOCOL.krl: the KRL binary format and section types.
- `ssh-keygen(1)` CERTIFICATES and KEY REVOCATION LISTS sections, https://raw.githubusercontent.com/openssh/openssh-portable/master/ssh-keygen.1: every `-O` option, `-V` time formats, and the KRL specification language.
- `sshd_config(5)`, https://raw.githubusercontent.com/openssh/openssh-portable/master/sshd_config.5: `TrustedUserCAKeys`, `AuthorizedPrincipalsFile`, `AuthorizedPrincipalsCommand`, `CASignatureAlgorithms`, `RevokedKeys`, `HostCertificate`.
- `sshd(8)` AUTHORIZED_KEYS and SSH_KNOWN_HOSTS sections, https://raw.githubusercontent.com/openssh/openssh-portable/master/sshd.8: `cert-authority`, `principals=`, `@cert-authority`, `@revoked`.
- `sshkey.c` (`cert_parse`, `sshkey_certify_custom`, `sshkey_cert_check_authority`, `sshkey_cert_check_host`) and `auth2-pubkey.c` (`user_key_allowed`, `user_cert_trusted_ca`), https://github.com/openssh/openssh-portable: the exact order of checks.
- OpenSSH release notes, https://www.openssh.com/releasenotes.html: the 7.4, 7.9, 8.1, 8.2, 8.4, 10.1, 10.3, and 10.6 entries cited above.
- Go `x/crypto/ssh` `certs.go`, https://raw.githubusercontent.com/golang/crypto/master/ssh/certs.go: a second implementation with an explicit verification API.
